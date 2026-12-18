import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';
import { AdminBooking } from './admin-ops.service';

export interface InstantWorker {
  id: string;
  name: string | null;
  profileImageUrl: string | null;
  phoneNumber?: string | null;
  aadhaarStatus: 'VERIFIED' | 'UNVERIFIED';
  jobTypes: string[];
  skills: string[];
  preferredLocations: string[];
  languages: string[];
  bio: string | null;
  rating: number | null;
  completedJobs: number;
  distanceKm: number | null;
  serviceRadiusKm: number | null;
}

export interface InstantJob extends AdminBooking {
  operatorId: string | null;
  version: number;
  subSkills: string[];
  preferredLanguages: string[];
  onSiteContact: { name: string; relation: string; phone: string } | null;
  serviceLat: number | null;
  serviceLng: number | null;
  petrolAmount: number | null;
  billingHours: number | null;
  workedMinutes: number | null;
  acceptedAt: string | null;
  arrivedAt: string | null;
  startedAt: string | null;
  completedAt: string | null;
  cancellationReason: string | null;
  canAssign: boolean;
  canCancel: boolean;
  worker: InstantWorker | null;
  history: {
    action: string;
    fromStatus: string | null;
    toStatus: string;
    workerName: string | null;
    previousWorkerName: string | null;
    actor: string | null;
    reason: string | null;
    createdAt: string;
  }[];
}

interface WorkerPage {
  items: InstantWorker[];
  total: number;
  page: number;
  limit: number;
}

@Injectable({ providedIn: 'root' })
export class InstantJobsService {
  private readonly http = inject(HttpClient);

  private url(id: string) {
    return '/api/bookings/admin/instant/' + encodeURIComponent(id);
  }

  detail(id: string) {
    return this.http.get<InstantJob>(this.url(id));
  }

  workers(id: string, q: string, page: number) {
    const params = { page, limit: 10, ...(q ? { q } : {}) };
    return this.http.get<WorkerPage>(this.url(id) + '/workers', { params });
  }

  assign(id: string, version: number, reason: string, workerId: string) {
    return this.http.post<{ status: string }>(this.url(id) + '/assign', { workerId, version, reason });
  }

  cancel(id: string, version: number, reason: string) {
    return this.http.post<{ status: string }>(this.url(id) + '/cancel', { version, reason });
  }
}
