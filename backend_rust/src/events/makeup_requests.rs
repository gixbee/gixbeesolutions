use super::*;
use crate::businesses::require_schedule_access;

/// The caller holds the completed quote's row lock and checks the customer.
/// A retry may return the same review but must not overwrite another submission.
pub(super) async fn review(
    conn: &mut sqlx::PgConnection,
    quote: Uuid,
    body: &Value,
) -> AppResult<Value> {
    let stars = body["stars"]
        .as_i64()
        .filter(|s| (1..=5).contains(s))
        .ok_or_else(|| AppError::BadRequest("Choose a rating from 1 to 5 stars".into()))?;
    let text = match body.get("text") {
        None => "",
        Some(Value::String(text)) if text.trim().chars().count() <= 500 => text.trim(),
        _ => {
            return Err(AppError::BadRequest(
                "Keep your review within 500 characters".into(),
            ))
        }
    };
    let saved = sqlx::query(
        r#"INSERT INTO event_makeup_reviews ("quoteId",stars,body)
           VALUES ($1,$2,$3) ON CONFLICT ("quoteId") DO NOTHING"#,
    )
    .bind(quote)
    .bind(stars as i16)
    .bind(text)
    .execute(&mut *conn)
    .await?;
    let review = json!({"stars":stars, "text":text});
    if saved.rows_affected() == 0 && saved_review(conn, quote).await? != Some(review.clone()) {
        return Err(AppError::Conflict(
            "This booking has already been reviewed".into(),
        ));
    }
    Ok(review)
}

pub(super) async fn saved_review<'db>(
    db: impl sqlx::PgExecutor<'db>,
    quote: Uuid,
) -> AppResult<Option<Value>> {
    Ok(sqlx::query_scalar(
        r#"SELECT jsonb_build_object('stars',stars,'text',body)
           FROM event_makeup_reviews WHERE "quoteId"=$1"#,
    )
    .bind(quote)
    .fetch_optional(db)
    .await?)
}

// The same eligibility rules guard the inbox and a decline from a stale screen.
// Named requests already passed the coverage check when the plan was created.
fn open_requests() -> String {
    format!(
        r#"
    FROM event_plans p JOIN businesses b ON b.id=$1
    WHERE p."customerId" NOT IN (b."ownerId",$2) AND p.services ? 'MAKEUP'
      AND p."cancelledAt" IS NULL AND {ENQUIRY_DEADLINE}>now()
      AND (p."targetBusinessId"=$1 OR (p."targetBusinessId" IS NULL
           AND (p."cityId" IS NULL OR p."cityId"=b."cityId")))
      AND NOT EXISTS (SELECT FROM event_makeup_declines d
          WHERE d."planId"=p.id AND d."businessId"=$1)
      AND NOT EXISTS (SELECT FROM event_quotes q WHERE q."planId"=p.id
          AND q."serviceType"='MAKEUP' AND (q."businessId"=$1
              OR q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')))"#
    )
}

async fn access(conn: &mut sqlx::PgConnection, business: Uuid, actor: Uuid) -> AppResult<()> {
    require_schedule_access(conn, business, actor, true).await?;
    let makeup: bool = sqlx::query_scalar(
        r#"SELECT status='VERIFIED' AND ("serviceType"::text='MAKEUP' OR "eventServices" ? 'MAKEUP')
           FROM businesses WHERE id=$1"#,
    )
    .bind(business)
    .fetch_one(conn)
    .await?;
    if !makeup {
        return Err(AppError::NotFound("Makeup business not found".into()));
    }
    Ok(())
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Json<Vec<Value>>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    access(&mut tx, business, actor).await?;
    let requests = sqlx::query_scalar(&format!(
        r#"SELECT to_jsonb(p) - 'customerId' - 'clientRequestId' {} ORDER BY p."startTime", p.id"#,
        open_requests(),
    ))
    .bind(business)
    .bind(actor)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(requests))
}

pub(super) async fn decline(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, plan)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    // Quote submission locks the plan first. Use the same order for declines.
    sqlx::query("SELECT id FROM event_plans WHERE id=$1 FOR UPDATE")
        .bind(plan)
        .execute(&mut *tx)
        .await?;
    access(&mut tx, business, actor).await?;
    let result = sqlx::query(&format!(
        r#"INSERT INTO event_makeup_declines ("businessId","planId","actorId")
           SELECT b.id,p.id,$2 {} AND p.id=$3"#,
        open_requests(),
    ))
    .bind(business)
    .bind(actor)
    .bind(plan)
    .execute(&mut *tx)
    .await?;
    if result.rows_affected() != 1 {
        return Err(AppError::Conflict("This request is no longer open".into()));
    }
    tx.commit().await?;
    Ok(Json(json!({"status": "DECLINED"})))
}
