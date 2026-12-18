import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, fakeAsync, TestBed, tick } from '@angular/core/testing';
import { By } from '@angular/platform-browser';
import { AccessAudit, AccessUser, Restriction, UserAccessPage } from '../../core/services/access-control.service';
import { AccessChangeComponent } from './access-change.component';
import { AccessControlComponent } from './access-control.component';

describe('User access control', () => {
  const url = '/api/admin/access-control';
  const id = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
  const path = url + '/users/' + id;
  const block: Restriction = {
    id: 'r', userId: id, scope: 'business', reason: 'spam', type: 'temporary', remarks: 'Private note',
    startsAt: '2026-01-10T02:00:00Z', expiresAt: '2026-01-11T02:00:00Z', adminId: 'reviewer',
  };
  const user: AccessUser = {
    id, name: 'Test User', mobile: null, state: 'Kerala', city: null, district: null, suspended: false, restrictions: [block],
  };
  const audit: AccessAudit = {
    ...block, id: 'audit1', restrictionId: block.id, createdAt: block.startsAt,
    action: 'block', previousStatus: 'enabled', newStatus: 'blocked',
  };
  const users: UserAccessPage = {
    total: 21, page: 1, limit: 20, items: [user],
    stats: { total: 21, active: 21, restricted: 1, suspended: 0,
      modules: { business: 1, instant_help: 0, earn_hourly: 0, hire_service: 0, find_job: 0 } },
    recentBlocks: [audit], recentRestores: [], expiring: [block],
  };
  let http: HttpTestingController;
  let fixture: ComponentFixture<AccessControlComponent>;
  let page: AccessControlComponent;
  let host: HTMLElement;

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [AccessControlComponent],
      providers: [provideHttpClient(), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(AccessControlComponent);
    page = fixture.componentInstance;
    host = fixture.nativeElement;
    fixture.detectChanges();
    http.expectOne(url + '/users?page=1&limit=20').flush(users);
    fixture.detectChanges();
  });
  afterEach(() => http.verify());

  function manage(data = user) {
    host.querySelector<HTMLButtonElement>('.gx-record-actions button')!.click();
    http.expectOne(path).flush(data);
    fixture.detectChanges();
  }

  function dialog() {
    fixture.detectChanges();
    return fixture.debugElement.query(By.directive(AccessChangeComponent)).componentInstance as AccessChangeComponent;
  }

  it('combines profile, location, access and date filters, cancels stale searches and keeps paging tied to the last search', () => {
    page.filters = { state: ' Kerala ', name: 'Test', mobile: '987', city: 'Kollam', district: 'Kollam', userId: id,
      status: 'active', module: 'business', reason: 'spam', type: 'temporary', from: '2026-01-10', to: '2026-01-11' };
    page.apply();
    const first = http.expectOne(r => r.url === url + '/users');
    expect(first.request.params.get('state')).toBe('Kerala');
    expect(first.request.params.get('module')).toBe('business');
    expect(first.request.params.get('userId')).toBe(id);
    expect(first.request.params.get('type')).toBe('temporary');
    expect(first.request.params.get('from')).toBe('2026-01-10');
    page.filters.name = 'Unsaved edit';
    page.turn(2);
    expect(first.cancelled).toBeTrue();
    const next = http.expectOne(r => r.url === url + '/users' && r.params.get('page') === '2');
    expect(next.request.params.get('name')).toBe('Test');
    next.flush({ ...users, page: 2 });
    page.filters.to = '2025-12-03';
    page.apply();
    expect(page.validation).toContain('start date');
    http.expectNone(r => r.url === url + '/users');
  });

  it('allows multi-module blocks only with a reason and valid duration, then refreshes the selected user and counts', () => {
    manage();
    expect(host.querySelectorAll('[role="switch"]').length).toBe(5);
    expect(host.querySelector('.profile')?.textContent).toContain('Private note');
    host.querySelector<HTMLButtonElement>('[aria-label="Instant Help access"]')!.click();
    const form = dialog();
    form.submit();
    http.expectNone(path);
    form.reason = 'policy';
    form.duration = 0;
    form.submit();
    http.expectNone(path);
    form.duration = 120;
    form.toggle('find_job');
    form.remarks = ' Review case ';
    form.submit();
    form.submit();
    const post = http.expectOne(path);
    expect(post.request.method).toBe('POST');
    expect(post.request.body).toEqual({ action: 'block', type: 'temporary', durationMinutes: 120,
      scopes: ['instant_help','find_job'], reason: 'policy', remarks: 'Review case' });
    post.flush({ ok: true });
    http.expectOne(url + '/users?page=1&limit=20').flush(users);
    http.expectOne(path).flush({ ...user, restrictions: [block, { ...block, id: 'r2', scope: 'instant_help' }] });
    fixture.detectChanges();
    expect(host.querySelector('dialog')).toBeNull();
    expect(host.querySelector('[aria-label="Instant Help access"]')?.getAttribute('aria-checked')).toBe('false');
  });

  it('keeps suspension exclusive, omits duration on permanent actions and preserves the current state on failure', () => {
    manage();
    page.change(user, 'block', 'business');
    const form = dialog();
    form.account = true;
    form.reason = 'reported';
    form.type = 'permanent';
    form.submit();
    const post = http.expectOne(path);
    expect(post.request.body).toEqual({ action: 'block', scopes: ['account'], type: 'permanent', reason: 'reported' });
    post.flush({}, { status: 403, statusText: 'Forbidden' });
    fixture.detectChanges();
    expect(page.selected?.suspended).toBeFalse();
    expect(host.querySelector('dialog')?.textContent).toContain('permission');
    form.close();
    fixture.detectChanges();
    expect(host.querySelector('dialog')).toBeNull();
  });

  it('restores one scope without clearing overlapping account or other module restrictions', () => {
    manage({ ...user, suspended: true, restrictions: [block, { ...block, id: 'r2', scope: 'account' }] });
    host.querySelector<HTMLButtonElement>('[aria-label="List My Business access"]')!.click();
    const form = dialog();
    expect(host.querySelector('dialog')?.textContent).toContain('remain suspended');
    form.remarks = 'Reviewed';
    form.submit();
    const post = http.expectOne(path);
    expect(post.request.body).toEqual({ action: 'restore', scopes: ['business'], remarks: 'Reviewed' });
    post.flush({ ok: true });
    http.expectOne(url + '/users?page=1&limit=20').flush(users);
    http.expectOne(path).flush({ ...user, suspended: true, restrictions: [{ ...block, scope: 'account' }] });
    fixture.detectChanges();
    expect(host.querySelector('.profile')?.textContent).toContain('Restore Account');
    expect(host.querySelector('[aria-label="List My Business access"]')?.getAttribute('aria-checked')).toBe('true');
  });

  it('shows the restriction log, expiry and a user-specific audit history without retaining older search criteria', () => {
    page.open('Restrictions Log');
    http.expectOne(url + '/users?page=1&limit=20').flush(users);
    http.expectOne(url + '/audit?page=1&limit=20&action=block').flush({ total: 1, page: 1, limit: 20, items: [audit] });
    fixture.detectChanges();
    expect(host.textContent).toContain('Expiring in 24 hours');
    expect(host.textContent).toContain('Private note');
    page.open('Audit History', id);
    http.expectOne(url + '/audit?page=1&limit=20&userId=' + id).flush({
      total: 1, page: 1, limit: 20, items: [{ ...audit, action: 'expire', adminId: null, previousStatus: 'blocked', newStatus: 'enabled' }],
    });
    fixture.detectChanges();
    expect(host.querySelector('tbody')?.textContent).toContain('Expired');
    expect(host.querySelector('tbody')?.textContent).toContain('Blocked → Enabled');
    expect(host.querySelector('tbody')?.textContent).toContain('System');
  });

  it('refreshes the directory and selected account once at expiry without losing a pending draft', fakeAsync(() => {
    const expiresAt = new Date(Date.now() + 1000).toISOString();
    manage({ ...user, restrictions: [{ ...block, expiresAt }] });
    page.change(page.selected!, 'block', 'find_job');
    const form = dialog();
    form.remarks = 'Draft note';
    tick(1251);
    const cleared = { ...user, restrictions: [] };
    http.expectOne(url + '/users?page=1&limit=20').flush({ ...users, items: [cleared] });
    http.expectOne(path).flush(cleared);
    fixture.detectChanges();
    expect(page.selected?.restrictions).toEqual([]);
    expect(dialog()).toBe(form);
    expect(form.remarks).toBe('Draft note');
    tick(10000);
    http.expectNone(path);
  }));

  it('fits the profile, filters, missing location and long IDs on narrow and wide screens', () => {
    page.advanced = true;
    manage({ ...user, name: 'A'.repeat(90) });
    for (const width of [296, 700, 1200, 1500]) {
      host.style.width = width + 'px';
      expect(host.scrollWidth).withContext('width ' + width).toBeLessThanOrEqual(width);
    }
  });
});
