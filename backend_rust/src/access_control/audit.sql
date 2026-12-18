, page AS (
    SELECT * FROM logs ORDER BY created_at DESC, id DESC LIMIT $15 OFFSET $16
)
SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM logs),
    'items', coalesce(jsonb_agg(item ORDER BY created_at DESC, id DESC), '[]')
)
FROM page
