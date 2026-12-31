/** Rental customer prototype — market load, session, UI helpers (shared with owner store). */

const RC_SESSION_KEY = 'gixbee_rental_customer_v1';
let RC_MEM_STORAGE = null;

function rcStorageGet(key) {
  try {
    return localStorage.getItem(key);
  } catch (e) {
    return RC_MEM_STORAGE ? RC_MEM_STORAGE[key] : null;
  }
}

function rcStorageSet(key, val) {
  try {
    localStorage.setItem(key, val);
  } catch (e) {
    if (!RC_MEM_STORAGE) RC_MEM_STORAGE = {};
    RC_MEM_STORAGE[key] = val;
  }
}

function rcEl(id) {
  return document.getElementById(id);
}

function rcEsc(s) {
  return String(s == null ? '' : s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function rcToast(msg, bad) {
  const t = rcEl('rcToast');
  if (!t) return;
  t.textContent = msg;
  t.className = 'toast on' + (bad ? ' bad' : '');
  clearTimeout(rcToast._tm);
  rcToast._tm = setTimeout(function () {
    t.className = 'toast';
  }, 3200);
}

function rcShow(screenId) {
  document.querySelectorAll('.scr').forEach(function (s) {
    s.classList.toggle('on', s.id === screenId);
    s.classList.toggle('rc-home', s.id === 'rcSearch');
  });
  window.scrollTo(0, 0);
  const active = rcEl(screenId);
  if (active) active.scrollTop = 0;
}

function rcSession() {
  try {
    return JSON.parse(rcStorageGet(RC_SESSION_KEY) || 'null') || { phone: '', first_name: '' };
  } catch (e) {
    return { phone: '', first_name: '' };
  }
}

function rcSaveSession(sess) {
  rcStorageSet(RC_SESSION_KEY, JSON.stringify(sess));
}

/** Production: filled from signed-in Gixbee user + profile / delivery address. */
function rcGixbeeIdentity() {
  const sess = rcSession();
  let phone = String(sess.phone || '')
    .replace(/\D/g, '')
    .replace(/^91(?=\d{10}$)/, '');
  if (!/^[6-9]\d{9}$/.test(phone)) phone = '9847012345';
  const first_name = String(sess.first_name || '').trim() || 'Anjali';
  const landmark = String(sess.landmark || '').trim() || 'Address on your Gixbee profile';
  return { first_name: first_name, phone: phone, landmark: landmark };
}

const RC_DEMO_BIZ_IDS = ['biz_malabar', 'biz_devika', 'biz_periyar'];

function rcLoadMarket() {
  try {
    const raw = rcStorageGet(STORE_KEY);
    if (raw) {
      const d = JSON.parse(raw);
      if (validRoot(d)) useRoot(d);
      else throw new Error('invalid root');
    } else throw new Error('empty');
  } catch (e) {
    const seeded = seedData();
    useRoot(seeded);
    rcStorageSet(STORE_KEY, JSON.stringify(seeded));
    return root;
  }
  return rcEnsureCustomerCatalog();
}

/** Keep Malabar / Devika / Periyar demo listings available for the customer flow. */
function rcEnsureCustomerCatalog() {
  const seed = seedData();
  let dirty = false;
  seed.businesses.forEach(function (sb) {
    let b = findBiz(sb.id);
    if (!b) {
      root.businesses.push(clone(sb));
      dirty = true;
      return;
    }
    if (RC_DEMO_BIZ_IDS.indexOf(sb.id) < 0) return;
    if (!rcActiveItems(b).length && rcActiveItems(sb).length) {
      b.items = clone(sb.items);
      b.status = 'active';
      b.deleted_at = null;
      if (!b.service_areas || !(b.service_areas.districts || []).length) {
        b.service_areas = clone(sb.service_areas);
      }
      dirty = true;
    }
  });
  if (!root.businesses.length) {
    useRoot(seed);
    dirty = true;
  }
  dirty = rcEnsureFullCustomerMasterCatalog() || dirty;
  dirty = rcEnsureSelfDriveDemoListings() || dirty;
  if (dirty) rcStorageSet(STORE_KEY, JSON.stringify(root));
  return root;
}

/** Customer demo: full frozen master catalogue (all vehicle + equipment templates), merged by name. */
function rcEnsureFullCustomerMasterCatalog() {
  let dirty = false;
  const periyar = findBiz('biz_periyar');
  if (periyar) {
    dirty = mergeMasterItemsIntoBusiness(periyar, ['car_rentals'], 'item_pv') || dirty;
  }
  const malabar = findBiz('biz_malabar');
  if (malabar) {
    dirty =
      mergeMasterItemsIntoBusiness(malabar, [
        'power_generators',
        'pumps_washers',
        'event_furniture_pandal',
        'construction_tools',
        'cooling_utilities',
      ], 'item_mb') || dirty;
  }
  const devika = findBiz('biz_devika');
  if (devika) {
    dirty = mergeMasterItemsIntoBusiness(devika, ['sound_mike_lighting'], 'item_dv') || dirty;
  }
  return dirty;
}

/** Demo self-drive listings alongside with-driver fleet (owner sets mode per item). */
function rcEnsureSelfDriveDemoListings() {
  const b = findBiz('biz_periyar');
  if (!b || !Array.isArray(b.items)) return false;
  if (b.items.some(function (i) { return i.id === 'item_dzire_self'; })) return false;
  const templates = [
    { id: 'item_dzire_self', match: 'Dzire', suffix: ' (Self drive)' },
    { id: 'item_innova_self', match: 'Innova Crysta', suffix: ' (Self drive)' },
  ];
  let dirty = false;
  templates.forEach(function (t) {
    const base = b.items.find(function (i) {
      return i.status === 'available' && i.name.indexOf(t.match) >= 0 && i.rental_mode !== 'self_drive';
    });
    if (!base) return;
    const sd = clone(base);
    sd.id = t.id;
    sd.name = base.name.replace(/\s*\(Self drive\)\s*$/, '') + t.suffix;
    sd.rental_mode = 'self_drive';
    sd.black_plate_confirmed = true;
    sd.driver_batta_inr = 0;
    sd.operator_policy = 'Self drive — valid Indian DL required';
    sd.dl_check_note = sd.dl_check_note || 'Valid Indian DL · min 2 years';
    sd.fuel_policy = sd.fuel_policy || 'Return with same fuel level as pickup';
    sd.photo_label = sd.name;
    b.items.push(sd);
    dirty = true;
  });
  return dirty;
}

function rcSaveMarket() {
  if (root) rcStorageSet(STORE_KEY, JSON.stringify(root));
}

function rcKeralaDistricts() {
  return REGION.Kerala || [];
}

function rcBusinessServesDistrict(biz, district) {
  if (!biz || !district) return true;
  const dists = (biz.service_areas && biz.service_areas.districts) || [];
  if (!dists.length) return true;
  return dists.indexOf(district) >= 0;
}

function rcActiveItems(biz) {
  return (biz.items || []).filter(function (i) {
    return i.status === 'available';
  });
}

function rcVisibleBusinesses(track, district) {
  rcLoadMarket();
  return root.businesses.filter(function (b) {
    if (b.deleted_at || b.status !== 'active') return false;
    if (businessTrack(b) !== track) return false;
    if (!rcBusinessServesDistrict(b, district)) return false;
    return rcActiveItems(b).length > 0;
  });
}

function rcItemMatchesSearch(item, q) {
  return itemMatchesCatalogSearch(item, q);
}

function rcBusinessesForSearch(track, district, q) {
  return rcVisibleBusinesses(track, district)
    .map(function (b) {
      const items = rcActiveItems(b).filter(function (i) {
        return rcItemMatchesSearch(i, q);
      });
      return { biz: b, items: items };
    })
    .filter(function (row) {
      return row.items.length > 0;
    });
}

function rcItemPassesCategoryFilter(item, track, catFilter) {
  if (!catFilter || catFilter === 'all') return true;
  if (track === TRACK_VEHICLE) return isVehicle(item) && item.vehicle_subcategory === catFilter;
  return !isVehicle(item) && item.category === catFilter;
}

function rcVehicleRentalMode(item) {
  if (!isVehicle(item)) return null;
  return item.rental_mode === 'self_drive' ? 'self_drive' : 'with_driver';
}

function rcRentalModeLabel(mode) {
  return mode === 'self_drive' ? 'Self drive' : 'With driver';
}

function rcItemPassesRentalModeFilter(item, track, rentalModeFilter) {
  if (track !== TRACK_VEHICLE || !rentalModeFilter || rentalModeFilter === 'all') return true;
  return rcVehicleRentalMode(item) === rentalModeFilter;
}

/** Starting estimate (same basis as listing cards — lowest package / mode, qty 1). */
function rcItemFromPriceInr(item) {
  const modes = availableModes(item);
  if (!modes.length) return null;
  const h = modes[0].hours || (isVehicle(item) ? 4 : 3);
  const est = estimateFor(item, modes[0].id, h, 1, {});
  return est.base > 0 ? Math.round(est.base) : null;
}

const RC_PRICE_BRACKETS = [
  { id: 'all', label: 'Any budget' },
  { id: 'u2000', label: 'Under ₹2,000', max: 1999 },
  { id: '2k_5k', label: '₹2,000 – ₹5,000', min: 2000, max: 5000 },
  { id: '5k_10k', label: '₹5,001 – ₹10,000', min: 5001, max: 10000 },
  { id: '10k_plus', label: '₹10,001+', min: 10001 },
];

function rcPriceBracket(id) {
  const found = RC_PRICE_BRACKETS.find(function (b) {
    return b.id === id;
  });
  return found || RC_PRICE_BRACKETS[0];
}

function rcNormalizePriceFilter(priceFilter) {
  if (!priceFilter || priceFilter === 'all') return { id: 'all' };
  if (typeof priceFilter === 'string') return rcPriceBracket(priceFilter);
  return priceFilter;
}

function rcItemPassesPriceFilter(item, priceFilter) {
  const bracket = rcNormalizePriceFilter(priceFilter);
  if (bracket.id === 'all') return true;
  const price = rcItemFromPriceInr(item);
  if (price == null) return false;
  if (bracket.min != null && price < bracket.min) return false;
  if (bracket.max != null && isFinite(bracket.max) && price > bracket.max) return false;
  return true;
}

function rcPriceFilterRangeText(priceFilter) {
  const b = rcNormalizePriceFilter(priceFilter);
  if (b.id === 'all') return 'Any budget';
  if (b.id === 'u2000') return 'Under ' + inr((b.max || 1999) + 1);
  if (b.id === '10k_plus' || (b.min != null && b.max == null && b.id !== 'custom')) return inr(b.min) + '+';
  if (b.id === 'custom') {
    const hasMin = b.min != null && b.min > 0;
    const hasMax = b.max != null && isFinite(b.max) && b.max > 0;
    if (hasMin && hasMax) return inr(b.min) + ' – ' + inr(b.max);
    if (hasMin) return inr(b.min) + '+';
    if (hasMax) return 'Up to ' + inr(b.max);
    return 'Any budget';
  }
  if (b.min != null && b.max != null && isFinite(b.max)) return inr(b.min) + ' – ' + inr(b.max);
  if (b.label) return b.label;
  return 'Custom range';
}

function rcPriceBracketLabel(id) {
  return rcPriceFilterRangeText(id);
}

function rcCatalogPriceExtents(track, district, rentalModeFilter) {
  let minP = Infinity;
  let maxP = 0;
  rcCatalogEntries(track, district, '', 'all', rentalModeFilter || 'all', 'all').forEach(function (row) {
    const p = rcItemFromPriceInr(row.item);
    if (p == null) return;
    if (p < minP) minP = p;
    if (p > maxP) maxP = p;
  });
  if (!isFinite(minP)) return { min: 0, max: 0 };
  return { min: minP, max: maxP };
}

/** Flat catalogue rows for customer browse (district + track + optional category + search). */
function rcCatalogEntries(track, district, q, catFilter, rentalModeFilter, priceFilter) {
  if (rentalModeFilter === undefined) rentalModeFilter = 'all';
  if (priceFilter === undefined) priceFilter = 'all';
  const out = [];
  rcVisibleBusinesses(track, district).forEach(function (b) {
    rcActiveItems(b).forEach(function (item) {
      if (!rcItemMatchesSearch(item, q)) return;
      if (!rcItemPassesCategoryFilter(item, track, catFilter)) return;
      if (!rcItemPassesRentalModeFilter(item, track, rentalModeFilter)) return;
      if (!rcItemPassesPriceFilter(item, priceFilter)) return;
      out.push({ item: item, biz: b });
    });
  });
  return out;
}

function rcVehicleModeCount(track, district, mode, priceRangeFilter) {
  return rcCatalogEntries(track, district, '', 'all', mode, priceRangeFilter).length;
}

function rcPriceBracketCount(track, district, bracketId, rentalModeFilter) {
  return rcCatalogEntries(track, district, '', 'all', rentalModeFilter || 'all', bracketId).length;
}

function rcTrackListingCount(track, district) {
  return rcCatalogEntries(track, district, '', 'all').length;
}

function rcCheapestItem(items) {
  let best = null;
  let price = Infinity;
  items.forEach(function (item) {
    const modes = availableModes(item);
    if (!modes.length) return;
    const est = estimateFor(item, modes[0].id, modes[0].hours || 4, 1, {});
    if (est.base > 0 && est.base < price) {
      price = est.base;
      best = item;
    }
  });
  return { item: best, from: price === Infinity ? 0 : price };
}

function rcShortPlace(addr) {
  const parts = String(addr || '')
    .split(',')
    .map(function (x) {
      return x.trim();
    })
    .filter(Boolean);
  const i = parts.findIndex(function (x) {
    return /^Kerala/i.test(x);
  });
  if (i >= 2) return parts[i - 2] + ', ' + parts[i - 1];
  return parts.slice(-2).join(', ') || 'Kerala';
}

function rcMyRequests(phone) {
  const last4 = String(phone || '').replace(/\D/g, '').slice(-4);
  if (last4.length < 4) return [];
  const out = [];
  rcLoadMarket();
  root.businesses.forEach(function (b) {
    (b.requests || []).forEach(function (r) {
      if (r.phone_last4 === last4 && r.source === 'gixbee') {
        out.push({ biz: b, req: r });
      }
    });
  });
  return out.sort(function (a, b) {
    return Date.parse(b.req.created_at || b.req.start_at) - Date.parse(a.req.created_at || a.req.start_at);
  });
}

function rcSubmitBooking(item, form) {
  const biz = bizOfItem(item.id);
  if (!biz) return { err: 'This listing is no longer available.' };
  const veh = isVehicle(item);
  const slab = veh ? VEHICLE_SLABS.find(function (x) { return x.id === form.mode; }) : null;
  const hours = veh ? (slab ? slab.hours : 4) : num(form.hours);
  const start = fromLocalInput(form.start);
  const end = start + hours * HOUR;
  const startIso = istIso(start);
  const endIso = istIso(end);
  const block = slotBlock(item.id, startIso, endIso, num(form.qty));
  if (block) return { err: block };
  if (veh && rcVehicleRentalMode(item) === 'self_drive' && !form.dl_ack) {
    return { err: 'Confirm you meet the self-drive DL requirements to continue.' };
  }
  const who = rcGixbeeIdentity();
  const op = (biz.operators || []).find(function (o) {
    return o.status === 'active' && o.is_owner;
  }) || (biz.operators || []).find(function (o) { return o.status === 'active'; });
  const req = buildRequest(item, {
    first_name: who.first_name,
    phone: who.phone,
    landmark: who.landmark,
    qty: num(form.qty),
    start: start,
    end: end,
    hours: hours,
    mode: form.mode,
    source: 'gixbee',
    status: 'pending',
    trip_type: form.trip_type || 'local',
    night_halt: !!form.night_halt,
    operator_id: op ? op.id : null,
  });
  appendAudit(req, 'Request submitted via Gixbee', who.first_name);
  biz.requests.push(req);
  if (!root.next_code) root.next_code = 13;
  rcSaveMarket();
  rcSaveSession({ phone: who.phone, first_name: who.first_name, landmark: who.landmark });
  return { req: req, biz: biz };
}