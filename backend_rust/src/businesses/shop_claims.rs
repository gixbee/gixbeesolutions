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
    // Lock the offer so the duplicate check and capacity check share one writer.
    let offer = sqlx::query(
        r#"SELECT o."claimLimit",b."ownerId",
                  (o."isActive" AND b.status::text='VERIFIED'
                    AND (o."endsAt" IS NULL OR o."endsAt">NOW())) AS available
           FROM shop_offers o JOIN businesses b ON b.id=o."businessId"
           WHERE o.id=$1 AND o."claimMode"='CLAIM' AND o.kind IN ('FLASH','NORMAL')
           FOR UPDATE OF o"#,
    )
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Claimable offer not found".into()))?;
    if offer.get::<Uuid, _>("ownerId") == customer {
        return Err(AppError::BadRequest("You own this offer".into()));
    }
    let existing = sqlx::query(
        r#"SELECT c.id,c.code,c."claimedAt",c."redeemedAt",o."endsAt"
           FROM shop_offer_claims c JOIN shop_offers o ON o.id=c."offerId"
           WHERE c."offerId"=$1 AND c."customerId"=$2"#,
    )
    .bind(id)
    .bind(customer)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some(row) = existing {
        let result = claim_json(&row, offer.get("available"));
        tx.commit().await?;
        return Ok(Json(result));
    }
    if !offer.get::<bool, _>("available") {
        return Err(AppError::Conflict(
            "This offer is no longer available".into(),
        ));
    }
    if let Some(limit) = offer.get::<Option<i32>, _>("claimLimit") {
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
    }
    let code = format!(
        "GX-{}",
        &Uuid::new_v4().simple().to_string()[..12].to_uppercase()
    );
    let row = sqlx::query(
        r#"INSERT INTO shop_offer_claims ("offerId","customerId",code) VALUES ($1,$2,$3)
           RETURNING id,code,"claimedAt","redeemedAt",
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
    let status = if !redeemed.is_null() {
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
        r#"SELECT c.id,c.code,c."claimedAt",c."redeemedAt",o."endsAt",o.title,b.name,
                  (o."isActive" AND b.status::text='VERIFIED'
                    AND (o."endsAt" IS NULL OR o."endsAt">NOW())) AS available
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
    let business = owned_shop(&state, &user, &id).await?;
    let rows = sqlx::query(
        r#"SELECT c.id,c.code,c."claimedAt",c."redeemedAt",o."endsAt",o.title,u.name,
                  (o."isActive" AND b.status::text='VERIFIED'
                    AND (o."endsAt" IS NULL OR o."endsAt">NOW())) AS available
           FROM shop_offers o JOIN businesses b ON b.id=o."businessId"
           JOIN shop_offer_claims c ON c."offerId"=o.id
           JOIN users u ON u.id=c."customerId" WHERE o."businessId"=$1
           ORDER BY (c."redeemedAt" IS NULL AND o."isActive" AND b.status::text='VERIFIED'
             AND (o."endsAt" IS NULL OR o."endsAt">NOW())) DESC, c."claimedAt" DESC"#,
    )
    .bind(business)
    .fetch_all(&state.db)
    .await?;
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
    let business = owned_shop(&state, &user, &id).await?;
    let redeemed = sqlx::query(
        r#"UPDATE shop_offer_claims c SET "redeemedAt"=NOW(),"redeemedBy"=$3
           FROM shop_offers o JOIN businesses b ON b.id=o."businessId"
           WHERE c.id=$1 AND o."businessId"=$2 AND o.id=c."offerId" AND c."redeemedAt" IS NULL
             AND o."isActive" AND b.status::text='VERIFIED'
             AND (o."endsAt" IS NULL OR o."endsAt">NOW())"#,
    )
    .bind(claim_id)
    .bind(business)
    .bind(Uuid::parse_str(&user.user_id)?)
    .execute(&state.db)
    .await?;
    if redeemed.rows_affected() == 0 {
        let already_redeemed: Option<bool> = sqlx::query_scalar(
            r#"SELECT c."redeemedAt" IS NOT NULL FROM shop_offer_claims c
               JOIN shop_offers o ON o.id=c."offerId" WHERE c.id=$1 AND o."businessId"=$2"#,
        )
        .bind(claim_id)
        .bind(business)
        .fetch_optional(&state.db)
        .await?;
        match already_redeemed {
            Some(true) => {}
            Some(false) => {
                return Err(AppError::Conflict("This coupon is no longer active".into()))
            }
            None => return Err(AppError::NotFound("Coupon not found".into())),
        }
    }
    Ok(Json(json!({"status": "REDEEMED"})))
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
    let allowed = sqlx::query_scalar::<_, Uuid>(
        r#"SELECT o."userId" FROM business_operators o JOIN businesses b ON b.id=o."businessId"
           WHERE o."businessId"=$1 AND o."userId"=$2 AND o.status='ACTIVE'
             AND o.role IN ('MANAGER','CASHIER') AND b.type::text='SHOP' AND b.status::text='VERIFIED'
           FOR SHARE OF o"#,
    ).bind(business).bind(operator).fetch_optional(&mut *tx).await?;
    if allowed.is_none() {
        return Err(AppError::Forbidden(
            "Coupon redemption requires active shop access".into(),
        ));
    }
    let result = sqlx::query_scalar::<_, String>(
        r#"UPDATE shop_offer_claims c SET "redeemedAt"=NOW(),"redeemedBy"=$3
           FROM shop_offers o JOIN businesses b ON b.id=o."businessId"
           WHERE c.code=$1 AND o."businessId"=$2 AND o.id=c."offerId"
             AND b.status::text='VERIFIED' AND c."redeemedAt" IS NULL
             AND o."isActive" AND (o."endsAt" IS NULL OR o."endsAt">NOW())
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
