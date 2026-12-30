-- Shared by online requests and manually entered counter bookings.
BEGIN;
ALTER TABLE rental_items
  ADD COLUMN IF NOT EXISTS "rentalTerms" jsonb NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS "bufferMinutes" int NOT NULL DEFAULT 0 CHECK ("bufferMinutes" BETWEEN 0 AND 10080);
CREATE SEQUENCE IF NOT EXISTS rental_request_numbers START WITH 1001;
ALTER TABLE rental_reservations
  ADD COLUMN IF NOT EXISTS "requestCode" text NOT NULL DEFAULT ('RN-' || nextval('rental_request_numbers')::text),
  ADD COLUMN IF NOT EXISTS "rentalAudit" jsonb NOT NULL DEFAULT '[]';
CREATE UNIQUE INDEX IF NOT EXISTS rental_request_code ON rental_reservations ("requestCode");

-- Record real transitions, including payment callbacks and automatic expirations.
-- Never copy OTPs, street addresses or payment credentials into the timeline.
CREATE OR REPLACE FUNCTION rental_transition_log() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  event text;
  actor text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    event := NEW.status::text;
    actor := 'Customer';
  ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
    event := NEW.status::text;
  ELSIF NEW."paymentStatus" IS DISTINCT FROM OLD."paymentStatus" THEN
    event := NEW."paymentStatus"::text;
  ELSIF NEW."ownerHandedOverAt" IS DISTINCT FROM OLD."ownerHandedOverAt" THEN
    event := 'Handed over';
  ELSIF NEW."renterCollectedAt" IS DISTINCT FROM OLD."renterCollectedAt" THEN
    event := 'Collected';
  ELSIF NEW."ownerReturnedAt" IS DISTINCT FROM OLD."ownerReturnedAt"
     OR NEW."renterReturnedAt" IS DISTINCT FROM OLD."renterReturnedAt" THEN
    event := 'Return acknowledged';
  ELSIF NEW."ownerPaidAt" IS DISTINCT FROM OLD."ownerPaidAt"
     OR NEW."renterPaidAt" IS DISTINCT FROM OLD."renterPaidAt" THEN
    event := 'Payment acknowledged';
  ELSIF NEW."ownerRefundedAt" IS DISTINCT FROM OLD."ownerRefundedAt"
     OR NEW."renterRefundedAt" IS DISTINCT FROM OLD."renterRefundedAt" THEN
    event := 'Refund acknowledged';
  ELSE
    RETURN NEW;
  END IF;
  NEW."rentalAudit" := NEW."rentalAudit" || jsonb_build_array(jsonb_build_object(
    'action', event, 'by', COALESCE(actor,NULLIF(current_setting('gixbee.rental_actor',true),''),'Gixbee'),
    'at',clock_timestamp(),'note', CASE WHEN NEW.status::text IN ('CANCELLED','REJECTED','EXPIRED')
      THEN COALESCE(NEW."priceBreakdown"->>'cancellationNote',NEW."priceBreakdown"->>'cancellationReason') END));
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS rental_transition_log ON rental_reservations;
CREATE TRIGGER rental_transition_log BEFORE INSERT OR UPDATE ON rental_reservations
FOR EACH ROW EXECUTE FUNCTION rental_transition_log();
COMMIT;
