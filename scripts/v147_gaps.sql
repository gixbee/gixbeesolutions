-- v147 shop businesses, owner offers, and enquiries.
ALTER TYPE businesses_type_enum ADD VALUE IF NOT EXISTS 'SHOP';
ALTER TABLE businesses ADD COLUMN IF NOT EXISTS specialty text;

CREATE TABLE IF NOT EXISTS shop_offers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "businessId" uuid NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  kind varchar NOT NULL CHECK (kind IN ('FLASH', 'NORMAL', 'PACKAGE')),
  title varchar NOT NULL,
  code varchar NOT NULL,
  discount varchar,
  category varchar NOT NULL,
  "endsAt" timestamptz,
  "isActive" boolean NOT NULL DEFAULT true,
  "createdAt" timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS shop_enquiries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "businessId" uuid REFERENCES businesses(id) ON DELETE SET NULL,
  "customerId" uuid,
  "placeName" varchar NOT NULL,
  category varchar NOT NULL,
  package varchar,
  message varchar NOT NULL,
  "createdAt" timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE shop_offers
  ADD COLUMN IF NOT EXISTS "claimMode" text NOT NULL DEFAULT 'DISPLAY'
    CHECK ("claimMode" IN ('DISPLAY', 'CLAIM')),
  ADD COLUMN IF NOT EXISTS "claimLimit" integer CHECK ("claimLimit" > 0);

CREATE TABLE IF NOT EXISTS shop_offer_claims (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "offerId" uuid NOT NULL REFERENCES shop_offers(id) ON DELETE CASCADE,
  "customerId" uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  code text NOT NULL UNIQUE,
  "claimedAt" timestamptz NOT NULL DEFAULT now(),
  "redeemedAt" timestamptz,
  UNIQUE ("offerId", "customerId")
);

CREATE INDEX IF NOT EXISTS shop_offer_claims_customer_recent
  ON shop_offer_claims ("customerId", "claimedAt" DESC);

ALTER TABLE shop_offer_claims
  ADD COLUMN IF NOT EXISTS "redeemedBy" uuid REFERENCES users(id) ON DELETE SET NULL;

CREATE TABLE IF NOT EXISTS business_operators (
  "businessId" uuid NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  "userId" uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('OPERATOR','MANAGER','CASHIER','RECEPTIONIST','TRAINER')),
  status text NOT NULL CHECK (status IN ('INVITED','ACTIVE','DECLINED','REMOVED')),
  "updatedAt" timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY ("businessId", "userId")
);

CREATE INDEX IF NOT EXISTS business_operators_user_status
  ON business_operators ("userId", status);

INSERT INTO business_operators ("businessId","userId",role,status)
SELECT b.id, u.id, 'OPERATOR', 'ACTIVE'
FROM businesses b
CROSS JOIN LATERAL unnest(string_to_array(b."operatorIds", ',')) AS legacy(id)
JOIN users u ON u.id = CASE
  WHEN trim(legacy.id) ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' THEN trim(legacy.id)::uuid
END
WHERE b."ownerId"<>u.id
ON CONFLICT ("businessId","userId") DO NOTHING;

ALTER TABLE rental_items
  ADD COLUMN IF NOT EXISTS specifications jsonb NOT NULL DEFAULT '[]'::jsonb
    CHECK (jsonb_typeof(specifications) = 'array');

ALTER TABLE rental_reservations
  ADD COLUMN IF NOT EXISTS "ownerConfirmationDueAt" timestamptz;

CREATE OR REPLACE FUNCTION set_rental_owner_confirmation_deadline()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW."ownerConfirmationDueAt" IS NULL AND NEW.status IN ('PENDING','PENDING_OWNER_CONFIRMATION') THEN
    NEW."ownerConfirmationDueAt" :=
      LEAST(clock_timestamp()+INTERVAL '2 hours', NEW."startTime" AT TIME ZONE 'UTC');
  END IF;
  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS rental_owner_confirmation_deadline ON rental_reservations;
CREATE TRIGGER rental_owner_confirmation_deadline
  BEFORE INSERT OR UPDATE OF status ON rental_reservations
  FOR EACH ROW EXECUTE FUNCTION set_rental_owner_confirmation_deadline();

-- Give requests already awaiting an owner a response window at rollout.
UPDATE rental_reservations
SET "ownerConfirmationDueAt"=LEAST(NOW()+INTERVAL '2 hours',"startTime" AT TIME ZONE 'UTC')
WHERE status IN ('PENDING','PENDING_OWNER_CONFIRMATION') AND "ownerConfirmationDueAt" IS NULL;

CREATE INDEX IF NOT EXISTS rental_owner_confirmation_due
  ON rental_reservations ("ownerConfirmationDueAt",id)
  WHERE status IN ('PENDING','PENDING_OWNER_CONFIRMATION');
