import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';

export interface EarnHourlyWorker {
  id: string;
  name: string | null;
  profileImageUrl: string | null;
  age: number | null;
  aadhaarStatus: 'VERIFIED' | 'UNVERIFIED';
  phoneNumber?: string | null;
  jobCount: number;
  jobTypes: string[];
  jobs: {
    name: string;
    hourlyRate: number | null;
    status: string;
    subSkillLabels: string[];
  }[];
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

  list(page: number, limit: number, filters: WorkerFilters) {
    const params: Record<string, string | number> = { page, limit };
    for (const [key, value] of Object.entries(filters)) {
      if (value !== null && value !== '') params[key] = value;
    }
    return this.http.get<WorkerPage>(this.url, { params });
  }
}
