import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { StrikesComponent } from '../strikes/strikes.component';
import { VerificationsComponent } from './verifications.component';

describe('Worker review queues', () => {
  let http: HttpTestingController;
  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [StrikesComponent, VerificationsComponent],
      providers: [provideHttpClient(), provideHttpClientTesting()],
    });
    http = TestBed.inject(HttpTestingController);
  });
  afterEach(() => http.verify());

  it('separates verification errors from empty results and cancels obsolete filters', () => {
    const fixture = TestBed.createComponent(VerificationsComponent);
    const page = fixture.componentInstance;
    const url = '/api/workers/admin/verification-queue?status=';
    fixture.detectChanges();
    const stale = http.expectOne(url + 'PENDING');
    expect(fixture.nativeElement.textContent).toContain('Loading verifications');
    page.filter = 'REJECTED';
    page.load();
    expect(stale.cancelled).toBeTrue();
    http.expectOne(url + 'REJECTED').flush({}, { status: 503, statusText: 'Unavailable' });
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('Could not load verifications');
    expect(fixture.nativeElement.textContent).not.toContain('No rejected verifications');
    page.load();
    http.expectOne(url + 'REJECTED').flush([]);
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('No rejected verifications');
  });

  it('retains the appeal on a failed decision and allows one review submission at a time', () => {
    const fixture = TestBed.createComponent(StrikesComponent);
    const page = fixture.componentInstance;
    const queue = '/api/workers/admin/strikes?status=APPEALED';
    fixture.detectChanges();
    http.expectOne(queue).flush([{
      id: 'appeal', status: 'APPEALED', type: 'GPS_FORFEIT', appealMessage: 'Lost GPS',
    }]);
    page.openReview(page.strikes[0]);
    page.reviewNote = ' Confirmed ';
    page.resolve(true);
    page.resolve(false);
    const request = http.expectOne('/api/workers/admin/strikes/appeal/resolve');
    expect(request.request.method).toBe('PATCH');
    expect(request.request.body).toEqual({ overturn: true, note: 'Confirmed' });
    request.flush({}, { status: 409, statusText: 'Already resolved' });
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('Could not confirm this decision');
    expect(page.reviewing?.appealMessage).toBe('Lost GPS');
    expect(page.saving).toBeFalse();
  });

  it('does not claim the appeals inbox is empty on a failed request', () => {
    const fixture = TestBed.createComponent(StrikesComponent);
    fixture.detectChanges();
    http.expectOne('/api/workers/admin/strikes?status=APPEALED')
      .flush({}, { status: 500, statusText: 'Failed' });
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('Could not load strikes');
    expect(fixture.nativeElement.textContent).not.toContain('No appeals waiting');
  });
});
