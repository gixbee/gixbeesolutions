Gixbee Makeup & Beauty Owner — prototype
========================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-MAKEUP-OWNER-FINALFLOW5.html

Owner flow (parity with decoration / photo owner):

  List My Business → Manage → Packages | Individual Services
  Package wizard (5 steps): Wedding & Related | Beauty & Grooming → events (single/combo) + level + name → included items + extra add-ons → price/GST → preview/publish
  Individual service wizard (4 steps): category → photos/price/GST → customer preview → setup & publish
  Calendar, service areas, operators, profile (shared owner platform)

Sources:

  makeup-owner-flow-shell.html
  _makeup_catalog.js
  _makeup_package_hub.js
  _makeup_individual_hub.js
  _makeup_owner_platform.js
  _makeup_owner_app.js

Regenerate catalogue (optional):

  python3 docs/prototypes/_gen_makeup_catalog.py  (when added)

Regenerate HTML:

  python3 docs/prototypes/_gen_makeup_prototypes.py

Build: MAKEUP_OWNER_BUILD in _makeup_owner_app.js

Branch: cursor/catering-customer-flow-b579 (branch cursor/makeup-owner-lmb-b579 for PR)

NOT for demo: makeup-owner-flow-shell.html