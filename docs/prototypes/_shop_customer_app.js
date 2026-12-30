/** Gixbee shop customer — offers, claim, redeem pass (shared owner store). */

const SC_BUILD = 'shop-customer-5';
const SC_FLOW = ['District', 'Choose shop', 'See offer', 'Claim', 'Redeem'];

const state = {
  district: 'Pathanamthitta',
  category: 'all',
  slug: '',
  lastClaim: null,
  viewClaimId: '',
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
  const listings = scLiveListingCount(store);
  if (!batch) {
    return {
      line: 'No coupon batch today',
      available: 0,
      total: 0,
      batch: null,
      urgency: null,
      listings: listings,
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
    listings: listings,
  };
}

function scStatusBadge(claim) {
  const ui = scClaimStatusUi(claim);
  return '<span class="status-pill ' + ui.tone + '">' + scEsc(ui.label) + '</span>';
}

function scRedeemStepsHtml(claim) {
  const ui = scClaimStatusUi(claim);
  const steps = [
    { t: 'Claimed on phone', d: SO_CLAIM_COINS + ' coins paid · code is saved for you' },
    { t: 'Go to the shop', d: 'Today only · before midnight IST' },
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

function scOpenCouponPass(claimId) {
  state.viewClaimId = claimId;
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
  const ui = scClaimStatusUi(claim);
  scRenderFlowBar('scFlowCoupon', 4);
  if (title) title.textContent = claim.status === 'claimed' ? 'Show at counter' : 'Coupon';
  const active = claim.status === 'claimed' && claim.service_date === soIstDate(scNow());
  body.innerHTML =
    scIdentityNote() +
    '<div class="pass-card' +
    (active ? ' live' : '') +
    '"><p class="pass-label">Gixbee coupon</p><p class="code">' +
    scEsc(claim.claim_code) +
    '</p>' +
    scStatusBadge(claim) +
    (ui.countdown ? '<p class="countdown">' + scEsc(ui.countdown) + '</p>' : '') +
    '<p class="mut" style="text-align:center;margin-top:8px">' +
    scEsc(claim.offer_summary) +
    '</p></div>' +
    '<div class="card"><b>' +
    scEsc(store.business.name) +
    '</b><p class="mut">📍 ' +
    scEsc(store.business.address) +
    '</p><p class="mut">☎ ' +
    scEsc(store.business.phone) +
    ' · ' +
    scEsc(store.business.opening_hours || '') +
    '</p></div>' +
    '<div class="card"><p class="fl">What to do at this shop</p><p class="ctx-tip" style="margin:0 0 10px">' +
    scEsc(scShopCustomerTips(row.slug).counter) +
    '</p>' +
    scRedeemStepsHtml(claim) +
    '<p class="mut" style="margin:10px 0 0;font-size:12px">' +
    scEsc(SO_COUPON_NOTICE) +
    '</p></div>' +
    '<div class="card"><p class="fl">Status</p><p class="rate">' +
    scEsc(ui.label) +
    '</p><p class="mut">' +
    scEsc(ui.hint) +
    '</p>' +
    (claim.exclusion_note
      ? '<p class="mut"><b>Exclusions:</b> ' + scEsc(claim.exclusion_note) + '</p>'
      : '') +
    (claim.resolved_at && claim.status !== 'claimed'
      ? '<p class="mut">Updated ' + scEsc(soTime(claim.resolved_at)) + ' IST</p>'
      : '') +
    '</div>' +
  (active
    ? '<p class="mut pad" style="text-align:center">Ask staff to tap <b>Mark Redeemed</b> in the shop owner app, then tap refresh below.</p>'
    : '');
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
        ? '13 real demo shops · each has walk-in offers + a separate today’s coupon batch.'
        : 'Try Pathanamthitta for the full 13-category demo.';
  }
  const wallet = scEl('scHomeWallet');
  if (wallet) wallet.innerHTML = scWalletHtml();
  const how = scEl('scHowItWorks');
  if (how) how.innerHTML = scHowItWorksHtml(false);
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
        '<div class="card highlight"><p class="fl">Active coupon</p><b>' +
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
      (t.listings ? ' · ' + t.listings + ' walk-in offer' + (t.listings === 1 ? '' : 's') : '') +
      '</p></span><span class="chev">›</span></button>'
    );
  }).join('');
  picks.innerHTML =
    rows || '<div class="empty">No shops in this district. Try <b>Pathanamthitta</b>.</div>';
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
    title.textContent =
      state.category === 'all' ? 'All shops' : soCategory(state.category).label;
  }
  if (dist) dist.textContent = '📍 ' + state.district;
  const wallet = scEl('scBrowseWallet');
  if (wallet) wallet.innerHTML = scWalletHtml();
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
    list.innerHTML = '<div class="empty">No shops here. Try <b>Pathanamthitta</b>.</div>';
    return;
  }
  list.innerHTML = entries
    .map(function (e) {
      const t = e.teaser;
      return (
        '<button type="button" class="shop-card" data-sc-shop="' +
        scEsc(e.slug) +
        '"><span class="thumb" style="background:linear-gradient(145deg,#F59E0B,#D97706)">' +
        e.cat.icon +
        '</span><span class="grow"><span class="tag">' +
        scEsc(e.cat.label) +
        '</span><b>' +
        scEsc(e.store.business.name) +
        '</b><p class="mut">' +
        scEsc(t.line) +
        '</p>' +
        (t.batch && t.total
          ? '<p class="urgency-mini ' +
            (t.urgency ? t.urgency.level : '') +
            '">' +
            t.available +
            ' of ' +
            t.total +
            ' coupons left</p>'
          : '') +
        '</span><span class="side"><span class="avail' +
        (t.available ? '' : ' out') +
        '">' +
        (t.batch ? (t.available ? t.available + '/' + t.total : 'Full') : '—') +
        '</span></span></button>'
      );
    })
    .join('');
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
    stepHint.textContent =
      'Walk-in offers below need no code · Today’s coupon above is limited — claim for your GX- pass';
  }
  const cust = scGixbeeCustomer();
  const batch = scTodayLiveBatch(store);
  const av = batch ? scBatchAvailability(store, batch) : null;
  const urgency = av ? scCouponUrgency(av.available, av.total) : null;
  const activeClaim = scActiveClaimForShop(state.slug, cust.id);
  const liveOffers = store.offers.filter(function (o) {
    return o.status === 'live' && soOfferUsableToday(o, soIstDate(scNow()));
  });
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
  const listingNote =
    liveOffers.length && batch && batch.offer_id
      ? (function () {
          const linked = liveOffers.some(function (o) {
            return o.id === batch.offer_id;
          });
          return linked
            ? '<p class="mut" style="font-size:11px;margin:0 0 8px">Coupon uses the same deal as one walk-in offer below, but only claimers get a personal <b>GX-</b> code today.</p>'
            : '<p class="mut" style="font-size:11px;margin:0 0 8px">Today’s coupon is <b>different</b> from the walk-in offers listed below.</p>';
        })()
      : '';
  let coupon =
    scShopContextHtml(state.slug) +
    '<div class="card coupon-card"><p class="fl"><span class="pill-coupon">B · Today&apos;s coupon</span> Limited · your personal GX- code</p>' +
    listingNote;
  if (activeClaim) {
    coupon +=
      '<p class="offer-title">You already claimed today</p><p class="code-sm">' +
      scEsc(activeClaim.claim_code) +
      '</p><p class="mut">Open your pass and show it at the counter.</p>';
  } else if (!batch) {
    coupon += '<p class="mut">No coupon batch live. Check again tomorrow (IST).</p>';
  } else if (batch.claiming_paused) {
    coupon += '<p class="mut">Claiming paused by shop. Try later today.</p>';
  } else {
    coupon += urgency ? scUrgencyBlockHtml(urgency) : '';
    coupon +=
      '<p class="offer-title">' +
      scEsc(scBatchHeadline(batch, store)) +
      '</p><p class="rate">' +
      scEsc(soSummary(batch, false)) +
      '</p>' +
      (batch.exclusion_note ? '<p class="mut">' + scEsc(batch.exclusion_note) + '</p>' : '') +
      '<p class="coin-note">' +
      scEsc(SO_COUPON_NOTICE) +
      '</p>';
  }
  coupon += '</div>';
  let stickyHtml = '';
  if (sticky) {
    if (activeClaim) {
      stickyHtml =
        '<p class="sticky-hint">Your coupon is ready — show the pass at billing.</p><button type="button" class="btn" id="scOpenPassBtn">Open coupon pass</button>';
    } else if (batch && av && av.available > 0) {
      const stickyUrg =
        urgency && urgency.level === 'hot'
          ? '<p class="sticky-hint urgent">Only <b>' +
            av.available +
            '</b> of <b>' +
            av.total +
            '</b> left — claim now</p>'
          : '<p class="sticky-hint"><b>' +
            av.available +
            '</b> of <b>' +
            av.total +
            '</b> coupons still available today</p>';
      stickyHtml =
        stickyUrg +
        '<button type="button" class="btn" id="scClaimBtn">Claim for ' +
        SO_CLAIM_COINS +
        ' coins</button>';
    } else if (batch && av && !av.available) {
      stickyHtml =
        '<p class="sticky-hint bad">0 of ' +
        av.total +
        ' left — all claimed. Try another shop or come back tomorrow.</p>';
    }
    sticky.innerHTML = stickyHtml;
    const openPass = scEl('scOpenPassBtn');
    if (openPass) {
      openPass.onclick = function () {
        scOpenCouponPass(activeClaim.id);
      };
    }
    const claimBtn = scEl('scClaimBtn');
    if (claimBtn) {
      claimBtn.onclick = function () {
        scOpenClaim(batch.id);
      };
    }
  }
  let offersHtml =
    '<p class="section-label"><span class="pill-listing">A · Walk-in offers</span> Show at shop · no Gixbee coupon</p>';
  offersHtml += liveOffers.length
    ? liveOffers
        .map(function (o) {
          const isCouponDup = batch && batch.offer_id === o.id;
          return (
            '<div class="card listing-card"><span class="listing-tag">Info only</span><b>' +
            scEsc(o.title) +
            '</b><p class="rate">' +
            scEsc(soSummary(o, false)) +
            '</p><p class="mut">' +
            scEsc(soValidity(o)) +
            '</p>' +
            (isCouponDup
              ? '<p class="mut" style="font-size:11px">Also published as <b>today’s limited coupon</b> — claim above if you want a GX- code.</p>'
              : '') +
            '</div>'
          );
        })
        .join('')
    : '<p class="mut pad">No walk-in offers listed today. Today’s coupon may still be live above.</p>';
  body.innerHTML =
    photos +
    '<div class="card"><p class="mut">📍 ' +
    scEsc(store.business.address) +
    '</p><p class="mut">☎ ' +
    scEsc(store.business.phone) +
    '</p></div>' +
    coupon +
    offersHtml;
}

function scOpenClaim(batchId) {
  const res = scClaimAtShop(state.slug, batchId);
  if (res.err) return scToast(res.err, true);
  state.lastClaim = res;
  scRenderClaimSuccess();
  scShow('scSuccess');
}

function scRenderClaimSuccess() {
  const body = scEl('scSuccessBody');
  const r = state.lastClaim;
  if (!body || !r) return;
  const c = r.claim;
  scRenderFlowBar('scFlowSuccess', 3);
  body.innerHTML =
    '<div class="pass-card live"><p class="mut">Next: visit the shop</p><p class="code">' +
    scEsc(c.claim_code) +
    '</p><p class="mut">' +
    scEsc(c.offer_summary) +
    '</p></div>' +
    '<div class="card"><b>' +
    scEsc(r.store.business.name) +
    '</b><p class="mut">Valid until midnight IST · ' +
    scEsc(soDateLabel(c.service_date)) +
    '</p></div>' +
    scRedeemStepsHtml(c) +
    '<div class="btn-row"><button type="button" class="btn" id="scSuccessPassBtn">Open coupon pass</button>' +
    '<button type="button" class="btn ghost" id="scSuccessMyBtn">My coupons</button></div>';
  scBind('scSuccessPassBtn', 'onclick', function () {
    scOpenCouponPass(c.id);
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
  if (w) w.innerHTML = scWalletHtml();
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
      '<div class="empty">No coupons yet. Pick a shop, claim today&apos;s offer, then redeem at the counter.</div>';
    return;
  }
  function card(row) {
    const c = row.claim;
    return (
      '<button type="button" class="coupon-row" data-sc-open-claim="' +
      scEsc(c.id) +
      '"><span class="grow"><span class="tag">' +
      scEsc(soCategory(row.slug).label) +
      '</span><b>' +
      scEsc(row.store.business.name) +
      '</b><p class="code-sm">' +
      scEsc(c.claim_code) +
      '</p><p class="mut">' +
      scEsc(c.offer_summary) +
      '</p></span><span class="col-status">' +
      scStatusBadge(c) +
      '<small>' +
      scEsc(soDateLabel(c.service_date)) +
      '</small></span></button>'
    );
  }
  let html = '';
  if (active.length) {
    html += '<p class="section-label">Redeem today</p>' + active.map(card).join('');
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
    scRenderMy();
    scShow('scMy');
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
      scOpenCouponPass(openClaim.dataset.scOpenClaim);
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
      scToast('Demo shops reloaded with fresh offers & coupons');
    }
  });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState !== 'visible') return;
    if (scEl('scCoupon') && scEl('scCoupon').classList.contains('on')) scRenderCouponPass();
    if (scEl('scMy') && scEl('scMy').classList.contains('on')) scRenderMy();
  });
  scShow('scHome');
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