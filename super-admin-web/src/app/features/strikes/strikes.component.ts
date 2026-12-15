import { Component, OnDestroy, OnInit, inject } from '@angular/core';
import { Subscription } from 'rxjs';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { AdminOpsService, WorkerStrike } from '../../core/services/admin-ops.service';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';

/// Strike appeals review: every strike a pro receives carries a written
/// reason and can be appealed once. This queue shows appeals awaiting a
/// human decision (default) or the full ledger. Overturning removes the
/// strike from the pro's count — dropping them under the suspension
/// threshold unblocks Go Live immediately; upholding keeps it. Either way
/// the pro is notified with the note written here, so write it FOR THEM.
@Component({
  selector: 'app-strikes',
  standalone: true,
  imports: [CommonModule, FormsModule, ReviewDialogDirective],
  template: `
    <h1 class="gx-page-title">Strike Appeals</h1>
    <div class="gx-page-sub">
      Review appeals from pros. Three active strikes suspend access to Go Live.
    </div>

    <div class="card">
      <div class="card-header gx-toolbar">
        <div class="btn-group" role="group" aria-label="Strike filters">
          <button class="btn"
                  [attr.aria-pressed]="filter === 'APPEALED'"
                  [ngClass]="filter === 'APPEALED' ? 'btn-primary' : 'btn-outline-primary'"
                  (click)="setFilter('APPEALED')">
            Awaiting review
          </button>
          <button class="btn"
                  [attr.aria-pressed]="filter === ''"
                  [ngClass]="filter === '' ? 'btn-primary' : 'btn-outline-primary'"
                  (click)="setFilter('')">
            All strikes
          </button>
        </div>
        <button class="btn btn-sm btn-outline-primary" [disabled]="loading" (click)="load()">
          <i class="bi bi-arrow-clockwise me-1"></i>Refresh
        </button>
      </div>
      @if (loading) {
        <div class="p-3" role="status">Loading strikes…</div>
      } @else if (failed) {
        <div class="alert alert-danger m-3" role="alert">
          Could not load strikes. Refresh to try again.
        </div>
      }
      <div class="table-responsive gx-records">
        <table class="table table-hover align-middle">
          <thead>
            <tr>
              <th scope="col">Issued</th>
              <th scope="col">Type</th>
              <th scope="col">Reason given to the pro</th>
              <th scope="col">Pro's appeal</th>
              <th scope="col">Status</th>
              <th scope="col" class="text-end">Actions</th>
            </tr>
          </thead>
          <tbody>
            @for (s of strikes; track s.id) {
              <tr>
                <td data-label="Issued">
                  <div>{{ s.createdAt | date:'MMM d, HH:mm' }}</div>
                  @if (s.bookingId) {
                    <div class="text-muted" style="font-size: 11px">bk {{ s.bookingId.slice(0, 8) }}…</div>
                  }
                </td>
                <td data-label="Type">
                  <span class="badge"
                        [ngClass]="{
                          'bg-warning text-dark': s.type === 'GPS_FORFEIT',
                          'bg-danger': s.type === 'NO_SHOW',
                          'bg-secondary': s.type === 'ADMIN'
                        }">
                    {{ typeLabels[s.type] || s.type }}
                  </span>
                </td>
                <td data-label="Reason" style="font-size: 13px">{{ s.reason }}</td>
                <td data-label="Appeal" style="font-size: 13px">
                  @if (s.appealMessage) {
                    <div>"{{ s.appealMessage }}"</div>
                    <div class="text-muted" style="font-size: 11px">{{ s.appealedAt | date:'MMM d, HH:mm' }}</div>
                  } @else {
                    <span class="text-muted">Not appealed</span>
                  }
                </td>
                <td data-label="Status">
                  <span class="badge"
                        [ngClass]="{
                          'bg-warning text-dark': s.status === 'ACTIVE',
                          'bg-info': s.status === 'APPEALED',
                          'bg-success': s.status === 'OVERTURNED',
                          'bg-danger': s.status === 'UPHELD'
                        }">
                    {{ s.status }}
                  </span>
                </td>
                <td class="gx-record-actions text-end">
                  @if (s.status === 'APPEALED') {
                    <button class="btn btn-sm btn-primary" [disabled]="saving || loading || failed" (click)="openReview(s)">Review</button>
                  } @else {
                    <span class="text-muted" style="font-size: 12px">{{ s.resolutionNote || '—' }}</span>
                  }
                </td>
              </tr>
            }
            @if (!loading && !failed && !strikes.length) {
              <tr>
                <td colspan="6">
                  <div class="gx-empty">
                    <i class="bi bi-shield-check"></i>
                    {{ filter === 'APPEALED' ? 'No appeals awaiting review.' : 'No strikes recorded.' }}
                  </div>
                </td>
              </tr>
            }
          </tbody>
        </table>
      </div>
    </div>

    <!-- Review modal -->
    @if (reviewing) {
      <dialog gxReviewDialog class="gx-dialog" aria-labelledby="strike-title"
              (cancel)="saving ? $event.preventDefault() : reviewing = null">
        <div class="modal-header">
          <h2 id="strike-title" class="modal-title">Review strike</h2>
          <button type="button" class="btn-close" aria-label="Close review" [disabled]="saving" (click)="reviewing = null"></button>
        </div>
        <div class="modal-body">
          <p style="font-size: 13px"><strong>Strike:</strong> {{ reviewing.reason }}</p>
          @if (reviewing.appealMessage) {
            <p class="text-muted" style="font-size: 13px">
              <strong>Pro's appeal:</strong> "{{ reviewing.appealMessage }}"
            </p>
          } @else {
            <p class="text-muted" style="font-size: 13px">The pro has not appealed this strike.</p>
          }
          <label class="form-label" for="strike-note">Note to the pro (sent with the outcome)</label>
          <textarea class="form-control" id="strike-note" rows="3" maxlength="1000" [disabled]="saving" [(ngModel)]="reviewNote"
                    placeholder="e.g. Verified the GPS outage in system logs — strike removed."></textarea>
        </div>
        @if (decisionFailed) {
          <div class="alert alert-danger mx-3" role="alert">
            Could not confirm this decision. Refresh the queue before trying again.
          </div>
        }
        <div class="modal-footer">
          <button class="btn btn-secondary" [disabled]="saving" (click)="reviewing = null">Cancel</button>
          <button class="btn btn-outline-danger" [disabled]="saving" (click)="resolve(false)">
            <i class="bi bi-hand-thumbs-down me-1"></i>Uphold strike
          </button>
          <button class="btn btn-success" [disabled]="saving" (click)="resolve(true)">
            <i class="bi bi-hand-thumbs-up me-1"></i>Overturn (remove)
          </button>
        </div>
      </dialog>
    }
  `
})
export class StrikesComponent implements OnInit, OnDestroy {
  private ops = inject(AdminOpsService);
  private request?: Subscription;
  private decision?: Subscription;
  private loadedFilter?: string;
  loading = false;
  failed = false;
  saving = false;
  decisionFailed = false;

  ngOnDestroy() {
    this.request?.unsubscribe();
    this.decision?.unsubscribe();
  }

  strikes: WorkerStrike[] = [];
  filter = 'APPEALED';
  reviewing: WorkerStrike | null = null;
  reviewNote = '';

  readonly typeLabels: Record<string, string> = {
    GPS_FORFEIT: 'GPS forfeit',
    NO_SHOW: 'No-show',
    ADMIN: 'Policy',
  };

  ngOnInit() {
    this.load();
  }

  setFilter(f: string) {
    this.filter = f;
    this.load();
  }

  load() {
    this.request?.unsubscribe();
    this.failed = false;
    this.loading = true;
    if (this.filter !== this.loadedFilter) this.strikes = [];
    this.request = this.ops.getStrikes(this.filter || undefined).subscribe({
      next: rows => {
        this.strikes = rows;
        this.loadedFilter = this.filter;
        this.loading = false;
      },
      error: () => {
        this.failed = true;
        this.loading = false;
      },
    });
  }

  openReview(s: WorkerStrike) {
    this.decisionFailed = false;
    this.reviewing = s;
    this.reviewNote = '';
  }

  resolve(overturn: boolean) {
    if (!this.reviewing || this.saving) return;
    this.saving = true;
    this.decisionFailed = false;
    this.decision = this.ops
      .resolveStrike(this.reviewing.id, overturn, this.reviewNote.trim() || undefined)
      .subscribe({
        next: () => {
          this.saving = false;
          this.reviewing = null;
          this.load();
        },
        error: () => {
          this.saving = false;
          this.decisionFailed = true;
        },
      });
  }
}
