-- Apply after address_locations.sql and business_verification_categories.sql.
BEGIN;

CREATE TABLE IF NOT EXISTS verification_teams (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 100),
    is_active boolean NOT NULL DEFAULT true,
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS verification_team_name ON verification_teams (lower(btrim(name)));

CREATE TABLE IF NOT EXISTS verification_team_members (
    team_id uuid NOT NULL REFERENCES verification_teams ON DELETE CASCADE,
    staff_id uuid NOT NULL REFERENCES admin_staff ON DELETE CASCADE,
    PRIMARY KEY (team_id, staff_id)
);
CREATE INDEX IF NOT EXISTS verification_member_by_staff ON verification_team_members (staff_id, team_id);

-- One responsible team per registration, including completed work for monitoring.
CREATE TABLE IF NOT EXISTS business_verification_assignments (
    business_id uuid PRIMARY KEY REFERENCES businesses ON DELETE CASCADE,
    team_id uuid NOT NULL REFERENCES verification_teams,
    assigned_by text NOT NULL,
    assigned_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS verification_assignments_by_team
    ON business_verification_assignments (team_id, business_id);

CREATE OR REPLACE VIEW verification_eligible_staff AS
SELECT id, coalesce(nullif(btrim("displayName"), ''), username) AS name
FROM admin_staff
WHERE "isActive" AND "staffRole" = 'OPERATOR'
  AND 'business-verification' = ANY(regexp_split_to_array(btrim("allowedPages"), ' *, *'))
  AND NOT ('businesses' = ANY(regexp_split_to_array(btrim("allowedPages"), ' *, *')));

CREATE OR REPLACE VIEW verification_active_members AS
SELECT m.team_id, m.staff_id
FROM verification_team_members m
JOIN verification_teams t ON t.id = m.team_id AND t.is_active
JOIN verification_eligible_staff s ON s.id = m.staff_id;

CREATE INDEX IF NOT EXISTS verification_places_by_district
    ON hiring_locations ("stateId", "districtId", lower(name), id)
    WHERE "isActive" AND kind = 'PLACE';
CREATE INDEX IF NOT EXISTS verification_business_by_place
    ON businesses ("locationId") WHERE "locationId" IS NOT NULL;
CREATE INDEX IF NOT EXISTS verification_business_by_city
    ON businesses ("cityId") WHERE "locationId" IS NULL;

-- Older registrations can store a service city without a geographic place.
-- Resolve it only if the active state/name or alias identifies a unique place.
CREATE OR REPLACE VIEW verification_city_places AS
SELECT c.id AS city_id, min(candidate.id) AS place_id
FROM cities c
CROSS JOIN LATERAL (
    SELECT p.id FROM hiring_locations p
    WHERE p.kind = 'PLACE' AND p."isActive"
      AND lower(p.name) = lower(btrim(c.name)) AND lower(p."stateName") = lower(btrim(c.state))
    UNION
    SELECT p.id FROM hiring_location_aliases a JOIN hiring_locations p ON p.id = a."locationId"
    WHERE p.kind = 'PLACE' AND p."isActive"
      AND lower(a.alias) = lower(btrim(c.name)) AND lower(p."stateName") = lower(btrim(c.state))
) candidate
WHERE c."isActive"
GROUP BY c.id HAVING count(*) = 1;

CREATE OR REPLACE VIEW verification_places AS
SELECT s.id AS state_id, d.id AS district_id, p.id AS place_id,
       s.name AS state_name, d.name AS district_name, p.name AS city_name
FROM hiring_locations p
JOIN hiring_locations s ON s.id = p."stateId" AND s.kind = 'STATE' AND s."isActive"
LEFT JOIN hiring_locations d ON d.id = p."districtId" AND d.kind = 'DISTRICT'
    AND d."stateId" = s.id AND d."isActive"
WHERE p.kind = 'PLACE' AND p."isActive";

COMMIT;
