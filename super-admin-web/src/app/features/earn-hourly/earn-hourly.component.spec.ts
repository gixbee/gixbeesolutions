import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { AuthService } from '../../core/services/auth.service';
import { EarnHourlyComponent } from './earn-hourly.component';

describe('Earn Hourly directory', () => {
  const api = '/api/admin-user-list/earn-hourly';
  const trade = 'AC / appliance repair';
  const worker = {
    id: 'worker-1', name: 'Leena Thomas', profileImageUrl: null, age: 34,
    aadhaarStatus: 'VERIFIED', phoneNumber: '+919000000001',
    jobCount: 2, jobTypes: [trade, 'Electrician'],
    jobs: [
      { name: trade, hourlyRate: 325, status: 'APPROVED', subSkillLabels: ['Refrigerator'] },
      { name: 'Electrician', hourlyRate: 275, status: 'PENDING', subSkillLabels: ['Light'] },
    ],
  };
  const page = { items: [worker], total: 1, page: 1, limit: 25, canViewContact: true };
  let fixture: ComponentFixture<EarnHourlyComponent>;
  let view: EarnHourlyComponent;
  let http: HttpTestingController;
  let root: HTMLElement;
  let canReadUsers: boolean;
  let canReadBookings: boolean;

  beforeEach(() => {
    canReadUsers = true;
    canReadBookings = false;
    TestBed.configureTestingModule({
      imports: [EarnHourlyComponent],
      providers: [
        provideHttpClient(), provideHttpClientTesting(), provideRouter([]),
        { provide: AuthService, useValue: {
          canAccess: (key: string) => key === 'workers' || (key === 'users' && canReadUsers) || (key === 'bookings' && canReadBookings),
        } },
      ],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(EarnHourlyComponent);
    view = fixture.componentInstance;
    root = fixture.nativeElement;
  });

  afterEach(() => http.verify());

  function list(params: Record<string, string> = {}) {
    const req = http.expectOne(r => r.method === 'GET' && r.url === api);
    const actual = Object.fromEntries(req.request.params.keys().map(k => [k, req.request.params.get(k)]));
    expect(actual).toEqual({ page: '1', limit: '25', ...params });
    return req;
  }

  function open() {
    fixture.detectChanges();
    http.expectOne(api + '/job-types').flush([trade, 'Electrician']);
    return list();
  }

  function openProfile() {
    fixture.detectChanges();
    root.querySelector<HTMLButtonElement>('.view-profile')!.click();
    fixture.detectChanges();
    const dialog = root.querySelector('dialog');
    expect(dialog).not.toBeNull();
    return dialog!;
  }

  it('links to the instant job queue only with Bookings access', () => {
    open().flush(page);
    fixture.detectChanges();
    const link = () => root.querySelector('a[href="/bookings?type=INSTANT"]');
    expect(link()).toBeNull();
    canReadBookings = true;
    fixture.detectChanges();
    expect(link()?.textContent).toContain('Manage instant jobs');
  });

  it('combines a trimmed name, server job type and inclusive age bounds and cancels a stale request', () => {
    const stale = open();
    fixture.detectChanges();
    expect(Array.from(root.querySelectorAll('option'), option => option.textContent?.trim())).toContain(trade);
    Object.assign(view.filters, { name: '  Leena  ', jobType: trade, minAge: 0, maxAge: 130 });
    view.apply();
    expect(stale.cancelled).toBeTrue();
    list({ name: 'Leena', jobType: trade, minAge: '0', maxAge: '130' }).flush(page);
    fixture.detectChanges();
    expect(root.textContent).toContain(worker.name);
    expect(root.textContent).toContain('Electrician');
    expect(root.textContent).toContain('34');
  });

  it('keeps the applied query while paging and resets to page one with no filters', () => {
    open().flush(page);
    Object.assign(view.filters, { name: 'Lee', jobType: trade, age: 34, minAge: 18, maxAge: 40 });
    view.ageMode = 'exact';
    view.apply();
    const applied = { name: 'Lee', jobType: trade, age: '34' };
    list(applied).flush({ ...page, total: 26 });
    view.filters.name = 'Another draft';
    view.load(2);
    list({ ...applied, page: '2' }).flush({ ...page, total: 26, page: 2 });
    view.reset();
    list().flush(page);
    expect(view.filters.name).toBe('');
    expect(view.filters.jobType).toBe('');
  });

  it('allows open-ended age ranges and sends only the active age mode', () => {
    open().flush(page);
    Object.assign(view.filters, { age: 55, minAge: 21 });
    view.apply();
    list({ minAge: '21' }).flush(page);
    view.filters.minAge = null;
    view.filters.maxAge = 60;
    view.apply();
    list({ maxAge: '60' }).flush(page);
    view.ageMode = 'exact';
    view.filters.age = null;
    view.filters.name = 'Lee';
    view.apply();
    list({ name: 'Lee' }).flush(page);
  });

  it('rejects reversed ranges and invalid ages before requesting workers', () => {
    open().flush(page);
    Object.assign(view.filters, { minAge: 30, maxAge: 20 });
    view.apply();
    expect(view.validation).toBeTruthy();
    http.expectNone(r => r.url === api);
    view.ageMode = 'exact';
    for (const value of [-1, 25.5, 131]) {
      view.filters.age = value;
      view.apply();
      expect(view.validation).toBeTruthy();
      http.expectNone(r => r.url === api);
    }
  });

  it('recovers when the final page disappears and shows an empty result without a load error', () => {
    open().flush({ ...page, total: 26 });
    view.load(2);
    list({ page: '2' }).flush({ ...page, page: 2, total: 0, items: [] });
    expect(view.loading).toBeTrue();
    list().flush({ ...page, total: 0, items: [] });
    fixture.detectChanges();
    expect(view.page).toBe(1);
    expect(view.failed).toBeFalse();
    expect(view.loading).toBeFalse();
    expect(root.querySelector('.view-profile')).toBeNull();
  });

  it('never renders a restricted phone in the results, profile or links, even if one is returned', () => {
    canReadUsers = false;
    open().flush({ ...page, canViewContact: true,
      items: [{ ...worker, aadhaarStatus: 'UNVERIFIED' }] });
    const dialog = openProfile();
    expect(root.textContent).toContain('Not verified');
    expect(view.selected?.age).toBeNull();
    expect(view.selected?.phoneNumber).toBeNull();
    expect(root.innerHTML).not.toContain(worker.phoneNumber);
    expect(root.querySelector('a[href^="tel:"]')).toBeNull();
    expect(dialog.textContent).toContain('Refrigerator');
    http.expectNone('/api/admin-user-list/' + worker.id);
  });

  it('obeys the server contact flag even if the local session has Users access', () => {
    open().flush({ ...page, canViewContact: false });
    openProfile();
    expect(root.innerHTML).not.toContain(worker.phoneNumber);
    expect(root.querySelector('a[href^="tel:"]')).toBeNull();
  });

  it('offers permitted dialing and shows jobs, subskills and prices without another profile request', () => {
    open().flush(page);
    const dialog = openProfile();
    expect(root.querySelector('a[href^="tel:"]')?.getAttribute('href')).toBe('tel:' + worker.phoneNumber);
    for (const value of [worker.name, trade, 'Electrician', 'Refrigerator', 'Light', '325', '275']) {
      expect(dialog.textContent).toContain(value);
    }
    http.expectNone('/api/admin-user-list/' + worker.id);
  });

  it('retries the job types and list independently after HTTP errors', () => {
    fixture.detectChanges();
    const unavailable = { status: 503, statusText: 'Unavailable' };
    http.expectOne(api + '/job-types').flush(null, unavailable);
    list().flush(null, unavailable);
    fixture.detectChanges();
    expect(view.failed).toBeTrue();
    expect(view.typesFailed).toBeTrue();
    root.querySelector<HTMLButtonElement>('button.retry-types')!.click();
    http.expectOne(api + '/job-types').flush([trade]);
    fixture.detectChanges();
    expect(view.typesFailed).toBeFalse();
    expect(view.failed).toBeTrue();
    root.querySelector<HTMLButtonElement>('button.retry-results')!.click();
    list().flush(page);
    fixture.detectChanges();
    expect(view.failed).toBeFalse();
    expect(root.textContent).toContain(worker.name);
  });
});
