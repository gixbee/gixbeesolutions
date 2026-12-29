import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { RouterTestingHarness } from '@angular/router/testing';
import { ServiceSubscription, ShopSubscription } from '../../core/services/business-subscriptions.service';
import { BusinessSubscriptionsComponent } from './business-subscriptions.component';

describe('Business subscriptions', () => {
  const endpoint = '/api/businesses/admin/shop-subscriptions';
  const shop: ShopSubscription = {
    id: 'one', name: 'Market', location: 'Kochi', ownerName: 'Owner', businessStatus: 'VERIFIED',
    plan: 'PRO', lastPlan: 'PRO', status: 'ACTIVE', startsAt: '2026-12-10T20:30:00Z',
    expiresAt: '2027-01-09T20:30:00Z', liveOffers: 8, dailyBatches: 3,
    activeOperators: 2, pendingOperators: 1,
    limits: { generalOffers: null, dailyBatches: 5, couponsPerBatch: 100, operators: 5 },
  };
  const serviceEndpoint = '/api/businesses/admin/service-subscriptions';
  const service: ServiceSubscription = {
    id: 'two', name: 'Caterer', location: 'Kottayam', ownerName: 'Owner', businessStatus: 'VERIFIED',
    plan: 'STARTER', lastPlan: 'STARTER', status: 'ACTIVE', startsAt: shop.startsAt,
    expiresAt: shop.expiresAt, packages: 7, photos: 4, activeOperators: 1, pendingOperators: 1,
    offlineCalendar: true, onlineCalendar: true, limits: { packages: 8, photos: 6, operators: 2 },
  };
  let http: HttpTestingController;
  let router: RouterTestingHarness;

  beforeEach(async () => {
    TestBed.configureTestingModule({
      providers: [
        provideHttpClient(), provideHttpClientTesting(),
        provideRouter([
          { path: 'shop-subscriptions', component: BusinessSubscriptionsComponent, data: { category: 'shop' } },
          { path: 'service-subscriptions', component: BusinessSubscriptionsComponent, data: { category: 'service' } },
        ]),
      ],
    });
    http = TestBed.inject(HttpTestingController);
    router = await RouterTestingHarness.create();
  });

  afterEach(() => http.verify());

  it('keeps service usage, calendars and paged renewals separate from shops', async () => {
    const page = await router.navigateByUrl('/service-subscriptions', BusinessSubscriptionsComponent);
    const initial = http.expectOne(serviceEndpoint + '?q=&offset=0');
    page.find(' Catering ');
    expect(initial.cancelled).toBeTrue();
    http.expectOne(serviceEndpoint + '?q=Catering&offset=0').flush({ items: [service], hasMore: false });
    router.detectChanges();
    const element = router.routeNativeElement!;
    expect(element.textContent).toContain('Service subscriptions');
    expect(element.textContent).toContain('7 / 8');
    expect(element.textContent).not.toContain('Live offers');
    expect(element.querySelector('tbody a')?.getAttribute('href')).toContain('/service-subscriptions?business=two');
    await router.navigateByUrl('/service-subscriptions?business=two');
    http.expectOne(serviceEndpoint + '/two?offset=0').flush({
      business: service, hasMore: true, payments: [{
        reference: '12345678', action: 'RENEW', plan: 'STARTER', amount: 199, status: 'CREDITED',
        createdAt: service.startsAt, activatedAt: service.startsAt, startsAt: service.startsAt, expiresAt: service.expiresAt,
      }],
    });
    router.detectChanges();
    for (const label of ['Caterer', 'Starter', '4 / 6', '1 / 2', 'Calendar access', 'Renewal', '199', 'Confirmed']) {
      expect(element.textContent).toContain(label);
    }
    expect(element.querySelectorAll('.calendar .bg-success').length).toBe(2);
    expect(element.textContent).not.toContain('Coupon');
    page.load(25);
    http.expectOne(serviceEndpoint + '/two?offset=25').flush({ business: service, payments: [], hasMore: false });
    await router.navigateByUrl('/service-subscriptions');
    http.expectOne(serviceEndpoint + '?q=Catering&offset=0').flush({ items: [], hasMore: false });
  });

  it('shows retained resources and locked access after service expiry', async () => {
    await router.navigateByUrl('/service-subscriptions?business=two', BusinessSubscriptionsComponent);
    const expired = {
      ...service, status: 'EXPIRED', plan: 'FREE', activeOperators: 0, pendingOperators: 0,
      offlineCalendar: false, onlineCalendar: false, limits: { packages: 3, photos: 3, operators: 0 },
    };
    http.expectOne(serviceEndpoint + '/two?offset=0').flush({ business: expired, payments: [], hasMore: false });
    router.detectChanges();
    const element = router.routeNativeElement!;
    for (const label of ['Free', 'Starter expired', '10 Jan 2027', '7 / 3', '4 / 3', '0 / 0', 'Over limit']) {
      expect(element.textContent).toContain(label);
    }
    expect(element.querySelectorAll('.calendar .bg-secondary').length).toBe(2);
  });

  it('cancels stale searches and restores the results when returning from a shop', async () => {
    const page = await router.navigateByUrl('/shop-subscriptions', BusinessSubscriptionsComponent);
    const initial = http.expectOne(endpoint + '?q=&offset=0');
    page.find(' Market ');
    expect(initial.cancelled).toBeTrue();
    http.expectOne(endpoint + '?q=Market&offset=0').flush({ items: [shop], hasMore: true });
    router.detectChanges();
    expect(router.routeNativeElement?.textContent).toContain('8 / Unlimited');
    page.load(25);
    http.expectOne(endpoint + '?q=Market&offset=25').flush({ items: [shop], hasMore: false });
    await router.navigateByUrl('/shop-subscriptions?shop=one');
    http.expectOne(endpoint + '/one?section=payments&offset=0').flush({ shop, payments: [], hasMore: false });
    await router.navigateByUrl('/shop-subscriptions');
    http.expectOne(endpoint + '?q=Market&offset=25').flush({ items: [shop], hasMore: false });
  });

  it('shows expiry, unconfirmed orders and coupon history independently', async () => {
    const page = await router.navigateByUrl('/shop-subscriptions?shop=one', BusinessSubscriptionsComponent);
    const expired = {
      ...shop, status: 'EXPIRED', plan: 'FREE', activeOperators: 0, pendingOperators: 0,
      liveOffers: 1, dailyBatches: 0,
      limits: { generalOffers: 1, dailyBatches: 0, couponsPerBatch: 0, operators: 0 },
    };
    http.expectOne(endpoint + '/one?section=payments&offset=0').flush({
      shop: expired, hasMore: false, payments: [{
        reference: '01234567', action: 'RENEW', plan: 'PRO', createdAt: shop.expiresAt,
        status: 'CREATED', amount: 399, activatedAt: null, startsAt: null, expiresAt: null,
      }],
    });
    router.detectChanges();
    const element = router.routeNativeElement!;
    for (const label of ['Free', 'Pro expired', '10 Jan 2027', 'Creation locked', 'Renewal', 'Not activated']) {
      expect(element.textContent).toContain(label);
    }
    page.load(0, 'coupons');
    http.expectOne(endpoint + '/one?section=coupons&offset=0').flush({
      shop: expired, hasMore: false, coupons: [{
        reference: '76543210', title: 'Opening offer', status: 'REDEEMED', claimedAt: shop.startsAt,
        processedBy: 'Counter staff', processedAt: shop.startsAt,
      }],
    });
    router.detectChanges();
    expect(element.textContent).toContain('Redeemed');
    expect(element.textContent).toContain('Counter staff');
    expect(element.textContent).not.toContain('Renewal');
    await router.navigateByUrl('/shop-subscriptions?shop=two');
    http.expectOne(endpoint + '/two?section=payments&offset=0')
      .flush({}, { status: 404, statusText: 'Not found' });
    router.detectChanges();
    expect(element.textContent).toContain('Try again');
    expect(element.textContent).not.toContain('Counter staff');
  });
});
