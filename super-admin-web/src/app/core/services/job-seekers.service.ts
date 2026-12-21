import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';
import { LocationOptions } from './location-options';

type Gender = 'MALE' | 'FEMALE' | 'OTHER' | 'TRANSGENDER';

export interface JobSeekerFilters {
  name: string;
  minAge: number | null;
  maxAge: number | null;
  dateOfBirth: string;
  gender: Gender | '';
  disabilityStatus: 'yes' | 'no' | '';
  stateId: string;
  districtId?: string;
  locationId?: string;
}

export interface JobSeeker {
  id: string;
  name: string | null;
  profileImageUrl: string | null;
  phoneNumber: string | null;
  age: number | null;
  dateOfBirth: string | null;
  gender: Gender | null;
  disabilityStatus: 'yes' | 'no' | null;
  preferredLocations: string[];
  profileCount: number;
}

interface JobSeekerPage {
  items: JobSeeker[];
  page: number;
  limit: number;
  total: number;
  canViewContact: boolean;
}

export interface JobSeekerDetail extends JobSeeker {
  canViewContact: boolean;
  profiles: {
    id: string;
    profileName: string | null;
    jobType: string;
    bio: string | null;
    sector: string | null;
    position: string | null;
    skills: string[];
    specializations: string[];
    qualification: string | null;
    qualificationMarksBps: number | null;
    qualificationCourseStatus: string | null;
    languages: string[];
    preferredLocations: string[];
    travelRadiusKm: number | null;
    workMode: string | null;
    workSchedule: string | null;
    workSchedules?: string[] | null;
    availableOn: string | null;
    experienceYears: number | null;
    noticePeriod: string | null;
    employmentType: string | null;
    expectedSalary: number | null;
    expectedSalaryPeriod: string | null;
    salaryNegotiable: boolean;
    acceptUnpaidInternships: boolean | null;
    internshipPay: string | null;
    matchingPaused: boolean;
    createdAt: string;
  }[];
}

@Injectable({ providedIn: 'root' })
export class JobSeekersService {
  private readonly http = inject(HttpClient);
  private readonly url = '/api/admin-user-list/job-seekers';
  readonly locations = new LocationOptions(this.http, `${this.url}/locations`);

  list(filters: JobSeekerFilters, page: number, limit: number) {
    // Keep personal search criteria out of request URLs and access logs.
    const body: Record<string, string | number> = { page, limit };
    for (const [key, value] of Object.entries(filters)) {
      if (value != null && value !== '') body[key] = value;
    }
    return this.http.post<JobSeekerPage>(`${this.url}/search`, body);
  }

  detail(id: string) {
    return this.http.get<JobSeekerDetail>(`${this.url}/${encodeURIComponent(id)}`);
  }
}
