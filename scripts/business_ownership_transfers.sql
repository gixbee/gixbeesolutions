-- Keep a snapshot for the two parties' history, even if a listing is subsequently deleted.
BEGIN;
CREATE TABLE IF NOT EXISTS business_ownership_transfers (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    "businessId" uuid NOT NULL,
    "businessName" text NOT NULL,
    "businessType" text NOT NULL,
    "fromOwnerId" uuid NOT NULL,
    "toOwnerId" uuid NOT NULL,
    status text NOT NULL DEFAULT 'PENDING_OTP'
        CHECK (status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD','COMPLETED','CANCELLED','DECLINED','EXPIRED')),
    "otpHash" bytea,
    "otpSentAt" timestamptz,
    "otpExpiresAt" timestamptz,
    "otpAttempts" integer NOT NULL DEFAULT 0,
    "otpSends" integer NOT NULL DEFAULT 0,
    "verifiedAt" timestamptz,
    "holdUntil" timestamptz,
    "expiresAt" timestamptz NOT NULL,
    "createdAt" timestamptz NOT NULL DEFAULT now(),
    "updatedAt" timestamptz NOT NULL DEFAULT now(),
    CHECK ("fromOwnerId" <> "toOwnerId"),
    CHECK ("otpHash" IS NULL OR status='PENDING_OTP'),
    CHECK (status NOT IN ('HOLD','COMPLETED') OR "holdUntil" IS NOT NULL)
);
CREATE UNIQUE INDEX IF NOT EXISTS business_transfer_in_progress
    ON business_ownership_transfers ("businessId")
    WHERE status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD');
CREATE INDEX IF NOT EXISTS business_transfer_outgoing
    ON business_ownership_transfers ("fromOwnerId","createdAt" DESC);
CREATE INDEX IF NOT EXISTS business_transfer_incoming
    ON business_ownership_transfers ("toOwnerId","updatedAt" DESC) WHERE "verifiedAt" IS NOT NULL;

CREATE TABLE IF NOT EXISTS business_ownership_transfer_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    "transferId" uuid NOT NULL REFERENCES business_ownership_transfers(id),
    "actorId" uuid,
    action text NOT NULL,
    "createdAt" timestamptz NOT NULL DEFAULT statement_timestamp()
);
CREATE INDEX IF NOT EXISTS business_transfer_history
    ON business_ownership_transfer_events ("transferId","createdAt");
COMMIT;
