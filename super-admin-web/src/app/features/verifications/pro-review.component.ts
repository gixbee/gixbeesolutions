import { Component, EventEmitter, inject, Input, OnDestroy, OnInit, Output } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { Subscription } from 'rxjs';
import { AdminOpsService, ProRegistration, VerificationDecision, WorkerVerification } from '../../core/services/admin-ops.service';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';

type ReviewJob = ProRegistration['professionalSkills'][number];
type Decision = { status: VerificationDecision['status']; job?: ReviewJob };

@Component({
  selector: 'app-pro-review',
  standalone: true,
  imports: [FormsModule, ReviewDialogDirective],
  templateUrl: './pro-review.component.html',
  styleUrl: './pro-review.component.css',
})
export class ProReviewComponent implements OnInit, OnDestroy {
  @Input({ required: true }) worker!: WorkerVerification;
  @Output() closed = new EventEmitter<void>();
  @Output() saved = new EventEmitter<void>();

  private ops = inject(AdminOpsService);
  private requests = new Subscription();
  private fileRequest?: Subscription;
  readonly identityNames = {
    AADHAAR: 'Aadhaar', PAN: 'PAN Card', DRIVING_LICENCE: 'Driving Licence', VOTER_ID: 'Voter ID',
  };
  readonly jobIcons: Record<string, string> = {
    Electrician: 'bi-plug', Plumber: 'bi-droplet', Beautician: 'bi-scissors',
    Carpenter: 'bi-hammer', Driver: 'bi-car-front', 'AC Technician': 'bi-snow',
    Painter: 'bi-paint-bucket',
  };
  private expectedRevision?: string | null;
  application?: ProRegistration;
  action?: Decision;
  success = '';
  loading = false;
  portrait: string | null = null;
  error = '';
  saving = false;
  reason = '';
  file?: { id: string; label: string; url?: string; pdf?: boolean; failed?: boolean };

  ngOnInit() {
    this.expectedRevision = this.worker.revision;
    this.load();
  }

  get canApprove() {
    const pro = this.application;
    return !!pro && (!!pro.identityDocumentId || (pro.identityType === 'AADHAAR' && pro.aadhaarVerified));
  }

  get pendingCount() {
    return this.application?.professionalSkills.filter(job => job.status === 'PENDING').length ?? 0;
  }

  get canRejectAll() {
    return this.application?.professionalSkills.some(job => job.status !== 'REJECTED');
  }

  load() {
    if (this.loading || this.saving) return;
    this.loading = true;
    this.error = '';
    this.requests.add(this.ops.getProRegistration(this.worker.userId).subscribe({
      next: application => {
        this.loading = false;
        if (!application.revision || application.revision !== this.expectedRevision) {
          this.error = 'The application changed. Close this review and refresh the queue.';
          this.application = undefined;
          return;
        }
        this.application = application;
        this.portrait = adminMediaUrl(application.photoUrl);
      },
      error: () => {
        this.loading = false;
        // Never reuse an older revision if the refresh after a decision fails.
        this.application = undefined;
        this.error = 'Could not load this application. Please try again.';
      },
    }));
  }

  begin(status: Decision['status'], job?: ReviewJob) {
    if (!this.application || this.saving || this.loading || this.action) return;
    if (status === 'VERIFIED' && !this.canApprove) return;
    if (status === 'DOCUMENTS_REQUIRED' && !job) return;
    if (!job && (status === 'VERIFIED' ? !this.pendingCount : !this.canRejectAll)) return;
    this.error = '';
    this.success = '';
    this.reason = status === 'DOCUMENTS_REQUIRED' && job?.status === status ? job.reviewNote ?? '' : '';
    this.action = { status, job };
    // Only a pending job can be approved without an explicit confirmation.
    if (status === 'VERIFIED' && job?.status === 'PENDING') this.confirm();
  }

  confirm() {
    if (!this.action || !this.application || this.saving || this.loading) return;
    const { status, job } = this.action;
    const reason = this.reason.trim();
    if (status === 'DOCUMENTS_REQUIRED' && !reason) return;
    if (status === 'VERIFIED' && !this.canApprove) return;
    const decision: VerificationDecision = { status, revision: this.application.revision };
    if (job) decision.jobId = job.id;
    if (reason && status !== 'VERIFIED') decision.rejectionReason = reason;
    if (job ? job.status !== 'PENDING' : status === 'REJECTED') decision.confirmOverride = true;

    this.saving = true;
    this.action = undefined;
    this.requests.add(this.ops.setWorkerVerification(this.worker.userId, decision).subscribe({
      next: result => {
        this.saving = false;
        this.expectedRevision = result.revision;
        this.success = status === 'DOCUMENTS_REQUIRED'
          ? `Requested documents for ${job!.name}.`
          : `${job?.name ?? (status === 'VERIFIED' ? 'All pending jobs' : 'All jobs')} ${status === 'VERIFIED' ? 'approved' : 'rejected'}.`;
        // Refresh both the visible jobs and the queue. Keep the review open
        // so another decision always uses a freshly inspected revision.
        this.load();
        this.saved.emit();
      },
      error: () => {
        this.saving = false;
        this.application = undefined;
        this.error = 'Decision not confirmed. Close this review and refresh the queue.';
      },
    }));
  }

  openFile(id: string, label: string) {
    this.closeFile();
    this.file = { id, label };
    this.fileRequest = this.ops.getProDocument(id).subscribe({
      next: blob => {
        if (!blob.size || !['application/pdf', 'image/jpeg', 'image/png', 'image/webp'].includes(blob.type)) {
          this.file = { id, label, failed: true };
          return;
        }
        this.file = { id, label, url: URL.createObjectURL(blob), pdf: blob.type === 'application/pdf' };
      },
      error: () => this.file = { id, label, failed: true },
    });
  }

  closeFile() {
    this.fileRequest?.unsubscribe();
    if (this.file?.url) URL.revokeObjectURL(this.file.url);
    this.file = undefined;
  }

  ngOnDestroy() {
    this.requests.unsubscribe();
    this.closeFile();
  }
}
