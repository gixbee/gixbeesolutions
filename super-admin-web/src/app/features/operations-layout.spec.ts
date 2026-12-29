import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { BookingsComponent } from './bookings/bookings.component';
import { BusinessesComponent } from './businesses/businesses.component';
import { DisputesComponent } from './disputes/disputes.component';
import { PaymentRecoveryComponent } from './payment-recovery/payment-recovery.component';
import { BusinessSubscriptionsComponent } from './business-subscriptions/business-subscriptions.component';
import { SupportComponent } from './support/support.component';
import { VerificationsComponent } from './verifications/verifications.component';

describe('Admin operations layout', () => {
  let http: HttpTestingController;
  const longName = 'A'.repeat(100);
  const business = {
    id: 'shop', name: longName, type: 'HIRING', status: 'PENDING',
    location: 'Thiruvalla', documentUrl: '/uploads/shop.png',
    cityName: 'Thiruvalla', districtName: 'Pathanamthitta', stateName: 'Kerala',
    categories: [{ id: '1', name: longName }], team: { id: '2', name: longName },
  };

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [BookingsComponent, BusinessesComponent, DisputesComponent, PaymentRecoveryComponent,
        BusinessSubscriptionsComponent, SupportComponent, VerificationsComponent],
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([
        { path: 'service-subscriptions', component: BusinessSubscriptionsComponent, data: { category: 'service' } },
      ])],
    });
    http = TestBed.inject(HttpTestingController);
  });
  afterEach(() => http.verify());

  // Width is the space left for the page after the sidebar and outer gutters.
  function checkWidths(host: HTMLElement) {
    const records = host.querySelector<HTMLElement>('.gx-records')!;
    const row = records.querySelector('tbody tr')!;
    for (const width of [296, 700, 1200]) {
      host.style.cssText = 'display:block;width:' + width + 'px';
      expect(getComputedStyle(row).display).withContext('row at ' + width).toBe(width <= 900 ? 'grid' : 'table-row');
      expect(records.scrollWidth).withContext('table at ' + width).toBeLessThanOrEqual(records.clientWidth);
      expect(host.scrollWidth).withContext('page at ' + width).toBeLessThanOrEqual(width);
      const label = getComputedStyle(row.querySelector('[data-label]')!, '::before').content;
      if (width <= 900) expect(label).not.toBe('none');
      else expect(label).toBe('none');
    }
  }

  it('fits the shop subscription search, long shop names and usage counts', () => {
    const fixture = TestBed.createComponent(BusinessSubscriptionsComponent);
    fixture.detectChanges();
    http.expectOne('/api/businesses/admin/shop-subscriptions?q=&offset=0').flush({
      items: [{ ...business, type: 'SHOP', location: longName, plan: 'PRO', status: 'ACTIVE',
        liveOffers: 100, dailyBatches: 4, activeOperators: 2,
        limits: { generalOffers: null, dailyBatches: 5, operators: 5 } }],
      hasMore: true,
    });
    fixture.detectChanges();
    checkWidths(fixture.nativeElement);
  });

  it('fits service usage, calendar access and payment history at phone and desktop widths', async () => {
    const router = await RouterTestingHarness.create();
    const url = '/service-subscriptions';
    const endpoint = '/api/businesses/admin' + url;
    const service = {
      ...business, id: 'svc', type: 'SERVICE', location: longName, plan: 'STARTER', status: 'ACTIVE',
      startsAt: '2026-12-20T12:00:00Z', expiresAt: '2027-01-19T12:00:00Z',
      packages: 7, photos: 4, activeOperators: 1, pendingOperators: 1,
      onlineCalendar: true, offlineCalendar: true, limits: { packages: 8, photos: 6, operators: 2 },
    };
    await router.navigateByUrl(url);
    http.expectOne(endpoint + '?q=&offset=0').flush({ items: [service], hasMore: true });
    router.detectChanges();
    checkWidths(router.routeNativeElement!);
    await router.navigateByUrl(url + '?business=svc');
    http.expectOne(endpoint + '/svc?offset=0').flush({
      business: service, hasMore: false, payments: [{
        reference: '12345678', action: 'PURCHASE', plan: service.plan, amount: 199, status: 'CREDITED',
        createdAt: service.startsAt, activatedAt: service.startsAt, startsAt: service.startsAt, expiresAt: service.expiresAt,
      }],
    });
    router.detectChanges();
    checkWidths(router.routeNativeElement!);
  });

  it('fits the booking filter, payment state, long addresses and navigation', () => {
    const fixture = TestBed.createComponent(BookingsComponent);
    fixture.detectChanges();
    http.expectOne(req => req.url === '/api/bookings/admin/all').flush({
      data: [{ id: 'log', type: 'INSTANT', serviceLocation: longName, amount: 200,
        customer: { name: longName }, status: 'REQUESTED', paymentMethod: 'CASH' }],
    });
    fixture.detectChanges();
    checkWidths(fixture.nativeElement);
  });

  it('keeps the refund confirmation, error detail and order number visible', () => {
    const fixture = TestBed.createComponent(PaymentRecoveryComponent);
    fixture.detectChanges();
    http.expectOne('/api/payments/admin/recovery').flush({ items: [{
      id: 'order', purpose: 'RENTAL_ADVANCE', status: 'CREATED', amount: 125,
      razorpayOrderId: longName, deliveryStatus: 'failed', lastError: longName,
    }] });
    fixture.detectChanges();
    const host: HTMLElement = fixture.nativeElement;
    host.querySelector<HTMLButtonElement>('tbody button')!.click();
    fixture.detectChanges();
    expect(host.textContent).toContain('Confirm');
    checkWidths(host);
  });

  it('distinguishes a failed business queue and keeps the entered rejection note after an error', () => {
    const fixture = TestBed.createComponent(BusinessesComponent);
    const host: HTMLElement = fixture.nativeElement;
    const page = fixture.componentInstance;
    fixture.detectChanges();
    expect(host.textContent).toContain('Loading businesses');
    expect(host.textContent).not.toContain('No businesses');
    const verification = '/api/businesses/admin/verification';
    http.expectOne(verification + '/options').flush({ states: [], categories: [], teams: [] });
    http.expectOne(req => req.url === verification).flush({}, { status: 503, statusText: 'Offline' });
    fixture.detectChanges();
    expect(host.textContent).toContain('Could not load businesses');
    expect(host.textContent).not.toContain('No businesses');
    page.load();
    http.expectOne(req => req.url === verification).flush({
      items: [business], total: 1, page: 1, limit: 25, canAssign: true, canManageTeams: false,
      counts: { PENDING: 1, VERIFIED: 0, REJECTED: 0, NEEDS_CHANGES: 0 },
    });
    fixture.detectChanges();
    checkWidths(host);
    page.openNeeds(page.businesses[0], 'REJECTED');
    page.needsNote = 'Registration unclear';
    page.requestChanges(page.businesses[0]);
    page.requestChanges(page.businesses[0]);
    http.expectOne('/api/businesses/admin/shop/status').flush({}, {status: 503, statusText: 'Offline'});
    fixture.detectChanges();
    expect(host.textContent).toContain('Could not confirm this decision');
    expect(page.needsNote).toBe('Registration unclear');
    checkWidths(host);
  });

  it('keeps the support reply after a failed send and prevents duplicate submissions', () => {
    const fixture = TestBed.createComponent(SupportComponent);
    const page = fixture.componentInstance;
    const host: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    http.expectOne(req => req.url === '/api/support/admin/all').flush({
      page: 1, limit: 100,
      data: [{ id: 'case', userId: 'customer-id', status: 'OPEN', subject: longName, message: longName }],
    });
    fixture.detectChanges();
    expect(host.textContent).toContain('#case');
    expect(host.textContent).toContain('customer-id');
    checkWidths(host);
    page.openReply(page.tickets[0]);
    page.replyText = 'Thanks';
    fixture.detectChanges();
    page.send();
    page.send();
    http.expectOne('/api/support/admin/case/resolve').flush({}, {status: 503, statusText: 'Offline'});
    fixture.detectChanges();
    expect(host.querySelector('dialog')!.open).toBeTrue();
    expect(host.textContent).toContain('Could not confirm the reply');
    expect(page.replyText).toBe('Thanks');
  });

  it('ignores a stale dispute response and keeps the resolution visible on failure', () => {
    const fixture = TestBed.createComponent(DisputesComponent);
    const host: HTMLElement = fixture.nativeElement;
    const page = fixture.componentInstance;
    fixture.detectChanges();
    const stale = http.expectOne('/api/bookings/admin/disputes?open=true');
    page.openOnly = false;
    page.load();
    http.expectOne('/api/bookings/admin/disputes?open=false').flush([{
      id: 'dispute', disputeReason: longName, disputeReporterRole: 'CUSTOMER',
    }]);
    stale.flush([]);
    fixture.detectChanges();
    expect(host.textContent).toContain('Booking #dispute');
    expect(host.textContent).not.toContain('₹');
    checkWidths(host);
    page.openResolve(page.disputes[0]);
    page.resolutionNote = 'Confirmed with both parties';
    fixture.detectChanges();
    page.resolve();
    http.expectOne('/api/bookings/admin/disputes/dispute/resolve').flush({}, {status: 503, statusText: 'Offline'});
    fixture.detectChanges();
    expect(host.querySelector('dialog')!.open).toBeTrue();
    expect(host.textContent).toContain('Could not confirm the resolution');
    expect(page.resolutionNote).toBe('Confirmed with both parties');
  });

  it('refreshes a dispute resolved elsewhere while keeping the unsent note available to copy', () => {
    const fixture = TestBed.createComponent(DisputesComponent);
    const host: HTMLElement = fixture.nativeElement;
    const page = fixture.componentInstance;
    fixture.detectChanges();
    http.expectOne('/api/bookings/admin/disputes?open=true').flush([{id: 'job', disputeReason: 'Payment'}]);
    page.openResolve(page.disputes[0]);
    page.resolutionNote = 'My review';
    fixture.detectChanges();
    page.resolve();
    http.expectOne('/api/bookings/admin/disputes/job/resolve').flush({}, {status: 409, statusText: 'Conflict'});
    http.expectOne('/api/bookings/admin/disputes?open=true').flush([]);
    fixture.detectChanges();
    expect(host.textContent).toContain('already resolved');
    expect(host.textContent).not.toContain('Mark resolved');
    expect(host.querySelector('textarea')!.readOnly).toBeTrue();
    expect(page.resolutionNote).toBe('My review');
    expect(page.disputes).toEqual([]);
    page.resolve();
    http.expectNone('/api/bookings/admin/disputes/job/resolve');
  });

  it('opens a worker photo in a modal and identifies broken and invalid media', () => {
    const fixture = TestBed.createComponent(VerificationsComponent);
    const host: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    http.expectOne(req => req.url === '/api/workers/admin/verification-queue').flush([{
      userId: 'one', name: longName, skills: ['Plumbing'], languages: ['English'],
      verificationStatus: 'PENDING', photoUrl: '/uploads/doc.png', certificates: ['bad url'],
    }]);
    fixture.detectChanges();
    checkWidths(host);
    const thumb = host.querySelector<HTMLButtonElement>('button.gx-doc-thumb')!;
    thumb.click();
    fixture.detectChanges();
    expect(host.querySelector('dialog')!.open).toBeTrue();
    host.querySelector<HTMLButtonElement>('dialog button')!.click();
    fixture.detectChanges();
    expect(host.querySelector('dialog')).toBeNull();
    thumb.querySelector('img')!.dispatchEvent(new Event('error'));
    fixture.detectChanges();
    expect(host.textContent).toContain('Certificate 1 unavailable');
    expect(host.textContent).toContain('Photo unavailable');
    expect(host.querySelector('img')).toBeNull();
  });
});
