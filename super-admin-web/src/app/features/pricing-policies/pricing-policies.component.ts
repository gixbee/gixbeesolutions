import { Component } from '@angular/core';
import { SettingsPanelComponent } from '../master-settings/settings-panel.component';

@Component({
  selector: 'app-pricing-policies',
  standalone: true,
  imports: [SettingsPanelComponent],
  template: `
    <app-settings-panel
      mode="pricing"
      title="Pricing & policies"
      subtitle="Set prices and limits for each category. Shop and service subscription limits are managed separately."
    />
  `,
})
export class PricingPoliciesComponent {}
