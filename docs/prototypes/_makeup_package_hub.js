/** Makeup packages hub + 5-step wizard (tier amounts: Basic / Standard / Premium). */

let muPkgWizard = { editId: null, draft: null, itemsTab: 'included', activeModuleId: null };
let muModulePickCtx = { moduleId: null, search: '' };
let muItemPickCtx = { moduleId: null, configuringId: null, customName: '' };

function ensureMakeupStore() {
  if (!store.makeupMenu) store.makeupMenu = defaultMakeupStore();
  if (!store.makeupMenu.catPackages) store.makeupMenu.catPackages = [];
  if (!store.makeupMenu.individualServices) store.makeupMenu.individualServices = [];
  if (!store.makeupMenu.pkgCategoryFilter) store.makeupMenu.pkgCategoryFilter = 'all';
  store.makeupMenu.catPackages.forEach(function (p) {
    if (p && p.items) muMigratePackageCatalogItemIds(p.items);
  });
}

function muLevelClass(level) {
  const lv = String(level || 'standard').toLowerCase();
  if (lv === 'basic' || lv === 'premium') return lv;
  return 'standard';
}

const DEC_PKG_MAX_IMAGES = 6;

function ensureDecorPkgImageSlots(d) {
  if (!d.images || !d.images.length) d.images = ['🎀'];
  if (!d.imageUploaded) d.imageUploaded = d.images.map(function () {
    return false;
  });
  while (d.imageUploaded.length < d.images.length) d.imageUploaded.push(false);
  while (d.images.length < d.imageUploaded.length) d.images.push('🖼️');
}

function muPkgHasCoverPhoto(p) {
  return !!(p && p.imageUploaded && p.imageUploaded[0]);
}

function muPkgThumbInner(p) {
  if (muPkgHasCoverPhoto(p)) return '';
  return esc((p.images && p.images[0]) || '🎀');
}

function muPkgHeroClass(d) {
  return muPkgHasCoverPhoto(d) ? ' mu-preview-hero has-photo' : ' mu-preview-hero';
}

function normalizeDecorPackage(d) {
  if (!d) return;
  if (d.items) muMigratePackageCatalogItemIds(d.items);
  d.packageCategory = muNormalizePackageCategory(d.packageCategory);
  if (!d.weddingEventChips) d.weddingEventChips = [];
  d.weddingEventChips = muNormalizeWeddingEventChips(d);
  muSyncPackageKindFromChips(d);
  if (d.packageCategory === 'beauty') {
    const bKey = muBeautyServiceKey(d);
    if (bKey) {
      d.beautyServiceType = bKey;
      d.otherFunctionType = bKey;
    }
    if (!d.beautyServiceOtherText && d.otherFunctionOtherText) {
      d.beautyServiceOtherText = d.otherFunctionOtherText;
    }
  }
  d.traditionTags = [];
  d.traditionOtherText = '';
  ensureDecorPkgImageSlots(d);
  if (!d.level) {
    const t = d.tierPrices || {};
    if (+t.premium > 0) d.level = 'Premium';
    else if (+t.standard > 0) d.level = 'Standard';
    else if (+t.basic > 0) d.level = 'Basic';
    else d.level = 'Standard';
  }
  if (d.listPrice === '' || d.listPrice == null || !(+d.listPrice > 0)) {
    const key = muLevelClass(d.level);
    const fromTier = Math.round(+((d.tierPrices || {})[key] || 0));
    if (fromTier > 0) d.listPrice = fromTier;
    else {
      const hit = muPrimaryTierPrice(d);
      if (hit.amount > 0) d.listPrice = hit.amount;
      else d.listPrice = '';
    }
  }
}

function newDecorPkgDraft() {
  return {
    packageCategory: 'wedding',
    packageKind: 'single',
    weddingEventChips: [],
    level: 'Standard',
    eventTypes: [],
    traditionTags: [],
    traditionOtherText: '',
    beautyServiceType: '',
    beautyServiceOtherText: '',
    otherFunctionType: '',
    otherFunctionOtherText: '',
    ceremonySetup: [],
    styles: [],
    name: '',
    description: '',
    images: ['🎀'],
    imageUploaded: [false],
    listPrice: '',
    tierPrices: { basic: '', standard: '', premium: '' },
    offerEnabled: false,
    discountPercent: '',
    gstTreatment: 'Included',
    items: [],
    status: 'live',
  };
}

function findDecorPackage(id) {
  return (store.makeupMenu.catPackages || []).find(function (p) {
    return p.id === id;
  });
}

function muPkgCounts(d) {
  const items = d.items || [];
  let inc = 0;
  let extra = 0;
  items.forEach(function (it) {
    if (it.inclusionType === 'extra') extra++;
    else inc++;
  });
  return { total: items.length, included: inc, extra: extra };
}

function muOfferPct(d) {
  if (!d || !d.offerEnabled) return 0;
  const n = Math.round(+d.discountPercent);
  return n >= 1 && n <= 90 ? n : 0;
}

function muGstCustomerLine(gstTreatment) {
  const t = gstTreatment || 'Included';
  if (t === 'Additional') return 'GST additional (as applicable)';
  if (t === 'Not Applicable') return 'GST not applicable';
  return 'GST included in price';
}

function muGstPreviewHtml(gstTreatment) {
  return '<p class="sub mu-gst-note" style="margin:8px 0 0;font-weight:700">' + esc(muGstCustomerLine(gstTreatment)) + '</p>';
}

function muGstShowsOnCustomerPreview(gstTreatment) {
  return (gstTreatment || 'Included') !== 'Not Applicable';
}

function muGstListingHtml(gstTreatment) {
  if (!muGstShowsOnCustomerPreview(gstTreatment)) return '';
  return muGstPreviewHtml(gstTreatment || 'Included');
}

function syncDecorPkgGstFromUi() {
  const d = muPkgWizard.draft;
  const inc = el('muPkgGstIncluded');
  if (!inc) return;
  const extra = el('muPkgGstExtraOpts');
  if (inc.checked) {
    d.gstTreatment = 'Included';
    if (extra) extra.hidden = true;
  } else {
    if (extra) extra.hidden = false;
    const picked = document.querySelector('input[name="muPkgGstMode"]:checked');
    d.gstTreatment = picked && picked.value === 'Not Applicable' ? 'Not Applicable' : 'Additional';
  }
}

function paintDecorPkgGstPreview() {
  syncDecorPkgGstFromUi();
  const d = muPkgWizard.draft;
  const host = el('muPkgGstLivePreview');
  if (!host) return;
  if (!muGstShowsOnCustomerPreview(d.gstTreatment)) {
    host.hidden = true;
    host.innerHTML = '';
    return;
  }
  host.hidden = false;
  host.innerHTML =
    '<p class="lbl" style="margin:0 0 8px">Customer sees (GST)</p>' + muGstPreviewHtml(d.gstTreatment || 'Included');
}

function muPriceAfterOffer(base, pct) {
  const b = Math.max(0, Math.round(+base || 0));
  if (!pct) return b;
  return Math.max(0, Math.round((b * (100 - pct)) / 100));
}

function muPrimaryTierPrice(d) {
  if (+d.listPrice > 0) {
    return { tier: muLevelClass(d.level), amount: Math.round(+d.listPrice) };
  }
  const t = d.tierPrices || {};
  const order = ['standard', 'basic', 'premium'];
  let i;
  for (i = 0; i < order.length; i++) {
    const v = Math.round(+(t[order[i]] || 0));
    if (v > 0) return { tier: order[i], amount: v };
  }
  return { tier: '', amount: 0 };
}

function muPkgListPrice(d) {
  const hit = muPrimaryTierPrice(d);
  const pct = muOfferPct(d);
  return {
    base: hit.amount,
    offer: muPriceAfterOffer(hit.amount, pct),
    pct: pct,
    tier: hit.tier,
  };
}

function makeupMenuOpenHub() {
  ensureMakeupStore();
  show('muHub');
  renderMakeupHub();
}

function renderMakeupHub() {
  const tab = store.makeupMenu.hubTab || 'packages';
  el('muTabPackages').classList.toggle('on', tab === 'packages');
  el('muTabServices').classList.toggle('on', tab === 'services');
  el('muHubPkgPanel').hidden = tab !== 'packages';
  el('muHubSvcPanel').hidden = tab !== 'services';
  const head = el('muHubHead');
  if (head) head.innerHTML = '<em>Gixbee</em><span>|</span>Packages &amp; Services';
  if (tab === 'packages') {
    renderDecorPkgFilters();
    renderDecorPkgCategoryFilters();
    renderDecorPackageList();
  } else if (typeof renderDecorIndividualList === 'function') renderDecorIndividualList();
}

function renderDecorPkgCategoryFilters() {
  const row = el('muPkgCategoryFilters');
  if (!row) return;
  const sel = store.makeupMenu.pkgCategoryFilter || 'wedding';
  const ids = ['wedding', 'beauty'];
  row.innerHTML =
    '<div class="mu-pkg-ev-grid mu-hub-cat-row" role="group" aria-label="Package category">' +
    ids
      .map(function (id) {
        const ui = muEventCatUi(id);
        const on = sel === id;
        return (
          '<button type="button" class="mu-pkg-ev-card' +
          (on ? ' on' : '') +
          '" data-dec-ev="' +
          esc(id) +
          '"><span class="mu-pkg-ev-chk" aria-hidden="true">' +
          (on ? '✓' : '') +
          '</span><span class="mu-pkg-ev-ico" aria-hidden="true">' +
          ui.icon +
          '</span><b>' +
          esc(ui.title) +
          '</b><small>' +
          esc(ui.sub) +
          '</small></button>'
        );
      })
      .join('') +
    '</div>';
  row.querySelectorAll('[data-dec-ev]').forEach(function (btn) {
    btn.onclick = function () {
      const id = btn.getAttribute('data-dec-ev');
      const cur = store.makeupMenu.pkgCategoryFilter || 'all';
      store.makeupMenu.pkgCategoryFilter = cur === id ? 'all' : id;
      saveStore();
      renderDecorPkgCategoryFilters();
      renderDecorPackageList();
    };
  });
}

function renderDecorPkgFilters() {
  const host = el('muPkgFilters');
  if (!host) return;
  const allowed = ['all'].concat(
    MAKEUP_PKG_LEVELS.map(function (l) {
      return l.toLowerCase();
    })
  );
  if (allowed.indexOf(store.makeupMenu.pkgFilter) < 0) store.makeupMenu.pkgFilter = 'all';
  const filters = [{ id: 'all', label: 'All levels' }].concat(
    MAKEUP_PKG_LEVELS.map(function (l) {
      return { id: l.toLowerCase(), label: l };
    })
  );
  host.innerHTML = filters
    .map(function (f) {
      return (
        '<button type="button"' +
        (store.makeupMenu.pkgFilter === f.id ? ' class="on"' : '') +
        ' data-dec-f="' +
        esc(f.id) +
        '">' +
        esc(f.label) +
        '</button>'
      );
    })
    .join('');
  host.querySelectorAll('[data-dec-f]').forEach(function (btn) {
    btn.onclick = function () {
      store.makeupMenu.pkgFilter = btn.getAttribute('data-dec-f');
      saveStore();
      renderDecorPkgFilters();
      renderDecorPackageList();
    };
  });
}

function renderDecorPackageList() {
  const q = (el('muPkgSearch').value || '').trim().toLowerCase();
  const filter = store.makeupMenu.pkgFilter || 'all';
  const ev = store.makeupMenu.pkgCategoryFilter || 'all';
  let list = (store.makeupMenu.catPackages || []).slice();
  if (filter !== 'all') {
    list = list.filter(function (p) {
      return muLevelClass(p.level) === filter;
    });
  }
  if (ev !== 'all') {
    list = list.filter(function (p) {
      return muNormalizePackageCategory(p.packageCategory) === ev;
    });
  }
  if (q) {
    list = list.filter(function (p) {
      return String(p.name || '')
        .toLowerCase()
        .includes(q);
    });
  }
  const host = el('muPkgList');
  const stickyPkgCta = el('muHubPkgSticky');
  if (stickyPkgCta) stickyPkgCta.hidden = false;
  if (!host) return;
  el('muHubStat').textContent = list.length + ' package' + (list.length === 1 ? '' : 's');
  if (!list.length) {
    const total = (store.makeupMenu.catPackages || []).length;
    const filtered = total > 0 && (filter !== 'all' || ev !== 'all' || q);
    host.innerHTML =
      '<div class="mu-empty"><div class="mu-empty-ico">' +
      (filtered ? '🔍' : '💄') +
      '</div><b>' +
      (filtered ? 'No packages match these filters' : 'Create your first package') +
      '</b><p class="sub">' +
      (filtered
        ? 'Try another level or category, or tap a category card again to show all.'
        : 'Bridal, groom, and event packages — set inclusions, price, and GST like customers will see. Use + Create Package below.') +
      '</p>' +
      (filtered
        ? '<button type="button" class="mu-empty-cta" data-mu-clear-filters>Clear filters</button>'
        : '') +
      '</div>';
    const clear = host.querySelector('[data-mu-clear-filters]');
    if (clear) {
      clear.onclick = function () {
        store.makeupMenu.pkgFilter = 'all';
        store.makeupMenu.pkgCategoryFilter = 'all';
        if (el('muPkgSearch')) el('muPkgSearch').value = '';
        saveStore();
        renderDecorPkgFilters();
        renderDecorPkgCategoryFilters();
        renderDecorPackageList();
      };
    }
    return;
  }
  host.innerHTML = list
    .map(function (p) {
      const pr = muPkgListPrice(p);
      const inc = muPkgCounts(p);
      const priceHtml = pr.pct
        ? '<s style="color:#94A3B8;font-weight:700">' +
          inr(pr.base) +
          '</s> <b>' +
          inr(pr.offer) +
          '</b> <span class="mu-off">-' +
          pr.pct +
          '%</span>'
        : '<b>' + inr(pr.base) + '</b>';
      const lv = muLevelClass(p.level);
      const levelLabel = p.level || 'Standard';
      const evChips = muPkgCardEventChipsHtml(p);
      return (
        '<article class="mu-pkg-card" data-dec-pkg="' +
        esc(p.id) +
        '"><div class="mu-pkg-thumb' +
        (muPkgHasCoverPhoto(p) ? ' has-photo' : '') +
        '">' +
        muPkgThumbInner(p) +
        '</div><div><div class="mu-pkg-chips"><span class="mu-pkg-level ' +
        lv +
        '">' +
        esc(levelLabel) +
        '</span>' +
        evChips +
        '</div><b>' +
        esc(p.name || 'Package') +
        '</b><p class="sub">' +
        esc(muPkgSummaryLine(p)) +
        ' · ' +
        inc.included +
        ' included, ' +
        inc.extra +
        ' extra</p><div class="mu-pkg-price">' +
        priceHtml +
        '</div><div class="mu-pkg-meta"><span class="mu-pill ' +
        (p.status === 'live' ? 'live' : 'draft') +
        '">' +
        (p.status === 'live' ? 'Live' : 'Draft') +
        '</span></div><div class="mu-card-actions"><button type="button" data-dec-edit="' +
        esc(p.id) +
        '">Edit</button><button type="button" data-dec-del="' +
        esc(p.id) +
        '">Delete</button><button type="button" data-dec-share="' +
        esc(p.id) +
        '">Share</button></div></div></article>'
      );
    })
    .join('');
  host.querySelectorAll('[data-dec-edit]').forEach(function (btn) {
    btn.onclick = function (e) {
      e.stopPropagation();
      startDecorPackageWizard(btn.getAttribute('data-dec-edit'));
    };
  });
  host.querySelectorAll('[data-dec-del]').forEach(function (btn) {
    btn.onclick = function (e) {
      e.stopPropagation();
      const id = btn.getAttribute('data-dec-del');
      if (!confirm('Delete this package?')) return;
      store.makeupMenu.catPackages = store.makeupMenu.catPackages.filter(function (x) {
        return x.id !== id;
      });
      saveStore();
      renderDecorPackageList();
      toast('Package deleted');
    };
  });
  host.querySelectorAll('[data-dec-share]').forEach(function (btn) {
    btn.onclick = function (e) {
      e.stopPropagation();
      toast('Share package — WhatsApp and link coming soon');
    };
  });
}

function startDecorPackageWizard(editId) {
  muPkgWizard.editId = editId || null;
  muPkgWizard.itemsTab = 'included';
  muPkgWizard.activeModuleId = null;
  const src = editId ? findDecorPackage(editId) : null;
  muPkgWizard.draft = src ? JSON.parse(JSON.stringify(src)) : newDecorPkgDraft();
  if (!muPkgWizard.draft.tierPrices) muPkgWizard.draft.tierPrices = { basic: '', standard: '', premium: '' };
  normalizeDecorPackage(muPkgWizard.draft);
  renderDecorPkgStep1();
  show('muPkgStep1');
}

function setDecorWizProgress(step) {
  const active = document.querySelector('.scr.on .mu-progress');
  if (active) {
    let i;
    for (i = 0; i < 5; i++) {
      const dot = active.children[i];
      if (!dot) continue;
      dot.classList.remove('done', 'on');
      if (i < step - 1) dot.classList.add('done');
      else if (i === step - 1) dot.classList.add('on');
    }
  }
  document.querySelectorAll('.mu-wiz-step').forEach(function (lab) {
    if (lab.closest('.scr.on')) lab.textContent = 'Step ' + step + ' of 5';
  });
  const lab = el('muWizStepLabel');
  if (lab) lab.textContent = 'Step ' + step + ' of 5';
}

const MAKEUP_EVENT_CAT_UI = {
  wedding: {
    icon: '💍',
    title: 'Wedding & Related',
    sub: 'Bride / groom · wedding, engagement, reception',
  },
  beauty: {
    icon: '💇',
    title: 'Beauty & Grooming',
    sub: 'Facial, haircut, salon, party makeup',
  },
};

function muPkgCardEventChipsHtml(p) {
  const cat = muNormalizePackageCategory(p.packageCategory);
  let html = '';
  if (cat === 'beauty') {
    const lbl = muBeautyServiceSummary(p);
    if (lbl) html += '<span class="mu-pkg-ev-chip">' + esc(lbl) + '</span>';
    return html;
  }
  const chips = muNormalizeWeddingEventChips(p);
  if (chips.length > 1) {
    html += '<span class="mu-pkg-combo-tag">Combo</span>';
  }
  chips.forEach(function (id) {
    html += '<span class="mu-pkg-ev-chip">' + esc(muWeddingEventChipLabel(id, true)) + '</span>';
  });
  return html;
}

function muEventCatUi(id) {
  const norm = muNormalizePackageCategory(id);
  const c = MAKEUP_EVENT_CATEGORIES.filter(function (x) {
    return x.id === norm;
  })[0];
  const ui = MAKEUP_EVENT_CAT_UI[norm] || {};
  return {
    icon: ui.icon || '🎀',
    title: ui.title || (c ? c.label : id),
    sub: ui.sub || (c ? c.hint : ''),
  };
}

function renderDecorPkgStep1() {
  setDecorWizProgress(1);
  const host = el('muPkgCatGrid');
  if (!host) return;
  const d = muPkgWizard.draft;
  host.innerHTML = MAKEUP_EVENT_CATEGORIES.map(function (c) {
    const on = d.packageCategory === c.id;
    const ui = muEventCatUi(c.id);
    return (
      '<button type="button" class="mu-pkg-ev-card' +
      (on ? ' on' : '') +
      '" data-dec-cat="' +
      esc(c.id) +
      '"><span class="mu-pkg-ev-chk" aria-hidden="true">' +
      (on ? '✓' : '') +
      '</span><span class="mu-pkg-ev-ico" aria-hidden="true">' +
      ui.icon +
      '</span><b>' +
      esc(ui.title) +
      '</b><small>' +
      esc(ui.sub) +
      '</small></button>'
    );
  }).join('');
  host.querySelectorAll('[data-dec-cat]').forEach(function (btn) {
    btn.onclick = function () {
      const id = btn.getAttribute('data-dec-cat');
      muPkgWizard.draft.packageCategory = id;
      if (id === 'beauty') {
        muPkgWizard.draft.traditionTags = [];
        muPkgWizard.draft.traditionOtherText = '';
        muPkgWizard.draft.weddingEventChips = [];
        if (!muBeautyServiceKey(muPkgWizard.draft)) {
          muPkgWizard.draft.beautyServiceType = 'facial';
          muPkgWizard.draft.otherFunctionType = 'facial';
        }
      } else {
        muPkgWizard.draft.beautyServiceType = '';
        muPkgWizard.draft.beautyServiceOtherText = '';
        muPkgWizard.draft.otherFunctionType = '';
        muPkgWizard.draft.otherFunctionOtherText = '';
        muPkgWizard.draft.traditionTags = [];
        muPkgWizard.draft.traditionOtherText = '';
        if (!muPkgWizard.draft.weddingEventChips || !muPkgWizard.draft.weddingEventChips.length) {
          muPkgWizard.draft.weddingEventChips = ['bride_wedding'];
        }
        muSyncPackageKindFromChips(muPkgWizard.draft);
      }
      renderDecorPkgStep1();
    };
  });
}

function muPkgCategoryMeta(id) {
  const norm = muNormalizePackageCategory(id);
  const c = MAKEUP_EVENT_CATEGORIES.filter(function (x) {
    return x.id === norm;
  })[0];
  if (!c) return null;
  const ui = muEventCatUi(norm);
  return {
    id: c.id,
    label: ui.title,
    hint: ui.sub,
  };
}

function muOtherFunctionSummary(d) {
  return muBeautyServiceSummary(d);
}

function syncDecorPkgEventTypesFromCategory(d) {
  if (!d || !d.packageCategory) return;
  d.packageCategory = muNormalizePackageCategory(d.packageCategory);
  if (d.packageCategory === 'beauty') {
    const lbl = muBeautyServiceSummary(d);
    d.eventTypes = lbl ? [lbl] : (MAKEUP_EVENT_TYPES.beauty || []).slice();
    return;
  }
  const chips = muNormalizeWeddingEventChips(d);
  if (chips.length) {
    d.eventTypes = chips.map(function (id) {
      return muWeddingEventChipLabel(id, false);
    });
  } else {
    d.eventTypes = (MAKEUP_EVENT_TYPES.wedding || []).slice();
  }
}

function muPkgSummaryLine(d) {
  const cat = muPkgCategoryMeta(muNormalizePackageCategory(d.packageCategory));
  const parts = [];
  if (d.level) parts.push(d.level);
  if (cat) parts.push(cat.label);
  const pkgCat = muNormalizePackageCategory(d.packageCategory);
  if (pkgCat === 'beauty') {
    const fn = muBeautyServiceSummary(d);
    if (fn) parts.push(fn);
  } else {
    const chips = muNormalizeWeddingEventChips(d);
    if (chips.length) {
      if (chips.length > 1) {
        parts.push('Combo: ' + chips.map(function (id) { return muWeddingEventChipLabel(id, true); }).join(' + '));
      } else {
        parts.push(muWeddingEventChipLabel(chips[0], false));
      }
    }
  }
  return parts.join(' · ') || '—';
}

function renderDecorWeddingEventChips(d) {
  const host = el('muWeddingEventChips');
  const hint = el('muWeddingEventsHint');
  if (!host) return;
  const selected = muNormalizeWeddingEventChips(d);
  if (hint) {
    hint.textContent =
      'Tap one event, or several for a combo (e.g. Engagement + Wedding).';
  }
  host.innerHTML = MAKEUP_WEDDING_EVENT_CHIPS.map(function (chip) {
    const on = selected.indexOf(chip.id) >= 0;
    return (
      '<button type="button" class="mu-chip sm' +
      (on ? ' on' : '') +
      '" data-mu-wev="' +
      esc(chip.id) +
      '">' +
      esc(chip.label) +
      '</button>'
    );
  }).join('');
  host.querySelectorAll('[data-mu-wev]').forEach(function (btn) {
    btn.onclick = function () {
      const id = btn.getAttribute('data-mu-wev');
      const draft = muPkgWizard.draft;
      let chips = muNormalizeWeddingEventChips(draft);
      if (chips.indexOf(id) >= 0) {
        if (chips.length <= 1) {
          toast('Select at least one event');
          return;
        }
        chips = chips.filter(function (x) { return x !== id; });
      } else {
        chips = chips.concat([id]);
      }
      draft.weddingEventChips = chips;
      muSyncPackageKindFromChips(draft);
      draft.traditionTags = [];
      draft.traditionOtherText = '';
      renderDecorPkgStep2();
    };
  });
}

function updateDecorPkgNamePreview() {
  const d = muPkgWizard.draft;
  const prev = el('muPkgTitlePreview');
  if (!prev) return;
  const name = (el('muPkgName') && el('muPkgName').value) || d.name || 'Your package name';
  prev.textContent = (d.level || 'Standard') + ' – ' + name;
}

function renderDecorPkgTypeSeg(level) {
  const host = el('muPkgTypeSeg');
  if (!host) return;
  const hints = typeof MAKEUP_PKG_LEVEL_HINTS === 'object' ? MAKEUP_PKG_LEVEL_HINTS : {};
  host.innerHTML = MAKEUP_PKG_LEVELS.map(function (l) {
    const hint = hints[l] || '';
    return (
      '<button type="button" class="mu-pkg-type-btn' +
      (l === level ? ' on' : '') +
      '" data-dec-lvl="' +
      esc(l) +
      '">' +
      esc(l) +
      (hint ? '<small>' + esc(hint) + '</small>' : '') +
      '</button>'
    );
  }).join('');
  host.querySelectorAll('[data-dec-lvl]').forEach(function (btn) {
    btn.onclick = function () {
      muPkgWizard.draft.level = btn.getAttribute('data-dec-lvl');
      renderDecorPkgTypeSeg(muPkgWizard.draft.level);
      updateDecorPkgNamePreview();
    };
  });
}

function renderDecorPkgStep2() {
  setDecorWizProgress(2);
  const d = muPkgWizard.draft;
  d.packageCategory = muNormalizePackageCategory(d.packageCategory);
  syncDecorPkgEventTypesFromCategory(d);
  const cat = muPkgCategoryMeta(d.packageCategory);
  el('muPkgCatBanner').textContent = cat ? cat.label : '';
  const hint = el('muPkgCategoryHint');
  if (hint) {
    hint.textContent = cat
      ? cat.hint
      : 'Pick a category in step 1 first.';
  }
  const evBlock = el('muWeddingEventsBlock');
  const fnBlock = el('muBeautyServiceBlock');
  const isWedding = d.packageCategory === 'wedding';
  const isBeauty = d.packageCategory === 'beauty';
  if (evBlock) evBlock.hidden = !isWedding;
  if (fnBlock) fnBlock.hidden = !isBeauty;
  d.traditionTags = [];
  d.traditionOtherText = '';
  if (isBeauty) {
    d.weddingEventChips = [];
    const bKey = muBeautyServiceKey(d) || 'facial';
    d.beautyServiceType = bKey;
    d.otherFunctionType = bKey;
    const types = typeof MAKEUP_BEAUTY_SERVICE_TYPES !== 'undefined' ? MAKEUP_BEAUTY_SERVICE_TYPES : [];
    el('muBeautyServiceChips').innerHTML = types.map(function (t) {
      const on = bKey === t.id;
      return (
        '<button type="button" class="mu-chip sm' +
        (on ? ' on' : '') +
        '" data-mu-beauty="' +
        esc(t.id) +
        '">' +
        esc(t.label) +
        '</button>'
      );
    }).join('');
    const fnOtherWrap = el('muBeautyServiceOtherWrap');
    const fnOtherInp = el('muBeautyServiceOther');
    const fnIsOther = bKey === 'other';
    if (fnOtherWrap) fnOtherWrap.hidden = !fnIsOther;
    if (fnOtherInp) {
      fnOtherInp.value = d.beautyServiceOtherText || d.otherFunctionOtherText || '';
      fnOtherInp.oninput = function () {
        muPkgWizard.draft.beautyServiceOtherText = fnOtherInp.value;
        muPkgWizard.draft.otherFunctionOtherText = fnOtherInp.value;
      };
    }
    el('muBeautyServiceChips').querySelectorAll('[data-mu-beauty]').forEach(function (btn) {
      btn.onclick = function () {
        const val = btn.getAttribute('data-mu-beauty');
        if (muBeautyServiceKey(muPkgWizard.draft) === val) return;
        muPkgWizard.draft.beautyServiceType = val;
        muPkgWizard.draft.otherFunctionType = val;
        if (val !== 'other') {
          muPkgWizard.draft.beautyServiceOtherText = '';
          muPkgWizard.draft.otherFunctionOtherText = '';
        }
        renderDecorPkgStep2();
      };
    });
  } else {
    d.beautyServiceType = '';
    d.beautyServiceOtherText = '';
    d.otherFunctionType = '';
    d.otherFunctionOtherText = '';
    if (!muNormalizeWeddingEventChips(d).length) {
      d.weddingEventChips = ['bride_wedding'];
    }
    muSyncPackageKindFromChips(d);
    renderDecorWeddingEventChips(d);
  }
  renderDecorPkgTypeSeg(d.level || 'Standard');
  el('muPkgName').value = d.name || '';
  el('muPkgDesc').value = d.description || '';
  updateDecorPkgNamePreview();
  renderDecorPkgImages();
}

function renderDecorPkgImages() {
  const d = muPkgWizard.draft;
  ensureDecorPkgImageSlots(d);
  const hasCover = !!d.imageUploaded[0];
  const coverBtn = el('muPkgCoverUpload');
  if (coverBtn) {
    coverBtn.classList.toggle('has-image', hasCover);
  }
  const coverTitle = el('muPkgCoverTitle');
  const coverSub = el('muPkgCoverSub');
  if (coverTitle) coverTitle.textContent = hasCover ? 'Cover photo added' : 'Upload cover photo';
  if (coverSub) coverSub.textContent = hasCover ? 'Tap to change cover photo' : 'JPG or PNG · shows on your shop listing';
  const row = el('muPkgImageRow');
  if (row) {
  let html = '';
  let i;
  for (i = 1; i < d.images.length; i++) {
    const on = !!d.imageUploaded[i];
    html +=
      '<button type="button" class="cover-thumb' +
      (on ? ' on' : '') +
      '" data-dec-img="' +
      i +
      '" aria-label="' +
      (on ? 'Change photo ' + (i + 1) : 'Add photo ' + (i + 1)) +
      '">' +
      (on ? '📷' : '+') +
      '</button>';
  }
    row.innerHTML = html;
    row.querySelectorAll('[data-dec-img]').forEach(function (btn) {
      btn.onclick = function () {
        const idx = +btn.getAttribute('data-dec-img');
        toggleDecorPkgImageSlot(idx);
      };
    });
  }
  const addBtn = el('muPkgAddImage');
  if (addBtn) addBtn.hidden = d.images.length >= DEC_PKG_MAX_IMAGES;
}

function toggleDecorPkgImageSlot(idx) {
  const d = muPkgWizard.draft;
  ensureDecorPkgImageSlots(d);
  d.imageUploaded[idx] = !d.imageUploaded[idx];
  if (d.imageUploaded[idx] && (!d.images[idx] || d.images[idx] === '🎀')) d.images[idx] = '🖼️';
  renderDecorPkgImages();
  toast(d.imageUploaded[idx] ? 'Photo added (demo).' : 'Photo removed.');
}

function addDecorPkgImageSlot() {
  const d = muPkgWizard.draft;
  ensureDecorPkgImageSlots(d);
  if (d.images.length >= DEC_PKG_MAX_IMAGES) {
    toast('Up to ' + DEC_PKG_MAX_IMAGES + ' photos per package');
    return;
  }
  d.images.push('🖼️');
  d.imageUploaded.push(false);
  renderDecorPkgImages();
}

function muSelectedInModule(moduleId) {
  return (muPkgWizard.draft.items || []).filter(function (it) {
    return it.moduleId === moduleId;
  });
}

function muModuleItemCounts(moduleId) {
  const items = muSelectedInModule(moduleId);
  let included = 0;
  let extra = 0;
  let custom = 0;
  items.forEach(function (it) {
    if (muIsCustomPackageItem(it)) custom++;
    if (it.inclusionType === 'extra') extra++;
    else included++;
  });
  return { total: items.length, included: included, extra: extra, custom: custom };
}

function muFamilyPartyCopy(itemName, chips) {
  const bride = muPackageHasBrideEvents(chips);
  const groom = muPackageHasGroomEvents(chips);
  const key = String(itemName || '').toLowerCase();
  if (key.indexOf('close family') === 0) {
    if (bride && !groom) {
      return {
        name: 'Close family makeup',
        blurb: 'Makeup for the bride’s mother, sister, or close family.',
      };
    }
    if (groom && !bride) {
      return {
        name: 'Close family makeup',
        blurb: 'Grooming or light makeup for the groom’s father, brother, or close family.',
      };
    }
    return {
      name: 'Close family makeup',
      blurb: 'Makeup or grooming for close family on the bride or groom side.',
    };
  }
  if (key.indexOf('wedding party') === 0) {
    if (bride && !groom) {
      return {
        name: 'Bridesmaid / friend look',
        blurb: 'Makeup for bridesmaids or friends in the wedding party.',
      };
    }
    if (groom && !bride) {
      return {
        name: 'Groomsman / friend look',
        blurb: 'Grooming or light makeup for groomsmen or friends in the wedding party.',
      };
    }
    return {
      name: 'Wedding party look',
      blurb: 'Look for bridesmaids, groomsmen, or friends on either side.',
    };
  }
  return null;
}

function muCatalogItemDisplayName(it) {
  const copy = muFamilyPartyCopy(it && (it.name || it.customName), muNormalizeWeddingEventChips(muPkgWizard.draft));
  if (copy) return copy.name;
  return (it && (it.customName || it.name)) || 'Item';
}

function muCatalogItemDisplayBlurb(it) {
  const copy = muFamilyPartyCopy(it && it.name, muNormalizeWeddingEventChips(muPkgWizard.draft));
  if (copy) return copy.blurb;
  return (it && (it.blurb || muCatalogItemBlurb(it.name))) || '';
}

function muCatalogueItemDefaultUnit(mod, catItem) {
  if (mod && mod.id === 'w04') return 'Per Person';
  const n = (catItem && catItem.name) || '';
  if (/extra guest|per person|per-person|bridesmaid|groomsmen|family|squad|mother|sister/.test(n.toLowerCase())) {
    return 'Per Person';
  }
  return 'Per Event';
}

/** Label shown in owner preview and (later) customer package view. */
function muPackageItemLabel(it) {
  let label = muCatalogItemDisplayName(it);
  const qty = Math.max(1, +it.quantity || 1);
  const unit = it.unit || 'Per Event';
  if (unit === 'Per Person') {
    label += qty > 1 ? ' — ' + qty + ' people' : ' — 1 person';
  } else if (qty > 1) {
    label += ' (×' + qty + ')';
  }
  if (muIsCustomPackageItem(it)) label += ' — Custom';
  return label;
}

function muGroupItemsByModule(items) {
  const map = {};
  const order = [];
  (items || []).forEach(function (it) {
    const mid = it.moduleId || '';
    if (!map[mid]) {
      map[mid] = [];
      order.push(mid);
    }
    map[mid].push(it);
  });
  return order.map(function (mid) {
    const mod = findMakeupModule(mid);
    return {
      moduleId: mid,
      title: mod ? mod.name : 'Other items',
      emoji: mod ? mod.emoji : '📦',
      items: map[mid],
    };
  });
}

function muPkgItemsTab() {
  return muPkgWizard.itemsTab === 'extra' ? 'extra' : 'included';
}

function decOpenOverlay(id) {
  const o = el(id);
  if (!o) return;
  o.classList.add('on');
  o.setAttribute('aria-hidden', 'false');
}

function decCloseOverlay(id) {
  const o = el(id);
  if (!o) return;
  o.classList.remove('on');
  o.setAttribute('aria-hidden', 'true');
}

function muCategorySearchQuery() {
  const inp = el('muModSearch');
  return inp ? (inp.value || '').trim().toLowerCase() : '';
}

function refreshDecorPkgItemsUi() {
  if (muModulePickCtx.moduleId) {
    renderDecorModulePick();
  } else {
    renderDecorPkgStep3();
  }
}

function muFindDraftItemIdx(catalogueId) {
  const items = muPkgWizard.draft.items || [];
  let i;
  for (i = 0; i < items.length; i++) {
    if (items[i].catalogueId === catalogueId) return i;
  }
  return -1;
}

function ensureDecorPkgActiveModule(moduleRows) {
  if (!moduleRows || !moduleRows.length) {
    muPkgWizard.activeModuleId = null;
    return null;
  }
  const active = muPkgWizard.activeModuleId;
  const ok = moduleRows.some(function (r) {
    return r.mod.id === active;
  });
  if (!ok) muPkgWizard.activeModuleId = moduleRows[0].mod.id;
  return findMakeupModule(muPkgWizard.activeModuleId);
}

function renderDecorPkgStep3Banner() {
  const d = muPkgWizard.draft;
  const host = el('muPkgStep3Banner');
  if (!host) return;
  const name = d.name || 'Your package';
  const tags = muPkgSummaryLine(d);
  host.innerHTML =
    '<div class="body"><b>' +
    esc(name) +
    '</b><div class="tags">' +
    esc(tags) +
    '</div></div><button type="button" class="mu-wiz-edit-btn" id="muPkgStep3Change"><span aria-hidden="true">✎</span> Edit details</button>';
}

function paintMuPkgCatalogHint() {
  const hint = el('muPkgCatalogHint');
  if (!hint) return;
  const d = muPkgWizard.draft || {};
  if (muNormalizePackageCategory(d.packageCategory) === 'beauty') {
    const lbl = muBeautyServiceSummary(d) || 'this service';
    hint.textContent = 'Catalogue filtered for ' + lbl + '.';
    return;
  }
  if (d.packageCategory === 'wedding') {
    const chips = muNormalizeWeddingEventChips(d);
    if (chips.length) {
      const ctx = muCatalogContextForOwnerPick(d);
      const rows = muModulesForPackage(ctx, '');
      let n = 0;
      rows.forEach(function (r) {
        n += r.visibleCount;
      });
      hint.textContent =
        'Showing items for ' +
        chips
          .map(function (id) {
            return muWeddingEventChipLabel(id, false);
          })
          .join(' + ') +
        ' only. Engagement makeup, veil, and reception glam appear when those events are selected. Tap a category, then tick Included or Add-on (' +
        rows.length +
        ' categories, ' +
        n +
        ' items).';
      return;
    }
  }
  hint.textContent =
    'Pick package events in step 2 so only matching inclusions appear here.';
}

function renderDecorItemsTabSeg(opts) {
  opts = opts || {};
  const host = el(opts.host || 'muItemsTabSeg');
  if (!host) return;
  const tab = muPkgItemsTab();
  const counts = muPkgCounts(muPkgWizard.draft);
  host.innerHTML =
    '<button type="button" role="tab" class="mu-inc-tab' +
    (tab === 'included' ? ' on' : '') +
    '" data-dec-items-tab="included" aria-selected="' +
    (tab === 'included' ? 'true' : 'false') +
    '"><span class="mu-tab-ico" aria-hidden="true">✓</span><span class="mu-tab-lbl">Included</span><span class="mu-tab-cnt">' +
    counts.included +
    '</span></button><button type="button" role="tab" class="mu-extra-tab' +
    (tab === 'extra' ? ' on' : '') +
    '" data-dec-items-tab="extra" aria-selected="' +
    (tab === 'extra' ? 'true' : 'false') +
    '"><span class="mu-tab-ico" aria-hidden="true">＋</span><span class="mu-tab-lbl">Add-ons</span><span class="mu-tab-cnt">' +
    counts.extra +
    '</span></button>';
  host.querySelectorAll('[data-dec-items-tab]').forEach(function (btn) {
    btn.onclick = function () {
      muPkgWizard.itemsTab = btn.getAttribute('data-dec-items-tab');
      if (typeof opts.after === 'function') opts.after();
      else renderDecorPkgStep3();
    };
  });
  const hint = el(opts.hint || 'muItemsTabHint');
  if (hint) {
    hint.textContent =
      tab === 'extra'
        ? 'Add-ons are extra. For family or wedding party, set a price per person after you tap Add-on.'
        : 'Included items are in the package price. For family or wedding party, set how many people are covered.';
  }
}

function muRenderCategoryModRows(rows) {
  return rows
    .map(function (row) {
      const m = row.mod;
      const stats = muModuleItemCounts(m.id);
      let sub;
      if (stats.total) {
        sub = stats.included + ' included' + (stats.extra ? ', ' + stats.extra + ' extra' : '');
        if (stats.custom) sub += ', ' + stats.custom + ' custom';
      } else {
        sub = row.visibleCount + ' catalogue items';
      }
      return (
        '<button type="button" class="mu-mod-row" data-dec-mod="' +
        esc(m.id) +
        '"><span class="mu-mod-ico">' +
        m.emoji +
        '</span><span style="flex:1;min-width:0"><b>' +
        esc(m.name) +
        '</b><small>' +
        esc(sub) +
        '</small></span><span class="dec-chev">›</span></button>'
      );
    })
    .join('');
}

function renderDecorCategoryList(ctx, q) {
  const host = el('muModList');
  if (!host) return;
  const grouped = muModulesGroupedForPackage(ctx, q);
  const d = muPkgWizard.draft;
  if (!grouped.all.length) {
    host.innerHTML =
      '<div class="dec-items-empty" style="margin:12px 16px">No categories match these events. Go back to step 2 and check Events covered, or try another search.</div>';
    return;
  }
  let html = '';
  const wedChips = muNormalizeWeddingEventChips(d);
  if (d.packageCategory === 'wedding' && grouped.common.length) {
    const brideRows = grouped.common.filter(function (row) {
      return MU_BRIDE_WEDDING_MODULE_IDS.indexOf(row.mod.id) >= 0 && muPackageHasBrideEvents(wedChips);
    });
    const groomRows = grouped.common.filter(function (row) {
      return MU_GROOM_WEDDING_MODULE_IDS.indexOf(row.mod.id) >= 0 && muPackageHasGroomEvents(wedChips);
    });
    const sharedRows = grouped.common.filter(function (row) {
      return MU_SHARED_WEDDING_MODULE_IDS.indexOf(row.mod.id) >= 0 && wedChips.length > 0;
    });
    if (brideRows.length) {
      html +=
        '<p class="mu-cat-sec-h">For the bride (' + brideRows.length + ')</p>' + muRenderCategoryModRows(brideRows);
    }
    if (groomRows.length) {
      html +=
        '<p class="mu-cat-sec-h">For the groom (' + groomRows.length + ')</p>' + muRenderCategoryModRows(groomRows);
    }
    if (sharedRows.length) {
      html +=
        '<p class="mu-cat-sec-h">Family &amp; wedding party — bride &amp; groom (' +
        sharedRows.length +
        ')</p>' +
        muRenderCategoryModRows(sharedRows);
    }
  }
  if (d.packageCategory === 'beauty' && grouped.function && grouped.function.length) {
    const fnLbl = muBeautyServiceSummary(d) || 'this service';
    html +=
      '<p class="mu-cat-sec-h">For ' +
      esc(fnLbl) +
      ' (' +
      grouped.function.length +
      ')</p>' +
      muRenderCategoryModRows(grouped.function);
  }
  if (d.packageCategory === 'beauty' && grouped.common.length) {
    html +=
      '<p class="mu-cat-sec-h">General add-ons (' + grouped.common.length + ')</p>' +
      muRenderCategoryModRows(grouped.common);
  }
  host.innerHTML = html;
  host.querySelectorAll('[data-dec-mod]').forEach(function (row) {
    row.onclick = function () {
      openDecorModulePick(row.getAttribute('data-dec-mod'));
    };
  });
}

function renderDecorItemCard(it, mod, tab) {
  const idx = muFindDraftItemIdx(it.id);
  const row = idx >= 0 ? muPkgWizard.draft.items[idx] : null;
  const isInc = row && row.inclusionType !== 'extra';
  const isExt = row && row.inclusionType === 'extra';
  const incOn = tab === 'included' && isInc;
  const extOn = tab === 'extra' && isExt;
  const qty = row ? Math.max(1, +row.quantity || 1) : 1;
  const showQty = incOn || extOn;
  let extraLbl = '＋ Add-on';
  if (extOn && row.extraPrice) extraLbl = '✓ Add-on<span class="pr">' + inr(row.extraPrice) + ' / ' + esc(row.unit || 'Per Event') + '</span>';
  else if (tab === 'extra') extraLbl = '＋ Add-on<span class="pr">Set price</span>';
  const qtyHtml = showQty
    ? '<div class="dec-qty" data-dec-qty-wrap="' +
      esc(it.id) +
      '"><button type="button" data-dec-qty="' +
      esc(it.id) +
      '" data-delta="-1" aria-label="Decrease">−</button><span>' +
      qty +
      '</span><button type="button" data-dec-qty="' +
      esc(it.id) +
      '" data-delta="1" aria-label="Increase">+</button></div>'
    : '';
  let actionHtml = '';
  if (tab === 'included') {
    if (isExt) {
      actionHtml =
        '<span class="sub">Already added as an add-on</span>' +
        '<button type="button" class="dec-link" data-dec-edit-item="' +
        idx +
        '">Change</button>';
    } else {
      actionHtml =
        '<button type="button" class="dec-act-inc' +
        (incOn ? ' on' : '') +
        '" data-dec-toggle="include" data-cat-id="' +
        esc(it.id) +
        '">' +
        (incOn ? '✓ Included' : '＋ Include') +
        '</button>' +
        (incOn
          ? '<button type="button" class="dec-link" data-dec-edit-item="' + idx + '">Edit people</button>'
          : '');
    }
  } else if (isInc) {
    actionHtml =
      '<span class="sub">Already included in the package</span>' +
      '<button type="button" class="dec-link" data-dec-edit-item="' +
      idx +
      '">Change</button>';
  } else {
    actionHtml =
      '<button type="button" class="dec-act-extra' +
      (extOn ? ' on' : '') +
      '" data-dec-toggle="extra" data-cat-id="' +
      esc(it.id) +
      '">' +
      (extOn ? '✓ Add-on' : extraLbl) +
      '</button>' +
      (extOn
        ? '<button type="button" class="dec-link" data-dec-edit-item="' + idx + '">Edit price</button>'
        : '');
  }
  return (
    '<div class="mu-item-card"><div class="mu-item-thumb" aria-hidden="true">' +
    mod.emoji +
    '</div><div class="mu-item-card-body"><b>' +
    esc(muCatalogItemDisplayName(it)) +
    '</b><div class="blurb">' +
    esc(muCatalogItemDisplayBlurb(it)) +
    '</div><div class="mu-item-actions">' +
    qtyHtml +
    actionHtml +
    '</div></div></div>'
  );
}

function bindDecorItemsPane(host, mod) {
  if (!host || !mod) return;
  host.querySelectorAll('[data-dec-toggle]').forEach(function (btn) {
    btn.onclick = function () {
      const catId = btn.getAttribute('data-cat-id');
      const mode = btn.getAttribute('data-dec-toggle');
      const hit = mod.items.filter(function (x) {
        return x.id === catId;
      })[0];
      if (!hit) return;
      toggleDecorCatalogInclusion(hit, mod, mode);
    };
  });
  host.querySelectorAll('[data-dec-qty]').forEach(function (btn) {
    btn.onclick = function () {
      const catId = btn.getAttribute('data-dec-qty');
      const delta = +btn.getAttribute('data-delta');
      bumpDecorCatalogQty(catId, delta);
    };
  });
  host.querySelectorAll('[data-dec-edit-item]').forEach(function (btn) {
    btn.onclick = function () {
      const idx = +btn.getAttribute('data-dec-edit-item');
      muItemPickCtx.configuringId = idx;
      const it = muPkgWizard.draft.items[idx];
      if (it && it.moduleId) muModulePickCtx.moduleId = it.moduleId;
      renderDecorItemConfig();
      show('muItemConfig');
    };
  });
}

function toggleDecorCatalogInclusion(catalogueItem, mod, mode) {
  const items = muPkgWizard.draft.items || [];
  const idx = muFindDraftItemIdx(catalogueItem.id);
  const wantExtra = mode === 'extra';
  if (idx >= 0) {
    const row = items[idx];
    const sameType = wantExtra ? row.inclusionType === 'extra' : row.inclusionType !== 'extra';
    if (sameType) {
      items.splice(idx, 1);
      muPkgWizard.draft.items = items;
      refreshDecorPkgItemsUi();
      return;
    }
    toast('This item is already in the other list — open Edit to switch.');
    return;
  }
  const type = wantExtra ? 'extra' : 'included';
  items.push({
    moduleId: mod.id,
    catalogueId: catalogueItem.id,
    name: catalogueItem.name,
    inclusionType: type,
    quantity: 1,
    unit: muCatalogueItemDefaultUnit(mod, catalogueItem),
    extraPrice: '',
    description: '',
  });
  muPkgWizard.draft.items = items;
  muItemPickCtx.configuringId = items.length - 1;
  if (type === 'extra') {
    renderDecorItemConfig();
    show('muItemConfig');
    return;
  }
  refreshDecorPkgItemsUi();
}

function bumpDecorCatalogQty(catalogueId, delta) {
  const idx = muFindDraftItemIdx(catalogueId);
  if (idx < 0) return;
  const it = muPkgWizard.draft.items[idx];
  it.quantity = Math.max(1, Math.round(+(it.quantity || 1)) + delta);
  refreshDecorPkgItemsUi();
}

function muIsCustomPackageItem(it) {
  return !!(it && !it.catalogueId);
}

function muCustomItemsForModule(modId, tab, searchQ) {
  const q = (searchQ || '').trim().toLowerCase();
  const items = muPkgWizard.draft.items || [];
  const rows = [];
  let idx;
  for (idx = 0; idx < items.length; idx++) {
    const it = items[idx];
    if (!muIsCustomPackageItem(it) || it.moduleId !== modId) continue;
    const isExtra = it.inclusionType === 'extra';
    if (tab === 'extra' ? !isExtra : isExtra) continue;
    const label = (it.customName || it.name || '').toLowerCase();
    if (q && label.indexOf(q) < 0) continue;
    rows.push({ it: it, idx: idx });
  }
  return rows;
}

function renderDecorCustomItemCard(row, mod, tab) {
  const it = row.it;
  const idx = row.idx;
  const isExtra = it.inclusionType === 'extra';
  const qty = Math.max(1, +it.quantity || 1);
  let extraLbl = 'Extra';
  if (isExtra && it.extraPrice) {
    extraLbl += '<span class="pr">' + inr(it.extraPrice) + ' / ' + esc(it.unit || 'Per Event') + '</span>';
  }
  const blurb = it.description || 'Your custom service — customers see this name in the package.';
  return (
    '<div class="mu-item-card mu-item-custom" data-custom-idx="' +
    idx +
    '"><div class="mu-item-thumb" aria-hidden="true">✨</div><div class="mu-item-card-body"><b>' +
    esc(it.customName || it.name) +
    '<span class="dec-tag-custom">Custom</span></b><div class="blurb">' +
    esc(blurb) +
    '</div><div class="mu-item-actions"><div class="dec-qty"><button type="button" data-dec-custom-qty="' +
    idx +
    '" data-delta="-1" aria-label="Decrease">−</button><span>' +
    qty +
    '</span><button type="button" data-dec-custom-qty="' +
    idx +
    '" data-delta="1" aria-label="Increase">+</button></div>' +
    (tab === 'included'
      ? '<button type="button" class="dec-act-inc on">✓ Include</button>'
      : '<button type="button" class="dec-act-extra on">' +
        extraLbl +
        '</button>') +
    '<button type="button" class="dec-link" data-dec-edit-item="' +
    idx +
    '">Edit</button><button type="button" class="dec-link" data-dec-remove-item="' +
    idx +
    '">Remove</button></div></div></div>'
  );
}

function bindDecorCustomItemCards(host) {
  if (!host) return;
  host.querySelectorAll('[data-dec-custom-qty]').forEach(function (btn) {
    btn.onclick = function () {
      const idx = +btn.getAttribute('data-dec-custom-qty');
      const delta = +btn.getAttribute('data-delta');
      const it = muPkgWizard.draft.items[idx];
      if (!it) return;
      it.quantity = Math.max(1, Math.round(+(it.quantity || 1)) + delta);
      refreshDecorPkgItemsUi();
    };
  });
  host.querySelectorAll('[data-dec-remove-item]').forEach(function (btn) {
    btn.onclick = function () {
      const idx = +btn.getAttribute('data-dec-remove-item');
      const items = muPkgWizard.draft.items || [];
      if (idx < 0 || idx >= items.length) return;
      items.splice(idx, 1);
      muPkgWizard.draft.items = items;
      refreshDecorPkgItemsUi();
      toast('Item removed');
    };
  });
  host.querySelectorAll('[data-dec-edit-item]').forEach(function (btn) {
    btn.onclick = function () {
      const idx = +btn.getAttribute('data-dec-edit-item');
      const it = muPkgWizard.draft.items[idx];
      if (!it) return;
      muItemPickCtx.configuringId = idx;
      if (it.moduleId) muModulePickCtx.moduleId = it.moduleId;
      renderDecorItemConfig();
      show('muItemConfig');
    };
  });
}

function renderDecorItemSummaryBanner() {
  const host = el('muItemSummaryBanner');
  if (!host) return;
  const counts = muPkgCounts(muPkgWizard.draft);
  host.innerHTML =
    '<div class="dec-stat-pill inc"><b>' +
    counts.included +
    '</b>Included</div><div class="dec-stat-pill extra"><b>' +
    counts.extra +
    '</b>Extra</div>';
}

function muRenderSelItemRow(it, idx) {
  const label = it.customName || it.name;
  const isExtra = it.inclusionType === 'extra';
  const tag = isExtra ? 'Extra' : 'Included';
  const custom = muIsCustomPackageItem(it) ? ' <span class="dec-tag-custom">Custom</span>' : '';
  const price = isExtra
    ? it.extraPrice
      ? ' — <b>' + inr(it.extraPrice) + '</b> / ' + esc(it.unit || 'Per Event')
      : ' — <span style="color:#BE185D">add price</span>'
    : '';
  const qty = +it.quantity > 1 ? ' · Qty ' + it.quantity : '';
  return (
    '<div class="dec-sel-row"><span><b>' +
    esc(label) +
    '</b>' +
    custom +
    ' <span class="dec-tag ' +
    (isExtra ? 'extra' : 'inc') +
    '">' +
    tag +
    '</span>' +
    price +
    qty +
    '</span><button type="button" class="dec-link" data-dec-edit-item="' +
    idx +
    '">Configure</button></div>'
  );
}

function bindDecorSelItemRows(host) {
  if (!host) return;
  host.querySelectorAll('[data-dec-edit-item]').forEach(function (btn) {
    btn.onclick = function () {
      const idx = +btn.getAttribute('data-dec-edit-item');
      const it = muPkgWizard.draft.items[idx];
      if (!it) return;
      muItemPickCtx.configuringId = idx;
      muItemPickCtx.moduleId = it.moduleId || muModulePickCtx.moduleId;
      renderDecorItemConfig();
      show('muItemConfig');
    };
  });
}

function renderDecorPkgStep3() {
  setDecorWizProgress(3);
  const d = muPkgWizard.draft;
  muModulePickCtx.moduleId = null;
  renderDecorPkgStep3Banner();
  paintMuPkgCatalogHint();
  renderDecorItemsTabSeg();
  const ctx = muCatalogContextForOwnerPick(d);
  const q = muCategorySearchQuery();
  renderDecorCategoryList(ctx, q);
  renderDecorSelectedItemsSummary(false);
}

function renderDecorSelectedItemsSummary(full) {
  const d = muPkgWizard.draft;
  const host = el(full ? 'muSelectedItemsFull' : 'muSelectedItemsCompact');
  if (!host) return;
  const items = d.items || [];
  const tab = full ? 'all' : muPkgItemsTab();
  const included = [];
  const extra = [];
  let idx;
  for (idx = 0; idx < items.length; idx++) {
    const it = items[idx];
    if (it.inclusionType === 'extra') extra.push({ it: it, idx: idx });
    else included.push({ it: it, idx: idx });
  }
  let rows = tab === 'all' ? included.concat(extra) : tab === 'extra' ? extra : included;
  if (tab === 'all') {
    let html = '';
    if (included.length) {
      html +=
        '<div class="dec-sel-sec"><div class="dec-sel-sec-hd inc">Included</div>' +
        included
          .map(function (row) {
            return muRenderSelItemRow(row.it, row.idx);
          })
          .join('') +
        '</div>';
    }
    if (extra.length) {
      html +=
        '<div class="dec-sel-sec"><div class="dec-sel-sec-hd extra">Extra</div>' +
        extra
          .map(function (row) {
            return muRenderSelItemRow(row.it, row.idx);
          })
          .join('') +
        '</div>';
    }
    host.innerHTML = html || '<p class="sub">No items yet.</p>';
    bindDecorSelItemRows(host);
    return;
  }
  if (!rows.length) {
    host.hidden = true;
    host.innerHTML = '';
    return;
  }
  host.hidden = false;
  const title = tab === 'extra' ? 'Your extra add-ons' : 'Added to package';
  host.innerHTML =
    '<div class="dec-sel-sec"><div class="dec-sel-sec-hd ' +
    tab +
    '">' +
    title +
    '</div>' +
    rows
      .map(function (row) {
        return muRenderSelItemRow(row.it, row.idx);
      })
      .join('') +
    '</div>';
  bindDecorSelItemRows(host);
}

function openDecorModulePick(moduleId) {
  muPkgWizard.activeModuleId = moduleId;
  muModulePickCtx = { moduleId: moduleId, search: '', pickMode: muPkgItemsTab() };
  renderDecorModulePick();
  show('muModPick');
}

function muDefaultInclusionType() {
  if (muModulePickCtx && muModulePickCtx.pickMode === 'extra') return 'extra';
  if (muPkgItemsTab() === 'extra') return 'extra';
  return 'included';
}

function renderDecorModulePick() {
  setDecorWizProgress(3);
  renderDecorItemsTabSeg({
    host: 'muPickItemsTabSeg',
    hint: 'muPickItemsTabHint',
    after: function () {
      renderDecorModulePick();
    },
  });
  const mod = findMakeupModule(muModulePickCtx.moduleId);
  if (!mod) return;
  const title = el('muPickModTitle');
  if (title) title.textContent = mod.name;
  const q = (muModulePickCtx.search || '').trim().toLowerCase();
  const picked = muSelectedInModule(mod.id);
  const tab = muPkgItemsTab();
  const pickedTab = picked.filter(function (it) {
    return tab === 'extra' ? it.inclusionType === 'extra' : it.inclusionType !== 'extra';
  }).length;
  const ctx = muCatalogContextForOwnerPick(muPkgWizard.draft);
  const list = muFilteredModuleItems(mod, ctx, q);
  const customRows = muCustomItemsForModule(mod.id, tab, q);
  const shownCount = list.length + customRows.length;
  let countLine =
    pickedTab + ' selected · ' + shownCount + ' items. Quantity = number of people when unit is Per Person.';
  if (mod.id === 'w04') {
    const chips = muNormalizeWeddingEventChips(muPkgWizard.draft);
    if (muPackageHasBrideEvents(chips) && !muPackageHasGroomEvents(chips)) {
      countLine = 'Bride package: family and bridesmaids. Use Included for people in the package price, or Add-ons to charge per person.';
    } else if (muPackageHasGroomEvents(chips) && !muPackageHasBrideEvents(chips)) {
      countLine = 'Groom package: family and groomsmen. Use Included for people in the package price, or Add-ons to charge per person.';
    } else {
      countLine = 'Family and wedding party for bride and groom. Use Included for people in the package price, or Add-ons to charge per person.';
    }
  }
  el('muPickModCount').textContent = countLine;
  const host = el('muPickModList');
  let html = list
    .map(function (it) {
      return renderDecorItemCard(it, mod, tab);
    })
    .join('');
  if (customRows.length) {
    html += customRows
      .map(function (row) {
        return renderDecorCustomItemCard(row, mod, tab);
      })
      .join('');
  }
  if (!html) {
    host.innerHTML =
      '<p class="dec-items-empty">No items here for your package. Add a custom item below.</p>';
  } else {
    host.innerHTML = html;
    bindDecorItemsPane(host, mod);
    bindDecorCustomItemCards(host);
  }
  el('muPickModSearch').value = muModulePickCtx.search || '';
}

function paintDecorItemConfigLabels(it) {
  const unit = it.unit || 'Per Event';
  const perPerson = unit === 'Per Person' || (it.moduleId === 'w04' && it.inclusionType === 'extra');
  const priceLbl = el('muItemPriceLabel');
  const qtyLbl = el('muItemQtyLabel');
  if (priceLbl) {
    priceLbl.textContent = perPerson && it.inclusionType === 'extra' ? 'Price per person (₹) *' : 'Extra price (₹) *';
  }
  if (qtyLbl) {
    qtyLbl.textContent = perPerson ? 'Number of people' : 'Quantity';
  }
  paintDecorItemCustomerHint(it);
}

function paintDecorItemCustomerHint(it) {
  const host = el('muItemCustomerHint');
  if (!host) return;
  if (!it || it.inclusionType !== 'extra') {
    host.style.display = 'none';
    host.textContent = '';
    return;
  }
  const unit = (el('muItemUnit') && el('muItemUnit').value) || it.unit || 'Per Event';
  const p = Math.round(+(el('muItemExtraPrice') ? el('muItemExtraPrice').value : it.extraPrice) || 0);
  const qty = Math.max(1, Math.round(+(el('muItemQty') ? el('muItemQty').value : it.quantity) || 1));
  if (unit === 'Per Person' && p > 0) {
    host.style.display = 'block';
    host.textContent =
      'Customer sees: ' +
      inr(p) +
      ' per person' +
      (qty > 1 ? ' (up to ' + qty + ' people — up to ' + inr(p * qty) + ' if all booked).' : '.');
    return;
  }
  if (p > 0) {
    host.style.display = 'block';
    host.textContent = 'Customer sees: ' + inr(p) + ' / ' + unit + (qty > 1 ? ' (qty ' + qty + ').' : '.');
    return;
  }
  host.style.display = 'block';
  host.textContent = 'Enter the amount customers pay for this add-on.';
}

function abandonDecorItemConfigIfIncomplete() {
  const idx = muItemPickCtx.configuringId;
  if (idx == null) return;
  const items = muPkgWizard.draft.items || [];
  const it = items[idx];
  if (!it) return;
  if (it.inclusionType === 'extra' && !(+it.extraPrice > 0)) {
    items.splice(idx, 1);
    muPkgWizard.draft.items = items;
  }
  muItemPickCtx.configuringId = null;
}

function muPackageAddOnsValid(items) {
  const list = items || [];
  let bad = null;
  list.some(function (it) {
    if (it.inclusionType === 'extra' && !(+it.extraPrice > 0)) {
      bad = it;
      return true;
    }
    return false;
  });
  return bad;
}

function renderDecorItemConfig() {
  const idx = muItemPickCtx.configuringId;
  const it = idx != null ? muPkgWizard.draft.items[idx] : null;
  if (!it) return;
  el('muItemCfgTitle').textContent = muCatalogItemDisplayName(it);
  el('muIncIncluded').checked = it.inclusionType !== 'extra';
  el('muIncExtra').checked = it.inclusionType === 'extra';
  el('muExtraPriceWrap').hidden = it.inclusionType !== 'extra';
  el('muItemExtraPrice').value = it.extraPrice === '' || it.extraPrice == null ? '' : it.extraPrice;
  el('muItemUnit').innerHTML = MAKEUP_UNITS.map(function (u) {
    return '<option' + (it.unit === u ? ' selected' : '') + '>' + esc(u) + '</option>';
  }).join('');
  el('muItemQty').value = it.quantity || 1;
  el('muItemNote').value = it.description || '';
  paintDecorItemConfigLabels(it);
}

function saveDecorItemConfig() {
  const idx = muItemPickCtx.configuringId;
  const it = muPkgWizard.draft.items[idx];
  if (!it) return;
  it.inclusionType = el('muIncExtra').checked ? 'extra' : 'included';
  if (it.inclusionType === 'extra') {
    const p = Math.round(+el('muItemExtraPrice').value || 0);
    if (!p) {
      toast('Extra price is required for add-ons');
      return;
    }
    it.extraPrice = p;
    it.unit = el('muItemUnit').value;
  } else {
    it.extraPrice = '';
  }
  it.quantity = Math.max(1, Math.round(+el('muItemQty').value || 1));
  it.description = (el('muItemNote').value || '').trim();
  if (muModulePickCtx.moduleId) {
    show('muModPick');
    renderDecorModulePick();
  } else {
    show('muPkgStep3');
  }
  renderDecorPkgStep3();
}

function renderDecorCustomSheetFields() {
  const ctx = muCatalogContextForOwnerPick(muPkgWizard.draft);
  const rows = muModulesForPackage(ctx, '');
  const sel = el('muCustomSheetCategory');
  if (sel) {
    const active = muPkgWizard.activeModuleId;
    sel.innerHTML = rows
      .map(function (row) {
        return (
          '<option value="' +
          esc(row.mod.id) +
          '"' +
          (row.mod.id === active ? ' selected' : '') +
          '>' +
          row.mod.emoji +
          ' ' +
          esc(row.mod.name) +
          '</option>'
        );
      })
      .join('');
  }
  const unitSel = el('muCustomSheetUnit');
  if (unitSel) {
    unitSel.innerHTML = MAKEUP_UNITS.map(function (u) {
      return '<option>' + esc(u) + '</option>';
    }).join('');
  }
  const inc = muPkgItemsTab() !== 'extra';
  if (el('muCustomSheetInc')) el('muCustomSheetInc').checked = inc;
  if (el('muCustomSheetExtra')) el('muCustomSheetExtra').checked = !inc;
  if (el('muCustomExtraWrap')) el('muCustomExtraWrap').hidden = inc;
}

function openDecorCustomItemSheet() {
  renderDecorCustomSheetFields();
  if (el('muCustomSheetName')) el('muCustomSheetName').value = '';
  if (el('muCustomSheetLocation')) el('muCustomSheetLocation').value = '';
  if (el('muCustomSheetQty')) el('muCustomSheetQty').value = '1';
  if (el('muCustomSheetExtraPrice')) el('muCustomSheetExtraPrice').value = '';
  if (el('muCustomSheetNote')) el('muCustomSheetNote').value = '';
  decOpenOverlay('muCustomItemOverlay');
}

function saveDecorCustomItemFromSheet() {
  const name = (el('muCustomSheetName').value || '').trim();
  if (!name) {
    toast('Enter item name');
    return;
  }
  const modId = el('muCustomSheetCategory').value;
  const mod = findMakeupModule(modId);
  if (!mod) {
    toast('Pick a category');
    return;
  }
  const isExtra = el('muCustomSheetExtra').checked;
  const placement = (el('muCustomSheetLocation').value || '').trim();
  const note = (el('muCustomSheetNote').value || '').trim();
  let extraPrice = '';
  if (isExtra) {
    const p = Math.round(+el('muCustomSheetExtraPrice').value || 0);
    if (!p) {
      toast('Extra price is required');
      return;
    }
    extraPrice = p;
  }
  muPkgWizard.draft.items = muPkgWizard.draft.items || [];
  const descParts = [];
  if (placement) descParts.push('Placement: ' + placement);
  if (note) descParts.push(note);
  muPkgWizard.draft.items.push({
    moduleId: mod.id,
    catalogueId: '',
    customName: name,
    name: name,
    inclusionType: isExtra ? 'extra' : 'included',
    quantity: Math.max(1, Math.round(+el('muCustomSheetQty').value || 1)),
    unit: el('muCustomSheetUnit').value || 'Per Event',
    extraPrice: extraPrice,
    description: descParts.join(' · '),
  });
  decCloseOverlay('muCustomItemOverlay');
  refreshDecorPkgItemsUi();
  toast('Custom item added');
}

function addDecorCustomItem() {
  const name = (el('muCustomItemName').value || '').trim();
  if (!name) {
    toast('Enter custom item name');
    return;
  }
  const mod = findMakeupModule(muModulePickCtx.moduleId);
  if (!mod) return;
  muPkgWizard.draft.items = muPkgWizard.draft.items || [];
  const type = muDefaultInclusionType();
  muPkgWizard.draft.items.push({
    moduleId: mod.id,
    catalogueId: '',
    customName: name,
    name: name,
    inclusionType: type,
    quantity: 1,
    unit: 'Per Event',
    extraPrice: '',
    description: '',
  });
  el('muCustomItemName').value = '';
  muItemPickCtx.configuringId = muPkgWizard.draft.items.length - 1;
  renderDecorItemConfig();
  show('muItemConfig');
  if (type !== 'extra') {
    el('muIncIncluded').checked = true;
    el('muIncExtra').checked = false;
    el('muExtraPriceWrap').hidden = true;
  } else {
    el('muIncIncluded').checked = false;
    el('muIncExtra').checked = true;
    el('muExtraPriceWrap').hidden = false;
  }
}

function renderDecorPkgStep4() {
  setDecorWizProgress(4);
  const d = muPkgWizard.draft;
  const lvl = d.level || 'Standard';
  const priceLab = el('muPkgPriceLabel');
  if (priceLab) priceLab.textContent = lvl + ' package amount (₹) *';
  const intro = el('muPkgPriceIntro');
  if (intro) {
    intro.textContent =
      'Price for this ' + lvl + ' package. Add a separate package card for each level (Basic, Standard, Premium).';
  }
  const lp = d.listPrice;
  el('muPkgListPrice').value = lp === '' || lp == null ? '' : lp;
  el('muOfferOn').checked = !!d.offerEnabled;
  el('muOfferFields').hidden = !d.offerEnabled;
  el('muOfferPct').value = d.discountPercent === '' || d.discountPercent == null ? '' : d.discountPercent;
  if (!d.gstTreatment) d.gstTreatment = 'Included';
  const gstT = d.gstTreatment || 'Included';
  const gstInc = el('muPkgGstIncluded');
  if (gstInc) {
    gstInc.checked = gstT === 'Included';
    const extra = el('muPkgGstExtraOpts');
    if (extra) extra.hidden = gstT === 'Included';
    const mode = gstT === 'Not Applicable' ? 'Not Applicable' : 'Additional';
    document.querySelectorAll('input[name="muPkgGstMode"]').forEach(function (r) {
      r.checked = r.value === mode;
    });
  }
  paintDecorTierPreview();
}

function muOfferPctFromUi(draft) {
  const d = draft || muPkgWizard.draft || {};
  const offerOn = el('muOfferOn') ? el('muOfferOn').checked : !!d.offerEnabled;
  if (!offerOn) return 0;
  const raw = el('muOfferPct') ? el('muOfferPct').value : d.discountPercent;
  const n = Math.round(+raw);
  return n >= 1 && n <= 90 ? n : 0;
}

function muBasePriceFromUi(draft) {
  const d = draft || muPkgWizard.draft || {};
  const raw = el('muPkgListPrice') ? el('muPkgListPrice').value : d.listPrice;
  return Math.round(+raw || 0);
}

function paintDecorTierPreview() {
  const d = muPkgWizard.draft;
  const base = muBasePriceFromUi(d);
  const pct = muOfferPctFromUi(d);
  const offerOn = el('muOfferOn') ? el('muOfferOn').checked : !!d.offerEnabled;
  const live = el('muOfferLivePreview');
  if (live) {
    if (!offerOn) {
      live.hidden = true;
      live.innerHTML = '';
    } else if (!base) {
      live.hidden = false;
      live.innerHTML = '<p class="sub" style="margin:0">Enter the package amount above first.</p>';
    } else if (!pct) {
      live.hidden = false;
      live.innerHTML = '<p class="sub" style="margin:0">Type discount % — original and offer price will show here.</p>';
    } else {
      const off = muPriceAfterOffer(base, pct);
      live.hidden = false;
      live.innerHTML =
        '<p class="lbl">Customer sees</p><div class="mu-offer-price"><s>' +
        inr(base) +
        '</s><b>' +
        inr(off) +
        '</b><span class="mu-off">-' +
        pct +
        '%</span></div>';
    }
  }
  const host = el('muTierPreview');
  if (!host) return;
  if (!base) {
    host.innerHTML = '<p class="sub">Enter the package amount above.</p>';
    return;
  }
  const off = muPriceAfterOffer(base, pct);
  host.innerHTML =
    '<p class="lbl" style="margin:0 0 8px">Summary</p><div class="dec-tier-row"><span>' +
    esc(d.level || 'Standard') +
    ' package</span><span class="mu-offer-price">' +
    (pct
      ? '<s>' + inr(base) + '</s> <b>' + inr(off) + '</b> <span class="mu-off">-' + pct + '%</span>'
      : '<b>' + inr(base) + '</b>') +
    '</span></div>';
  paintDecorPkgGstPreview();
}

function syncDecorTierFromInputs() {
  const d = muPkgWizard.draft;
  const raw = el('muPkgListPrice') ? el('muPkgListPrice').value : '';
  d.listPrice = raw === '' ? '' : Math.round(+raw);
  const key = muLevelClass(d.level);
  d.tierPrices = { basic: '', standard: '', premium: '' };
  if (+d.listPrice > 0) d.tierPrices[key] = d.listPrice;
  d.offerEnabled = !!el('muOfferOn').checked;
  if (d.offerEnabled) {
    const offerRaw = el('muOfferPct').value;
    d.discountPercent = offerRaw === '' ? '' : Math.round(+offerRaw);
  } else {
    d.discountPercent = '';
  }
  syncDecorPkgGstFromUi();
  paintDecorTierPreview();
}

function renderDecorPkgStep5() {
  syncDecorPkgGstFromUi();
  setDecorWizProgress(5);
  const d = muPkgWizard.draft;
  const pr = muPkgListPrice(d);
  const counts = muPkgCounts(d);
  const inc = (d.items || []).filter(function (it) {
    return it.inclusionType !== 'extra';
  });
  const extra = (d.items || []).filter(function (it) {
    return it.inclusionType === 'extra';
  });
  let html =
    '<div class="' +
    muPkgHeroClass(d).trim() +
    '">' +
    (muPkgHasCoverPhoto(d) ? '' : d.images && d.images[0] ? d.images[0] : '🎀') +
    '</div><h2 style="margin:8px 0;font-size:18px;color:var(--mu-navy)">' +
    esc(d.name) +
    '</h2><div class="mu-pkg-chips" style="margin:8px 0">' +
    '<span class="mu-pkg-level ' +
    muLevelClass(d.level) +
    '">' +
    esc(d.level || 'Standard') +
    '</span>' +
    muPkgCardEventChipsHtml(d) +
    '</div><p class="sub">' +
    esc(muPkgSummaryLine(d)) +
    '</p><div class="mu-preview-price">' +
    (pr.pct
      ? '<s>' + inr(pr.base) + '</s> <b>' + inr(pr.offer) + '</b> <span class="mu-off">-' + pr.pct + '%</span>'
      : '<b>' + inr(pr.base) + '</b>') +
    '</div>' +
    muGstListingHtml(d.gstTreatment);
  html +=
    '<p class="mu-sec-h">Package price</p><div class="dec-tier-row"><span>' +
    esc(d.level || 'Standard') +
    '</span><span class="mu-offer-price">' +
    (pr.pct
      ? '<s>' + inr(pr.base) + '</s> <b>' + inr(pr.offer) + '</b> <span class="mu-off">-' + pr.pct + '%</span>'
      : '<b>' + inr(pr.base) + '</b>') +
    '</span></div>';
  html += '<p class="mu-sec-h">Included in package (' + inc.length + ')</p>';
  if (!inc.length) {
    html += '<p class="sub" style="margin:0 0 12px">No included items yet.</p>';
  } else {
    muGroupItemsByModule(inc).forEach(function (grp) {
      html +=
        '<div class="mu-preview-cat"><p class="mu-preview-cat-h"><span aria-hidden="true">' +
        grp.emoji +
        '</span> ' +
        esc(grp.title) +
        '</p><ul class="dec-ul">';
      grp.items.forEach(function (it) {
        html += '<li>' + esc(muPackageItemLabel(it)) + '</li>';
      });
      html += '</ul></div>';
    });
  }
  html += '<p class="mu-sec-h">Optional add-ons (' + extra.length + ')</p>';
  if (!extra.length) {
    html += '<p class="sub" style="margin:0">No extra add-ons.</p>';
  } else {
    muGroupItemsByModule(extra).forEach(function (grp) {
      html +=
        '<div class="mu-preview-cat"><p class="mu-preview-cat-h"><span aria-hidden="true">' +
        grp.emoji +
        '</span> ' +
        esc(grp.title) +
        '</p><ul class="dec-ul">';
      grp.items.forEach(function (it) {
        const unit = it.unit || 'Per Event';
        const qty = Math.max(1, +it.quantity || 1);
        let line =
          esc(muPackageItemLabel(it)) + ' — ' + inr(it.extraPrice) + ' / ' + esc(unit);
        if (unit === 'Per Person' && qty > 1) {
          line += ' <span class="sub">(up to ' + inr(Math.round(+it.extraPrice * qty)) + ')</span>';
        }
        html += '<li>' + line + '</li>';
      });
      html += '</ul></div>';
    });
  }
  el('muPkgPreviewBody').innerHTML = html;
}

function validateDecorPkgStep(step) {
  const d = muPkgWizard.draft;
  if (step === 1 && !d.packageCategory) {
    toast('Select a package category');
    return false;
  }
  if (step === 2) {
    syncDecorPkgEventTypesFromCategory(d);
    if (!d.level || MAKEUP_PKG_LEVELS.indexOf(d.level) < 0) {
      toast('Select package level (Basic, Standard or Premium)');
      return false;
    }
    if (d.packageCategory === 'wedding') {
      const chips = muNormalizeWeddingEventChips(d);
      if (!chips.length) {
        toast('Select at least one wedding event (Bride Wedding, etc.)');
        return false;
      }
      muSyncPackageKindFromChips(d);
      d.traditionTags = [];
      d.traditionOtherText = '';
    } else if (d.packageCategory === 'beauty') {
      d.traditionTags = [];
      d.traditionOtherText = '';
      d.weddingEventChips = [];
      if (el('muBeautyServiceOther')) {
        d.beautyServiceOtherText = el('muBeautyServiceOther').value;
        d.otherFunctionOtherText = d.beautyServiceOtherText;
      }
      const bKey = muBeautyServiceKey(d);
      if (!bKey) {
        toast('Select beauty service type');
        return false;
      }
      d.beautyServiceType = bKey;
      d.otherFunctionType = bKey;
      if (bKey === 'other' && !(d.beautyServiceOtherText || '').trim()) {
        toast('Specify grooming service type');
        return false;
      }
      if (bKey !== 'other') {
        d.beautyServiceOtherText = '';
        d.otherFunctionOtherText = '';
      }
    }
    if (!(d.name || '').trim()) {
      toast('Package name is required');
      return false;
    }
    d.name = d.name.trim();
  }
  if (step === 3) {
    if (!(d.items || []).length) {
      toast('Add at least one makeup item');
      return false;
    }
    const badAddon = muPackageAddOnsValid(d.items);
    if (badAddon) {
      toast('Set price per person (₹) for each add-on — tap the item and Save');
      return false;
    }
  }
  if (step === 4) {
    syncDecorTierFromInputs();
    const badAddon = muPackageAddOnsValid(d.items);
    if (badAddon) {
      toast('Each add-on needs a price — go back to items and Edit');
      return false;
    }
    if (!(+d.listPrice > 0)) {
      toast('Enter package amount (₹)');
      return false;
    }
    if (d.offerEnabled) {
      const n = Math.round(+d.discountPercent);
      if (!(n >= 1 && n <= 90)) {
        toast('Discount must be 1–90%');
        return false;
      }
    }
  }
  return true;
}

function saveDecorPackage(status) {
  const d = muPkgWizard.draft;
  d.status = status || 'live';
  if (!d.id) d.id = uid('dpkg');
  const i = store.makeupMenu.catPackages.findIndex(function (p) {
    return p.id === d.id;
  });
  const copy = JSON.parse(JSON.stringify(d));
  if (i >= 0) store.makeupMenu.catPackages[i] = copy;
  else store.makeupMenu.catPackages.unshift(copy);
  saveStore();
  if (status === 'live') {
    renderDecorPkgSuccess(copy);
    show('muPkgSuccess');
  } else {
    toast('Draft saved');
    makeupMenuOpenHub();
  }
}

function renderDecorPkgSuccess(pkg) {
  el('muSuccessCard').innerHTML =
    '<b>' + esc(pkg.name) + '</b><p class="sub">' + esc(muPkgSummaryLine(pkg)) + '</p>';
}

function bindMakeupPackageUi() {
  bindClick('muAddPackageBtn', function () {
    startDecorPackageWizard(null);
  });
  bindClick('muTabPackages', function () {
    store.makeupMenu.hubTab = 'packages';
    renderMakeupHub();
  });
  bindClick('muTabServices', function () {
    store.makeupMenu.hubTab = 'services';
    renderMakeupHub();
  });
  bindClick('muPkgStep1Next', function () {
    if (!validateDecorPkgStep(1)) return;
    renderDecorPkgStep2();
    show('muPkgStep2');
  });
  bindClick('muPkgStep1Back', function () {
    makeupMenuOpenHub();
  });
  bindClick('muPkgChangeCategory', function () {
    show('muPkgStep1');
  });
  bindClick('muPkgStep2Back', function () {
    renderDecorPkgStep1();
    show('muPkgStep1');
  });
  bindClick('muPkgStep2Back2', function () {
    renderDecorPkgStep1();
    show('muPkgStep1');
  });
  bindClick('muPkgStep2Next', function () {
    muPkgWizard.draft.name = (el('muPkgName').value || '').trim();
    muPkgWizard.draft.description = (el('muPkgDesc').value || '').trim();
    if (el('muBeautyServiceOther')) {
      muPkgWizard.draft.beautyServiceOtherText = el('muBeautyServiceOther').value;
      muPkgWizard.draft.otherFunctionOtherText = muPkgWizard.draft.beautyServiceOtherText;
    }
    if (!validateDecorPkgStep(2)) return;
    const pruned = muPrunePackageItemsForWeddingEvents(muPkgWizard.draft, muIsCustomPackageItem);
    if (pruned > 0) {
      toast('Removed ' + pruned + ' item(s) that do not match selected events');
    }
    renderDecorPkgStep3();
    show('muPkgStep3');
  });
  bindOnInput('muPkgName', updateDecorPkgNamePreview);
  bindClick('muPkgCoverUpload', function () {
    toggleDecorPkgImageSlot(0);
  });
  bindClick('muPkgAddImage', addDecorPkgImageSlot);
  bindClick('muPkgStep3Back', function () {
    renderDecorPkgStep2();
    show('muPkgStep2');
  });
  bindClick('muPkgStep3BackFoot', function () {
    renderDecorPkgStep2();
    show('muPkgStep2');
  });
  bindClick('muPkgStep3Next', function () {
    if (!validateDecorPkgStep(3)) return;
    renderDecorPkgStep4();
    show('muPkgStep4');
  });
  bindClick('muPkgStep3Change', function () {
    renderDecorPkgStep2();
    show('muPkgStep2');
  });
  bindOnInput('muModSearch', function () {
    renderDecorPkgStep3();
  });
  bindClick('muOpenCustomItem', openDecorCustomItemSheet);
  bindClick('muPickOpenCustom', openDecorCustomItemSheet);
  bindClick('muCustomClose', function () {
    decCloseOverlay('muCustomItemOverlay');
  });
  bindClick('muCustomSave', saveDecorCustomItemFromSheet);
  bindClick('muCustomSheetInc', function () {
    el('muCustomSheetExtra').checked = false;
    el('muCustomExtraWrap').hidden = true;
  });
  bindClick('muCustomSheetExtra', function () {
    el('muCustomSheetInc').checked = false;
    el('muCustomExtraWrap').hidden = false;
  });
  bindClick('muModPickBack', function () {
    show('muPkgStep3');
    renderDecorPkgStep3();
  });
  bindClick('muModPickDone', function () {
    show('muPkgStep3');
    renderDecorPkgStep3();
  });
  bindOnInput('muPickModSearch', function () {
    muModulePickCtx.search = el('muPickModSearch').value;
    renderDecorModulePick();
  });
  bindClick('muCustomItemAdd', addDecorCustomItem);
  bindClick('muItemCfgBack', function () {
    abandonDecorItemConfigIfIncomplete();
    renderDecorPkgStep3();
    if (muModulePickCtx.moduleId) {
      renderDecorModulePick();
      show('muModPick');
    } else show('muPkgStep3');
  });
  bindClick('muItemCfgSave', saveDecorItemConfig);
  bindClick('muIncIncluded', function () {
    el('muIncExtra').checked = false;
    el('muExtraPriceWrap').hidden = true;
    const idx = muItemPickCtx.configuringId;
    const it = idx != null ? muPkgWizard.draft.items[idx] : null;
    if (it) paintDecorItemConfigLabels(it);
  });
  bindClick('muIncExtra', function () {
    el('muIncIncluded').checked = false;
    el('muExtraPriceWrap').hidden = false;
    const idx = muItemPickCtx.configuringId;
    const it = idx != null ? muPkgWizard.draft.items[idx] : null;
    if (it) {
      if (!it.unit || it.unit === 'Per Event') {
        const mod = findMakeupModule(it.moduleId);
        it.unit = muCatalogueItemDefaultUnit(mod, { name: it.name });
        el('muItemUnit').innerHTML = MAKEUP_UNITS.map(function (u) {
          return '<option' + (it.unit === u ? ' selected' : '') + '>' + esc(u) + '</option>';
        }).join('');
      }
      paintDecorItemConfigLabels(it);
    }
  });
  bindOnInput('muItemExtraPrice', function () {
    const idx = muItemPickCtx.configuringId;
    const it = idx != null ? muPkgWizard.draft.items[idx] : null;
    if (it) paintDecorItemCustomerHint(it);
  });
  bindOnInput('muItemQty', function () {
    const idx = muItemPickCtx.configuringId;
    const it = idx != null ? muPkgWizard.draft.items[idx] : null;
    if (it) paintDecorItemCustomerHint(it);
  });
  bindOnInput('muItemUnit', function () {
    const idx = muItemPickCtx.configuringId;
    const it = idx != null ? muPkgWizard.draft.items[idx] : null;
    if (it) {
      it.unit = el('muItemUnit').value;
      paintDecorItemConfigLabels(it);
    }
  });
  bindClick('muPkgStep4Back', function () {
    renderDecorPkgStep3();
    show('muPkgStep3');
  });
  bindClick('muPkgStep4Back2', function () {
    renderDecorPkgStep3();
    show('muPkgStep3');
  });
  bindClick('muPkgStep4Next', function () {
    if (!validateDecorPkgStep(4)) return;
    renderDecorPkgStep5();
    show('muPkgStep5');
  });
  bindOnInput('muPkgListPrice', syncDecorTierFromInputs);
  bindOnInput('muOfferPct', syncDecorTierFromInputs);
  bindClick('muOfferOn', function () {
    el('muOfferFields').hidden = !el('muOfferOn').checked;
    syncDecorTierFromInputs();
  });
  bindClick('muPkgGstIncluded', function () {
    paintDecorPkgGstPreview();
  });
  document.querySelectorAll('input[name="muPkgGstMode"]').forEach(function (r) {
    r.addEventListener('change', function () {
      paintDecorPkgGstPreview();
    });
  });
  bindClick('muPkgStep5Back', function () {
    renderDecorPkgStep4();
    show('muPkgStep4');
  });
  bindClick('muPkgPublish', function () {
    if (!validateDecorPkgStep(4)) return;
    saveDecorPackage('live');
  });
  bindClick('muPkgSaveDraft', function () {
    saveDecorPackage('draft');
  });
  bindClick('muPkgSuccessDone', function () {
    makeupMenuOpenHub();
  });
  bindClick('muHubBack', function () {
    show('photoDash');
  });
}