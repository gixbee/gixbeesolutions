Gixbee Rental Customer — prototype
===================================

PRIMARY DEMO:

  docs/prototypes/GIXBEE-RENTAL-CUSTOMER-FINALFLOW5.html

Customer flow (5 steps):

  1 Location — district + Equipment or Car & Traveller
  2 Category — all 6 equipment or 9 vehicle types (owner-aligned picker)
  3 Listings — search + filter chips + grouped cards
  4 Details — terms, buffer, provider link
  5 Request — slot, estimate, contact → pending (owner confirms) → My requests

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