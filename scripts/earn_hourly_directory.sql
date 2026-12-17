-- Apply after instant_skill_mapping.sql. Only a trusted verification source may
-- populate this table. Account details and worker approvals are not Aadhaar checks.
BEGIN;

CREATE TABLE IF NOT EXISTS aadhaar_verifications (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  verified_at timestamptz NOT NULL,
  date_of_birth date,
  CHECK (isfinite(verified_at)),
  CHECK (date_of_birth IS NULL OR (isfinite(date_of_birth)
         AND date_of_birth <= (verified_at AT TIME ZONE 'Asia/Kolkata')::date))
);

-- A successful verification may supply only a year. Do not invent a birthday.
-- The application reads just the confirmed status and completed years.
CREATE OR REPLACE VIEW verified_aadhaar_ages AS
SELECT user_id,
       extract(year FROM age((CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kolkata')::date,
                             date_of_birth))::integer AS age
  FROM aadhaar_verifications
 WHERE verified_at <= CURRENT_TIMESTAMP;

-- Both the filter options and the results must use registrations, including
-- pending/offline professionals. Legacy workers have only a trade list.
CREATE OR REPLACE VIEW earn_hourly_jobs AS
SELECT t."userId" AS user_id, p.id, trim(p.name) AS name,
       p."hourlyRate" AS hourly_rate, p.status::text AS status,
       p."subSkillIds" AS skill_ids, p."updatedAt" AS updated_at
  FROM professional_skills p
  JOIN talent_profiles t ON t.id = p."talentProfileId"
 WHERE trim(p.name) <> ''
UNION ALL
SELECT w."userId", w.id, trim(legacy.trade), w."hourlyRate"::double precision,
       'UNREVIEWED', '{}'::uuid[], w."updatedAt"
  FROM worker_profiles w
 CROSS JOIN LATERAL unnest(string_to_array(w.skills, ',')) AS legacy(trade)
 WHERE trim(legacy.trade) <> ''
   AND NOT EXISTS (
     SELECT FROM talent_profiles t
     JOIN professional_skills p ON p."talentProfileId" = t.id
     WHERE t."userId" = w."userId" AND trim(p.name) <> ''
   );

CREATE INDEX IF NOT EXISTS "IDX_professional_skills_directory_type"
    ON professional_skills (lower(trim(name)), "talentProfileId")
 WHERE trim(name) <> '';

-- A database that already uses the restricted runtime role can have default
-- grants on new relations. Keep the source table private on upgrade too.
REVOKE ALL ON aadhaar_verifications, verified_aadhaar_ages FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'gixbee_app') THEN
    REVOKE ALL ON aadhaar_verifications, verified_aadhaar_ages FROM gixbee_app;
    GRANT SELECT ON verified_aadhaar_ages, earn_hourly_jobs TO gixbee_app;
  END IF;
END $$;

COMMIT;
