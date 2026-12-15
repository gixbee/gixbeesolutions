import { HttpClient } from '@angular/common/http';
import { inject, Injectable } from '@angular/core';

export type PaymentQueue = 'recovery' | 'refund-failures';

export interface PaymentItem {
  id: string;
  purpose: string;
  amount: string | number;
  status: string;
  createdAt: string;
  razorpayOrderId: string | null;
  razorpayPaymentId?: string | null;
  razorpayRefundId?: string | null;
  refundAmount?: string | number;
  refundFailure?: string | null;
  lastError?: string | null;
  deliveryStatus?: string | null;
  attempts?: number;
}

@Injectable({ providedIn: 'root' })
export class PaymentRecoveryService {
  private http = inject(HttpClient);

  list(queue: PaymentQueue) {
    return this.http.get<{items: PaymentItem[]}>(`/api/payments/admin/${queue}`);
  }

  retry(queue: PaymentQueue, id: string) {
    return this.http.post<{status: 'queued' | 'no_eligible_capture'}>(
      `/api/payments/admin/${queue}/${encodeURIComponent(id)}/retry`, {});
  }
}
