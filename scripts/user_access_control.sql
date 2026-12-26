-- A separate restriction for each scope keeps account and module restores independent.
BEGIN;

CREATE TABLE IF NOT EXISTS user_access_restrictions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    scope text NOT NULL CHECK (scope IN ('account','business','instant_help','earn_hourly','hire_service','find_job')),
    reason text NOT NULL CHECK (reason IN ('fraud','misleading','spam','multiple_accounts','policy','reported','other')),
    remarks varchar(1000),
    restriction_type text NOT NULL CHECK (restriction_type IN ('temporary','permanent')),
    starts_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz,
    admin_id text NOT NULL,
    ended_at timestamptz,
    CHECK ((restriction_type='permanent' AND expires_at IS NULL) OR
           (restriction_type='temporary' AND expires_at IS NOT NULL AND expires_at > starts_at))
);

CREATE INDEX IF NOT EXISTS user_access_live ON user_access_restrictions (user_id, scope, expires_at)
    WHERE ended_at IS NULL;
CREATE INDEX IF NOT EXISTS user_access_expiry ON user_access_restrictions (expires_at)
    WHERE ended_at IS NULL AND expires_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS user_access_timeline ON user_access_restrictions (user_id, scope, starts_at);

-- Retain audit snapshots even after the account or staff record is removed.
CREATE TABLE IF NOT EXISTS user_access_audit (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    restriction_id uuid NOT NULL,
    user_id uuid NOT NULL,
    scope text NOT NULL,
    reason text NOT NULL,
    remarks varchar(1000),
    restriction_type text NOT NULL,
    starts_at timestamptz NOT NULL,
    expires_at timestamptz,
    admin_id text NOT NULL,
    action text NOT NULL CHECK (action IN ('block','restore','expire')),
    previous_status text NOT NULL CHECK (previous_status IN ('enabled','blocked')),
    new_status text NOT NULL CHECK (new_status IN ('enabled','blocked')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (restriction_id, action)
);
CREATE INDEX IF NOT EXISTS user_access_history ON user_access_audit (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS user_access_recent ON user_access_audit (created_at DESC);
CREATE INDEX IF NOT EXISTS user_access_actions ON user_access_audit (action, created_at DESC);

-- Expiry is enforced at read time. Background auditing never gates access.
CREATE OR REPLACE FUNCTION user_access_blocked(subject_id uuid, module_key text)
RETURNS boolean LANGUAGE sql STABLE PARALLEL SAFE AS $$
    SELECT EXISTS (
        SELECT 1 FROM user_access_restrictions r
        WHERE r.user_id=subject_id AND r.scope IN ('account',module_key)
          AND r.ended_at IS NULL AND (r.expires_at IS NULL OR r.expires_at > now())
    )
$$;

-- Both sides of a hiring conversation can use the same notification kind.
-- Keep the audience when the outbox entry is pruned.
ALTER TABLE user_notifications ADD COLUMN IF NOT EXISTS audience text;
CREATE OR REPLACE FUNCTION user_notification_scope(kind text, audience text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE
        WHEN kind='business_status' THEN 'business'
        WHEN kind IN ('hiring_offer','hiring_status','board_invite') THEN 'find_job'
        WHEN kind='hiring_delivered' THEN 'hire_service'
        WHEN kind IN ('board_application','hiring_progress') AND audience='employer' THEN 'hire_service'
        WHEN kind IN ('board_application','hiring_progress') AND audience='candidate' THEN 'find_job'
        WHEN kind IN ('booking_assigned','booking_reassigned_away','out_of_credits','gps_strike','new_booking','worker_reminder','worker_job_access') THEN 'earn_hourly'
        WHEN kind IN ('instant_help_blocked','booking_accepted','worker_no_progress') THEN 'instant_help'
        ELSE 'account'
    END
$$;

-- A conversation can represent multiple relationships. A tagged message
-- belongs to its booking. Otherwise keep any independent permitted channel.
CREATE OR REPLACE FUNCTION user_chat_restriction(actor uuid, peer uuid, booking uuid, denied text[])
RETURNS text LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN cardinality(denied)=0 THEN NULL
        WHEN 'account'=ANY(denied) THEN 'account'
        WHEN booking IS NOT NULL THEN (
            SELECT role FROM (
                SELECT CASE WHEN b."customerId"=actor THEN 'instant_help' ELSE 'earn_hourly' END AS role
                FROM bookings b WHERE b.id=booking AND b.type='INSTANT'
            ) x WHERE role=ANY(denied)
        )
        ELSE (
            SELECT CASE WHEN bool_and(role=ANY(denied)) THEN min(role) END
            FROM (
                SELECT CASE WHEN b.type<>'INSTANT' THEN 'general'
                            WHEN b."customerId"=actor THEN 'instant_help' ELSE 'earn_hourly' END AS role
                FROM bookings b
                WHERE (b."customerId"=actor AND b."operatorId"=peer)
                   OR (b."customerId"=peer AND b."operatorId"=actor)
                UNION ALL
                SELECT CASE WHEN h."employerId"=actor THEN 'hire_service' ELSE 'find_job' END
                FROM hiring_interests i JOIN hiring_requests h ON i."requestId"=h.id
                WHERE (i."candidateId"=actor AND h."employerId"=peer)
                   OR (i."candidateId"=peer AND h."employerId"=actor)
                UNION ALL
                SELECT CASE WHEN j."employerId"=actor THEN 'hire_service' ELSE 'find_job' END
                FROM job_posts j JOIN (
                    SELECT "jobPostId", "applicantId" AS candidate FROM job_applications
                    UNION ALL
                    SELECT "jobPostId", "candidateId" FROM matching_events WHERE "eventType"='EMPLOYER_INVITE'
                ) links ON links."jobPostId"=j.id
                WHERE (candidate=actor AND j."employerId"=peer)
                   OR (candidate=peer AND j."employerId"=actor)
                UNION ALL
                SELECT CASE WHEN v."ownerId"=actor THEN 'business' ELSE 'general' END
                FROM event_plans p JOIN businesses v ON p."targetBusinessId"=v.id
                WHERE (p."customerId"=actor AND v."ownerId"=peer)
                   OR (p."customerId"=peer AND v."ownerId"=actor)
            ) roles
        )
    END
$$;
COMMIT;
