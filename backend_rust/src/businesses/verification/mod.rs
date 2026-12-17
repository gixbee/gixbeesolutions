//! Business verification is a separate permission from unrestricted business administration.
mod filters;
mod teams;

use axum::{
    extract::{Query, State},
    routing::{get, post, put},
    Json, Router,
};
use serde::{Deserialize, Deserializer};
use serde_json::{json, Value};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_admin_page, require_super_admin, AuthUser};
use crate::state::AppState;
use filters::{pagination, validate_location, Filters};

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/admin/verification", get(list))
        .route("/admin/verification/options", get(options))
        .route("/admin/verification/locations", get(locations))
        .route("/admin/verification/assign", post(assign))
        .route(
            "/admin/verification/teams",
            get(teams::list).post(teams::create),
        )
        .route("/admin/verification/teams/{id}", put(teams::update))
}

// None means a full business administrator. Everyone else must be scoped by live membership.
pub(crate) fn reviewer(user: &AuthUser) -> AppResult<Option<Uuid>> {
    if require_admin_page(user, "businesses").is_ok() {
        return Ok(None);
    }
    require_admin_page(user, "business-verification")?;
    if user.staff_role.as_deref() != Some("OPERATOR") {
        return Err(AppError::Forbidden("Reviewer access required".into()));
    }
    Ok(Some(Uuid::parse_str(&user.user_id)?))
}

pub(crate) async fn require_assignment(
    db: &mut PgConnection,
    staff: Uuid,
    business: Uuid,
) -> AppResult<()> {
    // Hold these rows until a moderation transaction commits. A concurrent revocation
    // must take effect either before this check or after the decision.
    let assigned = sqlx::query(
        "SELECT 1 FROM business_verification_assignments a
         JOIN verification_active_members m ON m.team_id = a.team_id
         WHERE a.business_id = $1 AND m.staff_id = $2 FOR SHARE",
    )
    .bind(business)
    .bind(staff)
    .fetch_optional(db)
    .await?;
    if assigned.is_none() {
        return Err(AppError::Forbidden(
            "Business is not assigned to your team".into(),
        ));
    }
    Ok(())
}

fn permissions(mut response: Value, user: &AuthUser, staff: Option<Uuid>) -> Json<Value> {
    response["canAssign"] = json!(staff.is_none());
    response["canManageTeams"] = json!(require_super_admin(user).is_ok());
    Json(response)
}

async fn options(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    let staff = reviewer(&user)?;
    let data = sqlx::query_scalar::<_, Value>(
        r#"WITH available AS (
            SELECT DISTINCT team_id FROM verification_active_members
            WHERE $1::uuid IS NULL OR staff_id = $1
        )
        SELECT jsonb_build_object(
            'states', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'name', name)
                                  ORDER BY lower(name), id)
                               FROM hiring_locations WHERE kind = 'STATE' AND "isActive"), '[]'::jsonb),
            'categories', coalesce((SELECT jsonb_agg(c ORDER BY lower(c.name), c.id)
                                   FROM business_verification_categories c), '[]'::jsonb),
            'teams', coalesce((SELECT jsonb_agg(jsonb_build_object(
                                'id', t.id, 'name', t.name, 'canAssign', a.team_id IS NOT NULL)
                                ORDER BY lower(t.name), t.id)
                              FROM verification_teams t LEFT JOIN available a ON a.team_id = t.id
                              WHERE $1 IS NULL OR a.team_id IS NOT NULL),
                              '[]'::jsonb)
        )"#,
    )
    .bind(staff)
    .fetch_one(&state.db)
    .await?;
    Ok(permissions(data, &user, staff))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct LocationQuery {
    state_id: String,
    district_id: Option<String>,
    #[serde(default)]
    q: String,
    page: Option<i64>,
    limit: Option<i64>,
}

async fn locations(
    State(state): State<AppState>,
    user: AuthUser,
    Query(query): Query<LocationQuery>,
) -> AppResult<Json<Value>> {
    reviewer(&user)?;
    let (_, limit, offset) = pagination(query.page, query.limit.unwrap_or(50))?;
    let search = query.q.trim();
    if search.chars().count() > 100 {
        return Err(AppError::BadRequest("Location search is too long".into()));
    }
    validate_location(
        &state.db,
        Some(&query.state_id),
        query.district_id.as_deref(),
        None,
    )
    .await?;
    let data = sqlx::query_scalar::<_, Value>(
        r#"WITH matches AS (
            SELECT id, name FROM hiring_locations l
            WHERE l."isActive" AND l."stateId" = $1 AND
              (($2::text IS NULL AND l.kind = 'DISTRICT')
                OR (l.kind = 'PLACE' AND l."districtId" = $2))
              AND ($3 = '' OR strpos(lower(name), lower($3)) > 0
                   OR EXISTS (SELECT FROM hiring_location_aliases a
                              WHERE a."locationId" = l.id AND strpos(lower(a.alias), lower($3)) > 0))
        ), page AS (
            SELECT * FROM matches ORDER BY lower(name), id LIMIT $4 OFFSET $5
        )
        SELECT jsonb_build_object('total', (SELECT count(*) FROM matches),
            'items', coalesce(jsonb_agg(p ORDER BY lower(name), id), '[]'::jsonb)) FROM page p"#,
    )
    .bind(query.state_id)
    .bind(query.district_id)
    .bind(search)
    .bind(limit)
    .bind(offset)
    .fetch_one(&state.db)
    .await?;
    Ok(Json(data))
}

#[derive(Deserialize)]
struct QueueQuery {
    page: Option<i64>,
    limit: Option<i64>,
    #[serde(flatten)]
    filters: Filters,
}

async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(query): Query<QueueQuery>,
) -> AppResult<Json<Value>> {
    let staff = reviewer(&user)?;
    let (page, limit, offset) = pagination(query.page, query.limit.unwrap_or(25))?;
    let mut data = query
        .filters
        .query(
            &state.db,
            concat!(include_str!("filtered.sql"), include_str!("page.sql")),
            staff,
        )
        .await?
        .bind(limit)
        .bind(offset)
        .fetch_one(&state.db)
        .await?;
    data["page"] = json!(page);
    data["limit"] = json!(limit);
    Ok(permissions(data, &user, staff))
}

// Omission must never be treated as an explicit request to unassign registrations.
fn destination<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Option<Uuid>, D::Error> {
    Option::deserialize(deserializer)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Assignment {
    #[serde(deserialize_with = "destination")]
    team_id: Option<Uuid>,
    filters: Filters,
    business_ids: Option<Vec<Uuid>>,
}

async fn assign(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Assignment>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "businesses")?;
    if let Some(ids) = &body.business_ids {
        if !(1..=100).contains(&ids.len()) {
            return Err(AppError::BadRequest("Select 1 to 100 registrations".into()));
        }
    } else if !body.filters.scoped() {
        return Err(AppError::BadRequest(
            "Select a location, category or registrations".into(),
        ));
    }
    let query = body
        .filters
        .query(
            &state.db,
            concat!(include_str!("filtered.sql"), include_str!("assign.sql")),
            None,
        )
        .await?;
    let mut tx = state.db.begin().await?;
    if let Some(team) = body.team_id {
        let member = sqlx::query(
            "SELECT 1 FROM verification_active_members WHERE team_id = $1 LIMIT 1 FOR SHARE",
        )
        .bind(team)
        .fetch_optional(&mut *tx)
        .await?;
        if member.is_none() {
            return Err(AppError::BadRequest(
                "Select an active team with reviewers".into(),
            ));
        }
    }
    let result = query
        .bind(body.business_ids)
        .bind(body.team_id)
        .bind(user.user_id)
        .fetch_one(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(Json(result))
}
