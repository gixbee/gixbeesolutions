import { Component, inject, OnDestroy, OnInit } from '@angular/core';
import { CommonModule } from '@angular/common';
import { Subscription } from 'rxjs';
import { PaymentItem, PaymentQueue, PaymentRecoveryService } from '../../core/services/payment-recovery.service';

@Component({
  selector: 'app-payment-recovery',
  standalone: true,
  imports: [CommonModule],
  template: `
    <h1 class="gx-page-title">Payments &amp; refunds</h1>
    <div class="gx-page-sub">Review up to 100 orders per queue. Amounts are in rupees.</div>
    <section class="card">
      <div class="card-header gx-toolbar">
        <div class="btn-group" role="group" aria-label="Order queues">
          <button class="btn btn-outline-primary" [class.active]="queue === 'recovery'"
            [attr.aria-pressed]="queue === 'recovery'"
            [disabled]="busy" (click)="load('recovery')">Payment recovery</button>
          <button class="btn btn-outline-primary" [class.active]="queue === 'refund-failures'"
            [attr.aria-pressed]="queue === 'refund-failures'"
            [disabled]="busy" (click)="load('refund-failures')">Refunds</button>
        </div>
        <button class="btn btn-sm btn-outline-primary" [disabled]="busy || loading" (click)="load(queue)">
          <i class="bi bi-arrow-clockwise me-1" aria-hidden="true"></i>Refresh
        </button>
      </div>
      <div class="card-body pb-2">
        @if (queue === 'recovery') {
          <p>Check for a captured payment or retry delivery of a paid purchase. An open order may still be unpaid.</p>
        } @else {
          <p>Review required refunds and check the status of refunds already sent to the provider.</p>
        }
        @if (notice) { <div role="status" class="alert alert-info">{{ notice }}</div> }
        @if (error) { <div role="alert" class="alert alert-danger">{{ error }}</div> }
        @if (loading) { <p role="status">Loading orders…</p> }
      </div>
      <div class="table-responsive gx-records">
        <table class="table table-hover align-middle">
          <thead><tr><th scope="col">Order</th><th scope="col">Purpose</th><th scope="col">Amount</th><th scope="col">Status</th><th scope="col">Last error</th><th scope="col">Action</th></tr></thead>
          <tbody>
            @for (row of items; track row.id) {
              <tr>
                <td class="gx-record-title">
                  <strong>{{ row.razorpayOrderId || row.id }}</strong>
                  <div class="small text-muted">{{ row.createdAt | date:'medium' }}</div>
                  @if (row.razorpayRefundId) { <div class="small">{{ row.razorpayRefundId }}</div> }
                </td>
                <td data-label="Purpose">{{ row.purpose.replaceAll('_', ' ') | titlecase }}</td>
                <td data-label="Amount" class="gx-money">{{ (row.refundAmount ?? row.amount) | currency:'INR':'symbol':'1.2-2' }}</td>
                <td data-label="Status"><span class="badge"
                   [ngClass]="row.status === 'REFUND_REQUIRED' ? 'bg-danger' : 'bg-warning'">{{ row.status.replaceAll('_', ' ') | titlecase }}</span>
                  @if (row.deliveryStatus) {
                    <div class="small mt-1">
                      {{ row.deliveryStatus | titlecase }}
                      @if (row.attempts != null) { · {{ row.attempts }} {{ row.attempts === 1 ? 'attempt' : 'attempts' }} }
                    </div>
                  }
                </td>
                <td data-label="Last error" class="text-break">{{ row.refundFailure || row.lastError || '—' }}</td>
                <td class="gx-record-actions">
                  @if (action(row); as label) {
                    @if (confirmId === row.id) {
                      <p class="small mb-2">{{ label }} for {{ row.razorpayOrderId || row.id }}?</p>
                      <div class="gx-actions justify-content-start">
                        <button class="btn btn-sm btn-primary" [disabled]="busy" (click)="retry(row)">{{ busy ? 'Submitting…' : 'Confirm' }}</button>
                        <button class="btn btn-sm btn-outline-secondary" [disabled]="busy" (click)="confirmId = null">Cancel</button>
                      </div>
                    } @else {
                      <button class="btn btn-sm btn-outline-primary" [disabled]="busy || loading" (click)="confirmId = row.id">{{ label }}</button>
                    }
                  } @else {
                    <span class="text-muted">{{ row.deliveryStatus === 'pending' || row.deliveryStatus === 'processing' ? 'In queue' : 'Review only' }}</span>
                  }
                </td>
              </tr>
            }
            @if (!items.length && !loading && !error) {
              <tr><td colspan="6" class="text-center p-4">No orders in this queue.</td></tr>
            }
          </tbody>
        </table>
      </div>
    </section>
  `
})
export class PaymentRecoveryComponent implements OnInit, OnDestroy {
  private service = inject(PaymentRecoveryService);
  private request?: Subscription;
  private operation?: Subscription;
  queue: PaymentQueue = 'recovery';
  items: PaymentItem[] = [];
  loading = false;
  busy = false;
  confirmId: string | null = null;
  notice = '';
  error = '';

  ngOnInit() { this.load(this.queue); }
  ngOnDestroy() {
    this.request?.unsubscribe();
    this.operation?.unsubscribe();
  }

  load(queue: PaymentQueue, notice = '') {
    if (this.busy) return;
    this.request?.unsubscribe();
    this.items = [];
    this.queue = queue;
    this.confirmId = null;
    this.notice = notice;
    this.error = '';
    this.loading = true;
    this.request = this.service.list(queue).subscribe({
      next: page => { this.items = page.items; this.loading = false; },
      error: () => { this.error = 'Could not load the queue. Refresh to try again.'; this.loading = false; }
    });
  }

  action(item: PaymentItem): string | null {
    if (this.queue === 'refund-failures') {
      if (!['HIRING_MATCH_FEE', 'RENTAL_ADVANCE', 'SHOP_SUBSCRIPTION', 'SERVICE_SUBSCRIPTION'].includes(item.purpose)
          || !item.razorpayPaymentId || !item.razorpayOrderId) return null;
      if (item.status === 'REFUND_PENDING') return item.razorpayRefundId ? 'Check refund' : null;
      if (item.status !== 'REFUND_REQUIRED') return null;
      return item.razorpayRefundId ? 'Check refund' : 'Retry refund';
    }
    if (item.status !== 'CREATED') return null;
    if (item.deliveryStatus === 'failed' || item.deliveryStatus === 'processed') return 'Retry delivery';
    if (item.deliveryStatus || !item.razorpayOrderId) return null;
    return 'Check payment';
  }

  retry(row: PaymentItem) {
    if (this.busy || this.confirmId !== row.id || !this.action(row)) return;
    this.busy = true;
    this.error = this.notice = '';
    this.operation = this.service.retry(this.queue, row.id).subscribe({
      next: result => {
        this.busy = false;
        this.load(this.queue, result.status === 'queued'
          ? 'Queued for processing. Refresh to check the outcome.'
          : 'No matching captured payment was found.');
      },
      error: () => {
        this.busy = false;
        this.confirmId = null;
        this.error = 'Unable to confirm the action. Refresh the queue to check the latest status.';
      }
    });
  }
}
