-- Shared by the queue and assignment. Do not join categories here: a business
-- offering several matching services must contribute only once to every count.
WITH matching AS (
    SELECT b.id, b.status, b."createdAt"
    FROM businesses b
    LEFT JOIN business_verification_assignments a ON a.business_id = b.id
    LEFT JOIN verification_city_places city ON $1::text IS NOT NULL
         AND b."locationId" IS NULL AND city.city_id = b."cityId"
    WHERE b."deletedAt" IS NULL AND ($1::text IS NULL OR EXISTS (
        SELECT FROM verification_places p
        WHERE p.place_id = coalesce(b."locationId", city.place_id) AND p.state_id = $1
          AND ($2::text IS NULL OR p.district_id = $2)
          AND ($3::text IS NULL OR p.place_id = $3)
    ))
    AND (cardinality($4::text[]) = 0 OR EXISTS (
        SELECT FROM business_verification_business_categories c
        WHERE c.business_id = b.id AND c.category_id = ANY($4)
    ))
    AND ($5::text = '' OR strpos(lower(b.name), lower($5)) > 0 OR b.id::text = lower($5))
    AND ($6::uuid IS NULL OR EXISTS (
        SELECT FROM verification_active_members m
        WHERE m.team_id = a.team_id AND m.staff_id = $6
    ))
    AND ($7::uuid IS NULL OR a.team_id = $7)
    AND (NOT $8 OR a.team_id IS NULL)
)
