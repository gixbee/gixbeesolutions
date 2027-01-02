//! Shop workspace. Serialize every mutation with plan changes, operator
//! revocation, claims and ownership transfers on the same business row.
use super::{
    business_changed, json, operators, shop_plans, AppError, AppResult, AppState, AuthUser,
    Deserialize, Json, Path, Row, State, Uuid, Value,
};
use chrono::NaiveDate;
use sqlx::PgConnection;

pub(super) async fn access(db: &mut PgConnection, shop: Uuid, uid: Uuid) -> AppResult<bool> {
    let owner = sqlx::query_scalar::<_,Uuid>(
        r#"SELECT "ownerId" FROM businesses WHERE id=$1 AND type='SHOP' AND "deletedAt" IS NULL FOR UPDATE"#)
        .bind(shop).fetch_optional(&mut *db).await?
        .ok_or_else(|| AppError::NotFound("Shop not found".into()))?;
    if owner == uid {
        return Ok(true);
    }
    operators::require_access(db, shop, uid, operators::Permission::Redeem, true).await?;
    Ok(false)
}

async fn manage(db: &mut PgConnection, shop: Uuid, uid: Uuid) -> AppResult<()> {
    if !access(db, shop, uid).await? {
        operators::require_access(db, shop, uid, operators::Permission::ManageOffers, true).await?;
    }
    Ok(())
}

#[derive(Deserialize)]
pub(super) struct OperatorAccess {
    enabled: bool,
}

pub(super) async fn set_operator(
    State(state): State<AppState>,
    user: AuthUser,
    Path((shop, operator)): Path<(Uuid, Uuid)>,
    Json(body): Json<OperatorAccess>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    // Rentals share the existing per-assignment pause flag, but do not use
    // shop subscription seats. Verify both ownership and category under lock.
    let kind = sqlx::query_scalar::<_, String>(
        r#"SELECT type::text FROM businesses WHERE id=$1 AND "ownerId"=$2
           AND "deletedAt" IS NULL AND (type='SHOP' OR (type='RENTAL' AND status='VERIFIED'))
           FOR UPDATE"#,
    )
    .bind(shop)
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::Forbidden("Owner access required".into()))?;
    let disabled = sqlx::query_scalar::<_, bool>(
        r#"SELECT shop_disabled FROM business_operators
        WHERE "businessId"=$1 AND "userId"=$2 AND status='ACTIVE'"#,
    )
    .bind(shop)
    .bind(operator)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Active operator not found".into()))?;
    if kind == "SHOP" && disabled && body.enabled {
        shop_plans::check_invitation(&mut tx, shop).await?;
    }
    sqlx::query(
        r#"UPDATE business_operators SET shop_disabled=$3,"updatedAt"=now()
        WHERE "businessId"=$1 AND "userId"=$2"#,
    )
    .bind(shop)
    .bind(operator)
    .bind(!body.enabled)
    .execute(&mut *tx)
    .await?;
    operators::sync_legacy_ids(&mut tx, shop).await?;
    tx.commit().await?;
    business_changed(&state, shop, [operator]);
    Ok(Json(json!({"enabled":body.enabled})))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Offer {
    id: Option<Uuid>,
    title: Option<String>,
    scenario_type: Option<String>,
    terms: Option<Value>,
    valid_from: Option<NaiveDate>,
    valid_until: Option<NaiveDate>,
    status: Option<String>,
    claim_mode: Option<String>,
    claim_limit: Option<i32>,
    repeat_from_id: Option<Uuid>,
    offer_id: Option<Uuid>,
    code: Option<String>,
    kind: Option<String>,
}

fn invalid(msg: &str) -> AppError {
    AppError::BadRequest(msg.into())
}

fn amount(terms: &Value, key: &str) -> AppResult<Option<f64>> {
    let v = &terms[key];
    if v.is_null() || v.as_str() == Some("") {
        return Ok(None);
    }
    let n = v
        .as_f64()
        .or_else(|| v.as_str()?.parse().ok())
        .filter(|n| {
            n.is_finite()
                && *n > 0.
                && *n <= 1_000_000_000.
                && (n * 100. - (n * 100.).round()).abs() < 0.00001
        })
        .ok_or_else(|| invalid("Enter a positive amount with at most two decimal places"))?;
    Ok(Some(n))
}

fn field<'a>(terms: &'a Value, key: &str) -> &'a str {
    terms[key].as_str().unwrap_or_default().trim()
}

// Derive all customer-facing text on the server. Discard unrelated fields
// from earlier form steps and never trust a caller-supplied discount label.
fn reward(scenario: &str, input: &Value) -> AppResult<(Value, String)> {
    let exclusion = field(input, "exclusion_note")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if exclusion.chars().count() > 100 {
        return Err(invalid("Shorten the exclusion note"));
    }
    let mut terms = json!({"exclusion_note":exclusion,"scenario_type":scenario});
    if scenario == "custom" {
        let headline = field(input, "custom_headline");
        let detail = field(input, "custom_summary");
        if headline.is_empty()
            || detail.is_empty()
            || headline.chars().count() > 120
            || detail.chars().count() > 500
        {
            return Err(invalid("Enter a headline and a short reward summary"));
        }
        terms["custom_headline"] = json!(headline);
        terms["custom_summary"] = json!(detail);
        return Ok((terms, format!("{headline} · {detail}")));
    }
    let value = amount(input, "reward_value")?.ok_or_else(|| invalid("Enter the reward"))?;
    terms["reward_value"] = json!(value);
    let summary = match scenario {
        "flat_percent" => {
            if !(1.0..=90.0).contains(&value) {
                return Err(invalid("Choose a discount between 1% and 90%"));
            }
            let cap = amount(input, "max_discount_inr")?;
            terms["max_discount_inr"] = json!(cap);
            format!(
                "Flat {value}% off{}",
                cap.map(|x| format!(" (up to ₹{x})")).unwrap_or_default()
            )
        }
        "flat_amount" | "spend_gift_voucher" | "cashback" => {
            let min = amount(input, "min_spend_inr")?;
            terms["min_spend_inr"] = json!(min);
            let label = match scenario {
                "spend_gift_voucher" if min.is_none() => {
                    return Err(invalid("Enter the minimum spend"))
                }
                "spend_gift_voucher" => "gift voucher",
                "cashback" => "cashback",
                _ => "off",
            };
            format!(
                "₹{value} {label}{}",
                min.map(|x| format!(" on ₹{x}+")).unwrap_or_default()
            )
        }
        _ => return Err(invalid("Choose an offer type")),
    };
    Ok((terms, summary))
}

// Check the maximum number of overlapping published offers at each start
// date, including future schedules. Adjacent non-overlapping offers can reuse
// the same plan slot. The business lock above serializes concurrent requests.
pub(super) async fn check_window(
    db: &mut PgConnection,
    shop: Uuid,
    id: Uuid,
    start: Option<NaiveDate>,
    end: Option<NaiveDate>,
    deadline: Option<chrono::DateTime<chrono::Utc>>,
) -> AppResult<()> {
    let full:bool=sqlx::query_scalar(r#"WITH window_bounds AS (
        SELECT greatest(statement_timestamp(),$3::date::timestamp AT TIME ZONE 'Asia/Kolkata') AS since,
            least((($4::date+1)::timestamp AT TIME ZONE 'Asia/Kolkata'),$5::timestamptz) AS until
    ), others AS (
        SELECT coalesce(valid_from::timestamp AT TIME ZONE 'Asia/Kolkata',"createdAt") AS starts,"endsAt" AS ends
        FROM shop_offers WHERE "businessId"=$1 AND id<>$2 AND "claimMode"='DISPLAY'
          AND "isActive" AND NOT draft AND NOT paused
    ), points AS (
        SELECT since AS t FROM window_bounds UNION
        SELECT starts FROM others,window_bounds WHERE starts>since AND (until IS NULL OR starts<until)
    )
    SELECT EXISTS(SELECT FROM points, shop_current_plan($1) s
        JOIN shop_subscription_plans p ON p.code=s.plan_code
        WHERE p.general_offers IS NOT NULL AND
         (SELECT count(*) FROM others WHERE starts<=t AND (ends IS NULL OR ends>t))>=p.general_offers)"#)
        .bind(shop).bind(id).bind(start).bind(end).bind(deadline).fetch_one(db).await?;
    if full {
        return Err(AppError::Conflict(
            "Live offer limit reached for these dates. Pause another offer or upgrade your plan."
                .into(),
        ));
    }
    Ok(())
}

pub(super) async fn save(
    State(state): State<AppState>,
    user: AuthUser,
    Path(shop): Path<Uuid>,
    Json(body): Json<Offer>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    manage(&mut tx, shop, uid).await?;
    let (category,today):(Option<String>,NaiveDate)=sqlx::query_as(
        r#"SELECT "hiringProfile"->>'shopCategory',(statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date
        FROM businesses WHERE id=$1"#).bind(shop).fetch_one(&mut *tx).await?;
    let category = category
        .filter(|c| super::shop_category_ok(c))
        .ok_or_else(|| invalid("Choose the shop category"))?;
    let batch = match body.claim_mode.as_deref().unwrap_or("DISPLAY") {
        "CLAIM" => true,
        "DISPLAY" => false,
        _ => return Err(invalid("Invalid offer mode")),
    };
    let status = body.status.as_deref().unwrap_or("LIVE");
    let draft = status == "DRAFT";
    let paused = status == "PAUSED";
    let kind = body.kind.as_deref().unwrap_or("NORMAL");
    if !matches!(kind, "FLASH" | "NORMAL") || !matches!(status, "DRAFT" | "LIVE" | "PAUSED") {
        return Err(invalid("Invalid offer type or status"));
    }
    if batch
        && (body.id.is_some()
            || draft
            || paused
            || body.valid_from.is_some()
            || body.valid_until.is_some())
        || !batch
            && (body.claim_limit.is_some()
                || body.offer_id.is_some()
                || body.repeat_from_id.is_some())
    {
        return Err(invalid("Use a separate daily coupon batch"));
    }
    let id = body.id.unwrap_or_else(Uuid::new_v4);
    let flash_end =
        (kind == "FLASH" && !batch).then(|| chrono::Utc::now() + chrono::Duration::hours(12));
    if batch {
        shop_plans::check_offer(&mut tx, shop, true, body.claim_limit, body.repeat_from_id).await?;
    } else {
        if body
            .valid_until
            .zip(body.valid_from)
            .is_some_and(|(end, start)| end < start)
            || (!draft && body.valid_until.is_some_and(|d| d < today))
            || (kind == "FLASH" && body.valid_from.is_some_and(|d| d > today))
        {
            return Err(invalid("Choose valid offer dates"));
        }
        if !draft && !paused {
            check_window(
                &mut tx,
                shop,
                id,
                body.valid_from,
                body.valid_until,
                flash_end,
            )
            .await?;
        }
    }

    let (title, scenario, terms, summary) = if let Some(source) = body.offer_id {
        let row = sqlx::query(
            r#"SELECT title,scenario_type,terms,discount FROM shop_live_offers($1)
            WHERE id=$2 AND "claimMode"='DISPLAY' AND kind<>'PACKAGE'"#,
        )
        .bind(shop)
        .bind(source)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| invalid("Choose a live offer valid today"))?;
        let title = row.get::<String, _>("title");
        let discount = row
            .get::<Option<String>, _>("discount")
            .unwrap_or_else(|| title.clone());
        (
            title,
            row.get::<Option<String>, _>("scenario_type")
                .unwrap_or_else(|| "custom".into()),
            row.get::<Value, _>("terms"),
            discount,
        )
    } else {
        let scenario = body.scenario_type.unwrap_or_default();
        let (terms, summary) = reward(&scenario, &body.terms.unwrap_or_default())?;
        let mut title = body.title.unwrap_or_default().trim().to_owned();
        if batch && title.is_empty() {
            title = summary.chars().take(80).collect();
        }
        if (!batch && title.chars().count() < 3)
            || title.chars().count() > 120
            || (!batch && title.chars().count() > 80)
        {
            return Err(invalid("Enter an offer title of 3 to 80 characters"));
        }
        (title, scenario, terms, summary)
    };
    let code = body.code.unwrap_or_default();
    if code.chars().count() > 40 {
        return Err(invalid("Offer code is too long"));
    }
    let mode = if batch { "CLAIM" } else { "DISPLAY" };
    // Published batches are immutable snapshots. Only totals and claiming
    // state can subsequently change, never the reward behind existing claims.
    let result=sqlx::query(r#"INSERT INTO shop_offers
        (id,"businessId",kind,title,code,discount,category,"claimMode","claimLimit",repeated_from,
         scenario_type,terms,valid_from,valid_until,draft,paused,source_offer_id,edited_by,
         service_date,"endsAt","createdAt")
        SELECT $1,$2,$3::text,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,
            CASE WHEN $8='CLAIM' THEN $19::date END,
            CASE WHEN $8='CLAIM' THEN shop_day_start()+interval '24 hours'
                 WHEN $3='FLASH' THEN LEAST($21::timestamptz,
                    (($14::date+1)::timestamp AT TIME ZONE 'Asia/Kolkata'))
                 ELSE (($14::date+1)::timestamp AT TIME ZONE 'Asia/Kolkata') END,
            statement_timestamp()
        WHERE NOT $20 OR EXISTS(SELECT FROM shop_offers WHERE id=$1 AND "businessId"=$2
          AND "claimMode"='DISPLAY' AND kind<>'PACKAGE' AND "isActive")
        ON CONFLICT (id) DO UPDATE SET title=excluded.title,kind=excluded.kind,code=excluded.code,
            discount=excluded.discount,scenario_type=excluded.scenario_type,terms=excluded.terms,
            valid_from=excluded.valid_from,valid_until=excluded.valid_until,"endsAt"=excluded."endsAt",
            draft=excluded.draft,paused=excluded.paused,edited_by=excluded.edited_by
        WHERE shop_offers."businessId"=$2 AND shop_offers."claimMode"='DISPLAY'
           AND shop_offers.kind<>'PACKAGE' AND $20"#)
        .bind(id).bind(shop).bind(kind).bind(title).bind(code).bind(summary).bind(category).bind(mode)
        .bind(body.claim_limit).bind(body.repeat_from_id).bind(scenario).bind(terms)
        .bind(body.valid_from).bind(body.valid_until).bind(draft).bind(paused).bind(body.offer_id)
        .bind(uid).bind(today).bind(body.id.is_some()).bind(flash_end).execute(&mut *tx).await?;
    if result.rows_affected() != 1 {
        return Err(AppError::NotFound("Offer not found".into()));
    }
    tx.commit().await?;
    Ok(Json(json!({"id":id})))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Change {
    paused: Option<bool>,
    total: Option<i32>,
}

pub(super) async fn change(
    State(state): State<AppState>,
    user: AuthUser,
    Path((shop, id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Change>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    manage(&mut tx, shop, uid).await?;
    if body.total.is_some() == body.paused.is_some() {
        return Err(invalid("Choose one change"));
    }
    let row = sqlx::query(
        r#"SELECT "claimMode"='CLAIM' AS batch, paused, valid_from, valid_until, "endsAt" FROM shop_offers
      WHERE id=$1 AND "businessId"=$2 AND "isActive" AND NOT draft AND kind<>'PACKAGE'
        AND ("endsAt" IS NULL OR "endsAt">statement_timestamp())
        AND ("claimMode"='DISPLAY' OR "createdAt">=shop_day_start()) FOR UPDATE"#,
    )
    .bind(id)
    .bind(shop)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("This offer or batch is no longer available".into()))?;
    if row.get::<bool, _>("batch") {
        shop_plans::require(&mut tx, shop, shop_plans::Feature::Redeem).await?;
        let included: bool =
            sqlx::query_scalar("SELECT EXISTS(SELECT FROM shop_live_offers($1) WHERE id=$2)")
                .bind(shop)
                .bind(id)
                .fetch_one(&mut *tx)
                .await?;
        if !included {
            return Err(AppError::Forbidden(
                "This batch is outside your active plan.".into(),
            ));
        }
        if let Some(n) = body.total {
            let (used,max):(i64,i32)=sqlx::query_as(r#"SELECT
              (SELECT count(*) FROM shop_offer_claims WHERE "offerId"=$1 AND "cancelledAt" IS NULL),
              p.coupons_per_batch FROM shop_current_plan($2) s JOIN shop_subscription_plans p ON p.code=s.plan_code"#)
              .bind(id).bind(shop).fetch_one(&mut *tx).await?;
            if n < 1 || n > max || i64::from(n) < used {
                return Err(invalid(&format!(
                    "Enter {} to {max} coupons. Already claimed or redeemed: {used}.",
                    used.max(1)
                )));
            }
        }
    } else if body.total.is_some() {
        return Err(invalid("Only coupon batches have quantities"));
    } else if body.paused == Some(false) && row.get::<bool, _>("paused") {
        check_window(
            &mut tx,
            shop,
            id,
            row.get("valid_from"),
            row.get("valid_until"),
            row.get("endsAt"),
        )
        .await?;
    }
    sqlx::query(
        r#"UPDATE shop_offers SET paused=coalesce($2,paused),"claimLimit"=coalesce($3,"claimLimit"),
        edited_by=$4 WHERE id=$1"#,
    )
    .bind(id)
    .bind(body.paused)
    .bind(body.total)
    .bind(uid)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(json!({"id":id})))
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(shop): Path<Uuid>,
) -> AppResult<Json<Vec<Value>>> {
    let mut tx = state.db.begin().await?;
    access(&mut tx, shop, Uuid::parse_str(&user.user_id)?).await?;
    let rows=sqlx::query_scalar::<_,Value>(r#"WITH offers AS (
        SELECT o.*,live.id IS NOT NULL AS visible,
         o."isActive" AND (o."endsAt" IS NULL OR o."endsAt">statement_timestamp()) AS usable,
         CASE WHEN o."claimMode"='CLAIM' AND live.id IS NOT NULL
              THEN least(o."claimLimit",p.coupons_per_batch) ELSE coalesce(o."claimLimit",0) END AS total,
         coalesce(o.service_date,(o."createdAt" AT TIME ZONE 'Asia/Kolkata')::date) AS day
        FROM shop_offers o LEFT JOIN shop_live_offers($1) live ON live.id=o.id
        CROSS JOIN shop_current_plan($1) s JOIN shop_subscription_plans p ON p.code=s.plan_code
        WHERE o."businessId"=$1
    )
    SELECT jsonb_build_object(
        'id',o.id,'title',title,'code',code,'kind',kind,'category',category,'discount',discount,
        'planEligible',visible,'isActive',visible AND NOT paused,'canEnd',usable,'claimMode',"claimMode",'claimLimit',"claimLimit",
        'endsAt',"endsAt",'scenarioType',scenario_type,'terms',terms,'validFrom',valid_from,'validUntil',valid_until,
        'offerId',source_offer_id,'usableToday',visible AND NOT paused AND kind<>'PACKAGE',
        'repeatFromId',repeated_from,
        'canRenew',o."isActive" AND NOT draft AND kind<>'PACKAGE' AND "claimMode"='DISPLAY' AND NOT usable,
        'serviceDate',CASE WHEN "claimMode"='CLAIM' THEN day END,'paused',paused,
        'status',CASE WHEN NOT o."isActive" THEN 'ENDED' WHEN draft THEN 'DRAFT' WHEN NOT usable THEN 'ENDED'
          WHEN paused THEN 'PAUSED' WHEN NOT visible AND (valid_from IS NULL OR valid_from<=
            (statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date) THEN 'PAUSED' ELSE 'LIVE' END,
        'total',total,'claimed',c.claimed,'cancelled',c.cancelled,'redeemed',c.redeemed,
        'available',greatest(0,total-c.claimed-c.redeemed))
    FROM offers o CROSS JOIN LATERAL (
        SELECT count(*) FILTER (WHERE "redeemedAt" IS NULL AND "cancelledAt" IS NULL) AS claimed,
            count("redeemedAt") AS redeemed,count("cancelledAt") AS cancelled
        FROM shop_offer_claims WHERE "offerId"=o.id
    ) c ORDER BY "createdAt" DESC,o.id"#).bind(shop).fetch_all(&mut *tx).await?;
    tx.commit().await?;
    Ok(Json(rows))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn shop_terms_validate_and_discard_hidden_fields() {
        for value in [0, 91, -1] {
            assert!(reward("flat_percent", &json!({"reward_value":value})).is_err());
        }
        assert!(reward(
            "flat_percent",
            &json!({"reward_value":90,"max_discount_inr":0})
        )
        .is_err());
        assert!(reward("spend_gift_voucher", &json!({"reward_value":20})).is_err());
        assert!(reward("custom", &json!({"custom_headline":"Buy one"})).is_err());
        assert!(reward("other", &json!({"reward_value":2})).is_err());
        let (terms, label) = reward(
            "flat_percent",
            &json!({"reward_value":"25","min_spend_inr":5,"max_discount_inr":100}),
        )
        .unwrap();
        assert!(terms.get("min_spend_inr").is_none());
        assert_eq!(label, "Flat 25% off (up to ₹100)");
        for kind in ["cashback", "flat_amount", "spend_gift_voucher"] {
            let (_, label) =
                reward(kind, &json!({"reward_value":100,"min_spend_inr":500})).unwrap();
            assert!(label.contains("₹500+"));
        }
    }
}
