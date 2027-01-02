-- Used for discovery and requests or confirmations. The surrounding query supplies
-- the catalogue row c and the requested local day in requested.day.
(
  (requested.day - (now() AT TIME ZONE 'Asia/Kolkata')::date)
    BETWEEN COALESCE((c.catalogue->>'minNoticeDays')::int, CASE WHEN c."serviceType"='MAKEUP' THEN 2 ELSE 0 END)
        AND COALESCE((c.catalogue->>'maxAdvanceDays')::int, CASE WHEN c."serviceType"='MAKEUP' THEN 180 ELSE 730 END)
  AND (c."serviceType"<>'MAKEUP' OR NOT EXISTS (
      SELECT FROM event_makeup_days md WHERE md."businessId"=c."businessId"
        AND md.day=requested.day AND md.status<>'OPEN'
  ))
  AND (
    SELECT NOT COALESCE(bool_or(blocked),false)
       AND count(DISTINCT booking) < COALESCE((c.catalogue->>'maxBookingsPerDay')::int, CASE WHEN c."serviceType"='MAKEUP' THEN 3 ELSE 1 END)
    FROM (
      SELECT e.title = 'Unavailable' AS blocked,
             COALESCE(e.details->>'bookingId',e.id::text) AS booking
      FROM event_active_vendor_calendar e
      WHERE e."businessId"=c."businessId" AND e."cancelledAt" IS NULL
        AND e."startAt" < ((requested.day + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
        AND e."endAt" > (requested.day::timestamp AT TIME ZONE 'Asia/Kolkata')
      UNION ALL
      SELECT false, q.id::text
      FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
      WHERE q."businessId"=c."businessId" AND q."serviceType"=c."serviceType"
        AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')
        AND p."cancelledAt" IS NULL
        AND COALESCE(q."intervalStart",p."startTime") < ((requested.day + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
        AND COALESCE(q."intervalEnd",p."endTime") > (requested.day::timestamp AT TIME ZONE 'Asia/Kolkata')
    ) occupied
  )
)
