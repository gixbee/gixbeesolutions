-- Shop subscriptions belong to one business. Other business types continue
-- to use the account plans in platform_payment_plans.sql.
ALTER TYPE payment_orders_purpose_enum ADD VALUE IF NOT EXISTS 'SHOP_SUBSCRIPTION';
BEGIN;
CREATE TABLE IF NOT EXISTS shop_subscription_plans (
    code text PRIMARY KEY CHECK (code IN ('FREE','STARTER','PRO')),
    price_paise bigint NOT NULL CHECK (price_paise >= 0 AND price_paise % 100 = 0),
    validity_days integer NOT NULL CHECK (validity_days BETWEEN 0 AND 365),
    general_offers integer CHECK (general_offers > 0), -- NULL means unlimited
    daily_batches integer NOT NULL CHECK (daily_batches >= 0),
    coupons_per_batch integer NOT NULL CHECK (coupons_per_batch >= 0),
    operators integer NOT NULL CHECK (operators >= 0),
    repeat_yesterday boolean NOT NULL,
    redeem boolean NOT NULL,
    cancel boolean NOT NULL,
    operator_summary boolean NOT NULL,
    CHECK ((code='FREE' AND price_paise=0 AND validity_days=0)
        OR (code<>'FREE' AND price_paise>0 AND validity_days>0))
);
-- Re-running migrations must not overwrite centrally configured limits.
INSERT INTO shop_subscription_plans
    (code,price_paise,validity_days,general_offers,daily_batches,coupons_per_batch,
     operators,repeat_yesterday,redeem,cancel,operator_summary)
VALUES ('FREE',0,0,1,0,0,0,false,false,false,false),
       ('STARTER',19900,30,3,1,20,1,true,true,true,false),
       ('PRO',39900,30,NULL,5,100,5,true,true,true,true)
ON CONFLICT (code) DO NOTHING;

CREATE TABLE IF NOT EXISTS shop_subscription_grants (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    business_id uuid NOT NULL REFERENCES businesses(id),
    payment_order_id uuid UNIQUE REFERENCES payment_orders(id),
    legacy_order_id uuid REFERENCES payment_orders(id),
    plan_code text NOT NULL REFERENCES shop_subscription_plans(code) CHECK (plan_code <> 'FREE'),
    action text NOT NULL CHECK (action IN ('PURCHASE','RENEW','UPGRADE','LEGACY')),
    amount_paise bigint NOT NULL CHECK (amount_paise > 0),
    starts_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL CHECK (expires_at > starts_at),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK ((action='LEGACY' AND legacy_order_id IS NOT NULL AND payment_order_id IS NULL)
        OR (action<>'LEGACY' AND payment_order_id IS NOT NULL AND legacy_order_id IS NULL)),
    UNIQUE (business_id,legacy_order_id)
);
CREATE INDEX IF NOT EXISTS shop_subscription_latest
    ON shop_subscription_grants (business_id,created_at DESC,id DESC);
CREATE INDEX IF NOT EXISTS shop_subscription_order_history
    ON payment_orders ((meta->>'businessId'),"createdAt" DESC,id DESC) WHERE purpose='SHOP_SUBSCRIPTION';

ALTER TABLE businesses ADD COLUMN IF NOT EXISTS shop_photos text[] NOT NULL DEFAULT '{}';
-- Role edits must not change which operators keep a seat after a downgrade.
ALTER TABLE business_operators ADD COLUMN IF NOT EXISTS assigned_at timestamptz;
UPDATE business_operators SET assigned_at="updatedAt" WHERE assigned_at IS NULL;
ALTER TABLE business_operators ALTER COLUMN assigned_at SET DEFAULT now();
ALTER TABLE shop_offer_claims
    ADD COLUMN IF NOT EXISTS "cancelledAt" timestamptz,
    ADD COLUMN IF NOT EXISTS "cancelledBy" uuid REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE shop_offers ADD COLUMN IF NOT EXISTS repeated_from uuid REFERENCES shop_offers(id) ON DELETE SET NULL;
-- Historical claims were free. Only new claims carrying a recorded debit qualify for refunds.
ALTER TABLE shop_offer_claims
    ADD COLUMN IF NOT EXISTS cancel_reason text,
    ADD COLUMN IF NOT EXISTS coins_charged integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS coins_refunded integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS terms_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE shop_offers
    ADD COLUMN IF NOT EXISTS scenario_type text,
    ADD COLUMN IF NOT EXISTS terms jsonb NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS valid_from date,
    ADD COLUMN IF NOT EXISTS valid_until date,
    ADD COLUMN IF NOT EXISTS paused boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS draft boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS source_offer_id uuid REFERENCES shop_offers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS service_date date,
    ADD COLUMN IF NOT EXISTS edited_by uuid REFERENCES users(id) ON DELETE SET NULL;
UPDATE shop_offers SET service_date=("createdAt" AT TIME ZONE 'Asia/Kolkata')::date
    WHERE "claimMode"='CLAIM' AND service_date IS NULL;
ALTER TABLE business_operators ADD COLUMN IF NOT EXISTS shop_disabled boolean NOT NULL DEFAULT false;
ALTER TABLE businesses ADD COLUMN IF NOT EXISTS shop_opening_hours text, ADD COLUMN IF NOT EXISTS shop_gstin text;
CREATE INDEX IF NOT EXISTS shop_offer_usage ON shop_offers ("businessId","claimMode","createdAt" DESC,id DESC);

-- Honor already paid, account-wide Standard access on the shops that owner
-- has at cutover. One order may have covered several shops. Never reassign it
-- on a later migration or when a business changes hands.
CREATE TABLE IF NOT EXISTS shop_standard_imports (
    order_id uuid PRIMARY KEY REFERENCES payment_orders(id)
);
CREATE OR REPLACE FUNCTION import_shop_standard(p_order uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    source_order record;
BEGIN
    SELECT g.user_id,g.created_at,g.valid_until,(p.amount*100)::bigint AS amount,
        g.valid_until - greatest(g.created_at,(
            SELECT max(prior.valid_until) FROM platform_plan_grants prior
            WHERE prior.user_id=g.user_id AND prior.family='SHOP' AND prior.valid_until<g.valid_until
        )) AS additional_term
    INTO source_order
    FROM platform_plan_grants g JOIN payment_orders p ON p.id=g.payment_order_id
    WHERE p.id=p_order AND g.family='SHOP' AND g.plan_code='shop_standard'
      AND g.valid_until>now() AND p.amount>0;
    IF NOT FOUND THEN RETURN; END IF;
    -- Mark even owners with no shops, so a later deployment cannot grant
    -- access to a shop that was registered or transferred after cutover.
    INSERT INTO shop_standard_imports VALUES(p_order) ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN RETURN; END IF;
    PERFORM id FROM businesses WHERE "ownerId"=source_order.user_id AND type='SHOP'
        ORDER BY id FOR UPDATE;
    -- An in-flight legacy payment must never shorten a newer paid term.
    INSERT INTO shop_subscription_grants
        (business_id,legacy_order_id,plan_code,action,amount_paise,starts_at,expires_at)
    SELECT b.id,p_order,'PRO','LEGACY',source_order.amount,source_order.created_at,
           greatest(source_order.valid_until,previous.expires_at+source_order.additional_term)
    FROM businesses b LEFT JOIN LATERAL (
        SELECT expires_at FROM shop_subscription_grants WHERE business_id=b.id
        ORDER BY created_at DESC,id DESC LIMIT 1
    ) previous ON true
    WHERE b."ownerId"=source_order.user_id AND b.type='SHOP'
    ON CONFLICT (business_id,legacy_order_id) DO NOTHING;
END
$$;
DO $$
DECLARE legacy uuid;
BEGIN
    FOR legacy IN SELECT payment_order_id FROM platform_plan_grants g
        WHERE family='SHOP' AND valid_until>now() AND payment_order_id IS NOT NULL
            AND NOT EXISTS (SELECT FROM shop_standard_imports WHERE order_id=g.payment_order_id)
        ORDER BY valid_until
    LOOP
        PERFORM import_shop_standard(legacy);
    END LOOP;
END $$;

-- Read the most recent snapshot first, then evaluate expiry. Never fall back
-- to an older paid grant, even if the current grant has expired.
CREATE OR REPLACE FUNCTION shop_current_plan(p_shop uuid)
RETURNS TABLE (grant_id uuid, plan_code text, status text, starts_at timestamptz,
               expires_at timestamptz, last_plan text) LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN g.expires_at>statement_timestamp() THEN g.id END,
           CASE WHEN g.expires_at>statement_timestamp() THEN g.plan_code ELSE 'FREE' END,
           CASE WHEN g.id IS NULL THEN 'FREE' WHEN g.expires_at>statement_timestamp() THEN 'ACTIVE'
                ELSE 'EXPIRED' END, g.starts_at,g.expires_at,g.plan_code
    FROM businesses b LEFT JOIN LATERAL (
        SELECT * FROM shop_subscription_grants WHERE business_id=b.id AND starts_at<=statement_timestamp()
        ORDER BY created_at DESC,id DESC LIMIT 1
    ) g ON true WHERE b.id=p_shop AND b.type='SHOP'
$$;
CREATE OR REPLACE FUNCTION shop_day_start() RETURNS timestamptz LANGUAGE sql STABLE AS $$
    SELECT date_trunc('day',statement_timestamp() AT TIME ZONE 'Asia/Kolkata') AT TIME ZONE 'Asia/Kolkata'
$$;

-- Expired shops keep history and the most recent general offer. The same
-- visibility rule covers directory packages, home offers and direct claims.
CREATE OR REPLACE FUNCTION shop_live_offers(p_shop uuid) RETURNS SETOF shop_offers
LANGUAGE sql STABLE AS $$
    WITH limits AS (
        SELECT p.* FROM shop_current_plan(p_shop) s JOIN shop_subscription_plans p ON p.code=s.plan_code
    )
    (SELECT o.* FROM shop_offers o WHERE EXISTS (SELECT FROM limits) AND o."businessId"=p_shop AND o."claimMode"='DISPLAY'
      AND o."isActive" AND NOT o.paused AND NOT o.draft
      AND (o.valid_from IS NULL OR o.valid_from <= (statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date)
      AND (o."endsAt" IS NULL OR o."endsAt">statement_timestamp())
      ORDER BY o."createdAt" DESC,o.id DESC LIMIT (SELECT general_offers FROM limits))
    UNION ALL
    (SELECT o.* FROM shop_offers o WHERE o."businessId"=p_shop AND o."claimMode"='CLAIM'
      AND o."isActive" AND o."createdAt">=shop_day_start()
      AND (o."endsAt" IS NULL OR o."endsAt">statement_timestamp())
      ORDER BY o."createdAt",o.id LIMIT COALESCE((SELECT daily_batches FROM limits),0))
$$;

-- Active operators take precedence over outstanding invitations. Keeping
-- membership rows when a term lapses lets the owner revoke or renew access.
CREATE OR REPLACE FUNCTION shop_operator_seats(p_shop uuid)
RETURNS TABLE(user_id uuid, seat_status text) LANGUAGE sql STABLE AS $$
    SELECT o."userId",o.status FROM business_operators o JOIN businesses b ON b.id=o."businessId"
    WHERE b.id=p_shop AND b.type='SHOP' AND o."userId"<>b."ownerId" AND NOT o.shop_disabled AND o.status IN ('ACTIVE','INVITED')
    ORDER BY (o.status='ACTIVE') DESC,o.assigned_at,o."userId"
    LIMIT (SELECT p.operators FROM shop_current_plan(p_shop) s JOIN shop_subscription_plans p ON p.code=s.plan_code)
$$;

CREATE OR REPLACE FUNCTION shop_subscription_state(p_shop uuid)
RETURNS TABLE(plan_code text,status text,starts_at timestamptz,expires_at timestamptz,last_plan text,
              live_offers bigint,daily_batches bigint,active_operators bigint,pending_operators bigint,
              grant_id uuid) LANGUAGE sql STABLE AS $$
    SELECT s.plan_code,s.status,s.starts_at,s.expires_at,s.last_plan,
      (SELECT count(*) FROM shop_live_offers(p_shop) WHERE "claimMode"='DISPLAY'),
      (SELECT count(*) FROM shop_offers WHERE "businessId"=p_shop AND "claimMode"='CLAIM'
        AND "createdAt">=shop_day_start()),
      seats.active,seats.pending,s.grant_id
    FROM shop_current_plan(p_shop) s CROSS JOIN LATERAL (
      SELECT count(*) FILTER (WHERE seat_status='ACTIVE') AS active,
             count(*) FILTER (WHERE seat_status='INVITED') AS pending
      FROM shop_operator_seats(p_shop)
    ) seats
$$;
COMMIT;
