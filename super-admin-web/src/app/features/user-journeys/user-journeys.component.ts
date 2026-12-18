import { CommonModule } from '@angular/common';
import { Component, DestroyRef, inject, OnInit } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { Subscription } from 'rxjs';
import { ReviewDialogDirective } from '../../core/components/review-dialog.directive';
import {
  Journey, JourneyAnalytics, JourneyDetails, JourneyPage, JourneySettings, JourneyStatus, UserJourneysService,
} from '../../core/services/user-journeys.service';
import { JourneyChartsComponent } from './journey-charts.component';

const tabs = [
  { name: 'Overview', icon: 'bi-grid' },
  { name: 'Module Analytics', icon: 'bi-layers' },
  { name: 'Drop-offs', icon: 'bi-funnel' },
  { name: 'Journey Logs', icon: 'bi-list-ol' },
  { name: 'Settings', icon: 'bi-gear' },
] as const;

type Tab = typeof tabs[number]['name'];

@Component({
  selector: 'app-user-journeys',
  standalone: true,
  imports: [CommonModule, FormsModule, ReviewDialogDirective, JourneyChartsComponent],
  templateUrl: './user-journeys.component.html',
  styleUrl: './user-journeys.component.css',
})
export class UserJourneysComponent implements OnInit {
  private api = inject(UserJourneysService);
  private destroyRef = inject(DestroyRef);
  private logRequest?: Subscription;
  private reportRequest?: Subscription;
  private detailRequest?: Subscription;
  readonly tabs = tabs;
  readonly statuses: Record<string, string> = {
    IN_PROGRESS: 'In progress', INACTIVE: 'Inactive', COMPLETED: 'Completed', FAILED: 'Failed',
  };
  readonly badges: Record<string, string> = {
    IN_PROGRESS: 'bg-info', INACTIVE: 'bg-warning', COMPLETED: 'bg-success', FAILED: 'bg-danger',
  };
  readonly icons: Record<string, string> = {
    business: 'bi-shop', instant_help: 'bi-lightning-charge', earn_hourly: 'bi-clock',
    hire_service: 'bi-people', find_job: 'bi-briefcase',
  };
  tab: Tab = 'Overview';
  days = 30;
  settings?: JourneySettings;
  report?: JourneyAnalytics;
  logs?: JourneyPage;
  selected?: Journey;
  detail?: JourneyDetails;
  selectedModule = '';
  listModule = '';
  listStatus: JourneyStatus | '' = '';
  reportError = false;
  logsError = false;
  detailError = false;
  settingsError = '';
  message = '';
  saving = false;
  confirm?: 'reset' | 'shorten';
  private saved?: JourneySettings;
  private moduleLabels = new Map<string, string>();
  private eventLabels = new Map<string, string>();

  ngOnInit() {
    this.loadSettings();
    this.loadReport();
  }

  loadSettings() {
    this.settingsError = '';
    this.api.settings().pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: settings => this.useSettings(settings),
      error: () => this.settingsError = 'Could not load tracking settings.',
    });
  }

  private useSettings(settings: JourneySettings) {
    this.saved = settings;
    this.settings = structuredClone(settings);
    this.moduleLabels.clear();
    this.eventLabels.clear();
    for (const module of settings.modules) {
      this.moduleLabels.set(module.key, module.label);
      for (const event of module.events) this.eventLabels.set(module.key + '/' + event.key, event.label);
    }
  }

  moduleLabel(key: string) {
    return this.moduleLabels.get(key) ?? key;
  }

  eventLabel(module: string, key: string | null) {
    return key ? this.eventLabels.get(module + '/' + key) ?? key : 'None yet';
  }

  get changed() {
    return JSON.stringify(this.settings) !== JSON.stringify(this.saved);
  }

  get validation() {
    if (!this.settings) return '';
    const { inactivityMinutes, retentionDays } = this.settings;
    if (!Number.isInteger(inactivityMinutes) || inactivityMinutes < 1 || inactivityMinutes > 10080) {
      return 'Enter a whole number of minutes from 1 to 10,080.';
    }
    if (!Number.isInteger(retentionDays) || retentionDays < 1 || retentionDays > 365) {
      return 'Enter a whole number of days from 1 to 365.';
    }
    return retentionDays * 1440 <= inactivityMinutes ? 'Retention must be longer than the inactivity threshold.' : '';
  }

  discard() {
    if (this.saved) this.useSettings(this.saved);
    this.message = this.settingsError = '';
  }

  save() {
    if (this.settings && this.saved && this.settings.retentionDays < this.saved.retentionDays) {
      this.confirm = 'shorten';
    } else {
      this.persist();
    }
  }

  persist() {
    const reset = this.confirm === 'reset';
    this.confirm = undefined;
    if (this.saving || !this.settings || (!reset && this.validation)) return;
    this.message = this.settingsError = '';
    this.saving = true;
    const change = reset ? this.api.reset() : this.api.save(this.settings);
    change.pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: settings => {
        this.useSettings(settings);
        this.saving = false;
        this.message = reset ? 'Default tracking settings restored.' : 'Tracking settings saved.';
        this.loadReport();
        if (this.showLogs) this.loadLogs();
      },
      error: () => {
        this.saving = false;
        this.settingsError = 'Could not save tracking settings. Your edits are still here. Please try again.';
      },
    });
  }

  get showLogs() {
    return this.tab === 'Journey Logs' || this.tab === 'Drop-offs';
  }

  open(tab: Tab, module = '') {
    const leavingLogs = this.showLogs;
    this.tab = tab;
    this.message = '';
    if (tab === 'Module Analytics') this.selectedModule = module || this.selectedModule;
    if (this.showLogs) {
      this.listModule = module;
      this.listStatus = tab === 'Drop-offs' ? 'INACTIVE' : '';
      this.loadLogs();
    } else if (leavingLogs) {
      this.logRequest?.unsubscribe();
      this.logs = undefined;
      if (this.report?.days !== this.days) this.loadReport();
    }
  }

  refresh() {
    if (this.showLogs) this.loadLogs();
    else this.loadReport();
  }

  loadReport() {
    this.reportRequest?.unsubscribe();
    this.reportError = false;
    this.report = undefined;
    this.reportRequest = this.api.analytics(this.days).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: report => {
        this.report = report;
        this.selectedModule ||= report.modules[0]?.module ?? '';
      },
      error: () => this.reportError = true,
    });
  }

  get performance() {
    return this.report?.modules.find(m => m.module === this.selectedModule);
  }

  loadLogs(page = 1) {
    this.logRequest?.unsubscribe();
    this.logsError = false;
    this.logs = undefined;
    this.logRequest = this.api.logs(this.days, this.listModule, this.listStatus, page)
      .pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
        next: logs => this.logs = logs,
        error: () => this.logsError = true,
      });
  }

  inspect(row?: Journey) {
    this.detailRequest?.unsubscribe();
    this.detail = undefined;
    this.detailError = false;
    this.selected = row;
    if (!row) return;
    this.detailRequest = this.api.details(row.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: detail => this.detail = detail,
      error: () => this.detailError = true,
    });
  }

  duration(minutes: number) {
    if (minutes < 1) return '<1 min';
    if (minutes < 60) return minutes + ' min';
    return minutes < 1440
      ? Math.floor(minutes / 60) + 'h ' + minutes % 60 + 'm'
      : Math.floor(minutes / 1440) + 'd ' + Math.floor(minutes % 1440 / 60) + 'h';
  }

  // Only fixed catalog keys and numeric aggregates leave the admin page.
  exportReport() {
    if (!this.report) return;
    const records = this.report.modules.map(m => [
      m.module, m.visits, m.users, m.started, m.completed, m.completedUsers, m.incomplete,
      m.inProgress, m.inactive, m.failed, m.completionRate, m.dropoffRate,
    ].join(','));
    const csv = ['Module,Visits,Users,Started,Completed,Completed users,Incomplete,In progress,Inactive,Failed,Completion %,Drop-off %', ...records].join('\r\n');
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8' }));
    link.download = 'gixbee-journeys-' + this.report.days + '-days.csv';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }
}
