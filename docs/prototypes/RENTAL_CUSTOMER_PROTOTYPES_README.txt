Gixbee Rental Customer — prototype
===================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-RENTAL-CUSTOMER-FINALFLOW5.html

Customer flow:

  Search (track, district, query) → Rental providers → Shop profile → Item detail
  → Book (slot, pricing mode / vehicle package, live estimate & availability)
  → Send request (pending) → My requests

Uses the same localStorage key as the owner demo (gixbee_rental_v6): bookings from
the customer file appear in the owner Item Requests queue.

Sources:

  rental-customer-flow-shell.html
  _rental_core.js (+ master catalog JS)
  _rental_customer_shared.js
  _rental_customer_app.js

Regenerate:

  python3 docs/prototypes/_gen_rental_customer_prototypes.py

NOT for demo: rental-customer-flow-shell.html

Build tag: RC_BUILD in _rental_customer_app.js