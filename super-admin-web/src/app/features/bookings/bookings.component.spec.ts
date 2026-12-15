import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { BookingsComponent } from './bookings.component';

describe('Booking monitor', () => {
  it('ignores superseded responses, displays assignment and dispute, and pages the selected status', () => {
    TestBed.configureTestingModule({
      imports: [BookingsComponent],
      providers: [provideHttpClient(), provideHttpClientTesting()]
    });
    const http = TestBed.inject(HttpTestingController);
    const fixture = TestBed.createComponent(BookingsComponent);
    fixture.detectChanges();
    const initial = http.expectOne(r => r.url === '/api/bookings/admin/all');
    const element: HTMLElement = fixture.nativeElement;
    expect(element.textContent).toContain('Loading bookings');
    expect(element.textContent).not.toContain('No bookings');
    const view = fixture.componentInstance;
    view.filter = 'ACCEPTED,ARRIVED,ACTIVE';
    view.load(1);
    expect(initial.cancelled).toBeTrue();
    http.expectOne(r => r.params.get('status') === view.filter && r.params.get('page') === '1').flush({
      data: [{ id: 'test', status: 'ACCEPTED', customer: {name: 'Customer A'},
        operator: {name: 'Worker B'}, disputedAt: '2026-12-01T00:00:00Z' }],
      page: 1, limit: 50, hasMore: true
    });
    fixture.detectChanges();
    expect(element.textContent).toContain('Customer A');
    expect(element.textContent).toContain('Worker B');
    expect(element.textContent).toContain('disputed');
    expect(element.textContent).not.toContain('broadcasting');
    element.querySelectorAll('button')[2].click();
    http.expectOne(r => r.params.get('status') === view.filter && r.params.get('page') === '2')
      .flush({}, {status: 503, statusText: 'Unavailable'});
    fixture.detectChanges();
    expect(element.textContent).toContain('Could not load bookings');
    expect(element.textContent).not.toContain('No bookings');
    http.verify();
  });
});
