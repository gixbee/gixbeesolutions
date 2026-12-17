# Business verification

## Admin workflow

1. Open **Businesses**. The queue starts on **Pending**. Choose **All** to see every status.
2. Select a state, then a district and optionally a city or location. Changing a parent clears its children. City search includes master aliases.
3. Select one or more business categories. A registration matches any selected category. Location, team, business name or ID, and status narrow the results together.
4. Use the status buttons to review the counts for that scope. **Needs changes** is tracked separately. A business offering several matching services counts once.
5. Select individual open registrations or choose **Assign matching** after selecting a location or category. Confirm the team and scope. Matching applies across pages to registrations that meet the filters when the assignment runs. Later registrations need a separate assignment.

One team owns a registration at a time. The same controls let administrators reassign or remove assignments. Only pending registrations and registrations needing changes are eligible. Completed decisions retain their team for reporting. Ownership transfers clear the assignment.

## Permissions

| Access | Scope |
| --- | --- |
| Super admin | Manage teams, assign registrations, review and monitor all businesses |
| Businesses | Assign registrations, review and monitor all businesses |
| Business verification (assigned only) | View registrations assigned to active teams the reviewer belongs to, download their documents and decide open cases |

For third-party reviewers, create an active operator in **Admin staff** and grant only **Business verification (assigned only)**. In **Businesses → Verification teams**, a super admin creates a team and selects reviewers. An operator with full **Businesses** access cannot be added as a limited reviewer.

Disabling a team or removing a reviewer's eligibility takes effect on subsequent requests. Managers can still filter by an unavailable team and reassign its open registrations. An unavailable team cannot receive new assignments.

## Data and deployment

The release and contract-test schema apply `scripts/business_verification_categories.sql` and then `scripts/business_verification.sql` after the existing master and location scripts. Apply both before starting the updated API. The migrations create views over the existing masters and store team membership and assignments separately.

- Geography uses the active hierarchy in `hiring_locations`. For older registrations with only a service city, an exact name or alias and state must identify a single active place. Unresolved registrations stay in the list without a geographic filter. Free-text addresses never determine a district.
- Categories use `master_entries` of type `CATEGORY`. The value identifies the registration code and the label supplies the display name. City-specific activation takes precedence over the global entry. Existing services, shop categories, hiring and rental registrations supply fallback codes only where no matching master rule exists.
- The API under `/businesses/admin/verification` returns a paginated list and status counts together. The list and bulk assignment share the same filtering SQL. Counts ignore the selected status and respect every other filter and the caller's permissions.
