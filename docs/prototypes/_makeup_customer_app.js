/** Gixbee makeup customer flow — search, packages first, individual services, interest. */

const MC_BUILD = 'makeup-customer-flow-v6';
const MC_MONTH_NAMES = [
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
const MC_WOMEN_WEDDING_EVENTS = [
  'bride_wedding',
  'bride_engagement',
  'bride_reception',
  'bride_haldi_mehendi_sangeet',
  'female_family_guest',
];
const MC_MEN_WEDDING_EVENTS = [
  'groom_wedding',
  'groom_engagement',
  'groom_reception',
  'groom_haldi_sangeet',
  'male_family_guest',
];
const MC_BUDGET_CAP = 500000;

const MC_EVENTS = {
  female: [
    { id: 'bride_wedding', label: 'Bride — Wedding' },
    { id: 'bride_engagement', label: 'Bride — Engagement' },
    { id: 'bride_reception', label: 'Bride — Reception' },
    { id: 'bride_haldi_mehendi_sangeet', label: 'Bride — Haldi / Mehendi / Sangeet' },
    { id: 'female_family_guest', label: 'Family / Bridesmaid / Guest' },
  ],
  male: [
    { id: 'groom_wedding', label: 'Groom — Wedding' },
    { id: 'groom_engagement', label: 'Groom — Engagement' },
    { id: 'groom_reception', label: 'Groom — Reception' },
    { id: 'groom_haldi_sangeet', label: 'Groom — Haldi / Sangeet' },
    { id: 'male_family_guest', label: 'Family / Guest' },
  ],
};

const MC_LEVELS = [
  { id: 'all', label: 'All' },
  { id: 'basic', label: 'Basic' },
  { id: 'standard', label: 'Standard' },
  { id: 'premium', label: 'Premium' },
];

const MC_LEVEL_LABEL = { basic: 'Basic', standard: 'Standard', premium: 'Premium' };

function mcSvc(id) {
  return (MAKEUP_INDIVIDUAL_SERVICE_DEFS || []).filter(function (row) {
    return row.id === id;
  })[0];
}

function mcSalonServices(priceAdjust) {
  return (MAKEUP_INDIVIDUAL_SERVICE_DEFS || []).map(function (row) {
    const price = Math.max(50, Math.round((row.suggestedPrice || 500) + (priceAdjust || 0)));
    return {
      id: row.id,
      name: row.name,
      blurb: row.blurb,
      emoji: row.emoji,
      audience: row.audience,
      price: price,
      gstTreatment: 'Included',
    };
  });
}

function mcPkg(spec) {
  return {
    id: spec.id,
    name: spec.name,
    section: spec.section,
    gender: spec.gender,
    level: spec.level,
    events: spec.events || [],
    price: spec.price,
    offerEnabled: !!spec.offerEnabled,
    discountPercent: spec.discountPercent || 0,
    gstTreatment: spec.gstTreatment || 'Included',
    included: spec.included || [],
    addons: spec.addons || [],
    flags: spec.flags || [],
  };
}

const SALONS = [
  {
    id: 'glow-studio',
    name: 'Glow Studio',
    area: 'Thiruvalla',
    serves: ['Thiruvalla', 'Pathanamthitta', 'Chengannur'],
    rating: 4.8,
    reviews: 64,
    emoji: '💄',
    color: 'linear-gradient(145deg,#9D174D,#DB2777)',
    about:
      'Kerala bridal makeup and everyday studio services with the same package and individual listings owners build on Gixbee — wedding and grooming packages, or standalone services like haircut, facial, and waxing.',
    specialities: ['Bridal makeup', 'Women and men services'],
    photos: ['💄', '💇‍♀️', '✨', '💅'],
    reviewList: [
      { name: 'Anju', stars: 5, text: 'HD bridal package showed the same inclusions and GST line as the studio listing.' },
      { name: 'Rahul', stars: 5, text: 'Booked a haircut as an individual service. The price was exactly as listed.' },
    ],
    packages: [
      mcPkg({
        id: 'glow-bride-standard',
        name: 'HD Bridal Standard',
        section: 'wedding_related',
        gender: 'female',
        level: 'standard',
        events: MC_WOMEN_WEDDING_EVENTS.slice(),
        price: 18000,
        offerEnabled: true,
        discountPercent: 10,
        included: [
          { group: 'Makeup & Draping', emoji: '💄', items: ['HD bridal makeup', 'Eyelashes', 'Saree / manthrakodi draping'] },
          { group: 'Hair & Styling', emoji: '💇‍♀️', items: ['Bridal / event hairstyling'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Basic cleanup', 'Bleach or de-tan (face and neck)'] },
          { group: 'Hands, Feet & Massage', emoji: '💅', items: ['Manicure', 'Pedicure'] },
        ],
        addons: [{ label: 'Long hair extra', price: 800 }, { label: 'Bridal trial session', price: 2000 }],
        flags: ['Venue travel charges extra'],
      }),
      mcPkg({
        id: 'glow-bride-basic',
        name: 'Classic Bridal Basic',
        section: 'wedding_related',
        gender: 'female',
        level: 'basic',
        events: ['bride_wedding'],
        price: 9500,
        included: [
          { group: 'Makeup & Draping', emoji: '💄', items: ['Classic bridal makeup', 'Saree / manthrakodi draping'] },
          { group: 'Hair & Styling', emoji: '💇‍♀️', items: ['Bridal / event hairstyling'] },
          { group: 'Hair Removal', emoji: '🕯️', items: ['Eyebrow or upper-lip threading'] },
        ],
      }),
      mcPkg({
        id: 'glow-groom-standard',
        name: 'Groom Standard',
        section: 'wedding_related',
        gender: 'male',
        level: 'standard',
        events: MC_MEN_WEDDING_EVENTS.slice(),
        price: 4500,
        included: [
          { group: 'Makeup & Draping', emoji: '💄', items: ['Camera-ready / HD groom makeup'] },
          { group: 'Hair & Styling', emoji: '💇‍♂️', items: ['Haircut', 'Hair wash and styling'] },
          { group: 'Beard & Shave', emoji: '✂️', items: ['Beard trim or shaping'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Fruit or pearl facial'] },
        ],
      }),
      mcPkg({
        id: 'glow-beauty-women',
        name: 'Care & Glow Standard',
        section: 'beauty_grooming',
        gender: 'female',
        level: 'standard',
        price: 3200,
        included: [
          { group: 'Skin & Facial', emoji: '✨', items: ['Fruit or pearl facial'] },
          { group: 'Hair Removal', emoji: '🕯️', items: ['Waxing — full arms', 'Waxing — underarms', 'Eyebrow or upper-lip threading'] },
          { group: 'Hair & Styling', emoji: '💇‍♀️', items: ['Hair wash and blow-dry'] },
        ],
        addons: [{ label: 'Rica / chocolate wax upgrade', price: 400 }],
      }),
      mcPkg({
        id: 'glow-beauty-men',
        name: 'Groom & Facial Standard',
        section: 'beauty_grooming',
        gender: 'male',
        level: 'standard',
        price: 1600,
        included: [
          { group: 'Hair & Styling', emoji: '💇‍♂️', items: ['Haircut', 'Hair wash and styling'] },
          { group: 'Beard & Shave', emoji: '✂️', items: ['Beard trim or shaping'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Fruit or pearl facial'] },
        ],
      }),
    ],
    services: mcSalonServices(0),
  },
  {
    id: 'rose-parlour',
    name: 'Rose Parlour',
    area: 'Pathanamthitta',
    serves: ['Pathanamthitta', 'Adoor', 'Thiruvalla'],
    rating: 4.6,
    reviews: 41,
    emoji: '🌸',
    color: 'linear-gradient(145deg,#BE185D,#F472B6)',
    about:
      'Kerala wedding makeup and studio packages with the same package and individual listings owners build on Gixbee — bride and groom packages, or standalone services like facial, threading, and beard trim.',
    specialities: ['Airbrush bridal', 'Groom packages'],
    photos: ['🌸', '👰', '💇‍♂️', '🧴'],
    reviewList: [
      { name: 'Meera', stars: 5, text: 'Premium bridal package listed trial, draping, and hair spa clearly before we sent interest.' },
      { name: 'Arun', stars: 4, text: 'Groom basic package price and included services matched what the studio confirmed.' },
    ],
    packages: [
      mcPkg({
        id: 'rose-bride-premium',
        name: 'Airbrush Bridal Premium',
        section: 'wedding_related',
        gender: 'female',
        level: 'premium',
        events: MC_WOMEN_WEDDING_EVENTS.slice(),
        price: 28000,
        included: [
          { group: 'Makeup & Draping', emoji: '💄', items: ['Airbrush / glass-skin bridal makeup', 'Bridal trial session', 'Eyelashes', 'Saree / manthrakodi draping'] },
          { group: 'Hair & Styling', emoji: '💇‍♀️', items: ['Bridal / event hairstyling', 'Hair spa'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Gold or specialized facial'] },
          { group: 'Hands, Feet & Massage', emoji: '💅', items: ['Manicure', 'Pedicure'] },
        ],
        addons: [{ label: 'Long hair extra', price: 1000 }],
      }),
      mcPkg({
        id: 'rose-groom-basic',
        name: 'Groom Basic',
        section: 'wedding_related',
        gender: 'male',
        level: 'basic',
        events: MC_MEN_WEDDING_EVENTS.slice(),
        price: 2800,
        included: [
          { group: 'Hair & Styling', emoji: '💇‍♂️', items: ['Haircut', 'Hair wash and styling'] },
          { group: 'Beard & Shave', emoji: '✂️', items: ['Beard trim or shaping'] },
          { group: 'Makeup & Draping', emoji: '💄', items: ['Light oil-control groom base'] },
        ],
      }),
      mcPkg({
        id: 'rose-beauty-women',
        name: 'Everyday Fresh-Up Basic',
        section: 'beauty_grooming',
        gender: 'female',
        level: 'basic',
        price: 900,
        included: [
          { group: 'Skin & Facial', emoji: '✨', items: ['Basic cleanup', 'Bleach or de-tan (face and neck)'] },
          { group: 'Hair Removal', emoji: '🕯️', items: ['Eyebrow or upper-lip threading'] },
        ],
      }),
      mcPkg({
        id: 'rose-beauty-men',
        name: 'Clean Cut Basic',
        section: 'beauty_grooming',
        gender: 'male',
        level: 'basic',
        price: 700,
        included: [
          { group: 'Hair & Styling', emoji: '💇‍♂️', items: ['Haircut', 'Hair wash and styling'] },
          { group: 'Beard & Shave', emoji: '✂️', items: ['Beard trim or shaping'] },
        ],
      }),
    ],
    services: mcSalonServices(-50),
  },
  {
    id: 'lotus-makeover',
    name: 'Lotus Makeover Studio',
    area: 'Thiruvalla',
    serves: ['Thiruvalla', 'Chengannur', 'Pathanamthitta'],
    rating: 4.7,
    reviews: 53,
    emoji: '🪷',
    color: 'linear-gradient(145deg,#9D174D,#F472B6)',
    about:
      'Kerala wedding makeup and studio services with the same package and individual listings owners build on Gixbee — wedding packages for women and men, or standalone services like hair spa, facial, and grooming.',
    specialities: ['Wedding packages', 'Hair and skin'],
    photos: ['🪷', '💄', '💇‍♀️', '✨'],
    reviewList: [
      { name: 'Divya', stars: 5, text: 'Wedding package covered reception and wedding with one listed price and GST line.' },
      { name: 'Sneha', stars: 5, text: 'Facial package price matched the studio listing before we sent interest.' },
    ],
    packages: [
      mcPkg({
        id: 'lotus-bride-standard',
        name: 'Reception Glow Standard',
        section: 'wedding_related',
        gender: 'female',
        level: 'standard',
        events: MC_WOMEN_WEDDING_EVENTS.slice(),
        price: 15000,
        included: [
          { group: 'Makeup & Draping', emoji: '💄', items: ['HD bridal makeup', 'Saree / manthrakodi draping'] },
          { group: 'Hair & Styling', emoji: '💇‍♀️', items: ['Bridal / event hairstyling'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Fruit or pearl facial'] },
        ],
      }),
      mcPkg({
        id: 'lotus-groom-standard',
        name: 'Groom Reception Standard',
        section: 'wedding_related',
        gender: 'male',
        level: 'standard',
        events: MC_MEN_WEDDING_EVENTS.slice(),
        price: 3800,
        included: [
          { group: 'Hair & Styling', emoji: '💇‍♂️', items: ['Haircut', 'Hair wash and styling'] },
          { group: 'Beard & Shave', emoji: '✂️', items: ['Beard trim or shaping'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Basic cleanup'] },
        ],
      }),
      mcPkg({
        id: 'lotus-beauty-women',
        name: 'Hair & Facial Standard',
        section: 'beauty_grooming',
        gender: 'female',
        level: 'standard',
        price: 2400,
        included: [
          { group: 'Hair & Styling', emoji: '💇‍♀️', items: ['Hair spa', 'Hair wash and blow-dry'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Fruit or pearl facial'] },
        ],
      }),
      mcPkg({
        id: 'lotus-beauty-men',
        name: 'Grooming Standard',
        section: 'beauty_grooming',
        gender: 'male',
        level: 'standard',
        price: 1400,
        included: [
          { group: 'Hair & Styling', emoji: '💇‍♂️', items: ['Haircut', 'Hair wash and styling'] },
          { group: 'Skin & Facial', emoji: '✨', items: ['Fruit or pearl facial'] },
        ],
      }),
    ],
    services: mcSalonServices(50),
  },
];

const state = {
  location: 'Thiruvalla',
  date: '2026-12-28',
  offerType: 'packages',
  need: '',
  gender: '',
  eventIds: [],
  budgetMin: 0,
  budgetMax: 150000,
  serviceBudgetMin: 0,
  serviceBudgetMax: 150000,
  salonId: '',
  profileTab: 'overview',
  menuTab: 'packages',
  menuNeed: 'wedding_related',
  level: 'all',
  svcGender: 'female',
  selectedServiceIds: [],
  detail: null,
  interestMode: 'interest',
  selectedAddons: [],
  note: '',
  sent: false,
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
function inr(n) {
  return '₹' + Math.max(0, Math.round(+n || 0)).toLocaleString('en-IN');
}
function formatWhen(iso) {
  if (!iso) return '—';
  const d = new Date(iso + 'T12:00:00');
  return d.toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' });
}
function todayIso() {
  const t = new Date();
  return t.getFullYear() + '-' + String(t.getMonth() + 1).padStart(2, '0') + '-' + String(t.getDate()).padStart(2, '0');
}
function isoFromParts(y, m, d) {
  return y + '-' + String(m + 1).padStart(2, '0') + '-' + String(d).padStart(2, '0');
}
function syncDateEverywhere() {
  if (el('mcDate')) el('mcDate').value = state.date;
  if (el('mcWhenLabel')) el('mcWhenLabel').textContent = formatWhen(state.date);
}
function openCustomerCalendar() {
  const p = (state.date || todayIso()).split('-');
  state.cal = { y: +p[0], m: +p[1] - 1, day: +p[2] };
  renderCustomerCalendar();
  const overlay = el('mcCalOverlay');
  if (overlay) {
    overlay.hidden = false;
    overlay.classList.add('on');
  }
}
function closeCustomerCalendar() {
  const overlay = el('mcCalOverlay');
  if (overlay) {
    overlay.classList.remove('on');
    overlay.hidden = true;
  }
}
function renderCustomerCalendar() {
  const cal = state.cal;
  if (!cal) return;
  el('mcCalMonth').textContent = MC_MONTH_NAMES[cal.m] + ' ' + cal.y;
  const grid = el('mcCalGrid');
  const first = new Date(cal.y, cal.m, 1);
  const startDay = first.getDay();
  const days = new Date(cal.y, cal.m + 1, 0).getDate();
  const today = todayIso();
  let html = '<span class="h">S</span><span class="h">M</span><span class="h">T</span><span class="h">W</span><span class="h">T</span><span class="h">F</span><span class="h">S</span>';
  let i;
  for (i = 0; i < startDay; i++) html += '<span class="d off"></span>';
  for (i = 1; i <= days; i++) {
    const iso = isoFromParts(cal.y, cal.m, i);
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
  const cal = state.cal;
  if (!cal) return;
  cal.m += delta;
  if (cal.m > 11) {
    cal.m = 0;
    cal.y++;
  }
  if (cal.m < 0) {
    cal.m = 11;
    cal.y--;
  }
  renderCustomerCalendar();
}
function applyCustomerCalendar() {
  syncDateEverywhere();
  closeCustomerCalendar();
}
function show(id) {
  document.querySelectorAll('.scr').forEach(function (s) {
    s.classList.toggle('on', s.id === id);
  });
  const scr = el(id);
  if (scr) scr.scrollTop = 0;
}
function toast(msg) {
  const t = el('mcToast');
  if (!t) return;
  t.textContent = msg;
  t.style.display = 'block';
  setTimeout(function () {
    t.style.display = 'none';
  }, 2400);
}
function salonById(id) {
  return SALONS.filter(function (s) {
    return s.id === id;
  })[0];
}
function priceInfo(item) {
  const base = Math.round(+item.price || 0);
  const pct = item.offerEnabled ? Math.min(90, Math.max(0, Math.round(+item.discountPercent || 0))) : 0;
  const offer = pct ? Math.round(base * (1 - pct / 100)) : base;
  return { base: base, pct: pct, offer: offer };
}
function priceHtml(item) {
  const q = priceInfo(item);
  if (q.pct) return '<span class="was">' + inr(q.base) + '</span>' + inr(q.offer) + '<span class="off">-' + q.pct + '%</span>';
  return inr(q.base);
}
function gstLine(treatment) {
  if (treatment === 'Additional') return 'GST additional (as applicable)';
  if (treatment === 'Not Applicable') return '';
  return 'GST included in price';
}
function sectionLabel(section) {
  return section === 'beauty_grooming' ? 'Beauty & Grooming' : 'Wedding & Related';
}
function genderLabel(gender) {
  return gender === 'male' ? 'Men' : 'Women';
}
function eventLabel(gender, id) {
  const hit = (MC_EVENTS[gender] || []).filter(function (ev) {
    return ev.id === id;
  })[0];
  return hit ? hit.label : id;
}
function packageMatches(pkg, need, gender, eventIds, level) {
  if (need && pkg.section !== need) return false;
  if (gender && pkg.gender !== gender) return false;
  if (level && level !== 'all' && pkg.level !== level) return false;
  if (pkg.section === 'wedding_related' && eventIds && eventIds.length) {
    const covered = pkg.events || [];
    const coversAll = eventIds.every(function (id) {
      return covered.indexOf(id) >= 0;
    });
    if (!coversAll) return false;
  }
  return true;
}
function budgetMatchesPackage(pkg) {
  const minB = state.budgetMin || 0;
  const maxB = state.budgetMax || 0;
  if (!minB && !maxB) return true;
  const q = priceInfo(pkg);
  const price = q.offer || q.base;
  if (!price) return true;
  if (minB && price < minB) return false;
  if (maxB && price > maxB) return false;
  return true;
}
function searchPackages(salon) {
  return (salon.packages || []).filter(function (pkg) {
    return packageMatches(pkg, state.need, state.gender, state.eventIds, 'all') && budgetMatchesPackage(pkg);
  });
}
function salonServesLocation(salon) {
  const loc = (state.location || '').trim().toLowerCase();
  const serves = (salon.serves || []).concat([salon.area]).map(function (x) {
    return String(x).toLowerCase();
  });
  if (loc && serves.indexOf(loc) < 0 && salon.area.toLowerCase().indexOf(loc) < 0) return false;
  return true;
}
function salonOffersSelectedServices(salon) {
  const audience = state.gender === 'male' ? 'men' : 'women';
  return state.selectedServiceIds.every(function (id) {
    return (salon.services || []).some(function (svc) {
      return svc.id === id && svc.audience === audience;
    });
  });
}
function selectedServiceDefs() {
  return state.selectedServiceIds
    .map(function (id) {
      return mcSvc(id);
    })
    .filter(Boolean);
}
function salonMatchesSearch(salon) {
  if (!salonServesLocation(salon)) return false;
  if (state.offerType === 'services') {
    return state.selectedServiceIds.length > 0 && salonOffersSelectedServices(salon) && serviceBudgetMatches(salon);
  }
  return searchPackages(salon).length > 0;
}
function syncBudgetFromInputs(fromUi) {
  const minEl = el('mcBudgetMin');
  const maxEl = el('mcBudgetMax');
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
  return n >= MC_BUDGET_CAP ? inr(MC_BUDGET_CAP) + '+' : inr(n);
}
function paintBudgetTrack() {
  const minEl = el('mcBudgetMin');
  const maxEl = el('mcBudgetMax');
  const fill = el('mcBudgetFill');
  if (!minEl || !maxEl || !fill) return;
  const cap = MC_BUDGET_CAP;
  const lo = (+minEl.value / cap) * 100;
  const hi = (+maxEl.value / cap) * 100;
  fill.style.left = lo + '%';
  fill.style.width = Math.max(0, hi - lo) + '%';
}
function paintBudgetRange() {
  const host = el('mcBudgetRangeVal');
  if (!host) return;
  const lo = state.budgetMin || 0;
  const hi = state.budgetMax || 0;
  if (!lo && !hi) host.textContent = 'Any package budget';
  else if (lo && hi) host.textContent = inr(lo) + ' to ' + budgetHiLabel(hi);
  else host.textContent = 'Up to ' + budgetHiLabel(hi || lo);
}
function salonServiceTotal(salon) {
  return selectedServicesForSalon(salon).reduce(function (sum, svc) {
    return sum + Math.round(+svc.price || 0);
  }, 0);
}
function serviceBudgetMatches(salon) {
  const minB = state.serviceBudgetMin || 0;
  const maxB = state.serviceBudgetMax || 0;
  if (!minB && !maxB) return true;
  const total = salonServiceTotal(salon);
  if (minB && total < minB) return false;
  if (maxB && total > maxB) return false;
  return true;
}
function syncServiceBudgetFromInputs(fromUi) {
  const minEl = el('mcSvcBudgetMin');
  const maxEl = el('mcSvcBudgetMax');
  if (!minEl || !maxEl) return;
  let lo = Math.round(+minEl.value || 0);
  let hi = Math.round(+maxEl.value || 0);
  if (hi < lo) {
    if (fromUi === true && document.activeElement === minEl) hi = lo;
    else lo = hi;
  }
  minEl.value = lo;
  maxEl.value = hi;
  state.serviceBudgetMin = lo;
  state.serviceBudgetMax = hi;
  paintServiceBudgetTrack();
  paintServiceBudgetRange();
}
function paintServiceBudgetTrack() {
  const minEl = el('mcSvcBudgetMin');
  const maxEl = el('mcSvcBudgetMax');
  const fill = el('mcSvcBudgetFill');
  if (!minEl || !maxEl || !fill) return;
  const cap = MC_BUDGET_CAP;
  const lo = (+minEl.value / cap) * 100;
  const hi = (+maxEl.value / cap) * 100;
  fill.style.left = lo + '%';
  fill.style.width = Math.max(0, hi - lo) + '%';
}
function paintServiceBudgetRange() {
  const host = el('mcSvcBudgetRangeVal');
  if (!host) return;
  const lo = state.serviceBudgetMin || 0;
  const hi = state.serviceBudgetMax || 0;
  if (!lo && !hi) host.textContent = 'Any services budget';
  else if (lo && hi) host.textContent = inr(lo) + ' to ' + budgetHiLabel(hi);
  else host.textContent = 'Up to ' + budgetHiLabel(hi || lo);
}
function renderSearchServices() {
  const wrap = el('mcSearchServiceWrap');
  const host = el('mcSearchServices');
  const count = el('mcSearchServiceCount');
  if (!wrap || !host) return;
  const show = state.offerType === 'services' && !!state.gender;
  wrap.hidden = !show;
  if (!show) {
    host.innerHTML = '';
    return;
  }
  const audience = state.gender === 'male' ? 'men' : 'women';
  const list = (MAKEUP_INDIVIDUAL_SERVICE_DEFS || []).filter(function (row) {
    return row.audience === audience;
  });
  if (count) {
    count.textContent = state.selectedServiceIds.length
      ? state.selectedServiceIds.length + ' selected'
      : 'Tap a service to select it';
  }
  host.innerHTML = list
    .map(function (svc) {
      const on = state.selectedServiceIds.indexOf(svc.id) >= 0;
      return (
        '<button type="button" class="svc-row' +
        (on ? ' on' : '') +
        '" data-search-svc="' +
        esc(svc.id) +
        '"><span class="svc-add' +
        (on ? ' on' : '') +
        '">' +
        (on ? '✓' : '+') +
        '</span><span class="svc-body"><b>' +
        esc(svc.emoji + ' ' + svc.name) +
        '</b><small>' +
        esc(svc.blurb || '') +
        '</small></span></button>'
      );
    })
    .join('');
  host.querySelectorAll('[data-search-svc]').forEach(function (btn) {
    btn.onclick = function () {
      const id = btn.getAttribute('data-search-svc');
      const i = state.selectedServiceIds.indexOf(id);
      if (i >= 0) state.selectedServiceIds.splice(i, 1);
      else state.selectedServiceIds.push(id);
      renderSearchServices();
    };
  });
}
function renderSearchChoices() {
  document.querySelectorAll('[data-offer]').forEach(function (btn) {
    btn.classList.toggle('on', btn.getAttribute('data-offer') === state.offerType);
  });
  const packageBlock = el('mcPackageBlock');
  const serviceBlock = el('mcServiceBlock');
  if (packageBlock) packageBlock.hidden = state.offerType !== 'packages';
  if (serviceBlock) serviceBlock.hidden = state.offerType !== 'services';
  document.querySelectorAll('[data-need]').forEach(function (btn) {
    btn.classList.toggle('on', btn.getAttribute('data-need') === state.need);
  });
  document.querySelectorAll('[data-gender]').forEach(function (btn) {
    btn.classList.toggle('on', btn.getAttribute('data-gender') === state.gender);
  });
  renderSearchServices();
  const block = el('mcEventBlock');
  const chips = el('mcEventChips');
  const showEvents = state.offerType === 'packages' && state.need === 'wedding_related' && !!state.gender;
  block.hidden = !showEvents;
  if (!showEvents) return;
  const events = MC_EVENTS[state.gender] || [];
  state.eventIds = state.eventIds.filter(function (id) {
    return events.some(function (ev) { return ev.id === id; });
  });
  chips.innerHTML = events
    .map(function (ev) {
      return (
        '<button type="button" class="chip' +
        (state.eventIds.indexOf(ev.id) >= 0 ? ' on' : '') +
        '" data-event="' +
        esc(ev.id) +
        '">' +
        esc(ev.label) +
        '</button>'
      );
    })
    .join('');
  chips.querySelectorAll('[data-event]').forEach(function (btn) {
    btn.onclick = function () {
      const id = btn.getAttribute('data-event');
      const i = state.eventIds.indexOf(id);
      if (i >= 0) state.eventIds.splice(i, 1);
      else state.eventIds.push(id);
      renderSearchChoices();
    };
  });
}
function selectedEventText() {
  return state.eventIds
    .map(function (id) {
      return eventLabel(state.gender, id);
    })
    .join(', ');
}
function renderResults() {
  const list = SALONS.filter(salonMatchesSearch);
  const serviceNames = selectedServiceDefs()
    .map(function (svc) {
      return svc.name;
    })
    .join(', ');
  el('mcResultsCtx').textContent =
    state.location +
    ' · ' +
    (state.offerType === 'services'
      ? 'Individual Services · ' + genderLabel(state.gender) + (serviceNames ? ' · ' + serviceNames : '')
      : sectionLabel(state.need) +
        ' · ' +
        genderLabel(state.gender) +
        (state.eventIds.length ? ' · ' + selectedEventText() : '')) +
    ' · ' +
    list.length +
    ' studio' +
    (list.length === 1 ? '' : 's');
  if (!list.length) {
    el('mcResultList').innerHTML =
      '<div class="empty">' +
      (state.offerType === 'services'
        ? 'No studio matches this area or budget. Widen the budget or change the services.'
        : 'No studio matches this area or budget. Widen the budget or try another event.') +
      '</div>';
    return;
  }
  el('mcResultList').innerHTML = list
    .map(function (salon) {
      let priceLine = '';
      if (state.offerType === 'services') {
        const total = salonServiceTotal(salon);
        const n = state.selectedServiceIds.length;
        priceLine = n + ' service' + (n === 1 ? '' : 's') + ' · ' + inr(total);
      } else {
        const prices = searchPackages(salon).map(function (pkg) {
          return priceInfo(pkg).offer;
        });
        const from = prices.length ? Math.min.apply(null, prices) : 0;
        priceLine = 'Packages from ' + inr(from);
      }
      return (
        '<button type="button" class="salon" data-salon="' +
        esc(salon.id) +
        '"><span class="thumb" style="background:' +
        salon.color +
        '">' +
        salon.emoji +
        '</span><span><b>' +
        esc(salon.name) +
        '</b><p class="meta">' +
        esc(salon.area) +
        ' · ★ ' +
        salon.rating +
        ' · ' +
        salon.reviews +
        ' reviews</p><p class="price">' +
        esc(priceLine) +
        '</p></span></button>'
      );
    })
    .join('');
  el('mcResultList').querySelectorAll('[data-salon]').forEach(function (btn) {
    btn.onclick = function () {
      openProfile(btn.getAttribute('data-salon'));
    };
  });
}
function openProfile(id) {
  state.salonId = id;
  state.profileTab = 'overview';
  renderProfile();
  show('mcProfile');
}
function renderProfile() {
  const salon = salonById(state.salonId);
  if (!salon) return;
  el('mcProfileTitle').textContent = salon.name;
  let html = '<div class="hero" style="background:' + salon.color + '">' + salon.emoji + '</div>';
  html +=
    '<div class="rate-line"><span class="stars">★ ' +
    salon.rating +
    '</span> (' +
    salon.reviews +
    ' reviews) <span class="serves">Serves in your area</span></div>';
  html += '<p class="count" style="padding-top:0">' + esc(salon.area) + '</p>';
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
      (salon.photos || [])
        .map(function (photo) {
          return '<div style="background:' + salon.color + '">' + photo + '</div>';
        })
        .join('') +
      '</div>';
  } else if (state.profileTab === 'reviews') {
    if (!(salon.reviewList || []).length) {
      html += '<div class="empty">No reviews yet.</div>';
    } else {
      html += (salon.reviewList || [])
        .map(function (review) {
          return (
            '<div class="review"><b>' +
            esc(review.name) +
            ' · ★ ' +
            review.stars +
            '</b><p>' +
            esc(review.text) +
            '</p></div>'
          );
        })
        .join('');
    }
  } else {
    html += '<div class="about"><h3>About Us</h3>' + esc(salon.about) + '</div>';
    html +=
      '<div class="about" style="padding-top:0"><h3>Our Specialities</h3></div><div class="spec">' +
      (salon.specialities || [])
        .map(function (item) {
          return '<span>' + esc(item) + '</span>';
        })
        .join('') +
      '</div>';
  }
  el('mcProfileBody').innerHTML = html;
  el('mcProfileBody').querySelectorAll('[data-pt]').forEach(function (btn) {
    btn.onclick = function () {
      state.profileTab = btn.getAttribute('data-pt') || 'overview';
      renderProfile();
    };
  });
  el('mcShowMenu').textContent = state.offerType === 'services' ? 'View Individual Services' : 'View Packages';
}
function selectedServicesForSalon(salon) {
  if (!salon) return [];
  return (salon.services || []).filter(function (svc) {
    return state.selectedServiceIds.indexOf(svc.id) >= 0;
  });
}
function openMenu() {
  state.menuTab = state.offerType === 'services' ? 'services' : 'packages';
  state.menuNeed = state.need || 'wedding_related';
  state.level = 'all';
  state.svcGender = state.gender || 'female';
  const salon = salonById(state.salonId);
  const available = {};
  ((salon && salon.services) || []).forEach(function (svc) {
    available[svc.id] = true;
  });
  if (state.offerType !== 'services') state.selectedServiceIds = [];
  else {
    state.selectedServiceIds = state.selectedServiceIds.filter(function (id) {
      return available[id];
    });
  }
  renderMenu();
  show('mcMenu');
}
function renderMenu() {
  const salon = salonById(state.salonId);
  if (!salon) return;
  el('mcMenuTitle').textContent = salon.name;
  el('mcTabPackages').classList.toggle('on', state.menuTab === 'packages');
  el('mcTabServices').classList.toggle('on', state.menuTab === 'services');
  const svcN = (salon.services || []).length;
  const selN = state.selectedServiceIds.length;
  el('mcTabServices').textContent =
    selN > 0 ? 'Individual Services · ' + selN + ' selected' : 'Individual Services (' + svcN + ')';
  syncDateEverywhere();
  el('mcPackageFilters').hidden = state.menuTab !== 'packages';
  el('mcSvcGender').hidden = state.menuTab !== 'services';
  document.querySelectorAll('[data-menu-need]').forEach(function (btn) {
    btn.classList.toggle('on', btn.getAttribute('data-menu-need') === state.menuNeed);
  });
  document.querySelectorAll('[data-svc-gender]').forEach(function (btn) {
    btn.classList.toggle('on', btn.getAttribute('data-svc-gender') === state.svcGender);
  });
  el('mcLevelChips').innerHTML = MC_LEVELS.map(function (lv) {
    return (
      '<button type="button" class="chip' +
      (state.level === lv.id ? ' on' : '') +
      '" data-level="' +
      lv.id +
      '">' +
      lv.label +
      '</button>'
    );
  }).join('');
  el('mcLevelChips').querySelectorAll('[data-level]').forEach(function (btn) {
    btn.onclick = function () {
      state.level = btn.getAttribute('data-level');
      renderMenu();
    };
  });
  if (state.menuTab === 'packages') renderPackageList(salon);
  else renderServiceList(salon);
  renderServiceBar();
}
function renderPackageList(salon) {
  const list = (salon.packages || []).filter(function (pkg) {
    const eventIds = state.menuNeed === 'wedding_related' && state.need === 'wedding_related' ? state.eventIds : [];
    return packageMatches(pkg, state.menuNeed, state.gender, eventIds, state.level);
  });
  el('mcMenuCount').textContent = list.length + ' package' + (list.length === 1 ? '' : 's');
  if (!list.length) {
    el('mcMenuList').innerHTML = '<div class="empty">No package in this category for the selected search.</div>';
    return;
  }
  el('mcMenuList').innerHTML = list
    .map(function (pkg) {
      const events =
        pkg.section === 'wedding_related'
          ? (pkg.events || []).map(function (id) { return eventLabel(pkg.gender, id); }).join(', ')
          : 'Studio package';
      return (
        '<button type="button" class="pkg" data-pkg="' +
        esc(pkg.id) +
        '"><span class="thumb" style="background:' +
        salon.color +
        '">💄</span><span><span class="lv">' +
        esc(MC_LEVEL_LABEL[pkg.level]) +
        '</span><span class="cat-chip">' +
        esc(sectionLabel(pkg.section)) +
        '</span><b>' +
        esc(pkg.name) +
        '</b><p class="meta">' +
        esc(genderLabel(pkg.gender)) +
        ' · ' +
        esc(events) +
        '</p><p class="price">' +
        priceHtml(pkg) +
        '</p><p class="gst">' +
        esc(gstLine(pkg.gstTreatment)) +
        '</p></span></button>'
      );
    })
    .join('');
  el('mcMenuList').querySelectorAll('[data-pkg]').forEach(function (btn) {
    btn.onclick = function () {
      openPackage(btn.getAttribute('data-pkg'));
    };
  });
}
function renderServiceList(salon) {
  const audience = state.svcGender === 'male' ? 'men' : 'women';
  const list = (salon.services || []).filter(function (svc) {
    return svc.audience === audience;
  });
  el('mcMenuCount').textContent = list.length + ' services';
  el('mcMenuList').innerHTML = list
    .map(function (svc) {
      const on = state.selectedServiceIds.indexOf(svc.id) >= 0;
      return (
        '<div class="svc-row' +
        (on ? ' on' : '') +
        '"><button type="button" class="svc-add' +
        (on ? ' on' : '') +
        '" data-add-svc="' +
        esc(svc.id) +
        '">' +
        (on ? '✓' : '+') +
        '</button><button type="button" class="svc-body" data-svc="' +
        esc(svc.id) +
        '"><b>' +
        esc(svc.emoji + ' ' + svc.name) +
        '</b><small>' +
        esc(svc.blurb) +
        '</small><span class="price">' +
        inr(svc.price) +
        '</span></button></div>'
      );
    })
    .join('');
  el('mcMenuList').querySelectorAll('[data-add-svc]').forEach(function (btn) {
    btn.onclick = function () {
      toggleService(btn.getAttribute('data-add-svc'));
    };
  });
  el('mcMenuList').querySelectorAll('[data-svc]').forEach(function (btn) {
    btn.onclick = function () {
      openService(btn.getAttribute('data-svc'));
    };
  });
}
function toggleService(id) {
  const i = state.selectedServiceIds.indexOf(id);
  if (i >= 0) state.selectedServiceIds.splice(i, 1);
  else state.selectedServiceIds.push(id);
  renderMenu();
}
function selectedServices() {
  return selectedServicesForSalon(salonById(state.salonId));
}
function renderServiceBar() {
  const bar = el('mcSvcBar');
  const n = state.selectedServiceIds.length;
  const showBar = state.menuTab === 'services' && n > 0;
  bar.hidden = !showBar;
  if (!showBar) return;
  const total = selectedServices().reduce(function (sum, svc) {
    return sum + Math.round(+svc.price || 0);
  }, 0);
  el('mcSvcBarText').textContent = n + ' selected · ' + inr(total);
}
function openPackage(id) {
  const salon = salonById(state.salonId);
  const pkg = (salon.packages || []).filter(function (row) {
    return row.id === id;
  })[0];
  if (!pkg) return;
  state.detail = { kind: 'package', item: pkg };
  state.selectedAddons = [];
  renderDetail();
  show('mcDetail');
}
function openService(id) {
  const salon = salonById(state.salonId);
  const svc = (salon.services || []).filter(function (row) {
    return row.id === id;
  })[0];
  if (!svc) return;
  state.detail = { kind: 'service', item: svc };
  renderDetail();
  show('mcDetail');
}
function renderDetail() {
  const salon = salonById(state.salonId);
  const detail = state.detail;
  if (!salon || !detail) return;
  const item = detail.item;
  el('mcDetailTitle').textContent = detail.kind === 'package' ? 'Package' : 'Service';
  let html =
    '<div class="hero" style="background:' +
    salon.color +
    '">' +
    (detail.kind === 'package' ? '💄' : item.emoji || '✨') +
    '</div><div class="pad"><h2 style="margin:0;color:#831843">' +
    esc(item.name) +
    '</h2>';
  if (detail.kind === 'package') {
    html +=
      '<p class="meta">' +
      esc(MC_LEVEL_LABEL[item.level]) +
      ' · ' +
      esc(sectionLabel(item.section)) +
      ' · ' +
      esc(genderLabel(item.gender)) +
      '</p>';
  } else {
    html += '<p class="meta">' + esc(item.blurb || '') + '</p>';
  }
  html += '</div><div class="detail-price"><span>Price</span><b>' + priceHtml(item) + '</b>';
  if (gstLine(item.gstTreatment)) html += '<p class="gst">' + esc(gstLine(item.gstTreatment)) + '</p>';
  html += '</div>';
  if (detail.kind === 'package') {
    const count = (item.included || []).reduce(function (n, group) {
      return n + (group.items || []).length;
    }, 0);
    html += '<p class="sec">Included in package (' + count + ')</p>';
    (item.included || []).forEach(function (group) {
      html += '<div class="inc"><b>' + esc((group.emoji || '') + ' ' + group.group) + '</b><ul>';
      (group.items || []).forEach(function (label) {
        html += '<li>' + esc(label) + '</li>';
      });
      html += '</ul></div>';
    });
    html += '<p class="sec">Optional add-ons (' + (item.addons || []).length + ')</p>';
    if (!(item.addons || []).length) html += '<p class="count">No extra add-ons.</p>';
    else {
      html += '<div class="inc"><ul>';
      item.addons.forEach(function (addon) {
        html += '<li>' + esc(addon.label) + ' — ' + inr(addon.price) + '</li>';
      });
      html += '</ul></div>';
    }
    if ((item.flags || []).length) {
      html += '<p class="sec">Extra charges</p><div class="inc"><ul>';
      item.flags.forEach(function (flag) {
        html += '<li>' + esc(flag) + '</li>';
      });
      html += '</ul></div>';
    }
  }
  el('mcDetailBody').innerHTML = html;
  const customise = el('mcCustomise');
  const initiate = el('mcInitiate');
  if (detail.kind === 'package') {
    customise.hidden = false;
    customise.style.display = '';
    customise.textContent = 'Customise Requirement';
    initiate.textContent = 'Initiate Interest';
  } else {
    customise.hidden = true;
    customise.style.display = 'none';
    initiate.textContent = 'Add and send interest';
  }
}
function openInterest(mode) {
  state.interestMode = mode || 'interest';
  state.sent = false;
  renderInterest();
  show('mcInterest');
}
function renderInterest() {
  const salon = salonById(state.salonId);
  let html =
    '<div class="kv"><div><span>Studio</span><b>' +
    esc(salon ? salon.name : '') +
    '</b></div><div><span>Date</span><b>' +
    esc(formatWhen(state.date)) +
    '</b></div><div><span>Location</span><b>' +
    esc(state.location) +
    '</b></div></div>';
  if (state.detail && state.detail.kind === 'package') {
    html +=
      '<div class="kv"><div><span>' +
      esc(state.detail.item.name) +
      '</span><b>' +
      priceHtml(state.detail.item) +
      '</b></div></div>';
    if (state.interestMode === 'customise') {
      const addons = state.detail.item.addons || [];
      html += '<p class="sec">Add-ons you want</p>';
      if (!addons.length) html += '<p class="count">This package has no extra add-ons. Write the change in the note.</p>';
      addons.forEach(function (addon, index) {
        const on = state.selectedAddons.indexOf(index) >= 0;
        html +=
          '<button type="button" class="svc-row' +
          (on ? ' on' : '') +
          '" data-addon="' +
          index +
          '"><span class="svc-add' +
          (on ? ' on' : '') +
          '">' +
          (on ? '✓' : '+') +
          '</span><span class="svc-body"><b>' +
          esc(addon.label) +
          '</b><span class="price">' +
          inr(addon.price) +
          '</span></span></button>';
      });
    }
  } else {
    selectedServices().forEach(function (svc) {
      html += '<div class="kv"><div><span>' + esc(svc.name) + '</span><b>' + inr(svc.price) + '</b></div></div>';
    });
  }
  html +=
    '<textarea class="note" id="mcNote" maxlength="400" placeholder="' +
    (state.interestMode === 'customise'
      ? 'What would you like to change in this package?'
      : 'Venue, timing, or anything the studio should know') +
    '">' +
    esc(state.note) +
    '</textarea>';
  if (state.sent) html += '<div class="sent">Interest sent. The studio will contact you on Gixbee.</div>';
  el('mcInterestBody').innerHTML = html;
  el('mcInterestBody').querySelectorAll('[data-addon]').forEach(function (btn) {
    btn.onclick = function () {
      const note = el('mcNote');
      state.note = note ? note.value : state.note;
      const index = +btn.getAttribute('data-addon');
      const at = state.selectedAddons.indexOf(index);
      if (at >= 0) state.selectedAddons.splice(at, 1);
      else state.selectedAddons.push(index);
      renderInterest();
    };
  });
  el('mcSend').disabled = state.sent;
  el('mcSend').textContent = state.sent ? 'Interest sent' : 'Send Interest';
}
function bootMakeupCustomer() {
  if (!el('mcSearch')) throw new Error('Open GIXBEE-MAKEUP-CUSTOMER-FINALFLOW5.html');
  renderSearchChoices();
  syncBudgetFromInputs(false);
  syncServiceBudgetFromInputs(false);
  const minEl = el('mcBudgetMin');
  const maxEl = el('mcBudgetMax');
  if (minEl) minEl.oninput = function () { syncBudgetFromInputs(true); };
  if (maxEl) maxEl.oninput = function () { syncBudgetFromInputs(true); };
  const svcMinEl = el('mcSvcBudgetMin');
  const svcMaxEl = el('mcSvcBudgetMax');
  if (svcMinEl) svcMinEl.oninput = function () { syncServiceBudgetFromInputs(true); };
  if (svcMaxEl) svcMaxEl.oninput = function () { syncServiceBudgetFromInputs(true); };
  document.querySelectorAll('[data-offer]').forEach(function (btn) {
    btn.onclick = function () {
      const next = btn.getAttribute('data-offer');
      if (state.offerType === next) return;
      state.offerType = next;
      state.selectedServiceIds = [];
      state.eventIds = [];
      renderSearchChoices();
    };
  });
  document.querySelectorAll('[data-need]').forEach(function (btn) {
    btn.onclick = function () {
      state.need = btn.getAttribute('data-need');
      state.eventIds = [];
      renderSearchChoices();
    };
  });
  document.querySelectorAll('[data-gender]').forEach(function (btn) {
    btn.onclick = function () {
      const next = btn.getAttribute('data-gender');
      if (state.gender !== next) state.selectedServiceIds = [];
      state.gender = next;
      state.eventIds = [];
      renderSearchChoices();
    };
  });
  el('mcSearchBtn').onclick = function () {
    state.location = el('mcLocation').value.trim();
    state.date = el('mcDate').value;
    syncBudgetFromInputs(true);
    syncServiceBudgetFromInputs(true);
    if (!state.location) return toast('Enter a location');
    if (!state.date) return toast('Choose a date');
    if (state.offerType === 'services') {
      if (!state.gender) return toast('Select Women or Men');
      if (!state.selectedServiceIds.length) return toast('Select at least one service');
    } else {
      if (!state.need) return toast('Select Wedding & Related or Beauty & Grooming');
      if (!state.gender) return toast('Select Women or Men');
      if (state.need === 'wedding_related' && !state.eventIds.length) return toast('Select at least one event');
    }
    renderResults();
    show('mcResults');
  };
  el('mcResultsBack').onclick = function () { show('mcSearch'); };
  el('mcProfileBack').onclick = function () { show('mcResults'); };
  el('mcShowMenu').onclick = openMenu;
  el('mcMenuBack').onclick = function () { show('mcProfile'); };
  el('mcTabPackages').onclick = function () {
    state.menuTab = 'packages';
    renderMenu();
  };
  el('mcTabServices').onclick = function () {
    state.menuTab = 'services';
    renderMenu();
  };
  el('mcDateConfirm').onclick = openCustomerCalendar;
  el('mcCalCancel').onclick = closeCustomerCalendar;
  el('mcCalDone').onclick = applyCustomerCalendar;
  el('mcCalPrev').onclick = function () { shiftCalMonth(-1); };
  el('mcCalNext').onclick = function () { shiftCalMonth(1); };
  document.querySelectorAll('[data-menu-need]').forEach(function (btn) {
    btn.onclick = function () {
      state.menuNeed = btn.getAttribute('data-menu-need');
      renderMenu();
    };
  });
  document.querySelectorAll('[data-svc-gender]').forEach(function (btn) {
    btn.onclick = function () {
      state.svcGender = btn.getAttribute('data-svc-gender');
      renderMenu();
    };
  });
  el('mcSvcContinue').onclick = function () {
    if (!state.selectedServiceIds.length) return toast('Select a service');
    state.detail = null;
    openInterest();
  };
  el('mcDetailBack').onclick = function () { show('mcMenu'); };
  el('mcCustomise').onclick = function () {
    if (!state.detail || state.detail.kind !== 'package') return;
    state.selectedAddons = [];
    state.note = '';
    openInterest('customise');
  };
  el('mcInitiate').onclick = function () {
    if (state.detail && state.detail.kind === 'service') {
      if (state.selectedServiceIds.indexOf(state.detail.item.id) < 0) state.selectedServiceIds.push(state.detail.item.id);
      openInterest('interest');
      return;
    }
    state.selectedAddons = [];
    openInterest('interest');
  };
  el('mcInterestBack').onclick = function () {
    show(state.detail ? 'mcDetail' : 'mcMenu');
  };
  el('mcSend').onclick = function () {
    const note = el('mcNote');
    state.note = note ? note.value : '';
    state.sent = true;
    renderInterest();
    toast('Interest sent');
  };
  if (typeof console !== 'undefined' && console.info) console.info('[Gixbee makeup customer]', MC_BUILD);
}
if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', bootMakeupCustomer);
else bootMakeupCustomer();
