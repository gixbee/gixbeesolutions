use axum::{
    extract::{Path, State},
    routing::{delete, get, patch, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::common::pg::ADMIN_STAFF_COLS;
use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_admin, require_admin_page, require_super_admin, AuthUser};
use crate::state::AppState;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/pages", get(list_pages))
        .route("/me", get(me))
        .route("/", get(list).post(create))
        .route("/{id}", patch(update).delete(remove))
}

async fn list_pages(user: AuthUser) -> AppResult<Json<Value>> {
    require_admin_page(&user, "staff")?;
    Ok(Json(json!({"pages": crate::auth::admin_portal_pages()})))
}

async fn me(user: AuthUser) -> AppResult<Json<Value>> {
    require_admin(&user)?;
    Ok(Json(json!({
        "userId": user.user_id,
        "username": user.username.as_deref().unwrap_or("admin"),
        "displayName": user.display_name.as_deref().unwrap_or("Admin"),
        "staffRole": user.staff_role.as_deref().unwrap_or("SUPER_ADMIN"),
        "pages": user.pages,
    })))
}

async fn list(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Vec<Value>>> {
    require_admin_page(&user, "staff")?;
    let rows = sqlx::query(&format!(r#"SELECT {ADMIN_STAFF_COLS} FROM admin_staff"#))
        .fetch_all(&state.db)
        .await?;
    Ok(Json(rows.iter().map(staff_json).collect()))
}

#[derive(Deserialize)]
struct CreateStaff {
    username: String,
    password: String,
    displayName: Option<String>,
    staffRole: Option<String>,
    #[serde(alias = "pages")]
    allowedPages: Option<Vec<String>>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct UpdateStaff {
    display_name: Option<String>,
    password: Option<String>,
    staff_role: Option<String>,
    #[serde(alias = "pages")]
    allowed_pages: Option<Vec<String>>,
    is_active: Option<bool>,
}

fn role(value: &str) -> AppResult<&str> {
    match value {
        "SUPER_ADMIN" | "OPERATOR" => Ok(value),
        _ => Err(AppError::BadRequest("Choose a valid staff role".into())),
    }
}

fn pages(values: Vec<String>) -> AppResult<String> {
    let allowed = crate::auth::admin_portal_pages();
    if values.iter().any(|page| !allowed.contains(page)) {
        return Err(AppError::BadRequest("Choose valid admin pages".into()));
    }
    let mut values = values;
    values.sort();
    values.dedup();
    Ok(values.join(","))
}

async fn hash_password(password: String) -> AppResult<String> {
    if password.is_empty() || password.len() > 72 {
        return Err(AppError::BadRequest(
            "Enter a password of up to 72 bytes".into(),
        ));
    }
    tokio::task::spawn_blocking(move || bcrypt::hash(password, bcrypt::DEFAULT_COST))
        .await
        .map_err(|_| AppError::Internal("Password hashing failed".into()))?
        .map_err(|_| AppError::BadRequest("Invalid password".into()))
}

async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<CreateStaff>,
) -> AppResult<Json<Value>> {
    require_super_admin(&user)?;
    let id = Uuid::new_v4();
    let username = body.username.trim();
    if username.is_empty() || username.len() > 128 {
        return Err(AppError::BadRequest(
            "Enter a username of up to 128 bytes".into(),
        ));
    }
    let role = role(body.staffRole.as_deref().unwrap_or("OPERATOR"))?;
    let pages = pages(body.allowedPages.unwrap_or_default())?;
    let hash = hash_password(body.password).await?;
    sqlx::query(
        r#"INSERT INTO admin_staff (id, username, "passwordHash", "displayName", "staffRole", "allowedPages", "isActive") VALUES ($1, $2, $3, $4, $5, $6, true)"#,
    )
    .bind(id)
    .bind(username)
    .bind(&hash)
    .bind(body.displayName.as_deref().unwrap_or(username))
    .bind(role)
    .bind(pages)
    .execute(&state.db)
    .await?;
    Ok(Json(staff_json(
        &sqlx::query(&format!(
            r#"SELECT {ADMIN_STAFF_COLS} FROM admin_staff WHERE id = $1"#
        ))
        .bind(id)
        .fetch_one(&state.db)
        .await?,
    )))
}

async fn update(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<UpdateStaff>,
) -> AppResult<Json<Value>> {
    require_super_admin(&user)?;
    let sid = Uuid::parse_str(&id)?;
    let role = body.staff_role.as_deref().map(role).transpose()?;
    let pages = body.allowed_pages.map(pages).transpose()?;
    let hash = match body.password {
        Some(password) => Some(hash_password(password).await?),
        None => None,
    };
    let row = sqlx::query(&format!(
        r#"UPDATE admin_staff SET "isActive"=COALESCE($2,"isActive"),
           "displayName"=COALESCE($3,"displayName"), "staffRole"=COALESCE($4,"staffRole"),
           "allowedPages"=COALESCE($5,"allowedPages"), "passwordHash"=COALESCE($6,"passwordHash"),
           "updatedAt"=now() WHERE id=$1 RETURNING {ADMIN_STAFF_COLS}"#,
    ))
    .bind(sid)
    .bind(body.is_active)
    .bind(body.display_name)
    .bind(role)
    .bind(pages)
    .bind(hash)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Staff user not found".into()))?;
    Ok(Json(staff_json(&row)))
}

async fn remove(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    require_super_admin(&user)?;
    let sid = Uuid::parse_str(&id)?;
    sqlx::query(r#"DELETE FROM admin_staff WHERE id = $1"#)
        .bind(sid)
        .execute(&state.db)
        .await?;
    Ok(Json(json!({ "deleted": true })))
}

fn staff_json(row: &sqlx::postgres::PgRow) -> Value {
    let allowed_pages = row
        .get::<Option<String>, _>("allowedPages")
        .unwrap_or_default();
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "username": row.get::<String, _>("username"),
        "displayName": row.get::<Option<String>, _>("displayName"),
        "staffRole": row.get::<String, _>("staffRole"),
        "allowedPages": allowed_pages.split(',').map(str::trim).filter(|page| !page.is_empty()).collect::<Vec<_>>(),
        "isActive": row.get::<bool, _>("isActive"),
        "createdAt": crate::common::pg::date_json(row, "createdAt"),
    })
}
