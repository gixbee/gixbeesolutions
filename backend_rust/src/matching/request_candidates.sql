-- One interest per (request, candidate). Only project the preference the
-- candidate shared. Its full seekerDetails document contains private fields.
SELECT hi.id, hi."candidateId", hi.response::text AS response, hi.decision::text AS decision,
       hi."respondedAt", hi.progress, hi.revision, u.name, u."phoneNumber" AS phone,
       chat.id AS "jobChatId",
       COALESCE(chat.sendable,false) AND NOT job_chat_blocked(hr."employerId",hi."candidateId") AS "canChat",
       EXISTS (
           SELECT FROM messages m
           WHERE m."jobChatId"=chat.id AND NOT m."jobChatQuarantined"
             AND m."createdAt" BETWEEN c.accepted_at AND statement_timestamp()
             AND (m."senderId",m."recipientId") IN
                 ((c.employer_id,c.candidate_id),(c.candidate_id,c.employer_id))
       ) AS "chatStarted",
       p."expectedSalary", p."experienceYears", p."noticePeriod"::text AS "noticePeriod",
       p."preferredLocation", p."employmentType"::text AS "prefEmployment",
       p."expectedSalaryPeriod", p."seekerDetails"->>'resumeId' AS "resumeId",
       p."seekerDetails"->>'resumeName' AS "resumeName",
       CASE WHEN pos."drivingPreferencesEnabled" THEN p."drivingPreferences"
            ELSE ARRAY[]::text[] END AS "drivingPreferences",
       ARRAY(
           SELECT label FROM (
               SELECT btrim(value) AS label, 0 AS source, n
               FROM unnest(string_to_array(p.skills, ',')) WITH ORDINALITY raw(value,n)
               UNION ALL
               SELECT k.label, 1, n
               FROM unnest(string_to_array(p."skillIds", ',')) WITH ORDINALITY v(id,n)
               JOIN hiring_skills k ON k.id=btrim(v.id)
           ) skills WHERE label <> '' GROUP BY label ORDER BY min(source), min(n), label
       ) AS skills,
       jsonb_build_object(
           'photoUrl',COALESCE(NULLIF(u."profileImageUrl",''), NULLIF(t."photoUrl",'')),
           'profileName',p."seekerDetails"->>'profileName', 'jobType',p."jobType",
           'position',pos.label, 'sector',s.label, 'specializationLabels',{types},
           'qualification',q.label, 'qualificationMarksBps',p."seekerDetails"->'qualificationMarksBps',
           'qualificationCourseStatus',p."seekerDetails"->>'qualificationCourseStatus',
           'salaryNegotiable',p."salaryNegotiable", 'employmentType',p."employmentType",
           'internshipPay',p."seekerDetails"->>'internshipPay',
           'acceptUnpaidInternships',p."seekerDetails"->'acceptUnpaidInternships',
           'bio',p."seekerDetails"->>'bio',
           'availableOn',CASE WHEN p."noticePeriod"::text='CUSTOM_DATE'
                            THEN COALESCE(p."seekerDetails"->>'availableOn',t."availableOn"::text)
                            ELSE p."seekerDetails"->>'availableOn' END,
           'workModes',CASE WHEN p.id IS NULL OR pos.is_work_mode_applicable IS FALSE
                            THEN ARRAY[]::text[] ELSE hiring_profile_modes(p,t) END,
           'workSchedules',hiring_work_schedules(p."seekerDetails"),
           'languages',ARRAY(SELECT label FROM hiring_languages
               WHERE p.id IS NOT NULL AND CASE WHEN jsonb_typeof(u."jobMatchingDetails"->'languageIds')='array'
                   THEN (u."jobMatchingDetails"->'languageIds') ? id
                   ELSE id=ANY(string_to_array(p."languageIds",',')) END ORDER BY label),
           'preferredLocations',COALESCE(
               (SELECT jsonb_agg(place->>'label') FROM jsonb_array_elements(
                   CASE WHEN jsonb_typeof(p."seekerDetails"->'locations')='array'
                        THEN p."seekerDetails"->'locations' ELSE '[]'::jsonb END
               ) place WHERE NULLIF(btrim(place->>'label'),'') IS NOT NULL),
               to_jsonb(array_remove(ARRAY[NULLIF(p."preferredLocation",'')], NULL)))
       ) AS profile
FROM hiring_interests hi JOIN users u ON u.id=hi."candidateId"
JOIN {requests} ON hr.id=hi."requestId"
LEFT JOIN LATERAL job_chat_link(hi.id) chat ON true
LEFT JOIN job_chats c ON c.id=chat.id
LEFT JOIN job_preferences p ON p.id=hi."preferenceId" AND p."userId"=hi."candidateId"
LEFT JOIN talent_profiles t ON t."userId"=p."userId"
LEFT JOIN hiring_positions pos ON pos.id=p."positionId"
LEFT JOIN hiring_sectors s ON s.id=p."sectorId"
LEFT JOIN hiring_qualifications q ON q.id=p."qualificationId"
WHERE hi."requestId"=$1 AND hr."employerId"=$2 AND {shared} AND {same_employer}
  AND (hi."respondedAt" IS NULL OR hi."respondedAt" < LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours'))
ORDER BY hi."respondedAt" DESC, hi.id
