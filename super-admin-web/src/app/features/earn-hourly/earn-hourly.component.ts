import { CurrencyPipe, DecimalPipe, NgTemplateOutlet, TitleCasePipe } from '@angular/common';
import { Component, DestroyRef, inject, OnInit } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';
import { Subscription } from 'rxjs';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import { AuthService } from '../../core/services/auth.service';
import { EarnHourlyService, EarnHourlyWorker, WorkerFilters } from '../../core/services/earn-hourly.service';

const emptyFilters = (): WorkerFilters => ({
  name: '', jobType: '', age: null, minAge: null, maxAge: null,
});

@Component({
  selector: 'app-earn-hourly',
  standalone: true,
  imports: [FormsModule, RouterLink, CurrencyPipe, DecimalPipe, NgTemplateOutlet, TitleCasePipe, ReviewDialogDirective],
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
  items: EarnHourlyWorker[] = [];
  selected: EarnHourlyWorker | null = null;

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
    const { name, jobType, age, minAge, maxAge } = this.filters;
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
      name: name.trim(), jobType, age: range ? null : age,
      minAge: range ? minAge : null, maxAge: range ? maxAge : null,
    };
    this.load(1);
  }

  reset() {
    this.filters = emptyFilters();
    this.ageMode = 'range';
    this.apply();
  }

  load(page: number) {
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
          this.load(lastPage);
          return;
        }
        this.canViewContact = result.canViewContact && this.auth.canAccess('users');
        this.items = result.items.map(worker => ({
          ...worker,
          phoneNumber: this.canViewContact ? worker.phoneNumber?.trim() : null,
          age: worker.aadhaarStatus === 'VERIFIED' ? worker.age : null,
        }));
        this.loading = false;
      },
      error: () => {
        this.loading = false;
        this.failed = true;
      },
    });
  }
}
