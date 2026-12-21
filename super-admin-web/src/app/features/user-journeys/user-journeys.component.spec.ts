import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ComponentFixture, TestBed } from '@angular/core/testing';
import { Journey, JourneyAnalytics, JourneySettings } from '../../core/services/user-journeys.service';
import { UserJourneysComponent } from './user-journeys.component';

describe('User journey tracking', () => {
  const url = '/api/admin/journeys';
  const settings: JourneySettings = {
    enabled: true, inactivityMinutes: 30, retentionDays: 90,
    modules: ['business', 'instant_help', 'earn_hourly', 'hire_service', 'find_job'].map(key => ({
      key, label: key, enabled: true, events: [
        { key: 'entered', label: key + ' entered', enabled: true },
        { key: 'view', label: key + ' viewed', enabled: true },
      ],
    })),
  };
  const row: Journey = {
    id: 'example', userName: null, userId: null, module: 'business',
    currentStep: 'view', lastCompletedStep: 'entered', status: 'INACTIVE',
    startedAt: '2026-11-12T05:12:00Z', lastActivity: '2026-11-12T05:14:00Z', inactivityMinutes: 70,
  };
  const metrics = {
    visits: 8, users: 6, started: 8, completed: 4, completedUsers: 4, inactive: 1, inProgress: 2, failed: 1,
    incomplete: 3, completionRate: 50, dropoffRate: 12.5,
  };
  const report: JourneyAnalytics = {
    days: 30, thresholdMinutes: 30, overall: metrics, recent: [row],
    trend: [{ date: '2026-11-12', started: 8, completed: 4 }],
    modules: settings.modules.map(m => ({ ...metrics, module: m.key, steps: [
      { event: 'view', users: 3, reached: 4, advanced: 2, inactive: 1, failed: 1, conversionRate: 50, dropoffRate: 25 },
    ] })),
  };
  let fixture: ComponentFixture<UserJourneysComponent>;
  let page: UserJourneysComponent;
  let http: HttpTestingController;
  let host: HTMLElement;

  beforeEach(async () => {
    TestBed.configureTestingModule({
      imports: [UserJourneysComponent], providers: [provideHttpClient(), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
    fixture = TestBed.createComponent(UserJourneysComponent);
    page = fixture.componentInstance;
    host = fixture.nativeElement;
    fixture.detectChanges();
    http.expectOne(url + '/config').flush(settings);
    http.expectOne(url + '/analytics?days=30').flush(report);
    fixture.detectChanges();
    await fixture.whenStable();
  });
  afterEach(() => http.verify());

  function click(label: string) {
    const button = Array.from(host.querySelectorAll('button')).find(b => b.textContent?.trim() === label)!;
    button.click();
    fixture.detectChanges();
  }

  it('shows a snapshot and a per-module funnel using module-specific labels', () => {
    expect(host.querySelectorAll('.module').length).toBe(5);
    expect(host.textContent).toContain('12.5%');
    expect(host.textContent).toContain('business viewed');
    host.querySelectorAll<HTMLButtonElement>('.module')[4].click();
    fixture.detectChanges();
    expect(host.textContent).toContain('find_job viewed');
    expect(host.textContent).toContain('25%');
    expect(host.textContent).not.toContain('business viewed');
  });

  it('keeps both levels of switches and events editable while the master is off, and retries without losing edits', async () => {
    click('Settings');
    await fixture.whenStable();
    const toggle = (selector: string) => {
      host.querySelector<HTMLInputElement>(selector)!.click();
      fixture.detectChanges();
    };
    toggle('input[role=switch]');
    toggle('.module-toggle input');
    toggle('.events input');
    click('Save Settings');
    const request = http.expectOne(url + '/config');
    expect(request.request.method).toBe('PUT');
    expect(request.request.body.enabled).toBeFalse();
    expect(request.request.body.modules[0].enabled).toBeFalse();
    expect(request.request.body.modules[0].events[0].enabled).toBeFalse();
    request.flush({}, { status: 503, statusText: 'Unavailable' });
    fixture.detectChanges();
    expect(host.textContent).toContain('Could not save');
    click('Save Settings');
    const retry = http.expectOne(url + '/config');
    expect(retry.request.body).toEqual(request.request.body);
    retry.flush(request.request.body);
    http.expectOne(url + '/analytics?days=30').flush(report);
    expect(page.changed).toBeFalse();
  });

  it('prevents invalid thresholds and confirms data retention reductions and default resets', () => {
    click('Settings');
    page.settings!.retentionDays = 1;
    page.settings!.inactivityMinutes = 1440;
    fixture.detectChanges();
    click('Save Settings');
    http.expectNone(url + '/config');
    expect(host.textContent).toContain('Retention must be longer');
    page.settings!.inactivityMinutes = 120;
    fixture.detectChanges();
    click('Save Settings');
    expect(host.textContent).toContain('Shorten data retention');
    click('Cancel');
    click('Reset to Default');
    http.expectNone(url + '/reset');
    host.querySelector<HTMLButtonElement>('dialog .btn-primary')!.click();
    const reset = http.expectOne(url + '/reset');
    expect(reset.request.method).toBe('POST');
    reset.flush(settings);
    http.expectOne(url + '/analytics?days=30').flush(report);
    expect(page.settings!.inactivityMinutes).toBe(30);
  });

  it('restricts drop-offs to inactive journeys and supports pagination and a full timeline', () => {
    click('View All');
    const query = url + '/logs?days=30&page=';
    http.expectOne(query + '1&limit=20&status=INACTIVE').flush({ items: [row], total: 21, page: 1, limit: 20 });
    fixture.detectChanges();
    click('Next');
    http.expectOne(query + '2&limit=20&status=INACTIVE').flush({ items: [row], total: 21, page: 2, limit: 20 });
    fixture.detectChanges();
    click('View');
    http.expectOne(url + '/logs/example').flush({ ...row, events: [
      { event: 'view', sessionId: 'abc', timestamp: row.lastActivity, device: 'mobile', platform: 'android', status: 'IN_PROGRESS' },
    ] });
    fixture.detectChanges();
    expect(host.querySelector('dialog')?.textContent).toContain('Session abc');
    expect(host.querySelector('dialog')?.textContent).toContain('business viewed');
  });

  it('shows the trade and the specific skills on their own timeline entries', () => {
    const journey = { ...row, module: 'instant_help', currentStep: 'skill_selected' };
    page.inspect(journey);
    const event = { sessionId: 'abc', timestamp: row.lastActivity, device: 'phone', platform: 'android', status: 'IN_PROGRESS' };
    http.expectOne(url + '/logs/example').flush({ ...journey, events: [
      { ...event, event: 'registration_started', selection: 'Plumber' },
      { ...event, event: 'skill_selected', selection: 'Plumber · Drain blockage' },
      { ...event, event: 'skill_selected', selection: 'Plumber · Leakage' },
    ] });
    fixture.detectChanges();
    const entries = host.querySelectorAll('dialog ol li');
    expect(entries[0].textContent).toContain('Selection · Plumber');
    expect(entries[1].textContent).toContain('Selection · Plumber · Drain blockage');
    expect(entries[2].textContent).toContain('Selection · Plumber · Leakage');
  });

  it('cancels stale log requests and allows a separate filter for failures', () => {
    click('Journey Logs');
    const previous = http.expectOne(req => req.url === url + '/logs');
    page.listModule = 'earn_hourly';
    page.listStatus = 'FAILED';
    page.loadLogs();
    expect(previous.cancelled).toBeTrue();
    http.expectOne(url + '/logs?days=30&page=1&limit=20&module=earn_hourly&status=FAILED')
      .flush({ items: [], total: 0, page: 1, limit: 20 });
    fixture.detectChanges();
    expect(host.textContent).toContain('No matching journeys');
  });

  it('fits phone and desktop widths including the settings and overview', () => {
    for (const tab of ['Overview', 'Module Analytics', 'Settings'] as const) {
      page.open(tab);
      fixture.detectChanges();
      for (const width of [296, 700, 1200]) {
        host.style.width = width + 'px';
        expect(host.scrollWidth).withContext(tab + ' at ' + width).toBeLessThanOrEqual(width);
      }
    }
  });
});
