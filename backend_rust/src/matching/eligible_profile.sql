JOIN users candidate ON candidate.id = p."userId"
LEFT JOIN LATERAL (
    SELECT true AS active FROM platform_plan_grants g
    WHERE g.user_id=p."userId" AND g.family='CAREER' AND g.valid_until>NOW()
    LIMIT 1
) career ON true
WHERE p."isActive" = true
  AND NOT hiring_offer_restricted(p."userId", opening.business_id)
  AND NOT user_access_blocked(p."userId",'find_job')
  AND jsonb_typeof(candidate."jobMatchingDetails"->'consentAt') = 'string'
  AND jsonb_typeof(candidate."jobMatchingDetails"->'integrityAcceptedAt') = 'string'
  AND (NOT p."requiresCareerPlan" OR career.active = true)
  AND COALESCE(p."matchingPaused", false) = false
  AND p."experienceYears" >= opening.experience_min AND NOT (p."userId" = ANY(opening.excluded))
  AND CASE WHEN opening.terms->>'internshipPay' = 'UNPAID' THEN
        p."seekerDetails"->'acceptUnpaidInternships' = 'true'::jsonb
      ELSE (p."seekerDetails"->>'internshipPay') IS DISTINCT FROM 'UNPAID'
        AND COALESCE(p."expectedSalaryPeriod", 'MONTHLY') = opening.salary_period
        AND p."expectedSalary" <= opening.salary_max AND (p."salaryNegotiable" OR p."expectedSalary" >= opening.salary_floor)
      END
  AND hiring_schedule_match(hiring_work_schedules(opening.terms), p."seekerDetails")
  -- A legacy request may have gained only a schedule through an edit.
  AND (opening.terms IS NULL OR (
        COALESCE(opening.terms->'genders','[]'::jsonb)='[]'::jsonb AND opening.terms->>'minimumAge' IS NULL
        AND opening.terms->>'maximumAge' IS NULL
      ) OR (
        (opening.terms->'genders') ? CASE
            WHEN candidate.gender IN ('MALE','FEMALE','TRANSGENDER','OTHER') THEN candidate.gender::text
            ELSE candidate."jobMatchingDetails"->>'gender' END
        AND EXTRACT(YEAR FROM age((now() AT TIME ZONE 'Asia/Kolkata')::date,
            COALESCE(candidate."dateOfBirth", CASE
              WHEN candidate."jobMatchingDetails"->>'dateOfBirth' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
               AND pg_input_is_valid(candidate."jobMatchingDetails"->>'dateOfBirth', 'date')
              THEN (candidate."jobMatchingDetails"->>'dateOfBirth')::date END)))
            BETWEEN (opening.terms->>'minimumAge')::int AND (opening.terms->>'maximumAge')::int
      ))
  AND (NOT p."isPaid" OR p."paidUntil" IS NULL OR p."paidUntil" > NOW())
  AND (opening.employment IS NULL OR p."employmentType" IS NULL OR p."employmentType"::text = opening.employment
       OR (p."seekerDetails" IS NULL AND t."employmentTypes" IS NOT NULL
           AND opening.employment = ANY(string_to_array(t."employmentTypes", ','))))
  AND (
    (opening.position_id IS NOT NULL AND p."positionId" = opening.position_id)
    OR (opening.position_id IS NOT NULL AND EXISTS (
           SELECT 1 FROM hiring_aliases a
           WHERE a."isActive" AND a."entityType" = 'position' AND a."entityId" = opening.position_id
             AND a.alias = p."positionId"
         ))
    OR (opening.position_id IS NOT NULL AND p."positionId" IS NULL AND (
         LOWER(p."jobType") = LOWER(opening.job_title)
         OR EXISTS (
           SELECT 1 FROM hiring_aliases a
           WHERE a."isActive" AND a."entityType" = 'position' AND a."entityId" = opening.position_id
             AND LOWER(a.alias) = LOWER(p."jobType")
         )
       ))
    OR (opening.position_id IS NULL AND LOWER(p."jobType") = LOWER(opening.job_title))
  )
  -- One position per search: keep the master lookup independent
  -- of p so PostgreSQL can evaluate it once for the whole pool.
  AND (NOT EXISTS (
        SELECT FROM hiring_positions pos WHERE pos.id=opening.position_id AND pos."drivingPreferencesEnabled"
      ) OR p."drivingPreferences" && opening.driving)
  AND (
    cardinality(opening.specializations) = 0
    OR COALESCE(p."specializationIds", '') = ''
    OR EXISTS (
      SELECT 1
      FROM unnest(string_to_array(p."specializationIds", ',')) AS cand_spec
      CROSS JOIN unnest(opening.specializations) AS req_spec
      WHERE btrim(cand_spec) <> '' AND btrim(req_spec) <> '' AND (
        btrim(cand_spec) = btrim(req_spec)
        OR EXISTS (
          SELECT 1 FROM hiring_aliases sa
          WHERE sa."entityType" = 'specialization' AND sa."isActive"
            AND sa."entityId" = btrim(req_spec) AND sa.alias = btrim(cand_spec)
        )
      )
    )
  )
  AND (
    NOT opening.qualification_required
    OR opening.qualification_id IS NULL
    OR p."qualificationId" = opening.qualification_id
    OR (p."seekerDetails" IS NULL AND t."qualificationId" = opening.qualification_id)
    OR EXISTS (
      SELECT FROM hiring_qualifications earned
      JOIN hiring_qualifications required ON required.id = opening.qualification_id
      WHERE earned.id = COALESCE(p."qualificationId",
            CASE WHEN p."seekerDetails" IS NULL THEN t."qualificationId" END)
        AND earned.rank >= required.rank
        -- A specified internship course or professional credential
        -- cannot be replaced by an unrelated qualification.
        AND (opening.marks IS NULL OR (opening.course_status IS NULL AND NOT required.professional))
    )
  )
  AND (
    opening.marks IS NULL
    OR (
      p."seekerDetails"->>'qualificationCourseStatus' = COALESCE(opening.course_status, 'COMPLETED')
      AND jsonb_typeof(p."seekerDetails"->'qualificationMarksBps') = 'number'
      AND p."seekerDetails"->'qualificationMarksBps' >= to_jsonb(opening.marks)
    )
  )
