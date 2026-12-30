import { Component } from '@angular/core';
import { SettingsPanelComponent } from '../master-settings/settings-panel.component';

@Component({
  selector: 'app-operational-settings',
  standalone: true,
  imports: [SettingsPanelComponent],
  template: `
    <app-settings-panel
      mode="operational"
      title="Operational settings"
      subtitle="Manage repeat job offers and limits for workers going live."
    />
  `,
})
export class OperationalSettingsComponent {}
