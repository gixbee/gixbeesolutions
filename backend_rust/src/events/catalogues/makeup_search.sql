
SELECT jsonb_build_object(
    'businessId', b.id, 'name', b.name, 'location', b.location,
    'description', b.description, 'specialty', b.specialty,
    'catalogue', jsonb_set(c.catalogue, '{items}', menu.items),
    'rating', reviews.rating, 'reviewCount', reviews.total,
    'reviewList', COALESCE(reviews.latest, '[]'::jsonb))
FROM covered c JOIN businesses b ON b.id=c.id
CROSS JOIN (SELECT $3::date AS day) requested
CROSS JOIN LATERAL (
    SELECT jsonb_agg(item ORDER BY ord) AS items
    FROM jsonb_array_elements(c.catalogue->'items') WITH ORDINALITY AS t(item,ord)
    WHERE item->'active' IS DISTINCT FROM 'false'::jsonb
) menu
CROSS JOIN LATERAL (
    SELECT round(avg(stars),1) AS rating, count(*) AS total,
           jsonb_agg(jsonb_build_object('name','Verified customer','stars',stars,'text',body)
                     ORDER BY seq) FILTER (WHERE seq <= 20) AS latest
    FROM (
        SELECT r.stars,r.body,row_number() OVER (ORDER BY r."createdAt" DESC,q.id) AS seq
        FROM event_quotes q JOIN event_makeup_reviews r ON r."quoteId"=q.id
        WHERE q."businessId"=b.id AND q."serviceType"='MAKEUP' AND q.status='COMPLETED'
    ) ranked
) reviews
WHERE b."ownerId"<>$4 AND ($5::uuid IS NULL OR b.id=$5) AND menu.items IS NOT NULL
  AND CASE $6::text
      WHEN 'PACKAGE' THEN EXISTS (
          SELECT FROM jsonb_array_elements(menu.items) item
          WHERE item->>'kind'='PACKAGE' AND item->>'gender'=$7
            AND item->>'packageCategory'=$8
            AND (cardinality($9::text[])=0 OR item->'eventsCovered' ?& $9)
            AND (item->>'price')::bigint BETWEEN $12::bigint AND $13::bigint
      )
      WHEN 'ITEM' THEN EXISTS (
          -- A salon may publish more than one variant of a service. Match
          -- the default (cheapest active) option once per requested category.
          SELECT FROM (
              SELECT min((item->>'price')::bigint) AS price
              FROM jsonb_array_elements(menu.items) item
              WHERE item->>'kind'='ITEM' AND item->>'audience'=$11
                AND item->>'categoryId'=ANY($10::text[])
              GROUP BY item->>'categoryId'
          ) selected
          HAVING count(*)=cardinality($10) AND sum(price) BETWEEN $12 AND $13
      )
      ELSE true END
  -- These full-day searches must also respect bookings for other services
  -- which conflict with a day-only makeup enquiry at submission time.
  AND ($3::date IS NULL OR (
      NOT EXISTS (
          SELECT FROM event_active_vendor_calendar e WHERE e."businessId"=b.id
            AND e."cancelledAt" IS NULL AND e.details->>'service' IS DISTINCT FROM 'MAKEUP'
            AND e."startAt" < ((requested.day + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
            AND e."endAt" > (requested.day::timestamp AT TIME ZONE 'Asia/Kolkata')
      )
      AND NOT EXISTS (
          SELECT FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
          WHERE q."businessId"=b.id AND q."serviceType" NOT IN ('MAKEUP','HALL')
            AND q.status IN ('CONFIRMED','CANCEL_REQUESTED') AND p."cancelledAt" IS NULL
            AND COALESCE(q."intervalStart",p."startTime") < ((requested.day + 1)::timestamp AT TIME ZONE 'Asia/Kolkata')
            AND COALESCE(q."intervalEnd",p."endTime") > (requested.day::timestamp AT TIME ZONE 'Asia/Kolkata')
      )
  ))
  AND ($3::date IS NULL OR
