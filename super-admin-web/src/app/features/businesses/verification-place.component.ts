import { Component, DestroyRef, EventEmitter, Input, OnChanges, Output, SimpleChanges, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { Subscription, switchMap, timer } from 'rxjs';
import { BusinessVerificationService, VerificationOption } from '../../core/services/business-verification.service';

@Component({
  selector: 'app-verification-place',
  standalone: true,
  imports: [FormsModule],
  styles: [`:host { min-width: 0; } .form-label { display: block; margin: 0; }
            select { margin-top: 6px; } .btn-link { padding: 4px 0; }`],
  template: `
    <label class="form-label">{{ city ? 'City / location' : 'District' }}
      <select class="form-select" [disabled]="!enabled || loading" [ngModel]="selection"
              [compareWith]="sameId" (ngModelChange)="selectionChange.emit($event)">
        <option [ngValue]="null">{{ city ? 'All cities and locations' : 'All districts' }}</option>
        @if (selection && !includesSelection) {
          <option [ngValue]="selection">{{ selection.name }}</option>
        }
        @for (place of items; track place.id) {
          <option [ngValue]="place">{{ place.name }}</option>
        }
      </select>
    </label>
    @if (city && enabled) {
      <input type="search" class="form-control form-control-sm mt-2" maxlength="100" [ngModel]="query"
        (ngModelChange)="query = $event; load(1, true)" placeholder="Search cities and locations"
        aria-label="Search cities and locations">
    }
    @if (loading) {
      <span class="form-text" role="status">Loading options…</span>
    } @else if (failed) {
      <div class="small text-danger" role="alert">Could not load options.
        <button type="button" class="btn btn-sm btn-link" (click)="load(page)">Retry</button>
      </div>
    } @else if (enabled && !total) {
      <span class="form-text" role="status">No matches</span>
    } @else if (items.length < total) {
      <button type="button" class="btn btn-sm btn-link" (click)="load(page + 1)">
        More {{ city ? 'locations' : 'districts' }} ({{ items.length }} of {{ total }})
      </button>
    }
  `,
})
export class VerificationPlaceComponent implements OnChanges {
  private readonly api = inject(BusinessVerificationService);
  private readonly destroy = inject(DestroyRef);
  private request?: Subscription;

  @Input() city = false;
  @Input() stateId?: string;
  @Input() districtId?: string;
  @Input() selection: VerificationOption | null = null;
  @Output() selectionChange = new EventEmitter<VerificationOption | null>();

  items: VerificationOption[] = [];
  query = '';
  total = 0;
  page = 1;
  loading = false;
  failed = false;

  get enabled() { return this.stateId && (!this.city || this.districtId); }
  get includesSelection() { return this.items.some(item => this.sameId(item, this.selection)); }

  sameId(a: VerificationOption | null, b: VerificationOption | null) { return a?.id === b?.id; }

  ngOnChanges(changes: SimpleChanges) {
    if (changes['stateId'] || changes['districtId']) {
      this.query = '';
      this.load(1);
    }
  }

  load(page: number, debounce = false) {
    this.request?.unsubscribe();
    this.failed = this.loading = false;
    this.page = page;
    if (page === 1) {
      this.items = [];
      this.total = 0;
    }
    if (!this.enabled || !this.stateId) return;
    this.loading = true;
    const request = this.api.locations(this.stateId, this.districtId, this.query.trim(), page, this.city ? 50 : 100);
    const result = debounce ? timer(250).pipe(switchMap(() => request)) : request;
    this.request = result.pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: ({ items, total }) => {
        this.items.push(...items);
        this.total = total;
        this.loading = false;
      },
      error: () => {
        this.loading = false;
        this.failed = true;
      },
    });
  }
}
