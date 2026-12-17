import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed, fakeAsync, tick } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { BusinessesComponent } from './businesses.component';

describe('Business verification', () => {
  const api = '/api/businesses/admin/verification';
  const district = { id: 'd', name: 'Kottayam' };
  const city = { id: 'c', name: 'Pala' };
  const categories = [{ id: 'cat1', name: 'Catering' }, { id: 'cat2', name: 'Photography' }];
  const teams = [
    { id: 'team', name: 'West team', canAssign: true },
    { id: 'past', name: 'Former team', canAssign: false },
  ];
  const business = {
    id: 'shop', name: 'Events', type: 'HIRING', status: 'PENDING', documentUrl: 'doc',
    cityName: city.name, districtName: district.name, stateName: 'Kerala', categories, team: teams[0],
    owner: { name: 'Owner', phoneNumber: 'Private contact' }, hiringProfile: { workEmail: 'Private email' },
  };
  const result = {
    page: 1, limit: 25, items: [business], total: 26, canAssign: true, canManageTeams: false,
    counts: { PENDING: 26, NEEDS_CHANGES: 4, VERIFIED: 8, REJECTED: 2 },
  };
  let fixture: ComponentFixture<BusinessesComponent>;
  let page: BusinessesComponent;
  let http: HttpTestingController;
  let host: HTMLElement;

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [BusinessesComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(BusinessesComponent);
    page = fixture.componentInstance;
    host = fixture.nativeElement;
  });
  afterEach(() => http.verify());

  function request(params: Record<string, string>, suffix = '') {
    const req = http.expectOne(r => r.url === api + suffix && r.method === 'GET');
    const query = req.request.params;
    expect(Object.fromEntries(query.keys().map(k => [k, query.get(k)]))).toEqual({
      page: '1', limit: '25', ...params,
    });
    return req;
  }

  function start(canAssign = true) {
    fixture.detectChanges();
    http.expectOne(api + '/options').flush({
      states: [{ id: 's', name: 'Kerala' }, { id: 's2', name: 'Tamil Nadu' }],
      categories, teams, canAssign, canManageTeams: false,
    });
    request({ status: 'PENDING' }).flush({ ...result, canAssign });
    fixture.detectChanges();
  }

  it('loads only children of the current parent, pages and searches locations, and cancels stale requests', fakeAsync(() => {
    start();
    page.changeState('s');
    fixture.detectChanges();
    request({ status: 'PENDING', stateId: 's' }).flush(result);
    request({ stateId: 's', limit: '100' }, '/locations').flush({ items: [district], total: 1 });
    page.changeDistrict(district);
    fixture.detectChanges();
    const params = { stateId: 's', districtId: 'd' };
    request({ ...params, status: 'PENDING' }).flush(result);
    request({ ...params, limit: '50' }, '/locations').flush({ items: [city], total: 51 });
    fixture.detectChanges();
    host.querySelector<HTMLButtonElement>('app-verification-place button')!.click();
    const other = request({ ...params, page: '2', limit: '50' }, '/locations');
    const search = host.querySelector<HTMLInputElement>('[aria-label="Search cities and locations"]')!;
    search.value = 'Pala';
    search.dispatchEvent(new Event('input'));
    tick(250);
    expect(other.cancelled).toBeTrue();
    const stale = request({ ...params, limit: '50', q: 'Pala' }, '/locations');
    page.city = city;
    page.changeState('s2');
    fixture.detectChanges();
    expect(stale.cancelled).toBeTrue();
    expect(page.city).toBeNull();
    expect(page.district).toBeNull();
    request({ status: 'PENDING', stateId: 's2' }).flush(result);
    request({ stateId: 's2', limit: '100' }, '/locations').flush({ items: [], total: 0 });
  }));

  it('combines search, location, category, team and status through paging and clears every filter', () => {
    start();
    page.query = ' Events ';
    page.stateId = 's';
    page.district = district;
    page.city = city;
    page.teamId = 'team';
    const params = { q: 'Events', stateId: 's', districtId: 'd', locationId: 'c', teamId: 'team', status: 'PENDING' };
    page.toggleCategory('cat1');
    const stale = request({ ...params, categoryIds: 'cat1' });
    page.toggleCategory('cat2');
    expect(stale.cancelled).toBeTrue();
    request({ ...params, categoryIds: 'cat1,cat2' }).flush(result);
    page.load(2);
    request({ ...params, categoryIds: 'cat1,cat2', page: '2' }).flush({ ...result, page: 2 });
    expect(page.first).toBe(26);
    page.reset();
    request({}).flush({ ...result, total: 40 });
    fixture.detectChanges();
    expect(host.querySelector('.statuses .value')?.textContent).toContain('40');
    expect(host.textContent).toContain('Pala, Kottayam, Kerala');
    expect(page.selectedCategories).toEqual([]);
  });

  it('confirms bulk assignment across all matching open pages and preserves the team filter', () => {
    start();
    expect(page.targetCount).toBe(0);
    page.status = '';
    page.teamId = 'unassigned';
    page.toggleCategory('cat1');
    const params = { teamId: 'unassigned', categoryIds: 'cat1' };
    request(params).flush({ ...result, total: 40 });
    expect(page.targetCount).toBe(30);
    page.openAssignment();
    page.destination = 'team';
    fixture.detectChanges();
    const dialog = host.querySelector('dialog')!;
    expect(dialog.textContent).toContain('30 matching registrations');
    expect(dialog.textContent).toContain('Catering');
    expect(dialog.textContent).toContain('West team');
    page.assign();
    page.assign();
    const assignment = http.expectOne({ method: 'POST', url: api + '/assign' });
    expect(JSON.parse(assignment.request.serializeBody() as string)).toEqual({
      teamId: 'team', filters: { categoryIds: ['cat1'], teamId: 'unassigned' },
    });
    assignment.flush({ assigned: 30 });
    request(params).flush({ ...result, total: 10 });
    expect(page.notice).toContain('30 registrations assigned to West team');
  });

  it('keeps unavailable teams searchable but excludes them from assignment destinations', () => {
    start();
    expect(host.querySelector('.filters')?.textContent).toContain('Former team (unavailable)');
    page.teamId = 'past';
    page.load(1);
    request({ status: 'PENDING', teamId: 'past' }).flush(result);
    page.selected.add(business.id);
    page.openAssignment();
    fixture.detectChanges();
    const choices = host.querySelector('dialog select')?.textContent;
    expect(choices).toContain('West team');
    expect(choices).not.toContain('Former team');
  });

  it('can remove an explicit selection without a broad filter and retry on failure', () => {
    start();
    host.querySelector<HTMLInputElement>('[aria-label="Select Events"]')!.click();
    expect(page.targetCount).toBe(1);
    page.openAssignment();
    page.destination = null;
    page.assign();
    const assignment = http.expectOne(api + '/assign');
    expect(assignment.request.body.teamId).toBeNull();
    expect(assignment.request.body.businessIds).toEqual(['shop']);
    assignment.flush({}, { status: 409, statusText: 'Conflict' });
    expect(page.assigning).toBeTrue();
    expect(page.assignmentFailed).toBeTrue();
    page.assign();
    http.expectOne(api + '/assign').flush({ assigned: 1 });
    request({ status: 'PENDING' }).flush(result);
    expect(page.selected.size).toBe(0);
  });

  it('keeps the reviewer queue scoped to review actions and hides decisions on closed rows', () => {
    start(false);
    expect(host.textContent).toContain('Verify');
    expect(host.textContent).toContain('Download document');
    expect(host.textContent).not.toContain('Private');
    expect(host.textContent).not.toContain('Hiring requests');
    expect(host.querySelector('app-verification-teams, tbody input[type=checkbox]')).toBeNull();
    page.status = 'VERIFIED';
    page.load();
    request({ status: 'VERIFIED' }).flush({ ...result, canAssign: false, items: [{ ...business, status: 'VERIFIED' }] });
    fixture.detectChanges();
    expect(host.querySelector('td.gx-record-actions button')).toBeNull();
  });
})
