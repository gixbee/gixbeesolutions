/** Individual makeup services — one price per service (not package tiers). */

const DEC_SVC_SETUP = ['Included', 'Extra', 'Not applicable'];
const DEC_SVC_TRANSPORT = ['Included', 'Extra', 'Not applicable'];
const DEC_SVC_MAX_PHOTOS = 3;

let muSvcWizard = { editId: null, draft: null, catSearch: '', audience: 'women' };

function muSvcDefaultSlotEmoji(categoryId) {
  const def = findIndividualServiceDef(categoryId);
  if (def) return def.emoji;
  const mod = findMakeupModule(categoryId);
  return mod ? mod.emoji : '🖼️';
}

function muSvcDisplayName(s) {
  if (!s) return 'Service';
  const def = findIndividualServiceDef(s.categoryId);
  if (def) return def.name;
  const mod = findMakeupModule(s.categoryId);
  if (mod && mod.name) return mod.name;
  return (s.name || '').trim() || 'Service';
}

function muSvcSyncNameFromCategory(d) {
  if (!d) return;
  d.name = muSvcDisplayName(d);
}

function ensureDecorSvcImages(d) {
  if (!d) return;
  const em = muSvcDefaultSlotEmoji(d.categoryId);
  if (!d.images || d.images.length !== DEC_SVC_MAX_PHOTOS) {
    const prev = d.images || [];
    const up = d.imageUploaded || [];
    d.images = [];
    d.imageUploaded = [];
    let i;
    for (i = 0; i < DEC_SVC_MAX_PHOTOS; i++) {
      d.imageUploaded.push(!!up[i]);
      d.images.push(prev[i] || em);
    }
  }
  while (d.imageUploaded.length < d.images.length) d.imageUploaded.push(false);
  while (d.images.length < d.imageUploaded.length) d.images.push(em);
}

function muSvcUploadedCount(d) {
  ensureDecorSvcImages(d);
  let n = 0;
  d.imageUploaded.forEach(function (on) {
    if (on) n++;
  });
  return n;
}

function muSvcSuggestedPrice(categoryId) {
  const def = findIndividualServiceDef(categoryId);
  const n = def && def.suggestedPrice != null ? Math.round(+def.suggestedPrice) : 0;
  return n > 0 ? n : '';
}

function muSvcApplySuggestedPrice(d, previousCategoryId) {
  if (!d) return;
  const prev = muSvcSuggestedPrice(previousCategoryId);
  const next = muSvcSuggestedPrice(d.categoryId);
  const cur = d.price === '' || d.price == null ? '' : Math.round(+d.price);
  if (cur === '' || (prev !== '' && cur === prev)) d.price = next;
}

function muSvcDefaultPriceUnit(categoryId) {
  const def = findIndividualServiceDef(categoryId);
  if (!def) return 'Per Session';
  if (
    def.id === 'ind_bridal_makeup' ||
    def.id === 'ind_party_makeup' ||
    def.id === 'ind_saree_draping' ||
    def.id === 'ind_mehendi'
  ) {
    return 'Per Event';
  }
  return 'Per Session';
}

function newDecorServiceDraft() {
  const em = '✨';
  return {
    categoryId: '',
    name: '',
    description: '',
    images: [em, em, em],
    imageUploaded: [false, false, false],
    price: '',
    priceUnit: 'Per Session',
    offerEnabled: false,
    discountPercent: '',
    gstTreatment: 'Included',
    setupIncluded: 'Included',
    transport: 'Extra',
    status: 'live',
  };
}

function muSvcResolvedPrice(s) {
  if (!s) return { base: 0, offer: 0, pct: 0, unit: 'Per Event' };
  let base = Math.round(+(s.price || 0));
  if (!base && s.tierPrices) {
    const t = s.tierPrices;
    base = Math.round(+(t.standard || t.basic || t.premium || 0));
  }
  const pct = s.offerEnabled ? Math.min(90, Math.max(0, Math.round(+s.discountPercent || 0))) : 0;
  const offer = pct ? Math.max(0, Math.round((base * (100 - pct)) / 100)) : base;
  return { base: base, offer: offer, pct: pct, unit: s.priceUnit || 'Per Event' };
}

function findDecorService(id) {
  return (store.makeupMenu.individualServices || []).find(function (s) {
    return s.id === id;
  });
}

function setDecorSvcProgress(step) {
  const active = document.querySelector('.scr.on .mu-svc-progress');
  if (active) {
    let i;
    for (i = 0; i < 4; i++) {
      const dot = active.children[i];
      if (!dot) continue;
      dot.classList.remove('done', 'on');
      if (i < step - 1) dot.classList.add('done');
      else if (i === step - 1) dot.classList.add('on');
    }
  }
  const lab = document.querySelector('.scr.on .mu-svc-step');
  if (lab) lab.textContent = 'Step ' + step + ' of 4';
}

function startDecorServiceWizard(editId) {
  muSvcWizard.editId = editId || null;
  muSvcWizard.catSearch = '';
  muSvcWizard.audience = 'women';
  const src = editId ? findDecorService(editId) : null;
  muSvcWizard.draft = src ? JSON.parse(JSON.stringify(src)) : newDecorServiceDraft();
  if (editId) muSvcWizard.draft.categoryId = muNormalizeIndividualCategoryId(muSvcWizard.draft.categoryId);
  const startDef = findIndividualServiceDef(muSvcWizard.draft.categoryId);
  if (startDef && startDef.audience === 'men') muSvcWizard.audience = 'men';
  delete muSvcWizard.draft.traditionTags;
  delete muSvcWizard.draft.traditionOtherText;
  if (muSvcWizard.draft.tierPrices && !muSvcWizard.draft.price) {
    const t = muSvcWizard.draft.tierPrices;
    muSvcWizard.draft.price = Math.round(+(t.standard || t.basic || t.premium || 0)) || '';
    delete muSvcWizard.draft.tierPrices;
  }
  if (!muSvcWizard.draft.priceUnit) {
    muSvcWizard.draft.priceUnit = muSvcDefaultPriceUnit(muSvcWizard.draft.categoryId);
  }
  ensureDecorSvcImages(muSvcWizard.draft);
  if (!muSvcWizard.draft.gstTreatment) muSvcWizard.draft.gstTreatment = 'Included';
  delete muSvcWizard.draft.designs;
  muSvcSyncNameFromCategory(muSvcWizard.draft);
  renderDecorSvcStep1();
  show('muSvcStep1');
}

function renderDecorIndividualList() {
  const list = store.makeupMenu.individualServices || [];
  const host = el('muSvcList');
  if (!host) return;
  if (!list.length) {
    host.innerHTML =
      '<div class="mu-empty"><div class="mu-empty-ico">✨</div><b>No individual services yet</b><p class="sub">Add salon services at one price — facial, haircut, threading, men\'s grooming, and more.</p></div>';
    return;
  }
  host.innerHTML = list
    .map(function (s) {
      const def = findIndividualServiceDef(s.categoryId);
      const mod = def ? null : findMakeupModule(s.categoryId);
      const pr = muSvcResolvedPrice(s);
      const priceLine = pr.pct
        ? '<span class="mu-pkg-price"><s>' + inr(pr.base) + '</s> ' + inr(pr.offer) + ' <span class="mu-off">-' + pr.pct + '%</span></span>'
        : '<span class="mu-pkg-price">' + inr(pr.base) + '</span>';
      const thumb =
        s.imageUploaded && s.imageUploaded[0] ? '📷' : def ? def.emoji : mod ? mod.emoji : '✨';
      return (
        '<article class="mu-pkg-card"><div class="mu-pkg-thumb">' +
        thumb +
        '</div><div><b>' +
        esc(muSvcDisplayName(s)) +
        '</b><p class="sub">' +
        esc(pr.unit) +
        '</p>' +
        priceLine +
        '<div class="mu-card-actions"><button type="button" data-svc-edit="' +
        esc(s.id) +
        '">Edit</button></div></div></article>'
      );
    })
    .join('');
  host.querySelectorAll('[data-svc-edit]').forEach(function (btn) {
    btn.onclick = function () {
      startDecorServiceWizard(btn.getAttribute('data-svc-edit'));
    };
  });
}

function muSvcCatSection(title, defs, selectedId) {
  if (!defs.length) return '';
  return (
    (title ? '<p class="mu-cat-sec-h">' + esc(title) + '</p>' : '') +
    defs
      .map(function (d) {
        const on = selectedId === d.id;
        return (
          '<button type="button" class="mu-mod-row' +
          (on ? ' on' : '') +
          '" data-svc-cat="' +
          esc(d.id) +
          '"><span class="mu-mod-ico" aria-hidden="true">' +
          d.emoji +
          '</span><span style="flex:1;min-width:0"><b>' +
          esc(d.name) +
          '</b>' +
          (d.blurb ? '<small>' + esc(d.blurb) + '</small>' : '') +
          '</span></button>'
        );
      })
      .join('')
  );
}

function renderDecorSvcStep1() {
  setDecorSvcProgress(1);
  const q = (muSvcWizard.catSearch || '').trim().toLowerCase();
  const host = el('muSvcCatList');
  const audience = muSvcWizard.audience === 'men' ? 'men' : 'women';
  muSvcWizard.audience = audience;
  document.querySelectorAll('[data-svc-audience]').forEach(function (btn) {
    btn.classList.toggle('on', btn.getAttribute('data-svc-audience') === audience);
  });
  const sel = muSvcWizard.draft.categoryId || '';
  const def = findIndividualServiceDef(sel);
  const hint = el('muSvcCatHint');
  if (hint) {
    hint.textContent = def && def.audience === audience
      ? 'Selected: ' + def.name
      : 'Pick one ' + (audience === 'men' ? 'Men' : 'Women') + ' service.';
  }
  const list = muIndividualServiceDefs(q).filter(function (d) {
    return d.audience === audience;
  });
  host.innerHTML = list.length
    ? muSvcCatSection('', list, sel)
    : '<p class="mu-items-empty" style="margin:12px 16px">No service matches your search.</p>';
  host.querySelectorAll('[data-svc-cat]').forEach(function (btn) {
    btn.onclick = function () {
      const next = btn.getAttribute('data-svc-cat');
      const d = muSvcWizard.draft;
      const was = d.categoryId;
      d.categoryId = next;
      if (was !== next) {
        d.priceUnit = muSvcDefaultPriceUnit(next);
        muSvcApplySuggestedPrice(d, was);
        const nextDef = findIndividualServiceDef(next);
        if (nextDef && nextDef.blurb && !(d.description || '').trim()) {
          d.description = nextDef.blurb;
        }
        const em = muSvcDefaultSlotEmoji(next);
        if (!muSvcUploadedCount(d)) {
          d.images = [em, em, em];
          d.imageUploaded = [false, false, false];
        }
      }
      muSvcSyncNameFromCategory(d);
      renderDecorSvcStep1();
    };
  });
  if (el('muSvcCatSearch')) el('muSvcCatSearch').value = muSvcWizard.catSearch || '';
}

function renderDecorSvcPhotoGrid() {
  const d = muSvcWizard.draft;
  ensureDecorSvcImages(d);
  const host = el('muSvcPhotoGrid');
  if (!host) return;
  let html = '';
  let i;
  for (i = 0; i < DEC_SVC_MAX_PHOTOS; i++) {
    const on = !!d.imageUploaded[i];
    html +=
      '<button type="button" class="mu-svc-photo-slot' +
      (on ? ' on' : '') +
      '" data-svc-img="' +
      i +
      '"><span>' +
      (on ? '📷' : d.images[i] || '🖼️') +
      '</span>' +
      (on ? 'Photo ' + (i + 1) : 'Add photo') +
      '</button>';
  }
  host.innerHTML = html;
  host.querySelectorAll('[data-svc-img]').forEach(function (btn) {
    btn.onclick = function () {
      toggleDecorSvcImageSlot(+btn.getAttribute('data-svc-img'));
    };
  });
}

function toggleDecorSvcImageSlot(idx) {
  const d = muSvcWizard.draft;
  ensureDecorSvcImages(d);
  d.imageUploaded[idx] = !d.imageUploaded[idx];
  if (d.imageUploaded[idx]) {
    const em = muSvcDefaultSlotEmoji(d.categoryId);
    if (!d.images[idx] || d.images[idx] === em) d.images[idx] = '🖼️';
  }
  renderDecorSvcPhotoGrid();
  toast(d.imageUploaded[idx] ? 'Photo ' + (idx + 1) + ' added (demo).' : 'Photo removed.');
}

function renderDecorSvcStep2() {
  setDecorSvcProgress(2);
  const d = muSvcWizard.draft;
  ensureDecorSvcImages(d);
  d.categoryId = muNormalizeIndividualCategoryId(d.categoryId);
  const def = findIndividualServiceDef(d.categoryId);
  const mod = def ? null : findMakeupModule(d.categoryId);
  const label = def ? def.name : mod ? mod.name : '—';
  el('muSvcCatBanner').textContent = label;
  const priceSec = el('muSvcPriceSecTitle');
  if (priceSec) priceSec.textContent = '3 · Your price — ' + (label !== '—' ? label : 'this service');
  const priceHint = el('muSvcPriceHint');
  if (priceHint) {
    const sug = muSvcSuggestedPrice(d.categoryId);
    priceHint.textContent = sug
      ? 'Enter one price customers will pay, for example ₹' + sug + '. You can change this. Do not enter a range.'
      : 'Enter one price customers will pay. Do not enter a range.';
  }
  if ((d.price === '' || d.price == null) && muSvcSuggestedPrice(d.categoryId)) {
    d.price = muSvcSuggestedPrice(d.categoryId);
  }
  const banIco = document.querySelector('#muSvcStep2 .dec-ban span');
  if (banIco) banIco.textContent = mod ? mod.emoji : '✨';
  muSvcSyncNameFromCategory(d);
  if (el('muSvcDesc')) el('muSvcDesc').value = d.description || '';
  renderDecorSvcPhotoGrid();
  el('muSvcPrice').value = d.price === '' || d.price == null ? '' : d.price;
  el('muSvcPriceUnit').innerHTML = MAKEUP_UNITS.map(function (u) {
    return '<option' + (d.priceUnit === u ? ' selected' : '') + '>' + esc(u) + '</option>';
  }).join('');
  el('muSvcOfferOn').checked = !!d.offerEnabled;
  el('muSvcOfferFields').hidden = !d.offerEnabled;
  el('muSvcOfferPct').value = d.discountPercent === '' || d.discountPercent == null ? '' : d.discountPercent;
  const gstT = d.gstTreatment || 'Included';
  const gstInc = el('muSvcGstIncluded');
  if (gstInc) {
    gstInc.checked = gstT === 'Included';
    const extra = el('muSvcGstExtraOpts');
    if (extra) extra.hidden = gstT === 'Included';
    const mode = gstT === 'Not Applicable' ? 'Not Applicable' : 'Additional';
    document.querySelectorAll('input[name="muSvcGstMode"]').forEach(function (r) {
      r.checked = r.value === mode;
    });
  }
  paintDecorSvcPricePreview();
}

function syncDecorSvcGstFromUi() {
  const d = muSvcWizard.draft;
  const inc = el('muSvcGstIncluded');
  if (!inc) return;
  const extra = el('muSvcGstExtraOpts');
  if (inc.checked) {
    d.gstTreatment = 'Included';
    if (extra) extra.hidden = true;
  } else {
    if (extra) extra.hidden = false;
    const picked = document.querySelector('input[name="muSvcGstMode"]:checked');
    d.gstTreatment = picked && picked.value === 'Not Applicable' ? 'Not Applicable' : 'Additional';
  }
}

function paintDecorSvcGstStepPreview() {
  syncDecorSvcGstFromUi();
  const d = muSvcWizard.draft;
  const host = el('muSvcGstLivePreview');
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

function renderDecorSvcCustomerPreview() {
  const d = muSvcWizard.draft;
  ensureDecorSvcImages(d);
  const mod = findMakeupModule(d.categoryId);
  const pr = muSvcResolvedPrice(d);
  const photos = [];
  let i;
  for (i = 0; i < d.images.length; i++) {
    if (d.imageUploaded[i]) photos.push('<span>' + esc(d.images[i] || '📷') + '</span>');
  }
  const priceHtml = pr.pct
    ? '<div class="mu-offer-price"><s>' +
      inr(pr.base) +
      '</s><b>' +
      inr(pr.offer) +
      '</b><span class="mu-off">-' +
      pr.pct +
      '%</span> <span class="sub">/ ' +
      esc(d.priceUnit) +
      '</span></div>'
    : '<p style="margin:8px 0 0"><b>' + inr(pr.base) + '</b> <span class="sub">/ ' + esc(d.priceUnit) + '</span></p>';
  return (
    (photos.length ? '<div class="mu-svc-preview-photos">' + photos.join('') + '</div>' : '<p class="sub">No photos yet</p>') +
    '<b style="font-size:16px">' +
    esc(muSvcDisplayName(d)) +
    '</b>' +
    (d.description ? '<p class="sub" style="margin-top:6px">' + esc(d.description) + '</p>' : '') +
    '<p class="lbl" style="margin-top:14px">Price</p>' +
    priceHtml +
    muGstListingHtml(d.gstTreatment)
  );
}

function renderDecorSvcStep3() {
  setDecorSvcProgress(3);
  syncDecorSvcPricingFromUi();
  syncDecorSvcGstFromUi();
  const host = el('muSvcPreviewBody');
  if (host) host.innerHTML = renderDecorSvcCustomerPreview();
}

function paintDecorSvcPricePreview() {
  syncDecorSvcPricingFromUi();
  const d = muSvcWizard.draft;
  const pr = muSvcResolvedPrice(d);
  const offerOn = !!d.offerEnabled;
  const live = el('muSvcOfferLivePreview');
  if (live) {
    if (!offerOn) {
      live.hidden = true;
      live.innerHTML = '';
    } else if (!pr.base) {
      live.hidden = false;
      live.innerHTML = '<p class="sub" style="margin:0">Enter the service amount above first.</p>';
    } else if (!pr.pct) {
      live.hidden = false;
      live.innerHTML = '<p class="sub" style="margin:0">Type discount % — original and offer price will show here.</p>';
    } else {
      live.hidden = false;
      live.innerHTML =
        '<p class="lbl">Customer sees</p><div class="mu-offer-price"><s>' +
        inr(pr.base) +
        '</s><b>' +
        inr(pr.offer) +
        '</b><span class="mu-off">-' +
        pr.pct +
        '%</span></div>';
    }
  }
  const host = el('muSvcPricePreview');
  if (host) {
    if (offerOn) {
      host.innerHTML = '';
    } else if (!pr.base) {
      host.innerHTML = '<p class="sub" style="margin:0">Enter your service price — customers see one clear rate.</p>';
    } else {
      host.innerHTML =
        '<div class="dec-tier-row"><span>Customer sees</span><span><b>' +
        inr(pr.base) +
        '</b> / ' +
        esc(d.priceUnit) +
        '</span></div>';
    }
  }
  paintDecorSvcGstStepPreview();
}

function renderDecorSvcStep4() {
  setDecorSvcProgress(4);
  const d = muSvcWizard.draft;
  if (!d.gstTreatment) d.gstTreatment = 'Included';
  el('muSvcSetupChips').innerHTML = DEC_SVC_SETUP.map(function (g) {
    return (
      '<button type="button" class="mu-chip sm' +
      (d.setupIncluded === g ? ' on' : '') +
      '" data-svc-setup="' +
      esc(g) +
      '">' +
      esc(g) +
      '</button>'
    );
  }).join('');
  el('muSvcTransportChips').innerHTML = DEC_SVC_TRANSPORT.map(function (g) {
    return (
      '<button type="button" class="mu-chip sm' +
      (d.transport === g ? ' on' : '') +
      '" data-svc-tr="' +
      esc(g) +
      '">' +
      esc(g) +
      '</button>'
    );
  }).join('');
  function bindChip(sel, attr, key) {
    el(sel).querySelectorAll('[data-' + attr + ']').forEach(function (btn) {
      btn.onclick = function () {
        muSvcWizard.draft[key] = btn.getAttribute('data-' + attr);
        renderDecorSvcStep4();
      };
    });
  }
  bindChip('muSvcSetupChips', 'svc-setup', 'setupIncluded');
  bindChip('muSvcTransportChips', 'svc-tr', 'transport');
}

function syncDecorSvcPricingFromUi() {
  const d = muSvcWizard.draft;
  if (!el('muSvcPrice')) return;
  d.price = el('muSvcPrice').value === '' ? '' : Math.round(+el('muSvcPrice').value);
  d.priceUnit = el('muSvcPriceUnit').value;
  d.offerEnabled = !!el('muSvcOfferOn').checked;
  if (d.offerEnabled) {
    const n = Math.round(+el('muSvcOfferPct').value || 0);
    d.discountPercent = el('muSvcOfferPct').value === '' ? '' : n;
  } else d.discountPercent = '';
}

function validateDecorSvcStep2() {
  const d = muSvcWizard.draft;
  muSvcSyncNameFromCategory(d);
  d.description = el('muSvcDesc') ? (el('muSvcDesc').value || '').trim() : (d.description || '');
  syncDecorSvcGstFromUi();
  if (muSvcUploadedCount(d) < DEC_SVC_MAX_PHOTOS) {
    toast('Add all 3 service photos (tap each slot)');
    return false;
  }
  syncDecorSvcPricingFromUi();
  if (!(+d.price > 0)) {
    toast('Enter your service price (₹)');
    return false;
  }
  if (d.offerEnabled) {
    const n = Math.round(+d.discountPercent);
    if (!(n >= 1 && n <= 90)) {
      toast('Discount must be 1–90%');
      return false;
    }
  }
  return true;
}

function validateDecorSvcPricing() {
  syncDecorSvcPricingFromUi();
  const d = muSvcWizard.draft;
  if (!(+d.price > 0)) {
    toast('Enter your service price (₹)');
    return false;
  }
  if (d.offerEnabled) {
    const n = Math.round(+d.discountPercent);
    if (!(n >= 1 && n <= 90)) {
      toast('Discount must be 1–90%');
      return false;
    }
  }
  return true;
}

function saveDecorService(status) {
  if (el('muSvcPrice')) syncDecorSvcPricingFromUi();
  const d = muSvcWizard.draft;
  muSvcSyncNameFromCategory(d);
  if (el('muSvcDesc')) d.description = (el('muSvcDesc').value || '').trim();
  syncDecorSvcGstFromUi();
  if (status !== 'draft' && !validateDecorSvcPricing()) return;
  d.status = status || 'live';
  if (!d.id) d.id = uid('dsvc');
  delete d.tierPrices;
  const i = store.makeupMenu.individualServices.findIndex(function (s) {
    return s.id === d.id;
  });
  const copy = JSON.parse(JSON.stringify(d));
  if (i >= 0) store.makeupMenu.individualServices[i] = copy;
  else store.makeupMenu.individualServices.unshift(copy);
  saveStore();
  if (status === 'draft') {
    toast('Draft saved');
  } else {
    el('muSvcSuccessTitle').textContent = copy.name;
    el('muSvcSuccessBody').innerHTML =
      '<b>' + esc(copy.name) + '</b><p class="sub">' + inr(muSvcResolvedPrice(copy).offer) + ' / ' + esc(copy.priceUnit) + '</p>';
    show('muSvcSuccess');
    return;
  }
  store.makeupMenu.hubTab = 'services';
  makeupMenuOpenHub();
}

function bindMakeupIndividualUi() {
  bindClick('muAddServiceBtn', function () {
    startDecorServiceWizard(null);
  });
  bindClick('muSvcWizardBack', function () {
    makeupMenuOpenHub();
  });
  bindClick('muSvcStep1Next', function () {
    if (!muSvcWizard.draft.categoryId) {
      toast('Select a category');
      return;
    }
    if (!findIndividualServiceDef(muSvcWizard.draft.categoryId)) {
      toast('Select a service');
      return;
    }
    muSvcSyncNameFromCategory(muSvcWizard.draft);
    renderDecorSvcStep2();
    show('muSvcStep2');
  });
  document.querySelectorAll('[data-svc-audience]').forEach(function (btn) {
    btn.onclick = function () {
      const next = btn.getAttribute('data-svc-audience') === 'men' ? 'men' : 'women';
      if (muSvcWizard.audience === next) return;
      muSvcWizard.audience = next;
      muSvcWizard.catSearch = '';
      const def = findIndividualServiceDef(muSvcWizard.draft && muSvcWizard.draft.categoryId);
      if (def && def.audience !== next) {
        muSvcWizard.draft.categoryId = '';
        muSvcWizard.draft.name = '';
      }
      renderDecorSvcStep1();
    };
  });
  bindOnInput('muSvcCatSearch', function () {
    muSvcWizard.catSearch = el('muSvcCatSearch').value;
    renderDecorSvcStep1();
  });
  bindClick('muSvcChangeCat', function () {
    show('muSvcStep1');
  });
  bindClick('muSvcStep2Back', function () {
    show('muSvcStep1');
  });
  bindClick('muSvcStep2TopBack', function () {
    show('muSvcStep1');
  });
  bindClick('muSvcStep2Next', function () {
    if (!validateDecorSvcStep2()) return;
    renderDecorSvcStep3();
    show('muSvcStep3');
  });
  bindClick('muSvcStep3TopBack', function () {
    renderDecorSvcStep2();
    show('muSvcStep2');
  });
  bindClick('muSvcStep3Next', function () {
    renderDecorSvcStep4();
    show('muSvcStep4');
  });
  bindClick('muSvcStep4TopBack', function () {
    show('muSvcStep3');
  });
  bindClick('muSvcStep4Back', function () {
    show('muSvcStep3');
  });
  bindOnInput('muSvcPrice', function () {
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindOnInput('muSvcOfferPct', function () {
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindOnInput('muSvcPriceUnit', function () {
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindClick('muSvcOfferOn', function () {
    el('muSvcOfferFields').hidden = !el('muSvcOfferOn').checked;
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindClick('muSvcGstIncluded', function () {
    paintDecorSvcGstStepPreview();
  });
  document.querySelectorAll('input[name="muSvcGstMode"]').forEach(function (r) {
    r.addEventListener('change', function () {
      paintDecorSvcGstStepPreview();
    });
  });
  bindClick('muSvcPublish', function () {
    saveDecorService('live');
  });
  bindClick('muSvcSaveDraft', function () {
    saveDecorService('draft');
  });
  bindClick('muSvcSuccessDone', function () {
    store.makeupMenu.hubTab = 'services';
    makeupMenuOpenHub();
  });
}