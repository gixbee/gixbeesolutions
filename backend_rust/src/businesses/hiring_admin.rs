use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::{
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};

#[derive(Deserialize)]
pub(super) struct Page {
    offset: Option<i64>,
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Query(page): Query<Page>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "businesses")?;
    let (name, owner): (String, Uuid) =
        sqlx::query_as(r#"SELECT name, "ownerId" FROM businesses WHERE id=$1 AND type='HIRING'"#)
            .bind(id)
            .fetch_optional(&state.db)
            .await?
            .ok_or_else(|| AppError::NotFound("Hiring business not found".into()))?;
    let offset = page.offset.unwrap_or(0).clamp(0, 100_000);
    let mut items: Vec<Value> = sqlx::query_scalar(
        r#"WITH records AS (
             SELECT hr.id, hr."createdAt", 'REQUEST' AS kind
             FROM hiring_requests hr WHERE hr."businessId"=$1
             UNION ALL
             SELECT po.id, po."createdAt", 'CHECKOUT' AS kind
             FROM payment_orders po
             WHERE po."userId"=$2 AND po.purpose='HIRING_MATCH_FEE'
               AND po.meta->>'businessId' = $1::uuid::text
               AND NOT EXISTS (SELECT 1 FROM hiring_requests hr WHERE hr."paymentOrderId"=po.id)
           ), page AS (
             SELECT * FROM records ORDER BY "createdAt" DESC, id DESC, kind LIMIT 51 OFFSET $3
           )
           SELECT CASE WHEN page.kind='REQUEST' THEN jsonb_build_object(
               'id', hr.id, 'kind', page.kind, 'jobType', hr."jobType",
               'status', hr.status, 'createdAt', page."createdAt", 'deadlineAt', hr."deadlineAt",
               'candidateTarget', hr."targetInterested",
               'notified', responses.total, 'interested', COALESCE(hr."settledInterested", responses.interested),
               'declined', responses.declined, 'awaitingResponse', responses.awaiting,
               'fee', hr."feeAmount", 'creditApplied', hr."creditApplied",
               'creditReturned', hr."noResponseCredit",
               'creditReviewPending', hr.status='COLLECTING' AND hr."deadlineAt" <= NOW(),
               'paymentStatus', COALESCE(po.status::text,
                    CASE WHEN hr."paymentOrderId" IS NULL THEN 'COINS_ONLY' END)
             ) ELSE jsonb_build_object(
               'id', po.id, 'kind', page.kind, 'jobType', po.meta->>'jobType',
               'paymentStatus', po.status, 'creditReleasedAt', po."creditReleasedAt",
               'createdAt', page."createdAt", 'fee', po.meta->'fee',
               'creditApplied', po.meta->'creditApplied',
               'candidateTarget', po.meta->'candidatePackage', 'cashDue', po.amount
             ) END
           FROM page
           LEFT JOIN hiring_requests hr ON page.kind='REQUEST' AND hr.id=page.id
           LEFT JOIN payment_orders po ON po.id=CASE WHEN page.kind='REQUEST' THEN hr."paymentOrderId" ELSE page.id END
           LEFT JOIN LATERAL (
             SELECT count(*) AS total,
                    count(*) FILTER (WHERE response='INTERESTED') AS interested,
                    count(*) FILTER (WHERE response='NOT_INTERESTED') AS declined,
                    count(*) FILTER (WHERE response='PENDING') AS awaiting
             FROM hiring_interests WHERE "requestId"=hr.id
           ) responses ON page.kind='REQUEST'
           ORDER BY page."createdAt" DESC, page.id DESC, page.kind"#,
    )
    .bind(id)
    .bind(owner)
    .bind(offset)
    .fetch_all(&state.db)
    .await?;
    let has_more = items.len() > 50;
    items.truncate(50);
    Ok(Json(
        json!({"businessName": name, "items": items, "hasMore": has_more}),
    ))
}
