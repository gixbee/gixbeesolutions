-- Use the latest registration per trade for both approval checks and display.
-- Trade-list-only profiles predate individual reviews.
WITH current_jobs AS NOT MATERIALIZED (
    SELECT DISTINCT ON (j.user_id, lower(j.name)) j.*,
           j.status = 'APPROVED' OR (j.status = 'UNREVIEWED' AND EXISTS (
               SELECT FROM worker_profiles w
               WHERE w.id = j.id AND w."verificationStatus" = 'VERIFIED'
           )) AS approved
    FROM earn_hourly_jobs j
    ORDER BY j.user_id, lower(j.name), j.updated_at DESC, j.id DESC
), eligible AS (
    SELECT u.id, u."createdAt", a.user_id IS NOT NULL AS verified, a.age
    FROM users u
    LEFT JOIN verified_aadhaar_ages a ON a.user_id = u.id
    WHERE ($1::text = '' OR strpos(lower(u.name), lower($1)) > 0)
      AND ($3::int IS NULL OR a.age >= $3)
      AND ($4::int IS NULL OR a.age <= $4)
      AND EXISTS (
          SELECT FROM earn_hourly_jobs j
          WHERE j.user_id = u.id AND ($2::text = '' OR lower(j.name) = lower($2))
      )
      -- $8 is NULL for All, true for Disabled, false for Normal. Search all
      -- current trades, even when a different trade qualified the worker.
      AND ($8::boolean IS NULL OR $8 = (u.id IN (
          SELECT r.user_id FROM worker_job_restrictions r
          JOIN earn_hourly_jobs j ON j.user_id = r.user_id AND lower(j.name) = r.trade
      )))
      AND ($8 IS DISTINCT FROM false OR u.id IN (
          SELECT j.user_id FROM current_jobs j WHERE j.approved
      ))
), page AS (
    SELECT * FROM eligible ORDER BY "createdAt" DESC, id DESC LIMIT $5 OFFSET $6
)
SELECT (SELECT count(*) FROM eligible) AS total,
       coalesce(jsonb_agg(jsonb_build_object(
           'id', u.id, 'name', u.name, 'profileImageUrl', u."profileImageUrl",
           'profileActive', u."approvalStatus" = 'APPROVED' AND NOT user_access_blocked(u.id, 'earn_hourly'),
           'phoneNumber', CASE WHEN $7::boolean THEN u."phoneNumber" END,
           'age', p.age, 'aadhaarStatus', CASE WHEN p.verified THEN 'VERIFIED' ELSE 'UNVERIFIED' END,
           'hasApprovedJob', details.has_approved_job,
           'jobCount', details.job_count, 'jobTypes', details.job_types, 'jobs', details.jobs
       ) ORDER BY p."createdAt" DESC, p.id DESC), '[]'::jsonb) AS items
FROM page p
JOIN users u ON u.id = p.id
-- Expand only the current page, keeping all of each worker's trades.
CROSS JOIN LATERAL (
    SELECT count(*) AS job_count, array_agg(job.name ORDER BY lower(job.name)) AS job_types,
           bool_or(job.approved) AS has_approved_job,
           jsonb_agg(jsonb_build_object(
               'name', job.name, 'hourlyRate', job.hourly_rate, 'status', job.status,
               'enabled', worker_job_enabled(p.id, job.name),
               'subSkillLabels', ARRAY(
                   SELECT m.label FROM unnest(job.skill_ids) WITH ORDINALITY AS s(id, pos)
                   JOIN master_entries m ON m.id = s.id AND m.type = 'PRO_SUB_SKILL'
                        AND m.category = job.name AND m."isActive"
                   ORDER BY s.pos
               )
           ) ORDER BY lower(job.name)) AS jobs
    FROM current_jobs job
    WHERE job.user_id = p.id
) details
