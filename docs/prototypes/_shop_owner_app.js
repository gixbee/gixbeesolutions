/** Shared Gixbee shop owner prototype UI. */

const SO_BUILD = 'shop-owner-flow-v2';
const SO_KEY = 'gixbee_shop_owner_v2_';
const SO_CLOCK_KEY = 'gixbee_shop_owner_clock_offset';

const ui = {
  slug: 'dental_clinics',
  actor: 'owner_1',
  screen: 'dash',
  offerFilter: 'all',
  draft: null,
  step: 1,
  error: '',
  coupon: null,
  claims: { date: '', query: '', status: 'all', scenario: 'all' },
  lastDay: '',
};
let store = null;
let toastTimer = null;

function el(id) { return document.getElementById(id); }
function esc(s) {
  return String(s == null ? '' : s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}
const kvStore = (function () {
  const mem = {};
  let ls = null;
  try { ls = window.localStorage; ls.setItem(SO_KEY + 'probe', '1'); ls.removeItem(SO_KEY + 'probe'); } catch (e) { ls = null; }
  return {
    get: function (k) { return ls ? ls.getItem(k) : (k in mem ? mem[k] : null); },
    set: function (k, v) { if (ls) ls.setItem(k, v); else mem[k] = v; },
    remove: function (k) { if (ls) ls.removeItem(k); else delete mem[k]; },
    keys: function () { return Object.keys(ls || mem); },
  };
})();
function clockOffset() { return +(kvStore.get(SO_CLOCK_KEY) || 0); }
function now() { return Date.now() + clockOffset(); }
function today() { return soIstDate(now()); }

let unsaved = false;
function readStore() {
  try { return JSON.parse(kvStore.get(SO_KEY + ui.slug) || 'null'); } catch (e) { return null; }
}
function loadStore() {
  if (unsaved && store && store.business.category === ui.slug) {
    soCloseEndedDays(store, now());
    return;
  }
  const data = readStore();
  const valid = data && data.version === 2 && data.seed_profile === SO_MARKET_SEED_PROFILE;
  store = valid ? data : soSeedStore(ui.slug, now());
  if (soCloseEndedDays(store, now()) || !valid) saveStore();
}
function saveStore() {
  try { kvStore.set(SO_KEY + ui.slug, JSON.stringify(store)); unsaved = false; }
  catch (e) { unsaved = true; toast('Storage is full. Remove a photo and try again.'); }
}
function toast(msg) {
  const t = el('toast');
  t.textContent = msg;
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(function () { t.hidden = true; }, 2600);
}
function isOwner() { return ui.actor === store.business.owner_id; }
function cat() { return soCategory(ui.slug); }

/** Re-read storage before every write so actions apply to the latest data. */
function mutate(fn, okMsg) {
  loadStore();
  const res = fn();
  if (!res.ok) {
    toast(res.error);
    render();
    return res;
  }
  saveStore();
  if (okMsg) toast(okMsg);
  render();
  return res;
}

function go(screen) {
  ui.screen = screen;
  ui.error = '';
  render(true);
}

function header(title, back) {
  return '<div class="top">' +
    (back ? '<button type="button" class="back" data-act="' + back + '" aria-label="Back">←</button>' : '<span></span>') +
    '<h1><em>Gixbee</em> | ' + esc(title) + '</h1><span></span></div>';
}
function chips(name, options, value) {
  return '<div class="chips">' + options.map(function (o) {
    return '<button type="button" class="chip' + (o[0] === value ? ' on' : '') + '" data-act="filter" data-name="' + name + '" data-val="' + o[0] + '">' + esc(o[1]) + '</button>';
  }).join('') + '</div>';
}
function field(label, key, value, opts) {
  opts = opts || {};
  return '<div class="fld"><label for="f_' + key + '">' + esc(label) + (opts.optional ? ' <span>(optional)</span>' : ' *') + '</label>' +
    '<input class="in" id="f_' + key + '" data-field="' + key + '" data-scope="' + (opts.scope || 'draft') + '" type="' + (opts.type || 'text') + '"' +
    (opts.type === 'number' ? ' inputmode="decimal" min="' + (opts.min || 0) + '"' + (opts.max ? ' max="' + opts.max + '"' : '') + ' step="' + (opts.step || 'any') + '"' : '') +
    (opts.maxlen ? ' maxlength="' + opts.maxlen + '"' : '') +
    ' placeholder="' + esc(opts.ph || '') + '" value="' + esc(value == null ? '' : value) + '"></div>';
}
function errHtml() { return '<p class="err" id="formErr"' + (ui.error ? '' : ' hidden') + '>' + esc(ui.error) + '</p>'; }
function showErr(msg) {
  if (!soActorActive(store, ui.actor)) return render();
  ui.error = msg;
  const e = el('formErr');
  if (e) { e.textContent = msg; e.hidden = !msg; if (msg) e.scrollIntoView({ block: 'nearest' }); }
  else toast(msg);
}

/* ---------- Dashboard ---------- */

function viewDash() {
  const b = store.business;
  const c = cat();
  const t = today();
  const active = store.offers.filter(function (o) { return soOfferUsableToday(o, t); }).length;
  const left = soTodayBatches(store, now()).reduce(function (n, x) { return n + (x.claiming_paused ? 0 : soBatchCounts(store, x).available); }, 0);
  const pending = store.claims.filter(function (x) { return soClaimActionable(x, now()); }).length;
  const cover = store.photos.filter(function (p) { return p.cover; })[0];
  const tiles = [
    ['offers', '🏷️', 'Offers', 'blue'],
    ['coupons', '🎟️', 'Daily Coupons', 'orange'],
    ['taken', '✅', 'Coupon Taken', 'green', pending],
    ['gallery', '🖼️', 'Photos & Gallery', 'purple'],
    ['operators', '👥', 'Operators', 'teal'],
    ['profile', '🏪', 'Business Profile', 'blue'],
    ['deleted', '🗑️', 'Deleted Business', 'gray', b.deleted_at ? 1 : 0],
  ];
  return header('Dashboard') + '<div class="body flush">' +
    '<div class="banner"' + (cover && cover.src ? ' style="background-image:url(' + cover.src + ')"' : '') + '><div class="logo">' + c.icon + '</div></div>' +
    '<div class="dhead"><b id="dashName">' + esc(b.name) + ' 🔒</b><div class="loc">📍 ' + esc(b.address) + '</div><span class="tag" id="dashCat">' + esc(c.label) + '</span></div>' +
    (isOwner() ? '' : '<div class="info role">Signed in as operator <b>' + esc(soActorName(store, ui.actor)) + '</b></div>') +
    (b.deleted_at ? '<div class="note role">This business is deleted and hidden from customer search. Restore it from Deleted Business.</div>' : '') +
    '<div class="strip">' +
    '<button type="button" class="stat" data-act="nav" data-to="offers"><b id="statOffers">' + active + '</b><span>Active offers</span></button>' +
    '<button type="button" class="stat" data-act="nav" data-to="coupons"><b id="statLeft">' + left + '</b><span>Today\'s coupons left</span></button>' +
    '<button type="button" class="stat" data-act="nav" data-to="taken"><b id="statPending">' + pending + '</b><span>Pending Coupon Taken</span></button>' +
    '</div><p class="lbl" style="padding:0 16px">Quick actions</p><div class="qgrid">' +
    tiles.map(function (x) {
      return '<button type="button" class="qtile ' + x[3] + '" data-act="nav" data-to="' + x[0] + '">' +
        (x[4] ? '<span class="badge">' + x[4] + '</span>' : '') + '<i>' + x[1] + '</i><b>' + esc(x[2]) + '</b></button>';
    }).join('') + '</div></div>';
}

function hubTabs() {
  return '<div class="tabs">' + [['offers', 'Offers'], ['coupons', 'Daily Coupons'], ['taken', 'Coupon Taken']].map(function (x) {
    return '<button type="button" class="' + (ui.screen === x[0] ? 'on' : '') + '" data-act="nav" data-to="' + x[0] + '">' + x[1] + '</button>';
  }).join('') + '</div>';
}

/* ---------- Offers ---------- */

function offerCardBody(o) {
  const s = soScenario(o.scenario_type);
  return '<span class="tag">' + esc(s ? s.short : '') + '</span>' +
    (o.status ? ' <span class="tag ' + o.status + '">' + o.status[0].toUpperCase() + o.status.slice(1) + '</span>' : '') +
    '<h3>' + esc(o.title) + '</h3><p class="reward">' + esc(soSummary(o)) + '</p>' +
    (o.exclusion_note ? '<p class="excl">' + esc(o.exclusion_note) + '</p>' : '') +
    '<p class="meta">📅 ' + esc(soValidity(o)) + '</p>';
}

function viewOffers() {
  const t = today();
  const list = store.offers.filter(function (o) { return ui.offerFilter === 'all' || o.status === ui.offerFilter; });
  let h = header('Offers', 'home') + hubTabs() + '<div class="body">';
  h += chips('offer', [['all', 'All'], ['live', 'Live'], ['paused', 'Paused'], ['draft', 'Draft']], ui.offerFilter);
  if (!list.length) h += '<div class="empty">No ' + (ui.offerFilter === 'all' ? '' : ui.offerFilter + ' ') + 'offers yet.</div>';
  list.forEach(function (o) {
    const win = soOfferWindow(o, t);
    h += '<article class="card" data-offer="' + o.id + '">' + offerCardBody(o);
    if (o.status === 'live' && win !== 'open') h += '<p class="meta"><b>' + (win === 'ended' ? 'Ended — hidden from customers' : 'Scheduled — visible from the start date') + '</b></p>';
    h += '<div class="acts">';
    if (o.status !== 'draft') h += '<button type="button" class="sm" data-act="toggleOffer" data-id="' + o.id + '">' + (o.status === 'live' ? 'Pause' : 'Go Live') + '</button>';
    h += '<button type="button" class="sm" data-act="editOffer" data-id="' + o.id + '">Edit</button>';
    h += '<button type="button" class="sm pri" data-act="useCoupon" data-id="' + o.id + '">Use for Today\'s Coupon</button>';
    h += '</div></article>';
  });
  return h + '</div><div class="foot"><button type="button" class="btn" data-act="newOffer">+ Create Offer</button></div>';
}

function scenarioPicker(scope, d) {
  return SO_SCENARIOS.map(function (s) {
    return '<button type="button" class="opt' + (d.scenario_type === s.id ? ' on' : '') + '" data-act="pickScenario" data-scope="' + scope + '" data-val="' + s.id + '">' +
      '<i>' + s.icon + '</i><span><b>' + esc(s.label) + '</b><small>' + esc(s.example) + '</small></span></button>';
  }).join('');
}

function scenarioFields(scope, d) {
  const n = function (label, key, ph, optional, extra) {
    return field(label, key, d[key], Object.assign({ type: 'number', ph: ph, optional: optional, scope: scope }, extra || {}));
  };
  switch (d.scenario_type) {
    case 'flat_percent':
      return n('Discount % (1–90)', 'reward_value', 'e.g., 50', false, { min: 1, max: 90 }) + n('Maximum discount (₹)', 'max_discount_inr', 'e.g., 1000', true);
    case 'flat_amount':
      return n('Discount amount (₹)', 'reward_value', 'e.g., 500') + n('Minimum spend (₹)', 'min_spend_inr', 'e.g., 2000', true);
    case 'spend_gift_voucher':
      return n('Minimum spend (₹)', 'min_spend_inr', 'e.g., 5000') + n('Gift voucher amount (₹)', 'reward_value', 'e.g., 500');
    case 'cashback':
      return n('Cashback amount (₹)', 'reward_value', 'e.g., 200') + n('Minimum spend (₹)', 'min_spend_inr', 'e.g., 1000', true);
    case 'custom':
      return field('Headline', 'custom_headline', d.custom_headline, { scope: scope, ph: 'e.g., Buy 1 Get 1', maxlen: 60 }) +
        field('Reward summary', 'custom_summary', d.custom_summary, { scope: scope, ph: 'e.g., Free eye test with frames', maxlen: 100 });
    default:
      return '';
  }
}

function viewOfferForm() {
  const d = ui.draft;
  const title = d.id ? 'Edit Offer' : 'Create Offer';
  let h = header(title, 'offerBack') + '<div class="body"><div class="prog">' +
    [1, 2, 3].map(function (i) { return '<i class="' + (i <= ui.step ? 'on' : '') + '"></i>'; }).join('') + '</div>' +
    '<p class="sub">Step ' + ui.step + ' of 3</p>';
  if (d.id && soTodayBatches(store, now()).some(function (b) { return b.offer_id === d.id; })) {
    h += '<div class="info" id="frozenNote">Today\'s coupons from this offer keep the terms they were published with. Changes here apply to new coupons only.</div>';
  }
  let foot = '';
  if (ui.step === 1) {
    h += '<p class="lbl">Offer type *</p>' + scenarioPicker('draft', d);
    if (d.scenario_type) h += '<p class="lbl">Reward</p>' + scenarioFields('draft', d);
    h += errHtml();
    foot = '<button type="button" class="btn" data-act="offerNext">Next →</button>';
  } else if (ui.step === 2) {
    h += field('Offer title', 'title', d.title, { ph: 'e.g., Festive season offer', maxlen: 80 });
    h += field('Exclusion note', 'exclusion_note', d.exclusion_note, { optional: true, ph: cat().exclusion_hint, maxlen: 100 });
    h += '<div class="row"><div class="grow">' + field('Valid from', 'valid_from', d.valid_from, { type: 'date', optional: true }) + '</div>' +
      '<div class="grow">' + field('Valid until', 'valid_until', d.valid_until, { type: 'date', optional: true }) + '</div></div>';
    h += '<p class="sub">Leave dates blank to keep the offer ongoing until you pause it.</p>' + errHtml();
    foot = '<div class="row"><button type="button" class="btn ghost" data-act="offerBack">← Back</button><button type="button" class="btn" data-act="offerNext">Preview →</button></div>';
  } else {
    const p = Object.assign(soCleanScenario(d), { title: String(d.title).trim(), valid_from: d.valid_from, valid_until: d.valid_until });
    h += '<p class="sub">This is how customers will see your offer.</p><article class="card preview" id="offerPreview">' +
      '<p class="meta" style="margin-bottom:8px">' + cat().icon + ' ' + esc(store.business.name) + '</p>' + offerCardBody(p) + '</article>' + errHtml();
    foot = '<button type="button" class="btn" data-act="saveOffer" data-status="live">Publish Offer</button>' +
      '<button type="button" class="btn ghost" data-act="saveOffer" data-status="draft">Save as Draft</button>';
  }
  return h + '</div><div class="foot">' + foot + '</div>';
}

/* ---------- Daily coupons ---------- */

function viewCoupons() {
  const list = soTodayBatches(store, now());
  let h = header('Daily Coupons', 'home') + hubTabs() + '<div class="body">';
  h += '<div class="info">Today · <b>' + soDateLabel(today()) + '</b>. Coupons expire at 12:00 AM IST. Unused coupons do not carry over to tomorrow.</div>';
  if (!list.length) h += '<div class="empty">No coupons for today yet. Create today\'s coupon to start taking claims.</div>';
  list.forEach(function (b) {
    const c = soBatchCounts(store, b);
    const s = soScenario(b.scenario_type);
    h += '<article class="card" data-batch="' + b.id + '"><span class="tag">' + esc(s.short) + '</span> ' +
      (b.claiming_paused ? '<span class="tag paused">Claiming paused</span>' : c.available ? '<span class="tag live">Live</span>' : '<span class="tag draft">All claimed</span>') +
      '<h3>' + esc(b.offer_title || soSummary(b, true)) + '</h3>' +
      (b.offer_title ? '<p class="reward">' + esc(soSummary(b, true)) + '</p>' : '') +
      (b.exclusion_note ? '<p class="excl">' + esc(b.exclusion_note) + '</p>' : '') +
      '<p class="meta">Valid until 11:59 PM IST today</p>' +
      '<div class="counts" aria-label="Total: ' + c.total + ' · Available: ' + c.available + ' · Claimed: ' + c.claimed + ' · Redeemed: ' + c.redeemed + ' · Cancelled: ' + c.cancelled + '">' +
      [['Total', c.total], ['Available', c.available], ['Claimed', c.claimed], ['Redeemed', c.redeemed], ['Cancelled', c.cancelled]].map(function (x) {
        return '<div data-count="' + x[0].toLowerCase() + '"><b>' + x[1] + '</b><span>' + x[0] + '</span></div>';
      }).join('') + '</div>' +
      (b.claiming_paused ? '<p class="meta" style="margin-top:8px">New customers cannot claim. Coupons already claimed stay valid until 11:59 PM IST.</p>' : '') +
      '<div class="acts"><button type="button" class="sm" data-act="editTotal" data-id="' + b.id + '">Change total</button>' +
      '<button type="button" class="sm" data-act="pauseBatch" data-id="' + b.id + '">' + (b.claiming_paused ? 'Resume claiming' : 'Pause claiming') + '</button></div></article>';
  });
  return h + '</div><div class="foot"><button type="button" class="btn" data-act="newCoupon">+ Create Today\'s Coupon</button></div>';
}

function viewCouponForm() {
  const d = ui.coupon;
  const ys = soYesterdayBatches(store, now());
  const offers = store.offers.filter(function (o) { return soOfferUsableToday(o, today()); });
  let h = header('Today\'s Coupon', 'couponBack') + '<div class="body">';
  h += '<p class="sub">For ' + soDateLabel(today()) + ' · expires at 12:00 AM IST</p>';
  if (ys.length) {
    h += '<button type="button" class="opt" data-act="repeatYesterday"><i>🔁</i><span><b>Repeat yesterday\'s setup</b><small>' +
      (ys.length > 1 ? 'Choose from yesterday\'s ' + ys.length + ' coupon batches' : esc(soSummary(ys[0], true)) + ' · ' + ys[0].total_count + ' coupons') +
      '</small></span></button>';
  } else {
    h += '<p class="sub">No coupon setup from yesterday to repeat.</p>';
  }
  if (d.repeated) h += '<div class="info">Yesterday\'s setup is copied. Check it and tap Publish for Today.</div>';
  h += '<div class="seg" style="margin-top:8px"><button type="button" class="' + (d.mode === 'offer' ? 'on' : '') + '" data-act="couponMode" data-val="offer">Existing offer</button>' +
    '<button type="button" class="' + (d.mode === 'quick' ? 'on' : '') + '" data-act="couponMode" data-val="quick">Quick daily offer</button></div>';
  if (d.mode === 'offer') {
    if (!offers.length) h += '<div class="empty" style="margin-bottom:12px">No live offers valid today. Use a quick daily offer instead.</div>';
    offers.forEach(function (o) {
      h += '<button type="button" class="opt' + (d.offer_id === o.id ? ' on' : '') + '" data-act="pickOffer" data-id="' + o.id + '"><i>' + soScenario(o.scenario_type).icon + '</i><span><b>' +
        esc(o.title) + '</b><small>' + esc(soSummary(o, true)) + '</small></span></button>';
    });
  } else {
    h += chips('quick', SO_SCENARIOS.map(function (s) { return [s.id, s.short]; }), d.scenario_type);
    h += scenarioFields('coupon', d);
    if (d.scenario_type) h += field('Exclusion note', 'exclusion_note', d.exclusion_note, { scope: 'coupon', optional: true, ph: cat().exclusion_hint, maxlen: 100 });
  }
  h += field('Total coupons for today', 'total_count', d.total_count, { scope: 'coupon', type: 'number', min: 1, step: 1, ph: 'e.g., 20' });
  h += '<div class="note" id="couponNotice">🪙 ' + esc(SO_COUPON_NOTICE) + '</div>' + errHtml();
  return h + '</div><div class="foot"><button type="button" class="btn" data-act="publishCoupon">Publish for Today</button></div>';
}

/* ---------- Coupon taken ---------- */

function claimRows() {
  const f = ui.claims;
  const list = soFilterClaims(store, f);
  if (!list.length) return '<div class="empty">No coupons match.</div>';
  return list.map(function (c) {
    const reason = SO_CANCEL_REASONS.filter(function (r) { return r.id === c.cancel_reason; })[0];
    let h = '<article class="card" data-claim="' + c.id + '"><div class="claim-h"><b>' + esc(c.customer_first_name) +
      ' <span class="meta">•••• ' + esc(c.phone_last4) + '</span></b><span class="tag ' + c.status + '">' + c.status[0].toUpperCase() + c.status.slice(1) + '</span></div>' +
      '<p class="meta" style="margin:6px 0"><span class="code">' + esc(c.claim_code) + '</span> · Claimed ' + soTime(c.claimed_at) + '</p>' +
      '<p class="reward">' + esc(c.offer_summary) + '</p>' +
      (c.exclusion_note ? '<p class="excl">' + esc(c.exclusion_note) + '</p>' : '');
    if (c.status === 'redeemed' || c.status === 'cancelled') {
      h += '<p class="meta">' + (c.status === 'redeemed' ? 'Redeemed' : 'Cancelled') + ' at ' + soTime(c.resolved_at) + ' by ' + esc(soActorName(store, c.handled_by_operator_id)) +
        (reason ? ' · ' + esc(reason.label) : '') + (c.status === 'cancelled' ? ' · 2 coins refunded' : '') + '</p>';
    } else if (c.status === 'expired') {
      h += '<p class="meta">Expired at 12:00 AM IST · no refund</p>';
    }
    if (soClaimActionable(c, now()) && !store.business.deleted_at) {
      h += '<div class="acts"><button type="button" class="sm ok grow" data-act="redeem" data-id="' + c.id + '">Mark Redeemed</button>' +
        '<button type="button" class="sm bad grow" data-act="cancelClaim" data-id="' + c.id + '">Cancel Coupon</button></div>';
    }
    return h + '</article>';
  }).join('');
}

function viewTaken() {
  const f = ui.claims;
  const t = today();
  if (!f.date || f.date > t) f.date = t;
  let h = header('Coupon Taken', 'home') + hubTabs() + '<div class="body">';
  h += '<div class="row" style="margin-bottom:10px"><input class="in grow" type="date" id="claimDate" max="' + t + '" value="' + f.date + '" aria-label="Date">' +
    '<button type="button" class="chip' + (f.date === t ? ' on' : '') + '" data-act="claimsToday">Today</button></div>';
  if (f.date < t) h += '<div class="note">History for ' + soDateLabel(f.date) + ' is read-only.</div>';
  h += '<input class="in" type="search" id="claimSearch" style="margin-bottom:10px" placeholder="Search name, last 4 digits, or GX-14" value="' + esc(f.query) + '" autocomplete="off">';
  h += '<p class="lbl">Status</p>' + chips('status', [['all', 'All'], ['claimed', 'Claimed'], ['redeemed', 'Redeemed'], ['cancelled', 'Cancelled'], ['expired', 'Expired']], f.status);
  h += '<p class="lbl">Offer type</p>' + chips('scenario', [['all', 'All']].concat(SO_SCENARIOS.map(function (s) { return [s.id, s.short]; })), f.scenario);
  return h + '<div id="claimList">' + claimRows() + '</div></div>';
}

/* ---------- Shell modules ---------- */

function viewGallery() {
  let h = header('Photos & Gallery', 'home') + '<div class="body"><p class="sub">Add storefront, showroom, clinic, or product photos. The cover photo shows first.</p>';
  if (!store.photos.length) h += '<div class="empty">No photos yet.</div>';
  h += '<div class="gal">' + store.photos.map(function (p, i) {
    const img = '<div class="img"' + (p.src ? ' style="background-image:url(' + p.src + ')"' : '') + '>' +
      (p.src ? '' : p.emoji) + (p.cover ? '<span class="tag live">Cover</span>' : '') + '</div>';
    if (!isOwner()) return '<div class="ph" data-photo="' + p.id + '">' + img + '</div>';
    return '<div class="ph" data-photo="' + p.id + '">' + img + '<div class="pa">' +
      '<button type="button" class="sm" data-act="movePhoto" data-id="' + p.id + '" data-dir="-1" aria-label="Move earlier"' + (i === 0 ? ' disabled' : '') + '>←</button>' +
      '<button type="button" class="sm" data-act="movePhoto" data-id="' + p.id + '" data-dir="1" aria-label="Move later"' + (i === store.photos.length - 1 ? ' disabled' : '') + '>→</button>' +
      '<button type="button" class="sm" data-act="coverPhoto" data-id="' + p.id + '"' + (p.cover ? ' disabled' : '') + '>Cover</button>' +
      '<button type="button" class="sm bad" data-act="deletePhoto" data-id="' + p.id + '">Delete</button></div></div>';
  }).join('') + '</div><input type="file" id="photoInput" accept="image/*" multiple hidden></div>';
  return h + (isOwner() ? '<div class="foot"><button type="button" class="btn" data-act="uploadPhoto">+ Upload Photos</button></div>' : '');
}

function viewOperators() {
  const b = store.business;
  let h = header('Operators', 'home') + '<div class="body">';
  h += '<div class="info"><b>Operators can</b><ul><li>Post and edit offers</li><li>Create and pause daily coupons</li><li>Search Coupon Taken</li><li>Mark Redeemed and Cancel Coupon</li></ul></div>' +
    '<div class="note"><b>Operators cannot</b> delete the business, restore deleted listings, remove the primary owner, or edit billing and legal profile fields.</div>';
  h += '<div class="card"><div class="claim-h"><b>' + esc(b.owner_name) + '</b><span class="tag">Primary owner</span></div><p class="meta">+91 ' + esc(b.owner_phone) + '</p></div>';
  h += '<p class="lbl">Operators</p>';
  if (!store.operators.length) h += '<div class="empty">No operators added.</div>';
  store.operators.forEach(function (o) {
    h += '<div class="card" data-op="' + o.id + '"><div class="claim-h"><b>' + esc(o.name) + '</b><span class="tag ' + o.status + '">' + (o.status === 'active' ? 'Active' : 'Disabled') + '</span></div>' +
      '<p class="meta">+91 ' + esc(o.phone) + '</p>' +
      (isOwner() ? '<div class="acts"><button type="button" class="sm" data-act="toggleOp" data-id="' + o.id + '">' + (o.status === 'active' ? 'Disable' : 'Enable') + '</button></div>' : '') + '</div>';
  });
  h += '</div>';
  return h + (isOwner() ? '<div class="foot"><button type="button" class="btn" data-act="addOp">+ Add Operator</button></div>' : '');
}

function viewProfile() {
  const b = store.business;
  const kv = function (k, v) { return '<div class="kv"><span>' + k + '</span><b>' + esc(v) + '</b></div>'; };
  let h = header('Business Profile', 'home') + '<div class="body">';
  h += '<div style="text-align:center;margin-bottom:12px"><div style="font-size:40px">' + cat().icon + '</div><b style="font-size:18px;color:#1B2559">' + esc(b.name) + '</b><br><span class="tag" style="margin-top:6px">' + esc(cat().label) + '</span></div>';
  h += '<div class="card">' + kv('Registered name', b.name + ' 🔒') + kv('Category', cat().label) + kv('Address', b.address) + kv('Phone', '+91 ' + b.phone) + kv('Opening hours', b.opening_hours) +
    (isOwner() ? '<div class="acts"><button type="button" class="sm" data-act="editProfile">Edit contact &amp; hours</button></div>' : '') + '</div>';
  h += '<p class="lbl">Billing &amp; legal</p><div class="card">' + kv('GSTIN', b.gstin || 'Not added') +
    (isOwner() ? '<div class="acts"><button type="button" class="sm" data-act="editBilling">Edit billing</button></div>' : '<p class="meta" style="margin-top:8px">Only the owner can edit billing and legal fields.</p>') + '</div>';
  h += '<p class="sub">Registered business name is locked after listing. For legal name changes, contact Gixbee Support via Help.</p>';
  h += '<button type="button" class="btn ghost" data-act="help">Help</button>';
  if (isOwner() && !b.deleted_at) h += '<button type="button" class="btn ghost" style="margin-top:10px;color:#DC2626;border-color:#FCA5A5" data-act="deleteBiz">Delete Business</button>';
  return h + '</div>';
}

function viewDeleted() {
  const b = store.business;
  let h = header('Deleted Business', 'home') + '<div class="body"><p class="sub">A deleted business is hidden from customer search right away. Reviews, past offers, coupon history, and coin refund records are kept. You can restore it within 30 days.</p>';
  if (!b.deleted_at) {
    h += '<div class="empty">No deleted business.</div>';
    if (isOwner()) h += '<button type="button" class="btn ghost" style="margin-top:12px;color:#DC2626;border-color:#FCA5A5" data-act="deleteBiz">Delete ' + esc(b.name) + '</button>';
    return h + '</div>';
  }
  const days = soRestoreDaysLeft(store, now());
  const refunds = store.coin_ledger.filter(function (e) { return e.entry_type === 'shop_cancel_refund'; }).length;
  h += '<div class="card"><h3 style="margin-top:0">' + esc(b.name) + '</h3><p class="reward">' + days + ' day' + (days === 1 ? '' : 's') + ' left to restore</p>' +
    '<p class="meta">Kept: ' + store.reviews.length + ' reviews · ' + store.offers.length + ' offers · ' + store.claims.length + ' coupon records · ' + refunds + ' refund records</p>' +
    '<div class="acts">' + (isOwner()
      ? '<button type="button" class="sm pri grow" data-act="restoreBiz"' + (days ? '' : ' disabled') + '>Restore Business</button>'
      : '<p class="meta">Only the owner can restore this business.</p>') + '</div></div>';
  return h + '</div>';
}

/* ---------- Render ---------- */

const VIEWS = {
  dash: viewDash, offers: viewOffers, offerForm: viewOfferForm, coupons: viewCoupons, couponForm: viewCouponForm,
  taken: viewTaken, gallery: viewGallery, operators: viewOperators, profile: viewProfile, deleted: viewDeleted,
};

function render(resetScroll) {
  const old = el('app').querySelector('.body');
  const y = old ? old.scrollTop : 0;
  if (!soActorActive(store, ui.actor)) {
    closeSheet();
    el('app').innerHTML = header('Signed out') + '<div class="body"><div class="empty" id="signedOut">Your operator access has been disabled. Contact the business owner.</div></div>';
    renderDemo();
    return;
  }
  el('app').innerHTML = VIEWS[ui.screen]();
  const body = el('app').querySelector('.body');
  if (body) body.scrollTop = resetScroll ? 0 : y;
  el('clock').textContent = soTime(soIstIso(now()));
  renderDemo();
}

function renderDemo() {
  const ops = store.operators.filter(function (o) { return o.status === 'active'; });
  el('demo').innerHTML = '<h2>Prototype controls</h2>' +
    '<label for="demoCat">Business category</label><select id="demoCat">' + SO_CATEGORIES.map(function (c) {
      return '<option value="' + c.slug + '"' + (c.slug === ui.slug ? ' selected' : '') + '>' + esc(c.label) + '</option>';
    }).join('') + '</select>' +
    '<label for="demoRole">Signed in as</label><select id="demoRole"><option value="' + store.business.owner_id + '">' + esc(store.business.owner_name) + ' (Owner)</option>' +
    ops.map(function (o) { return '<option value="' + o.id + '"' + (o.id === ui.actor ? ' selected' : '') + '>' + esc(o.name) + ' (Operator)</option>'; }).join('') +
    (soActorActive(store, ui.actor) ? '' : '<option value="' + ui.actor + '" selected>' + esc(soActorName(store, ui.actor)) + ' (Disabled)</option>') + '</select>' +
    '<button type="button" data-act="demoClaim">Simulate customer claim</button>' +
    '<button type="button" data-act="demoMidnight">Jump to next 12:00 AM IST</button>' +
    '<button type="button" data-act="demoReset">Reset demo data</button>' +
    '<p>IST now: ' + soDateLabel(today()) + ', ' + soTime(soIstIso(now())) + '<br>Slug: ' + ui.slug + '</p>';
}

function openSheet(html) {
  el('sheet').innerHTML = html;
  el('overlay').hidden = false;
}
function closeSheet() {
  el('overlay').hidden = true;
  el('sheet').innerHTML = '';
}
function sheetButtons(label, act, id, cls) {
  return '<div class="row"><button type="button" class="btn ghost" data-act="closeSheet">Back</button>' +
    '<button type="button" class="btn ' + (cls || '') + '" data-act="' + act + '" data-id="' + (id || '') + '">' + label + '</button></div>';
}
function sheetErr(msg) {
  if (!soActorActive(store, ui.actor)) return render();
  const e = el('sheetErr');
  e.textContent = msg;
  e.hidden = false;
}
const SHEET_ERR = '<p class="err" id="sheetErr" hidden></p>';

function findClaim(id) { return store.claims.filter(function (c) { return c.id === id; })[0]; }
function scopeObj(scope) { return scope === 'coupon' ? ui.coupon : ui.draft; }
function setScenario(d, val) {
  if (d.scenario_type === val) return;
  d.scenario_type = val;
  d.reward_value = '';
  d.min_spend_inr = '';
  d.max_discount_inr = '';
  d.custom_headline = '';
  d.custom_summary = '';
  ui.error = '';
}

function photoAction(fn, msg) {
  mutate(function () {
    const err = soGuard(store, ui.actor, 'gallery');
    if (err) return { ok: false, error: err };
    fn(store.photos);
    if (store.photos.length && !store.photos.some(function (p) { return p.cover; })) store.photos[0].cover = true;
    return { ok: true };
  }, msg);
}

function readPhoto(file) {
  return new Promise(function (resolve) {
    const img = new Image();
    const url = URL.createObjectURL(file);
    img.onload = function () {
      const scale = Math.min(1, 640 / Math.max(img.width, img.height));
      const cv = document.createElement('canvas');
      cv.width = Math.round(img.width * scale);
      cv.height = Math.round(img.height * scale);
      cv.getContext('2d').drawImage(img, 0, 0, cv.width, cv.height);
      URL.revokeObjectURL(url);
      resolve(cv.toDataURL('image/jpeg', 0.7));
    };
    img.onerror = function () { URL.revokeObjectURL(url); resolve(null); };
    img.src = url;
  });
}

const ACTIONS = {
  home: function () { go('dash'); },
  nav: function (b) {
    const to = b.dataset.to;
    if (to === 'taken' && ui.screen !== 'taken') ui.claims = { date: today(), query: '', status: 'all', scenario: 'all' };
    go(to);
  },
  closeSheet: closeSheet,
  filter: function (b) {
    const name = b.dataset.name;
    const val = b.dataset.val;
    if (name === 'offer') ui.offerFilter = val;
    else if (name === 'quick') setScenario(ui.coupon, val);
    else ui.claims[name] = val;
    render();
  },

  newOffer: function () {
    const err = soGuard(store, ui.actor, 'edit_offer');
    if (err) return toast(err);
    ui.draft = { scenario_type: '', title: '', exclusion_note: '', valid_from: '', valid_until: '' };
    ui.step = 1;
    go('offerForm');
  },
  editOffer: function (b) {
    const err = soGuard(store, ui.actor, 'edit_offer');
    if (err) return toast(err);
    const o = store.offers.filter(function (x) { return x.id === b.dataset.id; })[0];
    ui.draft = Object.assign({}, o);
    ui.step = 1;
    go('offerForm');
  },
  pickScenario: function (b) {
    setScenario(scopeObj(b.dataset.scope), b.dataset.val);
    render();
    const f = el('app').querySelector('[data-field]');
    if (f) f.scrollIntoView({ block: 'center' });
  },
  offerBack: function () {
    if (ui.step === 1) return go('offers');
    ui.step -= 1;
    ui.error = '';
    render(true);
  },
  offerNext: function () {
    const err = ui.step === 1 ? soValidateScenario(ui.draft) : soValidateDetails(ui.draft);
    if (err) return showErr(err);
    ui.step += 1;
    ui.error = '';
    render(true);
  },
  saveOffer: function (b) {
    loadStore();
    const res = soSaveOffer(store, ui.actor, ui.draft, b.dataset.status, now());
    if (!res.ok) return showErr(res.error);
    saveStore();
    ui.offerFilter = 'all';
    toast(b.dataset.status === 'live' ? 'Offer published' : 'Saved as draft');
    go('offers');
  },
  toggleOffer: function (b) {
    const res = mutate(function () { return soToggleOffer(store, ui.actor, b.dataset.id, now()); });
    if (res.ok) toast(res.offer.status === 'live' ? 'Offer is live' : 'Offer paused');
  },

  useCoupon: function (b) {
    const err = soGuard(store, ui.actor, 'create_coupon');
    if (err) return toast(err);
    const o = store.offers.filter(function (x) { return x.id === b.dataset.id; })[0];
    if (!soOfferUsableToday(o, today())) {
      return toast(o.status !== 'live' ? 'Make this offer live to use it for today\'s coupon' : 'This offer is not valid today');
    }
    ui.coupon = { mode: 'offer', offer_id: b.dataset.id, total_count: '' };
    go('couponForm');
  },
  newCoupon: function () {
    const err = soGuard(store, ui.actor, 'create_coupon');
    if (err) return toast(err);
    const hasOffers = store.offers.some(function (o) { return soOfferUsableToday(o, today()); });
    ui.coupon = { mode: hasOffers ? 'offer' : 'quick', offer_id: '', scenario_type: '', total_count: '', exclusion_note: '' };
    go('couponForm');
  },
  couponBack: function () { go('coupons'); },
  couponMode: function (b) { ui.coupon.mode = b.dataset.val; ui.coupon.repeated = false; ui.error = ''; render(); },
  pickOffer: function (b) { ui.coupon.offer_id = b.dataset.id; ui.error = ''; render(); },
  repeatYesterday: function () {
    const ys = soYesterdayBatches(store, now());
    if (ys.length === 1) return ACTIONS.copyYesterday({ dataset: { id: ys[0].id } });
    openSheet('<h2>Repeat yesterday\'s setup</h2><p class="sub">Pick the coupon batch to copy for today.</p>' +
      ys.map(function (y, i) {
        return '<button type="button" class="opt" data-act="copyYesterday" data-id="' + y.id + '"><i>' + soScenario(y.scenario_type).icon + '</i><span><b>' +
          esc(soSummary(y, true)) + '</b><small>' + y.total_count + ' coupons · published ' + soTime(y.created_at) + (i === 0 ? ' · latest' : '') + '</small></span></button>';
      }).join('') + '<button type="button" class="btn ghost" data-act="closeSheet">Back</button>');
  },
  copyYesterday: function (b) {
    closeSheet();
    const setup = soRepeatYesterdaySetup(store, b.dataset.id, now());
    if (!setup) return toast('No coupon setup from yesterday.');
    ui.coupon = Object.assign(setup, { mode: 'quick', offer_id: '', repeated: true });
    ui.error = '';
    render();
  },
  publishCoupon: function () {
    const d = ui.coupon;
    if (d.mode === 'offer' && !d.offer_id) return showErr('Select an offer.');
    if (d.mode === 'quick' && !d.scenario_type) return showErr('Choose a quick daily offer type.');
    const input = Object.assign({}, d, { offer_id: d.mode === 'offer' ? d.offer_id : null });
    const sameTerms = d.repeated && d.mode === 'quick' && soSummary(d, true) === d.repeat_summary;
    if (!sameTerms) {
      delete input.repeat_title;
      delete input.repeat_offer_id;
      delete input.repeated_from;
    }
    loadStore();
    const res = soCreateBatch(store, ui.actor, input, now());
    if (!res.ok) return showErr(res.error);
    saveStore();
    toast('Coupon published for today');
    go('coupons');
  },
  editTotal: function (b) {
    const batch = soFindBatch(store, b.dataset.id);
    const c = soBatchCounts(store, batch);
    const floor = Math.max(1, c.claimed + c.redeemed);
    openSheet('<h2>Change total coupons</h2><p class="sub">Minimum ' + floor + '. Claimed and redeemed coupons keep their slots.</p>' +
      '<input class="in" id="newTotal" type="number" min="' + floor + '" step="1" inputmode="numeric" value="' + batch.total_count + '">' + SHEET_ERR +
      sheetButtons('Save', 'saveTotal', batch.id));
  },
  saveTotal: function (b) {
    loadStore();
    const res = soSetBatchTotal(store, ui.actor, b.dataset.id, el('newTotal').value, now());
    if (!res.ok) return sheetErr(res.error);
    saveStore();
    closeSheet();
    toast('Total updated');
    render();
  },
  pauseBatch: function (b) {
    const res = mutate(function () { return soToggleBatchPause(store, ui.actor, b.dataset.id, now()); });
    if (res.ok) toast(res.batch.claiming_paused ? 'Claiming paused' : 'Claiming resumed');
  },

  claimsToday: function () { ui.claims.date = today(); render(); },
  redeem: function (b) {
    const c = findClaim(b.dataset.id);
    openSheet('<h2>Mark Redeemed</h2><p class="sub">Confirm purchase completed for ' + esc(c.customer_first_name) + ' (•••• ' + esc(c.phone_last4) + ')?</p>' +
      '<p class="meta"><span class="code">' + esc(c.claim_code) + '</span> ' + esc(c.offer_summary) + '</p>' + sheetButtons('Confirm', 'doRedeem', c.id, 'green'));
  },
  doRedeem: function (b) {
    b.disabled = true;
    closeSheet();
    mutate(function () { return soResolveClaim(store, ui.actor, b.dataset.id, 'redeemed', null, now()); }, 'Coupon redeemed');
  },
  cancelClaim: function (b) {
    const c = findClaim(b.dataset.id);
    openSheet('<h2>Cancel Coupon</h2><p class="sub">' + esc(c.customer_first_name) + ' (•••• ' + esc(c.phone_last4) + ') · ' + esc(c.claim_code) +
      '. 2 coins go back to the customer and this slot opens again.</p><p class="lbl">Reason (optional)</p><div class="chips" id="reasons">' +
      SO_CANCEL_REASONS.map(function (r) { return '<button type="button" class="chip" data-act="reason" data-val="' + r.id + '">' + esc(r.label) + '</button>'; }).join('') +
      '</div>' + sheetButtons('Cancel Coupon', 'doCancel', c.id, 'danger'));
  },
  reason: function (b) {
    const on = b.classList.contains('on');
    el('reasons').querySelectorAll('.chip').forEach(function (x) { x.classList.remove('on'); });
    if (!on) b.classList.add('on');
  },
  doCancel: function (b) {
    b.disabled = true;
    const r = el('reasons').querySelector('.chip.on');
    const reason = r ? r.dataset.val : null;
    closeSheet();
    mutate(function () { return soResolveClaim(store, ui.actor, b.dataset.id, 'cancelled', reason, now()); }, 'Coupon cancelled · 2 coins refunded');
  },

  uploadPhoto: function () {
    const err = soGuard(store, ui.actor, 'gallery');
    if (err) return toast(err);
    el('photoInput').click();
  },
  movePhoto: function (b) {
    photoAction(function (list) {
      const i = list.findIndex(function (p) { return p.id === b.dataset.id; });
      const j = i + +b.dataset.dir;
      if (i < 0 || j < 0 || j >= list.length) return;
      list.splice(j, 0, list.splice(i, 1)[0]);
    });
  },
  coverPhoto: function (b) {
    photoAction(function (list) { list.forEach(function (p) { p.cover = p.id === b.dataset.id; }); }, 'Cover photo updated');
  },
  deletePhoto: function (b) {
    openSheet('<h2>Delete photo?</h2><p class="sub">This photo will be removed from your gallery.</p>' + sheetButtons('Delete', 'doDeletePhoto', b.dataset.id, 'danger'));
  },
  doDeletePhoto: function (b) {
    closeSheet();
    photoAction(function (list) {
      const i = list.findIndex(function (p) { return p.id === b.dataset.id; });
      if (i >= 0) list.splice(i, 1);
    }, 'Photo deleted');
  },

  addOp: function () {
    openSheet('<h2>Add Operator</h2><div class="fld"><label for="opName">Name *</label><input class="in" id="opName" maxlength="50"></div>' +
      '<div class="fld"><label for="opPhone">Phone *</label><input class="in" id="opPhone" inputmode="tel" maxlength="14" placeholder="10-digit mobile number"></div>' +
      SHEET_ERR + sheetButtons('Add', 'doAddOp'));
  },
  doAddOp: function () {
    loadStore();
    const res = soAddOperator(store, ui.actor, el('opName').value, el('opPhone').value, now());
    if (!res.ok) return sheetErr(res.error);
    saveStore();
    closeSheet();
    toast('Operator added');
    render();
  },
  toggleOp: function (b) { mutate(function () { return soToggleOperator(store, ui.actor, b.dataset.id); }, 'Operator updated'); },

  editProfile: function () {
    const err = soGuard(store, ui.actor, 'edit_contact');
    if (err) return toast(err);
    const b = store.business;
    openSheet('<h2>Edit contact &amp; hours</h2>' +
      '<div class="fld"><label for="pAddr">Address *</label><input class="in" id="pAddr" value="' + esc(b.address) + '"></div>' +
      '<div class="fld"><label for="pPhone">Phone *</label><input class="in" id="pPhone" inputmode="tel" value="' + esc(b.phone) + '"></div>' +
      '<div class="fld"><label for="pHours">Opening hours *</label><input class="in" id="pHours" value="' + esc(b.opening_hours) + '"></div>' +
      SHEET_ERR + sheetButtons('Save', 'saveProfile'));
  },
  saveProfile: function () {
    const addr = el('pAddr').value.trim();
    const phone = el('pPhone').value.replace(/\D/g, '');
    const hours = el('pHours').value.trim();
    if (!addr || !hours) return sheetErr('Enter the address and opening hours.');
    if (!/^\d{10}$/.test(phone)) return sheetErr('Enter a 10-digit phone number.');
    closeSheet();
    mutate(function () {
      const err = soGuard(store, ui.actor, 'edit_contact');
      if (err) return { ok: false, error: err };
      Object.assign(store.business, { address: addr, phone: phone, opening_hours: hours });
      return { ok: true };
    }, 'Profile updated');
  },
  editBilling: function () {
    const err = soGuard(store, ui.actor, 'edit_billing_legal');
    if (err) return toast(err);
    openSheet('<h2>Edit billing</h2><div class="fld"><label for="pGst">GSTIN</label><input class="in" id="pGst" maxlength="15" value="' + esc(store.business.gstin) + '"></div>' +
      SHEET_ERR + sheetButtons('Save', 'saveBilling'));
  },
  saveBilling: function () {
    const g = el('pGst').value.trim().toUpperCase();
    if (g && !/^[0-9A-Z]{15}$/.test(g)) return sheetErr('GSTIN must be 15 letters and numbers.');
    closeSheet();
    mutate(function () {
      const err = soGuard(store, ui.actor, 'edit_billing_legal');
      if (err) return { ok: false, error: err };
      store.business.gstin = g;
      return { ok: true };
    }, 'Billing updated');
  },
  help: function () {
    openSheet('<h2>Gixbee Support</h2><p class="sub">To change your registered business name, send a request to Gixbee Support with your updated registration proof.</p>' +
      sheetButtons('Send request', 'helpSent'));
  },
  helpSent: function () { closeSheet(); toast('Support request sent'); },
  deleteBiz: function () {
    openSheet('<h2>Delete business?</h2><p class="sub">' + esc(store.business.name) + ' will be hidden from customer search. You can restore it within 30 days.</p>' +
      sheetButtons('Delete', 'doDeleteBiz', '', 'danger'));
  },
  doDeleteBiz: function () {
    closeSheet();
    ui.screen = 'deleted';
    mutate(function () { return soDeleteBusiness(store, ui.actor, now()); }, 'Business deleted');
  },
  restoreBiz: function () {
    const res = mutate(function () { return soRestoreBusiness(store, ui.actor, now()); }, 'Business restored');
    if (res.ok) go('dash');
  },

  demoClaim: function () {
    loadStore();
    const open = soTodayBatches(store, now()).filter(function (x) { return !x.claiming_paused && soBatchCounts(store, x).available > 0; })[0];
    if (!open) return toast('No coupon is open for claiming today');
    mutate(function () { return soClaimCoupon(store, open.id, soSampleCustomer(store.sample_index++), now()); }, 'A customer claimed a coupon');
  },
  demoMidnight: function () {
    const next = soIstMidnight(soAddDays(today(), 1)) + 1000;
    kvStore.set(SO_CLOCK_KEY, String(next - Date.now()));
    tick();
    toast('It is now 12:00 AM IST');
  },
  demoReset: function () {
    unsaved = false;
    kvStore.keys().forEach(function (k) { if (k.indexOf(SO_KEY) === 0) kvStore.remove(k); });
    kvStore.remove(SO_CLOCK_KEY);
    ui.actor = 'owner_1';
    closeSheet();
    loadStore();
    ui.lastDay = today();
    go('dash');
  },
};

function tick() {
  const t = today();
  el('clock').textContent = soTime(soIstIso(now()));
  if (t === ui.lastDay) return;
  ui.lastDay = t;
  loadStore();
  closeSheet();
  ui.claims.date = t;
  if (ui.screen === 'couponForm') ui.screen = 'coupons';
  if (ui.screen !== 'offerForm') render();
}

function bootShopOwner() {
  const q = new URLSearchParams(location.search).get('category');
  if (q && SO_CATEGORIES.some(function (c) { return c.slug === q; })) ui.slug = q;
  loadStore();
  // Start a fresh sample day when the demo is reopened on a later date.
  if (store.seeded_on !== soIstDate(Date.now())) {
    kvStore.keys().forEach(function (k) { if (k.indexOf(SO_KEY) === 0) kvStore.remove(k); });
    kvStore.remove(SO_CLOCK_KEY);
    loadStore();
  }
  ui.lastDay = today();

  document.addEventListener('click', function (e) {
    if (e.target.id === 'overlay') return closeSheet();
    const b = e.target.closest('[data-act]');
    if (!b || b.disabled || !ACTIONS[b.dataset.act]) return;
    if (b.dataset.act !== 'demoReset') loadStore();
    ACTIONS[b.dataset.act](b);
  });
  document.addEventListener('input', function (e) {
    const t = e.target;
    if (t.dataset.field) {
      scopeObj(t.dataset.scope)[t.dataset.field] = t.value;
      if (ui.error) showErr('');
    }
    if (t.id === 'claimSearch') {
      ui.claims.query = t.value;
      el('claimList').innerHTML = claimRows();
    }
  });
  document.addEventListener('change', function (e) {
    const t = e.target;
    if (t.id === 'demoCat') {
      ui.slug = t.value;
      ui.actor = 'owner_1';
      closeSheet();
      loadStore();
      go('dash');
    } else if (t.id === 'demoRole') {
      ui.actor = t.value;
      closeSheet();
      go('dash');
    } else if (t.id === 'claimDate') {
      ui.claims.date = t.value && t.value <= today() ? t.value : today();
      render();
    } else if (t.id === 'photoInput') {
      Promise.all(Array.prototype.map.call(t.files, readPhoto)).then(function (srcs) {
        const ok = srcs.filter(Boolean);
        if (!ok.length) return toast('Could not read that photo');
        photoAction(function (list) { ok.forEach(function (src) { list.push({ id: soUid('ph'), src: src, cover: false }); }); }, 'Photo uploaded');
      });
    }
  });
  window.addEventListener('storage', function (e) {
    if (e.key !== SO_KEY + ui.slug && e.key !== SO_CLOCK_KEY) return;
    const incoming = readStore();
    if (!incoming || incoming.version !== 2) return;
    store = incoming;
    soCloseEndedDays(store, now());
    if (!soActorActive(store, ui.actor)) return render();
    ui.lastDay = today();
    if (ui.screen === 'taken' && el('claimList')) el('claimList').innerHTML = claimRows();
    else if (ui.screen !== 'offerForm' && ui.screen !== 'couponForm') render();
  });
  setInterval(tick, 15000);
  render(true);
  console.info('[Gixbee shop owner]', SO_BUILD);
}

bootShopOwner();
