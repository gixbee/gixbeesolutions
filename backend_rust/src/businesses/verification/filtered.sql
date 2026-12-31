-- Shared by the queue and assignment. Do not join categories here: a business
-- offering several matching services must contribute only once to every count.
-- A prepared query can otherwise resolve every legacy city once per business,
-- even on the All tab. Reuse the same unique matches for the page details.
WITH legacy_cities AS MATERIALIZED (
    SELECT city_id, place_id FROM verification_city_places
), matching AS (
    SELECT b.id, b.status, b."createdAt"
    FROM businesses b
    LEFT JOIN business_verification_assignments a ON a.business_id = b.id
    LEFT JOIN legacy_cities city ON $1::text IS NOT NULL
         AND b."locationId" IS NULL AND city.city_id = b."cityId"
    WHERE b."deletedAt" IS NULL AND ($1::text IS NULL OR EXISTS (
        SELECT FROM verification_places p
        WHERE p.place_id = coalesce(b."locationId", city.place_id) AND p.state_id = $1
          AND ($2::text IS NULL OR p.district_id = $2)
          AND ($3::text IS NULL OR p.place_id = $3)
    ))
    AND ($10::text IS NULL OR b.type = $10::text::businesses_type_enum)
    AND (cardinality($4::text[]) = 0 OR EXISTS (
        SELECT FROM business_verification_business_categories c
        -- Restrict the category lookup as well, so a shop or service search
        -- never needs to classify an unrelated rental fleet.
        WHERE ($10::text IS NULL OR c.business_type = $10)
          AND c.business_id = b.id AND c.category_id = ANY($4)
    ))
    AND ($5::text = '' OR strpos(lower(b.name), lower($5)) > 0 OR b.id::text = lower($5))
    AND ($6::uuid IS NULL OR EXISTS (
        SELECT FROM verification_active_members m
        WHERE m.team_id = a.team_id AND m.staff_id = $6
    ))
    AND ($7::uuid IS NULL OR a.team_id = $7)
    AND (NOT $8 OR a.team_id IS NULL)
)
