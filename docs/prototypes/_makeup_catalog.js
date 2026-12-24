/** Makeup & beauty package catalogue — bridal, grooming & events. */
const MAKEUP_PACKAGE_MODULE_IDS = [
  "wb01", "wb02", "wb03", "wb04", "wb05",
  "w01", "w02", "w04", "w07",
  "g01", "g02", "g03", "g04", "g05",
];

/** Bride-side wedding package modules (no religion / community split). */
const MU_BRIDE_WEDDING_MODULE_IDS = ['wb01', 'wb02', 'wb03', 'wb04', 'wb05', 'w02', 'w07'];
const MU_SHARED_WEDDING_MODULE_IDS = ['w04'];
const MU_GROOM_WEDDING_MODULE_IDS = ['w01'];

/** Map retired community / duplicate modules to the general catalogue. */
const MU_PACKAGE_MODULE_LEGACY_MAP = {
  h01: 'wb01',
  c01: 'wb01',
  m01: 'wb01',
  w06: 'wb01',
  w03: 'wb01',
  h02: 'wb02',
  c02: 'wb02',
  m02: 'wb02',
  h03: 'wb03',
  h04: 'wb04',
  c03: 'wb05',
};

/** Which package events each catalogue module applies to (India-wide owner pick list). */
const MU_MODULE_WEDDING_EVENTS = {
  wb01: ['bride_wedding', 'bride_engagement', 'bride_reception'],
  wb02: ['bride_wedding', 'bride_engagement', 'bride_reception'],
  wb03: ['bride_wedding', 'bride_engagement', 'bride_reception'],
  wb04: ['bride_engagement'],
  wb05: ['bride_reception'],
  w01: ['groom_wedding', 'groom_engagement', 'groom_reception'],
  w02: ['bride_wedding', 'bride_engagement', 'bride_reception'],
  w04: [
    'bride_wedding',
    'bride_engagement',
    'bride_reception',
    'groom_wedding',
    'groom_engagement',
    'groom_reception',
  ],
  w07: ['bride_wedding', 'bride_engagement'],
};

const MU_BRIDE_ALL = ['bride_wedding', 'bride_engagement', 'bride_reception'];
const MU_GROOM_ALL = ['groom_wedding', 'groom_engagement', 'groom_reception'];
const MU_ALL_WEDDING_CHIPS = MU_BRIDE_ALL.concat(MU_GROOM_ALL);

/**
 * Item-level event gates. Module ids alone are not enough:
 * Bridal makeup shows for wedding + engagement + reception, but
 * "Engagement makeup" must appear only when an engagement chip is on.
 */
const MU_ITEM_WEDDING_EVENTS = {
  'wb01::HD / airbrush bridal base': ['bride_wedding', 'bride_reception'],
  'wb01::Classic bridal look': ['bride_wedding', 'bride_reception'],
  'wb01::Engagement makeup': ['bride_engagement'],
  'wb01::Reception touch-up': ['bride_reception'],
  'wb01::Eye & lip focus': ['bride_wedding', 'bride_reception'],
  'wb01::Long-wear setting': MU_BRIDE_ALL,

  'wb02::Open hair with flowers': ['bride_wedding', 'bride_reception'],
  'wb02::Braid & floral': ['bride_wedding', 'bride_engagement'],
  'wb02::Bun / updo': MU_BRIDE_ALL,
  'wb02::Veil placement': ['bride_wedding'],
  'wb02::Reception hairstyle': ['bride_reception'],
  'wb02::Hair spa / deep conditioning': ['bride_wedding', 'bride_engagement'],

  'wb03::Saree drape': MU_BRIDE_ALL,
  'wb03::Mundu assist': ['bride_wedding', 'bride_reception'],
  'wb03::Pleating & pinning': MU_BRIDE_ALL,

  'wb04::Mehndi day makeup touch-up': ['bride_engagement'],
  'wb04::Light party hair & makeup': ['bride_engagement'],

  'wb05::Evening bold look': ['bride_reception'],
  'wb05::Smoky eye option': ['bride_reception'],
  'wb05::Lip / look change': ['bride_reception'],

  'w01::Facial & cleanup': MU_GROOM_ALL,
  'w01::Hair cut / styling': MU_GROOM_ALL,
  'w01::Beard groom': MU_GROOM_ALL,
  'w01::Groom makeup (light HD)': ['groom_wedding', 'groom_engagement', 'groom_reception'],
  'w01::Reception touch-up (groom)': ['groom_reception'],

  'w02::Bridal trial session': MU_BRIDE_ALL,
  'w02::Look approval photos': MU_BRIDE_ALL,
  'w02::Product allergy check': MU_BRIDE_ALL,

  'w04::Close family makeup (bride or groom side)': MU_ALL_WEDDING_CHIPS,
  'w04::Wedding party look (bridesmaids / groomsmen)': MU_ALL_WEDDING_CHIPS,

  'w07::Pre-bridal facial': ['bride_wedding', 'bride_engagement'],
  'w07::De-tan': ['bride_wedding', 'bride_engagement'],
  'w07::Glow treatment': ['bride_wedding', 'bride_engagement'],
  'w07::Hair spa (pre-bridal)': ['bride_wedding', 'bride_engagement'],
  'w07::Manicure & pedicure': ['bride_wedding', 'bride_engagement'],
};

function muItemWeddingEventKey(moduleId, name) {
  return String(moduleId || '') + '::' + String(name || '');
}
const MAKEUP_PKG_LEVELS = ['Basic', 'Standard', 'Premium'];
const MAKEUP_PKG_LEVEL_HINTS = {
  Basic: 'Essential bridal or event look',
  Standard: 'Full makeup with hair & drape',
  Premium: 'Artist-led HD / airbrush with trial',
};
const MAKEUP_EVENT_CATEGORIES = [
  { id: 'wedding', label: 'Wedding & Related', hint: 'Bride / groom — wedding, engagement, reception' },
  { id: 'beauty', label: 'Beauty & Grooming', hint: 'Hair, skin, men\'s grooming, waxing & nails, party makeup' },
];
const MAKEUP_WEDDING_EVENT_CHIPS = [
  { id: 'bride_wedding', label: 'Bride — Wedding', short: 'Bride Wedding', role: 'bride' },
  { id: 'groom_wedding', label: 'Groom — Wedding', short: 'Groom Wedding', role: 'groom' },
  { id: 'bride_engagement', label: 'Bride — Engagement', short: 'Bride Engagement', role: 'bride' },
  { id: 'groom_engagement', label: 'Groom — Engagement', short: 'Groom Engagement', role: 'groom' },
  { id: 'bride_reception', label: 'Bride — Reception', short: 'Bride Reception', role: 'bride' },
  { id: 'groom_reception', label: 'Groom — Reception', short: 'Groom Reception', role: 'groom' },
];
const MAKEUP_EVENT_TYPES = { wedding: ['Wedding & related'], beauty: ['Beauty & grooming'] };
const MAKEUP_TRADITIONS = ['Hindu', 'Muslim', 'Christian', 'Others'];
const MAKEUP_BEAUTY_SERVICE_TYPES = [
  { id: 'hair', label: 'Hair care' },
  { id: 'facial', label: 'Skin & facial' },
  { id: 'mens_grooming', label: "Men's grooming" },
  { id: 'body', label: 'Waxing & nails' },
  { id: 'party', label: 'Party makeup' },
];
const MU_BEAUTY_SERVICE_LEGACY_MAP = {
  haircut: 'hair',
  other: 'body',
};
/** @deprecated use MAKEUP_BEAUTY_SERVICE_TYPES — kept for older stored drafts */
const MAKEUP_OTHER_FUNCTION_TYPES = MAKEUP_BEAUTY_SERVICE_TYPES;
const MAKEUP_STYLES = ['Traditional','HD / Airbrush','Natural','Glam','Minimal','Theme Based','Custom'];
const MAKEUP_CEREMONY_SETUP = ['Home Bridal','Salon Session','On-location Wedding','Church / Venue','Engagement','Reception','Custom'];
const MAKEUP_UNITS = ['Per Bride','Per Event','Per Person','Per Session','Per Hour','Custom Quotation'];
const MAKEUP_GST = ['Included','Additional','Not Applicable'];

const MAKEUP_CATALOG_DEFS = [
  {
    id: 'wb01',
    name: 'Bridal makeup',
    emoji: '💄',
    scope: 'common',
    traditions: [],
    functionTypes: [],
    items: [
      'HD / airbrush bridal base',
      'Classic bridal look',
      'Engagement makeup',
      'Reception touch-up',
      'Eye & lip focus',
      'Long-wear setting',
    ],
  },
  {
    id: 'wb02',
    name: 'Hair styling',
    emoji: '💇‍♀️',
    scope: 'common',
    traditions: [],
    functionTypes: [],
    items: [
      'Open hair with flowers',
      'Braid & floral',
      'Bun / updo',
      'Veil placement',
      'Reception hairstyle',
      'Hair spa / deep conditioning',
    ],
  },
  {
    id: 'wb03',
    name: 'Saree & outfit draping',
    emoji: '🥻',
    scope: 'common',
    traditions: [],
    functionTypes: [],
    items: ['Saree drape', 'Mundu assist', 'Pleating & pinning'],
  },
  {
    id: 'wb04',
    name: 'Mehendi & pre-event look',
    emoji: '🌺',
    scope: 'common',
    traditions: [],
    functionTypes: [],
    items: ['Mehndi day makeup touch-up', 'Light party hair & makeup'],
  },
  {
    id: 'wb05',
    name: 'Reception glam',
    emoji: '✨',
    scope: 'common',
    traditions: [],
    functionTypes: [],
    items: ['Evening bold look', 'Smoky eye option', 'Lip / look change'],
  },
  {
    "id": "w01",
    "name": "Groom Grooming",
    "emoji": "\ud83e\udd35",
    "scope": "common",
    "traditions": [],
    "functionTypes": [],
    "items": [
      "Facial & cleanup",
      "Hair cut / styling",
      "Beard groom",
      "Groom makeup (light HD)",
      "Reception touch-up (groom)"
    ]
  },
  {
    "id": "w02",
    "name": "Pre-Wedding Trial",
    "emoji": "\ud83e\ude9e",
    "scope": "common",
    "traditions": [],
    "functionTypes": [],
    "items": ["Bridal trial session", "Look approval photos", "Product allergy check"]
  },
  {
    id: 'w04',
    name: 'Family & wedding party',
    emoji: '👨‍👩‍👧‍👦',
    scope: 'common',
    traditions: [],
    functionTypes: [],
    items: [
      'Close family makeup (bride or groom side)',
      'Wedding party look (bridesmaids / groomsmen)',
    ],
  },
  {
    "id": "g01",
    "name": "Skin & facial",
    "emoji": "\u2728",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["facial"],
    "items": ["Classic facial", "De-tan / clean-up", "Glow treatment", "Face cleanup"]
  },
  {
    "id": "g02",
    "name": "Hair care",
    "emoji": "\ud83d\udc87\u200d\u2640\ufe0f",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["hair"],
    "items": ["Haircut & blow dry", "Hair styling", "Colour / highlights", "Spa hair treatment", "Event updo"]
  },
  {
    "id": "g03",
    "name": "Men's grooming",
    "emoji": "\ud83e\udd35",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["mens_grooming"],
    "items": ["Haircut & beard", "Cleanup / facial for men", "Hair colour", "Head massage"]
  },
  {
    "id": "g04",
    "name": "Party makeup",
    "emoji": "\ud83c\udf89",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["party"],
    "items": ["Party HD makeup", "Hair styling", "Saree drape assist", "Kids light makeup"]
  },
  {
    "id": "g05",
    "name": "Waxing & nails",
    "emoji": "\ud83d\udc85",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["body"],
    "items": ["Threading", "Waxing", "Manicure", "Pedicure"]
  },
  {
    "id": "o01",
    "name": "Birthday / Party Makeup",
    "emoji": "\ud83c\udf82",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["party", "birthday"],
    "items": ["Party glam", "Hair styling", "Kids party light makeup"]
  },
  {
    "id": "o02",
    "name": "Baptism / Christening",
    "emoji": "\ud83d\udd4a\ufe0f",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["baptism"],
    "items": ["Soft family makeup", "Mother & child", "Light hair"]
  },
  {
    "id": "o03",
    "name": "Housewarming Look",
    "emoji": "\ud83c\udfe0",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["housewarming"],
    "items": ["Traditional saree makeup", "Hair flowers", "Quick service"]
  },
  {
    "id": "o04",
    "name": "Corporate Grooming",
    "emoji": "\ud83d\udcbc",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["corporate"],
    "items": ["Executive grooming", "Hair styling", "On-site touch-up"]
  },
  {
    "id": "o05",
    "name": "Other Function Makeup",
    "emoji": "\ud83c\udf89",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["other", "all"],
    "items": ["Custom event makeup", "Hair & drape", "Theme look"]
  },

  {
    id: 'w07',
    name: 'Pre-bridal care',
    emoji: '✨',
    scope: 'common',
    traditions: [],
    functionTypes: [],
    items: ['Pre-bridal facial', 'De-tan', 'Glow treatment', 'Hair spa (pre-bridal)', 'Manicure & pedicure'],
  },
];

function muTraditionKey(tag) {
  return String(tag || '')
    .toLowerCase()
    .replace(/[^a-z]/g, '');
}

function muHasOthersTradition(tags) {
  return (tags || []).some(function (t) {
    return muTraditionKey(t) === 'others';
  });
}

function muFormatTraditionTags(tags, otherText) {
  const other = (otherText || '').trim();
  return (tags || [])
    .map(function (t) {
      if (muTraditionKey(t) === 'others' && other) return other;
      return t;
    })
    .join(', ');
}

function muPrimaryCommunityKey(ctx) {
  const comm = (ctx && ctx.traditionTags) || [];
  if (!comm.length) return '';
  return muTraditionKey(comm[0]);
}

function inferMakeupItemScopes(name) {
  const pkgScopes = ['wedding', 'beauty'];
  const traditionScopes = ['hindu', 'muslim', 'christian', 'others'];
  return { pkgScopes: pkgScopes, traditionScopes: traditionScopes };
}

/** Short customer-facing line under each catalogue item in the owner picker. */
function muCatalogItemBlurb(name) {
  const raw = String(name || '').trim();
  const key = raw.toLowerCase();
  const EXACT = {
    'hd / airbrush bridal base':
      'Long-wear HD or airbrush base for the wedding day — camera-ready through the ceremony and photos.',
    'classic bridal look':
      'Full bridal makeup for the wedding day, finished for photos and the main ceremony.',
    'engagement makeup':
      'Lighter engagement or ring-ceremony makeup. Shows only when Bride — Engagement is selected.',
    'reception touch-up':
      'Refresh makeup between the ceremony and reception so the look stays camera-ready.',
    'eye & lip focus':
      'Detailed eye and lip work so the bridal look photographs well from close-up.',
    'long-wear setting':
      'Setting spray and lock-in so makeup holds through heat, tears, and a long event.',
    'open hair with flowers':
      'Open bridal hair with fresh flowers — wedding day or reception styling.',
    'braid & floral':
      'Braided hair finished with florals, popular for wedding and engagement looks.',
    'bun / updo':
      'Neat bun or updo that stays secure through the function and photos.',
    'veil placement':
      'Veil fitted and pinned for the wedding ceremony. Shows only when Bride — Wedding is selected.',
    'reception hairstyle':
      'Evening restyle or updo for reception lighting and photos.',
    'hair spa / deep conditioning':
      'Pre-event hair spa so bridal hair looks smoother on the function day.',
    'saree drape':
      'Saree draping with neat pleats and pins that stay in place through the event.',
    'mundu assist':
      'Help draping and securing mundu for the wedding or reception look.',
    'pleating & pinning':
      'Final pleats and pins so the drape holds while sitting, walking, and photos.',
    'mehndi day makeup touch-up':
      'Light makeup for mehndi or the engagement-day function. Engagement events only.',
    'light party hair & makeup':
      'Soft hair and makeup for mehndi / engagement — lighter than the wedding look.',
    'evening bold look':
      'Stronger reception makeup that holds under evening lights and photos.',
    'smoky eye option':
      'Optional smoky eye for reception glam.',
    'lip / look change':
      'Lip colour or look change when the bride moves from ceremony to reception.',
    'facial & cleanup':
      'Groom cleanup and facial so the skin looks even for photos.',
    'hair cut / styling':
      'Haircut or wedding-day styling for the groom.',
    'beard groom':
      'Beard trim, shape, and finish for the groom’s event look.',
    'groom makeup (light hd)':
      'Light HD makeup so the groom photographs well without a heavy look.',
    'reception touch-up (groom)':
      'Quick groom refresh before reception photos. Reception events only.',
    'bridal trial session':
      'Trial sitting to lock the look, shades, and timing before the event.',
    'look approval photos':
      'Photos of the trial look so the bride can approve before the event day.',
    'product allergy check':
      'Patch test on request if the bride has sensitive skin or product concerns.',
    'close family makeup (bride or groom side)':
      'Makeup or grooming for close family members.',
    'wedding party look (bridesmaids / groomsmen)':
      'Look for the wedding party — bridesmaids, groomsmen, or friends.',
    'pre-bridal facial':
      'Facial in the weeks before the wedding or engagement for a smoother base.',
    'de-tan':
      'De-tan so the wedding or engagement look sits evenly on face and neck.',
    'glow treatment':
      'Skin glow treatment before the function so makeup sits better on photos.',
    'hair spa (pre-bridal)':
      'Pre-bridal hair spa for softer, healthier hair on the event day.',
    'manicure & pedicure':
      'Hands and feet grooming before the wedding or engagement.',
    'classic facial': 'Salon facial for glow and hydration.',
    'de-tan / clean-up': 'De-tan or cleanup for even skin tone.',
    'pre-bridal skin prep': 'Skin prep sessions before the wedding.',
    'haircut & blow dry': 'Cut with blow dry finish.',
    'colour / highlights': 'Hair colour or highlight service.',
    'spa hair treatment': 'Deep conditioning or spa hair care.',
    'event updo': 'Styled updo for parties or functions.',
    'haircut & beard': "Men's haircut and beard grooming.",
    'cleanup / facial for men': "Men's cleanup or express facial.",
    'hair colour': 'Hair colour service for men or women.',
    'head massage': 'Relaxing head massage add-on.',
    'party hd makeup': 'HD makeup for parties and celebrations.',
    'hair styling': 'Blow dry, curls, or bun styling.',
    'saree drape assist': 'Help draping saree for the event.',
    'kids light makeup': 'Very light makeup for children if needed.',
    'threading': 'Eyebrow and facial threading.',
    'waxing': 'Face or body waxing as offered in this package.',
    'manicure': 'Hand and nail care.',
    'pedicure': 'Foot and nail care.',
    'face cleanup': 'Quick cleanup for fresh, even skin.',
    'threading / waxing bundle': 'Threading or waxing as a bundle.',
    'custom salon package': 'Describe your custom salon offer in notes.',
    'party glam': 'Full party makeup with lashes and setting.',
    'kids party light makeup': 'Minimal makeup suitable for kids.',
  };
  if (EXACT[key]) return EXACT[key];
  const n = key;
  if (/makeup|hd|airbrush|glam|lip|eye|base/.test(n)) {
    return 'Makeup service you can include in this package or sell as an add-on.';
  }
  if (/hair|curl|updo|braid|bun|blow|colour|highlight/.test(n)) {
    return 'Hair styling or hair-care service for this package.';
  }
  if (/saree|drape|mundu|pleat|veil/.test(n)) {
    return 'Draping or veil help on the event day.';
  }
  if (/facial|cleanup|de-tan|glow|skin|threading|wax|manicure|pedicure|massage/.test(n)) {
    return 'Skin or salon grooming for this package.';
  }
  if (/groom|beard|haircut|men/.test(n)) {
    return 'Grooming for the groom or men’s event look.';
  }
  if (/trial|allergy|patch/.test(n)) {
    return 'Pre-event trial or safety check.';
  }
  if (/family|bridesmaid|groomsmen|party/.test(n)) {
    return 'Per-person look — set how many people when you configure this item.';
  }
  return 'Include in the package price, or offer as a paid add-on.';
}

function muNormalizePackageCategory(cat) {
  const c = String(cat || 'wedding').toLowerCase();
  if (c === 'other') return 'beauty';
  return c;
}

function muWeddingEventChipMeta(id) {
  return MAKEUP_WEDDING_EVENT_CHIPS.filter(function (x) {
    return x.id === id;
  })[0];
}

function muWeddingEventChipLabel(id, useShort) {
  const hit = muWeddingEventChipMeta(id);
  if (!hit) return id || '';
  return useShort ? hit.short || hit.label : hit.label;
}

function muNormalizeWeddingEventChips(d) {
  const raw = (d && d.weddingEventChips) || [];
  const out = [];
  raw.forEach(function (id) {
    if (muWeddingEventChipMeta(id) && out.indexOf(id) < 0) out.push(id);
  });
  return out;
}

/** Inferred from how many events the owner selects (not a separate wizard step). */
function muSyncPackageKindFromChips(d) {
  if (!d) return;
  const n = muNormalizeWeddingEventChips(d).length;
  d.packageKind = n > 1 ? 'combination' : 'single';
}

function muAllWeddingEventIds() {
  return MAKEUP_WEDDING_EVENT_CHIPS.map(function (c) {
    return c.id;
  });
}

function muIntersectWeddingEvents(selected, allowed) {
  const sel = selected || [];
  const allow = allowed || [];
  if (!sel.length || !allow.length) return false;
  let i;
  for (i = 0; i < sel.length; i++) {
    if (allow.indexOf(sel[i]) >= 0) return true;
  }
  return false;
}

function inferMuItemWeddingEvents(name, moduleId, moduleEvents) {
  const mapped = MU_ITEM_WEDDING_EVENTS[muItemWeddingEventKey(moduleId, name)];
  if (mapped && mapped.length) return mapped.slice();
  const base = (moduleEvents && moduleEvents.length ? moduleEvents : MU_MODULE_WEDDING_EVENTS[moduleId] || []).slice();
  if (base.length) return base;
  return muAllWeddingEventIds();
}

function muModuleWeddingEvents(mod) {
  if (!mod) return [];
  return mod.weddingEvents && mod.weddingEvents.length
    ? mod.weddingEvents
    : MU_MODULE_WEDDING_EVENTS[mod.id] || [];
}

function muCatalogItemWeddingEvents(item, mod) {
  if (item && item.weddingEvents && item.weddingEvents.length) return item.weddingEvents;
  const modEv = muModuleWeddingEvents(mod);
  return inferMuItemWeddingEvents(item ? item.name : '', mod ? mod.id : '', modEv);
}

function muCatalogItemMatchesWeddingEvents(item, mod, ctx) {
  const cat = (ctx && ctx.packageCategory) || 'wedding';
  if (cat !== 'wedding') return true;
  const chips = (ctx && ctx.weddingEventChips) || [];
  if (!chips.length) return true;
  return muIntersectWeddingEvents(chips, muCatalogItemWeddingEvents(item, mod));
}

function muModuleMatchesWeddingEvents(mod, ctx) {
  const cat = (ctx && ctx.packageCategory) || 'wedding';
  if (cat !== 'wedding') return true;
  const chips = (ctx && ctx.weddingEventChips) || [];
  if (!chips.length) return true;
  return muIntersectWeddingEvents(chips, muModuleWeddingEvents(mod));
}

function muPackageHasBrideEvents(chips) {
  return (chips || []).some(function (id) {
    const m = muWeddingEventChipMeta(id);
    return m && m.role === 'bride';
  });
}

function muPackageHasGroomEvents(chips) {
  return (chips || []).some(function (id) {
    const m = muWeddingEventChipMeta(id);
    return m && m.role === 'groom';
  });
}

/** Drop catalogue picks that no longer match the events chosen on step 2. */
function muPrunePackageItemsForWeddingEvents(draft, isCustom) {
  const d = draft || {};
  if (muNormalizePackageCategory(d.packageCategory) !== 'wedding') return 0;
  const ctx = muCatalogContextFromDraft(d);
  const chips = ctx.weddingEventChips || [];
  if (!chips.length) return 0;
  const items = d.items || [];
  let removed = 0;
  d.items = items.filter(function (it) {
    if (typeof isCustom === 'function' && isCustom(it)) return true;
    const mod = typeof findMakeupModule === 'function' ? findMakeupModule(it.moduleId) : null;
    if (!mod) return true;
    if (!muModuleMatchesWeddingEvents(mod, ctx)) {
      removed++;
      return false;
    }
    const catRow = (mod.items || []).find(function (row) {
      return row.id === it.catalogueId;
    });
    if (catRow && !muCatalogItemMatchesWeddingEvents(catRow, mod, ctx)) {
      removed++;
      return false;
    }
    return true;
  });
  return removed;
}

function muPkgNeedsWeddingCommunity(d) {
  return muNormalizeWeddingEventChips(d).some(function (id) {
    const hit = muWeddingEventChipMeta(id);
    return hit && hit.role === 'bride';
  });
}

function muBeautyServiceMeta(id) {
  const key = String(id || '').toLowerCase();
  return MAKEUP_BEAUTY_SERVICE_TYPES.filter(function (t) {
    return t.id === key;
  })[0];
}

function muNormalizeBeautyServiceKey(id) {
  const key = String(id || '').toLowerCase();
  if (MU_BEAUTY_SERVICE_LEGACY_MAP[key]) return MU_BEAUTY_SERVICE_LEGACY_MAP[key];
  if (muBeautyServiceMeta(key)) return key;
  return '';
}

function muBeautyServiceKey(d) {
  if (!d) return '';
  return muNormalizeBeautyServiceKey(d.beautyServiceType || d.otherFunctionType || '');
}

function muBeautyServiceSummary(d) {
  if (!d || muNormalizePackageCategory(d.packageCategory) !== 'beauty') return '';
  const hit = muBeautyServiceMeta(muBeautyServiceKey(d));
  return hit ? hit.label : '';
}

function muOtherFunctionKey(ctx) {
  return String((ctx && ctx.otherFunctionType) || '').toLowerCase();
}

function muCatalogContextFromDraft(draft) {
  const d = draft || {};
  const cat = muNormalizePackageCategory(d.packageCategory);
  return {
    packageCategory: cat,
    traditionTags: [],
    otherFunctionType: cat === 'beauty' ? muBeautyServiceKey(d) : muNormalizeBeautyServiceKey(d.otherFunctionType) || d.otherFunctionType || '',
    weddingEventChips: muNormalizeWeddingEventChips(d),
  };
}

function muShouldSuppressCommonModule(mod, ctx) {
  const pkgCat = ctx.packageCategory || 'wedding';
  if ((mod.moduleScope || 'common') !== 'common') return false;
  const key = muPrimaryCommunityKey(ctx);
  if (mod.id === 'w05' && pkgCat === 'wedding' && (key === 'christian' || key === 'muslim')) {
    return true;
  }
  return false;
}

function muShouldSuppressFunctionModule(mod, ctx) {
  if ((mod.moduleScope || 'common') !== 'function') return false;
  const ft = muOtherFunctionKey(ctx);
  if (mod.id === 'o01' && (ft === 'corporate' || ft === 'party')) return true;
  if (mod.id === 'o05' && ft === 'other') return true;
  return false;
}

function muModuleVisibleForPackage(mod, ctx) {
  if (!mod || !ctx) return true;
  const pkgCat = ctx.packageCategory || 'wedding';
  const scope = mod.moduleScope || 'common';
  if (scope === 'common') {
    if (pkgCat !== 'wedding') return false;
    if (muShouldSuppressCommonModule(mod, ctx)) return false;
    if (!muModuleMatchesWeddingEvents(mod, ctx)) return false;
    return true;
  }
  if (scope === 'function') {
    if (pkgCat !== 'beauty') return false;
    if (muShouldSuppressFunctionModule(mod, ctx)) return false;
    const ft = muNormalizeBeautyServiceKey(muOtherFunctionKey(ctx)) || muOtherFunctionKey(ctx);
    if (!ft) return false;
    const types = mod.functionTypes || [];
    if (!types.length) return false;
    return types.indexOf(ft) >= 0;
  }
  if (pkgCat !== 'wedding') return false;
  const gates = mod.moduleTraditions || [];
  if (!gates.length) return false;
  const key = muPrimaryCommunityKey(ctx);
  if (!key) return true;
  if (key === 'others') return false;
  if (gates.indexOf(key) < 0) return false;
  return muModuleMatchesWeddingEvents(mod, ctx);
}

function muCatalogContextForOwnerPick(draft) {
  return Object.assign({}, muCatalogContextFromDraft(draft), { ownerPick: true });
}

function muItemVisibleForPackage(item, ctx) {
  if (ctx && ctx.showAll) return true;
  const scopes = {
    pkgScopes: item.pkgScopes || inferMakeupItemScopes(item.name).pkgScopes,
    traditionScopes: item.traditionScopes || inferMakeupItemScopes(item.name).traditionScopes,
  };
  const cat = ctx.packageCategory || 'wedding';
  const pkgOk =
    scopes.pkgScopes.indexOf('all') >= 0 ||
    scopes.pkgScopes.indexOf(cat) >= 0 ||
    (cat === 'beauty' && scopes.pkgScopes.indexOf('other') >= 0) ||
    (scopes.pkgScopes.indexOf('wedding') >= 0 &&
      (scopes.pkgScopes.indexOf('beauty') >= 0 || scopes.pkgScopes.indexOf('other') >= 0));
  if (!pkgOk) return false;
  if (ctx && ctx.ownerPick) return true;
  const comm = ctx.traditionTags || [];
  if (!comm.length) return true;
  const key = muTraditionKey(comm[0]);
  return scopes.traditionScopes.indexOf('all') >= 0 || scopes.traditionScopes.indexOf(key) >= 0;
}

function muFilteredModuleItems(mod, ctx, searchQ) {
  const q = (searchQ || '').trim().toLowerCase();
  return (mod.items || []).filter(function (it) {
    if (!muItemVisibleForPackage(it, ctx)) return false;
    if (!muCatalogItemMatchesWeddingEvents(it, mod, ctx)) return false;
    if (q && it.name.toLowerCase().indexOf(q) < 0) return false;
    return true;
  });
}

function muModulesForPackage(ctx, searchQ) {
  const q = (searchQ || '').trim().toLowerCase();
  const pkgOnly = ctx && ctx.ownerPick;
  const allowIds = typeof MAKEUP_PACKAGE_MODULE_IDS !== 'undefined' ? MAKEUP_PACKAGE_MODULE_IDS : null;
  return MAKEUP_MODULES.map(function (m) {
    if (pkgOnly && allowIds && allowIds.indexOf(m.id) < 0) return null;
    if (pkgOnly && !muModuleVisibleForPackage(m, ctx)) return null;
    const nameHit = q && m.name.toLowerCase().indexOf(q) >= 0;
    const visible = muFilteredModuleItems(m, ctx, nameHit ? '' : q);
    return { mod: m, visibleCount: visible.length, items: visible };
  }).filter(function (row) {
    return row && row.visibleCount > 0;
  });
}

function muModulesGroupedForPackage(ctx, searchQ) {
  const rows = muModulesForPackage(ctx, searchQ);
  const community = [];
  const common = [];
  const fn = [];
  rows.forEach(function (row) {
    const scope = row.mod.moduleScope || 'common';
    if (scope === 'community') community.push(row);
    else if (scope === 'function') fn.push(row);
    else common.push(row);
  });
  return { community: community, common: common, function: fn, all: rows };
}

function muPackageCatalogSummary(ctx) {
  const cat = MAKEUP_EVENT_CATEGORIES.filter(function (c) {
    return c.id === (ctx.packageCategory || 'wedding');
  })[0];
  const comm = (ctx.traditionTags || []).join(', ');
  const rows = muModulesForPackage(ctx, '');
  let itemCount = 0;
  rows.forEach(function (r) {
    itemCount += r.visibleCount;
  });
  return {
    categories: rows.length,
    items: itemCount,
    label: (cat ? cat.label : 'Package') + (comm ? ' · ' + comm : ''),
  };
}

function buildMakeupModules() {
  return MAKEUP_CATALOG_DEFS.map(function (m, idx) {
    const modEvents = m.weddingEvents || MU_MODULE_WEDDING_EVENTS[m.id] || [];
    const items = (m.items || []).map(function (name) {
      const scopes = inferMakeupItemScopes(name);
      const weddingEvents = inferMuItemWeddingEvents(name, m.id, modEvents);
      return {
        id: m.id + '::' + String(name).toLowerCase().replace(/[^a-z0-9]+/g, '-').slice(0, 48),
        name: name,
        blurb: muCatalogItemBlurb(name),
        pkgScopes: scopes.pkgScopes,
        traditionScopes: scopes.traditionScopes,
        weddingEvents: weddingEvents,
      };
    });
    return {
      id: m.id,
      num: idx + 1,
      name: m.name,
      emoji: m.emoji,
      moduleScope: m.scope || 'common',
      moduleTraditions: m.traditions || [],
      functionTypes: m.functionTypes || [],
      weddingEvents: modEvents,
      items: items,
    };
  });
}
const MAKEUP_MODULES = buildMakeupModules();

function normalizePackageModuleId(moduleId) {
  const key = moduleId || '';
  return MU_PACKAGE_MODULE_LEGACY_MAP[key] || key;
}

function muMigratePackageCatalogItemIds(items) {
  if (!items || !items.length) return;
  let i;
  for (i = items.length - 1; i >= 0; i--) {
    const it = items[i];
    if (!it) continue;
    const nm = (it.name || it.customName || '').toLowerCase();
    if (nm.indexOf('extra guest beyond') >= 0) {
      items.splice(i, 1);
      continue;
    }
    if (it.moduleId) it.moduleId = normalizePackageModuleId(it.moduleId);
  }
}

function findMakeupModule(moduleId) {
  const id = normalizePackageModuleId(moduleId);
  return MAKEUP_MODULES.find(function (m) {
    return m.id === id;
  });
}

/** Standalone salon services — Women and Men lists with a short description. */
const MAKEUP_INDIVIDUAL_SERVICE_DEFS = [
  {
    id: 'ind_w_haircut',
    name: 'Haircut or trim',
    blurb: 'Basic shaping, layering, or split-end cleanup.',
    emoji: '💇‍♀️',
    audience: 'women',
    suggestedPrice: 500,
  },
  {
    id: 'ind_w_wash',
    name: 'Hair wash and blow-dry',
    blurb: 'Shampoo, conditioning, and simple heat styling.',
    emoji: '💨',
    audience: 'women',
    suggestedPrice: 500,
  },
  {
    id: 'ind_w_spa',
    name: 'Hair spa',
    blurb: 'Deep-conditioning mask and steam for dry or frizzy hair.',
    emoji: '🧴',
    audience: 'women',
    suggestedPrice: 1100,
  },
  {
    id: 'ind_w_colour',
    name: 'Hair colouring or root touch-up',
    blurb: 'Grey coverage or a single-tone global colour.',
    emoji: '🎨',
    audience: 'women',
    suggestedPrice: 1200,
  },
  {
    id: 'ind_w_threading',
    name: 'Eyebrow or upper-lip threading',
    blurb: 'Quick hair removal and brow shaping.',
    emoji: '🪷',
    audience: 'women',
    suggestedPrice: 50,
  },
  {
    id: 'ind_w_facial',
    name: 'Facial or cleanup',
    blurb: 'Deep cleansing, exfoliation, and glow mask for the face.',
    emoji: '✨',
    audience: 'women',
    suggestedPrice: 600,
  },
  {
    id: 'ind_w_detan',
    name: 'Bleach or de-tan (face and neck)',
    blurb: 'Quick brightening treatment for sun tan.',
    emoji: '🌿',
    audience: 'women',
    suggestedPrice: 500,
  },
  {
    id: 'ind_w_wax',
    name: 'Waxing (single zone)',
    blurb: 'Underarms, half/full arms, or half/full legs.',
    emoji: '🕯️',
    audience: 'women',
    suggestedPrice: 250,
  },
  {
    id: 'ind_w_mani',
    name: 'Manicure or pedicure',
    blurb: 'Nail shaping, cuticle care, scrub, and polish.',
    emoji: '💅',
    audience: 'women',
    suggestedPrice: 900,
  },
  {
    id: 'ind_w_massage',
    name: 'Head massage (oil champi)',
    blurb: 'Standalone scalp massage with warm oil.',
    emoji: '💆',
    audience: 'women',
    suggestedPrice: 500,
  },
  {
    id: 'ind_m_haircut',
    name: 'Haircut',
    blurb: 'Scissor cut, fade, or regular trim.',
    emoji: '💇‍♂️',
    audience: 'men',
    suggestedPrice: 300,
  },
  {
    id: 'ind_m_beard',
    name: 'Beard trim or shaping',
    blurb: 'Line-up, fading, or length cleanup.',
    emoji: '✂️',
    audience: 'men',
    suggestedPrice: 180,
  },
  {
    id: 'ind_m_shave',
    name: 'Clean shave',
    blurb: 'Traditional razor shave with hot towel and aftershave.',
    emoji: '🪒',
    audience: 'men',
    suggestedPrice: 150,
  },
  {
    id: 'ind_m_wash',
    name: 'Hair wash and styling',
    blurb: 'Shampoo, blow-dry, and gel or wax set.',
    emoji: '💈',
    audience: 'men',
    suggestedPrice: 350,
  },
  {
    id: 'ind_m_colour',
    name: 'Hair or beard colouring',
    blurb: 'Grey coverage or natural black/brown dye.',
    emoji: '🎨',
    audience: 'men',
    suggestedPrice: 500,
  },
  {
    id: 'ind_m_spa',
    name: 'Hair spa',
    blurb: 'Scalp cleansing and conditioning treatment.',
    emoji: '🧴',
    audience: 'men',
    suggestedPrice: 850,
  },
  {
    id: 'ind_m_facial',
    name: 'Facial or cleanup',
    blurb: 'Oil control, blackhead removal, and basic hydration.',
    emoji: '🧖‍♂️',
    audience: 'men',
    suggestedPrice: 600,
  },
  {
    id: 'ind_m_detan',
    name: 'De-tan (face and neck)',
    blurb: 'Tan removal pack after sun exposure.',
    emoji: '🌿',
    audience: 'men',
    suggestedPrice: 500,
  },
  {
    id: 'ind_m_massage',
    name: 'Head massage (oil champi)',
    blurb: 'Relaxing oil massage for scalp and shoulders.',
    emoji: '💆',
    audience: 'men',
    suggestedPrice: 400,
  },
  {
    id: 'ind_m_mani',
    name: 'Manicure or pedicure',
    blurb: 'Basic nail trim, buffing, and heel/hand cleanup.',
    emoji: '💅',
    audience: 'men',
    suggestedPrice: 800,
  },
];

/** Older saved services keep their original names if they are not on the new list. */
const MAKEUP_INDIVIDUAL_LEGACY_DEFS = [
  { id: 'ind_party_makeup', name: 'Party makeup', emoji: '💄', audience: 'women', blurb: '' },
  { id: 'ind_bridal_makeup', name: 'Bridal makeup', emoji: '👰', audience: 'women', blurb: '' },
  { id: 'ind_saree_draping', name: 'Saree draping', emoji: '🥻', audience: 'women', blurb: '' },
  { id: 'ind_mehendi', name: 'Mehendi', emoji: '🌺', audience: 'women', blurb: '' },
  { id: 'ind_hair_treatment', name: 'Hair treatment', emoji: '💫', audience: 'women', blurb: '' },
  { id: 'ind_body_massage', name: 'Body massage', emoji: '🛀', audience: 'unisex', blurb: '' },
  { id: 'ind_mens_grooming', name: "Men's grooming", emoji: '🧔', audience: 'men', blurb: '' },
];

const MU_INDIVIDUAL_LEGACY_CATEGORY_MAP = {
  ind_facial: 'ind_w_facial',
  ind_detan: 'ind_w_detan',
  ind_haircut_w: 'ind_w_haircut',
  ind_hair_styling: 'ind_w_wash',
  ind_hair_colour: 'ind_w_colour',
  ind_hair_spa: 'ind_w_spa',
  ind_threading: 'ind_w_threading',
  ind_manicure: 'ind_w_mani',
  ind_head_massage: 'ind_w_massage',
  ind_haircut_m: 'ind_m_haircut',
  ind_beard: 'ind_m_beard',
  ind_shave: 'ind_m_shave',
  ind_mens_facial: 'ind_m_facial',
  w06: 'ind_bridal_makeup',
  o01: 'ind_party_makeup',
  w01: 'ind_m_haircut',
  w03: 'ind_party_makeup',
  o03: 'ind_party_makeup',
  w04: 'ind_party_makeup',
  w11: 'ind_w_wash',
  w08: 'ind_bridal_makeup',
  g01: 'ind_w_facial',
  g02: 'ind_w_haircut',
  g03: 'ind_m_haircut',
};

function findIndividualServiceDef(id) {
  const key = id || '';
  const direct = MAKEUP_INDIVIDUAL_SERVICE_DEFS.filter(function (d) {
    return d.id === key;
  })[0];
  if (direct) return direct;
  const legacy = MAKEUP_INDIVIDUAL_LEGACY_DEFS.filter(function (d) {
    return d.id === key;
  })[0];
  if (legacy) return legacy;
  const mapped = MU_INDIVIDUAL_LEGACY_CATEGORY_MAP[key];
  if (mapped) return findIndividualServiceDef(mapped);
  return null;
}

function muIndividualServiceIsCurrent(id) {
  return MAKEUP_INDIVIDUAL_SERVICE_DEFS.some(function (d) {
    return d.id === id;
  });
}

function muIndividualServiceDefs(searchQ) {
  const q = (searchQ || '').trim().toLowerCase();
  return MAKEUP_INDIVIDUAL_SERVICE_DEFS.filter(function (d) {
    if (!q) return true;
    const hay = (d.name + ' ' + (d.blurb || '')).toLowerCase();
    return hay.indexOf(q) >= 0;
  });
}

/** @deprecated use muIndividualServiceDefs */
function muIndividualServiceModules(searchQ) {
  return muIndividualServiceDefs(searchQ).map(function (d) {
    return { id: d.id, name: d.name, emoji: d.emoji, audience: d.audience };
  });
}

function muIndividualServiceSubtitle() {
  return '';
}

function muNormalizeIndividualCategoryId(id) {
  const mapped = MU_INDIVIDUAL_LEGACY_CATEGORY_MAP[id];
  const key = mapped || id;
  if (muIndividualServiceIsCurrent(key)) return key;
  const def = findIndividualServiceDef(key);
  if (def) return def.id;
  return MAKEUP_INDIVIDUAL_SERVICE_DEFS[0].id;
}

function defaultMakeupStore() {
  return {
    hubTab: 'packages',
    pkgFilter: 'all',
    pkgCategoryFilter: 'all',
    pkgSort: 'name',
    pkgSearch: '',
    catPackages: [],
    packageGroups: [],
    individualServices: [],
  };
}
