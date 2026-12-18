//! Admin-configurable telemetry. All writes are separate from the product
//! workflow. A journey stays resumable through inactivity and failed retries.
mod catalog;
mod ingest;
mod reports;

use crate::{
    error::AppResult,
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};
use axum::{
    extract::{DefaultBodyLimit, State},
    http::{header, HeaderValue},
    routing::{get, post},
    Json, Router,
};
use catalog::{read_config, Config};
use sqlx::PgPool;
use std::time::Duration;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/journeys/config", get(public_config))
        .route("/journeys/events", post(ingest::signed_in))
        .route("/journeys/anonymous", post(ingest::anonymous))
        .route("/journeys/claim", post(ingest::claim))
        .layer(DefaultBodyLimit::max(2048))
        .route("/admin/journeys/config", get(settings).put(save))
        .route("/admin/journeys/reset", post(reset))
        .route("/admin/journeys/analytics", get(reports::analytics))
        .route("/admin/journeys/logs", get(reports::logs))
        .route("/admin/journeys/logs/{id}", get(reports::detail))
        .layer(DefaultBodyLimit::max(32768))
        .layer(axum::middleware::map_response(
            |mut response: axum::response::Response| async move {
                response.headers_mut().insert(
                    header::CACHE_CONTROL,
                    HeaderValue::from_static("private, no-store"),
                );
                response
            },
        ))
}

async fn public_config(State(state): State<AppState>) -> AppResult<Json<Config>> {
    Ok(Json(read_config(&state.db).await?))
}

async fn settings(state: State<AppState>, user: AuthUser) -> AppResult<Json<Config>> {
    require_admin_page(&user, "user-journeys")?;
    public_config(state).await
}

async fn reset(state: State<AppState>, user: AuthUser) -> AppResult<Json<Config>> {
    save(state, user, Json(Config::default())).await
}

async fn save(
    State(state): State<AppState>,
    user: AuthUser,
    Json(settings): Json<Config>,
) -> AppResult<Json<Config>> {
    require_admin_page(&user, "user-journeys")?;
    let disabled = settings.disabled_keys()?;
    sqlx::query("UPDATE journey_settings SET enabled=$1, inactivity_minutes=$2, retention_days=$3, disabled=$4 WHERE singleton")
        .bind(settings.enabled).bind(settings.inactivity_minutes).bind(settings.retention_days)
        .bind(disabled).execute(&state.db).await?;
    Ok(Json(read_config(&state.db).await?))
}

// Delete small batches in parallel-safe transactions. Reports apply the same
// cutoff immediately, even if cleanup is still draining older history.
pub(crate) async fn purge(db: &PgPool) -> AppResult<u64> {
    Ok(sqlx::query("WITH expired AS (
        SELECT id FROM user_journeys
        WHERE last_activity_at < now() - make_interval(days => (SELECT retention_days FROM journey_settings WHERE singleton))
        ORDER BY last_activity_at LIMIT 1000 FOR UPDATE SKIP LOCKED
    ) DELETE FROM user_journeys j USING expired x WHERE j.id=x.id")
    .execute(db).await?.rows_affected())
}

// Smart Hiring finishes after the app can have closed. A committed first
// batch proves the search ran, even if there were no matching candidates.
// Reconcile from the existing engine so a race between posting the request
// and uploading telemetry cannot lose the result or delay hiring.
pub(crate) async fn resolve_searches(db: &PgPool) -> AppResult<u64> {
    Ok(sqlx::query(r#"WITH ready AS (
        SELECT j.id, CASE WHEN r."batchesSent">0 THEN 'search_completed' ELSE 'search_failed' END AS event
          FROM user_journeys j
          JOIN hiring_requests r ON r.id=j.search_request_id AND r."employerId"=j.user_id
          CROSS JOIN journey_settings cfg
          WHERE j.status <> 'COMPLETED' AND j.module='hire_service' AND cfg.enabled
          AND NOT ('hire_service'=ANY(cfg.disabled))
          AND j.last_activity_at >= now()-make_interval(days => cfg.retention_days)
          AND ((r."batchesSent">0 AND NOT ('hire_service.search_completed'=ANY(cfg.disabled)))
            OR (r."batchesSent"=0 AND r.status::text IN ('COLLECTING','DELIVERED')
              AND r."deadlineAt" <= NOW() AND NOT ('hire_service.search_failed'=ANY(cfg.disabled))))
          ORDER BY j.last_activity_at LIMIT 500 FOR UPDATE OF j SKIP LOCKED
    ), updated AS (
        UPDATE user_journeys j SET current_step=x.event,
          last_completed_step=CASE WHEN x.event='search_completed' THEN x.event ELSE j.last_completed_step END,
          status=CASE WHEN x.event='search_completed' THEN 'COMPLETED' ELSE 'FAILED' END,
          last_activity_at=clock_timestamp(),search_request_id=NULL
        FROM ready x WHERE j.id=x.id
        RETURNING j.*
    )
    INSERT INTO user_journey_events
        (id,journey_id,user_id,session_id,event,status,last_completed_step,occurred_at,platform,device)
        SELECT gen_random_uuid(),id,user_id,session_id,current_step,status,last_completed_step,last_activity_at,platform,device FROM updated"#)
    .execute(db).await?.rows_affected())
}

pub async fn maintain(db: PgPool) {
    let mut tick = tokio::time::interval(Duration::from_secs(30));
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    loop {
        tick.tick().await;
        if let Err(error) = resolve_searches(&db).await {
            tracing::warn!(%error,"Journey search reconciliation failed");
        }
        if let Err(error) = purge(&db).await {
            tracing::warn!(%error,"Journey retention cleanup failed");
        }
    }
}
