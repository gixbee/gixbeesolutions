/** Gixbee rental customer flow — search, shop, item, book, my requests (v6 rules). */

const RC_BUILD = 'rental-customer-13';

const RC_FLOW = ['Locate', 'Category', 'Browse', 'Details', 'Book'];

function rcRenderFlowBar(elId, stepIndex) {
  const box = rcEl(elId);
  if (!box) return;
  box.innerHTML = RC_FLOW.map(function (label, i) {
    let cls = '';
    if (i < stepIndex) cls = 'done';
    else if (i === stepIndex) cls = 'on';
    return '<span class="step ' + cls + '"><i>' + (i + 1) + '</i>' + label + '</span>';
  }).join('');
}

function rcListingPrice(item) {
  const from = rcItemFromPriceInr(item);
  if (from == null) return { text: '—', sub: '' };
  return { text: inr(from), sub: 'From' };
}

const state = {
  track: TRACK_EQUIPMENT,
  district: 'Pathanamthitta',
  q: '',
  catFilter: 'all',
  rentalModeFilter: 'all',
  priceRange: 'all',
  priceMin: '',
  priceMax: '',
  bizId: '',
  itemId: '',
  book: null,
  lastReq: null,
  itemBack: 'rcBrowse',
};

function rcModeFilterArg() {
  return state.track === TRACK_VEHICLE ? state.rentalModeFilter : 'all';
}

function rcPriceFilterArg() {
  if (state.priceRange === 'custom') {
    const min = num(state.priceMin);
    const max = num(state.priceMax);
    if (min > 0 || max > 0) {
      return {
        id: 'custom',
        min: min > 0 ? min : 0,
        max: max > 0 ? max : Infinity,
        label: rcPriceFilterRangeText({ id: 'custom', min: min > 0 ? min : 0, max: max > 0 ? max : Infinity }),
      };
    }
  }
  return state.priceRange || 'all';
}

function rcCatalogRows(catFilter, q) {
  return rcCatalogEntries(
    state.track,
    state.district,
    q == null ? state.q : q,
    catFilter,
    rcModeFilterArg(),
    rcPriceFilterArg(),
  );
}

function rcPriceSliderBounds(extents) {
  if (!extents || extents.max <= 0) {
    return { floor: 0, ceil: 20000, step: 500 };
  }
  const span = extents.max - extents.min;
  let step = 500;
  if (span <= 3000) step = 100;
  else if (span <= 12000) step = 250;
  else if (span > 60000) step = 1000;
  let floor = Math.floor(extents.min / step) * step;
  let ceil = Math.ceil(extents.max / step) * step;
  if (ceil <= floor) ceil = floor + step;
  return { floor: Math.max(0, floor), ceil: ceil, step: step };
}

function rcPriceSliderValuesForState(bounds) {
  const filter = rcNormalizePriceFilter(rcPriceFilterArg());
  if (filter.id === 'all') {
    return { lo: bounds.floor, hi: bounds.ceil };
  }
  if (filter.id === 'custom') {
    let lo = num(state.priceMin);
    let hi = num(state.priceMax);
    if (lo <= 0) lo = bounds.floor;
    if (hi <= 0) hi = bounds.ceil;
    lo = Math.max(bounds.floor, Math.min(lo, bounds.ceil));
    hi = Math.max(bounds.floor, Math.min(hi, bounds.ceil));
    if (lo > hi) lo = bounds.floor;
    return { lo: lo, hi: hi };
  }
  const lo = filter.min != null ? filter.min : bounds.floor;
  const hi = filter.max != null && isFinite(filter.max) ? filter.max : bounds.ceil;
  return {
    lo: Math.max(bounds.floor, Math.min(lo, bounds.ceil)),
    hi: Math.max(bounds.floor, Math.min(hi, bounds.ceil)),
  };
}

function rcUpdatePriceSliderVisual(sid, bounds, loV, hiV) {
  const fill = rcEl('rcPriceFill' + sid);
  const lbl = rcEl('rcPriceSliderVal' + sid);
  const span = bounds.ceil - bounds.floor || 1;
  const left = ((loV - bounds.floor) / span) * 100;
  const right = ((bounds.ceil - hiV) / span) * 100;
  if (fill) {
    fill.style.left = left + '%';
    fill.style.right = right + '%';
  }
  if (lbl) lbl.textContent = inr(loV) + ' – ' + inr(hiV);
}

function rcPriceFilterMatchCount() {
  return rcCatalogEntries(
    state.track,
    state.district,
    state.q || '',
    state.catFilter,
    rcModeFilterArg(),
    rcPriceFilterArg(),
  ).length;
}

function rcUpdatePriceFilterSummary(sid) {
  const active = rcEl('rcPriceActive' + sid);
  const n = rcPriceFilterMatchCount();
  if (active) {
    active.innerHTML =
      '<span>Showing range</span> <b>' +
      rcEsc(rcPriceFilterRangeText(rcPriceFilterArg())) +
      '</b> · ' +
      n +
      ' listing' +
      (n === 1 ? '' : 's');
  }
  document.querySelectorAll('[data-rc-price-range]').forEach(function (btn) {
    btn.classList.toggle('on', state.priceRange === btn.dataset.rcPriceRange);
  });
}

function rcCommitPriceSlider(sid, bounds) {
  const lo = rcEl('rcPriceLo' + sid);
  const hi = rcEl('rcPriceHi' + sid);
  if (!lo || !hi) return;
  const loV = num(lo.value);
  const hiV = num(hi.value);
  if (loV <= bounds.floor && hiV >= bounds.ceil) {
    state.priceRange = 'all';
    state.priceMin = '';
    state.priceMax = '';
  } else {
    state.priceRange = 'custom';
    state.priceMin = String(loV);
    state.priceMax = String(hiV);
  }
  if (rcEl('rcBrowse') && rcEl('rcBrowse').classList.contains('on')) rcRenderBrowse(sid);
  else rcRenderCategories(sid);
}

function rcPriceRangePickerHtml(suffix) {
  const track = state.track;
  const dist = state.district;
  const cur = state.priceRange || 'all';
  const mode = rcModeFilterArg();
  const extents = rcCatalogPriceExtents(track, dist, mode);
  const bounds = rcPriceSliderBounds(extents);
  const vals = rcPriceSliderValuesForState(bounds);
  const marketSpan =
    extents.max > 0
      ? 'Market <b>' + inr(extents.min) + ' – ' + inr(extents.max) + '</b> · drag handles to filter'
      : 'No priced listings in this district yet';
  const active = rcPriceFilterRangeText(rcPriceFilterArg());
  const matchN = rcCatalogEntries(track, dist, '', 'all', mode, rcPriceFilterArg()).length;
  let chipHtml = '';
  RC_PRICE_BRACKETS.forEach(function (b) {
    const n = rcPriceBracketCount(track, dist, b.id, mode);
    const off = b.id !== 'all' && !n;
    const rangeSub = b.id === 'all' ? n + ' items' : rcPriceFilterRangeText(b.id);
    chipHtml +=
      '<button type="button" class="price-pill' +
      (cur === b.id && cur !== 'custom' ? ' on' : '') +
      (off ? ' off' : '') +
      '" data-rc-price-range="' +
      rcEsc(b.id) +
      '"><b>' +
      rcEsc(b.label) +
      '</b><small>' +
      rcEsc(rangeSub) +
      (b.id !== 'all' ? ' · ' + n + ' match' : '') +
      '</small></button>';
  });
  const sid = suffix || 'main';
  const sliderDisabled = extents.max <= 0;
  return (
    '<div class="price-range-panel">' +
    '<p class="section-head" style="padding:0;margin:0 0 6px">Budget range</p>' +
    '<p class="mut price-market" style="margin:0 0 10px;font-size:12px">' +
    marketSpan +
    '</p>' +
  (sliderDisabled
    ? ''
    : '<div class="range-slider"><p class="range-live" id="rcPriceSliderVal' +
      sid +
      '">' +
      inr(vals.lo) +
      ' – ' +
      inr(vals.hi) +
      '</p><div class="range-track"><div class="range-rail"></div><div class="range-fill" id="rcPriceFill' +
      sid +
      '"></div><input type="range" class="range-in lo" id="rcPriceLo' +
      sid +
      '" min="' +
      bounds.floor +
      '" max="' +
      bounds.ceil +
      '" step="' +
      bounds.step +
      '" value="' +
      vals.lo +
      '" aria-label="Minimum budget"><input type="range" class="range-in hi" id="rcPriceHi' +
      sid +
      '" min="' +
      bounds.floor +
      '" max="' +
      bounds.ceil +
      '" step="' +
      bounds.step +
      '" value="' +
      vals.hi +
      '" aria-label="Maximum budget"></div></div>') +
    '<p class="price-active" id="rcPriceActive' +
    sid +
    '"><span>Showing range</span> <b>' +
    rcEsc(active) +
    '</b> · ' +
    matchN +
    ' listing' +
    (matchN === 1 ? '' : 's') +
    '</p>' +
    '<p class="section-head" style="padding:8px 0 6px;margin:0;font-size:10px">Quick presets</p>' +
    '<div class="cat-scroll price-scroll">' +
    chipHtml +
    '</div></div>'
  );
}

function rcWirePriceFilterBar(suffix) {
  const sid = suffix || 'main';
  const lo = rcEl('rcPriceLo' + sid);
  const hi = rcEl('rcPriceHi' + sid);
  if (!lo || !hi) return;
  const track = state.track;
  const dist = state.district;
  const bounds = rcPriceSliderBounds(rcCatalogPriceExtents(track, dist, rcModeFilterArg()));
  rcUpdatePriceSliderVisual(sid, bounds, num(lo.value), num(hi.value));
  function onSlide() {
    let loV = num(lo.value);
    let hiV = num(hi.value);
    if (document.activeElement === lo && loV > hiV) {
      loV = hiV;
      lo.value = String(hiV);
    }
    if (document.activeElement === hi && hiV < loV) {
      hiV = loV;
      hi.value = String(loV);
    }
    rcUpdatePriceSliderVisual(sid, bounds, loV, hiV);
  }
  function onCommit() {
    rcCommitPriceSlider(sid, bounds);
  }
  lo.oninput = onSlide;
  hi.oninput = onSlide;
  lo.onchange = onCommit;
  hi.onchange = onCommit;
}

function rcRenderPriceFilterBar(elId) {
  const box = rcEl(elId);
  if (!box) return;
  const suffix = elId === 'rcCatPriceBar' ? 'Cat' : 'Browse';
  box.innerHTML = rcPriceRangePickerHtml(suffix);
  box.style.display = 'block';
  rcWirePriceFilterBar(suffix);
}

function rcModeBadgeHtml(item) {
  if (!isVehicle(item)) return '';
  const mode = rcVehicleRentalMode(item);
  const cls = mode === 'self_drive' ? 'self' : 'driver';
  return (
    '<span class="mode-badge ' +
    cls +
    '">' +
    rcEsc(rcRentalModeLabel(mode)) +
    '</span>'
  );
}

function rcVehicleModePickerHtml() {
  const track = state.track;
  const dist = state.district;
  const cur = state.rentalModeFilter || 'all';
  const opts = [
    {
      id: 'all',
      label: 'All types',
      count: rcVehicleModeCount(track, dist, 'all', rcPriceFilterArg()),
      sub: ' total',
    },
    {
      id: 'with_driver',
      label: 'With driver',
      count: rcVehicleModeCount(track, dist, 'with_driver', rcPriceFilterArg()),
      sub: ' with driver',
    },
    {
      id: 'self_drive',
      label: 'Self drive',
      count: rcVehicleModeCount(track, dist, 'self_drive', rcPriceFilterArg()),
      sub: ' self drive',
    },
  ];
  return (
    '<p class="section-head" style="padding:0 16px 8px;margin:0">Rental type</p><div class="mode-seg">' +
    opts
      .map(function (o) {
        const off = o.id !== 'all' && !o.count;
        const sub = o.count + o.sub;
        return (
          '<button type="button" class="mode-opt' +
          (cur === o.id ? ' on' : '') +
          (off ? ' off' : '') +
          '" data-rc-rental-mode="' +
          rcEsc(o.id) +
          '"><b>' +
          rcEsc(o.label) +
          '</b><small>' +
          rcEsc(sub) +
          '</small></button>'
        );
      })
      .join('') +
    '</div>'
  );
}

function rcReadDistrict() {
  const dist = rcEl('rcDistrict');
  if (dist) state.district = dist.value;
}

function rcRenderSearch() {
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
      hint.textContent = 'Showing rentals available in ' + state.district + '.';
    } else {
      hint.innerHTML =
        'No shops listed in <b>' +
        rcEsc(state.district) +
        '</b> yet. Try <b>Pathanamthitta</b> to explore the demo catalogue.';
    }
  }
  const box = rcEl('rcTrackPick');
  if (!box) return;
  const row = function (track, icon, title, sub, count) {
    return (
      '<button type="button" class="track-opt' +
      (count ? '' : ' off') +
      '" data-rc-pick-track="' +
      track +
      '"><span class="track-ico">' +
      icon +
      '</span><span class="grow"><b>' +
      rcEsc(title) +
      '</b><small>' +
      rcEsc(sub) +
      '</small><p class="track-count">' +
      (count ? count + ' available' : 'Not in this district') +
      '</p></span><span class="track-chev" aria-hidden="true">›</span></button>'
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
  const icon = vsub ? vsub.icon : ic ? ic.icon : '📦';
  const price = rcListingPrice(i);
  return (
    '<button type="button" class="listing" data-rc-item="' +
    rcEsc(i.id) +
    '"><span class="thumb-sm" style="background:linear-gradient(145deg,' +
    rcEsc(i.accent_color) +
    ',#1E3A8A)">' +
    icon +
    '</span><span class="grow"><span class="tag">' +
    rcEsc(vsub ? vsub.label : ic ? ic.display_label : 'Rental') +
    rcModeBadgeHtml(i) +
    '</span><b style="display:block;margin-top:6px;font-size:15px;font-weight:900">' +
    rcEsc(i.name) +
    '</b><p class="mut" style="margin-top:4px">' +
    rcEsc(seatLine + i.variant_spec) +
    '</p><p class="prov">' +
    rcEsc(b.name) +
    '</p></span><span class="price-tag"><small>' +
    rcEsc(price.sub) +
    '</small>' +
    rcEsc(price.text) +
    '</span></button>'
  );
}

function rcCategoryLabel(slug) {
  if (slug === 'all') return 'All categories';
  if (state.track === TRACK_VEHICLE) {
    const s = vehicleSubcategory(slug);
    return s ? s.label : slug;
  }
  const c = category(slug);
  return c ? c.display_label : slug;
}

function rcRenderCategories(preservePriceSid) {
  rcReadDistrict();
  rcLoadMarket();
  rcRenderFlowBar('rcFlowCat', 1);
  const title = rcEl('rcCategoriesTitle');
  const dist = rcEl('rcCategoriesDistrict');
  const lead = rcEl('rcCategoriesLead');
  const list = rcEl('rcCatNavList');
  if (title) {
    title.textContent = state.track === TRACK_VEHICLE ? 'Vehicle type' : 'Equipment category';
  }
  if (dist) dist.textContent = '📍 ' + state.district + ' · ' + trackLabel(state.track);
  if (lead) {
    lead.textContent =
      state.track === TRACK_VEHICLE
        ? 'Pick with driver or self drive, then choose a vehicle type. Seat counts are passengers + driver (total).'
        : 'Choose what you need — generators, sound, furniture, tools, and more.';
  }
  const modeBar = rcEl('rcCatModeBar');
  if (modeBar) {
    if (state.track === TRACK_VEHICLE) {
      modeBar.innerHTML = rcVehicleModePickerHtml();
      modeBar.style.display = 'block';
    } else {
      modeBar.innerHTML = '';
      modeBar.style.display = 'none';
    }
  }
  if (preservePriceSid) rcUpdatePriceFilterSummary(preservePriceSid);
  else rcRenderPriceFilterBar('rcCatPriceBar');
  if (!list) return;
  const allN = rcCatalogRows('all', '').length;
  let html =
    '<button type="button" class="opt' +
    (allN ? '' : ' off') +
    '" data-rc-cat-nav="all"><span style="font-size:22px">📋</span><span class="grow"><b>Browse all</b><small>Every active listing in ' +
    rcEsc(state.district) +
    '</small><p class="cnt">' +
    allN +
    ' available</p></span><span class="arr">›</span></button>';
  if (state.track === TRACK_EQUIPMENT) {
    equipmentCategories().forEach(function (cat) {
      const n = rcCatalogRows(cat.slug, '').length;
      html +=
        '<button type="button" class="opt' +
        (n ? '' : ' off') +
        '" data-rc-cat-nav="' +
        rcEsc(cat.slug) +
        '"><span style="font-size:22px">' +
        cat.icon +
        '</span><span class="grow"><b>' +
        rcEsc(cat.display_label) +
        '</b><small>' +
        rcEsc(cat.examples) +
        '</small><p class="cnt">' +
        (n ? n + ' to rent now' : 'No listings in this district') +
        '</p></span><span class="arr">›</span></button>';
    });
  } else {
    VEHICLE_SUBCATEGORIES.forEach(function (sub) {
      const n = rcCatalogRows(sub.slug, '').length;
      html +=
        '<button type="button" class="opt' +
        (n ? '' : ' off') +
        '" data-rc-cat-nav="' +
        rcEsc(sub.slug) +
        '"><span style="font-size:22px">' +
        sub.icon +
        '</span><span class="grow"><b>' +
        rcEsc(sub.label) +
        '</b><small>' +
        rcEsc(sub.seatRange) +
        ' · ' +
        rcEsc(sub.examples) +
        '</small><p class="cnt">' +
        (n ? n + ' to rent now' : 'No listings in this district') +
        '</p></span><span class="arr">›</span></button>';
    });
  }
  list.innerHTML = html;
}

function rcOpenCategories(track) {
  state.track = track;
  state.catFilter = 'all';
  state.rentalModeFilter = 'all';
  state.priceRange = 'all';
  state.priceMin = '';
  state.priceMax = '';
  state.q = '';
  rcRenderCategories();
  rcShow('rcCategories');
}

function rcOpenBrowseFromCategory(catSlug) {
  state.catFilter = catSlug;
  state.q = '';
  rcRenderBrowse();
  rcShow('rcBrowse');
}

function rcRenderBrowse(preservePriceSid) {
  rcLoadMarket();
  rcRenderFlowBar('rcFlowBrowse', 2);
  const title = rcEl('rcBrowseTitle');
  const distLbl = rcEl('rcBrowseDistrict');
  const qIn = rcEl('rcBrowseQuery');
  if (qIn && document.activeElement !== qIn) qIn.value = state.q;
  if (title) {
    title.textContent = rcCategoryLabel(state.catFilter);
  }
  if (distLbl) {
    let distText = '📍 ' + state.district + ' · ' + trackLabel(state.track);
    if (state.track === TRACK_VEHICLE && state.rentalModeFilter !== 'all') {
      distText += ' · ' + rcRentalModeLabel(state.rentalModeFilter);
    }
    if (state.priceRange && state.priceRange !== 'all') {
      distText += ' · ' + rcPriceFilterRangeText(rcPriceFilterArg());
    }
    distLbl.textContent = distText;
  }
  const modeWrap = rcEl('rcBrowseModeWrap');
  if (modeWrap) {
    if (state.track === TRACK_VEHICLE) {
      modeWrap.innerHTML = rcVehicleModePickerHtml();
      modeWrap.style.display = 'block';
    } else {
      modeWrap.innerHTML = '';
      modeWrap.style.display = 'none';
    }
  }
  if (preservePriceSid) rcUpdatePriceFilterSummary(preservePriceSid);
  else rcRenderPriceFilterBar('rcBrowsePriceWrap');
  const chips = rcEl('rcCatChips');
  if (chips) {
    let chipHtml = '<button type="button" class="cat-pill' + (state.catFilter === 'all' ? ' on' : '') + '" data-rc-cat="all"><b>All</b><small>Full list</small></button>';
    if (state.track === TRACK_EQUIPMENT) {
      equipmentCategories().forEach(function (cat) {
        const n = rcCatalogRows(cat.slug, '').length;
        if (!n) return;
        chipHtml +=
          '<button type="button" class="cat-pill' +
          (state.catFilter === cat.slug ? ' on' : '') +
          '" data-rc-cat="' +
          rcEsc(cat.slug) +
          '"><b>' +
          cat.icon +
          ' ' +
          rcEsc(cat.display_label.replace(/ &.*/, '')) +
          '</b><small>' +
          n +
          ' item' +
          (n === 1 ? '' : 's') +
          '</small></button>';
      });
    } else {
      VEHICLE_SUBCATEGORIES.forEach(function (sub) {
        const n = rcCatalogRows(sub.slug, '').length;
        if (!n) return;
        chipHtml +=
          '<button type="button" class="cat-pill' +
          (state.catFilter === sub.slug ? ' on' : '') +
          '" data-rc-cat="' +
          rcEsc(sub.slug) +
          '"><b>' +
          sub.icon +
          ' ' +
          rcEsc(sub.label.length > 14 ? sub.label.slice(0, 12) + '…' : sub.label) +
          '</b><small>' +
          rcEsc(sub.seatRange) +
          '</small></button>';
      });
    }
    chips.innerHTML = chipHtml;
  }
  const list = rcEl('rcBrowseList');
  if (!list) return;
  const entries = rcCatalogRows(state.catFilter);
  if (!entries.length) {
    list.innerHTML =
      '<div class="empty"><span class="empty-icon" aria-hidden="true">🔍</span>No listings in this budget. Try <b>Any budget</b>, another category, or clear search.</div>';
    return;
  }
  const browseCount = rcEl('rcBrowseCount');
  if (browseCount) {
    browseCount.textContent =
      entries.length + ' listing' + (entries.length === 1 ? '' : 's') + ' · scroll for full list';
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
  const vsub = isVehicle(i) ? vehicleSubcategory(i.vehicle_subcategory) : null;
  rcRenderFlowBar('rcFlowItem', 3);
  if (title) title.textContent = i.name;
  const policies =
    [i.fuel_policy, i.operator_policy, i.delivery_policy].filter(Boolean).join(' · ') || '—';
  const hero =
    '<div class="item-hero" style="background:linear-gradient(135deg,' +
    rcEsc(i.accent_color) +
    ',#1E3A8A)">' +
    rcEsc(i.photo_label || i.name) +
    '</div>';
  body.innerHTML =
    hero +
    '<div class="card" style="margin-top:0">' +
    (isVehicle(i) ? '<p style="margin:0 0 8px">' + rcModeBadgeHtml(i) + '</p>' : '') +
    '<p class="rate" style="font-size:18px;margin:0 0 6px">' +
    rcEsc(rateSummary(i)) +
    '</p><p class="mut">' +
    rcEsc((vsub ? vehicleSeatLabel(i.passenger_seats) + ' · ' : '') + i.variant_spec) +
    '</p></div>' +
    '<div class="card"><p class="fl">What you should know</p><p class="mut">' +
    rcEsc(policies) +
    '</p>' +
    (i.tolls_note && isVehicle(i) ? '<p class="mut">' + rcEsc(i.tolls_note) + '</p>' : '') +
    (isVehicle(i) && rcVehicleRentalMode(i) === 'self_drive' && i.dl_check_note
      ? '<p class="mut"><b>DL required:</b> ' + rcEsc(i.dl_check_note) + '</p>'
      : '') +
    (isVehicle(i) && rcVehicleRentalMode(i) === 'with_driver'
      ? '<p class="mut">Driver and driver batta are included in the package estimate.</p>'
      : '') +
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
  return {
    mode: modes[0] ? modes[0].id : 'hourly',
    start: addDays(todayIst(), 1) + 'T10:00',
    hours: veh ? 4 : 3,
    qty: 1,
    trip_type: 'local',
    night_halt: false,
    dl_ack: false,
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
  rcRenderFlowBar('rcFlowBook', 4);
  if (title) title.textContent = 'Send request';
  if (!state.book) state.book = rcDefaultBook(item);
  const form = state.book;
  const st = rcBookState();
  const veh = isVehicle(item);
  const modes = availableModes(item);
  const who = rcGixbeeIdentity();
  let h =
    '<p class="mut" style="padding:0 16px 8px">Pending until <b>' +
    rcEsc((bizOfItem(item.id) || {}).name || 'owner') +
    '</b> confirms. Estimate only — not a payment.</p>';
  h +=
    '<div class="note" style="margin:0 16px 12px;background:#EFF6FF;border:1px solid #BFDBFE;color:#1E40AF">' +
    'Booking as <b>' +
    rcEsc(who.first_name) +
    '</b> · •••• ' +
    rcEsc(who.phone.slice(-4)) +
    '. Name, mobile and site address use your <b>Gixbee account</b> — not entered here.</div>';
  h += '<div class="book-section"><h4>When &amp; estimate</h4>';
  if (veh) {
  const vMode = rcVehicleRentalMode(item);
  h +=
    '<p style="margin:0 0 10px">' +
    rcModeBadgeHtml(item) +
    '<span class="mut" style="display:inline;margin-left:6px;font-size:12px">' +
    (vMode === 'self_drive'
      ? 'You drive — no driver batta on this listing.'
      : 'Chauffeur included — driver batta in estimate when applicable.') +
    '</span></p>';
  }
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
    if (rcVehicleRentalMode(item) === 'with_driver') {
      h +=
        '<label class="check"><input type="checkbox" id="rcNight"' +
        (form.night_halt ? ' checked' : '') +
        '> Night halt (+' +
        inr(item.night_halt_inr) +
        ')</label>';
    }
    if (rcVehicleRentalMode(item) === 'self_drive') {
      const dlNote = item.dl_check_note || 'Valid Indian DL · min 2 years';
      h +=
        '<div class="note" style="margin:10px 0;background:#FFFBEB;border-color:#FDE68A;color:#92400E">Self drive: commercial black-plate vehicle. ' +
        rcEsc(dlNote) +
        '.</div><label class="check"><input type="checkbox" id="rcDlAck"' +
        (form.dl_ack ? ' checked' : '') +
        '> I confirm I meet the owner&apos;s DL requirements for self drive</label>';
    }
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
  h += '<div class="estimate" id="rcEstimate" style="margin:0">' + rcEstimateHtml(st) + '</div></div>';
  body.innerHTML = h;
  rcWireBookFields();
  rcRefreshEstimate();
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
  const st = rcBookState();
  if (box) box.innerHTML = rcEstimateHtml(st);
  const btn = rcEl('rcSubmitBook');
  const item = findItem(state.itemId);
  const needDl = item && isVehicle(item) && rcVehicleRentalMode(item) === 'self_drive' && !(state.book && state.book.dl_ack);
  if (btn) btn.disabled = !!(st.err && String(st.err).trim()) || needDl;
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
  const night = rcEl('rcNight');
  if (night) {
    night.onchange = function () {
      state.book.night_halt = night.checked;
      rcRefreshEstimate();
    };
  }
  const dlAck = rcEl('rcDlAck');
  if (dlAck) {
    dlAck.onchange = function () {
      state.book.dl_ack = dlAck.checked;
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
    '<div class="card" style="margin-top:0"><p class="mut" style="margin:0 0 8px">Request <span class="code">' +
    rcEsc(r.code) +
    '</span></p><p class="mut" style="margin:0">' +
    rcEsc(b ? b.name : 'The owner') +
    ' will confirm your slot. You will not be charged until they accept.</p></div>' +
    '<div class="card">' +
    kvRow('Item', item ? item.name : '—') +
    (item && isVehicle(item) ? kvRow('Rental type', rcRentalModeLabel(rcVehicleRentalMode(item))) : '') +
    kvRow('When', fmtSlot(r.start_at, r.end_at)) +
    kvRow('Estimate', inr(r.base_inr)) +
    kvRow('Status', 'Pending owner confirmation') +
    '</div><p class="mut" style="padding:0 16px">Track status anytime under <b>My requests</b>.</p>';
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
    body.innerHTML =
      '<div class="empty"><span class="empty-icon" aria-hidden="true">📋</span>No bookings yet for this number.</div>';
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


function rcBind(id, evt, fn) {
  const el = rcEl(id);
  if (el) el[evt] = fn;
}

function bootRentalCustomer() {
  rcLoadMarket();
  rcRenderSearch();

  rcBind('rcCategoriesBack', 'onclick', function () {
    rcRenderTrackChoices();
    rcShow('rcSearch');
  });
  rcBind('rcBrowseBack', 'onclick', function () {
    rcRenderCategories();
    rcShow('rcCategories');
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
      if (pickTrack.classList.contains('off')) {
        rcToast('No listings in this district — try Pathanamthitta', true);
        return;
      }
      const track = pickTrack.dataset.rcPickTrack;
      rcReadDistrict();
      const n = rcTrackListingCount(track, state.district);
      if (!n) {
        rcToast('No listings here — choose Pathanamthitta, Alappuzha or Kottayam', true);
        return;
      }
      rcOpenCategories(track);
      return;
    }
    const catNav = e.target.closest('[data-rc-cat-nav]');
    if (catNav) {
      if (catNav.classList.contains('off')) {
        rcToast('Nothing active in this category for ' + state.district, true);
        return;
      }
      rcOpenBrowseFromCategory(catNav.dataset.rcCatNav);
      return;
    }
    const modePick = e.target.closest('[data-rc-rental-mode]');
    if (modePick) {
      if (modePick.classList.contains('off')) {
        rcToast('No self-drive or chauffeur listings for this filter in ' + state.district, true);
        return;
      }
      state.rentalModeFilter = modePick.dataset.rcRentalMode;
      if (rcEl('rcBrowse') && rcEl('rcBrowse').classList.contains('on')) rcRenderBrowse();
      else rcRenderCategories();
      return;
    }
    const pricePick = e.target.closest('[data-rc-price-range]');
    if (pricePick) {
      if (pricePick.classList.contains('off')) {
        rcToast('No listings in this budget — try another range', true);
        return;
      }
      state.priceRange = pricePick.dataset.rcPriceRange;
      state.priceMin = '';
      state.priceMax = '';
      if (rcEl('rcBrowse') && rcEl('rcBrowse').classList.contains('on')) rcRenderBrowse();
      else rcRenderCategories();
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
  try {
    bootRentalCustomer();
  } catch (e) {
    console.error('Rental customer boot failed', e);
    rcToast('Could not start rentals. Please hard-refresh this page.', true);
  }
}

document.addEventListener('DOMContentLoaded', startRentalCustomer);
setTimeout(startRentalCustomer, 0);