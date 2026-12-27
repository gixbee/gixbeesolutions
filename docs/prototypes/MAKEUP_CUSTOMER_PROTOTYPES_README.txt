Gixbee Makeup & Beauty Customer — prototype
==========================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-MAKEUP-CUSTOMER-FINALFLOW5.html

Customer flow:

  Search → Studio results → Studio profile (Overview, Photos, Reviews, About Us) → Packages or Individual Services → Detail → Customise Requirement or Initiate Interest

Sample studios in Thiruvalla search:

  Glow Studio, Rose Parlour, Lotus Makeover Studio

Search:

  Location, date
  Looking for: Packages (default) or Individual Services. One choice only.
  Packages: Wedding & Related or Beauty & Grooming, Women or Men, one or more wedding events, then optional package budget
  Individual Services: Women or Men, then select one or more services, optional individual services budget
  Package budget default up to ₹1,50,000, from ₹0 to ₹5,00,000
  Individual services budget default up to ₹50,000, from ₹0 to ₹50,000

Salon menu:

  Opens on the search choice
  Confirm your event date, with Change date
  Packages: Wedding & Related and Beauty & Grooming, level All / Basic / Standard / Premium
  Individual Services: Women and Men, one exact price each, search selections stay selected

Sources:

  makeup-customer-flow-shell.html
  _makeup_catalog.js
  _makeup_customer_app.js

Regenerate:

  python3 docs/prototypes/_gen_makeup_customer_prototypes.py

Build id: MC_BUILD in _makeup_customer_app.js

NOT for demo: makeup-customer-flow-shell.html
