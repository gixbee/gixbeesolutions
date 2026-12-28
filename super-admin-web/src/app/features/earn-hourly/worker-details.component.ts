import { CurrencyPipe, TitleCasePipe } from '@angular/common';
import { Component, DestroyRef, EventEmitter, inject, Input, Output } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import {
  EarnHourlyService, EarnHourlyWorker, JobAccessChange, WorkerJobAccess,
} from '../../core/services/earn-hourly.service';

@Component({
  selector: 'app-worker-details',
  standalone: true,
  imports: [CurrencyPipe, TitleCasePipe, ReviewDialogDirective],
  templateUrl: './worker-details.component.html',
  styleUrl: './worker-details.component.css',
})
export class WorkerDetailsComponent {
  @Input({ required: true }) worker!: EarnHourlyWorker;
  @Input() refreshFailed = false;
  @Output() refresh = new EventEmitter<void>();
  @Output() closed = new EventEmitter<void>();
  @Output() changed = new EventEmitter<EarnHourlyWorker>();
  @Output() reload = new EventEmitter<boolean>();

  private readonly api = inject(EarnHourlyService);
  private readonly destroy = inject(DestroyRef);
  bulk: boolean | null = null;
  saving = false;
  error = '';
  success = '';

  get locked() {
    return this.saving || !!this.error || this.worker.jobs.some(job => typeof job.enabled !== 'boolean');
  }

  canChangeAll(enabled: boolean) {
    return !this.locked && this.worker.jobs.some(job => job.enabled !== enabled);
  }

  toggle(job: WorkerJobAccess) {
    if (this.locked || this.bulk !== null) return;
    this.save({ jobName: job.name, enabled: !job.enabled });
  }

  confirmAll() {
    if (this.bulk === null || !this.canChangeAll(this.bulk)) return;
    const enabled = this.bulk;
    this.bulk = null;
    this.save({ all: true, confirm: true, enabled });
  }

  close() {
    if (this.saving) return;
    if (this.error) this.reload.emit(false);
    else this.closed.emit();
  }

  private save(change: JobAccessChange) {
    const worker = this.worker;
    this.saving = true;
    this.success = '';
    this.api.setJobAccess(worker.id, change).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        this.saving = false;
        // The API returns the latest state of every job. Keep the directory's
        // rate, review status and skills, even when the response order differs.
        const states = new Map(result?.jobs?.map(job => [job.name, job.enabled]));
        if (states.size !== worker.jobs.length || result?.jobs?.length !== states.size ||
            worker.jobs.some(job => typeof states.get(job.name) !== 'boolean')) {
          this.error = 'The job list changed. Refresh this profile to see the latest jobs.';
          return;
        }
        const jobs = worker.jobs.map(job => ({ ...job, enabled: states.get(job.name)! }));
        this.changed.emit({ ...worker, jobs });
        const confirmed = 'jobName' in change
          ? states.get(change.jobName) === change.enabled
          : jobs.every(job => job.enabled === change.enabled);
        if (!confirmed) {
          this.error = 'The latest job settings differ from your change. Refresh this profile before continuing.';
          return;
        }
        this.success = `${'jobName' in change ? change.jobName : 'All jobs'} ${change.enabled ? 'enabled' : 'disabled'}`;
      },
      error: () => {
        this.saving = false;
        this.error = 'Could not confirm the change. Refresh this profile to check the latest job settings.';
      },
    });
  }
}
