import { HttpClient } from '@angular/common/http';

export interface LocationOption {
  id: string;
  name: string;
}

interface LocationsPage {
  items: LocationOption[];
  total: number;
}

// Each directory reads the same master through its own permission-checked endpoint.
export class LocationOptions {
  constructor(private readonly http: HttpClient, private readonly url: string) {}

  states(page: number) {
    return this.http.get<LocationsPage>(this.url, page === 1 ? {} : { params: { page } });
  }

  children(stateId: string, districtId: string | undefined, q: string, page: number, limit: number) {
    const params = { stateId, page, limit, ...(districtId ? { districtId } : {}), ...(q ? { q } : {}) };
    return this.http.get<LocationsPage>(this.url, { params });
  }
}
