import { Component, DestroyRef, EventEmitter, inject, Input, OnDestroy, OnInit, Output } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import { AdState, Advertisement, AdvertisementsService } from '../../core/services/advertisements.service';

interface StateSelection {
  id: string;
  state?: AdState;
  // An empty manual selection must never turn into an all-districts target.
  allDistricts: boolean;
  selected: Set<string>;
  unavailable: string[];
}

function validLink(value: string) {
  if (!/^https?:\/\//i.test(value) || /[\s\\]/.test(value) || value.length > 2048) return false;
  try {
    const url = new URL(value);
    return !url.username && !url.password;
  } catch {
    return false;
  }
}

@Component({
  selector: 'app-advertisement-editor',
  standalone: true,
  imports: [FormsModule, ReviewDialogDirective],
  templateUrl: './advertisement-editor.component.html',
  styleUrl: './advertisement-editor.component.css',
})
export class AdvertisementEditorComponent implements OnInit, OnDestroy {
  private readonly api = inject(AdvertisementsService);
  private readonly destroy = inject(DestroyRef);
  @Input({ required: true }) ad!: Advertisement | null;
  @Input({ required: true }) states!: Map<string, AdState>;
  @Output() saved = new EventEmitter<void>();
  @Output() cancelled = new EventEmitter<void>();

  title = '';
  description = '';
  redirectUrl = '';
  startDate = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Kolkata' }).format(new Date());
  endDate = '';
  priority: number | null = 0;
  isActive = true;
  allStates = false;
  targets: StateSelection[] = [];
  file?: File;
  preview = '';
  checkingPoster = false;
  existingPosterFailed = false;
  fileError = '';
  error = '';
  saving = false;

  ngOnInit() {
    if (!this.ad) return;
    const ad = this.ad;
    this.title = ad.title;
    this.description = ad.description;
    this.redirectUrl = ad.redirectUrl ?? '';
    this.preview = '/api' + ad.posterUrl;
    this.startDate = ad.startDate;
    this.endDate = ad.endDate;
    this.priority = ad.priority;
    this.isActive = ad.isActive;
    this.allStates = ad.allStates;
    for (const target of ad.targets) this.addState(target.stateId, target.districtIds);
  }

  get availableStates() {
    return Array.from(this.states.values()).filter(s => !this.targets.some(t => t.id === s.id));
  }

  addState(id: string, districtIds: string[] = []) {
    if (!id || this.targets.some(t => t.id === id)) return;
    const state = this.states.get(id);
    this.targets.push({
      id, state,
      allDistricts: !districtIds.length,
      selected: new Set(districtIds),
      unavailable: districtIds.filter(key => !state?.districts.some(d => d.id === key)),
    });
  }

  setDistrict(target: StateSelection, id: string, checked: boolean) {
    if (checked) target.selected.add(id);
    else target.selected.delete(id);
  }

  private clearFile() {
    if (this.file) URL.revokeObjectURL(this.preview);
    this.file = undefined;
    this.preview = this.ad ? '/api' + this.ad.posterUrl : '';
    this.checkingPoster = false;
    this.fileError = this.existingPosterFailed ? 'Choose a replacement for the unavailable poster.' : '';
  }

  ngOnDestroy() {
    this.clearFile();
  }

  choosePoster(input: HTMLInputElement) {
    const file = input.files?.[0];
    this.clearFile();
    if (!file) return;
    if (!['image/jpeg', 'image/png', 'image/webp'].includes(file.type) || !file.size || file.size > 5 * 1024 * 1024) {
      input.value = '';
      this.fileError = 'Choose a JPEG, PNG or WebP image up to 5 MB.';
      return;
    }
    this.preview = URL.createObjectURL(file);
    this.file = file;
    this.fileError = '';
    this.checkingPoster = true;
  }

  posterChecked(url: string, loaded: boolean) {
    if (url !== this.preview) return;
    this.checkingPoster = false;
    if (!this.file) {
      if (loaded && this.existingPosterFailed) this.fileError = '';
      this.existingPosterFailed = !loaded;
    }
    if (!loaded) this.fileError = 'Cannot display this poster. Choose another image.';
  }

  resetPoster(input: HTMLInputElement) {
    input.value = '';
    this.clearFile();
  }

  private validate(): string {
    if (!this.title.trim() || this.title.trim().length > 150) return 'Enter a title of up to 150 characters.';
    if (this.description.trim().length > 1500) return 'Enter a description of up to 1,500 characters.';
    if (!this.file && !this.ad) return 'Upload a poster.';
    if (this.redirectUrl.trim() && !validLink(this.redirectUrl.trim())) return 'Enter a valid http or https URL without sign-in details.';
    if (!this.startDate || !this.endDate) return 'Choose both dates.';
    if (this.startDate > this.endDate) return 'End date must be on or after the start date.';
    if (this.priority === null || !Number.isInteger(this.priority) || this.priority < 0 || this.priority > 9999) {
      return 'Enter a whole priority from 0 to 9,999.';
    }
    if (this.allStates) return '';
    if (!this.targets.length) return 'Add at least one state or select all states.';
    for (const t of this.targets) {
      if (!t.state) return 'Remove unavailable states before saving.';
      if (!t.allDistricts && !t.selected.size) return 'Choose at least one district in ' + t.state.name + '.';
      if (!t.allDistricts && t.unavailable.some(id => t.selected.has(id))) {
        return 'Remove unavailable districts in ' + t.state.name + ' before saving.';
      }
    }
    return '';
  }

  submit() {
    if (this.saving || this.fileError || this.checkingPoster) return;
    this.error = this.validate();
    if (this.error) return;
    this.saving = true;
    this.api.save(this.ad?.id, {
      title: this.title.trim(),
      description: this.description.trim(),
      redirectUrl: this.redirectUrl.trim() || null,
      startDate: this.startDate,
      endDate: this.endDate,
      priority: this.priority!,
      isActive: this.isActive,
      allStates: this.allStates,
      targets: this.allStates ? [] : this.targets.map(t => ({
        stateId: t.id,
        districtIds: t.allDistricts ? [] : [...t.selected],
      })),
    }, this.file).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: () => this.saved.emit(),
      error: response => {
        this.saving = false;
        this.error = response.error?.message || 'Could not save this advertisement. Try again.';
      },
    });
  }
}
