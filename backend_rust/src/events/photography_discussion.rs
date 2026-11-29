use super::{AppResult, AppState, AuthUser, Json, Path, State, Uuid};
use serde_json::Value;

pub(crate) const ELIGIBLE: &str = r#"
    p."cancelledAt" IS NULL AND p.services ? 'PHOTOGRAPHY'
    AND b.type='SERVICE' AND b.status='VERIFIED' AND b."ownerId"<>p."customerId"
    AND (b."serviceType"::text='PHOTOGRAPHY' OR b."eventServices" ? 'PHOTOGRAPHY')
    AND (p."startTime">NOW() OR EXISTS (
        SELECT 1 FROM event_quotes q WHERE q."planId"=p.id AND q."businessId"=b.id
          AND q."serviceType"='PHOTOGRAPHY'
          AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')
    ))"#;

pub(super) async fn counterpart(
    state: &AppState,
    plan: Uuid,
    actor: Uuid,
) -> AppResult<Option<Value>> {
    let result = sqlx::query_scalar(&format!(
        r#"SELECT CASE WHEN p."customerId"=$2
             THEN jsonb_build_object('userId',b."ownerId",'name',b.name)
             ELSE jsonb_build_object('userId',p."customerId",'name',NULLIF(u.name,''))
             END
           FROM event_plans p JOIN businesses b ON b.id=p."targetBusinessId"
           JOIN users u ON u.id=p."customerId"
           WHERE p.id=$1 AND (p."customerId"=$2 OR b."ownerId"=$2)
             AND ({ELIGIBLE})"#,
    ))
    .bind(plan)
    .bind(actor)
    .fetch_optional(&state.db)
    .await?;
    Ok(result)
}

pub(super) async fn vendor(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Json<Option<Value>>> {
    let customer = Uuid::parse_str(&user.user_id)?;
    let result = sqlx::query_scalar(&format!(
        r#"SELECT jsonb_build_object('userId',b."ownerId",'name',b.name)
           FROM event_plans p JOIN businesses b ON b.id=p."targetBusinessId"
           WHERE b.id=$1 AND p."customerId"=$2 AND ({ELIGIBLE}) LIMIT 1"#,
    ))
    .bind(business)
    .bind(customer)
    .fetch_optional(&state.db)
    .await?;
    Ok(Json(result))
}
