import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';
import { Observable, map } from 'rxjs';

type Plan = 'FREE' | 'STARTER' | 'PRO';
export type HistorySection = 'payments' | 'coupons';
export type SubscriptionCategory = 'shop' | 'service';

interface SubscriptionInfo {
  id: string;
  name: string;
  ownerName: string | null;
  location: string;
  businessStatus: string;
  plan: Plan;
  lastPlan: Plan | null;
  status: 'ACTIVE' | 'EXPIRED' | 'FREE';
  startsAt: string | null;
  expiresAt: string | null;
  activeOperators: number;
  pendingOperators: number;
}

export interface ShopSubscription extends SubscriptionInfo {
  liveOffers: number;
  dailyBatches: number;
  limits: {
    generalOffers: number | null;
    dailyBatches: number;
    couponsPerBatch: number;
    operators: number;
  };
}

export interface ServiceSubscription extends SubscriptionInfo {
  packages: number;
  photos: number;
  offlineCalendar: boolean;
  onlineCalendar: boolean;
  limits: { packages: number; photos: number; operators: number };
}

export type BusinessSubscription = ShopSubscription | ServiceSubscription;

interface SubscriptionPayment {
  reference: string;
  plan: Plan;
  action: 'PURCHASE' | 'RENEW' | 'UPGRADE' | 'LEGACY';
  amount: number;
  status: string;
  createdAt: string;
  activatedAt: string | null;
  startsAt: string | null;
  expiresAt: string | null;
}

interface ShopCoupon {
  reference: string;
  title: string;
  status: 'CLAIMED' | 'REDEEMED' | 'CANCELLED';
  claimedAt: string;
  processedAt: string | null;
  processedBy: string | null;
}

export interface SubscriptionReport {
  business: BusinessSubscription;
  payments?: SubscriptionPayment[];
  coupons?: ShopCoupon[];
  hasMore: boolean;
}

@Injectable({ providedIn: 'root' })
export class BusinessSubscriptionsService {
  private readonly http = inject(HttpClient);
  private readonly url = '/api/businesses/admin';

  list(category: SubscriptionCategory, q: string, offset: number) {
    return this.http.get<{ items: BusinessSubscription[]; hasMore: boolean }>(
      `${this.url}/${category}-subscriptions`, { params: { q, offset } });
  }

  detail(category: SubscriptionCategory, id: string, section: HistorySection, offset: number): Observable<SubscriptionReport> {
    const url = `${this.url}/${category}-subscriptions/${encodeURIComponent(id)}`;
    if (category === 'service') {
      return this.http.get<SubscriptionReport>(url, { params: { offset } });
    }
    type ShopReport = Omit<SubscriptionReport, 'business'> & { shop: ShopSubscription };
    return this.http.get<ShopReport>(url, { params: { section, offset } }).pipe(
      map(({ shop, ...history }) => ({ ...history, business: shop })),
    );
  }
}
