import { Injectable, inject } from '@angular/core';
import { HttpClient, HttpParams } from '@angular/common/http';
import { Observable } from 'rxjs';

export interface MasterSetting {
  key: string;
  label: string;
  unit: string;
  description: string;
  min: number;
  max: number;
  fallback: number;
  value: string;
  isActive?: boolean;
  readOnly?: boolean;
  masterEntryId?: string | null;
}

export interface AuditRow {
  id: string;
  section: string;
  entityType: string;
  entityId: string;
  action: string;
  actorUserId: string;
  before?: unknown;
  after?: unknown;
  createdAt: string;
}

interface MasterAdminMeta {
  sections: Array<{ id: string; label: string; permission: string; cacheDomain: string }>;
}

interface RentalCatalogueMeta {
  categories: string[];
  conditions: string[];
  cancellationPolicies: string[];
  billingUnits: string[];
  note: string;
}

interface EventCatalogueMeta {
  vendorServices: string[];
  note: string;
}

@Injectable({ providedIn: 'root' })
export class MasterAdminService {
  private http = inject(HttpClient);
  private base = '/api/master-admin';

  meta(): Observable<MasterAdminMeta> {
    return this.http.get<MasterAdminMeta>(`${this.base}/meta`);
  }

  audit(section?: string, limit = 50, offset = 0): Observable<{ items: AuditRow[] }> {
    let params = new HttpParams().set('limit', limit).set('offset', offset);
    if (section) params = params.set('section', section);
    return this.http.get<{ items: AuditRow[] }>(`${this.base}/audit`, { params });
  }

  pricingSettings(): Observable<{ items: MasterSetting[] }> {
    return this.http.get<{ items: MasterSetting[] }>(`${this.base}/settings/pricing`);
  }

  patchPricing(key: string, value: string, isActive = true) {
    return this.http.patch(`${this.base}/settings/pricing`, { value, isActive }, {
      params: { key },
    });
  }

  operationalSettings(): Observable<{ items: MasterSetting[] }> {
    return this.http.get<{ items: MasterSetting[] }>(`${this.base}/settings/operational`);
  }

  patchOperational(key: string, value: string, isActive = true, unit?: string) {
    return this.http.patch(`${this.base}/settings/operational`, { value, isActive, ...(unit && { unit }) }, {
      params: { key },
    });
  }

  rentalMeta(): Observable<RentalCatalogueMeta> {
    return this.http.get<RentalCatalogueMeta>(`${this.base}/rental-catalogue-meta`);
  }

  eventMeta(): Observable<EventCatalogueMeta> {
    return this.http.get<EventCatalogueMeta>(`${this.base}/event-catalogue-meta`);
  }
}
