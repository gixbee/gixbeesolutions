import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';

export const accessModules = [
  { key: 'business', label: 'List My Business', icon: 'bi-shop' },
  { key: 'instant_help', label: 'Instant Help', icon: 'bi-lightning-charge' },
  { key: 'earn_hourly', label: 'Earn Hourly', icon: 'bi-clock' },
  { key: 'hire_service', label: 'Hire Service', icon: 'bi-people' },
  { key: 'find_job', label: 'Find a Job', icon: 'bi-briefcase' },
] as const;

export const accessReasons = [
  { code: 'fraud', label: 'Suspected fraudulent activity' },
  { code: 'misleading', label: 'Fake or misleading information' },
  { code: 'spam', label: 'Spam or repeated misuse' },
  { code: 'multiple_accounts', label: 'Multiple suspicious accounts' },
  { code: 'policy', label: 'Policy violation' },
  { code: 'reported', label: 'User reported by other users' },
  { code: 'other', label: 'Other' },
] as const;

export type ModuleKey = typeof accessModules[number]['key'];
export type Scope = 'account' | ModuleKey;
export type Reason = typeof accessReasons[number]['code'];
export type BlockType = 'temporary' | 'permanent';
export type AuditAction = 'block' | 'restore' | 'expire';

export function scopeLabel(scope: Scope) {
  return scope === 'account' ? 'Entire account' : accessModules.find(m => m.key === scope)?.label ?? scope;
}

export function reasonLabel(code: Reason) {
  return accessReasons.find(r => r.code === code)?.label ?? code;
}

export interface Restriction {
  id: string;
  userId: string;
  name?: string | null;
  scope: Scope;
  reason: Reason;
  remarks: string | null;
  type: BlockType;
  startsAt: string;
  expiresAt: string | null;
  adminId: string | null;
}

export interface AccessAudit extends Restriction {
  restrictionId: string;
  action: AuditAction;
  previousStatus: string;
  newStatus: string;
  createdAt: string;
}

export interface AccessUser {
  id: string;
  name: string | null;
  mobile: string | null;
  state: string | null;
  district: string | null;
  city: string | null;
  profileImageUrl?: string | null;
  createdAt?: string | null;
  suspended: boolean;
  restrictions: Restriction[];
}

export interface AccessPage<T> {
  total: number;
  page: number;
  limit: number;
  items: T[];
}

export interface UserAccessPage extends AccessPage<AccessUser> {
  stats: {
    total: number;
    active: number;
    restricted: number;
    suspended: number;
    modules: Record<ModuleKey, number>;
  };
  recentBlocks: AccessAudit[];
  recentRestores: AccessAudit[];
  expiring: Restriction[];
}

export interface AccessFilters {
  q?: string;
  name?: string;
  mobile?: string;
  userId?: string;
  state?: string;
  district?: string;
  city?: string;
  module?: Scope | '';
  reason?: Reason | '';
  type?: BlockType | '';
  from?: string;
  to?: string;
  status?: 'active' | 'suspended' | '';
  action?: AuditAction | '';
}

export type AccessChange = {
  scopes: Scope[];
  remarks?: string;
} & (
  { action: 'block'; reason: Reason; type: BlockType; durationMinutes?: number }
  | { action: 'restore' }
);

@Injectable({ providedIn: 'root' })
export class AccessControlService {
  private readonly http = inject(HttpClient);
  private readonly url = '/api/admin/access-control';

  private params(filters: AccessFilters, page: number) {
    const params: Record<string, string | number> = { page, limit: 20 };
    for (const [key, value] of Object.entries(filters)) {
      if (value?.trim()) params[key] = value.trim();
    }
    return params;
  }

  users(filters: AccessFilters, page: number) {
    const { action, ...userFilters } = filters;
    return this.http.get<UserAccessPage>(this.url + '/users', { params: this.params(userFilters, page) });
  }

  detail(id: string) {
    return this.http.get<AccessUser>(this.url + '/users/' + encodeURIComponent(id));
  }

  change(id: string, change: AccessChange) {
    return this.http.post<{ ok: boolean }>(this.url + '/users/' + encodeURIComponent(id), change);
  }

  audit(filters: AccessFilters, page: number) {
    return this.http.get<AccessPage<AccessAudit>>(this.url + '/audit', { params: this.params(filters, page) });
  }
}
