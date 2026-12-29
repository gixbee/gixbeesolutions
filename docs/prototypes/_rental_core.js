/** Gixbee Rental Services: categories, seed data, pricing, availability and audit rules. */

const CATEGORIES = [
  { slug: 'power_generators', display_label: 'Power & Generators', spec_label: 'Capacity (kVA)', rate_engine: 'equipment', examples: '15 kVA, 62.5 kVA, 125 kVA, 250 kVA, 500 kVA Silent DG', icon: '⚡' },
  { slug: 'pumps_washers', display_label: 'Pumps & Pressure Washers', spec_label: 'Output (HP / bar)', rate_engine: 'equipment', examples: '2 HP Dewatering Pump, 180 bar High-Pressure Washer', icon: '💧' },
  { slug: 'sound_mike_lighting', display_label: 'Sound, Mike & Lighting', spec_label: 'Power / Mic count', rate_engine: 'equipment', examples: 'Wireless Dual Mike Set + PA, LED Par Stage Light Set', icon: '🎤' },
  { slug: 'event_furniture_pandal', display_label: 'Event Furniture & Pandal', spec_label: 'Material / Bulk unit', rate_engine: 'equipment', examples: 'Stackable Banquet Chairs, Folding Tables', icon: '🪑' },
  { slug: 'construction_tools', display_label: 'Construction & Power Tools', spec_label: 'Tool capacity', rate_engine: 'equipment', examples: 'Heavy Concrete Mixer, Demolition Breaker, Welding Set', icon: '🛠️' },
  { slug: 'cooling_utilities', display_label: 'Cooling & Event Utilities', spec_label: 'Air throw / Litres', rate_engine: 'equipment', examples: 'Desert Air Cooler, Mist Fan, Pedestal Fan', icon: '❄️' },
  { slug: 'car_rentals', display_label: 'Car & Traveller Rentals', spec_label: 'Seats · Fuel · Use', rate_engine: 'vehicle', examples: 'Hatchbacks through Volvo coaches — 9 vehicle types', icon: '🚗' },
];

const STORE_KEY = 'gixbee_rental_v6';
const TRACK_EQUIPMENT = 'equipment';
const TRACK_VEHICLE = 'vehicle';

function rentalTrackFromSlug(slug) { return slug === 'car_rentals' ? TRACK_VEHICLE : TRACK_EQUIPMENT; }
function trackLabel(track) { return track === TRACK_VEHICLE ? 'Car & Traveller Rentals' : 'Equipment & Event'; }
function equipmentCategories() { return CATEGORIES.filter(function (c) { return c.slug !== 'car_rentals'; }); }

/** Everyday search terms -> equipment category + optional name filter (catalog picker & simulator). */
const EQUIPMENT_SEARCH_ALIASES = [
  { terms: ['cooler', 'coolers'], categories: ['cooling_utilities'], nameRe: /air cooler|desert/i },
  { terms: ['ac', 'air conditioner', 'airconditioner', 'a/c'], categories: ['cooling_utilities'], nameRe: /spot ac|tower ac|split ac/i },
  { terms: ['water pressure pump', 'pressure pump', 'booster pump'], categories: ['pumps_washers'], nameRe: /pressure|booster|washer|bar/i },
  { terms: ['water pump', 'pump', 'dewatering'], categories: ['pumps_washers'] },
  { terms: ['drilling kit', 'drill', 'drilling'], categories: ['construction_tools'], nameRe: /drill|hammer|impact/i },
  { terms: ['dg', 'genset', 'generator'], categories: ['power_generators'] },
  { terms: ['mike', 'mic', 'microphone', 'sound', 'pa'], categories: ['sound_mike_lighting'] },
  { terms: ['chair', 'table', 'pandal', 'tent', 'furniture'], categories: ['event_furniture_pandal'] },
];

function equipmentAliasForQuery(query) {
  const q = String(query || '').trim().toLowerCase();
  if (!q) return null;
  return EQUIPMENT_SEARCH_ALIASES.find(function (row) {
    return row.terms.some(function (t) {
      return q === t || q.indexOf(t) >= 0 || t.indexOf(q) >= 0;
    });
  }) || null;
}

function masterMatchesCatalogSearch(template, categorySlug, query) {
  const q = String(query || '').trim().toLowerCase();
  if (!q) return true;
  const slug = categorySlug || template.category_slug;
  const hay = (template.name + ' ' + (template.spec || '') + ' ' + slug).toLowerCase();
  if (hay.indexOf(q) >= 0) return true;
  const alias = equipmentAliasForQuery(q);
  if (!alias) return false;
  if (alias.categories.indexOf(slug) < 0) return false;
  if (alias.nameRe && !alias.nameRe.test(template.name)) return false;
  return true;
}

function itemMatchesCatalogSearch(item, query) {
  const q = String(query || '').trim().toLowerCase();
  if (!q) return true;
  if ((item.name + ' ' + (item.variant_spec || '')).toLowerCase().indexOf(q) >= 0) return true;
  if (!isVehicle(item)) return masterMatchesCatalogSearch({ name: item.name, spec: item.variant_spec, category_slug: item.category }, item.category, q);
  return false;
}
function businessTrack(b) { return b.rental_track || rentalTrackFromSlug(b.primary_category_slug); }
function isEquipmentBusiness(b) { return businessTrack(b) === TRACK_EQUIPMENT; }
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

let root = null;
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
function bufferFreeMs(endIso, itemOrMinutes) {
  const buf = typeof itemOrMinutes === 'number' ? itemOrMinutes : num(itemOrMinutes.buffer_minutes);
  return Date.parse(endIso) + buf * 60000;
}

/** Plain-language line for owners: when the unit is bookable again after rental end. */
function bufferTurnaroundLabel(item, endIso) {
  const buf = num(item.buffer_minutes);
  if (!buf) return 'No buffer — the next booking may start as soon as this rental ends.';
  const endMs = Date.parse(endIso);
  const freeMs = endMs + buf * 60000;
  return 'Rental ends ' + fmtTime(endMs) + ' → unit free for next customer from ' + fmtTime(freeMs) + ' IST (' + buf + ' min turnaround, not billed).';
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
  const night = opts.night_halt ? num(item.night_halt_inr) * qty : 0;
  const trip = opts.trip_type === 'outstation' ? ' · Outstation' : '';
  return {
    base: slabRate * qty + batta + night,
    slabRate: slabRate,
    batta: batta,
    night: night,
    hours: slab.hours,
    billableLabel: slab.label + ' × ' + qty + trip + (batta ? ' + driver batta ' + inr(batta) : '') + (night ? ' + night halt ' + inr(night) : ''),
    ruleApplied: '',
  };
}

function availableModes(item) {
  return (isVehicle(item) ? VEHICLE_SLABS : EQUIPMENT_MODES).filter(function (m) { return num(item[m.field]) > 0; });
}

function estimateFor(item, mode, hours, qty, vehOpts) {
  return isVehicle(item)
    ? calculateVehicleEstimate(item, Object.assign({ slab: mode, qty: qty }, vehOpts || {}))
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

function findBiz(id) { return root.businesses.find(function (b) { return b.id === id; }) || null; }
function bizOfItem(id) { return root.businesses.find(function (b) { return b.items.some(function (i) { return i.id === id; }); }) || null; }
function bizOfReq(id) { return root.businesses.find(function (b) { return b.requests.some(function (r) { return r.id === id; }); }) || null; }
function findItem(id) { const b = bizOfItem(id); return b ? b.items.find(function (i) { return i.id === id; }) : null; }
function findReq(id) { const b = bizOfReq(id); return b ? b.requests.find(function (r) { return r.id === id; }) : null; }
function scopeTo(b) { db = b; return b; }

function validRoot(d) {
  return !!(d && Array.isArray(d.businesses) && typeof d.active_business_id === 'string');
}

function normalizeItemStatus(item) {
  if (item && item.status === 'maintenance') item.status = 'inactive';
}

function useRoot(d) {
  root = d;
  if (!root.next_code) root.next_code = 13;
  root.businesses.forEach(function (b) {
    (b.items || []).forEach(normalizeItemStatus);
    if (b.asset_types && !b.asset_types.length) delete b.asset_types;
  });
  let biz = findBiz(root.active_business_id);
  if (!biz && root.businesses.length) biz = root.businesses[0];
  if (biz) {
    root.active_business_id = biz.id;
    scopeTo(biz);
  } else db = null;
  return root;
}
function isActiveBooking(r) { return r.status === 'confirmed' || r.status === 'dispatched'; }

function getAvailableQty(itemId, startIso, endIso, excludeRequestId) {
  const biz = bizOfItem(itemId);
  if (!biz) return 0;
  const item = findItem(itemId);
  const buffer = num(item.buffer_minutes) * 60000;
  const reqStartMs = Date.parse(startIso);
  const reqEndWithBufferMs = Date.parse(endIso) + buffer;
  let overlappingQty = 0;
  biz.requests.forEach(function (r) {
    if (r.item_id !== itemId || !isActiveBooking(r) || r.id === excludeRequestId) return;
    const existingStartMs = Date.parse(r.start_at);
    const existingEndWithBufferMs = Date.parse(r.end_at) + buffer;
    if (existingStartMs < reqEndWithBufferMs && existingEndWithBufferMs > reqStartMs) overlappingQty += num(r.qty);
  });
  return Math.max(0, num(item.total_qty) - overlappingQty);
}

function overrideKey(itemId, date) { return itemId + '__' + date; }
function getOverride(itemId, date) { const b = bizOfItem(itemId); return (b && b.calendar_overrides[overrideKey(itemId, date)]) || null; }

/** Returns a blocking reason for a requested slot, or ''. */
function slotBlock(itemId, startIso, endIso, qty, excludeId) {
  const item = findItem(itemId);
  if (!item) return 'This item no longer exists.';
  if (item.status !== 'available') {
    return item.name + (item.status === 'inactive' ? ' is not active on Gixbee yet.' : ' is not available for booking.');
  }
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
function sweepExpiredRequests(scope) {
  let n = 0;
  (scope ? [scope] : root.businesses).forEach(function (b) { b.requests.forEach(function (req) {
    if (req.status === 'pending' && Date.parse(req.start_at) < Date.now()) {
      req.status = 'expired';
      appendAudit(req, 'Auto-expired past start time', 'System');
      n += 1;
    }
  }); });
  return n;
}

function nextCode() {
  const used = new Set();
  root.businesses.forEach(function (b) { b.requests.forEach(function (r) { used.add(r.code); }); });
  let n = root.next_code || 13;
  while (used.has('RN-' + n)) n += 1;
  root.next_code = n + 1;
  return 'RN-' + n;
}

function finalEstimate(req) {
  const t = req.snapshot_terms;
  let total = num(req.base_inr) + num(req.transport_inr) + num(req.operator_inr);
  if (isVehicle(t)) {
    total += num(req.extra_km) * num(t.extra_km_rate_inr);
    total += num(req.extra_hours) * num(t.extra_hr_rate_inr);
  } else {
    total += num(req.overtime_hours) * num(t.overtime_rate);
  }
  return total;
}

function buildRequest(item, f) {
  const snap = clone(item);
  const est = estimateFor(snap, f.mode, f.hours, f.qty, { night_halt: f.night_halt, trip_type: f.trip_type });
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
    extra_km: 0,
    extra_hours: 0,
    night_halt_applied: !!f.night_halt,
    trip_type: f.trip_type || 'local',
    walkaround_ok: false,
    condition_note: '',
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
  if (!db.deleted_at) return 30;
  return Math.max(0, Math.ceil((Date.parse(db.deleted_at) + 30 * DAY - Date.now()) / DAY));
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

function demoOperators() {
  return [
    { id: 'op_1', name: 'Suresh Nair', phone: '9847011223', status: 'active', is_owner: true },
    { id: 'op_2', name: 'Arun Kumar', phone: '9847044556', status: 'active', is_owner: false },
    { id: 'op_3', name: 'Manoj Varghese', phone: '9847077889', status: 'disabled', is_owner: false },
  ];
}

function makeBusiness(o) {
  return Object.assign({
    id: 'biz_' + Date.now().toString(36), name: '', name_locked: true, rental_track: TRACK_EQUIPMENT, brief_description: '',
    phone: '', address: '', documents: [], status: 'active', hours: '6:00 AM – 10:00 PM IST',
    deleted_at: null, restore_days_left: 30,
    service_areas: { states: ['Kerala'], districts: ['Pathanamthitta', 'Alappuzha', 'Kottayam'] },
    operators: [], active_actor_id: 'op_1', items: [], requests: [], calendar_overrides: {}, gallery: [],
  }, o);
}

function seedData() {
  const equipDocs = [
    { type: 'GST / Trade Licence', filename: 'gst-trade-licence.pdf', size: 248000 },
    { type: 'Owner ID & Yard Address Proof', filename: 'yard-id-proof.pdf', size: 186000 },
  ];
  const vehDocs = [
    { type: 'Tourist / Taxi Permit or Rent-a-Cab Licence', filename: 'rent-a-cab-licence.pdf', size: 312000 },
    { type: 'Commercial RC & Insurance', filename: 'commercial-rc-insurance.pdf', size: 428000 },
    { type: 'Owner ID & Office Address Proof', filename: 'office-id-proof.pdf', size: 196000 },
  ];
  const devikaAssetNames = [
    'Wireless Dual UHF Mike Set',
    'Active PA Speaker Pair (1,000W RMS)',
    '12-Channel Audio Mixer + Amplifier',
    'Stage LED Par Light Pack (8 Units)',
  ];
  const malabarAssetNames = ['250 kVA Silent DG Set', '500 kVA Silent DG Set', '62.5 kVA Silent DG Set'];
  const malabarFurnNames = ['Molded Plastic Chair (Arm / Armless)', 'Waterproof Pagoda / Shamiyana Tent'];
  const malabarItems = itemsFromMasterNames('power_generators', malabarAssetNames).concat(
    itemsFromMasterNames('event_furniture_pandal', malabarFurnNames));
  const malabar = makeBusiness({
    id: 'biz_malabar', name: 'Malabar Power & Event Rentals', rental_track: TRACK_EQUIPMENT, status: 'active',
    brief_description: 'Silent diesel generators, event furniture and tents for weddings and stage events in Thiruvalla',
    phone: '9847011223',
    address: 'MC Road, Near Private Bus Stand, Thiruvalla, Pathanamthitta, Kerala 689101',
    documents: clone(equipDocs), operators: demoOperators(),
    items: malabarItems,
    gallery: [
      { id: 'g1', label: 'Thiruvalla yard', accent_color: ACCENTS[0] },
      { id: 'g2', label: 'Silent DG fleet', accent_color: ACCENTS[5] },
    ],
  });
  const devika = makeBusiness({
    id: 'biz_devika', name: 'Devika Mike and Sounds', rental_track: TRACK_EQUIPMENT, status: 'active',
    brief_description: 'Wireless mikes, PA systems, stage lighting and event sound setups across Thiruvalla',
    phone: '9847011223',
    address: 'MC Road, Thiruvalla, Pathanamthitta, Kerala 689101',
    documents: clone(equipDocs), operators: demoOperators(),
    items: itemsFromMasterNames('sound_mike_lighting', devikaAssetNames),
    gallery: [
      { id: 'g1', label: 'Stage sound setup', accent_color: ACCENTS[2] },
      { id: 'g2', label: 'LED par lighting', accent_color: ACCENTS[4] },
    ],
  });
  const periyarNames = [
    'Toyota Innova Crysta (7+D Bench)',
    'Force Traveller 3350WB (12+D AC)',
    'Maruti Suzuki Dzire / Tour S',
  ];
  const periyar = makeBusiness({
    id: 'biz_periyar', name: 'Periyar Travels & Tempo Fleet', rental_track: TRACK_VEHICLE, status: 'active',
    brief_description: 'Innova, Dzire and AC Tempo Traveller packages with driver across Pathanamthitta and Kottayam',
    phone: '9847055667',
    address: 'Bypass Junction, Thiruvalla, Pathanamthitta, Kerala 689101',
    documents: clone(vehDocs), operators: demoOperators(),
    items: itemsFromMasterNames('car_rentals', periyarNames),
    gallery: [
      { id: 'g1', label: 'Tempo fleet yard', accent_color: ACCENTS[1] },
      { id: 'g2', label: 'Innova Crysta', accent_color: ACCENTS[3] },
    ],
  });
  if (malabar.items[0]) malabar.items[0].id = 'item_dg250';
  if (malabar.items[1]) malabar.items[1].id = 'item_dg500';
  if (devika.items[0]) devika.items[0].id = 'item_devika_mike';
  if (devika.items[3]) devika.items[3].id = 'item_devika_led';
  if (periyar.items[0]) periyar.items[0].id = 'item_innova';
  if (periyar.items[1]) periyar.items[1].id = 'item_tt12';
  const prevRoot = root;
  const prev = db;
  root = { businesses: [devika, malabar, periyar], active_business_id: 'biz_devika', next_code: 9 };
  scopeTo(devika);
  const today = todayIst();
  const tomorrow = addDays(today, 1);
  const add = function (itemId, f, logs) {
    const b = bizOfItem(itemId);
    const r = buildRequest(findItem(itemId), f);
    logs.forEach(function (l) { appendAudit(r, l[0], l[1]); });
    b.requests.push(r);
  };
  add('item_dg250', { first_name: 'Anjali', phone: '9846014821', landmark: 'Kaviyoor Temple Auditorium', qty: 1, start: istMs(today, '08:00'), end: istMs(today, '12:00'), hours: 4, mode: 'hourly', status: 'confirmed', operator_id: 'op_2' },
    [['Request submitted via Gixbee', 'Anjali'], ['Confirmed', 'Suresh Nair']]);
  add('item_dg500', { first_name: 'Thomas', phone: '9447022310', landmark: 'Muthoor Parish Hall', qty: 1, start: istMs(today, '09:00'), end: istMs(today, '17:00'), hours: 8, mode: 'full_day', status: 'confirmed', source: 'offline', operator_id: 'op_1', notes: 'Phone booking' },
    [['Offline booking added', 'Suresh Nair']]);
  add('item_devika_mike', { first_name: 'Rahul', phone: '9847033215', landmark: 'Thukalassery Community Hall', qty: 1, start: istMs(today, '10:00'), end: istMs(today, '14:00'), hours: 4, mode: 'hourly', status: 'confirmed', operator_id: 'op_2' },
    [['Request submitted via Gixbee', 'Rahul'], ['Confirmed', 'Suresh Nair']]);
  add('item_devika_led', { first_name: 'Sneha', phone: '9895077402', landmark: 'Kizhakken Muthoor Auditorium', qty: 1, start: istMs(tomorrow, '16:00'), end: istMs(tomorrow, '20:00'), hours: 4, mode: 'half_day' },
    [['Request submitted via Gixbee', 'Sneha']]);
  const data = root;
  root = prevRoot;
  db = prev;
  return data;
}
