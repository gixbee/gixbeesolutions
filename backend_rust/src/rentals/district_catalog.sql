-- Explicit coverage takes priority over the provider's registered address.
-- For older shops without configured areas, match their place or service city.
WITH district AS (
    SELECT id, name, "stateId", "stateName" FROM hiring_locations
    WHERE id = $1 AND kind = 'DISTRICT' AND "isActive"
), providers AS (
    SELECT b.id
    FROM businesses b CROSS JOIN district d
    LEFT JOIN cities c ON b."locationId" IS NULL AND c.id = b."cityId" AND c."isActive"
    LEFT JOIN verification_city_places v ON v.city_id = c.id
    LEFT JOIN hiring_locations p ON p.id = coalesce(b."locationId", v.place_id)
        AND p.kind = 'PLACE' AND p."isActive"
    WHERE b.type = 'RENTAL' AND b.status = 'VERIFIED' AND b."deletedAt" IS NULL
      AND CASE WHEN coalesce(b.rental_profile->'serviceAreaIds', '[]'::jsonb) <> '[]'::jsonb
          THEN b.rental_profile->'serviceAreaIds' ?| ARRAY[d.id, d."stateId"]::text[]
          ELSE p."districtId" = d.id OR (
              v.place_id IS NULL AND lower(btrim(c.name)) = lower(d.name)
              AND lower(d."stateName") = CASE lower(btrim(c.state))
                  WHEN 'keralam' THEN 'kerala' ELSE lower(btrim(c.state)) END
          )
      END
), page AS MATERIALIZED (
    SELECT i.id, i."businessId", count(*) OVER (PARTITION BY i."businessId") AS stock
    FROM rental_items i JOIN providers b ON b.id = i."businessId"
    WHERE {stock}
    ORDER BY i."createdAt" DESC, i.id LIMIT $2 OFFSET $3
), cards AS MATERIALIZED (
    SELECT b.id, jsonb_build_object(
        'id', b.id, 'name', b.name, 'location', b.location,
        'status', b.status, 'specialty', b.specialty, 'description', b.description,
        'openingHours', b.rental_profile->>'openingHours',
        'photos', coalesce(b.rental_profile->'photos', '[]'::jsonb),
        'serviceAreas', ARRAY(
            SELECT a.name FROM jsonb_array_elements_text(b.rental_profile->'serviceAreaIds') AS area(id)
            JOIN hiring_locations a ON a.id = area.id
            WHERE a.kind IN ('STATE','DISTRICT') AND a."isActive" ORDER BY a.name
        )
    ) AS card
    FROM businesses b WHERE b.id IN (SELECT "businessId" FROM page)
)
SELECT jsonb_build_object(
    'id', i.id, 'businessId', p."businessId", 'name', i.name, 'category', i.category,
    'description', i.description, 'condition', i.condition, 'imageUrl', i."imageUrl",
    'imageUrls', i."imageUrls", 'quantity', i.quantity, 'minHoursToRent', i."minHoursToRent",
    'hourlyRate', i."hourlyRate"::text, 'dailyRate', i."dailyRate"::text, 'rentalTerms', i."rentalTerms",
    'store', c.card || jsonb_build_object('itemCount', p.stock)
)
FROM page p JOIN rental_items i ON i.id = p.id JOIN cards c ON c.id = p."businessId"
ORDER BY i."createdAt" DESC, i.id
