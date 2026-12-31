import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';
import { AdminBusiness } from './admin-ops.service';
import { LocationOptions } from './location-options';

export interface VerificationOption {
  id: string;
  name: string;
}

export interface VerificationOptions {
  states: VerificationOption[];
  businessTypes: VerificationOption[];
  categories: (VerificationOption & { businessType: string | null })[];
  teams: (VerificationOption & { canAssign?: boolean })[];
  canAssign: boolean;
  canManageTeams: boolean;
}

export interface VerificationBusiness extends AdminBusiness {
  stateName: string | null;
  districtName: string | null;
  cityName: string | null;
  categories: VerificationOption[];
  team: VerificationOption | null;
}

export interface VerificationFilters {
  stateId?: string;
  districtId?: string;
  locationId?: string;
  businessType?: string;
  categoryIds?: string[];
  q?: string;
  status?: AdminBusiness['status'];
  teamId?: string;
}

interface Page<T> {
  items: T[];
  total: number;
}

export interface VerificationPage extends Page<VerificationBusiness> {
  page: number;
  limit: number;
  counts: Record<AdminBusiness['status'] | 'ALL', number>;
  canAssign: boolean;
  canManageTeams: boolean;
}

@Injectable({ providedIn: 'root' })
export class BusinessVerificationService {
  private readonly http = inject(HttpClient);
  private readonly url = '/api/businesses/admin/verification';
  readonly locations = new LocationOptions(this.http, `${this.url}/locations`);

  options() {
    return this.http.get<VerificationOptions>(`${this.url}/options`);
  }

  list(filters: VerificationFilters, page: number, limit: number) {
    const params: Record<string, string | number> = { page, limit };
    for (const [key, value] of Object.entries(filters)) {
      if (value) params[key] = Array.isArray(value) ? value.join(',') : value;
    }
    return this.http.get<VerificationPage>(this.url, { params });
  }

  assign(teamId: string | null, filters: VerificationFilters, businessIds?: string[]) {
    return this.http.post<{ assigned: number }>(`${this.url}/assign`, { teamId, filters, businessIds });
  }
}
