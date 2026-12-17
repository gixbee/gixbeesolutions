import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { By } from '@angular/platform-browser';
import { routes } from '../../app.routes';
import { pageGuard } from '../../core/guards/page.guard';
import { Advertisement } from '../../core/services/advertisements.service';
import { AdvertisementEditorComponent } from './advertisement-editor.component';
import { AdvertisementsComponent } from './advertisements.component';

describe('Advertisement management', () => {
  const api = '/api/advertisements';
  const states = [
    { id: 'kl', name: 'Kerala', districts: [{ id: 'k1', name: 'Kollam' }, { id: 'k2', name: 'Kottayam' }] },
    { id: 'tn', name: 'Tamil Nadu', districts: [{ id: 't1', name: 'Chennai' }] },
  ];
  const ad: Advertisement = {
    id: 'ad-1', title: 'Winter sale', description: 'Seasonal offers', priority: 6,
    isActive: true, startDate: '2026-12-16', endDate: '2026-12-31', status: 'active',
    posterUrl: '/advertisements/ad-1/poster?v=123', redirectUrl: 'https://example.com',
    allStates: false, targets: [{ stateId: 'kl', districtIds: ['k1'] }, { stateId: 'tn', districtIds: [] }],
    impressions: 100, clicks: 10,
  };
  let fixture: ComponentFixture<AdvertisementsComponent>;
  let page: AdvertisementsComponent;
  let root: HTMLElement;
  let http: HttpTestingController;

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [AdvertisementsComponent],
      providers: [provideHttpClient(), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(AdvertisementsComponent);
    page = fixture.componentInstance;
    root = fixture.nativeElement;
    fixture.detectChanges();
  });

  afterEach(() => http.verify());

  function load(items: Advertisement[] = [ad]) {
    http.expectOne(api + '/locations').flush(states);
    http.expectOne(api + '/admin').flush(items);
    fixture.detectChanges();
  }

  function openEditor(row?: Advertisement): AdvertisementEditorComponent {
    page.editor = row || 'new';
    fixture.detectChanges();
    return fixture.debugElement.query(By.directive(AdvertisementEditorComponent)).componentInstance;
  }

  it('protects the route with its dedicated page permission', () => {
    load();
    const route = routes.find(r => r.path === '')?.children?.find(r => r.path === 'advertisements');
    expect(route?.data?.['page']).toBe('advertisements');
    expect(route?.canActivate).toContain(pageGuard);
  });

  it('keeps long campaign titles and report columns inside narrow and wide layouts', () => {
    load([{ ...ad, title: 'A'.repeat(150), impressions: 12345678, clicks: 123456 }]);
    const records = root.querySelector<HTMLElement>('.gx-records')!;
    const row = records.querySelector('tbody tr')!;
    for (const width of [296, 700, 960, 1200]) {
      root.style.cssText = 'display:block;width:' + width + 'px';
      expect(getComputedStyle(row).display).withContext('records at ' + width)
        .toBe(width <= 900 ? 'grid' : 'table-row');
      expect(records.scrollWidth).withContext('table at ' + width).toBeLessThanOrEqual(records.clientWidth);
      expect(root.scrollWidth).withContext('page at ' + width).toBeLessThanOrEqual(width);
    }
  });

  it('waits for the browser to decode a real poster before permitting submission', async () => {
    load([]);
    const view = openEditor();
    const png = atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    const file = new File([Uint8Array.from(png, c => c.charCodeAt(0))], 'poster.png', { type: 'image/png' });
    view.choosePoster({ files: [file] } as unknown as HTMLInputElement);
    expect(view.checkingPoster).toBeTrue();
    fixture.detectChanges();
    const image = root.querySelector<HTMLImageElement>('img.preview')!;
    await new Promise<void>((resolve, reject) => {
      image.addEventListener('load', () => resolve(), { once: true });
      image.addEventListener('error', () => reject(new Error('Poster decode failed')), { once: true });
    });
    expect(image.naturalWidth).toBe(1);
    expect(view.checkingPoster).toBeFalse();
    expect(view.fileError).toBe('');
  });

  it('shows the original poster and weighted lifetime performance while filtering the list', () => {
    load([ad, { ...ad, id: 'ad-2', title: 'Summer sale', status: 'expired', impressions: 400, clicks: 5 }]);
    expect(root.querySelector('img')?.getAttribute('src')).toBe('/api' + ad.posterUrl);
    expect(root.textContent).toContain('Kerala (1 district), Tamil Nadu (all districts)');
    page.query.set(' summer ');
    page.status.set('expired');
    fixture.detectChanges();
    expect(root.querySelectorAll('tbody tr').length).toBe(1);
    expect(root.querySelector('tbody')?.textContent).toContain('Summer sale');
    expect(root.querySelector('.gx-metrics')?.textContent).toContain('3%');
  });

  it('uploads a poster and combines two specific district lists with no duplicate entries', () => {
    load([]);
    const view = openEditor();
    expect(view.startDate).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    view.title = '  New poster  ';
    view.endDate = view.startDate;
    const file = new File(['sample'], 'poster.png', { type: 'image/png' });
    view.choosePoster({ files: [file] } as unknown as HTMLInputElement);
    expect(view.preview).toMatch(/^blob:/);
    fixture.detectChanges();
    root.querySelector('img.preview')!.dispatchEvent(new Event('load'));
    view.addState('kl', ['k1']);
    view.addState('kl');
    view.addState('tn', ['t1']);
    view.setDistrict(view.targets[0], 'k1', true);
    view.setDistrict(view.targets[0], 'k2', true);
    view.submit();
    view.submit();
    const save = http.expectOne({ method: 'POST', url: api + '/admin' });
    const body = save.request.body as FormData;
    expect(body.get('file')).toBe(file);
    expect(JSON.parse(body.get('data') as string)).toEqual({
      title: 'New poster', description: '', redirectUrl: null, priority: 0,
      isActive: true, startDate: view.startDate, endDate: view.endDate,
      allStates: false, targets: [{ stateId: 'kl', districtIds: ['k1', 'k2'] }, { stateId: 'tn', districtIds: ['t1'] }],
    });
    save.flush({ id: 'ad-1' });
    http.expectOne(api + '/admin').flush([ad]);
    expect(page.editor).toBeNull();
  });

  it('keeps the old poster and saves a mix of state and district scopes without changing the source row', () => {
    load();
    const view = openEditor(ad);
    expect(view.preview).toBe('/api' + ad.posterUrl);
    expect(view.targets[1].allDistricts).toBeTrue();
    view.setDistrict(view.targets[0], 'k2', true);
    view.submit();
    const req = http.expectOne({ method: 'PUT', url: api + '/admin/ad-1' });
    const body = req.request.body as FormData;
    expect(body.has('file')).toBeFalse();
    const data = JSON.parse(body.get('data') as string);
    expect(data.targets).toEqual([{ stateId: 'kl', districtIds: ['k1', 'k2'] }, { stateId: 'tn', districtIds: [] }]);
    expect(data.impressions).toBeUndefined();
    expect(ad.targets[0].districtIds).toEqual(['k1']);
    req.flush({ message: 'Review the dates.' }, { status: 400, statusText: 'Bad request' });
    expect(view.error).toContain('Review the dates.');
    expect(view.saving).toBeFalse();
    expect(page.editor).toBe(ad);
  });

  it('blocks unreadable replacements until a valid poster is chosen or the current poster restored', () => {
    load();
    const view = openEditor(ad);
    const input = { files: [new File(['broken'], 'ad.png', { type: 'image/png' })] } as unknown as HTMLInputElement;
    view.choosePoster(input);
    fixture.detectChanges();
    view.submit();
    expect(view.checkingPoster).toBeTrue();
    root.querySelector('img.preview')!.dispatchEvent(new Event('error'));
    view.submit();
    expect(view.fileError).toContain('Cannot display');
    expect(view.saving).toBeFalse();
    view.resetPoster(input);
    expect(view.fileError).toBe('');
    expect(view.preview).toBe('/api' + ad.posterUrl);
  });

  it('never widens the audience when the last individual district or state is cleared', () => {
    load();
    const view = openEditor(ad);
    view.setDistrict(view.targets[0], 'k1', false);
    view.submit();
    expect(view.error).toContain('at least one district');
    view.targets = [];
    view.submit();
    expect(view.error).toContain('at least one state');
    view.addState('kl', ['retired']);
    view.submit();
    expect(view.error).toContain('unavailable districts');
    view.allStates = true;
    view.submit();
    const req = http.expectOne(api + '/admin/ad-1');
    expect(JSON.parse(req.request.body.get('data'))).toEqual(jasmine.objectContaining({ allStates: true, targets: [] }));
    req.flush({ id: ad.id });
    http.expectOne(api + '/admin').flush([]);
  });

  it('keeps each state independent while switching between all and selected districts in the editor', async () => {
    load();
    const view = openEditor(ad);
    await fixture.whenStable();
    fixture.detectChanges();
    const targets = root.querySelectorAll<HTMLElement>('.target');
    expect(targets.length).toBe(2);
    expect(targets[0].textContent).toContain('Kollam');
    expect(targets[1].textContent).not.toContain('Chennai');
    targets[1].querySelector<HTMLInputElement>('input')!.click();
    fixture.detectChanges();
    targets[1].querySelector<HTMLInputElement>('.districts input')!.click();
    targets[0].querySelector<HTMLInputElement>('input')!.click();
    fixture.detectChanges();
    expect(targets[0].textContent).not.toContain('Kollam');
    view.submit();
    const req = http.expectOne(api + '/admin/ad-1');
    expect(JSON.parse(req.request.body.get('data')).targets).toEqual([
      { stateId: 'kl', districtIds: [] }, { stateId: 'tn', districtIds: ['t1'] },
    ]);
    req.flush({ id: ad.id });
    http.expectOne(api + '/admin').flush([]);
  });

  it('requires a non-blank title, a poster and a complete schedule for a new advertisement', () => {
    load([]);
    const view = openEditor();
    view.title = '   ';
    view.submit();
    expect(view.error).toContain('title');
    view.title = 'New advertisement';
    view.submit();
    expect(view.error).toContain('poster');
    const file = new File(['sample'], 'poster.jpg', { type: 'image/jpeg' });
    view.choosePoster({ files: [file] } as unknown as HTMLInputElement);
    view.posterChecked(view.preview, true);
    view.submit();
    expect(view.error).toContain('both dates');
  });

  it('rejects unsupported posters, reversed dates, fractional priority and unsafe links before writing', () => {
    load();
    const view = openEditor(ad);
    view.choosePoster({ files: [new File(['non-image'], 'x.svg', { type: 'image/svg+xml' })] } as unknown as HTMLInputElement);
    view.submit();
    expect(view.fileError).toContain('JPEG');
    view.resetPoster({ value: '' } as HTMLInputElement);
    view.endDate = '2026-11-01';
    view.submit();
    expect(view.error).toContain('End date');
    view.endDate = ad.endDate;
    view.priority = 1.5;
    view.submit();
    expect(view.error).toContain('priority');
    view.priority = 2;
    for (const link of ['javascript:alert(1)', 'https://user:pwd@example.com', 'data:text/html,hi']) {
      view.redirectUrl = link;
      view.submit();
      expect(view.error).toContain('URL');
    }
  });

  it('reloads server status after changing activation and avoids overlapping mutations', () => {
    load();
    page.toggle(ad);
    page.toggle(ad);
    const req = http.expectOne({ method: 'PATCH', url: api + '/admin/ad-1/status' });
    expect(req.request.body).toEqual({ isActive: false });
    req.flush({ id: ad.id });
    http.expectOne(api + '/admin').flush([{ ...ad, status: 'disabled', isActive: false }]);
    fixture.detectChanges();
    expect(root.querySelector('tbody')?.textContent).toContain('Disabled');
    expect(root.querySelector('[aria-label="Enable Winter sale"]')).not.toBeNull();
  });

  it('keeps status controls usable after a location failure and lets the operator retry', () => {
    http.expectOne(api + '/locations').flush({}, { status: 503, statusText: 'Unavailable' });
    http.expectOne(api + '/admin').flush([ad]);
    fixture.detectChanges();
    expect(root.querySelector<HTMLButtonElement>('[aria-label="Edit Winter sale"]')?.disabled).toBeTrue();
    expect(root.querySelector<HTMLButtonElement>('[aria-label="Disable Winter sale"]')?.disabled).toBeFalse();
    page.refresh();
    load();
    expect(root.querySelector<HTMLButtonElement>('[aria-label="Edit Winter sale"]')?.disabled).toBeFalse();
  });
});
