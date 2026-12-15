import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { AuthService } from '../../services/auth.service';
import { LayoutComponent } from './layout.component';

describe('Admin navigation rendering', () => {
  beforeEach(async () => {
    await TestBed.configureTestingModule({
      imports: [LayoutComponent],
      providers: [
        provideRouter([]),
        {
          provide: AuthService,
          useValue: {
            homeRoute: () => '/',
            canAccess: () => true,
            getSession: () => ({ displayName: 'Admin', staffRole: 'SUPER_ADMIN' }),
            logout: () => {},
          },
        },
      ],
    }).compileComponents();
  });

  it('preserves focused navigation links across screen updates', () => {
    const fixture = TestBed.createComponent(LayoutComponent);
    fixture.detectChanges();
    const element: HTMLElement = fixture.nativeElement;
    if (getComputedStyle(element.querySelector('.gx-sidebar')!).visibility === 'hidden') {
      fixture.componentInstance.toggleSidebar();
      fixture.detectChanges();
    }
    const link = element.querySelector<HTMLAnchorElement>('.gx-nav-link')!;
    link.focus();

    fixture.detectChanges();
    fixture.detectChanges();

    expect(element.querySelector('.gx-nav-link')).toBe(link);
    expect(document.activeElement).toBe(link);
  });

  it('keeps focus in the mobile drawer and clears the filter when Escape closes it', async () => {
    const fixture = TestBed.createComponent(LayoutComponent);
    fixture.detectChanges();
    const element: HTMLElement = fixture.nativeElement;
    const toggle = element.querySelector<HTMLButtonElement>('.gx-menu-toggle')!;
    const close = element.querySelector<HTMLButtonElement>('.gx-sidebar-close')!;
    const mobile = getComputedStyle(toggle).display !== 'none';
    const page = element.querySelector('header')!.parentElement!;
    if (mobile) expect(getComputedStyle(element.querySelector('aside')!).visibility).toBe('hidden');
    toggle.click();
    fixture.detectChanges();
    await fixture.whenStable();
    expect(toggle.getAttribute('aria-expanded')).toBe('true');
    expect(page.inert).toBeTrue();
    if (mobile) expect(document.activeElement).toBe(close);
    fixture.componentInstance.navQuery.set('Bookings');
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));
    fixture.detectChanges();
    await fixture.whenStable();
    expect(page.inert).toBeFalse();
    expect(toggle.getAttribute('aria-expanded')).toBe('false');
    expect(fixture.componentInstance.navQuery()).toBe('');
    if (mobile) expect(document.activeElement).toBe(toggle);
  });

  it('updates search results and settles without recreating the filtered links', () => {
    const fixture = TestBed.createComponent(LayoutComponent);
    fixture.detectChanges();
    fixture.componentInstance.navQuery.set('Bookings');
    fixture.detectChanges();
    const element: HTMLElement = fixture.nativeElement;
    const link = element.querySelector('.gx-nav-link');
    expect(element.querySelectorAll('.gx-nav-link').length).toBe(1);
    expect(link?.textContent).toContain('Bookings');

    fixture.detectChanges();
    expect(element.querySelector('.gx-nav-link')).toBe(link);
  });
});
