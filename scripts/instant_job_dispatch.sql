-- Run before the API release. The normal booking lifecycle and admin actions
-- share one version counter, including transitions made by background jobs.
ALTER TYPE credit_transactions_reason_enum ADD VALUE IF NOT EXISTS 'REFUND_ADMIN_REASSIGN';
ALTER TYPE credit_transactions_reason_enum ADD VALUE IF NOT EXISTS 'REFUND_ADMIN_CANCEL';

BEGIN;
ALTER TABLE bookings ADD COLUMN IF NOT EXISTS "dispatchVersion" bigint NOT NULL DEFAULT 1;

CREATE TABLE IF NOT EXISTS booking_dispatch_history (
    booking_id uuid NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
    version bigint NOT NULL,
    action text NOT NULL,
    from_status text,
    to_status text NOT NULL,
    previous_worker_id uuid,
    worker_id uuid,
    actor text,
    reason text,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (booking_id, version)
);

-- Use a snapshot for existing bookings. Do not invent historical assignments.
INSERT INTO booking_dispatch_history (booking_id, version, action, to_status, worker_id, reason)
SELECT id, "dispatchVersion", 'SNAPSHOT', status::text, "operatorId", "cancellationReason"
FROM bookings b WHERE type = 'INSTANT'
AND NOT EXISTS (SELECT FROM booking_dispatch_history h WHERE h.booking_id = b.id)
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION record_instant_dispatch() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $$
DECLARE
    prior uuid;
    stage text;
    event text;
BEGIN
    IF NEW.type <> 'INSTANT' THEN RETURN NEW; END IF;
    IF TG_OP = 'INSERT' THEN
        event := 'CREATED';
    ELSE
        IF NEW.status = OLD.status AND NEW."operatorId" IS NOT DISTINCT FROM OLD."operatorId" THEN
            RETURN NEW;
        END IF;
        NEW."dispatchVersion" := OLD."dispatchVersion" + 1;
        prior := OLD."operatorId";
        stage := OLD.status::text;
        event := CASE
            WHEN NEW.status = 'ACCEPTED' AND prior IS NOT NULL
                 AND prior IS DISTINCT FROM NEW."operatorId" THEN 'REASSIGNED'
            WHEN NEW.status = 'ACCEPTED' THEN 'ASSIGNED'
            ELSE NEW.status::text END;
    END IF;
    INSERT INTO booking_dispatch_history
        (booking_id,version,action,from_status,to_status,previous_worker_id,worker_id,actor,reason)
    VALUES (NEW.id, NEW."dispatchVersion", event, stage, NEW.status::text, prior, NEW."operatorId",
        nullif(current_setting('gixbee.dispatch_actor',true),''),
        coalesce(nullif(current_setting('gixbee.dispatch_reason',true),''),
                 CASE WHEN NEW.status='CANCELLED' THEN NEW."cancellationReason" END));
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS instant_dispatch_created ON bookings;
CREATE TRIGGER instant_dispatch_created AFTER INSERT ON bookings
FOR EACH ROW EXECUTE FUNCTION record_instant_dispatch();
DROP TRIGGER IF EXISTS instant_dispatch_changed ON bookings;
CREATE TRIGGER instant_dispatch_changed BEFORE UPDATE OF status, "operatorId" ON bookings
FOR EACH ROW EXECUTE FUNCTION record_instant_dispatch();

CREATE INDEX IF NOT EXISTS instant_bookings_created
    ON bookings ("createdAt" DESC,id DESC) WHERE type='INSTANT';
CREATE INDEX IF NOT EXISTS credit_transactions_booking_user
    ON credit_transactions ("bookingId","userId") WHERE "bookingId" IS NOT NULL;

DO $$
BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname='gixbee_app') THEN
        REVOKE UPDATE, DELETE ON booking_dispatch_history FROM gixbee_app;
        GRANT SELECT, INSERT ON booking_dispatch_history TO gixbee_app;
    END IF;
END $$;
COMMIT;
