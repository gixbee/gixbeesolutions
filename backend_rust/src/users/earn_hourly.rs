use axum::{
    extract::{Query, State},
    http::header::{HeaderMap, CACHE_CONTROL},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_admin_page, AuthUser};
use crate::state::AppState;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Filters {
    name: Option<String>,
    job_type: Option<String>,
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
