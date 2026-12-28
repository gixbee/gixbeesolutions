/** Gixbee Rental Services: categories, seed data, pricing, availability and audit rules. */

const CATEGORIES = [
  { slug: 'power_generators', display_label: 'Power & Generators', spec_label: 'Capacity (kVA)', rate_engine: 'equipment', examples: '15 kVA, 62.5 kVA, 125 kVA, 250 kVA, 500 kVA Silent DG', icon: '⚡' },
  { slug: 'pumps_washers', display_label: 'Pumps & Pressure Washers', spec_label: 'Output (HP / bar)', rate_engine: 'equipment', examples: '2 HP Dewatering Pump, 180 bar High-Pressure Washer', icon: '💧' },
  { slug: 'sound_mike_lighting', display_label: 'Sound, Mike & Lighting', spec_label: 'Power / Mic count', rate_engine: 'equipment', examples: 'Wireless Dual Mike Set + PA, LED Par Stage Light Set', icon: '🎤' },
  { slug: 'event_furniture_pandal', display_label: 'Event Furniture & Pandal', spec_label: 'Material / Bulk unit', rate_engine: 'equipment', examples: 'Stackable Banquet Chairs, Folding Tables', icon: '🪑' },
  { slug: 'construction_tools', display_label: 'Construction & Power Tools', spec_label: 'Tool capacity', rate_engine: 'equipment', examples: 'Heavy Concrete Mixer, Demolition Breaker, Welding Set', icon: '🛠️' },
  { slug: 'cooling_utilities', display_label: 'Cooling & Event Utilities', spec_label: 'Air throw / Litres', rate_engine: 'equipment', examples: 'Desert Air Cooler, Mist Fan, Pedestal Fan', icon: '❄️' },
  { slug: 'car_rentals', display_label: 'Car & Traveller Rentals', spec_label: 'Model + Mode', rate_engine: 'vehicle', examples: 'Swift Dzire, Innova Crysta, Tempo Traveller', icon: '🚗' },
];

const STORE_KEY = 'gixbee_rental_v1';
const IST_MS = 330 * 60000;
const HOUR = 3600000;
const DAY = 24 * HOUR;

const EQUIPMENT_MODES = [
  { id: 'hourly', label: 'Hourly', field: 'hourly_rate' },
  { id: 'half_day', label: 'Half-day 4 hrs', field: 'half_day_rate' },
  { id: 'full_day', label: 'Full-day', field: 'full_day_rate' },
  { id: 'per_unit_per_day', label: 'Per unit / day', field: 'per_unit_per_day' },
];
const VEHICLE_SLABS = [
  { id: '4h_40km', label: '4h / 40 km', field: 'pkg_4h_40km_inr', hours: 4 },
  { id: '8h_80km', label: '8h / 80 km', field: 'pkg_8h_80km_inr', hours: 8 },
  { id: 'per_day', label: 'Per day', field: 'per_day_inr', hours: 12 },
];
const CANCEL_REASONS = ['Already booked on site', 'Distance too far', 'Customer changed plan', 'Under maintenance'];
const FUEL_POLICIES = ['Metered per hour', 'Customer fills fuel', 'With fuel / power ready', 'Not applicable'];
const OPERATOR_POLICIES = ['Included', 'Self-operated', 'Extra ₹600/shift', 'Extra ₹700/shift'];
const DELIVERY_POLICIES = ['Quoted by distance', 'Customer pickup', 'Fixed local ₹250', 'Fixed local ₹300'];
const ACCENTS = ['#2563EB', '#0F766E', '#7C3AED', '#B45309', '#BE123C', '#334155'];
const REGION = {
  Kerala: ['Alappuzha', 'Ernakulam', 'Idukki', 'Kannur', 'Kasaragod', 'Kollam', 'Kottayam', 'Kozhikode', 'Malappuram', 'Palakkad', 'Pathanamthitta', 'Thiruvananthapuram', 'Thrissur', 'Wayanad'],
  'Tamil Nadu': ['Chennai', 'Coimbatore', 'Kanyakumari', 'Madurai', 'Salem', 'Tirunelveli'],
  Karnataka: ['Bengaluru Urban', 'Dakshina Kannada', 'Kodagu', 'Mysuru', 'Udupi'],
};

let db = null;

function category(slug) { return CATEGORIES.find(function (c) { return c.slug === slug; }) || null; }
function isVehicle(item) { const c = category(item.category); return !!c && c.rate_engine === 'vehicle'; }
function clone(v) { return JSON.parse(JSON.stringify(v)); }
function num(v) { const n = Number(v); return Number.isFinite(n) ? n : 0; }
function inr(n) { return '₹' + (Math.round(num(n) * 100) / 100).toLocaleString('en-IN'); }

/* ---------- IST time ---------- */

function istDate(ms) { return new Date(ms + IST_MS).toISOString().slice(0, 10); }
function istIso(ms) { return new Date(ms + IST_MS).toISOString().slice(0, 19) + '+05:30'; }
function istMs(date, time) { return Date.parse(date + 'T' + (time || '00:00') + ':00+05:30'); }
function addDays(date, n) { return istDate(istMs(date) + n * DAY); }
function todayIst() { return istDate(Date.now()); }
function fmtTime(ms, seconds) {
  const d = new Date(ms + IST_MS);
  const h = d.getUTCHours();
  const pad = function (x) { return String(x).padStart(2, '0'); };
  return (h % 12 || 12) + ':' + pad(d.getUTCMinutes()) + (seconds ? ':' + pad(d.getUTCSeconds()) : '') + ' ' + (h < 12 ? 'AM' : 'PM');
}
function fmtDate(date) {
  return new Date(date + 'T12:00:00Z').toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });
}
function fmtSlot(startIso, endIso) {
  const s = Date.parse(startIso);
  const e = Date.parse(endIso);
  const sd = istDate(s);
  const ed = istDate(e);
  return fmtDate(sd) + ', ' + fmtTime(s) + ' – ' + (ed !== sd ? fmtDate(ed) + ', ' : '') + fmtTime(e) + ' IST';
}
function istNowString() { const t = Date.now(); return fmtDate(istDate(t)) + ', ' + fmtTime(t) + ' IST'; }
function toLocalInput(ms) { return istIso(ms).slice(0, 16); }
function fromLocalInput(v) { return v ? Date.parse(v.slice(0, 16) + ':00+05:30') : NaN; }

/* ---------- Pricing ---------- */

function calculateEquipmentEstimate(item, opts) {
  const requestedHours = num(opts.requestedHours);
  const qty = num(opts.qty);
  const pricingMode = opts.pricingMode;
  let base = 0;
  let billableLabel = '';
  let ruleApplied = '';
  if (pricingMode === 'per_unit_per_day') {
    const days = Math.max(1, Math.ceil(requestedHours / 24));
    base = num(item.per_unit_per_day) * qty * days;
    billableLabel = qty + ' unit(s) × ' + days + ' day(s)';
  } else if (pricingMode === 'half_day') {
    const blocks = Math.max(1, Math.ceil(requestedHours / 4));
    base = num(item.half_day_rate) * qty * blocks;
    billableLabel = blocks + ' half-day block(s) (4 hrs each)';
  } else if (pricingMode === 'full_day') {
    const days = Math.max(1, Math.ceil(requestedHours / num(item.full_day_hours || 8)));
    base = num(item.full_day_rate) * qty * days;
    billableLabel = days + ' full-day shift(s) (' + item.full_day_hours + ' hrs each)';
  } else if (pricingMode === 'hourly') {
    if (item.min_billing_mode === 'min_half_day' && requestedHours < 4 && num(item.half_day_rate) > 0) {
      base = num(item.half_day_rate) * qty;
      ruleApplied = 'Minimum half-day (4 hrs) rule applied for ' + requestedHours + ' hr request';
      billableLabel = 'Half-day (4 hrs min) × ' + qty;
    } else {
      const billableHours = item.min_billing_mode === 'min_hours' ? Math.max(requestedHours, num(item.min_hours)) : requestedHours;
      base = num(item.hourly_rate) * billableHours * qty;
      billableLabel = billableHours + ' hr(s) × ' + qty;
      ruleApplied = billableHours > requestedHours
        ? requestedHours + ' hrs requested -> billed ' + billableHours + ' hrs (minimum ' + item.min_hours + ' hrs rule applied)'
        : '';
    }
  }
  return { base: base, billableLabel: billableLabel, ruleApplied: ruleApplied };
}

function calculateVehicleEstimate(item, opts) {
  const slab = VEHICLE_SLABS.find(function (s) { return s.id === opts.slab; }) || VEHICLE_SLABS[0];
  const qty = num(opts.qty);
  const slabRate = num(item[slab.field]);
  const batta = item.rental_mode === 'with_driver' ? num(item.driver_batta_inr) * qty : 0;
  return {
    base: slabRate * qty + batta,
    slabRate: slabRate,
    batta: batta,
    hours: slab.hours,
    billableLabel: slab.label + ' × ' + qty + (batta ? ' + driver batta ' + inr(batta) : ''),
    ruleApplied: '',
  };
}

function availableModes(item) {
  return (isVehicle(item) ? VEHICLE_SLABS : EQUIPMENT_MODES).filter(function (m) { return num(item[m.field]) > 0; });
}

function estimateFor(item, mode, hours, qty) {
  return isVehicle(item)
    ? calculateVehicleEstimate(item, { slab: mode, qty: qty })
    : calculateEquipmentEstimate(item, { requestedHours: hours, qty: qty, pricingMode: mode });
}

function rateSummary(item) {
  if (isVehicle(item)) {
    const s = availableModes(item)[0];
    const mode = item.rental_mode === 'self_drive' ? 'Self drive' : 'With driver';
    return mode + (s ? ' · ' + inr(item[s.field]) + ' (' + s.label.replace(/ /g, '') + ')' : '');
  }
  if (num(item.hourly_rate) > 0) {
    const min = item.min_billing_mode === 'min_hours' ? 'Min ' + item.min_hours + ' hrs · '
      : item.min_billing_mode === 'min_half_day' ? 'Min half-day · ' : '';
    return min + inr(item.hourly_rate) + '/hr';
  }
  if (num(item.per_unit_per_day) > 0) return inr(item.per_unit_per_day) + '/unit/day';
  if (num(item.half_day_rate) > 0) return inr(item.half_day_rate) + '/half-day';
  if (num(item.full_day_rate) > 0) return inr(item.full_day_rate) + '/full-day';
  return 'No rate set';
}

/* ---------- Availability ---------- */

function findItem(id) { return db.items.find(function (i) { return i.id === id; }) || null; }
function findReq(id) { return db.requests.find(function (r) { return r.id === id; }) || null; }
function isActiveBooking(r) { return r.status === 'confirmed' || r.status === 'dispatched'; }

function getAvailableQty(itemId, startIso, endIso, excludeRequestId) {
  const item = findItem(itemId);
  if (!item) return 0;
  const buffer = num(item.buffer_minutes) * 60000;
  const reqStartMs = Date.parse(startIso);
  const reqEndWithBufferMs = Date.parse(endIso) + buffer;
  let overlappingQty = 0;
  db.requests.forEach(function (r) {
    if (r.item_id !== itemId || !isActiveBooking(r) || r.id === excludeRequestId) return;
    const existingStartMs = Date.parse(r.start_at);
    const existingEndWithBufferMs = Date.parse(r.end_at) + buffer;
    if (existingStartMs < reqEndWithBufferMs && existingEndWithBufferMs > reqStartMs) overlappingQty += num(r.qty);
  });
  return Math.max(0, num(item.total_qty) - overlappingQty);
}

function overrideKey(itemId, date) { return itemId + '__' + date; }
function getOverride(itemId, date) { return db.calendar_overrides[overrideKey(itemId, date)] || null; }

/** Returns a blocking reason for a requested slot, or ''. */
function slotBlock(itemId, startIso, endIso, qty, excludeId) {
  const item = findItem(itemId);
  if (!item) return 'This item no longer exists.';
  if (item.status !== 'available') return item.name + ' is under maintenance.';
  const s = Date.parse(startIso);
  const e = Date.parse(endIso);
  for (let d = istDate(s); istMs(d) < e; d = addDays(d, 1)) {
    const o = getOverride(itemId, d);
    if (o && o.state !== 'open') return item.name + ' is marked ' + (o.state === 'full' ? 'full' : 'not available') + ' on ' + fmtDate(d) + '.';
  }
  const free = getAvailableQty(itemId, startIso, endIso, excludeId);
  if (qty > free) return 'Only ' + free + ' of ' + item.total_qty + ' free for this slot, including the ' + item.buffer_minutes + ' min buffer.';
  return '';
}

function dayBookings(itemId, date) {
  const ds = istMs(date);
  const de = ds + DAY;
  return db.requests.filter(function (r) {
    return (!itemId || r.item_id === itemId) && isActiveBooking(r) && Date.parse(r.start_at) < de && Date.parse(r.end_at) > ds;
  }).sort(function (a, b) { return Date.parse(a.start_at) - Date.parse(b.start_at); });
}

function dayState(item, date) {
  const o = getOverride(item.id, date);
  const list = dayBookings(item.id, date);
  const ds = istMs(date);
  const buffer = num(item.buffer_minutes) * 60000;
  let peak = 0;
  list.forEach(function (r) {
    const t = Math.max(ds, Date.parse(r.start_at));
    const used = list.reduce(function (n, x) {
      return n + (Date.parse(x.start_at) <= t && Date.parse(x.end_at) + buffer > t ? num(x.qty) : 0);
    }, 0);
    peak = Math.max(peak, used);
  });
  const free = Math.max(0, num(item.total_qty) - peak);
  let state;
  if (o && o.state === 'disabled') state = 'disabled';
  else if (o && o.state === 'full') state = 'full';
  else if (item.status !== 'available' && !(o && o.state === 'open')) state = 'disabled';
  else if (!list.length) state = 'open';
  else if (num(item.total_qty) === 1) {
    // Full only when the whole 6 AM – 10 PM working window is occupied.
    let cursor = ds + 6 * HOUR;
    const close = ds + 22 * HOUR;
    list.forEach(function (r) {
      const s = Date.parse(r.start_at);
      const e = Date.parse(r.end_at) + buffer;
      if (s <= cursor && e > cursor) cursor = e;
    });
    state = cursor >= close ? 'full' : 'partial';
  } else state = free === 0 ? 'full' : 'partial';
  return { state: state, free: state === 'disabled' || (o && o.state === 'full') ? 0 : free, count: list.length, override: o };
}

/* ---------- Actors and audit ---------- */

function currentActor() { return db.operators.find(function (o) { return o.id === db.active_actor_id; }) || null; }
function currentActorName() { const a = currentActor(); return a ? a.name : 'Unknown'; }
function assertActiveActor() {
  const actor = currentActor();
  if (!actor || actor.status !== 'active') {
    toast('Blocked: disabled operator cannot modify bookings or items', true);
    return null;
  }
  return actor;
}
function appendAudit(req, actionText, actorName) {
  if (!req.audit_log) req.audit_log = [];
  req.audit_log.push({ at: istNowString(), actor_name: actorName || currentActorName(), action: actionText });
}
function sweepExpiredRequests() {
  let n = 0;
  db.requests.forEach(function (req) {
    if (req.status === 'pending' && Date.parse(req.start_at) < Date.now()) {
      req.status = 'expired';
      appendAudit(req, 'Auto-expired past start time', 'System');
      n += 1;
    }
  });
  return n;
}

function nextCode() {
  const used = new Set(db.requests.map(function (r) { return r.code; }));
  let n = db.next_code || 13;
  while (used.has('RN-' + n)) n += 1;
  db.next_code = n + 1;
  return 'RN-' + n;
}

function finalEstimate(req) {
  const t = req.snapshot_terms;
  return num(req.base_inr) + num(req.transport_inr) + num(req.operator_inr) + num(req.overtime_hours) * num(t.overtime_rate);
}

function buildRequest(item, f) {
  const snap = clone(item);
  const est = estimateFor(snap, f.mode, f.hours, f.qty);
  const code = nextCode();
  const req = {
    id: 'req_' + code.slice(3) + '_' + Date.now().toString(36),
    code: code,
    item_id: item.id,
    source: f.source || 'gixbee',
    status: f.status || 'pending',
    customer_first_name: f.first_name,
    phone_last4: String(f.phone || '').replace(/\D/g, '').slice(-4),
    site_landmark: f.landmark || '',
    qty: f.qty,
    start_at: istIso(f.start),
    end_at: istIso(f.end),
    requested_hours: f.hours,
    pricing_mode: f.mode,
    snapshot_terms: snap,
    base_inr: est.base,
    billable_label: est.billableLabel,
    rule_applied: est.ruleApplied,
    transport_inr: 0,
    operator_inr: 0,
    overtime_hours: 0,
    final_estimate_inr: est.base,
    assigned_operator_id: f.operator_id || null,
    notes: f.notes || '',
    start_meter: '',
    end_meter: '',
    cancel_reason: '',
    created_at: istIso(Date.now()),
    audit_log: [],
  };
  return req;
}

function restoreDaysLeft() {
  if (!db.company.deleted_at) return 30;
  return Math.max(0, Math.ceil((Date.parse(db.company.deleted_at) + 30 * DAY - Date.now()) / DAY));
}

/* ---------- Seed ---------- */

function equip(id, cat, name, spec, accent, o) {
  return Object.assign({
    id: id, category: cat, name: name, variant_spec: spec, status: 'available',
    total_qty: 1, hourly_rate: 0, half_day_rate: 0, full_day_rate: 0, full_day_hours: 8, per_unit_per_day: 0,
    overtime_rate: 0, min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60,
    fuel_policy: 'Not applicable', operator_policy: 'Self-operated', delivery_policy: 'Quoted by distance',
    deposit_inr: 0, accent_color: accent, photo_label: name,
  }, o);
}

function seedData() {
  const data = {
    company: {
      id: 'comp_1', name: 'Malabar Power & Event Rentals', name_locked: true,
      address: 'MC Road, Near Private Bus Stand, Thiruvalla, Pathanamthitta, Kerala 689101',
      phone: '+91 98470 11223', hours: '6:00 AM – 10:00 PM IST', deleted_at: null, restore_days_left: 30,
    },
    service_areas: { states: ['Kerala'], districts: ['Pathanamthitta', 'Alappuzha', 'Kottayam'] },
    operators: [
      { id: 'op_1', name: 'Suresh Nair', phone: '9847011223', status: 'active', is_owner: true },
      { id: 'op_2', name: 'Arun Kumar', phone: '9847044556', status: 'active', is_owner: false },
      { id: 'op_3', name: 'Manoj Varghese', phone: '9847077889', status: 'disabled', is_owner: false },
    ],
    active_actor_id: 'op_1',
    items: [
      equip('item_dg250', 'power_generators', '250 kVA Silent DG', '250 kVA', ACCENTS[0], { total_qty: 1, hourly_rate: 1800, half_day_rate: 6500, full_day_rate: 11500, full_day_hours: 8, overtime_rate: 2000, min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60, fuel_policy: 'Metered per hour', operator_policy: 'Included', delivery_policy: 'Quoted by distance', deposit_inr: 5000 }),
      equip('item_dg500', 'power_generators', '500 kVA Silent DG', '500 kVA', ACCENTS[5], { total_qty: 1, hourly_rate: 3200, half_day_rate: 11500, full_day_rate: 21000, full_day_hours: 12, overtime_rate: 3500, min_billing_mode: 'min_half_day', min_hours: 4, buffer_minutes: 90, fuel_policy: 'Metered per hour', operator_policy: 'Included', delivery_policy: 'Quoted by distance', deposit_inr: 10000 }),
      equip('item_pump', 'pumps_washers', '2 HP Dewatering Water Pump', '2 HP', ACCENTS[1], { total_qty: 2, hourly_rate: 250, half_day_rate: 900, full_day_rate: 1600, full_day_hours: 8, overtime_rate: 300, min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60, fuel_policy: 'Customer fills fuel', operator_policy: 'Self-operated', delivery_policy: 'Customer pickup', deposit_inr: 1000 }),
      equip('item_washer', 'pumps_washers', '180 bar High-Pressure Washer', '180 bar', ACCENTS[1], { total_qty: 2, hourly_rate: 300, half_day_rate: 1050, full_day_rate: 1850, full_day_hours: 8, overtime_rate: 350, min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60, fuel_policy: 'Customer fills fuel', operator_policy: 'Self-operated', delivery_policy: 'Fixed local ₹250', deposit_inr: 1500 }),
      equip('item_mike', 'sound_mike_lighting', 'Wireless Dual Mike Set + PA', '2 wireless mics · 500 W PA', ACCENTS[2], { total_qty: 4, hourly_rate: 450, half_day_rate: 1500, full_day_rate: 2600, full_day_hours: 8, overtime_rate: 500, min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60, fuel_policy: 'With fuel / power ready', operator_policy: 'Extra ₹600/shift', delivery_policy: 'Fixed local ₹300', deposit_inr: 1500 }),
      equip('item_chairs', 'event_furniture_pandal', 'Stackable Banquet Chairs', 'Cushioned steel frame', ACCENTS[3], { total_qty: 300, per_unit_per_day: 12, hourly_rate: 0, half_day_rate: 0, full_day_rate: 0, full_day_hours: 12, overtime_rate: 0, min_billing_mode: 'none', min_hours: 0, buffer_minutes: 60, fuel_policy: 'Not applicable', operator_policy: 'Self-operated', delivery_policy: 'Quoted by distance', deposit_inr: 1000 }),
      equip('item_mixer', 'construction_tools', 'Heavy Concrete Mixer', '10/7 cft drum', ACCENTS[4], { total_qty: 2, hourly_rate: 400, half_day_rate: 1400, full_day_rate: 2500, full_day_hours: 8, overtime_rate: 450, min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60, fuel_policy: 'Customer fills fuel', operator_policy: 'Extra ₹700/shift', delivery_policy: 'Quoted by distance', deposit_inr: 2000 }),
      equip('item_cooler', 'cooling_utilities', 'Desert Air Cooler', '70 litres', ACCENTS[0], { total_qty: 6, hourly_rate: 200, half_day_rate: 700, full_day_rate: 1200, full_day_hours: 8, overtime_rate: 250, min_billing_mode: 'none', min_hours: 0, buffer_minutes: 60, fuel_policy: 'With fuel / power ready', operator_policy: 'Self-operated', delivery_policy: 'Fixed local ₹250', deposit_inr: 500 }),
      {
        id: 'item_crysta', category: 'car_rentals', name: 'Innova Crysta (7-Seater)', variant_spec: 'Innova Crysta · With driver', status: 'available',
        total_qty: 2, rental_mode: 'with_driver', black_plate_confirmed: true, pkg_4h_40km_inr: 1600, pkg_8h_80km_inr: 2800,
        per_day_inr: 3400, extra_km_rate_inr: 22, driver_batta_inr: 500, tolls_note: 'Tolls, parking & permit extra',
        buffer_minutes: 60, deposit_inr: 0, overtime_rate: 0, fuel_policy: 'With fuel / power ready', operator_policy: 'Included',
        delivery_policy: 'Customer pickup', accent_color: ACCENTS[5], photo_label: 'Innova Crysta',
      },
    ],
    requests: [],
    calendar_overrides: {},
    gallery: [
      { id: 'g1', label: 'Thiruvalla yard', accent_color: ACCENTS[0] },
      { id: 'g2', label: 'Silent DG fleet', accent_color: ACCENTS[5] },
      { id: 'g3', label: 'Event setup', accent_color: ACCENTS[2] },
      { id: 'g4', label: 'Delivery truck', accent_color: ACCENTS[1] },
    ],
    next_code: 9,
  };
  const prev = db;
  db = data;
  const today = todayIst();
  const tomorrow = addDays(today, 1);
  const add = function (itemId, f, logs) {
    const r = buildRequest(findItem(itemId), f);
    logs.forEach(function (l) { appendAudit(r, l[0], l[1]); });
    data.requests.push(r);
  };
  add('item_dg250', { first_name: 'Anjali', phone: '9846014821', landmark: 'Kaviyoor Temple Auditorium', qty: 1, start: istMs(today, '08:00'), end: istMs(today, '12:00'), hours: 4, mode: 'hourly', status: 'confirmed', operator_id: 'op_2' },
    [['Request submitted via Gixbee', 'Anjali'], ['Confirmed', 'Suresh Nair']]);
  add('item_chairs', { first_name: 'Thomas', phone: '9447022310', landmark: 'Muthoor Parish Hall', qty: 120, start: istMs(today, '09:00'), end: istMs(today, '21:00'), hours: 12, mode: 'per_unit_per_day', status: 'confirmed', source: 'offline', operator_id: 'op_1', notes: 'Phone booking' },
    [['Offline booking added', 'Suresh Nair']]);
  add('item_pump', { first_name: 'Faisal', phone: '9895033672', landmark: 'Manjadi, near canal', qty: 1, start: istMs(tomorrow, '09:00'), end: istMs(tomorrow, '12:00'), hours: 3, mode: 'hourly' },
    [['Request submitted via Gixbee', 'Faisal']]);
  add('item_crysta', { first_name: 'Meera', phone: '9744055190', landmark: 'Thiruvalla Railway Station', qty: 1, start: istMs(tomorrow, '07:00'), end: istMs(tomorrow, '15:00'), hours: 8, mode: '8h_80km' },
    [['Request submitted via Gixbee', 'Meera']]);
  db = prev;
  return data;
}
