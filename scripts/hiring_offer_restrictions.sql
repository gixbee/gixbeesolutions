-- Apply after job_board_applications.sql. No backfill: only interactions made
-- while the rule is enabled start a window.
BEGIN;

CREATE TABLE IF NOT EXISTS hiring_offer_settings (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    enabled boolean NOT NULL DEFAULT true,
    duration_value integer NOT NULL DEFAULT 1 CHECK (duration_value BETWEEN 1 AND 3650),
    duration_unit text NOT NULL DEFAULT 'MONTH' CHECK (duration_unit IN ('DAY','MONTH','YEAR'))
);
INSERT INTO hiring_offer_settings DEFAULT VALUES ON CONFLICT DO NOTHING;

-- Independent of individual jobs, profiles, business ownership and application
-- retention. The pair key also bounds storage when people apply again.
CREATE TABLE IF NOT EXISTS hiring_offer_restrictions (
    candidate_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    company_id uuid NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
    action text NOT NULL CHECK (action IN ('INTERESTED','SHORTLISTED','SELECTED','REJECTED')),
    interacted_at timestamptz NOT NULL,
    duration_value integer NOT NULL CHECK (duration_value BETWEEN 1 AND 3650),
    duration_unit text NOT NULL CHECK (duration_unit IN ('DAY','MONTH','YEAR')),
    expires_at timestamptz NOT NULL CHECK (expires_at > interacted_at),
    PRIMARY KEY (candidate_id, company_id)
);
CREATE INDEX IF NOT EXISTS hiring_offer_company_expiry
    ON hiring_offer_restrictions (company_id, expires_at, candidate_id);

CREATE OR REPLACE FUNCTION hiring_offer_restricted(candidate uuid, company uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT FROM hiring_offer_restrictions
        WHERE candidate_id = candidate AND company_id = company
          AND expires_at > statement_timestamp()
    )
$$;

-- Called inside the transaction that wrote the action. Lock across both hiring
-- pipelines, including the first interaction when the pair has no row yet.
-- An existing application may still progress. A conflicting new submission
-- must instead roll back, including its notifications and contact consent.
CREATE OR REPLACE FUNCTION record_hiring_offer_restriction(
    candidate uuid, company uuid, event text, occurred timestamptz, new_offer boolean DEFAULT false
) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE
    settings hiring_offer_settings%ROWTYPE;
    deadline timestamptz;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('offer:' || candidate::text || ':' || company::text, 0));
    IF new_offer AND hiring_offer_restricted(candidate, company) THEN
        RETURN false;
    END IF;
    SELECT * INTO STRICT settings FROM hiring_offer_settings WHERE singleton;
    IF NOT settings.enabled THEN
        RETURN true;
    END IF;

    -- Calendar months and years clamp at month end. Keep local time even when
    -- a connection has a different TimeZone.
    deadline := ((occurred AT TIME ZONE 'Asia/Kolkata') +
        CASE settings.duration_unit
            WHEN 'DAY' THEN make_interval(days => settings.duration_value)
            WHEN 'MONTH' THEN make_interval(months => settings.duration_value)
            WHEN 'YEAR' THEN make_interval(years => settings.duration_value)
        END) AT TIME ZONE 'Asia/Kolkata';

    INSERT INTO hiring_offer_restrictions AS existing
        (candidate_id,company_id,action,interacted_at,duration_value,duration_unit,expires_at)
    VALUES (candidate,company,event,occurred,settings.duration_value,settings.duration_unit,deadline)
    ON CONFLICT (candidate_id,company_id) DO UPDATE SET
        action=excluded.action, interacted_at=excluded.interacted_at,
        duration_value=excluded.duration_value, duration_unit=excluded.duration_unit,
        expires_at=excluded.expires_at
    WHERE excluded.expires_at > existing.expires_at;
    RETURN true;
END
$$;
COMMIT;
