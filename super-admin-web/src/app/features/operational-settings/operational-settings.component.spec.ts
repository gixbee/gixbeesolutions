import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { OperationalSettingsComponent } from './operational-settings.component';

describe('Same company offer restriction', () => {
  const url = '/api/master-admin/settings/operational';
  const period = {
    key: 'same_company_offer_restriction', label: 'Same Company Offer Restriction Period',
    value: '1', unit: 'MONTH', isActive: true, min: 1, max: 3650,
  };
  const other = {
    key: 'go_live_daily_limit', label: 'Daily limit', value: '3', min: 0, max: 50,
    isActive: false, unit: 'sessions/day',
  };
  let http: HttpTestingController;
  let fixture: ComponentFixture<OperationalSettingsComponent>;
  let host: HTMLElement;
  let enabled: HTMLInputElement;
  let value: HTMLInputElement;
  let unit: HTMLSelectElement;
  let save: HTMLButtonElement;

  beforeEach(async () => {
    TestBed.configureTestingModule({
      imports: [OperationalSettingsComponent],
      providers: [provideHttpClient(), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(OperationalSettingsComponent);
    host = fixture.nativeElement;
    fixture.detectChanges();
    http.expectOne(url).flush({ items: [{ ...period }, other] });
    fixture.detectChanges();
    await fixture.whenStable();
    enabled = host.querySelector('#offer-enabled')!;
    value = host.querySelector('#offer-value')!;
    unit = host.querySelector('#offer-unit')!;
    save = host.querySelector('section button')!;
  });
  afterEach(() => http.verify());

  function enter(next: string) {
    value.value = next;
    value.dispatchEvent(new Event('input'));
    fixture.detectChanges();
  }

  it('loads the saved period once and keeps existing numeric controls separate', () => {
    expect(enabled.checked).toBeTrue();
    expect(value.value).toBe('1');
    expect(unit.value).toBe('MONTH');
    expect(Array.from(unit.options, o => o.text)).toEqual(['Days', 'Months', 'Years']);
    expect(host.querySelector('table')!.textContent).not.toContain(period.label);
    expect(host.querySelector('table')!.textContent).toContain(other.label);
    for (const width of [296, 700, 1200]) {
      host.style.cssText = 'display:block;width:' + width + 'px';
      const card = host.querySelector('section')!;
      expect(card.scrollWidth).withContext('width ' + width).toBeLessThanOrEqual(card.clientWidth);
    }
  });

  it('reactivates an inactive numeric limit when saved without submitting a calendar unit', () => {
    const limit = host.querySelector<HTMLInputElement>('table input')!;
    limit.value = '7';
    limit.dispatchEvent(new Event('input'));
    host.querySelector<HTMLButtonElement>('table button')!.click();
    const request = http.expectOne(url + '?key=' + other.key);
    expect(request.request.method).toBe('PATCH');
    expect(request.request.body).toEqual({ value: '7', isActive: true });
    const updated = { ...other, ...request.request.body };
    request.flush(updated);
    http.expectOne(url).flush({ items: [{ ...period }, updated] });
  });

  it('submits enabled state, unit and duration in one request and prevents duplicate writes', () => {
    enabled.click();
    enter('15');
    unit.value = 'DAY';
    unit.dispatchEvent(new Event('change'));
    save.click();
    save.click();
    fixture.detectChanges();
    expect(save.disabled).toBeTrue();
    const request = http.expectOne(url + '?key=' + period.key);
    expect(request.request.method).toBe('PATCH');
    expect(request.request.body).toEqual({ isActive: false, value: '15', unit: 'DAY' });
    request.flush({ ...period, ...request.request.body });
    fixture.detectChanges();
    expect(host.querySelector('[role="status"]')!.textContent).toContain(period.label);
    expect(enabled.checked).toBeFalse();
    expect(save.disabled).toBeFalse();
  });

  it('rejects an empty, fractional or out of range period locally', () => {
    for (const invalid of ['', '0', '-5', '1.2', '3651']) {
      enter(invalid);
      save.click();
      fixture.detectChanges();
      expect(host.querySelector('[role="alert"]')!.textContent).toContain('whole number');
    }
    http.expectNone(r => r.method === 'PATCH');
  });

  it('keeps the draft on failure and allows a corrected retry', () => {
    unit.value = 'YEAR';
    unit.dispatchEvent(new Event('change'));
    save.click();
    const path = url + '?key=' + period.key;
    http.expectOne(path).flush({ message: 'Permission denied' }, { status: 403, statusText: 'Forbidden' });
    fixture.detectChanges();
    expect(host.querySelector('[role="alert"]')!.textContent).toContain('Permission denied');
    expect(save.disabled).toBeFalse();
    expect(unit.value).toBe('YEAR');
    enter('2');
    save.click();
    const retry = http.expectOne(path);
    expect(retry.request.body).toEqual({ isActive: true, value: '2', unit: 'YEAR' });
    retry.flush({ ...period, ...retry.request.body });
  });
});
