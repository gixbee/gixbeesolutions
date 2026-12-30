-- Apply after rental_booking_terms.sql. As for rental_reservations, slot
-- timestamps are UTC, while day overrides are Indian civil dates.
BEGIN;
ALTER TABLE rental_items ADD COLUMN IF NOT EXISTS "bufferMinutes" integer NOT NULL DEFAULT 0;
ALTER TABLE rental_reservations ADD COLUMN IF NOT EXISTS "operatorId" uuid REFERENCES users(id);

CREATE TABLE IF NOT EXISTS rental_day_overrides (
    item_id uuid NOT NULL REFERENCES rental_items(id) ON DELETE CASCADE,
    day date NOT NULL,
    state text NOT NULL CHECK (state IN ('open','disabled','full')),
    note text NOT NULL DEFAULT '',
    updated_by uuid NOT NULL REFERENCES users(id),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (item_id, day)
);

-- Operator-entered reservations have no Gixbee renter or payment. Keep only
-- the phone suffix, never fabricate a customer account or a gateway payment.
CREATE TABLE IF NOT EXISTS rental_offline_bookings (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE DEFAULT ('RN-' || nextval('rental_request_numbers')::text),
    item_id uuid NOT NULL REFERENCES rental_items(id),
    owner_id uuid NOT NULL REFERENCES users(id),
    client_name text NOT NULL,
    phone_last4 varchar(4),
    starts_at timestamp NOT NULL,
    ends_at timestamp NOT NULL,
    quantity integer NOT NULL CHECK (quantity > 0),
    operator_id uuid NOT NULL REFERENCES users(id),
    source text NOT NULL CHECK (source IN ('offline','gixbee')),
    notes text NOT NULL DEFAULT '',
    status text NOT NULL DEFAULT 'CONFIRMED' CHECK (status IN ('CONFIRMED','DISPATCHED','RETURNED','CANCELLED')),
    price numeric(10,2) NOT NULL CHECK (price >= 0),
    rental_terms jsonb NOT NULL,
    audit jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (ends_at > starts_at)
);
CREATE INDEX IF NOT EXISTS rental_offline_item_idx ON rental_offline_bookings (item_id,starts_at);

-- One source of inventory holds for public availability, owner calendars
-- and all reservation writes. Pending payments release stock on timeout.
CREATE OR REPLACE VIEW rental_calendar_holds AS
SELECT id, "itemId" AS item_id, "startTime" AS starts_at, "endTime" AS ends_at,
       CASE WHEN status::text IN ('ACTIVE','RETURN_PENDING') AND "endTime" <= (now() AT TIME ZONE 'UTC')
            THEN 'infinity'::timestamp ELSE "endTime" END AS busy_until,
       quantity, status::text AS status, false AS offline
FROM rental_reservations
WHERE status::text IN ('TEMP_HOLD','PAYMENT_PENDING','PENDING','PENDING_OWNER_CONFIRMATION','CONFIRMED','ACTIVE','RETURN_PENDING')
  AND (status::text NOT IN ('TEMP_HOLD','PAYMENT_PENDING') OR "holdExpiresAt" IS NULL OR "holdExpiresAt" > now())
  AND (status::text NOT IN ('PENDING','PENDING_OWNER_CONFIRMATION') OR "ownerConfirmationDueAt" IS NULL OR "ownerConfirmationDueAt" > now())
  AND ("ownerReturnedAt" IS NULL OR "renterReturnedAt" IS NULL)
UNION ALL
SELECT id, item_id, starts_at, ends_at,
       CASE WHEN status='DISPATCHED' AND ends_at <= (now() AT TIME ZONE 'UTC')
            THEN 'infinity'::timestamp ELSE ends_at END,
       quantity, status, true
FROM rental_offline_bookings
WHERE status IN ('CONFIRMED','DISPATCHED');
COMMIT;
