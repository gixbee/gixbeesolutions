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
| Register or edit | `POST /talent/pro-registration` saves the full application, including `professionalSkills`. Each job has a unique trade `name`, `subSkillIds`, a whole-rupee `hourlyRate` from ₹100 to ₹500 and up to five optional `documentIds`. Only a category without mapped skills accepts an empty skill list. |
| Preview | `GET /workers/nearby` accepts comma-separated `subSkillIds` alongside the existing trade and coordinates. |
| Request | `POST /bookings/instant` accepts `skill` and one to six distinct `subSkillIds`, or an empty array with a nonblank `otherIssue`. Older clients that omit both fields keep category-wide matching. |

The server checks submitted IDs against the active category. It records a readable snapshot in the booking description and rechecks the worker's mapped IDs when an offer is accepted. Changes to a skill label do not change its ID or rewrite a past booking.

## Pro registration and review

Use `GET /talent/pro-registration` to load the current professional profile and any legacy jobs. Submit the complete job list with `fullName`, `location`, `identityType`, the applicable `identityDocumentId` and the current `revision` when editing. Both `photoUrl` and **About You** (`bio`, up to 250 characters) are optional. Omitted or blank descriptions are saved as an empty string.

Omitting a previously saved job removes it. New jobs and changes to skills or supporting documents enter review. Changing the shared name or identity proof requires fresh review. Existing bookings, credits and legacy certificates are preserved.

For a rate-only edit to an approved job, **Update Job** sends `PATCH /talent/pro-registration/jobs/{jobId}/rate` with only `hourlyRate` (₹100–₹500 in whole rupees) and the current application `revision`. Only the job owner can change the rate. Use the returned revision for the next edit. For approved jobs that predate application records, the revision is null. On a revision conflict, reload the application before editing again.

The change takes effect immediately and preserves approval, documents, activation and administrative restrictions. The same approval rule applies when an older client submits the full application. Worker listings and details expose `hourlyRates` keyed by visible approved trade name. Use that trade's price for a service request. The single `hourly_rate` on an unfiltered directory result is a legacy summary.

Upload proof using the multipart field `file` at `POST /talent/pro-documents`. The response contains a private `id`. Use the returned UUID for identity or supporting documents. PDF, JPEG, PNG and WebP files up to 5 MB are accepted. Unsubmitted uploads expire after 24 hours. Owners can fetch their own documents at `GET /talent/pro-documents/{id}`. Staff with **Verifications** access can fetch only submitted documents.

PAN, driving licence and voter ID submissions require an uploaded document. Aadhaar applicants can use a previously verified Aadhaar record or upload a masked copy for manual review. A professional approval never creates an automated identity verification.

In **Operations → Verifications**, open **Review application**. Filters show applications containing a matching job, so a partially approved professional can appear in more than one filter. Each decision at `PATCH /workers/admin/{userId}/verification` includes the latest application `revision`. Refresh after a decision or a revision conflict. Use `jobId` for an individual decision. A document request needs a note explaining what to supply.

| Action | Effect |
| --- | --- |
| Approve | Makes the job available to switch on. The professional controls activation. |
| Request documents | Disables the job and shows the review note on its card. |
| Reject | Disables the job and shows the rejection note if supplied. |
| Approve All | Approves pending jobs only. |
| Reject All | Rejects all remaining jobs after confirmation. Reversing an earlier decision requires `confirmOverride: true`. |

**Edit & Resubmit Documents** posts the application's current revision and a single job's fields to `/talent/pro-registration/jobs/{jobId}/resubmit`. Include a newly uploaded supporting file. This moves that job from `DOCUMENTS_REQUIRED` to `PENDING`. It cannot receive offers until approved and switched on again.

The dashboard exposes each job's `status`, `reviewNote` and independent `active` flag in `serviceJobs`. With at least one approval, the professional can manage services on **Go Live**. With no approvals, the review screen still allows document corrections. Send the selected approved trade names to `PATCH /workers/me/active-skills`. An empty selection on a job-level application takes the worker offline. Going live also requires the usual location, language, credit and account checks. Workers without an application record retain legacy activation behaviour.

## Temporarily restricting a worker's jobs

In **People → Earn Hourly (Instant Jobs) → Filter Workers**, choose a **Worker Status** and select **Search**. **All** is the default. **Normal** requires at least one approved job and no disabled jobs. **Disabled** finds workers with one or more jobs switched off by an admin. A **Job type** filter limits the worker list, but the status badge always covers all current jobs. For example, a worker with Electrician enabled and Driver disabled appears under **Electrician** and **Disabled** with **Some Jobs Disabled**.

The directory accepts `workerStatus=all`, `normal` or `disabled` alongside the name, job type and age filters. Omitting it means **All**. Verified legacy trade lists count as approved. Workers without approved jobs or restrictions appear only under **All** with **No approved jobs**. Go Live and account access are separate.

In **People → Earn Hourly (Instant Jobs) → View profile**, toggle a job under **Jobs Added**. The change takes effect immediately. **Disable All** and **Enable All** require confirmation and apply to the worker's current jobs.

An admin restriction leaves verification, documents, account status and the professional's own service choices intact. A restricted job cannot receive or accept new requests. Existing accepted bookings continue. If no selected services remain available, the professional goes offline. Re-enabling a job restores eligibility subject to approval and the usual availability checks. It never switches an offline worker back online.

The directory returns `profileActive` and independent `jobs[].enabled` flags. Send `PATCH /admin-user-list/earn-hourly/{workerId}/jobs` with `{"jobName":"Driver","enabled":false}` for one job or `{"all":true,"confirm":true,"enabled":true}` for a confirmed bulk update. The response contains the complete list of job names and access flags. Both reading and changing job access require the Workers page permission.

On the worker dashboard, `serviceJobs[].enabled` represents the admin setting. The effective `activeSkills` list excludes restricted services. Legacy profiles receive `disabledSkills` so an empty effective selection cannot silently enable every trade.

**Go Live** keeps restricted jobs visible as **Temporarily Disabled** with their switches locked off. The summary counts only selected, approved and enabled jobs and names the restricted services.

Each change sends a `worker_job_access` event to the affected worker. The app applies restrictions immediately and confirms restored access with a fresh dashboard response. Re-enabling one or more jobs in one action creates one inbox notification and queues a push. Retrying an unchanged setting produces no duplicate notice.

## Rollout

Reapply `scripts/user_access_control.sql` with the API update so job access notifications follow Earn Hourly permissions. The deployment script already includes this step.

Reapply `scripts/earn_hourly_directory.sql` before the API update. Existing jobs start enabled, and rerunning the script preserves restrictions. The restriction follows the worker and trade if the worker removes and re-adds a service.

Reapply `scripts/pro_registration.sql` before releasing the API. The migration allows a blank About You field and adds the document-request status and per-job note. It converts previous implicit all-service selections once, so subsequent deployments preserve an explicit empty selection.

Run `scripts/instant_skill_mapping.sql`, `scripts/earn_hourly_directory.sql` and `scripts/pro_registration.sql` in order before deploying the Rust API. Update the admin portal and Flutter app together with the API because the separate skill and worker registration writes have been retired. The deployment script and PostgreSQL contract setup include all three migrations. Further runs leave admin edits intact.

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
