# Business verification

## Admin workflow

1. Open **Businesses**. The queue starts with all business types, categories and verification statuses visible within your permissions.
2. Select a state, then a district and optionally a city or location. Changing a parent clears its children. City search includes master aliases.
3. Expand **Business categories** and select a type. With no categories checked, every registration of that type qualifies. Select individual categories to match any of them. Use **All** to remove type and category restrictions or to choose categories across types. Location, team, business name or ID, and status narrow the results together. **Clear filters** resets the entire queue.
4. Use the status buttons to review the counts for that scope. **Needs changes** is tracked separately. A business offering several matching services counts once.
5. Select individual open registrations or choose **Assign matching** after selecting a location, business type or category. Confirm the team and scope. Matching applies across pages to registrations that meet the filters when the assignment runs. Later registrations need a separate assignment.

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

The release and contract-test schema apply `scripts/business_verification_categories.sql` and then `scripts/business_verification.sql` after the existing master, location and rental booking terms scripts. Apply both before starting the updated API. The migrations create views over existing data and store team membership and assignments separately.

- Geography uses the active hierarchy in `hiring_locations`. For older registrations with only a service city, an exact name or alias and state must identify a single active place. Unresolved registrations stay in the list without a geographic filter. Free-text addresses never determine a district.
- Categories use the stored `CATEGORY` master value, with aliases for older registration codes and labels. City-specific activation takes precedence over the global entry. The options API supplements active master entries with the registration catalogue and legacy registrations, without creating master records.
- Service registrations include the primary service and every event service. Shops use `hiringProfile.shopCategory` with the older specialty as fallback. Hiring includes all hiring registrations. Rentals use the specialty and the fleet groups in `rental_items."rentalTerms"`. A mixed fleet matches either category and counts once. A vehicle registration with no identifiable fleet group appears as **Car & Traveller Rentals (unspecified)**. Registrations with no known category remain visible in All and their business type.
- Use `businessType` for one of `SERVICE`, `HIRING`, `RENTAL` and `SHOP`. Use category IDs returned by the options endpoint, comma-separated for the queue and as an array for team assignment. Omit both fields for all categories.
- The API under `/businesses/admin/verification` returns a paginated list and status counts together. The list and bulk assignment share the same filtering SQL. Counts ignore the selected status and respect every other filter and the caller's permissions.
