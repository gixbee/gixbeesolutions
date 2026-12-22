import { Component, DestroyRef, ElementRef, OnInit, ViewChild, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { HttpClient, HttpErrorResponse } from '@angular/common/http';
import { RouterLink } from '@angular/router';
import { Observable, Subscription, of, switchMap, timer } from 'rxjs';

const admin = '/api/hiring/catalogue/admin';
const names = {
  sectors: 'sector', positions: 'position', skills: 'skill', specializations: 'specialization',
  qualifications: 'qualification', aliases: 'position alias',
};
type Kind = keyof typeof names;
type Tier = 'suggested' | 'more';
interface Entry { id: string; label: string; isActive: boolean; subtitle?: string }
interface Skill extends Entry { tier: Tier; skillActive: boolean; linkActive: boolean }
interface Position extends Entry {
  skills: Skill[];
  specializations: Entry[];
  sectors: Entry[];
  drivingPreferencesEnabled: boolean;
  isWorkModeApplicable: boolean;
}
interface Snapshot {
  sectors: Entry[];
  qualifications: Entry[];
  languages: Entry[];
  employmentTypes: { code: string; label: string; isActive: boolean }[];
}
interface Page { items: Entry[]; total: number }

function failure(err: HttpErrorResponse): string {
  if (!err.status) return 'Could not reach the server. Check your connection and retry.';
  if (err.status === 403) return 'You need permission to manage master data.';
  const message = err.error?.message;
  if (err.status < 500 && typeof message === 'string' && message.trim()) return message;
  if (err.status === 409) return 'That name already exists. Select the existing entry or use another name.';
  return 'Could not complete the request. Refresh and try again.';
}

@Component({
  selector: 'app-hiring-catalogue',
  standalone: true,
  imports: [CommonModule, FormsModule, RouterLink],
  templateUrl: './hiring-catalogue.component.html',
  styleUrl: './hiring-catalogue.component.css',
})
export class HiringCatalogueComponent implements OnInit {
  private readonly http = inject(HttpClient);
  private readonly destroy = inject(DestroyRef);
  @ViewChild('editor') private editor!: ElementRef<HTMLDialogElement>;
  private positionRequest?: Subscription;
  private detailRequest?: Subscription;
  private skillRequest?: Subscription;

  readonly pageSize = 12;
  readonly names = names;
  sectors: Entry[] = [];
  sector: Entry | null = null;
  sectorQuery = '';
  positions: Entry[] = [];
  positionQuery = '';
  positionId = '';
  offset = 0;
  total = 0;
  detail: Position | null = null;
  qualifications: Entry[] = [];
  languages: Entry[] = [];
  employmentTypes: Snapshot['employmentTypes'] = [];
  legacyMap: unknown;
  loading = false;
  loadingPositions = false;
  loadingDetail = false;
  saving = false;
  error = '';
  message = '';

  kind: Kind = 'sectors';
  editing = false;
  draft = {
    id: '', label: '', subtitle: '', isActive: true, sectorIds: [] as string[],
    drivingPreferencesEnabled: false, isWorkModeApplicable: true, tier: 'suggested' as Tier,
  };
  editorError = '';
  reuse = false;
  library: Entry[] = [];
  libraryQuery = '';
  libraryTotal = 0;
  libraryOffset = 0;
  loadingLibrary = false;

  get filteredSectors() {
    const query = this.sectorQuery.trim().toLowerCase();
    return query ? this.sectors.filter(s => s.label.toLowerCase().includes(query)) : this.sectors;
  }

  ngOnInit() { this.load(); }

  load(sectorId = this.sector?.id, preferredPosition = this.positionId) {
    if (this.loading || this.saving) return;
    this.loading = true;
    this.error = '';
    this.positionRequest?.unsubscribe();
    this.clearPosition();
    this.http.get<Snapshot>(admin + '/snapshot').pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: data => {
        this.loading = false;
        this.sectors = data.sectors;
        this.qualifications = data.qualifications ?? [];
        this.languages = data.languages ?? [];
        this.employmentTypes = data.employmentTypes ?? [];
        this.sector = this.sectors.find(s => s.id === sectorId) ??
          this.sectors.find(s => s.isActive) ?? this.sectors[0] ?? null;
        this.searchPositions(this.positionQuery, this.offset, preferredPosition);
      },
      error: err => {
        this.loading = this.loadingPositions = false;
        this.sectors = this.positions = [];
        this.sector = null;
        this.error = failure(err);
      },
    });
  }

  selectSector(sector: Entry | null) {
    this.sector = sector;
    this.message = '';
    this.searchPositions('');
  }

  private clearPosition() {
    this.detailRequest?.unsubscribe();
    this.loadingDetail = false;
    this.positionId = '';
    this.detail = null;
  }

  searchPositions(query: string, offset = 0, preferred = '', debounce = false) {
    this.positionRequest?.unsubscribe();
    this.clearPosition();
    this.positionQuery = query;
    this.offset = offset;
    this.total = 0;
    this.positions = [];
    this.loadingPositions = true;
    this.error = '';
    const params = { sectorId: this.sector?.id ?? '', limit: this.pageSize, offset, q: query.trim() };
    this.positionRequest = (debounce ? timer(220) : of(0)).pipe(
      switchMap(() => this.http.get<Page>(admin + '/positions', { params })),
      takeUntilDestroyed(this.destroy),
    ).subscribe({
      next: ({ items, total }) => {
        this.loadingPositions = false;
        this.positions = items;
        this.total = total;
        const first = items.find(p => p.id === preferred) ?? items[0];
        if (first) this.openPosition(first.id);
        else if (offset) this.searchPositions(query);
      },
      error: err => { this.loadingPositions = false; this.error = failure(err); },
    });
  }

  openPosition(id: string) {
    this.clearPosition();
    this.positionId = id;
    this.loadingDetail = true;
    this.error = '';
    this.detailRequest = this.http.get<Position>(admin + '/positions/' + encodeURIComponent(id))
      .pipe(takeUntilDestroyed(this.destroy)).subscribe({
        next: detail => { this.detail = detail; this.loadingDetail = false; },
        error: err => { this.error = failure(err); this.loadingDetail = false; },
      });
  }

  begin(kind: Kind, entry?: Entry) {
    if (this.saving) return;
    this.kind = kind;
    this.editing = !!entry;
    this.editorError = this.message = '';
    this.reuse = false;
    const selected = this.sector ? [this.sector.id] : [];
    const position = kind === 'positions' && entry ? this.detail : null;
    this.draft = {
      id: entry?.id ?? '', label: entry?.label ?? '', subtitle: entry?.subtitle ?? '',
      isActive: kind === 'skills' && entry ? (entry as Skill).skillActive : entry?.isActive ?? true,
      sectorIds: position?.sectors.map(s => s.id) ?? selected,
      drivingPreferencesEnabled: position?.drivingPreferencesEnabled ?? false,
      isWorkModeApplicable: position?.isWorkModeApplicable ?? true,
      tier: 'suggested',
    };
    this.editor.nativeElement.showModal();
  }

  close() {
    if (this.saving) return;
    this.skillRequest?.unsubscribe();
    this.editor.nativeElement.close();
  }

  chooseSector(id: string) {
    const selected = this.draft.sectorIds;
    this.draft.sectorIds = selected.includes(id) ? selected.filter(value => value !== id) : [...selected, id];
  }

  showLibrary(reuse: boolean) {
    this.skillRequest?.unsubscribe();
    this.reuse = reuse;
    this.draft.id = '';
    this.editorError = '';
    if (reuse) this.searchLibrary('');
  }

  searchLibrary(query: string, offset = 0, debounce = false) {
    this.skillRequest?.unsubscribe();
    this.libraryQuery = query;
    this.libraryOffset = offset;
    this.draft.id = '';
    this.library = [];
    this.editorError = '';
    this.loadingLibrary = true;
    const params = { limit: this.pageSize, q: query.trim(), offset };
    this.skillRequest = (debounce ? timer(220) : of(0)).pipe(
      switchMap(() => this.http.get<Page>(admin + '/skills', { params })),
      takeUntilDestroyed(this.destroy),
    ).subscribe({
      next: data => {
        this.library = data.items;
        this.libraryTotal = data.total;
        this.loadingLibrary = false;
      },
      error: err => { this.loadingLibrary = false; this.editorError = failure(err); },
    });
  }

  linked(id: string) {
    return this.detail?.skills.some(s => s.id === id && s.linkActive);
  }

  submit() {
    if (this.saving) return;
    const { id, subtitle, sectorIds, tier, isActive } = this.draft;
    const label = this.draft.label.trim().replace(/\s+/g, ' ');
    const kind = this.kind;
    const positionId = this.detail?.id;
    if (this.reuse) {
      if (id && !this.linked(id)) this.mapSkill(id, tier, true);
      return;
    }
    if (!label) { this.editorError = 'Enter a name.'; return; }
    if (kind === 'skills' && label.includes(',')) {
      this.editorError = 'Enter one skill at a time, without commas.';
      return;
    }
    const maxBytes = kind === 'skills' ? 100 : kind === 'positions' ? 150 : null;
    if (maxBytes && new TextEncoder().encode(label).length > maxBytes) {
      this.editorError = `Shorten the ${names[kind]} name. It must fit within ${maxBytes} bytes.`;
      return;
    }
    if (kind === 'positions' && !sectorIds.length) {
      this.editorError = 'Select at least one sector.';
      return;
    }
    const body: Record<string, unknown> = { label };
    if (this.editing) body['isActive'] = isActive;
    if (kind === 'sectors' || kind === 'positions') body['subtitle'] = subtitle.trim();
    if (kind === 'positions') {
      body['drivingPreferencesEnabled'] = this.draft.drivingPreferencesEnabled;
      body['isWorkModeApplicable'] = this.draft.isWorkModeApplicable;
      if (!this.editing && sectorIds.length === 1) body['sectorId'] = sectorIds[0];
      else body['sectorIds'] = sectorIds;
    }
    if (!this.editing) {
      if (kind === 'skills') Object.assign(body, { positionId, tier });
      if (kind === 'specializations' || kind === 'qualifications') {
        if (!id.trim()) { this.editorError = 'Enter an identifier.'; return; }
        body['id'] = id.trim();
        if (kind === 'specializations') body['positionId'] = positionId;
      }
      if (kind === 'aliases') {
        delete body['label'];
        Object.assign(body, { entityType: 'position', entityId: positionId, alias: label });
      }
    }
    const path = admin + '/' + kind;
    const request = this.editing
      ? this.http.patch<{id: string}>(path + '/' + encodeURIComponent(id), body)
      : this.http.post<{id: string}>(path, body);
    this.save(request, result => {
      this.message = label + (this.editing ? ' updated.' : ' added.');
      if (kind === 'sectors') {
        this.sectorQuery = this.positionQuery = '';
        this.offset = 0;
        this.load(result.id);
      } else if (kind === 'positions') {
        const nextId = sectorIds.includes(this.sector?.id ?? '') ? this.sector!.id : sectorIds[0];
        this.sector = this.sectors.find(s => s.id === nextId) ?? null;
        this.sectorQuery = '';
        this.searchPositions(label.slice(0, 80), 0, result.id);
      } else if (kind === 'qualifications') this.load();
      else if (positionId) this.openPosition(positionId);
    });
  }

  toggleLink(skill: Skill) { this.mapSkill(skill.id, skill.tier, !skill.linkActive); }

  changeTier(skill: Skill, select: HTMLSelectElement) {
    // Keep the saved value visible until the server confirms the new mapping.
    const next = select.value as Tier;
    select.value = skill.tier;
    this.mapSkill(skill.id, next, true);
  }

  mapSkill(skillId: string, tier: Tier, isActive: boolean) {
    if (!this.detail) return;
    const positionId = this.detail.id;
    this.save(this.http.post(admin + '/position-skills', { positionId, skillId, tier, isActive }), () => {
      this.message = isActive ? 'Position skills updated.' : 'Skill unlinked from this position.';
      this.openPosition(positionId);
    });
  }

  setActive(kind: 'specializations' | 'qualifications' | 'languages' | 'employment-types', id: string, isActive: boolean) {
    const path = admin + '/' + kind + '/' + encodeURIComponent(id);
    this.save(this.http.patch(path, { isActive }), () => {
      this.message = 'Status updated.';
      if (kind === 'specializations') this.openPosition(this.positionId);
      else this.load();
    });
  }

  loadLegacy() {
    this.http.get(admin + '/legacy-map').pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: map => this.legacyMap = map,
      error: err => this.error = failure(err),
    });
  }

  importBundled() {
    if (!confirm('Import the bundled hiring catalogue? This may update existing entries.')) return;
    this.save(this.http.post<{positions: number; sectors: number}>(admin + '/import', {}), result => {
      this.message = `Imported ${result.positions} positions in ${result.sectors} sectors.`;
      this.load();
    });
  }

  private save<T>(request: Observable<T>, done: (result: T) => void) {
    if (this.saving) return;
    this.saving = true;
    this.error = this.message = this.editorError = '';
    request.pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        this.saving = false;
        this.close();
        done(result);
      },
      error: err => {
        this.saving = false;
        if (this.editor.nativeElement.open) this.editorError = failure(err);
        else this.error = failure(err);
      },
    });
  }
}
