Gixbee Makeup & Beauty Customer — prototype
==========================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-MAKEUP-CUSTOMER-FINALFLOW5.html

Customer flow:

  Search → Salon results → Salon profile → Packages (default) | Individual Services → Detail → Interest

Search:

  Location, date
  Wedding & Related or Beauty & Grooming
  Women or Men
  Package budget (optional, total ₹). Default up to ₹1,50,000, from ₹0 to ₹5,00,000
  Wedding event, when Wedding & Related is selected

Salon menu:

  Packages open first
  Wedding & Related and Beauty & Grooming
  Package level: All, Basic, Standard, Premium
  Individual Services: Women and Men, one exact price each

Sources:

  makeup-customer-flow-shell.html
  _makeup_catalog.js
  _makeup_customer_app.js

Regenerate:

  python3 docs/prototypes/_gen_makeup_customer_prototypes.py

Build id: MC_BUILD in _makeup_customer_app.js

NOT for demo: makeup-customer-flow-shell.html
