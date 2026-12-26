import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';

export interface WorkerJobAccess {
  name: string;
  enabled: boolean;
}

export type JobAccessChange = { enabled: boolean } & ({ jobName: string } | { all: true; confirm: true });

export interface EarnHourlyWorker {
  id: string;
  name: string | null;
  profileImageUrl: string | null;
  profileActive: boolean;
  age: number | null;
  aadhaarStatus: 'VERIFIED' | 'UNVERIFIED';
  phoneNumber?: string | null;
  jobCount: number;
  hasApprovedJob?: boolean;
  jobTypes: string[];
  jobs: (WorkerJobAccess & {
    hourlyRate: number | null;
    status: string;
    subSkillLabels: string[];
  })[];
}

interface WorkerPage {
  items: EarnHourlyWorker[];
  total: number;
  page: number;
  limit: number;
  canViewContact: boolean;
}

export interface WorkerFilters {
  name: string;
  jobType: string;
  workerStatus: 'all' | 'normal' | 'disabled';
  age: number | null;
  minAge: number | null;
  maxAge: number | null;
}

@Injectable({ providedIn: 'root' })
export class EarnHourlyService {
  private readonly http = inject(HttpClient);
  private readonly url = '/api/admin-user-list/earn-hourly';

  jobTypes() {
    return this.http.get<string[]>(`${this.url}/job-types`);
  }

  setJobAccess(workerId: string, change: JobAccessChange) {
    return this.http.patch<{ jobs: WorkerJobAccess[] }>(
      `${this.url}/${encodeURIComponent(workerId)}/jobs`, change,
    );
  }

  list(page: number, limit: number, filters: WorkerFilters) {
    const params: Record<string, string | number> = { page, limit };
    const { workerStatus, ...otherFilters } = filters;
    if (workerStatus !== 'all') params['workerStatus'] = workerStatus;
    for (const [key, value] of Object.entries(otherFilters)) {
      if (value !== null && value !== '') params[key] = value;
    }
    return this.http.get<WorkerPage>(this.url, { params });
  }
}
