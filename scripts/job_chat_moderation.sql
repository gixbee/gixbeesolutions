-- Apply after job_chats. A report never makes a copy of the transcript.
BEGIN;

-- Indian DPDP Rules 2025, rules 1(4), 6(1)(e) and 8(3). Keep the statutory
-- processing clock independent of participant visibility and case-specific holds.
CREATE OR REPLACE FUNCTION job_chat_statutory_until(processed_at timestamptz)
RETURNS timestamptz LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN processed_at >= TIMESTAMPTZ '2027-05-13 00:00:00+05:30'
        THEN ((processed_at AT TIME ZONE 'Asia/Kolkata') + INTERVAL '1 year') AT TIME ZONE 'Asia/Kolkata'
        ELSE '-infinity'::timestamptz END
$$;

CREATE TABLE IF NOT EXISTS job_chat_reports (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    chat_id uuid NOT NULL REFERENCES job_chats(id),
    reporter_id uuid NOT NULL,
    reported_id uuid NOT NULL,
    reason text NOT NULL CHECK (reason IN ('SPAM','FRAUD','HARASSMENT','INAPPROPRIATE','SUSPICIOUS','OTHER')),
    details text CHECK (length(details) <= 1000),
    created_at timestamptz NOT NULL DEFAULT now(),
    status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','RESOLVED','DISMISSED')),
    resolution text CHECK (length(btrim(resolution)) BETWEEN 1 AND 1000),
    reviewed_at timestamptz,
    reviewed_by text,
    CHECK (reporter_id <> reported_id),
    CHECK ((status = 'OPEN' AND resolution IS NULL AND reviewed_at IS NULL AND reviewed_by IS NULL)
        OR (status <> 'OPEN' AND resolution IS NOT NULL AND reviewed_at IS NOT NULL AND reviewed_by IS NOT NULL))
);

CREATE INDEX IF NOT EXISTS job_chat_reports_queue ON job_chat_reports ((status <> 'OPEN'), created_at, id);
CREATE INDEX IF NOT EXISTS job_chat_reports_reviewed ON job_chat_reports (reviewed_at, id)
    WHERE reviewed_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS job_chat_reports_chat ON job_chat_reports (chat_id);
CREATE UNIQUE INDEX IF NOT EXISTS job_chat_reports_pending
    ON job_chat_reports (chat_id, reporter_id, reason) WHERE status = 'OPEN';

-- Audit entries identify staff (including the built-in admin) without message bodies.
CREATE TABLE IF NOT EXISTS job_chat_review_events (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    report_id uuid NOT NULL REFERENCES job_chat_reports(id) ON DELETE CASCADE,
    actor text NOT NULL,
    action text NOT NULL CHECK (action IN ('VIEW','MESSAGES','RESOLVED','DISMISSED','PRESERVE','RELEASE')),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS job_chat_review_events_report ON job_chat_review_events (report_id, id DESC);

-- Concurrent orders for different reports on the same chat are independent.
-- Recording a complaint alone never extends retention.
CREATE TABLE IF NOT EXISTS job_chat_preservations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    report_id uuid NOT NULL REFERENCES job_chat_reports(id) ON DELETE CASCADE,
    authority_reference text NOT NULL CHECK (length(btrim(authority_reference)) BETWEEN 1 AND 200),
    reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 1000),
    authorized_by text NOT NULL,
    started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    ends_at timestamptz NOT NULL CHECK (isfinite(ends_at) AND ends_at > started_at),
    released_at timestamptz,
    released_by text,
    release_reason text CHECK (length(btrim(release_reason)) BETWEEN 1 AND 1000),
    CHECK ((released_at IS NULL AND released_by IS NULL AND release_reason IS NULL)
        OR (released_at IS NOT NULL AND released_by IS NOT NULL AND release_reason IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS job_chat_preservations_report ON job_chat_preservations (report_id, ends_at)
    WHERE released_at IS NULL;

-- Cleanup only. Never use this function to grant message access.
CREATE OR REPLACE FUNCTION job_chat_preserved(chat uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT 1 FROM job_chat_reports r
        JOIN job_chat_preservations p ON p.report_id = r.id
        WHERE r.chat_id = $1 AND p.released_at IS NULL AND p.ends_at > statement_timestamp()
    )
$$;

-- Also expire the associated review events and authorization records.
CREATE OR REPLACE FUNCTION purge_closed_job_chat_reports() RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    removed bigint;
BEGIN
    WITH expired AS (
        SELECT r.id FROM job_chat_reports r JOIN job_chats c ON c.id = r.chat_id
        WHERE r.reviewed_at <= statement_timestamp() - interval '4320 hours'
          AND job_chat_statutory_until(r.reviewed_at) <= statement_timestamp()
          AND NOT job_chat_preserved(r.chat_id)
        ORDER BY r.reviewed_at, r.id LIMIT 500 FOR UPDATE OF c, r SKIP LOCKED
    )
    DELETE FROM job_chat_reports r USING expired e WHERE r.id = e.id;
    GET DIAGNOSTICS removed = ROW_COUNT;
    RETURN removed;
END;
$$;
COMMIT;
