import { CurrencyPipe, DecimalPipe, NgTemplateOutlet } from '@angular/common';
import { Component, DestroyRef, HostListener, inject, OnInit, ViewChild } from '@angular/core';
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
  imports: [FormsModule, RouterLink, CurrencyPipe, DecimalPipe, NgTemplateOutlet, WorkerDetailsComponent],
  templateUrl: './earn-hourly.component.html',
  styleUrl: './earn-hourly.component.css',
})
export class EarnHourlyComponent implements OnInit {
  @ViewChild(WorkerDetailsComponent) private profile?: WorkerDetailsComponent;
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
  profileRefreshFailed = false;

  get first() { return (this.page - 1) * this.limit + 1; }
  get canViewJobs() { return this.auth.canAccess('bookings'); }
  get last() { return this.first + this.items.length - 1; }

  ngOnInit() {
    this.refresh();
  }

  @HostListener('document:visibilitychange')
  refreshOnReturn() {
    if (document.hidden || this.loading) return;
    if (this.selected) this.refreshProfile();
    else this.load(this.page);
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

  openProfile(worker: WorkerRow) {
    this.selected = worker;
    this.refreshProfile();
  }

  refreshProfile() {
    const current = this.selected;
    const busy = () => this.profile?.saving || this.profile?.bulk != null || this.profile?.error;
    if (!current || busy() || this.listRequest?.closed === false) return;
    this.profileRefreshFailed = false;
    // The directory is the workers-authorized read. Keep the dialog mounted during the refresh.
    this.listRequest = this.api.list(this.page, this.limit, this.applied).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        // A decision made since the request started must win over this snapshot.
        if (this.selected !== current || busy()) return;
        const latest = result.items.find(worker => worker.id === current.id);
        this.profileRefreshFailed = !latest;
        if (!latest) return;
        this.canViewContact = result.canViewContact && this.auth.canAccess('users');
        this.updateWorker(latest);
      },
      error: () => { this.profileRefreshFailed = this.selected === current; },
    });
  }

  private toRow(worker: EarnHourlyWorker): WorkerRow {
    return {
      ...worker,
      jobStatus: jobStatus(worker),
      phoneNumber: this.canViewContact ? worker.phoneNumber?.trim() : null,
      age: worker.aadhaarStatus === 'VERIFIED' ? worker.age : null,
    };
  }

  updateWorker(worker: EarnHourlyWorker) {
    if (this.selected?.id !== worker.id) return;
    const row = this.toRow(worker);
    this.items = this.items.map(item => item.id === worker.id ? row : item);
    this.selected = row;
  }

  closeProfile() {
    this.listRequest?.unsubscribe();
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
    this.profileRefreshFailed = false;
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
        this.items = result.items.map(worker => this.toRow(worker));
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
