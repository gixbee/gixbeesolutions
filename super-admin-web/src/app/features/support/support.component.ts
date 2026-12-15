import { Component, OnInit, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { HttpClient } from '@angular/common/http';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';

interface SupportTicket {
  id: string;
  subject: string;
  message: string;
  status: 'OPEN' | 'RESOLVED';
  reply: string | null;
  createdAt?: string;
  userId?: string;
  user?: { id: string; name: string; phoneNumber?: string };
}

/// Support inbox: general (non-booking) issues filed from the app's
/// Help & Support screen. Replying resolves the ticket.
@Component({
  selector: 'app-support',
  standalone: true,
  imports: [CommonModule, FormsModule, ReviewDialogDirective],
  template: `
    <h1 class="gx-page-title">Support Inbox</h1>
    <div class="gx-page-sub">Tickets filed by users from Help & Support.</div>

    <div class="card">
      <div class="card-header gx-toolbar">
        <select class="form-select" aria-label="Ticket status" [(ngModel)]="filter" (change)="load()">
          <option value="OPEN">Open</option>
          <option value="RESOLVED">Resolved</option>
          <option value="">All</option>
        </select>
        <button class="btn btn-sm btn-outline-primary" [disabled]="loading" (click)="load()">
          <i class="bi bi-arrow-clockwise me-1"></i>Refresh
        </button>
      </div>
      @if (loading) { <p class="p-3 mb-0" role="status">Loading tickets…</p> }
      @if (failed) { <div class="alert alert-danger m-3" role="alert">Could not load tickets. Refresh to try again.</div> }
      <div class="table-responsive gx-records">
        <table class="table table-hover align-middle">
          <thead>
            <tr>
              <th scope="col">Ticket</th>
              <th scope="col">User</th>
              <th scope="col">Subject</th>
              <th scope="col">Message</th>
              <th scope="col">Status</th>
              <th scope="col" class="text-end">Actions</th>
            </tr>
          </thead>
          <tbody>
            @for (t of tickets; track t.id) {
              <tr>
                <td data-label="Ticket">
                  <span [title]="t.id">#{{ t.id.slice(0, 8) }}</span>
                  @if (t.createdAt) {
                    <div class="text-muted small">{{ t.createdAt | date:'MMM d, HH:mm' }}</div>
                  }
                </td>
                <td data-label="User">
                  <div class="fw-bold">{{ t.user?.name || t.userId || '—' }}</div>
                  <div class="text-muted" style="font-size: 12px">{{ t.user?.phoneNumber || '' }}</div>
                </td>
                <td data-label="Subject" class="fw-semibold">{{ t.subject }}</td>
                <td data-label="Message">
                  <div>{{ t.message }}</div>
                  @if (t.reply) {
                    <div class="text-muted mt-1" style="font-size: 12px">
                      <i class="bi bi-reply"></i> {{ t.reply }}
                    </div>
                  }
                </td>
                <td data-label="Status">
                  <span class="badge" [ngClass]="t.status === 'RESOLVED' ? 'bg-success' : 'bg-warning'">
                    {{ t.status }}
                  </span>
                </td>
                <td class="gx-record-actions text-end">
                  @if (t.status === 'OPEN') {
                    <button class="btn btn-sm btn-primary" (click)="openReply(t)">Reply & resolve</button>
                  }
                </td>
              </tr>
            }
            @if (!loading && !failed && !tickets.length) {
              <tr>
                <td colspan="6">
                  <div class="gx-empty">
                    <i class="bi bi-inbox"></i>
                    No {{ filter ? filter.toLowerCase() : '' }} tickets.
                  </div>
                </td>
              </tr>
            }
          </tbody>
        </table>
      </div>
    </div>

    @if (replying) {
      <dialog gxReviewDialog class="gx-dialog" aria-labelledby="reply-title"
              (cancel)="sending ? $event.preventDefault() : replying = null">
        <div class="modal-header">
          <h2 id="reply-title" class="modal-title">Reply to "{{ replying.subject }}"</h2>
          <button type="button" class="btn-close" aria-label="Close reply" [disabled]="sending" (click)="replying = null"></button>
        </div>
        <div class="modal-body">
          <p class="text-muted">{{ replying.message }}</p>
          <label class="form-label" for="support-reply">Reply shown in the user's app</label>
          <textarea id="support-reply" class="form-control" rows="4" [disabled]="sending" [(ngModel)]="replyText"></textarea>
          @if (sendFailed) { <p role="alert" class="text-danger mt-2">Could not confirm the reply. Refresh to check the ticket.</p> }
        </div>
        <div class="modal-footer">
          <button class="btn btn-secondary" [disabled]="sending" (click)="replying = null">Cancel</button>
          <button class="btn btn-primary" [disabled]="sending || !replyText.trim()" (click)="send()">Send & resolve</button>
        </div>
      </dialog>
    }
  `
})
export class SupportComponent implements OnInit {
  private http = inject(HttpClient);

  tickets: SupportTicket[] = [];
  private generation = 0;
  loading = false;
  failed = false;
  sending = false;
  sendFailed = false;
  filter = 'OPEN';
  replying: SupportTicket | null = null;
  replyText = '';

  ngOnInit() {
    this.load();
  }

  load() {
    const generation = ++this.generation;
    this.loading = true;
    this.failed = false;
    this.tickets = [];
    const params: any = { page: '1', limit: '100' };
    if (this.filter) params.status = this.filter;
    this.http.get<{data: SupportTicket[]} | SupportTicket[]>('/api/support/admin/all', { params }).subscribe({
      next: res => {
        if (generation !== this.generation) return;
        this.loading = false;
        this.tickets = Array.isArray(res) ? res : res.data;
      },
      error: () => {
        if (generation !== this.generation) return;
        this.loading = false;
        this.failed = true;
      }
    });
  }

  openReply(t: SupportTicket) {
    this.sendFailed = false;
    this.replying = t;
    this.replyText = '';
  }

  send() {
    if (!this.replying || this.sending || !this.replyText.trim()) return;
    this.sending = true;
    this.sendFailed = false;
    this.http
      .patch(`/api/support/admin/${this.replying.id}/resolve`, { reply: this.replyText.trim() })
      .subscribe({
        next: () => {
          this.sending = false;
          this.replying = null;
          this.load();
        },
        error: () => {
          this.sending = false;
          this.sendFailed = true;
        }
      });
  }
}
