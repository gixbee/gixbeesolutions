-- Physical locations and service coverage have independent lifecycles.
BEGIN;
ALTER TABLE businesses ADD COLUMN IF NOT EXISTS "locationId" text REFERENCES hiring_locations(id),
    ADD COLUMN IF NOT EXISTS "pinLat" double precision,
    ADD COLUMN IF NOT EXISTS "pinLng" double precision;
ALTER TABLE addresses ADD COLUMN IF NOT EXISTS "locationId" text REFERENCES hiring_locations(id),
    ADD COLUMN IF NOT EXISTS "cityId" uuid REFERENCES cities(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS gx_place_exact ON hiring_locations (lower(name),lower("stateName")) WHERE kind='PLACE' AND "isActive";
CREATE INDEX IF NOT EXISTS gx_place_alias_exact ON hiring_location_aliases (lower(alias),"locationId");
COMMIT;
