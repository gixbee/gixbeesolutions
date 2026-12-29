/** Gixbee Rental Services owner UI. */

const ui = {
  stacks: { owner: [{ s: 'types' }] },
  cal: { item: 'all', tab: 'calendar', month: '' },
  reqs: { item: 'all', status: 'all', q: '' },
  wiz: null,
  area: null,
  sim: null,
  app: null,
  selected_onboarding_category: '',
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
  if (!root || !db) return;
  db.restore_days_left = restoreDaysLeft();
  try { localStorage.setItem(STORE_KEY, JSON.stringify(root)); } catch (e) { memoryStore = clone(root); }
}
function load() {
  const d = readStore();
  if (validRoot(d)) useRoot(d);
  else { root = seedData(); useRoot(root); save(); }
}

/** Every owner write goes through here. */
function ownerWrite(fn, okMsg, opts) {
  load();
  const actor = assertActiveActor();
  if (!actor) return false;
  if (db.deleted_at && !(opts && opts.allowDeleted)) {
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
  if (db.deleted_at) { toast('Restore the business before making changes.', true); return false; }
  return true;
}

/* ---------- Navigation ---------- */

function cur() { const st = ui.stacks.owner; return st[st.length - 1]; }
function push(s, p) { ui.stacks.owner.push(Object.assign({ s: s }, p || {})); render(true); }
function replace(s, p) { const st = ui.stacks.owner; st[st.length - 1] = Object.assign({ s: s }, p || {}); render(true); }
function back() {
  const st = ui.stacks.owner;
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

function bufferOwnerHelp(item) {
  const buf = num(item.buffer_minutes);
  const ex = bufferTurnaroundLabel(item, istIso(istMs(todayIst(), '17:00')));
  return '<div class="note" style="margin:10px 0 12px"><p style="margin:0 0 6px;font-weight:800">Buffer minutes = turnaround time (not billed)</p>' +
    '<p class="mut" style="margin:0 0 8px">After the <b>rental end time</b>, Gixbee keeps this unit blocked so your crew can switch off, disconnect, load, refuel, and travel. ' +
    'The <b>customer app uses the same rule</b> — they cannot book inside this gap. Calendar colours, Accept/Confirm, and Simulate Request all include buffer.</p>' +
    '<p class="mut" style="margin:0 0 6px"><b>Example today — ' + esc(item.name) + ':</b> ' + esc(ex) + '</p>' +
    (buf >= 90 ? '<p class="mut" style="margin:0">Large sets (e.g. 500 kVA) often use <b>90 min</b> because cable recovery and truck load take longer.</p>' : '') +
    '</div>';
}

function st(s, label) { return '<span class="st ' + s + '">' + esc(label || s) + '</span>'; }
function itemStatusBadge(item) {
  return item.status === 'available' ? st('available', 'Active') : st('inactive', 'Inactive');
}
function itemActiveToggleHtml(item) {
  const on = item.status === 'available';
  return '<label class="item-active"><span><b>Active on Gixbee</b><small class="mut">' +
    (on ? 'Customers can find and request this' : 'Saved as draft — turn on when ready') + '</small></span>' +
    '<input type="checkbox" class="sw" data-item-toggle="active" data-id="' + esc(item.id) + '"' +
    (on ? ' checked' : '') + ' aria-label="Active on Gixbee"></label>';
}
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
  const a = currentActor();
  const pending = countReq('pending');
  const track = businessTrack(db);
  const itemLabel = track === TRACK_VEHICLE ? 'Vehicles' : 'Items';
  const tiles = [
    ['items', track === TRACK_VEHICLE ? '🚗' : '📦', itemLabel], ['calendar', '📅', 'Calendar & Bookings'], ['requests', '📥', 'Item Requests', pending],
    ['areas', '📍', 'Service Areas'], ['gallery', '🖼️', 'Photos & Gallery'], ['operators', '👥', 'Operators'],
    ['profile', '🏢', 'Business profile'], ['deleted', '🗑️', 'Deleted business', db.deleted_at ? 1 : 0],
  ];
  return '<button type="button" class="link" data-act="allBiz" style="margin-bottom:8px">← All Businesses</button>' +
    '<div class="card hero"><span class="tag" style="margin-bottom:6px">' + esc(trackLabel(track)) + '</span>' +
    '<h3>' + esc(db.name) + ' 🔒</h3><p class="mut">' + esc(db.address) + '</p>' +
    '<p class="mut">Service areas: ' + esc(db.service_areas.districts.join(', ') || 'None') + '</p>' +
    '<button type="button" class="link" data-act="go" data-to="areas">Manage service areas →</button></div>' +
    (db.deleted_at ? '<div class="note bad">This business is deleted and hidden from customers.</div>' : '') +
    '<div class="card"><label class="fl" for="actorSel">Acting as</label>' + actorSelect() +
    (a && a.status !== 'active' ? '<div class="note bad">This operator is disabled. Changes will be blocked.</div>' : '') + '</div>' +
    '<div class="strip">' +
    '<button type="button" class="stat" data-act="go" data-to="items"><b>' + db.items.filter(function (i) { return i.status === 'available'; }).length + '</b><span>' + esc(itemLabel) + '</span></button>' +
    '<button type="button" class="stat" data-act="go" data-to="requests" data-status="pending"><b>' + pending + '</b><span>Pending Requests</span></button>' +
    '<button type="button" class="stat" data-act="go" data-to="requests" data-status="dispatched"><b>' + countReq('dispatched') + '</b><span>Active Out</span></button></div>' +
    '<div class="grid2">' + tiles.map(function (t) {
      return '<button type="button" class="tile" data-act="go" data-to="' + t[0] + '">' + (t[3] ? '<span class="badge">' + t[3] + '</span>' : '') + '<i>' + t[1] + '</i><b>' + esc(t[2]) + '</b></button>';
    }).join('') + '</div>';
}

/* ---------- Items ---------- */

function vehicleCategoryPickHtml(opts) {
  opts = opts || {};
  const pickAct = opts.pickAct || 'itemsPickVehicleSub';
  const subs = VEHICLE_SUBCATEGORIES.map(function (sub) {
    return '<button type="button" class="opt" data-act="' + pickAct + '" data-val="' + sub.slug + '"><span style="font-size:22px">' + sub.icon + '</span><span class="grow"><b>' + esc(sub.label) + '</b><small>' + esc(sub.seatRange) + ' · ' + esc(sub.examples) + '</small></span><span>›</span></button>';
  }).join('');
  if (opts.embedded) return subs;
  const foot = opts.footBackDash
    ? '<div class="foot"><button type="button" class="btn ghost" data-act="go" data-to="dash">← Back</button></div>'
    : '';
  return '<div class="prog">' + [1, 2, 3].map(function (i) { return '<i class="' + (i === 1 ? 'on' : '') + '"></i>'; }).join('') + '</div>' +
    '<p class="mut" style="margin-bottom:10px">Step 1 of 3</p>' +
    '<p class="mut" style="margin-bottom:10px">Step 1 — Choose vehicle type (hatchback, sedan, Innova, Tempo, bus…).</p>' +
    '<p class="mut" style="margin-bottom:10px">Seat counts show <b>passengers + driver (total)</b> — e.g. 16+D is 17 including driver.</p>' +
    subs + foot;
}

function equipmentCategoryPickHtml(opts) {
  opts = opts || {};
  const pickAct = opts.pickAct || 'itemsPickCat';
  const cats = equipmentCategories().map(function (cat) {
    return '<button type="button" class="opt" data-act="' + pickAct + '" data-val="' + cat.slug + '"><span style="font-size:22px">' + cat.icon + '</span><span class="grow"><b>' + esc(cat.display_label) + '</b><small>' + esc(cat.examples) + '</small></span><span>›</span></button>';
  }).join('');
  if (opts.embedded) return cats;
  const foot = opts.footBackDash
    ? '<div class="foot"><button type="button" class="btn ghost" data-act="go" data-to="dash">← Back</button></div>'
    : '';
  return '<div class="prog">' + [1, 2, 3].map(function (i) { return '<i class="' + (i === 1 ? 'on' : '') + '"></i>'; }).join('') + '</div>' +
    '<p class="mut" style="margin-bottom:10px">Step 1 of 3</p>' +
    '<p class="mut" style="margin-bottom:10px">Step 1 — Choose which equipment category this item belongs to.</p>' +
    cats + foot;
}

function viewItems() {
  const track = businessTrack(db);
  const addLabel = track === TRACK_VEHICLE ? '+ Add Vehicle' : '+ Add Item';

  if (track === TRACK_EQUIPMENT && !db.items.length) {
    return equipmentCategoryPickHtml({ footBackDash: true });
  }
  if (track === TRACK_VEHICLE && !db.items.length) {
    return vehicleCategoryPickHtml({ footBackDash: true });
  }

  let h = '<button type="button" class="btn" data-act="addItem" style="margin-bottom:10px">' + addLabel + '</button>';
  db.items.forEach(function (i) {
    const ic = category(i.category);
    const vsub = isVehicle(i) ? vehicleSubcategory(i.vehicle_subcategory) : null;
    const seatLine = num(i.passenger_seats) ? vehicleSeatLabel(i.passenger_seats) : '';
    const p = countReq('pending', i.id);
    h += '<article class="card" data-item="' + i.id + '"><div class="swatch" style="background:' + esc(i.accent_color) + '"></div>' +
      '<div class="between"><span class="tag">' + (vsub ? vsub.icon + ' ' + esc(vsub.label) : ic ? ic.icon + ' ' + esc(ic.display_label) : '') + '</span>' + itemStatusBadge(i) + '</div>' +
      '<h3>' + esc(i.name) + '</h3><p class="mut">' + (seatLine ? esc(seatLine) + ' · ' : '') + esc(i.variant_spec) + ' · Qty ' + i.total_qty + '</p>' +
      '<p class="rate">' + esc(rateSummary(i)) + '</p>' + itemActiveToggleHtml(i) +
      '<div class="acts"><button type="button" class="sm" data-act="go" data-to="requests" data-item="' + i.id + '">Requests' + (p ? ' (' + p + ')' : '') + '</button>' +
      '<button type="button" class="sm" data-act="go" data-to="calendar" data-item="' + i.id + '">Calendar</button>' +
      '<button type="button" class="sm" data-act="simulateItem" data-id="' + i.id + '">Simulate Request</button>' +
      '<button type="button" class="sm pri" data-act="editItem" data-id="' + i.id + '">Edit</button></div></article>';
  });
  return h;
}

function blankItem() {
  return {
    category: '', name: '', variant_spec: '', total_qty: 1, status: 'inactive',
    hourly_rate: 0, half_day_rate: 0, full_day_rate: 0, full_day_hours: 8, per_unit_per_day: 0, overtime_rate: 0,
    min_billing_mode: 'min_hours', min_hours: 4, buffer_minutes: 60,
    rental_mode: 'with_driver', black_plate_confirmed: false, pkg_4h_40km_inr: 0, pkg_8h_80km_inr: 0, per_day_inr: 0,
    extra_km_rate_inr: 0, extra_hr_rate_inr: 0, driver_batta_inr: 0, night_halt_inr: 0,
    tolls_note: 'Tolls, parking & interstate permit extra', garage_hub: '', ac_note: 'AC', dl_check_note: '',
    fuel_policy: 'Not applicable', operator_policy: 'Self-operated', delivery_policy: 'Quoted by distance', deposit_inr: 0,
    accent_color: ACCENTS[0], photo_label: '',
    vehicle_subcategory: '', passenger_seats: 0, fuel_type: '', use_case: '',
  };
}
const RATE_FIELDS = [['hourly_rate', 'Hourly rate ₹'], ['half_day_rate', 'Half-day rate ₹ (4 hrs)'], ['full_day_rate', 'Full-day rate ₹'], ['per_unit_per_day', 'Per unit / day ₹']];
const PER_UNIT_CATEGORIES = ['event_furniture_pandal'];

function equipmentUsesPerUnitOnly(d, w) {
  const on = w && w.on;
  const anyTime = num(d.hourly_rate) || num(d.half_day_rate) || num(d.full_day_rate) ||
    (on && (on.hourly_rate || on.half_day_rate || on.full_day_rate));
  const anyUnit = num(d.per_unit_per_day) > 0 || (on && on.per_unit_per_day);
  return anyUnit && !anyTime;
}

function equipmentWizardRateFields(d, w) {
  const cat = wizCategorySlug() || d.category;
  const perUnitOnly = equipmentUsesPerUnitOnly(d, w);
  const showUnit = num(d.per_unit_per_day) > 0 || (w.on && w.on.per_unit_per_day) ||
    PER_UNIT_CATEGORIES.indexOf(cat) >= 0;
  return RATE_FIELDS.filter(function (r) {
    if (r[0] === 'per_unit_per_day') {
      if (perUnitOnly || showUnit && !num(d.hourly_rate) && !num(d.half_day_rate) && !num(d.full_day_rate) && !(w.on.hourly_rate || w.on.half_day_rate || w.on.full_day_rate)) return true;
      if (PER_UNIT_CATEGORIES.indexOf(cat) >= 0 && !num(d.hourly_rate) && !num(d.half_day_rate) && !num(d.full_day_rate)) return true;
      return false;
    }
    return !perUnitOnly;
  });
}

function wizCategorySlug() {
  const w = ui.wiz;
  if (!w) return '';
  if (businessTrack(db) === TRACK_VEHICLE) return 'car_rentals';
  return w.catSlug || w.d.category || '';
}
function wizVehicleSubSlug() {
  const w = ui.wiz;
  if (!w) return '';
  return w.vehicleSubSlug || w.d.vehicle_subcategory || '';
}
function wizardMasterList() {
  const slug = wizCategorySlug();
  let list;
  if (slug === 'car_rentals') list = masterListForWizard(slug, wizVehicleSubSlug());
  else list = masterList(slug);
  const q = ui.wiz && ui.wiz.catalogQ;
  if (q && slug !== 'car_rentals') list = list.filter(function (m) { return masterMatchesCatalogSearch(m, slug, q); });
  else if (q && slug === 'car_rentals') {
    const lq = q.toLowerCase();
    list = list.filter(function (m) {
      return (m.name + ' ' + (m.spec || '')).toLowerCase().indexOf(lq) >= 0;
    });
  }
  return list;
}

function fillWizFromMaster(slug, name) {
  const t = masterByName(slug, name);
  if (!t) return;
  const d = ui.wiz.d;
  const keepId = d.id;
  const keepStatus = d.status;
  Object.assign(d, itemFromMaster(t, 0));
  if (keepId) d.id = keepId;
  else delete d.id;
  d.category = slug;
  ui.wiz.catSlug = slug;
  if (t.vehicle_subcategory) ui.wiz.vehicleSubSlug = t.vehicle_subcategory;
  d.status = keepId ? (keepStatus || d.status) : 'inactive';
  const on = {};
  RATE_FIELDS.forEach(function (r) { on[r[0]] = num(d[r[0]]) > 0; });
  ui.wiz.on = on;
  ui.wiz.pickedTemplate = name;
}

function startWizard(item) {
  const track = businessTrack(db);
  const d = Object.assign(blankItem(), item ? clone(item) : {});
  if (item) d.category = item.category;
  else if (track === TRACK_VEHICLE) {
    d.category = 'car_rentals';
    if (!item) {
      d.rental_mode = 'with_driver';
      d.black_plate_confirmed = false;
    }
  }
  const on = {};
  RATE_FIELDS.forEach(function (r) { on[r[0]] = item ? num(d[r[0]]) > 0 : r[0] === 'hourly_rate'; });
  ui.wiz = {
    step: 1, d: d, on: on, test: 3,
    catSlug: item ? item.category : (track === TRACK_EQUIPMENT ? '' : 'car_rentals'),
    vehicleSubSlug: item ? (item.vehicle_subcategory || '') : '',
    pickedTemplate: item ? item.name : '',
    catalogQ: '',
  };
  push('wizard');
}

function wizItem() {
  const d = clone(ui.wiz.d);
  ['total_qty', 'hourly_rate', 'half_day_rate', 'full_day_rate', 'full_day_hours', 'per_unit_per_day', 'overtime_rate', 'min_hours', 'buffer_minutes',
    'deposit_inr', 'pkg_4h_40km_inr', 'pkg_8h_80km_inr', 'per_day_inr', 'extra_km_rate_inr', 'extra_hr_rate_inr', 'driver_batta_inr', 'night_halt_inr'].forEach(function (k) { d[k] = num(d[k]); });
  d.name = String(d.name).trim();
  d.variant_spec = String(d.variant_spec).trim();
  d.photo_label = String(d.photo_label || '').trim() || d.name;
  const veh = ['rental_mode', 'black_plate_confirmed', 'pkg_4h_40km_inr', 'pkg_8h_80km_inr', 'per_day_inr', 'extra_km_rate_inr', 'extra_hr_rate_inr', 'driver_batta_inr', 'night_halt_inr', 'tolls_note', 'garage_hub', 'ac_note', 'dl_check_note'];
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
    const slug = wizCategorySlug();
    d.category = slug;
    if (businessTrack(db) === TRACK_EQUIPMENT && !slug && !d.id) return 'Choose an equipment category.';
    if (businessTrack(db) === TRACK_VEHICLE && !wizVehicleSubSlug() && !d.id) return 'Choose a vehicle type (hatchback, sedan, Tempo…).';
    if (!ui.wiz.pickedTemplate && !d.id) return 'Choose a master template.';
    if (d.name.length < 2) return 'Enter the item name.';
    if (!d.variant_spec) return 'Enter the variant spec.';
    if (!Number.isInteger(d.total_qty) || d.total_qty < 1) return 'Total quantity must be a whole number of 1 or more.';
  }
  if (step === 2) {
    if (isVehicle(d)) {
      if (d.rental_mode === 'self_drive' && !d.black_plate_confirmed) return 'Confirm the commercial black-plate (Rent-a-Cab) registration before saving a self-drive vehicle.';
      if (!availableModes(d).length) return 'Enter at least one vehicle package rate.';
      if ([d.extra_km_rate_inr, d.extra_hr_rate_inr, d.driver_batta_inr, d.night_halt_inr, d.buffer_minutes].some(function (x) { return x < 0; })) return 'Rates cannot be negative.';
    } else {
      const missing = RATE_FIELDS.find(function (r) { return ui.wiz.on[r[0]] && !(d[r[0]] > 0); });
      if (missing) return 'Enter the ' + missing[1].replace(' ₹', '') + ' or turn it off.';
      if (!availableModes(d).length) return 'Turn on at least one rate.';
      if (d.min_billing_mode === 'min_hours' && !(d.min_hours > 0)) return 'Enter the minimum hours.';
      if (d.min_billing_mode === 'min_half_day' && !(d.half_day_rate > 0)) return 'Turn on the half-day rate to use the minimum half-day rule.';
      if (d.overtime_rate < 0 || d.buffer_minutes < 0) return 'Values cannot be negative.';
    }
  }
  if (step === 3) {
    if (d.deposit_inr < 0) return 'Deposit cannot be negative.';
  }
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
    const track = businessTrack(db);
    const slug = wizCategorySlug();
    if (track === TRACK_EQUIPMENT && !slug && !d.id) {
      h += '<p class="mut" style="margin-bottom:10px">Step 1 — Choose which equipment category this item belongs to.</p>';
      h += equipmentCategoryPickHtml({ pickAct: 'wizPickCat', embedded: true });
    } else if (track === TRACK_VEHICLE && !wizVehicleSubSlug() && !d.id) {
      h += '<p class="mut" style="margin-bottom:10px">Step 1 — Choose vehicle type.</p>';
      h += vehicleCategoryPickHtml({ pickAct: 'wizPickVehicleSub', embedded: true });
    } else {
      const catLbl = category(slug);
      const vsub = track === TRACK_VEHICLE ? vehicleSubcategory(wizVehicleSubSlug()) : null;
      if (track === TRACK_EQUIPMENT && !d.id) {
        h += '<div class="between" style="margin-bottom:8px"><span class="tag">' + catLbl.icon + ' ' + esc(catLbl.display_label) + '</span><button type="button" class="link" data-act="wizClearCat">Change category</button></div>';
      } else if (track === TRACK_VEHICLE && !d.id && vsub) {
        h += '<div class="between" style="margin-bottom:8px"><span class="tag">' + vsub.icon + ' ' + esc(vsub.label) + ' · ' + esc(vsub.seatRange) + '</span><button type="button" class="link" data-act="wizClearVehicleSub">Change type</button></div>';
      }
      h += '<input class="in" type="search" placeholder="Search catalogue (e.g. cooler, pressure pump, drill…)" data-bind="wiz" data-key="catalogQ" value="' + esc(w.catalogQ || '') + '" style="margin-bottom:10px">';
      const mlist = wizardMasterList();
      if (!mlist.length) h += '<div class="empty">No templates match. Try another term or change category.</div>';
      h += mlist.map(function (m) {
        const seat = num(m.passenger_seats) ? vehicleSeatLabel(m.passenger_seats) + ' · ' : '';
        return '<button type="button" class="opt' + (w.pickedTemplate === m.name ? ' on' : '') + '" data-act="wizTemplate" data-val="' + esc(m.name) + '"><span><b>' + esc(m.name) + '</b><small>' + esc(seat + (m.spec || m.fuel_type || '')) + '</small></span></button>';
      }).join('');
      h += '<div class="card" style="margin-top:10px">' + field('Item name *', 'name', d.name) +
        field('Variant spec' + (c ? ' · ' + c.spec_label : '') + ' *', 'variant_spec', d.variant_spec) +
        field('Total quantity *', 'total_qty', d.total_qty, { type: 'number', min: 1, step: 1 }) +
        '<p class="mut" style="margin-top:8px">Saves as inactive — turn on <b>Active on Gixbee</b> on the catalogue card when ready.</p></div>';
    }
  } else if (w.step === 2 && isVehicle(d)) {
    h += '<div class="card"><span class="fl">Rental mode</span>' + seg('rentalMode', [['with_driver', 'With driver'], ['self_drive', 'Self drive']], d.rental_mode);
    if (d.rental_mode === 'self_drive') h += '<label class="check"><input type="checkbox" id="blackPlate"' + (d.black_plate_confirmed ? ' checked' : '') + '> Confirmed: commercial black-plate (Rent-a-Cab) registered vehicle</label>';
    h += '<div class="grid2">' + field('4h / 40 km ₹', 'pkg_4h_40km_inr', d.pkg_4h_40km_inr, { type: 'number' }) + field('8h / 80 km ₹', 'pkg_8h_80km_inr', d.pkg_8h_80km_inr, { type: 'number' }) +
      field('Per day ₹', 'per_day_inr', d.per_day_inr, { type: 'number' }) + field('Extra km ₹', 'extra_km_rate_inr', d.extra_km_rate_inr, { type: 'number' }) +
      field('Extra hour ₹', 'extra_hr_rate_inr', d.extra_hr_rate_inr, { type: 'number' }) +
      field('Driver batta ₹', 'driver_batta_inr', d.driver_batta_inr, { type: 'number', disabled: d.rental_mode !== 'with_driver' }) +
      field('Night halt ₹', 'night_halt_inr', d.night_halt_inr, { type: 'number' }) +
      field('Buffer (minutes)', 'buffer_minutes', d.buffer_minutes, { type: 'number', step: 15 }) + '</div>' +
      field('Tolls note', 'tolls_note', d.tolls_note) + '</div>';
  } else if (w.step === 2) {
    const rateFields = equipmentWizardRateFields(d, w);
    const perUnitOnly = equipmentUsesPerUnitOnly(d, w);
    h += '<div class="card">' + (perUnitOnly ? '<p class="mut" style="margin:0 0 10px">Bulk hire — rate is <b>per unit per day</b> × quantity (chairs, tables, hose rolls).</p>' : '') +
      rateFields.map(function (r) {
        return '<label class="check"><input type="checkbox" data-rate="' + r[0] + '"' + (w.on[r[0]] ? ' checked' : '') + '> ' + esc(r[1]) + '</label>' +
          (w.on[r[0]] ? '<div class="fld"><input class="in" aria-label="' + esc(r[1]) + '" id="f_' + r[0] + '" data-bind="wiz" data-key="' + r[0] + '" type="number" min="0" value="' + esc(d[r[0]] || '') + '"></div>' : '');
      }).join('') +
      (!perUnitOnly ? '<span class="fl">Full-day hours</span>' + chips('fullDayHours', [[8, '8 hrs'], [12, '12 hrs']], d.full_day_hours) +
        field('Overtime rate ₹ / hr', 'overtime_rate', d.overtime_rate, { type: 'number' }) +
        selectField('Minimum billing', 'min_billing_mode', d.min_billing_mode, [['none', 'No minimum'], ['min_hours', 'Minimum hours'], ['min_half_day', 'Minimum half-day']]) +
        (d.min_billing_mode === 'min_hours' ? field('Minimum hours', 'min_hours', d.min_hours, { type: 'number', min: 1 }) : '') : '') +
      field('Buffer between bookings (minutes)', 'buffer_minutes', d.buffer_minutes, { type: 'number', step: 15 }) +
      '<p class="mut" style="margin:-4px 0 0">Turnaround after rental <b>end</b> — blocks the next customer slot; same rule in the Gixbee app.</p></div>' +
      '<div class="card"><span class="fl">Live test estimate</span>' + field('Test hours', 'test', w.test, { type: 'number', min: 1, bind: 'test' }) + '<div id="testOut">' + testBox() + '</div></div>';
  } else if (w.step === 3 && isVehicle(d)) {
    const districts = (db.service_areas && db.service_areas.districts || []).join(', ');
    h += '<div class="card"><p class="note" style="margin-top:0">Pickup uses your <b>business address</b> and <b>service areas</b> (profile & Service Areas) — set once for the fleet.</p>' +
      '<p class="mut" style="margin:6px 0 0"><b>Yard / office:</b> ' + esc(db.address || 'Set in Business profile') + '</p>' +
      (districts ? '<p class="mut" style="margin:4px 0 0"><b>Districts served:</b> ' + esc(districts) + '</p>' : '<p class="mut" style="margin:4px 0 0"><button type="button" class="link" data-act="go" data-to="areas">Add service areas →</button></p>') +
      '</div><div class="card">' + field('AC / comfort note', 'ac_note', d.ac_note) +
      (d.rental_mode === 'self_drive' ? field('DL check note', 'dl_check_note', d.dl_check_note, { ph: 'Valid Indian DL · min 2 years' }) : '') +
      field('Refundable security deposit ₹', 'deposit_inr', d.deposit_inr, { type: 'number' }) +
      field('Photo label', 'photo_label', d.photo_label, { ph: d.name }) +
      '<span class="fl">Card color</span><div class="wrap">' + ACCENTS.map(function (a) {
        return '<button type="button" class="color' + (d.accent_color === a ? ' on' : '') + '" style="background:' + a + '" data-act="wizColor" data-val="' + a + '" aria-label="Color ' + a + '"></button>';
      }).join('') + '</div></div>';
  } else if (w.step === 3) {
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
    return h + '<div class="card"><h3>' + esc(item.name) + '</h3>' + bufferOwnerHelp(item) +
      inp('Buffer (minutes)', 'bufInput', item.buffer_minutes, 'number', 'min="0" step="15"') +
      '<p class="mut" style="margin:6px 0 10px">Typical: 45–60 min for mikes/pumps; <b>90 min</b> for large DG (500 kVA) and tempo travellers.</p>' +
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
  return h + '</div><p class="mut" style="margin-top:8px">Partial/Full uses rental end + buffer minutes — same as customer search.</p><div class="legend">' + Object.keys(STATE_LABEL).map(function (k) {
    const col = { open: 'var(--open)', partial: 'var(--pending)', full: 'var(--full)', disabled: 'var(--off)' }[k];
    return '<span><i style="background:' + col + '"></i>' + STATE_LABEL[k] + '</span>';
  }).join('') + '</div><p class="mut" style="margin-top:6px">Tap the month name to jump to another month.</p></div>';
}

function slotCard(r) {
  const item = findItem(r.item_id);
  let buf = '';
  if (item && isActiveBooking(r)) {
    buf = '<p class="mut">🔒 ' + esc(bufferTurnaroundLabel(item, r.end_at)) + '</p>';
  }
  return '<div class="card"><div class="between"><span class="code">' + r.code + '</span>' + st(r.status) + '</div>' +
    '<h3>' + esc(r.snapshot_terms.name) + ' × ' + r.qty + '</h3><p class="mut">' + fmtSlot(r.start_at, r.end_at) + '</p>' + buf +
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
    (function () {
      const item = findItem(r.item_id);
      if (!item || r.status === 'returned' || r.status === 'cancelled' || r.status === 'expired') return '';
      return '<p class="mut">🔒 ' + esc(bufferTurnaroundLabel(item, r.end_at)) + '</p>';
    })() +
    '<p class="mut">' + r.requested_hours + ' hr(s) requested · ' + esc(r.billable_label) + '</p>' +
    (r.source === 'gixbee' && r.status === 'pending' ? '<div class="note good">Customer waiting — confirm or decline before start time (Run Expired Sweep after).</div>' : '') +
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
    '<div class="between" style="margin-bottom:10px"><span class="mut">Acting as ' + esc(currentActorName()) + '</span>' +
    '<button type="button" class="sm" data-act="helpBuffer">Buffer help</button></div>';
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
  const track = businessTrack(db);
  const districts = (db.service_areas && db.service_areas.districts || []).join(', ') || 'None';
  let h = '<div class="card"><span class="tag">' + esc(trackLabel(track)) + '</span><h3>Business profile</h3>';
  h += kv('Description', db.brief_description || '—');
  h += kv('Pickup / yard address', db.address || '—');
  h += kv('Districts served', districts);
  h += kv('Documents on file', (db.documents || []).map(function (d) { return d.type; }).join(', ') || '—') + '</div>';
  return h + '<div class="card">' + inp('Legal business name 🔒', 'pName', db.name, 'text', 'disabled') +
    inp('Address', 'pAddr', db.address) + inp('Phone', 'pPhone', db.phone, 'tel') + inp('Hours', 'pHours', db.hours) +
    '<button type="button" class="link" data-act="go" data-to="areas" style="margin:8px 0 12px">Edit service areas →</button>' +
    '<button type="button" class="btn" data-act="saveProfile">Save profile</button></div>';
}

function viewGallery() {
  return '<button type="button" class="btn" data-act="addPhoto" style="margin-bottom:10px">+ Add photo</button>' +
    (db.gallery.length ? '<div class="grid2">' + db.gallery.map(function (g) {
      return '<div class="photo" style="background:' + esc(g.accent_color) + '"><span>' + esc(g.label) + '</span><button type="button" class="sm" data-act="delPhoto" data-id="' + g.id + '">Delete</button></div>';
    }).join('') + '</div>' : '<div class="empty">No photos yet.</div>');
}

function viewDeleted() {
  if (!db.deleted_at) {
    return '<div class="empty">No deleted business.</div><div class="foot"><button type="button" class="btn danger" data-act="delBiz">Delete ' + esc(db.name) + '</button></div>';
  }
  const left = restoreDaysLeft();
  return '<div class="card"><h3>' + esc(db.name) + '</h3><p class="rate">' + left + ' days left to restore</p><p class="mut">Items and booking history are kept while the business is hidden.</p>' +
    '<div class="foot"><button type="button" class="btn ok" data-act="restoreBiz"' + (left ? '' : ' disabled') + '>Restore business</button></div></div>';
}

/* ---------- Render ---------- */

const VIEWS = {
  types: ['Get started', viewTypes], pickTrack: ['Rental track', viewPickTrack],
  apply: ['Registration', viewApply], businesses: ['Business Dashboard', viewBusinesses],
  dash: ['Dashboard', viewDash], items: ['Items', viewItems], wizard: ['Item', viewWizard], calendar: ['Calendar & Bookings', viewCalendar],
  requests: ['Item Requests', viewRequests], areas: ['Service Areas', viewAreas], operators: ['Operators', viewOperators],
  profile: ['Business profile', viewProfile], gallery: ['Photos & Gallery', viewGallery], deleted: ['Deleted business', viewDeleted],
};

function render(top) {
  const c = cur();
  const v = VIEWS[c.s];
  let title = v[0];
  if (c.s === 'wizard') {
    const veh = db && businessTrack(db) === TRACK_VEHICLE;
    title = ui.wiz.d.id ? (veh ? 'Edit Vehicle' : 'Edit Item') : (veh ? 'Add Vehicle' : 'Add Item');
  }
  $('title').innerHTML = '<em>Gixbee</em> | ' + esc(title);
  $('backBtn').disabled = ui.stacks.owner.length < 2;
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

const ACT = Object.assign({}, ONBOARDING_ACT, SIM_ACT, {
  back: back,
  close: closeSheet,
  openSim: function () {
    load();
    const onBiz = ui.stacks.owner.some(function (x) { return x.s === 'dash'; });
    if (!onBiz || !db || db.deleted_at) return toast('Open a business dashboard first.', true);
    openSimulator(ui.reqs.item !== 'all' ? ui.reqs.item : null);
  },
  simulateItem: function (b) { openSimulator(b.dataset.id); },
  reset: function () {
    root = seedData();
    useRoot(root);
    save();
    ui.stacks = { owner: [{ s: 'types' }] };
    ui.app = null;
    closeSheet();
    render(true);
    toast('Demo data restored');
  },
  go: function (b) { goOwner(b.dataset.to, b); },
  chip: function (b) {
    const n = b.dataset.name;
    const v = b.dataset.val;
    if (n === 'simMode') { ui.sim.mode = v; refreshSimSheet(); return; }
    if (n === 'simSource') { ui.sim.source = v; return; }
    if (n === 'simTrip') { ui.sim.trip_type = v; refreshSimSheet(); return; }
    if (n === 'calItem') ui.cal.item = v;
    if (n === 'calTab') ui.cal.tab = v;
    if (n === 'reqItem') ui.reqs.item = v;
    if (n === 'reqStatus') ui.reqs.status = v;
    if (n === 'reqScope') ui.reqs.item = v === 'item' ? cur().item : 'all';
    if (n === 'fullDayHours') ui.wiz.d.full_day_hours = +v;
    if (n === 'rentalMode') {
      if (v === 'self_drive' && ui.wiz.d.rental_mode !== 'self_drive') ui.wiz.d.black_plate_confirmed = false;
      ui.wiz.d.rental_mode = v;
    }
    render();
  },

  addItem: function () {
    if (!canOpenWrite()) return;
    startWizard(null);
  },
  itemsPickCat: function (b) {
    if (!canOpenWrite()) return;
    startWizard(null);
    ui.wiz.catSlug = b.dataset.val;
    ui.wiz.d.category = b.dataset.val;
    ui.wiz.pickedTemplate = '';
    render(true);
  },
  itemsPickVehicleSub: function (b) {
    if (!canOpenWrite()) return;
    startWizard(null);
    ui.wiz.vehicleSubSlug = b.dataset.val;
    ui.wiz.d.vehicle_subcategory = b.dataset.val;
    ui.wiz.d.category = 'car_rentals';
    ui.wiz.pickedTemplate = '';
    render(true);
  },
  editItem: function (b) { if (canOpenWrite()) startWizard(findItem(b.dataset.id)); },
  wizPickCat: function (b) {
    ui.wiz.catSlug = b.dataset.val;
    ui.wiz.d.category = b.dataset.val;
    ui.wiz.pickedTemplate = '';
    render();
  },
  wizPickVehicleSub: function (b) {
    ui.wiz.vehicleSubSlug = b.dataset.val;
    ui.wiz.d.vehicle_subcategory = b.dataset.val;
    ui.wiz.d.category = 'car_rentals';
    ui.wiz.pickedTemplate = '';
    render();
  },
  wizClearCat: function () {
    if (!ui.wiz || ui.wiz.d.id) return;
    ui.wiz.catSlug = '';
    ui.wiz.pickedTemplate = '';
    render();
  },
  wizClearVehicleSub: function () {
    if (!ui.wiz || ui.wiz.d.id) return;
    ui.wiz.vehicleSubSlug = '';
    ui.wiz.d.vehicle_subcategory = '';
    ui.wiz.pickedTemplate = '';
    render();
  },
  wizTemplate: function (b) {
    const slug = wizCategorySlug();
    if (!slug) return toast('Choose a category first.', true);
    if (slug === 'car_rentals' && !wizVehicleSubSlug() && !ui.wiz.d.id) return toast('Choose a vehicle type first.', true);
    fillWizFromMaster(slug, b.dataset.val);
    render();
  },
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
    d.category = wizCategorySlug() || d.category;
    if (isVehicle(d) && !String(d.garage_hub || '').trim()) d.garage_hub = String(db.address || '').trim();
    const ok = ownerWrite(function () {
      if (d.id) {
        const idx = db.items.findIndex(function (i) { return i.id === d.id; });
        if (idx < 0) return 'This item no longer exists.';
        db.items[idx] = d;
      } else {
        d.id = 'item_' + Date.now().toString(36);
        d.status = 'inactive';
        db.items.unshift(d);
      }
    }, 'Item saved — turn on Active when ready');
    if (ok) { ui.stacks.owner.pop(); render(true); }
  },
  itemActiveToggle: function (t) {
    const on = t.checked;
    const id = t.dataset.id;
    if (!canOpenWrite()) { t.checked = !on; return; }
    const ok = ownerWrite(function () {
      const it = db.items.find(function (x) { return x.id === id; });
      if (!it) return 'This item no longer exists.';
      it.status = on ? 'available' : 'inactive';
    }, on ? 'Now active for customers' : 'Hidden from customers');
    if (!ok) t.checked = !on;
    else render();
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

  helpBuffer: function () {
    const item = ui.reqs.item !== 'all' ? findItem(ui.reqs.item) : (db.items[0] || null);
    let body = '<h2>Buffer minutes</h2>';
    if (item) body += bufferOwnerHelp(item);
    else {
      body += '<div class="note"><p class="mut" style="margin:0">Select an item chip above, or open <b>Calendar → Settings</b> per item. Buffer is the unpaid gap after rental end before the next customer can book.</p></div>';
    }
    openSheet(body + '<button type="button" class="btn ghost" data-act="close">Close</button>', true);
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
    const item = findItem(r.item_id);
    const veh = item && isVehicle(item);
    const free = getAvailableQty(r.item_id, r.start_at, r.end_at, r.id);
    openSheet('<h2>Accept ' + r.code + '</h2><p class="mut" style="margin-bottom:10px">' + esc(r.snapshot_terms.name) + ' × ' + r.qty + ' · <b>' + free + ' free</b> for this slot (includes ' + (item ? item.buffer_minutes : '—') + ' min buffer after each booking).</p>' +
      '<p class="mut" style="margin-bottom:10px">Rates and terms freeze at confirm — what the customer was quoted is what you dispatch against.</p>' +
      inp('Transport ₹ (optional)', 'aTrans', '', 'number', 'min="0"') + inp((veh ? 'Driver batta ₹ (optional)' : 'Operator ₹ (optional)'), 'aOper', '', 'number', 'min="0"') +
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
    const item = findItem(r.item_id);
    const veh = item && isVehicle(item);
    let body = '<h2>Dispatch ' + r.code + '</h2>';
    if (veh) {
      body += inp('Start odometer (km)', 'dOdo', '', 'number', 'min="0" step="1"') +
        '<label class="check"><input type="checkbox" id="dWalk"> 4-side walkaround done (scratch / fuel check)</label>';
    } else {
      body += inp('Start hour-meter reading (optional)', 'dMeter', '') + inp('Dispatch condition note (optional)', 'dNote', '');
    }
    openSheet(body + sheetBtns('Mark Dispatched', 'doDispatch', r.id));
  },
  doDispatch: function (b) {
    const r = findReq(b.dataset.id);
    const item = findItem(r.item_id);
    const veh = item && isVehicle(item);
    transition(b.dataset.id, ['confirmed'], function (req) {
      req.status = 'dispatched';
      if (veh) {
        req.start_meter = val('dOdo');
        req.walkaround_ok = !!$('dWalk') && $('dWalk').checked;
        if (!req.start_meter) return 'Enter the start odometer reading.';
        if (!req.walkaround_ok) return 'Confirm the 4-side walkaround check.';
        appendAudit(req, 'Dispatched · start odo ' + req.start_meter + ' km · walkaround OK');
      } else {
        req.start_meter = val('dMeter');
        req.condition_note = val('dNote');
        appendAudit(req, 'Dispatched' + (req.start_meter ? ' · start hour-meter ' + req.start_meter : '') + (req.condition_note ? ' · ' + req.condition_note : ''));
      }
    }, 'Marked dispatched');
  },
  ret: function (b) {
    if (!canOpenWrite()) return;
    const r = findReq(b.dataset.id);
    const item = findItem(r.item_id);
    const veh = item && isVehicle(item);
    let body = '<h2>Return ' + r.code + '</h2><p class="mut">Base estimate: ' + inr(r.base_inr) + ' + extras</p>';
    if (veh) {
      body += inp('End odometer (km)', 'rOdo', '', 'number', 'min="0"') +
        inp('Extra km (beyond package)', 'rXkm', '', 'number', 'min="0"') +
        inp('Extra hours (beyond package)', 'rXhr', '', 'number', 'min="0" step="0.5"') +
        '<p class="mut">Extra km @ ' + inr(r.snapshot_terms.extra_km_rate_inr) + ' · extra hr @ ' + inr(r.snapshot_terms.extra_hr_rate_inr) + '</p>';
    } else {
      body += inp('End hour-meter reading (optional)', 'rMeter', '') +
        inp('Overtime hours (optional)', 'rOver', '', 'number', 'min="0" step="0.5"') +
        '<p class="mut">Overtime @ ' + inr(r.snapshot_terms.overtime_rate) + '/hr</p>';
    }
    openSheet(body + sheetBtns('Mark Returned', 'doReturn', r.id));
  },
  doReturn: function (b) {
    transition(b.dataset.id, ['dispatched'], function (r) {
      const item = findItem(r.item_id);
      const veh = item && isVehicle(item);
      r.status = 'returned';
      if (veh) {
        r.end_meter = val('rOdo');
        r.extra_km = num(val('rXkm'));
        r.extra_hours = num(val('rXhr'));
        if (r.extra_km < 0 || r.extra_hours < 0) return 'Extra km / hours cannot be negative.';
        r.final_estimate_inr = finalEstimate(r);
        appendAudit(r, 'Returned · final ' + inr(r.final_estimate_inr) + (r.extra_km ? ' · +' + r.extra_km + ' km' : '') + (r.extra_hours ? ' · +' + r.extra_hours + ' hr' : ''));
      } else {
        const m = val('rMeter');
        let o = num(val('rOver'));
        const sm = num(r.start_meter);
        const em = num(m);
        if (!o && sm && em && em > sm) o = Math.max(0, Math.round((em - sm - num(r.requested_hours)) * 2) / 2);
        if (o < 0) return 'Overtime hours cannot be negative.';
        r.end_meter = m;
        r.overtime_hours = o;
        r.final_estimate_inr = finalEstimate(r);
        appendAudit(r, 'Returned' + (o ? ' · ' + o + ' hr overtime' : '') + ' · final ' + inr(r.final_estimate_inr));
      }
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
      Object.assign(db, { address: a, phone: p, hours: h });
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
    if (ownerWrite(function () { db.deleted_at = istIso(Date.now()); }, 'Business deleted')) { closeSheet(); render(); }
  },
  restoreBiz: function () {
    if (ownerWrite(function () {
      if (!restoreDaysLeft()) return 'The 30-day restore window has ended.';
      db.deleted_at = null;
    }, 'Business restored', { allowDeleted: true })) render();
  },
});

function onField(t) {
  const bind = t.dataset.bind;
  const key = t.dataset.key;
  if (bind === 'wiz') {
    if (key === 'catalogQ') {
      ui.wiz.catalogQ = t.value;
      render();
      return;
    }
    ui.wiz.d[key] = t.value;
    if (key === 'min_billing_mode') return render();
    if ($('testOut')) $('testOut').innerHTML = testBox();
  } else if (bind === 'test') {
    ui.wiz.test = t.value;
    $('testOut').innerHTML = testBox();
  } else if (bind === 'sim') {
    onSimField(t);
  } else if (bind === 'app') {
    ui.app[key] = t.value;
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
    if (b && !b.disabled && ACT[b.dataset.act]) return ACT[b.dataset.act](b);
  });
  document.addEventListener('input', function (e) {
    const t = e.target;
    if (t.dataset.bind && t.tagName !== 'SELECT') onField(t);
    if (t.dataset.simKey) onSimField(t);
    if (t.id === 'reqSearch') { ui.reqs.q = t.value; $('reqList').innerHTML = reqList(); }
  });
  document.addEventListener('change', function (e) {
    const t = e.target;
    if (t.dataset.bind && t.tagName === 'SELECT') onField(t);
    if (t.id === 'simItem') onSimField(t);
    else if (t.id === 'actorSel') { load(); db.active_actor_id = t.value; save(); render(); }
    else if (t.dataset.rate) { ui.wiz.on[t.dataset.rate] = t.checked; render(); }
    else if (t.id === 'blackPlate') ui.wiz.d.black_plate_confirmed = t.checked;
    else if (t.id === 'simNight') { if (ui.sim) { ui.sim.night_halt = t.checked; refreshSimSheet(); } }
    else if (t.dataset.itemToggle === 'active') ACT.itemActiveToggle(t);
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
    if (!validRoot(d)) return;
    useRoot(d);
    const s = cur().s;
    if (s === 'requests' && $('reqList')) $('reqList').innerHTML = reqList();
    else if (['wizard', 'areas', 'profile', 'apply'].indexOf(s) < 0 && !(s === 'calendar' && ui.cal.tab === 'settings')) render();
  });
  render(true);
}

bootRental();
