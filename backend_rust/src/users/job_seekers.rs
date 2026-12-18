use axum::{
    extract::{Path, Query, State},
    http::header::{HeaderMap, CACHE_CONTROL},
    Json,
};
use chrono::NaiveDate;
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::{
    common::{
        locations::{location_page, validate_location, LocationQuery},
        pagination::checked_pagination,
    },
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Filters {
    #[serde(default)]
    name: String,
    min_age: Option<i32>,
    max_age: Option<i32>,
    date_of_birth: Option<String>,
    gender: Option<String>,
    disability_status: Option<String>,
    state_id: Option<String>,
    district_id: Option<String>,
    location_id: Option<String>,
    page: Option<i64>,
    limit: Option<i64>,
}

impl Filters {
    fn validate(&self) -> AppResult<()> {
        if self.name.trim().chars().count() > 100 {
            return Err(AppError::BadRequest(
                "Name must be 100 characters or fewer".into(),
            ));
        }
        if [self.min_age, self.max_age]
            .into_iter()
            .flatten()
            .any(|age| !(0..=130).contains(&age))
            || matches!((self.min_age, self.max_age), (Some(lo), Some(hi)) if lo > hi)
        {
            return Err(AppError::BadRequest(
                "Choose a valid age range from 0 to 130".into(),
            ));
        }
        if !matches!(
            self.gender.as_deref(),
            None | Some("MALE" | "FEMALE" | "OTHER" | "TRANSGENDER")
        ) {
            return Err(AppError::BadRequest("Invalid gender".into()));
        }
        if !matches!(self.disability_status.as_deref(), None | Some("yes" | "no")) {
            return Err(AppError::BadRequest("Invalid disability status".into()));
        }
        Ok(())
    }
}

pub(super) async fn locations(
    State(state): State<AppState>,
    user: AuthUser,
    Query(query): Query<LocationQuery>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "job-seekers")?;
    Ok(Json(location_page(&state.db, query).await?))
}

type DirectoryResponse = AppResult<(HeaderMap, Json<Value>)>;

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    // Keep demographic search criteria out of proxy and API access logs.
    Json(filters): Json<Filters>,
) -> DirectoryResponse {
    directory(&state, &user, filters, None).await
}

pub(super) async fn detail(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> DirectoryResponse {
    directory(&state, &user, Filters::default(), Some(id)).await
}

async fn directory(
    state: &AppState,
    user: &AuthUser,
    filters: Filters,
    id: Option<Uuid>,
) -> DirectoryResponse {
    require_admin_page(user, "job-seekers")?;
    let can_view_contact = require_admin_page(user, "users").is_ok();
    let (page, limit, offset) = checked_pagination(filters.page, filters.limit.unwrap_or(25))?;
    filters.validate()?;
    let birth = filters
        .date_of_birth
        .as_deref()
        .map(|date| date.parse::<NaiveDate>())
        .transpose()
        .map_err(|_| AppError::BadRequest("Enter a valid date of birth".into()))?;
    validate_location(
        &state.db,
        filters.state_id.as_deref(),
        filters.district_id.as_deref(),
        filters.location_id.as_deref(),
    )
    .await?;

    // Literal substring search, including candidates whose names contain LIKE wildcards.
    let name = filters
        .name
        .trim()
        .replace('!', "!!")
        .replace('%', "!%")
        .replace('_', "!_");
    let (total, items) = sqlx::query_as::<_, (i64, Value)>(include_str!("job_seekers.sql"))
        .bind(name)
        .bind(filters.min_age)
        .bind(filters.max_age)
        .bind(birth)
        .bind(filters.gender)
        .bind(filters.disability_status)
        .bind(filters.state_id)
        .bind(filters.district_id)
        .bind(filters.location_id)
        .bind(limit)
        .bind(offset)
        .bind(can_view_contact)
        .bind(id)
        .fetch_one(&state.db)
        .await?;

    let mut result = if id.is_some() {
        items
            .get(0)
            .cloned()
            .ok_or_else(|| AppError::NotFound("Job seeker not found".into()))?
    } else {
        json!({ "items": items, "total": total, "page": page, "limit": limit })
    };
    result["canViewContact"] = json!(can_view_contact);
    let mut headers = HeaderMap::new();
    headers.insert(CACHE_CONTROL, "private, no-store".parse().unwrap());
    Ok((headers, Json(result)))
}
