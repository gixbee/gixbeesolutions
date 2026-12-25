import { Component, EventEmitter, inject, Input, OnDestroy, OnInit, Output } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { Subscription } from 'rxjs';
import { AdminOpsService, ProRegistration, WorkerVerification } from '../../core/services/admin-ops.service';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';

@Component({
  selector: 'app-pro-review',
  standalone: true,
  imports: [FormsModule, ReviewDialogDirective],
  templateUrl: './pro-review.component.html',
  styles: [`
    .review { width: min(655px, 94vw); }
    .review h3 { color: var(--gx-primary); font-size: 1rem; }
    .portrait { width: 64px; height: 64px; object-fit: cover; border-radius: 50%; }
    .job { padding: 12px; border: 1px solid var(--gx-card-border); border-radius: 10px; }
    .job + .job { margin-top: 8px; }
  `],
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
  application?: ProRegistration;
  portrait: string | null = null;
  error = '';
  saving = false;
  reason = '';
  file?: { id: string; label: string; url?: string; pdf?: boolean; failed?: boolean };

  ngOnInit() {
    this.load();
  }

  load() {
    this.error = '';
    this.requests.add(this.ops.getProRegistration(this.worker.userId).subscribe({
      next: application => {
        if (!application.revision || application.revision !== this.worker.revision ||
            application.professionalStatus !== this.worker.verificationStatus) {
          this.error = 'The application changed. Close this review and refresh the queue.';
          return;
        }
        this.application = application;
        this.portrait = adminMediaUrl(application.photoUrl);
        this.reason = application.rejectionReason || '';
      },
      error: () => this.error = 'Could not load this application. Please try again.',
    }));
  }

  decide(status: 'VERIFIED' | 'REJECTED') {
    if (!this.application || this.saving) return;
    this.saving = true;
    this.error = '';
    const note = status === 'REJECTED' ? this.reason.trim() : undefined;
    this.requests.add(this.ops.setWorkerVerification(this.worker.userId, status, this.application.revision, note)
      .subscribe({
        next: () => this.saved.emit(),
        error: () => {
          this.saving = false;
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
