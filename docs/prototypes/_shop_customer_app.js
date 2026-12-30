/** Gixbee shop customer — browse offers, claim daily coupons (shared owner store). */

const SC_BUILD = 'shop-customer-1';
const SC_FLOW = ['Locate', 'Category', 'Offers', 'Shop', 'Claim'];

const state = {
  district: 'Pathanamthitta',
  category: 'all',
  slug: '',
  lastClaim: null,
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
  if (!batch) return { line: 'No live coupon today', available: 0, batch: null };
  const avail = soBatchCounts(store, batch).available;
  return {
    line: scBatchHeadline(batch, store),
    available: avail,
    batch: batch,
  };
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
        ? 'Demo shops are in Thiruvalla · daily coupons reset at midnight IST.'
        : 'Fewer demos outside Pathanamthitta — try Pathanamthitta for the full catalogue.';
  }
  const wallet = scEl('scHomeWallet');
  if (wallet) wallet.innerHTML = scWalletHtml();
  const picks = scEl('scCategoryPick');
  if (!picks) return;
  const rows = SO_CATEGORIES.map(function (cat) {
    const store = scEnsureShopStore(cat.slug);
    if (!scShopServesDistrict(store, state.district) || store.business.deleted_at) return '';
    const t = scOfferTeaser(store);
    const off =
      t.batch && t.available < 1 ? ' off' : scShopServesDistrict(store, state.district) ? '' : ' off';
    return (
      '<button type="button" class="cat-opt' +
      off +
      '" data-sc-cat="' +
      scEsc(cat.slug) +
      '"><span class="cat-ico">' +
      cat.icon +
      '</span><span class="grow"><b>' +
      scEsc(cat.label) +
      '</b><small>' +
      scEsc(store.business.name) +
      '</small><p class="cat-meta">' +
      (t.batch
        ? t.available
          ? t.available + ' coupon' + (t.available === 1 ? '' : 's') + ' left today'
          : 'Sold out today'
        : 'Check offers inside') +
      '</p></span><span class="chev">›</span></button>'
    );
  }).join('');
  picks.innerHTML =
    rows ||
    '<div class="empty">No shops in this district yet. Try <b>Pathanamthitta</b>.</div>';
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
  const list = scEl('scBrowseList');
  if (!list) return;
  const slugs =
    state.category === 'all'
      ? scAllCategorySlugs()
      : [state.category];
  const entries = [];
  slugs.forEach(function (slug) {
    const store = scEnsureShopStore(slug);
    if (!scShopServesDistrict(store, state.district) || store.business.deleted_at) return;
    const t = scOfferTeaser(store);
    entries.push({ slug: slug, store: store, teaser: t, cat: soCategory(slug) });
  });
  if (!entries.length) {
    list.innerHTML = '<div class="empty">No shops listed here. Try <b>Pathanamthitta</b>.</div>';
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
        '</p><p class="meta">' +
        scEsc(e.store.business.opening_hours || '') +
        '</p></span><span class="side"><span class="avail' +
        (t.available ? '' : ' out') +
        '">' +
        (t.batch ? (t.available ? t.available + ' left' : 'Full') : '—') +
        '</span></span></button>'
      );
    })
    .join('');
}

function scRenderShop() {
  const store = scEnsureShopStore(state.slug);
  const cat = soCategory(state.slug);
  const body = scEl('scShopBody');
  const title = scEl('scShopTitle');
  if (!body) return;
  scRenderFlowBar('scFlowShop', 3);
  if (title) title.textContent = store.business.name;
  const batch = scTodayLiveBatch(store);
  const counts = batch ? soBatchCounts(store, batch) : null;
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
  let coupon =
    '<div class="card coupon-card"><p class="fl">Today&apos;s coupon</p>';
  if (!batch) {
    coupon += '<p class="mut">No coupon batch is live right now. Check again tomorrow IST.</p>';
  } else {
    coupon +=
      '<p class="offer-title">' +
      scEsc(scBatchHeadline(batch, store)) +
      '</p><p class="mut">' +
      scEsc(soSummary(batch, false)) +
      '</p><p class="mut">' +
      (batch.exclusion_note ? scEsc(batch.exclusion_note) : '') +
      '</p><p class="avail-line">' +
      (counts.available
        ? '<b>' + counts.available + '</b> of ' + batch.total_count + ' coupons left · valid until midnight IST'
        : '<span class="bad">All claimed for today</span>') +
      '</p><p class="coin-note">' +
      scEsc(SO_COUPON_NOTICE) +
      '</p>';
    if (counts.available) {
      coupon +=
        '<button type="button" class="btn" id="scClaimBtn">Claim for ' +
        SO_CLAIM_COINS +
        ' coins</button>';
    }
  }
  coupon += '</div>';
  let offersHtml = '<p class="section-label">Live offers</p>';
  if (!liveOffers.length) {
    offersHtml += '<p class="mut pad">No other live offers today.</p>';
  } else {
    offersHtml += liveOffers
      .map(function (o) {
        return (
          '<div class="card"><b>' +
          scEsc(o.title) +
          '</b><p class="rate">' +
          scEsc(soSummary(o, false)) +
          '</p><p class="mut">' +
          scEsc(soValidity(o)) +
          '</p></div>'
        );
      })
      .join('');
  }
  body.innerHTML =
    photos +
    '<div class="card"><p class="mut">📍 ' +
    scEsc(store.business.address) +
    '</p><p class="mut">☎ ' +
    scEsc(store.business.phone) +
    '</p></div>' +
    coupon +
    offersHtml;
  const claimBtn = scEl('scClaimBtn');
  if (claimBtn) {
    claimBtn.onclick = function () {
      scOpenClaim(batch.id);
    };
  }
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
  const cust = scGixbeeCustomer();
  body.innerHTML =
    '<div class="code-card"><p class="mut">Show at billing counter</p><p class="code">' +
    scEsc(c.claim_code) +
    '</p><p class="mut">' +
    scEsc(c.offer_summary) +
    '</p></div>' +
    '<div class="card">' +
    '<p class="mut"><b>' +
    scEsc(r.store.business.name) +
    '</b></p>' +
    '<p class="mut">Valid today only · ' +
    scEsc(soDateLabel(c.service_date)) +
    ' until midnight IST</p>' +
    '<p class="mut">Booking as <b>' +
    scEsc(cust.first_name) +
    '</b> · •••• ' +
    scEsc(cust.phone_last4) +
    '</p></div>' +
    '<p class="mut pad">Status: <b>Claimed</b> — shop marks <b>Redeemed</b> when you pay. Cancel at counter before midnight for coin refund.</p>';
}

function scRenderMy() {
  const body = scEl('scMyBody');
  const cust = scGixbeeCustomer();
  if (!body) return;
  const w = scEl('scMyWallet');
  if (w) w.innerHTML = scWalletHtml();
  const rows = scCustomerClaims(cust.id);
  if (!rows.length) {
    body.innerHTML =
      '<div class="empty">No coupons yet. Claim a daily offer from a local shop.</div>';
    return;
  }
  body.innerHTML = rows
    .map(function (row) {
      const c = row.claim;
      const st = c.status;
      return (
        '<article class="card"><span class="tag">' +
        scEsc(soCategory(row.slug).label) +
        '</span><b style="display:block;margin-top:6px">' +
        scEsc(row.store.business.name) +
        '</b><p class="code-sm">' +
        scEsc(c.claim_code) +
        '</p><p class="mut">' +
        scEsc(c.offer_summary) +
        '</p><p class="rate">' +
        scEsc(st.charAt(0).toUpperCase() + st.slice(1)) +
        ' · ' +
        scEsc(soDateLabel(c.service_date)) +
        '</p></article>'
      );
    })
    .join('');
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
  scBind('scSuccessHome', 'onclick', function () {
    scRenderHome();
    scShow('scHome');
  });
  scBind('scBrowseAllBtn', 'onclick', scOpenBrowseAll);
  document.body.addEventListener('click', function (e) {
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
    }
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