use super::*;
use crate::businesses::require_schedule_access;

// The same eligibility rules guard the inbox and a decline from a stale screen.
// Named requests already passed the coverage check when the plan was created.
const OPEN: &str = r#"
    FROM event_plans p JOIN businesses b ON b.id=$1
    WHERE p."customerId" NOT IN (b."ownerId",$2) AND p.services ? 'MAKEUP'
      AND p."cancelledAt" IS NULL AND p."startTime">now()
      AND (p."targetBusinessId"=$1 OR (p."targetBusinessId" IS NULL
           AND (p."cityId" IS NULL OR p."cityId"=b."cityId")))
      AND NOT EXISTS (SELECT FROM event_makeup_declines d
          WHERE d."planId"=p.id AND d."businessId"=$1)
      AND NOT EXISTS (SELECT FROM event_quotes q WHERE q."planId"=p.id
          AND q."serviceType"='MAKEUP' AND (q."businessId"=$1
              OR q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')))"#;

async fn access(conn: &mut sqlx::PgConnection, business: Uuid, actor: Uuid) -> AppResult<()> {
    require_schedule_access(conn, business, actor, true).await?;
    let makeup: bool = sqlx::query_scalar(
        r#"SELECT status='VERIFIED' AND "eventServices" ? 'MAKEUP' FROM businesses WHERE id=$1"#,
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
        r#"SELECT to_jsonb(p) - 'customerId' - 'clientRequestId' {OPEN} ORDER BY p."startTime", p.id"#,
    )).bind(business).bind(actor).fetch_all(&mut *tx).await?;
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
           SELECT b.id,p.id,$2 {OPEN} AND p.id=$3"#,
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
