# Find a Job — Module Status

> **Module PM:** Kelly (`kelly-mtg2wmci`)  
> **Last updated:** 2026-12-21<br>
> **Shipped truth:** [CURRENT_STATUS.md](../CURRENT_STATUS.md) · **v147 study:** [PROTOTYPE_v147_HIRING_FLOWS.md](../architecture/PROTOTYPE_v147_HIRING_FLOWS.md) · **Direction:** [ADR-008](../architecture/adr/008-v147-profiles-alerts-ux.md)

---

## 1. Scope

**Find a Job** is the seeker/talent vertical: browse the classic job board, manage Smart Hiring career profiles (Job Types), receive and respond to match offers, and track applications.

| Layer | Owned paths |
|---|---|
| **Flutter** | `lib/features/jobs/` |
| **Repositories** | `matching_repository.dart` (Smart Hiring), `hiring_repository.dart` (classic board), `talent_repository.dart` (seeker profile + Register Pro) |
| **Backend** | `backend_rust/src/hiring/` (board), `backend_rust/src/matching/`, `backend_rust/src/hiring_catalogue/`, `backend_rust/src/talent/` |

**Out of scope (this module):** Employer Hire Employee UX (`lib/features/business/`) — owned by Jan; coordinate only on Smart Hiring ↔ Hire Employee matching contract (salary range, negotiable, shared taxonomy).

**Two parallel pipelines (intentional):**

| Path | Flutter | API | Prototype analogue |
|---|---|---|---|
| **Smart Hiring** | Job Types → Offers → Interested | `/hiring/match/*` | Profiles → Alerts → Status |
| **Classic board** | Jobs → Interested → Applications | `/hiring/jobs/matched`, `/hiring/my-applications` | Job board |

Do not merge DB tables or repositories across paths ([PROTOTYPE §8](../architecture/PROTOTYPE_v147_HIRING_FLOWS.md)).

---

### Find a Job in the admin portal

Open **Find a Job** to search job seekers for recruitment, including opportunities without a posting. Grant operators the `job-seekers` page in **Staff**. Viewing a phone number or using the call link also requires **Users** access. The directory does not send messages or start calls automatically.

1. Enter any combination of name, age range, date of birth, gender and disability status. Age uses the date in India. A missing or undisclosed disability status matches neither Yes nor No.
2. Select a state, then optionally a district and city from the hiring location master. Click **Search**. The search checks every ranked location in every saved career profile. Legacy profiles with only a text label can be viewed but cannot be matched to a master location without an ID.
3. Each person appears once. The list shows up to five distinct preferred locations, with matches first. **View profile** opens all their career profiles and their individual locations, including paused profiles. Removing the last profile removes the candidate from the directory.

The API reads `users` and `job_preferences` directly. It requires neither a current hiring request nor a paid plan. Apply `scripts/job_seeker_directory.sql` after the hiring schema and before the API and admin portal release. The deployment script includes this step. No candidate import is needed.

The admin portal sends filters and pagination in the JSON body of `POST /admin-user-list/job-seekers/search`. The location picker uses `GET /admin-user-list/job-seekers/locations` with optional `stateId` and `districtId`. The profile dialog uses `GET /admin-user-list/job-seekers/{userId}`.

### Availability by job profile

In **Find a Job → Profile**, use **Available for Work** on each card. Turning off Painter stops new Painter matches, invitations and reminders while Electrician can stay on. Answered offers and applications remain in the candidate’s history.

The app sends `matchingPaused` to `PATCH /hiring/match/preferences/{id}`. Pausing keeps the saved profile and its slot. Each profile still needs completed matching details and valid plan access where applicable. The Jobs tab and employer matching use the enabled profiles. Queued alerts recheck availability before delivery. Older clients attempting account-wide changes receive HTTP 409 and instructions to use the individual cards.

Apply `scripts/job_profile_availability.sql` with the API release. It converts previous account-wide opt-outs into paused profiles. Replaying the migration preserves later individual choices. The deployment script includes this step.

### Same company offer restriction

In **Master data → Operational settings**, open **Same Company Offer Restriction Period**. New installations start with the rule enabled for one calendar month. Enter a whole number from 1 to 3650 and choose Days, Months or Years. Changes are audited. Disabling the setting stops new restrictions and leaves existing deadlines in place.

The API pairs the candidate account with the hiring business ID. All profiles and job positions for that pair share the same window. Different businesses remain independent even when their owners or names match.

- Expressing interest or accepting an invitation starts the window. Shortlisting, selection and rejection also start windows. On the job board, Interview is the shortlist decision. Not Interested and declining an offer count as rejections.
- Saving, viewing, withdrawing, declining contact and replaying a recorded decision do not start a window. Candidates and employers can still manage submitted applications, chat and respond to contact requests.
- The window starts at the recorded action time. Calendar arithmetic uses Asia/Kolkata and clamps to the final day of shorter months. A later action can extend a window. A shorter setting cannot shorten an existing window. Eligibility resumes at the exact expiry if the job is still open and the profile still matches.
- The server checks the rule when estimating a candidate pool, sending invitations, listing and opening offers, delivering alerts and accepting new responses. A second simultaneous submission for another position at that business cannot bypass the first one.
- If a candidate misses a live update, reconnecting refreshes both the offers and the notification inbox. Trying to bookmark an unavailable offer also refreshes the list. A temporary network failure leaves the offer in place for retry.

Apply `scripts/hiring_offer_restrictions.sql` after `scripts/job_board_applications.sql` and before starting the new API and workers. The deployment and contract-test scripts include this step. The migration preserves the configured value on reruns and leaves earlier applications unchanged. Only actions recorded after rollout create restrictions.

### Candidate count in Hire Employee

**Location & Pay** shows how many distinct people currently have an eligible profile. The same profile must satisfy the position, pay, location and other applicable requirements together. Two qualifying profiles for one person count once. The employer's own account and paused profiles are excluded.

The estimate and invitation batches use the same eligibility checks. Regular academic qualifications can meet the minimum through the catalogue rank. A requested professional credential or internship course must match exactly. Minimum marks and course status apply to the candidate's qualifying profile. Skills and languages affect invitation order.

Changing the requirements refreshes the count. Use **Refresh candidate count** to recheck availability without editing the form. **Retry** appears when the estimate fails. The number can change before publication as candidates edit or pause their profiles.

### Candidate work preferences and employer work arrangements

In the admin hiring catalogue, open or create a position and set **Work Mode Visibility**. The API exposes `hiring_positions.is_work_mode_applicable` as `isWorkModeApplicable`. Position creation and editing also accept the snake case key. The switch defaults to on. The initial migration and bundled catalogue turn it off for Driver and Delivery Executive roles and their listed variants. Later migrations and catalogue imports preserve admin choices.

When off, Find a Job, Hire Employee and Post a Job hide the arrangement controls and omit both mode fields on submission. A physical location is still required. Matching skips the mode comparison in both directions, including estimates and invitations. An old Remote selection cannot bypass distance checks. Schedules, driving preferences and other requirements remain independent.

If an existing Remote-only posting has no workplace, use **Add job location** on the open request or in Recommended Candidates. Candidates can update their preferred locations through Job Profiles → Edit. Paid orders keep the server-validated rule from checkout for payment processing. Matching always uses the current position setting.

When on, choose **Work Preferences** under **Location & pay expectations** in Find a Job. Onsite, Hybrid and Remote can be toggled independently. New profiles start with Onsite selected. A candidate must choose at least one option before continuing. Remote alone needs no workplace, and any selection that includes Onsite or Hybrid needs at least one preferred location.

Profile creation and editing use `seekerDetails.workModes`, for example `["ONSITE","HYBRID"]`. The review and details screens show all selected preferences. The API keeps `seekerDetails.workMode` in sync with the first selected mode for older apps. An older client editing unrelated fields can send the unchanged scalar without losing other choices.

Hire Employee and Post a Job both accept one to three distinct `workModes` from `ONSITE`, `HYBRID` and `REMOTE`. The employer selects the arrangements offered, and each candidate profile has its own `seekerDetails.workModes`. A profile must share at least one arrangement and at least one schedule with the job. A shared Remote option bypasses the distance check for that pair. When the only shared options involve the workplace, the usual location rules apply.

| Opening | Where to edit | API |
|---|---|---|
| Smart Hiring request | Open request → Edit work arrangement | `PATCH /hiring/match/requests/{id}` |
| Job board posting | Recommended Candidates → Edit work arrangement | `PATCH /hiring/jobs/{id}/work-modes` |

Both APIs accept a body such as `{"workModes":["ONSITE","REMOTE"]}`. When adding Onsite or Hybrid without an existing workplace, the editor also supplies the selected `locationId` and `location` label. Estimates accept the same codes as a comma-separated `workModes` query parameter. Changes preserve the existing schedules, charges, deadlines and answered applications. Pending offers are checked against the updated requirements.

Apply `scripts/azure_hiring_migrations.sql` before deploying the updated API, then release the clients. For positions with Work Mode enabled, legacy job postings use their stored `workMode`, with Onsite as the original default. The API mirrors the first selection for older clients. Older candidate profiles can use their own single saved mode. For records without `seekerDetails`, the API resolves the account's `preferredWorkMode` only when it applies to the role and cannot come from a different active profile. A profile with no recorded preference must choose an arrangement to qualify for positions with Work Mode enabled.

### Work schedules

Find a Job and Hire Employee use the same shift cards. A new selection must contain one to three distinct codes from `DAY`, `SHIFT` and `NIGHT`. The candidate profile and job must share at least one shift to pass this part of matching. Each profile is evaluated separately. A candidate with Day selected for Painter and Night selected for Electrician will only match Painter listings that include Day.

| Record | Field on creation | Where to edit | API for changes |
|---|---|---|---|
| Candidate profile | `seekerDetails.workSchedules` | Job Profiles → Edit | `PATCH /hiring/match/preferences/{id}` |
| Smart Hiring request | `hiringTerms.workSchedules` | Open request → Edit work schedule | `PATCH /hiring/match/requests/{id}` |
| Job board posting | `workSchedules` | Recommended Candidates → Edit work schedule | `PATCH /hiring/jobs/{id}/schedules` |

Both employer edits accept a body such as `{"workSchedules":["DAY","NIGHT"]}`. The original `PATCH /hiring/jobs/{id}` closes the posting. Schedule changes recheck pending offers, keep answered applications and preserve the deadline, charges and invitation rounds. After the last round, editing a request sends no new invitations.

Apply `scripts/azure_hiring_migrations.sql` before updating the Rust API, then release the clients. The API reads the older `workSchedule` field when the array is missing and mirrors the first selected shift for older clients. Legacy records without a preference remain unrestricted. The editor represents this as all three shifts selected.

### Managing sectors, positions and skills

Staff with **Master entries** permission can open **Master data → Hiring catalogue** in the admin portal.

1. Add a sector and select it. Add a job position and choose one or more sectors. The server assigns stable IDs.
2. Select the position. Add a skill or link an existing skill. Choose whether it appears in the suggested list or under more skills.
3. To remove a skill from this position only, unlink it. Deactivating the skill itself hides it from all linked positions. Renames apply to every linked position.

Find a Job and Hire Employee load the same active catalogue. Each form checks for changes when opened, when the app resumes and every 15 minutes while open. A position shared between sectors remains available in its other active sectors when one sector is disabled. The classic job board also validates the selected sector, position and skills when posting.

For rollout, apply `scripts/azure_hiring_migrations.sql` before the Rust API, then release the admin portal and Flutter client. The script protects new links with foreign keys and leaves any historical orphaned rows untouched. The admin client sends the position and skill together when creating a skill. Routine edits require no import or release.

## 2. Screen map

### 2.1 Module shell (`find_job_module.dart`)

| Tab | Screen | File |
|---|---|---|
| 0 Jobs | Matches for all enabled profiles or one selected position | `job_alerts_screen.dart` |
| 1 Applications | Today's submissions and previous submissions, with inclusive date filters | `application_tracker_screen.dart` |
| 2 Profile | Career profiles and availability | `job_types_screen.dart` |

The bell opens existing invitations and Smart Hiring offers. The profile wizard guides new seekers through setup. Application links can open the relevant company details directly.

**Job board rules**

- The app requests `GET /hiring/jobs/matched?profilesOnly=true`. Optional `profileId` and `savedOnly` filters apply before pagination. Paused profiles show zero matches. A posting appears once in All Profiles and expires exactly 24 hours after creation.
- Interested submits the matching `profileId` and an optional `shareContact` boolean. The API stores a snapshot of that position and its work details. Only the employer who received that submission can read the candidate's phone number, and only with explicit consent. Older applications default to private. Withdrawal clears the share.
- Not Interested accepts an empty object or one reason. The dismissal applies only to the current candidate. Cancelling the sheet sends nothing.
- Recent uses the device's current day. Old covers prior days. The API excludes applications three calendar months after submission in UTC, clamping to the last day of shorter months. The hiring scheduler deletes expired records in batches of 500.
- Apply `scripts/job_board_applications.sql` after `scripts/job_profile_availability.sql` before deploying the API. The test schema and deployment script include both migrations.

### 2.2 Other screens (`lib/features/jobs/`)

| Screen | File | Purpose |
|---|---|---|
| Seeker wizard | `seeker_profile_wizard.dart` | Classic `TalentProfile` (roles, salary, location) |
| Talent profile | `talent_profile_screen.dart` | View/edit seeker resume path |
| Register Pro | `register_pro_screen.dart` | Pro onboarding + Aadhaar eKYC |
| Post job (secondary) | `post_job_screen.dart` | Classic employer board from seeker module |
| Pro skills | `pro_skill_taxonomy.dart`, `pro_skill_provider.dart` | Skill taxonomy helpers |
| Legacy / adjacent | `offers_screen.dart`, `my_bookings_screen.dart`, `booking_detail_screen.dart` | Non–Smart Hiring or shared booking chrome |

### 2.3 Backend surfaces

| Module | Prefix | Role |
|---|---|---|
| Smart Hiring (seeker) | `/hiring/match/preferences` | Job Types CRUD (maps to `JobPreference`) |
| Smart Hiring (seeker) | `/hiring/match/offers`, `.../respond` | Alerts + Interested gate |
| Smart Hiring (payments) | `/payments/extra-job-type/order` | ₹50/mo 3rd+ slot (`EXTRA_JOB_TYPE_FEE`) |
| Classic board | `/hiring/jobs`, `/hiring/my-applications` | Matches, feedback and applications |
| Talent | `/talent/profile`, `/talent/aadhaar/*` | Seeker profile + Register Pro eKYC |

**Entity mapping (v147 → shipped):** prototype career profile = `JobPreference`; alert = `HiringInterest` + FCM `hiring_offer`; Interested = `respond(INTERESTED)`.

---

## 3. Module flows

| Flow | Status | Entry |
|---|---|---|
| Module shell (3 tabs) | Done | Home intent → Find a Job |
| Job Types CRUD (2 free, 3rd+ ₹50 Razorpay) | Done | Profile tab |
| Smart offers + Interested / Not Interested | Done | Bell → Offers |
| Employer decision filters (Pending/Shortlisted/Rejected/Hired) | Done | Offers filters |
| FCM `hiring_offer` / `hiring_status` | Done | Push → Offers |
| Classic board browse + apply | Done | Tab Jobs |
| Application tracker (classic) | Done | Applications tab |
| Seeker first-run wizard | Done | Gate on module open |
| Loop UX copy (↔ Hire Employee) | Done | Empty states cross-link |
| Register Pro + Aadhaar OTP sheet | Done (code) | Blocked on EC2 Surepass creds |
| Individual availability and profile strength | Implemented | Job Profiles cards |

**Gates:** Smart match requires seeker `JobPreference` rows; employers need VERIFIED HIRING business (Jan path). Wallet stays OFF.

---

## 4. Smoke path (module QA)

Use when Docker stack is up (`http://localhost:3000/health`). Dwight owns execution; this is the canonical checklist.

### 4.1 Talent profile + wizard

1. Fresh seeker account → open **Find a Job** → seeker wizard prompts if `TalentProfile` empty.
2. Complete wizard (roles, salary, location) → profile saved via `talent_repository`.
3. **Register Pro** (optional): Aadhaar OTP flow — requires Surepass keys on backend.

### 4.2 Smart Hiring loop (primary)

**Precondition:** VERIFIED HIRING employer has posted via Hire Employee (Jan path §4.2).

1. In **Profile**, create a preference (job type name, skills, expected salary, location) → appears in list.
2. Attempt 3rd profile → Razorpay ₹50 flow (or skip if test env gates payment).
3. Open the bell. A matching offer appears (or seed via employer match run) → tap **Interested**.
4. Confirm status filter updates; FCM `hiring_status` on employer shortlist/hire (device optional).
5. **Privacy:** before Interested, employer sees limited offer data only.

### 4.3 Jobs and Applications

1. Create two profiles. Check both filters and All Profiles. Pause one profile and verify its matches disappear.
2. Save a listing, open the bookmark filter and confirm listings expire after 24 hours.
3. Cancel a dismissal, then submit one with no reason. Sign in as a different matching candidate and confirm the listing remains visible.
4. Submit interest once without phone sharing and once on another job with sharing enabled. Verify the employer sees the selected profile and can call only on the second application.
5. Check Recent, Old, the date range and Clear Filter. Open Company Details, confirm contact numbers are hidden, and test withdrawal.

### 4.4 Negative / edge

| Case | Expected |
|---|---|
| No Job Types → Offers empty | Empty state links to Profile |
| Delete Job Type within 7-day lock | Blocked with message |
| Job Type name edit after create | Immutable (FRD) |
| Respond Not Interested | Offer removed from active list |
| ARCH-009 Aadhaar generate-otp burst | Global 120/min only — no per-route throttle |

### 4.5 Cross-module handoff (with Jan)

Employer **Hire Employee** → seeker **Offers** Interested → employer **Hiring requests** shortlist/hire. Full E2E needs both modules + payment path.

---

## 5. Open gaps (prioritized)

Sourced from Jim v147 study ([GAPS.md](../architecture/GAPS.md) V147-01–07) + module audit.

### P1 — UX / IA (this module)

| ID | Gap | Owner | Notes |
|---|---|---|---|
| **V147-01** | Tab IA: prototype Profiles/Alerts/Status vs shipped Jobs/Offers/Job Types; **Jobs tab is classic board, not alerts** | **Pam** | ADR-008 phase 1: rename Board / Alerts / Profiles — no API change |
| **V147-02** | No FT/PT/Intern/Contract or shared category catalog (prototype `cat` vs free-text Job Type name) | **Pam** + **Oscar** | Taxonomy picker UI + `employmentType` on `JobPreference` |
| **V147-03** | Salary negotiable toggle (seeker) — no API field on `JobPreference` | **Oscar** (+ Jan employer range) | Matcher cannot widen salary rule until contract extended |
| **V147-05** | Prototype ₹299 unlimited profiles vs shipped ₹50/extra slot | **god** (product) | Money model ADR-001/006 review before change |

### P2 — Polish

| ID | Gap | Owner | Notes |
|---|---|---|---|
| — | No dedicated status timeline (`status-detail`) | **Pam** | Offers filters partial substitute |
| — | Unified Settings/edit screen | **Pam** | Inline edit on Job Types today |
| **V147-07** | Ranked match % on seeker offer cards | **Pam** | Employer side in Jan module; optional backend score |

### P0 — Ops blockers (not module code)

SMS OTP, Razorpay live keys, eKYC, EC2 deploy — see [CURRENT_STATUS.md](../CURRENT_STATUS.md) P0. Extra Job Type fee and match responses are code-complete; blocked on live gateway creds.

### Cross-module (coordinate with Jan + Oscar)

| Topic | Rule |
|---|---|
| Salary range on employer post | Jan task `task-gixbee-biz-salary-range` (Oscar): `salaryMin`/`salaryMax`/`salaryNegotiable` on `HiringRequest` |
| **Seeker fields (same PR)** | Kelly spec for `JobPreference`: `salaryNegotiable boolean` (default false); keep `expectedSalary` as seeker ask. Matcher: overlap when `expectedSalary <= salaryMax` AND (`salaryNegotiable` OR `expectedSalary >= salaryMin`). |
| Employment type + taxonomy | `employmentType` enum `FT\|PT\|INTERN\|CONTRACT` on `JobPreference` + `HiringRequest`; hard-filter in matcher when both set (V147-02) |
| Tab rename | Seeker IA owned here; employer copy already cross-linked (2026-08-17) |

### ARCH items touching this module

| ID | Notes | Owner |
|---|---|---|
| ARCH-009 | Aadhaar `generate-otp` — global throttle only | Oscar |
| ARCH-003/006 | Payment gateway parse / wallet orphan — tangential to Job Type Razorpay | Pam |

---

## 6. Backlog (queued — god accepted 2026-08-30)

| Task ID | Priority | Work | Assignee | Status |
|---|---|---|---|---|
| `task-find-job-v147-ia` | **1** | V147-01: Rename tabs Board / Alerts / Profiles / Apps + empty states (ADR-008 phase 1) | Pam | doing |
| `task-find-job-v147-taxonomy` | **2** | V147-02: `employmentType` + category catalog; bundle `salaryNegotiable` with Oscar salary-range PR | Oscar + Pam | doing |
| `task-find-job-smoke` | **3** | Module smoke per §4 | Dwight | doing |

**Deferred:** Profiles home cards (Pam, after #1); V147-05 monetization (god / ADR-001/006).

---

## 7. Coordination

| Agent | When |
|---|---|
| **Jan** (`jan-mtg2wjo4`) | Salary range, negotiable flags, shared taxonomy — Smart Hiring contract edge only |
| **Pam** | All Flutter in `lib/features/jobs/` |
| **Oscar / Ryan** | `hiring/matching`, `talent` backend |
| **Dwight** | Module smoke (§4) |
| **Jim / Creed** | ARCH/security escalations via god |
| **god** | Task dispatch, board updates, V147-05 product call, human creds |

---

## 8. References

| Doc | Role |
|---|---|
| [PROTOTYPE_v147_HIRING_FLOWS.md](../architecture/PROTOTYPE_v147_HIRING_FLOWS.md) | v147 vs shipped gap table (§6.1) |
| [ADR-008](../architecture/adr/008-v147-profiles-alerts-ux.md) | Profiles + Alerts UX on existing API |
| [GIXBEE_BUSINESS.md](./GIXBEE_BUSINESS.md) | Employer mirror module (Hire Employee smoke §4.2) |
| [ARCHITECTURE.md](../architecture/ARCHITECTURE.md) | System map |
| [GAPS.md](../architecture/GAPS.md) | V147-01–07 register |
