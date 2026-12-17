import { DatePipe, DecimalPipe, PercentPipe, TitleCasePipe } from '@angular/common';
import { Component, computed, DestroyRef, inject, OnInit, signal } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { AdState, Advertisement, AdvertisementsService } from '../../core/services/advertisements.service';
import { AdvertisementEditorComponent } from './advertisement-editor.component';

@Component({
  selector: 'app-advertisements',
  standalone: true,
  imports: [DatePipe, DecimalPipe, PercentPipe, TitleCasePipe, FormsModule, AdvertisementEditorComponent],
  templateUrl: './advertisements.component.html',
  styleUrl: './advertisements.component.css',
})
export class AdvertisementsComponent implements OnInit {
  private readonly api = inject(AdvertisementsService);
  private readonly destroy = inject(DestroyRef);
  readonly ads = signal<Advertisement[]>([]);
  readonly states = signal(new Map<string, AdState>());
  readonly query = signal('');
  readonly status = signal('');
  readonly page = signal(1);
  readonly size = 12;
  readonly summary = computed(() => this.ads().reduce((total, ad) => ({
    active: total.active + (ad.status === 'active' ? 1 : 0),
    impressions: total.impressions + ad.impressions,
    clicks: total.clicks + ad.clicks,
  }), { active: 0, impressions: 0, clicks: 0 }));
  readonly filtered = computed(() => {
    const query = this.query().trim().toLowerCase();
    const status = this.status();
    return this.ads().filter(ad =>
      (!status || ad.status === status) && ad.title.toLowerCase().includes(query));
  });
  readonly rows = computed(() => {
    const offset = (this.page() - 1) * this.size;
    return this.filtered().slice(offset, offset + this.size).map(ad => ({
      ...ad, audience: ad.allStates ? 'All states' : ad.targets.map(target => {
        const state = this.states().get(target.stateId);
        const count = target.districtIds.length;
        return `${state?.name ?? target.stateId} (${count ? count + (count === 1 ? ' district' : ' districts') : 'all districts'})`;
      }).join(', '),
    }));
  });

  editor: Advertisement | 'new' | null = null;
  loading = false;
  loadingStates = false;
  listFailed = false;
  locationsFailed = false;
  changing = '';
  error = '';
  message = '';

  ngOnInit() {
    this.refresh();
  }

  refresh() {
    this.message = '';
    this.loadList();
    this.loadingStates = true;
    this.locationsFailed = false;
    this.api.locations().pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: states => {
        this.states.set(new Map(states.map(s => [s.id, s])));
        this.loadingStates = false;
      },
      error: () => {
        this.loadingStates = false;
        this.locationsFailed = true;
      },
    });
  }

  private loadList() {
    this.loading = true;
    this.listFailed = false;
    this.error = '';
    this.api.list().pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: ads => {
        this.ads.set(ads);
        const last = Math.max(1, Math.ceil(this.filtered().length / this.size));
        this.page.update(current => Math.min(current, last));
        this.loading = false;
      },
      error: () => {
        this.loading = false;
        this.listFailed = true;
      },
    });
  }

  saved() {
    if (this.editor === 'new') {
      this.status.set('');
      this.query.set('');
      this.page.set(1);
    }
    this.message = 'Advertisement saved.';
    this.editor = null;
    this.loadList();
  }

  toggle(ad: Advertisement) {
    if (this.changing || this.loading) return;
    this.changing = ad.id;
    this.error = this.message = '';
    this.api.setActive(ad.id, !ad.isActive).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: () => {
        this.changing = '';
        this.message = ad.isActive ? 'Advertisement disabled.' : 'Advertisement enabled for its scheduled dates.';
        this.loadList();
      },
      error: () => {
        this.changing = '';
        this.error = 'Could not update the advertisement. Try again.';
      },
    });
  }
}
