# User access control

The admin portal exposes **Access Control** to super admins and active staff granted the `access-control` page. The API rechecks staff permissions for every request. Searching by a name, phone, address or ID never changes access.

## Operation

1. Search for the user, check the ID and open **Manage**. Missing location fields are shown as unavailable. When filtering by several location fields, all must match the same address or saved place.
2. Select the modules or choose the entire account. Confirm the target, reason, duration and optional staff-only remarks. Temporary durations use whole minutes. Permanent restrictions last until a staff member restores access.
3. Restore only the scopes reviewed. Restoring one scope clears all current admin restrictions on that scope. Restoring an account leaves any independent module restrictions and existing cancellation penalties in force.
4. Review **Audit History**. Each affected restriction has a block record and, once ended, a restore or expiry record. A scheduled expiry is recorded with actor `system` at the actual expiry time. Status transitions describe the individual scope. A covered expiry can leave that scope blocked.

Active accounts include accounts with module restrictions. Module figures count distinct users with a direct restriction on that module. Suspensions are counted separately. The dashboard highlights the next five restrictions expiring within 24 hours. Blocked date filters use inclusive calendar dates in India.

## Release and integration

Apply `scripts/user_access_control.sql` after the existing schema, including session notifications. Both the deployment script and the isolated PostgreSQL test setup include it. Update all API replicas before releasing the admin and mobile clients. Older app builds cannot display the new explanations or support screen.

- `GET /admin/access-control/users` returns the filtered directory, counts, recent changes and upcoming expiries. `GET /admin/access-control/users/{id}` returns one profile. `GET /admin/access-control/audit` returns the paged history.
- `POST /admin/access-control/users/{id}` locks the target user and commits each change with its audit records. Account suspension is a separate action and cannot be combined with module keys.
- `GET /users/me/access` returns only effective scopes and expiry times. The latest expiry wins within a scope and a permanent block takes precedence. An authenticated denial returns HTTP 403 with `code=ACCESS_RESTRICTED` and the scope. Suspended users retain authentication, access checks, support tickets and sign-out.
- Flutter checks the backend after login, on resume, on socket reconnect, at expiry and on `access_changed`. The event carries no investigation data. PostgreSQL time determines access independently of background cleanup and the device clock.

When adding an authenticated feature, classify the route in `backend_rust/src/access_control/policy.rs`, apply the corresponding Flutter access guard and test both the blocked and permitted roles. Shared records use the stored relationship to choose the role. Keep administrative, public catalogue and customer-facing endpoints distinct. Review any associated background dispatch, notifications and socket messages as well.

## Test coverage

Use the isolated database documented in `backend_rust/tests` to run `cargo test marketplace_tests::access_control -- --ignored`. Never use a live database for these tests. The test fixtures create their own users, staff, bookings and restrictions. Flutter coverage lives in `test/user_access_test.dart` and `test/module_access_routes_test.dart`. Angular tests cover the access controls and permission-based navigation.

For a device smoke test, keep a test user signed in on two devices, enter an affected module on one, and restrict that module on the admin page. Check that both devices receive the update, a link into that module shows support, and another permitted module still works. Repeat with a one-minute account suspension over the existing module block. After expiry confirm that only the original module remains blocked. Restore it and review the history.
