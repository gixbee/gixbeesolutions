-- Apply after job_chats.sql and job_chat_moderation.sql.
BEGIN;

-- Once the chat window has ended no message writes are accepted.
-- Keep the worker's index small even after years of application history.
ALTER TABLE job_chats ADD COLUMN IF NOT EXISTS cleared_at timestamptz;
CREATE INDEX IF NOT EXISTS job_chats_waiting_for_cleanup ON job_chats(delete_at,id)
    WHERE cleared_at IS NULL;

CREATE TABLE IF NOT EXISTS job_chat_blocks (
    blocker_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    blocked_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (blocker_id, blocked_id),
    CHECK (blocker_id <> blocked_id)
);

CREATE OR REPLACE FUNCTION job_chat_blocked(a uuid, b uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT FROM job_chat_blocks
        WHERE (blocker_id=a AND blocked_id=b) OR (blocker_id=b AND blocked_id=a))
$$;

-- Never read this table from chat, export, search or moderation APIs.
-- No cascading references: deleting an account cannot defeat a preservation order.
CREATE TABLE IF NOT EXISTS job_chat_preserved_messages (
    message_id uuid PRIMARY KEY,
    chat_id uuid NOT NULL,
    sender_id uuid NOT NULL,
    recipient_id uuid NOT NULL,
    body text NOT NULL,
    sent_at timestamptz NOT NULL,
    preserve_until timestamptz NOT NULL,
    quarantined boolean NOT NULL
);
REVOKE ALL ON job_chat_preserved_messages FROM PUBLIC;
CREATE INDEX IF NOT EXISTS job_chat_preserved_expiry
    ON job_chat_preserved_messages(preserve_until, chat_id);

-- Cover early deletions (including foreign key cascades) as well as the sweep.
CREATE OR REPLACE FUNCTION preserve_job_chat_on_delete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
    until_at timestamptz := job_chat_statutory_until(OLD."createdAt");
BEGIN
    IF until_at > statement_timestamp() OR job_chat_preserved(OLD."jobChatId") THEN
        INSERT INTO job_chat_preserved_messages
            (message_id, chat_id, sender_id, recipient_id, body, sent_at, preserve_until, quarantined)
        VALUES (OLD.id, OLD."jobChatId", OLD."senderId", OLD."recipientId", OLD.body,
                OLD."createdAt", until_at, OLD."jobChatQuarantined");
    END IF;
    RETURN OLD;
END
$$;
REVOKE EXECUTE ON FUNCTION preserve_job_chat_on_delete() FROM PUBLIC;
CREATE OR REPLACE TRIGGER preserve_job_chat_on_delete
BEFORE DELETE ON messages FOR EACH ROW WHEN (OLD."jobChatId" IS NOT NULL)
EXECUTE FUNCTION preserve_job_chat_on_delete();

-- Called only after locking the relevant job_chats rows, in a fresh statement
-- so a concurrently committed preservation order is seen under READ COMMITTED.
CREATE OR REPLACE FUNCTION purge_job_chat_messages(chats uuid[])
RETURNS bigint LANGUAGE sql VOLATILE AS $$
    WITH due AS (
        UPDATE job_chats SET cleared_at=clock_timestamp()
        WHERE id=ANY(chats) AND delete_at<=now() AND cleared_at IS NULL
        RETURNING id
    ), expired AS (
        DELETE FROM messages m USING due WHERE m."jobChatId"=due.id
        RETURNING m.id
    )
    SELECT count(*) FROM expired
$$;

CREATE OR REPLACE FUNCTION purge_expired_chat_preservations()
RETURNS bigint LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
    WITH due AS (
        SELECT message_id FROM job_chat_preserved_messages
        WHERE preserve_until <= now() AND NOT job_chat_preserved(chat_id)
        ORDER BY preserve_until LIMIT 1000 FOR UPDATE SKIP LOCKED
    ), removed AS (
        DELETE FROM job_chat_preserved_messages p USING due
        WHERE p.message_id=due.message_id RETURNING p.message_id
    )
    SELECT count(*) FROM removed
$$;

-- Only the migration owner handles archive rows. The runtime may request
-- expiry cleanup and receive its count. Local contract tests run as owner.
REVOKE EXECUTE ON FUNCTION purge_expired_chat_preservations() FROM PUBLIC;
DO $permissions$
BEGIN
    IF to_regrole('gixbee_app') IS NOT NULL THEN
        -- Default table privileges may have been granted before this migration.
        REVOKE ALL ON TABLE public.job_chat_preserved_messages FROM gixbee_app;
        GRANT EXECUTE ON FUNCTION public.purge_expired_chat_preservations() TO gixbee_app;
    END IF;
END;
$permissions$;
COMMIT;
