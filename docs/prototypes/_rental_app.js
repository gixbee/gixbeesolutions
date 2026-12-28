/** Gixbee Rental Services prototype UI. */

const ui = {
  role: 'owner',
  stacks: { owner: [{ s: 'dash' }], customer: [{ s: 'browse' }] },
  items: { cat: 'all', status: 'all' },
  cal: { item: 'all', tab: 'calendar', month: '' },
  reqs: { item: 'all', status: 'all', q: '' },
  wiz: null,
  area: null,
  calc: null,
};
let toastTimer = null;
let memoryStore = null;

const $ = function (id) { return document.getElementById(id); };
function esc(s) { return String(s == null ? '' : s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }
function val(id) { return $(id).value.trim(); }

function toast(msg, err) {
  const t = $('toast');
  t.textContent = msg;
  t.className = 'toast' + (err ? ' err' : '');
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(function () { t.hidden = true; }, 3000);
}

function readStore() {
  try { return JSON.parse(localStorage.getItem(STORE_KEY) || 'null'); } catch (e) { return memoryStore ? clone(memoryStore) : null; }
}
function save() {
  db.company.restore_days_left = restoreDaysLeft();
  try { localStorage.setItem(STORE_KEY, JSON.stringify(db)); } catch (e) { memoryStore = clone(db); }
}
function load() {
  const d = readStore();
  if (d && d.company && Array.isArray(d.items)) db = d;
  else { db = seedData(); save(); }
}

/** Every owner write goes through here. */
function ownerWrite(fn, okMsg, opts) {
  load();
  const actor = assertActiveActor();
  if (!actor) return false;
  if (db.company.deleted_at && !(opts && opts.allowDeleted)) {
    toast('Restore the business before making changes.', true);
    return false;
  }
  const err = fn(actor);
  if (err) { toast(err, true); load(); return false; }
  save();
  if (okMsg) toast(okMsg);
  return true;
}
function canOpenWrite() {
  load();
  if (!assertActiveActor()) return false;
  if (db.company.deleted_at) { toast('Restore the business before making changes.', true); return false; }
  return true;
}

/* ---------- Navigation ---------- */

function cur() { const st = ui.stacks[ui.role]; return st[st.length - 1]; }
function push(s, p) { ui.stacks[ui.role].push(Object.assign({ s: s }, p || {})); render(true); }
function replace(s, p) { const st = ui.stacks[ui.role]; st[st.length - 1] = Object.assign({ s: s }, p || {}); render(true); }
function back() {
  const st = ui.stacks[ui.role];
  if (cur().s === 'wizard' && ui.wiz.step > 1) { ui.wiz.step -= 1; return render(true); }
  if (cur().s === 'areas' && ui.area.step > 1) { ui.area.step -= 1; return render(true); }
  if (st.length > 1) { st.pop(); render(true); }
}

function chips(name, opts, value, wrapped) {
  return '<div class="chips' + (wrapped ? ' wrapped' : '') + '">' + opts.map(function (o) {
    return '<button type="button" class="chip' + (String(o[0]) === String(value) ? ' on' : '') + '" data-act="chip" data-name="' + name + '" data-val="' + esc(o[0]) + '">' + esc(o[1]) + '</button>';
  }).join('') + '</div>';
}
function seg(name, opts, value) {
  return '<div class="seg">' + opts.map(function (o) {
    return '<button type="button" class="' + (o[0] === value ? 'on' : '') + '" data-act="chip" data-name="' + name + '" data-val="' + o[0] + '">' + esc(o[1]) + '</button>';
  }).join('') + '</div>';
}
function field(label, key, value, o) {
  o = o || {};
  const type = o.type || 'text';
  return '<div class="fld"><label for="f_' + key + '">' + esc(label) + '</label><input class="in" id="f_' + key + '" data-bind="' + (o.bind || 'wiz') + '" data-key="' + key + '" type="' + type + '"' +
    (type === 'number' ? ' min="' + (o.min != null ? o.min : 0) + '" step="' + (o.step || 'any') + '" inputmode="decimal"' : '') +
    (o.ph ? ' placeholder="' + esc(o.ph) + '"' : '') + (o.disabled ? ' disabled' : '') + ' value="' + esc(value == null ? '' : value) + '"></div>';
}
function selectField(label, key, value, opts, bind) {
  const list = opts.map(function (o) { return Array.isArray(o) ? o : [o, o]; });
  if (value && !list.some(function (o) { return String(o[0]) === String(value); })) list.push([value, value]);
  return '<div class="fld"><label for="f_' + key + '">' + esc(label) + '</label><select class="in" id="f_' + key + '" data-bind="' + (bind || 'wiz') + '" data-key="' + key + '">' +
    list.map(function (o) { return '<option value="' + esc(o[0]) + '"' + (String(o[0]) === String(value) ? ' selected' : '') + '>' + esc(o[1]) + '</option>'; }).join('') + '</select></div>';
}
function kv(k, v) { return '<div class="kv"><span>' + esc(k) + '</span><b>' + esc(v) + '</b></div>'; }
function st(s, label) { return '<span class="st ' + s + '">' + esc(label || s) + '</span>'; }
function mask(r) { return r.phone_last4 ? '•••• ' + r.phone_last4 : 'No phone'; }
function opName(id) { const o = db.operators.find(function (x) { return x.id === id; }); return o ? o.name : 'Unassigned'; }
function countReq(status, itemId) { return db.requests.filter(function (r) { return r.status === status && (!itemId || r.item_id === itemId); }).length; }

function openSheet(html, drawer) {
  $('sheet').innerHTML = html;
  $('overlay').className = 'overlay' + (drawer ? ' drawer' : '');
  $('overlay').hidden = false;
  $('sheet').scrollTop = 0;
}
function closeSheet() { $('overlay').hidden = true; $('sheet').innerHTML = ''; }
function sheetBtns(label, act, id, cls) {
  return '<div class="foot"><button type="button" class="btn ghost" data-act="close">Close</button><button type="button" class="btn ' + (cls || '') + '" data-act="' + act + '" data-id="' + esc(id || '') + '">' + esc(label) + '</button></div>';
}
function inp(label, id, value, type, extra) {
  return '<div class="fld"><label for="' + id + '">' + esc(label) + '</label><input class="in" id="' + id + '" type="' + (type || 'text') + '" value="' + esc(value == null ? '' : value) + '" ' + (extra || '') + '></div>';
}
function sel(label, id, opts, value) {
  return '<div class="fld"><label for="' + id + '">' + esc(label) + '</label><select class="in" id="' + id + '">' + opts.map(function (o) {
    return '<option value="' + esc(o[0]) + '"' + (o[0] === value ? ' selected' : '') + '>' + esc(o[1]) + '</option>';
  }).join('') + '</select></div>';
}
function actorSelect() {
  return '<select class="in" id="actorSel" aria-label="Active actor">' + db.operators.map(function (o) {
    return '<option value="' + o.id + '"' + (o.id === db.active_actor_id ? ' selected' : '') + '>' + esc(o.name + ' · ' + o.status) + '</option>';
  }).join('') + '</select>';
}

/* ---------- Owner dashboard ---------- */

function viewDash() {
  const c = db.company;
  const a = currentActor();
  const pending = countReq('pending');
  const tiles = [
    ['items', '📦', 'Items'], ['calendar', '📅', 'Calendar & Bookings'], ['requests', '📥', 'Item Requests', pending],
    ['areas', '📍', 'Service Areas'], ['gallery', '🖼️', 'Photos & Gallery'], ['operators', '👥', 'Operators'],
    ['profile', '🏢', 'Business profile'], ['deleted', '🗑️', 'Deleted business', c.deleted_at ? 1 : 0],
  ];
  return '<div class="card hero"><h3>' + esc(c.name) + ' 🔒</h3><p class="mut">' + esc(c.address) + '</p>' +
    '<p class="mut">Service areas: ' + esc(db.service_areas.districts.join(', ') || 'None') + '</p>' +
    '<button type="button" class="link" data-act="go" data-to="areas">Manage service areas →</button></div>' +
    (c.deleted_at ? '<div class="note bad">This business is deleted and hidden from customers.</div>' : '') +
    '<div class="card"><label class="fl" for="actorSel">Acting as</label>' + actorSelect() +
    (a && a.status !== 'active' ? '<div class="note bad">This operator is disabled. Changes will be blocked.</div>' : '') + '</div>' +
    '<div class="strip">' +
    '<button type="button" class="stat" data-act="go" data-to="items"><b>' + db.items.filter(function (i) { return i.status === 'available'; }).length + '</b><span>Active Items</span></button>' +
    '<button type="button" class="stat" data-act="go" data-to="requests" data-status="pending"><b>' + pending + '</b><span>Pending Requests</span></button>' +
    '<button type="button" class="stat" data-act="go" data-to="requests" data-status="dispatched"><b>' + countReq('dispatched') + '</b><span>Dispatched Now</span></button></div>' +
    '<div class="grid2">' + tiles.map(function (t) {
      return '<button type="button" class="tile" data-act="go" data-to="' + t[0] + '">' + (t[3] ? '<span class="badge">' + t[3] + '</span>' : '') + '<i>' + t[1] + '</i><b>' + esc(t[2]) + '</b></button>';
    }).join('') + '</div>';
}

/* ---------- Items ---------- */

function viewItems() {
  const f = ui.items;
  const list = db.items.filter(function (i) { return (f.cat === 'all' || i.category === f.cat) && (f.status === 'all' || i.status === f.status); });
  let h = '<button type="button" class="btn" data-act="addItem" style="margin-bottom:10px">+ Add Item</button>';
  h += chips('itemCat', [['all', 'All']].concat(CATEGORIES.map(function (c) { return [c.slug, c.display_label]; })), f.cat);
  h += chips('itemStatus', [['all', 'All'], ['available', 'Available'], ['maintenance', 'Maintenance']], f.status);
  if (!list.length) h += '<div class="empty">No items match these filters.</div>';
  list.forEach(function (i) {
    const c = category(i.category);
    const p = countReq('pending', i.id);
    h += '<article class="card" data-item="' + i.id + '"><div class="swatch" style="background:' + esc(i.accent_color) + '"></div>' +
      '<div class="between"><span class="tag">' + c.icon + ' ' + esc(c.display_label) + '</span>' + st(i.status) + '</div>' +
      '<h3>' + esc(i.name) + '</h3><p class="mut">' + esc(c.spec_label) + ': ' + esc(i.variant_spec) + ' · Qty ' + i.total_qty + '</p>' +
      '<p class="rate">' + esc(rateSummary(i)) + '</p>' +
      (p ? st('pending', p + ' pending request' + (p > 1 ? 's' : '')) : '') +
      '<div class="acts"><button type="button" class="sm" data-act="go" data-to="requests" data-item="' + i.id + '">View Requests</button>' +
      '<button type="button" class="sm" data-act="go" data-to="calendar" data-item="' + i.id + '">Calendar</button>' +
      '<button type="button" class="sm pri" data-act="editItem" data-id="' + i.id + '">Edit</button></div></article>';
  });
  return h;
}

function blankItem() {
  return {
    category: '', name: '', variant_spec: '', total_qty: 1, status: 'available',
    hourly_rate: 0, half_day_rate: 0, full_day_rate: 0, full_day_hours: 8, per_unit_per_day: 0, overtime_rate: 0,
    min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60,
    rental_mode: 'with_driver', black_plate_confirmed: false, pkg_4h_40km_inr: 0, pkg_8h_80km_inr: 0, per_day_inr: 0,
    extra_km_rate_inr: 0, driver_batta_inr: 0, tolls_note: 'Tolls, parking & permit extra',
    fuel_policy: 'Not applicable', operator_policy: 'Self-operated', delivery_policy: 'Quoted by distance', deposit_inr: 0,
    accent_color: ACCENTS[0], photo_label: '',
  };
}
const RATE_FIELDS = [['hourly_rate', 'Hourly rate ₹'], ['half_day_rate', 'Half-day rate ₹ (4 hrs)'], ['full_day_rate', 'Full-day rate ₹'], ['per_unit_per_day', 'Per unit / day ₹']];

function startWizard(item) {
  const d = Object.assign(blankItem(), item ? clone(item) : {});
  const on = {};
  RATE_FIELDS.forEach(function (r) { on[r[0]] = item ? num(d[r[0]]) > 0 : r[0] === 'hourly_rate'; });
  ui.wiz = { step: 1, d: d, on: on, test: 3 };
  push('wizard');
}

function wizItem() {
  const d = clone(ui.wiz.d);
  ['total_qty', 'hourly_rate', 'half_day_rate', 'full_day_rate', 'full_day_hours', 'per_unit_per_day', 'overtime_rate', 'min_hours', 'buffer_minutes',
    'deposit_inr', 'pkg_4h_40km_inr', 'pkg_8h_80km_inr', 'per_day_inr', 'extra_km_rate_inr', 'driver_batta_inr'].forEach(function (k) { d[k] = num(d[k]); });
  d.name = String(d.name).trim();
  d.variant_spec = String(d.variant_spec).trim();
  d.photo_label = String(d.photo_label || '').trim() || d.name;
  const veh = ['rental_mode', 'black_plate_confirmed', 'pkg_4h_40km_inr', 'pkg_8h_80km_inr', 'per_day_inr', 'extra_km_rate_inr', 'driver_batta_inr', 'tolls_note'];
  const eq = ['hourly_rate', 'half_day_rate', 'full_day_rate', 'full_day_hours', 'per_unit_per_day', 'min_billing_mode', 'min_hours'];
  if (isVehicle(d)) {
    eq.forEach(function (k) { delete d[k]; });
    d.overtime_rate = 0;
  } else {
    veh.forEach(function (k) { delete d[k]; });
    RATE_FIELDS.forEach(function (r) { if (!ui.wiz.on[r[0]]) d[r[0]] = 0; });
    if (d.min_billing_mode === 'none') d.min_hours = 0;
    if (d.min_billing_mode === 'min_half_day') d.min_hours = 4;
  }
  return d;
}

function wizError(step) {
  const d = wizItem();
  if (step === 1) {
    if (!category(d.category)) return 'Choose a category.';
    if (d.name.length < 2) return 'Enter the item name.';
    if (!d.variant_spec) return 'Enter the variant spec.';
    if (!Number.isInteger(d.total_qty) || d.total_qty < 1) return 'Total quantity must be a whole number of 1 or more.';
  }
  if (step === 2) {
    if (isVehicle(d)) {
      if (d.rental_mode === 'self_drive' && !d.black_plate_confirmed) return 'Confirm the commercial black-plate (Rent-a-Cab) registration before saving a self-drive vehicle.';
      if (!availableModes(d).length) return 'Enter at least one vehicle package rate.';
      if ([d.extra_km_rate_inr, d.driver_batta_inr, d.buffer_minutes].some(function (x) { return x < 0; })) return 'Rates cannot be negative.';
    } else {
      const missing = RATE_FIELDS.find(function (r) { return ui.wiz.on[r[0]] && !(d[r[0]] > 0); });
      if (missing) return 'Enter the ' + missing[1].replace(' ₹', '') + ' or turn it off.';
      if (!availableModes(d).length) return 'Turn on at least one rate.';
      if (d.min_billing_mode === 'min_hours' && !(d.min_hours > 0)) return 'Enter the minimum hours.';
      if (d.min_billing_mode === 'min_half_day' && !(d.half_day_rate > 0)) return 'Turn on the half-day rate to use the minimum half-day rule.';
      if (d.overtime_rate < 0 || d.buffer_minutes < 0) return 'Values cannot be negative.';
    }
  }
  if (step === 3 && d.deposit_inr < 0) return 'Deposit cannot be negative.';
  return '';
}

function testBox() {
  const d = wizItem();
  const modes = availableModes(d);
  if (!modes.length) return '<p class="mut">Enter a rate to see a test estimate.</p>';
  const m = modes[0];
  const e = estimateFor(d, m.id, num(ui.wiz.test), 1);
  return '<p class="rate">' + esc(m.label) + ': ' + inr(e.base) + '</p><p class="mut">' + esc(e.billableLabel) + '</p>' +
    (e.ruleApplied ? '<div class="note warn">' + esc(e.ruleApplied) + '</div>' : '');
}

function viewWizard() {
  const w = ui.wiz;
  const d = w.d;
  const c = category(d.category);
  let h = '<div class="prog">' + [1, 2, 3].map(function (i) { return '<i class="' + (i <= w.step ? 'on' : '') + '"></i>'; }).join('') + '</div><p class="mut" style="margin-bottom:10px">Step ' + w.step + ' of 3</p>';
  if (w.step === 1) {
    h += '<div class="lbl">Category *</div>' + CATEGORIES.map(function (x) {
      return '<button type="button" class="opt' + (d.category === x.slug ? ' on' : '') + '" data-act="wizCat" data-val="' + x.slug + '"><span>' + x.icon + '</span><span><b>' + esc(x.display_label) + '</b><small>' + esc(x.examples) + '</small></span></button>';
    }).join('');
    h += '<div class="card" style="margin-top:10px">' + field('Item name *', 'name', d.name) +
      field('Variant spec' + (c ? ' · ' + c.spec_label : '') + ' *', 'variant_spec', d.variant_spec) +
      field('Total quantity *', 'total_qty', d.total_qty, { type: 'number', min: 1, step: 1 }) +
      '<span class="fl">Status</span>' + chips('wizStatus', [['available', 'Available'], ['maintenance', 'Maintenance']], d.status) + '</div>';
  } else if (w.step === 2 && isVehicle(d)) {
    h += '<div class="card"><span class="fl">Rental mode</span>' + seg('rentalMode', [['with_driver', 'With driver'], ['self_drive', 'Self drive']], d.rental_mode);
    if (d.rental_mode === 'self_drive') h += '<label class="check"><input type="checkbox" id="blackPlate"' + (d.black_plate_confirmed ? ' checked' : '') + '> Confirmed: commercial black-plate (Rent-a-Cab) registered vehicle</label>';
    h += '<div class="grid2">' + field('4h / 40 km ₹', 'pkg_4h_40km_inr', d.pkg_4h_40km_inr, { type: 'number' }) + field('8h / 80 km ₹', 'pkg_8h_80km_inr', d.pkg_8h_80km_inr, { type: 'number' }) +
      field('Per day ₹', 'per_day_inr', d.per_day_inr, { type: 'number' }) + field('Extra km ₹', 'extra_km_rate_inr', d.extra_km_rate_inr, { type: 'number' }) +
      field('Driver batta ₹', 'driver_batta_inr', d.driver_batta_inr, { type: 'number', disabled: d.rental_mode !== 'with_driver' }) + field('Buffer (minutes)', 'buffer_minutes', d.buffer_minutes, { type: 'number', step: 15 }) + '</div>' +
      field('Tolls note', 'tolls_note', d.tolls_note) + '</div>';
  } else if (w.step === 2) {
    h += '<div class="card">' + RATE_FIELDS.map(function (r) {
      return '<label class="check"><input type="checkbox" data-rate="' + r[0] + '"' + (w.on[r[0]] ? ' checked' : '') + '> ' + esc(r[1]) + '</label>' +
        (w.on[r[0]] ? '<div class="fld"><input class="in" aria-label="' + esc(r[1]) + '" id="f_' + r[0] + '" data-bind="wiz" data-key="' + r[0] + '" type="number" min="0" value="' + esc(d[r[0]] || '') + '"></div>' : '');
    }).join('') +
      '<span class="fl">Full-day hours</span>' + chips('fullDayHours', [[8, '8 hrs'], [12, '12 hrs']], d.full_day_hours) +
      field('Overtime rate ₹ / hr', 'overtime_rate', d.overtime_rate, { type: 'number' }) +
      selectField('Minimum billing', 'min_billing_mode', d.min_billing_mode, [['none', 'No minimum'], ['min_hours', 'Minimum hours'], ['min_half_day', 'Minimum half-day']]) +
      (d.min_billing_mode === 'min_hours' ? field('Minimum hours', 'min_hours', d.min_hours, { type: 'number', min: 1 }) : '') +
      field('Buffer between bookings (minutes)', 'buffer_minutes', d.buffer_minutes, { type: 'number', step: 15 }) + '</div>' +
      '<div class="card"><span class="fl">Live test estimate</span>' + field('Test hours', 'test', w.test, { type: 'number', min: 1, bind: 'test' }) + '<div id="testOut">' + testBox() + '</div></div>';
  } else {
    h += '<div class="card">' + selectField('Fuel policy', 'fuel_policy', d.fuel_policy, FUEL_POLICIES) +
      selectField('Operator policy', 'operator_policy', d.operator_policy, OPERATOR_POLICIES) +
      selectField('Delivery policy', 'delivery_policy', d.delivery_policy, DELIVERY_POLICIES) +
      field('Refundable security deposit ₹ (optional)', 'deposit_inr', d.deposit_inr, { type: 'number' }) +
      field('Photo label', 'photo_label', d.photo_label, { ph: d.name }) +
      '<span class="fl">Card color</span><div class="wrap">' + ACCENTS.map(function (a) {
        return '<button type="button" class="color' + (d.accent_color === a ? ' on' : '') + '" style="background:' + a + '" data-act="wizColor" data-val="' + a + '" aria-label="Color ' + a + '"></button>';
      }).join('') + '</div></div>';
  }
  return h + '<div class="foot"><button type="button" class="btn ghost" data-act="back">← Back</button>' +
    (w.step < 3 ? '<button type="button" class="btn" data-act="wizNext">Next →</button>' : '<button type="button" class="btn" data-act="wizSave">Save Item</button>') + '</div>';
}

/* ---------- Calendar ---------- */

function itemChips(name, value) {
  return chips(name, [['all', 'All Items']].concat(db.items.map(function (i) { return [i.id, i.name]; })), value);
}
const STATE_LABEL = { open: 'Open', partial: 'Partial', full: 'Full', disabled: 'Not available' };

function monthLabel(m) { return new Date(m + '-15T12:00:00Z').toLocaleDateString('en-IN', { month: 'long', year: 'numeric', timeZone: 'UTC' }); }
function shiftMonth(m, n) { const d = new Date(m + '-15T12:00:00Z'); d.setUTCMonth(d.getUTCMonth() + n); return d.toISOString().slice(0, 7); }

function viewCalendar() {
  const c = ui.cal;
  if (!c.month) c.month = todayIst().slice(0, 7);
  const item = c.item === 'all' ? null : findItem(c.item);
  let h = itemChips('calItem', c.item) + seg('calTab', [['calendar', 'Calendar'], ['bookings', 'Bookings'], ['settings', 'Settings']], c.tab);
  if (c.tab === 'bookings') {
    const list = db.requests.filter(function (r) { return isActiveBooking(r) && (!item || r.item_id === item.id); })
      .sort(function (a, b) { return Date.parse(a.start_at) - Date.parse(b.start_at); });
    h += '<button type="button" class="btn" data-act="offline" data-date="' + todayIst() + '" style="margin-bottom:10px">+ Add offline booking</button>';
    return h + (list.length ? list.map(slotCard).join('') : '<div class="empty">No active bookings.</div>');
  }
  if (c.tab === 'settings') {
    if (!item) return h + '<div class="empty">Select an item above to edit its buffer time.</div>';
    return h + '<div class="card"><h3>' + esc(item.name) + '</h3><p class="mut" style="margin-bottom:10px">Buffer time is kept free after each booking for turnaround.</p>' +
      inp('Buffer (minutes)', 'bufInput', item.buffer_minutes, 'number', 'min="0" step="15"') +
      '<button type="button" class="btn" data-act="saveBuffer" data-id="' + item.id + '">Save buffer</button></div>';
  }
  const first = c.month + '-01';
  const offset = new Date(first + 'T12:00:00Z').getUTCDay();
  const days = new Date(Date.UTC(+c.month.slice(0, 4), +c.month.slice(5, 7), 0)).getUTCDate();
  const today = todayIst();
  h += '<div class="card"><div class="between" style="margin-bottom:8px"><button type="button" class="sm" data-act="month" data-n="-1" aria-label="Previous month">‹</button>' +
    '<button type="button" class="link" data-act="jumpMonth" id="monthLbl">' + monthLabel(c.month) + ' ▾</button>' +
    '<button type="button" class="sm" data-act="month" data-n="1" aria-label="Next month">›</button></div><div class="cal">' +
    ['S', 'M', 'T', 'W', 'T', 'F', 'S'].map(function (x) { return '<div class="wd">' + x + '</div>'; }).join('') +
    '<span></span>'.repeat(offset);
  for (let i = 1; i <= days; i++) {
    const date = c.month + '-' + String(i).padStart(2, '0');
    let state;
    let label;
    if (item) {
      const s = dayState(item, date);
      state = s.state;
      label = item.total_qty > 1 && state !== 'disabled' ? s.free + '/' + item.total_qty + ' free' : STATE_LABEL[state];
    } else {
      const states = db.items.map(function (x) { return dayState(x, date).state; });
      const open = states.filter(function (s) { return s === 'open'; }).length;
      state = open === states.length ? 'open' : states.every(function (s) { return s === 'disabled'; }) ? 'disabled'
        : states.every(function (s) { return s === 'full' || s === 'disabled'; }) ? 'full' : 'partial';
      label = open + '/' + states.length + ' open';
    }
    h += '<button type="button" class="cell ' + state + (date === today ? ' today' : '') + '" data-act="day" data-date="' + date + '"><b>' + i + '</b><small>' + esc(label) + '</small></button>';
  }
  return h + '</div><div class="legend">' + Object.keys(STATE_LABEL).map(function (k) {
    const col = { open: 'var(--open)', partial: 'var(--pending)', full: 'var(--full)', disabled: 'var(--off)' }[k];
    return '<span><i style="background:' + col + '"></i>' + STATE_LABEL[k] + '</span>';
  }).join('') + '</div><p class="mut" style="margin-top:6px">Tap the month name to jump to another month.</p></div>';
}

function slotCard(r) {
  return '<div class="card"><div class="between"><span class="code">' + r.code + '</span>' + st(r.status) + '</div>' +
    '<h3>' + esc(r.snapshot_terms.name) + ' × ' + r.qty + '</h3><p class="mut">' + fmtSlot(r.start_at, r.end_at) + '</p>' +
    '<p class="mut">' + esc(r.customer_first_name) + ' · Source: ' + r.source + ' · Operator: ' + esc(opName(r.assigned_operator_id)) + '</p>' +
    (r.notes ? '<p class="mut">' + esc(r.notes) + '</p>' : '') + '</div>';
}

function daySheet(date) {
  const item = ui.cal.item === 'all' ? null : findItem(ui.cal.item);
  const list = dayBookings(item && item.id, date);
  let h = '<h2>Day schedule · ' + fmtDate(date) + '</h2>';
  if (item) {
    const s = dayState(item, date);
    h += '<p class="mut" style="margin-bottom:8px">' + esc(item.name) + ' ' + st(s.state, STATE_LABEL[s.state]) +
      (item.total_qty > 1 ? ' ' + s.free + '/' + item.total_qty + ' free' : '') + '</p>';
    if (s.override) h += '<div class="note">Override: ' + esc(s.override.state) + (s.override.note ? ' · ' + esc(s.override.note) : '') + '</div>';
  }
  h += list.length ? list.map(slotCard).join('') : '<div class="empty">No bookings on this day.</div>';
  h += '<div class="foot"><button type="button" class="btn" data-act="offline" data-date="' + date + '">+ Add offline booking</button></div>' +
    '<div class="foot"><button type="button" class="btn ghost" data-act="override" data-date="' + date + '">Day availability override</button></div>' +
    '<div class="foot"><button type="button" class="btn ghost" data-act="close">Close</button></div>';
  openSheet(h);
}

/* ---------- Requests ---------- */

function estimateHtml(r) {
  const t = r.snapshot_terms;
  let h = kv('Base estimate', inr(r.base_inr));
  if (r.transport_inr) h += kv('Transport', inr(r.transport_inr));
  if (r.operator_inr) h += kv('Operator', inr(r.operator_inr));
  if (r.overtime_hours) h += kv('Overtime ' + r.overtime_hours + ' hr × ' + inr(t.overtime_rate), inr(r.overtime_hours * num(t.overtime_rate)));
  h += kv('Final estimate', inr(r.final_estimate_inr));
  if (num(t.deposit_inr)) h += kv('Refundable deposit', inr(t.deposit_inr));
  return h;
}

function reqCard(r, owner) {
  const t = r.snapshot_terms;
  let h = '<article class="card" data-req="' + r.code + '"><div class="between"><span><span class="code">' + r.code + '</span> <b>' + esc(r.customer_first_name) + '</b> <span class="mut">' + mask(r) + '</span></span>' + st(r.status) + '</div>' +
    '<h3>' + esc(t.name) + ' × ' + r.qty + '</h3><p class="mut">🕒 ' + fmtSlot(r.start_at, r.end_at) + '</p>' +
    '<p class="mut">' + r.requested_hours + ' hr(s) requested · ' + esc(r.billable_label) + '</p>' +
    (r.rule_applied ? '<div class="note warn">' + esc(r.rule_applied) + '</div>' : '') +
    (r.site_landmark ? '<p class="mut">📍 ' + esc(r.site_landmark) + '</p>' : '') +
    '<p class="mut">Terms: ' + esc(rateSummary(t)) + ' · ' + esc([t.fuel_policy, t.operator_policy, t.delivery_policy].filter(Boolean).join(' · ')) + '</p>' +
    (t.tolls_note ? '<p class="mut">' + esc(t.tolls_note) + '</p>' : '') +
    '<div style="margin-top:6px">' + estimateHtml(r) + '</div>' +
    (r.start_meter || r.end_meter ? '<p class="mut">Meter: ' + esc(r.start_meter || '—') + ' → ' + esc(r.end_meter || '—') + '</p>' : '') +
    (r.cancel_reason ? '<p class="mut">Reason: ' + esc(r.cancel_reason) + '</p>' : '') +
    '<div class="acts">';
  if (owner) {
    if (r.status === 'pending') h += '<button type="button" class="sm ok" data-act="accept" data-id="' + r.id + '">Accept / Confirm</button><button type="button" class="sm bad" data-act="cancelReq" data-id="' + r.id + '">Cancel / Unavailable</button>';
    if (r.status === 'confirmed') h += '<button type="button" class="sm pri" data-act="dispatch" data-id="' + r.id + '">Mark Dispatched</button><button type="button" class="sm bad" data-act="cancelReq" data-id="' + r.id + '">Cancel</button>';
    if (r.status === 'dispatched') h += '<button type="button" class="sm pri" data-act="ret" data-id="' + r.id + '">Mark Returned</button>';
  }
  return h + '<button type="button" class="sm" data-act="history" data-id="' + r.id + '">Change history</button></div></article>';
}

function reqList() {
  const f = ui.reqs;
  const q = f.q.trim().toLowerCase();
  const list = db.requests.filter(function (r) {
    if (f.item !== 'all' && r.item_id !== f.item) return false;
    if (f.status !== 'all' && r.status !== f.status) return false;
    return !q || [r.code, r.customer_first_name, r.phone_last4].some(function (x) { return String(x).toLowerCase().indexOf(q) >= 0; });
  }).sort(function (a, b) { return num(b.code.slice(3)) - num(a.code.slice(3)); });
  return list.length ? list.map(function (r) { return reqCard(r, true); }).join('') : '<div class="empty">No requests match.</div>';
}

function viewRequests() {
  const f = ui.reqs;
  const scoped = cur().item;
  let h = '';
  if (scoped) h += seg('reqScope', [['item', 'Item → Requests'], ['all', 'All Requests']], f.item === scoped ? 'item' : 'all');
  h += itemChips('reqItem', f.item);
  h += chips('reqStatus', ['all', 'pending', 'confirmed', 'dispatched', 'returned', 'cancelled', 'expired'].map(function (s) { return [s, s[0].toUpperCase() + s.slice(1)]; }), f.status);
  h += '<input class="in" id="reqSearch" type="search" placeholder="Search RN-XX, first name, or last 4 digits" value="' + esc(f.q) + '" style="margin-bottom:8px">' +
    '<div class="between" style="margin-bottom:10px"><span class="mut">Acting as ' + esc(currentActorName()) + '</span><button type="button" class="sm" data-act="sweep">Run Expired Sweep</button></div>';
  return h + '<div id="reqList">' + reqList() + '</div>';
}

function transition(id, from, fn, msg) {
  const ok = ownerWrite(function (actor) {
    const r = findReq(id);
    if (!r || from.indexOf(r.status) < 0) return 'This request has already changed.';
    return fn(r, actor);
  }, msg);
  if (ok) { closeSheet(); render(); }
}

/* ---------- Other owner modules ---------- */

function viewAreas() {
  const a = ui.area;
  let h = '<div class="prog">' + [1, 2, 3].map(function (i) { return '<i class="' + (i <= a.step ? 'on' : '') + '"></i>'; }).join('') + '</div>';
  h += '<div class="lbl">' + ['State', 'District', 'Review & Save'][a.step - 1] + '</div><div class="card">';
  if (a.step === 1) {
    h += Object.keys(REGION).map(function (s) { return '<label class="check"><input type="checkbox" data-area="states" value="' + s + '"' + (a.states.indexOf(s) >= 0 ? ' checked' : '') + '> ' + s + '</label>'; }).join('');
  } else if (a.step === 2) {
    h += a.states.map(function (s) {
      return '<p class="fl">' + s + '</p><div class="grid2" style="gap:0 8px;margin-bottom:8px">' + REGION[s].map(function (d) {
        return '<label class="check"><input type="checkbox" data-area="districts" value="' + d + '"' + (a.districts.indexOf(d) >= 0 ? ' checked' : '') + '> ' + d + '</label>';
      }).join('') + '</div>';
    }).join('');
  } else {
    h += a.states.map(function (s) { return kv(s, REGION[s].filter(function (d) { return a.districts.indexOf(d) >= 0; }).join(', ') || 'None'); }).join('');
  }
  return h + '</div><div class="foot"><button type="button" class="btn ghost" data-act="back">← Back</button>' +
    (a.step < 3 ? '<button type="button" class="btn" data-act="areaNext">Next →</button>' : '<button type="button" class="btn" data-act="areaSave">Save service areas</button>') + '</div>';
}

function viewOperators() {
  return '<button type="button" class="btn" data-act="addOp" style="margin-bottom:10px">+ Add Operator</button>' + db.operators.map(function (o) {
    return '<div class="card" data-op="' + o.id + '"><div class="between"><b>' + esc(o.name) + '</b>' + st(o.status) + '</div><p class="mut">+91 ' + esc(o.phone) + (o.is_owner ? ' · Owner' : '') + '</p>' +
      (o.is_owner ? '' : '<div class="acts"><button type="button" class="sm" data-act="toggleOp" data-id="' + o.id + '">' + (o.status === 'active' ? 'Disable' : 'Enable') + '</button></div>') + '</div>';
  }).join('');
}

function viewProfile() {
  const c = db.company;
  return '<div class="card">' + inp('Legal business name 🔒', 'pName', c.name, 'text', 'disabled') +
    inp('Address', 'pAddr', c.address) + inp('Phone', 'pPhone', c.phone, 'tel') + inp('Hours', 'pHours', c.hours) +
    '<button type="button" class="btn" data-act="saveProfile">Save profile</button></div>';
}

function viewGallery() {
  return '<button type="button" class="btn" data-act="addPhoto" style="margin-bottom:10px">+ Add photo</button>' +
    (db.gallery.length ? '<div class="grid2">' + db.gallery.map(function (g) {
      return '<div class="photo" style="background:' + esc(g.accent_color) + '"><span>' + esc(g.label) + '</span><button type="button" class="sm" data-act="delPhoto" data-id="' + g.id + '">Delete</button></div>';
    }).join('') + '</div>' : '<div class="empty">No photos yet.</div>');
}

function viewDeleted() {
  const c = db.company;
  if (!c.deleted_at) {
    return '<div class="empty">No deleted business.</div><div class="foot"><button type="button" class="btn danger" data-act="delBiz">Delete ' + esc(c.name) + '</button></div>';
  }
  const left = restoreDaysLeft();
  return '<div class="card"><h3>' + esc(c.name) + '</h3><p class="rate">' + left + ' days left to restore</p><p class="mut">Items and booking history are kept while the business is hidden.</p>' +
    '<div class="foot"><button type="button" class="btn ok" data-act="restoreBiz"' + (left ? '' : ' disabled') + '>Restore business</button></div></div>';
}

/* ---------- Customer ---------- */

function custTabs() {
  return seg('custTab', [['browse', 'Browse'], ['mine', 'My Requests']], cur().s === 'mine' ? 'mine' : 'browse');
}
function liveItems() { return db.company.deleted_at ? [] : db.items; }

function viewBrowse() {
  return custTabs() + '<div class="lbl">Rental categories · Thiruvalla</div><div class="grid2">' + CATEGORIES.map(function (c) {
    const n = liveItems().filter(function (i) { return i.category === c.slug; }).length;
    return '<button type="button" class="tile" data-act="cat" data-val="' + c.slug + '"><i>' + c.icon + '</i><b>' + esc(c.display_label) + '</b><small>' + n + ' item' + (n === 1 ? '' : 's') + '</small></button>';
  }).join('') + '</div>';
}

function policyTags(i) {
  return '<div class="wrap">' + [i.fuel_policy, i.operator_policy, i.delivery_policy].filter(Boolean).map(function (p) { return '<span class="tag gray">' + esc(p) + '</span>'; }).join('') + '</div>';
}

function viewCat() {
  const list = liveItems().filter(function (i) { return i.category === cur().cat; });
  if (!list.length) return '<div class="empty">No items available in this category right now.</div>';
  return list.map(function (i) {
    const ok = i.status === 'available';
    return '<article class="card" data-item="' + i.id + '"><div class="swatch" style="background:' + esc(i.accent_color) + '"></div><div class="between"><h3>' + esc(i.name) + '</h3>' + (ok ? '' : st('maintenance')) + '</div>' +
      '<p class="mut">' + esc(i.variant_spec) + ' · Stock: ' + i.total_qty + '</p><p class="rate">' + esc(rateSummary(i)) + '</p>' + policyTags(i) +
      (ok ? '<div class="acts"><button type="button" class="sm pri grow" data-act="request" data-id="' + i.id + '">Request Item</button></div>' : '') + '</article>';
  }).join('');
}

function calcState() {
  const k = ui.calc;
  const item = findItem(k.item);
  const veh = isVehicle(item);
  const start = fromLocalInput(k.start);
  const qty = num(k.qty);
  const slab = veh ? VEHICLE_SLABS.find(function (s) { return s.id === k.mode; }) : null;
  const hours = veh ? slab.hours : num(k.hours);
  const end = start + hours * HOUR;
  let err = '';
  if (!Number.isFinite(start)) err = 'Choose a start date and time.';
  else if (start <= Date.now()) err = 'Choose a start time in the future.';
  else if (!(hours > 0)) err = 'Enter the number of hours.';
  else if (!Number.isInteger(qty) || qty < 1) err = 'Enter a whole quantity of 1 or more.';
  const valid = Number.isFinite(start) && hours > 0;
  const free = valid ? getAvailableQty(item.id, istIso(start), istIso(end)) : 0;
  if (!err) err = slotBlock(item.id, istIso(start), istIso(end), qty);
  const est = estimateFor(item, k.mode, hours, qty);
  return { item: item, start: start, end: end, hours: hours, qty: qty, free: free, err: err, est: est };
}

function calcOut() {
  const s = calcState();
  const i = s.item;
  let h = '<p class="mut" id="availQty">Available for this slot: <b>' + s.free + ' of ' + i.total_qty + '</b> (includes ' + i.buffer_minutes + ' min buffer)</p>';
  if (Number.isFinite(s.start) && s.hours > 0) h += '<p class="mut">' + fmtSlot(istIso(s.start), istIso(s.end)) + '</p>';
  if (isVehicle(i)) {
    h += kv('Package', inr(s.est.slabRate * s.qty)) + kv('Driver batta', inr(s.est.batta));
  }
  h += '<p class="rate" id="estBase" style="font-size:18px">Estimate: ' + inr(s.est.base) + '</p><p class="mut">' + esc(s.est.billableLabel) + '</p>';
  if (s.est.ruleApplied) h += '<div class="note warn" id="ruleNote">' + esc(s.est.ruleApplied) + '</div>';
  if (s.err) h += '<div class="note bad" id="slotErr">' + esc(s.err) + '</div>';
  return h;
}

function viewRequest() {
  const k = ui.calc;
  const i = findItem(k.item);
  if (!i || db.company.deleted_at) return '<div class="empty">This item is no longer available.</div>';
  const veh = isVehicle(i);
  const modes = availableModes(i);
  let h = '<div class="card"><span class="tag">' + esc(category(i.category).display_label) + '</span><h3>' + esc(i.name) + '</h3><p class="mut">' + esc(i.variant_spec) + ' · ' + esc(db.company.name) + '</p>' +
    '<p class="rate">' + esc(rateSummary(i)) + '</p>' + policyTags(i) +
    modes.map(function (m) { return kv(m.label + (m.id === 'full_day' ? ' (' + i.full_day_hours + ' hrs)' : ''), inr(i[m.field])); }).join('') +
    (num(i.overtime_rate) ? kv('Overtime', inr(i.overtime_rate) + '/hr') : '') +
    (veh && num(i.extra_km_rate_inr) ? kv('Extra km', inr(i.extra_km_rate_inr) + '/km') : '') +
    '<div class="note">' + (num(i.deposit_inr) ? 'Refundable security deposit: ' + inr(i.deposit_inr) + ', paid at handover.' : 'No security deposit.') + '</div></div>';
  h += '<div class="card"><span class="fl">' + (veh ? 'Package' : 'Pricing') + '</span>' + chips('calcMode', modes.map(function (m) { return [m.id, m.label]; }), k.mode, true) +
    field('Start (IST) *', 'start', k.start, { type: 'datetime-local', bind: 'calc' }) +
    '<div class="grid2">' + (veh ? '' : field('Requested hours *', 'hours', k.hours, { type: 'number', min: 1, step: 0.5, bind: 'calc' })) +
    field(veh ? 'Vehicles *' : 'Quantity *', 'qty', k.qty, { type: 'number', min: 1, step: 1, bind: 'calc' }) + '</div>' +
    (veh && k.mode === 'per_day' ? '<p class="mut">Per day reserves the vehicle for 12 hours.</p>' : '') +
    (veh && i.tolls_note ? '<p class="mut">' + esc(i.tolls_note) + '</p>' : '') +
    '<div id="calcOut">' + calcOut() + '</div></div>';
  h += '<div class="card">' + field('First name *', 'first_name', k.first_name, { bind: 'calc' }) +
    field('Phone *', 'phone', k.phone, { type: 'tel', bind: 'calc', ph: '10-digit mobile number' }) +
    field('Site area / landmark *', 'landmark', k.landmark, { bind: 'calc' }) + '</div>';
  return h + '<button type="button" class="btn" data-act="submitReq">Submit Request</button>';
}

function viewPass() {
  const r = findReq(cur().id);
  if (!r) return '<div class="empty">Request not found.</div>';
  return '<div class="card pass"><p class="mut">Request sent</p><div class="big">' + r.code + '</div>' + st(r.status) +
    '<h3 style="margin-top:10px">' + esc(r.snapshot_terms.name) + ' × ' + r.qty + '</h3><p class="mut">' + fmtSlot(r.start_at, r.end_at) + '</p>' +
    '<p class="mut">' + esc(r.customer_first_name) + ' · ' + mask(r) + '</p><p class="mut">📍 ' + esc(r.site_landmark) + '</p>' +
    '<p class="rate" style="font-size:18px">' + inr(r.final_estimate_inr) + '</p><p class="mut">' + esc(r.billable_label) + '</p>' +
    (r.rule_applied ? '<div class="note warn">' + esc(r.rule_applied) + '</div>' : '') +
    '<div class="note good">Direct settlement at handover</div></div>' +
    '<button type="button" class="btn" data-act="toMine">View My Requests</button>';
}

function viewMine() {
  const list = db.requests.filter(function (r) { return r.source === 'gixbee' && !r.owner_entered; })
    .sort(function (a, b) { return num(b.code.slice(3)) - num(a.code.slice(3)); });
  return custTabs() + (list.length ? list.map(function (r) { return reqCard(r, false); }).join('') : '<div class="empty">You have not sent any requests yet.</div>');
}

/* ---------- Render ---------- */

const VIEWS = {
  dash: ['Dashboard', viewDash], items: ['Items', viewItems], wizard: ['Item', viewWizard], calendar: ['Calendar & Bookings', viewCalendar],
  requests: ['Item Requests', viewRequests], areas: ['Service Areas', viewAreas], operators: ['Operators', viewOperators],
  profile: ['Business profile', viewProfile], gallery: ['Photos & Gallery', viewGallery], deleted: ['Deleted business', viewDeleted],
  browse: ['Rental Services', viewBrowse], cat: ['Category', viewCat], request: ['Request Item', viewRequest], pass: ['Confirmation', viewPass], mine: ['My Requests', viewMine],
};

function render(top) {
  const c = cur();
  const v = VIEWS[c.s];
  let title = v[0];
  if (c.s === 'wizard') title = ui.wiz.d.id ? 'Edit Item' : 'Add Item';
  if (c.s === 'cat') title = category(c.cat).display_label;
  $('title').innerHTML = '<em>Gixbee</em> | ' + esc(title);
  $('backBtn').disabled = ui.stacks[ui.role].length < 2;
  $('roleOwner').classList.toggle('on', ui.role === 'owner');
  $('roleCustomer').classList.toggle('on', ui.role === 'customer');
  const scrolls = Array.prototype.map.call(document.querySelectorAll('#main .chips'), function (x) { return x.scrollLeft; });
  $('main').innerHTML = v[1]();
  document.querySelectorAll('#main .chips').forEach(function (x, i) {
    if (!top && scrolls[i] != null) x.scrollLeft = scrolls[i];
    const on = x.querySelector('.chip.on');
    if (on && x.scrollWidth > x.clientWidth) {
      const l = on.offsetLeft - x.offsetLeft;
      if (l < x.scrollLeft || l + on.offsetWidth > x.scrollLeft + x.clientWidth) x.scrollLeft = Math.max(0, l - 20);
    }
  });
  if (top) window.scrollTo(0, 0);
}

function tickClock() { $('clock').textContent = fmtTime(Date.now(), true) + ' IST'; }

function goOwner(to, b) {
  const item = b.dataset.item || 'all';
  if (to === 'calendar') ui.cal = { item: item, tab: 'calendar', month: todayIst().slice(0, 7) };
  if (to === 'requests') ui.reqs = { item: item, status: b.dataset.status || 'all', q: '' };
  if (to === 'areas') ui.area = { step: 1, states: db.service_areas.states.slice(), districts: db.service_areas.districts.slice() };
  push(to, to === 'requests' && b.dataset.item ? { item: item } : {});
}

function itemOptions() { return db.items.map(function (i) { return [i.id, i.name]; }); }

const ACT = {
  back: back,
  close: closeSheet,
  role: function (b) { ui.role = b.dataset.val; closeSheet(); load(); render(true); },
  reset: function () {
    db = seedData();
    save();
    ui.stacks = { owner: [{ s: 'dash' }], customer: [{ s: 'browse' }] };
    ui.items = { cat: 'all', status: 'all' };
    closeSheet();
    render(true);
    toast('Demo data restored');
  },
  go: function (b) { goOwner(b.dataset.to, b); },
  chip: function (b) {
    const n = b.dataset.name;
    const v = b.dataset.val;
    if (n === 'itemCat') ui.items.cat = v;
    if (n === 'itemStatus') ui.items.status = v;
    if (n === 'calItem') ui.cal.item = v;
    if (n === 'calTab') ui.cal.tab = v;
    if (n === 'reqItem') ui.reqs.item = v;
    if (n === 'reqStatus') ui.reqs.status = v;
    if (n === 'reqScope') ui.reqs.item = v === 'item' ? cur().item : 'all';
    if (n === 'wizStatus') ui.wiz.d.status = v;
    if (n === 'fullDayHours') ui.wiz.d.full_day_hours = +v;
    if (n === 'rentalMode') {
      if (v === 'self_drive' && ui.wiz.d.rental_mode !== 'self_drive') ui.wiz.d.black_plate_confirmed = false;
      ui.wiz.d.rental_mode = v;
    }
    if (n === 'calcMode') ui.calc.mode = v;
    if (n === 'custTab') { ui.stacks.customer = [{ s: v }]; return render(true); }
    render();
  },

  addItem: function () { if (canOpenWrite()) startWizard(null); },
  editItem: function (b) { if (canOpenWrite()) startWizard(findItem(b.dataset.id)); },
  wizCat: function (b) { ui.wiz.d.category = b.dataset.val; render(); },
  wizColor: function (b) { ui.wiz.d.accent_color = b.dataset.val; render(); },
  wizNext: function () {
    const err = wizError(ui.wiz.step);
    if (err) return toast(err, true);
    ui.wiz.step += 1;
    render(true);
  },
  wizSave: function () {
    const err = wizError(1) || wizError(2) || wizError(3);
    if (err) return toast(err, true);
    const d = wizItem();
    const ok = ownerWrite(function () {
      if (d.id) {
        const idx = db.items.findIndex(function (i) { return i.id === d.id; });
        if (idx < 0) return 'This item no longer exists.';
        db.items[idx] = d;
      } else {
        d.id = 'item_' + Date.now().toString(36);
        db.items.unshift(d);
      }
    }, 'Item saved');
    if (ok) { ui.stacks.owner.pop(); render(true); }
  },

  month: function (b) { ui.cal.month = shiftMonth(ui.cal.month, +b.dataset.n); render(); },
  jumpMonth: function () { openSheet('<h2>Jump to month</h2>' + inp('Month', 'jumpInput', ui.cal.month, 'month') + sheetBtns('Go', 'doJump')); },
  doJump: function () {
    const v = val('jumpInput');
    if (!/^\d{4}-\d{2}$/.test(v)) return toast('Choose a month.', true);
    ui.cal.month = v;
    closeSheet();
    render();
  },
  day: function (b) { daySheet(b.dataset.date); },
  saveBuffer: function (b) {
    const v = Number(val('bufInput'));
    if (val('bufInput') === '' || !(v >= 0)) return toast('Enter buffer minutes of 0 or more.', true);
    if (ownerWrite(function () { findItem(b.dataset.id).buffer_minutes = v; }, 'Buffer saved')) render();
  },
  offline: function (b) {
    if (!canOpenWrite()) return;
    const date = b.dataset.date;
    const itemId = ui.cal.item === 'all' ? db.items[0].id : ui.cal.item;
    const ops = db.operators.filter(function (o) { return o.status === 'active'; }).map(function (o) { return [o.id, o.name]; });
    openSheet('<h2>Add offline booking</h2>' + sel('Item *', 'oItem', itemOptions(), itemId) +
      inp('Client name *', 'oName', '') + inp('Phone', 'oPhone', '', 'tel') +
      inp('Start (IST) *', 'oStart', date + 'T09:00', 'datetime-local') + inp('End (IST) *', 'oEnd', date + 'T13:00', 'datetime-local') +
      inp('Qty *', 'oQty', 1, 'number', 'min="1" step="1"') + sel('Assigned operator *', 'oOp', [['', 'Select operator']].concat(ops), '') +
      sel('Source', 'oSrc', [['offline', 'offline'], ['gixbee', 'gixbee']], 'offline') + inp('Notes', 'oNotes', '') +
      sheetBtns('Add booking', 'saveOffline'));
  },
  saveOffline: function () {
    const f = { item: val('oItem'), name: val('oName'), phone: val('oPhone'), start: fromLocalInput(val('oStart')), end: fromLocalInput(val('oEnd')), qty: Number(val('oQty')), op: val('oOp'), src: val('oSrc'), notes: val('oNotes') };
    const ok = ownerWrite(function () {
      const item = findItem(f.item);
      if (!f.name) return 'Enter the client name.';
      if (f.phone && f.phone.replace(/\D/g, '').length < 10) return 'Enter a valid phone number.';
      if (!(f.end > f.start)) return 'End time must be after start time.';
      if (!Number.isInteger(f.qty) || f.qty < 1) return 'Enter a whole quantity of 1 or more.';
      if (!f.op) return 'Choose an assigned operator.';
      const block = slotBlock(item.id, istIso(f.start), istIso(f.end), f.qty);
      if (block) return block;
      const hours = Math.round((f.end - f.start) / HOUR * 100) / 100;
      const modes = availableModes(item);
      const mode = isVehicle(item) ? (modes.find(function (m) { return m.hours >= hours; }) || modes[modes.length - 1]) : modes[0];
      const r = buildRequest(item, { first_name: f.name, phone: f.phone, qty: f.qty, start: f.start, end: f.end, hours: hours, mode: mode.id, status: 'confirmed', source: f.src, operator_id: f.op, notes: f.notes });
      r.owner_entered = true;
      appendAudit(r, 'Offline booking added');
      db.requests.push(r);
    }, 'Booking added');
    if (ok) { closeSheet(); render(); }
  },
  override: function (b) {
    if (!canOpenWrite()) return;
    const date = b.dataset.date;
    const itemId = ui.cal.item === 'all' ? db.items[0].id : ui.cal.item;
    const o = getOverride(itemId, date) || { state: 'open', note: '' };
    openSheet('<h2>Day availability · ' + fmtDate(date) + '</h2>' + sel('Item', 'vItem', itemOptions(), itemId) +
      sel('Availability', 'vState', [['open', 'open'], ['full', 'full'], ['disabled', 'disabled']], o.state) +
      inp('Note (optional)', 'vNote', o.note) +
      '<button type="button" class="link" data-act="clearOverride" data-date="' + date + '">Clear override</button>' +
      sheetBtns('Save', 'saveOverride', date));
  },
  saveOverride: function (b) {
    const date = b.dataset.id;
    const item = val('vItem');
    const o = { state: val('vState'), note: val('vNote') };
    if (ownerWrite(function () { db.calendar_overrides[overrideKey(item, date)] = o; }, 'Availability updated')) { render(); daySheet(date); }
  },
  clearOverride: function (b) {
    const date = b.dataset.date;
    const item = val('vItem');
    if (ownerWrite(function () { delete db.calendar_overrides[overrideKey(item, date)]; }, 'Override cleared')) { render(); daySheet(date); }
  },

  sweep: function () {
    load();
    if (!assertActiveActor()) return;
    const n = sweepExpiredRequests();
    save();
    render();
    toast(n ? n + ' request(s) expired' : 'No requests to expire');
  },
  history: function (b) {
    const r = findReq(b.dataset.id);
    openSheet('<h2>Change history · ' + r.code + '</h2>' + r.audit_log.slice().reverse().map(function (l) {
      return '<div class="log"><b>' + esc(l.action) + '</b><p class="mut">' + esc(l.actor_name) + ' · ' + esc(l.at) + '</p></div>';
    }).join('') + '<button type="button" class="btn ghost" data-act="close">Close</button>', true);
  },
  accept: function (b) {
    if (!canOpenWrite()) return;
    const r = findReq(b.dataset.id);
    const free = getAvailableQty(r.item_id, r.start_at, r.end_at, r.id);
    openSheet('<h2>Accept ' + r.code + '</h2><p class="mut" style="margin-bottom:10px">' + esc(r.snapshot_terms.name) + ' × ' + r.qty + ' · ' + free + ' free for this slot</p>' +
      inp('Transport ₹ (optional)', 'aTrans', '', 'number', 'min="0"') + inp('Operator ₹ (optional)', 'aOper', '', 'number', 'min="0"') +
      sheetBtns('Confirm', 'doAccept', r.id, 'ok'));
  },
  doAccept: function (b) {
    const t = num(val('aTrans'));
    const o = num(val('aOper'));
    transition(b.dataset.id, ['pending'], function (r, actor) {
      if (t < 0 || o < 0) return 'Charges cannot be negative.';
      const block = slotBlock(r.item_id, r.start_at, r.end_at, r.qty, r.id);
      if (block) return block;
      r.status = 'confirmed';
      r.transport_inr = t;
      r.operator_inr = o;
      r.assigned_operator_id = actor.id;
      r.final_estimate_inr = finalEstimate(r);
      appendAudit(r, 'Confirmed' + (t ? ' · transport ' + inr(t) : '') + (o ? ' · operator ' + inr(o) : ''));
    }, 'Request confirmed');
  },
  cancelReq: function (b) {
    if (!canOpenWrite()) return;
    const r = findReq(b.dataset.id);
    openSheet('<h2>Cancel ' + r.code + '</h2>' + CANCEL_REASONS.map(function (x) {
      return '<label class="check"><input type="radio" name="reason" value="' + esc(x) + '"> ' + esc(x) + '</label>';
    }).join('') + sheetBtns('Cancel request', 'doCancel', r.id, 'danger'));
  },
  doCancel: function (b) {
    const pick = document.querySelector('input[name="reason"]:checked');
    transition(b.dataset.id, ['pending', 'confirmed'], function (r) {
      if (!pick) return 'Choose a reason.';
      r.status = 'cancelled';
      r.cancel_reason = pick.value;
      appendAudit(r, 'Cancelled: ' + pick.value);
    }, 'Request cancelled');
  },
  dispatch: function (b) {
    if (!canOpenWrite()) return;
    const r = findReq(b.dataset.id);
    openSheet('<h2>Dispatch ' + r.code + '</h2>' + inp('Start hour-meter / odometer (optional)', 'dMeter', '') + sheetBtns('Mark Dispatched', 'doDispatch', r.id));
  },
  doDispatch: function (b) {
    const m = val('dMeter');
    transition(b.dataset.id, ['confirmed'], function (r) {
      r.status = 'dispatched';
      r.start_meter = m;
      appendAudit(r, 'Dispatched' + (m ? ' · start meter ' + m : ''));
    }, 'Marked dispatched');
  },
  ret: function (b) {
    if (!canOpenWrite()) return;
    const r = findReq(b.dataset.id);
    openSheet('<h2>Return ' + r.code + '</h2>' + inp('End meter reading (optional)', 'rMeter', '') +
      inp('Overtime hours (optional)', 'rOver', '', 'number', 'min="0" step="0.5"') +
      '<p class="mut">Overtime rate: ' + inr(r.snapshot_terms.overtime_rate) + '/hr</p>' + sheetBtns('Mark Returned', 'doReturn', r.id));
  },
  doReturn: function (b) {
    const m = val('rMeter');
    const o = num(val('rOver'));
    transition(b.dataset.id, ['dispatched'], function (r) {
      if (o < 0) return 'Overtime hours cannot be negative.';
      r.status = 'returned';
      r.end_meter = m;
      r.overtime_hours = o;
      r.final_estimate_inr = finalEstimate(r);
      appendAudit(r, 'Returned' + (o ? ' · ' + o + ' hr overtime' : '') + ' · final ' + inr(r.final_estimate_inr));
    }, 'Marked returned');
  },

  areaNext: function () {
    const a = ui.area;
    if (a.step === 1 && !a.states.length) return toast('Choose at least one state.', true);
    if (a.step === 1) a.districts = a.districts.filter(function (d) { return a.states.some(function (s) { return REGION[s].indexOf(d) >= 0; }); });
    if (a.step === 2 && !a.districts.length) return toast('Choose at least one district.', true);
    a.step += 1;
    render(true);
  },
  areaSave: function () {
    const a = ui.area;
    if (ownerWrite(function () {
      db.service_areas = { states: a.states.filter(function (s) { return REGION[s].some(function (d) { return a.districts.indexOf(d) >= 0; }); }), districts: a.districts.slice() };
    }, 'Service areas saved')) { ui.stacks.owner.pop(); render(true); }
  },
  addOp: function () {
    if (!canOpenWrite()) return;
    openSheet('<h2>Add Operator</h2>' + inp('Name *', 'nName', '') + inp('Phone *', 'nPhone', '', 'tel') + sheetBtns('Add', 'saveOp'));
  },
  saveOp: function () {
    const name = val('nName');
    const phone = val('nPhone').replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '');
    if (ownerWrite(function () {
      if (name.length < 2) return 'Enter the operator name.';
      if (!/^[6-9]\d{9}$/.test(phone)) return 'Enter a valid 10-digit mobile number.';
      if (db.operators.some(function (o) { return o.phone === phone; })) return 'This phone number is already added.';
      db.operators.push({ id: 'op_' + Date.now().toString(36), name: name, phone: phone, status: 'active', is_owner: false });
    }, 'Operator added')) { closeSheet(); render(); }
  },
  toggleOp: function (b) {
    if (ownerWrite(function () {
      const o = db.operators.find(function (x) { return x.id === b.dataset.id; });
      if (o.is_owner) return 'The owner cannot be disabled.';
      o.status = o.status === 'active' ? 'disabled' : 'active';
    }, 'Operator updated')) render();
  },
  saveProfile: function () {
    const a = val('pAddr'), p = val('pPhone'), h = val('pHours');
    if (ownerWrite(function () {
      if (!a || !p || !h) return 'Fill in address, phone and hours.';
      Object.assign(db.company, { address: a, phone: p, hours: h });
    }, 'Profile saved')) render();
  },
  addPhoto: function () {
    if (!canOpenWrite()) return;
    openSheet('<h2>Add photo</h2>' + inp('Photo label *', 'gLabel', '') +
      sel('Color', 'gColor', ACCENTS.map(function (a, i) { return [a, ['Blue', 'Teal', 'Purple', 'Amber', 'Rose', 'Slate'][i]]; }), ACCENTS[0]) + sheetBtns('Add', 'savePhoto'));
  },
  savePhoto: function () {
    const label = val('gLabel'), color = val('gColor');
    if (ownerWrite(function () {
      if (!label) return 'Enter a photo label.';
      db.gallery.push({ id: 'g' + Date.now().toString(36), label: label, accent_color: color });
    }, 'Photo added')) { closeSheet(); render(); }
  },
  delPhoto: function (b) {
    if (ownerWrite(function () { db.gallery = db.gallery.filter(function (g) { return g.id !== b.dataset.id; }); }, 'Photo deleted')) render();
  },
  delBiz: function () {
    if (!canOpenWrite()) return;
    openSheet('<h2>Delete business?</h2><p class="mut">Customers will stop seeing your items. You can restore it within 30 days.</p>' + sheetBtns('Delete', 'doDelBiz', '', 'danger'));
  },
  doDelBiz: function () {
    if (ownerWrite(function () { db.company.deleted_at = istIso(Date.now()); }, 'Business deleted')) { closeSheet(); render(); }
  },
  restoreBiz: function () {
    if (ownerWrite(function () {
      if (!restoreDaysLeft()) return 'The 30-day restore window has ended.';
      db.company.deleted_at = null;
    }, 'Business restored', { allowDeleted: true })) render();
  },

  cat: function (b) { push('cat', { cat: b.dataset.val }); },
  request: function (b) {
    const i = findItem(b.dataset.id);
    const modes = availableModes(i);
    ui.calc = { item: i.id, mode: modes[0].id, start: addDays(todayIst(), 1) + 'T09:00', hours: 3, qty: 1, first_name: '', phone: '', landmark: '' };
    push('request');
  },
  submitReq: function () {
    load();
    if (db.company.deleted_at || !findItem(ui.calc.item)) return toast('This item is no longer available.', true);
    const k = ui.calc;
    if (!availableModes(findItem(k.item)).some(function (m) { return m.id === k.mode; })) return toast('Pricing for this item changed. Please reopen it.', true);
    const s = calcState();
    if (s.err) return toast(s.err, true);
    const name = k.first_name.trim();
    const phone = k.phone.replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '');
    const landmark = k.landmark.trim();
    if (!name) return toast('Enter your first name.', true);
    if (!/^[6-9]\d{9}$/.test(phone)) return toast('Enter a valid 10-digit mobile number.', true);
    if (!landmark) return toast('Enter the site area or landmark.', true);
    const r = buildRequest(s.item, { first_name: name, phone: phone, landmark: landmark, qty: s.qty, start: s.start, end: s.end, hours: s.hours, mode: k.mode });
    appendAudit(r, 'Request submitted via Gixbee', name);
    db.requests.push(r);
    save();
    replace('pass', { id: r.id });
  },
  toMine: function () { ui.stacks.customer = [{ s: 'mine' }]; render(true); },
};

function onField(t) {
  const bind = t.dataset.bind;
  const key = t.dataset.key;
  if (bind === 'wiz') {
    ui.wiz.d[key] = t.value;
    if (key === 'min_billing_mode') return render();
    if ($('testOut')) $('testOut').innerHTML = testBox();
  } else if (bind === 'test') {
    ui.wiz.test = t.value;
    $('testOut').innerHTML = testBox();
  } else if (bind === 'calc') {
    ui.calc[key] = t.value;
    if ($('calcOut')) $('calcOut').innerHTML = calcOut();
  }
}

function bootRental() {
  load();
  if (sweepExpiredRequests()) save();
  tickClock();
  setInterval(tickClock, 1000);

  document.addEventListener('click', function (e) {
    if (e.target.id === 'overlay') return closeSheet();
    const b = e.target.closest('[data-act]');
    if (b && !b.disabled && ACT[b.dataset.act]) ACT[b.dataset.act](b);
  });
  document.addEventListener('input', function (e) {
    const t = e.target;
    if (t.dataset.bind && t.tagName !== 'SELECT') onField(t);
    if (t.id === 'reqSearch') { ui.reqs.q = t.value; $('reqList').innerHTML = reqList(); }
  });
  document.addEventListener('change', function (e) {
    const t = e.target;
    if (t.dataset.bind && t.tagName === 'SELECT') onField(t);
    else if (t.id === 'actorSel') { load(); db.active_actor_id = t.value; save(); render(); }
    else if (t.dataset.rate) { ui.wiz.on[t.dataset.rate] = t.checked; render(); }
    else if (t.id === 'blackPlate') ui.wiz.d.black_plate_confirmed = t.checked;
    else if (t.dataset.area) {
      const list = ui.area[t.dataset.area];
      const i = list.indexOf(t.value);
      if (t.checked && i < 0) list.push(t.value);
      if (!t.checked && i >= 0) list.splice(i, 1);
    } else if (t.id === 'vItem') {
      const date = document.querySelector('[data-act="saveOverride"]').dataset.id;
      const o = getOverride(t.value, date) || { state: 'open', note: '' };
      $('vState').value = o.state;
      $('vNote').value = o.note;
    }
  });
  window.addEventListener('storage', function (e) {
    if (e.key !== STORE_KEY) return;
    const d = readStore();
    if (!d || !d.company) return;
    db = d;
    const s = cur().s;
    if (s === 'requests' && $('reqList')) $('reqList').innerHTML = reqList();
    else if (s === 'request' && $('calcOut') && findItem(ui.calc.item)) $('calcOut').innerHTML = calcOut();
    else if (['wizard', 'areas', 'profile'].indexOf(s) < 0 && !(s === 'calendar' && ui.cal.tab === 'settings')) render();
  });
  render(true);
}

bootRental();
