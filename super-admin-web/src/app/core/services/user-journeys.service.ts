import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';

interface Toggle {
  key: string;
  label: string;
  enabled: boolean;
}

export interface JourneySettings {
  enabled: boolean;
  inactivityMinutes: number;
  retentionDays: number;
  modules: (Toggle & { events: Toggle[] })[];
}

export interface Metrics {
  visits: number;
  users: number;
  started: number;
  completed: number;
  completedUsers: number;
  incomplete: number;
  inProgress: number;
  inactive: number;
  failed: number;
  completionRate: number;
  dropoffRate: number;
}

export interface JourneyStep {
  event: string;
  users: number;
  reached: number;
  advanced: number;
  inactive: number;
  failed: number;
  conversionRate: number;
  dropoffRate: number;
}

export type JourneyStatus = 'IN_PROGRESS' | 'INACTIVE' | 'COMPLETED' | 'FAILED';

export interface Journey {
  id: string;
  userId: string | null;
  userName: string | null;
  module: string;
  currentStep: string;
  lastCompletedStep: string | null;
  status: JourneyStatus;
  startedAt: string;
  lastActivity: string;
  inactivityMinutes: number;
}

export interface JourneyDetails extends Journey {
  events: {
    sessionId: string;
    event: string;
    timestamp: string;
    lastCompletedStep: string | null;
    selection: string | null;
    device: string;
    platform: string;
    failed: boolean;
    status: string;
  }[];
}

export interface JourneyPage {
  items: Journey[];
  page: number;
  limit: number;
  total: number;
}

export interface JourneyAnalytics {
  days: number;
  thresholdMinutes: number;
  overall: Metrics;
  modules: (Metrics & { module: string; steps: JourneyStep[] })[];
  trend: { date: string; started: number; completed: number }[];
  recent: Journey[];
}

@Injectable({ providedIn: 'root' })
export class UserJourneysService {
  private readonly http = inject(HttpClient);
  private readonly url = '/api/admin/journeys';

  settings() {
    return this.http.get<JourneySettings>(this.url + '/config');
  }

  save(settings: JourneySettings) {
    return this.http.put<JourneySettings>(this.url + '/config', settings);
  }

  reset() {
    return this.http.post<JourneySettings>(this.url + '/reset', {});
  }

  analytics(days: number) {
    return this.http.get<JourneyAnalytics>(this.url + '/analytics', { params: { days } });
  }

  logs(days: number, module: string, status: JourneyStatus | '', page: number) {
    const params = { days, page, limit: 20, ...(module && { module }), ...(status && { status }) };
    return this.http.get<JourneyPage>(this.url + '/logs', { params });
  }

  details(id: string) {
    return this.http.get<JourneyDetails>(this.url + '/logs/' + encodeURIComponent(id));
  }
}
