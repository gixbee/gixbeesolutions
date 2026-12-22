/** Gixbee decoration customer flow — search → decorator → packages / individual services → interest. */

const DC_BUILD = 'decoration-customer-v9';
const DC_BUDGET_CAP = 500000;
const DC_MONTH_NAMES = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const DECORATORS = [
  {
    id: 'decor-mart',
    name: 'Decor Mart',
    area: 'Thrissur',
    serves: ['Thrissur', 'Pathanamthitta', 'Pandalam', 'Kozhencherry', 'Adoor'],
    rating: 4.8,
    reviews: 92,
    available: true,
    emoji: '✨',
    color: 'linear-gradient(145deg,#9D174D,#BE185D)',
    about:
      'Kerala wedding and function decoration with the same package and individual listings owners build on Gixbee — community wedding packages or standalone services like car flowers and entrance arches.',
    specialities: ['Community setups', 'Car & entrance décor'],
    photos: ['💐', '🎀', '🌸', '✨'],
    reviewList: [
      { name: 'Anju', stars: 5, text: 'Standard Hindu package listing matched owner preview — clear inclusions and GST line.' },
      { name: 'Tom', stars: 5, text: 'Booked car decoration as individual service; price and photos were exactly as listed.' },
    ],
    packages: [
      {
        id: 'dm-hindu-std',
        name: 'Hindu Wedding — Standard',
        level: 'Standard',
        packageCategory: 'wedding',
        traditionTags: ['Hindu'],
        blurb: 'Community seating, stage, entrance and common wedding categories for a full-day Hindu wedding.',
        listPrice: 85000,
        offerEnabled: true,
        discountPercent: 10,
        gstTreatment: 'Included',
        popular: true,
        images: ['🎀'],
        items: [
          { moduleId: 'h01', customName: 'Bridal stage backdrop & drapes', inclusionType: 'included' },
          { moduleId: 'h02', customName: 'Mandap floral frame', inclusionType: 'included' },
          { moduleId: 'w01', customName: 'Entrance arch with marigold', inclusionType: 'included' },
          { moduleId: 'w04', customName: 'Stage carpet & skirting', inclusionType: 'included' },
          { moduleId: 'w11', customName: 'General seating bows', inclusionType: 'included' },
          { moduleId: 'w06', customName: 'Car floral set (1 car)', inclusionType: 'extra', extraPrice: 4500, unit: 'Per Event' },
        ],
      },
      {
        id: 'dm-muslim-std',
        name: 'Muslim Wedding — Standard',
        level: 'Standard',
        packageCategory: 'wedding',
        traditionTags: ['Muslim'],
        blurb: 'Nikah and reception florals with community seating.',
        listPrice: 72000,
        gstTreatment: 'Included',
        items: [
          { moduleId: 'm01', customName: 'Nikah stage décor', inclusionType: 'included' },
          { moduleId: 'm02', customName: 'Bride entry pathway', inclusionType: 'included' },
        ],
      },
      {
        id: 'dm-christian-basic',
        name: 'Christian Wedding — Basic',
        level: 'Basic',
        packageCategory: 'wedding',
        traditionTags: ['Christian'],
        blurb: 'Church-focused florals and reception basics.',
        listPrice: 52000,
        offerEnabled: false,
        gstTreatment: 'Included',
        images: ['⛪'],
        items: [
          { moduleId: 'c01', customName: 'Church altar floral', inclusionType: 'included' },
          { moduleId: 'c02', customName: 'Aisle petals', inclusionType: 'included' },
          { moduleId: 'w03', customName: 'Reception entrance décor', inclusionType: 'included' },
        ],
      },
      {
        id: 'dm-birthday',
        name: 'Birthday Celebration',
        level: 'Standard',
        packageCategory: 'other',
        otherFunctionType: 'birthday',
        blurb: 'Balloons, backdrop and cake table for home or hall birthdays.',
        listPrice: 18000,
        offerEnabled: true,
        discountPercent: 5,
        gstTreatment: 'Additional',
        images: ['🎈'],
        items: [
          { moduleId: 'o01', customName: 'Theme balloon arch', inclusionType: 'included' },
          { moduleId: 'o03', customName: 'Cake table setup', inclusionType: 'included' },
        ],
      },
      {
        id: 'dm-baptism',
        name: 'Baptism Celebration',
        level: 'Basic',
        packageCategory: 'other',
        otherFunctionType: 'baptism',
        blurb: 'Church or hall setup for baptism with floral accents.',
        listPrice: 14000,
        gstTreatment: 'Included',
        images: ['🕊️'],
        items: [{ moduleId: 'o02', customName: 'Altar & backdrop florals', inclusionType: 'included' }],
      },
    ],
    services: [
      {
        id: 'dm-car',
        categoryId: 'w06',
        name: 'Car Decoration',
        description: 'Fresh flowers for wedding car — ribbon, bonnet and door handles.',
        price: 6500,
        priceUnit: 'Per Event',
        offerEnabled: true,
        discountPercent: 8,
        gstTreatment: 'Included',
        images: ['🚗', '🌸', '💐'],
        imageUploaded: [true, true, true],
      },
      {
        id: 'dm-arch',
        categoryId: 'w01',
        name: 'Entrance Arch & Path',
        description: 'Standalone entrance arch booking without full package.',
        price: 12000,
        priceUnit: 'Per Event',
        gstTreatment: 'Included',
        images: ['🌺', '✨', '🎀'],
        imageUploaded: [true, true, true],
      },
    ],
  },
  {
    id: 'bloom-studio',
    name: 'Bloom Studio',
    area: 'Kochi',
    serves: ['Ernakulam', 'Thrissur'],
    rating: 4.6,
    reviews: 41,
    available: true,
    emoji: '🌸',
    color: 'linear-gradient(145deg,#7C3AED,#DB2777)',
    about: 'Boutique reception styling and premium backdrops.',
    specialities: ['Premium backdrops', 'Photo booth styling'],
    photos: ['🌸', '💐'],
    reviewList: [],
    packages: [
      {
        id: 'bl-premium',
        name: 'Premium Reception',
        level: 'Premium',
        packageCategory: 'wedding',
        traditionTags: ['Others'],
        traditionOtherText: 'Mixed faith',
        listPrice: 145000,
        gstTreatment: 'Not Applicable',
        items: [{ moduleId: 'w08', customName: 'Luxury stage & LED backdrop', inclusionType: 'included' }],
      },
    ],
    services: [
      {
        id: 'bl-booth',
        categoryId: 'w08',
        name: 'Photo Booth & Displays',
        price: 15000,
        priceUnit: 'Per Event',
        gstTreatment: 'Included',
        images: ['📷', '🖼️', '✨'],
        imageUploaded: [true, true, true],
      },
    ],
  },
];

const state = {
  location: 'Pathanamthitta',
  date: '2026-12-15',
  functionType: 'wedding',
  weddingCommunity: 'Hindu',
  otherFunctionType: 'birthday',
  budgetMin: 0,
  budgetMax: 150000,
  decoratorId: '',
  menuTab: 'packages',
  levelFilter: 'all',
  menuCommunity: 'Hindu',
  menuOtherFunction: 'birthday',
  saved: {},
  selection: null,
  selectedServiceIds: [],
  sent: false,
  detailTab: 'included',
  openGroup: '',
  profileTab: 'overview',
  cal: null,
};

function el(id) {
  return document.getElementById(id);
}
function esc(s) {
  return String(s == null ? '' : s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}
function show(id) {
  document.querySelectorAll('.scr').forEach(function (s) {
    s.classList.toggle('on', s.id === id);
  });
  const scr = el(id);
  if (scr) scr.scrollTop = 0;
}
function toast(m) {
  const t = el('dcToast');
  if (!t) return;
  t.textContent = m;
  t.style.display = 'block';
  setTimeout(function () {
    t.style.display = 'none';
  }, 2600);
}
function inr(n) {
  return '₹' + Math.max(0, Math.round(+n || 0)).toLocaleString('en-IN');
}
function formatWhen(iso) {
  if (!iso) return '—';
  const d = new Date(iso + 'T12:00:00');
  return d.toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' });
}
function decoratorById(id) {
  return DECORATORS.filter(function (d) {
    return d.id === id;
  })[0];
}
function servesArea(d, location) {
  const loc = (location || '').trim().toLowerCase();
  if (!loc) return true;
  return (d.serves || []).some(function (a) {
    return loc.indexOf(a.toLowerCase()) >= 0 || a.toLowerCase().indexOf(loc) >= 0;
  });
}
function packagesFor(d, opts) {
  opts = opts || {};
  let list = (d.packages || []).slice();
  const fn = opts.fn != null ? opts.fn : state.functionType;
  const lvl = opts.level != null ? opts.level : state.levelFilter;
  const forMenu = !!opts.forMenu;
  const comm =
    opts.community != null ? opts.community : forMenu ? state.menuCommunity : state.weddingCommunity;
  const otherFn =
    opts.otherFunctionType != null
      ? opts.otherFunctionType
      : forMenu
        ? state.menuOtherFunction
        : state.functionType === 'other'
          ? state.otherFunctionType
          : '';
  list = list.filter(function (p) {
    if (fn === 'wedding') {
      return dcFunctionMatchesPackage(p, 'wedding', comm, '');
    }
    if (fn === 'other') {
      return dcFunctionMatchesPackage(p, 'other', '', otherFn);
    }
    return dcFunctionMatchesPackage(p, fn || state.functionType, '', '');
  });
  if (lvl && lvl !== 'all') {
    list = list.filter(function (p) {
      return (p.level || 'Standard') === lvl;
    });
  }
  const minB = opts.budgetMin != null ? opts.budgetMin : state.budgetMin;
  const maxB = opts.budgetMax != null ? opts.budgetMax : state.budgetMax;
  if (!forMenu && (minB || maxB)) {
    list = list.filter(function (p) {
      return dcBudgetMatchesPackage(p, minB, maxB);
    });
  }
  return list;
}
function servicesFor(d) {
  return d.services || [];
}
function decoratorProfileSpecialities(d) {
  const chips = [];
  const packs = packagesFor(d, {});
  const svcs = servicesFor(d);
  if (packs.length) {
    chips.push(state.functionType === 'other' ? 'Function packages' : 'Wedding packages');
  }
  if (svcs.length) chips.push('Individual services');
  (d.specialities || []).forEach(function (s) {
    if (chips.indexOf(s) < 0) chips.push(s);
  });
  return chips;
}
function profileLocationLabel() {
  const loc = (state.location || '').trim();
  return loc || 'your area';
}
function menuPackageCountLine(n) {
  const word = n === 1 ? 'package' : 'packages';
  let line = 'Showing ' + n + ' ';
  if (state.functionType === 'wedding' && state.menuCommunity) {
    line += state.menuCommunity + ' ';
  } else if (state.functionType === 'other' && state.menuOtherFunction) {
    line += dcOtherFunctionLabel(state.menuOtherFunction) + ' ';
  }
  if (state.levelFilter && state.levelFilter !== 'all') {
    line += state.levelFilter + ' ';
  }
  return line + word;
}
function renderMenuSubFilterChips() {
  const label = el('dcMenuSubFilterLabel');
  const chips = el('dcMenuSubFilterChips');
  if (!label || !chips) return;
  const wedding = state.menuTab === 'packages' && state.functionType === 'wedding';
  const other = state.menuTab === 'packages' && state.functionType === 'other';
  const show = wedding || other;
  label.hidden = !show;
  chips.hidden = !show;
  if (!show) return;
  if (wedding) {
    label.textContent = 'Community';
    chips.innerHTML = dcWeddingCommunityOptions()
      .map(function (c) {
        const on = state.menuCommunity === c;
        return (
          '<button type="button" class="chip' +
          (on ? ' on' : '') +
          '" data-sub="w-' +
          esc(c) +
          '">' +
          esc(c) +
          '</button>'
        );
      })
      .join('');
  } else {
    label.textContent = 'Function type';
    chips.innerHTML = dcOtherFunctionOptions()
      .map(function (t) {
        const on = state.menuOtherFunction === t.id;
        return (
          '<button type="button" class="chip' +
          (on ? ' on' : '') +
          '" data-sub="o-' +
          esc(t.id) +
          '">' +
          esc(t.label) +
          '</button>'
        );
      })
      .join('');
  }
  chips.querySelectorAll('[data-sub]').forEach(function (btn) {
    btn.onclick = function () {
      const raw = btn.getAttribute('data-sub') || '';
      if (raw.indexOf('w-') === 0) {
        state.menuCommunity = raw.slice(2) || 'Hindu';
      } else if (raw.indexOf('o-') === 0) {
        state.menuOtherFunction = raw.slice(2) || 'birthday';
      }
      renderMenu();
    };
  });
}
function svcDisplayName(s) {
  if (!s) return 'Service';
  const mod = typeof findDecorationModule === 'function' ? findDecorationModule(s.categoryId) : null;
  return mod && mod.name ? mod.name : s.name || 'Service';
}
function matchingDecorators() {
  return DECORATORS.filter(function (d) {
    if (!servesArea(d, state.location)) return false;
    const packs = packagesFor(d, {});
    const svcs = servicesFor(d);
    if (!packs.length && !svcs.length) return false;
    if (state.budgetMax || state.budgetMin) {
      if (packs.length) return true;
      return false;
    }
    return true;
  });
}
function readSearch() {
  state.location = (el('dcLocation').value || '').trim();
  state.date = el('dcDate').value || state.date;
  syncBudgetFromInputs(true);
}
function syncBudgetFromInputs(fromUi) {
  const minEl = el('dcBudgetMin');
  const maxEl = el('dcBudgetMax');
  if (!minEl || !maxEl) return;
  let lo = Math.round(+minEl.value || 0);
  let hi = Math.round(+maxEl.value || 0);
  if (hi < lo) {
    if (fromUi === true && document.activeElement === minEl) hi = lo;
    else lo = hi;
  }
  minEl.value = lo;
  maxEl.value = hi;
  state.budgetMin = lo;
  state.budgetMax = hi;
  paintBudgetTrack();
  paintBudgetRange();
}
function budgetHiLabel(n) {
  return n >= DC_BUDGET_CAP ? inr(DC_BUDGET_CAP) + '+' : inr(n);
}
function paintBudgetTrack() {
  const minEl = el('dcBudgetMin');
  const maxEl = el('dcBudgetMax');
  const fill = el('dcBudgetFill');
  if (!minEl || !maxEl || !fill) return;
  const cap = DC_BUDGET_CAP;
  const lo = (+minEl.value / cap) * 100;
  const hi = (+maxEl.value / cap) * 100;
  fill.style.left = lo + '%';
  fill.style.width = Math.max(0, hi - lo) + '%';
}
function paintBudgetRange() {
  const host = el('dcBudgetRangeVal');
  if (!host) return;
  const lo = state.budgetMin || 0;
  const hi = state.budgetMax || 0;
  if (!lo && !hi) host.textContent = 'Any package budget';
  else if (lo && hi) host.textContent = inr(lo) + ' to ' + budgetHiLabel(hi) + ' for packages';
  else host.textContent = 'Up to ' + budgetHiLabel(hi || lo);
}
function todayIso() {
  const t = new Date();
  return t.getFullYear() + '-' + String(t.getMonth() + 1).padStart(2, '0') + '-' + String(t.getDate()).padStart(2, '0');
}
function isoFromParts(y, m, d) {
  return y + '-' + String(m + 1).padStart(2, '0') + '-' + String(d).padStart(2, '0');
}
function syncDateEverywhere() {
  if (el('dcDate')) el('dcDate').value = state.date;
  if (el('dcDateLabel')) el('dcDateLabel').textContent = formatWhen(state.date);
  if (el('dcWhenLabel')) el('dcWhenLabel').textContent = formatWhen(state.date);
}
function openCustomerCalendar() {
  if (!state.cal) {
    const p = (state.date || todayIso()).split('-');
    state.cal = { y: +p[0], m: +p[1] - 1, day: +p[2] };
  }
  renderCustomerCalendar();
  const o = el('dcCalOverlay');
  if (o) {
    o.hidden = false;
    o.classList.add('on');
  }
}
function closeCustomerCalendar() {
  const o = el('dcCalOverlay');
  if (o) {
    o.classList.remove('on');
    o.hidden = true;
  }
}
function renderCustomerCalendar() {
  const c = state.cal;
  if (!c) return;
  el('dcCalMonth').textContent = DC_MONTH_NAMES[c.m] + ' ' + c.y;
  const grid = el('dcCalGrid');
  const first = new Date(c.y, c.m, 1);
  const startDay = first.getDay();
  const days = new Date(c.y, c.m + 1, 0).getDate();
  const today = todayIso();
  let html = '<span class="h">S</span><span class="h">M</span><span class="h">T</span><span class="h">W</span><span class="h">T</span><span class="h">F</span><span class="h">S</span>';
  let i;
  for (i = 0; i < startDay; i++) html += '<span class="d off"></span>';
  for (i = 1; i <= days; i++) {
    const iso = isoFromParts(c.y, c.m, i);
    const past = iso < today;
    const on = state.date === iso;
    html +=
      '<button type="button" class="d' +
      (past ? ' past' : '') +
      (on ? ' on' : '') +
      '" data-iso="' +
      iso +
      '">' +
      i +
      '</button>';
  }
  grid.innerHTML = html;
  grid.querySelectorAll('[data-iso]').forEach(function (btn) {
    btn.onclick = function () {
      state.date = btn.getAttribute('data-iso');
      renderCustomerCalendar();
    };
  });
}
function shiftCalMonth(delta) {
  const c = state.cal;
  if (!c) return;
  c.m += delta;
  if (c.m > 11) {
    c.m = 0;
    c.y++;
  }
  if (c.m < 0) {
    c.m = 11;
    c.y--;
  }
  renderCustomerCalendar();
}
function applyCustomerCalendar() {
  syncDateEverywhere();
  closeCustomerCalendar();
}
function initSearchDate() {
  if (!state.date) state.date = todayIso();
  syncDateEverywhere();
}
function renderFunctions() {
  const host = el('dcFunctions');
  const opts = [
    { id: 'wedding', title: 'Wedding & Related', sub: 'Pick community — Hindu, Christian, Muslim or Others' },
    { id: 'other', title: 'Other Functions', sub: 'Pick type — birthday, baptism, housewarming, corporate, other' },
  ];
  host.innerHTML = opts
    .map(function (o) {
      const on = state.functionType === o.id;
      return (
        '<button type="button" class="fn-card' +
        (on ? ' on' : '') +
        '" data-fn="' +
        esc(o.id) +
        '"><span class="fn-ico">' +
        (o.id === 'wedding' ? '💒' : '🎉') +
        '</span><span><b>' +
        esc(o.title) +
        '</b><small>' +
        esc(o.sub) +
        '</small></span><span class="fn-tick">✓</span></button>'
      );
    })
    .join('');
  host.querySelectorAll('[data-fn]').forEach(function (btn) {
    btn.onclick = function () {
      state.functionType = btn.getAttribute('data-fn') || 'wedding';
      if (state.functionType !== 'wedding') {
        state.weddingCommunity = '';
        if (!state.otherFunctionType) state.otherFunctionType = 'birthday';
      } else {
        state.otherFunctionType = '';
        if (!state.weddingCommunity) state.weddingCommunity = 'Hindu';
      }
      renderFunctions();
      renderSearchSubFilters();
    };
  });
  renderSearchSubFilters();
}

function renderSearchSubFilters() {
  renderWeddingCommunitySearch();
  renderOtherFunctionSearch();
}
function renderWeddingCommunitySearch() {
  const block = el('dcWeddingCommunityBlock');
  const chips = el('dcCommunityChips');
  if (!block || !chips) return;
  const isWedding = state.functionType === 'wedding';
  block.hidden = !isWedding;
  if (!isWedding) return;
  chips.innerHTML = dcWeddingCommunityOptions()
    .map(function (c) {
      const on = state.weddingCommunity === c;
      return (
        '<button type="button" class="chip' +
        (on ? ' on' : '') +
        '" data-comm="' +
        esc(c) +
        '">' +
        esc(c) +
        '</button>'
      );
    })
    .join('');
  chips.querySelectorAll('[data-comm]').forEach(function (btn) {
    btn.onclick = function () {
      state.weddingCommunity = btn.getAttribute('data-comm') || 'Hindu';
      renderWeddingCommunitySearch();
    };
  });
}
function renderOtherFunctionSearch() {
  const block = el('dcOtherFunctionBlock');
  const chips = el('dcOtherFunctionChips');
  if (!block || !chips) return;
  const isOther = state.functionType === 'other';
  block.hidden = !isOther;
  if (!isOther) return;
  chips.innerHTML = dcOtherFunctionOptions()
    .map(function (t) {
      const on = state.otherFunctionType === t.id;
      return (
        '<button type="button" class="chip' +
        (on ? ' on' : '') +
        '" data-ofn="' +
        esc(t.id) +
        '">' +
        esc(t.label) +
        '</button>'
      );
    })
    .join('');
  chips.querySelectorAll('[data-ofn]').forEach(function (btn) {
    btn.onclick = function () {
      state.otherFunctionType = btn.getAttribute('data-ofn') || 'birthday';
      renderOtherFunctionSearch();
    };
  });
}
function renderResults() {
  const list = matchingDecorators();
  const fn =
    state.functionType === 'other'
      ? 'Other Functions' +
        (state.otherFunctionType ? ' · ' + dcOtherFunctionLabel(state.otherFunctionType) : '')
      : 'Wedding & Related' + (state.weddingCommunity ? ' · ' + state.weddingCommunity : '');
  el('dcResultsCtx').textContent =
    list.length +
    ' decorator' +
    (list.length === 1 ? '' : 's') +
    ' · ' +
    state.location +
    ' · ' +
    formatWhen(state.date) +
    ' · ' +
    fn;
  el('dcResultList').innerHTML = list.length
    ? list
        .map(function (d) {
          const packs = packagesFor(d, {});
          const minPack = packs.reduce(function (best, p) {
            const pr = dcPkgListPrice(p);
            const v = pr.offer || pr.base;
            if (!v) return best;
            return best == null || v < best ? v : best;
          }, null);
          return (
            '<button type="button" class="decorator' +
            (d.available ? '' : ' unavail') +
            '" data-dec="' +
            esc(d.id) +
            '"><span class="thumb" style="background:' +
            d.color +
            '">' +
            d.emoji +
            '</span><span><b>' +
            esc(d.name) +
            '</b><p class="meta">' +
            esc(d.area) +
            ' · <span class="stars">★ ' +
            d.rating +
            '</span> (' +
            d.reviews +
            ')</p><p class="price">' +
            (minPack != null ? 'Packages from ' + inr(minPack) : 'Individual services available') +
            '</p><span class="badge ' +
            (d.available ? 'ok' : 'no') +
            '">' +
            (d.available ? 'Available' : 'Busy') +
            '</span></span></button>'
          );
        })
        .join('')
    : '<div class="empty">No decorators match this area or budget. Widen budget or try Thrissur.</div>';
  el('dcResultList').querySelectorAll('[data-dec]').forEach(function (btn) {
    btn.onclick = function () {
      state.decoratorId = btn.getAttribute('data-dec');
      openProfile();
    };
  });
}
function openProfile() {
  state.profileTab = 'overview';
  renderProfile();
  show('dcProfile');
}
function renderProfile() {
  const d = decoratorById(state.decoratorId);
  if (!d) return;
  el('dcProfileTitle').textContent = d.name;
  const save = el('dcSave');
  if (save) {
    save.textContent = state.saved[d.id] ? '♥' : '♡';
    save.classList.toggle('on', !!state.saved[d.id]);
  }
  let html = '<div class="hero" style="background:' + d.color + '">' + d.emoji + '</div>';
  html +=
    '<div class="rate-line"><span class="stars">★ ' +
    d.rating +
    '</span> (' +
    d.reviews +
    ' reviews) <span class="serves">Serves in your area</span></div>';
  html += '<p class="ctx" style="margin-top:0">' + esc(profileLocationLabel()) + '</p>';
  html +=
    '<div class="tabs"><button type="button" data-pt="overview"' +
    (state.profileTab === 'overview' ? ' class="on"' : '') +
    '>Overview</button><button type="button" data-pt="photos"' +
    (state.profileTab === 'photos' ? ' class="on"' : '') +
    '>Photos</button><button type="button" data-pt="reviews"' +
    (state.profileTab === 'reviews' ? ' class="on"' : '') +
    '>Reviews</button></div>';
  if (state.profileTab === 'photos') {
    html +=
      '<div class="photo-grid">' +
      (d.photos || [])
        .map(function (p) {
          return '<div style="background:' + d.color + '">' + p + '</div>';
        })
        .join('') +
      '</div>';
  } else if (state.profileTab === 'reviews') {
  if (!(d.reviewList || []).length) {
      html += '<div class="empty" style="margin:16px">No reviews yet.</div>';
    } else {
      html += (d.reviewList || [])
        .map(function (r) {
          return '<div class="review"><b>' + esc(r.name) + ' · ★ ' + r.stars + '</b><p>' + esc(r.text) + '</p></div>';
        })
        .join('');
    }
  } else {
    html += '<div class="about"><h3>About Us</h3>' + esc(d.about) + '</div>';
    html +=
      '<div class="about" style="padding-top:0"><h3>Our Specialities</h3></div><div class="spec">' +
      decoratorProfileSpecialities(d)
        .map(function (s) {
          return '<span>' + esc(s) + '</span>';
        })
        .join('') +
      '</div>';
    if (!d.available) {
      html +=
        '<div class="sent" style="margin:0 16px 12px;padding:12px;border-radius:14px;background:#FFF1F2;border:1px solid #FBCFE8;font-size:12px;font-weight:700;color:#9D174D">This decorator may be busy on ' +
        esc(formatWhen(state.date)) +
        '. You can still view packages and services.</div>';
    }
  }
  el('dcProfileBody').innerHTML = html;
  el('dcProfileBody').querySelectorAll('[data-pt]').forEach(function (btn) {
    btn.onclick = function () {
      state.profileTab = btn.getAttribute('data-pt') || 'overview';
      renderProfile();
    };
  });
}
function renderLevelChips() {
  el('dcMenuLevelChips').innerHTML = DC_LEVEL_FILTERS.map(function (f) {
    return (
      '<button type="button" class="chip' +
      (state.levelFilter === f.id ? ' on' : '') +
      '" data-lvl="' +
      esc(f.id) +
      '">' +
      esc(f.label) +
      '</button>'
    );
  }).join('');
  el('dcMenuLevelChips').querySelectorAll('[data-lvl]').forEach(function (btn) {
    btn.onclick = function () {
      state.levelFilter = btn.getAttribute('data-lvl') || 'all';
      renderMenu();
    };
  });
}
function clearServiceSelection() {
  state.selectedServiceIds = [];
}
function isServiceSelected(id) {
  return state.selectedServiceIds.indexOf(id) >= 0;
}
function toggleServiceSelection(id) {
  const i = state.selectedServiceIds.indexOf(id);
  if (i >= 0) state.selectedServiceIds.splice(i, 1);
  else state.selectedServiceIds.push(id);
}
function selectedServicesForDecorator(d) {
  return (d.services || []).filter(function (s) {
    return isServiceSelected(s.id);
  });
}
function serviceSelectionTotal(d) {
  let sum = 0;
  selectedServicesForDecorator(d).forEach(function (s) {
    const q = dcSvcPrice(s);
    sum += q.offer || q.base;
  });
  return sum;
}
function renderServiceSelectBar() {
  const bar = el('dcSvcSelectBar');
  const menu = el('dcMenu');
  const d = decoratorById(state.decoratorId);
  if (!bar || !d) return;
  const n = state.selectedServiceIds.length;
  const on = state.menuTab === 'services' && n > 0;
  bar.hidden = !on;
  if (menu) menu.classList.toggle('has-svc-bar', on);
  if (on) {
    el('dcSvcSelectSummary').textContent = n + ' service' + (n === 1 ? '' : 's') + ' selected';
    el('dcSvcSelectTotal').textContent = inr(serviceSelectionTotal(d));
  }
}
function openMenu() {
  state.menuTab = state.menuTab || 'packages';
  state.levelFilter = 'all';
  if (state.functionType === 'wedding') {
    state.menuCommunity = state.weddingCommunity || 'Hindu';
  } else if (state.functionType === 'other') {
    state.menuOtherFunction = state.otherFunctionType || 'birthday';
  }
  renderMenu();
  show('dcMenu');
}
function renderMenu() {
  const d = decoratorById(state.decoratorId);
  if (!d) return;
  el('dcMenuTitle').textContent = d.name;
  el('dcTabPackages').classList.toggle('on', state.menuTab === 'packages');
  el('dcTabServices').classList.toggle('on', state.menuTab === 'services');
  const svcN = (d.services || []).length;
  const selN = state.selectedServiceIds.length;
  el('dcTabServices').textContent =
    selN > 0 ? 'Individual Services · ' + selN + ' selected' : 'Individual Services (' + svcN + ')';
  const pkgHint = el('dcMenuPackageHint');
  const svcHint = el('dcMenuServiceHint');
  if (pkgHint) pkgHint.hidden = state.menuTab !== 'packages';
  if (svcHint) svcHint.hidden = state.menuTab !== 'services';
  if (pkgHint && state.menuTab === 'packages') {
    pkgHint.innerHTML =
      'Pick <b>one package</b> for the event. Extras inside the package are listed on detail. For single services use <b>Individual Services</b>.';
  }
  if (svcHint && state.menuTab === 'services') {
    svcHint.innerHTML = 'Book standalone décor (car, arch, stage, etc.). Tap <b>+</b> to combine multiple services in one interest.';
  }
  el('dcWhenLabel').textContent = formatWhen(state.date);
  const filterLabel = el('dcMenuFilterLabel');
  if (filterLabel) filterLabel.hidden = state.menuTab !== 'packages';
  const levelChips = el('dcMenuLevelChips');
  if (levelChips) levelChips.hidden = state.menuTab !== 'packages';
  if (state.menuTab === 'packages') {
    renderLevelChips();
    renderMenuSubFilterChips();
  } else {
    const subLabel = el('dcMenuSubFilterLabel');
    const subChips = el('dcMenuSubFilterChips');
    if (subLabel) subLabel.hidden = true;
    if (subChips) subChips.hidden = true;
  }
  if (state.menuTab === 'services') {
    el('dcMenuCount').textContent = svcN + ' services';
    el('dcMenuList').innerHTML = (d.services || []).length
      ? (d.services || [])
          .map(function (s) {
            const q = dcSvcPrice(s);
            const mod = typeof findDecorationModule === 'function' ? findDecorationModule(s.categoryId) : null;
            const picked = isServiceSelected(s.id);
            return (
              '<div class="pkg food-row' +
              (picked ? ' on' : '') +
              '"><button type="button" class="food-check' +
              (picked ? ' on' : '') +
              '" data-toggle-svc="' +
              esc(s.id) +
              '">' +
              (picked ? '✓' : '+') +
              '</button><button type="button" class="food-body" data-svc="' +
              esc(s.id) +
              '"><span class="thumb" style="background:' +
              d.color +
              '">' +
              (mod ? mod.emoji : '✨') +
              '</span><span><b>' +
              esc(svcDisplayName(s)) +
              '</b><p class="meta" style="margin-top:4px">' +
              esc(s.description || '') +
              '</p><div class="price">' +
              dcPriceHtml(q) +
              ' <span class="meta">/ ' +
              esc(q.unit) +
              '</span></div></span></button></div>'
            );
          })
          .join('')
      : '<div class="empty">No individual services listed yet.</div>';
  } else {
    const packs = packagesFor(d, { forMenu: true });
    el('dcMenuCount').textContent = menuPackageCountLine(packs.length);
    el('dcMenuList').innerHTML = packs.length
      ? packs
          .map(function (p) {
            const q = dcPkgListPrice(p);
            const trad = dcPackageTraditionLabel(p);
            return (
              '<button type="button" class="pkg" data-pkg="' +
              esc(p.id) +
              '"><span class="thumb" style="background:' +
              d.color +
              '">' +
              (p.images && p.images[0] ? p.images[0] : '🎀') +
              '</span><span><span class="pkg-top"><span class="lv ' +
              esc(String(p.level || 'standard').toLowerCase()) +
              '">' +
              esc(p.level || 'Standard') +
              '</span><span class="cat-chip">' +
              esc(dcPackageCategoryLabel(p.packageCategory)) +
              '</span>' +
              (trad ? '<span class="cat-chip">' + esc(trad) + '</span>' : '') +
              (p.popular ? '<span class="pop">Popular</span>' : '') +
              '</span><b>' +
              esc(p.name) +
              '</b><p class="meta">' +
              esc(p.blurb || '') +
              '</p><div class="price">' +
              dcPriceHtml(q) +
              '</div></span></button>'
            );
          })
          .join('')
      : state.functionType === 'wedding'
        ? '<div class="empty">No ' +
          esc(state.menuCommunity || 'wedding') +
          ' packages from this decorator. Try another community tab or change level.</div>'
        : state.functionType === 'other'
          ? '<div class="empty">No ' +
            esc(dcOtherFunctionLabel(state.menuOtherFunction)) +
            ' packages from this decorator. Try another function tab or change level.</div>'
          : '<div class="empty">No packages match filters.</div>';
  }
  renderServiceSelectBar();
  el('dcMenuList').querySelectorAll('[data-pkg]').forEach(function (btn) {
    btn.onclick = function () {
      openDetail('package', btn.getAttribute('data-pkg'));
    };
  });
  el('dcMenuList').querySelectorAll('[data-toggle-svc]').forEach(function (btn) {
    btn.onclick = function (e) {
      e.stopPropagation();
      toggleServiceSelection(btn.getAttribute('data-toggle-svc'));
      renderMenu();
    };
  });
  el('dcMenuList').querySelectorAll('[data-svc]').forEach(function (btn) {
    btn.onclick = function () {
      openDetail('service', btn.getAttribute('data-svc'));
    };
  });
}
function findSelection(kind, id) {
  const d = decoratorById(state.decoratorId);
  if (!d) return null;
  const list = kind === 'service' ? d.services : d.packages;
  const item = (list || []).filter(function (x) {
    return x.id === id;
  })[0];
  return item ? { decorator: d, kind: kind, item: item } : null;
}
function openDetail(kind, id) {
  state.selection = findSelection(kind, id);
  state.openGroup = '';
  state.detailTab = 'included';
  if (!state.selection) return;
  renderDetail();
  show('dcDetail');
}
function renderDetail() {
  const sel = state.selection;
  if (!sel) return;
  const item = sel.item;
  el('dcDetailTitle').textContent = sel.kind === 'package' ? item.name : svcDisplayName(item);
  const isPkg = sel.kind === 'package';
  const q = isPkg ? dcPkgListPrice(item) : dcSvcPrice(item);
  let html = '<div class="hero" style="background:' + sel.decorator.color + '">';
  if (isPkg) html += item.images && item.images[0] ? item.images[0] : '🎀';
  else {
    const photos = (item.images || []).slice(0, 3);
    html += photos.length ? photos.join(' ') : '✨';
  }
  html += '</div><div class="pad">';
  if (isPkg) {
    html += '<span class="pkg-top"><span class="lv ' + esc(String(item.level || 'standard').toLowerCase()) + '">' + esc(item.level) + '</span>';
    html += '<span class="cat-chip">' + esc(dcPackageCategoryLabel(item.packageCategory)) + '</span></span>';
  }
  html += '<h2 style="margin:8px 0 0;font-size:20px;color:#831843">' + esc(isPkg ? item.name : svcDisplayName(item)) + '</h2>';
  html += '<p class="meta">' + esc(item.blurb || item.description || '') + '</p></div>';
  html +=
    '<div class="detail-price"><div><span>Price</span><b>' +
    dcPriceHtml(q) +
    '</b>' +
    (isPkg ? '' : '<small> / ' + esc(q.unit) + '</small>') +
    dcGstHtml(item.gstTreatment) +
    '</div></div>';
  if (isPkg) {
    const groups = dcGroupPackageItems(item.items);
    const hasExtra = groups.some(function (g) {
      return g.extra.length;
    });
    html +=
      '<div class="tabs detail-tabs"><button type="button" data-dtab="included"' +
      (state.detailTab === 'included' ? ' class="on"' : '') +
      '>Included</button>';
    if (hasExtra) {
      html +=
        '<button type="button" data-dtab="extra"' +
        (state.detailTab === 'extra' ? ' class="on"' : '') +
        '>Add-ons</button>';
    }
    html += '</div><div class="detail-tab-body">';
    if (state.detailTab === 'extra' && hasExtra) {
      groups.forEach(function (g) {
        if (!g.extra.length) return;
        html += '<p class="menu-inc-h">' + esc(g.emoji + ' ' + g.title) + '</p><ul class="inc">';
        g.extra.forEach(function (ex) {
          html += '<li>' + esc(ex.label) + ' — ' + inr(ex.price) + ' / ' + esc(ex.unit || 'Per Event') + '</li>';
        });
        html += '</ul>';
      });
    } else {
      html += '<p class="menu-inc-h">Included in package <span class="inc-tag">Package price</span></p>';
      groups.forEach(function (g) {
        if (!g.included.length) return;
        const open = state.openGroup === g.moduleId;
        html +=
          '<button type="button" class="inc" data-g="' +
          esc(g.moduleId) +
          '"><b>' +
          esc(g.emoji + ' ' + g.title) +
          '</b><small> (' +
          g.included.length +
          ')</small>' +
          (open ? '<ul>' + g.included.map(function (t) { return '<li>' + esc(t) + '</li>'; }).join('') + '</ul>' : '') +
          '</button>';
      });
    }
    html += '</div>';
  }
  el('dcDetailBody').innerHTML = html;
  el('dcDetailBody').querySelectorAll('[data-dtab]').forEach(function (btn) {
    btn.onclick = function () {
      state.detailTab = btn.getAttribute('data-dtab');
      renderDetail();
    };
  });
  el('dcDetailBody').querySelectorAll('[data-g]').forEach(function (btn) {
    btn.onclick = function () {
      const id = btn.getAttribute('data-g');
      state.openGroup = state.openGroup === id ? '' : id;
      renderDetail();
    };
  });
  updateDetailActions();
}
function updateDetailActions() {
  const sel = state.selection;
  const init = el('dcInitiate');
  const cust = el('dcCustomise');
  if (!init || !cust || !sel) return;
  if (sel.kind === 'service') {
    const on = isServiceSelected(sel.item.id);
    const n = state.selectedServiceIds.length;
    init.textContent = on ? 'Added · Tap to remove' : 'Add to selection';
    init.classList.toggle('on', on);
    cust.textContent = n ? 'Continue with ' + n + ' service' + (n === 1 ? '' : 's') : '';
    cust.style.display = n ? '' : 'none';
  } else {
    init.textContent = 'Initiate Interest';
    init.classList.remove('on');
    cust.textContent = 'Customise Requirement';
    cust.style.display = '';
  }
}
function openInterest(fromCustomise) {
  state.sent = false;
  renderInterest(fromCustomise);
  show('dcInterest');
}
function renderInterest(fromCustomise) {
  const d = decoratorById(state.decoratorId);
  let html = '<div class="kv"><div><span>Decorator</span><b>' + esc(d ? d.name : '') + '</b></div>';
  html += '<div><span>Event date</span><b>' + esc(formatWhen(state.date)) + '</b></div></div>';
  if (state.selection && state.selection.kind === 'package' && !fromCustomise) {
    const p = state.selection.item;
    const q = dcPkgListPrice(p);
    html += '<div class="sum-card"><span class="thumb" style="background:' + d.color + '">🎀</span><span><b>' + esc(p.name) + '</b><p class="meta">' + dcPriceHtml(q) + dcGstHtml(p.gstTreatment) + '</p></span></div>';
  } else if (fromCustomise && state.selectedServiceIds.length) {
    html += '<div class="interest-lines">';
    selectedServicesForDecorator(d).forEach(function (s) {
      const q = dcSvcPrice(s);
      html += '<div class="interest-line"><span>' + esc(svcDisplayName(s)) + '</span><b>' + dcPriceHtml(q) + '</b></div>';
    });
    html += '</div><p class="estimate-note">Estimate from listed prices — decorator confirms on enquiry.</p>';
  } else if (state.selection && state.selection.kind === 'service') {
    const s = state.selection.item;
    const q = dcSvcPrice(s);
    const mod = typeof findDecorationModule === 'function' ? findDecorationModule(s.categoryId) : null;
    html +=
      '<div class="sum-card"><span class="thumb" style="background:' +
      d.color +
      '">' +
      (mod ? mod.emoji : '✨') +
      '</span><span><b>' +
      esc(svcDisplayName(s)) +
      '</b><p class="meta">' +
      dcPriceHtml(q) +
      ' / ' +
      esc(q.unit) +
      dcGstHtml(s.gstTreatment) +
      '</p></span></div>';
  }
  html +=
    '<textarea class="note" id="dcNote" maxlength="500" placeholder="Venue, theme colours, timing, add-ons you want, etc.">' +
    esc(state.note || '') +
    '</textarea>';
  if (state.sent) {
    html += '<div class="sent">Interest sent to ' + esc(d ? d.name : 'decorator') + ' (demo). They will contact you on your Gixbee account.</div>';
  }
  el('dcInterestBody').innerHTML = html;
  const send = el('dcSend');
  if (send) {
    send.disabled = state.sent;
    send.textContent = state.sent ? 'Interest sent' : 'Send Interest';
  }
}
function bootDecorationCustomer() {
  if (!el('dcSearch')) throw new Error('Open GIXBEE-DECORATION-CUSTOMER-FINALFLOW5.html');
  initSearchDate();
  renderFunctions();
  syncBudgetFromInputs(false);
  const minEl = el('dcBudgetMin');
  const maxEl = el('dcBudgetMax');
  if (minEl) minEl.oninput = function () { syncBudgetFromInputs(true); };
  if (maxEl) maxEl.oninput = function () { syncBudgetFromInputs(true); };
  if (el('dcDateOpen')) el('dcDateOpen').onclick = openCustomerCalendar;
  if (el('dcDateBox')) el('dcDateBox').onclick = openCustomerCalendar;
  if (el('dcCalCancel')) el('dcCalCancel').onclick = closeCustomerCalendar;
  if (el('dcCalDone')) el('dcCalDone').onclick = applyCustomerCalendar;
  if (el('dcCalPrev')) el('dcCalPrev').onclick = function () { shiftCalMonth(-1); };
  if (el('dcCalNext')) el('dcCalNext').onclick = function () { shiftCalMonth(1); };
  el('dcSearchBtn').onclick = function () {
    readSearch();
    if (!state.location) {
      toast('Enter a location');
      return;
    }
    if (!state.date) {
      toast('Choose the event date');
      return;
    }
    if (!state.functionType) {
      toast('Select Wedding & Related or Other Functions');
      return;
    }
    if (state.functionType === 'wedding' && !state.weddingCommunity) {
      toast('Select your wedding community');
      return;
    }
    if (state.functionType === 'other' && !state.otherFunctionType) {
      toast('Select the function type');
      return;
    }
    clearServiceSelection();
    renderResults();
    show('dcResults');
  };
  el('dcResultsBack').onclick = function () { show('dcSearch'); };
  el('dcProfileBack').onclick = function () { show('dcResults'); };
  el('dcSave').onclick = function () {
    if (!state.decoratorId) return;
    state.saved[state.decoratorId] = !state.saved[state.decoratorId];
    renderProfile();
  };
  el('dcShowMenu').onclick = openMenu;
  el('dcMenuBack').onclick = function () { show('dcProfile'); };
  el('dcTabPackages').onclick = function () {
    state.menuTab = 'packages';
    renderMenu();
  };
  el('dcTabServices').onclick = function () {
    state.menuTab = 'services';
    renderMenu();
  };
  el('dcDateConfirm').onclick = openCustomerCalendar;
  el('dcDetailBack').onclick = function () { show('dcMenu'); };
  el('dcInitiate').onclick = function () {
    const sel = state.selection;
    if (sel && sel.kind === 'service') {
      toggleServiceSelection(sel.item.id);
      updateDetailActions();
      return;
    }
    openInterest(false);
  };
  el('dcCustomise').onclick = function () {
    const sel = state.selection;
    if (sel && sel.kind === 'service' && state.selectedServiceIds.length) {
      openInterest(true);
      return;
    }
    openInterest(false);
  };
  el('dcInterestBack').onclick = function () {
    if (state.selection) show('dcDetail');
    else show('dcMenu');
  };
  el('dcSend').onclick = function () {
    const note = el('dcNote');
    state.note = note ? note.value.trim() : '';
    state.sent = true;
    renderInterest();
    toast('Interest sent (demo)');
  };
  el('dcSvcReviewBtn').onclick = function () {
    state.selection = null;
    openInterest(true);
  };
  el('dcSvcClearBtn').onclick = function () {
    clearServiceSelection();
    renderMenu();
  };
  const stamp = document.createElement('p');
  stamp.className = 'ctx';
  stamp.style.textAlign = 'center';
  stamp.textContent = 'Build: ' + DC_BUILD;
  const search = el('dcSearch');
  if (search && search.querySelector('.pad')) search.querySelector('.pad').appendChild(stamp);
}

if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', bootDecorationCustomer);
else bootDecorationCustomer();