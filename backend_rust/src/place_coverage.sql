WITH selected AS (
  SELECT id, name, "stateName" FROM hiring_locations
  WHERE id=$1 AND kind='PLACE' AND "isActive" AND lat IS NOT NULL AND lng IS NOT NULL
    AND btrim("stateName") <> ''
), candidates AS (
  SELECT c.id, c."isActive", lower(btrim(c.name)) AS key
  FROM selected p JOIN cities c ON lower(btrim(c.state))=lower(p."stateName")
  WHERE lower(btrim(c.name))=lower(p.name) OR EXISTS (
    SELECT 1 FROM hiring_location_aliases a
    WHERE a."locationId"=p.id AND lower(a.alias)=lower(btrim(c.name)))
)
SELECT (SELECT c.id FROM candidates c
        WHERE c."isActive" AND (SELECT count(*) FROM candidates)=1
          AND NOT EXISTS (
            SELECT 1 FROM hiring_locations other
            WHERE other.kind='PLACE' AND other."isActive" AND other.id<>p.id
              AND lower(other."stateName")=lower(p."stateName")
              AND lower(other.name)=c.key
            UNION ALL
            SELECT 1 FROM hiring_location_aliases a
            JOIN hiring_locations other ON other.id=a."locationId"
            WHERE lower(a.alias)=c.key AND other.id<>p.id
              AND other.kind='PLACE' AND other."isActive"
              AND lower(other."stateName")=lower(p."stateName")))
FROM selected p
