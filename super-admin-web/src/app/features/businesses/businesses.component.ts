import { Component, DestroyRef, OnInit, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';
import { Subscription, switchMap, timer } from 'rxjs';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import { AdminOpsService, AdminBusiness } from '../../core/services/admin-ops.service';
import {
  BusinessVerificationService, VerificationBusiness, VerificationFilters, VerificationOption,
  VerificationOptions, VerificationPage,
} from '../../core/services/business-verification.service';
import { LocationSelectComponent } from '../../core/components/location-select.component';
import { VerificationTeamsComponent } from './verification-teams.component';

@Component({
  selector: 'app-businesses',
  standalone: true,
  imports: [CommonModule, FormsModule, RouterLink, ReviewDialogDirective, LocationSelectComponent, VerificationTeamsComponent],
  templateUrl: './businesses.component.html',
  styleUrl: './businesses.component.css',
})
export class BusinessesComponent implements OnInit {
  private readonly ops = inject(AdminOpsService);
  protected readonly api = inject(BusinessVerificationService);
  private readonly destroy = inject(DestroyRef);
  private listRequest?: Subscription;
  private optionsRequest?: Subscription;

  readonly statuses = ['PENDING', 'NEEDS_CHANGES', 'VERIFIED', 'REJECTED'] as const;
  readonly limit = 25;
  options?: VerificationOptions;
  optionsFailed = false;
  stateId = '';
  district: VerificationOption | null = null;
  city: VerificationOption | null = null;
  businessType = '';
  categoryQuery = '';
  readonly categoryIds = new Set<string>();
  teamId = '';
  status: AdminBusiness['status'] | '' = '';
  query = '';

  businesses: VerificationBusiness[] = [];
  counts?: VerificationPage['counts'];
  page = 1;
  total = 0;
  loading = false;
  failed = false;
  saving = false;
  canAssign = false;
  canManageTeams = false;
  readonly selected = new Set<string>();
  assigning = false;
  destination: string | null = '';
  assignmentFailed = false;
  notice = '';
  documentErrorId: string | null = null;
  decisionErrorId: string | null = null;
  needsId: string | null = null;
  needsNote = '';
  reviewAction: 'NEEDS_CHANGES' | 'REJECTED' = 'NEEDS_CHANGES';

  get first() { return (this.page - 1) * this.limit + 1; }
  get last() { return this.first + this.businesses.length - 1; }
  get businessTypeName() {
    return this.options?.businessTypes.find(type => type.id === this.businessType)?.name;
  }
  get categoryGroups() {
    const options = this.options;
    if (!options) return [];
    const q = this.categoryQuery.trim().toLowerCase();
    const types = [...options.businessTypes, { id: null, name: 'Other' }];
    return types
      .filter(type => !this.businessType || this.businessType === type.id)
      .map(type => ({
        ...type,
        categories: options.categories.filter(c => c.businessType === type.id && c.name.toLowerCase().includes(q)),
      }))
      .filter(group => group.categories.length);
  }
  get selectedCategories() {
    return this.options?.categories.filter(category => this.categoryIds.has(category.id)) ?? [];
  }

  private get filters(): VerificationFilters {
    return {
      stateId: this.stateId || undefined,
      districtId: this.district?.id,
      locationId: this.city?.id,
      businessType: this.businessType || undefined,
      categoryIds: this.categoryIds.size ? [...this.categoryIds] : undefined,
      q: this.query.trim() || undefined,
      status: this.status || undefined,
      teamId: this.teamId || undefined,
    };
  }

  ngOnInit() { this.refresh(); }

  refresh() {
    this.optionsRequest?.unsubscribe();
    this.optionsFailed = false;
    this.optionsRequest = this.api.options().pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: options => {
        this.options = options;
        if (this.teamId && this.teamId !== 'unassigned' && !options.teams.some(team => team.id === this.teamId)) {
          this.teamId = '';
          this.load(1);
        }
      },
      error: () => this.optionsFailed = true,
    });
    this.load();
  }

  changeState(id: string) {
    this.stateId = id;
    this.changeDistrict(null);
  }

  changeDistrict(district: VerificationOption | null) {
    this.district = district;
    this.city = null;
    this.load(1);
  }

  changeBusinessType(id: string) {
    this.businessType = id;
    this.categoryQuery = '';
    this.categoryIds.clear();
    this.load(1);
  }

  toggleCategory(id: string) {
    this.categoryIds.has(id) ? this.categoryIds.delete(id) : this.categoryIds.add(id);
    this.load(1);
  }

  reset() {
    this.query = this.teamId = this.status = this.businessType = this.categoryQuery = '';
    this.categoryIds.clear();
    this.changeState('');
  }

  load(page = this.page, debounce = false) {
    this.listRequest?.unsubscribe();
    this.loading = true;
    this.failed = false;
    this.assigning = false;
    this.documentErrorId = this.decisionErrorId = this.needsId = null;
    this.selected.clear();
    this.notice = '';
    this.page = page;
    this.counts = undefined;
    this.businesses = [];
    const request = this.api.list(this.filters, page, this.limit);
    const result = debounce ? timer(250).pipe(switchMap(() => request)) : request;
    this.listRequest = result.pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: res => {
        const lastPage = Math.max(1, Math.ceil(res.total / this.limit));
        if (page > lastPage) {
          this.load(lastPage);
          return;
        }
        this.loading = false;
        this.total = res.total;
        this.counts = res.counts;
        this.businesses = res.items;
        this.canAssign = res.canAssign;
        this.canManageTeams = res.canManageTeams;
      },
      error: () => {
        this.loading = false;
        this.failed = true;
      },
    });
  }

  isOpen(status: AdminBusiness['status']) {
    return status === 'PENDING' || status === 'NEEDS_CHANGES';
  }

  get openCount() {
    if (!this.counts) return 0;
    if (!this.status) return this.counts.PENDING + this.counts.NEEDS_CHANGES;
    return this.isOpen(this.status) ? this.counts[this.status] : 0;
  }

  get targetCount() {
    return this.selected.size || (this.stateId || this.businessType || this.categoryIds.size ? this.openCount : 0);
  }

  get scope() {
    if (this.selected.size) return this.businesses.filter(b => this.selected.has(b.id)).map(b => b.name).join(', ');
    const state = this.options?.states.find(s => s.id === this.stateId)?.name;
    const team = this.teamId === 'unassigned' ? 'Unassigned' : this.options?.teams.find(t => t.id === this.teamId)?.name;
    return [state, this.district?.name, this.city?.name, this.businessTypeName, ...this.selectedCategories.map(c => c.name),
      team, this.query.trim() && `“${this.query.trim()}”`].filter(Boolean).join(' · ');
  }

  get destinationName() {
    return this.options?.teams.find(team => team.id === this.destination)?.name;
  }

  openAssignment() {
    this.destination = '';
    this.assignmentFailed = false;
    this.assigning = true;
  }

  assign() {
    if (!this.canAssign || !this.targetCount || this.destination === '' || this.saving) return;
    const ids = this.selected.size ? [...this.selected] : undefined;
    this.saving = true;
    this.assignmentFailed = false;
    this.api.assign(this.destination, this.filters, ids).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: ({ assigned }) => {
        this.saving = this.assigning = false;
        this.load();
        this.notice = `${assigned} ${assigned === 1 ? 'registration' : 'registrations'} ${this.destination ? 'assigned to ' + this.destinationName : 'unassigned'}.`;
      },
      error: () => {
        this.saving = false;
        this.assignmentFailed = true;
      },
    });
  }

  location(b: VerificationBusiness) {
    const hierarchy = [b.cityName, b.districtName, b.stateName].filter(Boolean).join(', ');
    return hierarchy || b.location || '—';
  }

  decide(b: AdminBusiness, status: AdminBusiness['status'], note?: string) {
    if (this.saving) return;
    this.saving = true;
    this.decisionErrorId = null;
    this.ops.setBusinessStatus(b.id, status, note).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: () => {
        this.saving = false;
        this.load();
      },
      error: () => {
        this.saving = false;
        this.decisionErrorId = b.id;
      },
    });
  }

  openNeeds(b: AdminBusiness, action: 'NEEDS_CHANGES' | 'REJECTED' = 'NEEDS_CHANGES') {
    this.decisionErrorId = null;
    this.needsId = b.id;
    this.reviewAction = action;
    this.needsNote = this.profileStr(b, 'reviewNote');
  }

  requestChanges(b: AdminBusiness) {
    const note = this.needsNote.trim();
    if (!note) return;
    this.decide(b, this.reviewAction, note);
  }

  asList(v: unknown): string[] {
    return Array.isArray(v) ? v.map((item) => String(item)) : [];
  }

  profileStr(b: AdminBusiness, key: string): string {
    const value = b.hiringProfile?.[key];
    return value == null ? '' : String(value);
  }

  downloadDocument(business: AdminBusiness): void {
    this.documentErrorId = null;
    this.ops.businessVerificationDocument(business.id).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: (file) => {
        const url = URL.createObjectURL(file);
        const link = document.createElement('a');
        const extensions: Record<string, string> = {
          'application/pdf': 'pdf', 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp',
        };
        link.href = url;
        link.download = `verification-${business.id}.${extensions[file.type] ?? 'bin'}`;
        link.click();
        setTimeout(() => URL.revokeObjectURL(url), 1000);
      },
      error: () => this.documentErrorId = business.id,
    });
  }
}
