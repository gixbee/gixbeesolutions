import { HttpClient } from '@angular/common/http';
import { inject, Injectable } from '@angular/core';

export interface AdState {
  id: string;
  name: string;
  districts: { id: string; name: string }[];
}

export interface AdDetails {
  title: string;
  description: string;
  redirectUrl: string | null;
  startDate: string;
  endDate: string;
  priority: number;
  isActive: boolean;
  allStates: boolean;
  targets: { stateId: string; districtIds: string[] }[];
}

export interface Advertisement extends AdDetails {
  id: string;
  posterUrl: string;
  status: 'active' | 'scheduled' | 'expired' | 'disabled';
  impressions: number;
  clicks: number;
}

@Injectable({ providedIn: 'root' })
export class AdvertisementsService {
  private readonly http = inject(HttpClient);
  private readonly url = '/api/advertisements';

  list() {
    return this.http.get<Advertisement[]>(`${this.url}/admin`);
  }

  locations() {
    return this.http.get<AdState[]>(`${this.url}/locations`);
  }

  save(id: string | undefined, data: AdDetails, file?: File) {
    const body = new FormData();
    body.append('data', JSON.stringify(data));
    if (file) body.append('file', file);
    return id
      ? this.http.put<{ id: string }>(`${this.url}/admin/${id}`, body)
      : this.http.post<{ id: string }>(`${this.url}/admin`, body);
  }

  setActive(id: string, isActive: boolean) {
    return this.http.patch<{ id: string }>(`${this.url}/admin/${id}/status`, { isActive });
  }
}
