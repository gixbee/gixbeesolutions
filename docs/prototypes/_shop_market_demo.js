/** Realistic demo market: listing offers vs today’s limited coupon batch (per category). */

const SO_MARKET_SEED_PROFILE = 'market-v6-dental-2coupons';

const SO_MARKET_BY_SLUG = {
  dental_clinics: {
    address: 'Adoor Main Road, Pathanamthitta 691523',
    offers: [
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Free OP consultation (first visit)',
        custom_headline: 'Free OP consultation',
        custom_summary: 'New patients only · Mon–Fri',
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹300 off dental scaling',
        reward_value: 300,
        min_spend_inr: 1200,
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹200 off teeth cleaning',
        reward_value: 200,
        min_spend_inr: 600,
      },
      {
        status: 'paused',
        scenario_type: 'cashback',
        title: 'Weekend hygiene cashback',
        reward_value: 150,
        min_spend_inr: 800,
      },
    ],
    coupons: [
      { offerIndex: 1, total_count: 25, today_claims: 5, redeem_indices: [1, 3] },
      { offerIndex: 2, total_count: 15, today_claims: 10, redeem_indices: [0, 2, 4] },
    ],
  },
  fitness_gym: {
    address: 'College Road, Thiruvalla, Pathanamthitta 689101',
    offers: [
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '10% off annual membership',
        reward_value: 10,
        max_discount_inr: 2000,
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹500 off quarterly plan',
        reward_value: 500,
        min_spend_inr: 3500,
      },
    ],
    coupon: { offerIndex: 1, total_count: 20, today_claims: 13, redeem_indices: [0, 2, 4, 6, 8] },
  },
  labs_diagnostics: {
    address: 'Kozhencherry, Pathanamthitta 689641',
    offers: [
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Full body panel at ₹1,499',
        custom_headline: 'Full body health panel',
        custom_summary: '78 tests · fasting required · walk-in slots',
      },
      {
        status: 'live',
        scenario_type: 'cashback',
        title: '₹150 cashback on panels',
        reward_value: 150,
        min_spend_inr: 2500,
      },
    ],
    coupon: { offerIndex: 1, total_count: 25, today_claims: 5, redeem_indices: [1, 3] },
  },
  opticals: {
    address: 'SC Junction, Thiruvalla, Pathanamthitta 689101',
    offers: [
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Buy 1 pair, 50% off second pair',
        custom_headline: 'Second pair half price',
        custom_summary: 'On frames & lenses · same bill',
      },
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '20% off designer frames',
        reward_value: 20,
        max_discount_inr: 2500,
      },
    ],
    coupon: {
      offerIndex: 0,
      total_count: 10,
      today_claims: 8,
      redeem_indices: [0, 2, 4],
      coupon_title: 'Today’s coupon: Second pair half price',
    },
  },
  jewellery: {
    address: 'Market Junction, Adoor, Pathanamthitta 691523',
    offers: [
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Zero making on lightweight chains',
        custom_headline: '0% making on select chains',
        custom_summary: 'Excludes coins & bridal sets',
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹750 off on ₹30,000+',
        reward_value: 750,
        min_spend_inr: 30000,
      },
    ],
    coupon: {
      offerIndex: 1,
      total_count: 8,
      today_claims: 7,
      redeem_indices: [2, 5],
      coupon_title: 'Today’s coupon: ₹750 off on ₹30,000+',
    },
  },
  textiles_boutiques: {
    address: 'Mallapally, Pathanamthitta 689532',
    offers: [
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '15% off fresh arrivals',
        reward_value: 15,
        max_discount_inr: 1200,
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹400 off on ₹3,500+',
        reward_value: 400,
        min_spend_inr: 3500,
      },
    ],
    coupon: { offerIndex: 1, total_count: 30, today_claims: 5, redeem_indices: [1] },
  },
  study_abroad: {
    address: 'Maramon, Pathanamthitta 689549',
    offers: [
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Free profile assessment',
        custom_headline: 'Free counselling session',
        custom_summary: '30 min · UK/Canada/Australia',
      },
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '50% off application processing',
        reward_value: 50,
        max_discount_inr: 6000,
      },
    ],
    coupon: { offerIndex: 1, total_count: 5, today_claims: 2, redeem_indices: [0] },
  },
  tailoring: {
    address: 'Pandalam, Pathanamthitta 689501',
    offers: [
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹150 off stitching bill',
        reward_value: 150,
        min_spend_inr: 600,
      },
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Free fall stitching on bridal blouse',
        custom_headline: 'Free fall stitching',
        custom_summary: 'With new blouse order · fabric extra',
      },
    ],
    coupon: { offerIndex: 0, total_count: 15, today_claims: 10, redeem_indices: [1, 4, 7] },
  },
  medical_surgical: {
    address: 'Pathanamthitta Town, Pathanamthitta 689645',
    offers: [
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '12% off wellness devices',
        reward_value: 12,
        max_discount_inr: 1800,
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹500 off on ₹3,000+',
        reward_value: 500,
        min_spend_inr: 3000,
      },
    ],
    coupon: { offerIndex: 1, total_count: 18, today_claims: 13, redeem_indices: [2, 5, 9] },
  },
  hardware_sanitary: {
    address: 'Ranni, Pathanamthitta 689673',
    offers: [
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '8% off bathroom fittings',
        reward_value: 8,
        max_discount_inr: 900,
      },
      {
        status: 'live',
        scenario_type: 'spend_gift_voucher',
        title: 'Gift voucher on bulk buy',
        reward_value: 300,
        min_spend_inr: 5000,
      },
    ],
    coupon: { offerIndex: 1, total_count: 22, today_claims: 4, redeem_indices: [0, 2] },
  },
  furniture: {
    address: 'Kozhencherry–Thiruvalla Rd, Pathanamthitta 689641',
    offers: [
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Free delivery above ₹18,000',
        custom_headline: 'Free local delivery',
        custom_summary: 'Showroom stock · standard sizes',
      },
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '10% off dining sets',
        reward_value: 10,
        max_discount_inr: 5000,
      },
    ],
    coupon: { offerIndex: 1, total_count: 6, today_claims: 6, redeem_indices: [0, 1, 2, 3, 4, 5] },
  },
  paint_shops: {
    address: 'Cherukole, Adoor, Pathanamthitta 691523',
    offers: [
      {
        status: 'live',
        scenario_type: 'custom',
        title: 'Free primer on 10L emulsion',
        custom_headline: 'Free primer 1L',
        custom_summary: 'Asian Paints interior range · today stock',
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹200 off interior paints',
        reward_value: 200,
        min_spend_inr: 1500,
      },
    ],
    coupon: { offerIndex: 1, total_count: 20, today_claims: 8, redeem_indices: [3, 6] },
  },
  car_bike_accessories: {
    address: 'Thiruvalla Bypass, Pathanamthitta 689101',
    offers: [
      {
        status: 'live',
        scenario_type: 'flat_percent',
        title: '15% off seat covers',
        reward_value: 15,
        max_discount_inr: 800,
      },
      {
        status: 'live',
        scenario_type: 'flat_amount',
        title: '₹199 off accessories ₹999+',
        reward_value: 199,
        min_spend_inr: 999,
      },
    ],
    coupon: { offerIndex: 1, total_count: 25, today_claims: 17, redeem_indices: [2, 5, 8, 11, 14] },
  },
};

function soApplyMarketDemo(store, slug, now) {
  const spec = SO_MARKET_BY_SLUG[slug];
  if (!spec) return;
  const cat = soCategory(slug);
  const today = soIstDate(now);
  const yesterday = soAddDays(today, -1);
  const owner = store.business.owner_id;
  const excl = cat.exclusion_hint.replace(/^e\.g\., /, '');

  store.business.address = spec.address;
  store.offers = [];
  store.batches = [];
  store.claims = [];
  store.coin_ledger = [];
  store.sample_index = 0;

  spec.offers.forEach(function (o) {
    const draft = Object.assign(
      {
        exclusion_note: excl,
        valid_from: soAddDays(today, -3),
        valid_until: soAddDays(today, 45),
      },
      o
    );
    soSaveOffer(store, owner, draft, o.status || 'live', now);
  });

  const couponSpecs =
    spec.coupons && spec.coupons.length
      ? spec.coupons
      : spec.coupon
        ? [spec.coupon]
        : [];
  if (!couponSpecs.length) {
    store.seed_profile = SO_MARKET_SEED_PROFILE;
    return;
  }

  const firstSpec = couponSpecs[0];
  const firstOffer = store.offers[firstSpec.offerIndex];
  if (firstOffer) {
    const yStart = soIstMidnight(yesterday);
    const yTotal = firstSpec.total_count || 20;
    const yBatch = soCreateBatch(
      store,
      owner,
      {
        offer_id: firstOffer.id,
        total_count: yTotal,
        repeat_title: firstSpec.coupon_title || '',
      },
      yStart + 8 * 3600000
    ).batch;
    [0, 1, 2, 3].forEach(function (i) {
      const at = yStart + (9 + i) * 3600000;
      const cl = soClaimCoupon(store, yBatch.id, soSampleCustomer(store.sample_index++), at).claim;
      if (i === 0) soResolveClaim(store, owner, cl.id, 'redeemed', null, at + 1800000);
      if (i === 1) soResolveClaim(store, 'op_1', cl.id, 'cancelled', 'product_not_liked', at + 1800000);
    });
  }
  soCloseEndedDays(store, now);

  const start = soIstMidnight(today);
  const span = Math.max(1000, now - start);
  couponSpecs.forEach(function (cSpec, idx) {
    const couponOffer = store.offers[cSpec.offerIndex];
    if (!couponOffer) return;

    const tBatch = soCreateBatch(
      store,
      owner,
      {
        offer_id: couponOffer.id,
        total_count: cSpec.total_count,
        repeat_title: cSpec.coupon_title || '',
      },
      start + Math.floor(span * (0.04 + idx * 0.04))
    ).batch;
    if (cSpec.coupon_title) tBatch.offer_title = cSpec.coupon_title;

    const n = cSpec.today_claims || 0;
    const redeems = cSpec.redeem_indices || [];
    for (let i = 0; i < n; i++) {
      const at = start + Math.floor(span * (0.07 + idx * 0.03 + i * 0.055));
      const res = soClaimCoupon(store, tBatch.id, soSampleCustomer(store.sample_index++), at);
      if (!res.ok) break;
      const cl = res.claim;
      if (redeems.indexOf(i) >= 0) {
        soResolveClaim(store, i % 2 ? 'op_1' : owner, cl.id, 'redeemed', null, Math.min(now, at + 1200));
      }
    }
  });
  store.seed_profile = SO_MARKET_SEED_PROFILE;
}