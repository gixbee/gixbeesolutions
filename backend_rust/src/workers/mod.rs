use axum::{
    extract::{Path, Query, State},
    routing::{get, patch, post},
    Json, Router,
};
use chrono::{Datelike, Utc};
use rust_decimal::prelude::ToPrimitive;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use std::collections::HashSet;
use uuid::Uuid;

use crate::common::pg::{worker_profile_cols, WORKER_PROFILE_COLS};
use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_admin_page, AuthUser};
use crate::state::AppState;

mod job_verification;
mod strikes;

pub(crate) use job_verification::{refresh_job_presence, sync_job_restrictions, sync_pro_jobs};

const NEARBY_VERSION: &str = "nearby:counts:version";
const MAX_DISPATCH_RADIUS_KM: f64 = 50.0;
const DEFAULT_SERVICE_RADIUS_KM: f64 = 10.0;
const MAX_NEARBY_CANDIDATES: usize = 40;
const MAX_BROADCAST_FANOUT: usize = 15;
const SUSPENSION_STRIKE_THRESHOLD: i32 = 3;

// Shared by the directory, candidate lookup and final instant offer acceptance.
const ELIGIBLE_WORKER: &str = r#"w."isActive" AND w."verificationStatus" = 'VERIFIED'
    AND w."strikeCount" < $1 AND u."approvalStatus" = 'APPROVED'
    AND NOT user_access_blocked(w."userId", 'earn_hourly')"#;

#[derive(Clone, Copy)]
pub(crate) struct DispatchSkills<'a> {
    pub trade: &'a str,
    pub ids: &'a [Uuid],
}

impl<'a> From<&'a str> for DispatchSkills<'a> {
    fn from(trade: &'a str) -> Self {
        Self { trade, ids: &[] }
    }
}

// b is a booking or the requested trade/IDs before creation. Only the
// professional's entry for this trade can cover the full set of requested IDs.
pub(crate) fn matches_sub_skills(worker_id_sql: &'static str) -> String {
    format!(
        r#"(CASE
          WHEN b.skill = '' THEN true
          WHEN NOT worker_job_enabled({worker_id_sql},b.skill) THEN false
          WHEN EXISTS (SELECT FROM pro_registrations WHERE user_id={worker_id_sql}) THEN EXISTS (
            SELECT FROM worker_profiles wp
            JOIN talent_profiles tp ON tp."userId"=wp."userId"
            JOIN professional_skills ps ON ps."talentProfileId"=tp.id AND ps.name=b.skill
            WHERE wp."userId"={worker_id_sql}
              AND wp."verificationStatus"='VERIFIED' AND wp."isActive"
              AND b.skill=ANY(string_to_array(wp."activeSkills",','))
              AND ps.status='APPROVED' AND ps."subSkillIds" @> b."subSkillIds"
          )
          ELSE cardinality(b."subSkillIds") = 0 OR EXISTS (
            SELECT 1 FROM talent_profiles tp
            JOIN professional_skills ps ON ps."talentProfileId"=tp.id
            WHERE tp."userId"={worker_id_sql} AND ps.name=b.skill
              AND ps.status <> 'REJECTED' AND ps."subSkillIds" @> b."subSkillIds"
          )
        END)"#
    )
}

pub(crate) async fn require_instant_eligibility(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    uid: Uuid,
    request: DispatchSkills<'_>,
) -> AppResult<()> {
    // The booking transaction already holds the user row lock. Review
    // decisions lock users and profiles in the same order.
    let worker = sqlx::query(&format!(
        r#"SELECT w.skills,w."activeSkills" FROM worker_profiles w JOIN users u ON u.id=w."userId"
           CROSS JOIN (SELECT $3::text AS skill, $4::uuid[] AS "subSkillIds") b
           WHERE {ELIGIBLE_WORKER} AND w."userId"=$2 AND {}
           FOR UPDATE OF w"#,
        matches_sub_skills(r#"w."userId""#),
    ))
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .bind(uid)
    .bind(request.trade)
    .bind(request.ids)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(|| {
        AppError::Forbidden(
            "An approved, online professional with all requested skills is required.".into(),
        )
    })?;
    let trades = dispatchable_skills(
        &parse_skills(worker.get("skills")),
        &parse_skills(worker.get("activeSkills")),
    );
    if !request.trade.is_empty() && !trades.iter().any(|s| s.eq_ignore_ascii_case(request.trade)) {
        return Err(AppError::Forbidden(
            "This category is no longer active on the professional's profile.".into(),
        ));
    }
    Ok(())
}
pub const REBROADCAST_RADIUS_STRETCH: f64 = 1.3;

pub struct DispatchWorker {
    pub id: String,
    pub distance_km: f64,
    pub rating: f64,
    pub languages: Vec<String>,
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/", get(get_all))
        .route("/nearby", get(get_nearby))
        .route("/nearby-counts", get(get_nearby_counts))
        .route("/live-toggle", post(live_toggle))
        .route("/me/dashboard", get(get_my_dashboard))
        .route("/me", get(get_me))
        .route("/me/location", patch(update_location))
        .route("/me/languages", patch(set_languages))
        .route("/me/service-radius", patch(set_service_radius))
        .route("/me/active-skills", patch(set_active_skills))
        .route("/me/pay-period-fee", post(pay_period_fee))
        .route("/me/strikes", get(strikes::get_my_strikes))
        .route(
            "/me/strikes/{strike_id}/appeal",
            post(strikes::appeal_strike),
        )
        .route("/admin/strikes", get(strikes::list_strikes))
        .route(
            "/admin/strikes/{strike_id}/resolve",
            patch(strikes::resolve_strike),
        )
        .route("/admin/verification-queue", get(verification_queue))
        .route("/admin/{user_id}/verification", patch(set_verification))
        .route("/{id}/packages", get(get_packages))
        .route("/{id}", get(get_by_id))
}

fn parse_skills(raw: Option<String>) -> Vec<String> {
    raw.map(|s| {
        s.split(',')
            .map(|p| p.trim().to_string())
            .filter(|p| !p.is_empty())
            .collect()
    })
    .unwrap_or_default()
}

fn skills_to_db(skills: &[String]) -> String {
    skills.join(",")
}

/// Registered pro (not a ghost shell) and not strike-suspended.
fn profile_is_registered_pro(profile: &sqlx::postgres::PgRow) -> bool {
    let skills = parse_skills(
        profile
            .try_get::<Option<String>, _>("skills")
            .ok()
            .flatten(),
    );
    let verification = profile.get::<String, _>("verificationStatus");
    if skills.is_empty() && verification == "PENDING" {
        return false;
    }
    if skills.is_empty() {
        return false;
    }
    let strike_count = profile.try_get::<i32, _>("strikeCount").unwrap_or(0);
    strike_count < SUSPENSION_STRIKE_THRESHOLD
}

/// Same gates as going live (except live GPS in this request).
fn profile_can_go_online(profile: &sqlx::postgres::PgRow, credits: i32) -> bool {
    if !profile_is_registered_pro(profile) || profile.get::<&str, _>("offeredSkills").is_empty() {
        return false;
    }
    if profile.get::<String, _>("verificationStatus") != "VERIFIED"
        || !profile.get::<bool, _>("accountApproved")
    {
        return false;
    }
    let languages = parse_skills(
        profile
            .try_get::<Option<String>, _>("languages")
            .ok()
            .flatten(),
    );
    if languages.is_empty() {
        return false;
    }
    credits > 0
}

/// Show availability control: online workers can go offline; otherwise must pass go-live gates.
fn profile_show_availability_control(
    profile: &sqlx::postgres::PgRow,
    credits: i32,
    is_active: bool,
) -> bool {
    if is_active {
        return true;
    }
    profile_can_go_online(profile, credits)
}

fn ist_today() -> String {
    let now = Utc::now() + chrono::Duration::hours(5) + chrono::Duration::minutes(30);
    format!("{:04}-{:02}-{:02}", now.year(), now.month(), now.day())
}

async fn load_profile(state: &AppState, user_id: Uuid) -> AppResult<Option<sqlx::postgres::PgRow>> {
    sqlx::query(&format!(
        r#"SELECT {WORKER_PROFILE_COLS},
                  EXISTS (SELECT 1 FROM users WHERE id=$1 AND "approvalStatus"='APPROVED')
                    AS "accountApproved",
                  worker_offered_skills($1,skills,"activeSkills",
                    EXISTS (SELECT FROM pro_registrations WHERE user_id=$1)) AS "offeredSkills",
                  ARRAY(SELECT trim(trade) FROM unnest(string_to_array(skills,',')) s(trade)
                        WHERE NOT worker_job_enabled($1,trade)) AS "disabledSkills"
           FROM worker_profiles WHERE "userId" = $1"#
    ))
    .bind(user_id)
    .fetch_optional(&state.db)
    .await
    .map_err(Into::into)
}

async fn ensure_profile(state: &AppState, user_id: Uuid) -> AppResult<sqlx::postgres::PgRow> {
    if let Some(row) = load_profile(state, user_id).await? {
        return Ok(row);
    }

    // Lazy-create from talent professional skills (Earn Hourly path).
    let talent_skills = sqlx::query(
        r#"SELECT ps.name
           FROM professional_skills ps
           JOIN talent_profiles tp ON tp.id = ps."talentProfileId"
           WHERE tp."userId" = $1"#,
    )
    .bind(user_id)
    .fetch_all(&state.db)
    .await?;

    if talent_skills.is_empty() {
        return Err(AppError::NotFound("Worker profile not found".into()));
    }

    let skills: Vec<String> = talent_skills
        .iter()
        .filter_map(|r| r.try_get::<String, _>("name").ok())
        .collect();
    let id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO worker_profiles (id, "userId", skills, "activeSkills", "hourlyRate", "verificationStatus", "isActive")
           VALUES ($1, $2, $3, $3, 0, 'PENDING', false)"#,
    )
    .bind(id)
    .bind(user_id)
    .bind(skills_to_db(&skills))
    .execute(&state.db)
    .await?;
    sqlx::query(r#"UPDATE users SET "hasWorkerProfile" = true WHERE id = $1"#)
        .bind(user_id)
        .execute(&state.db)
        .await?;
    load_profile(state, user_id)
        .await?
        .ok_or_else(|| AppError::NotFound("Worker profile not found".into()))
}

async fn job_credits(state: &AppState, user_id: Uuid) -> AppResult<i32> {
    Ok(
        sqlx::query_scalar::<_, i32>(r#"SELECT balance FROM job_credits WHERE "userId" = $1"#)
            .bind(user_id)
            .fetch_optional(&state.db)
            .await?
            .unwrap_or(0),
    )
}

// Fetch rates in the directory query, then apply the same visibility list as
// the service names so inactive and restricted jobs don't leak through prices.
const APPROVED_RATES: &str = r#"COALESCE((
    SELECT jsonb_object_agg(ps.name, ps."hourlyRate")
    FROM professional_skills ps
    JOIN talent_profiles tp ON tp.id=ps."talentProfileId"
    WHERE tp."userId"=w."userId" AND ps.status='APPROVED'
), '{}'::jsonb) AS "hourlyRates""#;

async fn get_all(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT w.id, w."userId", {APPROVED_RATES},
                  worker_offered_skills(w."userId",w.skills,w."activeSkills",pr.user_id IS NOT NULL) AS "visibleSkills",
                  w."hourlyRate", w."isActive", w.rating, w."completedJobs",
                  w."reviewCount", w.bio, w.title, COALESCE(pr.full_name,u.name) AS name,
                  COALESCE(pr.photo_url,u."profileImageUrl") AS "profileImageUrl"
           FROM worker_profiles w
           JOIN users u ON u.id = w."userId"
           LEFT JOIN pro_registrations pr ON pr.user_id=w."userId"
           WHERE {ELIGIBLE_WORKER} AND w."userId" <> $2"#,
    ))
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(worker_list_json).collect()))
}

#[derive(Deserialize)]
struct NearbyQuery {
    skill: String,
    lat: String,
    lng: String,
    subSkillIds: Option<String>,
}

fn parse_coords(lat: &str, lng: &str) -> AppResult<(f64, f64)> {
    let lat = lat
        .parse::<f64>()
        .map_err(|_| AppError::BadRequest("lat must be a number".into()))?;
    let lng = lng
        .parse::<f64>()
        .map_err(|_| AppError::BadRequest("lng must be a number".into()))?;
    if !lat.is_finite() || !lng.is_finite() {
        return Err(AppError::BadRequest("lat and lng are required".into()));
    }
    Ok((lat, lng))
}

fn haversine_km(lat1: f64, lng1: f64, lat2: f64, lng2: f64) -> f64 {
    let r = 6371.0;
    let d_lat = (lat2 - lat1).to_radians();
    let d_lng = (lng2 - lng1).to_radians();
    let a = (d_lat / 2.0).sin().powi(2)
        + lat1.to_radians().cos() * lat2.to_radians().cos() * (d_lng / 2.0).sin().powi(2);
    let c = 2.0 * a.sqrt().atan2((1.0 - a).sqrt());
    r * c
}

pub(crate) fn dispatch_distance_km(
    site: (f64, f64),
    worker: (f64, f64),
    radius: Option<i32>,
    stretch: f64,
) -> Option<f64> {
    if worker.0.abs() > 90.0 || worker.1.abs() > 180.0 {
        return None;
    }
    let distance = haversine_km(site.0, site.1, worker.0, worker.1);
    let limit = radius.map(f64::from).unwrap_or(DEFAULT_SERVICE_RADIUS_KM) * stretch.max(1.0);
    (distance <= limit.min(MAX_DISPATCH_RADIUS_KM)).then_some(distance)
}

fn decimal_f64(d: rust_decimal::Decimal) -> f64 {
    d.to_f64().unwrap_or(0.0)
}

fn dispatchable_skills(all_skills: &[String], active_skills: &[String]) -> Vec<String> {
    let active = active_skills
        .iter()
        .filter(|s| all_skills.iter().any(|a| a.eq_ignore_ascii_case(s)))
        .cloned()
        .collect::<Vec<_>>();
    if active.is_empty() {
        all_skills.to_vec()
    } else {
        active
    }
}

struct LiveWorker {
    candidate: DispatchWorker,
    skills: Vec<String>,
}

// Ask for local IDs first. An empty radius on a healthy index is final.
// For a missing GEO index only, use an indexed bounding box and still
// require a fresh Redis heartbeat and exact distance below.
async fn nearby_ids(state: &AppState, lat: f64, lng: f64) -> AppResult<Vec<Uuid>> {
    if let Some(ids) = state
        .redis
        .search_nearby_worker_ids(lat, lng, MAX_DISPATCH_RADIUS_KM)
        .await?
    {
        return Ok(ids
            .iter()
            .filter_map(|id| Uuid::parse_str(id).ok())
            .collect());
    }
    let lat_span = MAX_DISPATCH_RADIUS_KM / 110.0;
    let edge_lat = (lat.abs() + lat_span).min(90.0);
    let lng_span = (lat_span / edge_lat.to_radians().cos()).min(180.0);
    let rows = sqlx::query_scalar(
        r#"SELECT "userId" FROM worker_profiles WHERE "isActive"
           AND "lastLat" BETWEEN $1::float8::numeric AND $2::float8::numeric
           AND ("lastLng" BETWEEN $3::float8::numeric AND $4::float8::numeric
                OR "lastLng" <= $4::float8::numeric - 360
                OR "lastLng" >= $3::float8::numeric + 360)"#,
    )
    .bind(lat - lat_span)
    .bind(lat + lat_span)
    .bind(lng - lng_span)
    .bind(lng + lng_span)
    .fetch_all(&state.db)
    .await?;
    Ok(rows)
}

async fn live_workers(
    state: &AppState,
    lat: f64,
    lng: f64,
    radius_stretch: f64,
    request: Option<(&str, DispatchSkills<'_>)>,
) -> AppResult<Vec<LiveWorker>> {
    let mut uuids = nearby_ids(state, lat, lng).await?;
    if uuids.is_empty() {
        return Ok(vec![]);
    }

    if let Some((requester_id, skill)) = request {
        let rejected: HashSet<String> = state
            .redis
            .get_rejected_workers_for_job(requester_id, skill.trade)
            .await?
            .into_iter()
            .collect();
        uuids.retain(|id| {
            let id = id.to_string();
            id != requester_id && !rejected.contains(&id)
        });
        if uuids.is_empty() {
            return Ok(vec![]);
        }
    }

    let requested = request
        .map(|(_, skills)| skills)
        .unwrap_or_else(|| "".into());
    let rows = sqlx::query(&format!(
        r#"SELECT w."userId", w.skills, worker_offered_skills(w."userId",w.skills,w."activeSkills",
                  EXISTS (SELECT FROM pro_registrations WHERE user_id=w."userId")) AS offered, w.languages, w.rating,
                  w."serviceRadiusKm"
           FROM worker_profiles w
           JOIN users u ON u.id = w."userId"
           CROSS JOIN (SELECT $3::text AS skill, $4::uuid[] AS "subSkillIds") b
           WHERE {ELIGIBLE_WORKER} AND w."userId" = ANY($2) AND {}"#,
        matches_sub_skills(r#"w."userId""#),
    ))
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .bind(&uuids)
    .bind(requested.trade)
    .bind(requested.ids)
    .fetch_all(&state.db)
    .await?;
    // Both clients select the same trade labels. Re-read active skills here
    // so stale or missing skill indexes cannot offer disabled services.
    let rows: Vec<_> = rows
        .into_iter()
        .filter_map(|row| {
            let all = parse_skills(row.get("skills"));
            let mut skills = parse_skills(row.get("offered"));
            skills.retain(|s| all.iter().any(|a| a.eq_ignore_ascii_case(s)));
            if skills.is_empty()
                || request.is_some_and(|(_, skill)| {
                    !skills.iter().any(|s| s.eq_ignore_ascii_case(skill.trade))
                })
            {
                return None;
            }
            Some((row, skills))
        })
        .collect();
    if rows.is_empty() {
        return Ok(vec![]);
    }

    // Bound Redis fan-out: one MGET for status + one MGET for locations.
    const REDIS_BATCH: usize = 64;
    let matched_ids: Vec<Uuid> = rows.iter().map(|(r, _)| r.get("userId")).collect();
    let worker_ids: Vec<String> = matched_ids.iter().map(Uuid::to_string).collect();
    let mut status_by_id = std::collections::HashMap::new();
    let mut location_by_id = std::collections::HashMap::new();
    for chunk in worker_ids.chunks(REDIS_BATCH) {
        let statuses = state.redis.mget_worker_statuses(chunk).await?;
        status_by_id.extend(statuses);
        let locs = state.redis.mget_worker_locations(chunk).await?;
        location_by_id.extend(locs);
    }
    let busy_db = busy_operator_ids(state, &matched_ids).await?;

    let mut in_radius = Vec::new();
    for (row, skills) in rows {
        let worker_uuid = row.get::<Uuid, _>("userId");
        let worker_id = worker_uuid.to_string();
        if busy_db.contains(&worker_uuid) {
            continue;
        }
        if status_by_id.get(&worker_id).map(String::as_str) != Some("available") {
            continue;
        }
        let Some(coords) = location_by_id.get(&worker_id).copied() else {
            continue;
        };
        let Some(distance) = dispatch_distance_km(
            (lat, lng),
            coords,
            row.try_get("serviceRadiusKm").ok(),
            radius_stretch,
        ) else {
            continue;
        };
        let rating = row
            .try_get::<rust_decimal::Decimal, _>("rating")
            .ok()
            .map(decimal_f64)
            .unwrap_or(0.0);
        let languages = parse_skills(row.try_get::<Option<String>, _>("languages").ok().flatten());
        in_radius.push(LiveWorker {
            skills,
            candidate: DispatchWorker {
                id: worker_id,
                distance_km: (distance * 10.0).round() / 10.0,
                rating,
                languages,
            },
        });
    }
    Ok(in_radius)
}

async fn load_nearby_for_dispatch(
    state: &AppState,
    requester_id: &str,
    mut skill: DispatchSkills<'_>,
    lat: f64,
    lng: f64,
    radius_stretch: f64,
) -> AppResult<Vec<DispatchWorker>> {
    skill.trade = skill.trade.trim();
    if skill.trade.is_empty() {
        return Ok(vec![]);
    }
    let mut in_radius: Vec<_> =
        live_workers(state, lat, lng, radius_stretch, Some((requester_id, skill)))
            .await?
            .into_iter()
            .map(|w| w.candidate)
            .collect();
    in_radius.sort_by(|a, b| {
        let dist = a
            .distance_km
            .partial_cmp(&b.distance_km)
            .unwrap_or(std::cmp::Ordering::Equal);
        if dist != std::cmp::Ordering::Equal {
            return dist;
        }
        b.rating
            .partial_cmp(&a.rating)
            .unwrap_or(std::cmp::Ordering::Equal)
    });

    Ok(in_radius)
}

pub(crate) fn language_match(languages: &[String], preferred: &[String]) -> bool {
    preferred.is_empty()
        || languages.is_empty()
        || languages.iter().any(|lang| {
            let name = lang.to_lowercase();
            preferred.iter().any(|wanted| wanted.to_lowercase() == name)
        })
}

pub fn select_broadcast_targets(
    nearby: Vec<DispatchWorker>,
    preferred_languages: &[String],
) -> Vec<String> {
    let mut eligible: Vec<DispatchWorker> = nearby
        .into_iter()
        .filter(|w| language_match(&w.languages, preferred_languages))
        .collect();

    eligible.sort_by(|a, b| {
        let dist = a
            .distance_km
            .partial_cmp(&b.distance_km)
            .unwrap_or(std::cmp::Ordering::Equal);
        if dist != std::cmp::Ordering::Equal {
            return dist;
        }
        b.rating
            .partial_cmp(&a.rating)
            .unwrap_or(std::cmp::Ordering::Equal)
    });

    eligible
        .into_iter()
        .take(MAX_BROADCAST_FANOUT)
        .map(|w| w.id)
        .collect()
}

pub(crate) async fn find_broadcast_target_ids<'a>(
    state: &AppState,
    requester_id: &str,
    skill: impl Into<DispatchSkills<'a>>,
    lat: f64,
    lng: f64,
    preferred_languages: &[String],
    radius_stretch: f64,
) -> AppResult<Vec<String>> {
    let nearby =
        find_nearby_for_dispatch(state, requester_id, skill.into(), lat, lng, radius_stretch)
            .await?;
    Ok(select_broadcast_targets(nearby, preferred_languages))
}

async fn find_nearby_for_dispatch(
    state: &AppState,
    requester_id: &str,
    skill: DispatchSkills<'_>,
    lat: f64,
    lng: f64,
    radius_stretch: f64,
) -> AppResult<Vec<DispatchWorker>> {
    let mut nearby =
        all_nearby_workers(state, requester_id, skill, lat, lng, radius_stretch).await?;
    nearby.truncate(MAX_NEARBY_CANDIDATES);
    Ok(nearby)
}

// Operations can look beyond the automatic fan-out without relaxing any
// of the availability, trade, skill or proximity requirements.
pub(crate) async fn all_nearby_workers(
    state: &AppState,
    requester_id: &str,
    skill: DispatchSkills<'_>,
    lat: f64,
    lng: f64,
    radius_stretch: f64,
) -> AppResult<Vec<DispatchWorker>> {
    let result = tokio::time::timeout(
        std::time::Duration::from_secs(3),
        load_nearby_for_dispatch(state, requester_id, skill, lat, lng, radius_stretch),
    )
    .await;
    match result {
        Ok(Err(AppError::Anyhow(error))) => {
            tracing::warn!(%error, "Worker presence lookup unavailable");
        }
        Err(_) => tracing::warn!("Worker presence lookup timed out"),
        Ok(result) => return result,
    }
    Err(AppError::ServiceUnavailable(
        "Live worker matching is temporarily unavailable. Please try again shortly.".into(),
    ))
}

async fn get_nearby(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<NearbyQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let (lat, lng) = parse_coords(&q.lat, &q.lng)?;
    let skill = q.skill.trim();
    if skill.is_empty() {
        return Err(AppError::BadRequest("skill is required".into()));
    }

    let ids = match q.subSkillIds {
        None => Vec::new(),
        Some(csv) => {
            let ids = csv
                .split(',')
                .map(|id| Uuid::parse_str(id.trim()))
                .collect::<Result<Vec<_>, _>>()
                .map_err(|_| {
                    AppError::BadRequest("Expected comma-separated sub-skill IDs.".into())
                })?;
            crate::master_entries::validate_sub_skills(&state.db, skill, &ids).await?;
            ids
        }
    };
    let requested = DispatchSkills {
        trade: skill,
        ids: &ids,
    };
    let candidates =
        find_nearby_for_dispatch(&state, &user.user_id, requested, lat, lng, 1.0).await?;
    if candidates.is_empty() {
        return Ok(Json(vec![]));
    }

    let ids: Vec<Uuid> = candidates
        .iter()
        .filter_map(|w| Uuid::parse_str(&w.id).ok())
        .collect();
    let rows = sqlx::query(&format!(
        r#"SELECT w."userId", {APPROVED_RATES},
                  worker_offered_skills(w."userId",w.skills,w."activeSkills",pr.user_id IS NOT NULL) AS "visibleSkills",
                  COALESCE((
                    SELECT ps."hourlyRate"::numeric FROM professional_skills ps
                    JOIN talent_profiles tp ON tp.id=ps."talentProfileId"
                    WHERE tp."userId"=w."userId" AND ps.name=$3 AND (ps.status='APPROVED' OR (pr.user_id IS NULL AND ps.status <> 'REJECTED'))
                    ORDER BY ps."updatedAt" DESC LIMIT 1
                  ), w."hourlyRate") AS "hourlyRate", w."isActive", w.rating, w."completedJobs",
                  w."reviewCount", w.bio, w.title, COALESCE(pr.full_name,u.name) AS name,
                  COALESCE(pr.photo_url,u."profileImageUrl") AS "profileImageUrl"
           FROM worker_profiles w
           JOIN users u ON u.id = w."userId"
           LEFT JOIN pro_registrations pr ON pr.user_id=w."userId"
           WHERE {ELIGIBLE_WORKER} AND w."userId" = ANY($2)
             AND worker_job_enabled(w."userId",$3)
             AND (pr.user_id IS NULL OR $3=ANY(string_to_array(w."activeSkills",',')))"#,
    ))
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .bind(&ids)
    .bind(skill)
    .fetch_all(&state.db)
    .await?;

    let distance_by_id: std::collections::HashMap<String, f64> = candidates
        .iter()
        .map(|w| (w.id.clone(), w.distance_km))
        .collect();

    let nearby_ids: Vec<String> = rows
        .iter()
        .map(|r| r.get::<Uuid, _>("userId").to_string())
        .collect();
    let status_by_id = state.redis.mget_worker_statuses(&nearby_ids).await?;
    let mut result = Vec::new();
    for row in &rows {
        let worker_id = row.get::<Uuid, _>("userId").to_string();
        let distance = distance_by_id.get(&worker_id).copied().unwrap_or(0.0);
        let Some(status) = status_by_id.get(&worker_id) else {
            continue;
        };
        if status != "available" {
            continue;
        }
        result.push(worker_nearby_json(row, distance, status));
    }

    result.sort_by(|a, b| {
        let da = a.get("distance_km").and_then(|v| v.as_f64()).unwrap_or(0.0);
        let db = b.get("distance_km").and_then(|v| v.as_f64()).unwrap_or(0.0);
        if da != db {
            return da.partial_cmp(&db).unwrap_or(std::cmp::Ordering::Equal);
        }
        let ra = a.get("rating").and_then(|v| v.as_f64()).unwrap_or(0.0);
        let rb = b.get("rating").and_then(|v| v.as_f64()).unwrap_or(0.0);
        rb.partial_cmp(&ra).unwrap_or(std::cmp::Ordering::Equal)
    });

    Ok(Json(result))
}

#[derive(Deserialize)]
struct CountsQuery {
    lat: String,
    lng: String,
}

async fn get_nearby_counts(
    State(state): State<AppState>,
    _user: AuthUser,
    Query(q): Query<CountsQuery>,
) -> AppResult<Json<Value>> {
    let (lat, lng) = parse_coords(&q.lat, &q.lng)?;
    let version = state.redis.get(NEARBY_VERSION).await?.unwrap_or_default();
    let cache_key = format!("nearby:counts:v3:{version}:{lat:.2}:{lng:.2}");
    if let Some(cached) = state.redis.get(&cache_key).await? {
        if let Ok(v) = serde_json::from_str::<Value>(&cached) {
            return Ok(Json(v));
        }
    }

    let trade_rows = sqlx::query(
        r#"SELECT label FROM master_entries
           WHERE type::text = 'PRO_TRADE' AND "isActive" = true
           ORDER BY "createdAt" DESC LIMIT 2000"#,
    )
    .fetch_all(&state.db)
    .await?;

    let labels: Vec<String> = trade_rows
        .iter()
        .filter_map(|r| r.try_get::<String, _>("label").ok())
        .filter(|l| !l.is_empty())
        .collect();
    if labels.is_empty() {
        return Ok(Json(json!({})));
    }

    let mut by_skill = std::collections::HashMap::new();
    for worker in live_workers(&state, lat, lng, 1.0, None).await? {
        for skill in worker
            .skills
            .iter()
            .map(|s| s.to_lowercase())
            .collect::<HashSet<_>>()
        {
            *by_skill.entry(skill).or_insert(0usize) += 1;
        }
    }
    let mut counts = serde_json::Map::new();
    for label in labels {
        let count = by_skill.get(&label.to_lowercase()).copied().unwrap_or(0);
        counts.insert(label, json!(count));
    }

    let payload = Value::Object(counts);
    let _ = state.redis.set(&cache_key, &payload.to_string(), 45).await;
    Ok(Json(payload))
}

async fn get_my_dashboard(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let profile = ensure_profile(&state, uid).await?;
    let credits = job_credits(&state, uid).await?;

    let skills = parse_skills(
        profile
            .try_get::<Option<String>, _>("skills")
            .ok()
            .flatten(),
    );
    let active_skills = parse_skills(profile.get("offeredSkills"));
    let is_active = profile.get::<bool, _>("isActive");
    let verification = profile.get::<String, _>("verificationStatus");
    let rating = profile
        .try_get::<rust_decimal::Decimal, _>("rating")
        .ok()
        .unwrap_or_default();
    let service_radius = profile.get::<i32, _>("serviceRadiusKm");
    let jobs_since_payment = profile.get::<i32, _>("jobsSincePayment");

    // Keep review notes on the authenticated dashboard. Legacy workers have
    // no application record and retain the old skills/activeSkills contract.
    let service_jobs = sqlx::query_scalar::<_, Value>(
        r#"SELECT coalesce(jsonb_agg(jsonb_build_object(
                'id',ps.id,'name',ps.name,'hourlyRate',ps."hourlyRate",
                'icon',(SELECT m.icon FROM master_entries m
                        WHERE m.type='PRO_TRADE' AND m.label=ps.name AND m."isActive" LIMIT 1),
                'status',ps.status,'reviewNote',ps.review_note,
                'enabled',worker_job_enabled($1,ps.name),
                'active',ps.status='APPROVED' AND ps.name=ANY($2::text[]) AND worker_job_enabled($1,ps.name)
              ) ORDER BY ps."createdAt",ps.name) FILTER(WHERE ps.id IS NOT NULL),'[]'::jsonb)
           FROM pro_registrations pr JOIN talent_profiles t ON t."userId"=pr.user_id
           LEFT JOIN professional_skills ps ON ps."talentProfileId"=t.id
           WHERE pr.user_id=$1 GROUP BY pr.user_id"#,
    )
    .bind(uid)
    .bind(&active_skills)
    .fetch_optional(&state.db)
    .await?;

    let completed = sqlx::query(
        r#"SELECT b.id, b.skill, b.amount, b."totalAmount", b."updatedAt", u.name AS "customerName"
           FROM bookings b
           LEFT JOIN users u ON u.id = b."customerId"
           WHERE b."operatorId" = $1 AND b.status::text = 'COMPLETED'
           ORDER BY b."updatedAt" DESC LIMIT 200"#,
    )
    .bind(uid)
    .fetch_all(&state.db)
    .await?;

    let mut total = 0.0;
    let mut today = 0.0;
    let mut this_week = 0.0;
    let start_of_day = ist_start_of_day();
    let start_of_week = start_of_day - chrono::Duration::days(6);

    let recent: Vec<Value> = completed
        .iter()
        .map(|r| {
            let amt = r
                .try_get::<Option<rust_decimal::Decimal>, _>("totalAmount")
                .ok()
                .flatten()
                .or_else(|| r.try_get::<Option<rust_decimal::Decimal>, _>("amount").ok().flatten())
                .map(|d| d.to_string().parse::<f64>().unwrap_or(0.0))
                .unwrap_or(0.0);
            let done_at = r
                .try_get::<chrono::DateTime<Utc>, _>("updatedAt")
                .ok()
                .unwrap_or_else(Utc::now);
            total += amt;
            if done_at >= start_of_day {
                today += amt;
            }
            if done_at >= start_of_week {
                this_week += amt;
            }
            json!({
                "id": r.get::<Uuid, _>("id").to_string(),
                "skill": r.try_get::<Option<String>, _>("skill").ok().flatten().unwrap_or_else(|| "Service".into()),
                "amount": amt,
                "customerName": r.try_get::<Option<String>, _>("customerName").ok().flatten().unwrap_or_else(|| "Customer".into()),
                "completedAt": done_at,
            })
        })
        .take(10)
        .collect();

    let strike_count = profile.try_get::<i32, _>("strikeCount").unwrap_or(0);
    let suspended = strike_count >= SUSPENSION_STRIKE_THRESHOLD;
    let can_accept_instant = profile_show_availability_control(&profile, credits, is_active);

    Ok(Json(json!({
        "skills": skills,
        "activeSkills": active_skills,
        "disabledSkills": profile.get::<Vec<String>, _>("disabledSkills"),
        "serviceJobs": service_jobs,
        "isActive": is_active,
        "accountApproved": profile.get::<bool, _>("accountApproved"),
        "verificationStatus": verification,
        "rating": rating,
        "serviceRadiusKm": service_radius,
        "languages": parse_skills(profile.try_get::<Option<String>, _>("languages").ok().flatten()),
        "jobCredits": credits,
        "strikeCount": strike_count,
        "suspended": suspended,
        "canAcceptInstantJobs": can_accept_instant,
        "feeModel": {
            "enabled": false,
            "jobsIncluded": 0,
            "jobsUsed": jobs_since_payment,
            "fee": 0,
            "paymentDue": false,
        },
        "earnings": {
            "total": (total * 100.0).round() / 100.0,
            "today": (today * 100.0).round() / 100.0,
            "thisWeek": (this_week * 100.0).round() / 100.0,
            "jobsCompleted": completed.len(),
            "recent": recent,
        },
    })))
}

fn ist_start_of_day() -> chrono::DateTime<Utc> {
    let now_ist = Utc::now() + chrono::Duration::hours(5) + chrono::Duration::minutes(30);
    let y = now_ist.year();
    let m = now_ist.month();
    let d = now_ist.day();
    chrono::DateTime::parse_from_rfc3339(&format!("{:04}-{:02}-{:02}T00:00:00+05:30", y, m, d))
        .map(|dt| dt.with_timezone(&Utc))
        .unwrap_or_else(|_| Utc::now())
}

async fn get_me(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let row = load_profile(&state, uid).await?;
    if let Some(r) = row {
        Ok(Json(my_profile_json(&r)))
    } else {
        Ok(Json(json!({ "registered": false })))
    }
}

#[derive(Deserialize)]
struct LiveToggleBody {
    lat: Option<f64>,
    lng: Option<f64>,
    active: Option<bool>,
}

async fn live_toggle(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<LiveToggleBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let profile = ensure_profile(&state, uid).await?;
    let current = profile.get::<bool, _>("isActive");
    let target = body.active.unwrap_or(!current);

    if target == current {
        return Ok(Json(json!({
            "isActive": current,
            "message": if current {
                "You are now LIVE on the map and accepting jobs."
            } else {
                "You are now OFFLINE. Customers cannot dispatch you instantly."
            },
        })));
    }

    if target {
        let credits = job_credits(&state, uid).await?;
        if !profile_can_go_online(&profile, credits) {
            let strike_count = profile.try_get::<i32, _>("strikeCount").unwrap_or(0);
            if strike_count >= SUSPENSION_STRIKE_THRESHOLD {
                return Err(AppError::BadRequest(
                    "Your account is suspended after repeated job violations. Open Profile → Strikes to see the reasons and file an appeal — our team reviews every appeal.".into(),
                ));
            }
            if !profile_is_registered_pro(&profile) {
                return Err(AppError::BadRequest(
                    "Complete your pro registration before going online for instant jobs.".into(),
                ));
            }
            let verification = profile.get::<String, _>("verificationStatus");
            if verification != "VERIFIED" {
                return Err(AppError::BadRequest(
                    "Your profile is not verified yet. Please complete the verification process to go live.".into(),
                ));
            }
            if !profile.get::<bool, _>("accountApproved") {
                return Err(AppError::Forbidden(
                    "Your account needs approval before going live. Please contact support.".into(),
                ));
            }
            if profile.get::<&str, _>("offeredSkills").is_empty() {
                let disabled = profile.get::<Vec<String>, _>("disabledSkills");
                if !disabled.is_empty()
                    && disabled.len() == parse_skills(profile.get("skills")).len()
                {
                    return Err(AppError::BadRequest(
                        "All approved services are temporarily disabled by Gixbee.".into(),
                    ));
                }
                return Err(AppError::BadRequest(
                    "Activate at least one enabled, approved service before going live.".into(),
                ));
            }
            let languages = parse_skills(
                profile
                    .try_get::<Option<String>, _>("languages")
                    .ok()
                    .flatten(),
            );
            if languages.is_empty() {
                return Err(AppError::BadRequest(
                    "Select at least one language you speak before going live.".into(),
                ));
            }
            return Err(AppError::BadRequest(
                "You need job credits to go live and accept new bookings. Please buy a job pack to continue.".into(),
            ));
        }
        let has_coords = body.lat.is_some() && body.lng.is_some()
            || (profile
                .try_get::<Option<rust_decimal::Decimal>, _>("lastLat")
                .ok()
                .flatten()
                .is_some()
                && profile
                    .try_get::<Option<rust_decimal::Decimal>, _>("lastLng")
                    .ok()
                    .flatten()
                    .is_some());
        if !has_coords {
            return Err(AppError::BadRequest(
                "Location is required to go live — customers are matched to pros by live GPS. Enable location and try again.".into(),
            ));
        }
    }

    let today = ist_today();
    let toggle_date = profile
        .try_get::<Option<chrono::NaiveDate>, _>("goLiveToggleDate")
        .ok()
        .flatten()
        .map(|d| d.to_string());
    let mut count = profile.get::<i32, _>("goLiveToggleCountToday");
    if toggle_date.as_deref() != Some(&today) {
        count = 0;
    }
    if target {
        count += 1;
    }

    // Serialize the last eligibility check with admin restrictions, review
    // decisions and changes to the professional's service selection.
    let mut tx = state.db.begin().await?;
    sqlx::query("SELECT id FROM users WHERE id=$1 FOR NO KEY UPDATE")
        .bind(uid)
        .fetch_one(&mut *tx)
        .await?;
    let changed = sqlx::query_scalar::<_, String>(
        r#"UPDATE worker_profiles
           SET "isActive" = $1,
               "lastLat" = COALESCE($2, "lastLat"),
               "lastLng" = COALESCE($3, "lastLng"),
               "goLiveToggleDate" = $4::date,
               "goLiveToggleCountToday" = $5
           WHERE "userId" = $6 AND (NOT $1 OR (
               "verificationStatus"='VERIFIED' AND "strikeCount" < $7
               AND CASE WHEN EXISTS(SELECT FROM pro_registrations WHERE user_id=$6)
                   THEN EXISTS (
                       SELECT FROM earn_hourly_jobs j WHERE j.user_id=$6 AND j.status='APPROVED'
                         AND worker_job_enabled($6,j.name)
                         AND j.name=ANY(string_to_array(worker_profiles."activeSkills",',')))
                   ELSE worker_offered_skills($6,skills,"activeSkills",false)<>'' END
               AND EXISTS (SELECT 1 FROM users WHERE id=$6 AND "approvalStatus"='APPROVED')
           )) RETURNING worker_offered_skills($6,skills,"activeSkills",
                         EXISTS(SELECT FROM pro_registrations WHERE user_id=$6))"#,
    )
    .bind(target)
    .bind(body.lat)
    .bind(body.lng)
    .bind(&today)
    .bind(count)
    .bind(uid)
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .fetch_optional(&mut *tx)
    .await?;
    if changed.is_none() {
        return Err(AppError::Conflict(
            "Your worker status has changed. Refresh before going online.".into(),
        ));
    }

    tx.commit().await?;

    if target {
        let dispatch_skills = parse_skills(changed);
        sync_worker_availability(&state, &user.user_id).await;
        if let (Some(lat), Some(lng)) = (body.lat, body.lng) {
            let _ = state
                .redis
                .update_worker_location(&user.user_id, lat, lng)
                .await;
        }
        let _ = state
            .redis
            .index_worker_skills(&user.user_id, &dispatch_skills)
            .await;
    } else {
        let all_skills = parse_skills(profile.get("skills"));
        let _ = state
            .redis
            .clear_worker_live_state(&user.user_id, &all_skills)
            .await;
    }

    Ok(Json(json!({
        "isActive": target,
        "message": if target {
            "You are now LIVE on the map and accepting jobs."
        } else {
            "You are now OFFLINE. Customers cannot dispatch you instantly."
        },
    })))
}

async fn set_languages(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let langs: Vec<String> = body
        .get("languages")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|s| s.as_str().map(|v| v.trim().to_string()))
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default();
    let profile = ensure_profile(&state, uid).await?;
    let is_active = profile.get::<bool, _>("isActive");
    if langs.is_empty() && is_active {
        return Err(AppError::BadRequest(
            "Select at least one language you speak, or go offline first.".into(),
        ));
    }
    sqlx::query(r#"UPDATE worker_profiles SET languages = $1 WHERE "userId" = $2"#)
        .bind(skills_to_db(&langs))
        .bind(uid)
        .execute(&state.db)
        .await?;
    Ok(Json(json!({ "message": "Updated" })))
}

#[derive(Deserialize)]
struct RadiusBody {
    serviceRadiusKm: f64,
}

async fn set_service_radius(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<RadiusBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let radius = body.serviceRadiusKm.clamp(1.0, 50.0) as i32;
    sqlx::query(r#"UPDATE worker_profiles SET "serviceRadiusKm" = $1 WHERE "userId" = $2"#)
        .bind(radius)
        .bind(uid)
        .execute(&state.db)
        .await?;
    Ok(Json(json!({ "serviceRadiusKm": radius })))
}

async fn set_active_skills(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let requested: Vec<String> = serde_json::from_value(body["skills"].clone())
        .map_err(|_| AppError::BadRequest("Provide a list of services.".into()))?;
    ensure_profile(&state, uid).await?;
    let mut tx = state.db.begin().await?;
    sqlx::query("SELECT id FROM users WHERE id=$1 FOR NO KEY UPDATE")
        .bind(uid)
        .fetch_one(&mut *tx)
        .await?;
    let row = sqlx::query(
        r#"SELECT skills,"activeSkills",EXISTS(SELECT FROM pro_registrations WHERE user_id=$1) AS registered,
                  ARRAY(SELECT trim(name) FROM unnest(string_to_array(skills,',')) s(name)
                        WHERE NOT worker_job_enabled($1,name)) AS disabled
           FROM worker_profiles WHERE "userId"=$1 FOR UPDATE"#,
    )
    .bind(uid)
    .fetch_one(&mut *tx)
    .await?;
    let registered: bool = row.get("registered");
    let previous: Option<String> = row.get("skills");
    let disabled: Vec<String> = row.get("disabled");
    let allowed = if registered {
        sqlx::query_scalar::<_,String>("SELECT name FROM earn_hourly_jobs WHERE user_id=$1 AND status='APPROVED' ORDER BY name")
            .bind(uid).fetch_all(&mut *tx).await?
    } else {
        parse_skills(previous.clone())
    };
    let mut active = Vec::new();
    for name in requested {
        if disabled.contains(&name) {
            return Err(AppError::BadRequest(
                "This service has been temporarily disabled by Gixbee. You will be notified once it is re-enabled.".into(),
            ));
        }
        if !allowed.contains(&name) {
            if registered {
                return Err(AppError::BadRequest(
                    "Only approved services can be activated.".into(),
                ));
            }
        } else if !active.contains(&name) {
            active.push(name);
        }
    }
    // The app can only change available services. Retain any prior selection
    // for a restricted trade, so lifting a restriction restores that choice.
    let mut saved = active;
    if !disabled.is_empty() && (registered || !saved.is_empty()) {
        let selected = parse_skills(row.get("activeSkills"));
        saved.extend(
            disabled
                .into_iter()
                .filter(|name| (!registered && selected.is_empty()) || selected.contains(name)),
        );
    }
    let (live, offered) = sqlx::query_as::<_, (bool, String)>(
        r#"UPDATE worker_profiles SET "activeSkills"=$1,
           "isActive"="isActive" AND worker_offered_skills($2,skills,$1,$3)<>'', "updatedAt"=NOW()
           WHERE "userId"=$2 RETURNING "isActive",worker_offered_skills($2,skills,"activeSkills",$3)"#,
    )
    .bind(skills_to_db(&saved))
    .bind(uid)
    .bind(registered)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    refresh_job_presence(&state, uid, previous).await;
    Ok(Json(
        json!({ "skills": allowed, "activeSkills": parse_skills(Some(offered)), "isActive": live }),
    ))
}

async fn pay_period_fee(State(_state): State<AppState>, _user: AuthUser) -> AppResult<Json<Value>> {
    Ok(Json(
        json!({ "message": "Use Razorpay period-fee checkout" }),
    ))
}

async fn get_packages(
    State(_state): State<AppState>,
    _user: AuthUser,
    Path(_id): Path<String>,
) -> AppResult<Json<Vec<Value>>> {
    Ok(Json(vec![]))
}

#[derive(Deserialize)]
struct LocationBody {
    lat: f64,
    lng: f64,
}

async fn update_location(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<LocationBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let live: Option<bool> = sqlx::query_scalar(
        r#"UPDATE worker_profiles SET "lastLat" = $1, "lastLng" = $2 WHERE "userId" = $3 RETURNING "isActive""#,
    )
        .bind(body.lat)
        .bind(body.lng)
        .bind(uid)
        .fetch_optional(&state.db)
        .await?;
    if live == Some(true) {
        let _ = state
            .redis
            .update_worker_location(&user.user_id, body.lat, body.lng)
            .await;
        let status = state
            .redis
            .get(&format!("worker:status:{}", user.user_id))
            .await;
        if matches!(status, Ok(None))
            || matches!(status.as_ref(), Ok(Some(value)) if value == "offline")
        {
            sync_worker_availability(&state, &user.user_id).await;
        }
    }
    Ok(Json(json!({ "message": "Location updated" })))
}

#[derive(Deserialize)]
struct VerificationQueueQuery {
    status: Option<String>,
}

async fn verification_queue(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<VerificationQueueQuery>,
) -> AppResult<Json<Vec<Value>>> {
    require_admin_page(&user, "verifications")?;
    let status = q
        .status
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let cols = worker_profile_cols("w");
    let rows = sqlx::query(&format!(
        r#"SELECT {cols}, COALESCE(pr.full_name, u.name) AS name, u."phoneNumber",
                  COALESCE(pr.photo_url, tp."photoUrl") AS "photoUrl", tp.certificates,
                  pr.revision, jobs.statuses AS "jobStatuses", jobs.names AS "appliedNames",
                  coalesce(jobs.rate, w."hourlyRate"::float8) AS "appliedRate"
           FROM worker_profiles w
           JOIN users u ON u.id = w."userId"
           LEFT JOIN talent_profiles tp ON tp."userId" = w."userId"
           LEFT JOIN pro_registrations pr ON pr.user_id = w."userId"
           LEFT JOIN LATERAL (
             SELECT array_agg(ps.status::text ORDER BY ps."createdAt",ps.name) AS statuses,
                    array_agg(ps.name::text ORDER BY ps."createdAt",ps.name) AS names,
                    avg(ps."hourlyRate") AS rate
             FROM professional_skills ps WHERE ps."talentProfileId"=tp.id AND pr.user_id IS NOT NULL
           ) jobs ON true
           WHERE $1::text IS NULL OR CASE WHEN jobs.statuses IS NULL
             THEN w."verificationStatus"::text=$1
             ELSE (CASE WHEN $1='VERIFIED' THEN 'APPROVED' ELSE $1 END)=ANY(jobs.statuses)
           END
           ORDER BY COALESCE(pr.submitted_at,w."createdAt") DESC, w.id DESC"#
    ))
    .bind(status)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(worker_json).collect()))
}

#[derive(Deserialize)]
struct VerificationBody {
    status: String,
    revision: Option<Uuid>,
    #[serde(rename = "jobId")]
    job_id: Option<Uuid>,
    #[serde(default, rename = "confirmOverride")]
    confirm_override: bool,
    #[serde(rename = "rejectionReason", alias = "reason")]
    rejection_reason: Option<String>,
}

fn validate_review(
    submitted: Option<Uuid>,
    reviewed: Option<Uuid>,
    approved: bool,
    has_identity: bool,
) -> AppResult<()> {
    // A stale queue (including a legacy profile) cannot approve a newer submission.
    if submitted != reviewed {
        return Err(AppError::Conflict(
            "The application changed. Refresh and review the latest submission.".into(),
        ));
    }
    if submitted.is_some() && approved && !has_identity {
        return Err(AppError::BadRequest(
            "A verified Aadhaar or a government ID document is required.".into(),
        ));
    }
    Ok(())
}

#[cfg(test)]
mod pro_review_tests {
    use super::*;

    #[test]
    fn review_only_applies_to_the_submission_that_was_inspected() {
        let submitted = Some(Uuid::new_v4());
        for review in [None, Some(Uuid::new_v4())] {
            assert!(matches!(
                validate_review(submitted, review, true, true),
                Err(AppError::Conflict(_))
            ));
        }
        assert!(validate_review(submitted, submitted, true, true).is_ok());
        assert!(validate_review(submitted, submitted, true, false).is_err());
        assert!(validate_review(submitted, submitted, false, false).is_ok());
        assert!(validate_review(None, None, true, false).is_ok());
    }

    #[test]
    fn first_activation_covers_all_jobs_and_later_respects_active_selections() {
        let jobs = parse_skills(Some("Electrician,Plumber".into()));
        assert_eq!(dispatchable_skills(&jobs, &[]), jobs);
        assert_eq!(dispatchable_skills(&jobs, &["Plumber".into()]), ["Plumber"]);
    }
}

async fn set_verification(
    State(state): State<AppState>,
    user: AuthUser,
    Path(user_id): Path<String>,
    Json(body): Json<VerificationBody>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "verifications")?;
    let uid = Uuid::parse_str(&user_id)?;
    let status = body.status.trim().to_uppercase();
    if !matches!(
        status.as_str(),
        "VERIFIED" | "REJECTED" | "DOCUMENTS_REQUIRED"
    ) {
        return Err(AppError::BadRequest(
            "Choose approval, rejection or additional documents".into(),
        ));
    }
    let approved = status == "VERIFIED";
    let reason = body
        .rejection_reason
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    if reason.is_some_and(|s| s.chars().count() > 500) {
        return Err(AppError::BadRequest(
            "Use at most 500 characters for the review note.".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    // Serialize decisions, profile edits, activation and offer acceptance.
    sqlx::query("SELECT id FROM users WHERE id=$1 FOR NO KEY UPDATE")
        .bind(uid)
        .fetch_one(&mut *tx)
        .await?;
    let previous: Option<String> =
        sqlx::query_scalar(r#"SELECT skills FROM worker_profiles WHERE "userId"=$1 FOR UPDATE"#)
            .bind(uid)
            .fetch_optional(&mut *tx)
            .await?
            .ok_or_else(|| AppError::NotFound("Worker profile not found".into()))?;
    let registration = sqlx::query(
        r#"SELECT revision, identity_document_id IS NOT NULL OR (
               identity_type='AADHAAR' AND EXISTS (SELECT FROM verified_aadhaar_ages WHERE user_id=$1)
           ) AS has_identity
           FROM pro_registrations WHERE user_id=$1 FOR UPDATE"#,
    )
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?;
    validate_review(
        registration.as_ref().map(|r| r.get("revision")),
        body.revision,
        approved,
        registration.as_ref().is_some_and(|r| r.get("has_identity")),
    )?;
    let (aggregate, revision) = if registration.is_some() {
        let (current, revision) =
            job_verification::review_jobs(&mut tx, uid, &body, &status, reason).await?;
        (current, Some(revision))
    } else {
        if body.job_id.is_some() || status == "DOCUMENTS_REQUIRED" {
            return Err(AppError::BadRequest(
                "This profile has no submitted application.".into(),
            ));
        }
        sqlx::query(
            r#"UPDATE worker_profiles SET "verificationStatus" = $1::text::worker_profiles_verificationstatus_enum,
                "isActive" = "isActive" AND $3 AND "verificationStatus"='VERIFIED' AND "strikeCount" < $4,
                "updatedAt" = NOW() WHERE "userId" = $2"#,
        ).bind(&status).bind(uid).bind(approved).bind(SUSPENSION_STRIKE_THRESHOLD).execute(&mut *tx).await?;
        (status, None)
    };
    // A negative decision about one service cannot revoke the account approval
    // used by other services. Keep the old account transition for legacy profiles.
    if registration.is_none() || approved || aggregate == "REJECTED" {
        sqlx::query(
            r#"UPDATE users SET "isVerified" = $1, "hasWorkerProfile" = true,
                "approvalStatus" = (CASE WHEN $1 THEN 'APPROVED' ELSE 'REJECTED' END)::users_approvalstatus_enum,
                "updatedAt" = NOW() WHERE id = $2"#,
        ).bind(approved).bind(uid).execute(&mut *tx).await?;
    }
    tx.commit().await?;
    refresh_job_presence(&state, uid, previous).await;
    Ok(Json(json!({
        "userId": uid.to_string(),
        "verificationStatus": aggregate,
        "revision": revision,
    })))
}

async fn get_by_id(
    State(state): State<AppState>,
    _user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&id)?;
    let cols = worker_profile_cols("w");
    let row = sqlx::query(&format!(
        r#"SELECT {cols}, {APPROVED_RATES}, worker_enabled_skills(w."userId",
                    CASE WHEN pr.user_id IS NOT NULL AND w."isActive" THEN w."activeSkills" ELSE w.skills END
                  ) AS "visibleSkills", COALESCE(pr.full_name,u.name) AS name,
                  COALESCE(pr.photo_url,u."profileImageUrl") AS "profileImageUrl"
           FROM worker_profiles w
           JOIN users u ON u.id = w."userId"
           LEFT JOIN pro_registrations pr ON pr.user_id=w."userId"
           WHERE w."userId" = $1 AND w."verificationStatus" = 'VERIFIED'
             AND w."strikeCount" < $2 AND u."approvalStatus" = 'APPROVED'
             AND NOT user_access_blocked(w."userId", 'earn_hourly')"#
    ))
    .bind(uid)
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Worker not found".into()))?;
    // Preserve the original public detail keys alongside the directory
    // model used by saved profiles. Private review data stays admin-only.
    let mut details = worker_list_json(&row);
    details["userId"] = json!(uid);
    details["verificationStatus"] = json!("VERIFIED");
    details["isActive"] = json!(row.get::<bool, _>("isActive"));
    details["languages"] = json!(parse_skills(row.get("languages")));
    details["hourlyRate"] = details["hourly_rate"].clone();
    details["photoUrl"] = details["image_url"].clone();
    Ok(Json(details))
}

fn my_profile_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "registered": true,
        "id": row.get::<Uuid, _>("id").to_string(),
        "skills": parse_skills(row.try_get::<Option<String>, _>("skills").ok().flatten()),
        "hourlyRate": row.try_get::<rust_decimal::Decimal, _>("hourlyRate").ok(),
        "bio": row.get::<Option<String>, _>("bio"),
        "title": row.get::<Option<String>, _>("title"),
        "isActive": row.get::<bool, _>("isActive"),
        "verificationStatus": row.get::<String, _>("verificationStatus"),
        "maskedAadhaar": row.try_get::<Option<String>, _>("maskedAadhaar").ok().flatten(),
        "isFirstJobDone": row.try_get::<bool, _>("isFirstJobDone").ok().unwrap_or(false),
        "languages": parse_skills(row.try_get::<Option<String>, _>("languages").ok().flatten()),
        "serviceRadiusKm": row.get::<i32, _>("serviceRadiusKm"),
    })
}

fn worker_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "revision": row.get::<Option<Uuid>, _>("revision"),
        "jobStatuses": row.get::<Option<Vec<String>>,_>("jobStatuses").unwrap_or_default(),
        "userId": row.try_get::<Uuid, _>("userId").ok().map(|u| u.to_string()),
        "name": row.try_get::<Option<String>, _>("name").ok().flatten(),
        "phone": row.try_get::<Option<String>, _>("phoneNumber").ok().flatten().unwrap_or_default(),
        "skills": row.get::<Option<Vec<String>>,_>("appliedNames").unwrap_or_else(||parse_skills(row.get("skills"))),
        "hourlyRate": row.get::<f64, _>("appliedRate"),
        "bio": row.try_get::<Option<String>, _>("bio").ok().flatten().unwrap_or_default(),
        "isActive": row.try_get::<bool, _>("isActive").ok(),
        "verificationStatus": row.try_get::<String, _>("verificationStatus").ok().unwrap_or_else(|| "PENDING".into()),
        "languages": parse_skills(row.try_get::<Option<String>, _>("languages").ok().flatten()),
        "photoUrl": row.try_get::<Option<String>, _>("photoUrl").ok().flatten(),
        "certificates": parse_skills(row.try_get::<Option<String>, _>("certificates").ok().flatten()),
        "lastLat": row.try_get::<Option<rust_decimal::Decimal>, _>("lastLat").ok().flatten(),
        "lastLng": row.try_get::<Option<rust_decimal::Decimal>, _>("lastLng").ok().flatten(),
    })
}

fn worker_list_json(row: &sqlx::postgres::PgRow) -> Value {
    let skills = parse_skills(row.get("visibleSkills"));
    let mut rates: Value = row.get("hourlyRates");
    if let Some(by_name) = rates.as_object_mut() {
        by_name.retain(|name, _| skills.contains(name));
    }
    let user_id = row
        .try_get::<Uuid, _>("userId")
        .ok()
        .map(|u| u.to_string())
        .or_else(|| row.try_get::<Uuid, _>("id").ok().map(|u| u.to_string()))
        .unwrap_or_default();
    let rating = row
        .try_get::<rust_decimal::Decimal, _>("rating")
        .ok()
        .map(decimal_f64)
        .unwrap_or(0.0);
    let hourly_rate = row
        .try_get::<rust_decimal::Decimal, _>("hourlyRate")
        .ok()
        .map(decimal_f64)
        .unwrap_or(0.0);
    json!({
        "id": user_id,
        "name": row.try_get::<Option<String>, _>("name").ok().flatten().unwrap_or_default(),
        "title": row.try_get::<Option<String>, _>("title").ok().flatten().unwrap_or_default(),
        "bio": row.try_get::<Option<String>, _>("bio").ok().flatten().unwrap_or_default(),
        "image_url": row.try_get::<Option<String>, _>("profileImageUrl").ok().flatten().unwrap_or_default(),
        "rating": rating,
        "completed_jobs": row.try_get::<i32, _>("completedJobs").ok().unwrap_or(0),
        "review_count": row.try_get::<i32, _>("reviewCount").ok().unwrap_or(0),
        "is_featured": false,
        "hourly_rate": hourly_rate,
        "hourlyRates": rates,
        "skills": skills,
        "availability_tags": [],
        "primary_type": "manual",
        "status": if row.try_get::<bool, _>("isActive").ok().unwrap_or(false) { "available" } else { "offline" },
    })
}

fn worker_nearby_json(row: &sqlx::postgres::PgRow, distance_km: f64, status: &str) -> Value {
    let mut dto = worker_list_json(row);
    if let Some(obj) = dto.as_object_mut() {
        obj.insert(
            "distance_km".into(),
            json!((distance_km * 10.0).round() / 10.0),
        );
        obj.insert("status".into(), json!(status));
    }
    dto
}

pub(crate) async fn clear_presence(state: &AppState, uid: Uuid, skills: Option<String>) {
    if !matches!(
        tokio::time::timeout(
            crate::redis::OPTIONAL_REDIS_TIMEOUT,
            state
                .redis
                .clear_worker_live_state(&uid.to_string(), &parse_skills(skills)),
        )
        .await,
        Ok(Ok(()))
    ) {
        tracing::warn!(%uid, "Worker is offline but live presence cleanup failed");
    }
}

pub async fn force_offline(state: &AppState, user_id: &str) -> AppResult<()> {
    let uid = Uuid::parse_str(user_id)?;
    let row = sqlx::query(
        r#"UPDATE worker_profiles SET "isActive" = false WHERE "userId" = $1 RETURNING skills"#,
    )
    .bind(uid)
    .fetch_optional(&state.db)
    .await?;
    if let Some(row) = row {
        clear_presence(state, uid, row.get("skills")).await;
    }
    Ok(())
}

pub async fn sync_worker_availability(state: &AppState, user_id: &str) {
    let Ok(uid) = Uuid::parse_str(user_id) else {
        return;
    };
    let update = async {
        let token = state.redis.begin_worker_status_update(user_id).await?;
        let status: Option<String> = sqlx::query_scalar(&format!(
            r#"SELECT CASE WHEN NOT ({ELIGIBLE_WORKER}) THEN 'offline'
                       WHEN EXISTS (SELECT 1 FROM bookings WHERE "operatorId"=$2
                           AND status IN ('ACCEPTED','ARRIVED','ACTIVE')) THEN 'busy'
                       ELSE 'available' END
               FROM worker_profiles w JOIN users u ON u.id=w."userId" WHERE w."userId"=$2"#
        ))
        .bind(SUSPENSION_STRIKE_THRESHOLD)
        .bind(uid)
        .fetch_optional(&state.db)
        .await?;
        if let Some(status) = status {
            state
                .redis
                .finish_worker_status_update(user_id, &token, &status)
                .await?;
        }
        Ok::<(), anyhow::Error>(())
    };
    let _ = tokio::time::timeout(std::time::Duration::from_secs(1), update).await;
}

/// Operators currently on an Instant Help job — used when Redis status is missing/stale.
pub async fn busy_operator_ids(state: &AppState, candidates: &[Uuid]) -> AppResult<HashSet<Uuid>> {
    if candidates.is_empty() {
        return Ok(HashSet::new());
    }
    let rows: Vec<Uuid> = sqlx::query_scalar(
        r#"SELECT DISTINCT "operatorId" FROM bookings
           WHERE "operatorId" = ANY($1)
             AND status::text IN ('ACCEPTED','ARRIVED','ACTIVE')"#,
    )
    .bind(candidates)
    .fetch_all(&state.db)
    .await?;
    Ok(rows.into_iter().collect())
}

async fn config_number(state: &AppState, key: &str, fallback: i32) -> i32 {
    let raw: Option<String> = sqlx::query_scalar(
        r#"SELECT value FROM master_entries
           WHERE type::text = 'CONFIGURATION' AND label = $1 AND "isActive" = true LIMIT 1"#,
    )
    .bind(key)
    .fetch_optional(&state.db)
    .await
    .ok()
    .flatten();
    match raw {
        Some(s) => s
            .trim()
            .parse::<i32>()
            .ok()
            .filter(|n| *n >= 0)
            .unwrap_or(fallback),
        None => fallback,
    }
}

pub async fn refresh_worker_snapshot(state: &AppState, user_id: &str) -> AppResult<()> {
    let _ = state.redis.del(&format!("worker:snapshot:{user_id}")).await;
    Ok(())
}

pub async fn periodic_jobs_per_payment(state: &AppState) -> i32 {
    config_number(state, "go_live_jobs_per_payment", 0).await
}

pub async fn record_strike(
    state: &AppState,
    user_id: &str,
    strike_type: &str,
    booking_id: &str,
    reason: &str,
) -> AppResult<()> {
    let uid = Uuid::parse_str(user_id)?;
    let bid = Uuid::parse_str(booking_id)?;

    let mut tx = state.db.begin().await?;
    let profile = sqlx::query(&format!(
        r#"SELECT {WORKER_PROFILE_COLS} FROM worker_profiles WHERE "userId"=$1 FOR UPDATE"#
    ))
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?;
    if profile.is_none() {
        return Ok(());
    }
    let profile = profile.unwrap();
    let skills = parse_skills(
        profile
            .try_get::<Option<String>, _>("skills")
            .ok()
            .flatten(),
    );
    let duplicate:bool=sqlx::query_scalar(r#"SELECT EXISTS(SELECT 1 FROM worker_strikes WHERE "workerUserId"=$1 AND "bookingId"=$2 AND type::text=$3)"#)
        .bind(user_id).bind(bid).bind(strike_type).fetch_one(&mut *tx).await?;
    if duplicate {
        let suspended = profile.get::<i32, _>("strikeCount") >= SUSPENSION_STRIKE_THRESHOLD;
        tx.commit().await?;
        if suspended {
            state
                .redis
                .clear_worker_live_state(user_id, &skills)
                .await
                .map_err(|e| AppError::Internal(e.to_string()))?;
        }
        return Ok(());
    }

    sqlx::query(
        r#"INSERT INTO worker_strikes (id, "workerUserId", "bookingId", type, reason, status)
           VALUES ($1, $2, $3, $4::text::worker_strikes_type_enum, $5, 'ACTIVE')"#,
    )
    .bind(Uuid::new_v4())
    .bind(user_id)
    .bind(bid)
    .bind(strike_type)
    .bind(reason)
    .execute(&mut *tx)
    .await?;

    let strike_count = strikes::recount(&mut tx, uid).await?;

    let suspended = strike_count >= SUSPENSION_STRIKE_THRESHOLD;

    let (title, body) = if suspended {
        (
            "Account suspended — you can appeal".to_string(),
            format!(
                "{} You now have {} strikes and cannot go live. Open Profile → Strikes to appeal — our team reviews every appeal.",
                reason,
                strike_count
            ),
        )
    } else {
        (
            format!("Strike {} of {}", strike_count, SUSPENSION_STRIKE_THRESHOLD),
            format!(
                "{} At {} strikes you will be suspended. You can view or appeal this in Profile → Strikes.",
                reason,
                SUSPENSION_STRIKE_THRESHOLD
            ),
        )
    };
    crate::outbox::notify(
        &mut tx,
        bid,
        uid,
        &title,
        &body,
        json!({"type":"worker_strike",
        "strikeCount":strike_count.to_string(),"suspended":suspended.to_string()}),
    )
    .await?;
    tx.commit().await?;
    if suspended {
        state
            .redis
            .clear_worker_live_state(user_id, &skills)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;
    }

    Ok(())
}

pub async fn mark_period_fee_paid(
    state: &AppState,
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    payment_order_id: Uuid,
    uid: Uuid,
) -> AppResult<()> {
    sqlx::query(r#"UPDATE worker_profiles SET "jobsSincePayment" = 0 WHERE "userId" = $1"#)
        .bind(uid)
        .execute(&mut **tx)
        .await?;
    let jobs_included = periodic_jobs_per_payment(state).await;
    crate::outbox::notify(
        tx,
        payment_order_id,
        uid,
        "Payment received",
        &format!(
            "Your next {} jobs are unlocked — go live when ready!",
            jobs_included
        ),
        json!({"type": "period_fee_paid"}),
    )
    .await?;
    Ok(())
}
