use super::{
    require_admin_page, AppError, AppResult, AppState, AuthUser, SUSPENSION_STRIKE_THRESHOLD,
};
use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{Postgres, Row, Transaction};
use uuid::Uuid;

// Both issuance and resolution first lock the worker profile. An overturn
// removes only the penalty, never opting the worker into sharing location.
pub(super) async fn recount(tx: &mut Transaction<'_, Postgres>, uid: Uuid) -> AppResult<i32> {
    let count: i32 = sqlx::query_scalar(
        r#"WITH effective AS (
               SELECT count(*)::integer AS n FROM worker_strikes
               WHERE "workerUserId" = $1 AND status <> 'OVERTURNED'
           )
           UPDATE worker_profiles SET "strikeCount" = n,
             "isActive" = ("isActive" AND n < $3), "updatedAt" = NOW()
           FROM effective WHERE "userId" = $2 RETURNING n"#,
    )
    .bind(uid.to_string())
    .bind(uid)
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .fetch_one(&mut **tx)
    .await?;
    Ok(count)
}

async fn ledger(
    state: &AppState,
    owner: Option<&str>,
    status: Option<&str>,
) -> AppResult<Vec<Value>> {
    Ok(sqlx::query_scalar(
        r#"SELECT to_jsonb(s) FROM (
               SELECT id, "workerUserId", "bookingId", type, reason, status, "appealMessage",
                      "appealedAt", "resolutionNote", "resolvedAt", "createdAt"
               FROM worker_strikes
               WHERE ($1::text IS NULL OR "workerUserId" = $1)
                 AND ($2::text IS NULL OR status = $2::text::worker_strikes_status_enum)
           ) s ORDER BY s."createdAt" DESC, s.id DESC"#,
    )
    .bind(owner)
    .bind(status)
    .fetch_all(&state.db)
    .await?)
}

pub(super) async fn get_my_strikes(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Value>> {
    let strikes = ledger(&state, Some(&user.user_id), None).await?;
    let count = strikes
        .iter()
        .filter(|s| s["status"] != "OVERTURNED")
        .count() as i32;
    Ok(Json(json!({
        "strikeCount": count, "suspended": count >= SUSPENSION_STRIKE_THRESHOLD,
        "threshold": SUSPENSION_STRIKE_THRESHOLD, "strikes": strikes,
    })))
}

#[derive(Deserialize)]
pub(super) struct StrikeQuery {
    status: Option<String>,
}

pub(super) async fn list_strikes(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<StrikeQuery>,
) -> AppResult<Json<Vec<Value>>> {
    require_admin_page(&user, "disputes")?;
    let status = q.status.as_deref().map(str::trim).filter(|s| !s.is_empty());
    if !matches!(
        status,
        None | Some("ACTIVE" | "APPEALED" | "OVERTURNED" | "UPHELD")
    ) {
        return Err(AppError::BadRequest("Invalid strike status".into()));
    }
    Ok(Json(ledger(&state, None, status).await?))
}

#[derive(Deserialize)]
pub(super) struct AppealBody {
    message: String,
}

pub(super) async fn appeal_strike(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(body): Json<AppealBody>,
) -> AppResult<Json<Value>> {
    let message = body.message.trim();
    if message.is_empty() || message.chars().count() > 1000 {
        return Err(AppError::BadRequest(
            "Enter an appeal of 1 to 1000 characters.".into(),
        ));
    }
    let updated = sqlx::query(
        r#"UPDATE worker_strikes
           SET status='APPEALED', "appealMessage"=$3, "appealedAt"=NOW()
           WHERE id=$1 AND "workerUserId"=$2 AND status='ACTIVE'"#,
    )
    .bind(id)
    .bind(&user.user_id)
    .bind(message)
    .execute(&state.db)
    .await?;
    if updated.rows_affected() == 0 {
        let submitted: Option<String> = sqlx::query_scalar(
            r#"SELECT "appealMessage" FROM worker_strikes WHERE id=$1 AND "workerUserId"=$2"#,
        )
        .bind(id)
        .bind(&user.user_id)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(|| AppError::NotFound("Strike not found".into()))?;
        // A lost response followed by an identical retry is safe.
        if submitted.as_deref() != Some(message) {
            return Err(AppError::Conflict(
                "This strike cannot be appealed again.".into(),
            ));
        }
    }
    Ok(Json(json!({ "message": "Appeal submitted" })))
}

#[derive(Deserialize)]
pub(super) struct Resolution {
    overturn: bool,
    note: Option<String>,
}

pub(super) async fn resolve_strike(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(body): Json<Resolution>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "disputes")?;
    let note = body
        .note
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    if note.is_some_and(|s| s.chars().count() > 1000) {
        return Err(AppError::BadRequest(
            "Use at most 1000 characters for the note.".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    let uid: Uuid = sqlx::query_scalar(
        r#"SELECT w."userId" FROM worker_profiles w
           JOIN worker_strikes s ON w."userId"=s."workerUserId"::uuid
           WHERE s.id=$1 FOR UPDATE OF w"#,
    )
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Strike or worker not found".into()))?;
    let strike = sqlx::query(
        r#"SELECT status::text AS status, "resolutionNote" FROM worker_strikes WHERE id=$1 FOR UPDATE"#,
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    let current: &str = strike.get("status");
    let next = if body.overturn {
        "OVERTURNED"
    } else {
        "UPHELD"
    };
    if current == next && strike.get::<Option<&str>, _>("resolutionNote") == note {
        tx.commit().await?;
        return Ok(Json(json!({"status": next})));
    }
    if current != "APPEALED" {
        return Err(AppError::Conflict(
            "Only an outstanding appeal can be resolved.".into(),
        ));
    }
    sqlx::query(
        r#"UPDATE worker_strikes SET status=$2::text::worker_strikes_status_enum,
           "resolutionNote"=$3, "resolvedAt"=NOW() WHERE id=$1"#,
    )
    .bind(id)
    .bind(next)
    .bind(note)
    .execute(&mut *tx)
    .await?;
    let count = recount(&mut tx, uid).await?;
    let title = if body.overturn {
        "Strike overturned"
    } else {
        "Strike upheld"
    };
    crate::outbox::notify(
        &mut tx, id, uid, title,
        note.unwrap_or("Open Strikes & Appeals in your profile to review the decision."),
        json!({"type": "worker_strike_resolved", "strikeId": id, "status": next, "strikeCount": count.to_string()}),
    ).await?;
    tx.commit().await?;
    Ok(Json(json!({"status": next})))
}
