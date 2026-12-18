import { ComponentFixture, TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ActivatedRoute, convertToParamMap, provideRouter } from '@angular/router';
import { of } from 'rxjs';
import { AuthService } from '../../core/services/auth.service';
import { BookingsComponent } from './bookings.component';

describe('Booking monitor', () => {
  it('ignores superseded responses, displays assignment and dispute, and pages the selected status', () => {
    TestBed.configureTestingModule({
      imports: [BookingsComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])]
    });
    const http = TestBed.inject(HttpTestingController);
    const fixture = TestBed.createComponent(BookingsComponent);
    fixture.detectChanges();
    const initial = http.expectOne(r => r.url === '/api/bookings/admin/all');
    const element: HTMLElement = fixture.nativeElement;
    expect(element.textContent).toContain('Loading bookings');
    expect(element.textContent).not.toContain('No bookings');
    const view = fixture.componentInstance;
    view.filter = 'ACCEPTED,ARRIVED,ACTIVE';
    view.load(1);
    expect(initial.cancelled).toBeTrue();
    http.expectOne(r => r.params.get('status') === view.filter && r.params.get('page') === '1').flush({
      data: [{ id: 'test', status: 'ACCEPTED', customer: {name: 'Customer A'},
        operator: {name: 'Worker B'}, disputedAt: '2026-12-01T00:00:00Z' }],
      page: 1, limit: 50, hasMore: true
    });
    fixture.detectChanges();
    expect(element.textContent).toContain('Customer A');
    expect(element.textContent).toContain('Worker B');
    expect(element.textContent).toContain('disputed');
    expect(element.textContent).not.toContain('broadcasting');
    element.querySelectorAll('button')[2].click();
    http.expectOne(r => r.params.get('status') === view.filter && r.params.get('page') === '2')
      .flush({}, {status: 503, statusText: 'Unavailable'});
    fixture.detectChanges();
    expect(element.textContent).toContain('Could not load bookings');
    expect(element.textContent).not.toContain('No bookings');
    http.verify();
  });
});

describe('Instant job operations', () => {
  const listUrl = '/api/bookings/admin/all';
  const jobUrl = '/api/bookings/admin/instant/b-1';
  const worker = {
    id: 'w-1', name: 'Anu', bio: 'Home electrical repairs', completedJobs: 17, rating: 4.6,
    aadhaarStatus: 'VERIFIED', phoneNumber: '+919000000002', distanceKm: 3, serviceRadiusKm: 8,
    languages: ['Malayalam'], jobTypes: ['Electrician'], skills: ['Wiring'], preferredLocations: ['Kollam'],
  };
  const job = {
    id: 'b-1', type: 'INSTANT', skill: 'Electrician', status: 'REQUESTED', version: 7,
    customer: { name: 'Jose', phoneNumber: '+919000000001' }, subSkills: ['Fan'],
    onSiteContact: { name: 'Mohan', relation: 'Friend', phone: '+919000000003' },
    description: 'Fan is noisy', preferredLanguages: ['Malayalam'], serviceLocation: 'Market Road',
    createdAt: '2026-12-14T08:10:00Z', scheduledAt: '2026-12-16T10:00:00Z',
    canAssign: true, canCancel: true, history: [],
  };
  const assigned = {
    ...job, status: 'ACCEPTED', version: 8, operatorId: worker.id, worker, operator: worker,
    history: [{ action: 'ASSIGNED', actor: 'Operator 1', workerName: worker.name,
      fromStatus: 'REQUESTED', toStatus: 'ACCEPTED', reason: 'Customer requested', createdAt: job.createdAt }],
  };
  let fixture: ComponentFixture<BookingsComponent>;
  let root: HTMLElement;
  let http: HttpTestingController;
  let pages: string[];

  beforeEach(() => {
    pages = ['bookings', 'workers', 'users'];
    TestBed.configureTestingModule({
      imports: [BookingsComponent],
      providers: [
        provideHttpClient(), provideHttpClientTesting(), provideRouter([]),
        { provide: ActivatedRoute, useValue: { queryParamMap: of(convertToParamMap({ type: 'INSTANT' })) } },
        { provide: AuthService, useValue: { canAccess: (page: string) => pages.includes(page) } },
      ],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(BookingsComponent);
    root = fixture.nativeElement;
    fixture.detectChanges();
  });

  afterEach(() => http.verify());

  function click(selector: string) {
    root.querySelector<HTMLButtonElement>(selector)!.click();
    fixture.detectChanges();
  }

  function list() {
    return http.expectOne(r => r.url === listUrl && r.params.get('type') === 'INSTANT');
  }

  function open(detail: object = job) {
    list().flush({ data: [job, { ...job, id: 'scheduled', type: 'SCHEDULED' }] });
    fixture.detectChanges();
    expect(root.querySelectorAll('.view-job').length).toBe(1);
    click('.view-job');
    http.expectOne({ method: 'GET', url: jobUrl }).flush(detail);
    fixture.detectChanges();
  }

  function candidates(name = '', page = 1) {
    return http.expectOne(r => r.url === jobUrl + '/workers' && r.method === 'GET'
      && (r.params.get('q') ?? '') === name && r.params.get('page') === String(page) && r.params.get('limit') === '10');
  }

  async function type(selector: string, value: string) {
    // NgForm registers a newly rendered control in the next microtask.
    await fixture.whenStable();
    const input = root.querySelector<HTMLInputElement>(selector)!;
    input.value = value;
    input.dispatchEvent(new Event('input'));
    fixture.detectChanges();
  }

  function choose(candidate = worker) {
    click('.find-worker');
    candidates().flush({ items: [candidate], page: 1, limit: 10, total: 1 });
    fixture.detectChanges();
    click('.choose');
  }

  function refreshed(updated: object) {
    http.expectOne(jobUrl).flush(updated);
    list().flush({ data: [updated] });
    fixture.detectChanges();
  }

  it('displays instant job requirements, service time, location, profile and assignment history', () => {
    open(assigned);
    const dialog = root.querySelector('dialog')!;
    for (const text of ['Market Road', 'Jose', 'Malayalam', 'Fan is noisy', '16 Dec 2026',
      'Anu', 'Electrician', 'Wiring', 'Kollam', 'Home electrical repairs', 'Aadhaar verified',
      'Operator 1', 'Customer requested', 'Reassign worker']) {
      expect(dialog.textContent).toContain(text);
    }
    expect(dialog.textContent).toContain('Mohan');
    expect(dialog.querySelectorAll('a[href^="tel:"]').length).toBe(3);
  });

  it('limits worker search and contact to the permitted pages and follows server action flags', () => {
    pages = ['bookings'];
    open({ ...assigned, canCancel: false });
    expect(root.querySelector('.find-worker')).toBeNull();
    expect(root.querySelector('.cancel-job')).toBeNull();
    expect(root.querySelector('.worker')).toBeNull();
    expect(root.innerHTML).not.toContain(worker.phoneNumber);
    expect(root.innerHTML).not.toContain(job.customer.phoneNumber);
    expect(root.innerHTML).not.toContain(job.onSiteContact.phone);
    expect(root.textContent).not.toContain(job.onSiteContact.name);
  });

  it('cancels superseded searches, pages the submitted worker name, and stops after closing', async () => {
    open();
    click('.find-worker');
    const stale = candidates();
    await type('input[name="worker"]', '  Anu  ');
    click('form[role="search"] button');
    expect(stale.cancelled).toBeTrue();
    candidates('Anu').flush({ items: [worker], page: 1, limit: 10, total: 11 });
    fixture.detectChanges();
    expect(root.textContent).toContain('3 km away');
    await type('input[name="worker"]', 'unsent');
    click('dialog nav button:last-child');
    const pending = candidates('Anu', 2);
    click('dialog .btn-close');
    expect(pending.cancelled).toBeTrue();
    expect(root.querySelector('dialog')).toBeNull();
  });

  it('requires a reason, submits once, and reloads both job details and queue on assignment', async () => {
    open();
    choose();
    await type('textarea', '   ');
    expect(root.querySelector<HTMLButtonElement>('.confirm')!.disabled).toBeTrue();
    await type('textarea', '  Customer requested  ');
    click('.confirm');
    const req = http.expectOne({ method: 'POST', url: jobUrl + '/assign' });
    expect(req.request.body).toEqual({ workerId: worker.id, version: job.version, reason: 'Customer requested' });
    expect(root.querySelector<HTMLButtonElement>('.confirm')!.disabled).toBeTrue();
    click('.confirm');
    http.expectNone(jobUrl + '/assign');
    req.flush({ status: 'ACCEPTED' });
    refreshed(assigned);
    expect(root.textContent).toContain('Worker assigned.');
    expect(root.textContent).toContain('Reassign worker');
    expect(root.querySelector('tbody')?.textContent).toContain('Anu');
  });

  it('discards a stale reassignment on conflict and respects a newly locked job', async () => {
    open(assigned);
    choose({ ...worker, id: 'w-2', name: 'Kiran' });
    expect(root.textContent).toContain('Confirm reassignment');
    await type('textarea', 'New shift');
    click('.confirm');
    const req = http.expectOne({ method: 'POST', url: jobUrl + '/assign' });
    expect(req.request.body).toEqual({ workerId: 'w-2', version: assigned.version, reason: 'New shift' });
    req.flush({}, { status: 409, statusText: 'Conflict' });
    refreshed({ ...assigned, canAssign: false, canCancel: false, status: 'ACTIVE' });
    expect(root.querySelector('dialog [role="alert"]')?.textContent).toContain('changed');
    expect(root.querySelector('.find-worker')).toBeNull();
    expect(root.querySelector('.cancel-job')).toBeNull();
    expect(root.textContent).not.toContain('Kiran');
  });

  it('does not cancel without confirmation and shows the recorded cancellation on success', async () => {
    open(assigned);
    click('.cancel-job');
    click('form button[type="button"]');
    http.expectNone(jobUrl + '/cancel');
    click('.cancel-job');
    await type('textarea', 'Customer unavailable');
    click('.confirm');
    const req = http.expectOne({ method: 'POST', url: jobUrl + '/cancel' });
    expect(req.request.body).toEqual({ version: assigned.version, reason: 'Customer unavailable' });
    req.flush({ status: 'CANCELLED' });
    refreshed({ ...assigned, canAssign: false, canCancel: false, status: 'CANCELLED', cancellationReason: 'Customer unavailable' });
    expect(root.textContent).toContain('Customer unavailable');
    expect(root.querySelector('tbody')?.textContent).toContain('CANCELLED');
    expect(root.querySelector('.cancel-job')).toBeNull();
  });
});
