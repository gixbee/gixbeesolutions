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
    jobCount: 2, jobTypes: [trade, 'Electrician'], profileActive: true,
    jobs: [
      { name: trade, hourlyRate: 325, status: 'APPROVED', subSkillLabels: ['Refrigerator'], enabled: true },
      { name: 'Electrician', hourlyRate: 275, status: 'PENDING', subSkillLabels: ['Light'], enabled: false },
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

  function openProfile(updatedRate?: number) {
    fixture.detectChanges();
    root.querySelector<HTMLButtonElement>('.view-profile')!.click();
    fixture.detectChanges();
    const dialog = root.querySelector('dialog');
    expect(dialog).not.toBeNull();
    const fresh = http.expectOne(r => r.method === 'GET' && r.url === api);
    const items = updatedRate == null ? view.items : [{
      ...worker, jobs: [{ ...worker.jobs[0], hourlyRate: updatedRate }, worker.jobs[1]],
    }];
    fresh.flush({ ...page, canViewContact: view.canViewContact, items });
    fixture.detectChanges();
    expect(root.querySelector('dialog')).toBe(dialog);
    return dialog!;
  }

  const jobsUrl = api + '/worker-1/jobs';
  function access(name: string) {
    return root.querySelector<HTMLButtonElement>(`button[role="switch"][aria-label="${name} job access"]`)!;
  }

  function click(label: string) {
    Array.from(root.querySelectorAll('button')).find(b => b.textContent?.trim() === label)!.click();
    fixture.detectChanges();
  }

  function statusBadges() {
    return Array.from(root.querySelectorAll('.gx-records .worker-status'), badge => badge.textContent?.trim());
  }

  it('refreshes the edited job rate in the directory and open profile without changing job access', () => {
    open().flush(page);
    const profile = openProfile(385);
    const rate = (selector: string) =>
      Array.from(root.querySelectorAll(selector), el => el.textContent?.trim());
    const check = (first: string) => {
      expect(rate('.job-rates strong')).toEqual([first, '₹275/hr']);
      expect(rate('dialog .rate')).toEqual([first, '₹275/hr']);
      expect(access(trade).getAttribute('aria-checked')).toBe('true');
      expect(access('Electrician').getAttribute('aria-checked')).toBe('false');
      expect(statusBadges()).toEqual(['Some Jobs Disabled']);
    };
    const updated = (hourlyRate: number) => ({
      ...page, items: [{ ...worker, jobs: [{ ...worker.jobs[0], hourlyRate }, worker.jobs[1]] }],
    });
    check('₹385/hr');
    spyOnProperty(document, 'hidden').and.returnValue(false);
    document.dispatchEvent(new Event('visibilitychange'));
    fixture.detectChanges();
    expect(root.querySelector('dialog')).toBe(profile);
    list().flush(updated(400));
    fixture.detectChanges();
    check('₹400/hr');
    root.querySelector<HTMLButtonElement>('[aria-label="Refresh jobs and rates"]')!.click();
    list().flush(updated(170));
    fixture.detectChanges();
    check('₹170/hr');
    click('Disable All');
    document.dispatchEvent(new Event('visibilitychange'));
    http.expectNone(r => r.url === api);
    click('Cancel');
    check('₹170/hr');
  });

  it('ignores stale profile data if an admin changes access during a refresh', () => {
    open().flush(page);
    openProfile();
    view.refreshProfile();
    view.refreshProfile();
    const stale = list();
    access(trade).click();
    http.expectOne(jobsUrl).flush({ jobs: worker.jobs.map(job => ({ ...job, enabled: false })) });
    stale.flush(page);
    fixture.detectChanges();
    expect(access(trade).getAttribute('aria-checked')).toBe('false');
    expect(statusBadges()).toEqual(['All Jobs Disabled']);
    view.refreshProfile();
    list().flush(null, { status: 503, statusText: 'Unavailable' });
    fixture.detectChanges();
    expect(root.textContent).toContain('Jobs and rates may be out of date');
    expect(access(trade).disabled).toBeFalse();
  });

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

  it('offers a single worker status, combines it with the other filters and resets to All', async () => {
    open().flush(page);
    fixture.detectChanges();
    await fixture.whenStable();
    const choices = Array.from(root.querySelectorAll<HTMLInputElement>('input[type="radio"][name="workerStatus"]'));
    const checked = () => choices.filter(choice => choice.checked).map(choice => choice.value);
    expect(choices.map(choice => choice.labels?.[0].textContent?.trim())).toEqual([
      'All', jasmine.stringMatching(/^Normal/), jasmine.stringMatching(/^Disabled/),
    ]);
    expect(checked()).toEqual(['all']);
    Object.assign(view.filters, { name: 'Lee', jobType: trade, age: 34, minAge: 18, maxAge: 40 });
    view.ageMode = 'exact';
    const filters = { name: 'Lee', jobType: trade, age: '34' };
    choices[1].click();
    click('Search');
    expect(checked()).toEqual(['normal']);
    list({ ...filters, workerStatus: 'normal' }).flush({ ...page, total: 0, items: [] });
    choices[2].click();
    click('Search');
    expect(checked()).toEqual(['disabled']);
    const applied = { ...filters, workerStatus: 'disabled' };
    list(applied).flush({ ...page, total: 26 });
    choices[0].click();
    view.filters.name = 'Another draft';
    view.load(2);
    list({ ...applied, page: '2' }).flush({ ...page, total: 26, page: 2 });
    choices[2].click();
    click('Reset');
    list().flush(page);
    await fixture.whenStable();
    expect(checked()).toEqual(['all']);
    expect(view.filters).toEqual({ name: '', jobType: '', age: null, minAge: null, maxAge: null, workerStatus: 'all' });
    expect(view.ageMode).toBe('range');
  });

  it('distinguishes job restrictions from account status and pending verification', () => {
    canReadUsers = false;
    const jobs = (enabled: boolean) => worker.jobs.map(job => ({ ...job, enabled }));
    open().flush({ ...page, total: 4, items: [
      { ...worker, id: 'worker-2', profileActive: false, jobs: jobs(true) },
      worker,
      { ...worker, id: 'worker-3', jobs: jobs(false) },
      { ...worker, id: 'worker-4', hasApprovedJob: false,
        jobs: jobs(true).map(job => ({ ...job, status: 'PENDING' })) },
    ] });
    fixture.detectChanges();
    expect(statusBadges()).toEqual(['All Jobs Active', 'Some Jobs Disabled', 'All Jobs Disabled', 'No approved jobs']);
    expect(root.innerHTML).not.toContain(worker.phoneNumber);
  });

  it('updates the badge immediately and rechecks the applied filter on close only when membership changes', () => {
    open().flush(page);
    Object.assign(view.filters, { name: 'Lee', workerStatus: 'disabled' });
    view.apply();
    const applied = { name: 'Lee', workerStatus: 'disabled' };
    const pending = { ...worker, hasApprovedJob: false, jobs: worker.jobs.map(job => ({ ...job, status: 'PENDING' })) };
    list(applied).flush({ ...page, items: [pending] });
    view.filters.name = 'Unsubmitted';
    const closeProfile = () => {
      root.querySelector<HTMLButtonElement>('[aria-label="Close profile"]')!.click();
      fixture.detectChanges();
    };
    openProfile();
    expect(statusBadges()).toEqual(['Some Jobs Disabled']);
    access(trade).click();
    http.expectOne(jobsUrl).flush({ jobs: worker.jobs.map(({ name }) => ({ name, enabled: false })) });
    fixture.detectChanges();
    expect(statusBadges()).toEqual(['All Jobs Disabled']);
    closeProfile();
    http.expectNone(r => r.url === api);
    openProfile();
    click('Enable All');
    click('Confirm Enable All');
    http.expectOne(jobsUrl).flush({ jobs: worker.jobs.map(({ name }) => ({ name, enabled: true })) });
    fixture.detectChanges();
    expect(statusBadges()).toEqual(['No approved jobs']);
    closeProfile();
    list(applied).flush({ ...page, total: 0, items: [] });
    fixture.detectChanges();
    expect(view.total).toBe(0);
    expect(root.querySelector('.view-profile')).toBeNull();
  });

  it('returns to the previous Normal page if the last worker there has a job disabled', () => {
    open().flush(page);
    view.filters.workerStatus = 'normal';
    view.apply();
    const normal = { ...page, items: [{ ...worker, jobs: worker.jobs.map(job => ({ ...job, enabled: true })) }] };
    list({ workerStatus: 'normal' }).flush({ ...normal, total: 26 });
    view.load(2);
    const second = { workerStatus: 'normal', page: '2' };
    list(second).flush({ ...normal, page: 2, total: 26 });
    const profile = openProfile();
    access('Electrician').click();
    http.expectOne(jobsUrl).flush({ jobs: worker.jobs });
    fixture.detectChanges();
    expect(statusBadges()).toEqual(['Some Jobs Disabled']);
    profile.querySelector<HTMLButtonElement>('[aria-label="Close profile"]')!.click();
    list(second).flush({ ...page, items: [], page: 2, total: 25 });
    list({ workerStatus: 'normal' }).flush({ ...normal, total: 25 });
    expect(view.page).toBe(1);
    expect(view.total).toBe(25);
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

  it('offers permitted dialing and shows jobs, subskills and prices using only directory access', () => {
    open().flush(page);
    const dialog = openProfile();
    expect(root.querySelector('a[href^="tel:"]')?.getAttribute('href')).toBe('tel:' + worker.phoneNumber);
    for (const value of [worker.name, trade, 'Electrician', 'Refrigerator', 'Light', '325', '275']) {
      expect(dialog.textContent).toContain(value);
    }
    http.expectNone('/api/admin-user-list/' + worker.id);
  });

  it('persists a job immediately and merges the full server response by name without changing approval', () => {
    open().flush(page);
    const profile = openProfile();
    expect(profile.textContent).toContain('Profile Active');
    expect(access(trade).getAttribute('aria-checked')).toBe('true');
    access(trade).click();
    fixture.detectChanges();
    expect(access('Electrician').disabled).toBeTrue();
    expect(access(trade).getAttribute('aria-checked')).toBe('true');
    access('Electrician').click();
    const request = http.expectOne(jobsUrl);
    expect(request.request.method).toBe('PATCH');
    expect(request.request.body).toEqual({ jobName: trade, enabled: false });
    request.flush({ jobs: [{ name: 'Electrician', enabled: true }, { name: trade, enabled: false }] });
    fixture.detectChanges();
    expect(profile.textContent).toContain(trade + ' disabled');
    expect(access(trade).getAttribute('aria-checked')).toBe('false');
    expect(access('Electrician').getAttribute('aria-checked')).toBe('true');
    expect(view.selected?.jobs).toEqual([
      { ...worker.jobs[0], enabled: false }, { ...worker.jobs[1], enabled: true },
    ]);
    expect(view.items[0].jobs).toEqual(view.selected!.jobs);
    expect(profile.textContent).toContain('Pending');
    expect(profile.textContent).toContain('Approved');
    profile.querySelector<HTMLButtonElement>('[aria-label="Dismiss message"]')!.click();
    fixture.detectChanges();
    expect(profile.textContent).not.toContain(trade + ' disabled');
    profile.querySelector<HTMLButtonElement>('[aria-label="Close profile"]')!.click();
    fixture.detectChanges();
    openProfile();
    expect(access(trade).getAttribute('aria-checked')).toBe('false');
  });

  function mobileFrame(width: number, check: (doc: Document) => void) {
    const frame = document.createElement('iframe');
    frame.width = String(width);
    frame.height = '640';
    document.body.append(frame);
    try {
      const doc = frame.contentDocument!;
      const style = doc.createElement('style');
      style.textContent = Array.from(document.styleSheets, sheet =>
        Array.from(sheet.cssRules, rule => rule.cssText).join('\n')).join('\n');
      doc.head.append(style);
      check(doc);
    } finally {
      frame.remove();
    }
  }

  it('keeps status options and tappable worker rows aligned on narrow screens', () => {
    open().flush({ ...page, items: [{ ...worker, name: 'AlexandraLongWithoutSpaces Thomas' }] });
    fixture.detectChanges();
    for (const size of [320, 360]) mobileFrame(size, doc => {
      doc.body.append(root.cloneNode(true));
      const width = doc.documentElement.clientWidth;
      expect(doc.body.scrollWidth).toBeLessThanOrEqual(width);
      const controls = doc.querySelectorAll<HTMLElement>('[name="workerStatus"], .worker-status, .view-profile');
      expect(controls.length).toBe(5);
      for (const control of controls) {
        const box = control.getBoundingClientRect();
        expect(box.width).toBeGreaterThan(0);
        expect(box.left).toBeGreaterThanOrEqual(0);
        expect(box.right).toBeLessThanOrEqual(width);
      }
      const name = doc.querySelector('.gx-record-title')!;
      const rates = doc.querySelector<HTMLElement>('[data-label="Jobs & rates"]')!;
      expect(rates.clientHeight).toBeGreaterThan(0);
      expect(rates.scrollWidth).toBeLessThanOrEqual(rates.clientWidth);
      name.scrollIntoView({ block: 'center' });
      const box = name.getBoundingClientRect();
      const middle = box.y + box.height / 2;
      for (const selector of ['.worker-status', '.view-profile']) {
        const peer = doc.querySelector(selector)!.getBoundingClientRect();
        expect(Math.abs(peer.y + peer.height / 2 - middle)).withContext(selector).toBeLessThan(2);
      }
      const target = doc.elementFromPoint(box.x + box.width / 2, middle);
      expect(target?.closest('.view-profile')).toBe(doc.querySelector('.view-profile'));
    });
  });

  it('wraps long trade names and skills without clipping controls at a 360px viewport', () => {
    const name = 'CommercialRefrigerationAndAirConditioningInstallation';
    const skill = 'ElectricalControlPanelMaintenanceAndTroubleshooting';
    const job = { ...worker.jobs[0], name, subSkillLabels: [skill] };
    open().flush({ ...page, items: [{ ...worker, jobs: [job], jobCount: 1, jobTypes: [name] }] });
    const dialog = openProfile().cloneNode(true) as HTMLDialogElement;
    mobileFrame(360, doc => {
      doc.body.append(dialog);
      dialog.removeAttribute('open');
      dialog.showModal();
      expect(dialog.clientWidth).toBeGreaterThan(0);
      expect(dialog.scrollWidth).toBeLessThanOrEqual(dialog.clientWidth);
      for (const selector of ['h4', '.skill', '.toggle', '.jobs-heading']) {
        const element = dialog.querySelector<HTMLElement>(selector)!;
        expect(element.clientHeight).withContext(selector).toBeGreaterThan(0);
        expect(element.scrollWidth).withContext(selector).toBeLessThanOrEqual(element.clientWidth);
      }
    });
  });

  it('requires confirmation for both bulk actions and never changes a profile restriction', () => {
    open().flush({ ...page, items: [{ ...worker, profileActive: false }] });
    const profile = openProfile();
    click('Disable All');
    click('Cancel');
    http.expectNone(jobsUrl);
    for (const enabled of [false, true]) {
      const label = enabled ? 'Enable All' : 'Disable All';
      click(label);
      http.expectNone(jobsUrl);
      click('Confirm ' + label);
      const request = http.expectOne(jobsUrl);
      expect(request.request.body).toEqual({ enabled, all: true, confirm: true });
      request.flush({ jobs: worker.jobs.map(({ name }) => ({ name, enabled })) });
      fixture.detectChanges();
      expect(profile.textContent).toContain('Profile Inactive');
      expect(profile.textContent).toContain(enabled ? 'All jobs enabled' : 'All jobs disabled');
      expect(view.selected!.jobs.every(job => job.enabled === enabled)).toBeTrue();
      expect(view.selected!.jobs[1].status).toBe('PENDING');
    }
  });

  it('keeps confirmed switches after a failure and refreshes the selected profile with the current filters', () => {
    canReadUsers = false;
    open().flush(page);
    view.filters.name = 'Leena';
    view.apply();
    list({ name: 'Leena' }).flush(page);
    const profile = openProfile();
    access(trade).click();
    http.expectOne(jobsUrl).flush({}, { status: 409, statusText: 'Conflict' });
    fixture.detectChanges();
    expect(profile.textContent).toContain('Could not confirm');
    expect(access(trade).getAttribute('aria-checked')).toBe('true');
    expect(access(trade).disabled).toBeTrue();
    click('Refresh profile');
    list({ name: 'Leena' }).flush({ ...page, items: [{ ...worker, jobs: worker.jobs.map(job => ({ ...job, enabled: false })) }] });
    fixture.detectChanges();
    expect(access(trade).getAttribute('aria-checked')).toBe('false');
    expect(access(trade).disabled).toBeFalse();
    expect(root.innerHTML).not.toContain(worker.phoneNumber);
  });

  it('rejects an incomplete snapshot and cancels an obsolete worker request on refresh', () => {
    open().flush(page);
    const profile = openProfile();
    access('Electrician').click();
    http.expectOne(jobsUrl).flush({ jobs: [{ name: 'Electrician', enabled: true }] });
    fixture.detectChanges();
    expect(profile.textContent).toContain('job list changed');
    expect(access('Electrician').getAttribute('aria-checked')).toBe('false');
    click('Refresh profile');
    list().flush(page);
    fixture.detectChanges();
    access('Electrician').click();
    const stale = http.expectOne(jobsUrl);
    view.load(1);
    fixture.detectChanges();
    expect(stale.cancelled).toBeTrue();
    list().flush(page);
    expect(view.selected).toBeNull();
    expect(view.items[0].jobs[1].enabled).toBeFalse();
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
