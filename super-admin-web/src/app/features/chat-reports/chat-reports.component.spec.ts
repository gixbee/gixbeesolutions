import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed, fakeAsync, tick } from '@angular/core/testing';
import { ActivatedRouteSnapshot, Router, RouterStateSnapshot, provideRouter } from '@angular/router';
import { routes } from '../../app.routes';
import { pageGuard } from '../../core/guards/page.guard';
import { AuthService } from '../../core/services/auth.service';
import { ChatReportsComponent } from './chat-reports.component';

describe('Job chat reports', () => {
  const endpoint = '/api/messages/admin/chat-reports';
  const report = {
    id: 'report', reason: 'SPAM', createdAt: '2026-12-29T08:15:00Z',
    reporter: 'Candidate', position: 'Driver', status: 'OPEN',
  } as const;
  const deadline = { now: '2026-12-29T08:16:00Z', deleteAt: '2026-12-29T08:16:01Z' };
  let http: HttpTestingController;
  let superAdmin: boolean;

  beforeEach(() => {
    superAdmin = false;
    TestBed.configureTestingModule({
      imports: [ChatReportsComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(),
        { provide: AuthService, useValue: { isSuperAdmin: () => superAdmin } }],
    });
    http = TestBed.inject(HttpTestingController);
  });
  afterEach(() => http.verify());

  function open(extra: object = {}) {
    const fixture = TestBed.createComponent(ChatReportsComponent);
    fixture.detectChanges();
    const queue = http.expectOne(endpoint + '?closed=false&offset=0');
    expect(queue.request.method).toBe('GET');
    queue.flush({ items: [report], hasMore: false });
    fixture.componentInstance.open(report);
    const review = http.expectOne(endpoint + '/report');
    expect(review.request.body).toEqual({ action: 'VIEW' });
    review.flush({ ...deadline, events: [], status: 'OPEN', ...extra });
    fixture.detectChanges();
    return fixture;
  }

  it('requires an explicit request for messages and clears them at the server deadline', fakeAsync(() => {
    spyOnProperty(document, 'hidden', 'get').and.returnValue(false);
    const fixture = open();
    const page = fixture.componentInstance;
    http.expectNone(endpoint + '/report');
    expect(fixture.nativeElement.textContent).not.toContain('Legal preservation');
    page.showMessages();
    const read = http.expectOne(endpoint + '/report');
    expect(read.request.body).toEqual({ action: 'MESSAGES', offset: 0 });
    read.flush({ ...deadline, items: [{ body: 'reported text', at: deadline.now, sender: 'Employer' }] });
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('reported text');
    tick(1001);
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).not.toContain('reported text');
    expect(page.messages).toBeUndefined();
    page.showMessages();
    http.expectNone(endpoint + '/report');
    fixture.destroy();
  }));

  it('never opens an expired chat, even for a super admin with an active preservation order', () => {
    superAdmin = true;
    const fixture = open({ now: deadline.deleteAt, hold: { id: 'order', until: '2027-05-20T08:15:00Z' } });
    fixture.componentInstance.showMessages();
    http.expectNone(endpoint + '/report');
    expect(fixture.nativeElement.textContent).toContain('Messages are unavailable');
    expect(fixture.nativeElement.textContent).toContain('Release order');
    fixture.destroy();
  });

  it('cancels a pending transcript read when the tab is hidden and requires a fresh request', () => {
    const fixture = open({ deleteAt: '2027-01-01T00:00:00Z' });
    const page = fixture.componentInstance;
    page.showMessages();
    const pending = http.expectOne(endpoint + '/report');
    document.dispatchEvent(new Event('visibilitychange'));
    expect(pending.cancelled).toBeTrue();
    expect(page.busy).toBeFalse();
    expect(page.messages).toBeUndefined();
    document.dispatchEvent(new Event('visibilitychange'));
    http.expectNone(endpoint + '/report');
    page.showMessages();
    http.expectOne(endpoint + '/report').flush({ ...deadline, items: [], hasMore: false });
    fixture.destroy();
  });

  it('stops a pending transcript read at expiry without interrupting a decision', fakeAsync(() => {
    const fixture = open();
    const page = fixture.componentInstance;
    page.showMessages();
    const pending = http.expectOne(endpoint + '/report');
    tick(1001);
    expect(pending.cancelled).toBeTrue();
    expect(page.expired).toBeTrue();
    page.note = 'Reviewed the report.';
    page.decide('RESOLVED');
    const save = http.expectOne(endpoint + '/report');
    document.dispatchEvent(new Event('visibilitychange'));
    expect(save.cancelled).toBeFalse();
    expect(page.busy).toBeTrue();
    save.flush({});
    http.expectOne(endpoint + '?closed=false&offset=0').flush({ items: [], hasMore: false });
    fixture.destroy();
  }));

  it('requires a reason and future deadline before submitting a preservation order', () => {
    superAdmin = true;
    const fixture = open({ deleteAt: '2027-01-01T00:00:00Z' });
    const page = fixture.componentInstance;
    page.reference = 'Order 123';
    page.end = '2001-01-01T00:00';
    page.reason = 'Legal request';
    page.changeHold();
    expect(page.error).toContain('future');
    page.end = '2099-01-01T00:00';
    page.reason = '  ';
    page.changeHold();
    http.expectNone(endpoint + '/report');
    page.reason = 'Legal request';
    spyOn(window, 'confirm').and.returnValue(true);
    page.changeHold();
    const order = http.expectOne(endpoint + '/report');
    expect(order.request.body).toEqual({
      action: 'PRESERVE', reference: page.reference, reason: page.reason, until: new Date(page.end).toISOString(),
    });
    order.flush({});
    http.expectOne(endpoint + '?closed=false&offset=0').flush({ items: [report], hasMore: false });
    expect(page.review).toBeUndefined();
    fixture.destroy();
  });

  it('requires a decision note and preserves it on a conflicting review', () => {
    const fixture = open({ deleteAt: '2027-01-01T00:00:00Z' });
    const page = fixture.componentInstance;
    page.decide('DISMISSED');
    http.expectNone(endpoint + '/report');
    page.note = 'Already addressed';
    page.decide('RESOLVED');
    const decision = http.expectOne(endpoint + '/report');
    expect(decision.request.body).toEqual({ action: 'RESOLVED', note: page.note });
    decision.flush({ message: 'Review closed' }, { status: 409, statusText: 'Conflict' });
    expect(page.error).toEqual('Review closed');
    expect(page.note).toEqual('Already addressed');
    fixture.destroy();
  });
});

describe('Chat review access', () => {
  it('requires sign-in and a dedicated review permission or super-admin role', () => {
    TestBed.configureTestingModule({
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])],
    });
    const auth = TestBed.inject(AuthService);
    const router = TestBed.inject(Router);
    const route = routes.find(r => r.path === '')!.children!.find(r => r.path === 'chat-reports')!;
    expect(route.canActivate).toContain(pageGuard);
    expect(route.data?.['page']).toBe('chat-reports');
    const check = () => TestBed.runInInjectionContext(() =>
      pageGuard({ data: route.data } as ActivatedRouteSnapshot, {} as RouterStateSnapshot));
    const login = spyOn(router, 'navigate').and.resolveTo(true);
    const denied = spyOn(router, 'navigateByUrl').and.resolveTo(true);
    const token = spyOn(auth, 'hasToken').and.returnValue(false);
    const session = { accessToken: 'test', displayName: 'Reviewer', username: 'reviewer' };
    const current = spyOn(auth, 'getSession').and.returnValue({
      ...session, staffRole: 'OPERATOR', pages: ['users', 'disputes'],
    });
    expect(check()).toBeFalse();
    expect(login).toHaveBeenCalledWith(['/login']);
    token.and.returnValue(true);
    expect(check()).toBeFalse();
    expect(denied).toHaveBeenCalledWith('/users');
    current.and.returnValue({ ...session, staffRole: 'OPERATOR', pages: ['chat-reports'] });
    expect(check()).toBeTrue();
    expect(auth.homeRoute()).toBe('/chat-reports');
    expect(auth.isSuperAdmin()).toBeFalse();
    current.and.returnValue({ ...session, staffRole: 'SUPER_ADMIN', pages: [] });
    expect(check()).toBeTrue();
  });
});
