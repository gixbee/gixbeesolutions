-- Both an assigned worker and search results use the same restricted projection.
-- Filter before paging and only fetch contact and profile data for the page.
WITH directory AS (
    SELECT u.id, u.name, c.distance, w.rating, jobs.trades, jobs.skills
    FROM unnest($1::uuid[], $2::float8[]) AS c(id, distance)
    JOIN users u ON u.id = c.id
    LEFT JOIN worker_profiles w ON w."userId" = u.id
    CROSS JOIN LATERAL (
        SELECT coalesce(array_agg(DISTINCT j.name ORDER BY j.name), '{}') AS trades,
               coalesce(array_agg(DISTINCT m.label ORDER BY m.label)
                        FILTER (WHERE m.label IS NOT NULL), '{}') AS skills
        FROM earn_hourly_jobs j
        LEFT JOIN master_entries m ON lower(j.name) = lower($3)
            AND m.id = ANY(j.skill_ids) AND m.type = 'PRO_SUB_SKILL'
            AND m.category = j.name AND m."isActive"
        WHERE j.user_id = u.id AND j.status <> 'REJECTED'
          AND worker_job_enabled(u.id,j.name)
          AND (NOT EXISTS (SELECT FROM pro_registrations WHERE user_id=u.id)
               OR (j.status='APPROVED' AND j.name=ANY(string_to_array(w."activeSkills",','))))
    ) jobs
    WHERE (c.distance IS NULL OR worker_job_enabled(u.id,$3))
      AND ($4::text = '' OR strpos(lower(u.name), lower($4)) > 0
       OR EXISTS (SELECT FROM unnest(jobs.trades || jobs.skills) AS item(label)
                  WHERE strpos(lower(item.label), lower($4)) > 0))
), page AS (
    SELECT * FROM directory ORDER BY distance, rating DESC, id LIMIT $5 OFFSET $6
)
SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM directory),
    'items', coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'profileImageUrl', u."profileImageUrl",
        'phoneNumber', CASE WHEN $7::boolean THEN u."phoneNumber" END,
        'aadhaarStatus', CASE WHEN a.user_id IS NULL THEN 'UNVERIFIED' ELSE 'VERIFIED' END,
        'jobTypes', p.trades, 'skills', p.skills,
        'preferredLocations', ARRAY(SELECT trim(v) FROM unnest(string_to_array(t."preferredLocations", ',')) v
                                    WHERE trim(v) <> ''),
        'languages', ARRAY(SELECT trim(v) FROM unnest(string_to_array(w.languages, ',')) v
                           WHERE trim(v) <> ''),
        'bio', w.bio, 'rating', p.rating, 'completedJobs', coalesce(w."completedJobs", 0),
        'distanceKm', p.distance, 'serviceRadiusKm', w."serviceRadiusKm"
    ) ORDER BY p.distance, p.rating DESC, p.id), '[]'::jsonb)
)
FROM page p
JOIN users u ON u.id = p.id
LEFT JOIN worker_profiles w ON w."userId" = p.id
LEFT JOIN talent_profiles t ON t."userId" = p.id
LEFT JOIN verified_aadhaar_ages a ON a.user_id = p.id
