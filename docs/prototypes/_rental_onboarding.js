/** Owner onboarding: business type, rental track, category, application and dashboard. */

const BIZ_TYPES = [
  { id: 'service', label: 'Service Business', icon: '🧰', info: 'Configured in Service module' },
  { id: 'hire', label: 'Hire Business', icon: '💼', info: 'Configured in Hire module' },
  { id: 'rental', label: 'Rental Business', icon: '🚚' },
  { id: 'shop', label: 'Shop', icon: '🏪', info: 'Configured in Shop Offers & Daily Coupons module' },
];

const RENTAL_TRACKS = [
  {
    id: TRACK_EQUIPMENT,
    label: 'Equipment & Event Rentals',
    subtitle: 'Generators, water pumps, pressure washers, mike & sound, furniture, tools & cooling',
    icon: '🏗️',
  },
  {
    id: TRACK_VEHICLE,
    label: 'Car & Traveller Rentals',
    subtitle: 'Sedans, MUVs, SUVs & AC Tempo Travellers (With driver or commercial self-drive)',
    icon: '🚗',
  },
];

function fmtSize(n) { return n >= 1048576 ? (n / 1048576).toFixed(1) + ' MB' : Math.max(1, Math.round(n / 1024)) + ' KB'; }

function docTypesForTrack(track) {
  if (track === TRACK_VEHICLE) {
    return ['Tourist / Taxi Permit or Rent-a-Cab Licence', 'Commercial RC & Insurance', 'Owner ID & Office Address Proof'];
  }
  return ['GST / Trade Licence', 'Owner ID & Yard Address Proof'];
}

function shortPlace(addr) {
  const parts = String(addr).split(',').map(function (x) { return x.trim(); }).filter(Boolean);
  const i = parts.findIndex(function (x) { return /^Kerala/i.test(x); });
  if (i >= 2) return parts[i - 2] + ', ' + parts[i - 1];
  return parts.slice(-2).join(', ');
}

function applyBadge() {
  const track = ui.selected_rental_track;
  const slug = ui.selected_onboarding_category;
  if (track === TRACK_VEHICLE) return trackLabel(TRACK_VEHICLE);
  const c = category(slug);
  return trackLabel(TRACK_EQUIPMENT) + ' · ' + (c ? c.display_label : '');
}

function viewTypes() {
  return '<h2>Choose your business type</h2><p class="mut" style="margin:-6px 0 12px">Select the type of business you want to list on Gixbee.</p><div class="grid2">' +
    BIZ_TYPES.map(function (t) {
      return '<button type="button" class="tile type' + (t.info ? '' : ' live') + '" data-act="bizType" data-val="' + t.id + '"><i>' + t.icon + '</i><b>' + t.label + '</b></button>';
    }).join('') + '</div>' +
    (root.businesses.length ? '<div style="text-align:center;margin-top:16px"><button type="button" class="link" data-act="allBiz">Business Dashboard (' + root.businesses.length + ' registered) →</button></div>' : '');
}

function viewPickTrack() {
  return '<h2>Choose rental track</h2><p class="mut" style="margin:-6px 0 12px">Equipment yards and vehicle fleets use separate onboarding, documents and rate cards.</p>' +
    RENTAL_TRACKS.map(function (t) {
      return '<button type="button" class="opt track" data-act="pickTrack" data-val="' + t.id + '"><span style="font-size:26px">' + t.icon + '</span><span class="grow"><b>' + esc(t.label) + '</b><small>' + esc(t.subtitle) + '</small></span><span>›</span></button>';
    }).join('');
}

function viewPickEquipCat() {
  return '<h2>Select equipment category</h2><p class="mut" style="margin:-6px 0 10px">Six equipment categories. Cars and travellers use the vehicle track.</p>' +
    equipmentCategories().map(function (c) {
      return '<button type="button" class="opt' + (ui.selected_onboarding_category === c.slug ? ' on' : '') + '" data-act="pickEquipCat" data-val="' + c.slug + '"><span style="font-size:22px">' + c.icon + '</span><span class="grow"><b>' + esc(c.display_label) + '</b><small>' + esc(c.examples) + '</small></span><span>›</span></button>';
    }).join('');
}

function viewApply() {
  const a = ui.app;
  const slug = ui.selected_onboarding_category;
  const track = ui.selected_rental_track;
  const tags = masterList(slug).map(function (m) { return m.name; });
  const docs = docTypesForTrack(track);
  const area = function (label, key, ph) {
    return '<div class="fld"><label for="f_' + key + '">' + label + '</label><textarea class="in" rows="2" id="f_' + key + '" data-bind="app" data-key="' + key + '" placeholder="' + esc(ph) + '">' + esc(a[key]) + '</textarea></div>';
  };
  const namePh = track === TRACK_VEHICLE ? 'e.g., Periyar Travels & Cabs' : 'e.g., Devika Mike and Sounds';
  let h = '<div class="between card"><span class="tag" id="applyCat">' + esc(applyBadge()) + '</span><button type="button" class="link" data-act="changeApply" id="changeCat">Change</button></div>' +
    '<div class="card">' + field('Company Name *', 'name', a.name, { bind: 'app', ph: namePh }) +
    area('Brief Description *', 'brief_description', track === TRACK_VEHICLE ? 'Fleet packages with driver across central Kerala' : 'Equipment rental and event setups in your town') +
    '<div class="fld"><span class="fl">Type of Assets *</span><div class="chips wrapped">' + tags.map(function (t) {
      return '<button type="button" class="chip' + (a.asset_types.indexOf(t) >= 0 ? ' on' : '') + '" data-act="assetTag" data-val="' + esc(t) + '">' + esc(t) + '</button>';
    }).join('') + '</div></div>' +
    field('Contact Number *', 'phone', a.phone, { bind: 'app', type: 'tel', ph: 'e.g., 9847011223' }) +
    area('Address *', 'address', 'e.g., MC Road, Thiruvalla, Pathanamthitta, Kerala 689101') + '</div>';
  h += '<div class="card"><span class="fl">Documents *</span><div class="wrap">' + docs.map(function (d) {
    const on = a.documents.some(function (x) { return x.type === d; });
    return '<button type="button" class="chip' + (on ? ' on' : '') + '" data-act="demoDoc" data-val="' + esc(d) + '">' + (on ? '✓ ' : '+ ') + esc(d) + '</button>';
  }).join('') + '</div>' +
    '<input type="file" id="docFile" multiple accept=".pdf,image/*" hidden><button type="button" class="btn ghost" style="margin-top:8px" data-act="pickDoc">Choose file</button>' +
    a.documents.map(function (d, i) {
      return '<div class="kv"><span>📄 ' + esc(d.filename) + ' · ' + fmtSize(d.size) + '</span><button type="button" class="link" data-act="rmDoc" data-i="' + i + '">Remove</button></div>';
    }).join('') + '</div>';
  if (track === TRACK_VEHICLE) {
    h += '<div class="card"><span class="fl">Default fleet mode</span>' + chips('fleetMode', [['with_driver', 'With driver (default)'], ['self_drive', 'Commercial self-drive']], a.fleet_mode || 'with_driver', true);
    if ((a.fleet_mode || 'with_driver') === 'self_drive') {
      h += '<label class="check"><input type="checkbox" id="fleetBlack"' + (a.fleet_black_plate_confirmed ? ' checked' : '') + ' data-act="fleetBlackToggle"> Confirmed: commercial black-plate (Rent-a-Cab Scheme, 1989) registered fleet</label>';
    }
    h += '</div>';
  }
  h += '<button type="button" class="btn" data-act="submitApp">Submit Application</button>';
  return h;
}

function viewBusinesses() {
  let h = '<h2>Business Dashboard</h2><button type="button" class="btn ghost" data-act="registerAnother" style="margin-bottom:12px">+ Register Rental Business</button>';
  if (!root.businesses.length) return h + '<div class="empty">No rental businesses registered yet.</div>';
  return h + root.businesses.map(function (b) {
    const c = category(b.primary_category_slug);
    const pending = b.requests.filter(function (r) { return r.status === 'pending'; }).length;
    const badge = b.deleted_at ? st('cancelled', 'Deleted') : b.status === 'submitted' ? st('pending', 'Application Submitted') : st('active', 'Application Active');
    const trackBadge = trackLabel(businessTrack(b));
    return '<article class="card" data-biz="' + b.id + '"><div class="row" style="align-items:flex-start"><div class="bizi">' + c.icon + '</div><div class="grow">' +
      '<h3 style="margin-top:0">' + esc(b.name) + '</h3><p class="mut">' + esc(trackBadge) + (businessTrack(b) === TRACK_EQUIPMENT ? ' · ' + esc(c.display_label) : '') + '</p><p class="mut">📍 ' + esc(shortPlace(b.address)) + '</p>' +
      '<div style="margin:6px 0">' + badge + '</div><p class="mut">' + b.items.length + ' item' + (b.items.length === 1 ? '' : 's') + ' · ' + pending + ' pending request' + (pending === 1 ? '' : 's') + '</p></div></div>' +
      '<button type="button" class="btn" style="margin-top:10px" data-act="manage" data-id="' + b.id + '">Manage</button></article>';
  }).join('');
}

function newAppDefaults(track, slug) {
  return {
    name: '', brief_description: '', asset_types: [], phone: '', address: '', documents: [],
    fleet_mode: 'with_driver', fleet_black_plate_confirmed: false,
    _track: track, _slug: slug,
  };
}

const ONBOARDING_ACT = {
  bizType: function (b) {
    const t = BIZ_TYPES.find(function (x) { return x.id === b.dataset.val; });
    if (t.info) return openSheet('<h2>' + t.icon + ' ' + t.label + '</h2><p class="mut">' + t.info + '</p><div class="foot"><button type="button" class="btn" data-act="close">OK</button></div>');
    ui.app = null;
    ui.selected_rental_track = '';
    ui.selected_onboarding_category = '';
    push('pickTrack');
  },
  registerAnother: function () {
    ui.app = null;
    ui.selected_rental_track = '';
    ui.selected_onboarding_category = '';
    push('pickTrack');
  },
  allBiz: function () { ui.stacks.owner = [{ s: 'types' }, { s: 'businesses' }]; render(true); },
  pickTrack: function (b) {
    const track = b.dataset.val;
    ui.selected_rental_track = track;
    if (track === TRACK_VEHICLE) {
      ui.selected_onboarding_category = 'car_rentals';
      if (!ui.app) ui.app = newAppDefaults(track, 'car_rentals');
      push('apply');
    } else {
      push('pickEquipCat');
    }
  },
  pickEquipCat: function (b) {
    const slug = b.dataset.val;
    if (!ui.app) ui.app = newAppDefaults(TRACK_EQUIPMENT, slug);
    else if (slug !== ui.selected_onboarding_category) {
      ui.app.asset_types = [];
      ui.app.documents = ui.app.documents.filter(function (d) { return d.type === 'Uploaded document'; });
    }
    ui.selected_rental_track = TRACK_EQUIPMENT;
    ui.selected_onboarding_category = slug;
    push('apply');
  },
  changeApply: function () {
    if (ui.selected_rental_track === TRACK_VEHICLE) replace('pickTrack');
    else replace('pickEquipCat');
  },
  assetTag: function (b) {
    const list = ui.app.asset_types;
    const i = list.indexOf(b.dataset.val);
    if (i >= 0) list.splice(i, 1); else list.push(b.dataset.val);
    render();
  },
  demoDoc: function (b) {
    const type = b.dataset.val;
    const docs = ui.app.documents;
    const i = docs.findIndex(function (d) { return d.type === type; });
    if (i >= 0) docs.splice(i, 1);
    else docs.push({ type: type, filename: type.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') + '.pdf', size: 215040 });
    render();
  },
  pickDoc: function () { $('docFile').click(); },
  rmDoc: function (b) { ui.app.documents.splice(+b.dataset.i, 1); render(); },
  fleetBlackToggle: function (b) {
    if (!ui.app) return;
    ui.app.fleet_black_plate_confirmed = b.checked;
  },
  submitApp: function () {
    const a = ui.app;
    const track = ui.selected_rental_track;
    const name = a.name.trim(), desc = a.brief_description.trim(), addr = a.address.trim();
    const phone = a.phone.replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '');
    if (name.length < 2) return toast('Enter the company name.', true);
    if (!desc) return toast('Enter a brief description.', true);
    if (!a.asset_types.length) return toast('Choose at least one type of asset.', true);
    if (!/^[6-9]\d{9}$/.test(phone)) return toast('Enter a valid 10-digit mobile number.', true);
    if (!addr) return toast('Enter the address.', true);
    if (!a.documents.length) return toast('Attach at least one document.', true);
    if (track === TRACK_VEHICLE && a.fleet_mode === 'self_drive' && !a.fleet_black_plate_confirmed) {
      return toast('Confirm commercial black-plate fleet registration for self-drive.', true);
    }
    load();
    const slug = ui.selected_onboarding_category;
    const biz = makeBusiness({
      name: name, name_locked: true, rental_track: track, primary_category_slug: slug, brief_description: desc,
      asset_types: a.asset_types.slice(), phone: phone, address: addr, documents: clone(a.documents), status: 'active',
      default_fleet_mode: track === TRACK_VEHICLE ? (a.fleet_mode || 'with_driver') : 'with_driver',
      fleet_black_plate_confirmed: track === TRACK_VEHICLE ? !!a.fleet_black_plate_confirmed : false,
      items: itemsFromMasterNames(slug, a.asset_types),
      operators: [{ id: 'op_1', name: name + ' Owner', phone: phone, status: 'active', is_owner: true }],
      active_actor_id: 'op_1',
    });
    root.businesses.unshift(biz);
    root.active_business_id = biz.id;
    scopeTo(biz);
    save();
    ui.app = null;
    ui.selected_onboarding_category = '';
    ui.selected_rental_track = '';
    ONBOARDING_ACT.allBiz();
    toast('Business activated with catalogue items');
  },
  manage: function (b) {
    load();
    const biz = findBiz(b.dataset.id);
    if (!biz) return render();
    root.active_business_id = biz.id;
    scopeTo(biz);
    save();
    ui.items = { status: 'all' };
    push('dash');
  },
};