/** Business rules for the shared shop owner flow. No DOM access here. */

const SO_IST_OFFSET_MS = 330 * 60 * 1000;
const SO_DAY_MS = 24 * 60 * 60 * 1000;

function soIstDate(ms) {
  return new Date(ms + SO_IST_OFFSET_MS).toISOString().slice(0, 10);
}
function soIstIso(ms) {
  return new Date(ms + SO_IST_OFFSET_MS).toISOString().slice(0, 19) + '+05:30';
}
function soIstMidnight(date) {
  return Date.parse(date + 'T00:00:00+05:30');
}
function soAddDays(date, n) {
  return soIstDate(soIstMidnight(date) + n * SO_DAY_MS);
}
function soExpiresAt(date) {
  return date + 'T23:59:59+05:30';
}
function soInr(n) {
  return '₹' + Number(n || 0).toLocaleString('en-IN', { maximumFractionDigits: 2 });
}
function soTime(iso) {
  const d = new Date(Date.parse(iso) + SO_IST_OFFSET_MS);
  const h = d.getUTCHours();
  const m = String(d.getUTCMinutes()).padStart(2, '0');
  return (h % 12 || 12) + ':' + m + ' ' + (h < 12 ? 'AM' : 'PM');
}
function soDateLabel(date) {
  if (!date) return '';
  return new Date(date + 'T12:00:00Z').toLocaleDateString('en-IN', {
    day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC',
  });
}
function soUid(prefix) {
  return prefix + '_' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
}
function soNum(v) {
  if (v === '' || v == null) return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : NaN;
}
function soOneLine(v) {
  return String(v || '').replace(/[\r\n]+/g, ' ').trim();
}

/* ---------- Offers ---------- */

function soValidateScenario(o) {
  const type = o.scenario_type;
  if (!soScenario(type)) return 'Choose an offer type.';
  if (type === 'custom') {
    if (!String(o.custom_headline || '').trim()) return 'Enter the offer headline.';
    if (!String(o.custom_summary || '').trim()) return 'Enter the reward summary.';
    return '';
  }
  const reward = soNum(o.reward_value);
  const min = soNum(o.min_spend_inr);
  const max = soNum(o.max_discount_inr);
  if (type === 'flat_percent') {
    if (reward == null || !(reward >= 1 && reward <= 90)) return 'Enter a discount between 1% and 90%.';
    if (max != null && !(max > 0)) return 'Maximum discount must be more than ₹0, or leave it blank.';
    return '';
  }
  if (type === 'spend_gift_voucher') {
    if (min == null || !(min > 0)) return 'Enter the minimum spend amount.';
    if (reward == null || !(reward > 0)) return 'Enter the gift voucher amount.';
    return '';
  }
  if (reward == null || !(reward > 0)) return type === 'cashback' ? 'Enter the cashback amount.' : 'Enter the discount amount.';
  if (min != null && !(min > 0)) return 'Minimum spend must be more than ₹0, or leave it blank.';
  return '';
}

function soValidateDetails(o) {
  const title = String(o.title || '').trim();
  if (title.length < 3 || title.length > 80) return 'Offer title must be 3 to 80 characters.';
  if (o.valid_from && o.valid_until && o.valid_until < o.valid_from) return 'End date must be on or after the start date.';
  return '';
}

function soCleanScenario(o) {
  const type = o.scenario_type;
  const out = {
    scenario_type: type,
    reward_value: null,
    min_spend_inr: null,
    max_discount_inr: null,
    custom_headline: '',
    custom_summary: '',
    exclusion_note: soOneLine(o.exclusion_note),
  };
  if (type === 'custom') {
    out.custom_headline = String(o.custom_headline || '').trim();
    out.custom_summary = String(o.custom_summary || '').trim();
    return out;
  }
  out.reward_value = soNum(o.reward_value);
  if (type === 'flat_percent') out.max_discount_inr = soNum(o.max_discount_inr);
  else out.min_spend_inr = soNum(o.min_spend_inr);
  return out;
}

function soSummary(o, forCoupon) {
  const min = soNum(o.min_spend_inr);
  const max = soNum(o.max_discount_inr);
  const r = soNum(o.reward_value);
  switch (o.scenario_type) {
    case 'flat_percent':
      return 'Flat ' + r + '% off' + (max ? ' (up to ' + soInr(max) + ')' : '');
    case 'flat_amount':
      return soInr(r) + ' off' + (min ? ' on ' + soInr(min) + '+' : '');
    case 'spend_gift_voucher':
      return forCoupon
        ? soInr(r) + ' gift coupon on ' + soInr(min) + '+'
        : 'Buy worth ' + soInr(min) + ' → Get ' + soInr(r) + ' gift voucher';
    case 'cashback':
      return soInr(r) + ' cashback' + (min ? ' on ' + soInr(min) + '+' : '');
    case 'custom':
      return [o.custom_headline, o.custom_summary].filter(Boolean).join(' · ');
    default:
      return '';
  }
}

function soValidity(o) {
  if (o.valid_from && o.valid_until) return soDateLabel(o.valid_from) + ' – ' + soDateLabel(o.valid_until);
  if (o.valid_from) return 'From ' + soDateLabel(o.valid_from);
  if (o.valid_until) return 'Until ' + soDateLabel(o.valid_until);
  return 'Ongoing until paused';
}

function soOfferWindow(o, today) {
  if (o.valid_until && o.valid_until < today) return 'ended';
  if (o.valid_from && o.valid_from > today) return 'scheduled';
  return 'open';
}

function soOfferUsableToday(o, today) {
  return o.status === 'live' && soOfferWindow(o, today) === 'open';
}

/* ---------- Permissions ---------- */

const SO_OPERATOR_ALLOWED = ['edit_offer', 'create_coupon', 'pause_coupon', 'search_claims', 'mark_redeemed', 'cancel_coupon'];

function soActorActive(store, actorId) {
  if (actorId === store.business.owner_id) return true;
  return store.operators.some(function (op) { return op.id === actorId && op.status === 'active'; });
}

function soCan(store, actorId, action) {
  if (actorId === store.business.owner_id) return true;
  return soActorActive(store, actorId) && SO_OPERATOR_ALLOWED.indexOf(action) >= 0;
}

function soActorName(store, id) {
  if (id === store.business.owner_id) return store.business.owner_name + ' (Owner)';
  const op = store.operators.filter(function (x) { return x.id === id; })[0];
  return op ? op.name : 'Unknown';
}

function soGuard(store, actorId, action) {
  if (!soActorActive(store, actorId)) return 'Your operator access has been disabled.';
  if (!soCan(store, actorId, action)) return 'Only the owner can do this.';
  if (store.business.deleted_at && action !== 'restore_business') return 'Restore the business to make changes.';
  return '';
}

function soSaveOffer(store, actorId, draft, status, now) {
  const err = soGuard(store, actorId, 'edit_offer') || soValidateScenario(draft) || soValidateDetails(draft);
  if (err) return { ok: false, error: err };
  if (status === 'live' && draft.valid_until && draft.valid_until < soIstDate(now)) {
    return { ok: false, error: 'End date has passed. Choose a later date to publish.' };
  }
  const fields = Object.assign(soCleanScenario(draft), {
    title: String(draft.title).trim(),
    valid_from: draft.valid_from || null,
    valid_until: draft.valid_until || null,
    status: status,
    updated_at: soIstIso(now),
    updated_by: actorId,
  });
  const existing = draft.id ? store.offers.filter(function (o) { return o.id === draft.id; })[0] : null;
  if (existing) {
    Object.assign(existing, fields);
    return { ok: true, offer: existing };
  }
  const offer = Object.assign({ id: soUid('off'), created_at: soIstIso(now), created_by: actorId }, fields);
  store.offers.unshift(offer);
  return { ok: true, offer: offer };
}

function soToggleOffer(store, actorId, id, now) {
  const err = soGuard(store, actorId, 'edit_offer');
  if (err) return { ok: false, error: err };
  const o = store.offers.filter(function (x) { return x.id === id; })[0];
  if (!o || o.status === 'draft') return { ok: false, error: 'Publish this draft first.' };
  if (o.status === 'paused' && soOfferWindow(o, soIstDate(now)) === 'ended') {
    return { ok: false, error: 'This offer has ended. Edit the end date to make it live.' };
  }
  o.status = o.status === 'live' ? 'paused' : 'live';
  o.updated_at = soIstIso(now);
  o.updated_by = actorId;
  return { ok: true, offer: o };
}

/* ---------- Daily coupon batches ---------- */

function soValidCount(v) {
  const n = soNum(v);
  return n != null && Number.isInteger(n) && n >= 1 ? n : null;
}

/* Cancelled claims are an audit counter only: their slots return to available. */
function soBatchCounts(store, batch) {
  const c = { total: batch.total_count, claimed: 0, redeemed: 0, cancelled: 0, expired: 0, available: 0 };
  store.claims.forEach(function (cl) {
    if (cl.batch_id === batch.id && c[cl.status] != null) c[cl.status] += 1;
  });
  c.available = batch.closed_at ? 0 : Math.max(0, c.total - (c.claimed + c.redeemed));
  return c;
}

function soSyncAvailable(store, batch) {
  batch.available_count = soBatchCounts(store, batch).available;
  return batch.available_count;
}

/* Terms frozen onto a batch at publish and onto each claim at claim time. */
function soTermsSnapshot(src, title) {
  return Object.assign(soCleanScenario(src), { offer_title: title != null ? title : (src.offer_title || '') });
}

function soTodayBatches(store, now) {
  const today = soIstDate(now);
  return store.batches.filter(function (b) { return b.service_date === today && !b.closed_at; });
}

function soYesterdayBatches(store, now) {
  const y = soAddDays(soIstDate(now), -1);
  return store.batches
    .filter(function (b) { return b.service_date === y; })
    .sort(function (a, b) { return Date.parse(b.created_at) - Date.parse(a.created_at); });
}

function soCreateBatch(store, actorId, input, now) {
  const err = soGuard(store, actorId, 'create_coupon');
  if (err) return { ok: false, error: err };
  const today = soIstDate(now);
  let source = input;
  if (input.offer_id) {
    source = store.offers.filter(function (o) { return o.id === input.offer_id; })[0];
    if (!source || !soOfferUsableToday(source, today)) return { ok: false, error: 'Choose a live offer that is valid today.' };
  }
  const sErr = soValidateScenario(source);
  if (sErr) return { ok: false, error: sErr };
  const total = soValidCount(input.total_count);
  if (!total) return { ok: false, error: 'Enter a whole number of coupons, 1 or more.' };
  const batch = Object.assign(soTermsSnapshot(source, input.offer_id ? source.title : (input.repeat_title || '')), {
    id: soUid('bat'),
    offer_id: input.offer_id || input.repeat_offer_id || null,
    service_date: today,
    expires_at: soExpiresAt(today),
    total_count: total,
    available_count: total,
    status: 'live',
    claiming_paused: false,
    created_at: soIstIso(now),
    created_by: actorId,
    closed_at: null,
  });
  if (input.repeated_from) batch.repeated_from = input.repeated_from;
  store.batches.unshift(batch);
  return { ok: true, batch: batch };
}

/* Fresh setup for today copied from yesterday's batch (latest one by default). */
function soRepeatYesterdaySetup(store, batchId, now) {
  const list = soYesterdayBatches(store, now);
  const y = batchId ? list.filter(function (b) { return b.id === batchId; })[0] : list[0];
  if (!y) return null;
  return Object.assign(soCleanScenario(y), {
    total_count: y.total_count,
    repeated_from: y.id,
    repeat_title: y.offer_title || '',
    repeat_offer_id: y.offer_id || null,
    repeat_summary: soSummary(y, true),
  });
}

function soFindBatch(store, id) {
  return store.batches.filter(function (b) { return b.id === id; })[0];
}

function soBatchOpen(batch, now) {
  return !!batch && !batch.closed_at && batch.service_date === soIstDate(now);
}

function soSetBatchTotal(store, actorId, id, value, now) {
  const err = soGuard(store, actorId, 'create_coupon');
  if (err) return { ok: false, error: err };
  const b = soFindBatch(store, id);
  if (!soBatchOpen(b, now)) return { ok: false, error: 'This coupon batch has closed.' };
  const n = soValidCount(value);
  if (!n) return { ok: false, error: 'Enter a whole number of coupons, 1 or more.' };
  const c = soBatchCounts(store, b);
  const used = c.claimed + c.redeemed;
  if (n < used) return { ok: false, error: 'Total cannot go below ' + used + ' (claimed + redeemed).' };
  b.total_count = n;
  b.available_count = n - used;
  return { ok: true, batch: b };
}

function soToggleBatchPause(store, actorId, id, now) {
  const err = soGuard(store, actorId, 'pause_coupon');
  if (err) return { ok: false, error: err };
  const b = soFindBatch(store, id);
  if (!soBatchOpen(b, now)) return { ok: false, error: 'This coupon batch has closed.' };
  b.claiming_paused = !b.claiming_paused;
  b.status = b.claiming_paused ? 'paused' : 'live';
  return { ok: true, batch: b };
}

/* ---------- Claims ---------- */

function soClaimCode(store, date) {
  const used = {};
  store.claims.forEach(function (c) { if (c.service_date === date) used[c.claim_code] = true; });
  const chars = '0123456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  const start = Math.floor(Math.random() * 90);
  for (let i = 0; i < 90; i++) {
    const code = 'GX-' + (10 + ((start + i) % 90));
    if (!used[code]) return code;
  }
  for (let a = 0; a < chars.length; a++) {
    for (let b = 0; b < chars.length; b++) {
      const code = 'GX-' + chars[a] + chars[b];
      if (!used[code]) return code;
    }
  }
  return null;
}

function soClaimCoupon(store, batchId, customer, now) {
  soCloseEndedDays(store, now);
  if (store.business.deleted_at) return { ok: false, error: 'Business is not listed.' };
  const b = soFindBatch(store, batchId);
  if (!soBatchOpen(b, now)) return { ok: false, error: 'This coupon batch has closed.' };
  if (b.claiming_paused) return { ok: false, error: 'Claiming is paused for this coupon.' };
  if (soBatchCounts(store, b).available < 1) return { ok: false, error: 'No coupons left in this batch.' };
  const code = soClaimCode(store, b.service_date);
  if (!code) return { ok: false, error: 'Daily claim limit reached.' };
  const claim = Object.assign(soTermsSnapshot(b), {
    id: soUid('clm'),
    batch_id: b.id,
    service_date: b.service_date,
    customer_id: customer.id,
    customer_first_name: customer.first_name,
    phone_last4: String(customer.phone_last4).slice(-4),
    claim_code: code,
    offer_summary: soSummary(b, true),
    claimed_at: soIstIso(now),
    status: 'claimed',
    coins_paid: SO_CLAIM_COINS,
    resolved_at: null,
    cancel_reason: null,
    handled_by_operator_id: null,
  });
  store.claims.push(claim);
  store.coin_ledger.push({ claim_id: claim.id, customer_id: claim.customer_id, entry_type: 'coupon_claim', amount: -SO_CLAIM_COINS, created_at: claim.claimed_at });
  soSyncAvailable(store, b);
  return { ok: true, claim: claim };
}

function soClaimActionable(claim, now) {
  return !!claim && claim.status === 'claimed' && claim.service_date === soIstDate(now);
}

function soResolveClaim(store, actorId, claimId, status, reason, now) {
  const err = soGuard(store, actorId, status === 'redeemed' ? 'mark_redeemed' : 'cancel_coupon');
  if (err) return { ok: false, error: err };
  soCloseEndedDays(store, now);
  if (status !== 'redeemed' && status !== 'cancelled') return { ok: false, error: 'Unknown coupon action.' };
  const claim = store.claims.filter(function (c) { return c.id === claimId; })[0];
  if (!claim) return { ok: false, error: 'Coupon not found.' };
  if (!soClaimActionable(claim, now)) return { ok: false, error: 'This coupon is already ' + claim.status + '.' };
  claim.status = status;
  claim.resolved_at = soIstIso(now);
  claim.handled_by_operator_id = actorId;
  if (status === 'cancelled') {
    claim.cancel_reason = reason || null;
    const refunded = store.coin_ledger.some(function (e) {
      return e.claim_id === claim.id && e.entry_type === 'shop_cancel_refund';
    });
    if (!refunded) {
      store.coin_ledger.push({
        claim_id: claim.id,
        customer_id: claim.customer_id,
        entry_type: 'shop_cancel_refund',
        amount: SO_CLAIM_COINS,
        created_at: claim.resolved_at,
        handled_by_operator_id: actorId,
      });
    }
  }
  const b = soFindBatch(store, claim.batch_id);
  if (b) soSyncAvailable(store, b);
  return { ok: true, claim: claim };
}

function soCloseEndedDays(store, now) {
  const today = soIstDate(now);
  let changed = false;
  store.batches.forEach(function (b) {
    if (!b.closed_at && b.service_date < today) {
      b.closed_at = soAddDays(b.service_date, 1) + 'T00:00:00+05:30';
      b.available_count = 0;
      b.status = 'closed';
      changed = true;
    }
  });
  store.claims.forEach(function (c) {
    if (c.status === 'claimed' && c.service_date < today) {
      c.status = 'expired';
      c.resolved_at = soAddDays(c.service_date, 1) + 'T00:00:00+05:30';
      changed = true;
    }
  });
  return changed;
}

function soFilterClaims(store, f) {
  const q = String(f.query || '').trim().toLowerCase();
  return store.claims
    .slice()
    .reverse()
    .filter(function (c) {
      if (c.service_date !== f.date) return false;
      if (f.status && f.status !== 'all' && c.status !== f.status) return false;
      if (f.scenario && f.scenario !== 'all' && c.scenario_type !== f.scenario) return false;
      if (!q) return true;
      return (
        c.phone_last4.indexOf(q) >= 0 ||
        c.customer_first_name.toLowerCase().indexOf(q) >= 0 ||
        c.claim_code.toLowerCase().indexOf(q) >= 0
      );
    })
    .sort(function (a, b) { return Date.parse(b.claimed_at) - Date.parse(a.claimed_at); });
}

/* ---------- Operators and deletion ---------- */

function soAddOperator(store, actorId, name, phone, now) {
  const err = soGuard(store, actorId, 'manage_operators');
  if (err) return { ok: false, error: err };
  name = String(name || '').trim();
  phone = String(phone || '').replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '');
  if (name.length < 2) return { ok: false, error: 'Enter the operator name.' };
  if (!/^[6-9]\d{9}$/.test(phone)) return { ok: false, error: 'Enter a valid 10-digit mobile number.' };
  if (phone === store.business.owner_phone || store.operators.some(function (o) { return o.phone === phone; })) {
    return { ok: false, error: 'This number already has access.' };
  }
  const op = { id: soUid('op'), name: name, phone: phone, status: 'active', created_at: soIstIso(now) };
  store.operators.push(op);
  return { ok: true, operator: op };
}

function soToggleOperator(store, actorId, id) {
  const err = soGuard(store, actorId, 'manage_operators');
  if (err) return { ok: false, error: err };
  const op = store.operators.filter(function (o) { return o.id === id; })[0];
  if (!op) return { ok: false, error: 'The primary owner cannot be removed.' };
  op.status = op.status === 'active' ? 'disabled' : 'active';
  return { ok: true, operator: op };
}

function soDeleteBusiness(store, actorId, now) {
  const err = soGuard(store, actorId, 'delete_business');
  if (err) return { ok: false, error: err };
  store.business.deleted_at = soIstIso(now);
  store.business.visible_in_search = false;
  return { ok: true };
}

function soRestoreDaysLeft(store, now) {
  if (!store.business.deleted_at) return 0;
  const left = Date.parse(store.business.deleted_at) + SO_RESTORE_DAYS * SO_DAY_MS - now;
  return Math.max(0, Math.ceil(left / SO_DAY_MS));
}

function soRestoreBusiness(store, actorId, now) {
  const err = soGuard(store, actorId, 'restore_business');
  if (err) return { ok: false, error: err };
  if (!store.business.deleted_at) return { ok: false, error: 'Business is already active.' };
  if (soRestoreDaysLeft(store, now) < 1) return { ok: false, error: 'The 30-day restore window has ended.' };
  store.business.deleted_at = null;
  store.business.visible_in_search = true;
  return { ok: true };
}

/* ---------- Sample data ---------- */

const SO_SAMPLE_CUSTOMERS = [
  ['Anjali', '4821'], ['Rahul', '1937'], ['Fathima', '6602'], ['Vishnu', '2258'], ['Anjali', '4821'],
  ['Meera', '7714'], ['Arjun', '3096'], ['Sneha', '5540'], ['Nikhil', '8812'], ['Divya', '0467'],
  ['Joseph', '6129'], ['Lakshmi', '3375'],
];

function soSampleCustomer(i) {
  const row = SO_SAMPLE_CUSTOMERS[i % SO_SAMPLE_CUSTOMERS.length];
  return { id: 'cus_' + (i + 1), first_name: row[0], phone_last4: row[1] };
}

function soSeedStore(slug, now) {
  const cat = soCategory(slug);
  const today = soIstDate(now);
  const yesterday = soAddDays(today, -1);
  const owner = 'owner_1';
  const store = {
    version: 2,
    seeded_on: soIstDate(Date.now()),
    business: {
      category: cat.slug,
      name: cat.sample,
      address: 'MG Road, Thiruvalla, Kerala 689101',
      phone: '9847012345',
      opening_hours: 'Mon–Sat, 9:30 AM – 8:00 PM',
      gstin: '32ABCDE1234F1Z5',
      owner_id: owner,
      owner_name: 'Suresh',
      owner_phone: '9847012345',
      deleted_at: null,
      visible_in_search: true,
    },
    reviews: [{ name: 'Priya', stars: 5 }, { name: 'Ajay', stars: 4 }],
    operators: [{ id: 'op_1', name: 'Ramesh', phone: '9895011122', status: 'active', created_at: soIstIso(now) }],
    photos: [
      { id: 'ph_1', emoji: '🏪', label: 'Storefront', cover: true },
      { id: 'ph_2', emoji: cat.icon, label: 'Inside', cover: false },
      { id: 'ph_3', emoji: '🧾', label: 'Billing counter', cover: false },
    ],
    offers: [],
    batches: [],
    claims: [],
    coin_ledger: [],
    sample_index: 0,
  };
  const excl = cat.exclusion_hint.replace(/^e\.g\., /, '');
  const yStart = soIstMidnight(yesterday);
  soSaveOffer(store, owner, { scenario_type: 'cashback', reward_value: 100, title: 'Weekend cashback' }, 'draft', yStart);
  soSaveOffer(store, owner, { scenario_type: 'flat_amount', reward_value: 500, min_spend_inr: 3000, title: 'Festive ₹500 off', valid_from: today, valid_until: soAddDays(today, 14) }, 'live', yStart);
  store.offers[0].status = 'paused';
  soSaveOffer(store, owner, { scenario_type: 'spend_gift_voucher', reward_value: 200, min_spend_inr: 1000, title: 'Gift voucher on ₹1,000+', exclusion_note: excl }, 'live', yStart);
  const gift = store.offers[0];
  soSaveOffer(store, owner, { scenario_type: 'flat_percent', reward_value: 10, max_discount_inr: 1000, title: 'Flat 10% off this month', exclusion_note: excl, valid_from: soAddDays(today, -2), valid_until: soAddDays(today, 20) }, 'live', yStart);

  const yb = soCreateBatch(store, owner, { offer_id: gift.id, total_count: 20 }, yStart + 8 * 3600000).batch;
  [0, 1, 2, 3].forEach(function (i) {
    const at = yStart + (10 + i) * 3600000;
    const cl = soClaimCoupon(store, yb.id, soSampleCustomer(store.sample_index++), at).claim;
    if (i === 0) soResolveClaim(store, owner, cl.id, 'redeemed', null, at + 1800000);
    if (i === 1) soResolveClaim(store, 'op_1', cl.id, 'cancelled', 'product_not_liked', at + 1800000);
  });
  soCloseEndedDays(store, now);

  const start = soIstMidnight(today);
  const span = Math.max(1000, now - start);
  const tb = soCreateBatch(store, owner, { offer_id: gift.id, total_count: 20 }, start + Math.floor(span * 0.05)).batch;
  store.sample_index = 0;
  for (let i = 0; i < 7; i++) {
    const at = start + Math.floor(span * (0.1 + i * 0.12));
    const cl = soClaimCoupon(store, tb.id, soSampleCustomer(store.sample_index++), at).claim;
    if ([1, 2, 3, 5].indexOf(i) >= 0) soResolveClaim(store, i % 2 ? 'op_1' : owner, cl.id, 'redeemed', null, Math.min(now, at + 1000));
  }
  return store;
}
