Gixbee Decoration Customer — prototype
=======================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-DECORATION-CUSTOMER-FINALFLOW5.html

Customer flow (mirrors catering customer spine):

  Search (location, date, function type, package budget) → Decorator results
  → Profile → Packages | Individual Services → Detail → Initiate interest

Sources:

  decoration-customer-flow-shell.html
  _decoration_catalog.js
  _decoration_customer_shared.js
  _decoration_customer_app.js

Regenerate:

  python3 docs/prototypes/_gen_decoration_customer_prototypes.py

Build tag: DC_BUILD in _decoration_customer_app.js

Branch: cursor/catering-customer-flow-b579

NOT for demo: decoration-customer-flow-shell.html