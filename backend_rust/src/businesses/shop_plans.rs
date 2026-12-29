//! Shop-only authorisation. Callers lock the business before checking usage
//! so two operators, a payment and an owner cannot spend the same seat/slot.
use super::{
    get, json, owned_shop, patch, post, AppError, AppResult, AppState, AuthUser, Deserialize, Json,
    Path, Router, Row, State, Uuid, Value,
};
use sqlx::{postgres::PgRow, PgConnection};

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/{id}/subscription", get(subscription))
        .route("/{id}/operator-summary", get(summary))
        .route("/{id}/shop-gallery", patch(gallery))
        .route("/{id}/offers/{offerId}/end", post(end_offer))
}

async fn current(db: &mut PgConnection, shop: Uuid) -> AppResult<PgRow> {
    sqlx::query(
        r#"SELECT s.*, p.price_paise, p.general_offers, p.daily_batches AS batch_limit,
                  p.coupons_per_batch,p.operators,p.repeat_yesterday,b.shop_photos,
                  b.status='VERIFIED' AS verified, statement_timestamp() AS as_of
           FROM shop_subscription_state($1) s JOIN shop_subscription_plans p ON p.code=s.plan_code
           JOIN businesses b ON b.id=$1 WHERE b."deletedAt" IS NULL"#,
    )
    .bind(shop)
    .fetch_optional(db)
    .await?
    .ok_or_else(|| AppError::NotFound("Shop subscription unavailable".into()))
}

async fn subscription(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, Uuid::parse_str(&user.user_id)?, &id)
        .await?
        .id;
    let s = current(&mut tx, shop).await?;
    let plan: &str = s.get("plan_code");
    let catalogue = sqlx::query("SELECT * FROM shop_subscription_plans ORDER BY price_paise")
        .fetch_all(&mut *tx)
        .await?;
    let plans: Vec<_> = catalogue
        .iter()
        .map(|p| {
            let code: &str = p.get("code");
            let price: i64 = p.get("price_paise");
            let days: i32 = p.get("validity_days");
            let quote = if s.get::<bool, _>("verified") {
                crate::payments::subscription_quote(
                    code,
                    price,
                    days,
                    plan,
                    s.get("price_paise"),
                    s.get("expires_at"),
                    s.get("as_of"),
                )
            } else {
                None
            };
            json!({
                "code":code,"pricePaise":price,"validityDays":days,
                "generalOffers":p.get::<Option<i32>,_>("general_offers"),
                "dailyBatches":p.get::<i32,_>("daily_batches"),
                "couponsPerBatch":p.get::<i32,_>("coupons_per_batch"),
                "operators":p.get::<i32,_>("operators"),
                "repeatYesterday":p.get::<bool,_>("repeat_yesterday"),
                "redeem":p.get::<bool,_>("redeem"),"cancel":p.get::<bool,_>("cancel"),
                "operatorSummary":p.get::<bool,_>("operator_summary"),
                "action":quote.map(|q|q.0),"amountPaise":quote.map(|q|q.1)
            })
        })
        .collect();
    let yesterday = if s.get::<bool, _>("repeat_yesterday") {
        sqlx::query_scalar::<_, Value>(
            r#"SELECT jsonb_build_object('id',id,'title',title,'kind',kind,'discount',discount,
                    'category',category,'claimLimit',"claimLimit",'code',code,'endsAt',"endsAt")
               FROM shop_offers WHERE "businessId"=$1 AND "claimMode"='CLAIM'
                 AND "createdAt">=shop_day_start()-interval '24 hours' AND "createdAt"<shop_day_start()
               ORDER BY "createdAt" DESC"#,
        ).bind(shop).fetch_all(&mut *tx).await?
    } else {
        Vec::new()
    };
    tx.commit().await?;
    Ok(Json(json!({
        "planCode":plan,"status":s.get::<&str,_>("status"),
        "startsAt":crate::common::pg::date_json(&s,"starts_at"),
        "expiresAt":crate::common::pg::date_json(&s,"expires_at"),
        "lastPlan":s.get::<Option<&str>,_>("last_plan"),
        "grantId":s.get::<Option<Uuid>,_>("grant_id"),
        "usage":{"liveOffers":s.get::<i64,_>("live_offers"),"dailyBatches":s.get::<i64,_>("daily_batches"),
            "activeOperators":s.get::<i64,_>("active_operators"),"pendingOperators":s.get::<i64,_>("pending_operators")},
        "plans":plans,"yesterdayBatches":yesterday,"photos":s.get::<Vec<String>,_>("shop_photos")
    })))
}

fn limit_error(s: &PgRow, message: &str) -> AppError {
    let suggestion = match s.get::<&str, _>("plan_code") {
        "FREE" => " Upgrade to Starter for more access.",
        "STARTER" => " Upgrade to Pro for higher limits.",
        _ => "",
    };
    AppError::Conflict(format!("{message}{suggestion}"))
}

pub(super) async fn check_offer(
    db: &mut PgConnection,
    shop: Uuid,
    batch: bool,
    quantity: Option<i32>,
    repeat: Option<Uuid>,
) -> AppResult<()> {
    let s = current(db, shop).await?;
    if !batch {
        if repeat.is_some() {
            return Err(AppError::BadRequest(
                "Only coupon batches can be repeated".into(),
            ));
        }
        if s.get::<Option<i32>, _>("general_offers")
            .is_some_and(|n| s.get::<i64, _>("live_offers") >= i64::from(n))
        {
            return Err(limit_error(
                &s,
                "Live offer limit reached. End an offer to free a slot.",
            ));
        }
        return Ok(());
    }
    if s.get::<i64, _>("daily_batches") >= i64::from(s.get::<i32, _>("batch_limit")) {
        return Err(limit_error(
            &s,
            "No more coupon batches are available today.",
        ));
    }
    let max = s.get::<i32, _>("coupons_per_batch");
    if !quantity.is_some_and(|n| (1..=max).contains(&n)) {
        return Err(AppError::BadRequest(format!(
            "Choose between 1 and {max} coupons per batch."
        )));
    }
    if let Some(from) = repeat {
        if !s.get::<bool, _>("repeat_yesterday") {
            return Err(AppError::Forbidden(
                "Your plan does not include repeat setup".into(),
            ));
        }
        let valid: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT FROM shop_offers WHERE id=$1 AND "businessId"=$2 AND "claimMode"='CLAIM'
                AND "createdAt">=shop_day_start()-interval '24 hours' AND "createdAt"<shop_day_start())"#,
        ).bind(from).bind(shop).fetch_one(db).await?;
        if !valid {
            return Err(AppError::BadRequest(
                "Choose one of yesterday's batches from this shop".into(),
            ));
        }
    }
    Ok(())
}

pub(super) async fn check_invitation(db: &mut PgConnection, shop: Uuid) -> AppResult<()> {
    let s = current(db, shop).await?;
    let used = s.get::<i64, _>("active_operators") + s.get::<i64, _>("pending_operators");
    if used >= i64::from(s.get::<i32, _>("operators")) {
        return Err(limit_error(
            &s,
            "Operator limit reached. Pending invitations reserve a place.",
        ));
    }
    Ok(())
}

pub(super) async fn require_seat(db: &mut PgConnection, shop: Uuid, uid: Uuid) -> AppResult<()> {
    let ok: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT FROM shop_operator_seats($1) s JOIN businesses b ON b.id=$1
             WHERE s.user_id=$2 AND b."deletedAt" IS NULL)"#,
    )
    .bind(shop)
    .bind(uid)
    .fetch_one(db)
    .await?;
    if !ok {
        return Err(AppError::Forbidden(
            "Operator access is unavailable on this shop's plan".into(),
        ));
    }
    Ok(())
}

pub(super) enum Feature {
    Redeem,
    Cancel,
    Summary,
}

pub(super) async fn require(db: &mut PgConnection, shop: Uuid, feature: Feature) -> AppResult<()> {
    let row = sqlx::query(
        "SELECT p.redeem,p.cancel,p.operator_summary FROM shop_current_plan($1) s
        JOIN shop_subscription_plans p ON p.code=s.plan_code",
    )
    .bind(shop)
    .fetch_optional(db)
    .await?;
    let column = match feature {
        Feature::Redeem => "redeem",
        Feature::Cancel => "cancel",
        Feature::Summary => "operator_summary",
    };
    if row.is_some_and(|r| r.get::<bool, _>(column)) {
        return Ok(());
    }
    Err(AppError::Forbidden(
        match feature {
            Feature::Summary => "Upgrade to Pro to see activity by operator.",
            _ => "Coupon history is read-only. Upgrade to Starter to manage coupons.",
        }
        .into(),
    ))
}

async fn summary(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Vec<Value>>> {
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, Uuid::parse_str(&user.user_id)?, &id)
        .await?
        .id;
    require(&mut tx, shop, Feature::Summary).await?;
    let items = sqlx::query_scalar(
        r#"SELECT jsonb_build_object('userId',u.id,'name',u.name,
               'redeemed',count(c."redeemedAt"),'cancelled',count(c."cancelledAt"))
           FROM shop_offers o JOIN shop_offer_claims c ON c."offerId"=o.id
           JOIN users u ON u.id=COALESCE(c."redeemedBy",c."cancelledBy")
           WHERE o."businessId"=$1 GROUP BY u.id,u.name ORDER BY u.name,u.id"#,
    )
    .bind(shop)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(items))
}

async fn end_offer(
    State(state): State<AppState>,
    user: AuthUser,
    Path((id, offer)): Path<(String, Uuid)>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, Uuid::parse_str(&user.user_id)?, &id)
        .await?
        .id;
    let batch = sqlx::query_scalar::<_, bool>(
        r#"SELECT "claimMode"='CLAIM' FROM shop_offers WHERE id=$1 AND "businessId"=$2"#,
    )
    .bind(offer)
    .bind(shop)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Offer not found".into()))?;
    if batch {
        require(&mut tx, shop, Feature::Cancel).await?;
    }
    sqlx::query(r#"UPDATE shop_offers SET "isActive"=false WHERE id=$1 AND "businessId"=$2"#)
        .bind(offer)
        .bind(shop)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(Json(json!({"isActive":false})))
}

#[derive(Deserialize)]
struct Gallery {
    photos: Vec<String>,
}

fn public_photo(url: &str) -> bool {
    url.strip_prefix("/uploads/")
        .and_then(|s| s.rsplit_once('.'))
        .is_some_and(|(id, ext)| {
            matches!(ext, "jpg" | "jpeg" | "png" | "webp")
                && Uuid::parse_str(id).is_ok_and(|v| v.to_string() == id)
        })
}

async fn gallery(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Gallery>,
) -> AppResult<Json<Value>> {
    if body.photos.len() > 20 || !body.photos.iter().all(|p| public_photo(p)) {
        return Err(AppError::BadRequest(
            "Select up to 20 uploaded JPG, PNG or WebP photos".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, Uuid::parse_str(&user.user_id)?, &id)
        .await?
        .id;
    sqlx::query("UPDATE businesses SET shop_photos=$2 WHERE id=$1")
        .bind(shop)
        .bind(&body.photos)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(Json(json!({"photos":body.photos})))
}
