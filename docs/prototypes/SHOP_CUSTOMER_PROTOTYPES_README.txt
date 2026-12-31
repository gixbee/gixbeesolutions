Gixbee Shop Customer — offers & daily coupon claim (shop-customer-15)
====================================================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-SHOP-CUSTOMER-FINALFLOW5.html
  docs/prototypes/DOWNLOAD-gixbee-shop-customer.html

Two features (every shop):

  A — Walk-in offers (listing): on the business page (clinic / shop / gym by category).
      Customer visits and mentions the offer. No coins, no GX- code.

  B — Today’s coupon (limited batch): owner publishes a fixed number for today only.
      Customer claims, gets a personal GX- code. Scarcity (e.g. 20 left / 25) shows inside each coupon ticket.

Production flow:

  District → Pick shop → Shop page:
    · Today’s coupon section (full offer on ticket + claim / GX- redeem)
    · Shop listing offers (never duplicate the coupon offer)
  → Confirm claim (wallet check) → Success → Coupon pass → Owner redeems

Real demo data (Pathanamthitta, market-v6-dental-2coupons):

  Each of 13 categories has DIFFERENT listing offers vs today’s coupon where noted below.

  dental_clinics     | List: Free OP consult only | Coupons: ₹300 scaling (20/25) + ₹200 cleaning (5/15)
  fitness_gym        | List: 10% annual, ₹500 quarterly    | Coupon: quarterly (7/20)
  labs_diagnostics   | Diagnostic clinic · panel + cashback  | Coupon: cashback (20/25)
  opticals           | List: BOGO + 20% frames             | Coupon: BOGO (2/10) HOT
  jewellery          | List: 0% making, ₹750 off 30k+      | Coupon: ₹750 off (1/8) HOT
  textiles_boutiques | List: 15% arrivals, ₹400 off        | Coupon: ₹400 off (25/30)
  study_abroad       | List: Free assessment, 50% fee      | Coupon: 50% fee (3/5)
  tailoring          | List: ₹150 stitching, free fall     | Coupon: ₹150 off (5/15)
  medical_surgical   | List: 12% devices, ₹500 off         | Coupon: ₹500 off (5/18)
  hardware_sanitary  | List: 8% fittings, gift voucher     | Coupon: gift voucher (18/22)
  furniture          | List: Free delivery, 10% dining     | Coupon: 10% dining SOLD OUT (0/6)
  paint_shops        | List: Free primer, ₹200 off         | Coupon: ₹200 off (12/20)
  car_bike_accessories | List: 15% covers, ₹199 off        | Coupon: ₹199 off (8/25)

E2E (customer + owner):

  1. Customer: FINALFLOW5 → Pathanamthitta → try a scenario card or pick a shop.
  2. Claim coupon (if slots left) → open GX- pass.
  3. Owner: GIXBEE-SHOP-OWNER-FINALFLOW5.html?category=<slug> → Coupon Taken → Mark Redeemed.
  4. Customer: Refresh on pass / My coupons.

Reload demo: “Reload fresh demo shops” on customer home (clears localStorage seeds).

Regenerate HTML: python3 docs/prototypes/_gen_shop_customer_prototypes.py
                python3 docs/prototypes/_gen_shop_owner_prototypes.py

Sources:

  shop-customer-flow-shell.html
  _shop_owner_config.js / _shop_market_demo.js / _shop_owner_core.js
  _shop_customer_shared.js / _shop_customer_app.js