import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { HiringCatalogueComponent } from './hiring-catalogue.component';

describe('Hiring catalogue', () => {
  const api = '/api/hiring/catalogue/admin';
  const sector = { id: 's-347', label: 'Aviation', isActive: true, subtitle: '' };
  const position = { id: 'p-958', label: 'Flight instructor', isActive: true, subtitle: '' };
  const skill = { id: 'k-724', label: 'Navigation', tier: 'suggested', skillActive: true };
  let fixture: ComponentFixture<HiringCatalogueComponent>;
  let view: HiringCatalogueComponent;
  let http: HttpTestingController;

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [HiringCatalogueComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(HiringCatalogueComponent);
    view = fixture.componentInstance;
    fixture.detectChanges();
  });

  afterEach(() => http.verify());

  function snapshot(sectors = [sector]) {
    http.expectOne(api + '/snapshot').flush({ sectors, qualifications: [], languages: [], employmentTypes: [] });
  }

  function positions(q = '', offset = 0, sectorId = sector.id) {
    return http.expectOne(r => r.method === 'GET' && r.url === api + '/positions'
      && r.params.get('sectorId') === sectorId && r.params.get('q') === q
      && r.params.get('limit') === '12' && r.params.get('offset') === String(offset));
  }

  function detail(linkActive?: boolean, tier = skill.tier) {
    http.expectOne(api + '/positions/' + position.id).flush({
      ...position, sectors: [sector], specializations: [],
      skills: linkActive === undefined ? [] : [{ ...skill, tier, linkActive, isActive: linkActive }],
    });
    fixture.detectChanges();
  }

  function add(kind: 'sectors' | 'positions' | 'skills', label: string) {
    view.begin(kind);
    view.draft.label = label;
    view.submit();
    const request = http.expectOne({ method: 'POST', url: api + '/' + kind });
    expect(request.request.body.id).toBeUndefined();
    expect(request.request.body.label).toBe(label.trim());
    return request;
  }

  it('creates a sector, a position and a linked skill using only names and returned IDs', () => {
    snapshot([]);
    positions('', 0, '').flush({ items: [], total: 0 });
    add('sectors', '  Aviation ').flush({ id: sector.id });
    snapshot();
    positions().flush({ items: [], total: 0 });
    const createPosition = add('positions', position.label);
    expect(createPosition.request.body.sectorId).toBe(sector.id);
    expect(createPosition.request.body.drivingPreferencesEnabled).toBeFalse();
    expect(createPosition.request.body.isWorkModeApplicable).toBeTrue();
    createPosition.flush({ id: position.id });
    positions(position.label).flush({ items: [position], total: 1 });
    detail();
    const createSkill = add('skills', skill.label);
    expect(createSkill.request.body).toEqual({ positionId: position.id, label: skill.label, tier: skill.tier });
    createSkill.flush({ id: skill.id });
    detail(true);
    expect(fixture.nativeElement.textContent).toContain(skill.label);
  });

  it('saves and restores independent position visibility and driving switches', async () => {
    snapshot();
    positions().flush({ items: [], total: 0 });
    const switches = async () => {
      fixture.detectChanges();
      await fixture.whenStable();
      const input = (name: string) => fixture.nativeElement.querySelector(`input[name="${name}"]`) as HTMLInputElement;
      return { driving: input('drivingPreferencesEnabled'), workMode: input('isWorkModeApplicable') };
    };

    view.begin('positions');
    view.draft.label = position.label;
    const initial = await switches();
    expect(initial.driving.checked).toBeFalse();
    expect(initial.workMode.checked).toBeTrue();
    initial.driving.click();
    expect(initial.workMode.checked).toBeTrue();
    initial.workMode.click();
    view.submit();
    const create = http.expectOne({ method: 'POST', url: api + '/positions' });
    expect(create.request.body.drivingPreferencesEnabled).toBeTrue();
    expect(create.request.body.isWorkModeApplicable).toBeFalse();
    create.flush({ id: position.id });
    positions(position.label).flush({ items: [position], total: 1 });
    http.expectOne(api + '/positions/' + position.id).flush({
      ...position, sectors: [sector], skills: [], specializations: [],
      drivingPreferencesEnabled: true, isWorkModeApplicable: false,
    });

    view.begin('positions', view.detail!);
    const saved = await switches();
    expect(saved.driving.checked).toBeTrue();
    expect(saved.workMode.checked).toBeFalse();
    saved.workMode.click();
    expect(saved.driving.checked).toBeTrue();
    saved.driving.click();
    view.submit();
    const update = http.expectOne({ method: 'PATCH', url: api + '/positions/' + position.id });
    expect(update.request.body.drivingPreferencesEnabled).toBeFalse();
    expect(update.request.body.isWorkModeApplicable).toBeTrue();
    update.flush({ id: position.id });
    positions(position.label).flush({ items: [position], total: 1 });
    detail();
    view.begin('skills');
    const skills = await switches();
    expect(skills.driving).toBeNull();
    expect(skills.workMode).toBeNull();
  });

  it('links a skill from the library without creating another skill record', () => {
    snapshot();
    positions().flush({ items: [position], total: 1 });
    detail();
    view.begin('skills');
    view.showLibrary(true);
    http.expectOne(r => r.url === api + '/skills').flush({ items: [{ ...skill, isActive: true }], total: 1 });
    view.draft.id = view.library[0].id;
    view.draft.tier = 'more';
    view.submit();
    const link = http.expectOne({ method: 'POST', url: api + '/position-skills' });
    expect(link.request.body).toEqual({ positionId: position.id, skillId: skill.id, tier: 'more', isActive: true });
    link.flush({ linked: true });
    detail(true, 'more');
    expect(view.linked(skill.id)).toBeTrue();
  });

  it('unlinks and restores a shared skill only on the selected position', () => {
    snapshot();
    positions().flush({ items: [position], total: 1 });
    detail(true);
    for (const isActive of [false, true]) {
      view.toggleLink(view.detail!.skills[0]);
      const link = http.expectOne({ method: 'POST', url: api + '/position-skills' });
      expect(link.request.body).toEqual({ positionId: position.id, skillId: skill.id, tier: skill.tier, isActive });
      http.expectNone(r => r.method === 'PATCH' && r.url === api + '/skills/' + skill.id);
      link.flush({ linked: isActive });
      detail(isActive);
      expect(view.detail!.skills[0].skillActive).toBeTrue();
    }
  });

  it('pages a filtered sector and cancels superseded requests', () => {
    snapshot();
    const oldList = positions();
    view.searchPositions('flight', 0);
    expect(oldList.cancelled).toBeTrue();
    positions('flight').flush({ items: [position], total: 13 });
    const oldDetail = http.expectOne(api + '/positions/' + position.id);
    view.searchPositions('flight', 12);
    expect(oldDetail.cancelled).toBeTrue();
    positions('flight', 12).flush({ items: [], total: 0 });
    // If another admin cleared the final page, return to the start of the same search.
    positions('flight').flush({ items: [], total: 0 });
    expect(view.detail).toBeNull();
  });

  it('keeps the name and reports a conflict without submitting twice', () => {
    snapshot([]);
    positions('', 0, '').flush({ items: [], total: 0 });
    const request = add('sectors', sector.label);
    view.submit();
    http.expectNone({ method: 'POST', url: api + '/sectors' });
    request.flush({ message: 'Sector already exists' }, { status: 409, statusText: 'Conflict' });
    fixture.detectChanges();
    expect(view.draft.label).toBe(sector.label);
    expect(fixture.nativeElement.querySelector('[role="alert"]').textContent).toContain('Sector already exists');
  });

  it('retains the position identity while moving it between sectors', () => {
    const training = { ...sector, id: 'training', label: 'Training' };
    snapshot([sector, training]);
    positions().flush({ items: [position], total: 1 });
    detail(true);
    view.begin('positions', view.detail!);
    view.chooseSector(sector.id);
    view.submit();
    expect(view.editorError).toContain('Select at least one sector');
    http.expectNone(r => r.method === 'PATCH');
    view.chooseSector(training.id);
    view.submit();
    const update = http.expectOne({ method: 'PATCH', url: api + '/positions/' + position.id });
    expect(update.request.body.sectorIds).toEqual([training.id]);
    update.flush({ id: position.id });
    positions(position.label, 0, training.id).flush({ items: [position], total: 1 });
    http.expectOne(api + '/positions/' + position.id).flush({
      ...position, sectors: [training], specializations: [], skills: [{ ...skill, linkActive: true, isActive: true }],
    });
    expect(view.sector?.id).toBe(training.id);
    expect(view.linked(skill.id)).toBeTrue();
  });

  it('rejects comma-separated or oversized names and scopes a global skill edit to its ID', () => {
    snapshot();
    positions().flush({ items: [position], total: 1 });
    detail(false);
    view.begin('skills', view.detail!.skills[0]);
    expect(view.draft.isActive).toBeTrue();
    for (const invalid of ['Navigation, Radio', 'ക'.repeat(34)]) {
      view.draft.label = invalid;
      view.submit();
      expect(view.editorError).toBeTruthy();
      http.expectNone(r => r.method === 'PATCH');
    }
    view.draft.label = 'Aerial navigation';
    view.draft.isActive = false;
    view.submit();
    const update = http.expectOne({ method: 'PATCH', url: api + '/skills/' + skill.id });
    expect(update.request.body).toEqual({ label: 'Aerial navigation', isActive: false });
    update.flush({ id: skill.id });
    detail(false);
  });
});
