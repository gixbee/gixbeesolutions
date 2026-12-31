/** Gixbee shop customer — offers, claim, redeem pass (shared owner store). */

const SC_BUILD = 'shop-customer-14';
const SC_FLOW = ['District', 'Browse', 'Offers', 'Claim', 'Redeem'];

const state = {
  district: 'Pathanamthitta',
  category: 'all',
  slug: '',
  lastClaim: null,
  viewClaimId: '',
  confirmBatchId: '',
  couponReturn: 'my',
};

function scRenderFlowBar(elId, stepIndex) {
  const box = scEl(elId);
  if (!box) return;
  box.innerHTML = SC_FLOW.map(function (label, i) {
    let cls = '';
    if (i < stepIndex) cls = 'done';
    else if (i === stepIndex) cls = 'on';
    return '<span class="step ' + cls + '"><i>' + (i + 1) + '</i>' + label + '</span>';
  }).join('');
}

function scReadDistrict() {
  const d = scEl('scDistrict');
  if (d) state.district = d.value;
}

function scIdentityNote(short) {
  const who = scGixbeeCustomer();
  if (short) {
    return (
      '<p class="mut" style="margin:0 16px 10px;font-size:12px">Hi <b>' +
      scEsc(who.first_name) +
      '</b> — your coupons stay on your Gixbee account.</p>'
    );
  }
  return (
    '<div class="note id-note">You are <b>' +
    scEsc(who.first_name) +
    '</b> · •••• ' +
    scEsc(who.phone_last4) +
    '</div>'
  );
}

function scWalletHtml() {
  const cust = scGixbeeCustomer();
  const bal = scCoinBalance(cust.id);
  return (
    '<span class="wallet-pill" title="Gixbee coins">🪙 ' +
    bal +
    ' coins <small>(₹' +
    bal +
    ')</small></span>'
  );
}

function scOfferTeaser(store) {
  const batch = scTodayLiveBatch(store);
  const walkIn = scWalkInOfferCount(store);
  if (!batch) {
    return {
      line: 'No coupon today',
      available: 0,
      total: 0,
      batch: null,
      urgency: null,
      listings: walkIn,
      walkIn: walkIn,
    };
  }
  const av = scBatchAvailability(store, batch);
  const urgency = scCouponUrgency(av.available, av.total);
  return {
    line: scBatchHeadline(batch, store),
    available: av.available,
    total: av.total,
    batch: batch,
    urgency: urgency,
    listings: walkIn,
    walkIn: walkIn,
  };
}

function scStatusBadge(claim, slug) {
  const ui = scClaimStatusUi(claim, null, slug);
  return '<span class="status-pill ' + ui.tone + '">' + scEsc(ui.label) + '</span>';
}

function scRedeemStepsHtml(claim, slug) {
  const ui = scClaimStatusUi(claim, null, slug);
  const v = soVenueTerms(slug || '');
  const steps = [
    { t: 'Claimed on Gixbee', d: 'Coupon offer and GX- code saved on your account' },
    { t: v.goTo, d: 'Today only · before midnight IST' },
    { t: 'Show GX- code', d: 'Staff checks ' + claim.claim_code + ' at billing' },
    { t: 'Discount applied', d: 'They mark redeemed · you pay the reduced bill' },
  ];
  return (
    '<ol class="redeem-steps">' +
    steps
      .map(function (s, i) {
        const done = ui.step > i + 1 || (ui.step === 4 && i < 4);
        const on = ui.step === i + 1;
        return (
          '<li class="' +
          (done ? 'done' : on ? 'on' : '') +
          '"><b>' +
          scEsc(s.t) +
          '</b><span>' +
          scEsc(s.d) +
          '</span></li>'
        );
      })
      .join('') +
    '</ol>'
  );
}

function scOpenCouponPass(claimId, returnTo) {
  state.viewClaimId = claimId;
  if (returnTo) state.couponReturn = returnTo;
  scRenderCouponPass();
  scShow('scCoupon');
}

function scRenderCouponPass() {
  scReloadAllStores();
  const cust = scGixbeeCustomer();
  const row = scFindCustomerClaim(state.viewClaimId, cust.id);
  const body = scEl('scCouponBody');
  const title = scEl('scCouponTitle');
  if (!body || !row) {
    body.innerHTML = '<div class="empty">Coupon not found.</div>';
    return;
  }
  const c = row.claim;
  const store = scEnsureShopStore(row.slug);
  const fresh = store.claims.find(function (x) {
    return x.id === c.id;
  });
  const claim = fresh || c;
  const ui = scClaimStatusUi(claim, null, row.slug);
  scRenderFlowBar('scFlowCoupon', 4);
  if (title) title.textContent = claim.status === 'claimed' ? 'Show at counter' : 'Coupon';
  const active = claim.status === 'claimed' && claim.service_date === soIstDate(scNow());
  body.innerHTML =
    scIdentityNote() +
    '<div class="pad">' +
    scCouponTicketCardHtml(claim, store, {
      live: active,
      code: claim.claim_code,
      slug: row.slug,
      claim: claim,
    }) +
    '</div>' +
    '<div class="card"><p class="fl">Status</p>' +
    scStatusBadge(claim, row.slug) +
    (ui.countdown ? '<p class="countdown">' + scEsc(ui.countdown) + '</p>' : '') +
    '<p class="rate" style="margin-top:8px">' +
    scEsc(ui.label) +
    '</p><p class="mut">' +
    scEsc(ui.hint) +
    '</p>' +
    (claim.resolved_at && claim.status !== 'claimed'
      ? '<p class="mut">Updated ' + scEsc(soTime(claim.resolved_at)) + ' IST</p>'
      : '') +
    '</div>' +
    '<div class="card"><b>' +
    scEsc(store.business.name) +
    '</b><p class="mut">📍 ' +
    scEsc(store.business.address) +
    '</p><p class="mut">☎ ' +
    scEsc(store.business.phone) +
    ' · ' +
    scEsc(store.business.opening_hours || '') +
    '</p></div>';
  const refresh = scEl('scCouponRefresh');
  if (refresh) {
    refresh.onclick = function () {
      scReloadAllStores();
      scRenderCouponPass();
      scToast('Status updated');
    };
  }
}

function scRenderHome() {
  scReadDistrict();
  scEnsureMarketStores();
  const distSel = scEl('scDistrict');
  if (distSel && !distSel.options.length) {
    scKeralaDistricts().forEach(function (d) {
      const o = document.createElement('option');
      o.value = d;
      o.textContent = d;
      if (d === state.district) o.selected = true;
      distSel.appendChild(o);
    });
    distSel.onchange = function () {
      scReadDistrict();
      scRenderHome();
    };
  }
  const hint = scEl('scDistrictHint');
  if (hint) {
    hint.textContent =
      state.district === 'Pathanamthitta'
        ? '13 category demos · clinics, shops, gyms & more · each with walk-in offers + today’s coupon.'
        : 'Try Pathanamthitta for the full 13-category demo.';
  }
  const wallet = scEl('scHomeWallet');
  if (wallet) wallet.innerHTML = '';
  const how = scEl('scHowItWorks');
  if (how) how.innerHTML = scHowItWorksHtml(false);
  scRenderFlowBar('scFlowHome', 0);
  const scen = scEl('scScenarioPick');
  if (scen) scen.innerHTML = state.district === 'Pathanamthitta' ? scScenarioPickHtml() : '';
  const idLine = scEl('scIdentityLine');
  if (idLine) idLine.innerHTML = scIdentityNote(true);
  const activeBox = scEl('scActiveCoupon');
  const cust = scGixbeeCustomer();
  const active = scCustomerClaims(cust.id).filter(function (r) {
    return r.claim.status === 'claimed' && r.claim.service_date === soIstDate(scNow());
  });
  if (activeBox) {
    if (!active.length) {
      activeBox.innerHTML = '';
    } else {
      const r = active[0];
      activeBox.innerHTML =
        '<div class="card highlight"><p class="fl">🎟️ Active coupon ticket</p><b>' +
        scEsc(r.store.business.name) +
        '</b><p class="code-sm">' +
        scEsc(r.claim.claim_code) +
        '</p><button type="button" class="btn compact" data-sc-open-claim="' +
        scEsc(r.claim.id) +
        '">Open pass · redeem at counter</button></div>';
    }
  }
  const picks = scEl('scCategoryPick');
  if (!picks) return;
  const rows = SO_CATEGORIES.map(function (cat) {
    const store = scEnsureShopStore(cat.slug);
    if (!scShopServesDistrict(store, state.district) || store.business.deleted_at) return '';
    const t = scOfferTeaser(store);
    const sold = t.batch && t.available < 1;
    return (
      '<button type="button" class="cat-opt' +
      (sold ? ' off' : '') +
      '" data-sc-cat="' +
      scEsc(cat.slug) +
      '"><span class="cat-ico">' +
      cat.icon +
      '</span><span class="grow"><b>' +
      scEsc(cat.label) +
      '</b><small>' +
      scEsc(scShopCustomerTips(cat.slug).line) +
      '</small><p class="shop-name">' +
      scEsc(store.business.name) +
      '</p><p class="cat-meta">' +
      (t.batch
        ? sold
          ? 'Coupon sold out · 0 of ' + t.total
          : 'Coupon: ' + t.available + ' of ' + t.total + ' left'
        : 'No coupon today') +
      '</p><p class="offer-lines"><span class="ol-walk">🏷️ ' +
      t.walkIn +
      ' listing' +
      (t.walkIn === 1 ? '' : 's') +
      '</span></p></span><span class="chev">›</span></button>'
    );
  }).join('');
  picks.innerHTML =
    rows ||
    '<div class="empty">Nothing in this district yet. Try <b>Pathanamthitta</b> for all 13 demos.</div>';
}

function scOpenCategory(slug) {
  state.category = slug;
  scRenderBrowse();
  scShow('scBrowse');
}

function scOpenBrowseAll() {
  state.category = 'all';
  scRenderBrowse();
  scShow('scBrowse');
}

function scRenderBrowse() {
  scReadDistrict();
  scEnsureMarketStores();
  scRenderFlowBar('scFlowBrowse', 1);
  const title = scEl('scBrowseTitle');
  const dist = scEl('scBrowseDistrict');
  if (title) {
    title.textContent = state.category === 'all' ? 'Browse all' : soCategory(state.category).label;
  }
  if (dist) dist.textContent = '📍 ' + state.district;
  const wallet = scEl('scBrowseWallet');
  if (wallet) wallet.innerHTML = '';
  const intro = scEl('scBrowseIntro');
  if (intro) {
    intro.innerHTML =
      state.category === 'all'
        ? scHowItWorksHtml(true)
        : scShopContextHtml(state.category);
  }
  const list = scEl('scBrowseList');
  if (!list) return;
  const slugs = state.category === 'all' ? scAllCategorySlugs() : [state.category];
  const entries = [];
  slugs.forEach(function (slug) {
    const store = scEnsureShopStore(slug);
    if (!scShopServesDistrict(store, state.district) || store.business.deleted_at) return;
    entries.push({ slug: slug, store: store, teaser: scOfferTeaser(store), cat: soCategory(slug) });
  });
  if (!entries.length) {
    const empty =
      state.category === 'all'
        ? 'Nothing listed here. Try <b>Pathanamthitta</b>.'
        : soVenueTerms(state.category).emptyHere + '. Try <b>Pathanamthitta</b>.';
    list.innerHTML = '<div class="empty">' + empty + '</div>';
    return;
  }
  list.innerHTML = entries
    .map(function (e) {
      const t = e.teaser;
      return (
        '<button type="button" class="shop-card" data-sc-shop="' +
        scEsc(e.slug) +
        '"><span class="thumb" style="background:linear-gradient(145deg,#10B981,#047857)">' +
        e.cat.icon +
        '</span><span class="grow"><span class="tag">' +
        scEsc(e.cat.label) +
        '</span><b>' +
        scEsc(e.store.business.name) +
        '</b><p class="mut">' +
        scEsc(t.line) +
        '</p><p class="offer-lines">' +
        (t.batch && t.total
          ? '<span class="ol-coupon">🎟️ ' +
            (t.available ? t.available + '/' + t.total + ' coupon' : 'Coupon full') +
            '</span>'
          : '<span class="ol-coupon">🎟️ No coupon</span>') +
        '<span class="ol-walk">🏷️ ' +
        t.walkIn +
        ' walk-in</span></p></span><span class="side"><span class="avail' +
        (t.available ? '' : ' out') +
        '">' +
        (t.batch ? (t.available ? t.available + '/' + t.total : 'Full') : '—') +
        '</span></span></button>'
      );
    })
    .join('');
}

function scUpdateStatusBarClock() {
  const el = scEl('scNotchClock');
  if (!el) return;
  const fmt = new Intl.DateTimeFormat('en-IN', {
    timeZone: 'Asia/Kolkata',
    hour: 'numeric',
    minute: '2-digit',
    second: '2-digit',
    hour12: true,
  });
  el.textContent = fmt.format(new Date(scNow()));
}

function scTickResetClocks() {
  const txt = scFormatIstCountdown(scIstMsUntilMidnight(scNow()));
  document.querySelectorAll('[data-sc-reset-clock]').forEach(function (node) {
    node.textContent = txt;
  });
}

function scSyncLiveStockPanels(slug) {
  if (!slug) return;
  const store = scEnsureShopStore(slug);
  document.querySelectorAll('[data-sc-live-stock]').forEach(function (panel) {
    const panelSlug = panel.getAttribute('data-shop-slug');
    if (panelSlug && panelSlug !== slug) return;
    const batchId = panel.getAttribute('data-batch-id');
    const batch = (store.batches || []).filter(function (b) {
      return b.id === batchId;
    })[0];
    if (!batch) return;
    const av = scBatchAvailability(store, batch);
    const urgency = scCouponUrgency(av.available, av.total);
    const pctLeft = av.total ? Math.max(0, Math.round((av.available / av.total) * 100)) : 0;
    const pctTaken = av.total ? Math.max(0, 100 - pctLeft) : 0;
    panel.className = 'live-stock urgency inside-ticket ' + urgency.level;
    const left = panel.querySelector('[data-sc-live-left]');
    const total = panel.querySelector('[data-sc-live-total]');
    const line = panel.querySelector('[data-sc-live-line]');
    const meta = panel.querySelector('[data-sc-live-meta]');
    const takenBar = panel.querySelector('[data-sc-live-taken-bar]');
    const leftBar = panel.querySelector('[data-sc-live-left-bar]');
    if (left) left.textContent = String(av.available);
    if (total) total.textContent = String(av.total);
    if (line) line.textContent = urgency.text;
    if (meta) meta.textContent = scLiveStockMetaLine(urgency);
    if (takenBar) takenBar.style.width = pctTaken + '%';
    if (leftBar) leftBar.style.width = pctLeft + '%';
    const alert = panel.querySelector('.live-alert');
    if (alert && (urgency.level === 'hot' || urgency.level === 'warn' || urgency.level === 'out')) {
      alert.textContent = urgency.sub;
    }
  });
}

function scStartRealtimeUi() {
  if (scStartRealtimeUi._on) return;
  scStartRealtimeUi._on = true;
  scUpdateStatusBarClock();
  scTickResetClocks();
  scStartRealtimeUi._tm = setInterval(function () {
    scUpdateStatusBarClock();
    scTickResetClocks();
    const shopOn = scEl('scShop') && scEl('scShop').classList.contains('on');
    const confirmOn = scEl('scConfirm') && scEl('scConfirm').classList.contains('on');
    if ((shopOn || confirmOn) && state.slug) scSyncLiveStockPanels(state.slug);
  }, 1000);
}

function scRenderShop() {
  const store = scEnsureShopStore(state.slug);
  const body = scEl('scShopBody');
  const title = scEl('scShopTitle');
  const sticky = scEl('scShopSticky');
  if (!body) return;
  scRenderFlowBar('scFlowShop', 2);
  if (title) title.textContent = store.business.name;
  const stepHint = scEl('scShopStepHint');
  if (stepHint) {
    const v = soVenueTerms(state.slug);
    stepHint.textContent =
      v.offers + ' first · today’s coupons below · tap Claim on each offer';
  }
  const cust = scGixbeeCustomer();
  const batch = scTodayLiveBatch(store);
  const av = batch ? scBatchAvailability(store, batch) : null;
  const urgency = av ? scCouponUrgency(av.available, av.total) : null;
  const activeClaim = scActiveClaimForShop(state.slug, cust.id);
  let photos =
    '<div class="gallery">' +
    (store.photos || [])
      .map(function (p) {
        return (
          '<div class="gph" style="background:#FEF3C7"><span>' +
          p.emoji +
          '<br>' +
          scEsc(p.label) +
          '</span></div>'
        );
      })
      .join('') +
    '</div>';
  const couponZone = scCouponZoneShopHtml({
    batch: batch,
    store: store,
    slug: state.slug,
    activeClaim: activeClaim,
    urgency: urgency,
    av: av,
  });
  if (sticky) {
    sticky.innerHTML = activeClaim
      ? '<p class="sticky-hint">Coupon ready — use <b>Open coupon pass</b> on your card above.</p>'
      : '';
  }
  const walkInHtml = scWalkInOffersSectionHtml(store);
  body.innerHTML =
    photos +
    scShopAddressCardHtml(store) +
    walkInHtml +
    couponZone;
  scSyncLiveStockPanels(state.slug);
}

function scOpenClaimConfirm(batchId) {
  state.confirmBatchId = batchId;
  scRenderConfirm();
  scShow('scConfirm');
}

function scOpenClaim(batchId) {
  const res = scClaimAtShop(state.slug, batchId);
  if (res.err) return scToast(res.err, true);
  state.lastClaim = res;
  state.confirmBatchId = '';
  scRenderClaimSuccess();
  scShow('scSuccess');
}

function scRenderConfirm() {
  const store = scEnsureShopStore(state.slug);
  const batch = store.batches.filter(function (b) {
    return b.id === state.confirmBatchId;
  })[0];
  const body = scEl('scConfirmBody');
  const sticky = scEl('scConfirmSticky');
  if (!body || !batch) {
    if (body) body.innerHTML = '<div class="empty">Coupon not available.</div>';
    return;
  }
  scRenderFlowBar('scFlowConfirm', 3);
  const av = scBatchAvailability(store, batch);
  const urgency = scCouponUrgency(av.available, av.total);
  body.innerHTML =
    '<div class="pad">' +
    scCouponTicketCardHtml(batch, store, {
      slug: state.slug,
      redeemPreview: true,
      urgency: urgency,
      batchId: batch.id,
      foot: soVenueTerms(state.slug).offers + ' are not included in this coupon.',
    }) +
    '</div>' +
    '<div class="card"><b>' +
    scEsc(store.business.name) +
    '</b><p class="mut">' +
    scEsc(soVenueTerms(state.slug).perDay) +
    ' · valid until midnight IST.</p></div>';
  scSyncLiveStockPanels(state.slug);
  if (sticky) {
    sticky.innerHTML =
      '<button type="button" class="btn" id="scConfirmOk">Confirm &amp; get GX- code</button>';
    const okBtn = scEl('scConfirmOk');
    if (okBtn) {
      okBtn.onclick = function () {
        scOpenClaim(state.confirmBatchId);
      };
    }
  }
}

function scRenderClaimSuccess() {
  const body = scEl('scSuccessBody');
  const r = state.lastClaim;
  if (!body || !r) return;
  const c = r.claim;
  scRenderFlowBar('scFlowSuccess', 4);
  body.innerHTML =
    '<div class="pad">' +
    scCouponTicketCardHtml(c, r.store, {
      live: true,
      code: c.claim_code,
      slug: r.slug,
      claim: c,
    }) +
    '</div>' +
    '<div class="card"><b>' +
    scEsc(r.store.business.name) +
    '</b><p class="mut">Valid until midnight IST · ' +
    scEsc(soDateLabel(c.service_date)) +
    '</p></div>' +
    '<div class="btn-row"><button type="button" class="btn" id="scSuccessPassBtn">Open coupon pass</button>' +
    '<button type="button" class="btn ghost" id="scSuccessMyBtn">My coupons</button></div>';
  scBind('scSuccessPassBtn', 'onclick', function () {
    scOpenCouponPass(c.id, 'success');
  });
  scBind('scSuccessMyBtn', 'onclick', function () {
    scRenderMy();
    scShow('scMy');
  });
}

function scRenderMy() {
  scReloadAllStores();
  const body = scEl('scMyBody');
  const cust = scGixbeeCustomer();
  if (!body) return;
  const w = scEl('scMyWallet');
  if (w) w.innerHTML = '';
  const rows = scCustomerClaims(cust.id);
  const today = soIstDate(scNow());
  const active = rows.filter(function (r) {
    return r.claim.status === 'claimed' && r.claim.service_date === today;
  });
  const history = rows.filter(function (r) {
    return !(r.claim.status === 'claimed' && r.claim.service_date === today);
  });
  if (!rows.length) {
    body.innerHTML =
      '<div class="empty">No coupons yet. Pick a clinic or shop, claim <b>today&apos;s coupon</b>, then show your GX- code at the counter.</div>';
    return;
  }
  function card(row) {
    const c = row.claim;
    return (
      '<button type="button" class="coupon-row" data-sc-open-claim="' +
      scEsc(c.id) +
      '"><span class="grow"><span class="tag">🎟️ Coupon</span><b>' +
      scEsc(row.store.business.name) +
      '</b><p class="code-sm">' +
      scEsc(c.claim_code) +
      '</p><p class="row-ticket"><b>' +
      scEsc(scCouponOfferTitle(c, row.store)) +
      '</b>' +
      scEsc(soSummary(c, false) || c.offer_summary) +
      '</p></span><span class="col-status">' +
      scStatusBadge(c) +
      '<small>' +
      scEsc(soDateLabel(c.service_date)) +
      '</small></span></button>'
    );
  }
  let html = '';
  if (active.length) {
    html += '<p class="section-label">Redeem today (coupon ticket only)</p>' + active.map(card).join('');
  }
  if (history.length) {
    html += '<p class="section-label">History</p>' + history.map(card).join('');
  }
  body.innerHTML = html;
}

function scBind(id, evt, fn) {
  const node = scEl(id);
  if (node) node[evt] = fn;
}

function bootShopCustomer() {
  scEnsureMarketStores();
  scRenderHome();
  scBind('scMyBtn', 'onclick', function () {
    scRenderMy();
    scShow('scMy');
  });
  scBind('scMyBtn2', 'onclick', function () {
    scRenderMy();
    scShow('scMy');
  });
  scBind('scMyBack', 'onclick', function () {
    scRenderHome();
    scShow('scHome');
  });
  scBind('scBrowseBack', 'onclick', function () {
    scRenderHome();
    scShow('scHome');
  });
  scBind('scShopBack', 'onclick', function () {
    scRenderBrowse();
    scShow('scBrowse');
  });
  scBind('scCouponBack', 'onclick', function () {
    if (state.couponReturn === 'shop' && state.slug) {
      scRenderShop();
      scShow('scShop');
    } else if (state.couponReturn === 'success') {
      scShow('scSuccess');
    } else {
      scRenderMy();
      scShow('scMy');
    }
  });
  scBind('scConfirmBack', 'onclick', function () {
    scRenderShop();
    scShow('scShop');
  });
  scBind('scSuccessHome', 'onclick', function () {
    scRenderHome();
    scShow('scHome');
  });
  scBind('scBrowseAllBtn', 'onclick', scOpenBrowseAll);
  scBind('scMyRefresh', 'onclick', function () {
    scRenderMy();
    scToast('Refreshed');
  });
  document.body.addEventListener('click', function (e) {
    const openClaim = e.target.closest('[data-sc-open-claim]');
    if (openClaim) {
      const fromShop = scEl('scShop') && scEl('scShop').classList.contains('on') ? 'shop' : 'my';
      scOpenCouponPass(openClaim.dataset.scOpenClaim, fromShop);
      return;
    }
    const cat = e.target.closest('[data-sc-cat]');
    if (cat && !cat.classList.contains('off')) {
      scOpenCategory(cat.dataset.scCat);
      return;
    }
    const shop = e.target.closest('[data-sc-shop]');
    if (shop) {
      state.slug = shop.dataset.scShop;
      scRenderShop();
      scShow('scShop');
      return;
    }
    const claimBatch = e.target.closest('[data-sc-claim-batch]');
    if (claimBatch) {
      scOpenClaimConfirm(claimBatch.dataset.scClaimBatch);
      return;
    }
    const scenBtn = e.target.closest('[data-sc-scenario]');
    if (scenBtn) {
      state.slug = scenBtn.dataset.scScenario;
      state.category = state.slug;
      scRenderShop();
      scShow('scShop');
      return;
    }
    if (e.target.closest('#scResetDemoBtn')) {
      scResetAllShopDemos();
      scRenderHome();
      scToast('Demo data reloaded — fresh offers & coupons');
    }
  });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState !== 'visible') return;
    if (scEl('scCoupon') && scEl('scCoupon').classList.contains('on')) scRenderCouponPass();
    if (scEl('scMy') && scEl('scMy').classList.contains('on')) scRenderMy();
  });
  scShow('scHome');
  scStartRealtimeUi();
}

function startShopCustomer() {
  if (startShopCustomer.done || !scEl('scDistrict')) return;
  startShopCustomer.done = true;
  try {
    bootShopCustomer();
  } catch (e) {
    console.error('Shop customer boot failed', e);
    scToast('Could not start shop flow. Hard-refresh this page.', true);
  }
}

document.addEventListener('DOMContentLoaded', startShopCustomer);
setTimeout(startShopCustomer, 0);