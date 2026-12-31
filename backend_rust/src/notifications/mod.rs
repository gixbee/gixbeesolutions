use axum::{
    extract::State,
    routing::{get, post},
    Json, Router,
};
use serde_json::{json, Value};

use crate::error::AppResult;
use crate::middleware::auth::AuthUser;
use crate::state::AppState;

mod fcm;
pub use fcm::FcmService;
pub(crate) use fcm::PushOutcome;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/inbox", get(inbox))
        .route("/health", get(health))
        .route("/test-self", post(test_self))
}

async fn inbox(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Vec<Value>>> {
    let recipient = uuid::Uuid::parse_str(&user.user_id)?;
    let events = sqlx::query_scalar::<_, Value>(
        r#"SELECT jsonb_build_object('id', event_id, 'timestamp', created_at,
                'type', kind, 'title', title, 'body', body)
                || CASE WHEN kind='hiring_offer' AND e.id IS NOT NULL
                   THEN jsonb_build_object('requestId', e.payload->'data'->>'requestId')
                   WHEN kind='board_invite' AND e.id IS NOT NULL
                   THEN jsonb_build_object('jobId', e."aggregateId")
                   WHEN kind IN ('hiring_status','board_application','hiring_progress')
                   THEN jsonb_strip_nulls(jsonb_build_object('audience', n.audience,
                       'applicationId', CASE WHEN n.audience='candidate' THEN n.application_id END))
                   ELSE '{}'::jsonb END
           FROM user_notifications n
           LEFT JOIN outbox_events e ON n.kind IN ('hiring_offer','board_invite') AND e.id=n.event_id
             AND e.payload->>'userId'=n.user_id::text
           WHERE user_id = $1
             AND NOT (user_notification_scope(kind,audience) = ANY($2::text[]))
             AND CASE n.kind
                 WHEN 'hiring_offer' THEN EXISTS (
                     SELECT FROM hiring_requests r WHERE r.id=e."aggregateId"
                       AND NOT hiring_offer_restricted($1,r."businessId"))
                 WHEN 'board_invite' THEN EXISTS (
                     SELECT FROM job_posts j WHERE j.id=e."aggregateId"
                       AND NOT hiring_offer_restricted($1,j."businessId"))
                 ELSE true END
           ORDER BY created_at DESC, event_id DESC LIMIT 100"#,
    )
    .bind(recipient)
    .bind(&user.blocked_scopes)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(events))
}

async fn health(State(state): State<AppState>) -> Json<Value> {
    Json(json!({
        "firebaseInitialized": state.fcm.is_ready(),
        "ready": state.fcm.is_ready(),
        "credentials": state.fcm.diagnostics(&state.config).get("credentials"),
    }))
}

async fn test_self(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    let result = state.fcm.test_push(&state, &user.user_id).await;
    Ok(Json(result))
}
