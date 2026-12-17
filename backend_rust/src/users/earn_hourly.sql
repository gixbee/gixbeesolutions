-- Filter each user once. The trade filter controls eligibility, not which
-- jobs appear in the profile. A null age fails either bound when supplied.
WITH eligible AS (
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
), page AS (
    SELECT * FROM eligible ORDER BY "createdAt" DESC, id DESC LIMIT $5 OFFSET $6
)
SELECT (SELECT count(*) FROM eligible) AS total,
       coalesce(jsonb_agg(jsonb_build_object(
           'id', u.id, 'name', u.name, 'profileImageUrl', u."profileImageUrl",
           'phoneNumber', CASE WHEN $7::boolean THEN u."phoneNumber" END,
           'age', p.age, 'aadhaarStatus', CASE WHEN p.verified THEN 'VERIFIED' ELSE 'UNVERIFIED' END,
           'jobCount', details.job_count, 'jobTypes', details.job_types, 'jobs', details.jobs
       ) ORDER BY p."createdAt" DESC, p.id DESC), '[]'::jsonb) AS items
FROM page p
JOIN users u ON u.id = p.id
-- Expand only the current page, choosing the latest registration for each trade.
CROSS JOIN LATERAL (
    SELECT count(*) AS job_count, array_agg(job.name ORDER BY lower(job.name)) AS job_types,
           jsonb_agg(jsonb_build_object(
               'name', job.name, 'hourlyRate', job.hourly_rate, 'status', job.status,
               'subSkillLabels', ARRAY(
                   SELECT m.label FROM unnest(job.skill_ids) WITH ORDINALITY AS s(id, pos)
                   JOIN master_entries m ON m.id = s.id AND m.type = 'PRO_SUB_SKILL'
                        AND m.category = job.name AND m."isActive"
                   ORDER BY s.pos
               )
           ) ORDER BY lower(job.name)) AS jobs
    FROM (
        SELECT DISTINCT ON (lower(j.name)) j.name, j.hourly_rate, j.status, j.skill_ids
        FROM earn_hourly_jobs j
        WHERE j.user_id = p.id
        ORDER BY lower(j.name), j.updated_at DESC, j.id DESC
    ) job
) details
