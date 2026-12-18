import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { routes } from '../../app.routes';
import { LayoutComponent } from '../../core/components/layout/layout.component';
import { pageGuard } from '../../core/guards/page.guard';
import { AuthService } from '../../core/services/auth.service';
import { JobSeekersComponent } from './job-seekers.component';

describe('Find a Job navigation', () => {
  it('grants a separate landing page independently of Users and Earn Hourly', () => {
    TestBed.configureTestingModule({
      imports: [LayoutComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])],
    });
    const page = 'job-seekers';
    const route = routes.find(r => r.path === '')!.children!.find(r => r.path === page)!;
    expect(route.canActivate).toContain(pageGuard);
    expect(route.data?.['page']).toBe(page);
    const pages = [page];
    const auth = TestBed.inject(AuthService);
    spyOn(auth, 'getSession').and.returnValue({
      staffRole: 'OPERATOR', displayName: 'Recruiter', username: 'test', accessToken: 'test', pages,
    });
    const menu = () => TestBed.createComponent(LayoutComponent).componentInstance.visibleSections
      .flatMap(section => section.items).map(item => item.path);
    expect(auth.homeRoute()).toBe('/job-seekers');
    expect(menu()).toEqual(['/job-seekers']);
    pages.splice(0, 1, 'users', 'workers');
    expect(menu()).not.toContain('/job-seekers');
  });
});

describe('Find a Job directory', () => {
  const api = '/api/admin-user-list/job-seekers';
  const states = [{ id: 'kl', name: 'Kerala' }, { id: 'tn', name: 'Tamil Nadu' }];
  const district = { id: 'kt', name: 'Kottayam' };
  const city = { id: 'pa', name: 'Pala' };
  const seeker = {
    id: 'candidate-1', name: 'Anu Jose', profileImageUrl: null, phoneNumber: '+919000000009',
    age: 32, dateOfBirth: '1994-02-07', gender: 'FEMALE', disabilityStatus: 'yes', profileCount: 2,
    preferredLocations: ['Kollam', 'Munnar', 'Kochi', 'Aluva', 'Pala'],
  };
  const profile = {
    id: 'profile-1', jobType: 'Designer', profileName: 'Print design', bio: 'Magazine layouts',
    skills: ['Illustration'], languages: ['Malayalam'], specializations: ['Publishing'],
    preferredLocations: seeker.preferredLocations, employmentType: 'FT', workMode: 'ONSITE',
    experienceYears: 5, noticePeriod: 'IMMEDIATE', expectedSalary: 30000, expectedSalaryPeriod: 'MONTHLY',
    matchingPaused: false, createdAt: '2026-01-01T10:00:00Z',
  };
  const profiles = [profile, { ...profile, id: 'profile-2', profileName: 'Digital design', jobType: 'Animator' }];
  const result = { page: 1, limit: 25, total: 26, items: [seeker], canViewContact: true };
  let fixture: ComponentFixture<JobSeekersComponent>;
  let view: JobSeekersComponent;
  let http: HttpTestingController;
  let root: HTMLElement;
  let usersAccess: boolean;

  beforeEach(() => {
    usersAccess = true;
    TestBed.configureTestingModule({
      imports: [JobSeekersComponent],
      providers: [
        provideHttpClient(), provideHttpClientTesting(), provideRouter([]),
        { provide: AuthService, useValue: {
          canAccess: (key: string) => key === 'job-seekers' || (key === 'users' && usersAccess),
        } },
      ],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(JobSeekersComponent);
    view = fixture.componentInstance;
    root = fixture.nativeElement;
  });

  afterEach(() => http.verify());

  function request(filters: Record<string, string | number> = {}) {
    const req = http.expectOne({ method: 'POST', url: api + '/search' });
    expect(req.request.params.keys()).toEqual([]);
    expect(req.request.body).toEqual({ page: 1, limit: 25, ...filters });
    return req;
  }

  function locations(params: Record<string, string>) {
    const req = http.expectOne(r => r.method === 'GET' && r.url === api + '/locations');
    const query = req.request.params;
    expect(Object.fromEntries(query.keys().map(key => [key, query.get(key)]))).toEqual({
      page: '1', ...params,
    });
    return req;
  }

  function start(canViewContact = true) {
    fixture.detectChanges();
    http.expectOne(api + '/locations').flush({ items: states, total: states.length });
    request().flush({ ...result, canViewContact });
    fixture.detectChanges();
  }

  function showProfile(canViewContact = true) {
    root.querySelector<HTMLButtonElement>('.view-profile')!.click();
    fixture.detectChanges();
    http.expectOne({ method: 'GET', url: api + '/' + seeker.id }).flush({ ...seeker, profiles, canViewContact });
    fixture.detectChanges();
    return root.querySelector('dialog')!;
  }

  it('combines name, age, gender, disability and preferred city, preserving submitted filters across pages', () => {
    start();
    view.selectState('kl');
    fixture.detectChanges();
    locations({ stateId: 'kl', limit: '100' }).flush({ items: [district], total: 1 });
    view.selectDistrict(district);
    fixture.detectChanges();
    locations({ stateId: 'kl', districtId: 'kt', limit: '50' }).flush({ items: [city], total: 1 });
    view.city = city;
    Object.assign(view.filters, { name: '  Anu ', minAge: 25, maxAge: 32, gender: 'FEMALE', disabilityStatus: 'yes' });
    view.apply();
    const filters = {
      name: 'Anu', minAge: 25, maxAge: 32, gender: 'FEMALE', disabilityStatus: 'yes',
      stateId: 'kl', districtId: 'kt', locationId: 'pa',
    };
    request(filters).flush(result);
    fixture.detectChanges();
    const row = root.querySelector('tbody tr')!;
    for (const label of [seeker.name, '32', 'Female', 'Yes', ...seeker.preferredLocations]) {
      expect(row.textContent).toContain(label);
    }
    view.filters.name = 'Draft';
    view.load(2);
    request({ ...filters, page: 2 }).flush({ ...result, page: 2 });
    view.reset();
    request().flush(result);
    expect(view.district).toBeNull();
    expect(view.city).toBeNull();
  });

  it('clears child selections and cancels stale city requests when the state changes', () => {
    start();
    view.selectState('kl');
    fixture.detectChanges();
    locations({ stateId: 'kl', limit: '100' }).flush({ items: [district], total: 1 });
    view.selectDistrict(district);
    fixture.detectChanges();
    const stale = locations({ stateId: 'kl', districtId: 'kt', limit: '50' });
    view.city = city;
    view.selectState('tn');
    fixture.detectChanges();
    expect(stale.cancelled).toBeTrue();
    expect(view.district).toBeNull();
    expect(view.city).toBeNull();
    locations({ stateId: 'tn', limit: '100' }).flush({ items: [], total: 0 });
    view.apply();
    request({ stateId: 'tn' }).flush({ ...result, items: [], total: 0 });
    fixture.detectChanges();
    expect(root.querySelector('.view-profile')).toBeNull();
  });

  it('rejects a reversed age range and supports an exact date of birth with a No filter', () => {
    start();
    Object.assign(view.filters, { minAge: 35, maxAge: 22 });
    view.apply();
    http.expectNone(r => r.url === api + '/search');
    Object.assign(view.filters, { minAge: null, maxAge: null, dateOfBirth: seeker.dateOfBirth, disabilityStatus: 'no' });
    view.apply();
    request({ dateOfBirth: seeker.dateOfBirth, disabilityStatus: 'no' }).flush({ ...result, items: [], total: 0 });
  });

  it('opens all career profiles and exposes the permitted phone action', () => {
    start();
    const dialog = showProfile();
    for (const label of [seeker.name, profile.skills[0], profile.bio, ...profiles.map(p => p.profileName)]) {
      expect(dialog.textContent).toContain(label);
    }
    expect(dialog.querySelector('a[href^="tel:"]')?.getAttribute('href')).toBe('tel:' + seeker.phoneNumber);
  });

  it('loads further states without losing the current selection', () => {
    fixture.detectChanges();
    http.expectOne(api + '/locations').flush({ items: [states[0]], total: 2 });
    request().flush(result);
    view.selectState('kl');
    fixture.detectChanges();
    locations({ stateId: 'kl', limit: '100' }).flush({ items: [district], total: 1 });
    root.querySelector<HTMLButtonElement>('.more-states')!.click();
    http.expectOne(api + '/locations?page=2').flush({ items: [states[1]], total: 2 });
    fixture.detectChanges();
    expect(view.states).toEqual(states);
    expect(view.filters.stateId).toBe('kl');
    expect(root.querySelector('.more-states')).toBeNull();
  });

  it('cancels closed dialogs and clears stale phone links when access changes', () => {
    start();
    view.open(seeker.id);
    const pending = http.expectOne(api + '/' + seeker.id);
    view.close();
    expect(pending.cancelled).toBeTrue();
    expect(root.innerHTML).toContain(seeker.phoneNumber);
    showProfile(false);
    expect(root.innerHTML).not.toContain(seeker.phoneNumber);
  });

  for (const restriction of ['session', 'server']) {
    it('hides contact details in both views when restricted by the ' + restriction, () => {
      usersAccess = restriction !== 'session';
      const permitted = restriction !== 'server';
      start(permitted);
      expect(root.innerHTML).not.toContain(seeker.phoneNumber);
      expect(showProfile(permitted).textContent).toContain(profile.profileName);
      expect(root.innerHTML).not.toContain(seeker.phoneNumber);
      expect(root.querySelector('a[href^="tel:"]')).toBeNull();
    });
  }
});
