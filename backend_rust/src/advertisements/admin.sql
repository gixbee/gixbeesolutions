WITH state_targets AS (
    SELECT ad_id, state_id,
           coalesce(jsonb_agg(district_id ORDER BY district_id)
                    FILTER (WHERE district_id IS NOT NULL), '[]'::jsonb) AS districts
    FROM advertisement_targets
    GROUP BY ad_id, state_id
), targeting AS (
    SELECT ad_id, jsonb_agg(jsonb_build_object(
        'stateId', state_id, 'districtIds', districts
    ) ORDER BY state_id) AS targets
    FROM state_targets GROUP BY ad_id
), performance AS (
    SELECT ad_id, count(*) AS impressions, count(*) FILTER (WHERE clicked) AS clicks
    FROM advertisement_views GROUP BY ad_id
)
SELECT a.id, a.revision, jsonb_build_object(
    'id', a.id, 'title', a.title, 'description', a.description,
    'redirectUrl', a.redirect_url, 'startDate', a.start_date, 'endDate', a.end_date,
    'isActive', a.is_active, 'priority', a.priority, 'allStates', a.all_states,
    'targets', coalesce(t.targets, '[]'::jsonb), 'impressions', coalesce(p.impressions, 0),
    'clicks', coalesce(p.clicks, 0),
    'status', CASE
        WHEN NOT a.is_active THEN 'disabled'
        WHEN a.start_date > (now() AT TIME ZONE 'Asia/Kolkata')::date THEN 'scheduled'
        WHEN a.end_date < (now() AT TIME ZONE 'Asia/Kolkata')::date THEN 'expired'
        ELSE 'active'
    END
)
FROM advertisements a
LEFT JOIN targeting t ON t.ad_id = a.id
LEFT JOIN performance p ON p.ad_id = a.id
ORDER BY a.priority DESC, a.created_at DESC, a.id
