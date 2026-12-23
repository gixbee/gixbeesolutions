WITH matches AS (
  SELECT id FROM hiring_locations WHERE lower(name)=lower($1) AND lower("stateName")=lower($2)
    AND kind='PLACE' AND "isActive"
  UNION
  SELECT "locationId" FROM hiring_location_aliases WHERE lower(alias)=lower($1)
  UNION
  -- Older business clients send only the selected ID and coordinates.
  SELECT $5::varchar WHERE $5::varchar IS NOT NULL
)
SELECT jsonb_build_object('id',p.id,'name',p.name,'districtName',p."districtName",
    'stateName',p."stateName",'lat',p.lat,'lng',p.lng)
FROM matches JOIN hiring_locations p USING(id)
WHERE p."isActive" AND p.kind='PLACE'
  AND ($5::varchar IS NOT NULL OR lower(p."stateName")=lower($2))
  AND p.lat BETWEEN -90 AND 90 AND p.lng BETWEEN -180 AND 180
  AND (p.lat <> 0 OR p.lng <> 0)
  AND 2*6371*asin(sqrt(least(1.0,
    sin(radians(p.lat-$3::float8)/2)^2 +
    cos(radians(p.lat))*cos(radians($3))*sin(radians(p.lng-$4::float8)/2)^2))) <= 15
LIMIT 2
