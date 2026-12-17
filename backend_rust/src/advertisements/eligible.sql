-- A selected pin with no trusted place must not inherit a different saved address.
WITH saved AS (
    SELECT "locationId", "cityId" FROM addresses
    WHERE NOT $4 AND "userId" = $1 AND ("locationId" IS NOT NULL OR "cityId" IS NOT NULL)
    ORDER BY (lower(btrim(label)) = 'home') DESC NULLS LAST, "createdAt" DESC, id
    LIMIT 1
), origin AS (
    SELECT CASE WHEN $4 THEN $2::varchar
                WHEN EXISTS (SELECT FROM saved) THEN (SELECT "locationId" FROM saved)
                ELSE (SELECT "locationId" FROM talent_profiles WHERE "userId" = $1)
           END AS place_id,
           CASE WHEN $4 THEN $3::uuid ELSE (SELECT "cityId" FROM saved) END AS city_id
), city AS (
    SELECT lower(btrim(c.name)) AS name, lower(btrim(c.state)) AS state
    FROM origin o JOIN cities c ON c.id = o.city_id
    WHERE o.place_id IS NULL AND c."isActive"
), candidates AS (
    SELECT place_id AS id FROM origin WHERE place_id IS NOT NULL
    UNION
    SELECT p.id FROM city c JOIN hiring_locations p
      ON lower(p.name) = c.name AND lower(p."stateName") = c.state
    WHERE p.kind = 'PLACE' AND p."isActive"
    UNION
    SELECT p.id FROM city c
    JOIN hiring_location_aliases l ON lower(l.alias) = c.name
    JOIN hiring_locations p ON p.id = l."locationId" AND lower(p."stateName") = c.state
    WHERE p.kind = 'PLACE' AND p."isActive"
), audience AS (
    -- Service cities and geographic places are independent masters. Never pick
    -- an arbitrary district from a repeated town name or an alias collision.
    SELECT s.id AS state_id, d.id AS district_id
    FROM candidates c
    JOIN hiring_locations p ON p.id = c.id AND p.kind = 'PLACE' AND p."isActive"
    JOIN hiring_locations s ON s.id = p."stateId" AND s.kind = 'STATE' AND s."isActive"
    LEFT JOIN hiring_locations d ON d.id = p."districtId" AND d.kind = 'DISTRICT'
          AND d."stateId" = s.id AND d."isActive"
    WHERE (SELECT count(*) FROM candidates) = 1
)
SELECT a.id, a.title, a.description, a.revision, a.redirect_url,
       (a.end_date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata' AS expires_at
FROM advertisements a
WHERE a.is_active AND ($5::uuid IS NULL OR a.id = $5)
  AND (statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date BETWEEN a.start_date AND a.end_date
  AND (a.all_states OR EXISTS (
      SELECT FROM advertisement_targets t JOIN audience g ON t.state_id = g.state_id
      WHERE t.ad_id = a.id AND (t.district_id IS NULL OR t.district_id = g.district_id)
  ))
ORDER BY a.priority DESC, a.created_at DESC, a.id
