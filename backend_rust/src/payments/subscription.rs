//! Checkout is tied to one business, its category and one subscription version.
//! A captured order replaces that version once, or enters the refund queue.
use super::*;
use chrono::{DateTime, Duration, Utc};
use rust_decimal::Decimal;
use sqlx::{postgres::PgRow, PgConnection};

pub(super) const REFUND_REQUIRED: &str = "BUSINESS_SUBSCRIPTION_REFUND_REQUIRED";

// Only these server-defined identifiers enter SQL. The request cannot select
// a catalogue, grant table or purchase purpose via its body or metadata.
#[derive(Clone, Copy)]
pub(super) struct Category {
    purpose: &'static str,
    business_type: &'static str,
    prefix: &'static str,
}
pub(super) const SHOP: Category = Category {
    purpose: PURPOSE_SHOP,
    business_type: "SHOP",
    prefix: "shop",
};
pub(super) const SERVICE: Category = Category {
    purpose: PURPOSE_SERVICE,
    business_type: "SERVICE",
    prefix: "service",
};

impl Category {
    fn for_purpose(purpose: &str) -> AppResult<Self> {
        match purpose {
            PURPOSE_SHOP => Ok(SHOP),
            PURPOSE_SERVICE => Ok(SERVICE),
            _ => Err(AppError::BadRequest("Unknown business subscription".into())),
        }
    }

    // A second device must not reopen a checkout while a verified capture
    // for this same business is waiting for the fulfillment worker.
    fn processing(self) -> String {
        let purpose = self.purpose;
        format!(
            r#"EXISTS (
            SELECT FROM payment_orders prior
            JOIN outbox_events e ON e.id=prior.id AND e.type='payment.captured'
            WHERE prior.purpose='{purpose}' AND prior.status='CREATED'
              AND prior."userId"=b."ownerId" AND prior.meta->>'businessId'=b.id::text
        )"#
        )
    }

    pub(super) fn resume_guard(self) -> String {
        let Self {
            purpose,
            prefix,
            business_type,
        } = self;
        let processing = self.processing();
        format!(
            r#"(p.purpose<>'{purpose}' OR EXISTS (
          SELECT FROM businesses b
          CROSS JOIN LATERAL {prefix}_current_plan(b.id) s
          JOIN {prefix}_subscription_plans c ON c.code=s.plan_code
          JOIN {prefix}_subscription_plans t ON t.code=p.meta->>'planCode'
          WHERE b.id::text=p.meta->>'businessId' AND b."ownerId"=p."userId"
            AND b.type='{business_type}' AND b.status='VERIFIED' AND b."deletedAt" IS NULL
            AND p."createdAt">statement_timestamp()-INTERVAL '24 hours'
            AND (p.meta->>'grantId') IS NOT DISTINCT FROM s.grant_id::text
            AND t.price_paise::text=p.meta->>'pricePaise'
            AND t.validity_days::text=p.meta->>'validityDays'
            AND c.price_paise::text=p.meta->>'currentPricePaise'
            AND NOT {processing}
        ))"#
        )
    }
}

/// Shared by the package selector and the checkout reservation. Amounts are
/// paise, rounded up to a whole rupee for the existing checkout gateway.
pub(crate) fn subscription_quote(
    plan: &str,
    price_paise: i64,
    validity_days: i32,
    current_plan: &str,
    current_price_paise: i64,
    expires_at: Option<DateTime<Utc>>,
    now: DateTime<Utc>,
) -> Option<(&'static str, i64)> {
    if !matches!(plan, "STARTER" | "PRO") || validity_days <= 0 || !valid_amount(price_paise) {
        return None;
    }
    let Some(end) = expires_at.filter(|end| *end > now && current_plan != "FREE") else {
        return Some(("PURCHASE", price_paise));
    };
    if plan == current_plan {
        return Some(("RENEW", price_paise));
    }
    if current_plan != "STARTER"
        || plan != "PRO"
        || !valid_amount(current_price_paise)
        || price_paise <= current_price_paise
    {
        return None;
    }

    // Include any prepaid renewal terms and keep the existing expiry.
    let remaining = i128::from((end - now).num_microseconds()?.max(1));
    let term = i128::from(validity_days) * 86_400_000_000;
    let difference = i128::from((price_paise - current_price_paise) / 100);
    let amount = i64::try_from((difference * remaining + term - 1) / term * 100).ok()?;
    valid_amount(amount).then_some(("UPGRADE", amount))
}

fn valid_amount(paise: i64) -> bool {
    (100..=i64::from(i32::MAX)).contains(&paise) && paise % 100 == 0
}

pub(super) async fn order(
    State(state): State<AppState>,
    user: AuthUser,
    axum::Extension(category): axum::Extension<Category>,
    Json(input): Json<Value>,
) -> AppResult<Json<Value>> {
    if user.blocked("business") {
        return Err(AppError::AccessRestricted("business"));
    }
    let expected = input["amountPaise"]
        .as_i64()
        .filter(|p| valid_amount(*p))
        .ok_or_else(|| AppError::BadRequest("Choose a paid package".into()))?;
    // prepare() compares this expectation with the locked server quote and
    // replaces the request with trusted metadata before any order is created.
    create_razorpay_order(
        &state,
        &user.user_id,
        category.purpose,
        (expected / 100) as i32,
        Some(input),
    )
    .await
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Selection {
    business_id: Uuid,
    plan_code: String,
    grant_id: Option<Uuid>,
    amount_paise: i64,
}

#[derive(sqlx::FromRow)]
struct Snapshot {
    business_name: String,
    processing: bool,
    grant_id: Option<Uuid>,
    current_plan: String,
    current_price: i64,
    starts_at: Option<DateTime<Utc>>,
    expires_at: Option<DateTime<Utc>>,
    price_paise: i64,
    validity_days: i32,
    now: DateTime<Utc>,
}

impl Snapshot {
    fn quote(&self, plan: &str) -> Option<(&'static str, i64)> {
        subscription_quote(
            plan,
            self.price_paise,
            self.validity_days,
            &self.current_plan,
            self.current_price,
            self.expires_at,
            self.now,
        )
    }
}

async fn lock_business(
    conn: &mut PgConnection,
    owner: Uuid,
    category: Category,
    selection: &Selection,
) -> AppResult<Option<Snapshot>> {
    // Read the latest grant in a new statement AFTER obtaining the business lock,
    // so simultaneous captures cannot consume the same grant twice.
    let business = sqlx::query(
        r#"SELECT id FROM businesses WHERE id=$1 AND "ownerId"=$2
            AND type::text=$3 AND status='VERIFIED' AND "deletedAt" IS NULL FOR UPDATE"#,
    )
    .bind(selection.business_id)
    .bind(owner)
    .bind(category.business_type)
    .fetch_optional(&mut *conn)
    .await?;
    if business.is_none() {
        return Ok(None);
    }
    let prefix = category.prefix;
    let processing = category.processing();
    Ok(sqlx::query_as(&format!(
        r#"SELECT b.name AS business_name, {processing} AS processing, s.grant_id,
               s.plan_code AS current_plan, c.price_paise AS current_price, s.starts_at, s.expires_at,
               t.price_paise, t.validity_days, statement_timestamp() AS now
           FROM {prefix}_current_plan($1) s
           JOIN businesses b ON b.id=$1
           JOIN {prefix}_subscription_plans c ON c.code=s.plan_code
           JOIN {prefix}_subscription_plans t ON t.code=$2 FOR SHARE OF c,t"#,
    ))
    .bind(selection.business_id)
    .bind(&selection.plan_code)
    .fetch_optional(conn)
    .await?)
}

pub(crate) async fn prepare(
    conn: &mut PgConnection,
    owner: Uuid,
    purpose: &str,
    input: Option<&Value>,
    rupees: i32,
) -> AppResult<Value> {
    let category = Category::for_purpose(purpose)?;
    let selection = Selection::deserialize(input.unwrap_or(&Value::Null))
        .map_err(|_| AppError::BadRequest("Choose a business and package".into()))?;
    let snapshot = lock_business(conn, owner, category, &selection)
        .await?
        .ok_or_else(|| AppError::NotFound("Verified business or package not found".into()))?;
    if snapshot.processing {
        return Err(AppError::Conflict(
            "Your previous payment is being processed. Refresh before paying again.".into(),
        ));
    }
    let Some((action, amount)) = snapshot.quote(&selection.plan_code) else {
        return Err(AppError::BadRequest(
            "This package is unavailable for this business".into(),
        ));
    };
    if snapshot.grant_id != selection.grant_id
        || selection.amount_paise != amount
        || i64::from(rupees) * 100 != amount
    {
        return Err(AppError::Conflict(
            "Your package or price has changed. Refresh and try again.".into(),
        ));
    }
    Ok(json!({
        "businessId":selection.business_id, "businessName":snapshot.business_name,
        "planCode":selection.plan_code, "planName":if selection.plan_code == "STARTER" { "Starter" } else { "Pro" },
        "action":action, "grantId":snapshot.grant_id, "amountPaise":amount,
        "pricePaise":snapshot.price_paise, "currentPricePaise":snapshot.current_price,
        "validityDays":snapshot.validity_days,
    }))
}

pub(super) async fn fulfil(
    conn: &mut PgConnection,
    order: &PgRow,
    meta: Option<&Value>,
) -> AppResult<()> {
    let refund = || AppError::Conflict(REFUND_REQUIRED.into());
    let meta = meta.ok_or_else(refund)?;
    let selection = Selection::deserialize(meta).map_err(|_| refund())?;
    let category = Category::for_purpose(order.get("purpose"))?;
    let snapshot = lock_business(conn, order.get("userId"), category, &selection)
        .await?
        .ok_or_else(refund)?;
    let (action, amount) = snapshot.quote(&selection.plan_code).ok_or_else(refund)?;
    // Hold the server's original upgrade quote through checkout, as remaining
    // time (and therefore the freshly calculated amount) decreases.
    if snapshot.grant_id != selection.grant_id
        || meta["action"] != action
        || meta["pricePaise"] != snapshot.price_paise
        || meta["currentPricePaise"] != snapshot.current_price
        || meta["validityDays"] != snapshot.validity_days
        || snapshot.now - order.get::<DateTime<Utc>, _>("createdAt") >= Duration::hours(24)
        || !valid_amount(selection.amount_paise)
        || (selection.amount_paise != amount
            && (action != "UPGRADE" || selection.amount_paise < amount))
        || Decimal::from(selection.amount_paise)
            != order.get::<Decimal, _>("amount") * Decimal::from(100)
    {
        return Err(refund());
    }
    let term = Duration::days(i64::from(snapshot.validity_days));
    let (start, end) = match action {
        "UPGRADE" => (snapshot.now, snapshot.expires_at.ok_or_else(refund)?),
        "RENEW" => (
            snapshot.starts_at.ok_or_else(refund)?,
            snapshot.expires_at.ok_or_else(refund)? + term,
        ),
        _ => (snapshot.now, snapshot.now + term),
    };
    let prefix = category.prefix;
    sqlx::query(&format!(
        r#"INSERT INTO {prefix}_subscription_grants
            (business_id,payment_order_id,plan_code,action,amount_paise,starts_at,expires_at)
           VALUES ($1,$2,$3,$4,$5,$6,$7)"#,
    ))
    .bind(selection.business_id)
    .bind(order.get::<Uuid, _>("id"))
    .bind(selection.plan_code)
    .bind(action)
    .bind(selection.amount_paise)
    .bind(start)
    .bind(end)
    .execute(conn)
    .await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn purchase_renewal_and_expiry() {
        let now = Utc::now();
        let end = Some(now + Duration::days(1));
        assert_eq!(subscription_quote("FREE", 0, 0, "FREE", 0, None, now), None);
        assert_eq!(
            subscription_quote("STARTER", 19_900, 30, "FREE", 0, None, now),
            Some(("PURCHASE", 19_900))
        );
        assert_eq!(
            subscription_quote("STARTER", 19_900, 30, "PRO", 39_900, end, now),
            None
        );
        assert_eq!(
            subscription_quote("STARTER", 19_900, 30, "PRO", 39_900, Some(now), now),
            Some(("PURCHASE", 19_900))
        );
        assert_eq!(
            subscription_quote("PRO", 39_900, 30, "PRO", 39_900, end, now),
            Some(("RENEW", 39_900))
        );
    }

    #[test]
    fn upgrade_uses_exact_time_including_prepaid_terms_and_rounds_up() {
        let now = Utc::now();
        let upgrade = |remaining| {
            subscription_quote(
                "PRO",
                39_900,
                30,
                "STARTER",
                19_900,
                Some(now + remaining),
                now,
            )
        };
        assert_eq!(upgrade(Duration::microseconds(1)), Some(("UPGRADE", 100)));
        assert_eq!(upgrade(Duration::days(15)), Some(("UPGRADE", 10_000)));
        assert_eq!(
            upgrade(Duration::days(15) + Duration::seconds(1)),
            Some(("UPGRADE", 10_100))
        );
        assert_eq!(upgrade(Duration::days(45)), Some(("UPGRADE", 30_000)));
    }
}
