/** Decoration customer — shared helpers (aligned with owner packages & individual services). */

const DC_LEVEL_FILTERS = [
  { id: 'all', label: 'All levels' },
  { id: 'Basic', label: 'Basic' },
  { id: 'Standard', label: 'Standard' },
  { id: 'Premium', label: 'Premium' },
];

function dcGstCustomerLine(gstTreatment) {
  const t = gstTreatment || 'Included';
  if (t === 'Additional') return 'GST additional (as applicable)';
  if (t === 'Not Applicable') return '';
  return 'GST included in price';
}

function dcGstHtml(gstTreatment) {
  const line = dcGstCustomerLine(gstTreatment);
  if (!line) return '';
  return '<p class="dc-gst-line">' + esc(line) + '</p>';
}

function dcPackageCategoryLabel(cat) {
  if (cat === 'wedding') return 'Wedding & Related';
  if (cat === 'other') return 'Other Functions';
  return 'Package';
}

function dcPkgListPrice(pkg) {
  if (!pkg) return { base: 0, offer: 0, pct: 0 };
  let base = Math.round(+(pkg.listPrice || pkg.price || 0));
  const pct = pkg.offerEnabled ? Math.min(90, Math.max(0, Math.round(+pkg.discountPercent || 0))) : 0;
  const offer = pct ? Math.max(0, Math.round((base * (100 - pct)) / 100)) : base;
  return { base: base, offer: offer, pct: pct };
}

function dcSvcPrice(svc) {
  if (!svc) return { base: 0, offer: 0, pct: 0, unit: 'Per Event' };
  let base = Math.round(+(svc.price || 0));
  const pct = svc.offerEnabled ? Math.min(90, Math.max(0, Math.round(+svc.discountPercent || 0))) : 0;
  const offer = pct ? Math.max(0, Math.round((base * (100 - pct)) / 100)) : base;
  return { base: base, offer: offer, pct: pct, unit: svc.priceUnit || 'Per Event' };
}

function dcPriceHtml(q) {
  if (!q || !q.base) return '<span class="price-muted">Price on enquiry</span>';
  if (q.pct) {
    return (
      '<span class="was">' +
      inr(q.base) +
      '</span> ' +
      inr(q.offer) +
      ' <span class="off-pill">-' +
      q.pct +
      '%</span>'
    );
  }
  return inr(q.base);
}

function dcGroupPackageItems(items) {
  const list = items || [];
  const map = {};
  const order = [];
  list.forEach(function (it) {
    const mid = it.moduleId || 'other';
    if (!map[mid]) {
      const mod = typeof findDecorationModule === 'function' ? findDecorationModule(mid) : null;
      map[mid] = {
        moduleId: mid,
        title: mod ? mod.name : 'Items',
        emoji: mod ? mod.emoji : '✨',
        included: [],
        extra: [],
      };
      order.push(mid);
    }
    const label =
      it.customName ||
      (typeof decorCatalogueItemLabel === 'function' ? decorCatalogueItemLabel(it) : it.catalogueId || 'Item');
    if (it.inclusionType === 'extra') map[mid].extra.push({ label: label, price: it.extraPrice, unit: it.unit });
    else map[mid].included.push(label);
  });
  return order.map(function (id) {
    return map[id];
  });
}

function dcPackageTraditionLabel(pkg) {
  if (!pkg || !pkg.traditionTags || !pkg.traditionTags.length) return '';
  const t = pkg.traditionTags[0];
  if (t === 'Others' && pkg.traditionOtherText) return pkg.traditionOtherText;
  return t;
}

function dcOtherFunctionOptions() {
  if (typeof DECORATION_OTHER_FUNCTION_TYPES !== 'undefined' && DECORATION_OTHER_FUNCTION_TYPES.length) {
    return DECORATION_OTHER_FUNCTION_TYPES.slice();
  }
  return [
    { id: 'birthday', label: 'Birthday' },
    { id: 'baptism', label: 'Baptism / Christening' },
    { id: 'housewarming', label: 'Housewarming' },
    { id: 'corporate', label: 'Corporate / Inauguration' },
    { id: 'other', label: 'Other function' },
  ];
}

function dcOtherFunctionLabel(id) {
  const opts = dcOtherFunctionOptions();
  for (let i = 0; i < opts.length; i++) {
    if (opts[i].id === id) return opts[i].label;
  }
  return id || 'Function';
}

function dcPackageMatchesOtherFunctionType(pkg, typeId) {
  if (!typeId) return true;
  const id = String((pkg && pkg.otherFunctionType) || '').toLowerCase();
  return id === String(typeId).toLowerCase();
}

function dcFunctionMatchesPackage(pkg, fn, community, otherFunctionType) {
  const cat = pkg.packageCategory || 'wedding';
  if (fn === 'other') {
    if (cat !== 'other') return false;
    return dcPackageMatchesOtherFunctionType(pkg, otherFunctionType);
  }
  if (fn === 'wedding') {
    if (cat !== 'wedding') return false;
    if (!community) return true;
    return dcPackageMatchesWeddingCommunity(pkg, community);
  }
  return true;
}

function dcPackageMatchesWeddingCommunity(pkg, community) {
  if (!community) return true;
  const tag = (pkg.traditionTags && pkg.traditionTags[0]) || '';
  if (community === 'Others') return tag === 'Others' || tag === '';
  return tag === community;
}

function dcWeddingCommunityOptions() {
  if (typeof DECORATION_TRADITIONS !== 'undefined' && DECORATION_TRADITIONS.length) {
    return DECORATION_TRADITIONS.slice();
  }
  return ['Hindu', 'Muslim', 'Christian', 'Others'];
}

function dcBudgetMatchesPackage(pkg, minB, maxB) {
  if (!maxB && !minB) return true;
  const pr = dcPkgListPrice(pkg);
  const p = pr.offer || pr.base;
  if (!p) return true;
  if (minB && p < minB) return false;
  if (maxB && p > maxB) return false;
  return true;
}