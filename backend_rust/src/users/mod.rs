use axum::{
    extract::{Path, Query, State},
    routing::{get, patch, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::common::pagination::{pagination_offset, parse_pagination};
use crate::common::pg::{date_json, string_list, PROFESSIONAL_SKILL_COLS};
use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_admin_page, AuthUser};
use crate::state::AppState;

mod earn_hourly;
mod job_seekers;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/summary", get(get_summary))
        .route("/search", get(search_users))
        .route("/earn-hourly", get(earn_hourly::list))
        .route("/earn-hourly/job-types", get(earn_hourly::job_types))
        .route(
            "/earn-hourly/{worker_id}/jobs",
            patch(earn_hourly::set_job_access),
        )
        .route("/job-seekers/search", post(job_seekers::list))
        .route("/job-seekers/locations", get(job_seekers::locations))
        .route("/job-seekers/{id}", get(job_seekers::detail))
        .route("/{id}/matching-status", get(get_matching_status))
        .route("/", get(get_all_users))
        .route("/skill/{skill_id}/status", patch(update_skill_status))
        .route("/{id}/stats", get(get_user_stats))
        .route("/{id}/fcm-token", patch(update_fcm_token))
        .route("/{id}/status", patch(update_status))
        .route("/{id}/verify", patch(verify_user))
        .route("/{id}", get(get_user).patch(update_profile))
}

fn is_portal_admin(user: &AuthUser) -> bool {
    user.role.as_deref() == Some("ADMIN") && user.staff_role.is_some()
}

fn assert_self_or_admin(user: &AuthUser, id: &str) -> AppResult<()> {
    if user.user_id != id && !is_portal_admin(user) {
        return Err(AppError::Forbidden(
            "You can only view your own profile".into(),
        ));
    }
    Ok(())
}

async fn get_summary(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    require_admin_page(&user, "dashboard")?;
    let metrics = sqlx::query(
        r#"SELECT (SELECT count(*) FROM users) AS users,
                  (SELECT count(*) FROM worker_profiles) AS workers,
                  (SELECT count(*) FROM bookings) AS bookings,
                  (SELECT count(*) FROM worker_profiles
                    WHERE "verificationStatus" = 'PENDING') AS pending"#,
    )
    .fetch_one(&state.db)
    .await?;
    let can_view_phone = require_admin_page(&user, "users").is_ok();
    let recent = sqlx::query(
        r#"SELECT id, name, "profileImageUrl", "isVerified", "createdAt",
                  CASE WHEN $1 THEN "phoneNumber" END AS phone
           FROM users ORDER BY "createdAt" DESC, id DESC LIMIT 10"#,
    )
    .bind(can_view_phone)
    .fetch_all(&state.db)
    .await?;
    let recent_users: Vec<Value> = recent
        .iter()
        .map(|row| {
            json!({
                "id": row.get::<Uuid, _>("id"),
                "name": row.get::<Option<String>, _>("name"),
                "phoneNumber": row.get::<Option<String>, _>("phone"),
                "profileImageUrl": row.get::<Option<String>, _>("profileImageUrl"),
                "isVerified": row.get::<bool, _>("isVerified"),
                "createdAt": date_json(row, "createdAt"),
            })
        })
        .collect();
    Ok(Json(json!({
        "totalUsers": metrics.get::<i64, _>("users"),
        "totalWorkers": metrics.get::<i64, _>("workers"),
        "totalBookings": metrics.get::<i64, _>("bookings"),
        "pendingApprovals": metrics.get::<i64, _>("pending"),
        "recentUsers": recent_users,
    })))
}

async fn get_matching_status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "users")?;
    let status: Value = sqlx::query_scalar(
        r#"SELECT jsonb_build_object(
             'detailsComplete', COALESCE(jsonb_typeof(u."jobMatchingDetails"->'consentAt') = 'string'
                 AND jsonb_typeof(u."jobMatchingDetails"->'integrityAcceptedAt') = 'string', false),
             'openToWork', p.total > p.paused,
             'alertsEnabled', p.total > p.paused,
             'profileCount', p.total,
             'pausedProfileCount', p.paused,
             'expiredProfileCount', p.expired
           ) FROM users u
           CROSS JOIN LATERAL (
             SELECT count(*) AS total,
                    count(*) FILTER (WHERE p."matchingPaused") AS paused,
                    count(*) FILTER (
                      WHERE NOT COALESCE(p."matchingPaused", false) AND (
                        (p."isPaid" AND p."paidUntil" <= NOW())
                        OR (p."requiresCareerPlan" AND NOT EXISTS (
                          SELECT 1 FROM platform_plan_grants g
                          WHERE g.user_id = u.id AND g.family = 'CAREER' AND g.valid_until > NOW()
                        ))
                      )
                    ) AS expired
             FROM job_preferences p WHERE p."userId" = u.id AND p."isActive"
           ) p WHERE u.id = $1"#,
    )
    .bind(id)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("User not found".into()))?;
    Ok(Json(status))
}

#[derive(Deserialize)]
struct PageQuery {
    page: Option<String>,
    limit: Option<String>,
    q: Option<String>,
}

async fn get_all_users(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<PageQuery>,
) -> AppResult<Json<Vec<Value>>> {
    require_admin_page(&user, "users")?;
    let (page, limit) = parse_pagination(q.page.as_deref(), q.limit.as_deref());
    let offset = pagination_offset(page, limit);
    let search = q.q.as_deref().unwrap_or_default().trim();
    if search.chars().count() > 100 {
        return Err(AppError::BadRequest(
            "Search must be 100 characters or fewer".into(),
        ));
    }
    let rows = sqlx::query(
        r#"SELECT id, "phoneNumber", name, role::text AS role, "isVerified", "hasWorkerProfile",
                  "approvalStatus"::text AS "approvalStatus", "createdAt" FROM users
           WHERE $3 = '' OR strpos(lower(COALESCE(name, '')), lower($3)) > 0
             OR strpos("phoneNumber", $3) > 0 OR id::text = lower($3)
           ORDER BY "createdAt" DESC, id DESC LIMIT $1 OFFSET $2"#,
    )
    .bind(limit)
    .bind(offset)
    .bind(search)
    .fetch_all(&state.db)
    .await?;
    let mut users: Vec<Value> = rows.iter().map(user_list_json).collect();
    attach_talent_profiles(&state, &mut users).await?;
    Ok(Json(users))
}

#[derive(Deserialize)]
struct SearchQuery {
    q: Option<String>,
    limit: Option<String>,
}

async fn search_users(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<SearchQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let query = q.q.unwrap_or_default();
    if query.is_empty() {
        return Ok(Json(vec![]));
    }
    let limit = q.limit.and_then(|l| l.parse().ok()).unwrap_or(20);
    let include_phone = require_admin_page(&user, "users").is_ok();
    // The mobile business operator picker also looks up accounts by phone.
    // A directory-only staff member must not be able to infer a hidden number.
    let search_phone = !is_portal_admin(&user) || include_phone;
    let rows = sqlx::query(
        r#"SELECT id, name, CASE WHEN $3 THEN "phoneNumber" END AS "phoneNumber"
           FROM users WHERE name ILIKE $1 OR ($4 AND "phoneNumber" ILIKE $1) LIMIT $2"#,
    )
    .bind(format!("%{}%", query))
    .bind(limit)
    .bind(include_phone)
    .bind(search_phone)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|r| {
                let mut obj = json!({
                    "id": r.get::<Uuid, _>("id").to_string(),
                    "name": r.get::<Option<String>, _>("name"),
                });
                if include_phone {
                    obj["phoneNumber"] = json!(r.get::<String, _>("phoneNumber"));
                }
                obj
            })
            .collect(),
    ))
}

async fn get_user(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    assert_self_or_admin(&user, &id)?;
    let uid = Uuid::parse_str(&id)?;
    let include_phone = require_admin_page(&user, "users").is_ok();
    let row = sqlx::query(
        r#"SELECT id, name, role::text AS role, "isVerified", "hasWorkerProfile", "profileImageUrl",
                  "approvalStatus"::text AS "approvalStatus", CASE WHEN $2 THEN "phoneNumber" END AS "phoneNumber"
           FROM users WHERE id = $1"#,
    )
        .bind(uid)
        .bind(include_phone)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(|| AppError::NotFound("User not found".into()))?;
    Ok(Json(user_detail_json(&row, include_phone)))
}

async fn get_user_stats(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    assert_self_or_admin(&user, &id)?;
    let uid = Uuid::parse_str(&id)?;
    let bookings = sqlx::query_scalar::<_, i64>(
        r#"SELECT COUNT(*) FROM bookings WHERE "customerId" = $1 OR "operatorId" = $1"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    Ok(Json(json!({ "totalBookings": bookings })))
}

async fn update_profile(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    assert_self_or_admin(&user, &id)?;
    let uid = Uuid::parse_str(&id)?;
    if let Some(name) = body.get("name").and_then(|v| v.as_str()) {
        sqlx::query(r#"UPDATE users SET name = $1, "updatedAt" = NOW() WHERE id = $2"#)
            .bind(name)
            .bind(uid)
            .execute(&state.db)
            .await?;
    }
    if let Some(url) = body.get("profileImageUrl").and_then(|v| v.as_str()) {
        sqlx::query(
            r#"UPDATE users SET "profileImageUrl" = $1, "updatedAt" = NOW() WHERE id = $2"#,
        )
        .bind(url)
        .bind(uid)
        .execute(&state.db)
        .await?;
    }
    if is_portal_admin(&user) {
        if let Some(role) = body.get("role").and_then(|v| v.as_str()) {
            if !["CUSTOMER", "OWNER", "OPERATOR", "ADMIN"].contains(&role) {
                return Err(AppError::BadRequest("Invalid role".into()));
            }
            sqlx::query(
                r#"UPDATE users SET role = $1::users_role_enum, "updatedAt" = NOW() WHERE id = $2"#,
            )
            .bind(role)
            .bind(uid)
            .execute(&state.db)
            .await?;
        }
    }
    get_user(State(state), user, Path(id)).await
}

#[derive(Deserialize)]
struct FcmBody {
    token: String,
}

async fn update_fcm_token(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<FcmBody>,
) -> AppResult<Json<Value>> {
    if user.user_id != id && !is_portal_admin(&user) {
        return Err(AppError::Forbidden(
            "You can only update your own device token".into(),
        ));
    }
    let uid = Uuid::parse_str(&id)?;
    crate::auth::register_device(&state, uid, &body.token).await?;
    Ok(Json(json!({ "message": "Updated" })))
}

#[derive(Deserialize)]
struct StatusBody {
    status: String,
}

async fn update_status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<StatusBody>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "users")?;
    if !["PENDING", "APPROVED", "REJECTED"].contains(&body.status.as_str()) {
        return Err(AppError::BadRequest("Invalid approval status".into()));
    }
    let uid = Uuid::parse_str(&id)?;
    // Account approval is independent of professional review. Revocation
    // takes the pro offline, but reapproval cannot opt the pro back in.
    let offline = sqlx::query(
        r#"WITH account AS (
             UPDATE users SET "approvalStatus"=$1::text::users_approvalstatus_enum,
               "updatedAt"=NOW() WHERE id=$2 RETURNING id, "approvalStatus"
           )
           UPDATE worker_profiles w SET "isActive"=false, "updatedAt"=NOW()
           FROM account a WHERE a.id=w."userId" AND a."approvalStatus"<>'APPROVED'
           RETURNING w.skills"#,
    )
    .bind(&body.status)
    .bind(uid)
    .fetch_optional(&state.db)
    .await?;
    if let Some(row) = offline {
        crate::workers::clear_presence(&state, uid, row.get("skills")).await;
    }
    get_user(State(state), user, Path(id)).await
}

#[derive(Deserialize)]
struct VerifyBody {
    isVerified: bool,
}

async fn verify_user(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<VerifyBody>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "users")?;
    let uid = Uuid::parse_str(&id)?;
    sqlx::query(r#"UPDATE users SET "isVerified" = $1 WHERE id = $2"#)
        .bind(body.isVerified)
        .bind(uid)
        .execute(&state.db)
        .await?;
    get_user(State(state), user, Path(id)).await
}

async fn update_skill_status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(skill_id): Path<String>,
    Json(body): Json<StatusBody>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "verifications")?;
    if !["PENDING", "APPROVED", "REJECTED"].contains(&body.status.as_str()) {
        return Err(AppError::BadRequest("Invalid skill status".into()));
    }
    let sid = Uuid::parse_str(&skill_id)?;
    // The legacy action has no application revision or reviewer confirmation.
    // Acquire the registration lock before checking that this worker is legacy.
    let mut tx = state.db.begin().await?;
    let uid: Uuid = sqlx::query_scalar(
        r#"SELECT u.id FROM users u
           JOIN talent_profiles tp ON tp."userId" = u.id
           JOIN professional_skills ps ON ps."talentProfileId" = tp.id
           WHERE ps.id = $1 FOR NO KEY UPDATE OF u"#,
    )
    .bind(sid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Job not found.".into()))?;
    if sqlx::query_scalar::<_, bool>(
        "SELECT EXISTS(SELECT FROM pro_registrations WHERE user_id=$1)",
    )
    .bind(uid)
    .fetch_one(&mut *tx)
    .await?
    {
        return Err(AppError::Conflict(
            "Use Verifications to review this application.".into(),
        ));
    }
    sqlx::query(
        r#"UPDATE professional_skills SET status = $1::professional_skills_status_enum, "updatedAt" = NOW()
           WHERE id = $2"#,
    )
    .bind(&body.status)
    .bind(sid)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(json!({ "message": "Updated" })))
}

fn user_list_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "phoneNumber": row.get::<String, _>("phoneNumber"),
        "name": row.get::<Option<String>, _>("name"),
        "role": row.get::<String, _>("role"),
        "isVerified": row.get::<bool, _>("isVerified"),
        "hasWorkerProfile": row.get::<bool, _>("hasWorkerProfile"),
        "approvalStatus": row.get::<String, _>("approvalStatus"),
        "createdAt": date_json(row, "createdAt"),
    })
}

async fn attach_talent_profiles(state: &AppState, users: &mut [Value]) -> AppResult<()> {
    if users.is_empty() {
        return Ok(());
    }
    let ids: Vec<Uuid> = users
        .iter()
        .filter_map(|u| u.get("id").and_then(|v| v.as_str()))
        .filter_map(|s| Uuid::parse_str(s).ok())
        .collect();
    if ids.is_empty() {
        return Ok(());
    }

    let talents = sqlx::query(
        r#"SELECT id, "userId", skills, experience, "hourlyRate", "currentStatus"::text AS "currentStatus",
                  "preferredRoles", "preferredLocations", "createdAt",
                  EXISTS(SELECT FROM job_preferences p WHERE p."userId"=t."userId"
                         AND p."isActive" AND NOT p."matchingPaused") AS "jobAlertsEnabled"
           FROM talent_profiles t WHERE "userId" = ANY($1)"#,
    )
    .bind(&ids)
    .fetch_all(&state.db)
    .await?;
    if talents.is_empty() {
        return Ok(());
    }

    let talent_ids: Vec<Uuid> = talents
        .iter()
        .filter_map(|r| r.try_get("id").ok())
        .collect();
    let skills = sqlx::query(&format!(
        r#"SELECT {PROFESSIONAL_SKILL_COLS} FROM professional_skills WHERE "talentProfileId" = ANY($1) ORDER BY "createdAt""#
    ))
    .bind(&talent_ids)
    .fetch_all(&state.db)
    .await?;

    let mut skills_by_talent: std::collections::HashMap<String, Vec<Value>> =
        std::collections::HashMap::new();
    for row in &skills {
        let tid = row.get::<Uuid, _>("talentProfileId").to_string();
        skills_by_talent.entry(tid).or_default().push(json!({
            "id": row.get::<Uuid, _>("id").to_string(),
            "name": row.get::<String, _>("name"),
            "subSkillIds": row.get::<Vec<Uuid>, _>("subSkillIds"),
            "subSkillLabels": row.get::<Vec<String>, _>("subSkillLabels"),
            "hourlyRate": row.try_get::<f64, _>("hourlyRate").ok(),
            "status": row.get::<String, _>("status"),
            "updatedAt": date_json(row, "updatedAt"),
        }));
    }

    let mut talent_by_user: std::collections::HashMap<String, Value> =
        std::collections::HashMap::new();
    for row in &talents {
        let talent_id = row.get::<Uuid, _>("id").to_string();
        let user_id = row.get::<Uuid, _>("userId").to_string();
        talent_by_user.insert(
            user_id,
            json!({
                "id": talent_id,
                "skills": string_list(row, "skills"),
                "experience": row.get::<Option<String>, _>("experience"),
                "hourlyRate": row.try_get::<Option<f64>, _>("hourlyRate").ok().flatten(),
                "currentStatus": row.get::<Option<String>, _>("currentStatus"),
                "preferredRoles": string_list(row, "preferredRoles"),
                "preferredLocations": string_list(row, "preferredLocations"),
                "jobAlertsEnabled": row.get::<bool, _>("jobAlertsEnabled"),
                "createdAt": date_json(row, "createdAt"),
                "professionalSkills": skills_by_talent.get(&talent_id).cloned().unwrap_or_default(),
            }),
        );
    }

    for user in users.iter_mut() {
        if let Some(id) = user.get("id").and_then(|v| v.as_str()) {
            if let Some(talent) = talent_by_user.get(id) {
                user["talentProfile"] = talent.clone();
            }
        }
    }
    Ok(())
}

fn user_detail_json(row: &sqlx::postgres::PgRow, include_phone: bool) -> Value {
    let mut obj = json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "name": row.get::<Option<String>, _>("name"),
        "role": row.get::<String, _>("role"),
        "isVerified": row.get::<bool, _>("isVerified"),
        "hasWorkerProfile": row.get::<bool, _>("hasWorkerProfile"),
        "profileImageUrl": row.get::<Option<String>, _>("profileImageUrl"),
        "approvalStatus": row.get::<String, _>("approvalStatus"),
    });
    if include_phone {
        obj["phoneNumber"] = json!(row.get::<String, _>("phoneNumber"));
    }
    obj
}
