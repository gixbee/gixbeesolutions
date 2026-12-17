-- Optional, privileged import for previously verified results from a trusted
-- identity provider. Run via psql -X -f with the normalized CSV on stdin.
-- This is separate from deployment and must never ingest registration data.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL TIME ZONE 'UTC';
CREATE TEMP TABLE verified_import (
  user_id uuid PRIMARY KEY,
  status text NOT NULL CHECK (status = 'VERIFIED'),
  verified_at timestamptz NOT NULL CHECK (verified_at <= CURRENT_TIMESTAMP),
  date_of_birth date
) ON COMMIT DROP;

\copy verified_import FROM pstdin WITH (FORMAT csv, HEADER MATCH)

INSERT INTO aadhaar_verifications (user_id, verified_at, date_of_birth)
SELECT user_id, verified_at, date_of_birth FROM verified_import
ON CONFLICT (user_id) DO UPDATE
SET verified_at = excluded.verified_at, date_of_birth = excluded.date_of_birth
WHERE excluded.verified_at > aadhaar_verifications.verified_at;
COMMIT;
