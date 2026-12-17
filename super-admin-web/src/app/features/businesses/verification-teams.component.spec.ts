import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { CanMatchFn, provideRouter, UrlTree } from '@angular/router';
import { routes } from '../../app.routes';
import { LayoutComponent } from '../../core/components/layout/layout.component';
import { pageGuard } from '../../core/guards/page.guard';
import { AuthService } from '../../core/services/auth.service';
import { VerificationTeamsComponent } from './verification-teams.component';

describe('Business verification teams', () => {
  const url = '/api/businesses/admin/verification/teams';
  const members = [{ id: 'r1', name: 'Anu' }, { id: 'r2', name: 'Lisa' }];
  const team = { id: 'team-1', name: 'East', isActive: true, memberIds: ['r1', 'former'] };
  let fixture: ComponentFixture<VerificationTeamsComponent>;
  let panel: VerificationTeamsComponent;
  let http: HttpTestingController;
  let root: HTMLElement;

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [VerificationTeamsComponent, LayoutComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([])],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(VerificationTeamsComponent);
    panel = fixture.componentInstance;
    root = fixture.nativeElement;
    fixture.detectChanges();
  });
  afterEach(() => http.verify());

  function load() {
    http.expectOne({ method: 'GET', url }).flush({ teams: [team], members });
    fixture.detectChanges();
  }

  it('loads on demand, validates the name and reviewers, and emits once per save', () => {
    http.expectNone(url);
    root.querySelector('button')!.click();
    load();
    const changed = jasmine.createSpy();
    panel.changed.subscribe(changed);
    panel.edit();
    fixture.detectChanges();
    expect(root.querySelector('a')?.getAttribute('href')).toBe('/staff');
    panel.draft!.name = ' North ';
    expect(panel.canSave).toBeFalse();
    root.querySelector<HTMLInputElement>('.reviewers input')!.click();
    panel.draft!.name = ' ';
    expect(panel.canSave).toBeFalse();
    panel.draft!.name = 'x'.repeat(101);
    expect(panel.canSave).toBeFalse();
    panel.draft!.name = ' North ';
    panel.save();
    panel.save();
    const request = http.expectOne({ method: 'POST', url });
    expect(request.request.body).toEqual({ name: 'North', isActive: true, memberIds: ['r1'] });
    request.flush({ id: 'team-2' });
    expect(changed).toHaveBeenCalledTimes(1);
    expect(panel.draft).toBeNull();
    load();
  });

  it('removes ineligible reviewers and preserves edits after a rejected update', () => {
    panel.toggle();
    load();
    root.querySelector<HTMLButtonElement>('button[aria-label="Edit East"]')!.click();
    fixture.detectChanges();
    expect(root.textContent).toContain('1 unavailable');
    expect([...panel.draft!.memberIds]).toEqual(['r1']);
    panel.draft!.memberIds.clear();
    panel.save();
    http.expectNone(url + '/team-1');
    panel.draft!.isActive = false;
    panel.save();
    const request = http.expectOne({ method: 'PUT', url: url + '/team-1' });
    expect(request.request.body).toEqual({ name: 'East', isActive: false, memberIds: [] });
    request.flush({ message: 'Name in use' }, { status: 409, statusText: 'Conflict' });
    expect(panel.error).toBe('Name in use');
    expect(panel.draft?.isActive).toBeFalse();
    expect(panel.canSave).toBeTrue();
  });

  it('supports a reviewer-only landing page and keeps one menu entry for full access', () => {
    const page = 'business-verification';
    const route = routes.find(r => r.path === '')!.children!.find(r => r.path === page)!;
    expect(route.data?.['page']).toBe(page);
    expect(route.canActivate).toContain(pageGuard);
    const auth = TestBed.inject(AuthService);
    const pages = [page];
    spyOn(auth, 'getSession').and.returnValue({
      staffRole: 'OPERATOR', displayName: 'Anu', username: 'anu', accessToken: 'test', pages,
    });
    const menu = () => TestBed.createComponent(LayoutComponent).componentInstance.visibleSections
      .flatMap(section => section.items).map(item => item.path);
    const match = () => TestBed.runInInjectionContext(() => (route.canMatch![0] as CanMatchFn)(route, []));
    expect(auth.homeRoute()).toBe('/business-verification');
    expect(match()).toBeTrue();
    expect(menu()).toEqual(['/business-verification']);
    pages.push('businesses');
    expect((match() as UrlTree).toString()).toBe('/businesses');
    expect(menu()).toContain('/businesses');
    expect(menu()).not.toContain('/business-verification');
  });
});
