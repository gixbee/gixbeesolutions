Gixbee Decoration Customer — prototype (production-oriented copy)
=================================================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-DECORATION-CUSTOMER-FINALFLOW5.html

Customer flow:

  Search → Decorator results → Profile → Packages | Individual Services → Detail → Interest

Search (required):

  Location, event date
  Function type: Wedding & Related OR Other Functions (nothing pre-selected)
  Wedding: community chips (Hindu, Muslim, Christian, Others)
  Other: occasion chips (Birthday, Baptism / Christening, Housewarming, Corporate / Inauguration, Other function)
  Package budget (optional, total ₹)

Menu packages:

  Level: All, Basic, Standard, Premium
  Second row: Community (wedding) or Occasion (other) — defaults from search, user can switch tab

Sources:

  decoration-customer-flow-shell.html
  _decoration_catalog.js
  _decoration_customer_shared.js
  _decoration_customer_app.js

Regenerate:

  python3 docs/prototypes/_gen_decoration_customer_prototypes.py

Build id: DC_BUILD in _decoration_customer_app.js (console only, no on-screen stamp)

Branch: cursor/catering-customer-flow-b579

NOT for demo: decoration-customer-flow-shell.html