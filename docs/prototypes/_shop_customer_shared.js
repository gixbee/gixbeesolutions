/** Shop customer prototype — load owner stores, session, marketplace helpers. */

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
  if (!store || store.version !== 2) {
    store = soSeedStore(slug, now);
    scWriteStore(slug, store);
  } else {
    if (soCloseEndedDays(store, now)) scWriteStore(slug, store);
  }
  return store;
}

function scAllCategorySlugs() {
  return SO_CATEGORIES.map(function (c) {
    return c.slug;
  });
}

function scEnsureMarketStores() {
  scAllCategorySlugs().forEach(scEnsureShopStore);
}

function scTodayLiveBatch(store) {
  const now = scNow();
  soCloseEndedDays(store, now);
  const list = soTodayBatches(store, now).filter(function (b) {
    return !b.claiming_paused && b.status !== 'paused';
  });
  return list[0] || null;
}

function scBatchHeadline(batch, store) {
  if (!batch) return 'No coupon today';
  return batch.offer_title || soSummary(batch, true) || 'Daily coupon';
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

function scClaimAtShop(slug, batchId) {
  const store = scEnsureShopStore(slug);
  const now = scNow();
  const customer = scGixbeeCustomer();
  scSaveSession({
    customer_id: customer.id,
    first_name: customer.first_name,
    phone: customer.phone,
  });
  if (scCoinBalance(customer.id) < SO_CLAIM_COINS) {
    return { err: 'You need ' + SO_CLAIM_COINS + ' Gixbee coins (₹' + SO_CLAIM_COINS + ') to claim.' };
  }
  const existing = store.claims.filter(function (c) {
    return (
      c.customer_id === customer.id &&
      c.service_date === soIstDate(now) &&
      c.status === 'claimed' &&
      c.batch_id === batchId
    );
  });
  if (existing.length) return { err: 'You already have an active coupon for this shop today.' };
  const res = soClaimCoupon(store, batchId, customer, now);
  if (!res.ok) return { err: res.error };
  scWriteStore(slug, store);
  return { claim: res.claim, store: store, slug: slug };
}

function num(v) {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}