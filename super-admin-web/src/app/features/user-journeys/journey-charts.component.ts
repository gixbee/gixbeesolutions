import { Component, Input } from '@angular/core';
import { CommonModule } from '@angular/common';
import { JourneyAnalytics } from '../../core/services/user-journeys.service';

@Component({
  selector: 'app-journey-charts',
  standalone: true,
  imports: [CommonModule],
  template: `
    <section class="card p-3">
      <h2><i class="bi bi-graph-up me-2"></i>Completion trend</h2>
      <div class="d-flex flex-wrap gap-3 small">
        <span><i class="dot"></i>Started</span>
        <span><i class="dot" style="background:#10845d"></i>Completed</span>
        <span class="text-muted ms-auto">By start date · IST</span>
      </div>
      @if (trend.length && peak) {
        <div class="plot">
          <div class="axis"><span>{{ peak | number }}</span><span>0</span></div>
          <svg viewBox="0 0 300 100" preserveAspectRatio="none" role="img" aria-label="Starts and completions by date. Daily figures are available below.">
            <path d="M0,0H300 M0,25H300 M0,50H300 M0,75H300 M0,100H300" stroke="#e7e5ef" stroke-width=".7" />
            <polygon [attr.points]="'0,100 ' + starts + ' 300,100'" fill="#773eed" opacity=".07" />
            <polyline [attr.points]="starts" stroke="#733be6" />
            <polyline [attr.points]="completions" stroke="#10845d" />
          </svg>
        </div>
        <div class="d-flex justify-content-between text-muted small">
          <span>{{ trend[0].date | date:'d MMM' }}</span>
          @if (trend.length > 1) { <span>{{ trend[trend.length-1].date | date:'d MMM' }}</span> }
        </div>
        <details class="mt-2 small">
          <summary>Daily figures</summary>
          <div class="daily">
            <table class="w-100 text-end">
              <thead><tr><th class="text-start">Date</th><th>Started</th><th>Completed</th></tr></thead>
              <tbody>
                @for (day of trend; track day.date) {
                  <tr><td class="text-start">{{ day.date | date:'d MMM yyyy' }}</td><td>{{ day.started | number }}</td><td>{{ day.completed | number }}</td></tr>
                }
              </tbody>
            </table>
          </div>
        </details>
      } @else {
        <p class="text-muted small my-auto py-4">No journeys started during this period.</p>
      }
    </section>
    <section class="card p-3">
      <h2><i class="bi bi-pie-chart me-2"></i>Journey status</h2>
      <div class="d-flex gap-3 align-items-center justify-content-evenly flex-wrap my-auto">
        <div class="ring" [style.background]="ring">
          <div><strong>{{ total | number }}</strong><span>Journeys</span></div>
        </div>
        <ul class="list-unstyled mb-0 flex-grow-1 small">
          @for (item of breakdown; track item.name) {
            <li class="d-flex align-items-center py-1">
              <i class="dot" [style.background]="item.color"></i>
              {{ item.name }}<strong class="ms-auto ps-2">{{ item.count | number }}</strong>
            </li>
          }
        </ul>
      </div>
    </section>
  `,
  styles: [`
    :host {display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,315px),1fr));gap:1rem}
    h2 {font-size:1.08rem;margin-bottom:1rem}
    h2 i,summary {color:var(--gx-primary)}
    .dot {display:inline-block;width:9px;height:9px;border-radius:50%;background:#733be6;margin-right:6px}
    .plot {display:flex;gap:.7rem;margin:.8rem 0 .4rem}
    .axis {display:flex;flex-direction:column;justify-content:space-between;color:var(--gx-text-muted);font-size:11px}
    svg {flex:auto;min-width:0;overflow:visible;height:106px}
    polyline {fill:none;stroke-width:2.2;vector-effect:non-scaling-stroke;stroke-linejoin:round}
    .daily {max-height:12rem;overflow:auto;margin-top:.5rem}
    .ring {width:138px;aspect-ratio:1;border-radius:50%;padding:16px}
    .ring div {display:flex;flex-direction:column;justify-content:center;text-align:center;border-radius:50%;height:100%;background:#fff;font-size:.84rem;color:var(--gx-text-muted)}
    .ring strong {font-size:1.3rem;color:var(--gx-text);overflow-wrap:anywhere}
  `],
})
export class JourneyChartsComponent {
  trend: JourneyAnalytics['trend'] = [];
  peak = 0;
  starts = '';
  completions = '';
  total = 0;
  breakdown: { name: string; count: number; color: string }[] = [];
  ring = '';

  @Input({ required: true }) set data({ trend, overall }: JourneyAnalytics) {
    this.trend = trend;
    this.peak = Math.max(0, ...trend.map(day => day.started));
    const line = (field: 'started' | 'completed') => {
      const points = trend.map(day => 100 - 100 * day[field] / (this.peak || 1));
      if (points.length === 1) points.push(points[0]);
      return points.map((y, i) => (300 * i / (points.length - 1)) + ',' + y).join(' ');
    };
    this.starts = line('started');
    this.completions = line('completed');
    this.total = overall.started;
    this.breakdown = [
      { name: 'Completed', count: overall.completed, color: '#10845d' },
      { name: 'In progress', count: overall.inProgress, color: '#4782ed' },
      { name: 'Inactive', count: overall.inactive, color: '#ee9d30' },
      { name: 'Failed', count: overall.failed, color: '#e14c73' },
    ];
    const percent = (count: number) => count * 100 / (this.total || 1);
    let cumulative = 0;
    const stops = this.breakdown.map(item => {
      const from = percent(cumulative);
      cumulative += item.count;
      return item.color + ' ' + from + '% ' + percent(cumulative) + '%';
    });
    this.ring = this.total ? 'conic-gradient(' + stops.join(',') + ')' : '#eeeef3';
  }
}
