WITH available AS (
    SELECT DISTINCT team_id FROM verification_active_members
    WHERE $1::uuid IS NULL OR staff_id = $1
), catalogue(id, business_type) AS (
    -- Reuse the same service and shop codes that the registration API accepts.
    SELECT unnest($2::text[]), 'SERVICE'
    UNION ALL
    SELECT upper(unnest($3::text[])), 'SHOP'
    UNION ALL
    VALUES ('HIRING','HIRING'), ('EQUIPMENT','RENTAL'), ('CARS','RENTAL'),
           ('TRAVELLERS','RENTAL'), ('VEHICLE','RENTAL')
), categories AS (
    SELECT id, coalesce(c.name, business_verification_category_name(id, NULL)) AS name,
           coalesce(k.business_type, c.business_type) AS "businessType"
    FROM catalogue k FULL JOIN business_verification_categories c USING (id)
    -- Show standard filters even in an empty queue. Surface additional codes
    -- only when registered or in the active master.
    WHERE id <> 'RENTAL' AND (c.id IS NOT NULL OR (
        id NOT IN ('DJ','MEHENDI','INVITATIONS','AUTO','BRIDAL','BEAUTY','VEHICLE')
        AND NOT EXISTS (SELECT FROM business_verification_category_rules r WHERE r.id = k.id)
    ))
)
SELECT jsonb_build_object(
    'states', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'name', name)
                             ORDER BY lower(name), id)
                        FROM hiring_locations WHERE kind = 'STATE' AND "isActive"), '[]'::jsonb),
    'categories', coalesce((SELECT jsonb_agg(c ORDER BY lower(c.name), c.id)
                            FROM categories c), '[]'::jsonb),
    'teams', coalesce((SELECT jsonb_agg(jsonb_build_object(
                         'id', t.id, 'name', t.name, 'canAssign', a.team_id IS NOT NULL)
                         ORDER BY lower(t.name), t.id)
                       FROM verification_teams t LEFT JOIN available a ON a.team_id = t.id
                       WHERE $1 IS NULL OR a.team_id IS NOT NULL), '[]'::jsonb)
)
