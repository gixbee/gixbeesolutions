-- Resolve the same active place hierarchy as business verification. An explicit
-- unknown pin must never fall back to an unrelated saved location.
WITH districts AS MATERIALIZED (
    SELECT d.id, d.name, s.id AS state_id, s.name AS state_name
    FROM hiring_locations d
    JOIN hiring_locations s ON s.id = d."stateId" AND s.kind = 'STATE' AND s."isActive"
    WHERE d.kind = 'DISTRICT' AND d."isActive"
), saved AS (
    SELECT "locationId", "cityId" FROM addresses
    WHERE $6::boolean AND "userId" = $1 AND ("locationId" IS NOT NULL OR "cityId" IS NOT NULL)
    ORDER BY (lower(btrim(label)) = 'home') DESC NULLS LAST, "createdAt" DESC, id
    LIMIT 1
), origin AS (
    SELECT CASE
        WHEN NOT $6 THEN $3::text
        WHEN EXISTS (SELECT FROM saved) THEN (SELECT "locationId" FROM saved)
        ELSE (SELECT "locationId" FROM talent_profiles WHERE "userId" = $1)
    END AS place_id, COALESCE($4, (SELECT "cityId" FROM saved)) AS city_id
), selected AS MATERIALIZED (
    SELECT id FROM districts
    WHERE id = COALESCE($2, (
        SELECT p.district_id FROM origin o
        LEFT JOIN verification_city_places c ON o.place_id IS NULL AND c.city_id = o.city_id
        JOIN verification_places p ON p.place_id = COALESCE(o.place_id, c.place_id)
    ))
), shops AS (
    SELECT b.id, b.name, b.location, b.phone, b.description, b.shop_photos,
           b.shop_opening_hours, b."hiringProfile"->>'shopCategory' AS category,
           b."ownerId" = $1 AS is_owner, p.district_id
    FROM businesses b
    LEFT JOIN verification_city_places c ON b."locationId" IS NULL AND c.city_id = b."cityId"
    JOIN verification_places p ON p.place_id = COALESCE(b."locationId", c.place_id)
    WHERE b.type = 'SHOP' AND b.status = 'VERIFIED' AND b."deletedAt" IS NULL
      AND p.district_id = (SELECT id FROM selected)
      AND ($5::uuid IS NULL OR b.id = $5)
), listings AS (
    SELECT b.*, feed.offers, feed.packages, feed.refresh_at
    FROM shops b
    CROSS JOIN LATERAL (
        -- A published batch replaces its source walk-in listing while claiming
        -- is live. Keep sold-out and paused batches visible for the status UI.
        WITH live AS MATERIALIZED (
            SELECT o.*, CASE WHEN o."claimMode" = 'CLAIM'
                    THEN least(o."claimLimit", p.coupons_per_batch) ELSE 0 END AS total,
                   least(o."endsAt", CASE WHEN s.status = 'ACTIVE' THEN s.expires_at END) AS refresh_at
            FROM shop_live_offers(b.id) o
            CROSS JOIN shop_current_plan(b.id) s
            JOIN shop_subscription_plans p ON p.code = s.plan_code
            WHERE NOT o.draft
              AND (o."claimMode" = 'DISPLAY' OR (p.redeem AND p.coupons_per_batch > 0
                AND s.expires_at >= least(o."endsAt", shop_day_start() + interval '24 hours')))
        )
        SELECT jsonb_agg(jsonb_build_object(
            'id', o.id, 'businessId', b.id, 'businessName', b.name, 'category', o.category,
            'kind', o.kind, 'claimMode', o."claimMode", 'title', o.title,
            'discount', o.discount, 'offerSummary', o.discount,
            'exclusionNote', o.terms->>'exclusion_note', 'terms', o.terms, 'scenarioType', o.scenario_type,
            'code', CASE WHEN o."claimMode" = 'DISPLAY' THEN o.code END,
            'endsAt', o."endsAt", 'refreshAt', o.refresh_at, 'validFrom', o.valid_from,
            'validUntil', o.valid_until, 'serviceDate', o.service_date,
            'paused', o.paused, 'total', o.total, 'sourceOfferId', o.source_offer_id,
            'available', CASE WHEN o.total > 0 THEN greatest(0, o.total - (
                SELECT count(*) FROM shop_offer_claims c
                WHERE c."offerId" = o.id AND c."cancelledAt" IS NULL
            )) ELSE 0 END
        ) ORDER BY o."createdAt" DESC, o.id) FILTER (WHERE o.kind <> 'PACKAGE') AS offers,
        jsonb_agg(jsonb_build_object('id', o.id, 'title', o.title, 'discount', o.discount, 'kind', o.kind)
            ORDER BY o."createdAt" DESC, o.id) FILTER (WHERE o.kind = 'PACKAGE') AS packages,
        min(o.refresh_at) AS refresh_at
        FROM live o WHERE NOT EXISTS (
            SELECT FROM live batch WHERE batch.source_offer_id = o.id AND NOT batch.paused
        )
    ) feed
)
SELECT jsonb_build_object(
    'districtId', (SELECT id FROM selected),
    'districts', COALESCE((SELECT jsonb_agg(jsonb_build_object(
        'id', id, 'name', name, 'stateId', state_id, 'stateName', state_name
    ) ORDER BY state_name, name, id) FROM districts), '[]'::jsonb),
    'serverNow', statement_timestamp(),
    'serviceDate', (statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date,
    'refreshAt', least(shop_day_start() + interval '24 hours', min(b.refresh_at)),
    'shops', COALESCE(jsonb_agg(jsonb_build_object(
        'id', b.id, 'name', b.name, 'category', b.category, 'location', b.location,
        'districtId', b.district_id, 'photos', b.shop_photos, 'openingHours', b.shop_opening_hours,
        'phone', b.phone, 'description', b.description, 'isOwner', b.is_owner,
        'offers', COALESCE(b.offers, '[]'::jsonb), 'packages', COALESCE(b.packages, '[]'::jsonb)
    ) ORDER BY lower(b.name), b.id), '[]'::jsonb)
) FROM listings b
