Gixbee Decoration Owner — prototype
=====================================

PRIMARY DEMO (download & open offline):

  docs/prototypes/GIXBEE-DECORATION-OWNER-FINALFLOW5.html
  docs/prototypes/DOWNLOAD-gixbee-decoration-owner.html

Branch with this file: cursor/catering-customer-flow-b579 (also cursor/decoration-owner-lmb-b579)

Flow:

  List My Business → Decor Mart → Dashboard (same layout & flows as catering owner)
  Service areas, calendar/bookings, gallery, booking requests, operators, deleted business, profile
  Packages & Individual Services (hub)
  5-step package wizard (category → details → items → Basic/Standard/Premium amounts → preview)
  Individual service wizard (4 steps): category → one-page details (description,
  3 photos, price + discount) → preview → publish
  Regenerate before sharing: python3 docs/prototypes/_gen_decoration_prototypes.py
  Verify build on hub screen: "Prototype build: decoration-owner-…"
  Enquiries, Calendar, Gallery, Profile (stubs)

Catalogue:

  python3 docs/prototypes/_gen_decoration_catalog.py
  python3 docs/prototypes/_gen_decoration_prototypes.py

Sources:

  decoration-owner-flow-shell.html
  _decoration_catalog.js
  _decoration_package_hub.js
  _decoration_individual_hub.js
  _decoration_owner_app.js

Spec: Gixbee_Decoration_Owner_Flow_Developer_Specification.docx

Build tag: DECORATION_OWNER_BUILD in _decoration_owner_app.js