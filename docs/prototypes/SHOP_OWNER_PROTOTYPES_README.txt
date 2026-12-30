Gixbee Shop Owner — shared prototype for 13 business categories
================================================================

PRIMARY DEMO (download & open offline):

  docs/prototypes/GIXBEE-SHOP-OWNER-FINALFLOW5.html
  docs/prototypes/DOWNLOAD-gixbee-shop-owner.html

Open a specific category directly with ?category=<slug>, e.g. ?category=jewellery.

Flow:

  Dashboard → Offers, Daily Coupons, Coupon Taken, Photos & Gallery,
  Operators, Business Profile, Deleted Business
  Offers: 3-step wizard (offer type → details → preview & publish)
  Daily Coupons: one-day batches that close at 12:00 AM IST
  Coupon Taken: search, filters, Mark Redeemed, Cancel Coupon with 2-coin refund

Prototype controls next to the phone switch category, switch owner/operator,
simulate a customer claim, jump to the next midnight IST, and reset the demo.

Regenerate: python3 docs/prototypes/_gen_shop_owner_prototypes.py

Sources:

  shop-owner-flow-shell.html
  _shop_owner_config.js   category and scenario configuration
  _shop_owner_core.js     validation, IST day cycle, coupon and permission rules
  _shop_owner_app.js      screens
