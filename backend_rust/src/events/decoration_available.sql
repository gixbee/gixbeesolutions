-- Used for discovery and interest submission. The surrounding query supplies
-- the catalogue row c and the optional requested local day in $3.
(
  ($3::date - (now() AT TIME ZONE 'Asia/Kolkata')::date)
    BETWEEN COALESCE((c.catalogue->>'minNoticeDays')::int,0)
        AND COALESCE((c.catalogue->>'maxAdvanceDays')::int,730)
  AND (
    SELECT NOT COALESCE(bool_or(blocked),false)
       AND count(*) < COALESCE((c.catalogue->>'maxBookingsPerDay')::int,1)
    FROM (
      SELECT e.title = 'Unavailable' AS blocked
      FROM event_vendor_calendar e
      WHERE e."businessId"=c."businessId" AND e."cancelledAt" IS NULL
        AND e."startAt" < (($3::date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
        AND e."endAt" > ($3::date::timestamp AT TIME ZONE 'Asia/Kolkata')
      UNION ALL
      SELECT false
      FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
      WHERE q."businessId"=c."businessId" AND q."serviceType"='DECORATION'
        AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')
        AND p."cancelledAt" IS NULL
        AND COALESCE(q."intervalStart",p."startTime") < (($3::date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
        AND COALESCE(q."intervalEnd",p."endTime") > ($3::date::timestamp AT TIME ZONE 'Asia/Kolkata')
    ) occupied
  )
)
