import { Component, OnInit, inject } from '@angular/core';
import { DatePipe, DecimalPipe } from '@angular/common';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { AdminHiringPage, AdminOpsService } from '../../core/services/admin-ops.service';

@Component({
  selector: 'app-business-hiring',
  standalone: true,
  imports: [DatePipe, DecimalPipe, RouterLink],
  template: `
    <a routerLink="/businesses" class="btn btn-sm btn-outline-secondary mb-3">
      <i class="bi bi-arrow-left me-1" aria-hidden="true"></i> Businesses
    </a>
    <h1 class="gx-page-title">Hiring requests</h1>
    @if (page) { <p class="gx-page-sub">{{ page.businessName }}</p> }
    @if (error) { <p class="alert alert-danger" role="alert">{{ error }}</p> }
    @if (loading) { <p role="status">Loading hiring requests…</p> }
    @if (page; as results) {
      <div class="card table-responsive gx-records mb-3">
        <table class="table align-middle mb-0">
          <thead>
            <tr><th scope="col">Job</th><th scope="col">Request</th><th scope="col">Candidate responses</th><th scope="col">Payment</th><th scope="col">Hiring Coins</th></tr>
          </thead>
          <tbody>
            @for (row of results.items; track row.kind + row.id) {
              <tr>
                <td class="gx-record-title">
                  <strong>{{ row.jobType || 'Hiring checkout' }}</strong>
                  <small class="d-block text-muted">{{ row.createdAt | date:'medium':'+0530' }} IST</small>
                  <small class="d-block text-muted">{{ row.id }}</small>
                </td>
                <td data-label="Request">
                  {{ row.kind === 'CHECKOUT' ? 'Checkout' : label(row.status) }}
                  @if (row.deadlineAt) {
                    <small class="d-block text-muted">Deadline {{ row.deadlineAt | date:'medium':'+0530' }} IST</small>
                  }
                </td>
                <td data-label="Responses">
                  @if (row.kind === 'REQUEST') {
                    <span>{{ row.interested }} interested / {{ row.candidateTarget }} target</span>
                    <small class="d-block text-muted">
                      {{ row.notified }} notified · {{ row.declined }} declined · {{ row.awaitingResponse }} awaiting reply
                    </small>
                  } @else { <span>—</span> }
                </td>
                <td data-label="Payment">
                  {{ label(row.paymentStatus) }}
                  @if (row.cashDue != null) {
                    <small class="d-block text-muted">Order amount ₹{{ row.cashDue | number:'1.0-2' }}</small>
                  }
                </td>
                <td data-label="Coins">
                  @if (row.fee != null) { <span>{{ row.fee | number:'1.0-2' }} fee</span> }
                  @if (row.creditApplied) {
                    <small class="d-block text-muted">
                      {{ row.creditApplied | number:'1.0-2' }}
                      {{ row.kind === 'REQUEST' ? 'applied' : row.creditReleasedAt ? 'released' : 'reserved at checkout' }}
                    </small>
                  }
                  @if (row.creditReturned) {
                    <small class="d-block text-success">{{ row.creditReturned | number:'1.0-2' }} returned</small>
                  }
                  @if (row.creditReviewPending) {
                    <small class="d-block text-muted">Awaiting deadline settlement</small>
                  }
                </td>
              </tr>
            } @empty {
              <tr><td colspan="5" class="text-center py-4 text-muted">No hiring requests or checkouts.</td></tr>
            }
          </tbody>
        </table>
      </div>
    }
    <div class="d-flex flex-wrap gap-2">
      <button type="button" class="btn btn-sm btn-outline-secondary" [disabled]="loading || offset === 0"
              (click)="load(offset - 50)">Previous</button>
      <button type="button" class="btn btn-sm btn-outline-secondary" [disabled]="loading || !page?.hasMore"
              (click)="load(offset + 50)">Next</button>
      <button type="button" class="btn btn-sm btn-outline-primary" [disabled]="loading"
              (click)="load(offset)">Refresh</button>
    </div>
  `,
})
export class BusinessHiringComponent implements OnInit {
  private readonly ops = inject(AdminOpsService);
  private readonly id = inject(ActivatedRoute).snapshot.paramMap.get('id') ?? '';
  page: AdminHiringPage | null = null;
  offset = 0;
  loading = false;
  error = '';

  ngOnInit(): void {
    this.load(0);
  }

  load(offset: number): void {
    if (this.loading || offset < 0) return;
    this.loading = true;
    this.error = '';
    this.ops.businessHiring(this.id, offset).subscribe({
      next: page => {
        this.page = page;
        this.offset = offset;
        this.loading = false;
      },
      error: () => {
        this.error = 'Could not load hiring requests for this business.';
        this.loading = false;
      },
    });
  }

  label(value: string | null | undefined): string {
    if (value === 'CREATED') return 'Awaiting payment';
    if (value === 'CREDITED') return 'Confirmed';
    if (value === 'COINS_ONLY') return 'Paid with Hiring Coins';
    return value ? value.toLowerCase().replaceAll('_', ' ') : '—';
  }
}
