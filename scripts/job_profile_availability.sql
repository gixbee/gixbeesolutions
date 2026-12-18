-- Move existing account opt-outs to the individual profiles before switching
-- matching to job_preferences. An opted-out user must not start receiving alerts.
BEGIN;
UPDATE job_preferences p
SET "matchingPaused" = true, "updatedAt" = NOW()
FROM talent_profiles t
WHERE p."userId" = t."userId" AND p."isActive" AND NOT p."matchingPaused"
  AND (t."profileStatus" = 'PAUSED' OR NOT t."jobAlertsEnabled");

-- Retire the old gates in the same transaction. Replaying this migration
-- must not undo a profile the user has subsequently enabled.
UPDATE talent_profiles
SET "profileStatus" = CASE WHEN "profileStatus" = 'PAUSED' THEN 'ACTIVE' ELSE "profileStatus" END,
    "jobAlertsEnabled" = true
WHERE "profileStatus" = 'PAUSED' OR NOT "jobAlertsEnabled";
COMMIT;
