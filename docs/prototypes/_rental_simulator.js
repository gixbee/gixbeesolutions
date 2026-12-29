/** Simulated customer requests (owner preview). */

const KERALA_FIRST_NAMES = [
  'Anjali', 'Arun', 'Biju', 'Deepa', 'Faisal', 'Gireesh', 'Haritha', 'Joseph', 'Kavya', 'Lakshmi',
  'Meera', 'Naveen', 'Omana', 'Pradeep', 'Rahul', 'Sneha', 'Thomas', 'Vimal', 'Zubair', 'Asha',
];

function simVehOpts(s) {
  return { night_halt: !!s.night_halt, trip_type: s.trip_type || 'local' };
}

function simSheetHtml() {
  const s = ui.sim;
  if (!s) return '';
  const q = (s.catalog_q || '').trim();
  const items = db.items.filter(function (i) {
    return i.status === 'available' && itemMatchesCatalogSearch(i, q);
  });
  const item = findItem(s.item_id) && items.some(function (i) { return i.id === s.item_id; })
    ? findItem(s.item_id) : (items[0] || null);
  if (item && item.id !== s.item_id) s.item_id = item.id;
  const modes = item ? availableModes(item) : [];
  const veh = item && isVehicle(item);
  const landLabel = veh ? 'Pickup / site landmark *' : 'Site landmark *';
  let h = '<h2>Simulate request</h2><p class="mut" style="margin-bottom:10px">Rehearses the <b>Gixbee customer app</b>: same overlap rules, buffer, and minimum-hours callout your owner queue receives.</p>';
  h += '<input class="in" type="search" id="simCatalogQ" placeholder="Search active catalogue (cooler, AC, pump, drill…)" value="' + esc(s.catalog_q || '') + '" data-sim-key="catalog_q" style="margin-bottom:8px">';
  h += '<div class="fld"><label for="simItem">' + (businessTrack(db) === TRACK_VEHICLE ? 'Vehicle' : 'Item') + '</label><select class="in" id="simItem" data-sim-key="item_id">' +
    items.map(function (i) { return '<option value="' + esc(i.id) + '"' + (i.id === s.item_id ? ' selected' : '') + '>' + esc(i.name) + '</option>'; }).join('') +
    '</select></div>';
  if (!item) return h + '<p class="mut">No available items.</p>';
  h += '<span class="fl">' + (veh ? 'Package slab' : 'Pricing mode') + '</span>' + chips('simMode', modes.map(function (m) { return [m.id, m.label]; }), s.mode, true);
  if (veh) {
    h += '<span class="fl">Trip type</span>' + chips('simTrip', [['local', 'Local'], ['outstation', 'Outstation']], s.trip_type || 'local', true);
    h += '<label class="check" style="margin:8px 0 12px"><input type="checkbox" id="simNight"' + (s.night_halt ? ' checked' : '') + ' data-act="simNightToggle"> Night halt (+' + inr(item.night_halt_inr) + ')</label>';
  }
  h += field('Start (IST) *', 'start', s.start, { type: 'datetime-local', bind: 'sim' });
  if (!veh) h += field('Requested hours *', 'hours', s.hours, { type: 'number', min: 1, step: 0.5, bind: 'sim' });
  h += field('Quantity *', 'qty', s.qty, { type: 'number', min: 1, step: 1, bind: 'sim' });
  h += '<div id="simOut">' + simOut() + '</div>';
  h += '<span class="fl">Source</span>' + chips('simSource', [['gixbee', 'Gixbee app request'], ['offline', 'Offline phone / walk-in']], s.source || 'gixbee', true);
  h += '<div class="card">' + field('First name *', 'first_name', s.first_name, { bind: 'sim' }) +
    field('Phone *', 'phone', s.phone, { type: 'tel', bind: 'sim', ph: '10-digit mobile' }) +
    field(landLabel, 'landmark', s.landmark, { bind: 'sim', ph: 'e.g. Kuttapuzha Junction, Thiruvalla' }) +
    '<button type="button" class="btn ghost" data-act="simRandomName">Random Kerala name</button></div>';
  h += sheetBtns('Submit simulated request', 'submitSim');
  return h;
}

function simState() {
  const s = ui.sim;
  const item = findItem(s.item_id);
  if (!item) return { item: null, err: 'Choose an item.', est: { base: 0, billableLabel: '' } };
  const veh = isVehicle(item);
  const start = fromLocalInput(s.start);
  const qty = num(s.qty);
  const slab = veh ? VEHICLE_SLABS.find(function (x) { return x.id === s.mode; }) : null;
  const hours = veh ? (slab ? slab.hours : 4) : num(s.hours);
  const end = start + hours * HOUR;
  let err = '';
  if (!Number.isFinite(start)) err = 'Choose a start date and time.';
  else if (start <= Date.now()) err = 'Choose a start time in the future.';
  else if (!(hours > 0)) err = 'Enter the number of hours.';
  else if (!Number.isInteger(qty) || qty < 1) err = 'Enter a whole quantity of 1 or more.';
  const valid = Number.isFinite(start) && hours > 0;
  const free = valid ? getAvailableQty(item.id, istIso(start), istIso(end)) : 0;
  if (!err) err = slotBlock(item.id, istIso(start), istIso(end), qty);
  const est = estimateFor(item, s.mode, hours, qty, veh ? simVehOpts(s) : {});
  return { item: item, start: start, end: end, hours: hours, qty: qty, free: free, err: err, est: est };
}

function simOut() {
  const st = simState();
  const i = st.item;
  if (!i) return '<p class="mut">Select an item.</p>';
  let h = '<p class="mut">Customer availability: <b>' + st.free + ' of ' + i.total_qty + '</b> unit(s) for this slot.</p>';
  if (Number.isFinite(st.end)) h += '<p class="mut">🔒 ' + esc(bufferTurnaroundLabel(i, istIso(st.end))) + '</p>';
  else h += '<p class="mut">🔒 Turnaround buffer: <b>' + i.buffer_minutes + ' min</b> after rental end (not billed).</p>';
  if (Number.isFinite(st.start) && st.hours > 0) h += '<p class="mut">' + fmtSlot(istIso(st.start), istIso(st.end)) + '</p>';
  if (st.err && st.err.indexOf('buffer') >= 0) h += '<div class="note bad">Customer app would show: not available — ' + esc(st.err) + '</div>';
  else if (st.free === 0 && !st.err) h += '<div class="note bad">Customer app would show: fully booked for this time.</div>';
  h += '<p class="rate" style="font-size:18px">Estimate: ' + inr(st.est.base) + '</p><p class="mut">' + esc(st.est.billableLabel) + '</p>';
  if (st.est.ruleApplied) h += '<div class="note warn">' + esc(st.est.ruleApplied) + '</div>';
  if (st.err) h += '<div class="note bad">' + esc(st.err) + '</div>';
  return h;
}

function openSimulator(prefItemId) {
  load();
  if (!db || db.deleted_at) return toast('Open an active business first.', true);
  const items = db.items.filter(function (i) { return i.status === 'available'; });
  if (!items.length) return toast('No active items in catalogue. Turn on Active on an item first.', true);
  const pick = prefItemId && items.some(function (i) { return i.id === prefItemId; }) ? prefItemId : items[0].id;
  const item = findItem(pick);
  const modes = availableModes(item);
  ui.sim = {
    catalog_q: '',
    item_id: pick,
    mode: modes[0] ? modes[0].id : 'hourly',
    start: addDays(todayIst(), 1) + 'T10:00',
    hours: 3,
    qty: 1,
    source: 'gixbee',
    trip_type: 'local',
    night_halt: false,
    first_name: '',
    phone: '',
    landmark: '',
  };
  openSheet(simSheetHtml(), true);
}

function refreshSimSheet() {
  if (!$('simOut')) return;
  $('simOut').innerHTML = simOut();
}

function onSimField(t) {
  const key = t.dataset.simKey || t.dataset.key;
  if (!ui.sim || !key) return;
  if (key === 'item_id') {
    ui.sim.item_id = t.value;
    const item = findItem(t.value);
    const modes = item ? availableModes(item) : [];
    if (modes.length && modes.every(function (m) { return m.id !== ui.sim.mode; })) ui.sim.mode = modes[0].id;
    $('sheet').innerHTML = simSheetHtml();
    return;
  }
  if (key === 'catalog_q') {
    ui.sim.catalog_q = t.value;
    $('sheet').innerHTML = simSheetHtml();
    return;
  }
  ui.sim[key] = t.value;
  refreshSimSheet();
}

const SIM_ACT = {
  simRandomName: function () {
    ui.sim.first_name = KERALA_FIRST_NAMES[Math.floor(Math.random() * KERALA_FIRST_NAMES.length)];
    $('sheet').innerHTML = simSheetHtml();
  },
  simNightToggle: function (b) {
    if (!ui.sim) return;
    ui.sim.night_halt = b.checked;
    refreshSimSheet();
  },
  submitSim: function () {
    if (!ui.sim) return;
    const s = ui.sim;
    const st = simState();
    if (st.err) return toast(st.err, true);
    const name = String(s.first_name).trim();
    const phone = String(s.phone).replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '');
    const landmark = String(s.landmark).trim();
    if (!name) return toast('Enter a first name.', true);
    if (!/^[6-9]\d{9}$/.test(phone)) return toast('Enter a valid 10-digit mobile number.', true);
    if (!landmark) return toast('Enter the pickup / site landmark.', true);
    const veh = isVehicle(st.item);
    const ok = ownerWrite(function () {
      const r = buildRequest(st.item, {
        first_name: name, phone: phone, landmark: landmark, qty: st.qty,
        start: st.start, end: st.end, hours: st.hours, mode: s.mode, source: s.source || 'gixbee', status: 'pending',
        night_halt: veh && s.night_halt, trip_type: veh ? (s.trip_type || 'local') : 'local',
      });
      appendAudit(r, 'Simulated request created');
      db.requests.push(r);
      ui.sim._lastReq = r.id;
    }, 'Simulated request created');
    if (!ok) return;
    closeSheet();
    ui.reqs = { item: st.item.id, status: 'pending', q: '' };
    ui.stacks.owner = [{ s: 'types' }, { s: 'businesses' }, { s: 'dash' }, { s: 'requests', item: st.item.id }];
    render(true);
  },
};