-- Physical addresses and a worker's saved place are independent candidates.
-- Match all requested dimensions on one candidate. Never join fragments of
-- different addresses or infer a district from an ambiguous city name.
WITH places AS NOT MATERIALIZED (
    SELECT x.*, coalesce(nullif(s.name, ''), nullif(p."stateName", ''), nullif(c.state, '')) AS state,
        coalesce(nullif(d.name, ''), nullif(p."districtName", '')) AS district,
        coalesce(CASE WHEN p.kind = 'PLACE' THEN nullif(p.name, '') END, nullif(c.name, '')) AS city
    FROM (
        SELECT "userId" AS user_id, "locationId" AS place_id, "cityId" AS city_id,
               CASE WHEN lower(btrim(label)) = 'home' THEN 1 ELSE 2 END AS priority,
               "createdAt" AS created_at, id
        FROM addresses WHERE "locationId" IS NOT NULL OR "cityId" IS NOT NULL
        UNION ALL
        SELECT "userId", "locationId", NULL, 3, "createdAt", id
        FROM talent_profiles WHERE "locationId" IS NOT NULL
    ) x
    LEFT JOIN hiring_locations p ON p.id = x.place_id
    LEFT JOIN hiring_locations s ON s.id = CASE WHEN p.kind = 'STATE' THEN p.id ELSE p."stateId" END
    LEFT JOIN hiring_locations d ON d.id = CASE WHEN p.kind = 'DISTRICT' THEN p.id ELSE p."districtId" END
    LEFT JOIN cities c ON c.id = x.city_id
), matching_places AS NOT MATERIALIZED (
    SELECT * FROM places
    WHERE ($5::text = '' OR strpos(lower(state), lower($5)) > 0)
      AND ($6::text = '' OR strpos(lower(district), lower($6)) > 0)
      AND ($7::text = '' OR strpos(lower(city), lower($7)) > 0)
), live AS (
    SELECT r.*, ({predicate}) AS matches
    FROM user_access_restrictions r
    WHERE r.ended_at IS NULL AND (r.expires_at IS NULL OR r.expires_at > now())
      AND ($4::uuid IS NULL OR r.user_id = $4)
), controls AS (
    SELECT user_id, bool_or(scope = 'account') AS suspended,
           array_agg(DISTINCT scope) FILTER (WHERE scope <> 'account') AS modules,
           bool_or(matches) AS matches
    FROM live GROUP BY user_id
), people AS NOT MATERIALIZED (
    SELECT u.id, u."createdAt", coalesce(c.suspended, false) AS suspended, c.modules, c.matches
    FROM users u LEFT JOIN controls c ON c.user_id = u.id
    WHERE ($4 IS NULL OR u.id = $4)
      AND ($1::text = '' OR strpos(lower(u.name), lower($1)) > 0
           OR strpos(u.id::text, lower($1)) > 0
           OR strpos(translate(u."phoneNumber", ' +().-/', ''), nullif(translate($1, ' +().-/', ''), '')) > 0)
      AND ($2::text = '' OR lower(u.name) LIKE '%' || lower($2) || '%' ESCAPE '!')
      AND ($3::text = '' OR strpos(translate(u."phoneNumber", ' +().-/', ''), nullif(translate($3, ' +().-/', ''), '')) > 0)
      AND (($5 = '' AND $6 = '' AND $7 = '') OR EXISTS (
          SELECT FROM matching_places p WHERE p.user_id = u.id
      ))
      AND ($8::text IS NULL OR coalesce(c.suspended, false) = ($8 = 'suspended'))
), logs AS NOT MATERIALIZED (
    SELECT r.id, r.created_at, r.action, r.new_status,
        {block} || jsonb_build_object('name', u.name, 'restrictionId', r.restriction_id,
            'action', r.action, 'previousStatus', r.previous_status, 'newStatus', r.new_status,
            'createdAt', r.created_at) AS item
    FROM user_access_audit r LEFT JOIN users u ON u.id = r.user_id
    WHERE {predicate}
      AND ($14::text IS NULL OR r.action = $14)
      AND ($4 IS NULL OR r.user_id = $4)
      -- Preserve historical entries even after an account is removed.
      AND ((($1 = '' OR strpos(r.user_id::text, lower($1)) > 0)
            AND $2 = '' AND $3 = '' AND $5 = '' AND $6 = '' AND $7 = '' AND $8 IS NULL)
           OR EXISTS (SELECT FROM people p WHERE p.id = r.user_id))
)
