/** Gixbee rental customer flow — search, shop, item, book, my requests (v6 rules). */

const RC_BUILD = 'rental-customer-4';

const state = {
  track: TRACK_EQUIPMENT,
  district: 'Pathanamthitta',
  q: '',
  catFilter: 'all',
  bizId: '',
  itemId: '',
  book: null,
  lastReq: null,
  itemBack: 'rcBrowse',
};

function rcReadDistrict() {
  const dist = rcEl('rcDistrict');
  if (dist) state.district = dist.value;
}

function rcRenderSearch() {
  const sess = rcSession();
  const distSel = rcEl('rcDistrict');
  if (distSel && !distSel.options.length) {
    rcKeralaDistricts().forEach(function (d) {
      const o = document.createElement('option');
      o.value = d;
      o.textContent = d;
      if (d === state.district) o.selected = true;
      distSel.appendChild(o);
    });
    distSel.onchange = function () {
      rcReadDistrict();
      rcRenderTrackChoices();
    };
  }
  const fn = rcEl('rcFirstName');
  const ph = rcEl('rcPhone');
  if (fn && sess.first_name) fn.value = sess.first_name;
  if (ph && sess.phone) ph.value = sess.phone;
  rcEnsureCustomerCatalog();
  rcRenderTrackChoices();
}

function rcRenderTrackChoices() {
  rcReadDistrict();
  const equipN = rcTrackListingCount(TRACK_EQUIPMENT, state.district);
  const vehN = rcTrackListingCount(TRACK_VEHICLE, state.district);
  const hint = rcEl('rcDistrictHint');
  if (hint) {
    const served = ['Pathanamthitta', 'Alappuzha', 'Kottayam'];
    if (served.indexOf(state.district) >= 0) {
      hint.innerHTML = 'Listings in <b>' + rcEsc(state.district) + '</b> update as you change district.';
    } else {
      hint.innerHTML =
        'No demo shops in <b>' +
        rcEsc(state.district) +
        '</b> yet — try <b>Pathanamthitta</b> for sample generators, sound & cars.';
    }
  }
  const box = rcEl('rcTrackPick');
  if (!box) return;
  const row = function (track, icon, title, sub, count) {
    const disabled = count ? '' : ' style="opacity:.55"';
    return (
      '<button type="button" class="track-opt"' +
      disabled +
      ' data-rc-pick-track="' +
      track +
      '"><span class="track-ico">' +
      icon +
      '</span><span class="grow"><b>' +
      rcEsc(title) +
      '</b><small>' +
      rcEsc(sub) +
      '</small><p class="track-count">' +
      (count ? count + ' to browse in ' + rcEsc(state.district) : 'Try Pathanamthitta, Alappuzha or Kottayam') +
      '</p></span></button>'
    );
  };
  box.innerHTML =
    row(
      TRACK_EQUIPMENT,
      '🏗️',
      'Equipment & Event',
      'Generators, pumps, sound & lighting, furniture, tools, coolers & AC',
      equipN,
    ) +
    row(
      TRACK_VEHICLE,
      '🚗',
      'Car & Traveller',
      'Hatchback to bus — Innova, Tempo Traveller, Urbania & coaches with driver packages',
      vehN,
    );
}

function rcListingCardHtml(entry) {
  const i = entry.item;
  const b = entry.biz;
  const ic = category(i.category);
  const vsub = isVehicle(i) ? vehicleSubcategory(i.vehicle_subcategory) : null;
  const seatLine = num(i.passenger_seats) ? vehicleSeatLabel(i.passenger_seats) + ' · ' : '';
  const tag = vsub ? vsub.icon + ' ' + vsub.label : ic ? ic.icon + ' ' + ic.display_label : '';
  return (
    '<button type="button" class="listing" data-rc-item="' +
    rcEsc(i.id) +
    '"><span class="accent-bar" style="background:' +
    rcEsc(i.accent_color) +
    '"></span><span class="grow"><span class="tag">' +
    rcEsc(tag) +
    '</span><b style="display:block;margin-top:4px;font-size:15px">' +
    rcEsc(i.name) +
    '</b><p class="mut">' +
    rcEsc(seatLine + i.variant_spec) +
    '</p><p class="rate">' +
    rcEsc(rateSummary(i)) +
    '</p><p class="prov">' +
    rcEsc(b.name) +
    ' · ' +
    rcEsc(rcShortPlace(b.address)) +
    '</p></span></button>'
  );
}

function rcRenderBrowse() {
  rcLoadMarket();
  const title = rcEl('rcBrowseTitle');
  const distLbl = rcEl('rcBrowseDistrict');
  const qIn = rcEl('rcBrowseQuery');
  if (qIn && document.activeElement !== qIn) qIn.value = state.q;
  if (title) {
    title.textContent = state.track === TRACK_VEHICLE ? 'Cars & Traveller' : 'Equipment & Event';
  }
  if (distLbl) distLbl.textContent = '📍 ' + state.district;
  const chips = rcEl('rcCatChips');
  if (chips) {
    let chipHtml = '<button type="button" class="cat-pill' + (state.catFilter === 'all' ? ' on' : '') + '" data-rc-cat="all"><b>All</b><small>Full list</small></button>';
    if (state.track === TRACK_EQUIPMENT) {
      equipmentCategories().forEach(function (cat) {
        const n = rcCatalogEntries(state.track, state.district, '', cat.slug).length;
        if (!n) return;
        chipHtml +=
          '<button type="button" class="cat-pill' +
          (state.catFilter === cat.slug ? ' on' : '') +
          '" data-rc-cat="' +
          rcEsc(cat.slug) +
          '"><b>' +
          cat.icon +
          ' ' +
          rcEsc(cat.display_label.split(' ')[0]) +
          '</b><small>' +
          n +
          ' item' +
          (n === 1 ? '' : 's') +
          '</small></button>';
      });
    } else {
      VEHICLE_SUBCATEGORIES.forEach(function (sub) {
        const n = rcCatalogEntries(state.track, state.district, '', sub.slug).length;
        if (!n) return;
        chipHtml +=
          '<button type="button" class="cat-pill' +
          (state.catFilter === sub.slug ? ' on' : '') +
          '" data-rc-cat="' +
          rcEsc(sub.slug) +
          '"><b>' +
          sub.icon +
          ' ' +
          rcEsc(sub.label.split(' ')[0]) +
          '</b><small>' +
          rcEsc(sub.seatRange) +
          '</small></button>';
      });
    }
    chips.innerHTML = chipHtml;
  }
  const list = rcEl('rcBrowseList');
  if (!list) return;
  const entries = rcCatalogEntries(state.track, state.district, state.q, state.catFilter);
  if (!entries.length) {
    list.innerHTML =
      '<div class="empty">Nothing active in ' +
      rcEsc(state.district) +
      ' for this category. Try <b>All</b>, another filter, or go back and change district.</div>';
    return;
  }
  if (state.catFilter !== 'all') {
    list.innerHTML = entries.map(rcListingCardHtml).join('');
    return;
  }
  const groups = [];
  if (state.track === TRACK_EQUIPMENT) {
    equipmentCategories().forEach(function (cat) {
      const rows = entries.filter(function (e) {
        return e.item.category === cat.slug;
      });
      if (rows.length) groups.push({ icon: cat.icon, label: cat.display_label, rows: rows });
    });
  } else {
    VEHICLE_SUBCATEGORIES.forEach(function (sub) {
      const rows = entries.filter(function (e) {
        return e.item.vehicle_subcategory === sub.slug;
      });
      if (rows.length) groups.push({ icon: sub.icon, label: sub.label, rows: rows });
    });
  }
  list.innerHTML = groups
    .map(function (g) {
      return (
        '<div class="browse-group"><div class="browse-group-h"><span>' +
        g.icon +
        '</span><b>' +
        rcEsc(g.label) +
        '</b></div>' +
        g.rows.map(rcListingCardHtml).join('') +
        '</div>'
      );
    })
    .join('');
}

function rcRenderShop() {
  const b = findBiz(state.bizId);
  const body = rcEl('rcShopBody');
  const title = rcEl('rcShopTitle');
  if (!b || !body) return;
  if (title) title.textContent = b.name;
  const items = rcActiveItems(b).filter(function (i) {
    return rcItemMatchesSearch(i, state.q);
  });
  const track = businessTrack(b);
  body.innerHTML =
    '<div class="hero-card"><span class="tag">' +
    rcEsc(trackLabel(track)) +
    '</span><p class="mut">' +
    rcEsc(b.brief_description || '') +
    '</p><p class="mut">📍 ' +
    rcEsc(b.address) +
    '</p><p class="mut">Service areas: ' +
    rcEsc((b.service_areas.districts || []).join(', ')) +
    '</p></div>' +
    (b.gallery && b.gallery.length
      ? '<div class="gallery">' +
        b.gallery
          .map(function (g) {
            return '<div class="gph" style="background:' + rcEsc(g.accent_color) + '"><span>' + rcEsc(g.label) + '</span></div>';
          })
          .join('') +
        '</div>'
      : '') +
    '<p class="section-label">Available to rent</p>' +
    items
      .map(function (i) {
        return rcItemRowHtml(i, true);
      })
      .join('');
}

function rcItemRowHtml(i, withBtn) {
  const ic = category(i.category);
  const vsub = isVehicle(i) ? vehicleSubcategory(i.vehicle_subcategory) : null;
  const seatLine = num(i.passenger_seats) ? vehicleSeatLabel(i.passenger_seats) + ' · ' : '';
  return (
    '<article class="item-card" data-rc-item="' +
    rcEsc(i.id) +
    '"><div class="swatch" style="background:' +
    rcEsc(i.accent_color) +
    '"></div><span class="tag">' +
    (vsub ? vsub.icon + ' ' + rcEsc(vsub.label) : ic ? ic.icon + ' ' + rcEsc(ic.display_label) : '') +
    '</span><h3>' +
    rcEsc(i.name) +
    '</h3><p class="mut">' +
    rcEsc(seatLine + i.variant_spec) +
    ' · Qty ' +
    i.total_qty +
    '</p><p class="rate">' +
    rcEsc(rateSummary(i)) +
    '</p>' +
    (withBtn
      ? '<button type="button" class="btn sm" data-rc-open-item="' +
        rcEsc(i.id) +
        '">View & book</button>'
      : '')
  );
}

function rcRenderItem() {
  const i = findItem(state.itemId);
  const b = bizOfItem(state.itemId);
  const body = rcEl('rcItemBody');
  const title = rcEl('rcItemTitle');
  if (!i || !body) return;
  if (title) title.textContent = i.name;
  const policies =
    [i.fuel_policy, i.operator_policy, i.delivery_policy].filter(Boolean).join(' · ') || '—';
  body.innerHTML =
    rcItemRowHtml(i, false) +
    '<div class="card"><p class="fl">Terms on Gixbee</p><p class="mut">' +
    rcEsc(policies) +
    '</p>' +
    (i.tolls_note && isVehicle(i) ? '<p class="mut">' + rcEsc(i.tolls_note) + '</p>' : '') +
    (num(i.deposit_inr) ? '<p class="mut">Refundable deposit estimate: ' + inr(i.deposit_inr) + ' per unit (collected per owner policy).</p>' : '') +
    '<p class="mut">Turnaround buffer: <b>' +
    i.buffer_minutes +
    ' min</b> after rental end before the next booking (not billed).</p></div>' +
    (b
      ? '<button type="button" class="link-prov" data-rc-biz="' +
        rcEsc(b.id) +
        '">View all from ' +
        rcEsc(b.name) +
        ' →</button>'
      : '');
}

function rcDefaultBook(item) {
  const modes = availableModes(item);
  const veh = isVehicle(item);
  const sess = rcSession();
  return {
    mode: modes[0] ? modes[0].id : 'hourly',
    start: addDays(todayIst(), 1) + 'T10:00',
    hours: veh ? 4 : 3,
    qty: 1,
    trip_type: 'local',
    night_halt: false,
    first_name: sess.first_name || '',
    phone: sess.phone || '',
    landmark: '',
  };
}

function rcBookState() {
  const item = findItem(state.itemId);
  const form = state.book || {};
  if (!item) return { item: null, err: 'Item not found.', est: { base: 0, billableLabel: '' } };
  const veh = isVehicle(item);
  const start = fromLocalInput(form.start);
  const qty = num(form.qty);
  const slab = veh ? VEHICLE_SLABS.find(function (x) { return x.id === form.mode; }) : null;
  const hours = veh ? (slab ? slab.hours : 4) : num(form.hours);
  const end = start + hours * HOUR;
  let err = '';
  if (!Number.isFinite(start)) err = 'Choose a start date and time.';
  else if (start <= Date.now()) err = 'Start time must be in the future.';
  else if (!(hours > 0)) err = 'Enter rental hours.';
  else if (!Number.isInteger(qty) || qty < 1) err = 'Enter quantity (whole number).';
  const valid = Number.isFinite(start) && hours > 0;
  const startIso = valid ? istIso(start) : '';
  const endIso = valid ? istIso(end) : '';
  const free = valid ? getAvailableQty(item.id, startIso, endIso) : 0;
  if (!err && valid) err = slotBlock(item.id, startIso, endIso, qty);
  const est = estimateFor(item, form.mode, hours, qty, veh ? { night_halt: form.night_halt, trip_type: form.trip_type } : {});
  return { item: item, start: start, end: end, hours: hours, qty: qty, free: free, err: err, est: est, endIso: endIso, startIso: startIso };
}

function rcRenderBook() {
  const item = findItem(state.itemId);
  const body = rcEl('rcBookBody');
  const title = rcEl('rcBookTitle');
  if (!item || !body) return;
  if (title) title.textContent = 'Request · ' + item.name;
  if (!state.book) state.book = rcDefaultBook(item);
  const form = state.book;
  const st = rcBookState();
  const veh = isVehicle(item);
  const modes = availableModes(item);
  const landLabel = veh ? 'Pickup / site landmark *' : 'Site landmark *';
  let h = '<p class="mut">Owner confirms before dispatch. You are not charged until they accept.</p>';
  h += '<span class="fl">' + (veh ? 'Package' : 'Pricing mode') + '</span><div class="chips" id="rcModeChips">';
  modes.forEach(function (m) {
    h +=
      '<button type="button" class="chip' +
      (form.mode === m.id ? ' on' : '') +
      '" data-rc-mode="' +
      rcEsc(m.id) +
      '">' +
      rcEsc(m.label) +
      '</button>';
  });
  h += '</div>';
  if (veh) {
    h += '<span class="fl">Trip type</span><div class="chips">';
    [['local', 'Local'], ['outstation', 'Outstation']].forEach(function (pair) {
      h +=
        '<button type="button" class="chip' +
        (form.trip_type === pair[0] ? ' on' : '') +
        '" data-rc-trip="' +
        pair[0] +
        '">' +
        pair[1] +
        '</button>';
    });
    h += '</div>';
    h +=
      '<label class="check"><input type="checkbox" id="rcNight"' +
      (form.night_halt ? ' checked' : '') +
      '> Night halt (+' +
      inr(item.night_halt_inr) +
      ')</label>';
  }
  h +=
    '<div class="fld"><label>Start (IST) *</label><input class="in" type="datetime-local" id="rcStart" value="' +
    rcEsc(form.start) +
    '"></div>';
  if (!veh) {
    h +=
      '<div class="fld"><label>Requested hours *</label><input class="in" type="number" min="0.5" step="0.5" id="rcHours" value="' +
      rcEsc(form.hours) +
      '"></div>';
  }
  h +=
    '<div class="fld"><label>Quantity *</label><input class="in" type="number" min="1" step="1" id="rcQty" value="' +
    rcEsc(form.qty) +
    '"></div>';
  h += '<div class="estimate" id="rcEstimate">' + rcEstimateHtml(st) + '</div>';
  h +=
    '<div class="card"><div class="fld"><label>First name *</label><input class="in" id="rcBfName" value="' +
    rcEsc(form.first_name) +
    '"></div>' +
    '<div class="fld"><label>Mobile *</label><input class="in" type="tel" id="rcBPhone" placeholder="10-digit" value="' +
    rcEsc(form.phone) +
    '"></div>' +
    '<div class="fld"><label>' +
    landLabel +
    '</label><input class="in" id="rcLandmark" placeholder="e.g. Kuttapuzha Junction" value="' +
    rcEsc(form.landmark) +
    '"></div></div>';
  body.innerHTML = h;
  rcWireBookFields();
}

function rcEstimateHtml(st) {
  const i = st.item;
  if (!i) return '';
  let h = '<p class="mut">Available now: <b>' + st.free + ' of ' + i.total_qty + '</b> for this slot.</p>';
  if (st.startIso && st.endIso) {
    h += '<p class="mut">🔒 ' + rcEsc(bufferTurnaroundLabel(i, st.endIso)) + '</p>';
    h += '<p class="mut">' + rcEsc(fmtSlot(st.startIso, st.endIso)) + '</p>';
  }
  h += '<p class="price-lg">' + inr(st.est.base) + '</p><p class="mut">' + rcEsc(st.est.billableLabel) + '</p>';
  if (st.est.ruleApplied) h += '<div class="note warn">' + rcEsc(st.est.ruleApplied) + '</div>';
  if (st.err) h += '<div class="note bad">' + rcEsc(st.err) + '</div>';
  return h;
}

function rcRefreshEstimate() {
  const box = rcEl('rcEstimate');
  if (box) box.innerHTML = rcEstimateHtml(rcBookState());
}

function rcWireBookFields() {
  const bind = function (id, key, parse) {
    const el = rcEl(id);
    if (!el) return;
    el.oninput = function () {
      state.book[key] = parse ? parse(el.value) : el.value;
      rcRefreshEstimate();
    };
  };
  bind('rcStart', 'start');
  bind('rcHours', 'hours', num);
  bind('rcQty', 'qty', num);
  bind('rcBfName', 'first_name');
  bind('rcBPhone', 'phone');
  bind('rcLandmark', 'landmark');
  const night = rcEl('rcNight');
  if (night) {
    night.onchange = function () {
      state.book.night_halt = night.checked;
      rcRefreshEstimate();
    };
  }
  document.querySelectorAll('[data-rc-mode]').forEach(function (btn) {
    btn.onclick = function () {
      state.book.mode = btn.dataset.rcMode;
      rcRenderBook();
    };
  });
  document.querySelectorAll('[data-rc-trip]').forEach(function (btn) {
    btn.onclick = function () {
      state.book.trip_type = btn.dataset.rcTrip;
      rcRenderBook();
    };
  });
}

function rcRenderSuccess() {
  const r = state.lastReq && state.lastReq.req;
  const b = state.lastReq && state.lastReq.biz;
  const body = rcEl('rcSuccessBody');
  if (!body || !r) return;
  const item = findItem(r.item_id);
  body.innerHTML =
    '<div class="sent"><b>Request sent</b><p>Code <span class="code">' +
    rcEsc(r.code) +
    '</span> — ' +
    rcEsc(b ? b.name : 'Owner') +
    ' will confirm before dispatch.</p></div>' +
    '<div class="card">' +
    kvRow('Item', item ? item.name : '—') +
    kvRow('When', fmtSlot(r.start_at, r.end_at)) +
    kvRow('Estimate', inr(r.base_inr)) +
    kvRow('Status', 'Pending owner confirmation') +
    '</div><p class="mut">Track this under <b>My requests</b>. Same data appears in the owner’s Item Requests queue.</p>';
}

function kvRow(k, v) {
  return '<div class="kv"><span>' + rcEsc(k) + '</span><b>' + rcEsc(v) + '</b></div>';
}

function rcStatusLabel(s) {
  const map = {
    pending: 'Pending',
    confirmed: 'Confirmed',
    dispatched: 'Out with you',
    returned: 'Returned',
    cancelled: 'Cancelled',
    expired: 'Expired',
  };
  return map[s] || s;
}

function rcRenderMy() {
  const sess = rcSession();
  const body = rcEl('rcMyBody');
  if (!body) return;
  const fn = rcEl('rcMyPhone');
  if (fn && sess.phone && !fn.value) fn.value = sess.phone;
  const phone = (rcEl('rcMyPhone') && rcEl('rcMyPhone').value) || sess.phone;
  const rows = rcMyRequests(phone);
  if (!phone || String(phone).replace(/\D/g, '').length < 10) {
    body.innerHTML = '<p class="mut">Enter the mobile number you used when booking to see requests.</p>';
    return;
  }
  if (!rows.length) {
    body.innerHTML = '<div class="empty">No Gixbee requests found for this number.</div>';
    return;
  }
  body.innerHTML = rows
    .map(function (row) {
      const r = row.req;
      const item = findItem(r.item_id);
      return (
        '<article class="card"><div class="between"><span class="code">' +
        rcEsc(r.code) +
        '</span><span class="st ' +
        rcEsc(r.status) +
        '">' +
        rcEsc(rcStatusLabel(r.status)) +
        '</span></div><b>' +
        rcEsc(item ? item.name : 'Item') +
        '</b><p class="mut">' +
        rcEsc(row.biz.name) +
        '</p><p class="mut">' +
        rcEsc(fmtSlot(r.start_at, r.end_at)) +
        '</p><p class="rate">' +
        inr(r.base_inr) +
        ' · ' +
        rcEsc(r.billable_label) +
        '</p></article>'
      );
    })
    .join('');
}

function rcOpenBook() {
  const item = findItem(state.itemId);
  if (!item) return rcToast('Item not found', true);
  state.book = rcDefaultBook(item);
  rcRenderBook();
  rcShow('rcBook');
}

function rcSubmitBook() {
  const item = findItem(state.itemId);
  if (!item || !state.book) return;
  const st = rcBookState();
  if (st.err) return rcToast(st.err, true);
  const result = rcSubmitBooking(item, state.book);
  if (result.err) return rcToast(result.err, true);
  state.lastReq = result;
  rcRenderSuccess();
  rcShow('rcSuccess');
}

function rcOpenBrowse(track) {
  state.track = track;
  state.catFilter = 'all';
  state.q = '';
  rcRenderBrowse();
  rcShow('rcBrowse');
}

function rcBind(id, evt, fn) {
  const el = rcEl(id);
  if (el) el[evt] = fn;
}

function bootRentalCustomer() {
  rcLoadMarket();
  rcRenderSearch();

  rcBind('rcBrowseBack', 'onclick', function () {
    rcRenderTrackChoices();
    rcShow('rcSearch');
  });
  rcBind('rcShopBack', 'onclick', function () {
    rcRenderBrowse();
    rcShow('rcBrowse');
  });
  rcBind('rcItemBack', 'onclick', function () {
    if (state.itemBack === 'rcShop') {
      rcRenderShop();
      rcShow('rcShop');
    } else {
      rcRenderBrowse();
      rcShow('rcBrowse');
    }
  });
  rcBind('rcBookBack', 'onclick', function () {
    rcRenderItem();
    rcShow('rcItem');
  });
  rcBind('rcSuccessHome', 'onclick', function () {
    rcShow('rcSearch');
  });
  rcBind('rcMyBack', 'onclick', function () {
    rcShow('rcSearch');
  });

  function openMy() {
    rcRenderMy();
    rcShow('rcMy');
  }
  rcBind('rcMyBtn', 'onclick', openMy);
  rcBind('rcMyBtn2', 'onclick', openMy);
  rcBind('rcMyRefresh', 'onclick', function () {
    const p = rcEl('rcMyPhone');
    if (p) rcSaveSession({ phone: p.value.replace(/\D/g, ''), first_name: rcSession().first_name });
    rcRenderMy();
  });

  rcBind('rcBookBtn', 'onclick', rcOpenBook);
  rcBind('rcSubmitBook', 'onclick', rcSubmitBook);

  document.body.addEventListener('click', function (e) {
    const pickTrack = e.target.closest('[data-rc-pick-track]');
    if (pickTrack) {
      const track = pickTrack.dataset.rcPickTrack;
      rcReadDistrict();
      const n = rcTrackListingCount(track, state.district);
      if (!n) {
        rcToast('No listings here — choose Pathanamthitta, Alappuzha or Kottayam', true);
        return;
      }
      rcOpenBrowse(track);
      return;
    }
    const cat = e.target.closest('[data-rc-cat]');
    if (cat) {
      state.catFilter = cat.dataset.rcCat;
      rcRenderBrowse();
      return;
    }
    const biz = e.target.closest('[data-rc-biz]');
    if (biz) {
      state.bizId = biz.dataset.rcBiz;
      state.itemBack = 'rcShop';
      rcRenderShop();
      rcShow('rcShop');
      return;
    }
    const openItem = e.target.closest('[data-rc-open-item]');
    if (openItem) {
      state.itemId = openItem.dataset.rcOpenItem;
      state.itemBack = 'rcShop';
      rcRenderItem();
      rcShow('rcItem');
      return;
    }
    const card = e.target.closest('[data-rc-item]');
    if (card) {
      state.itemId = card.dataset.rcItem;
      state.itemBack = 'rcBrowse';
      rcRenderItem();
      rcShow('rcItem');
    }
  });

  const bq = rcEl('rcBrowseQuery');
  if (bq) {
    bq.oninput = function () {
      state.q = bq.value.trim();
      rcRenderBrowse();
    };
  }

  rcShow('rcSearch');
}

function startRentalCustomer() {
  if (startRentalCustomer.done || !rcEl('rcDistrict')) return;
  startRentalCustomer.done = true;
  bootRentalCustomer();
}

document.addEventListener('DOMContentLoaded', startRentalCustomer);
setTimeout(startRentalCustomer, 0);