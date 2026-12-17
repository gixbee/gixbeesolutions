use axum::{
    extract::{Path, State},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_super_admin, AuthUser};
use crate::state::AppState;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct TeamInput {
    name: String,
    is_active: bool,
    member_ids: Vec<Uuid>,
}

pub(super) async fn list(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    require_super_admin(&user)?;
    // Preserve the roster so the editor can flag unavailable reviewers. Only eligible staff
    // are listed by name and can be saved to the new roster.
    let data = sqlx::query_scalar::<_, Value>(
        r#"WITH eligible AS (SELECT id, name FROM verification_eligible_staff),
           memberships AS (
               SELECT m.team_id, jsonb_agg(m.staff_id ORDER BY m.staff_id) AS ids
               FROM verification_team_members m
               GROUP BY m.team_id
           )
           SELECT jsonb_build_object(
               'teams', COALESCE((
                   SELECT jsonb_agg(jsonb_build_object(
                       'id', t.id, 'name', t.name, 'isActive', t.is_active,
                       'memberIds', COALESCE(m.ids, '[]'::jsonb)
                   ) ORDER BY lower(t.name), t.id)
                   FROM verification_teams t LEFT JOIN memberships m ON m.team_id = t.id
               ), '[]'::jsonb),
               'members', COALESCE((
                   SELECT jsonb_agg(e ORDER BY lower(e.name), e.id) FROM eligible e
               ), '[]'::jsonb)
           )"#,
    )
    .fetch_one(&state.db)
    .await?;
    Ok(Json(data))
}

pub(super) async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<TeamInput>,
) -> AppResult<Json<Value>> {
    save(&state, &user, None, body).await
}

pub(super) async fn update(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(body): Json<TeamInput>,
) -> AppResult<Json<Value>> {
    save(&state, &user, Some(id), body).await
}

async fn save(
    state: &AppState,
    user: &AuthUser,
    id: Option<Uuid>,
    mut body: TeamInput,
) -> AppResult<Json<Value>> {
    require_super_admin(user)?;
    let name = body.name.trim();
    if name.is_empty() || name.chars().count() > 100 {
        return Err(AppError::BadRequest(
            "Enter a team name of 1 to 100 characters".into(),
        ));
    }
    body.member_ids.sort_unstable();
    body.member_ids.dedup();
    if body.is_active && body.member_ids.is_empty() {
        return Err(AppError::BadRequest(
            "An active team needs at least one eligible reviewer".into(),
        ));
    }

    let mut tx = state.db.begin().await?;
    let query = if let Some(id) = id {
        sqlx::query_scalar::<_, Uuid>(
            "UPDATE verification_teams SET name=$1, is_active=$2, updated_at=now()
             WHERE id=$3 RETURNING id",
        )
        .bind(name)
        .bind(body.is_active)
        .bind(id)
    } else {
        sqlx::query_scalar::<_, Uuid>(
            "INSERT INTO verification_teams (name, is_active, updated_at)
             VALUES ($1, $2, now()) RETURNING id",
        )
        .bind(name)
        .bind(body.is_active)
    };
    let team_id = query
        .fetch_optional(&mut *tx)
        .await
        .map_err(|err| match err {
            sqlx::Error::Database(ref db) if db.is_unique_violation() => {
                AppError::Conflict("A verification team with this name already exists".into())
            }
            other => AppError::Sqlx(other),
        })?
        .ok_or_else(|| AppError::NotFound("Verification team not found".into()))?;

    if id.is_some() {
        sqlx::query("DELETE FROM verification_team_members WHERE team_id=$1")
            .bind(team_id)
            .execute(&mut *tx)
            .await?;
    }
    // Lock the underlying staff rows until commit so eligibility cannot change mid-save.
    let inserted = sqlx::query(
        "INSERT INTO verification_team_members (team_id, staff_id)
         SELECT $1, id FROM verification_eligible_staff
         WHERE id = ANY($2) ORDER BY id FOR SHARE",
    )
    .bind(team_id)
    .bind(&body.member_ids)
    .execute(&mut *tx)
    .await?;
    if inserted.rows_affected() != body.member_ids.len() as u64 {
        return Err(AppError::BadRequest(
            "Choose only active staff with verification access and without full business access"
                .into(),
        ));
    }
    tx.commit().await?;
    Ok(Json(json!({ "id": team_id })))
}
