import { Component, OnInit, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';
import { AdminOpsService, AdminBusiness } from '../../core/services/admin-ops.service';

/// Business moderation: listings created from the app land as PENDING with an
/// optional registration/tax document; verify, request changes, or reject them here.
@Component({
  selector: 'app-businesses',
  standalone: true,
  imports: [CommonModule, FormsModule, RouterLink],
  template: `
    <h1 class="gx-page-title">Businesses</h1>
    <div class="gx-page-sub">Review and moderate business listings.</div>

    <div class="card">
      <div class="card-header gx-toolbar">
        <select class="form-select" aria-label="Business status" [disabled]="saving" [(ngModel)]="filter" (change)="load()">
          <option value="PENDING">Pending</option>
          <option value="NEEDS_CHANGES">Needs changes</option>
          <option value="VERIFIED">Verified</option>
          <option value="REJECTED">Rejected</option>
          <option value="">All</option>
        </select>
        <form class="input-group w-auto flex-grow-1" (ngSubmit)="search()">
          <input class="form-control" type="search" name="query" [(ngModel)]="query" maxlength="100"
                 placeholder="Business name or ID" aria-label="Search businesses">
          <button type="submit" class="btn btn-outline-primary" [disabled]="saving">Search</button>
        </form>
        <button class="btn btn-sm btn-outline-primary" [disabled]="loading || saving" (click)="load()">
          <i class="bi bi-arrow-clockwise me-1"></i>Refresh
        </button>
      </div>
      @if (loading) {
        <p class="p-3 mb-0" role="status">Loading businesses…</p>
      } @else if (failed) {
        <div class="alert alert-danger m-3" role="alert">Could not load businesses. Refresh to try again.</div>
      }
      <div class="table-responsive gx-records">
        <table class="table table-hover align-middle">
          <thead>
            <tr>
              <th scope="col">Business</th>
              <th scope="col">Type</th>
              <th scope="col">Owner</th>
              <th scope="col">Location</th>
              <th scope="col">Document</th>
              <th scope="col">Status</th>
              <th scope="col" class="text-end">Actions</th>
            </tr>
          </thead>
          <tbody>
            @for (b of businesses; track b.id) {
              <tr>
                <td class="gx-record-title">
                  <div class="fw-bold">{{ b.name }}</div>
                  <div class="text-muted small">{{ b.description || '' }}</div>
                  @if (b.type === 'HIRING' && b.hiringProfile) {
                    <div class="text-muted mt-1 small">
                      @if (profileStr(b, 'roleInBusiness')) {
                        Role: {{ profileStr(b, 'roleInBusiness') }}<br>
                      }
                      @if (profileStr(b, 'registrationType')) {
                        {{ profileStr(b, 'registrationType') }}
                        @if (profileStr(b, 'registrationNumber')) {
                          · {{ profileStr(b, 'registrationNumber') }}
                        }
                        <br>
                      }
                      @if (profileStr(b, 'workEmail')) {
                        {{ profileStr(b, 'workEmail') }}<br>
                      }
                    </div>
                  }
                  @if (profileStr(b, 'reviewNote')) {
                    <div class="text-warning-emphasis small mt-1">Review note · {{ profileStr(b, 'reviewNote') }}</div>
                  }
                </td>
                <td data-label="Type">
                  <span class="badge bg-secondary">{{ b.type }}</span>
                  @if (b.type === 'HIRING' && b.hiringProfile?.['employerKind']) {
                    <div class="text-muted" style="font-size: 11px; max-width: 160px">
                      {{ b.hiringProfile?.['employerKind'] }}
                      @if (b.hiringProfile?.['industries']) {
                        · {{ asList(b.hiringProfile?.['industries']).join(', ') }}
                      }
                    </div>
                  }
                </td>
                <td data-label="Owner">
                  <div>{{ b.owner?.name || '—' }}</div>
                  <div class="text-muted" style="font-size: 12px">{{ b.owner?.phoneNumber || '' }}</div>
                </td>
                <td data-label="Location">{{ b.location || '—' }}</td>
                <td data-label="Document">
                  @if (b.documentUrl) {
                    <button type="button" class="btn btn-sm btn-outline-secondary"
                      (click)="downloadDocument(b)">Download document</button>
                  } @else {
                    <span class="text-muted">None</span>
                  }
                  @if (documentErrorId === b.id) {
                    <div class="text-danger small mt-2" role="alert">Document download failed.</div>
                  }
                </td>
                <td data-label="Status">
                  <span class="badge" [ngClass]="{
                    'bg-warning': b.status === 'PENDING' || b.status === 'NEEDS_CHANGES',
                    'bg-success': b.status === 'VERIFIED',
                    'bg-danger': b.status === 'REJECTED'
                  }">{{ b.status.replaceAll('_', ' ') | titlecase }}</span>
                </td>
                <td class="gx-record-actions text-end">
                  @if (needsId === b.id) {
                    <div class="text-start gx-business-note">
                      <label [for]="'reason-' + b.id">{{ reviewAction === 'REJECTED' ? 'Reason for rejection' : 'Changes needed' }}</label>
                      <textarea class="form-control form-control-sm mb-2" rows="3" [id]="'reason-' + b.id" [disabled]="saving"
                        [(ngModel)]="needsNote"
                        placeholder="e.g. Business registration document is unclear."></textarea>
                      <div class="gx-actions">
                        <button class="btn btn-sm" [class]="reviewAction === 'REJECTED' ? 'btn-danger' : 'btn-primary'"
                                [disabled]="saving || !needsNote.trim()" (click)="requestChanges(b)">
                          {{ reviewAction === 'REJECTED' ? 'Confirm rejection' : 'Send' }}
                        </button>
                        <button class="btn btn-sm btn-outline-secondary" [disabled]="saving"
                                (click)="needsId = decisionErrorId = null">Cancel</button>
                      </div>
                    </div>
                  } @else {
                    <div class="gx-actions">
                      @if (b.type === 'HIRING') {
                        <a class="btn btn-sm btn-outline-primary" [routerLink]="['/businesses', b.id, 'hiring']">Hiring requests</a>
                      }
                      @if (b.status !== 'VERIFIED') {
                        <button class="btn btn-sm btn-primary" [disabled]="saving" (click)="decide(b, 'VERIFIED')">
                          <i class="bi bi-check-lg me-1"></i>Verify
                        </button>
                        <button class="btn btn-sm btn-outline-secondary" [disabled]="saving" (click)="openNeeds(b)">Needs changes</button>
                      }
                      @if (b.status !== 'REJECTED') {
                        <button class="btn btn-sm btn-outline-danger" [disabled]="saving" (click)="openNeeds(b, 'REJECTED')">Reject</button>
                      }
                    </div>
                  }
                  @if (decisionErrorId === b.id) {
                    <div class="text-danger small mt-2" role="alert">Could not confirm this decision. Refresh to check its status.</div>
                  }
                </td>
              </tr>
            }
            @if (!loading && !failed && !businesses.length) {
              <tr>
                <td colspan="7">
                  <div class="gx-empty">
                    <i class="bi bi-shop"></i>
                    No businesses match this filter.
                  </div>
                </td>
              </tr>
            }
          </tbody>
        </table>
      </div>
    </div>

  `
})
export class BusinessesComponent implements OnInit {
  private ops = inject(AdminOpsService);

  businesses: AdminBusiness[] = [];
  filter = 'PENDING';
  query = '';
  private loadGeneration = 0;
  loading = false;
  failed = false;
  saving = false;
  documentErrorId: string | null = null;
  decisionErrorId: string | null = null;
  needsId: string | null = null;
  needsNote = '';
  reviewAction: 'NEEDS_CHANGES' | 'REJECTED' = 'NEEDS_CHANGES';

  ngOnInit() {
    this.load();
  }

  load() {
    const generation = ++this.loadGeneration;
    this.loading = true;
    this.failed = false;
    this.documentErrorId = this.decisionErrorId = this.needsId = null;
    this.businesses = [];
    this.ops.getBusinesses(this.filter || undefined, this.query.trim()).subscribe({
      next: res => {
        if (generation !== this.loadGeneration) return;
        this.loading = false;
        this.businesses = res;
      },
      error: () => {
        if (generation !== this.loadGeneration) return;
        this.loading = false;
        this.failed = true;
      },
    });
  }

  search() {
    if (this.query.trim()) this.filter = '';
    this.load();
  }

  decide(b: AdminBusiness, status: AdminBusiness['status'], note?: string) {
    if (this.saving) return;
    this.saving = true;
    this.decisionErrorId = null;
    this.ops.setBusinessStatus(b.id, status, note).subscribe({
      next: () => {
        this.saving = false;
        this.load();
      },
      error: () => {
        this.saving = false;
        this.decisionErrorId = b.id;
      },
    });
  }

  openNeeds(b: AdminBusiness, action: 'NEEDS_CHANGES' | 'REJECTED' = 'NEEDS_CHANGES') {
    this.decisionErrorId = null;
    this.needsId = b.id;
    this.reviewAction = action;
    this.needsNote = this.profileStr(b, 'reviewNote');
  }

  requestChanges(b: AdminBusiness) {
    const note = this.needsNote.trim();
    if (!note) return;
    this.decide(b, this.reviewAction, note);
  }

  asList(v: unknown): string[] {
    return Array.isArray(v) ? v.map((item) => String(item)) : [];
  }

  profileStr(b: AdminBusiness, key: string): string {
    const value = b.hiringProfile?.[key];
    return value == null ? '' : String(value);
  }

  downloadDocument(business: AdminBusiness): void {
    this.documentErrorId = null;
    this.ops.businessVerificationDocument(business.id).subscribe({
      next: (file) => {
        const url = URL.createObjectURL(file);
        const link = document.createElement('a');
        const extensions: Record<string, string> = {
          'application/pdf': 'pdf', 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp',
        };
        link.href = url;
        link.download = `verification-${business.id}.${extensions[file.type] ?? 'bin'}`;
        link.click();
        setTimeout(() => URL.revokeObjectURL(url), 1000);
      },
      error: () => this.documentErrorId = business.id,
    });
  }
}
