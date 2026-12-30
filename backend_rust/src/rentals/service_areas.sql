-- $3 is the selected service city, distinct from a hiring place ID.
-- Match event catalogue geography including aliases and the Keralam spelling.
WITH city AS (
  SELECT id, lower(btrim(name)) AS city_key,
         CASE lower(btrim(state)) WHEN 'keralam' THEN 'kerala'
              ELSE lower(btrim(state)) END AS state_key
  FROM cities WHERE id=$3::uuid AND "isActive"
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
), stores AS (
  SELECT b.id, b.name, b.location, b."cityId", b.phone, b.status, b."createdAt", b.rental_profile,
         (b."cityId"=$3::uuid OR b.rental_profile->'serviceAreaIds' ?| ARRAY(SELECT id FROM areas)) AS serves
  FROM businesses b
  WHERE b.type='RENTAL' AND b.status='VERIFIED' AND b."deletedAt" IS NULL
)
