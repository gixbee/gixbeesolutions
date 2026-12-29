-- Shop coupons have their own balance. Job credits, hiring coins and
-- the disabled cash wallet must never be used to cover a coupon.
ALTER TYPE payment_orders_purpose_enum ADD VALUE IF NOT EXISTS 'SHOP_COUPON_COINS';

CREATE TABLE IF NOT EXISTS shop_coupon_coin_ledger (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES users(id),
    claim_id uuid REFERENCES shop_offer_claims(id),
    payment_id uuid UNIQUE REFERENCES payment_orders(id),
    entry_type text NOT NULL,
    amount integer NOT NULL,
    created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
    UNIQUE (claim_id, entry_type),
    CHECK (
        (entry_type='purchase' AND claim_id IS NULL AND payment_id IS NOT NULL AND amount>0)
        OR (entry_type='coupon_claim' AND claim_id IS NOT NULL AND payment_id IS NULL AND amount<0)
        OR (entry_type='shop_cancel_refund' AND claim_id IS NOT NULL AND payment_id IS NULL AND amount>0)
    )
);

CREATE INDEX IF NOT EXISTS shop_coupon_coin_balance
    ON shop_coupon_coin_ledger(user_id) INCLUDE (amount);
