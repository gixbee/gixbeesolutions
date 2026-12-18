-- User journey telemetry is independent of business transactions.
BEGIN;
CREATE TABLE IF NOT EXISTS journey_settings (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    enabled boolean NOT NULL DEFAULT true,
    inactivity_minutes integer NOT NULL DEFAULT 30 CHECK (inactivity_minutes BETWEEN 1 AND 10080),
    retention_days integer NOT NULL DEFAULT 90 CHECK (retention_days BETWEEN 1 AND 365),
    disabled text[] NOT NULL DEFAULT '{}',
    CHECK (retention_days * 1440 > inactivity_minutes)
);
INSERT INTO journey_settings DEFAULT VALUES ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS user_journeys (
    id uuid PRIMARY KEY,
    user_id uuid REFERENCES users(id) ON DELETE CASCADE,
    anonymous_hash bytea,
    module text NOT NULL CHECK (module IN ('business','instant_help','earn_hourly','hire_service','find_job')),
    session_id uuid NOT NULL,
    status text NOT NULL CHECK (status IN ('IN_PROGRESS','FAILED','COMPLETED')),
    current_step text NOT NULL,
    last_completed_step text,
    started_at timestamptz NOT NULL,
    last_activity_at timestamptz NOT NULL,
    platform varchar(32) NOT NULL,
    device varchar(32) NOT NULL,
    -- Set only for a Smart Hiring search belonging to this account.
    search_request_id uuid,
    CHECK ((user_id IS NULL) <> (anonymous_hash IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS journeys_open_user
    ON user_journeys (user_id,module) WHERE user_id IS NOT NULL AND status <> 'COMPLETED';
CREATE UNIQUE INDEX IF NOT EXISTS journeys_open_anonymous
    ON user_journeys (anonymous_hash,module) WHERE anonymous_hash IS NOT NULL AND status <> 'COMPLETED';
CREATE INDEX IF NOT EXISTS journeys_unclaimed
    ON user_journeys (anonymous_hash) WHERE anonymous_hash IS NOT NULL;
CREATE INDEX IF NOT EXISTS journeys_recent ON user_journeys (last_activity_at DESC,id);
CREATE INDEX IF NOT EXISTS journeys_cohort ON user_journeys (started_at,module);
CREATE INDEX IF NOT EXISTS journeys_search ON user_journeys (search_request_id)
    WHERE search_request_id IS NOT NULL AND status <> 'COMPLETED';

CREATE TABLE IF NOT EXISTS user_journey_events (
    id uuid PRIMARY KEY,
    journey_id uuid NOT NULL REFERENCES user_journeys(id) ON DELETE CASCADE,
    user_id uuid REFERENCES users(id) ON DELETE CASCADE,
    session_id uuid NOT NULL,
    event text NOT NULL,
    selection varchar(100),
    status text NOT NULL CHECK (status IN ('IN_PROGRESS','FAILED','COMPLETED')),
    last_completed_step text,
    occurred_at timestamptz NOT NULL,
    platform varchar(32) NOT NULL,
    device varchar(32) NOT NULL
);
CREATE INDEX IF NOT EXISTS journey_history ON user_journey_events (journey_id,occurred_at,id);
COMMIT;
