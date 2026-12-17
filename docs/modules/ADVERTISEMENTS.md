# Home advertisements

## Running a promotion

Open **Operations → Advertisements**. Super admins have access. Assign the **Advertisements** page to other authorized staff.

1. Choose **New advertisement**, enter a title and description and upload a JPEG, PNG or WebP poster up to 5 MB. Add a full HTTP or HTTPS destination if the poster should open a link.
2. Set the inclusive start and end dates in Indian Standard Time. Larger priority values appear first. Newer campaigns come first when priorities match.
3. Choose **All states** or add states one at a time. Keep **All districts** selected for a whole state, including districts added later. Clear it to choose specific districts in that state.
4. Save the campaign. You can edit a campaign or disable it without losing its report. Enabling it preserves its date range.

## Delivery and measurement

The customer app shows sponsored cards in the existing **Today's Offers** carousel alongside regular offers. It reloads the feed on location changes, on resume and at most five minutes after the last successful refresh while the carousel is mounted. At midnight in India the app refreshes for the next schedule. The server checks the current schedule on every feed and event request.

An explicit selection takes precedence over registered data. The app supplies a geographic place ID or service city ID. A service city must resolve to one active place through its state and name or alias. With no selection, the server uses the most recent mapped Home address, then another mapped saved address, then the registered talent profile location. An unmatched or ambiguous selection can receive only nationwide ads.

The app records a view when at least half of a loaded poster is visible on the active screen. A link tap counts as a click and confirms a view even if the click arrives first. The server counts at most one impression and one click per account and campaign revision in each 15-minute window. Totals span all revisions. Click-through rate is clicks divided by impressions. Delivery of analytics is best effort. The performance table stores a signed view identifier, campaign ID, click flag and timestamp, without raw user or location data.

## Release and checks

The deployment script applies `scripts/advertisements.sql` after the geographic master and address migrations. Publish the Rust API, admin portal and updated Flutter client. Existing installations need the client update to load campaigns. The portal reads the existing active state and district records from `hiring_locations`. No new geographic import is needed for a populated master.

To check targeting, choose all districts in one state and only one district in a second state. Verify that the poster appears once in both intended areas, disappears in a different district of the second state and leaves regular offers usable. Check the report after tapping a link, then disable the campaign and refresh the customer feed.
