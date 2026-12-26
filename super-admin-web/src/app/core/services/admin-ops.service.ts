import { Injectable, inject } from '@angular/core';
import { HttpClient } from '@angular/common/http';
import { Observable } from 'rxjs';

// Operational admin endpoints (all AdminGuard'd server-side):
// worker verification queue, dispute review, bookings monitor,
// business moderation.

export type ProJobStatus = 'PENDING' | 'APPROVED' | 'REJECTED' | 'DOCUMENTS_REQUIRED';
export interface VerificationDecision {
  status: 'VERIFIED' | 'REJECTED' | 'DOCUMENTS_REQUIRED';
  revision?: string;
  jobId?: string;
  rejectionReason?: string;
  confirmOverride?: boolean;
}

export interface WorkerVerification {
  userId: string;
  revision?: string | null;
  jobStatuses?: ProJobStatus[];
  name: string;
  phone: string;
  skills: string[];
  hourlyRate: number;
  bio: string;
  verificationStatus: 'PENDING' | 'VERIFIED' | 'REJECTED';
  languages: string[];
  photoUrl: string | null;
  certificates: string[];
}

export interface ProRegistration {
  revision: string;
  fullName: string;
  location: string;
  photoUrl: string | null;
  bio: string;
  identityType: 'AADHAAR' | 'PAN' | 'DRIVING_LICENCE' | 'VOTER_ID';
  identityDocumentId: string | null;
  aadhaarVerified: boolean;
  professionalStatus: WorkerVerification['verificationStatus'];
  rejectionReason: string | null;
  professionalSkills: {
    id: string;
    name: string;
    hourlyRate: number;
    subSkillLabels: string[];
    documentIds: string[];
    status: ProJobStatus;
    reviewNote: string | null;
  }[];
}

export interface AdminBooking {
  id: string;
  skill: string;
  status: string;
  type: string;
  amount: number;
  totalAmount: number | null;
  serviceLocation: string;
  description: string | null;
  paymentMethod: string;
  isPaid: boolean;
  createdAt: string;
  scheduledAt: string | null;
  customer?: { id: string; name: string; phoneNumber?: string };
  operator?: { id: string; name: string; phoneNumber?: string } | null;
  disputeReason?: string | null;
  disputeReporterRole?: string | null;
  disputedAt?: string | null;
  disputeResolution?: string | null;
  disputeResolvedAt?: string | null;
}

export interface AdminBookingsPage {
  data: AdminBooking[];
  page: number;
  limit: number;
  hasMore: boolean;
}

export interface AdminBusiness {
  id: string;
  name: string;
  type: string;
  location: string;
  description: string | null;
  documentUrl: string | null;
  hiringProfile?: Record<string, unknown> | null;
  status: 'PENDING' | 'VERIFIED' | 'REJECTED' | 'NEEDS_CHANGES';
  createdAt: string;
  owner?: { id?: string; name: string; phoneNumber?: string };
}

// Fair-penalty ledger row (worker_strikes) — see /workers/admin/strikes.
export interface WorkerStrike {
  id: string;
  workerUserId: string;
  bookingId: string | null;
  type: 'GPS_FORFEIT' | 'NO_SHOW' | 'ADMIN';
  reason: string;
  status: 'ACTIVE' | 'APPEALED' | 'OVERTURNED' | 'UPHELD';
  appealMessage: string | null;
  appealedAt: string | null;
  resolutionNote: string | null;
  resolvedAt: string | null;
  createdAt: string;
}

export interface AdminHiringRecord {
  id: string;
  kind: 'REQUEST' | 'CHECKOUT';
  jobType: string | null;
  status?: string;
  createdAt: string;
  deadlineAt?: string;
  candidateTarget?: number | null;
  notified?: number;
  interested?: number;
  declined?: number;
  awaitingResponse?: number;
  fee: number | null;
  creditApplied: number | null;
  creditReturned?: number | null;
  creditReviewPending?: boolean;
  creditReleasedAt?: string | null;
  paymentStatus: string | null;
  cashDue?: number;
}

export interface AdminHiringPage {
  businessName: string;
  items: AdminHiringRecord[];
  hasMore: boolean;
}

@Injectable({ providedIn: 'root' })
export class AdminOpsService {
  private http = inject(HttpClient);

  businessVerificationDocument(id: string): Observable<Blob> {
    return this.http.get(`/api/businesses/${id}/verification-document`, { responseType: 'blob' });
  }

  businessHiring(id: string, offset: number): Observable<AdminHiringPage> {
    return this.http.get<AdminHiringPage>(`/api/businesses/${id}/admin-hiring`, { params: { offset } });
  }


  // ── Worker verification ──
  getVerificationQueue(status?: string): Observable<WorkerVerification[]> {
    const params: any = {};
    if (status) params.status = status;
    return this.http.get<WorkerVerification[]>('/api/workers/admin/verification-queue', { params });
  }

  getProRegistration(userId: string): Observable<ProRegistration> {
    return this.http.get<ProRegistration>(`/api/talent/pro-registration/${encodeURIComponent(userId)}`);
  }

  getProDocument(id: string): Observable<Blob> {
    return this.http.get(`/api/talent/pro-documents/${encodeURIComponent(id)}`, { responseType: 'blob' });
  }

  setWorkerVerification(userId: string, decision: VerificationDecision) {
    return this.http.patch<{ revision?: string }>(
      `/api/workers/admin/${encodeURIComponent(userId)}/verification`, decision,
    );
  }

  // ── Bookings monitor ──
  getBookings(status?: string, page = 1, limit = 50, type?: 'INSTANT'): Observable<AdminBookingsPage> {
    const params = { page, limit, ...(status && { status }), ...(type && { type }) };
    return this.http.get<AdminBookingsPage>('/api/bookings/admin/all', { params });
  }

  // ── Disputes ──
  getDisputes(openOnly: boolean): Observable<AdminBooking[]> {
    return this.http.get<AdminBooking[]>('/api/bookings/admin/disputes', {
      params: { open: openOnly },
    });
  }

  resolveDispute(bookingId: string, resolution: string): Observable<any> {
    return this.http.patch(`/api/bookings/admin/disputes/${bookingId}/resolve`, { resolution });
  }

  // ── Worker strikes / appeals ──
  getStrikes(status?: string): Observable<WorkerStrike[]> {
    const params: any = {};
    if (status) params.status = status;
    return this.http.get<WorkerStrike[]>('/api/workers/admin/strikes', { params });
  }

  resolveStrike(strikeId: string, overturn: boolean, note?: string): Observable<any> {
    return this.http.patch(`/api/workers/admin/strikes/${strikeId}/resolve`, {
      overturn,
      ...(note ? { note } : {}),
    });
  }

  // ── Businesses ──
  getBusinesses(status?: string, q = ''): Observable<AdminBusiness[]> {
    const params: Record<string, string> = { q };
    if (status) params['status'] = status;
    return this.http.get<AdminBusiness[]>('/api/businesses/admin/all', { params });
  }

  setBusinessStatus(
    id: string,
    status: 'VERIFIED' | 'REJECTED' | 'PENDING' | 'NEEDS_CHANGES',
    reviewNote?: string,
  ): Observable<any> {
    return this.http.patch(`/api/businesses/admin/${id}/status`, {
      status,
      ...(reviewNote ? { reviewNote } : {}),
    });
  }
}
