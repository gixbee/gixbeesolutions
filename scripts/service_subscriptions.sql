-- Per-listing service entitlements. Run after the shared operator assignment migration.
ALTER TYPE payment_orders_purpose_enum ADD VALUE IF NOT EXISTS 'SERVICE_SUBSCRIPTION';
BEGIN;
CREATE TABLE IF NOT EXISTS service_subscription_plans (
    code text PRIMARY KEY CHECK (code IN ('FREE','STARTER','PRO')),
    price_paise bigint NOT NULL CHECK (price_paise >= 0 AND price_paise % 100 = 0),
    validity_days integer NOT NULL CHECK (validity_days BETWEEN 0 AND 365),
    packages integer NOT NULL CHECK (packages > 0),
    photos integer NOT NULL CHECK (photos > 0),
    operators integer NOT NULL CHECK (operators >= 0),
    offline_calendar boolean NOT NULL,
    online_calendar boolean NOT NULL,
    CHECK ((code='FREE' AND price_paise=0 AND validity_days=0 AND operators=0
            AND NOT offline_calendar AND NOT online_calendar)
        OR (code<>'FREE' AND price_paise>0 AND validity_days>0))
);
INSERT INTO service_subscription_plans
    (code,price_paise,validity_days,packages,photos,operators,offline_calendar,online_calendar)
VALUES ('FREE',0,0,3,3,0,false,false),
       ('STARTER',19900,30,8,6,2,true,true),
       ('PRO',39900,30,20,12,5,true,true)
ON CONFLICT (code) DO NOTHING;

CREATE TABLE IF NOT EXISTS service_subscription_grants (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    business_id uuid NOT NULL REFERENCES businesses(id),
    payment_order_id uuid UNIQUE REFERENCES payment_orders(id),
    legacy_order_id uuid REFERENCES payment_orders(id),
    plan_code text NOT NULL REFERENCES service_subscription_plans(code) CHECK (plan_code <> 'FREE'),
    action text NOT NULL CHECK (action IN ('PURCHASE','RENEW','UPGRADE','LEGACY')),
    amount_paise bigint NOT NULL CHECK (amount_paise > 0),
    starts_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL CHECK (expires_at > starts_at),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK ((action='LEGACY' AND legacy_order_id IS NOT NULL AND payment_order_id IS NULL)
        OR (action<>'LEGACY' AND payment_order_id IS NOT NULL AND legacy_order_id IS NULL)),
    UNIQUE (business_id,legacy_order_id)
);
CREATE INDEX IF NOT EXISTS service_subscription_latest
    ON service_subscription_grants (business_id,created_at DESC,id DESC);
CREATE INDEX IF NOT EXISTS service_subscription_order_history
    ON payment_orders ((meta->>'businessId'),"createdAt" DESC,id DESC) WHERE purpose='SERVICE_SUBSCRIPTION';

-- Honour the remaining terms of legacy account-wide Service Standard and Pro purchases.
CREATE TABLE IF NOT EXISTS service_standard_imports (
    order_id uuid PRIMARY KEY REFERENCES payment_orders(id)
);
CREATE OR REPLACE FUNCTION import_service_standard(p_order uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    source_order record;
BEGIN
    SELECT g.user_id,g.created_at,g.valid_until,(p.amount*100)::bigint AS amount,
        g.valid_until - greatest(g.created_at,(
            SELECT max(prior.valid_until) FROM platform_plan_grants prior
            WHERE prior.user_id=g.user_id AND prior.family='SERVICE' AND prior.valid_until<g.valid_until
        )) AS additional_term
    INTO source_order
    FROM platform_plan_grants g JOIN payment_orders p ON p.id=g.payment_order_id
    WHERE p.id=p_order AND p."userId"=g.user_id AND p.purpose='PLATFORM_PLAN'
      AND p.status IN ('CREATED','CREDITED') AND g.family='SERVICE'
      AND g.plan_code IN ('service_standard','service_pro')
      AND g.valid_until>now() AND p.amount>0;
    IF NOT FOUND THEN RETURN; END IF;
    -- Mark even owners with no services, so a later deployment cannot grant
    -- access to a service that was registered or transferred after cutover.
    INSERT INTO service_standard_imports VALUES(p_order) ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN RETURN; END IF;
    PERFORM id FROM businesses WHERE "ownerId"=source_order.user_id AND type='SERVICE'
        ORDER BY id FOR UPDATE;
    -- An in-flight legacy payment must never shorten a newer paid term.
    INSERT INTO service_subscription_grants
        (business_id,legacy_order_id,plan_code,action,amount_paise,starts_at,expires_at)
    SELECT b.id,p_order,'PRO','LEGACY',source_order.amount,source_order.created_at,
           greatest(source_order.valid_until,previous.expires_at+source_order.additional_term)
    FROM businesses b LEFT JOIN LATERAL (
        SELECT expires_at FROM service_subscription_grants WHERE business_id=b.id
        ORDER BY created_at DESC,id DESC LIMIT 1
    ) previous ON true
    WHERE b."ownerId"=source_order.user_id AND b.type='SERVICE'
    ON CONFLICT (business_id,legacy_order_id) DO NOTHING;
END
$$;
DO $$
DECLARE legacy uuid;
BEGIN
    FOR legacy IN SELECT g.payment_order_id FROM platform_plan_grants g
        JOIN payment_orders p ON p.id=g.payment_order_id AND p.status='CREDITED'
        WHERE g.family='SERVICE' AND g.valid_until>now()
            AND NOT EXISTS (SELECT FROM service_standard_imports WHERE order_id=g.payment_order_id)
        ORDER BY valid_until
    LOOP
        PERFORM import_service_standard(legacy);
    END LOOP;
END $$;

-- Read the most recent snapshot first, then evaluate expiry. Never fall back
-- to an older paid grant, even if the current grant has expired.
CREATE OR REPLACE FUNCTION service_current_plan(p_service uuid)
RETURNS TABLE (grant_id uuid, plan_code text, status text, starts_at timestamptz,
               expires_at timestamptz, last_plan text) LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN g.expires_at>statement_timestamp() THEN g.id END,
           CASE WHEN g.expires_at>statement_timestamp() THEN g.plan_code ELSE 'FREE' END,
           CASE WHEN g.id IS NULL THEN 'FREE' WHEN g.expires_at>statement_timestamp() THEN 'ACTIVE'
                ELSE 'EXPIRED' END, g.starts_at,g.expires_at,g.plan_code
    FROM businesses b LEFT JOIN LATERAL (
        SELECT * FROM service_subscription_grants WHERE business_id=b.id AND starts_at<=statement_timestamp()
        ORDER BY created_at DESC,id DESC LIMIT 1
    ) g ON true WHERE b.id=p_service AND b.type='SERVICE'
$$;

-- An active saved hall package and each active catalogue package consume one slot.
-- Product examples are separate from the gallery. Cover / gallery duplicates count once.
CREATE OR REPLACE FUNCTION service_resources(bid uuid)
RETURNS TABLE(package_ids text[], photo_urls text[], inactive_ids text[]) LANGUAGE sql STABLE AS $$
    WITH catalogues AS (
        SELECT "serviceType" AS category,catalogue FROM event_service_catalogues WHERE "businessId"=bid
    ), halls AS (
        SELECT id,"coverImageUrl","listingActive","packageSaved" FROM business_halls
        WHERE "businessId"=bid AND "archivedAt" IS NULL
    ), entries AS (
        SELECT category||':'||COALESCE(i->>'id',i::text) AS resource_id,
               i->'active' IS DISTINCT FROM 'false'::jsonb AS enabled
        FROM catalogues,
            LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(catalogue->'items')='array'
                THEN catalogue->'items' ELSE '[]'::jsonb END) i
        WHERE i->>'kind'='PACKAGE'
        UNION ALL SELECT 'HALL:'||id::text, "listingActive" FROM halls WHERE "packageSaved"
    )
    SELECT ARRAY(SELECT resource_id FROM entries WHERE enabled), ARRAY(
        SELECT DISTINCT btrim(url) FROM (
            SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(catalogue->'photos')='array'
                THEN catalogue->'photos' ELSE '[]'::jsonb END) AS url FROM catalogues
            UNION ALL SELECT "coverImageUrl" FROM halls
            UNION ALL SELECT m.url FROM business_hall_media m JOIN halls h ON h.id=m."hallId"
        ) photos WHERE btrim(url)<>''
    ), ARRAY(SELECT resource_id FROM entries WHERE NOT enabled)
$$;

-- Invitations reserve seats. One account assigned to multiple halls uses only one seat.
-- Keep excess assignments as history, but exclude them from every authorization check.
CREATE OR REPLACE FUNCTION service_operator_seats(bid uuid)
RETURNS TABLE(user_id uuid, seat_status text) LANGUAGE sql STABLE AS $$
    WITH assignments AS (
        SELECT "userId" AS uid, status='ACTIVE' AS active, COALESCE(assigned_at,"updatedAt") AS assigned
        FROM business_operators WHERE "businessId"=bid AND status IN ('ACTIVE','INVITED')
        UNION ALL
        SELECT o."userId",true,o."createdAt" FROM business_hall_operators o
        JOIN business_halls h ON h.id=o."hallId" WHERE h."businessId"=bid AND h."archivedAt" IS NULL
    )
    SELECT a.uid, CASE WHEN bool_or(a.active) THEN 'ACTIVE' ELSE 'INVITED' END
    FROM assignments a JOIN businesses b ON b.id=bid AND b."ownerId"<>a.uid AND b."deletedAt" IS NULL
    GROUP BY a.uid ORDER BY bool_or(a.active) DESC, min(a.assigned), a.uid
    LIMIT COALESCE((SELECT p.operators FROM service_current_plan(bid) s
                    JOIN service_subscription_plans p ON p.code=s.plan_code),0)
$$;

CREATE OR REPLACE FUNCTION service_subscription_state(bid uuid)
RETURNS TABLE(grant_id uuid, plan_code text, status text, starts_at timestamptz, expires_at timestamptz,
              last_plan text, packages integer, photos integer, active_operators bigint, pending_operators bigint,
              operator_ids uuid[]) LANGUAGE sql STABLE AS $$
    SELECT s.*,cardinality(r.package_ids),cardinality(r.photo_urls),o.* FROM service_current_plan(bid) s
    CROSS JOIN service_resources(bid) r
    CROSS JOIN (
        SELECT count(*) FILTER(WHERE seat_status='ACTIVE'),count(*) FILTER(WHERE seat_status='INVITED'),
               COALESCE(array_agg(user_id),'{}'::uuid[])
        FROM service_operator_seats(bid)
    ) o
$$;

CREATE TABLE IF NOT EXISTS service_operator_activity (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    business_id uuid NOT NULL, user_id uuid NOT NULL, role text NOT NULL,
    status text NOT NULL, recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS service_operator_history ON service_operator_activity(business_id,recorded_at DESC);
CREATE OR REPLACE FUNCTION record_service_operator_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP='UPDATE' AND OLD.status=NEW.status AND OLD.role=NEW.role THEN RETURN NULL; END IF;
    INSERT INTO service_operator_activity(business_id,user_id,role,status)
    SELECT b.id,NEW."userId",NEW.role,NEW.status FROM businesses b WHERE b.id=NEW."businessId" AND b.type='SERVICE';
    RETURN NULL;
END
$$;
DROP TRIGGER IF EXISTS service_operator_change ON business_operators;
CREATE TRIGGER service_operator_change AFTER INSERT OR UPDATE ON business_operators
    FOR EACH ROW EXECUTE FUNCTION record_service_operator_change();
COMMIT;
