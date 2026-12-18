# User Journey Tracking

Open **Settings → User Journey Tracking** in the admin portal. Super admins and staff with the `user-journeys` page permission can view individual timelines, view aggregated metrics, and change settings. Grant this permission only to staff who need access to user-level analytics.

## Deployment and configuration

1. Apply `scripts/user_journeys.sql` before starting the updated Rust API. The standard deployment script and isolated contract schema include it. Reapplying the migration preserves saved settings.
2. Ship the admin portal and the instrumented Flutter client. Older clients have no journey hooks. The first installation enables all five modules and all 50 events, with 30 minutes of inactivity and 90 days of retention. Review the defaults and the app's privacy notice before rolling out tracking.
3. Use **Settings** to update individual events, modules, the master switch, inactivity (1–10,080 minutes) or retention (1–365 days, longer than the threshold). **Save Settings** persists them. **Reset to Default** restores the initial switches and durations. Shortening retention can permanently remove older history.

The API checks the switches on every ingestion. The client checks configuration on demand, caches it for one minute, and invalidates it on resume. Enabling a previously disabled event takes effect at the next client refresh. Disabled events are absent from the timeline, so disabling a completion event can leave a journey incomplete. No historical activity is reconstructed.

## Reading the reports

Reports select journeys by **start date**, using calendar days in India. The overview, charts, logs and aggregate CSV use the same cohort. A visit is an `entered` event, including repeat visits to a continuing journey. A journey starts with the first enabled event and remains open through inactivity or a failed attempt. Each module can have one unfinished journey per account or anonymous identity. A completed journey stays closed.

| Module | Completion evidence |
| --- | --- |
| List My Business | Registration submitted successfully for review. Later verification approval is a separate process. |
| Instant Help | User confirms the skill selection and proceeds. |
| Earn Hourly | Worker skill registration succeeds. |
| Hire Service | The candidate search succeeds, including a search with zero results. |
| Find a Job | A new profile is saved successfully, including confirmed paid creation. |

The business flow records separate verification pages only when shown. A combined registration form may upload documents before submitting details. Smart Hiring uses the employer's own request and checks the committed first matching batch every 30 seconds, even after the client closes. A search that reaches its deadline without running a batch is reported as failed. Manual search outcomes come from the candidate API response.

- **In progress** means an unfinished journey with recent activity. **Inactive** means its last touchpoint is at least the configured threshold old. Returning users can resume either. No exit event is guessed.
- **Current step** is the last observed touchpoint, including views and edits. **Last completed step** is the most recent successful milestone. A failed attempt preserves the previous milestone. The timeline retains failed attempts even after a successful retry.
- **Incomplete** combines in-progress and inactive journeys. Failures appear separately. Overall completion and drop-off rates use completed and inactive journeys respectively, divided by journeys started.
- Step reach counts each journey once. Conversion is the share that advanced to a later successful step or milestone, or completed. Step drop-off is the share currently inactive at that step. These two percentages need not add up to 100%.
- User counts deduplicate signed-in users and unclaimed guest identities. One person with multiple unrelated guest devices can be counted more than once.

## Privacy and reliability

The app sends predefined event names, timestamps, random event, session and journey IDs, coarse platform and device classes, and relevant catalog or request identifiers. Never pass free text, contact information, form values, coordinates, uploaded content, payment details, or exception messages as selections. Account IDs come from authentication. The portal joins names for authorized staff on read. CSV export contains module aggregates only.

A separate random anonymous secret can associate guest history with the signed-in account. Only its hash is stored on the server. Session and journey IDs alone cannot claim another person's activity. Sign-out clears pending events and rotates the session. The client uses a bounded in-memory retry queue and a separate HTTP client. Closing the app before delivery or a prolonged outage can lose unsent events. A missing event is not proof of a user decision.

Reports hide records outside retention immediately. Background cleanup deletes expired journeys in batches with their events, based on last activity. Deleting the associated user also deletes their history. No historic contacts or device fingerprints are stored in journey tables.

## API surface

| Audience | Endpoints |
| --- | --- |
| Client | `GET /journeys/config`, `POST /journeys/anonymous`, authenticated `POST /journeys/events` and `POST /journeys/claim` |
| Settings | `GET` and `PUT /admin/journeys/config`, `POST /admin/journeys/reset` |
| Reports | `GET /admin/journeys/analytics?days=30`, `GET /admin/journeys/logs?days=30&module=find_job&status=INACTIVE&page=1&limit=20`, `GET /admin/journeys/logs/{id}` |

The event catalog lives in `backend_rust/src/journeys/catalog.rs`. New steps require a stable catalog key and a corresponding Flutter hook. Existing switches require no release. Use the isolated database contract suite in `backend_rust/src/marketplace_tests/journeys.rs` to exercise all modules and the recovery, permission and retention boundaries.
