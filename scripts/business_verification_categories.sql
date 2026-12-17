-- Apply after azure_seed_masters.sql, azure_remaining_schema.sql and v147_gaps.sql.
BEGIN;

-- Master Entries stores a display label and an internal value. A value has one
-- filter ID across all cities, even if the label changes. Escape the two reserved
-- characters so a list of filter IDs can be sent as a comma-separated parameter.
CREATE OR REPLACE FUNCTION business_verification_category_id(code text)
RETURNS text LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
  -- Registration codes predate the human-readable category names in the master.
  SELECT CASE upper(nullif(btrim(code), ''))
    WHEN 'HIRE' THEN 'HIRING'
    WHEN 'FOR HIRE' THEN 'HIRING'
    WHEN 'WEDDING HALLS / CONVENTION CENTRES' THEN 'HALL'
    WHEN 'DECORATORS' THEN 'DECORATION'
    WHEN 'MEDICAL / SURGICAL SHOPS' THEN 'MEDICAL'
    WHEN 'OPTICAL SHOPS' THEN 'OPTICALS'
    WHEN 'DENTAL CLINICS' THEN 'DENTAL'
    WHEN 'GYMS' THEN 'FITNESS'
    ELSE replace(replace(upper(nullif(btrim(code), '')), '%', '%25'), ',', '%2C')
  END
$$;

-- Keep disabled scopes here. They must override the legacy fallback. Prefer
-- an active entry within a duplicated scope and the global label for the list.
CREATE OR REPLACE VIEW business_verification_category_rules AS
WITH scoped AS (
  SELECT business_verification_category_id(coalesce(nullif(btrim(value), ''), label)) AS id,
         "cityId" AS city_id, bool_or("isActive") AS active,
         min(coalesce(nullif(btrim(label), ''), btrim(value))) FILTER (WHERE "isActive") AS name
  FROM master_entries
  WHERE type = 'CATEGORY'
  GROUP BY 1, 2
)
SELECT id, coalesce(max(name) FILTER (WHERE city_id IS NULL), min(name)) AS name,
       jsonb_object_agg(coalesce(city_id::text, '*'), active) AS scopes
FROM scoped
WHERE id IS NOT NULL
GROUP BY id;

-- Compute the set of codes once per distinct registration profile. This avoids
-- expanding the same service array on every row during category filtering.
CREATE OR REPLACE VIEW business_verification_sources AS
SELECT b.id AS business_id, b."cityId" AS city_id,
       coalesce(CASE b.type::text
           WHEN 'SERVICE' THEN b."serviceType"::text
           WHEN 'SHOP' THEN coalesce(nullif(btrim(b."hiringProfile"->>'shopCategory'), ''), b.specialty)
           ELSE b.type::text
       END, '') AS primary_code,
       CASE WHEN b.type = 'SERVICE' AND jsonb_typeof(b."eventServices") = 'array'
            THEN b."eventServices" ELSE '[]'::jsonb END AS services
FROM businesses b;

CREATE OR REPLACE VIEW business_verification_profiles AS
WITH profiles AS MATERIALIZED (
    SELECT DISTINCT primary_code, services FROM business_verification_sources
)
SELECT p.primary_code, p.services, c.id AS category_id,
       r.scopes, coalesce(r.name, CASE c.id
         WHEN 'HALL' THEN 'Wedding Halls / Convention Centres'
         WHEN 'DECORATION' THEN 'Decorators'
         WHEN 'DJ' THEN 'Music / DJ'
         WHEN 'HIRING' THEN 'For Hire'
         WHEN 'MEDICAL' THEN 'Medical / Surgical Shops'
         WHEN 'OPTICALS' THEN 'Optical Shops'
         WHEN 'DENTAL' THEN 'Dental Clinics'
         WHEN 'FITNESS' THEN 'Gyms'
         ELSE initcap(replace(replace(replace(c.id, '%2C', ','), '%25', '%'), '_', ' '))
       END) AS category_name
FROM profiles p
CROSS JOIN LATERAL (
  SELECT business_verification_category_id(p.primary_code)
  UNION
  SELECT business_verification_category_id(service)
  FROM jsonb_array_elements_text(p.services) AS services(service)
) c(id)
LEFT JOIN business_verification_category_rules r ON r.id = c.id
WHERE c.id IS NOT NULL;

CREATE OR REPLACE VIEW business_verification_business_categories AS
SELECT b.business_id, p.category_id, p.category_name
FROM business_verification_sources b
JOIN business_verification_profiles p USING (primary_code, services)
WHERE p.scopes IS NULL OR coalesce(p.scopes->>b.city_id::text, p.scopes->>'*') = 'true';

-- Only the filter-options request needs this union. Include unused active
-- master choices and currently registered legacy codes, without copying either.
CREATE OR REPLACE VIEW business_verification_categories AS
SELECT id, name FROM business_verification_category_rules WHERE name IS NOT NULL
UNION
SELECT category_id, category_name FROM business_verification_profiles WHERE scopes IS NULL;

COMMIT;
