import { CurrencyPipe, DatePipe, DecimalPipe, NgTemplateOutlet, TitleCasePipe } from '@angular/common';
import { Component, DestroyRef, inject, OnInit } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { Subscription } from 'rxjs';
import { LocationSelectComponent } from '../../core/components/location-select.component';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import { AuthService } from '../../core/services/auth.service';
import { JobSeeker, JobSeekerDetail, JobSeekerFilters, JobSeekersService } from '../../core/services/job-seekers.service';
import { LocationOption } from '../../core/services/location-options';

const emptyFilters = (): JobSeekerFilters => ({
  name: '', minAge: null, maxAge: null, dateOfBirth: '', gender: '', disabilityStatus: '', stateId: '',
});

const scheduleOptions = [
  ['DAY', 'Day Time Job'],
  ['SHIFT', 'Shift-Based Job'],
  ['NIGHT', 'Night Time Job'],
] as const;

@Component({
  selector: 'app-job-seekers',
  standalone: true,
  imports: [
    FormsModule, DatePipe, CurrencyPipe, DecimalPipe, TitleCasePipe, NgTemplateOutlet,
    LocationSelectComponent, ReviewDialogDirective,
  ],
  templateUrl: './job-seekers.component.html',
  styleUrl: './job-seekers.component.scss',
})
export class JobSeekersComponent implements OnInit {
  protected readonly api = inject(JobSeekersService);
  private readonly auth = inject(AuthService);
  private readonly destroy = inject(DestroyRef);
  private applied = emptyFilters();
  private listRequest?: Subscription;
  private detailRequest?: Subscription;
  private stateRequest?: Subscription;

  readonly limit = 25;
  readonly mediaUrl = adminMediaUrl;
  readonly failedAvatars = new Set<string>();
  filters = emptyFilters();
  validation = '';
  states: LocationOption[] = [];
  totalStates = 0;
  statePage = 0;
  district: LocationOption | null = null;
  city: LocationOption | null = null;
  loadingStates = false;
  statesFailed = false;
  items: JobSeeker[] = [];
  canViewContact = false;
  loading = false;
  failed = false;
  page = 1;
  total = 0;
  selectedId = '';
  detail: JobSeekerDetail | null = null;
  detailFailed = false;

  get first() { return (this.page - 1) * this.limit + 1; }
  get last() { return this.first + this.items.length - 1; }

  ngOnInit() {
    this.loadStates();
    this.load(1);
  }

  loadStates() {
    const page = this.statePage + 1;
    this.stateRequest?.unsubscribe();
    this.loadingStates = true;
    this.statesFailed = false;
    this.stateRequest = this.api.locations.states(page).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        this.states.push(...result.items);
        this.totalStates = result.total;
        this.statePage = page;
        this.loadingStates = false;
      },
      error: () => {
        this.loadingStates = false;
        this.statesFailed = true;
      },
    });
  }

  selectState(id: string) {
    this.filters.stateId = id;
    this.selectDistrict(null);
  }

  selectDistrict(value: LocationOption | null) {
    this.district = value;
    this.city = null;
  }

  apply() {
    const { name, minAge, maxAge } = this.filters;
    if (name.trim().length > 100) {
      this.validation = 'Enter up to 100 characters for the name.';
      return;
    }
    if ([minAge, maxAge].some(n => n != null && (!Number.isInteger(n) || n < 0 || n > 130))) {
      this.validation = 'Enter whole ages between 0 and 130.';
      return;
    }
    if (minAge != null && maxAge != null && minAge > maxAge) {
      this.validation = 'Minimum age cannot exceed maximum age.';
      return;
    }
    this.validation = '';
    // Keep paging and retry tied to the last submitted search.
    this.applied = { ...this.filters, name: name.trim(), districtId: this.district?.id, locationId: this.city?.id };
    this.load(1);
  }

  reset() {
    this.filters = emptyFilters();
    this.selectDistrict(null);
    this.apply();
  }

  load(page: number) {
    this.listRequest?.unsubscribe();
    this.close();
    this.failedAvatars.clear();
    this.items = [];
    this.loading = true;
    this.failed = false;
    this.canViewContact = false;
    this.page = page;
    this.listRequest = this.api.list(this.applied, page, this.limit).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        this.total = result.total;
        const lastPage = Math.max(1, Math.ceil(this.total / this.limit));
        if (page > lastPage) {
          this.load(lastPage);
          return;
        }
        this.canViewContact = result.canViewContact && this.auth.canAccess('users');
        this.items = result.items.map(item => this.withPermittedContact(item));
        this.loading = false;
      },
      error: () => {
        this.loading = false;
        this.failed = true;
      },
    });
  }

  open(id: string) {
    this.close();
    this.selectedId = id;
    this.detailRequest = this.api.detail(id).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        if (this.canViewContact && (!result.canViewContact || !this.auth.canAccess('users'))) {
          this.canViewContact = false;
          this.items = this.items.map(item => this.withPermittedContact(item));
        }
        this.detail = this.withPermittedContact(result);
      },
      error: () => this.detailFailed = true,
    });
  }

  close() {
    this.detailRequest?.unsubscribe();
    this.selectedId = '';
    this.detail = null;
    this.detailFailed = false;
  }

  private withPermittedContact<T extends JobSeeker>(item: T): T {
    return { ...item, phoneNumber: this.canViewContact ? item.phoneNumber?.trim() || null : null };
  }

  scheduleLabel(profile: JobSeekerDetail['profiles'][number]) {
    const selected = profile.workSchedules ?? [profile.workSchedule];
    return scheduleOptions.filter(([code]) => selected.includes(code)).map(([, text]) => text).join(', ');
  }

  label(value: string | null) {
    if (!value) return '—';
    if (value === 'FT') return 'Full time';
    if (value === 'PT') return 'Part time';
    if (value === 'INTERN') return 'Internship';
    if (value === 'PURSUING') return 'Currently Studying';
    if (value === 'FINAL_YEAR') return 'Final Year / Awaiting Results';
    if (value.startsWith('DAYS_')) return value.slice(5) + ' days';
    return value.charAt(0) + value.slice(1).toLowerCase().replaceAll('_', ' ');
  }
}
