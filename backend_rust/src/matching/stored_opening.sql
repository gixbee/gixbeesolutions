-- Stored equivalent of the parameters in engine::matching_query.
CROSS JOIN LATERAL (
    SELECT hr."businessId" AS business_id, GREATEST(hr."experienceMinYears",0) AS experience_min, ARRAY[hr."employerId"] AS excluded,
        COALESCE(hr."salaryPeriod",'MONTHLY') AS salary_period,
        CASE WHEN hr."salaryMax">0 THEN hr."salaryMax" ELSE hr."salaryOffered" END AS salary_max,
        CASE WHEN hr."salaryNegotiable" THEN 0 ELSE hr."salaryMin" END AS salary_floor,
        hr."employmentType"::text AS employment, hr."positionId" AS position_id,
        btrim(hr."jobType") AS job_title,
        string_to_array(COALESCE(hr."specializationIds",''), ',') AS specializations,
        hr."qualificationRequired" AS qualification_required, hr."qualificationId" AS qualification_id,
        hr."locationId" AS place_id, lower(btrim(COALESCE(hr.location,''))) AS place_text,
        hiring_post_modes(hr."workModes",hr."workMode") AS modes,
        hr."minimumMarksBps" AS marks, hr."qualificationCourseStatus" AS course_status,
        hr."hiringTerms" AS terms, hr."drivingPreferences" AS driving,
        NOT EXISTS (SELECT FROM hiring_positions WHERE id=hr."positionId" AND NOT is_work_mode_applicable)
            AS mode_applicable
) opening
