import { Component, OnInit, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { AdminOpsService, AdminBooking } from '../../core/services/admin-ops.service';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';

/// Dispute review: reports filed from the app (customer or worker) land on the
/// booking; this page lists them with full context and closes them with a
/// resolution note. Both parties receive a review notification.
@Component({
  selector: 'app-disputes',
  standalone: true,
  imports: [CommonModule, FormsModule, ReviewDialogDirective],
  template: `
    <h1 class="gx-page-title">Disputes & Reports</h1>
    <div class="gx-page-sub">Reports filed by customers and pros during or after jobs.</div>

    <div class="card">
      <div class="card-header gx-toolbar">
        <div class="form-check form-switch mb-0">
          <input class="form-check-input" type="checkbox" id="openOnly" [(ngModel)]="openOnly" (change)="load()">
          <label class="form-check-label" for="openOnly">Unresolved only</label>
        </div>
        <button class="btn btn-sm btn-outline-primary" [disabled]="loading" (click)="load()">
          <i class="bi bi-arrow-clockwise me-1"></i>Refresh
        </button>
      </div>
      @if (loading) { <p class="p-3 mb-0" role="status">Loading disputes…</p> }
      @if (failed) { <div class="alert alert-danger m-3" role="alert">Could not load disputes. Refresh to try again.</div> }
      <div class="table-responsive gx-records">
        <table class="table table-hover align-middle">
          <thead>
            <tr>
              <th scope="col">Filed</th>
              <th scope="col">Reporter</th>
              <th scope="col">Reason</th>
              <th scope="col">Booking</th>
              <th scope="col">Parties</th>
              <th scope="col">Status</th>
              <th scope="col" class="text-end">Actions</th>
            </tr>
          </thead>
          <tbody>
            @for (d of disputes; track d.id) {
              <tr>
                <td data-label="Filed">{{ d.disputedAt | date:'MMM d, HH:mm' }}</td>
                <td data-label="Reporter">
                  <span class="badge" [ngClass]="d.disputeReporterRole === 'CUSTOMER' ? 'bg-info' : 'bg-secondary'">
                    {{ d.disputeReporterRole }}
                  </span>
                </td>
                <td data-label="Reason">{{ d.disputeReason }}</td>
                <td data-label="Booking">
                  <div class="fw-bold">{{ d.skill || 'Booking #' + d.id.slice(0, 8) }}</div>
                  <div class="text-muted small">{{ d.status }}{{ d.serviceLocation ? ' · ' + d.serviceLocation : '' }}</div>
                </td>
                <td data-label="Parties" style="font-size: 12.5px">
                  <div><span class="text-muted">Customer</span> {{ d.customer?.name || '—' }}</div>
                  <div><span class="text-muted">Pro</span> {{ d.operator?.name || '—' }}</div>
                </td>
                <td data-label="Status">
                  @if (d.disputeResolvedAt) {
                    <span class="badge bg-success">Resolved</span>
                  } @else {
                    <span class="badge bg-warning">Open</span>
                  }
                </td>
                <td class="gx-record-actions text-end">
                  @if (!d.disputeResolvedAt) {
                    <button class="btn btn-sm btn-primary" (click)="openResolve(d)">Resolve</button>
                  } @else {
                    <span class="text-muted" style="font-size: 12px">{{ d.disputeResolution }}</span>
                  }
                </td>
              </tr>
            }
            @if (!loading && !failed && !disputes.length) {
              <tr>
                <td colspan="7">
                  <div class="gx-empty">
                    <i class="bi bi-flag"></i>
                    No {{ openOnly ? 'open ' : '' }}disputes. All clear.
                  </div>
                </td>
              </tr>
            }
          </tbody>
        </table>
      </div>
    </div>

    <!-- Resolve modal -->
    @if (resolving) {
      <dialog gxReviewDialog class="gx-dialog" aria-labelledby="resolve-title"
              (cancel)="saving ? $event.preventDefault() : resolving = null">
        <div class="modal-header">
          <h2 id="resolve-title" class="modal-title">Resolve report</h2>
          <button type="button" class="btn-close" aria-label="Close report" [disabled]="saving" (click)="resolving = null"></button>
        </div>
        <div class="modal-body">
          <p class="text-muted">
            "{{ resolving.disputeReason }}" — filed by {{ resolving.disputeReporterRole?.toLowerCase() }}
          </p>
          <label class="form-label" for="resolution-note">Resolution note</label>
          <textarea class="form-control" id="resolution-note" rows="3" [disabled]="saving" [readOnly]="alreadyResolved" [(ngModel)]="resolutionNote"></textarea>
          <p class="form-text mb-0">Both parties receive a review notification.</p>
          @if (alreadyResolved) {
            <p role="alert" class="text-danger mt-2">This report was already resolved. Your note was not saved.</p>
          } @else if (saveFailed) {
            <p role="alert" class="text-danger mt-2">Could not confirm the resolution. Refresh to check the dispute.</p>
          }
        </div>
        <div class="modal-footer">
          @if (alreadyResolved) {
            <button class="btn btn-primary" (click)="resolving = null">Close</button>
          } @else {
            <button class="btn btn-secondary" [disabled]="saving" (click)="resolving = null">Cancel</button>
            <button class="btn btn-primary" [disabled]="saving || !resolutionNote.trim()" (click)="resolve()">Mark resolved</button>
          }
        </div>
      </dialog>
    }
  `
})
export class DisputesComponent implements OnInit {
  private ops = inject(AdminOpsService);

  disputes: AdminBooking[] = [];
  private generation = 0;
  loading = false;
  failed = false;
  saving = false;
  saveFailed = false;
  alreadyResolved = false;
  openOnly = true;
  resolving: AdminBooking | null = null;
  resolutionNote = '';

  ngOnInit() {
    this.load();
  }

  load() {
    const generation = ++this.generation;
    this.loading = true;
    this.failed = false;
    this.disputes = [];
    this.ops.getDisputes(this.openOnly).subscribe({
      next: res => {
        if (generation !== this.generation) return;
        this.loading = false;
        this.disputes = res;
      },
      error: () => {
        if (generation !== this.generation) return;
        this.loading = false;
        this.failed = true;
      }
    });
  }

  openResolve(d: AdminBooking) {
    this.alreadyResolved = false;
    this.saveFailed = false;
    this.resolving = d;
    this.resolutionNote = '';
  }

  resolve() {
    if (!this.resolving || this.saving || this.alreadyResolved || !this.resolutionNote.trim()) return;
    this.saving = true;
    this.saveFailed = false;
    this.ops.resolveDispute(this.resolving.id, this.resolutionNote.trim()).subscribe({
      next: () => {
        this.saving = false;
        this.resolving = null;
        this.load();
      },
      error: error => {
        this.saving = false;
        if (error.status === 409) {
          this.alreadyResolved = true;
          this.load();
        } else {
          this.saveFailed = true;
        }
      }
    });
  }
}
