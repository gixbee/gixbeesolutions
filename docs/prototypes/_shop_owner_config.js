/** Shared owner flow config for the 13 shop and clinic categories. */

const SO_CATEGORIES = [
  { slug: 'dental_clinics', label: 'Dental Clinics', exclusion_hint: 'e.g., Valid on scaling & consultation; excludes implants', icon: '🦷', sample: 'Smile Care Dental Clinic' },
  { slug: 'fitness_gym', label: 'Fitness & Gym', exclusion_hint: 'e.g., Valid for new annual or quarterly plans only', icon: '🏋️', sample: 'PowerHouse Fitness' },
  { slug: 'labs_diagnostics', label: 'Diagnostic Clinics', exclusion_hint: 'e.g., Applies to full-body panels; home visit extra', icon: '🧪', sample: 'LifeLine Diagnostic Clinic' },
  { slug: 'opticals', label: 'Opticals', exclusion_hint: 'e.g., Valid on frames & lenses; excludes contact lens packs', icon: '👓', sample: 'ClearView Opticals' },
  { slug: 'jewellery', label: 'Jewellery', exclusion_hint: 'e.g., Discount on making charges; excludes gold coins', icon: '💍', sample: 'Swarnam Jewellers' },
  { slug: 'textiles_boutiques', label: 'Textiles & Boutiques', exclusion_hint: 'e.g., Valid on fresh arrivals; excludes bridal orders', icon: '🥻', sample: 'Kasavu Textiles' },
  { slug: 'study_abroad', label: 'Study Abroad', exclusion_hint: 'e.g., Applies to application processing fee only', icon: '🎓', sample: 'Global Path Study Abroad' },
  { slug: 'tailoring', label: 'Tailoring', exclusion_hint: 'e.g., Valid on stitching charges; fabric excluded', icon: '🧵', sample: 'Perfect Fit Tailors' },
  { slug: 'medical_surgical', label: 'Medical & Surgical', exclusion_hint: 'e.g., Valid on surgical & wellness devices; Rx excluded', icon: '🩺', sample: 'CarePlus Medical & Surgical' },
  { slug: 'hardware_sanitary', label: 'Hardware & Sanitary', exclusion_hint: 'e.g., Valid on fittings & faucets; cement excluded', icon: '🔧', sample: 'BuildRight Hardware' },
  { slug: 'furniture', label: 'Furniture', exclusion_hint: 'e.g., Excludes custom-order upholstery & delivery', icon: '🛋️', sample: 'Teakwood Furniture' },
  { slug: 'paint_shops', label: 'Paint Shops', exclusion_hint: 'e.g., Valid on interior emulsions; primer excluded', icon: '🎨', sample: 'Rainbow Paints' },
  { slug: 'car_bike_accessories', label: 'Car & Bike Accessories', exclusion_hint: 'e.g., Valid on seat covers & lighting; fitting extra', icon: '🏍️', sample: 'Speed Auto Accessories' },
];

const SO_SCENARIOS = [
  { id: 'flat_percent', label: 'Flat percentage off', short: '% Off', icon: '%', example: 'Flat 50% off' },
  { id: 'flat_amount', label: 'Flat rupee discount', short: 'Flat Off', icon: '₹', example: '₹500 off' },
  { id: 'spend_gift_voucher', label: 'Spend & get gift voucher', short: 'Gift Voucher', icon: '🎁', example: 'Buy worth ₹5,000 → Get ₹500 gift voucher' },
  { id: 'cashback', label: 'Cashback', short: 'Cashback', icon: '💰', example: '₹200 cashback on ₹1,000+' },
  { id: 'custom', label: 'Custom offer', short: 'Custom', icon: '✨', example: 'Buy 1 Get 1 or Free eye test with frames' },
];

const SO_CANCEL_REASONS = [
  { id: 'product_not_liked', label: 'Product not liked' },
  { id: 'size_stock_unavailable', label: 'Size / stock unavailable' },
  { id: 'other', label: 'Other' },
];

const SO_CLAIM_COINS = 2;
const SO_RESTORE_DAYS = 30;
const SO_COUPON_NOTICE =
  'Customers pay 2 coins (₹2) to claim. Refunded automatically if you cancel at the billing counter before 12:00 AM IST.';

function soCategory(slug) {
  return SO_CATEGORIES.filter(function (c) { return c.slug === slug; })[0] || SO_CATEGORIES[0];
}

/** Customer-facing venue words (clinic vs shop vs gym…) per category. */
const SO_VENUE_KIND = {
  dental_clinics: 'clinic',
  labs_diagnostics: 'clinic',
  medical_surgical: 'clinic',
  fitness_gym: 'gym',
  study_abroad: 'centre',
  tailoring: 'tailor',
};

function soVenueTerms(slug) {
  const kind = SO_VENUE_KIND[slug] || 'shop';
  const packs = {
    clinic: {
      sing: 'clinic',
      plur: 'clinics',
      Sing: 'Clinic',
      Plur: 'Clinics',
      offers: 'Clinic offers',
      offerTag: 'Clinic offer',
      listingIntro: 'Walk-in offers at the clinic · mention at billing · no GX- coupon code',
      zoneLead: 'Limited daily coupons (claim → GX- code). Separate from clinic offers above.',
      perDay: 'One coupon per clinic per day',
      atVenue: 'At the clinic',
      visit: 'Visit the clinic',
      goTo: 'Go to the clinic',
      ownerApp: 'clinic app',
      verifiedBy: 'Verified by clinic',
      cancelledAt: 'Cancelled at clinic',
      browseAll: 'All clinics',
      emptyDistrict: 'No clinics in this district',
      emptyHere: 'No clinics here',
      hasCoupon: 'at this clinic',
    },
    gym: {
      sing: 'gym',
      plur: 'gyms',
      Sing: 'Gym',
      Plur: 'Gyms',
      offers: 'Gym offers',
      offerTag: 'Gym offer',
      listingIntro: 'Walk-in offers at the gym · mention at billing · no GX- coupon code',
      zoneLead: 'Limited daily coupons (claim → GX- code). Separate from gym offers above.',
      perDay: 'One coupon per gym per day',
      atVenue: 'At the gym',
      visit: 'Visit the gym',
      goTo: 'Go to the gym',
      ownerApp: 'gym app',
      verifiedBy: 'Verified by gym',
      cancelledAt: 'Cancelled at gym',
      browseAll: 'All gyms',
      emptyDistrict: 'No gyms in this district',
      emptyHere: 'No gyms here',
      hasCoupon: 'at this gym',
    },
    centre: {
      sing: 'centre',
      plur: 'centres',
      Sing: 'Centre',
      Plur: 'Centres',
      offers: 'Centre offers',
      offerTag: 'Centre offer',
      listingIntro: 'Walk-in offers at the centre · mention at billing · no GX- coupon code',
      zoneLead: 'Limited daily coupons (claim → GX- code). Separate from centre offers above.',
      perDay: 'One coupon per centre per day',
      atVenue: 'At the centre',
      visit: 'Visit the centre',
      goTo: 'Go to the centre',
      ownerApp: 'centre app',
      verifiedBy: 'Verified by centre',
      cancelledAt: 'Cancelled at centre',
      browseAll: 'All centres',
      emptyDistrict: 'No centres in this district',
      emptyHere: 'No centres here',
      hasCoupon: 'at this centre',
    },
    tailor: {
      sing: 'tailor',
      plur: 'tailors',
      Sing: 'Tailor',
      Plur: 'Tailors',
      offers: 'Tailor offers',
      offerTag: 'Tailor offer',
      listingIntro: 'Walk-in offers at the tailor · mention at billing · no GX- coupon code',
      zoneLead: 'Limited daily coupons (claim → GX- code). Separate from tailor offers above.',
      perDay: 'One coupon per tailor per day',
      atVenue: 'At the tailor',
      visit: 'Visit the tailor',
      goTo: 'Go to the tailor',
      ownerApp: 'shop app',
      verifiedBy: 'Verified by tailor',
      cancelledAt: 'Cancelled at tailor',
      browseAll: 'All tailors',
      emptyDistrict: 'No tailors in this district',
      emptyHere: 'No tailors here',
      hasCoupon: 'at this tailor',
    },
    shop: {
      sing: 'shop',
      plur: 'shops',
      Sing: 'Shop',
      Plur: 'Shops',
      offers: 'Shop offers',
      offerTag: 'Shop offer',
      listingIntro: 'Walk-in offers at the shop · mention at billing · no GX- coupon code',
      zoneLead: 'Limited daily coupons (claim → GX- code). Separate from shop offers above.',
      perDay: 'One coupon per shop per day',
      atVenue: 'At the shop',
      visit: 'Visit the shop',
      goTo: 'Go to the shop',
      ownerApp: 'shop app',
      verifiedBy: 'Verified by shop',
      cancelledAt: 'Cancelled at shop',
      browseAll: 'All shops',
      emptyDistrict: 'No shops in this district',
      emptyHere: 'No shops here',
      hasCoupon: 'at this shop',
    },
  };
  return packs[kind] || packs.shop;
}
function soScenario(id) {
  return SO_SCENARIOS.filter(function (s) { return s.id === id; })[0] || null;
}
