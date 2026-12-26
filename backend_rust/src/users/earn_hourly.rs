use axum::{
    extract::{Path, Query, State},
    http::header::{HeaderMap, CACHE_CONTROL},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_admin_page, AuthUser};
use crate::state::AppState;

#[derive(Default, Deserialize)]
#[serde(rename_all = "lowercase")]
enum WorkerStatus {
    #[default]
    All,
    Normal,
    Disabled,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Filters {
    name: Option<String>,
    job_type: Option<String>,
    #[serde(default)]
    worker_status: WorkerStatus,
    age: Option<i32>,
    min_age: Option<i32>,
    max_age: Option<i32>,
    page: Option<i32>,
    limit: Option<i32>,
}

impl Filters {
    fn ages(&self) -> AppResult<(Option<i32>, Option<i32>)> {
        if self.age.is_some() && (self.min_age.is_some() || self.max_age.is_some()) {
            return Err(AppError::BadRequest(
                "Choose an exact age or an age range".into(),
            ));
        }
        let min = self.age.or(self.min_age);
        let max = self.age.or(self.max_age);
        if [min, max]
            .into_iter()
            .flatten()
            .any(|age| !(0..=130).contains(&age))
        {
            return Err(AppError::BadRequest("Age must be between 0 and 130".into()));
        }
        if matches!((min, max), (Some(lo), Some(hi)) if lo > hi) {
            return Err(AppError::BadRequest(
                "Minimum age cannot exceed maximum age".into(),
            ));
        }
        Ok((min, max))
    }
}

pub(super) async fn job_types(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<String>>> {
    require_admin_page(&user, "workers")?;
    let names = sqlx::query_scalar::<_, String>(
        "SELECT min(name) FROM earn_hourly_jobs GROUP BY lower(name) ORDER BY lower(name)",
    )
    .fetch_all(&state.db)
    .await?;
    Ok(Json(names))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct JobAccess {
    enabled: bool,
    job_name: Option<String>,
    #[serde(default)]
    all: bool,
    #[serde(default)]
    confirm: bool,
}

pub(super) async fn set_job_access(
    State(state): State<AppState>,
    user: AuthUser,
    Path(uid): Path<Uuid>,
    Json(payload): Json<Value>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "workers")?;
    let body: JobAccess = serde_json::from_value(payload)
        .map_err(|_| AppError::BadRequest("Choose a job and an access setting.".into()))?;
    let target = match (body.job_name.as_deref().map(str::trim), body.all) {
        (Some(name), false) if !name.is_empty() => Some(name),
        (None, true) if body.confirm => None,
        (None, true) => {
            return Err(AppError::BadRequest(
                "Confirm the change to all jobs.".into(),
            ))
        }
        _ => {
            return Err(AppError::BadRequest(
                "Choose one registered job or all jobs.".into(),
            ))
        }
    };

    let mut tx = state.db.begin().await?;
    // Registrations, verification and restrictions all lock in this order.
    // Some applicants have professional_skills but no worker profile yet.
    sqlx::query("SELECT id FROM users WHERE id=$1 FOR UPDATE")
        .bind(uid)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| AppError::NotFound("Professional not found.".into()))?;
    sqlx::query(r#"SELECT id FROM worker_profiles WHERE "userId"=$1 FOR UPDATE"#)
        .bind(uid)
        .fetch_optional(&mut *tx)
        .await?;
    let trades = sqlx::query_scalar::<_, String>(
        "SELECT DISTINCT lower(name) FROM earn_hourly_jobs
         WHERE user_id=$1 AND ($2::text IS NULL OR lower(name)=lower($2))",
    )
    .bind(uid)
    .bind(target)
    .fetch_all(&mut *tx)
    .await?;
    if trades.is_empty() {
        return Err(AppError::NotFound("Registered job not found.".into()));
    }
    let change = if body.enabled {
        "DELETE FROM worker_job_restrictions WHERE user_id=$1 AND trade=ANY($2::text[]) RETURNING trade"
    } else {
        "INSERT INTO worker_job_restrictions (user_id,trade)
         SELECT $1,unnest($2::text[]) ON CONFLICT DO NOTHING RETURNING trade"
    };
    // A retried request or a partially enabled bulk selection must only
    // announce trades whose restriction actually changed.
    let changed = sqlx::query_scalar::<_, String>(change)
        .bind(uid)
        .bind(&trades)
        .fetch_all(&mut *tx)
        .await?;
    let rows = sqlx::query_as::<_, (String, bool, bool)>(
        "SELECT DISTINCT ON (lower(name))
           name,worker_job_enabled(user_id,name),lower(name)=ANY($2::text[])
         FROM earn_hourly_jobs WHERE user_id=$1
         ORDER BY lower(name),updated_at DESC,id DESC",
    )
    .bind(uid)
    .bind(&changed)
    .fetch_all(&mut *tx)
    .await?;
    let mut jobs = Vec::with_capacity(rows.len());
    let mut names = Vec::with_capacity(changed.len());
    for (name, enabled, updated) in rows {
        jobs.push(json!({ "name": name, "enabled": enabled }));
        if updated {
            names.push(name);
        }
    }
    if changed.is_empty() {
        tx.commit().await?;
        return Ok(Json(json!({ "jobs": jobs })));
    }
    let previous = crate::workers::sync_job_restrictions(&mut tx, uid).await?;
    if body.enabled {
        let (title, message) = crate::outbox::job_access_notice(&names);
        crate::outbox::notify(
            &mut tx,
            uid,
            uid,
            &title,
            &message,
            json!({"type":"worker_job_access", "enabled":"true", "jobs":names}),
        )
        .await?;
    }
    tx.commit().await?;
    // Refresh foreground devices even if the worker hasn't enabled push.
    let hint = json!({ "enabled": body.enabled, "jobs": names });
    let recipient = uid.to_string();
    let _ = tokio::join!(
        crate::workers::refresh_job_presence(&state, uid, previous),
        tokio::time::timeout(
            crate::redis::OPTIONAL_REDIS_TIMEOUT,
            state
                .realtime
                .emit_to_user(&recipient, "worker_job_access", &hint),
        ),
    );
    Ok(Json(json!({ "jobs": jobs })))
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filters): Query<Filters>,
) -> AppResult<(HeaderMap, Json<Value>)> {
    require_admin_page(&user, "workers")?;
    let can_view_contact = require_admin_page(&user, "users").is_ok();
    let (min_age, max_age) = filters.ages()?;
    let name = filters.name.as_deref().unwrap_or_default().trim();
    let job_type = filters.job_type.as_deref().unwrap_or_default().trim();
    if name.chars().count() > 100 {
        return Err(AppError::BadRequest(
            "Name must be 100 characters or fewer".into(),
        ));
    }
    let page = filters.page.unwrap_or(1);
    let limit = filters.limit.unwrap_or(25);
    if page < 1 || !(1..=100).contains(&limit) {
        return Err(AppError::BadRequest(
            "Use a positive page and a page size from 1 to 100".into(),
        ));
    }
    let (total, items) = sqlx::query_as::<_, (i64, Value)>(include_str!("earn_hourly.sql"))
        .bind(name)
        .bind(job_type)
        .bind(min_age)
        .bind(max_age)
        .bind(i64::from(limit))
        .bind(i64::from(page - 1) * i64::from(limit))
        .bind(can_view_contact)
        .bind(match filters.worker_status {
            WorkerStatus::All => None,
            WorkerStatus::Normal => Some(false),
            WorkerStatus::Disabled => Some(true),
        })
        .fetch_one(&state.db)
        .await?;
    let mut headers = HeaderMap::new();
    headers.insert(CACHE_CONTROL, "private, no-store".parse().unwrap());
    Ok((
        headers,
        Json(json!({
            "items": items, "page": page, "limit": limit, "total": total,
            "canViewContact": can_view_contact
        })),
    ))
}
