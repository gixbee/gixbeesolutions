import { Component, DestroyRef, ElementRef, OnInit, ViewChild, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { HttpErrorResponse } from '@angular/common/http';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { Subscription } from 'rxjs';
import { MasterEntry, MasterEntriesService } from '../../core/services/master-entries.service';

type Kind = 'PRO_TRADE' | 'PRO_SUB_SKILL';
const key = (label: string) => label.trim().replace(/\s+/g, ' ').toLowerCase();
function failure(err: HttpErrorResponse): string {
  const message = err.error?.message;
  if (err.status < 500 && typeof message === 'string' && message) return message;
  return 'Unable to update the catalogue. Check your connection and refresh.';
}

@Component({
  selector: 'app-service-catalogue',
  standalone: true,
  imports: [FormsModule, RouterLink],
  templateUrl: './service-catalogue.component.html',
  styleUrl: './service-catalogue.component.css',
})
export class ServiceCatalogueComponent implements OnInit {
  private readonly api = inject(MasterEntriesService);
  private readonly destroy = inject(DestroyRef);
  private readonly route = inject(ActivatedRoute);
  private list?: Subscription;
  private childList?: Subscription;
  @ViewChild('editor') private editor!: ElementRef<HTMLDialogElement>;

  readonly limit = 6;
  type = 'PRO_TRADE';
  entries: MasterEntry[] = [];
  trade: MasterEntry | null = null;
  skills: MasterEntry[] = [];
  q = '';
  loading = false;
  loadingSkills = false;
  skillsUnavailable = false;
  saving = false;
  error = '';
  message = '';
  editorError = '';
  kind: Kind = 'PRO_TRADE';
  draft = { id: '', label: '', value: '', isActive: true };

  get activeCount() { return this.skills.filter(s => s.isActive).length; }
  get filtered() {
    const term = key(this.q);
    return term ? this.entries.filter(e => key(e.label).includes(term) ||
      (this.type !== 'PRO_TRADE' && (key(e.value).includes(term) || key(e.category ?? '').includes(term)))) : this.entries;
  }

  ngOnInit() { this.load(this.route.snapshot.queryParamMap.get('trade')); }

  load(preferred = this.trade?.label ?? null) {
    this.list?.unsubscribe();
    this.childList?.unsubscribe();
    this.loading = true;
    this.loadingSkills = false;
    this.error = '';
    this.entries = this.skills = [];
    this.trade = null;
    this.list = this.api.getAll(this.type).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: entries => {
        this.loading = false;
        this.entries = entries;
        if (this.type === 'PRO_TRADE') {
          const selected = entries.find(t => t.label === preferred) ?? entries.find(t => t.isActive) ?? entries[0];
          if (selected) this.selectTrade(selected);
        }
      },
      error: err => { this.loading = false; this.error = failure(err); },
    });
  }

  selectTrade(trade: MasterEntry) {
    this.childList?.unsubscribe();
    this.trade = trade;
    this.skills = [];
    this.loadingSkills = true;
    this.skillsUnavailable = false;
    this.error = '';
    this.childList = this.api.getAll('PRO_SUB_SKILL', undefined, trade.label)
      .pipe(takeUntilDestroyed(this.destroy)).subscribe({
        next: skills => {
          this.skills = skills.filter(s => key(s.label) !== 'other');
          this.loadingSkills = false;
        },
        error: err => { this.loadingSkills = false; this.skillsUnavailable = true; this.error = failure(err); },
      });
  }

  begin(kind: Kind, entry?: MasterEntry) {
    if (this.saving) return;
    this.kind = kind;
    this.draft = {
      id: entry?.id ?? '', label: entry?.label ?? '', value: entry?.value ?? '', isActive: entry?.isActive ?? true,
    };
    this.message = this.editorError = '';
    this.editor.nativeElement.showModal();
  }

  submit() {
    if (this.saving) return;
    const skill = this.kind === 'PRO_SUB_SKILL';
    const { id, isActive } = this.draft;
    const label = this.draft.label.trim();
    const problem = this.validate(skill, id, label, isActive);
    if (problem) { this.editorError = problem; return; }
    const values: Partial<MasterEntry> = { label, isActive };
    if (skill) values.value = this.draft.value.trim();
    if (!id) {
      values.type = this.kind;
      if (skill) values.category = this.trade!.label;
      else values.value = '';
    }
    this.write(id, values, skill);
  }

  toggle(entry: MasterEntry) {
    if (this.saving) return;
    const skill = entry.type === 'PRO_SUB_SKILL';
    const problem = this.validate(skill, entry.id, entry.label, !entry.isActive);
    if (problem) { this.error = problem; return; }
    this.write(entry.id, { isActive: !entry.isActive }, skill);
  }

  private validate(skill: boolean, id: string, label: string, active: boolean) {
    if (!label) return 'Enter a name.';
    if (key(label) === 'other') return 'Other is already available to customers.';
    if (!skill && label.includes(',')) return 'Category names cannot contain commas.';
    const entries = skill ? this.skills : this.entries;
    if (entries.some(e => e.id !== id && key(e.label) === key(label))) {
      return skill ? 'This skill already exists in the category.' : 'This category already exists.';
    }
    if (skill && active) {
      if (!this.trade?.isActive) return 'Activate the category first.';
      const activeOthers = this.skills.filter(s => s.id !== id && s.isActive);
      if (activeOthers.length >= this.limit) return 'Only six active skills are allowed. Deactivate one first.';
    }
    return '';
  }

  private write(id: string, body: Partial<MasterEntry>, skill: boolean) {
    this.saving = true;
    this.message = this.error = this.editorError = '';
    const request = id ? this.api.update(id, body) : this.api.create(body);
    request.pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: entry => {
        this.saving = false;
        this.editor.nativeElement.close();
        this.message = entry.label + (id ? ' updated.' : ' added.');
        if (skill && this.trade) this.selectTrade(this.trade);
        else {
          this.q = '';
          this.load(entry.label);
        }
      },
      error: err => {
        this.saving = false;
        if (this.editor.nativeElement.open) this.editorError = failure(err);
        else this.error = failure(err);
      },
    });
  }
}
