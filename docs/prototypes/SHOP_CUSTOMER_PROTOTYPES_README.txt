Gixbee Shop Customer — offers & daily coupon claim
==================================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-SHOP-CUSTOMER-FINALFLOW5.html
  docs/prototypes/DOWNLOAD-gixbee-shop-customer.html

Flow:

  District → 13 shop categories (or browse all) → shop detail
  → claim today's coupon (2 Gixbee coins) → show GX- code at counter
  → My coupons

Uses the same localStorage keys as the shop owner prototype
(gixbee_shop_owner_v2_<category>). Claims appear in owner "Coupon Taken".

Regenerate: python3 docs/prototypes/_gen_shop_customer_prototypes.py

Sources:

  shop-customer-flow-shell.html
  _shop_owner_config.js / _shop_owner_core.js (shared rules)
  _shop_customer_shared.js / _shop_customer_app.js