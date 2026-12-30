-- Apply after job_board_applications.sql, user_access_control.sql and event_plans.
-- One conversation per candidate response. Closing a listing, editing a profile or
-- sending messages must never renew the original acceptance window.
BEGIN;

CREATE TABLE IF NOT EXISTS job_chats (
    id uuid PRIMARY KEY,
    source text NOT NULL CHECK (source IN ('INTEREST','APPLICATION')),
    employer_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    position text NOT NULL,
    employer_name text NOT NULL,
    accepted_at timestamptz NOT NULL,
    delete_at timestamptz GENERATED ALWAYS AS (
        ((accepted_at AT TIME ZONE 'UTC') + INTERVAL '2160 hours') AT TIME ZONE 'UTC'
    ) STORED,
    CHECK (employer_id <> candidate_id)
);
CREATE INDEX IF NOT EXISTS job_chats_deadline ON job_chats(delete_at, id);
CREATE INDEX IF NOT EXISTS job_chats_pair ON job_chats(employer_id, candidate_id, id);
CREATE INDEX IF NOT EXISTS job_chats_candidate ON job_chats(candidate_id, delete_at);

CREATE OR REPLACE FUNCTION job_chat_keep_identity() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF (NEW.id, NEW.source, NEW.employer_id, NEW.candidate_id, NEW.accepted_at)
        IS DISTINCT FROM (OLD.id, OLD.source, OLD.employer_id, OLD.candidate_id, OLD.accepted_at)
    THEN
        RAISE EXCEPTION 'Cannot change the participants or acceptance time of a job chat';
    END IF;
    RETURN NEW;
END
$$;
CREATE OR REPLACE TRIGGER job_chat_keep_identity
BEFORE UPDATE ON job_chats FOR EACH ROW EXECUTE FUNCTION job_chat_keep_identity();

-- Keep the original recipient of consent even if a business changes ownership.
-- Legacy live interests without sharedWith are pinned before any transfer by
-- transfer_records.rs. A legacy board application without sharedWith is not consent.
CREATE OR REPLACE VIEW job_chat_sources AS
    SELECT i.id, 'INTEREST'::text AS source, i."candidateId" AS candidate_id,
           CASE WHEN i.progress->>'sharedWith' IS NULL THEN r."employerId"
                WHEN pg_input_is_valid(i.progress->>'sharedWith','uuid')
                THEN (i.progress->>'sharedWith')::uuid END AS employer_id,
           r."employerId" AS current_employer, r."businessId" AS business_id,
           r."jobType"::text AS position, i."respondedAt" AS accepted_at,
           i.progress->>'stage' IS DISTINCT FROM 'WITHDRAWN' AS consented,
           i.decision <> 'REJECTED' AS sendable
    FROM hiring_interests i JOIN hiring_requests r ON r.id=i."requestId"
    WHERE i.response='INTERESTED'
    UNION ALL
    SELECT a.id, 'APPLICATION', a."applicantId", a."sharedWith",
           j."employerId", j."businessId", j.title::text, a."createdAt",
           a.status <> 'WITHDRAWN', a.status <> 'REJECTED'
    FROM job_applications a JOIN job_posts j ON j.id=a."jobPostId"
    WHERE a."sharedWith" IS NOT NULL;

-- One projection for transactional creation and the historical backfill.
-- Never guess an acceptance from a delivery, an edit, or a message.
CREATE OR REPLACE VIEW job_chat_acceptances AS
    SELECT s.id, s.source, s.employer_id, s.candidate_id, s.position,
           b.name AS employer_name, s.accepted_at
    FROM job_chat_sources s JOIN businesses b ON b.id=s.business_id
    WHERE s.accepted_at IS NOT NULL AND s.employer_id <> s.candidate_id;

CREATE OR REPLACE FUNCTION job_chat_record_acceptance() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO job_chats (id, source, employer_id, candidate_id, position, employer_name, accepted_at)
    SELECT * FROM job_chat_acceptances WHERE id=NEW.id AND source=TG_ARGV[0]
    ON CONFLICT (id) DO NOTHING;
    RETURN NULL;
END
$$;

CREATE OR REPLACE TRIGGER record_interest_chat
AFTER INSERT OR UPDATE OF response, "respondedAt" ON hiring_interests
FOR EACH ROW WHEN (NEW.response='INTERESTED' AND NEW."respondedAt" IS NOT NULL)
EXECUTE FUNCTION job_chat_record_acceptance('INTEREST');
CREATE OR REPLACE TRIGGER record_application_chat
AFTER INSERT OR UPDATE OF "sharedWith" ON job_applications
FOR EACH ROW WHEN (NEW."sharedWith" IS NOT NULL AND NEW.status <> 'WITHDRAWN')
EXECUTE FUNCTION job_chat_record_acceptance('APPLICATION');

-- Ownership, withdrawal and module restrictions are checked on each request.
-- Keep aligned with ELIGIBLE_EMPLOYERS (staffing currently disabled). A rejected
-- application can read its own thread but cannot start or continue a conversation.
CREATE OR REPLACE FUNCTION job_chat_link(chat uuid)
RETURNS TABLE(id uuid, sendable boolean) LANGUAGE sql STABLE AS $$
    SELECT c.id, s.sendable FROM job_chats c
    JOIN job_chat_sources s ON s.id=c.id AND s.source=c.source
        AND s.candidate_id=c.candidate_id AND s.employer_id=c.employer_id
        AND s.current_employer=c.employer_id
    JOIN businesses b ON b.id=s.business_id AND b."ownerId"=c.employer_id
    WHERE c.id=chat AND s.consented AND c.accepted_at <= statement_timestamp()
      AND c.delete_at > statement_timestamp()
      AND b.type='HIRING' AND b.status='VERIFIED' AND b."hiringProfile"->>'employerKind'='DIRECT'
      AND NOT user_access_blocked(c.employer_id,'hire_service')
      AND NOT user_access_blocked(c.candidate_id,'find_job')
$$;

CREATE OR REPLACE FUNCTION job_chat_accessible(chat uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT FROM job_chat_link(chat))
$$;
CREATE OR REPLACE FUNCTION job_chat_sendable(chat uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT FROM job_chat_link(chat) WHERE sendable)
$$;

-- Run exactly once, atomically with the new message columns. Rerunning the
-- release must not reclassify future non-hiring conversations.
DO $migration$
BEGIN
    IF EXISTS (SELECT FROM pg_attribute WHERE attrelid='messages'::regclass
               AND attname='jobChatId' AND NOT attisdropped) THEN
        RETURN;
    END IF;
    ALTER TABLE messages
        ADD COLUMN "jobChatId" uuid REFERENCES job_chats(id),
        ADD COLUMN "jobChatQuarantined" boolean NOT NULL DEFAULT false,
        ADD CONSTRAINT message_single_context CHECK ("jobChatId" IS NULL OR "bookingId" IS NULL);

    INSERT INTO job_chats (id, source, employer_id, candidate_id, position, employer_name, accepted_at)
    SELECT * FROM job_chat_acceptances ON CONFLICT (id) DO NOTHING;

    -- Old messages were identified by peer alone. Assign a message only if
    -- precisely one accepted job is plausible. For multiple jobs, quarantine
    -- against the earliest deadline for deletion only. Never attach messages
    -- with an unknown acceptance or a competing non-job context to a job.
    WITH possible AS (
        SELECT m.id, m."senderId" AS actor, m."recipientId" AS peer,
               (array_agg(c.id ORDER BY c.accepted_at,c.id))[1] AS first_chat,
               count(*) > 1 AS ambiguous, bool_or(c.id IS NULL) AS missing
        FROM messages m
        JOIN job_chat_sources s
          ON least(s.candidate_id,s.employer_id)=least(m."senderId",m."recipientId")
         AND greatest(s.candidate_id,s.employer_id)=greatest(m."senderId",m."recipientId")
        LEFT JOIN job_chats c ON c.id=s.id AND c.source=s.source
        WHERE m."bookingId" IS NULL AND s.employer_id IS NOT NULL
          AND (s.accepted_at IS NULL OR m."createdAt" >= s.accepted_at)
        GROUP BY m.id
    ), classified AS (
        SELECT x.id, x.first_chat, x.ambiguous, x.missing OR EXISTS (
            SELECT FROM bookings b
            WHERE (b."customerId"=x.actor AND b."operatorId"=x.peer)
               OR (b."customerId"=x.peer AND b."operatorId"=x.actor)
        ) OR EXISTS (
            SELECT FROM event_plans p JOIN businesses b ON b.id=p."targetBusinessId"
            WHERE (p."customerId"=x.actor AND b."ownerId"=x.peer)
               OR (p."customerId"=x.peer AND b."ownerId"=x.actor)
        ) AS unknown_context
        FROM possible x
    )
    UPDATE messages m SET
        "jobChatId"=CASE WHEN NOT x.unknown_context THEN x.first_chat END,
        "jobChatQuarantined"=x.ambiguous OR x.unknown_context
    FROM classified x WHERE x.id=m.id;

    -- Previous releases removed old application rows without removing their
    -- messages. Never expose untraceable DMs through the general inbox. Keep
    -- independently identified booking/event history available.
    UPDATE messages m SET "jobChatQuarantined"=true
    WHERE m."jobChatId" IS NULL AND m."bookingId" IS NULL AND NOT m."jobChatQuarantined"
      AND NOT EXISTS (
        SELECT FROM bookings b
        WHERE (b."customerId"=m."senderId" AND b."operatorId"=m."recipientId")
           OR (b."customerId"=m."recipientId" AND b."operatorId"=m."senderId")
      )
      AND NOT EXISTS (
        SELECT FROM event_plans p JOIN businesses b ON b.id=p."targetBusinessId"
        WHERE (p."customerId"=m."senderId" AND b."ownerId"=m."recipientId")
           OR (p."customerId"=m."recipientId" AND b."ownerId"=m."senderId")
      );
END
$migration$;

-- A committed send is not proof of delivery. The recipient device acknowledges
-- a job message separately. A read receipt also implies delivery on legacy rows.
ALTER TABLE messages ADD COLUMN IF NOT EXISTS "jobChatDelivered" boolean NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS messages_job_chat ON messages("jobChatId","createdAt",id)
    WHERE "jobChatId" IS NOT NULL;
COMMIT;
