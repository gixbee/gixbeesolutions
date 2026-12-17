import { HttpClient } from '@angular/common/http';
import { Component, DestroyRef, inject, output } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';

interface Reviewer {
  id: string;
  name: string;
}

interface Team<T = string[]> {
  id: string;
  name: string;
  isActive: boolean;
  memberIds: T;
}

type ListedTeam = Team & { unavailable: number };
const teamsUrl = '/api/businesses/admin/verification/teams';

@Component({
  selector: 'app-verification-teams',
  standalone: true,
  imports: [FormsModule, RouterLink],
  templateUrl: './verification-teams.component.html',
  styleUrl: './verification-teams.component.css',
})
export class VerificationTeamsComponent {
  private readonly http = inject(HttpClient);
  private readonly destroy = inject(DestroyRef);
  readonly changed = output<void>();

  expanded = false;
  loading = false;
  saving = false;
  error = '';
  message = '';
  members: Reviewer[] = [];
  teams: ListedTeam[] = [];
  draft: Team<Set<string>> | null = null;
  unavailable = 0;

  toggle() {
    this.expanded = !this.expanded;
    if (this.expanded && !this.draft && !this.loading) {
      this.message = '';
      this.load();
    }
  }

  load() {
    this.error = '';
    this.loading = true;
    this.http.get<{ teams: Team[]; members: Reviewer[] }>(teamsUrl)
      .pipe(takeUntilDestroyed(this.destroy)).subscribe({
        next: ({ teams, members }) => {
          this.members = members;
          // A staff account can lose reviewer access after joining a team.
          const eligible = new Set(members.map(member => member.id));
          this.teams = teams.map(team => {
            const memberIds = team.memberIds.filter(id => eligible.has(id));
            return { ...team, memberIds, unavailable: team.memberIds.length - memberIds.length };
          });
          this.loading = false;
        },
        error: () => {
          this.error = 'Could not load verification teams.';
          this.loading = false;
        },
      });
  }

  edit(team?: ListedTeam) {
    this.error = this.message = '';
    this.draft = {
      id: team?.id ?? '', name: team?.name ?? '', isActive: team?.isActive ?? true,
      memberIds: new Set(team?.memberIds),
    };
    this.unavailable = team?.unavailable ?? 0;
  }

  get canSave(): boolean {
    const name = this.draft?.name.trim() ?? '';
    return !this.saving && name.length > 0 && name.length <= 100 &&
      (!this.draft?.isActive || this.draft.memberIds.size > 0);
  }

  save() {
    if (!this.draft || !this.canSave) return;
    const { id, name, isActive, memberIds } = this.draft;
    const body = { name: name.trim(), isActive, memberIds: [...memberIds] };
    this.error = '';
    this.saving = true;
    const request = id ? this.http.put(teamsUrl + '/' + id, body) : this.http.post(teamsUrl, body);
    request.pipe(takeUntilDestroyed(this.destroy)).subscribe({
      next: () => {
        this.saving = false;
        this.draft = null;
        this.message = id ? 'Verification team updated.' : 'Verification team created.';
        this.load();
        this.changed.emit();
      },
      error: err => {
        this.saving = false;
        this.error = err.error?.message || 'Could not save this team. Check the team name and reviewers.';
      },
    });
  }
}
