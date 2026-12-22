/** Makeup & beauty package catalogue — bridal, grooming & events. */
const MAKEUP_PACKAGE_MODULE_IDS = ["c01", "c02", "c03", "h01", "h02", "h03", "h04", "m01", "m02", "o01", "o02", "o03", "o04", "o05", "w01", "w02", "w03", "w04"];
const MAKEUP_PKG_LEVELS = ['Basic', 'Standard', 'Premium'];
const MAKEUP_PKG_LEVEL_HINTS = {
  Basic: 'Essential bridal or event look',
  Standard: 'Full makeup with hair & drape',
  Premium: 'Artist-led HD / airbrush with trial',
};
const MAKEUP_EVENT_CATEGORIES = [
  { id: 'wedding', label: 'Wedding & Related Functions', hint: 'Bridal and wedding-party packages you offer' },
  { id: 'other', label: 'Other Functions', hint: 'Birthdays, baptism, housewarming, corporate, and more' },
];
const MAKEUP_EVENT_TYPES = { wedding: ['Wedding & related functions'], other: ['Other functions'] };
const MAKEUP_TRADITIONS = ['Hindu','Muslim','Christian','Others'];
const MAKEUP_OTHER_FUNCTION_TYPES = [
  { id: 'birthday', label: 'Birthday' },
  { id: 'baptism', label: 'Baptism / Christening' },
  { id: 'housewarming', label: 'Housewarming' },
  { id: 'corporate', label: 'Corporate / Inauguration' },
  { id: 'other', label: 'Other function' },
];
const MAKEUP_STYLES = ['Traditional','HD / Airbrush','Natural','Glam','Minimal','Theme Based','Custom'];
const MAKEUP_CEREMONY_SETUP = ['Home Bridal','Salon Session','On-location Wedding','Church / Venue','Engagement','Reception','Custom'];
const MAKEUP_UNITS = ['Per Bride','Per Event','Per Person','Per Session','Per Hour','Custom Quotation'];
const MAKEUP_GST = ['Included','Additional','Not Applicable'];

const MAKEUP_CATALOG_DEFS = [
  {
    "id": "h01",
    "name": "Bridal HD Makeup",
    "emoji": "\ud83d\udc84",
    "scope": "community",
    "traditions": ["hindu"],
    "functionTypes": [],
    "items": ["HD airbrush base", "Traditional bridal look", "Reception touch-up"]
  },
  {
    "id": "h02",
    "name": "Hair Styling & Flowers",
    "emoji": "\ud83d\udc87\u200d\u2640\ufe0f",
    "scope": "community",
    "traditions": ["hindu"],
    "functionTypes": [],
    "items": ["Open hair with jasmine", "Braid & floral", "Bun for reception"]
  },
  {
    "id": "h03",
    "name": "Saree / Mundu Draping",
    "emoji": "\ud83d\udc57",
    "scope": "community",
    "traditions": ["hindu"],
    "functionTypes": [],
    "items": ["Kerala saree drape", "Mundu assist", "Pleating & pinning"]
  },
  {
    "id": "h04",
    "name": "Mehndi Coordination",
    "emoji": "\ud83e\udd32",
    "scope": "community",
    "traditions": ["hindu"],
    "functionTypes": [],
    "items": ["Mehndi day makeup touch-up", "Hair for mehndi", "Light party look"]
  },
  {
    "id": "c01",
    "name": "Church Bridal Makeup",
    "emoji": "\u26ea",
    "scope": "community",
    "traditions": ["christian"],
    "functionTypes": [],
    "items": ["Ceremony makeup", "Natural church look", "Veil setting assist"]
  },
  {
    "id": "c02",
    "name": "Hair & Veil Styling",
    "emoji": "\ud83d\udc70",
    "scope": "community",
    "traditions": ["christian"],
    "functionTypes": [],
    "items": ["Soft curls", "Veil placement", "Reception updo"]
  },
  {
    "id": "c03",
    "name": "Reception Glam",
    "emoji": "\u2728",
    "scope": "community",
    "traditions": ["christian"],
    "functionTypes": [],
    "items": ["Evening bold look", "Smoky eye option", "Lip change for reception"]
  },
  {
    "id": "m01",
    "name": "Nikah Bridal Makeup",
    "emoji": "\ud83d\udc84",
    "scope": "community",
    "traditions": ["muslim"],
    "functionTypes": [],
    "items": ["Soft HD base", "Eye definition", "Reception look"]
  },
  {
    "id": "m02",
    "name": "Hijab-Friendly Hair",
    "emoji": "\ud83e\uddd5",
    "scope": "community",
    "traditions": ["muslim"],
    "functionTypes": [],
    "items": ["Under-scarf styling", "Volume & pins", "Jewellery framing"]
  },
  {
    "id": "w01",
    "name": "Groom Grooming",
    "emoji": "\ud83e\udd35",
    "scope": "common",
    "traditions": [],
    "functionTypes": [],
    "items": ["Facial & cleanup", "Hair cut / styling", "Beard groom"]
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
    "id": "w03",
    "name": "Engagement Makeup",
    "emoji": "\ud83d\udc8d",
    "scope": "common",
    "traditions": [],
    "functionTypes": [],
    "items": ["Ring ceremony look", "Hair & makeup", "Quick touch-up kit"]
  },
  {
    "id": "w04",
    "name": "Family / Squad Makeup",
    "emoji": "\ud83d\udc69\u200d\ud83d\udc69\u200d\ud83d\udc67",
    "scope": "common",
    "traditions": [],
    "functionTypes": [],
    "items": ["Mother / sister makeup", "Bridesmaid look", "Per-person pricing"]
  },
  {
    "id": "o01",
    "name": "Birthday / Party Makeup",
    "emoji": "\ud83c\udf82",
    "scope": "function",
    "traditions": [],
    "functionTypes": ["birthday"],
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

  {"id": "w06", "name": "Bride HD Makeup", "emoji": "💄", "scope": "common", "traditions": [], "functionTypes": [], "items": ["HD bridal makeup only", "Eye & lip focus", "Long-wear setting"]},
  {"id": "w07", "name": "Skin Prep / Facial", "emoji": "✨", "scope": "common", "traditions": [], "functionTypes": [], "items": ["Pre-bridal facial", "De-tan", "Glow treatment"]},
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
  const n = String(name || '').toLowerCase();
  const pkgScopes = ['wedding', 'other'];
  const traditionScopes = ['hindu', 'muslim', 'christian', 'others'];
  return { pkgScopes: pkgScopes, traditionScopes: traditionScopes };
}

function muOtherFunctionKey(ctx) {
  return String((ctx && ctx.otherFunctionType) || '').toLowerCase();
}

function muCatalogContextFromDraft(draft) {
  const d = draft || {};
  const tags = (d.traditionTags || []).slice(0, 1);
  return {
    packageCategory: d.packageCategory || 'wedding',
    traditionTags: tags,
    otherFunctionType: d.otherFunctionType || '',
  };
}

function muShouldSuppressCommonModule(mod, ctx) {
  const pkgCat = ctx.packageCategory || 'wedding';
  if ((mod.moduleScope || 'common') !== 'common') return false;
  const key = muPrimaryCommunityKey(ctx);
  if (mod.id === 'w05' && pkgCat === 'wedding' && (key === 'christian' || key === 'muslim')) {
    return true;
  }
  if (mod.id === 'w07') {
    return true;
  }
  return false;
}

function muShouldSuppressFunctionModule(mod, ctx) {
  if ((mod.moduleScope || 'common') !== 'function') return false;
  if (mod.id === 'o01' && muOtherFunctionKey(ctx) === 'corporate') return true;
  return false;
}

function muModuleVisibleForPackage(mod, ctx) {
  if (!mod || !ctx) return true;
  const pkgCat = ctx.packageCategory || 'wedding';
  const scope = mod.moduleScope || 'common';
  if (scope === 'common') {
    if (pkgCat !== 'wedding' && pkgCat !== 'other') return false;
    if (muShouldSuppressCommonModule(mod, ctx)) return false;
    return true;
  }
  if (scope === 'function') {
    if (pkgCat !== 'other') return false;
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
  if (!key) return false;
  if (key === 'others') return false;
  return gates.indexOf(key) >= 0;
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
    (scopes.pkgScopes.indexOf('wedding') >= 0 && scopes.pkgScopes.indexOf('other') >= 0);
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
    const items = (m.items || []).map(function (name) {
      const scopes = inferMakeupItemScopes(name);
      return {
        id: m.id + '::' + String(name).toLowerCase().replace(/[^a-z0-9]+/g, '-').slice(0, 48),
        name: name,
        pkgScopes: scopes.pkgScopes,
        traditionScopes: scopes.traditionScopes,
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
      items: items,
    };
  });
}
const MAKEUP_MODULES = buildMakeupModules();

function findMakeupModule(moduleId) {
  return MAKEUP_MODULES.find(function (m) { return m.id === moduleId; });
}

/** Standalone individual services — not the full package catalogue. */
const MAKEUP_INDIVIDUAL_MODULE_IDS = ['w06', 'o01', 'w01', 'w03', 'o03', 'w04', 'w11', 'w08'];

const MAKEUP_INDIVIDUAL_SUBTITLES = {
  w06: 'Standalone bridal / party HD makeup',
  o01: 'Birthday & party glam',
  w01: 'Groom grooming & hair',
  w03: 'Engagement makeup & hair',
  o03: 'Housewarming / traditional look',
  w04: 'Family / bridesmaid per person',
  w11: 'Hair styling session',
  w08: 'Pre-wedding trial',
};

function muIndividualServiceModules(searchQ) {
  const q = (searchQ || '').trim().toLowerCase();
  return MAKEUP_INDIVIDUAL_MODULE_IDS.map(function (id) {
    return findMakeupModule(id);
  }).filter(function (m) {
    if (!m) return false;
    if (q && m.name.toLowerCase().indexOf(q) < 0) return false;
    return true;
  });
}

function muIndividualServiceSubtitle(mod) {
  if (!mod) return '';
  return MAKEUP_INDIVIDUAL_SUBTITLES[mod.id] || '';
}

function muNormalizeIndividualCategoryId(id) {
  if (id && MAKEUP_INDIVIDUAL_MODULE_IDS.indexOf(id) >= 0) return id;
  return MAKEUP_INDIVIDUAL_MODULE_IDS[0];
}

function defaultMakeupStore() {
  return {
    hubTab: 'packages',
    pkgFilter: 'all',
    pkgCategoryFilter: 'wedding',
    pkgSort: 'name',
    pkgSearch: '',
    catPackages: [],
    individualServices: [],
  };
}
