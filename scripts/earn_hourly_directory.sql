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

-- A restriction belongs to the person and trade, not a registration row.
-- Re-adding a deleted service cannot lift an administrator's restriction.
CREATE TABLE IF NOT EXISTS worker_job_restrictions (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  trade text NOT NULL CHECK (trade <> '' AND trade = lower(trim(trade))),
  PRIMARY KEY (user_id, trade)
);

CREATE OR REPLACE FUNCTION worker_job_enabled(subject_id uuid, trade_name text)
RETURNS boolean LANGUAGE sql STABLE PARALLEL SAFE AS $$
  SELECT NOT EXISTS (
    SELECT FROM worker_job_restrictions r
    WHERE r.user_id = subject_id AND r.trade = lower(trim(trade_name))
  )
$$;

-- Preserve the selection order and display names. An empty result must
-- never fall back to all services after the restrictions are applied.
CREATE OR REPLACE FUNCTION worker_enabled_skills(subject_id uuid, trade_list text)
RETURNS text LANGUAGE sql STABLE PARALLEL SAFE AS $$
  SELECT coalesce(string_agg(trim(s.name), ',' ORDER BY s.pos), '')
  FROM unnest(string_to_array(trade_list, ',')) WITH ORDINALITY s(name, pos)
  WHERE trim(s.name) <> '' AND worker_job_enabled(subject_id, s.name)
$$;

-- Only legacy accounts implicitly offer all jobs when no selection exists.
CREATE OR REPLACE FUNCTION worker_offered_skills(uid uuid, skills text, active text, is_registered boolean)
RETURNS text LANGUAGE sql STABLE PARALLEL SAFE AS $$
  SELECT worker_enabled_skills(uid, CASE
    WHEN NOT is_registered AND coalesce(trim(active), '') = '' THEN skills
    ELSE active
  END)
$$;

-- A database that already uses the restricted runtime role can have default
-- grants on new relations. Keep the source table private on upgrade too.
REVOKE ALL ON aadhaar_verifications, verified_aadhaar_ages, worker_job_restrictions FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'gixbee_app') THEN
    REVOKE ALL ON aadhaar_verifications, verified_aadhaar_ages FROM gixbee_app;
    GRANT SELECT ON verified_aadhaar_ages, earn_hourly_jobs TO gixbee_app;
    GRANT SELECT, INSERT, DELETE ON worker_job_restrictions TO gixbee_app;
    GRANT EXECUTE ON FUNCTION worker_job_enabled(uuid,text), worker_enabled_skills(uuid,text),
      worker_offered_skills(uuid,text,text,boolean) TO gixbee_app;
  END IF;
END $$;

COMMIT;
