-- Apply after the business schema, category masters and rental_booking_terms.sql.
BEGIN;

-- Master Entries stores a display label and an internal value. A value has one
-- filter ID across all cities, even if the label changes. Escape the two reserved
-- characters so a list of filter IDs can be sent as a comma-separated parameter.
CREATE OR REPLACE FUNCTION business_verification_category_id(code text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  -- Registration codes predate the human-readable category names in the master.
  SELECT CASE upper(nullif(btrim(code), ''))
    WHEN 'HIRE' THEN 'HIRING'
    WHEN 'FOR HIRE' THEN 'HIRING'
    WHEN 'DIRECT EMPLOYER' THEN 'HIRING'
    WHEN 'DIRECT EMPLOYER / FOR HIRE' THEN 'HIRING'
    WHEN 'HALL / CONVENTION CENTRE' THEN 'HALL'
    WHEN 'WEDDING HALLS / CONVENTION CENTRES' THEN 'HALL'
    WHEN 'DECORATORS' THEN 'DECORATION'
    WHEN 'MAKEUP & BEAUTY SERVICE' THEN 'MAKEUP'
    WHEN 'STUDY_ABROAD' THEN 'STUDY ABROAD'
    WHEN 'DIAGNOSTICS & LABS' THEN 'LABS'
    WHEN 'DIAGNOSTICS' THEN 'LABS'
    WHEN 'EQUIPMENT RENTAL' THEN 'EQUIPMENT'
    WHEN 'EQUIPMENT & EVENT RENTALS' THEN 'EQUIPMENT'
    WHEN 'CAR' THEN 'CARS'
    WHEN 'TRAVELLER' THEN 'TRAVELLERS'
    WHEN 'TEMPO TRAVELLER' THEN 'TRAVELLERS'
    WHEN 'TEMPO TRAVELLERS' THEN 'TRAVELLERS'
    WHEN 'CAR & TRAVELLER RENTALS' THEN 'VEHICLE'
    WHEN 'MEDICAL / SURGICAL SHOPS' THEN 'MEDICAL'
    WHEN 'OPTICAL SHOPS' THEN 'OPTICALS'
    WHEN 'DENTAL CLINICS' THEN 'DENTAL'
    WHEN 'GYMS' THEN 'FITNESS'
    ELSE replace(replace(upper(nullif(btrim(code), '')), '%', '%25'), ',', '%2C')
  END
$$;

-- Keep custom master labels, but give historical aliases the same display name
-- as their corresponding registration code in the picker and on queue rows.
CREATE OR REPLACE FUNCTION business_verification_category_name(id text, label text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT CASE WHEN label IS NOT NULL AND business_verification_category_id(label) <> id THEN label
         ELSE CASE id
           WHEN 'HALL' THEN 'Hall / Convention Centre'
           WHEN 'MAKEUP' THEN 'Makeup & Beauty Service'
           WHEN 'DJ' THEN 'Music / DJ'
           WHEN 'HIRING' THEN 'Direct Employer / For Hire'
           WHEN 'EQUIPMENT' THEN 'Equipment Rental'
           WHEN 'VEHICLE' THEN 'Car & Traveller Rentals (unspecified)'
           WHEN 'LABS' THEN 'Diagnostics & Labs'
           ELSE coalesce(CASE WHEN upper(btrim(label)) = id THEN label END,
                         initcap(replace(replace(replace(id, '%2C', ','), '%25', '%'), '_', ' ')))
         END END
$$;

-- Registration stores the combined vehicle track. Use the actual fleet groups
-- when available. A generic vehicle listing is not proof of either subtype.
CREATE OR REPLACE VIEW business_verification_rental_inventory AS
SELECT i."businessId" AS business_id,
       CASE
         WHEN i."rentalTerms"->>'track' = 'equipment' THEN 'EQUIPMENT'
         WHEN i."rentalTerms"->>'vehicleType' IN ('hatchbacks','sedans','muvs_mpvs','suvs','ev_cars','luxury_wedding') THEN 'CARS'
         WHEN i."rentalTerms"->>'vehicleType' IN ('tempo_travellers','force_urbania','tourist_buses') THEN 'TRAVELLERS'
         WHEN i."rentalTerms"->>'track' = 'vehicle' THEN NULL
         WHEN i.category IN ('TOOLS','DRILL','CAMERA','FURNITURE','ELECTRONICS','PARTY','SPORTS') THEN 'EQUIPMENT'
       END AS kind
FROM rental_items i WHERE i."businessId" IS NOT NULL;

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

-- Keep businesses without an identifiable category in the unfiltered queue.
-- Inventory lookup uses the businessId index only for ambiguous rental tracks.
CREATE OR REPLACE VIEW business_verification_sources AS
SELECT b.id AS business_id, b."cityId" AS city_id,
       coalesce(CASE b.type::text
           WHEN 'SERVICE' THEN b."serviceType"::text
           WHEN 'SHOP' THEN coalesce(nullif(btrim(b."hiringProfile"->>'shopCategory'), ''), b.specialty)
           WHEN 'RENTAL' THEN CASE
             WHEN business_verification_category_id(b.specialty) IN ('CARS','TRAVELLERS','EQUIPMENT') THEN b.specialty
           END
           ELSE b.type::text
       END, '') AS primary_code,
       CASE WHEN b.type = 'SERVICE' AND jsonb_typeof(b."eventServices") = 'array'
            THEN b."eventServices"
            WHEN b.type = 'RENTAL' AND coalesce(business_verification_category_id(b.specialty), '')
                 NOT IN ('CARS','TRAVELLERS','EQUIPMENT') THEN coalesce((
              SELECT jsonb_agg(DISTINCT i.kind ORDER BY i.kind)
              FROM business_verification_rental_inventory i
              WHERE i.business_id = b.id AND i.kind IS NOT NULL
                AND (i.kind <> 'EQUIPMENT' OR business_verification_category_id(b.specialty) IS DISTINCT FROM 'VEHICLE')
            ), CASE WHEN business_verification_category_id(b.specialty) = 'VEHICLE'
                    THEN '["VEHICLE"]'::jsonb ELSE '[]'::jsonb END)
            ELSE '[]'::jsonb END AS services,
       b.type::text AS business_type
FROM businesses b WHERE b."deletedAt" IS NULL;

CREATE OR REPLACE FUNCTION business_verification_codes(primary_code text, services jsonb)
RETURNS TABLE(id text) LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT business_verification_category_id(primary_code)
  UNION
  SELECT business_verification_category_id(service)
  FROM jsonb_array_elements_text(services) AS items(service)
$$;

CREATE OR REPLACE VIEW business_verification_profiles AS
WITH profiles AS MATERIALIZED (
    SELECT DISTINCT primary_code, services, business_type FROM business_verification_sources
)
SELECT p.primary_code, p.services, c.id AS category_id,
       r.scopes, business_verification_category_name(c.id, r.name) AS category_name,
       p.business_type
FROM profiles p
CROSS JOIN LATERAL business_verification_codes(p.primary_code, p.services) c
LEFT JOIN business_verification_category_rules r ON r.id = c.id
WHERE c.id IS NOT NULL;

-- A page or a single business lookup must not expand the entire inventory.
CREATE OR REPLACE VIEW business_verification_business_categories AS
WITH rules AS MATERIALIZED (SELECT id, name, scopes FROM business_verification_category_rules)
SELECT b.business_id, c.id AS category_id,
       business_verification_category_name(c.id, r.name) AS category_name, b.business_type
FROM business_verification_sources b
CROSS JOIN LATERAL business_verification_codes(b.primary_code, b.services) c
LEFT JOIN rules r ON r.id = c.id
WHERE c.id IS NOT NULL
  AND (r.scopes IS NULL OR coalesce(r.scopes->>b.city_id::text, r.scopes->>'*') = 'true');

-- Only the filter-options request needs the distinct profiles. Each code gets
-- one option across cities. Untyped master values can be used across types.
CREATE OR REPLACE VIEW business_verification_categories AS
WITH registered AS (
  SELECT category_id, min(category_name) AS category_name,
         CASE WHEN min(business_type) = max(business_type) THEN min(business_type) END AS business_type
  FROM business_verification_profiles
  GROUP BY category_id
)
SELECT coalesce(r.id, p.category_id) AS id,
       coalesce(p.category_name, business_verification_category_name(r.id, r.name)) AS name,
       p.business_type
FROM business_verification_category_rules r
FULL JOIN registered p ON p.category_id = r.id
WHERE r.id IS NULL OR r.name IS NOT NULL;

COMMIT;
