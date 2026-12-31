, totals AS (
    SELECT count(*) FILTER (WHERE $9::text IS NULL OR status::text = $9) AS total,
           count(*) AS "ALL",
           count(*) FILTER (WHERE status = 'PENDING') AS "PENDING",
           count(*) FILTER (WHERE status = 'NEEDS_CHANGES') AS "NEEDS_CHANGES",
           count(*) FILTER (WHERE status = 'VERIFIED') AS "VERIFIED",
           count(*) FILTER (WHERE status = 'REJECTED') AS "REJECTED"
    FROM matching
), page AS (
    SELECT id FROM matching WHERE $9 IS NULL OR status::text = $9
    ORDER BY "createdAt" DESC, id DESC LIMIT $11 OFFSET $12
), details AS (
    SELECT b.id, b.name, b.type, b.location, b.description, b.status, b."createdAt",
           p.state_name AS "stateName", p.district_name AS "districtName", p.city_name AS "cityName",
           CASE WHEN nullif(b."documentUrl", '') IS NOT NULL THEN 'available' END AS "documentUrl",
           CASE WHEN $6 IS NULL THEN b."hiringProfile"
                ELSE jsonb_strip_nulls(jsonb_build_object('reviewNote', b."hiringProfile"->>'reviewNote'))
           END AS "hiringProfile",
           CASE WHEN $6 IS NULL THEN jsonb_build_object('name', u.name, 'id', u.id, 'phoneNumber', u."phoneNumber")
                ELSE jsonb_build_object('name', u.name) END AS owner,
           CASE WHEN t.id IS NOT NULL THEN jsonb_build_object('id', t.id, 'name', t.name) END AS team,
           coalesce((
               SELECT jsonb_agg(jsonb_build_object('id', c.category_id, 'name', c.category_name)
                                ORDER BY lower(c.category_name), c.category_id)
               FROM business_verification_business_categories c WHERE c.business_id = b.id
           ), '[]'::jsonb) AS categories
    FROM page JOIN businesses b ON b.id = page.id
    LEFT JOIN users u ON u.id = b."ownerId"
    LEFT JOIN legacy_cities city ON b."locationId" IS NULL AND city.city_id = b."cityId"
    LEFT JOIN verification_places p ON p.place_id = coalesce(b."locationId", city.place_id)
    LEFT JOIN business_verification_assignments a ON a.business_id = b.id
    LEFT JOIN verification_teams t ON t.id = a.team_id
)
SELECT jsonb_build_object(
    'items', coalesce((SELECT jsonb_agg(d ORDER BY d."createdAt" DESC, d.id DESC) FROM details d), '[]'::jsonb),
    'total', totals.total, 'counts', to_jsonb(totals) - 'total'
) FROM totals
