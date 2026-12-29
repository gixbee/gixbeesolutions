use super::shop_plans::{require, Feature};
use super::{owned_shop, AppError, AppResult, AppState, AuthUser, Json, Path, Row, State, Uuid};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::postgres::PgRow;

pub(super) async fn claim(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let customer = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    // Keep ownership stable while serializing duplicate and capacity checks on the offer.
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
    // Re-read the effective plan and batch after acquiring the locks. Legacy
    // batches with no explicit claim limit are capped by the current tier.
    let limit = sqlx::query_scalar::<_, i32>(
        r#"SELECT LEAST(o."claimLimit",p.coupons_per_batch)
           FROM shop_live_offers($1) o JOIN businesses b ON b.id=o."businessId"
           CROSS JOIN shop_current_plan($1) s JOIN shop_subscription_plans p ON p.code=s.plan_code
           WHERE o.id=$2 AND b.status='VERIFIED' AND p.redeem AND p.coupons_per_batch>0"#,
    )
    .bind(shop)
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?;
    let existing = sqlx::query(
        r#"SELECT c.id,c.code,c."claimedAt",c."redeemedAt",c."cancelledAt",o."endsAt"
           FROM shop_offer_claims c JOIN shop_offers o ON o.id=c."offerId"
           WHERE c."offerId"=$1 AND c."customerId"=$2"#,
    )
    .bind(id)
    .bind(customer)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some(row) = existing {
        let result = claim_json(&row, limit.is_some());
        tx.commit().await?;
        return Ok(Json(result));
    }
    let limit =
        limit.ok_or_else(|| AppError::Conflict("This offer is no longer available".into()))?;
    let count: i64 =
        sqlx::query_scalar(r#"SELECT COUNT(*) FROM shop_offer_claims WHERE "offerId"=$1"#)
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
    if count >= i64::from(limit) {
        return Err(AppError::Conflict(
            "All available coupons have been claimed".into(),
        ));
    }
    let code = format!(
        "GX-{}",
        &Uuid::new_v4().simple().to_string()[..12].to_uppercase()
    );
    let row = sqlx::query(
        r#"INSERT INTO shop_offer_claims ("offerId","customerId",code) VALUES ($1,$2,$3)
           RETURNING id,code,"claimedAt","redeemedAt","cancelledAt",
             (SELECT "endsAt" FROM shop_offers WHERE shop_offers.id=$1) AS "endsAt""#,
    )
    .bind(id)
    .bind(customer)
    .bind(code)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(claim_json(&row, true)))
}

fn claim_json(row: &PgRow, available: bool) -> Value {
    let redeemed = crate::common::pg::date_json(row, "redeemedAt");
    let cancelled = crate::common::pg::date_json(row, "cancelledAt");
    let status = if !cancelled.is_null() {
        "CANCELLED"
    } else if !redeemed.is_null() {
        "REDEEMED"
    } else if available {
        "ACTIVE"
    } else {
        "EXPIRED"
    };
    json!({
        "id": row.get::<Uuid, _>("id"),
        "code": row.get::<String, _>("code"),
        "claimedAt": crate::common::pg::date_json(row, "claimedAt"),
        "redeemedAt": redeemed,
        "cancelledAt":cancelled,
        "endsAt": crate::common::pg::date_json(row, "endsAt"),
        "status": status,
    })
}

pub(super) async fn mine(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let customer = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(
        r#"SELECT c.id,c.code,c."claimedAt",c."redeemedAt",c."cancelledAt",o."endsAt",o.title,b.name,
                  (c."customerId"<>b."ownerId" AND b.status='VERIFIED' AND b."deletedAt" IS NULL
                    AND EXISTS(SELECT FROM shop_live_offers(b.id) l WHERE l.id=o.id)) AS available
           FROM shop_offer_claims c JOIN shop_offers o ON o.id=c."offerId"
           JOIN businesses b ON b.id=o."businessId" WHERE c."customerId"=$1
           ORDER BY c."claimedAt" DESC LIMIT 100"#,
    )
    .bind(customer)
    .fetch_all(&state.db)
    .await?;
    let items = rows
        .iter()
        .map(|row| {
            let mut item = claim_json(row, row.get("available"));
            item["offerTitle"] = json!(row.get::<String, _>("title"));
            item["businessName"] = json!(row.get::<String, _>("name"));
            item
        })
        .collect();
    Ok(Json(items))
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Vec<Value>>> {
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, Uuid::parse_str(&user.user_id)?, &id).await?;
    let rows = sqlx::query(
        r#"SELECT c.id,c.code,c."claimedAt",c."redeemedAt",c."cancelledAt",o."endsAt",o.title,u.name,
                  (c."customerId"<>b."ownerId" AND b.status='VERIFIED' AND b."deletedAt" IS NULL
                    AND live.id IS NOT NULL) AS available
           FROM shop_offers o JOIN businesses b ON b.id=o."businessId"
           LEFT JOIN shop_live_offers($1) live ON live.id=o.id
           JOIN shop_offer_claims c ON c."offerId"=o.id
           JOIN users u ON u.id=c."customerId" WHERE o."businessId"=$1
           ORDER BY available DESC, (c."redeemedAt" IS NULL AND c."cancelledAt" IS NULL) DESC, c."claimedAt" DESC"#,
    )
    .bind(shop.id)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;
    let items = rows
        .iter()
        .map(|row| {
            let mut item = claim_json(row, row.get("available"));
            item["offerTitle"] = json!(row.get::<String, _>("title"));
            item["customerName"] = json!(row.get::<Option<String>, _>("name"));
            item
        })
        .collect();
    Ok(Json(items))
}

pub(super) async fn redeem(
    State(state): State<AppState>,
    user: AuthUser,
    Path((id, claim_id)): Path<(String, Uuid)>,
) -> AppResult<Json<Value>> {
    process(&state, user, id, claim_id, false).await
}

pub(super) async fn cancel(
    State(state): State<AppState>,
    user: AuthUser,
    Path((id, claim_id)): Path<(String, Uuid)>,
) -> AppResult<Json<Value>> {
    process(&state, user, id, claim_id, true).await
}

async fn process(
    state: &AppState,
    user: AuthUser,
    id: String,
    claim_id: Uuid,
    cancel: bool,
) -> AppResult<Json<Value>> {
    let owner = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, owner, &id).await?;
    let (feature, status, time, actor) = if cancel {
        (Feature::Cancel, "CANCELLED", "cancelledAt", "cancelledBy")
    } else {
        (Feature::Redeem, "REDEEMED", "redeemedAt", "redeemedBy")
    };
    require(&mut tx, shop.id, feature).await?;
    // Only server-defined column names vary. The two outcomes are mutually exclusive.
    let result = sqlx::query(&format!(
        r#"UPDATE shop_offer_claims c SET "{time}"=statement_timestamp(),"{actor}"=$3
           FROM shop_live_offers($2) o JOIN businesses b ON b.id=o."businessId"
           WHERE c.id=$1 AND o.id=c."offerId" AND c."redeemedAt" IS NULL AND c."cancelledAt" IS NULL
             AND b."ownerId"=$3 AND c."customerId"<>b."ownerId" AND b.status='VERIFIED'"#,
    ))
    .bind(claim_id)
    .bind(shop.id)
    .bind(owner)
    .execute(&mut *tx)
    .await?;
    if result.rows_affected() == 0 {
        let already: Option<bool> = sqlx::query_scalar(&format!(
            r#"SELECT c."{time}" IS NOT NULL FROM shop_offer_claims c
               JOIN shop_offers o ON o.id=c."offerId" WHERE c.id=$1 AND o."businessId"=$2"#,
        ))
        .bind(claim_id)
        .bind(shop.id)
        .fetch_optional(&mut *tx)
        .await?;
        match already {
            Some(true) => {}
            Some(false) => {
                return Err(AppError::Conflict("This coupon is no longer active".into()))
            }
            None => return Err(AppError::NotFound("Coupon not found".into())),
        }
    }
    tx.commit().await?;
    Ok(Json(json!({"status":status})))
}

#[derive(Deserialize)]
pub(super) struct Redemption {
    code: String,
}

pub(super) async fn redeem_as_operator(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(body): Json<Redemption>,
) -> AppResult<Json<Value>> {
    let operator = Uuid::parse_str(&user.user_id)?;
    let code = body.code.trim().to_ascii_uppercase();
    if code.len() != 15
        || !code.starts_with("GX-")
        || !code[3..].bytes().all(|c| c.is_ascii_hexdigit())
    {
        return Err(AppError::BadRequest(
            "Enter the customer's coupon code".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    super::operators::require_access(
        &mut tx,
        business,
        operator,
        super::operators::Permission::Redeem,
        true,
    )
    .await?;
    require(&mut tx, business, Feature::Redeem).await?;
    let result = sqlx::query_scalar::<_, String>(
        r#"UPDATE shop_offer_claims c SET "redeemedAt"=statement_timestamp(),"redeemedBy"=$3
           FROM shop_live_offers($2) o JOIN businesses b ON b.id=o."businessId"
           WHERE c.code=$1 AND o."businessId"=$2 AND o.id=c."offerId"
             AND b.status::text='VERIFIED' AND c."redeemedAt" IS NULL AND c."customerId"<>b."ownerId"
             AND c."cancelledAt" IS NULL AND c."customerId"<>$3
           RETURNING o.title"#,
    )
    .bind(&code)
    .bind(business)
    .bind(operator)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some(title) = result {
        tx.commit().await?;
        return Ok(Json(json!({"status": "REDEEMED", "offerTitle": title})));
    }
    let prior: Option<bool> = sqlx::query_scalar(
        r#"SELECT c."redeemedAt" IS NOT NULL FROM shop_offer_claims c
           JOIN shop_offers o ON o.id=c."offerId" WHERE c.code=$1 AND o."businessId"=$2"#,
    )
    .bind(code)
    .bind(business)
    .fetch_optional(&mut *tx)
    .await?;
    let message = match prior {
        Some(true) => "This coupon was already redeemed",
        Some(false) => "This coupon is no longer active",
        None => return Err(AppError::NotFound("Coupon not found for this shop".into())),
    };
    Err(AppError::Conflict(message.into()))
}
