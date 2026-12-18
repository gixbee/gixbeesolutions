use axum::{
    extract::{Path, Query, State},
    routing::get,
    Json, Router,
};
use chrono::NaiveDate;
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use super::{REASONS, SCOPES};
use crate::{
    common::pagination::checked_pagination,
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/admin/access-control/users", get(users))
        .route("/admin/access-control/users/{id}", get(detail))
        .route("/admin/access-control/audit", get(audit))
}

#[derive(Default, Deserialize)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
struct Filters {
    q: String,
    name: String,
    mobile: String,
    user_id: Option<Uuid>,
    state: String,
    district: String,
    city: String,
    status: Option<String>,
    module: Option<String>,
    reason: Option<String>,
    #[serde(rename = "type")]
    kind: Option<String>,
    from: Option<NaiveDate>,
    to: Option<NaiveDate>,
    action: Option<String>,
    page: Option<i64>,
    limit: Option<i64>,
}

impl Filters {
    fn validate(&self, history: bool) -> AppResult<()> {
        if [
            &self.q,
            &self.name,
            &self.mobile,
            &self.state,
            &self.district,
            &self.city,
        ]
        .iter()
        .any(|v| v.trim().chars().count() > 120)
        {
            return Err(AppError::BadRequest(
                "Search fields must be 120 characters or fewer".into(),
            ));
        }
        if self.module.as_deref().is_some_and(|s| !SCOPES.contains(&s))
            || self
                .reason
                .as_deref()
                .is_some_and(|s| !REASONS.contains(&s))
            || !matches!(self.kind.as_deref(), None | Some("temporary" | "permanent"))
            || !matches!(self.status.as_deref(), None | Some("active" | "suspended"))
            || self
                .action
                .as_deref()
                .is_some_and(|a| !history || !matches!(a, "block" | "restore" | "expire"))
        {
            return Err(AppError::BadRequest("Invalid access filter".into()));
        }
        if matches!((self.from, self.to), (Some(from), Some(to)) if from > to) {
            return Err(AppError::BadRequest(
                "Start date must be on or before end date".into(),
            ));
        }
        Ok(())
    }
}

type Report = AppResult<Json<Value>>;

async fn users(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filters): Query<Filters>,
) -> Report {
    report(&state, &user, filters, false).await
}

async fn detail(State(state): State<AppState>, user: AuthUser, Path(id): Path<Uuid>) -> Report {
    let filters = Filters {
        user_id: Some(id),
        ..Default::default()
    };
    let Json(mut result) = report(&state, &user, filters, false).await?;
    let item = result["items"]
        .get_mut(0)
        .ok_or_else(|| AppError::NotFound("User not found".into()))?;
    Ok(Json(item.take()))
}

async fn audit(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filters): Query<Filters>,
) -> Report {
    report(&state, &user, filters, true).await
}

// All restriction filters must match the same block. The log filters on its
// original start date, so a restore can still be found by the date of the block.
const BLOCK_FILTER: &str = r#"
    ($9::text IS NULL OR r.scope = $9)
    AND ($10::text IS NULL OR r.reason = $10)
    AND ($11::text IS NULL OR r.restriction_type = $11)
    AND ($12::date IS NULL OR r.starts_at >= ($12::date::timestamp AT TIME ZONE 'Asia/Kolkata'))
    AND ($13::date IS NULL OR r.starts_at < (($13 + 1)::timestamp AT TIME ZONE 'Asia/Kolkata'))
"#;

const BLOCK: &str = r#"
    jsonb_build_object('id', r.id, 'userId', r.user_id, 'scope', r.scope,
        'reason', r.reason, 'remarks', r.remarks, 'type', r.restriction_type,
        'startsAt', r.starts_at, 'expiresAt', r.expires_at, 'adminId', r.admin_id)
"#;

async fn report(state: &AppState, user: &AuthUser, f: Filters, history: bool) -> Report {
    require_admin_page(user, "access-control")?;
    f.validate(history)?;
    let (page, limit, offset) = checked_pagination(f.page, f.limit.unwrap_or(25))?;

    // Only static fragments are composed. All search criteria are bound.
    let common = format!(
        include_str!("filters.sql"),
        predicate = BLOCK_FILTER,
        block = BLOCK
    );
    let query = if history {
        format!("{common} {}", include_str!("audit.sql"))
    } else {
        format!(include_str!("users.sql"), common = common, block = BLOCK)
    };
    // Keep the name filter compatible with users_directory_name_trgm while
    // treating a literal percent or underscore as part of the user's name.
    let name = f
        .name
        .trim()
        .replace('!', "!!")
        .replace('%', "!%")
        .replace('_', "!_");
    let mut result = sqlx::query_scalar::<_, Value>(&query)
        .bind(f.q.trim())
        .bind(name)
        .bind(f.mobile.trim())
        .bind(f.user_id)
        .bind(f.state.trim())
        .bind(f.district.trim())
        .bind(f.city.trim())
        .bind(f.status)
        .bind(f.module)
        .bind(f.reason)
        .bind(f.kind)
        .bind(f.from)
        .bind(f.to)
        .bind(f.action)
        .bind(limit)
        .bind(offset)
        .fetch_one(&state.db)
        .await?;
    result["page"] = json!(page);
    result["limit"] = json!(limit);
    Ok(Json(result))
}
