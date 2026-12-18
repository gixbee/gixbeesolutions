{common}, matching AS (
    SELECT * FROM people
    WHERE matches OR ($9 IS NULL AND $10 IS NULL AND $11 IS NULL AND $12 IS NULL AND $13 IS NULL)
), page AS (
    SELECT * FROM matching ORDER BY "createdAt" DESC, id DESC LIMIT $15 OFFSET $16
), stats AS (
    SELECT count(*) AS total, count(*) FILTER (WHERE NOT suspended) AS active,
           count(*) FILTER (WHERE suspended) AS suspended,
           count(*) FILTER (WHERE modules IS NOT NULL) AS restricted,
           jsonb_build_object(
               'business', count(*) FILTER (WHERE 'business' = ANY(modules)),
               'instant_help', count(*) FILTER (WHERE 'instant_help' = ANY(modules)),
               'earn_hourly', count(*) FILTER (WHERE 'earn_hourly' = ANY(modules)),
               'hire_service', count(*) FILTER (WHERE 'hire_service' = ANY(modules)),
               'find_job', count(*) FILTER (WHERE 'find_job' = ANY(modules))
           ) AS modules
    FROM matching
), blocks AS (
    SELECT * FROM logs WHERE action = 'block' ORDER BY created_at DESC, id DESC LIMIT 5
), restores AS (
    -- An expiry under another live restriction belongs in the audit only.
    SELECT * FROM logs WHERE action IN ('restore', 'expire') AND new_status = 'enabled'
    ORDER BY created_at DESC, id DESC LIMIT 5
), expiring AS (
    SELECT r.id, r.expires_at, {block} || jsonb_build_object('name', u.name) AS item
    FROM live r JOIN matching m ON m.id = r.user_id JOIN users u ON u.id = r.user_id
    WHERE r.matches AND r.expires_at <= now() + interval '24 hours'
    ORDER BY r.expires_at, r.id LIMIT 5
), page_items AS (
    SELECT jsonb_agg(jsonb_build_object(
        'id', u.id, 'name', u.name, 'mobile', u."phoneNumber",
        'profileImageUrl', coalesce(nullif(u."profileImageUrl", ''), t."photoUrl"),
        'createdAt', u."createdAt", 'state', g.state, 'district', g.district, 'city', g.city,
        'suspended', p.suspended, 'restrictions', coalesce(a.items, '[]')
    ) ORDER BY p."createdAt" DESC, p.id DESC) AS items
    FROM page p JOIN users u ON u.id = p.id
    LEFT JOIN talent_profiles t ON t."userId" = p.id
    LEFT JOIN LATERAL (
        SELECT state, district, city FROM matching_places
        WHERE user_id = p.id AND coalesce(state, district, city) IS NOT NULL
        ORDER BY priority, created_at DESC, id LIMIT 1
    ) g ON true
    -- Return every active control on matched users, even when filtering by
    -- one scope. A different restriction may survive a manual restoration.
    LEFT JOIN (
        SELECT r.user_id, jsonb_agg({block} ORDER BY r.starts_at DESC, r.id DESC) AS items
        FROM live r JOIN page p2 ON p2.id = r.user_id GROUP BY r.user_id
    ) a ON a.user_id = p.id
)
SELECT jsonb_build_object(
    'total', s.total, 'stats', to_jsonb(s), 'items', coalesce(p.items, '[]'),
    'recentBlocks', coalesce((SELECT jsonb_agg(item ORDER BY created_at DESC, id DESC) FROM blocks), '[]'),
    'recentRestores', coalesce((SELECT jsonb_agg(item ORDER BY created_at DESC, id DESC) FROM restores), '[]'),
    'expiring', coalesce((SELECT jsonb_agg(item ORDER BY expires_at, id) FROM expiring), '[]')
)
FROM stats s CROSS JOIN page_items p
