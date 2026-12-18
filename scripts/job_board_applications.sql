-- Apply after job_profile_availability.sql. Existing applications never imply consent.
BEGIN;

ALTER TABLE job_applications
    ADD COLUMN IF NOT EXISTS "sharedProfile" jsonb,
    ADD COLUMN IF NOT EXISTS "sharedWith" uuid,
    ADD COLUMN IF NOT EXISTS "contactShared" boolean NOT NULL DEFAULT false;

-- Count three calendar months from submission in UTC, including month-end clamping.
CREATE OR REPLACE FUNCTION job_application_expiry(submitted timestamptz)
RETURNS timestamptz LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT ((submitted AT TIME ZONE 'UTC') + interval '3 months') AT TIME ZONE 'UTC'
$$;

CREATE INDEX IF NOT EXISTS "IDX_job_application_expiry"
    ON job_applications (job_application_expiry("createdAt"));
CREATE INDEX IF NOT EXISTS "IDX_job_applications_candidate_date"
    ON job_applications ("applicantId", "createdAt" DESC, id DESC);
CREATE INDEX IF NOT EXISTS "IDX_matching_events_dismissed"
    ON matching_events ("candidateId", "jobPostId") WHERE "eventType"='JOB_NOT_INTERESTED';

COMMIT;
