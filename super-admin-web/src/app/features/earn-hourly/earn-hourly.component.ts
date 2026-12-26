import { DecimalPipe, NgTemplateOutlet } from '@angular/common';
import { Component, DestroyRef, inject, OnInit } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';
import { Subscription } from 'rxjs';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import { AuthService } from '../../core/services/auth.service';
import { EarnHourlyService, EarnHourlyWorker, WorkerFilters } from '../../core/services/earn-hourly.service';
import { WorkerDetailsComponent } from './worker-details.component';

const emptyFilters = (): WorkerFilters => ({
  name: '', jobType: '', workerStatus: 'all', age: null, minAge: null, maxAge: null,
});

// The trade filter limits the workers returned, not the jobs used for their status.
function jobStatus({ jobs, hasApprovedJob }: EarnHourlyWorker) {
  if (!jobs.length || jobs.some(job => typeof job.enabled !== 'boolean')) {
    return { label: 'Status unavailable', color: 'secondary', icon: '', filter: null };
  }
  if (jobs.some(job => !job.enabled)) {
    const label = jobs.every(job => !job.enabled) ? 'All Jobs Disabled' : 'Some Jobs Disabled';
    return { label, color: 'danger', icon: 'ban', filter: 'disabled' };
  }
  const approved = hasApprovedJob ?? jobs.some(job => job.status === 'APPROVED');
  if (!approved) {
    return { label: 'No approved jobs', color: 'secondary', icon: '', filter: null };
  }
  return { label: 'All Jobs Active', color: 'success', icon: 'check-circle', filter: 'normal' };
}

type WorkerRow = EarnHourlyWorker & { jobStatus: ReturnType<typeof jobStatus> };

@Component({
  selector: 'app-earn-hourly',
  standalone: true,
  imports: [FormsModule, RouterLink, DecimalPipe, NgTemplateOutlet, WorkerDetailsComponent],
  templateUrl: './earn-hourly.component.html',
  styleUrl: './earn-hourly.component.css',
})
export class EarnHourlyComponent implements OnInit {
  private readonly api = inject(EarnHourlyService);
  private readonly auth = inject(AuthService);
  private readonly destroy = inject(DestroyRef);
  private listRequest?: Subscription;
  private typeRequest?: Subscription;
  private applied = emptyFilters();

  readonly limit = 25;
  readonly mediaUrl = adminMediaUrl;
  readonly failedAvatars = new Set<string>();
  readonly statusOptions = [
    { value: 'all', label: 'All', hint: '' },
    { value: 'normal', label: 'Normal', hint: '(Active Jobs)' },
    { value: 'disabled', label: 'Disabled', hint: '(One or More Jobs)' },
  ] as const;
  showStatusHelp = false;
  filters = emptyFilters();
  ageMode: 'range' | 'exact' = 'range';
  validation = '';
  jobTypes: string[] = [];
  loadingTypes = false;
  typesFailed = false;
  loading = false;
  failed = false;
  canViewContact = false;
  page = 1;
  total = 0;
  items: WorkerRow[] = [];
  selected: WorkerRow | null = null;

  get first() { return (this.page - 1) * this.limit + 1; }
  get canViewJobs() { return this.auth.canAccess('bookings'); }
  get last() { return this.first + this.items.length - 1; }

  ngOnInit() {
    this.refresh();
  }

  refresh() {
    this.retryTypes();
    this.load(this.page);
  }

  retryTypes() {
    this.typeRequest?.unsubscribe();
    this.loadingTypes = true;
    this.typesFailed = false;
    this.typeRequest = this.api.jobTypes().pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: types => {
        this.jobTypes = types;
        this.loadingTypes = false;
      },
      error: () => {
        this.loadingTypes = false;
        this.typesFailed = true;
      },
    });
  }

  apply() {
    const { name, jobType, workerStatus, age, minAge, maxAge } = this.filters;
    const range = this.ageMode === 'range';
    const ages = range ? [minAge, maxAge] : [age];
    if (name.trim().length > 100) {
      this.validation = 'Enter up to 100 characters for the name.';
      return;
    }
    if (ages.some(n => n !== null && (!Number.isInteger(n) || n < 0 || n > 130))) {
      this.validation = 'Enter whole ages between 0 and 130.';
      return;
    }
    if (range && minAge !== null && maxAge !== null && minAge > maxAge) {
      this.validation = 'Minimum age cannot exceed maximum age.';
      return;
    }
    // Paging and retry must use the last submitted search, even while a new one is being edited.
    this.validation = '';
    this.applied = {
      name: name.trim(), jobType, workerStatus, age: range ? null : age,
      minAge: range ? minAge : null, maxAge: range ? maxAge : null,
    };
    this.load(1);
  }

  reset() {
    this.filters = emptyFilters();
    this.ageMode = 'range';
    this.apply();
  }

  updateWorker(worker: EarnHourlyWorker) {
    if (this.selected?.id !== worker.id) return;
    const row = { ...worker, jobStatus: jobStatus(worker) };
    this.items = this.items.map(item => item.id === worker.id ? row : item);
    this.selected = row;
  }

  closeProfile() {
    const status = this.selected?.jobStatus.filter;
    this.selected = null;
    // Let admins finish editing before removing a worker who left the filtered set.
    if (this.applied.workerStatus !== 'all' && status !== this.applied.workerStatus) {
      this.load(this.page);
    }
  }

  load(page: number, reopenId?: string) {
    this.listRequest?.unsubscribe();
    this.selected = null;
    this.items = [];
    this.failedAvatars.clear();
    this.canViewContact = false;
    this.loading = true;
    this.failed = false;
    this.page = page;
    this.listRequest = this.api.list(page, this.limit, this.applied).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        this.total = result.total;
        const lastPage = Math.max(1, Math.ceil(this.total / this.limit));
        if (page > lastPage) {
          this.load(lastPage, reopenId);
          return;
        }
        this.canViewContact = result.canViewContact && this.auth.canAccess('users');
        this.items = result.items.map(worker => ({
          ...worker,
          jobStatus: jobStatus(worker),
          phoneNumber: this.canViewContact ? worker.phoneNumber?.trim() : null,
          age: worker.aadhaarStatus === 'VERIFIED' ? worker.age : null,
        }));
        if (reopenId) this.selected = this.items.find(worker => worker.id === reopenId) ?? null;
        this.loading = false;
      },
      error: () => {
        this.loading = false;
        this.failed = true;
      },
    });
  }
}
