# Gixbee for Business — Module Status

> **Module PM:** Jan (`jan-mtg2wjo4`)  
> **Last updated:** 2026-08-30  
> **Shipped truth:** [CURRENT_STATUS.md](../CURRENT_STATUS.md) · **v147 study:** [PROTOTYPE_v147_HIRING_FLOWS.md](../architecture/PROTOTYPE_v147_HIRING_FLOWS.md) · **Direction:** [ADR-008](../architecture/adr/008-v147-profiles-alerts-ux.md)

---

## 1. Scope

**Gixbee for Business** (List My Business / LMB) is the employer/operator vertical: register and manage business units, run Smart Hiring from the employer side, and operate SERVICE / HIRING / RENTAL dashboards.

| Layer | Owned paths |
|---|---|
| **Flutter** | `lib/features/business/`, `lib/features/rentals/` |
| **Repositories** | `business_repository.dart`, `rentals_repository.dart`, `matching_repository.dart` (employer methods) |
| **Backend** | `backend_rust/src/businesses/`, `backend_rust/src/rentals/`, `backend_rust/src/hiring/`, `backend_rust/src/matching/` |

**Out of scope (this module):** Find a Job seeker UX (`lib/features/jobs/`) — owned by Kelly; coordinate only on Smart Hiring ↔ Hire Employee matching contract (salary range, negotiable, taxonomy).

The current Rust API also supports SHOP businesses. See the operator permissions below for the current staff workflows.

See [Business verification](BUSINESS_VERIFICATION.md) for the admin queue, location and category filters, and verification team access.

---

## 2. Screen map

### 2.1 Business (`lib/features/business/`)

| Screen | File | Purpose |
|---|---|---|
| Type picker | `list_business_type_screen.dart` | SERVICE · HIRING · RENTAL · SHOP |
| Shop dashboard | `shop_owner_dashboard.dart` | Shop activity, offers, coupon batches, Coupon Taken, gallery, staff, profile, restoration, enquiries and plans according to role |
| Registration | `list_business_details_screen.dart` | Name, docs, `serviceType` (Hall/Catering/Decor/Photo) |
| Unit dashboard | `business_unit_dashboard.dart` | Per-type hub: calendar (SERVICE), Hire Employee (HIRING), rentals link (RENTAL) |
| **Hire Employee** | `hire_employee_screen.dart` | Smart Hiring form → estimate → Razorpay/credit → `POST /hiring/match/requests` |
| Match review | `hiring_requests_screen.dart` | Interests list + shortlist / reject / hire |
| Classic pipeline | `hiring_pipeline_screen.dart` | Board posts (secondary path) |
| Candidate view | `candidate_profile_screen.dart` | Profile after candidate responds Interested |

### 2.2 Rentals (`lib/features/rentals/`)

| Screen | File | Purpose |
|---|---|---|
| Catalog and store | `rentals_catalog_screen.dart`, `rental_store_screen.dart` | Customer browsing and published store details |
| Item detail | `rental_item_detail_screen.dart` | Time window, quantity, package estimate and reservation |
| My rentals | `my_rentals_screen.dart` | Customer reservations and handover codes |
| Owner dashboard | `owner_rentals_screen.dart` | Equipment or vehicle listings, requests, calendar and business tools |
| Availability | `rental_calendar_screen.dart`, `rental_offline_booking.dart` | Shared inventory, day restrictions, turnaround and counter bookings |
| Item requests | `rental_requests.dart`, `rental_fulfillment_card.dart` | Search, assign, confirm, cancel, dispatch and record returns |

The deployment script and test schema load `scripts/rental_booking_terms.sql`, `scripts/rental_calendar.sql` and `scripts/rental_business_details.sql` in that order. Apply these changes before switching the API and client. Existing registrations with a free-text specialty keep their review path. New equipment and vehicle registrations require matching verification documents.

The calendar uses India time. The API locks the item and checks peak concurrent quantity across online holds and offline bookings, including turnaround time. Each booking keeps the rates agreed at reservation. Metered extras update the return estimate separately from the payment record. Offline bookings never initiate an online payment.

### 2.3 Backend surfaces

| Module | Prefix | Notes |
|---|---|---|
| Businesses | `/businesses` | Register, `/my`, operators, SERVICE offline calendar |
| Rentals | `/rentals` | Catalog, items, reservations, overlap checks |
| Smart Hiring (employer) | `/hiring/match` | `estimate`, `requests`, `interests`, `decision`, guarantee resolve |
| Payments | `/payments/hiring-match/order` | Match fee ₹49–399 (`HIRING_MATCH_FEE`) |

---

## List My Business

Home and Profile open the same dashboard. It reads `GET /businesses/my` and `GET /businesses/my-operator-access` together. When both calls succeed with no owned businesses, pending invitations or active assignments, the dashboard opens **Add Business** directly. A failed lookup shows a refresh prompt. It does not count as an empty result.

**All** opens first and lists **Operator Requests**, **My Businesses** and **Operator Businesses** in that order. Empty sections are hidden. **My Business** is available to owners. **Operator** is available when the user has a pending invitation or active assignment. Its badge counts pending invitations only. **Add Business** stays at the bottom of every tab and opens the same registration flow.

Each business gets one operator card, even when it has several assigned halls. **Calendar** and **Bookings** use the user's current grants. When more than one schedule is available the user chooses the relevant hall or business. The **Operator access** icon in the top bar remains the entry point for the other role-specific tools.

Opening the dashboard, pulling to refresh, resuming the app, reconnecting and receiving a business status update reconcile access with the API. Accepting or declining an invitation reloads the operator list. Removing the final invitation or grant hides **Operator** and returns the user to **All**, or to **Add Business** if no listings remain.

## Operator access

Owners open **Operators** on a business, choose a role, and invite a registered mobile number. Staff can accept or decline under **Operator Requests** on **All** or **Operator**. Sharing an invitation over WhatsApp is optional. The owner can edit a pending or active role, cancel an invitation, or remove access. Staff actions require an active assignment on a verified business.

| Business | Roles | Staff actions |
|---|---|---|
| Service | Operator, Manager, Receptionist | View bookings, block and release days, manage outside bookings where supported |
| Service | Trainer | View the calendar and bookings |
| Shop | Cashier, Manager | Look up, redeem and cancel coupons at the assigned shop. Managers can also create and edit offers and manage batches. |
| Hiring | Operator, Manager | Review openings and redacted applications, shortlist interested Smart Hiring candidates and undo staff shortlists before later stages |
| Rental | Operator, Manager | View stock, calendar and open requests, hide or restore eligible listings, add and manage assigned offline bookings |
| Hall | Hall operator | View assigned enquiries and manage calendar blocks for that hall |

Hall owners assign staff directly from **Hall operators** on an individual hall. Each assignment appears separately in **Operator access**. Removing a business role leaves separate hall assignments intact and vice versa. Remove each applicable assignment to end all access.

Owners retain final hiring decisions, reservation approvals, pricing, hall gallery edits, and billing. Unsupported legacy roles require an owner to select a supported replacement. The Rust API checks current permissions for each request. Reloading a workspace reflects any changed grants.

The database already stores business and hall assignments in `business_operators` and `business_hall_operators`. The updated API should be deployed before the Flutter client. To verify the workflows, run the operator widget tests in `test/` and the ignored Rust `operator` tests against a disposable local database initialized with `backend_rust/tests/setup-database.cjs`.

---

## Ownership transfers

1. On a verified Service, Shop, Rental or Hiring business, the owner opens **More actions → Transfer ownership** and enters the recipient's registered Indian mobile number. The owner checks the displayed recipient and verifies their own phone by OTP. The recipient cannot see unverified requests.
2. The recipient taps the transfer notification. Owners can also open **Ownership transfers** beside **My Businesses**, and first-time users can open it from **Add Business**. They have 24 hours to accept or decline. Acceptance starts a 24-hour hold measured by the database. Ownership stays with the sender.
3. The recipient returns after the hold, refreshes and chooses **Complete transfer** within seven days of accepting. The sender can cancel before completion. The recipient can also cancel after accepting. Expired, declined and cancelled transfers require a new request.

Each business can have one open request. An owner can start three requests per hour. Verification must finish in 30 minutes. Each six-digit code lasts up to five minutes, with five attempts and at most three sends one minute apart. Codes are specific to the transfer and cannot be used to sign in.

Completion checks the recipient's plan, current ownership and verification again. Active bookings, outstanding holds or refunds, unsettled hiring campaigns, inconsistent inventory ownership and conflicts with a recipient's active application can block the handover. If a service business has sent a live quote for the recipient's own event, the recipient must decline it or wait for it to expire. Resolve any conflicts and retry before the transfer expires.

The database transaction moves inventory, active openings and delivered hiring requests, removes business and hall access including invitations, and records the change. Personal balances, account plans, payments and closed hiring records stay with the original accounts. Shop subscriptions stay with the shop. Shop coupons claimed by the new owner cannot be redeemed while they own the shop. Other customers keep their coupons.

## Service business subscriptions

Open **Service plans** from an owned Service business. The listing and owner access continue on every tier. The owner can pay once the business is verified.

| Plan | Price | Active packages | Business photos | Additional operators | Offline and online calendars |
|---|---|---|---|---|---|
| Free | ₹0, no expiry | 3 | 3 | 0 | Locked |
| Starter | ₹199 for 30 days | 8 | 6 | 2 | Included |
| Pro | ₹399 for 30 days | 20 | 12 | 5 | Included |

**Billing and renewal**

- Razorpay capture activates a grant for one verified business. A renewal extends the current expiry by 30 days. A Starter upgrade keeps the expiry and charges the ₹200 difference multiplied by the remaining fraction of a 30-day term, including prepaid renewals, rounded up to the nearest rupee. For example, exactly 15 remaining days cost ₹100.
- A checkout is tied to the current owner, business type, grant and quote. Captures with stale terms enter refund recovery. Replaying a captured payment cannot extend the term twice.
- After expiry the effective tier is Free. Owners can then buy either paid tier. Existing packages and images stay visible. Owners can edit existing records and reduce usage. Adding or reactivating a package and adding a new photo require room on the current plan.

**Counting and access**

- A business shares one allowance across its service categories. Each active catalogue package and each active hall with a saved package uses one slot. Individual items and add-ons are separate. Business photos are distinct gallery, hall cover and hall media URLs. Per-item work samples are separate.
- An invitation reserves an operator seat. Multiple hall assignments for the same account share a seat with the business roster. The owner is excluded. On a downgrade, active accounts take priority, followed by invitations, in assignment order. Excess assignments stay on record with access suspended. Existing role and hall scope checks still apply.
- Calendar changes require an active paid tier. Existing reservations, manual blocks and audit history survive expiry. Customer requests and confirmations still respect the saved blocks. Calendar updates notify the owner and authorized operators after commit.
- **Pricing policies** controls the numeric limits. **Businesses → Service subscriptions** reports plan dates, usage, calendar access and payment history. Shop offers and coupons are outside this plan.

**Rollout**

Apply `scripts/service_subscriptions.sql` after `scripts/shop_subscriptions.sql` and before rolling out the API and clients. The deployment script and contract database use this order. At cutover, unexpired legacy Service Standard and Pro purchases give Pro for their remaining term on the owner's existing service businesses. The migration records imported orders so reruns cannot assign them to new listings.

## Shop subscriptions

The owner opens **Shop plans** from the shop dashboard. Every shop starts on Free. All packages include the listing, photos, gallery and coupon history. Active staff can manage coupons for their assigned shop under a paid plan. The owner manages the plan and team, including disabling and restoring access. Restoring access requires a free seat.

| Package | Price and term | Live general offers | Daily batches | Coupons per batch | Additional operators |
| --- | --- | --- | --- | --- | --- |
| Free | ₹0, no expiry | 1 | Locked | — | 0 |
| Starter | ₹199 for 30 days | 3 | 1 | 20 | 1 |
| Pro | ₹399 for 30 days | Unlimited | 5 | 100 | 5 |

These are the initial limits. **Pricing policies** edits the numeric limits in the shared shop catalogue and records an audit entry. **Businesses → Shop subscriptions** shows usage, payments and coupon activity. Other business categories use their own rules.

- A captured Razorpay payment activates one subscription for the selected shop. An early renewal adds 30 days to the current expiry. A Starter upgrade covers all remaining prepaid time at the difference between the two prices, prorated to the second and rounded up to the next rupee. The expiry stays the same. For example, 15 days remaining costs ₹100. To switch from Pro to Starter, let Pro expire before buying Starter.
- A checkout is tied to the owner, current subscription and quoted terms. A replay cannot grant more time. A conflicting or stale capture enters payment recovery for a refund.
- Daily quotas reset at midnight in India. A batch ends at that boundary or at an earlier selected end time. Repeating yesterday's setup creates a new batch. Ending a batch or cancelling a coupon does not restore a quota. Enquiry packages share the general offer allowance.
- Customers confirm a charge of 2 coupon coins (₹2) per claim. Only a captured top-up credits the dedicated balance. Gixbee checks the available slot and balance in the claim transaction. The customer keeps the original offer terms when the shop edits or pauses sales.
- Cancelling an active paid coupon returns the charged coins once and releases its slot within the batch. Legacy free claims do not generate credits. Resolve any still-valid paid claim held by an incoming owner before completing the shop transfer. Other customers keep their claims.
- On expiry the newest general offer stays live. Excess offers and operator access pause without deleting the records. Active operators have priority over invitations, then earlier assignments have priority. Invitations reserve seats. Renewal restores access within the new limits.
- Apply `scripts/shop_subscriptions.sql` followed by `scripts/shop_coupon_coins.sql` after the existing shop and platform payment migrations, before updating the API and clients. Both the deployment and isolated test scripts include them. Existing paid Shop Standard access converts once to Pro for the remaining term on each existing shop. Google Sheets export is pending a product decision.

The previous owner's login number is removed if used as the business phone. A separate public business number stays in place. Verification documents are detached. Hiring businesses need the new owner's verification details. Other businesses with a detached document return to pending review. The new owner should check contact details and reassign staff.

Deploy `scripts/business_ownership_transfers.sql` before the API and Flutter client. SMS delivery uses the existing MSG91 configuration. Missing credentials prevent a transfer from starting. The test-only OTP is available solely in the Rust test binary with explicit local fixture settings. Run the Rust marketplace contracts against a disposable PostgreSQL database initialized with `backend_rust/tests/setup-database.cjs` and the Flutter tests in `test/business_transfer_screen_test.dart`.

---

## 3. Shipped flows (2026-08-17 baseline)

| Flow | Status | Entry |
|---|---|---|
| Register SERVICE / HIRING / RENTAL unit | Done | Profile → List My Business |
| SERVICE offline calendar | Done | Unit dashboard → add/remove offline days |
| RENTAL owner catalog | Done | Unit dashboard → Owner rentals |
| **Hire Employee** Smart Hiring | Done | VERIFIED HIRING unit → Hire Employee |
| Live candidate estimate | Done | Debounced `GET /hiring/match/estimate` on salary/job type |
| Match fee + hiring credit | Done | Razorpay or credit balance; 24 h collecting window |
| Shortlist / hire pipeline | Done | `hiring_requests_screen` + FCM `hiring_status` |
| Classic Post Job board | Done (secondary) | `hiring_pipeline_screen` / `post_job_screen` |
| Rentals customer reserve | Done | Home intent → Rentals catalog |
| Loop UX copy (Find a Job ↔ Hire Employee) | Done | Cross-links in empty states |

**Gates:** Smart match requires **VERIFIED HIRING** business. Wallet stays OFF; match fee via Razorpay only.

---

## 4. Smoke path (module QA)

Use when Docker stack is up (`http://localhost:3000/health`). Dwight owns execution; this is the canonical checklist.

### 4.1 Business registration

1. Profile → **List My Business** → pick **HIRING** (repeat SERVICE / RENTAL separately).
2. Fill details + upload doc → submit → lands on **My Businesses** dashboard.
3. **SERVICE:** add offline day on calendar → refresh → day shows blocked.
4. **RENTAL** — Choose equipment or vehicles, pin the pickup address and submit verification. After approval, add an item with a rate, confirm it starts inactive, then publish it.

### 4.2 Hire Employee (Smart Hiring)

**Precondition:** VERIFIED HIRING business (admin verification or test seed).

1. Unit dashboard → **Hire Employee**.
2. Enter job type, location, salary, skills → confirm **candidate estimate** updates (debounce ~400 ms).
3. Submit → pay match fee (Razorpay test or hiring credit) → success navigates to requests.
4. **Seeker side** (Kelly path): Job Type + Offers → Interested on matching offer.
5. Employer: **Hiring requests** → see interest → **Shortlist** → **Hire** (or Reject).
6. After 24 h with no hire: guarantee **CREDIT** or **REFUND** choice appears.

### 4.3 Rentals (customer)

1. Home → Rentals intent → catalog loads.
2. Open item → pick dates via `showGxCalendar` → reserve → **My rentals** shows booking.
3. Confirm the pending request from the owner dashboard. Check that a conflicting counter booking exceeding remaining stock fails.
4. For a package booking, verify the customer's pickup code during the booked window. For a vehicle, record the starting odometer and confirm the inspection. Verify the return code and check the final estimate on both sides.
5. Add an offline booking from **Calendar & Bookings**. Verify the customer sees reduced stock without customer or operator details. Cancel before dispatch and verify availability returns.

### 4.4 Negative / edge

| Case | Expected |
|---|---|
| Unverified HIRING unit → Hire Employee | Blocked with verification message |
| Empty job type / salary on estimate | Estimate cleared; no API spam |
| Rental overlap dates | Reserve rejected (backend overlap check) |
| Operator picker search &lt; 3 chars | Empty results (ARCH-002 privacy) |

---

## 5. Open gaps (prioritized)

Sourced from Jim v147 study ([GAPS.md](../architecture/GAPS.md) V147-03–07) + module audit.

### P1 — UX / contract (this module)

| ID | Gap | Owner | Notes |
|---|---|---|---|
| **V147-04** | Prototype `hj1–hj4` wizard vs single scroll `hire_employee_screen`; missing preview (`hj4`) | **Pam** | Same `POST /hiring/match/requests` body — UI split only per ADR-008 |
| **V147-03** | Employer salary **range** + negotiable (`hj3`); API has single `salaryOffered` ceiling | **Oscar** (+ Kelly seeker fields) | Matcher needs range overlap; cross-module contract |
| **V147-07** | Ranked `mc-*` match cards (% match, skill diff) vs flat interest list | **Pam** | P2 polish; backend may expose score later |

### P2 — Ops / polish

| ID | Gap | Owner | Notes |
|---|---|---|---|
| **L18** | Daily price update 8:30 AM (prototype service vendor ops) | **Pam** or defer | Not in Flutter |
| **L7** | Master multi-business hub vs list in `business_unit_dashboard` | **Pam** | Partial — low priority |
| **V147-06** | Shop + flash offers | **N/A** | No SHOP enum — product defer |

### P0 — Ops blockers (not module code)

SMS OTP, Razorpay live keys, eKYC, EC2 deploy — see [CURRENT_STATUS.md](../CURRENT_STATUS.md) P0. Hire Employee payment path is code-complete; blocked on live gateway creds.

### Cross-module (coordinate with Kelly)

| Topic | Rule |
|---|---|
| Smart vs classic hiring | `matching_repository` only for Smart; `hiring_repository` for board — do not merge tables |
| Salary negotiable on seeker | `JobPreference` field缺失 — Kelly + Oscar before matcher change |
| Tab rename (Profiles/Alerts) | Kelly owns Find a Job IA; employer copy already cross-linked |

---

## 6. Backlog (proposed — PM queue)

| Priority | Task | Assignee | Deps |
|---|---|---|---|
| **1** | Split `hire_employee_screen` into `hj1–hj4` routes + preview step; keep existing API payload | Pam | — |
| **2** | API: `salaryMin`/`salaryMax` + `salaryNegotiable` on `HiringRequest`; matcher range overlap | Oscar | Align with Kelly on `JobPreference` |
| **3** | Module smoke checklist execution + report (`GIXBEE_BUSINESS.md` §4) | Dwight | Local stack optional |
| 4 | Ranked match cards on `hiring_requests_screen` (score UI) | Pam | Optional backend score field |
| 5 | SERVICE daily price reminder UI (`l18`) | Pam / defer | Product call |

---

## 7. Coordination

| Agent | When |
|---|---|
| **Kelly** (`kelly-mtg2wmci`) | Salary negotiable, employment type, shared taxonomy — Smart Hiring contract edge only |
| **Pam** | All Flutter in `business/` + `rentals/` |
| **Oscar / Ryan** | `businesses`, `rentals`, `hiring/matching` backend |
| **Dwight** | Module smoke (§4) |
| **Jim / Creed** | ARCH/security escalations via god |
| **god** | Task dispatch, board updates, human creds |

---

## 8. References

| Doc | Role |
|---|---|
| [PROTOTYPE_v147_HIRING_FLOWS.md](../architecture/PROTOTYPE_v147_HIRING_FLOWS.md) | v147 vs shipped gap table (§6.2) |
| [ADR-008](../architecture/adr/008-v147-profiles-alerts-ux.md) | Extend UX on existing Smart Hiring API |
| [ARCHITECTURE.md](../architecture/ARCHITECTURE.md) | System map |
| [GAPS.md](../architecture/GAPS.md) | V147-03–07 register |
