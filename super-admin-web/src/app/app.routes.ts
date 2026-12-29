import { inject } from '@angular/core';
import { Router, Routes } from '@angular/router';
import { AuthService } from './core/services/auth.service';
import { LayoutComponent } from './core/components/layout/layout.component';
import { LoginComponent } from './features/auth/login/login.component';
import { authGuard } from './core/guards/auth.guard';
import { pageGuard } from './core/guards/page.guard';

export const routes: Routes = [
  { path: 'login', component: LoginComponent },
  {
    path: '',
    component: LayoutComponent,
    canActivate: [authGuard],
    children: [
      { path: '', loadComponent: () => import('./features/dashboard/dashboard.component').then(m => m.DashboardComponent), canActivate: [pageGuard], data: { page: 'dashboard' } },
      { path: 'bookings', loadComponent: () => import('./features/bookings/bookings.component').then(m => m.BookingsComponent), canActivate: [pageGuard], data: { page: 'bookings' } },
      { path: 'payment-recovery', loadComponent: () => import('./features/payment-recovery/payment-recovery.component').then(m => m.PaymentRecoveryComponent), canActivate: [pageGuard], data: { page: 'payment-recovery' } },
      { path: 'verifications', loadComponent: () => import('./features/verifications/verifications.component').then(m => m.VerificationsComponent), canActivate: [pageGuard], data: { page: 'verifications' } },
      { path: 'disputes', loadComponent: () => import('./features/disputes/disputes.component').then(m => m.DisputesComponent), canActivate: [pageGuard], data: { page: 'disputes' } },
      { path: 'chat-reports', loadComponent: () => import('./features/chat-reports/chat-reports.component').then(m => m.ChatReportsComponent), canActivate: [pageGuard], data: { page: 'chat-reports' } },
      // Strike appeals share the disputes permission — same operational job
      // (reviewing worker conduct), so no staff-permission change needed.
      { path: 'strikes', loadComponent: () => import('./features/strikes/strikes.component').then(m => m.StrikesComponent), canActivate: [pageGuard], data: { page: 'disputes' } },
      { path: 'support', loadComponent: () => import('./features/support/support.component').then(m => m.SupportComponent), canActivate: [pageGuard], data: { page: 'support' } },
      { path: 'advertisements', loadComponent: () => import('./features/advertisements/advertisements.component').then(m => m.AdvertisementsComponent), canActivate: [pageGuard], data: { page: 'advertisements' } },
      { path: 'master-entries', loadComponent: () => import('./features/master-entries/master-entries.component').then(m => m.MasterEntriesComponent), canActivate: [pageGuard], data: { page: 'master-entries' } },
      { path: 'cities', loadComponent: () => import('./features/cities/cities.component').then(m => m.CitiesComponent), canActivate: [pageGuard], data: { page: 'cities' } },
      { path: 'hiring-catalogue', loadComponent: () => import('./features/hiring-catalogue/hiring-catalogue.component').then(m => m.HiringCatalogueComponent), canActivate: [pageGuard], data: { page: 'master-entries' } },
      { path: 'location-master', loadComponent: () => import('./features/location-master/location-master.component').then(m => m.LocationMasterComponent), canActivate: [pageGuard], data: { page: 'master-entries' } },
      { path: 'service-catalogue', loadComponent: () => import('./features/service-catalogue/service-catalogue.component').then(m => m.ServiceCatalogueComponent), canActivate: [pageGuard], data: { page: 'master-entries' } },
      { path: 'rental-catalogue', loadComponent: () => import('./features/rental-catalogue/rental-catalogue.component').then(m => m.RentalCatalogueComponent), canActivate: [pageGuard], data: { page: 'master-entries' } },
      { path: 'event-catalogue', loadComponent: () => import('./features/event-catalogue/event-catalogue.component').then(m => m.EventCatalogueComponent), canActivate: [pageGuard], data: { page: 'master-entries' } },
      { path: 'pricing-policies', loadComponent: () => import('./features/pricing-policies/pricing-policies.component').then(m => m.PricingPoliciesComponent), canActivate: [pageGuard], data: { page: 'pricing-policies' } },
      { path: 'operational-settings', loadComponent: () => import('./features/operational-settings/operational-settings.component').then(m => m.OperationalSettingsComponent), canActivate: [pageGuard], data: { page: 'operational-settings' } },
      { path: 'user-journeys', loadComponent: () => import('./features/user-journeys/user-journeys.component').then(m => m.UserJourneysComponent), canActivate: [pageGuard], data: { page: 'user-journeys' } },
      { path: 'content-reasons', loadComponent: () => import('./features/content-reasons/content-reasons.component').then(m => m.ContentReasonsComponent), canActivate: [pageGuard], data: { page: 'master-entries' } },
      { path: 'users', loadComponent: () => import('./features/users/users.component').then(m => m.UsersComponent), canActivate: [pageGuard], data: { page: 'users' } },
      { path: 'access-control', loadComponent: () => import('./features/access-control/access-control.component').then(m => m.AccessControlComponent), canActivate: [pageGuard], data: { page: 'access-control' } },
      { path: 'workers', loadComponent: () => import('./features/earn-hourly/earn-hourly.component').then(m => m.EarnHourlyComponent), canActivate: [pageGuard], data: { page: 'workers' } },
      { path: 'job-seekers', loadComponent: () => import('./features/job-seekers/job-seekers.component').then(m => m.JobSeekersComponent), canActivate: [pageGuard], data: { page: 'job-seekers' } },
      { path: 'shop-subscriptions', loadComponent: () => import('./features/business-subscriptions/business-subscriptions.component').then(m => m.BusinessSubscriptionsComponent), canActivate: [pageGuard], data: { page: 'businesses', category: 'shop' } },
      { path: 'service-subscriptions', loadComponent: () => import('./features/business-subscriptions/business-subscriptions.component').then(m => m.BusinessSubscriptionsComponent), canActivate: [pageGuard], data: { page: 'businesses', category: 'service' } },
      { path: 'businesses/:id/hiring', loadComponent: () => import('./features/businesses/business-hiring.component').then(m => m.BusinessHiringComponent), canActivate: [pageGuard], data: { page: 'businesses' } },
      { path: 'businesses', loadComponent: () => import('./features/businesses/businesses.component').then(m => m.BusinessesComponent), canActivate: [pageGuard], data: { page: 'businesses' } },
      {
        path: 'business-verification',
        loadComponent: () => import('./features/businesses/businesses.component').then(m => m.BusinessesComponent),
        // The first assigned page is also the landing URL. Keep full-access staff on Businesses.
        canMatch: [() => inject(AuthService).canAccess('businesses') ? inject(Router).parseUrl('/businesses') : true],
        canActivate: [pageGuard],
        data: { page: 'business-verification' },
      },
      { path: 'rentals-flow', loadComponent: () => import('./features/rentals-flow/rentals-flow.component').then(m => m.RentalsFlowComponent), canActivate: [pageGuard], data: { page: 'businesses' } },
      { path: 'staff', loadComponent: () => import('./features/staff/staff.component').then(m => m.StaffComponent), canActivate: [pageGuard], data: { page: 'staff' } },
      { path: 'logs', loadComponent: () => import('./features/logs/logs.component').then(m => m.LogsComponent), canActivate: [pageGuard], data: { page: 'logs' } },
      { path: 'monitoring', loadComponent: () => import('./features/infrastructure/infrastructure.component').then(m => m.InfrastructureComponent), canActivate: [pageGuard], data: { page: 'monitoring' } },
      { path: 'infrastructure', redirectTo: 'monitoring' },
    ],
  },
  { path: '**', redirectTo: '' },
];
