-- Separate literal and fuzzy searches so each can use its own trigram index.
-- UNION keeps a single result for a place that matches several aliases.
WITH hits AS (
    SELECT id FROM hiring_locations
    WHERE "isActive" AND kind = 'PLACE'
      AND (name || ' ' || "districtName" || ' ' || "stateName") ILIKE '%' || $1 || '%'
    UNION
    SELECT id FROM hiring_locations
    WHERE "isActive" AND kind = 'PLACE'
      AND name % $1 AND similarity(name, $1) > 0.35
    UNION
    SELECT "locationId" FROM hiring_location_aliases WHERE alias ILIKE '%' || $1 || '%'
    UNION
    SELECT "locationId" FROM hiring_location_aliases
    WHERE alias % $1 AND similarity(alias, $1) > 0.4
), ranked AS (
    SELECT l.id, l.name, l.kind, l."stateName", l."districtName", l.lat, l.lng,
           CASE
             WHEN lower(l.name) = lower($1) THEN 'EXACT'
             WHEN EXISTS (
               SELECT 1 FROM hiring_location_aliases a
               WHERE a."locationId" = l.id AND lower(a.alias) = lower($1)
             ) THEN 'ALIAS'
             ELSE 'SUGGESTION'
           END AS "matchKind"
    FROM hits JOIN hiring_locations l USING (id)
    WHERE l."isActive" AND l.kind = 'PLACE'
)
SELECT * FROM ranked
ORDER BY CASE "matchKind" WHEN 'EXACT' THEN 0 WHEN 'ALIAS' THEN 1 ELSE 2 END,
         similarity(name, $1) DESC, name, id
LIMIT $2 OFFSET $3
