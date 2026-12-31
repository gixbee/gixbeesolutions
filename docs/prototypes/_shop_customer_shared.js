/** Shop customer prototype — load owner stores, session, marketplace helpers. */

/** Plain-language hints per shop category — customer-facing only. */
const SC_SHOP_CUSTOMER_TIPS = {
  dental_clinics: {
    line: 'Dental check-ups, scaling & consultation offers.',
    counter: 'Book or walk in · show coupon at billing before payment.',
  },
  fitness_gym: {
    line: 'Gym memberships & quarterly plan discounts.',
    counter: 'Show at front desk when signing up or renewing.',
  },
  labs_diagnostics: {
    line: 'Lab tests & full-body health packages.',
    counter: 'Show at sample collection or billing counter.',
  },
  opticals: {
    line: 'Frames, lenses & eye-test bundles.',
    counter: 'Choose frames first · show coupon when you pay.',
  },
  jewellery: {
    line: 'Making-charge discounts & festive jewellery deals.',
    counter: 'Show before bill is printed at the jewellery counter.',
  },
  textiles_boutiques: {
    line: 'Boutique & textile purchase offers.',
    counter: 'Show at billing when you settle your cart.',
  },
  study_abroad: {
    line: 'Counselling & application-fee concessions.',
    counter: 'Show at the consultancy front desk.',
  },
  tailoring: {
    line: 'Stitching & alteration offers.',
    counter: 'Show when collecting finished work or paying advance.',
  },
  medical_surgical: {
    line: 'Wellness devices & surgical supply discounts.',
    counter: 'Show at pharmacy / billing before invoice.',
  },
  hardware_sanitary: {
    line: 'Fittings, faucets & hardware purchase deals.',
    counter: 'Show at shop billing counter before payment.',
  },
  furniture: {
    line: 'Showroom furniture & home setup offers.',
    counter: 'Show when you confirm order & pay deposit.',
  },
  paint_shops: {
    line: 'Paint & coating purchase discounts.',
    counter: 'Show at counter when buying tins / shades.',
  },
  car_bike_accessories: {
    line: 'Seat covers, lights & accessory deals.',
    counter: 'Show before fitting charges are added to bill.',
  },
};

function scShopCustomerTips(slug) {
  return (
    SC_SHOP_CUSTOMER_TIPS[slug] || {
      line: 'Local offers for today only.',
      counter: 'Show your Gixbee code at the billing counter.',
    }
  );
}

function scExclusionPlain(cat) {
  return String((cat && cat.exclusion_hint) || '').replace(/^e\.g\.,\s*/i, '');
}

const SC_SESSION_KEY = 'gixbee_shop_customer_v1';
const SC_SHOP_KEY_PREFIX = 'gixbee_shop_owner_v2_';
const SC_START_COINS = 24;
let SC_MEM_STORAGE = null;

function scStorageGet(key) {
  try {
    return localStorage.getItem(key);
  } catch (e) {
    return SC_MEM_STORAGE ? SC_MEM_STORAGE[key] : null;
  }
}

function scStorageSet(key, val) {
  try {
    localStorage.setItem(key, val);
  } catch (e) {
    if (!SC_MEM_STORAGE) SC_MEM_STORAGE = {};
    SC_MEM_STORAGE[key] = val;
  }
}

function scStorageRemove(key) {
  try {
    localStorage.removeItem(key);
  } catch (e) {
    if (SC_MEM_STORAGE) delete SC_MEM_STORAGE[key];
  }
}

function scEl(id) {
  return document.getElementById(id);
}

function scEsc(s) {
  return String(s == null ? '' : s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function scToast(msg, bad) {
  const t = scEl('scToast');
  if (!t) return;
  t.textContent = msg;
  t.className = 'toast on' + (bad ? ' bad' : '');
  clearTimeout(scToast._tm);
  scToast._tm = setTimeout(function () {
    t.className = 'toast';
  }, 3200);
}

function scShow(screenId) {
  document.querySelectorAll('.scr').forEach(function (s) {
    s.classList.toggle('on', s.id === screenId);
    s.classList.toggle('sc-home', s.id === 'scHome');
  });
  window.scrollTo(0, 0);
  const active = scEl(screenId);
  if (active) active.scrollTop = 0;
}

function scSession() {
  try {
    return JSON.parse(scStorageGet(SC_SESSION_KEY) || 'null') || {};
  } catch (e) {
    return {};
  }
}

function scSaveSession(sess) {
  scStorageSet(SC_SESSION_KEY, JSON.stringify(sess));
}

function scClockOffset() {
  return +(scStorageGet('gixbee_shop_owner_clock_offset') || 0);
}

function scNow() {
  return Date.now() + scClockOffset();
}

/** Logged-in Gixbee user — production from auth profile. */
function scGixbeeCustomer() {
  const sess = scSession();
  let phone = String(sess.phone || '')
    .replace(/\D/g, '')
    .replace(/^91(?=\d{10}$)/, '');
  if (!/^[6-9]\d{9}$/.test(phone)) phone = '9847012345';
  const first = String(sess.first_name || '').trim() || 'Anjali';
  const id = sess.customer_id || 'cus_gixbee_' + phone.slice(-4);
  return {
    id: id,
    first_name: first,
    phone: phone,
    phone_last4: phone.slice(-4),
  };
}

function scKeralaDistricts() {
  return [
    'Pathanamthitta',
    'Alappuzha',
    'Kottayam',
    'Thiruvananthapuram',
    'Ernakulam',
    'Thrissur',
    'Kollam',
    'Idukki',
    'Palakkad',
    'Malappuram',
    'Kozhikode',
    'Wayanad',
    'Kannur',
    'Kasaragod',
  ];
}

function scShopServesDistrict(store, district) {
  if (!district) return true;
  const addr = String((store.business && store.business.address) || '').toLowerCase();
  const d = district.toLowerCase();
  if (addr.indexOf(d) >= 0) return true;
  if (district === 'Pathanamthitta' && addr.indexOf('thiruvalla') >= 0) return true;
  return district === 'Pathanamthitta';
}

function scReadStore(slug) {
  try {
    return JSON.parse(scStorageGet(SC_SHOP_KEY_PREFIX + slug) || 'null');
  } catch (e) {
    return null;
  }
}

function scWriteStore(slug, store) {
  scStorageSet(SC_SHOP_KEY_PREFIX + slug, JSON.stringify(store));
}

function scEnsureShopStore(slug) {
  let store = scReadStore(slug);
  const now = scNow();
  if (!store || store.version !== 2 || store.seed_profile !== SO_MARKET_SEED_PROFILE) {
    store = soSeedStore(slug, now);
    scWriteStore(slug, store);
  } else {
    if (soCloseEndedDays(store, now)) scWriteStore(slug, store);
  }
  return store;
}

function scResetAllShopDemos() {
  scAllCategorySlugs().forEach(function (slug) {
    scStorageRemove(SC_SHOP_KEY_PREFIX + slug);
  });
  scEnsureMarketStores();
}

/** Guided E2E paths — each shop has different listing offers vs today’s coupon. */
const SC_DEMO_SCENARIOS = [
  {
    slug: 'opticals',
    title: 'Almost gone — claim fast',
    story: 'Walk-in: BOGO frames. Today’s coupon: same BOGO but only 2 of 10 left.',
    badge: 'hot',
  },
  {
    slug: 'jewellery',
    title: 'Different coupon vs listings',
    story: 'Listings: 0% making on chains. Coupon today: ₹750 off ₹30,000+ (1 left).',
    badge: 'hot',
  },
  {
    slug: 'furniture',
    title: 'Sold out today',
    story: 'Walk-in delivery offer still shown. Coupon batch: 0 of 6 — try another listing.',
    badge: 'out',
  },
  {
    slug: 'dental_clinics',
    title: 'Free consult + paid coupon',
    story: 'Free OP consultation (info). Coupon: ₹300 off scaling — claim then show GX- code.',
    badge: 'ok',
  },
  {
    slug: 'labs_diagnostics',
    title: 'Plenty left',
    story: 'Panel offer listed. Coupon: cashback batch — 20 of 25 still available.',
    badge: 'ok',
  },
];

function scScenarioPickHtml() {
  return (
    '<p class="section-head" style="padding-top:4px">Try real demo scenarios</p>' +
    '<p class="mut pad" style="margin-top:-6px">Each place has <b>walk-in offers</b> (no code) and a separate <b>today’s coupon</b> (claim → GX- code).</p>' +
    SC_DEMO_SCENARIOS.map(function (s) {
      const cat = soCategory(s.slug);
      return (
        '<button type="button" class="scenario-card ' +
        s.badge +
        '" data-sc-scenario="' +
        scEsc(s.slug) +
        '"><span class="sc-ico">' +
        cat.icon +
        '</span><span class="grow"><b>' +
        scEsc(s.title) +
        '</b><small>' +
        scEsc(cat.label) +
        '</small><p class="mut" style="margin:6px 0 0;font-size:12px">' +
        scEsc(s.story) +
        '</p></span><span class="chev">›</span></button>'
      );
    }).join('') +
    '<p class="mut pad" style="font-size:11px">Pair with owner demo → Coupon Taken → Mark Redeemed.</p>' +
    '<button type="button" class="btn ghost compact" id="scResetDemoBtn" style="margin:0 16px 8px">Reload demo offers &amp; coupons</button>'
  );
}

function scCouponLinkedOfferIds(store) {
  const ids = {};
  scTodayLiveBatchesList(store).forEach(function (b) {
    if (b.offer_id) ids[b.offer_id] = true;
  });
  return ids;
}

function scWalkInOfferCount(store) {
  const today = soIstDate(scNow());
  const linked = scCouponLinkedOfferIds(store);
  return store.offers.filter(function (o) {
    return o.status === 'live' && soOfferUsableToday(o, today) && !linked[o.id];
  }).length;
}

function scLiveListingCount(store) {
  return scWalkInOfferCount(store);
}

function scAllCategorySlugs() {
  return SO_CATEGORIES.map(function (c) {
    return c.slug;
  });
}

function scEnsureMarketStores() {
  scAllCategorySlugs().forEach(scEnsureShopStore);
}

function scTodayLiveBatchesList(store) {
  const now = scNow();
  soCloseEndedDays(store, now);
  return soTodayBatches(store, now).filter(function (b) {
    return !b.claiming_paused && b.status !== 'paused';
  });
}

function scTodayLiveBatch(store) {
  return scTodayLiveBatchesList(store)[0] || null;
}

function scBatchHeadline(batch, store) {
  if (!batch) return 'No coupon today';
  return batch.offer_title || soSummary(batch, true) || 'Daily coupon';
}

/** Daily batch scarcity — same counts as owner (`claimed + redeemed` vs `total_count`). */
function scBatchAvailability(store, batch) {
  if (!batch) return { available: 0, total: 0, claimed: 0, redeemed: 0 };
  const c = soBatchCounts(store, batch);
  return {
    available: c.available,
    total: c.total,
    claimed: c.claimed,
    redeemed: c.redeemed,
    taken: c.claimed + c.redeemed,
  };
}

function scCouponUrgency(available, total) {
  if (!total || total <= 0) {
    return { text: 'No batch today', sub: '', level: 'none', pct: 0, available: 0, total: 0 };
  }
  if (available <= 0) {
    return {
      text: '0 of ' + total + ' left today',
      sub: 'All ' + total + ' coupons were claimed. New batch tomorrow after midnight IST.',
      level: 'out',
      pct: 0,
      available: 0,
      total: total,
    };
  }
  const pct = Math.round((available / total) * 100);
  let level = 'ok';
  let sub = 'Limited daily batch · resets at midnight IST';
  if (available <= 3 || available / total <= 0.15) {
    level = 'hot';
    sub = 'Almost gone — claim now before today\'s batch runs out';
  } else if (available <= 8 || available / total <= 0.35) {
    level = 'warn';
    sub = 'Going fast — only a few coupons left for today';
  }
  return {
    text: available + ' of ' + total + ' coupons remaining',
    sub: sub,
    level: level,
    pct: pct,
    available: available,
    total: total,
  };
}

function scHowItWorksHtml(compact) {
  if (compact) {
    return (
      '<div class="two-features compact">' +
      '<p><b>Walk-in offers</b> — mention at billing, no Gixbee code.</p>' +
      '<p><b>Today’s coupon</b> — limited slots · claim · show <b>GX-</b> code.</p></div>'
    );
  }
  return scHowItWorksHtmlFull();
}

function scHowItWorksHtmlFull() {
  const steps = [
    { n: '1', t: 'Pick a place', d: 'Clinic, shop, gym, or other category' },
    { n: '2', t: 'Claim coupon', d: 'Today only · saved to your account' },
    { n: '3', t: 'Visit & redeem', d: 'Go before midnight IST' },
    { n: '4', t: 'Show GX- code', d: 'Staff applies offer on your bill' },
  ];
  return (
    '<div class="flow-help"><p class="fl" style="margin:0 0 8px">Two ways to save</p>' +
    '<div class="two-features">' +
    '<div class="feat coupon"><span class="feat-tag">1</span><b>Today&apos;s coupon</b><small>Limited daily offer · claim on Gixbee · redeem with your <b>GX-</b> code.</small></div>' +
    '<div class="feat"><span class="feat-tag">2</span><b>Walk-in offers</b><small>Listing deals at the place · mention at billing · no coupon code.</small></div></div>' +
    '<p class="fl" style="margin:14px 0 10px">After you claim</p><div class="flow-steps">' +
    steps
      .map(function (s) {
        return (
          '<div class="flow-step"><span class="flow-n">' +
          s.n +
          '</span><b>' +
          scEsc(s.t) +
          '</b><small>' +
          scEsc(s.d) +
          '</small></div>'
        );
      })
      .join('') +
    '</div></div>'
  );
}

/** Redeemable coupon offer only — never reuse for walk-in listing cards. */
function scCouponOfferTitle(src, store) {
  if (src.offer_title) return src.offer_title;
  if (src.custom_headline) return src.custom_headline;
  return scBatchHeadline(src, store);
}

function scCouponOfferDetail(src, store) {
  if (src.claim_code) return src.offer_summary || soSummary(src, true);
  return soSummary(src, false);
}

function scCouponServiceDate(src) {
  return src.service_date || soIstDate(scNow());
}

/** Full offer block on every coupon ticket (title, benefit, validity, exclusions). */
function scCouponOfferBodyHtml(src, store, opts) {
  opts = opts || {};
  const title = scCouponOfferTitle(src, store);
  const benefitFull = soSummary(src, false);
  const benefitRedeem = src.claim_code
    ? src.offer_summary || soSummary(src, true)
    : soSummary(src, true);
  const scen = soScenario(src.scenario_type);
  let h =
    '<p class="ticket-badge">Coupon offer details</p><p class="ticket-title">' +
    scEsc(title) +
    '</p><p class="ticket-rate">' +
    scEsc(benefitFull || benefitRedeem) +
    '</p>';
  if (benefitRedeem && benefitFull && benefitRedeem !== benefitFull) {
    h += '<p class="ticket-sub">Applied at billing: ' + scEsc(benefitRedeem) + '</p>';
  }
  if (src.scenario_type === 'custom' && src.custom_summary) {
    const merged = (benefitFull || '') + (benefitRedeem || '');
    if (merged.indexOf(src.custom_summary) < 0) {
      h += '<p class="ticket-sub">' + scEsc(src.custom_summary) + '</p>';
    }
  }
  if (scen) {
    h +=
      '<p class="ticket-meta"><span>Offer type:</span> ' +
      scEsc(scen.label) +
      (scen.example ? ' · e.g. ' + scEsc(scen.example) : '') +
      '</p>';
  }
  h +=
    '<p class="ticket-valid">Valid on ' +
    scEsc(soDateLabel(scCouponServiceDate(src))) +
    ' until midnight IST</p>';
  if (!src.claim_code) {
    const slug = opts.slug || (store.business && store.business.category) || '';
    const v = soVenueTerms(slug);
    h +=
      '<p class="ticket-meta">' +
      scEsc(v.perDay) +
      ' · tap Claim to lock this offer to your account</p>';
  }
  if (src.exclusion_note) {
    h += '<p class="ticket-excl"><b>Exclusions:</b> ' + scEsc(src.exclusion_note) + '</p>';
  }
  return h;
}

function scCouponRedeemInTicketHtml(claim, slug, previewOnly) {
  if (claim && claim.claim_code) {
    const tips = slug ? scShopCustomerTips(slug) : null;
    return (
      '<div class="ticket-redeem">' +
      '<p class="ticket-redeem-title">How to redeem this coupon</p>' +
      scRedeemStepsHtml(claim, slug) +
      (tips
        ? '<p class="ctx-tip" style="margin:10px 0 0"><b>' +
          scEsc(soVenueTerms(slug).atVenue) +
          ':</b> ' +
          scEsc(tips.counter) +
          '</p>'
        : '') +
      '<p class="mut" style="margin:10px 0 0;font-size:11px">Staff confirms in the ' +
      scEsc(soVenueTerms(slug).ownerApp) +
      ' · tap Refresh on this pass after they redeem.</p>' +
      '</div>'
    );
  }
  if (previewOnly) {
    const v = slug ? soVenueTerms(slug) : soVenueTerms('');
    return (
      '<div class="ticket-redeem preview">' +
      '<p class="ticket-redeem-title">How you will redeem</p>' +
      '<ol class="redeem-steps redeem-preview">' +
      '<li><b>Claim</b><span>Save today&apos;s coupon offer to your account</span></li>' +
      '<li><b>' +
      scEsc(v.visit) +
      '</b><span>Before midnight IST on the valid date</span></li>' +
      '<li><b>Show GX- code</b><span>At the billing counter before payment</span></li>' +
      '<li><b>Offer applied</b><span>Staff marks redeemed · you pay the reduced bill</span></li>' +
      '</ol></div>'
    );
  }
  return '';
}

function scCouponTicketCardHtml(src, store, opts) {
  opts = opts || {};
  const code = opts.code || (src.claim_code ? src.claim_code : '');
  const foot = opts.foot || '';
  const redeemClaim = opts.claim || (src.claim_code ? src : null);
  const slug = opts.slug || '';
  return (
    '<div class="coupon-ticket' +
    (opts.live ? ' live' : '') +
    '">' +
    scCouponOfferBodyHtml(src, store, opts) +
    (opts.urgency
      ? scUrgencyBlockHtml(opts.urgency, {
          insideTicket: true,
          batchId: opts.batchId || src.id,
          slug: slug,
        })
      : '') +
    (code
      ? '<p class="ticket-code-label">Your GX- code</p><p class="ticket-code">' + scEsc(code) + '</p>'
      : '') +
    scCouponRedeemInTicketHtml(redeemClaim, slug, opts.redeemPreview && !redeemClaim) +
    (foot ? '<p class="ticket-foot">' + foot + '</p>' : '') +
    '</div>'
  );
}

function scCouponBatchBlockHtml(batch, store, slug, activeClaim) {
  const av = scBatchAvailability(store, batch);
  const urgency = scCouponUrgency(av.available, av.total);
  const claimedHere = activeClaim && activeClaim.batch_id === batch.id;
  let html = '<div class="coupon-batch-block">';
  if (claimedHere) {
    html +=
      '<p class="zone-state claimed">✓ You claimed this coupon today</p>' +
      scCouponTicketCardHtml(activeClaim, store, {
        live: true,
        code: activeClaim.claim_code,
        slug: slug,
        claim: activeClaim,
      }) +
      '<button type="button" class="btn compact ticket-claim" data-sc-open-claim="' +
      scEsc(activeClaim.id) +
      '">Open coupon pass</button>';
  } else if (activeClaim) {
    const v = soVenueTerms(slug);
    html +=
      '<p class="mut" style="margin:0 0 10px;font-size:12px">You already have a coupon ' +
      scEsc(v.hasCoupon) +
      ' today. ' +
      scEsc(v.perDay) +
      '.</p>' +
      scCouponTicketCardHtml(batch, store, {
        slug: slug,
        redeemPreview: true,
        urgency: urgency,
        batchId: batch.id,
      });
  } else if (av.available < 1) {
    html += scCouponTicketCardHtml(batch, store, {
      slug: slug,
      redeemPreview: true,
      urgency: urgency,
      batchId: batch.id,
      foot: 'All slots claimed for today · new batch tomorrow after midnight IST.',
    });
    html += '<p class="mut ticket-sold">Sold out today</p>';
  } else {
    html += scCouponTicketCardHtml(batch, store, {
      slug: slug,
      redeemPreview: true,
      urgency: urgency,
      batchId: batch.id,
      foot: 'This offer is locked to your GX- code after you claim.',
    });
    html +=
      '<button type="button" class="btn compact ticket-claim" data-sc-claim-batch="' +
      scEsc(batch.id) +
      '">Claim this coupon</button>';
  }
  return html + '</div>';
}

function scCouponZoneShopHtml(ctx) {
  const store = ctx.store;
  const slug = ctx.slug || (store.business && store.business.category) || '';
  const v = soVenueTerms(slug);
  const activeClaim = ctx.activeClaim;
  const paused = (store.batches || []).filter(function (b) {
    return b.service_date === soIstDate(scNow()) && !b.closed_at && b.claiming_paused;
  });
  const batches = scTodayLiveBatchesList(store);
  let inner = '';
  if (activeClaim && !batches.some(function (b) { return b.id === activeClaim.batch_id; })) {
    inner =
      '<p class="zone-state claimed">✓ Claimed today</p>' +
      scCouponTicketCardHtml(activeClaim, store, {
        live: true,
        code: activeClaim.claim_code,
        slug: slug,
        claim: activeClaim,
      }) +
      '<button type="button" class="btn compact ticket-claim" data-sc-open-claim="' +
      scEsc(activeClaim.id) +
      '">Open coupon pass</button>';
  } else if (!batches.length && !paused.length) {
    inner =
      '<div class="coupon-ticket empty"><p class="ticket-badge muted">No coupon today</p><p class="mut" style="margin:0">No limited coupon right now. ' +
      scEsc(v.offers) +
      ' above may still apply.</p></div>';
  } else if (!batches.length && paused.length) {
    inner =
      '<div class="coupon-ticket empty"><p class="ticket-badge muted">Claiming paused</p><p class="mut" style="margin:0">This ' +
      scEsc(v.sing) +
      ' paused new claims. Try again later today.</p></div>';
  } else {
    inner = batches
      .map(function (b) {
        return scCouponBatchBlockHtml(b, store, slug, activeClaim);
      })
      .join('');
  }
  return (
    '<div class="coupon-zone" role="region" aria-labelledby="scCouponZoneTitle">' +
    '<p class="zone-kicker" id="scCouponZoneTitle">Today&apos;s coupon offers</p>' +
    '<p class="zone-lead">' +
    scEsc(v.zoneLead) +
    '</p>' +
    inner +
    '</div>'
  );
}

function scShopAddressCardHtml(store) {
  return (
    '<div class="card shop-meta-card"><p class="mut" style="margin:0">📍 ' +
    scEsc(store.business.address) +
    '</p><p class="shop-hours">🕐 ' +
    scEsc(store.business.opening_hours || 'Hours on request') +
    '</p><p class="mut" style="margin:8px 0 0">☎ ' +
    scEsc(store.business.phone) +
    '</p></div>'
  );
}

function scWalkInOffersSectionHtml(store) {
  const slug = (store.business && store.business.category) || '';
  const v = soVenueTerms(slug);
  const today = soIstDate(scNow());
  const linked = scCouponLinkedOfferIds(store);
  const liveOffers = store.offers.filter(function (o) {
    return o.status === 'live' && soOfferUsableToday(o, today);
  });
  const walkIn = liveOffers.filter(function (o) {
    return !linked[o.id];
  });
  let html =
    '<div class="offer-split" role="separator"><span>' +
    scEsc(v.offers) +
    '</span></div>' +
    '<p class="section-label listing-intro">' +
    scEsc(v.listingIntro) +
    '</p>';
  if (!walkIn.length) {
    html +=
      '<p class="mut pad">No other walk-in offers today.' +
      (Object.keys(linked).length
        ? ' Today&apos;s coupon deals are in the section below.'
        : '') +
      '</p>';
    return html;
  }
  html += walkIn
    .map(function (o) {
      return (
        '<div class="card walk-in-card"><span class="walk-in-tag">' +
        scEsc(v.offerTag) +
        '</span><b>' +
        scEsc(o.title) +
        '</b><p class="rate walk-in-rate">' +
        scEsc(soSummary(o, false)) +
        '</p><p class="mut">' +
        scEsc(soValidity(o)) +
        (o.exclusion_note ? '<br><span style="font-size:11px">' + scEsc(o.exclusion_note) + '</span>' : '') +
        '</p></div>'
      );
    })
    .join('');
  return html;
}

function scShopContextHtml(slug) {
  const cat = soCategory(slug);
  const tips = scShopCustomerTips(slug);
  return (
    '<div class="shop-context"><span class="ctx-ico">' +
    cat.icon +
    '</span><div class="grow"><b>' +
    scEsc(cat.label) +
    '</b><p class="mut" style="margin:4px 0">' +
    scEsc(tips.line) +
    '</p><p class="ctx-tip"><b>' +
    scEsc(soVenueTerms(slug).atVenue) +
    ':</b> ' +
    scEsc(tips.counter) +
    '</p><p class="mut" style="font-size:11px;margin:6px 0 0">' +
    scEsc(scExclusionPlain(cat)) +
    '</p></div></div>'
  );
}

function scIstMsUntilMidnight(now) {
  const today = soIstDate(now);
  const nextMid = soIstMidnight(soAddDays(today, 1));
  return Math.max(0, nextMid - now);
}

function scFormatIstCountdown(ms) {
  const sec = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = sec % 60;
  const ss = s < 10 ? '0' + s : '' + s;
  if (h > 0) return 'Resets in ' + h + 'h ' + m + 'm ' + ss + 's';
  return 'Resets in ' + m + 'm ' + ss + 's';
}

function scLiveStockMetaLine(urgency) {
  const taken = urgency.total - urgency.available;
  if (taken > 0) {
    return taken + ' already claimed · ' + urgency.available + ' still available';
  }
  return urgency.available + ' available · be the first to claim';
}

function scLiveStockInTicketHtml(urgency, opts) {
  const taken = urgency.total - urgency.available;
  const pctLeft = urgency.total ? Math.max(0, Math.round((urgency.available / urgency.total) * 100)) : 0;
  const pctTaken = urgency.total ? Math.max(0, 100 - pctLeft) : 0;
  const slug = opts.slug || '';
  const alert =
    urgency.level === 'hot' || urgency.level === 'warn' || urgency.level === 'out'
      ? '<p class="live-alert">' + scEsc(urgency.sub) + '</p>'
      : '';
  return (
    '<div class="live-stock urgency inside-ticket ' +
    urgency.level +
    '" role="status" data-sc-live-stock data-batch-id="' +
    scEsc(opts.batchId) +
    '" data-shop-slug="' +
    scEsc(slug) +
    '"><div class="live-stock-inner">' +
    '<div class="live-stock-head">' +
    '<span class="live-pill"><span class="live-dot" aria-hidden="true"></span>Live now</span>' +
    '<span class="live-reset" data-sc-reset-clock aria-live="polite">' +
    scEsc(scFormatIstCountdown(scIstMsUntilMidnight(scNow()))) +
    '</span></div>' +
    '<div class="live-stock-hero">' +
    '<div class="live-stock-main"><span class="live-left-num" data-sc-live-left>' +
    urgency.available +
    '</span><span class="live-left-label">left</span></div>' +
    '<div class="live-stock-of">out of <strong data-sc-live-total>' +
    urgency.total +
    '</strong> today</div></div>' +
    '<div class="live-track-wrap" aria-hidden="true"><div class="live-track">' +
    '<span class="live-track-taken" data-sc-live-taken-bar style="width:' +
    pctTaken +
    '%"></span>' +
    '<span class="live-track-left" data-sc-live-left-bar style="width:' +
    pctLeft +
    '%"></span></div></div>' +
    '<p class="live-line" data-sc-live-line>' +
    scEsc(urgency.text) +
    '</p>' +
    '<p class="live-sub">Limited daily batch · resets at midnight IST</p>' +
    alert +
    '<p class="live-meta" data-sc-live-meta>' +
    scEsc(scLiveStockMetaLine(urgency)) +
    '</p></div></div>'
  );
}

function scUrgencyBlockHtml(urgency, opts) {
  if (!urgency || urgency.level === 'none') return '';
  opts = opts || {};
  const compact = opts.compact;
  const insideTicket = opts.insideTicket;
  if (insideTicket && opts.batchId) {
    return scLiveStockInTicketHtml(urgency, opts);
  }
  const taken = urgency.total - urgency.available;
  const fill = urgency.total ? Math.max(4, Math.round((urgency.available / urgency.total) * 100)) : 0;
  return (
    '<div class="urgency ' +
    urgency.level +
    (compact ? ' compact' : '') +
    (insideTicket ? ' inside-ticket' : '') +
    '" role="status"><div class="urgency-top"><span class="urgency-num"><b>' +
    urgency.available +
    '</b><small>left</small></span><span class="urgency-of">out of <b>' +
    urgency.total +
    '</b> today</span></div>' +
    (!compact || insideTicket
      ? '<div class="urgency-track" aria-hidden="true"><span style="width:' +
        fill +
        '%"></span></div>'
      : '') +
    '<p class="urgency-line">' +
    scEsc(urgency.text) +
    '</p>' +
    (compact && !insideTicket ? '' : '<p class="urgency-sub">' + scEsc(urgency.sub) + '</p>') +
    (taken > 0 && (!compact || insideTicket)
      ? '<p class="urgency-meta">' +
        taken +
        ' already claimed · ' +
        urgency.available +
        ' still available</p>'
      : '') +
    '</div>'
  );
}

function scCoinBalance(customerId) {
  let bal = SC_START_COINS;
  scAllCategorySlugs().forEach(function (slug) {
    const store = scReadStore(slug);
    if (!store || !store.coin_ledger) return;
    store.coin_ledger.forEach(function (e) {
      if (e.customer_id === customerId) bal += num(e.amount);
    });
  });
  return Math.max(0, bal);
}

function scCustomerClaims(customerId) {
  const out = [];
  scAllCategorySlugs().forEach(function (slug) {
    const store = scReadStore(slug);
    if (!store) return;
    (store.claims || []).forEach(function (c) {
      if (c.customer_id === customerId) {
        out.push({ slug: slug, store: store, claim: c });
      }
    });
  });
  return out.sort(function (a, b) {
    return Date.parse(b.claim.claimed_at) - Date.parse(a.claim.claimed_at);
  });
}

function scReloadAllStores() {
  scAllCategorySlugs().forEach(function (slug) {
    scEnsureShopStore(slug);
  });
}

function scFindCustomerClaim(claimId, customerId) {
  let hit = null;
  scAllCategorySlugs().forEach(function (slug) {
    if (hit) return;
    const store = scReadStore(slug);
    if (!store) return;
    (store.claims || []).forEach(function (c) {
      if (c.id === claimId && (!customerId || c.customer_id === customerId)) {
        hit = { slug: slug, store: store, claim: c };
      }
    });
  });
  return hit;
}

function scActiveClaimForShop(slug, customerId) {
  const store = scReadStore(slug);
  if (!store) return null;
  const today = soIstDate(scNow());
  return (
    (store.claims || []).find(function (c) {
      return c.customer_id === customerId && c.service_date === today && c.status === 'claimed';
    }) || null
  );
}

function scCancelReasonLabel(id) {
  const row = SO_CANCEL_REASONS.find(function (r) {
    return r.id === id;
  });
  return row ? row.label : id || 'Cancelled at shop';
}

function scMsUntilMidnightIst(now) {
  const today = soIstDate(now);
  return Math.max(0, Date.parse(soExpiresAt(today)) - now);
}

function scFormatCountdown(ms) {
  const h = Math.floor(ms / 3600000);
  const m = Math.floor((ms % 3600000) / 60000);
  if (h > 0) return h + 'h ' + m + 'm left today';
  return m + ' min left today';
}

function scClaimStatusUi(claim, now, slug) {
  const n = now == null ? scNow() : now;
  const v = soVenueTerms(slug || '');
  switch (claim.status) {
    case 'claimed':
      if (claim.service_date !== soIstDate(n)) {
        return {
          label: 'Expired',
          hint: 'This coupon was not used before midnight IST.',
          tone: 'muted',
          step: 4,
        };
      }
      return {
        label: 'Ready to redeem',
        hint: 'Show this screen at the billing counter.',
        tone: 'active',
        step: 2,
        countdown: scFormatCountdown(scMsUntilMidnightIst(n)),
      };
    case 'redeemed':
      return {
        label: 'Redeemed',
        hint: claim.resolved_at
          ? v.verifiedBy + ' · ' + soTime(claim.resolved_at)
          : 'Offer applied successfully.',
        tone: 'done',
        step: 4,
      };
    case 'cancelled':
      return {
        label: v.cancelledAt,
        hint: scCancelReasonLabel(claim.cancel_reason) + ' at the billing counter.',
        tone: 'cancel',
        step: 4,
      };
    case 'expired':
      return {
        label: 'Expired',
        hint: 'Not redeemed before midnight IST.',
        tone: 'muted',
        step: 4,
      };
    default:
      return { label: claim.status, hint: '', tone: 'muted', step: 1 };
  }
}

function scClaimAtShop(slug, batchId) {
  const store = scEnsureShopStore(slug);
  const now = scNow();
  const customer = scGixbeeCustomer();
  scSaveSession({
    customer_id: customer.id,
    first_name: customer.first_name,
    phone: customer.phone,
  });
  const existing = store.claims.filter(function (c) {
    return (
      c.customer_id === customer.id &&
      c.service_date === soIstDate(now) &&
      c.status === 'claimed' &&
      c.batch_id === batchId
    );
  });
  const v = soVenueTerms(slug);
  if (existing.length) return { err: 'You already have an active coupon for this ' + v.sing + ' today.' };
  const res = soClaimCoupon(store, batchId, customer, now);
  if (!res.ok) return { err: res.error };
  scWriteStore(slug, store);
  return { claim: res.claim, store: store, slug: slug };
}

function num(v) {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}