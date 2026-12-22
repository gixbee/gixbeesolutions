-- A location filter selects people, never a subset of their profiles. A state
-- or district itself may also be one of the ranked choices.
WITH target AS (
    SELECT ARRAY(
        SELECT l.id::text FROM hiring_locations l
        WHERE $7::text IS NOT NULL AND l."isActive"
          AND (l.id = $7 OR l."stateId" = $7)
          AND ($8::text IS NULL OR l.id = $8 OR l."districtId" = $8)
          AND ($9::text IS NULL OR l.id = $9)
    ) AS ids
), people AS (
    SELECT u.id, u."createdAt",
           coalesce(u."dateOfBirth", CASE
               WHEN u."jobMatchingDetails"->>'dateOfBirth' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
                AND pg_input_is_valid(u."jobMatchingDetails"->>'dateOfBirth', 'date')
               THEN (u."jobMatchingDetails"->>'dateOfBirth')::date END) AS dob,
           CASE WHEN u.gender IN ('MALE','FEMALE','OTHER','TRANSGENDER') THEN u.gender
                WHEN u."jobMatchingDetails"->>'gender' IN ('MALE','FEMALE','OTHER','TRANSGENDER')
                THEN u."jobMatchingDetails"->>'gender' END AS gender,
           CASE WHEN u."jobMatchingDetails"->>'disabilityStatus' IN ('yes','no')
                THEN u."jobMatchingDetails"->>'disabilityStatus' END AS disability
    FROM users u
    WHERE ($13::uuid IS NULL OR u.id = $13)
      AND ($1::text = '' OR lower(u.name) LIKE '%' || lower($1) || '%' ESCAPE '!')
      AND EXISTS (
          SELECT FROM job_preferences p
          WHERE p."userId" = u.id AND p."isActive"
            AND ($7 IS NULL OR job_preference_location_ids(p."seekerDetails", p."locationId")
                 && (SELECT ids FROM target))
      )
), candidates AS (
    SELECT *, extract(year FROM age((now() AT TIME ZONE 'Asia/Kolkata')::date, dob))::int AS age
    FROM people
), eligible AS (
    SELECT * FROM candidates
    WHERE ($2::int IS NULL OR age >= $2)
      AND ($3::int IS NULL OR age <= $3)
      AND ($4::date IS NULL OR dob = $4)
      AND ($5::text IS NULL OR gender = $5)
      AND ($6::text IS NULL OR disability = $6)
), page AS (
    SELECT * FROM eligible ORDER BY "createdAt" DESC, id DESC LIMIT $10 OFFSET $11
)
SELECT (SELECT count(*) FROM eligible) AS total,
       coalesce(jsonb_agg(jsonb_build_object(
           'id', u.id, 'name', u.name, 'profileImageUrl', u."profileImageUrl",
           'phoneNumber', CASE WHEN $12::boolean THEN u."phoneNumber" END,
           'dateOfBirth', c.dob, 'age', c.age, 'gender', c.gender, 'disabilityStatus', c.disability,
           'profileCount', info.profile_count, 'preferredLocations', info.locations
       ) || CASE WHEN $13 IS NULL THEN '{}'::jsonb
                 ELSE jsonb_build_object('profiles', info.details) END
       ORDER BY c."createdAt" DESC, c.id DESC), '[]'::jsonb) AS items
FROM page c
JOIN users u ON u.id = c.id
-- Only expand the current page. Keep the matching place visible even if a
-- candidate has more than five distinct choices across multiple profiles.
CROSS JOIN LATERAL (
    WITH profiles AS (
        SELECT p.*, p."seekerDetails" AS d, pos.label AS position_label,
               coalesce(pos.is_work_mode_applicable, true) AS mode_applicable
        FROM job_preferences p
        LEFT JOIN hiring_positions pos ON pos.id = p."positionId"
        WHERE p."userId" = c.id AND p."isActive"
    ), choices AS (
        SELECT p.id, p."createdAt", x.rank, x.location_id,
               coalesce(nullif(concat_ws(', ', l.name,
                               CASE WHEN l.kind = 'PLACE' THEN nullif(l."districtName",'') END,
                               CASE WHEN l.kind <> 'STATE' THEN nullif(l."stateName",'') END), ''),
                        nullif(p.d->'locations'->(x.rank::int - 1)->>'label',''),
                        CASE WHEN p.mode_applicable OR p."preferredLocation" <> 'Remote'
                             THEN nullif(p."preferredLocation",'') END,
                        CASE WHEN p.mode_applicable AND p.d->>'workMode' = 'REMOTE' THEN 'Remote' END) AS label
        FROM profiles p
        LEFT JOIN LATERAL unnest(job_preference_location_ids(p.d, p."locationId"))
             WITH ORDINALITY AS x(location_id, rank) ON true
        LEFT JOIN hiring_locations l ON l.id = x.location_id
    )
    SELECT (SELECT count(*) FROM profiles) AS profile_count,
           ARRAY(
               SELECT label FROM (
                   SELECT DISTINCT ON (location_id, label) *
                   FROM choices WHERE label IS NOT NULL
                   ORDER BY location_id, label, "createdAt", id, rank
               ) ranked
               ORDER BY coalesce(location_id = ANY(t.ids), false) DESC, "createdAt", id, rank LIMIT 5
           ) AS locations,
           -- Explicitly project career data. Private identity documents, address,
           -- resume references and matching consent records never leave the API.
           CASE WHEN $13 IS NOT NULL THEN (
               SELECT jsonb_agg(jsonb_build_object(
                   'id', p.id, 'profileName', p.d->>'profileName', 'jobType', p."jobType",
                   'bio', p.d->>'bio', 'sector', s.label, 'position', p.position_label,
                   'skills', ARRAY(
                       SELECT skill FROM (
                           SELECT btrim(value) skill, 0 source, n FROM unnest(string_to_array(p.skills, ','))
                               WITH ORDINALITY AS raw(value,n)
                           UNION ALL
                           SELECT hs.label, 1, n FROM unnest(string_to_array(p."skillIds", ','))
                               WITH ORDINALITY AS v(key,n) JOIN hiring_skills hs ON hs.id = btrim(v.key)
                       ) all_skills WHERE skill <> '' GROUP BY skill ORDER BY min(source), min(n), skill
                   ),
                   'specializations', ARRAY(SELECT label FROM hiring_specializations
                       WHERE id = ANY(string_to_array(p."specializationIds", ',')) ORDER BY label),
                   'qualification', q.label,
                   'languages', ARRAY(SELECT label FROM hiring_languages
                       WHERE CASE WHEN jsonb_typeof(u."jobMatchingDetails"->'languageIds') = 'array'
                           THEN (u."jobMatchingDetails"->'languageIds') ? id
                           ELSE id = ANY(string_to_array(p."languageIds", ',')) END ORDER BY label),
                   'preferredLocations', ARRAY(SELECT label FROM choices
                       WHERE id = p.id AND label IS NOT NULL ORDER BY rank),
                   'travelRadiusKm', p.d->'travelRadiusKm', 'isWorkModeApplicable', p.mode_applicable,
                   'workMode', CASE WHEN p.mode_applicable THEN p.d->>'workMode' END,
                   'workSchedule', p.d->>'workSchedule', 'workSchedules', hiring_work_schedules(p.d),
                   'availableOn', p.d->>'availableOn',
                   'experienceYears', p."experienceYears", 'noticePeriod', p."noticePeriod",
                   'employmentType', p."employmentType", 'expectedSalary', p."expectedSalary",
                   'expectedSalaryPeriod', p."expectedSalaryPeriod", 'salaryNegotiable', p."salaryNegotiable",
                   'qualificationMarksBps', p.d->'qualificationMarksBps',
                   'qualificationCourseStatus', p.d->>'qualificationCourseStatus',
                   'acceptUnpaidInternships', p.d->'acceptUnpaidInternships',
                   'internshipPay', p.d->>'internshipPay', 'matchingPaused', p."matchingPaused",
                   'createdAt', p."createdAt"
               ) ORDER BY p."createdAt", p.id)
               FROM profiles p
               LEFT JOIN hiring_sectors s ON s.id = p."sectorId"
               LEFT JOIN hiring_qualifications q ON q.id = p."qualificationId"
           ) END AS details
    FROM target t
) info
