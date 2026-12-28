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

  const queue = '/api/workers/admin/verification-queue?status=PENDING';
  const details = '/api/talent/pro-registration/pro';
  const verify = '/api/workers/admin/pro/verification';

  it('reads the current price on return and keeps an in-progress review tied to its revision', () => {
    const fixture = TestBed.createComponent(VerificationsComponent);
    const row = { userId: 'pro', revision: 'initial', skills: ['Electrician'], hourlyRate: 200, languages: [], certificates: [] };
    fixture.componentInstance.filter = 'VERIFIED';
    const approved = '/api/workers/admin/verification-queue?status=VERIFIED';
    fixture.detectChanges();
    http.expectOne(approved).flush([row]);
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('₹200/hr');
    spyOnProperty(document, 'hidden').and.returnValue(false);
    document.dispatchEvent(new Event('visibilitychange'));
    http.expectOne(approved).flush([{ ...row, revision: 'updated', hourlyRate: 350 }]);
    fixture.detectChanges();
    expect(fixture.nativeElement.textContent).toContain('₹350/hr');
    fixture.componentInstance.reviewing = fixture.componentInstance.queue[0];
    document.dispatchEvent(new Event('visibilitychange'));
    http.expectNone(approved);
  });
  const mixed = {
    revision: 'submitted', fullName: 'Test Pro', professionalStatus: 'VERIFIED', location: 'Kochi',
    identityType: 'PAN', identityDocumentId: 'proof',
    professionalSkills: [
      { id: 'electric', name: 'Electrician', hourlyRate: 200, status: 'APPROVED', subSkillLabels: ['Wiring'], documentIds: [] },
      { id: 'driver', name: 'Driver', hourlyRate: 250, status: 'PENDING', subSkillLabels: [], documentIds: [] },
      { id: 'wood', name: 'Carpenter', hourlyRate: 180, status: 'REJECTED', subSkillLabels: [], documentIds: [] },
      { id: 'beauty', name: 'Beautician', hourlyRate: 320, status: 'DOCUMENTS_REQUIRED',
        reviewNote: 'Please send your course certificate.', subSkillLabels: ['Makeup'], documentIds: [] },
    ],
  };

  function openApplication(partial = false) {
    const fixture = TestBed.createComponent(VerificationsComponent);
    const host: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    http.expectOne(queue).flush([{
      userId: 'pro', revision: 'submitted', verificationStatus: partial ? 'VERIFIED' : 'PENDING',
      jobStatuses: partial ? mixed.professionalSkills.map(j => j.status) : ['PENDING', 'PENDING'],
      skills: ['Electrician', 'Plumber'], languages: ['English'], certificates: [],
    }]);
    fixture.detectChanges();
    const button = (label: string, within: Element = host) =>
      Array.from(within.querySelectorAll('button')).find(b => b.textContent?.trim() === label)!;
    const click = (label: string, job?: string) => {
      button(label, job ? host.querySelector(`article[aria-label="${job}"]`)! : host).click();
      fixture.detectChanges();
    };
    const typeReason = (value: string) => {
      const note = host.querySelector('textarea')!;
      note.value = value;
      note.dispatchEvent(new Event('input'));
      fixture.detectChanges();
    };
    expect(button('Approve')).toBeUndefined();
    click('Review application');
    const read = http.expectOne(details);
    return { fixture, host, button, click, read, typeReason };
  }

  it('reviews individual jobs and private proof before approving the inspected revision', () => {
    const { fixture, host, click, read } = openApplication();
    read.flush({
      revision: 'submitted', fullName: 'Test Pro', professionalStatus: 'PENDING', location: 'Kochi',
      identityType: 'PAN', identityDocumentId: 'proof',
      professionalSkills: [
        { id: 'electric', name: 'Electrician', status: 'PENDING', hourlyRate: 200, subSkillLabels: ['Wiring'], documentIds: ['cert'] },
        { id: 'plumb', name: 'Plumber', status: 'PENDING', hourlyRate: 400, subSkillLabels: ['Pipe fitting'], documentIds: [] },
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
    click('Approve', 'Electrician');
    click('Approve', 'Plumber');
    const decision = http.expectOne(verify);
    expect(decision.request.body).toEqual({ status: 'VERIFIED', revision: 'submitted', jobId: 'electric' });
    decision.flush({ revision: 'after' });
    http.expectOne(queue).flush([]);
    http.expectOne(details).flush({ ...mixed, revision: 'after' });
    fixture.detectChanges();
    expect(host.textContent).toContain('Electrician approved');
    click('Approve', 'Driver');
    const next = http.expectOne(verify);
    expect(next.request.body).toEqual({ status: 'VERIFIED', revision: 'after', jobId: 'driver' });
    next.flush({}, {status: 409, statusText: 'Conflict'});
    fixture.detectChanges();
    expect(host.querySelector('article')).toBeNull();
  });

  it('requires a refresh when a professional resubmits during review', () => {
    const { fixture, host, read } = openApplication();
    read.flush({revision: 'newer', professionalStatus: 'PENDING'});
    fixture.detectChanges();
    expect(host.textContent).toContain('application changed');
    expect(host.querySelector('dialog')?.textContent).not.toContain('Approve');
    expect(host.querySelector('dialog .modal-footer')).toBeNull();
  });

  it('supports attested Aadhaar and an applicant-facing rejection note', () => {
    const { fixture, host, read, click, typeReason } = openApplication();
    read.flush({
      revision: 'submitted', professionalStatus: 'PENDING', identityType: 'AADHAAR', aadhaarVerified: true,
      professionalSkills: [{ id: 'skill', name: 'Teacher', status: 'PENDING', subSkillLabels: [], documentIds: [] }],
    });
    fixture.detectChanges();
    expect(host.textContent).toContain('Aadhaar already verified');
    click('Reject');
    typeReason('  Please update your name.  ');
    click('Confirm rejection');
    const decision = http.expectOne(verify);
    expect(decision.request.body).toEqual({
      status: 'REJECTED', revision: 'submitted', jobId: 'skill', rejectionReason: 'Please update your name.',
    });
    decision.flush({}, {status: 409, statusText: 'Conflict'});
    fixture.detectChanges();
    expect(host.textContent).toContain('Decision not confirmed');
  });

  it('shows partial approvals and requires a specific document request for the selected job', () => {
    const { fixture, host, read, click, button, typeReason } = openApplication(true);
    read.flush(mixed);
    fixture.detectChanges();
    for (const text of ['1 approved', '1 awaiting documents', '1 pending', '1 rejected',
      'Please send your course certificate.', 'Additional documents required']) {
      expect(host.textContent).toContain(text);
    }
    click('Request documents', 'Driver');
    typeReason('   ');
    expect(button('Send request').disabled).toBeTrue();
    typeReason('  Upload your licence. ');
    click('Send request');
    const request = http.expectOne(verify);
    expect(request.request.body).toEqual({
      status: 'DOCUMENTS_REQUIRED', revision: 'submitted', jobId: 'driver', rejectionReason: 'Upload your licence.',
    });
    request.flush({ revision: 'after' });
    http.expectOne(queue).flush([]);
    http.expectOne(details).flush({}, { status: 503, statusText: 'Offline' });
    fixture.detectChanges();
    expect(host.querySelector('article')).toBeNull();
    click('Retry');
    http.expectOne(details).flush({ ...mixed, revision: 'after' });
    fixture.detectChanges();
    expect(host.querySelectorAll('article').length).toBe(4);
  });

  it('prefills and updates only the selected job’s existing document request', async () => {
    const { fixture, host, read, click, typeReason } = openApplication(true);
    read.flush(mixed);
    fixture.detectChanges();
    click('Edit document request', 'Beautician');
    await fixture.whenStable();
    expect(host.querySelector('textarea')!.value).toBe('Please send your course certificate.');
    const updated = 'Please upload the complete certificate with the issuing date.';
    typeReason(`  ${updated}  `);
    http.expectNone(verify);
    click('Send request');
    const request = http.expectOne(verify);
    expect(request.request.body).toEqual({
      status: 'DOCUMENTS_REQUIRED', revision: 'submitted', jobId: 'beauty',
      rejectionReason: updated, confirmOverride: true,
    });
    request.flush({ revision: 'edited' });
    http.expectOne(queue).flush([]);
    http.expectOne(details).flush({
      ...mixed, revision: 'edited',
      professionalSkills: mixed.professionalSkills.map(job =>
        job.id === 'beauty' ? { ...job, reviewNote: updated } : job),
    });
    fixture.detectChanges();
    expect(host.querySelector('article[aria-label="Beautician"]')?.textContent).toContain(updated);
    expect(host.querySelector('article[aria-label="Electrician"]')?.textContent).toContain('Approved');
  });

  it('never overrides a protected job or rejects all without confirming', () => {
    const { fixture, host, read, click } = openApplication(true);
    read.flush(mixed);
    fixture.detectChanges();
    click('Reject', 'Electrician');
    expect(host.textContent).toContain('removes approval');
    click('Cancel');
    click('Approve', 'Beautician');
    expect(host.textContent).toContain('outstanding document request');
    click('Cancel');
    click('Reject All');
    http.expectNone(verify);
    click('Confirm rejection');
    const decision = http.expectOne(verify);
    expect(decision.request.body).toEqual({ status: 'REJECTED', revision: 'submitted', confirmOverride: true });
    decision.flush({ revision: 'after' });
    http.expectOne(queue).flush([]);
    http.expectOne(details).flush({ ...mixed, revision: 'after' });
  });

  it('approves only pending jobs in bulk and requires identity proof', () => {
    const { fixture, host, read, click, button } = openApplication(true);
    read.flush(mixed);
    fixture.detectChanges();
    click('Approve All');
    expect(host.textContent).toContain('Approve 1 pending job?');
    http.expectNone(verify);
    click('Confirm approval');
    const decision = http.expectOne(verify);
    expect(decision.request.body).toEqual({ status: 'VERIFIED', revision: 'submitted' });
    decision.flush({ revision: 'after' });
    http.expectOne(queue).flush([]);
    http.expectOne(details).flush({ ...mixed, revision: 'after', identityDocumentId: null });
    fixture.detectChanges();
    expect(button('Approve All').disabled).toBeTrue();
    expect(button('Approve').disabled).toBeTrue();
  });

  it('keeps the legacy decision payload for workers without a registration', () => {
    const fixture = TestBed.createComponent(VerificationsComponent);
    fixture.detectChanges();
    http.expectOne(queue).flush([{ userId: 'pro', skills: [], certificates: [], languages: [], verificationStatus: 'PENDING' }]);
    fixture.detectChanges();
    fixture.componentInstance.decide(fixture.componentInstance.queue[0], 'VERIFIED');
    const request = http.expectOne(verify);
    expect(request.request.body).toEqual({ status: 'VERIFIED' });
    request.flush({});
    http.expectOne(queue).flush([]);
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
