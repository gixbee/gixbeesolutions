import { CommonModule } from '@angular/common';
import { Component, DestroyRef, EventEmitter, inject, Input, OnInit, Output } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import {
  AccessChange, AccessControlService, accessModules, accessReasons, AccessUser, BlockType, ModuleKey,
  Reason, Scope, scopeLabel,
} from '../../core/services/access-control.service';

export interface ChangeDraft {
  user: AccessUser;
  action: 'block' | 'restore';
  scope?: Scope;
}

@Component({
  standalone: true,
  selector: 'app-access-change',
  imports: [CommonModule, FormsModule, ReviewDialogDirective],
  templateUrl: './access-change.component.html',
  styles: [`
    dialog { width:min(94vw,560px) }
    fieldset { display:grid; gap:14px }
    .modules { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,190px),1fr)); gap:8px }
    .module { display:flex; gap:10px; align-items:center; padding:10px; border:1px solid var(--gx-card-border); border-radius:10px }
    .module:has(:checked) { background:#f6f3ff; border-color:#c4aff7 }
    .form-label { display:grid; gap:6px; margin:0 }
    select, textarea { font-weight:400 }
    .form-select { padding-right:2.4rem }
    .form-check-input:checked { background:var(--gx-primary); border-color:var(--gx-primary); background-image:var(--bs-form-check-bg-image) }
    .modal-footer { position:sticky; bottom:0; background:white }
  `],
})
export class AccessChangeComponent implements OnInit {
  @Input({ required: true }) draft!: ChangeDraft;
  @Output() cancelled = new EventEmitter<void>();
  @Output() saved = new EventEmitter<string>();
  private readonly api = inject(AccessControlService);
  private readonly destroy = inject(DestroyRef);
  readonly modules = accessModules;
  readonly reasons = accessReasons;
  readonly scopeLabel = scopeLabel;
  selected = new Set<ModuleKey>();
  account = false;
  type: BlockType = 'temporary';
  duration: number | null = 1440;
  reason: Reason | '' = '';
  remarks = '';
  busy = false;
  failure = '';

  ngOnInit() {
    const scope = this.draft.scope;
    if (scope === 'account') this.account = true;
    else if (scope) this.selected.add(scope);
  }

  get restoring() { return this.draft.action === 'restore'; }
  get title() {
    if (this.account) return this.restoring ? 'Restore account' : 'Suspend account';
    return this.restoring ? 'Restore modules' : 'Block modules';
  }

  count(scope: Scope) {
    return this.draft.user.restrictions.filter(rule => rule.scope === scope).length;
  }

  toggle(scope: ModuleKey) {
    if (this.selected.has(scope)) this.selected.delete(scope);
    else this.selected.add(scope);
  }

  get validation() {
    if (!this.account && !this.selected.size) return 'Select at least one module.';
    if (this.restoring && (this.account ? !this.count('account') : [...this.selected].some(key => !this.count(key)))) {
      return 'A selected restriction has expired. Close and review the updated access.';
    }
    if (this.remarks.length > 1000) return 'Limit remarks to 1,000 characters.';
    if (!this.restoring) {
      if (!this.reason) return 'Select a blocking reason.';
      if (this.type === 'temporary' && (!this.duration || !Number.isInteger(this.duration)
        || this.duration < 1 || this.duration > 5256000)) {
        return 'Enter a duration of 1 to 5,256,000 whole minutes.';
      }
    }
    return '';
  }

  close(event?: Event) {
    event?.preventDefault();
    if (!this.busy) this.cancelled.emit();
  }

  submit() {
    if (this.busy || this.validation) return;
    const scopes: Scope[] = this.account ? ['account'] : [...this.selected];
    const remarks = this.remarks.trim();
    const fields = { scopes, ...(remarks && { remarks }) };
    let change: AccessChange;
    if (this.restoring) {
      change = { ...fields, action: 'restore' };
    } else {
      if (!this.reason) return;
      change = {
        ...fields, action: 'block', type: this.type, reason: this.reason,
        ...(this.type === 'temporary' && this.duration ? { durationMinutes: this.duration } : {}),
      };
    }
    this.failure = '';
    this.busy = true;
    this.api.change(this.draft.user.id, change).pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: result => {
        this.busy = false;
        if (!result.ok) {
          this.failure = 'The change could not be confirmed. Close and refresh before retrying.';
          return;
        }
        const target = scopes.map(scopeLabel).join(', ');
        this.saved.emit((this.restoring ? 'Access restored for ' : 'Access restricted for ') + target + '.');
      },
      error: error => {
        this.busy = false;
        this.failure = error.status === 403
          ? 'You do not have permission to change this account.'
          : 'The change could not be confirmed. Close and refresh before retrying.';
      },
    });
  }
}
