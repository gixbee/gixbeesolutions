import { CurrencyPipe, DatePipe, DecimalPipe, NgTemplateOutlet, TitleCasePipe } from '@angular/common';
import { HttpErrorResponse } from '@angular/common/http';
import { Component, DestroyRef, ElementRef, EventEmitter, Input, OnInit, Output, ViewChild, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { Subscription } from 'rxjs';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import { AuthService } from '../../core/services/auth.service';
import { InstantJob, InstantJobsService, InstantWorker } from '../../core/services/instant-jobs.service';

type Step = 'details' | 'workers' | 'assign' | 'cancel';

@Component({
  selector: 'app-instant-job',
  standalone: true,
  imports: [FormsModule, CurrencyPipe, DecimalPipe, DatePipe, NgTemplateOutlet, TitleCasePipe, ReviewDialogDirective],
  templateUrl: './instant-job.component.html',
  styleUrl: './instant-job.component.css',
})
export class InstantJobComponent implements OnInit {
  @Input({ required: true }) bookingId!: string;
  @Output() closed = new EventEmitter<void>();
  @Output() changed = new EventEmitter<void>();
  @ViewChild('heading') private heading?: ElementRef<HTMLElement>;

  private readonly api = inject(InstantJobsService);
  private readonly auth = inject(AuthService);
  private readonly destroy = inject(DestroyRef);
  private workerRequest?: Subscription;
  private appliedName = '';

  readonly mediaUrl = adminMediaUrl;
  readonly failedAvatars = new Set<string>();
  readonly canReadUsers = this.auth.canAccess('users');
  readonly canReadWorkers = this.auth.canAccess('workers');
  job: InstantJob | null = null;
  detailFailed = false;
  step: Step = 'details';
  name = '';
  workers: InstantWorker[] = [];
  page = 1;
  total = 0;
  hasMore = false;
  finding = false;
  searchFailed = false;
  selected: InstantWorker | null = null;
  reason = '';
  saving = false;
  notice = '';
  failure = '';

  ngOnInit() {
    this.load();
  }

  load() {
    this.moveTo('details');
    this.job = null;
    this.detailFailed = false;
    this.api.detail(this.bookingId).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: job => this.job = job,
      error: () => this.detailFailed = true,
    });
  }

  private moveTo(step: Step) {
    this.workerRequest?.unsubscribe();
    this.step = step;
    this.failure = '';
    this.notice = '';
    this.reason = '';
    this.selected = null;
    if (step === 'details') {
      this.name = '';
      this.workers = [];
    }
    const heading = this.heading?.nativeElement;
    if (heading) {
      heading.closest('dialog')!.scrollTop = 0;
      heading.focus();
    }
  }

  dismiss(event: Event) {
    event.preventDefault();
    if (!this.saving) this.closed.emit();
  }

  back() {
    if (!this.saving) this.moveTo(this.step === 'assign' ? 'workers' : 'details');
  }

  findWorkers() {
    if (!this.job?.canAssign || !this.canReadWorkers) return;
    this.moveTo('workers');
    this.search();
  }

  search() {
    this.appliedName = this.name.trim();
    this.loadWorkers(1);
  }

  loadWorkers(page: number) {
    if (this.step !== 'workers') return;
    this.workerRequest?.unsubscribe();
    this.finding = true;
    this.searchFailed = false;
    this.workers = [];
    this.page = page;
    this.workerRequest = this.api.workers(this.bookingId, this.appliedName, page)
      .pipe(takeUntilDestroyed(this.destroy)).subscribe({
        next: result => {
          const lastPage = Math.max(1, Math.ceil(result.total / result.limit));
          if (page > lastPage) {
            this.loadWorkers(lastPage);
            return;
          }
          this.total = result.total;
          this.workers = result.items;
          this.hasMore = page < lastPage;
          this.finding = false;
        },
        error: (e: HttpErrorResponse) => {
          this.finding = false;
          if (e.status === 409 || e.status === 403) this.refreshAfterChange(e);
          else this.searchFailed = true;
        },
      });
  }

  review(worker?: InstantWorker) {
    this.moveTo(worker ? 'assign' : 'cancel');
    this.selected = worker ?? null;
  }

  confirm() {
    const job = this.job;
    const reason = this.reason.trim();
    if (!job || this.saving || !reason || reason.length > 500) return;
    const worker = this.step === 'assign' && job.canAssign && this.canReadWorkers ? this.selected : null;
    if (!worker && !(this.step === 'cancel' && job.canCancel)) return;

    this.saving = true;
    this.failure = '';
    const action = worker
      ? this.api.assign(job.id, job.version, reason, worker.id)
      : this.api.cancel(job.id, job.version, reason);
    action.pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: () => this.refreshAfterChange(),
      error: (e: HttpErrorResponse) => this.refreshAfterChange(e),
    });
  }

  private refreshAfterChange(error?: HttpErrorResponse) {
    this.saving = false;
    const message = this.step === 'cancel' ? 'Job cancelled.' : this.job?.operatorId ? 'Worker reassigned.' : 'Worker assigned.';
    // Any failed mutation may have raced another operator or reached the server before a disconnect.
    this.changed.emit();
    this.load();
    if (!error) this.notice = message;
    else if (error.status === 409) this.failure = 'The job or worker availability changed. Review the latest details before trying again.';
    else if (error.status === 403) this.failure = 'This action is no longer available to you.';
    else this.failure = 'Could not confirm the update. Check the latest job status and history before trying again.';
  }
}
