-- Keep ranked preferences in their source profiles. Older profiles only stored
-- the first master ID. Never infer a location from an ambiguous display label.
CREATE OR REPLACE FUNCTION job_preference_location_ids(details jsonb, primary_id text)
RETURNS text[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT COALESCE(array_agg(entry->>'id' ORDER BY rank),
                    CASE WHEN primary_id IS NULL THEN '{}'::text[] ELSE ARRAY[primary_id] END)
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(details->'locations') = 'array'
                                  THEN details->'locations' ELSE '[]'::jsonb END)
         WITH ORDINALITY AS choices(entry, rank)
    WHERE rank <= 5 AND NULLIF(entry->>'id','') IS NOT NULL
$$;

CREATE INDEX IF NOT EXISTS job_preferences_ranked_locations
    ON job_preferences USING gin (job_preference_location_ids("seekerDetails", "locationId"))
    WHERE "isActive";
CREATE INDEX IF NOT EXISTS users_directory_name_trgm
    ON users USING gin (lower(name) gin_trgm_ops);
