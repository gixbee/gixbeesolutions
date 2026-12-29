ALTER TABLE hiring_requests
    ADD COLUMN IF NOT EXISTS "noResponseCredit" numeric(10,2) NOT NULL DEFAULT 0
    CHECK ("noResponseCredit" >= 0 AND "noResponseCredit" <= "feeAmount");

-- Freeze the billable count alongside the credit. Later profile withdrawals
-- must not rewrite the employer's collection history. Legacy rows stay null.
ALTER TABLE hiring_requests
    ADD COLUMN IF NOT EXISTS "settledInterested" integer
    CHECK ("settledInterested" >= 0);
