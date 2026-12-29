import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { PaymentRecoveryComponent } from './payment-recovery.component';

describe('Payment operations', () => {
  it('requires confirmation, blocks duplicate retries and distinguishes capture from refund checks', () => {
    TestBed.configureTestingModule({
      imports: [PaymentRecoveryComponent],
      providers: [provideHttpClient(), provideHttpClientTesting()]
    });
    const http = TestBed.inject(HttpTestingController);
    const fixture = TestBed.createComponent(PaymentRecoveryComponent);
    const view = fixture.componentInstance;
    const element: HTMLElement = fixture.nativeElement;
    fixture.detectChanges();
    const item = { id: 'one', purpose: 'RENTAL_ADVANCE', amount: '125.00', razorpayOrderId: 'order_1',
      status: 'CREATED', createdAt: '2026-12-01T00:00:00Z', deliveryStatus: 'failed', lastError: 'Delivery failed' };
    const queue = '/api/payments/admin/recovery';
    http.expectOne(queue).flush({ items: [item] });
    fixture.detectChanges();
    expect(element.textContent).toContain('Delivery failed');
    expect(element.textContent).toContain('125.00');
    expect(element.textContent).toContain('Retry delivery');
    element.querySelector<HTMLButtonElement>('tbody button')!.click();
    http.expectNone(queue + '/one/retry');
    fixture.detectChanges();
    view.retry(item);
    view.retry(item);
    const retry = http.expectOne(queue + '/one/retry');
    expect(retry.request.method).toBe('POST');
    retry.flush({status: 'queued'});
    http.expectOne(queue).flush({items: []});
    fixture.detectChanges();
    expect(element.textContent).toContain('Queued for processing');
    view.load('refund-failures');
    http.expectOne('/api/payments/admin/refund-failures').flush({items: [{
      ...item, status: 'REFUND_PENDING', razorpayPaymentId: 'payment', razorpayRefundId: 'refund',
      deliveryStatus: undefined, lastError: null, refundFailure: 'Pending provider update'
    }]});
    fixture.detectChanges();
    expect(element.textContent).toContain('Pending provider update');
    expect(element.textContent).toContain('Check refund');
    expect(element.textContent).not.toContain('Retry refund');
    for (const purpose of ['SHOP_SUBSCRIPTION', 'SERVICE_SUBSCRIPTION']) {
      const subscription = { ...item, purpose, status: 'REFUND_REQUIRED',
        razorpayPaymentId: 'payment', deliveryStatus: undefined };
      expect(view.action(subscription)).toBe('Retry refund');
      expect(view.action({ ...subscription, status: 'REFUND_PENDING' })).toBeNull();
      expect(view.action({ ...subscription, status: 'REFUND_PENDING', razorpayRefundId: 'refund' })).toBe('Check refund');
      expect(view.action({ ...subscription, status: 'CREDITED' })).toBeNull();
    }
    http.verify();
  });
});
