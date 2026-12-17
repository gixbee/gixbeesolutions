-- Apply after address_locations.sql. Posters are shared by all API replicas.
BEGIN;

CREATE TABLE IF NOT EXISTS advertisements (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    title text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 150),
    description text NOT NULL DEFAULT '' CHECK (char_length(description) <= 1500),
    poster bytea NOT NULL CHECK (octet_length(poster) BETWEEN 1 AND 5242880),
    mime text NOT NULL CHECK (mime IN ('image/jpeg', 'image/png', 'image/webp')),
    revision uuid NOT NULL DEFAULT gen_random_uuid(),
    redirect_url text CHECK (char_length(redirect_url) <= 2048),
    start_date date NOT NULL,
    end_date date NOT NULL CHECK (end_date >= start_date),
    is_active boolean NOT NULL DEFAULT false,
    priority integer NOT NULL DEFAULT 0 CHECK (priority BETWEEN 0 AND 9999),
    all_states boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS advertisements_active_dates ON advertisements (end_date, start_date)
    WHERE is_active;

-- NULL district means every district in this state, including future additions.
CREATE TABLE IF NOT EXISTS advertisement_targets (
    ad_id uuid NOT NULL REFERENCES advertisements(id) ON DELETE CASCADE,
    state_id varchar NOT NULL REFERENCES hiring_locations(id),
    district_id varchar REFERENCES hiring_locations(id),
    UNIQUE NULLS NOT DISTINCT (ad_id, state_id, district_id)
);

-- A view is a server-issued, time-limited identifier. No customer or location
-- identifiers are required in the performance report.
CREATE TABLE IF NOT EXISTS advertisement_views (
    view_id uuid PRIMARY KEY,
    ad_id uuid NOT NULL REFERENCES advertisements(id) ON DELETE CASCADE,
    clicked boolean NOT NULL DEFAULT false,
    viewed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS advertisement_views_by_ad ON advertisement_views (ad_id) INCLUDE (clicked);

COMMIT;
