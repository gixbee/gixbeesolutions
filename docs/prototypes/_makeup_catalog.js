/** Makeup & beauty package catalogue — bridal, grooming & events. */
const MAKEUP_PACKAGE_MODULE_IDS = [
  "wb01", "wb02", "wb03", "wb04", "wb05",
  "w01", "w02", "w04", "w07",
  "g01", "g02", "g03", "g04", "g05",
  "o01", "o02", "o03", "o04", "o05",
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
const MAKEUP_PKG_LEVELS = ['Basic', 'Standard', 'Premium'];
const MAKEUP_PKG_LEVEL_HINTS = {
  Basic: 'Essential bridal or event look',
  Standard: 'Full makeup with hair & drape',
  Premium: 'Artist-led HD / airbrush with trial',
};
const MAKEUP_EVENT_CATEGORIES = [
  { id: 'wedding', label: 'Wedding & Related', hint: 'Bride / groom — wedding, engagement, reception' },
  { id: 'beauty', label: 'Beauty & Grooming', hint: 'Salon, facial, haircut, party makeup, men\'s grooming' },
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
  { id: 'facial', label: 'Facial & Skin Care' },
  { id: 'haircut', label: 'Haircut & Styling' },
  { id: 'mens_grooming', label: "Men's Grooming" },
  { id: 'party', label: 'Party / Event Makeup' },
  { id: 'other', label: 'Other grooming' },
];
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
      'Extra guest beyond package',
    ],
  },
  {
    "id": "g01",
    "name": "Facial & Skin Care",
    "emoji": "\u2728",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["facial"],
    "items": ["Classic facial", "De-tan / clean-up", "Pre-bridal skin prep", "Glow treatment"]
  },
  {
    "id": "g02",
    "name": "Haircut & Styling",
    "emoji": "\ud83d\udc87\u200d\u2640\ufe0f",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["haircut"],
    "items": ["Haircut & blow dry", "Colour / highlights", "Spa hair treatment", "Event updo"]
  },
  {
    "id": "g03",
    "name": "Men's Salon Grooming",
    "emoji": "\ud83e\udd35",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["mens_grooming"],
    "items": ["Haircut & beard", "Cleanup / facial for men", "Hair colour", "Head massage"]
  },
  {
    "id": "g04",
    "name": "Party & Event Glam",
    "emoji": "\ud83c\udf89",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["party"],
    "items": ["Party HD makeup", "Hair styling", "Saree drape assist", "Kids light makeup"]
  },
  {
    "id": "g05",
    "name": "Salon & Other Grooming",
    "emoji": "\ud83d\udc85",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["other", "all"],
    "items": ["Threading / waxing bundle", "Manicure & pedicure", "Custom salon package"]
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
    'hd / airbrush bridal base': 'Camera-ready base that lasts through ceremony and photos.',
    'engagement makeup': 'Makeup for engagement or ring ceremony.',
    'hd airbrush base': 'Camera-ready base that lasts through ceremony and photos.',
    'traditional bridal look': 'Classic bridal makeup suited to your ceremony style.',
    'reception touch-up': 'Quick refresh after the ceremony before reception photos.',
    'open hair with flowers': 'Styled open hair with fresh or artificial flowers.',
    'bun / updo': 'Neat bun or updo for ceremony or reception.',
    'reception hairstyle': 'Evening hairstyle with long-wear setting.',
    'saree drape': 'Saree draping with secure pleats and pins.',
    'lip / look change': 'Quick look or lip change before reception.',
    'light party hair & makeup': 'Soft hair and makeup for mehndi or pre-wedding.',
    'hair spa / deep conditioning': 'Deep-conditioning spa for healthier event-day hair.',
    'hair spa (pre-bridal)': 'Pre-wedding hair spa before the main functions.',
    'groom makeup (light hd)': 'Light HD makeup so groom photographs well.',
    'reception touch-up (groom)': 'Quick groom refresh before reception.',
    'open hair with jasmine': 'Fresh flowers woven into open bridal hair.',
    'braid & floral': 'Traditional braid finished with floral accents.',
    'bun for reception': 'Neat updo styled for evening reception.',
    'kerala saree drape': 'Neat pleats and pins for Kerala saree.',
    'mundu assist': 'Help draping mundu for groom or family.',
    'pleating & pinning': 'Secure pleats so the look stays in place.',
    'mehndi day makeup touch-up': 'Light makeup for mehndi or pre-wedding function.',
    'hair for mehndi': 'Simple hairstyling for mehndi day.',
    'light party look': 'Soft glam for close family functions.',
    'ceremony makeup': 'Makeup tuned for the main wedding ceremony.',
    'natural church look': 'Soft, natural makeup for church weddings.',
    'veil setting assist': 'Help placing veil and final touch-ups.',
    'soft curls': 'Soft curled hair for ceremony or photos.',
    'veil placement': 'Veil set and secured with pins.',
    'reception updo': 'Evening updo with long-wear setting.',
    'evening bold look': 'Stronger makeup for reception lighting.',
    'smoky eye option': 'Optional smoky eye for reception.',
    'lip change for reception': 'Lip colour change between ceremony and reception.',
    'soft hd base': 'HD base with even tone for Nikah and photos.',
    'eye definition': 'Defined eyes that photograph well.',
    'reception look': 'Reception-ready makeup and setting spray.',
    'under-scarf styling': 'Volume and shape under hijab or scarf.',
    'volume & pins': 'Secure volume with pins that stay comfortable.',
    'jewellery framing': 'Hair styled to frame jewellery and face.',
    'facial & cleanup': 'Cleanup and facial before grooming or event.',
    'hair cut / styling': 'Haircut or styling for the groom.',
    'beard groom': 'Beard trim, shape, and finish.',
    'bridal trial session': 'Trial to finalise look before the wedding.',
    'look approval photos': 'Reference photos after trial approval.',
    'product allergy check': 'Patch test or allergy check on request.',
    'ring ceremony look': 'Makeup and hair for engagement / ring ceremony.',
    'hair & makeup': 'Coordinated hair and makeup for the function.',
    'quick touch-up kit': 'Mini kit for small touch-ups on the day.',
    'close family makeup (bride or groom side)':
      'Makeup for mother, sister, father, brother, or close relatives on either side. Quantity = how many people are covered.',
    'wedding party look (bridesmaids / groomsmen)':
      'Makeup or light grooming for bridesmaids, groomsmen, or friends in the squad. Works for bride or groom packages.',
    'extra guest beyond package':
      'Each additional person not in the base package. Use Per Person + price on add-ons — customer pays per head × quantity.',
    'mother / sister makeup': 'Makeup for close family members.',
    'bridesmaid look': 'Makeup for bridesmaids or squad.',
    'per-person pricing': 'Use quantity for head count; Per Person unit for per-head pricing.',
    'classic facial': 'Salon facial for glow and hydration.',
    'de-tan / clean-up': 'De-tan or cleanup for even skin tone.',
    'pre-bridal skin prep': 'Skin prep sessions before the wedding.',
    'glow treatment': 'Treatment for brighter, event-ready skin.',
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
    'threading / waxing bundle': 'Threading or waxing as a bundle.',
    'manicure & pedicure': 'Hands and feet grooming.',
    'custom salon package': 'Describe your custom salon offer in notes.',
    'party glam': 'Full party makeup with lashes and setting.',
    'kids party light makeup': 'Minimal makeup suitable for kids.',
    'hd bridal makeup only': 'Bridal HD makeup without hair bundle.',
    'eye & lip focus': 'Detailed eye and lip work.',
    'long-wear setting': 'Setting spray for long-wear hold.',
    'pre-bridal facial': 'Facial scheduled before wedding week.',
    'de-tan': 'De-tan treatment for brighter skin.',
  };
  if (EXACT[key]) return EXACT[key];
  const n = key;
  if (/makeup|hd|airbrush|glam|lip|eye|base/.test(n)) {
    return 'Professional makeup service included in this package.';
  }
  if (/hair|curl|updo|braid|bun|blow|colour|highlight|jasmine/.test(n)) {
    return 'Hair styling or care included in this package.';
  }
  if (/saree|drape|mundu|pleat|veil/.test(n)) {
    return 'Draping or veil assistance on the event day.';
  }
  if (/facial|cleanup|de-tan|glow|skin|threading|wax|manicure|pedicure|massage/.test(n)) {
    return 'Skin or salon grooming included in this package.';
  }
  if (/groom|beard|haircut|men/.test(n)) {
    return "Grooming service for men's wedding or event look.";
  }
  if (/trial|allergy|patch/.test(n)) {
    return 'Pre-event consultation or safety check.';
  }
  if (/family|mother|sister|bridesmaid|per-person|squad/.test(n)) {
    return 'Per-person service — set quantity when you configure the item.';
  }
  if (/touch-up|kit/.test(n)) {
    return 'Touch-up support on the event day.';
  }
  if (/engagement|ring|mehndi|party|reception|wedding|bridal|nikah|church/.test(n)) {
    return 'Matched to the wedding or function you selected.';
  }
  return 'Beauty service you can include or offer as a paid add-on.';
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
  const n = String(name || '').toLowerCase();
  const base = (moduleEvents && moduleEvents.length ? moduleEvents : MU_MODULE_WEDDING_EVENTS[moduleId] || []).slice();
  if (/reception touch-up|reception look|reception updo|evening bold|smoky eye|lip change for reception|bun for reception/.test(n)) {
    return ['bride_reception'];
  }
  if (/mehndi/.test(n)) return ['bride_engagement'];
  if (/ring ceremony/.test(n)) return ['bride_engagement', 'groom_engagement'];
  if (/engagement/.test(n) && moduleId === 'w03') return ['bride_engagement', 'groom_engagement'];
  if (/veil|church|ceremony makeup|altar|nikah|traditional bridal|hd airbrush base|kerala saree|mundu|jasmine|braid/.test(n)) {
    if (base.indexOf('bride_wedding') < 0) base.push('bride_wedding');
    return base;
  }
  if (/trial|pre-bridal|allergy/.test(n)) return ['bride_wedding', 'bride_engagement', 'bride_reception'];
  if (/mother|sister|bridesmaid|per-person|family/.test(n)) return muAllWeddingEventIds();
  if (/facial|cleanup|beard|hair cut|haircut|styling/.test(n) && (moduleId === 'w01' || moduleId === 'g03')) {
    return ['groom_wedding', 'groom_engagement', 'groom_reception'];
  }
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

function muBeautyServiceKey(d) {
  if (!d) return '';
  return String(d.beautyServiceType || d.otherFunctionType || '').toLowerCase();
}

function muBeautyServiceSummary(d) {
  if (!d || muNormalizePackageCategory(d.packageCategory) !== 'beauty') return '';
  if (muBeautyServiceKey(d) === 'other' && (d.beautyServiceOtherText || d.otherFunctionOtherText || '').trim()) {
    return (d.beautyServiceOtherText || d.otherFunctionOtherText || '').trim();
  }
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
    otherFunctionType: cat === 'beauty' ? muBeautyServiceKey(d) : d.otherFunctionType || '',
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
    if (pkgCat !== 'wedding' && pkgCat !== 'beauty') return false;
    if (muShouldSuppressCommonModule(mod, ctx)) return false;
    if (!muModuleMatchesWeddingEvents(mod, ctx)) return false;
    return true;
  }
  if (scope === 'function') {
    if (pkgCat !== 'beauty') return false;
    if (muShouldSuppressFunctionModule(mod, ctx)) return false;
    const ft = muOtherFunctionKey(ctx);
    if (!ft) return false;
    const types = mod.functionTypes || [];
    if (!types.length || types.indexOf('all') >= 0) return true;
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
  items.forEach(function (it) {
    if (it && it.moduleId) it.moduleId = normalizePackageModuleId(it.moduleId);
  });
}

function findMakeupModule(moduleId) {
  const id = normalizePackageModuleId(moduleId);
  return MAKEUP_MODULES.find(function (m) {
    return m.id === id;
  });
}

/** Standalone salon services — main names only (men + women), not wedding package modules. */
const MAKEUP_INDIVIDUAL_SERVICE_DEFS = [
  { id: 'ind_facial', name: 'Facial & cleanup', emoji: '✨', audience: 'unisex' },
  { id: 'ind_detan', name: 'De-tan', emoji: '🌿', audience: 'unisex' },
  { id: 'ind_haircut_w', name: 'Haircut (women)', emoji: '💇‍♀️', audience: 'women' },
  { id: 'ind_hair_styling', name: 'Hair styling', emoji: '💨', audience: 'women' },
  { id: 'ind_hair_colour', name: 'Hair colour', emoji: '🎨', audience: 'women' },
  { id: 'ind_hair_spa', name: 'Hair spa', emoji: '🧴', audience: 'women' },
  { id: 'ind_hair_treatment', name: 'Hair treatment', emoji: '💫', audience: 'women' },
  { id: 'ind_threading', name: 'Threading & waxing', emoji: '🪷', audience: 'women' },
  { id: 'ind_manicure', name: 'Manicure & pedicure', emoji: '💅', audience: 'women' },
  { id: 'ind_body_massage', name: 'Body massage', emoji: '🛀', audience: 'unisex' },
  { id: 'ind_party_makeup', name: 'Party makeup', emoji: '💄', audience: 'women' },
  { id: 'ind_bridal_makeup', name: 'Bridal makeup', emoji: '👰', audience: 'women' },
  { id: 'ind_saree_draping', name: 'Saree draping', emoji: '🥻', audience: 'women' },
  { id: 'ind_mehendi', name: 'Mehendi', emoji: '🌺', audience: 'women' },
  { id: 'ind_haircut_m', name: 'Haircut (men)', emoji: '💇‍♂️', audience: 'men' },
  { id: 'ind_mens_grooming', name: "Men's grooming", emoji: '🧔', audience: 'men' },
  { id: 'ind_beard', name: 'Beard trim', emoji: '✂️', audience: 'men' },
  { id: 'ind_shave', name: 'Shave', emoji: '🪒', audience: 'men' },
  { id: 'ind_mens_facial', name: "Men's facial", emoji: '🧖‍♂️', audience: 'men' },
  { id: 'ind_head_massage', name: 'Head massage', emoji: '💆', audience: 'unisex' },
];

const MU_INDIVIDUAL_LEGACY_CATEGORY_MAP = {
  w06: 'ind_bridal_makeup',
  o01: 'ind_party_makeup',
  w01: 'ind_mens_grooming',
  w03: 'ind_party_makeup',
  o03: 'ind_party_makeup',
  w04: 'ind_party_makeup',
  w11: 'ind_hair_styling',
  w08: 'ind_bridal_makeup',
  g01: 'ind_facial',
  g02: 'ind_haircut_w',
  g03: 'ind_mens_grooming',
};

function findIndividualServiceDef(id) {
  const key = id || '';
  const direct = MAKEUP_INDIVIDUAL_SERVICE_DEFS.filter(function (d) {
    return d.id === key;
  })[0];
  if (direct) return direct;
  const mapped = MU_INDIVIDUAL_LEGACY_CATEGORY_MAP[key];
  if (mapped) return findIndividualServiceDef(mapped);
  return null;
}

function muIndividualServiceDefs(searchQ) {
  const q = (searchQ || '').trim().toLowerCase();
  return MAKEUP_INDIVIDUAL_SERVICE_DEFS.filter(function (d) {
    if (!q) return true;
    return d.name.toLowerCase().indexOf(q) >= 0;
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
  const def = findIndividualServiceDef(id);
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
    individualServices: [],
  };
}
