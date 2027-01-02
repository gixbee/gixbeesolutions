use super::shop_plans::{require, Feature};
use super::{AppError, AppResult, AppState, AuthUser, Json, Path, Row, State, Uuid};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::PgConnection;

use crate::payments::SHOP_COUPON_COST as CLAIM_COINS;

async fn coin_balance(conn: &mut PgConnection, uid: Uuid) -> AppResult<i64> {
    Ok(sqlx::query_scalar(
        "SELECT COALESCE(SUM(amount),0) FROM shop_coupon_coin_ledger WHERE user_id=$1",
    )
    .bind(uid)
    .fetch_one(conn)
    .await?)
}

pub(super) async fn balance(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut conn = state.db.acquire().await?;
    let balance = coin_balance(&mut conn, uid).await?;
    Ok(Json(json!({"balance":balance, "claimCoins":CLAIM_COINS})))
}

#[derive(Deserialize)]
pub(super) struct Claim {
    #[serde(rename = "acceptCoins")]
    accept_coins: Option<i32>,
}

// Pausing stops new claims only. Already-issued coupons keep their terms
// and deadline even after the linked display offer is changed or paused.
const ACTIVE: &str = r#"
    c."customerId"<>b."ownerId" AND b.status='VERIFIED' AND b."deletedAt" IS NULL
    AND o."isActive" AND o."claimMode"='CLAIM'
    AND o."createdAt">=shop_day_start()
    AND (o."endsAt" IS NULL OR o."endsAt">statement_timestamp())
    AND EXISTS (SELECT FROM shop_current_plan(b.id) s
        JOIN shop_subscription_plans p ON p.code=s.plan_code WHERE p.redeem)"#;

pub(super) async fn claim(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(body): Json<Claim>,
) -> AppResult<Json<Value>> {
    let customer = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    // Serialize competing claims on this batch and ownership changes.
    let (shop, owner): (Uuid, Uuid) = sqlx::query_as(
        r#"SELECT b.id,b."ownerId" FROM businesses b JOIN shop_offers o ON o."businessId"=b.id
           WHERE b.type='SHOP' AND b."deletedAt" IS NULL AND o.id=$1 AND o."claimMode"='CLAIM'
             AND o.kind IN ('FLASH','NORMAL') FOR SHARE OF b FOR UPDATE OF o"#,
    )
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Claimable offer not found".into()))?;
    if owner == customer {
        return Err(AppError::BadRequest("You own this offer".into()));
    }

    // Returning an existing claim is free, even if claiming has since paused.
    let existing = history(&mut tx, Some(customer), None, Some(id)).await?;
    if let Some(prior) = existing.into_iter().next() {
        tx.commit().await?;
        return Ok(Json(prior));
    }
    // A customer can buy from two different shops simultaneously. Serialize
    // only their debits, then read the balance in a fresh statement snapshot.
    sqlx::query(
        "SELECT pg_advisory_xact_lock(hashtextextended('shop-coins:' || $1::uuid::text,0))",
    )
    .bind(customer)
    .execute(&mut *tx)
    .await?;
    // Different batches can be claimed concurrently. Check across the whole
    // shop after acquiring the customer's debit lock, in a fresh snapshot.
    let already_claimed: bool = sqlx::query_scalar(
        r#"SELECT EXISTS (
            SELECT FROM shop_offer_claims c JOIN shop_offers o ON o.id=c."offerId"
            WHERE c."customerId"=$1 AND o."businessId"=$2
              AND c."claimedAt">=shop_day_start() AND c."cancelledAt" IS NULL
              AND (c."redeemedAt" IS NOT NULL OR
                   (o."isActive" AND (o."endsAt" IS NULL OR o."endsAt">statement_timestamp())))
        )"#,
    )
    .bind(customer)
    .bind(shop)
    .fetch_one(&mut *tx)
    .await?;
    if already_claimed {
        return Err(AppError::Conflict(
            "You already have a coupon for this business today".into(),
        ));
    }
    let limit = sqlx::query_scalar::<_, i32>(
        r#"SELECT LEAST(o."claimLimit",p.coupons_per_batch)
           FROM shop_live_offers($1) o JOIN businesses b ON b.id=o."businessId"
           CROSS JOIN shop_current_plan($1) s JOIN shop_subscription_plans p ON p.code=s.plan_code
           WHERE o.id=$2 AND NOT o.paused AND b.status='VERIFIED' AND p.redeem AND p.coupons_per_batch>0
             AND s.expires_at>=LEAST(o."endsAt",shop_day_start()+interval '24 hours')"#,
    )
    .bind(shop)
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::Conflict("This offer is no longer available".into()))?;
    let count: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*) FROM shop_offer_claims WHERE "offerId"=$1 AND "cancelledAt" IS NULL"#,
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if count >= i64::from(limit) {
        return Err(AppError::Conflict(
            "All available coupons have been claimed".into(),
        ));
    }
    if body.accept_coins != Some(CLAIM_COINS) {
        return Err(AppError::BadRequest(
            "Confirm the two-coin coupon charge first".into(),
        ));
    }
    if coin_balance(&mut tx, customer).await? < i64::from(CLAIM_COINS) {
        return Err(AppError::Conflict(
            "You need 2 shop coins to claim this coupon".into(),
        ));
    }
    let code = format!(
        "GX-{}",
        &Uuid::new_v4().simple().to_string()[..12].to_uppercase()
    );
    let claim_id: Uuid = sqlx::query_scalar(
        r#"INSERT INTO shop_offer_claims ("offerId","customerId",code,"claimedAt",coins_charged,terms_snapshot)
           SELECT id,$2,$3,statement_timestamp(),$4,
              COALESCE(terms,'{}'::jsonb) || jsonb_build_object('title',title,'summary',discount,'scenario_type',scenario_type)
           FROM shop_offers WHERE id=$1 AND "createdAt">=shop_day_start()
             AND ("endsAt" IS NULL OR "endsAt">statement_timestamp())
           RETURNING id"#,
    )
    .bind(id)
    .bind(customer)
    .bind(code)
    .bind(CLAIM_COINS)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::Conflict("This coupon has expired".into()))?;
    sqlx::query(
        "INSERT INTO shop_coupon_coin_ledger(user_id,claim_id,entry_type,amount)
                VALUES($1,$2,'coupon_claim',$3)",
    )
    .bind(customer)
    .bind(claim_id)
    .bind(-CLAIM_COINS)
    .execute(&mut *tx)
    .await?;
    let result = history(&mut tx, Some(customer), None, Some(id))
        .await?
        .into_iter()
        .next()
        .ok_or_else(|| AppError::Conflict("Could not read the coupon".into()))?;
    tx.commit().await?;
    Ok(Json(result))
}

async fn history(
    conn: &mut PgConnection,
    customer: Option<Uuid>,
    shop: Option<Uuid>,
    offer: Option<Uuid>,
) -> AppResult<Vec<Value>> {
    // Public client and shop counter see the same status, expiry and snapshot.
    // Return only a first name and four digits to an authorised shop.
    let rows = sqlx::query(&format!(r#"
        SELECT c.*, o."endsAt", b.id AS shop_id, b.name AS business_name, o.title, o.discount,
               b.status='VERIFIED' AND b."deletedAt" IS NULL AS listed,
               b.location, b.phone, b.shop_opening_hours,
               o.terms, o.scenario_type, ({ACTIVE}) AS available,
               COALESCE(o.service_date,(c."claimedAt" AT TIME ZONE 'Asia/Kolkata')::date)::text AS service_date,
               split_part(trim(u.name),' ',1) AS first_name,
               right(regexp_replace(u."phoneNumber",'[^0-9]','','g'),4) AS last4,
               actor.name AS handled_by
        FROM shop_offer_claims c
        JOIN shop_offers o ON o.id=c."offerId"
        JOIN businesses b ON b.id=o."businessId"
        JOIN users u ON u.id=c."customerId"
        LEFT JOIN users actor ON actor.id=COALESCE(c."redeemedBy",c."cancelledBy")
        WHERE ($1::uuid IS NULL OR c."customerId"=$1)
          AND ($2::uuid IS NULL OR b.id=$2)
          AND ($3::uuid IS NULL OR o.id=$3)
          AND ($1 IS NOT NULL OR $2 IS NOT NULL)
        ORDER BY c."claimedAt" DESC
        LIMIT CASE WHEN $1 IS NOT NULL THEN 100 END"#))
        .bind(customer).bind(shop).bind(offer)
        .fetch_all(conn).await?;
    let mut items = Vec::with_capacity(rows.len());
    for row in rows {
        let redeemed = crate::common::pg::date_json(&row, "redeemedAt");
        let cancelled = crate::common::pg::date_json(&row, "cancelledAt");
        let status = if !cancelled.is_null() {
            "CANCELLED"
        } else if !redeemed.is_null() {
            "REDEEMED"
        } else if row.get::<bool, _>("available") {
            "ACTIVE"
        } else {
            "EXPIRED"
        };
        let snapshot: Value = row.get("terms_snapshot");
        let terms: Option<Value> = row.get("terms");
        let mut item = json!({
            "id": row.get::<Uuid, _>("id"),
            "code": row.get::<String, _>("code"),
            "offerId": row.get::<Uuid, _>("offerId"),
            "claimedAt": crate::common::pg::date_json(&row, "claimedAt"),
            "redeemedAt": redeemed,
            "cancelledAt":cancelled,
            "endsAt": crate::common::pg::date_json(&row, "endsAt"),
            "status": status,
            "businessName": row.get::<String,_>("business_name"),
            "offerTitle":snapshot["title"].as_str().unwrap_or_else(|| row.get::<&str,_>("title")),
            "offerSummary":snapshot["summary"].as_str().or_else(|| row.get::<Option<&str>,_>("discount")),
            "exclusionNote":snapshot.get("exclusion_note").or_else(||terms.as_ref()?.get("exclusion_note")),
            "scenarioType":snapshot["scenario_type"].as_str().or_else(||row.get::<Option<&str>,_>("scenario_type")),
            "serviceDate":row.get::<&str,_>("service_date"),
            "cancelReason":row.get::<Option<&str>,_>("cancel_reason"),
            "coinsCharged":row.get::<i32,_>("coins_charged"),
            "coinsRefunded":row.get::<i32,_>("coins_refunded"),
        });
        if customer.is_some() {
            item["businessId"] = json!(row.get::<Uuid, _>("shop_id"));
            item["resolvedAt"] = if cancelled.is_null() {
                redeemed
            } else {
                cancelled
            };
            item["terms"] = if snapshot == json!({}) {
                terms.unwrap_or_default()
            } else {
                snapshot
            };
            if row.get::<bool, _>("listed") {
                item["location"] = json!(row.get::<&str, _>("location"));
                item["phone"] = json!(row.get::<Option<&str>, _>("phone"));
                item["openingHours"] = json!(row.get::<Option<&str>, _>("shop_opening_hours"));
            }
        }
        if shop.is_some() {
            item["customerName"] = json!(row.get::<Option<&str>, _>("first_name"));
            item["phoneLast4"] = json!(row.get::<Option<&str>, _>("last4"));
            item["handledBy"] = json!(row.get::<Option<&str>, _>("handled_by"));
        }
        items.push(item);
    }
    Ok(items)
}

pub(super) async fn mine(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let customer = Uuid::parse_str(&user.user_id)?;
    let mut conn = state.db.acquire().await?;
    Ok(Json(history(&mut conn, Some(customer), None, None).await?))
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(shop): Path<Uuid>,
) -> AppResult<Json<Vec<Value>>> {
    let mut tx = state.db.begin().await?;
    super::shop_flow::access(&mut tx, shop, Uuid::parse_str(&user.user_id)?).await?;
    let items = history(&mut tx, None, Some(shop), None).await?;
    tx.commit().await?;
    Ok(Json(items))
}

#[derive(Deserialize)]
pub(super) struct Cancellation {
    reason: Option<String>,
}

#[derive(Deserialize)]
pub(super) struct Redemption {
    code: String,
}

pub(super) async fn redeem(
    State(state): State<AppState>,
    user: AuthUser,
    Path((shop, claim)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    resolve(&state, user, shop, Some(claim), None, None).await
}

pub(super) async fn cancel(
    State(state): State<AppState>,
    user: AuthUser,
    Path((shop, claim)): Path<(Uuid, Uuid)>,
    Json(body): Json<Cancellation>,
) -> AppResult<Json<Value>> {
    resolve(&state, user, shop, Some(claim), None, Some(body)).await
}

pub(super) async fn redeem_as_operator(
    State(state): State<AppState>,
    user: AuthUser,
    Path(shop): Path<Uuid>,
    Json(body): Json<Redemption>,
) -> AppResult<Json<Value>> {
    let code = body.code.trim().to_ascii_uppercase();
    if code.len() != 15
        || !code.starts_with("GX-")
        || !code[3..].bytes().all(|c| c.is_ascii_hexdigit())
    {
        return Err(AppError::BadRequest(
            "Enter the customer's coupon code".into(),
        ));
    }
    resolve(&state, user, shop, None, Some(code), None).await
}

fn cancel_reason(body: &Cancellation) -> AppResult<&str> {
    match body.reason.as_deref() {
        Some(reason @ ("product_not_liked" | "size_stock_unavailable" | "other")) => Ok(reason),
        _ => Err(AppError::BadRequest("Choose a cancellation reason".into())),
    }
}

async fn resolve(
    state: &AppState,
    user: AuthUser,
    shop: Uuid,
    claim: Option<Uuid>,
    code: Option<String>,
    cancellation: Option<Cancellation>,
) -> AppResult<Json<Value>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    if code.is_some() {
        super::operators::require_access(
            &mut tx,
            shop,
            actor,
            super::operators::Permission::Redeem,
            true,
        )
        .await?;
    } else {
        super::shop_flow::access(&mut tx, shop, actor).await?;
    }
    let (feature, status) = if cancellation.is_some() {
        (Feature::Cancel, "CANCELLED")
    } else {
        (Feature::Redeem, "REDEEMED")
    };
    require(&mut tx, shop, feature).await?;
    let reason = cancellation.as_ref().map(cancel_reason).transpose()?;
    // The conditional update, refund and ledger write are one transaction.
    // Replays can read the completed outcome but cannot issue a second refund.
    let result = sqlx::query(&format!(
        r#"UPDATE shop_offer_claims c SET
           "redeemedAt"=CASE WHEN $5::text IS NULL THEN statement_timestamp() END,
           "redeemedBy"=CASE WHEN $5 IS NULL THEN $3::uuid END,
           "cancelledAt"=CASE WHEN $5 IS NOT NULL THEN statement_timestamp() END,
           "cancelledBy"=CASE WHEN $5 IS NOT NULL THEN $3::uuid END,
           cancel_reason=$5,coins_refunded=CASE WHEN $5 IS NOT NULL THEN coins_charged ELSE 0 END
           FROM shop_offers o JOIN businesses b ON b.id=o."businessId"
           WHERE (c.id=$1 OR c.code=$4) AND o."businessId"=$2 AND o.id=c."offerId"
             AND c."redeemedAt" IS NULL AND c."cancelledAt" IS NULL AND c."customerId"<>$3
             AND {ACTIVE}
           RETURNING c.id,c."customerId",c.coins_refunded,o.title"#,
    ))
    .bind(claim)
    .bind(shop)
    .bind(actor)
    .bind(&code)
    .bind(reason)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(row) = result else {
        let prior = sqlx::query(
            r#"SELECT c."redeemedAt" IS NOT NULL AS redeemed, c."cancelledAt" IS NOT NULL AS cancelled,
                      c.coins_refunded
               FROM shop_offer_claims c JOIN shop_offers o ON o.id=c."offerId"
               WHERE (c.id=$1 OR c.code=$3) AND o."businessId"=$2"#,
        ).bind(claim).bind(shop).bind(&code).fetch_optional(&mut *tx).await?
            .ok_or_else(|| AppError::NotFound("Coupon not found for this shop".into()))?;
        if prior.get::<bool, _>(if reason.is_some() {
            "cancelled"
        } else {
            "redeemed"
        }) {
            if code.is_some() {
                return Err(AppError::Conflict(
                    "This coupon was already redeemed".into(),
                ));
            }
            return Ok(Json(
                json!({"status":status,"coinsRefunded":prior.get::<i32,_>("coins_refunded")}),
            ));
        }
        return Err(AppError::Conflict("This coupon is no longer active".into()));
    };
    let refund: i32 = row.get("coins_refunded");
    if refund > 0 {
        let inserted = sqlx::query(
            "INSERT INTO shop_coupon_coin_ledger(user_id,claim_id,entry_type,amount)
             SELECT user_id,claim_id,'shop_cancel_refund',-amount FROM shop_coupon_coin_ledger
             WHERE claim_id=$1 AND user_id=$2 AND entry_type='coupon_claim' AND amount=-$3::integer"
        ).bind(row.get::<Uuid,_>("id")).bind(row.get::<Uuid,_>("customerId"))
            .bind(refund).execute(&mut *tx).await?;
        if inserted.rows_affected() != 1 {
            return Err(AppError::Conflict(
                "Could not confirm the original coupon charge".into(),
            ));
        }
    }
    tx.commit().await?;
    Ok(Json(
        json!({"status":status,"offerTitle":row.get::<&str,_>("title"),"coinsRefunded":refund}),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shop_cancellation_requires_a_supported_reason() {
        for reason in ["product_not_liked", "size_stock_unavailable", "other"] {
            let body = Cancellation {
                reason: Some(reason.into()),
            };
            assert_eq!(cancel_reason(&body).unwrap(), reason);
        }
        for reason in [None, Some("".into()), Some("cancelled".into())] {
            assert!(cancel_reason(&Cancellation { reason }).is_err());
        }
    }
}
