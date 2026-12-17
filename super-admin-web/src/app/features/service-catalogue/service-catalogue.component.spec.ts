import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { ServiceCatalogueComponent } from './service-catalogue.component';

describe('Service catalogue', () => {
  const api = '/api/master-entries';
  const plumbing = { id: 't1', type: 'PRO_TRADE', label: 'Plumbing', value: 'plumbing', isActive: true };
  const electrical = { ...plumbing, id: 't2', label: 'Electrical Work', value: 'electrical' };
  const skill = { id: 's1', type: 'PRO_SUB_SKILL', label: 'Pipe repair', value: 'pipe_repair',
    category: plumbing.label, isActive: true };
  let fixture: ComponentFixture<ServiceCatalogueComponent>;
  let view: ServiceCatalogueComponent;
  let http: HttpTestingController;

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [ServiceCatalogueComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(ServiceCatalogueComponent);
    view = fixture.componentInstance;
    fixture.detectChanges();
    http.expectOne(r => r.url === api && r.params.get('type') === 'PRO_TRADE').flush([plumbing, electrical]);
  });
  afterEach(() => http.verify());

  function skills(category = plumbing.label) {
    return http.expectOne(r => r.method === 'GET' && r.url === api
      && r.params.get('type') === 'PRO_SUB_SKILL' && r.params.get('category') === category);
  }

  function newSkill(label: string) {
    view.begin('PRO_SUB_SKILL');
    view.draft.label = label;
    view.draft.value = 'wiring';
    view.submit();
  }

  it('opens the newly created category and excludes the built-in Other choice from its count', () => {
    skills().flush([]);
    view.begin('PRO_TRADE');
    view.draft.label = 'Painting';
    view.submit();
    const request = http.expectOne({ method: 'POST', url: api });
    expect(request.request.body).toEqual({ type: 'PRO_TRADE', label: 'Painting', isActive: true, value: '' });
    const created = { ...request.request.body, id: 't3' };
    request.flush(created);
    http.expectOne(r => r.url === api && r.params.get('type') === 'PRO_TRADE').flush([plumbing, created]);
    skills('Painting').flush([{ ...skill, category: 'Painting', label: 'Other' }]);
    expect(view.activeCount).toBe(0);
  });

  it('cancels the old list and adds once under the exact selected trade name', () => {
    const stale = skills();
    view.selectTrade(electrical);
    expect(stale.cancelled).toBeTrue();
    skills(electrical.label).flush([]);
    newSkill('Wiring');
    view.submit();
    const request = http.expectOne({ method: 'POST', url: api });
    expect(request.request.body).toEqual({ type: 'PRO_SUB_SKILL', category: electrical.label,
      label: 'Wiring', value: 'wiring', isActive: true });
    const created = { ...request.request.body, id: 's2' };
    request.flush(created);
    skills(electrical.label).flush([created]);
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('Wiring');
    expect(view.activeCount).toBe(1);
  });

  it('blocks a seventh active skill on both creation and reactivation', () => {
    const active = Array.from({ length: 6 }, (_, i) => ({ ...skill, id: 'a' + i, label: 'Skill ' + i }));
    const disabled = { ...skill, isActive: false };
    skills().flush([...active, disabled]);
    expect(view.activeCount).toBe(6);
    view.toggle(disabled);
    expect(view.error).toContain('six');
    http.expectNone(r => r.method === 'PATCH');
    newSkill('Wiring');
    expect(view.editorError).toContain('six');
    http.expectNone(r => r.method === 'POST');
    expect(view.activeCount).toBe(6);
  });

  it('rejects reserved and duplicate names after normalizing case and spaces', () => {
    skills().flush([skill]);
    newSkill('  oThEr ');
    expect(view.editorError).toContain('Other');
    view.draft.label = '  PIPE   REPAIR ';
    view.submit();
    expect(view.editorError).toContain('already exists');
    http.expectNone(r => r.method === 'POST');
  });

  it('edits without moving the skill and permits disabling and restoring it', () => {
    skills().flush([skill]);
    view.begin('PRO_SUB_SKILL', skill);
    view.draft.label = 'Leak repair';
    view.submit();
    const edit = http.expectOne({ method: 'PATCH', url: api + '/' + skill.id });
    expect(edit.request.body.label).toBe('Leak repair');
    expect(edit.request.body.category).toBeUndefined();
    let current = { ...skill, label: 'Leak repair' };
    edit.flush(current);
    skills().flush([current]);
    for (const isActive of [false, true]) {
      view.toggle(current);
      const patch = http.expectOne({ method: 'PATCH', url: api + '/' + skill.id });
      expect(patch.request.body).toEqual({ isActive });
      current = { ...current, isActive };
      patch.flush(current);
      skills().flush([current]);
      expect(view.activeCount).toBe(isActive ? 1 : 0);
    }
  });

  it('retains the draft and shows the server error after a conflicting save', () => {
    skills().flush([]);
    newSkill('Wiring');
    http.expectOne({ method: 'POST', url: api }).flush(
      { message: 'Skill already exists' }, { status: 409, statusText: 'Conflict' });
    expect(view.editorError).toContain('Skill already exists');
    expect(view.draft.label).toBe('Wiring');
  });

  it('offers a retry instead of an empty skill list when loading fails', () => {
    skills().flush(null, { status: 503, statusText: 'Unavailable' });
    fixture.detectChanges();
    const buttons = Array.from(fixture.nativeElement.querySelectorAll('button')) as HTMLButtonElement[];
    expect(buttons.some(b => b.textContent?.includes('Add skill'))).toBeFalse();
    buttons.find(b => b.textContent?.includes('Retry'))!.click();
    skills().flush([skill]);
    expect(view.error).toBe('');
    expect(view.activeCount).toBe(1);
  });
});
