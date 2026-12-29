(SELECT COUNT(*)::integer
 FROM hiring_interests i
 WHERE i."requestId"=hr.id AND i.response='INTERESTED'
   AND (i.progress->>'sharedWith' IS NULL OR i.progress->>'sharedWith'=hr."employerId"::text)
   AND (i."respondedAt" IS NULL OR i."respondedAt"<LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours'))
   AND (COALESCE(i.progress->>'stage','')<>'WITHDRAWN'
        OR (i.progress->>'withdrawnAt')::timestamptz>=LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours')))
