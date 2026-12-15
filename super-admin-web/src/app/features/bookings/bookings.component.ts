import { Component, OnInit, OnDestroy, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { Subscription } from 'rxjs';
import { AdminOpsService, AdminBooking } from '../../core/services/admin-ops.service';

/// Bookings monitor — the ops "is the marketplace working" screen.
/// Status filter + auto-refresh; flags requests stuck in REQUESTED > 2 min
/// (broadcast that nobody accepted yet).
@Component({
  selector: 'app-bookings',
  standalone: true,
  imports: [CommonModule, FormsModule],
  template: `
    <h1 class="gx-page-title">Bookings</h1>
    <div class="gx-page-sub">Live view of instant requests and jobs across the platform.</div>

    <div class="card">
      <div class="card-header gx-toolbar">
        <select class="form-select" aria-label="Booking status" [(ngModel)]="filter" (change)="load(1)">
          <option value="">All statuses</option>
          <option value="REQUESTED">Searching for a pro</option>
          <option value="ACCEPTED,ARRIVED,ACTIVE">In progress</option>
          <option value="COMPLETED">Completed</option>
          <option value="CANCELLED,REJECTED">Cancelled / Rejected</option>
        </select>
        <div class="gx-refresh-group d-flex align-items-center gap-3">
          <div class="form-check form-switch mb-0">
            <input class="form-check-input" type="checkbox" id="autoRef" [(ngModel)]="autoRefresh" (change)="toggleAuto()">
            <label class="form-check-label" for="autoRef" style="font-size: 13px">Auto-refresh</label>
          </div>
          <button class="btn btn-sm btn-outline-primary" [disabled]="loading" (click)="load()">
            <i class="bi bi-arrow-clockwise me-1"></i>Refresh
          </button>
        </div>
      </div>
      @if (loading && !bookings.length) { <div class="px-3 py-2 text-muted" role="status">Loading bookings…</div> }
      @if (failed) { <div class="alert alert-danger m-3" role="alert">Could not load bookings. Use Refresh to try again.</div> }
      <div class="table-responsive gx-records">
        <table class="table table-hover align-middle">
          <thead>
            <tr>
              <th scope="col">Created</th>
              <th scope="col">Service</th>
              <th scope="col">Customer</th>
              <th scope="col">Pro</th>
              <th scope="col">Amount</th>
              <th scope="col">Payment</th>
              <th scope="col">Status</th>
            </tr>
          </thead>
          <tbody>
            @for (b of bookings; track b.id) {
              <tr>
                <td data-label="Created">{{ b.createdAt | date:'MMM d, HH:mm' }}</td>
                <td class="gx-record-title">
                  <div class="fw-bold">{{ b.skill || b.type }}</div>
                  <div class="text-muted small"
                       [title]="b.description || ''">
                    {{ b.description || b.serviceLocation }}
                  </div>
                </td>
                <td data-label="Customer">{{ b.customer?.name || '—' }}</td>
                <td data-label="Pro">
                  @if (b.operator) {
                    {{ b.operator.name || 'Assigned' }}
                  } @else if (b.type === 'INSTANT' && b.status === 'REQUESTED') {
                    <span class="text-muted">broadcasting…</span>
                  } @else {
                    <span class="text-muted">Unassigned</span>
                  }
                </td>
                <td data-label="Amount" class="gx-money">{{ (b.totalAmount ?? b.amount) | currency:'INR':'symbol':'1.0-2' }}</td>
                <td data-label="Payment">
                  <span class="badge" [ngClass]="b.isPaid ? 'bg-success' : 'bg-secondary'">
                    {{ b.paymentMethod }}{{ b.isPaid ? ' · paid' : '' }}
                  </span>
                </td>
                <td data-label="Status">
                  <span class="badge" [ngClass]="statusClass(b)">{{ b.status }}</span>
                  @if (isStuck(b)) {
                    <span class="badge bg-danger ms-1" title="No pro accepted for over 2 minutes">stuck</span>
                  }
                  @if (b.disputedAt && !b.disputeResolvedAt) {
                    <span class="badge bg-warning ms-1">disputed</span>
                  }
                </td>
              </tr>
            }
            @if (!loading && !failed && !bookings.length) {
              <tr>
                <td colspan="7">
                  <div class="gx-empty">
                    <i class="bi bi-calendar-check"></i>
                    No bookings match this filter.
                  </div>
                </td>
              </tr>
            }
          </tbody>
        </table>
      </div>
      <div class="card-footer d-flex flex-wrap gap-3 justify-content-end align-items-center">
        <button class="btn btn-sm btn-outline-primary" [disabled]="loading || page <= 1" (click)="load(page - 1)">Previous</button>
        <span>Page {{ page }}</span>
        <button class="btn btn-sm btn-outline-primary" [disabled]="loading || !hasMore" (click)="load(page + 1)">Next</button>
      </div>
    </div>
  `
})
export class BookingsComponent implements OnInit, OnDestroy {
  private ops = inject(AdminOpsService);

  bookings: AdminBooking[] = [];
  filter = '';
  autoRefresh = false;
  page = 1;
  hasMore = false;
  loading = false;
  failed = false;
  private request?: Subscription;
  private timer: any = null;

  ngOnInit() {
    this.load();
  }

  ngOnDestroy() {
    this.request?.unsubscribe();
    if (this.timer) clearInterval(this.timer);
  }

  load(page?: number) {
    this.request?.unsubscribe();
    if (page != null) {
      this.page = page;
      this.bookings = [];
      this.hasMore = false;
    }
    this.loading = true;
    this.failed = false;
    this.request = this.ops.getBookings(this.filter || undefined, this.page).subscribe({
      next: res => {
        this.bookings = res.data;
        this.hasMore = res.hasMore;
        this.loading = false;
      },
      error: () => {
        this.failed = true;
        this.loading = false;
      },
    });
  }

  toggleAuto() {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
    if (this.autoRefresh) {
      this.timer = setInterval(() => { if (!this.loading) this.load(); }, 10000);
    }
  }

  statusClass(b: AdminBooking) {
    switch (b.status) {
      case 'COMPLETED': return 'bg-success';
      case 'CANCELLED':
      case 'REJECTED': return 'bg-danger';
      case 'REQUESTED':
      case 'PENDING': return 'bg-warning';
      default: return 'bg-info'; // ACCEPTED / ARRIVED / ACTIVE
    }
  }

  isStuck(b: AdminBooking): boolean {
    if (b.status !== 'REQUESTED' || b.operator || b.type !== 'INSTANT') return false;
    return Date.now() - new Date(b.createdAt).getTime() > 2 * 60 * 1000;
  }
}
