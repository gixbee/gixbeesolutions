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

  function openApplication() {
    const fixture = TestBed.createComponent(VerificationsComponent);
    const host: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    http.expectOne('/api/workers/admin/verification-queue?status=PENDING').flush([{
      userId: 'pro', revision: 'submitted', verificationStatus: 'PENDING',
      skills: ['Electrician', 'Plumber'], languages: ['English'], certificates: [],
    }]);
    fixture.detectChanges();
    const click = (label: string) => {
      const action = Array.from(host.querySelectorAll('button')).find(b => b.textContent?.trim() === label);
      action!.click();
      fixture.detectChanges();
    };
    expect(host.textContent).not.toContain('Approve');
    click('Review application');
    const read = http.expectOne('/api/talent/pro-registration/pro');
    return { fixture, host, click, read };
  }

  it('reviews individual jobs and private proof before approving the inspected revision', () => {
    const { fixture, host, click, read } = openApplication();
    read.flush({
      revision: 'submitted', fullName: 'Test Pro', professionalStatus: 'PENDING', location: 'Kochi',
      identityType: 'PAN', identityDocumentId: 'proof',
      professionalSkills: [
        { id: 'electric', name: 'Electrician', hourlyRate: 200, subSkillLabels: ['Wiring'], documentIds: ['cert'] },
        { id: 'plumb', name: 'Plumber', hourlyRate: 400, subSkillLabels: ['Pipe fitting'], documentIds: [] },
      ],
    });
    fixture.detectChanges();
    for (const detail of ['Kochi', 'Wiring', '₹200 / hour', 'Pipe fitting', '₹400 / hour']) {
      expect(host.textContent).toContain(detail);
    }
    const revoke = spyOn(URL, 'revokeObjectURL').and.callThrough();
    click('View PAN Card');
    const proof = http.expectOne('/api/talent/pro-documents/proof');
    expect(proof.request.responseType).toBe('blob');
    proof.flush(new Blob(['test'], {type: 'application/pdf'}));
    fixture.detectChanges();
    expect(host.querySelector('dialog a')!.getAttribute('href')).toMatch(/^blob:/);
    host.querySelector<HTMLButtonElement>('[aria-label="Close document"]')!.click();
    fixture.detectChanges();
    expect(revoke).toHaveBeenCalledTimes(1);
    click('Supporting document 1');
    const cert = http.expectOne('/api/talent/pro-documents/cert');
    host.querySelector<HTMLButtonElement>('[aria-label="Close document"]')!.click();
    fixture.detectChanges();
    expect(cert.cancelled).toBeTrue();
    click('Approve');
    const decision = http.expectOne('/api/workers/admin/pro/verification');
    expect(decision.request.body).toEqual({ status: 'VERIFIED', revision: 'submitted' });
    decision.flush({});
    http.expectOne('/api/workers/admin/verification-queue?status=PENDING').flush([]);
    fixture.detectChanges();
    expect(host.querySelector('app-pro-review')).toBeNull();
  });

  it('requires a refresh when a professional resubmits during review', () => {
    const { fixture, host, read } = openApplication();
    read.flush({revision: 'newer', professionalStatus: 'PENDING'});
    fixture.detectChanges();
    expect(host.textContent).toContain('application changed');
    expect(host.textContent).not.toContain('Approve');
    expect(host.querySelector('dialog .modal-footer')).toBeNull();
  });

  it('supports attested Aadhaar and an applicant-facing rejection note', () => {
    const { fixture, host, read, click } = openApplication();
    read.flush({
      revision: 'submitted', professionalStatus: 'PENDING', identityType: 'AADHAAR', aadhaarVerified: true,
      professionalSkills: [{ id: 'skill', name: 'Teacher', subSkillLabels: [], documentIds: [] }],
    });
    fixture.detectChanges();
    expect(host.textContent).toContain('Aadhaar already verified');
    const note = host.querySelector('textarea')!;
    note.value = '  Please update your name.  ';
    note.dispatchEvent(new Event('input'));
    click('Reject');
    const decision = http.expectOne('/api/workers/admin/pro/verification');
    expect(decision.request.body).toEqual({
      status: 'REJECTED', revision: 'submitted', rejectionReason: 'Please update your name.',
    });
    decision.flush({}, {status: 409, statusText: 'Conflict'});
    fixture.detectChanges();
    expect(host.textContent).toContain('Decision not confirmed');
  });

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
