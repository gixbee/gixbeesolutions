import { Component, Input, OnInit, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { MasterAdminService, MasterSetting } from '../../core/services/master-admin.service';

const offerPeriodKey = 'same_company_offer_restriction';

@Component({
  selector: 'app-settings-panel',
  standalone: true,
  imports: [CommonModule, FormsModule],
  template: `
    <div class="gx-page-title">{{ title }}</div>
    <div class="gx-page-sub">{{ subtitle }}</div>
    @if (message) { <div role="status" class="alert alert-info">{{ message }}</div> }
    @if (error) { <div role="alert" class="alert alert-danger">{{ error }}</div> }
    @if (offerPeriod; as period) {
      <section class="card card-body mb-3" aria-labelledby="offer-period-title">
        <div class="d-flex align-items-center justify-content-between flex-wrap gap-2 mb-2">
          <h2 class="h6 mb-0" id="offer-period-title">{{ period.label }}</h2>
          <div class="form-check form-switch mb-0">
            <input class="form-check-input" id="offer-enabled" type="checkbox" role="switch"
              aria-label="Enable same company offer restriction" [(ngModel)]="period.isActive" [disabled]="busy" />
            <label class="form-check-label" for="offer-enabled">{{ period.isActive ? 'Enabled' : 'Disabled' }}</label>
          </div>
        </div>
        <p class="small text-muted mb-3">{{ period.description }}</p>
        <div class="row g-2 align-items-end">
          <div class="col-12 col-sm-4 col-lg-3">
            <label class="form-label" for="offer-value">Restriction Value</label>
            <input class="form-control" id="offer-value" type="number" inputmode="numeric" required
              [min]="period.min" [max]="period.max" step="1" [(ngModel)]="offerValue"
              [disabled]="busy" aria-describedby="offer-range" />
          </div>
          <div class="col-12 col-sm-4 col-lg-3">
            <label class="form-label" for="offer-unit">Restriction Unit</label>
            <select class="form-select" id="offer-unit" [(ngModel)]="period.unit" [disabled]="busy">
              <option value="DAY">Days</option>
              <option value="MONTH">Months</option>
              <option value="YEAR">Years</option>
            </select>
          </div>
          <div class="col-12 col-sm-auto">
            <button type="button" class="btn btn-primary w-100" (click)="save(period)" [disabled]="busy">Save period</button>
          </div>
        </div>
        <small id="offer-range" class="text-muted mt-2">Use a whole number from {{ period.min }} to {{ period.max }}.</small>
      </section>
    }
    <div class="card">
      <div class="table-responsive">
        <table class="table mb-0">
          <thead><tr><th>Setting</th><th>Value</th><th>Unit</th><th></th></tr></thead>
          <tbody>
            @for (s of items; track s.key) {
              <tr>
                <td>
                  <div class="fw-semibold">{{ s.label }}</div>
                  <div class="text-muted small">{{ s.description }}</div>
                  @if (s.readOnly) { <span class="badge bg-secondary">Read-only</span> }
                </td>
                <td style="max-width:120px">
                  @if (!s.readOnly) {
                    <input class="form-control form-control-sm" [(ngModel)]="draft[s.key]" />
                  } @else {
                    {{ s.value }}
                  }
                </td>
                <td>{{ s.unit }}</td>
                <td class="text-end">
                  @if (!s.readOnly) {
                    <button class="btn btn-sm btn-primary" (click)="save(s)" [disabled]="busy">Save</button>
                  }
                </td>
              </tr>
            } @empty {
              <tr><td colspan="4" class="text-center py-4 text-muted">No settings</td></tr>
            }
          </tbody>
        </table>
      </div>
    </div>
  `,
})
export class SettingsPanelComponent implements OnInit {
  @Input({ required: true }) mode!: 'pricing' | 'operational';
  @Input({ required: true }) title!: string;
  @Input({ required: true }) subtitle!: string;

  private api = inject(MasterAdminService);
  offerPeriod?: MasterSetting;
  offerValue: number | null = null;
  items: MasterSetting[] = [];
  draft: Record<string, string> = {};
  message = '';
  error = '';
  busy = false;

  ngOnInit() { this.load(); }

  load() {
    const obs = this.mode === 'pricing' ? this.api.pricingSettings() : this.api.operationalSettings();
    obs.subscribe({
      next: (res) => {
        const settings = res.items ?? [];
        this.offerPeriod = settings.find(s => s.key === offerPeriodKey);
        this.offerValue = this.offerPeriod ? Number(this.offerPeriod.value) : null;
        this.items = settings.filter(s => s.key !== offerPeriodKey);
        for (const s of this.items) {
          if (!s.readOnly) this.draft[s.key] = s.value;
        }
      },
      error: () => (this.error = 'Failed to load settings'),
    });
  }

  save(s: MasterSetting) {
    if (this.busy) return;
    this.message = '';
    const isPeriod = s.key === offerPeriodKey;
    const value = isPeriod ? String(this.offerValue ?? '') : (this.draft[s.key] ?? '').trim();
    const n = Number(value);
    if (!Number.isInteger(n) || n < s.min || n > s.max) {
      this.error = `${s.label} must be a whole number between ${s.min} and ${s.max}`;
      return;
    }
    this.busy = true;
    this.error = '';
    const call =
      this.mode === 'pricing'
        ? this.api.patchPricing(s.key, value)
        : isPeriod
          ? this.api.patchOperational(s.key, value, s.isActive, s.unit)
          : this.api.patchOperational(s.key, value);
    call.subscribe({
      next: () => {
        this.message = `Saved ${s.label}`;
        this.busy = false;
        if (!isPeriod) this.load();
      },
      error: (e) => {
        this.error = e?.error?.message || 'Save failed';
        this.busy = false;
      },
    });
  }
}
