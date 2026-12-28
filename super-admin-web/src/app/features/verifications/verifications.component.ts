import { Component, HostListener, OnDestroy, OnInit, inject } from '@angular/core';
import { Subscription } from 'rxjs';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { AdminOpsService, ProJobStatus, WorkerVerification } from '../../core/services/admin-ops.service';
import { adminMediaUrl } from '../../core/media/admin-media-url';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import { ProReviewComponent } from './pro-review.component';

// A profile can have jobs in several queues even when the worker is verified.
@Component({
  selector: 'app-verifications',
  standalone: true,
  imports: [CommonModule, FormsModule, ReviewDialogDirective, ProReviewComponent],
  template: `
    <h1 class="gx-page-title">Worker Verifications</h1>
    <div class="gx-page-sub">Filter by job status to review applications and supporting documents.</div>

    <div class="card">
      <div class="card-header gx-toolbar">
        <select class="form-select" aria-label="Verification status" [(ngModel)]="filter" (change)="load()">
          <option value="PENDING">Pending</option>
          <option value="DOCUMENTS_REQUIRED">Additional documents required</option>
          <option value="VERIFIED">Approved</option>
          <option value="REJECTED">Rejected</option>
          <option value="">All</option>
        </select>
        <button class="btn btn-sm btn-outline-primary" [disabled]="loading || saving" (click)="load()">
          <i class="bi bi-arrow-clockwise me-1"></i>Refresh
        </button>
      </div>
      @if (decisionFailed) {
        <div class="alert alert-danger m-3" role="alert">
          Could not confirm the verification decision. Refresh to check the latest status.
        </div>
      }
      @if (loading) {
        <div class="p-3" role="status">Loading verifications…</div>
      } @else if (failed) {
        <div class="alert alert-danger m-3" role="alert">
          Could not load verifications. Refresh to try again.
        </div>
      }
      <div class="table-responsive gx-records">
        <table class="table table-hover align-middle">
          <thead>
            <tr>
              <th scope="col">Pro</th>
              <th scope="col">Skills</th>
              <th scope="col">Rate</th>
              <th scope="col">Languages</th>
              <th scope="col">Documents</th>
              <th scope="col">Status</th>
              <th scope="col" class="text-end">Actions</th>
            </tr>
          </thead>
          <tbody>
            @for (w of queue; track w.userId) {
              <tr>
                <td class="gx-record-title">
                  <div class="fw-bold">{{ w.name || 'Unnamed' }}</div>
                  <div class="text-muted" style="font-size: 12px">{{ w.phone }}</div>
                </td>
                <td data-label="Skills">{{ w.skills.join(', ') || '—' }}</td>
                <td data-label="Rate" class="gx-money">
                  @if (w.revision && w.skills.length > 1) { Per job } @else { ₹{{ w.hourlyRate }}/hr }
                </td>
                <td data-label="Languages">{{ w.languages.join(', ') || '—' }}</td>
                <td data-label="Documents">
                  <div class="d-flex gap-2 flex-wrap">
                    @if (w.revision) {
                      <span class="badge text-bg-light align-self-center">ID on file</span>
                    }
                    @for (doc of w.documents; track doc.label) {
                      @if (doc.url && !failedImages.has(doc.url)) {
                        <button type="button" class="gx-doc-thumb" [attr.aria-label]="'Preview ' + doc.label + ' for ' + w.name"
                                (click)="previewUrl = doc.url">
                          <img [src]="doc.url" loading="lazy" [alt]="doc.label" referrerpolicy="no-referrer"
                               (error)="failedImages.add(doc.url)">
                        </button>
                      } @else {
                        <span class="text-danger small">{{ doc.label }} unavailable</span>
                      }
                    } @empty {
                      @if (!w.revision) { <span class="text-muted">No documents</span> }
                    }
                  </div>
                </td>
                <td data-label="Status">
                  @if (w.jobCounts.length) {
                    <div class="d-flex flex-wrap gap-1">
                      @for (item of w.jobCounts; track item.label) {
                        <span class="badge" [ngClass]="item.style">{{ item.count }} {{ item.label }}</span>
                      }
                    </div>
                  } @else {
                    <span class="badge" [ngClass]="{
                      'text-bg-warning': w.verificationStatus === 'PENDING',
                      'bg-success': w.verificationStatus === 'VERIFIED',
                      'bg-danger': w.verificationStatus === 'REJECTED'
                    }">{{ w.verificationStatus }}</span>
                  }
                </td>
                <td class="gx-record-actions text-end">
                  <div class="gx-actions">
                    @if (w.revision) {
                      <button class="btn btn-sm btn-primary" [disabled]="loading || failed || saving"
                              (click)="reviewing = w">Review application</button>
                    } @else if (w.verificationStatus !== 'VERIFIED') {
                      <button class="btn btn-sm btn-primary" [disabled]="loading || failed || saving" (click)="decide(w, 'VERIFIED')">
                        <i class="bi bi-check-lg me-1"></i>Approve
                      </button>
                    }
                    @if (!w.revision && w.verificationStatus !== 'REJECTED') {
                      <button class="btn btn-sm btn-outline-danger" [disabled]="loading || failed || saving" (click)="decide(w, 'REJECTED')">Reject</button>
                    }
                  </div>
                </td>
              </tr>
            }
            @if (!loading && !failed && !queue.length) {
              <tr>
                <td colspan="7">
                  <div class="gx-empty">
                    <i class="bi bi-patch-check"></i>
                    @if (filter === 'DOCUMENTS_REQUIRED') { No document requests. }
                    @else { No {{ filter ? filter.toLowerCase() : '' }} verifications. }
                  </div>
                </td>
              </tr>
            }
          </tbody>
        </table>
      </div>
    </div>

    @if (reviewing) {
      <app-pro-review [worker]="reviewing" (closed)="reviewing = null" (saved)="load()" />
    }

    <!-- Document preview -->
    @if (previewUrl) {
      <dialog gxReviewDialog class="gx-dialog gx-doc-preview" aria-labelledby="preview-title" (cancel)="previewUrl = null"
              (click)="dismissBackdrop($event)">
        <div class="modal-header">
          <h2 id="preview-title" class="modal-title">Document preview</h2>
          <button type="button" class="btn-close" (click)="previewUrl = null" aria-label="Close preview"></button>
        </div>
        @if (failedImages.has(previewUrl)) {
          <p class="p-3" role="alert">This document could not be loaded.</p>
        } @else {
          <img [src]="previewUrl" referrerpolicy="no-referrer" alt="Document preview" (error)="failedImages.add(previewUrl)">
        }
      </dialog>
    }
  `
})
export class VerificationsComponent implements OnInit, OnDestroy {
  readonly failedImages = new Set<string>();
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

  queue: (WorkerVerification & {
    documents: { label: string; url: string | null }[];
    jobCounts: { label: string; style: string; count: number }[];
  })[] = [];
  filter = 'PENDING';
  reviewing: WorkerVerification | null = null;
  previewUrl: string | null = null;

  ngOnInit() {
    this.load();
  }

  @HostListener('document:visibilitychange')
  refreshOnReturn() {
    if (!document.hidden && !this.loading && !this.saving && !this.reviewing && !this.previewUrl) this.load();
  }

  private jobCounts(row: WorkerVerification) {
    if (!row.revision || !row.jobStatuses?.length) return [];
    const counts: Record<ProJobStatus, number> = { PENDING: 0, DOCUMENTS_REQUIRED: 0, APPROVED: 0, REJECTED: 0 };
    for (const status of row.jobStatuses) counts[status]++;
    return [
      { label: 'pending', style: 'text-bg-warning', count: counts.PENDING },
      { label: 'awaiting documents', style: 'text-bg-secondary', count: counts.DOCUMENTS_REQUIRED },
      { label: 'approved', style: 'bg-success', count: counts.APPROVED },
      { label: 'rejected', style: 'bg-danger', count: counts.REJECTED },
    ].filter(item => item.count > 0);
  }

  load() {
    this.request?.unsubscribe();
    this.decisionFailed = false;
    this.failed = false;
    this.loading = true;
    if (this.filter !== this.loadedFilter) this.queue = [];
    this.request = this.ops.getVerificationQueue(this.filter || undefined).subscribe({
      next: rows => {
        this.failedImages.clear();
        this.queue = rows.map(row => ({
          ...row,
          jobCounts: this.jobCounts(row),
          documents: [
            ...(row.photoUrl ? [{ label: 'Photo', url: adminMediaUrl(row.photoUrl) }] : []),
            ...row.certificates.map((file, index) => ({ label: 'Certificate ' + (index + 1), url: adminMediaUrl(file) })),
          ],
        }));
        this.loadedFilter = this.filter;
        this.loading = false;
      },
      error: () => {
        this.failed = true;
        this.loading = false;
      },
    });
  }

  dismissBackdrop(event: MouseEvent) {
    if (event.target === event.currentTarget) this.previewUrl = null;
  }

  decide(w: WorkerVerification, status: 'VERIFIED' | 'REJECTED') {
    if (this.saving) return;
    this.saving = true;
    this.decisionFailed = false;
    this.decision = this.ops.setWorkerVerification(w.userId, { status }).subscribe({
      next: () => {
        this.saving = false;
        this.load();
      },
      error: () => {
        this.saving = false;
        this.decisionFailed = true;
      },
    });
  }
}
