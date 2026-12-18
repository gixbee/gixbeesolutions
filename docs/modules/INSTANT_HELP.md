# Instant Help and Earn Hourly

## Managing services

Open **Super Admin → Service catalogue** with Master Entries access. Choose a category, add a skill name and short description, then activate it. Each category supports up to six active skills. Deactivate a skill to free a slot. The same skill name can be used under different categories.

Each skill has a stable ID. Edit the label to correct wording. For a different task, deactivate the old entry and create a new one so workers do not inherit a qualification they never selected. A category already referenced by a profile, skill or booking keeps its existing name.

## Matching

Earn Hourly saves each professional's choices against the category. Go Live still controls the categories available for work. A worker who offers Fan and Light can receive requests for either or both. A worker who offers only Light cannot accept a request for both. When no eligible worker matches, a wider search retains every required skill.

**Other** is a separate customer option. It clears the selected skills and requires a description. Matching then uses the whole category, subject to the usual availability, distance and offer limits. A category without mapped skills can still be used for Other.

| Operation | Contract |
| --- | --- |
| Read options | `GET /master-entries?type=PRO_SUB_SKILL&isActive=true&category=Electrician` returns the ID, label and description in `value`. |
| Register or edit | `POST /talent/skills` accepts `skillName` and an array of `subSkillIds`. An omitted array preserves the previous mapping. An explicit empty array clears it. |
| Preview | `GET /workers/nearby` accepts comma-separated `subSkillIds` alongside the existing trade and coordinates. |
| Request | `POST /bookings/instant` accepts `skill` and one to six distinct `subSkillIds`, or an empty array with a nonblank `otherIssue`. Older clients that omit both fields keep category-wide matching. |

The server checks submitted IDs against the active category. It records a readable snapshot in the booking description and rechecks the worker's mapped IDs when an offer is accepted. Changes to a skill label do not change its ID or rewrite a past booking.

## Rollout

Run `scripts/instant_skill_mapping.sql` before deploying the Rust API, then update the admin portal and Flutter app. The deployment script and PostgreSQL contract setup both include the migration. Its first run adds the selection columns and updates the default catalogue. Further runs leave admin edits intact.

Existing trade keys `Cleaner` and `Appliance Technician` display as Cleaning and Appliance repair in the app. The migration keeps custom skills, retires superseded factory options and deactivates duplicates and entries beyond the six most recently updated for an overfull category. Review the catalogue after upgrading an installation with custom mappings.

Older profiles stored tasks in free text. Existing professionals should open **Earn Hourly → Edit Services & Skills**, confirm their current skills and save. Until then they can still receive category-wide requests. The server never treats free text as proof that a professional offers a particular skill.

## Earn Hourly admin directory

Open **People → Earn Hourly (Instant Jobs)** with the Earn Hourly staff permission (`workers`). Contact numbers and call links also require **Users** access. Super admins have both permissions. The list and profile use the same restricted response.

Search by part of a name, job type, and either an exact age or an inclusive range. Leave either end of the range blank for a one-sided search. Workers with no verified age appear only when there is no age filter. Filtering by one job type still shows the worker's other jobs and their full count.

Each distinct registered trade counts once, regardless of online state or review status. Sub-skills and bookings do not increase the count. For older registrations without professional skill rows, the directory uses the worker profile's saved trades. It ignores general job-seeker skills.

### Managing customer requests

Open **Earn Hourly (Instant Jobs) → Manage instant jobs**, or select **Earn Hourly (Instant Jobs)** in **Bookings**. Filter by status, enable auto-refresh to monitor the queue, and open a request to see the work, service address, timing, payment, assigned professional and history.

Staff with **Bookings** access can inspect requests and cancel unpaid jobs before work starts, including after arrival. **Earn Hourly** access is also required to inspect worker profiles, search or assign. Contact details require **Users** access. The admin view excludes verification codes and identity documents.

1. Open a requested or accepted job and choose **Assign worker** or **Reassign worker**. Resolve any pending cancellation first.
2. Search by name, trade or skill. Results can include eligible professionals beyond the original notification group. Review skills, preferred locations, live distance, service radius and Aadhaar verification status. Matching uses current availability and service radius. A saved location alone does not establish that a worker can reach the customer.
3. Select a professional, enter the reason and confirm. The server rechecks eligibility and prevents concurrent assignments to the same worker. If another person changed the booking, review the updated job before retrying.

Assignment starts a new travel timer, replaces the verification codes and charges the normal acceptance credits. Reassignment refunds the previous worker's remaining charge. Admin cancellation refunds the assigned worker's remaining charge. Both actions notify the customer and affected workers. Started and paid jobs remain in the existing settlement and dispute workflow.

Apply `scripts/instant_job_dispatch.sql` before updating the API. The deployment script includes this migration. Existing instant bookings start with a snapshot of their current state. Subsequent status and worker changes are recorded automatically, including the staff account and reason for admin actions.

### Verification data and rollout

Deploy `scripts/earn_hourly_directory.sql` after `scripts/instant_skill_mapping.sql`, then release the API and admin portal. The deployment script includes both migrations. The API reads completed years as of the current date in India from `verified_aadhaar_ages`. The restricted runtime role cannot read the underlying birth dates or write verification records.

The current Rust runtime has no active Aadhaar verification provider. Neither a manual worker review, a masked number nor the user's profile DOB supplies verification evidence. The directory shows **Not verified** and no age until an authorized verification source supplies a confirmed record. A verified result with no full date shows **Verified** and no age.

For existing trusted provider results, the database operator can run `psql -X -f scripts/import_aadhaar_verifications.sql` against the intended database with a normalized CSV stream on standard input. Use a restricted import connection with write access to `aadhaar_verifications`. The script requires this exact header and column order.

```csv
user_id,status,verified_at,date_of_birth
```

Use the Gixbee user UUID, the provider's `VERIFIED` status, an ISO timestamp with timezone, and a complete ISO birth date or an empty field. Never supply Aadhaar numbers, OTPs, raw identity documents or unverified profile details. The import validates the format and status, then updates a user only for a newer verification. The operator must authenticate the source before import. The script does not perform a new identity check or change worker approval.
