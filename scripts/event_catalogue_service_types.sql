-- Fresh databases also need the row and revision used by catalogue saves.
CREATE TABLE IF NOT EXISTS event_service_catalogues (
  "businessId" uuid NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  "serviceType" varchar(40) NOT NULL,
  catalogue jsonb NOT NULL,
  revision integer NOT NULL DEFAULT 1,
  PRIMARY KEY ("businessId", "serviceType")
);

-- All event services with a menu share this table.
-- The first name keeps its mixed case; an unquoted name is folded to lowercase.
ALTER TABLE event_service_catalogues
  DROP CONSTRAINT IF EXISTS "event_service_catalogues_serviceType_check";
ALTER TABLE event_service_catalogues
  DROP CONSTRAINT IF EXISTS event_service_catalogues_servicetype_check;

ALTER TABLE event_service_catalogues
  ADD CONSTRAINT event_service_catalogues_servicetype_check
  CHECK ("serviceType" IN ('PHOTOGRAPHY', 'CATERING', 'DECORATION', 'MAKEUP'));

-- A vendor declining a request must not decline it for other providers.
CREATE TABLE IF NOT EXISTS event_makeup_declines (
  "businessId" uuid NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  "planId" uuid NOT NULL REFERENCES event_plans(id) ON DELETE CASCADE,
  "actorId" uuid REFERENCES users(id) ON DELETE SET NULL,
  "createdAt" timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY ("businessId","planId")
);

-- A completed quote identifies both the studio and the booking customer.
-- Never copy contact information into the public review.
CREATE TABLE IF NOT EXISTS event_makeup_reviews (
  "quoteId" uuid PRIMARY KEY REFERENCES event_quotes(id) ON DELETE CASCADE,
  stars smallint NOT NULL CHECK (stars BETWEEN 1 AND 5),
  body text NOT NULL DEFAULT '' CHECK (char_length(body) <= 500),
  "createdAt" timestamptz NOT NULL DEFAULT now()
);

ALTER TYPE businesses_status_enum ADD VALUE IF NOT EXISTS 'ARCHIVED';
ALTER TABLE businesses ADD COLUMN IF NOT EXISTS "deletedAt" timestamptz;
