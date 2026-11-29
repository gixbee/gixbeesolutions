-- Architecture fixes: checkout intents, refund-required payment states,
-- and rental late-capture bookkeeping. Safe to re-run.

-- Allow creating a payment intent before the Razorpay order id is known.
-- Existing UNIQUE on razorpayOrderId still applies to non-null values;
-- PostgreSQL allows multiple NULLs under that constraint.
ALTER TABLE payment_orders
    ALTER COLUMN "razorpayOrderId" DROP NOT NULL;

ALTER TYPE payment_orders_status_enum ADD VALUE IF NOT EXISTS 'REFUND_REQUIRED';
ALTER TYPE payment_orders_status_enum ADD VALUE IF NOT EXISTS 'REFUND_PENDING';
ALTER TYPE payment_orders_status_enum ADD VALUE IF NOT EXISTS 'REFUNDED';

ALTER TABLE payment_orders
    ADD COLUMN IF NOT EXISTS "refundFailure" text,
    ADD COLUMN IF NOT EXISTS "refundedAt" timestamptz;

ALTER TABLE payment_orders
    ADD COLUMN IF NOT EXISTS "razorpayRefundId" text;

-- NULL keeps the full refund used by existing payment recovery paths.
ALTER TABLE payment_orders
    ADD COLUMN IF NOT EXISTS "refundAmount" numeric(10,2)
      CHECK ("refundAmount" > 0 AND "refundAmount" <= amount);

-- Compare enum values directly (casting status::text is not IMMUTABLE for indexes).
CREATE INDEX IF NOT EXISTS payment_orders_refund_required
    ON payment_orders ("createdAt")
    WHERE status IN ('REFUND_REQUIRED', 'REFUND_PENDING');

-- Durable marker for rentals that cannot receive a late advance capture.
ALTER TABLE rental_reservations
    ADD COLUMN IF NOT EXISTS "lateCapturePaymentId" text;
