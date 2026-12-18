import { CommonModule } from '@angular/common';
import { afterNextRender, Component, DestroyRef, ElementRef, inject, Injector, OnInit, viewChild } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { Subscription } from 'rxjs';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import {
  AccessAudit, AccessControlService, AccessFilters, accessModules, AccessPage, accessReasons,
  AccessUser, ModuleKey, reasonLabel, Restriction, Scope, scopeLabel, UserAccessPage,
} from '../../core/services/access-control.service';
import { AccessChangeComponent, ChangeDraft } from './access-change.component';

type Tab = 'Users' | 'Restrictions Log' | 'Audit History';
const emptyFilters = (): AccessFilters => ({ module: '', type: '', reason: '', status: '', action: '' });

@Component({
  selector: 'app-access-control',
  standalone: true,
  imports: [CommonModule, FormsModule, AccessChangeComponent],
  templateUrl: './access-control.component.html',
  styleUrl: './access-control.component.css',
})
export class AccessControlComponent implements OnInit {
  private readonly api = inject(AccessControlService);
  private readonly destroy = inject(DestroyRef);
  private readonly injector = inject(Injector);
  private readonly profile = viewChild<ElementRef<HTMLElement>>('profile');
  private listRequest?: Subscription;
  private auditRequest?: Subscription;
  private detailRequest?: Subscription;
  private expiryTimer?: ReturnType<typeof setTimeout>;
  private applied: AccessFilters = {};
  readonly modules = accessModules;
  readonly reasons = accessReasons;
  readonly reasonLabel = reasonLabel;
  readonly scopeLabel = scopeLabel;
  readonly tabs: Tab[] = ['Users', 'Restrictions Log', 'Audit History'];
  readonly actions = { block: 'Blocked', restore: 'Restored', expire: 'Expired' };
  readonly avatar = adminMediaUrl;
  tab: Tab = 'Users';
  filters = emptyFilters();
  advanced = false;
  validation = '';
  users?: UserAccessPage;
  audit?: AccessPage<AccessAudit>;
  userError = false;
  auditError = false;
  detailError = false;
  selectedId = '';
  selected?: AccessUser;
  draft?: ChangeDraft;
  notice = '';

  ngOnInit() {
    this.destroy.onDestroy(() => clearTimeout(this.expiryTimer));
    this.load(1);
  }

  get page() { return this.tab === 'Users' ? this.users : this.audit; }

  open(tab: Tab, userId?: string) {
    this.tab = tab;
    this.advanced = !!userId;
    this.filters = { ...emptyFilters(), userId };
    this.apply();
  }

  apply() {
    const { userId, from, to } = this.filters;
    if (userId?.trim() && !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(userId.trim())) {
      this.validation = 'Enter a complete user ID or use the search box.';
      return;
    }
    if (from && to && from > to) {
      this.validation = 'The start date must be on or before the end date.';
      return;
    }
    this.validation = this.notice = '';
    this.applied = { ...this.filters };
    this.closeProfile();
    this.load(1);
  }

  refresh() {
    this.load(this.page?.page ?? 1);
    if (this.selectedId) this.manage(this.selectedId, false);
  }

  // One wake-up for the earliest visible expiry, including a selected user
  // who no longer matches the filters. Long blocks can exceed the timer limit.
  private scheduleExpiry() {
    clearTimeout(this.expiryTimer);
    if (this.tab !== 'Users') return;
    const now = Date.now();
    let next = Infinity;
    for (const user of [...(this.users?.items ?? []), this.selected]) {
      for (const rule of user?.restrictions ?? []) {
        const end = rule.expiresAt ? Date.parse(rule.expiresAt) : 0;
        if (end > now) next = Math.min(next, end);
      }
    }
    if (!Number.isFinite(next)) return;
    this.expiryTimer = setTimeout(() => {
      if (Date.now() >= next) this.refresh();
      else this.scheduleExpiry();
    }, Math.min(next - now + 250, 2_147_483_647));
  }

  load(page: number) {
    this.listRequest?.unsubscribe();
    this.auditRequest?.unsubscribe();
    this.users = this.audit = undefined;
    this.scheduleExpiry();
    this.userError = this.auditError = false;
    if (this.tab !== 'Audit History') {
      this.listRequest = this.api.users(this.applied, this.tab === 'Users' ? page : 1)
        .pipe(takeUntilDestroyed(this.destroy)).subscribe({
          next: users => {
            const last = Math.max(1, Math.ceil(users.total / users.limit));
            if (this.tab === 'Users' && page > last) this.load(last);
            else {
              this.users = users;
              this.scheduleExpiry();
            }
          },
          error: () => this.userError = true,
        });
    }
    if (this.tab !== 'Users') {
      const filters: AccessFilters = this.tab === 'Restrictions Log' ? { ...this.applied, action: 'block' } : this.applied;
      this.auditRequest = this.api.audit(filters, page).pipe(takeUntilDestroyed(this.destroy)).subscribe({
        next: audit => this.audit = audit,
        error: () => this.auditError = true,
      });
    }
  }

  turn(page: number) {
    this.closeProfile();
    this.load(page);
  }

  manage(id: string, focus = true) {
    if (this.tab !== 'Users') this.open('Users', id);
    if (focus) this.closeProfile();
    else this.detailRequest?.unsubscribe();
    this.detailError = false;
    this.selectedId = id;
    this.detailRequest = this.api.detail(id).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: user => {
        this.selected = user;
        if (this.draft?.user.id === id) this.draft.user = user;
        this.scheduleExpiry();
      },
      error: () => {
        this.detailError = true;
        this.selected = undefined;
      },
    });
    if (focus) {
      afterNextRender(() => this.profile()?.nativeElement.focus(), { injector: this.injector });
    }
  }

  closeProfile() {
    this.detailRequest?.unsubscribe();
    this.selectedId = '';
    this.selected = this.draft = undefined;
    this.detailError = false;
    this.scheduleExpiry();
  }

  location(user: AccessUser) {
    return [user.city, user.district, user.state].filter(Boolean).join(', ') || 'Location unavailable';
  }

  blocked(user: AccessUser, key: ModuleKey) {
    return user.restrictions.some(rule => rule.scope === key);
  }

  rules(user: AccessUser, scope: Scope) {
    return user.restrictions.filter(rule => rule.scope === scope);
  }

  change(user: AccessUser, action: 'block' | 'restore', scope?: Scope) {
    this.notice = '';
    this.draft = { user, action, scope };
  }

  changed(message: string) {
    this.draft = undefined;
    this.notice = message;
    this.refresh();
  }

  activitySections(page: UserAccessPage): { label: string; entries: Restriction[]; date: (row: Restriction) => string | null }[] {
    return [
      { label: 'Recently blocked', entries: page.recentBlocks, date: row => row.startsAt },
      { label: 'Recently restored', entries: page.recentRestores, date: row => (row as AccessAudit).createdAt },
      { label: 'Expiring in 24 hours', entries: page.expiring, date: row => row.expiresAt },
    ];
  }
}
