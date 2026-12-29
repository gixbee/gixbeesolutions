import { CommonModule } from '@angular/common';
import { HttpClient, HttpErrorResponse } from '@angular/common/http';
import { Component, HostListener, OnDestroy, OnInit, inject } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { Observable, Subscription } from 'rxjs';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import { AuthService } from '../../core/services/auth.service';

const endpoint = '/api/messages/admin/chat-reports';
const pageSize = 25;

interface Page<T> { items: T[]; hasMore: boolean }
interface Report {
  id: string;
  reason: string;
  reporter: string;
  createdAt: string;
  position: string;
  status: 'OPEN' | 'RESOLVED' | 'DISMISSED';
}
interface Deadline { now: string; deleteAt: string }
interface Review extends Deadline {
  reporterId: string;
  reportedId: string;
  details: string | null;
  status: Report['status'];
  reviewedBy: string | null;
  reviewedAt: string | null;
  resolution: string | null;
  hold: { id: string; until: string; reason: string | null; reference: string | null } | null;
  events: { actor: string; action: string; at: string }[];
}
interface Message { body: string; at: string; sender: string }

@Component({
  selector: 'app-chat-reports',
  standalone: true,
  imports: [CommonModule, FormsModule, ReviewDialogDirective],
  templateUrl: './chat-reports.component.html',
  styles: [`
    .gx-dialog { width: min(640px, 94vw); }
    .notes { white-space: pre-wrap; overflow-wrap: anywhere; }
    .transcript { max-height: 38dvh; overflow-y: auto; }
    .form-control { min-width: 0; max-width: 100%; }
  `],
})
export class ChatReportsComponent implements OnInit, OnDestroy {
  private http = inject(HttpClient);
  private request?: Subscription;
  private transcriptRequest?: Subscription;
  private timer?: ReturnType<typeof setTimeout>;
  readonly superAdmin = inject(AuthService).isSuperAdmin();
  readonly pageSize = pageSize;
  busy = false;
  error = '';
  success = '';
  closed = false;
  offset = 0;
  queue?: Page<Report>;
  current?: Report;
  review?: Review;
  messages?: Page<Message>;
  messageOffset = 0;
  expired = true;
  note = '';
  reference = '';
  reason = '';
  end = '';

  ngOnInit(): void { this.load(); }

  ngOnDestroy(): void {
    this.request?.unsubscribe();
    this.close();
  }

  load(closed = this.closed, offset = this.offset): void {
    if (this.busy) return;
    this.queue = undefined;
    this.closed = closed;
    this.offset = offset;
    this.run(this.http.get<Page<Report>>(endpoint, { params: { closed, offset } }), page => {
      if (!page.items.length && offset) this.load(closed, offset - pageSize);
      else this.queue = page;
    });
  }

  open(report: Report): void {
    if (this.busy) return;
    this.success = '';
    const start = Date.now();
    this.run(this.http.post<Review>(endpoint + '/' + report.id, { action: 'VIEW' }), review => {
      this.current = report;
      this.review = review;
      this.watchExpiry(review, start);
    });
  }

  showMessages(offset = 0): void {
    if (this.busy || !this.current || this.review?.status !== 'OPEN' || this.expired) return;
    const start = Date.now();
    this.messages = undefined;
    this.transcriptRequest = this.run(this.http.post<Page<Message> & Deadline>(endpoint + '/' + this.current.id, {
      action: 'MESSAGES', offset,
    }), result => {
      this.watchExpiry(result, start);
      this.messageOffset = offset;
      if (!this.expired && !document.hidden) this.messages = result;
    });
  }

  @HostListener('document:visibilitychange')
  hideMessages(): void {
    // A late response must not reopen a hidden or expired transcript.
    if (this.transcriptRequest && !this.transcriptRequest.closed) {
      this.transcriptRequest.unsubscribe();
      this.busy = false;
    }
    this.messages = undefined;
  }

  private watchExpiry(data: Deadline, start: number): void {
    clearTimeout(this.timer);
    // Estimate conservatively from server time, counting the full request round trip.
    const deadline = start + Date.parse(data.deleteAt) - Date.parse(data.now);
    const check = () => {
      const remaining = deadline - Date.now();
      this.expired = !(remaining > 0);
      if (this.expired) this.hideMessages();
      else this.timer = setTimeout(check, Math.min(remaining, 86_400_000));
    };
    check();
  }

  close(): void {
    clearTimeout(this.timer);
    this.current = this.review = this.messages = undefined;
    this.note = this.reference = this.end = this.reason = this.error = '';
  }

  decide(action: 'RESOLVED' | 'DISMISSED'): void {
    if (this.review?.status !== 'OPEN' || !this.note.trim()) return;
    this.save({ action, note: this.note.trim() }, action === 'RESOLVED' ? 'Report resolved.' : 'Report dismissed.');
  }

  changeHold(): void {
    if (!this.superAdmin || !this.review || !this.reason.trim()) return;
    const reason = this.reason.trim();
    if (this.review.hold) {
      if (window.confirm('Release this order? Expired messages may then be permanently deleted.')) {
        this.save({ action: 'RELEASE', id: this.review.hold.id, reason }, 'Preservation order released.');
      }
      return;
    }
    if (this.expired || !this.reference.trim()) return;
    const until = new Date(this.end);
    if (!(until.getTime() > Date.now())) {
      this.error = 'Choose a future end date and time.';
      return;
    }
    if (window.confirm('Confirm this preservation is legally required until ' + until.toLocaleString() + '.')) {
      this.save({ action: 'PRESERVE', reference: this.reference.trim(), reason, until: until.toISOString() },
        'Preservation order recorded.');
    }
  }

  private save(payload: object, message: string): void {
    if (!this.current || this.busy) return;
    this.hideMessages();
    this.run(this.http.post(endpoint + '/' + this.current.id, payload), () => {
      this.close();
      this.success = message;
      this.load();
    });
  }

  private run<T>(request: Observable<T>, receive: (value: T) => void): Subscription {
    this.busy = true;
    this.error = '';
    this.request = request.subscribe({
      next: result => {
        this.busy = false;
        receive(result);
      },
      error: (err: HttpErrorResponse) => {
        this.busy = false;
        this.hideMessages();
        this.error = typeof err.error?.message === 'string'
          ? err.error.message : 'Unable to complete the request. Refresh the queue and try again.';
      },
    });
    return this.request;
  }
}
