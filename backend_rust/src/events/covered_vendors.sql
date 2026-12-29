-- Shared by catalogue discovery and named-provider requests.
-- $1 is the service, $2 is an enabled service city (not a place ID).
WITH city AS (
  SELECT id, lower(btrim(name)) AS city_key,
         CASE lower(btrim(state)) WHEN 'keralam' THEN 'kerala'
              ELSE lower(btrim(state)) END AS state_key
  FROM cities WHERE id=$2::uuid AND "isActive"
), places AS (
  SELECT p."districtId" AS district_id
  FROM city s JOIN hiring_locations p
    ON lower(p.name)=s.city_key AND lower(p."stateName")=s.state_key
  WHERE p.kind='PLACE' AND p."isActive"
  UNION
  SELECT p."districtId"
  FROM city s JOIN hiring_location_aliases a ON lower(a.alias)=s.city_key
  JOIN hiring_locations p ON p.id=a."locationId" AND lower(p."stateName")=s.state_key
  WHERE p.kind='PLACE' AND p."isActive"
), areas AS (
  -- Accept only an unambiguous district. A legacy city with no mapped
  -- place can still match an identically named district in its own state.
  SELECT a.id::text FROM hiring_locations a CROSS JOIN city s
  WHERE a."isActive" AND (
    (a.kind='STATE' AND lower(btrim(a.name))=s.state_key)
    OR (a.kind='DISTRICT' AND lower(btrim(a."stateName"))=s.state_key AND (
      a.id=(SELECT min(district_id) FROM places HAVING count(*)=1)
      OR (NOT EXISTS (SELECT 1 FROM places WHERE district_id IS NOT NULL)
          AND lower(btrim(a.name))=s.city_key)
    ))
  )
), covered AS (
  SELECT b.id, c."businessId", c."serviceType", c.catalogue
  FROM city s CROSS JOIN businesses b
  LEFT JOIN event_service_catalogues c ON c."businessId"=b.id AND c."serviceType"=$1
  WHERE b.type='SERVICE' AND b.status='VERIFIED' AND b."deletedAt" IS NULL
    AND (b."serviceType"::text=$1 OR b."eventServices" ? $1)
    AND (b."cityId"=s.id OR c.catalogue->'serviceCityIds' ? s.id::text
         OR c.catalogue->'serviceAreaIds' ?| ARRAY(SELECT id FROM areas))
)
