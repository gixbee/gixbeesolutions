//! Per-user moderation. Permissions are read from PostgreSQL on every
//! authenticated request so an existing JWT cannot outlive a change.
mod policy;
mod reports;

use crate::{
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};
use axum::{
    extract::{DefaultBodyLimit, Path, State},
    http::{header, HeaderValue, Method},
    routing::{get, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::PgPool;
use std::time::Duration;
use uuid::Uuid;

pub(crate) const SCOPES: &[&str] = &[
    "account",
    "business",
    "instant_help",
    "earn_hourly",
    "hire_service",
    "find_job",
];
const REASONS: &[&str] = &[
    "fraud",
    "misleading",
    "spam",
    "multiple_accounts",
    "policy",
    "reported",
    "other",
];

pub fn routes() -> Router<AppState> {
    reports::routes()
        .route("/admin/access-control/users/{id}", post(change))
        .route("/users/me/access", get(my_access))
        .layer(DefaultBodyLimit::max(16 * 1024))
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

pub(crate) async fn enforce(
    db: &PgPool,
    id: Uuid,
    method: &Method,
    path: &str,
) -> AppResult<Vec<String>> {
    let scopes = sqlx::query_scalar::<_, String>(
        "SELECT DISTINCT scope FROM user_access_restrictions
        WHERE user_id=$1 AND ended_at IS NULL AND (expires_at IS NULL OR expires_at>now())",
    )
    .bind(id)
    .fetch_all(db)
    .await?;
    if !scopes.is_empty() {
        if let Some(scope) = policy::restricted_scope(db, id, method, path, &scopes).await? {
            return Err(AppError::AccessRestricted(scope));
        }
    }
    Ok(scopes)
}

// Only the effective dates and module codes ever leave the moderation boundary.
async fn my_access(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    let restrictions = sqlx::query_scalar::<_,Value>("SELECT jsonb_build_object(
        'scope',scope,'expiresAt', CASE WHEN bool_or(expires_at IS NULL) THEN NULL ELSE max(expires_at) END)
        FROM user_access_restrictions
        WHERE user_id=$1 AND ended_at IS NULL AND (expires_at IS NULL OR expires_at>now())
        GROUP BY scope ORDER BY scope")
        .bind(Uuid::parse_str(&user.user_id)?).fetch_all(&state.db).await?;
    Ok(Json(json!({"restrictions":restrictions})))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Change {
    action: String,
    scopes: Vec<String>,
    reason: Option<String>,
    remarks: Option<String>,
    #[serde(rename = "type")]
    kind: Option<String>,
    duration_minutes: Option<i32>,
}

impl Change {
    fn validate(&self) -> AppResult<()> {
        if self.scopes.is_empty()
            || self.scopes.len() > 5
            || self.scopes.iter().enumerate().any(|(i, scope)| {
                !SCOPES.contains(&scope.as_str())
                    || self.scopes[..i].contains(scope)
                    || (scope == "account" && self.scopes.len() != 1)
            })
        {
            return Err(AppError::BadRequest(
                "Select individual modules or the entire account.".into(),
            ));
        }
        if self
            .remarks
            .as_ref()
            .is_some_and(|s| s.chars().count() > 1000 || s.contains('\0'))
        {
            return Err(AppError::BadRequest(
                "Use up to 1000 characters for remarks.".into(),
            ));
        }
        match self.action.as_str() {
            "restore"
                if self.kind.is_none()
                    && self.duration_minutes.is_none()
                    && self.reason.is_none() =>
            {
                Ok(())
            }
            "block" => {
                if !self
                    .reason
                    .as_deref()
                    .is_some_and(|reason| REASONS.contains(&reason))
                {
                    return Err(AppError::BadRequest("Select a blocking reason.".into()));
                }
                match (self.kind.as_deref(), self.duration_minutes) {
                    (Some("permanent"), None) | (Some("temporary"), Some(1..=5_256_000)) => Ok(()),
                    _ => Err(AppError::BadRequest(
                        "Choose permanent or a valid temporary duration.".into(),
                    )),
                }
            }
            _ => Err(AppError::BadRequest("Invalid access change.".into())),
        }
    }
}

async fn change(
    State(state): State<AppState>,
    admin: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<Change>,
) -> AppResult<Json<Value>> {
    require_admin_page(&admin, "access-control")?;
    input.validate()?;
    let mut tx = state.db.begin().await?;
    // Serialize even the first restriction, when there are no rows to lock.
    sqlx::query_scalar::<_, Uuid>("SELECT id FROM users WHERE id=$1 FOR UPDATE")
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| AppError::NotFound("User not found".into()))?;
    let remarks = input
        .remarks
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let changed = if input.action == "block" {
        sqlx::query(include_str!("block.sql"))
            .bind(id)
            .bind(&input.scopes)
            .bind(&admin.user_id)
            .bind(remarks)
            .bind(&input.reason)
            .bind(&input.kind)
            .bind(input.duration_minutes)
            .execute(&mut *tx)
            .await?
    } else {
        sqlx::query(include_str!("restore.sql"))
            .bind(id)
            .bind(&input.scopes)
            .bind(&admin.user_id)
            .bind(remarks)
            .execute(&mut *tx)
            .await?
    };
    if changed.rows_affected() == 0 {
        return Err(AppError::Conflict(
            "No active restriction to restore.".into(),
        ));
    }
    tx.commit().await?;
    notify(&state, id).await;
    Ok(Json(json!({"ok":true})))
}

async fn notify(state: &AppState, id: Uuid) {
    let _ = tokio::time::timeout(
        crate::redis::OPTIONAL_REDIS_TIMEOUT,
        state
            .realtime
            .emit_to_user(&id.to_string(), "access_changed", &json!({})),
    )
    .await;
}

pub(crate) async fn expire_due(db: &PgPool) -> AppResult<Vec<Uuid>> {
    Ok(sqlx::query_scalar(include_str!("expire.sql"))
        .fetch_all(db)
        .await?)
}

pub async fn maintain(state: AppState) {
    let mut interval = tokio::time::interval(Duration::from_secs(30));
    interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    loop {
        interval.tick().await;
        match expire_due(&state.db).await {
            Ok(users) => {
                for id in users {
                    notify(&state, id).await;
                }
            }
            Err(error) => tracing::warn!(%error,"Access expiry audit failed"),
        }
    }
}
