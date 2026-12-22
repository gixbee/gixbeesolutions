/** Individual decoration services — one price per service (not package tiers). */

const DEC_SVC_SETUP = ['Included', 'Extra', 'Not applicable'];
const DEC_SVC_TRANSPORT = ['Included', 'Extra', 'Not applicable'];
const DEC_SVC_MAX_PHOTOS = 3;

let decorSvcWizard = { editId: null, draft: null, catSearch: '' };

function decorSvcDefaultSlotEmoji(categoryId) {
  const mod = findDecorationModule(categoryId);
  return mod ? mod.emoji : '🖼️';
}

function decorSvcDisplayName(s) {
  if (!s) return 'Service';
  const mod = findDecorationModule(s.categoryId);
  if (mod && mod.name) return mod.name;
  return (s.name || '').trim() || 'Service';
}

function decorSvcSyncNameFromCategory(d) {
  if (!d) return;
  d.name = decorSvcDisplayName(d);
}

function ensureDecorSvcImages(d) {
  if (!d) return;
  const em = decorSvcDefaultSlotEmoji(d.categoryId);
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

function decorSvcUploadedCount(d) {
  ensureDecorSvcImages(d);
  let n = 0;
  d.imageUploaded.forEach(function (on) {
    if (on) n++;
  });
  return n;
}

function newDecorServiceDraft() {
  const cat = 'w06';
  const em = decorSvcDefaultSlotEmoji(cat);
  return {
    categoryId: cat,
    name: '',
    description: '',
    images: [em, em, em],
    imageUploaded: [false, false, false],
    price: '',
    priceUnit: 'Per Event',
    offerEnabled: false,
    discountPercent: '',
    gstTreatment: 'Included',
    gstNotApplicableNote: '',
    setupIncluded: 'Included',
    transport: 'Extra',
    status: 'live',
  };
}

function decorSvcResolvedPrice(s) {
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
  return (store.decorationMenu.individualServices || []).find(function (s) {
    return s.id === id;
  });
}

function setDecorSvcProgress(step) {
  const active = document.querySelector('.scr.on .dec-svc-progress');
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
  const lab = document.querySelector('.scr.on .dec-svc-step');
  if (lab) lab.textContent = 'Step ' + step + ' of 4';
}

function startDecorServiceWizard(editId) {
  decorSvcWizard.editId = editId || null;
  decorSvcWizard.catSearch = '';
  const src = editId ? findDecorService(editId) : null;
  decorSvcWizard.draft = src ? JSON.parse(JSON.stringify(src)) : newDecorServiceDraft();
  decorSvcWizard.draft.categoryId = decorNormalizeIndividualCategoryId(decorSvcWizard.draft.categoryId);
  delete decorSvcWizard.draft.traditionTags;
  delete decorSvcWizard.draft.traditionOtherText;
  if (decorSvcWizard.draft.tierPrices && !decorSvcWizard.draft.price) {
    const t = decorSvcWizard.draft.tierPrices;
    decorSvcWizard.draft.price = Math.round(+(t.standard || t.basic || t.premium || 0)) || '';
    delete decorSvcWizard.draft.tierPrices;
  }
  if (!decorSvcWizard.draft.priceUnit) decorSvcWizard.draft.priceUnit = 'Per Event';
  ensureDecorSvcImages(decorSvcWizard.draft);
  if (!decorSvcWizard.draft.gstTreatment) decorSvcWizard.draft.gstTreatment = 'Included';
  delete decorSvcWizard.draft.designs;
  decorSvcSyncNameFromCategory(decorSvcWizard.draft);
  renderDecorSvcStep1();
  show('decorSvcStep1');
}

function renderDecorIndividualList() {
  const list = store.decorationMenu.individualServices || [];
  const host = el('decSvcList');
  if (!host) return;
  if (!list.length) {
    host.innerHTML =
      '<div class="dec-empty"><div class="dec-empty-ico">✨</div><b>No individual services yet</b><p class="sub">Sell one service at one rate — car flowers, entrance arch, stage carpet, and more.</p></div>';
    return;
  }
  host.innerHTML = list
    .map(function (s) {
      const mod = findDecorationModule(s.categoryId);
      const pr = decorSvcResolvedPrice(s);
      const priceLine = pr.pct
        ? '<span class="dec-pkg-price"><s>' + inr(pr.base) + '</s> ' + inr(pr.offer) + ' <span class="dec-off">-' + pr.pct + '%</span></span>'
        : '<span class="dec-pkg-price">' + inr(pr.base) + '</span>';
      const thumb =
        s.imageUploaded && s.imageUploaded[0] ? '📷' : mod ? mod.emoji : '✨';
      return (
        '<article class="dec-pkg-card"><div class="dec-pkg-thumb">' +
        thumb +
        '</div><div><b>' +
        esc(decorSvcDisplayName(s)) +
        '</b><p class="sub">' +
        esc(pr.unit) +
        '</p>' +
        priceLine +
        '<div class="dec-card-actions"><button type="button" data-svc-edit="' +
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

function renderDecorSvcStep1() {
  setDecorSvcProgress(1);
  const q = (decorSvcWizard.catSearch || '').trim().toLowerCase();
  const host = el('decSvcCatList');
  const mod = findDecorationModule(decorSvcWizard.draft.categoryId);
  const hint = el('decSvcCatHint');
  if (hint) hint.textContent = mod ? 'Selected: ' + mod.name : 'Pick what you offer — customers book this as a standalone service.';
  host.innerHTML = decorIndividualServiceModules(q)
    .map(function (m) {
      const on = decorSvcWizard.draft.categoryId === m.id;
      const sub = decorIndividualServiceSubtitle(m);
      return (
        '<button type="button" class="dec-mod-row' +
        (on ? ' on' : '') +
        '" data-svc-cat="' +
        esc(m.id) +
        '"><span class="dec-mod-ico">' +
        m.emoji +
        '</span><span style="flex:1;min-width:0"><b>' +
        esc(m.name) +
        '</b><small>' +
        esc(sub) +
        '</small></span></button>'
      );
    })
    .join('');
  host.querySelectorAll('[data-svc-cat]').forEach(function (btn) {
    btn.onclick = function () {
      const next = btn.getAttribute('data-svc-cat');
      const d = decorSvcWizard.draft;
      const was = d.categoryId;
      d.categoryId = next;
      if (was !== next) {
        const em = decorSvcDefaultSlotEmoji(next);
        if (!decorSvcUploadedCount(d)) {
          d.images = [em, em, em];
          d.imageUploaded = [false, false, false];
        }
      }
      decorSvcSyncNameFromCategory(d);
      renderDecorSvcStep1();
    };
  });
  if (el('decSvcCatSearch')) el('decSvcCatSearch').value = decorSvcWizard.catSearch || '';
}

function renderDecorSvcPhotoGrid() {
  const d = decorSvcWizard.draft;
  ensureDecorSvcImages(d);
  const host = el('decSvcPhotoGrid');
  if (!host) return;
  let html = '';
  let i;
  for (i = 0; i < DEC_SVC_MAX_PHOTOS; i++) {
    const on = !!d.imageUploaded[i];
    html +=
      '<button type="button" class="dec-svc-photo-slot' +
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
  const d = decorSvcWizard.draft;
  ensureDecorSvcImages(d);
  d.imageUploaded[idx] = !d.imageUploaded[idx];
  if (d.imageUploaded[idx]) {
    const em = decorSvcDefaultSlotEmoji(d.categoryId);
    if (!d.images[idx] || d.images[idx] === em) d.images[idx] = '🖼️';
  }
  renderDecorSvcPhotoGrid();
  toast(d.imageUploaded[idx] ? 'Photo ' + (idx + 1) + ' added (demo).' : 'Photo removed.');
}

function renderDecorSvcStep2() {
  setDecorSvcProgress(2);
  const d = decorSvcWizard.draft;
  ensureDecorSvcImages(d);
  const mod = findDecorationModule(d.categoryId);
  el('decSvcCatBanner').textContent = mod ? mod.name : '—';
  const priceSec = el('decSvcPriceSecTitle');
  if (priceSec) priceSec.textContent = '3 · Price — ' + (mod ? mod.name : 'this service');
  const banIco = document.querySelector('#decorSvcStep2 .dec-ban span');
  if (banIco) banIco.textContent = mod ? mod.emoji : '✨';
  decorSvcSyncNameFromCategory(d);
  if (el('decSvcDesc')) el('decSvcDesc').value = d.description || '';
  renderDecorSvcPhotoGrid();
  el('decSvcPrice').value = d.price === '' || d.price == null ? '' : d.price;
  el('decSvcPriceUnit').innerHTML = DECORATION_UNITS.map(function (u) {
    return '<option' + (d.priceUnit === u ? ' selected' : '') + '>' + esc(u) + '</option>';
  }).join('');
  el('decSvcOfferOn').checked = !!d.offerEnabled;
  el('decSvcOfferFields').hidden = !d.offerEnabled;
  el('decSvcOfferPct').value = d.discountPercent === '' || d.discountPercent == null ? '' : d.discountPercent;
  const gstT = d.gstTreatment || 'Included';
  const gstInc = el('decSvcGstIncluded');
  if (gstInc) {
    gstInc.checked = gstT === 'Included';
    const extra = el('decSvcGstExtraOpts');
    if (extra) extra.hidden = gstT === 'Included';
    const mode = gstT === 'Not Applicable' ? 'Not Applicable' : 'Additional';
    document.querySelectorAll('input[name="decSvcGstMode"]').forEach(function (r) {
      r.checked = r.value === mode;
    });
    if (el('decSvcGstNaNote')) el('decSvcGstNaNote').value = d.gstNotApplicableNote || '';
    decorSvcToggleGstNaSection();
  }
  paintDecorSvcPricePreview();
}

function decorSvcGstShowsOnCustomerPreview(gstTreatment) {
  return (gstTreatment || 'Included') !== 'Not Applicable';
}

function decorSvcGstListingHtml(gstTreatment) {
  if (!decorSvcGstShowsOnCustomerPreview(gstTreatment)) return '';
  return decorGstPreviewHtml(gstTreatment || 'Included');
}

function decorSvcToggleGstNaSection() {
  const d = decorSvcWizard.draft;
  const na = el('decSvcGstNaSection');
  if (na) na.hidden = d.gstTreatment !== 'Not Applicable';
}

function syncDecorSvcGstFromUi() {
  const d = decorSvcWizard.draft;
  const inc = el('decSvcGstIncluded');
  if (!inc) return;
  const extra = el('decSvcGstExtraOpts');
  if (inc.checked) {
    d.gstTreatment = 'Included';
    if (extra) extra.hidden = true;
  } else {
    if (extra) extra.hidden = false;
    const picked = document.querySelector('input[name="decSvcGstMode"]:checked');
    d.gstTreatment = picked && picked.value === 'Not Applicable' ? 'Not Applicable' : 'Additional';
  }
  if (el('decSvcGstNaNote')) d.gstNotApplicableNote = (el('decSvcGstNaNote').value || '').trim();
  decorSvcToggleGstNaSection();
}

function paintDecorSvcGstStepPreview() {
  syncDecorSvcGstFromUi();
  const d = decorSvcWizard.draft;
  const host = el('decSvcGstLivePreview');
  if (!host) return;
  if (!decorSvcGstShowsOnCustomerPreview(d.gstTreatment)) {
    host.innerHTML =
      '<p class="lbl" style="margin:0 0 8px">Customer preview</p><p class="sub" style="margin:0;font-weight:700">GST line hidden — nothing shown under price.</p>';
    return;
  }
  host.innerHTML =
    '<p class="lbl" style="margin:0 0 8px">Customer sees (GST)</p>' + decorGstPreviewHtml(d.gstTreatment || 'Included');
}

function renderDecorSvcCustomerPreview() {
  const d = decorSvcWizard.draft;
  ensureDecorSvcImages(d);
  const mod = findDecorationModule(d.categoryId);
  const pr = decorSvcResolvedPrice(d);
  const photos = [];
  let i;
  for (i = 0; i < d.images.length; i++) {
    if (d.imageUploaded[i]) photos.push('<span>' + esc(d.images[i] || '📷') + '</span>');
  }
  const priceHtml = pr.pct
    ? '<div class="dec-offer-price"><s>' +
      inr(pr.base) +
      '</s><b>' +
      inr(pr.offer) +
      '</b><span class="dec-off">-' +
      pr.pct +
      '%</span> <span class="sub">/ ' +
      esc(d.priceUnit) +
      '</span></div>'
    : '<p style="margin:8px 0 0"><b>' + inr(pr.base) + '</b> <span class="sub">/ ' + esc(d.priceUnit) + '</span></p>';
  return (
    (photos.length ? '<div class="dec-svc-preview-photos">' + photos.join('') + '</div>' : '<p class="sub">No photos yet</p>') +
    '<b style="font-size:16px">' +
    esc(decorSvcDisplayName(d)) +
    '</b>' +
    (d.description ? '<p class="sub" style="margin-top:6px">' + esc(d.description) + '</p>' : '') +
    '<p class="lbl" style="margin-top:14px">Price</p>' +
    priceHtml +
    decorSvcGstListingHtml(d.gstTreatment)
  );
}

function renderDecorSvcStep3() {
  setDecorSvcProgress(3);
  syncDecorSvcPricingFromUi();
  syncDecorSvcGstFromUi();
  const host = el('decSvcPreviewBody');
  if (host) host.innerHTML = renderDecorSvcCustomerPreview();
}

function paintDecorSvcPricePreview() {
  syncDecorSvcPricingFromUi();
  const d = decorSvcWizard.draft;
  const pr = decorSvcResolvedPrice(d);
  const offerOn = !!d.offerEnabled;
  const live = el('decSvcOfferLivePreview');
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
        '<p class="lbl">Customer sees</p><div class="dec-offer-price"><s>' +
        inr(pr.base) +
        '</s><b>' +
        inr(pr.offer) +
        '</b><span class="dec-off">-' +
        pr.pct +
        '%</span></div>';
    }
  }
  const host = el('decSvcPricePreview');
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
  const d = decorSvcWizard.draft;
  if (!d.gstTreatment) d.gstTreatment = 'Included';
  el('decSvcSetupChips').innerHTML = DEC_SVC_SETUP.map(function (g) {
    return (
      '<button type="button" class="dec-chip sm' +
      (d.setupIncluded === g ? ' on' : '') +
      '" data-svc-setup="' +
      esc(g) +
      '">' +
      esc(g) +
      '</button>'
    );
  }).join('');
  el('decSvcTransportChips').innerHTML = DEC_SVC_TRANSPORT.map(function (g) {
    return (
      '<button type="button" class="dec-chip sm' +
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
        decorSvcWizard.draft[key] = btn.getAttribute('data-' + attr);
        renderDecorSvcStep4();
      };
    });
  }
  bindChip('decSvcSetupChips', 'svc-setup', 'setupIncluded');
  bindChip('decSvcTransportChips', 'svc-tr', 'transport');
}

function syncDecorSvcPricingFromUi() {
  const d = decorSvcWizard.draft;
  if (!el('decSvcPrice')) return;
  d.price = el('decSvcPrice').value === '' ? '' : Math.round(+el('decSvcPrice').value);
  d.priceUnit = el('decSvcPriceUnit').value;
  d.offerEnabled = !!el('decSvcOfferOn').checked;
  if (d.offerEnabled) {
    const n = Math.round(+el('decSvcOfferPct').value || 0);
    d.discountPercent = el('decSvcOfferPct').value === '' ? '' : n;
  } else d.discountPercent = '';
}

function validateDecorSvcStep2() {
  const d = decorSvcWizard.draft;
  decorSvcSyncNameFromCategory(d);
  d.description = el('decSvcDesc') ? (el('decSvcDesc').value || '').trim() : (d.description || '');
  syncDecorSvcGstFromUi();
  if (decorSvcUploadedCount(d) < DEC_SVC_MAX_PHOTOS) {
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
  const d = decorSvcWizard.draft;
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
  if (el('decSvcPrice')) syncDecorSvcPricingFromUi();
  const d = decorSvcWizard.draft;
  decorSvcSyncNameFromCategory(d);
  if (el('decSvcDesc')) d.description = (el('decSvcDesc').value || '').trim();
  syncDecorSvcGstFromUi();
  if (status !== 'draft' && !validateDecorSvcPricing()) return;
  d.status = status || 'live';
  if (!d.id) d.id = uid('dsvc');
  delete d.tierPrices;
  const i = store.decorationMenu.individualServices.findIndex(function (s) {
    return s.id === d.id;
  });
  const copy = JSON.parse(JSON.stringify(d));
  if (i >= 0) store.decorationMenu.individualServices[i] = copy;
  else store.decorationMenu.individualServices.unshift(copy);
  saveStore();
  if (status === 'draft') {
    toast('Draft saved');
  } else {
    el('decSvcSuccessTitle').textContent = copy.name;
    el('decSvcSuccessBody').innerHTML =
      '<b>' + esc(copy.name) + '</b><p class="sub">' + inr(decorSvcResolvedPrice(copy).offer) + ' / ' + esc(copy.priceUnit) + '</p>';
    show('decorSvcSuccess');
    return;
  }
  store.decorationMenu.hubTab = 'services';
  decorationMenuOpenHub();
}

function bindDecorationIndividualUi() {
  bindClick('decAddServiceBtn', function () {
    startDecorServiceWizard(null);
  });
  bindClick('decSvcWizardBack', function () {
    decorationMenuOpenHub();
  });
  bindClick('decSvcStep1Next', function () {
    if (!decorSvcWizard.draft.categoryId) {
      toast('Select a category');
      return;
    }
    if (DECORATION_INDIVIDUAL_MODULE_IDS.indexOf(decorSvcWizard.draft.categoryId) < 0) {
      toast('Select one of the individual service categories');
      return;
    }
    decorSvcSyncNameFromCategory(decorSvcWizard.draft);
    renderDecorSvcStep2();
    show('decorSvcStep2');
  });
  bindOnInput('decSvcCatSearch', function () {
    decorSvcWizard.catSearch = el('decSvcCatSearch').value;
    renderDecorSvcStep1();
  });
  bindClick('decSvcChangeCat', function () {
    show('decorSvcStep1');
  });
  bindClick('decSvcStep2Back', function () {
    show('decorSvcStep1');
  });
  bindClick('decSvcStep2TopBack', function () {
    show('decorSvcStep1');
  });
  bindClick('decSvcStep2Next', function () {
    if (!validateDecorSvcStep2()) return;
    renderDecorSvcStep3();
    show('decorSvcStep3');
  });
  bindClick('decSvcStep3TopBack', function () {
    renderDecorSvcStep2();
    show('decorSvcStep2');
  });
  bindClick('decSvcStep3Next', function () {
    renderDecorSvcStep4();
    show('decorSvcStep4');
  });
  bindClick('decSvcStep4TopBack', function () {
    show('decorSvcStep3');
  });
  bindClick('decSvcStep4Back', function () {
    show('decorSvcStep3');
  });
  bindOnInput('decSvcPrice', function () {
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindOnInput('decSvcOfferPct', function () {
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindOnInput('decSvcPriceUnit', function () {
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindClick('decSvcOfferOn', function () {
    el('decSvcOfferFields').hidden = !el('decSvcOfferOn').checked;
    syncDecorSvcPricingFromUi();
    paintDecorSvcPricePreview();
  });
  bindClick('decSvcGstIncluded', function () {
    paintDecorSvcGstStepPreview();
  });
  document.querySelectorAll('input[name="decSvcGstMode"]').forEach(function (r) {
    r.addEventListener('change', function () {
      paintDecorSvcGstStepPreview();
    });
  });
  bindOnInput('decSvcGstNaNote', function () {
    syncDecorSvcGstFromUi();
  });
  bindClick('decSvcPublish', function () {
    saveDecorService('live');
  });
  bindClick('decSvcSaveDraft', function () {
    saveDecorService('draft');
  });
  bindClick('decSvcSuccessDone', function () {
    store.decorationMenu.hubTab = 'services';
    decorationMenuOpenHub();
  });
}