import { CommonModule } from '@angular/common';
import { Component, OnDestroy, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { Subscription } from 'rxjs';
import {
  BusinessSubscription, BusinessSubscriptionsService, HistorySection,
  ServiceSubscription, SubscriptionCategory, SubscriptionReport,
} from '../../core/services/business-subscriptions.service';

@Component({
  selector: 'app-business-subscriptions',
  standalone: true,
  imports: [CommonModule, FormsModule, RouterLink],
  templateUrl: './business-subscriptions.component.html',
  styleUrl: './business-subscriptions.component.css',
})
export class BusinessSubscriptionsComponent implements OnDestroy {
  private readonly api = inject(BusinessSubscriptionsService);
  private readonly route = inject(ActivatedRoute);
  readonly service = this.route.snapshot.data['category'] === 'service';
  readonly category: SubscriptionCategory = this.service ? 'service' : 'shop';
  readonly listPath = '/' + this.category + '-subscriptions';
  readonly title = this.service ? 'Service subscriptions' : 'Shop subscriptions';
  readonly plural = this.service ? 'service businesses' : 'shops';
  readonly nameLabel = this.service ? 'Business' : 'Shop';
  private request?: Subscription;
  private search = '';
  private listOffset = 0;

  readonly pageSize = 25;
  readonly dateFormat = 'd MMM y, h:mm a';
  readonly actions = { PURCHASE: 'Purchase', RENEW: 'Renewal', UPGRADE: 'Upgrade', LEGACY: this.service ? 'Previous service plan' : 'Shop Standard transfer' };
  query = '';
  businessId = '';
  section: HistorySection = 'payments';
  businesses: BusinessSubscription[] = [];
  report?: SubscriptionReport;
  offset = 0;
  hasMore = false;
  loading = false;
  error = '';

  constructor() {
    this.route.queryParamMap.pipe(takeUntilDestroyed()).subscribe(params => {
      this.businessId = params.get(this.service ? 'business' : 'shop') || '';
      this.section = 'payments';
      this.load(this.businessId ? 0 : this.listOffset);
    });
  }

  ngOnDestroy() { this.request?.unsubscribe(); }

  isService(row: BusinessSubscription): row is ServiceSubscription {
    return 'packages' in row;
  }

  find(query: string) {
    this.search = this.query = query.trim();
    this.load(0);
  }

  load(offset: number, section = this.section) {
    this.request?.unsubscribe();
    this.section = this.service ? 'payments' : section;
    this.offset = offset;
    this.loading = true;
    this.hasMore = false;
    this.error = '';
    this.report = undefined;
    this.businesses = [];
    const error = () => {
      this.loading = false;
      this.error = this.businessId ? 'Unable to load this subscription.' : 'Unable to load ' + this.plural + '.';
    };
    if (this.businessId) {
      this.request = this.api.detail(this.category, this.businessId, this.section, offset).subscribe({
        next: report => {
          this.report = report;
          this.hasMore = report.hasMore;
          this.loading = false;
        },
        error,
      });
    } else {
      this.listOffset = offset;
      this.request = this.api.list(this.category, this.search, offset).subscribe({
        next: result => {
          this.businesses = result.items;
          this.hasMore = result.hasMore;
          this.loading = false;
        },
        error,
      });
    }
  }
}
