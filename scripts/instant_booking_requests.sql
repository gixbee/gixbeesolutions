-- Compatible with earlier clients that omit the key. NULLs remain distinct.
ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS "clientRequestId" uuid,
  ADD COLUMN IF NOT EXISTS "requestFingerprint" text,
  ADD COLUMN IF NOT EXISTS "initialRecipientCount" integer;
CREATE UNIQUE INDEX IF NOT EXISTS bookings_customer_request_uidx
  ON bookings ("customerId", "clientRequestId") WHERE "clientRequestId" IS NOT NULL;

-- Preserve the actual time of a booking change for the in-app inbox.
CREATE OR REPLACE FUNCTION booking_status_changed_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW."updatedAt" := now();
  RETURN NEW;
END;
$$;
CREATE OR REPLACE TRIGGER booking_status_changed_at
  BEFORE UPDATE ON bookings FOR EACH ROW
  WHEN (OLD.status IS DISTINCT FROM NEW.status OR OLD."isPaid" IS DISTINCT FROM NEW."isPaid")
  EXECUTE FUNCTION booking_status_changed_at();
