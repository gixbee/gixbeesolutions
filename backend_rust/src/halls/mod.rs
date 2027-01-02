//! Hall owner APIs: venue, halls, packages, calendar, operators, media.
pub mod audit;
pub mod availability;
mod customer;
mod offline;
mod policy;
mod saved;
pub(crate) use customer::{check_reschedule, requested_slot};

use axum::{
    extract::{Path, Query, State},
    routing::{delete, get, post, put},
    Json, Router,
};
use chrono::{DateTime, NaiveDate, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::businesses::{service_plans, OFFERS_HALL};
use crate::error::{AppError, AppResult};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;

use self::audit::{bump_hall_caches, write_audit};
use self::availability::{acquire_hall_scope_locks, availability_check, Interval};
use self::policy::{enforce_booking_window, validate_deduction_basis, validate_policy_rules};

pub fn public_routes() -> Router<AppState> {
    Router::new()
        .route("/discover", get(discover_halls))
        .route("/saved", get(saved::list))
        .route("/{hall_id}/saved", put(saved::save).delete(saved::remove))
        .route("/{hall_id}/customer", get(customer::detail))
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/{business_id}/hall-activity", get(offline::activity))
        .route("/{business_id}/offline-bookings", get(offline::list))
        .route(
            "/{business_id}/halls/{hall_id}/offline-bookings",
            post(offline::create),
        )
        .route(
            "/{business_id}/halls/{hall_id}/offline-bookings/{id}",
            put(offline::update),
        )
        .route(
            "/{business_id}/halls/{hall_id}/offline-bookings/{id}/cancel",
            post(offline::cancel),
        )
        .route("/{business_id}/venue", get(get_venue).patch(patch_venue))
        .route("/{business_id}/halls", get(list_halls).post(create_hall))
        .route(
            "/{business_id}/halls/{hall_id}",
            get(get_hall).patch(patch_hall).delete(archive_hall),
        )
        .route(
            "/{business_id}/halls/{hall_id}/package",
            put(put_package).get(get_package),
        )
        .route("/{business_id}/halls/{hall_id}/calendar", get(get_calendar))
        .route("/{business_id}/halls/{hall_id}/blocks", post(create_block))
        .route(
            "/{business_id}/blocks/{block_id}/release",
            post(release_block),
        )
        .route("/{business_id}/blocks", post(create_venue_block))
        .route(
            "/{business_id}/halls/{hall_id}/operators",
            get(list_operators).post(add_operator),
        )
        .route(
            "/{business_id}/halls/{hall_id}/operators/{user_id}",
            delete(remove_operator),
        )
        .route(
            "/{business_id}/halls/{hall_id}/media",
            get(list_media).post(add_media),
        )
        .route(
            "/{business_id}/halls/{hall_id}/media/{media_id}",
            delete(remove_media),
        )
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Perm {
    Owner,
    HallCalendar,
    HallPhotos,
    HallRead,
}

pub(crate) fn require_hall_verification(status: &str) -> AppResult<()> {
    if status != "VERIFIED" {
        return Err(AppError::Forbidden(
            "Hall management is available after business verification".into(),
        ));
    }
    Ok(())
}

/// Keep the owner and verification decision stable when initializing a venue.
pub(crate) async fn require_hall_owner<'e>(
    db: impl sqlx::Executor<'e, Database = sqlx::Postgres>,
    business_id: Uuid,
    uid: Uuid,
) -> AppResult<()> {
    let (owner, status): (Uuid, String) = sqlx::query_as(&format!(
        r#"SELECT "ownerId", status::text FROM businesses b
           WHERE id = $1 AND b."deletedAt" IS NULL AND {OFFERS_HALL} FOR SHARE"#,
    ))
    .bind(business_id)
    .fetch_optional(db)
    .await?
    .ok_or_else(|| AppError::NotFound("Hall business not found".into()))?;
    if owner != uid {
        return Err(AppError::Forbidden(
            "Only the business owner may manage this venue".into(),
        ));
    }
    require_hall_verification(&status)
}

/// A hall assignment is independent of a business-wide operator invitation.
pub(crate) async fn operator_assignments(db: &sqlx::PgPool, uid: Uuid) -> AppResult<Vec<Value>> {
    Ok(sqlx::query_scalar(&format!(
        r#"SELECT jsonb_build_object('businessId', b.id, 'businessName', b.name,
                                      'location', b.location, 'coverImageUrl', h."coverImageUrl",
                                      'hallId', h.id, 'hallName', h.name)
           FROM business_hall_operators o
           JOIN business_halls h ON h.id = o."hallId"
           JOIN businesses b ON b.id = h."businessId"
           WHERE o."userId" = $1 AND h."archivedAt" IS NULL
             AND b."ownerId" <> $1 AND b.status = 'VERIFIED' AND {OFFERS_HALL}
             AND b."deletedAt" IS NULL
             AND EXISTS (SELECT 1 FROM service_operator_seats(b.id) WHERE user_id = $1)
           ORDER BY b.name, b.id, h."hallNumber""#,
    ))
    .bind(uid)
    .fetch_all(db)
    .await?)
}

/// Returns true for owners. Check the hall and its parent together even for an
/// owner, since some downstream queries are keyed by just the hall ID.
async fn require_perm<'e>(
    db: impl sqlx::Executor<'e, Database = sqlx::Postgres>,
    business_id: Uuid,
    hall_id: Option<Uuid>,
    user_id: Uuid,
    perm: Perm,
) -> AppResult<bool> {
    let access = sqlx::query(&format!(
        r#"SELECT b."ownerId" = $3 AS owner, b.status::text AS status,
                  o."userId" IS NOT NULL AND EXISTS (
                      SELECT 1 FROM service_operator_seats(b.id) WHERE user_id = $3
                  ) AS assigned
           FROM businesses b
           LEFT JOIN business_halls h ON h."businessId" = b.id
                AND h.id = $2 AND h."archivedAt" IS NULL
           LEFT JOIN business_hall_operators o ON o."hallId" = h.id AND o."userId" = $3
           WHERE b.id = $1 AND b."deletedAt" IS NULL AND {OFFERS_HALL}
             AND ($2::uuid IS NULL OR h.id IS NOT NULL)"#,
    ))
    .bind(business_id)
    .bind(hall_id)
    .bind(user_id)
    .fetch_optional(db)
    .await?
    .ok_or_else(|| AppError::NotFound("Hall or venue not found".into()))?;
    let owner = access.get::<bool, _>("owner");
    if !owner && (perm == Perm::Owner || !access.get::<bool, _>("assigned")) {
        return Err(AppError::Forbidden(
            "You cannot perform this action for this hall".into(),
        ));
    }
    require_hall_verification(access.get("status"))?;
    Ok(owner)
}

pub(crate) async fn require_hall_read(
    db: &sqlx::PgPool,
    business_id: Uuid,
    hall_id: Uuid,
    uid: Uuid,
) -> AppResult<bool> {
    require_perm(db, business_id, Some(hall_id), uid, Perm::HallRead).await
}

async fn get_venue(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business_id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    require_hall_owner(&mut *tx, business_id, uid).await?;
    sqlx::query(
        r#"INSERT INTO business_hall_venue ("businessId") VALUES ($1)
           ON CONFLICT ("businessId") DO NOTHING"#,
    )
    .bind(business_id)
    .execute(&mut *tx)
    .await?;
    let row = sqlx::query(
        r#"SELECT to_jsonb(v) AS data FROM business_hall_venue v WHERE v."businessId" = $1"#,
    )
    .bind(business_id)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(row.get("data")))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct VenuePatch {
    planned_hall_count: Option<i32>,
    common_parking: Option<Value>,
    hall_setup_complete: Option<bool>,
    timezone: Option<String>,
    assign_hold_hours: Option<i32>,
}

async fn patch_venue(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business_id): Path<Uuid>,
    Json(body): Json<VenuePatch>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, None, uid, Perm::Owner).await?;
    if let Some(c) = body.planned_hall_count {
        if !(1..=50).contains(&c) {
            return Err(AppError::BadRequest(
                "plannedHallCount must be between 1 and 50".into(),
            ));
        }
    }
    if let Some(ref parking) = body.common_parking {
        validate_parking(parking)?;
    }
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut tx, business_id, Some(&[])).await?;
    // Verification or ownership may have changed while waiting for the row lock.
    require_hall_owner(&mut *tx, business_id, uid).await?;
    if body.assign_hold_hours.is_some() || body.timezone.is_some() {
        let changed: bool = sqlx::query_scalar(
            r#"SELECT ($2::int IS NOT NULL AND "assignHoldHours" IS DISTINCT FROM $2)
                   OR ($3::text IS NOT NULL AND timezone IS DISTINCT FROM $3)
               FROM business_hall_venue WHERE "businessId"=$1"#,
        )
        .bind(business_id)
        .bind(body.assign_hold_hours)
        .bind(body.timezone.as_deref())
        .fetch_one(&mut *tx)
        .await?;
        if changed {
            service_plans::require_calendar(&mut tx, business_id, false).await?;
        }
    }
    sqlx::query(
        r#"UPDATE business_hall_venue SET
           "plannedHallCount" = COALESCE($2, "plannedHallCount"),
           "commonParking" = COALESCE($3, "commonParking"),
           "hallSetupComplete" = COALESCE($4, "hallSetupComplete"),
           timezone = COALESCE($5, timezone),
           "assignHoldHours" = COALESCE($6, "assignHoldHours"),
           "updatedAt" = NOW()
           WHERE "businessId" = $1"#,
    )
    .bind(business_id)
    .bind(body.planned_hall_count)
    .bind(body.common_parking)
    .bind(body.hall_setup_complete)
    .bind(body.timezone.as_deref())
    .bind(body.assign_hold_hours)
    .execute(&mut *tx)
    .await?;
    write_audit(
        &mut tx,
        business_id,
        None,
        "venue",
        &business_id.to_string(),
        "patch",
        uid,
        json!({}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, None).await?;
    tx.commit().await?;
    if body.assign_hold_hours.is_some() || body.timezone.is_some() {
        service_plans::notify_calendar(&state, business_id);
    }
    get_venue(State(state), user, Path(business_id)).await
}

async fn list_halls(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business_id): Path<Uuid>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    // Evaluate verification, ownership and assignments in one snapshot. An
    // approved owner can start with an empty venue, an operator cannot.
    let rows = sqlx::query(&format!(
        r#"SELECT b.status::text AS status, b."ownerId" = $2 AS owner,
           CASE WHEN h.id IS NOT NULL THEN to_jsonb(h) || jsonb_build_object(
              'capacity', p.package->'capacity', 'slotOffers', p.package->'slotOffers'
           ) END AS data
           FROM businesses b
           LEFT JOIN business_halls h ON h."businessId" = b.id AND h."archivedAt" IS NULL
             AND b.status = 'VERIFIED'
             AND (b."ownerId" = $2 OR EXISTS (
                 SELECT 1 FROM business_hall_operators o WHERE o."hallId" = h.id AND o."userId" = $2
                   AND EXISTS (SELECT 1 FROM service_operator_seats($1) WHERE user_id = $2)
             ))
           LEFT JOIN business_hall_package_revisions p ON p.id = h."packageRevisionId"
           WHERE b.id = $1 AND b."deletedAt" IS NULL AND {OFFERS_HALL}
           ORDER BY h."hallNumber""#,
    ))
    .bind(business_id)
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    let business = rows
        .first()
        .ok_or_else(|| AppError::NotFound("Hall business not found".into()))?;
    require_hall_verification(business.get("status"))?;
    let halls: Vec<Value> = rows.iter().filter_map(|row| row.get("data")).collect();
    if halls.is_empty() && !business.get::<bool, _>("owner") {
        return Err(AppError::Forbidden("You have no assigned halls".into()));
    }
    Ok(Json(halls))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CreateHall {
    name: String,
    #[serde(default = "default_indoor")]
    space_type: String,
    #[serde(default = "default_true")]
    use_hall_name: bool,
    #[serde(default)]
    expand_venue: bool,
}
fn default_indoor() -> String {
    "indoor".into()
}
fn default_true() -> bool {
    true
}

async fn create_hall(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business_id): Path<Uuid>,
    Json(body): Json<CreateHall>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, None, uid, Perm::Owner).await?;
    let name = body.name.trim();
    if name.is_empty() || name.len() > 200 {
        return Err(AppError::BadRequest("Hall name is required".into()));
    }
    if !["indoor", "outdoor"].contains(&body.space_type.as_str()) {
        return Err(AppError::BadRequest(
            "spaceType must be indoor or outdoor".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut *tx, business_id, None).await?;
    require_hall_owner(&mut *tx, business_id, uid).await?;
    let venue = sqlx::query(
        r#"SELECT "plannedHallCount" FROM business_hall_venue WHERE "businessId" = $1"#,
    )
    .bind(business_id)
    .fetch_one(&mut *tx)
    .await?;
    let planned: i32 = venue.get("plannedHallCount");
    let count: i64 = sqlx::query_scalar(
        r#"SELECT count(*) FROM business_halls
           WHERE "businessId" = $1 AND "archivedAt" IS NULL"#,
    )
    .bind(business_id)
    .fetch_one(&mut *tx)
    .await?;
    if body.expand_venue && count >= planned as i64 && count < 20 {
        sqlx::query(
            r#"UPDATE business_hall_venue SET "plannedHallCount"=$2, "updatedAt"=NOW()
               WHERE "businessId"=$1"#,
        )
        .bind(business_id)
        .bind(count as i32 + 1)
        .execute(&mut *tx)
        .await?;
    } else if count >= planned as i64 {
        return Err(AppError::Conflict(format!(
            "All {planned} halls are added. Increase plannedHallCount (edit parking/setup) to add more"
        )));
    }
    if body.expand_venue
        && sqlx::query_scalar::<_, bool>(
            r#"SELECT EXISTS (SELECT 1 FROM business_halls
           WHERE "businessId"=$1 AND "archivedAt" IS NULL AND lower(btrim(name))=lower($2))"#,
        )
        .bind(business_id)
        .bind(name)
        .fetch_one(&mut *tx)
        .await?
    {
        return Err(AppError::Conflict(
            "A hall with this name already exists".into(),
        ));
    }
    let next_num: i32 = sqlx::query_scalar(
        r#"SELECT COALESCE(MAX("hallNumber"), 0) + 1 FROM business_halls WHERE "businessId" = $1"#,
    )
    .bind(business_id)
    .fetch_one(&mut *tx)
    .await?;
    let id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO business_halls
           (id, "businessId", "hallNumber", "useHallName", name, "spaceType")
           VALUES ($1,$2,$3,$4,$5,$6)"#,
    )
    .bind(id)
    .bind(business_id)
    .bind(next_num)
    .bind(body.use_hall_name)
    .bind(name)
    .bind(&body.space_type)
    .execute(&mut *tx)
    .await?;
    write_audit(
        &mut *tx,
        business_id,
        Some(id),
        "hall",
        &id.to_string(),
        "create",
        uid,
        json!({"name": name}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(id)).await?;
    tx.commit().await?;
    get_hall(State(state), user, Path((business_id, id))).await
}

async fn get_hall(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::HallRead).await?;
    let row = sqlx::query(
        r#"SELECT to_jsonb(h) || jsonb_build_object(
             'venueTimezone', (SELECT timezone FROM business_hall_venue WHERE "businessId" = h."businessId"),
             'package', (SELECT package FROM business_hall_package_revisions WHERE id = h."packageRevisionId")
           ) AS data
           FROM business_halls h
           WHERE h.id = $1 AND h."businessId" = $2 AND h."archivedAt" IS NULL"#,
    )
    .bind(hall_id)
    .bind(business_id)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Hall not found".into()))?;
    Ok(Json(row.get("data")))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct HallPatch {
    name: Option<String>,
    space_type: Option<String>,
    listing_active: Option<bool>,
    use_hall_name: Option<bool>,
    cover_image_url: Option<String>,
}

async fn patch_hall(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<HallPatch>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    if let Some(ref st) = body.space_type {
        if !["indoor", "outdoor"].contains(&st.as_str()) {
            return Err(AppError::BadRequest(
                "spaceType must be indoor or outdoor".into(),
            ));
        }
    }
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut *tx, business_id, Some(&[hall_id])).await?;
    require_perm(&mut *tx, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let before = service_plans::usage(&mut tx, business_id).await?;
    sqlx::query(
        r#"UPDATE business_halls SET
           name = COALESCE($3, name),
           "spaceType" = COALESCE($4, "spaceType"),
           "listingActive" = COALESCE($5, "listingActive"),
           "useHallName" = COALESCE($6, "useHallName"),
           "coverImageUrl" = COALESCE($7, "coverImageUrl"),
           "updatedAt" = NOW()
           WHERE id = $1 AND "businessId" = $2 AND "archivedAt" IS NULL"#,
    )
    .bind(hall_id)
    .bind(business_id)
    .bind(body.name.as_deref().map(str::trim))
    .bind(body.space_type.as_deref())
    .bind(body.listing_active)
    .bind(body.use_hall_name)
    .bind(body.cover_image_url.as_deref())
    .execute(&mut *tx)
    .await?;
    service_plans::check_changes(&mut tx, business_id, before).await?;
    write_audit(
        &mut *tx,
        business_id,
        Some(hall_id),
        "hall",
        &hall_id.to_string(),
        "patch",
        uid,
        json!({}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(hall_id)).await?;
    tx.commit().await?;
    get_hall(State(state), user, Path((business_id, hall_id))).await
}

async fn archive_hall(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut *tx, business_id, Some(&[hall_id])).await?;
    require_perm(&mut *tx, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let active: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(
            SELECT 1 FROM hall_reservations
            WHERE "hallId" = $1
            UNION ALL SELECT 1 FROM hall_enquiries WHERE "assignedHallId" = $1
            UNION ALL SELECT 1 FROM event_plans WHERE "serviceRequest"->>'hallId' = $1::uuid::text
            UNION ALL SELECT 1 FROM hall_calendar_blocks c JOIN hall_offline_bookings o ON o.id=c.id WHERE c."hallId"=$1
        )"#,
    )
    .bind(hall_id)
    .fetch_one(&mut *tx)
    .await?;
    if active {
        return Err(AppError::Conflict(
            "This hall has booking activity. Pause the listing to keep its history available."
                .into(),
        ));
    }
    sqlx::query(
        r#"UPDATE business_halls SET "archivedAt" = NOW(), "listingActive" = false, "updatedAt" = NOW()
           WHERE id = $1 AND "businessId" = $2 AND "archivedAt" IS NULL"#,
    )
    .bind(hall_id)
    .bind(business_id)
    .execute(&mut *tx)
    .await?;
    write_audit(
        &mut *tx,
        business_id,
        Some(hall_id),
        "hall",
        &hall_id.to_string(),
        "archive",
        uid,
        json!({}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(hall_id)).await?;
    let assigned = sqlx::query_scalar::<_, Uuid>(
        r#"SELECT "userId" FROM business_hall_operators WHERE "hallId"=$1"#,
    )
    .bind(hall_id)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;
    crate::businesses::business_changed(&state, business_id, assigned);
    Ok(Json(json!({"archived": true, "hallId": hall_id})))
}

async fn get_package(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::HallRead).await?;
    let row = sqlx::query(
        r#"SELECT r.revision, r.package, r."createdAt", h."packageSaved"
           FROM business_halls h
           LEFT JOIN business_hall_package_revisions r ON r.id = h."packageRevisionId"
           WHERE h.id = $1 AND h."businessId" = $2"#,
    )
    .bind(hall_id)
    .bind(business_id)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Hall not found".into()))?;
    Ok(Json(json!({
        "packageSaved": row.get::<bool,_>("packageSaved"),
        "revision": row.try_get::<Option<i32>,_>("revision").ok().flatten(),
        "package": row.try_get::<Option<Value>,_>("package").ok().flatten(),
        "createdAt": row.try_get::<Option<DateTime<Utc>>,_>("createdAt").ok().flatten(),
    })))
}

async fn put_package(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let mut pkg = body
        .get("package")
        .cloned()
        .or_else(|| Some(body.clone()))
        .unwrap();
    validate_package(&pkg)?;
    for offer in pkg["slotOffers"].as_array_mut().unwrap() {
        if offer["enabled"] == false || offer["offerAc"] != true {
            continue;
        }
        let duration = validate_clock(offer.get("hallTo"), "hallTo")?
            - validate_clock(offer.get("hallFrom"), "hallFrom")?;
        if offer["acUsage"].as_str().unwrap_or("full") == "full"
            || (offer["acHours"].as_f64().unwrap_or(0.0) * 60.0 - duration as f64).abs() < 0.000001
        {
            offer["acUsage"] = json!("full");
            offer["acHours"] = json!(duration as f64 / 60.0);
        }
    }
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut *tx, business_id, Some(&[hall_id])).await?;
    require_perm(&mut *tx, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let before = service_plans::usage(&mut tx, business_id).await?;
    // The package wizard also saves booking settings. Accept its initial
    // defaults and unchanged settings so a downgrade never prevents edits.
    let (next_rev, previous): (i32, Option<Value>) = sqlx::query_as(
        r#"SELECT (SELECT COALESCE(MAX(revision), 0) + 1 FROM business_hall_package_revisions WHERE "hallId"=$1),
                  r.package
           FROM business_halls h LEFT JOIN business_hall_package_revisions r ON r.id=h."packageRevisionId"
           WHERE h.id=$1"#,
    )
    .bind(hall_id)
    .fetch_one(&mut *tx)
    .await?;
    let previous = previous.unwrap_or(Value::Null);
    let window_changed =
        [("minNoticeDays", 3), ("bookWindowMonths", 6)]
            .iter()
            .any(|&(field, default)| {
                previous[field].as_i64().unwrap_or(default)
                    != pkg[field].as_i64().unwrap_or(default)
            });
    if window_changed {
        service_plans::require_calendar(&mut tx, business_id, false).await?;
    }
    let rev_id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO business_hall_package_revisions
           (id, "hallId", revision, package, "createdBy")
           VALUES ($1,$2,$3,$4,$5)"#,
    )
    .bind(rev_id)
    .bind(hall_id)
    .bind(next_rev)
    .bind(&pkg)
    .bind(uid)
    .execute(&mut *tx)
    .await?;
    sqlx::query(
        r#"UPDATE business_halls SET
           "packageRevisionId" = $3, "packageSaved" = true, "updatedAt" = NOW()
           WHERE id = $1 AND "businessId" = $2"#,
    )
    .bind(hall_id)
    .bind(business_id)
    .bind(rev_id)
    .execute(&mut *tx)
    .await?;
    service_plans::check_changes(&mut tx, business_id, before).await?;
    // Do NOT delete calendar blocks when slots are disabled.
    write_audit(
        &mut *tx,
        business_id,
        Some(hall_id),
        "package",
        &rev_id.to_string(),
        "save",
        uid,
        json!({"revision": next_rev}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(hall_id)).await?;
    tx.commit().await?;
    service_plans::notify_calendar(&state, business_id);
    Ok(Json(json!({
        "packageSaved": true,
        "revision": next_rev,
        "packageRevisionId": rev_id,
        "package": pkg,
    })))
}

fn optional_whole_number(value: Option<&Value>, field: &str, min: i64, max: i64) -> AppResult<()> {
    match value {
        None | Some(Value::Null) => Ok(()),
        Some(_) => {
            whole_number(value, field, min, max)?;
            Ok(())
        }
    }
}

fn whole_number(value: Option<&Value>, field: &str, min: i64, max: i64) -> AppResult<i64> {
    let n = value
        .and_then(|v| v.as_i64())
        .ok_or_else(|| AppError::BadRequest(format!("{field} must be a whole number")))?;
    if !(min..=max).contains(&n) {
        return Err(AppError::BadRequest(format!(
            "{field} must be between {min} and {max}"
        )));
    }
    Ok(n)
}

fn validate_clock(value: Option<&Value>, field: &str) -> AppResult<u32> {
    let text = value
        .and_then(|v| v.as_str())
        .ok_or_else(|| AppError::BadRequest(format!("{field} must be HH:MM")))?;
    let Some((h, m)) = text.split_once(':') else {
        return Err(AppError::BadRequest(format!("{field} must be HH:MM")));
    };
    if h.len() != 2 || m.len() != 2 {
        return Err(AppError::BadRequest(format!("{field} must be HH:MM")));
    }
    let hour: u32 = h
        .parse()
        .map_err(|_| AppError::BadRequest(format!("{field} must be HH:MM")))?;
    let minute: u32 = m
        .parse()
        .map_err(|_| AppError::BadRequest(format!("{field} must be HH:MM")))?;
    if hour > 23 || minute > 59 {
        return Err(AppError::BadRequest(format!("{field} must be HH:MM")));
    }
    Ok(hour * 60 + minute)
}

fn validate_parking(value: &Value) -> AppResult<()> {
    let obj = value.as_object().ok_or_else(|| {
        AppError::BadRequest("commonParking must be an object with car and bike counts".into())
    })?;
    for key in ["car", "bike"] {
        whole_number(obj.get(key), &format!("commonParking.{key}"), 0, 10_000)?;
    }
    Ok(())
}

fn validate_ac_options(offer: &Value, from: u32, to: u32) -> AppResult<()> {
    let bad = |message: &str| AppError::BadRequest(message.into());
    for field in [
        "offerAc",
        "offerNoAc",
        "discountAcEnabled",
        "discountNoAcEnabled",
    ] {
        if offer.get(field).is_some_and(|value| !value.is_boolean()) {
            return Err(bad("Pricing switches must be boolean"));
        }
    }
    if offer["offerAc"] != true {
        if offer["offerNoAc"] == false {
            return Err(bad("Select a pricing option"));
        }
        return Ok(());
    }
    let window = (to - from) as f64;
    let hours = match offer["acUsage"].as_str().unwrap_or("full") {
        "full" => window / 60.0,
        "partial" => offer["acHours"]
            .as_f64()
            .ok_or_else(|| bad("AC hours required"))?,
        _ => return Err(bad("AC usage must be full or partial")),
    };
    if !hours.is_finite() || hours <= 0.0 || hours * 60.0 > window {
        return Err(bad(
            "AC hours must be positive and within the booking window",
        ));
    }
    match offer["acTiming"].as_str().unwrap_or("flexible") {
        "flexible" => (),
        "fixed" => {
            let start = validate_clock(offer.get("acFrom"), "acFrom")?;
            let end = validate_clock(offer.get("acTo"), "acTo")?;
            if start < from
                || end > to
                || end <= start
                || ((end - start) as f64 - hours * 60.0).abs() > 0.000001
            {
                return Err(bad(
                    "Fixed AC schedule must fit the booking window and match included hours",
                ));
            }
        }
        _ => return Err(bad("AC timing must be flexible or fixed")),
    }
    Ok(())
}

#[cfg(test)]
mod ac_options_tests {
    use super::*;

    #[test]
    fn partial_and_fixed_ac_respect_booking_window() {
        let mut offer = json!({"offerAc":true,"acUsage":"partial","acHours":6});
        assert!(validate_ac_options(&offer, 600, 900).is_err());
        offer["acHours"] = json!(5);
        assert!(validate_ac_options(&offer, 600, 900).is_ok());
        offer["acHours"] = json!(1.5);
        offer["acTiming"] = json!("fixed");
        offer["acFrom"] = json!("11:00");
        offer["acTo"] = json!("12:30");
        assert!(validate_ac_options(&offer, 600, 900).is_ok());
        offer["acTo"] = json!("13:00");
        assert!(validate_ac_options(&offer, 600, 900).is_err());
        offer["acFrom"] = json!("09:00");
        assert!(validate_ac_options(&offer, 600, 900).is_err());
    }

    #[test]
    fn legacy_ac_and_without_ac_are_supported() {
        assert!(validate_ac_options(&json!({"offerAc":true}), 600, 900).is_ok());
        assert!(validate_ac_options(&json!({"offerNoAc":true,"offerAc":false}), 600, 900).is_ok());
        assert!(
            validate_ac_options(&json!({"offerNoAc":false,"offerAc":false}), 600, 900).is_err()
        );
    }
}

fn validate_package(pkg: &Value) -> AppResult<()> {
    let events = pkg
        .get("events")
        .and_then(|v| v.as_array())
        .ok_or_else(|| AppError::BadRequest("package.events is required".into()))?;
    if events.is_empty() {
        return Err(AppError::BadRequest(
            "Select at least one event type".into(),
        ));
    }
    let facilities = pkg
        .get("facilities")
        .and_then(|v| v.as_array())
        .map(|items| {
            items
                .iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let has_ac = facilities.iter().any(|f| f == "AC");
    let capacity = pkg.get("capacity").ok_or_else(|| {
        AppError::BadRequest("package.capacity.seat and package.capacity.dine are required".into())
    })?;
    whole_number(capacity.get("seat"), "capacity.seat", 0, 100_000)?;
    whole_number(capacity.get("dine"), "capacity.dine", 0, 100_000)?;
    // Optional for earlier packages; supported by the v61 Hall Owner editor.
    optional_whole_number(capacity.get("rooms"), "capacity.rooms", 0, 10_000)?;
    let offers = pkg
        .get("slotOffers")
        .and_then(|v| v.as_array())
        .ok_or_else(|| AppError::BadRequest("package.slotOffers is required".into()))?;
    let enabled: Vec<_> = offers
        .iter()
        .filter(|o| o.get("enabled").and_then(|v| v.as_bool()).unwrap_or(true))
        .collect();
    if enabled.is_empty() {
        return Err(AppError::BadRequest(
            "Enable at least one time slot with pricing".into(),
        ));
    }
    for (i, offer) in enabled.iter().enumerate() {
        let from = validate_clock(offer.get("hallFrom"), &format!("slotOffers[{i}].hallFrom"))?;
        let to = validate_clock(offer.get("hallTo"), &format!("slotOffers[{i}].hallTo"))?;
        if to <= from {
            return Err(AppError::BadRequest(format!(
                "slotOffers[{i}] end time must be after its start time"
            )));
        }
        let offer_ac = offer
            .get("offerAc")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        validate_ac_options(offer, from, to)?;
        if offer_ac && !has_ac {
            return Err(AppError::BadRequest(
                "AC pricing requires the AC facility".into(),
            ));
        }
        if offer
            .get("offerNoAc")
            .and_then(|v| v.as_bool())
            .unwrap_or(true)
        {
            whole_number(
                offer.get("priceNoAc"),
                &format!("slotOffers[{i}].priceNoAc"),
                0,
                100_000_000,
            )?;
        }
        if offer_ac {
            whole_number(
                offer.get("priceAc"),
                &format!("slotOffers[{i}].priceAc"),
                0,
                100_000_000,
            )?;
        }
        for field in ["discountNoAcPct", "discountAcPct"] {
            optional_whole_number(offer.get(field), field, 0, 99)?;
        }
    }
    let payment = pkg
        .get("payment")
        .ok_or_else(|| AppError::BadRequest("package.payment is required".into()))?;
    match payment
        .get("advanceType")
        .and_then(|v| v.as_str())
        .unwrap_or("fixed")
    {
        "fixed" => {
            whole_number(
                payment.get("advanceFixed"),
                "payment.advanceFixed",
                0,
                100_000_000,
            )?;
            optional_whole_number(payment.get("advancePct"), "payment.advancePct", 0, 100)?;
        }
        "percent" => {
            whole_number(payment.get("advancePct"), "payment.advancePct", 0, 100)?;
            optional_whole_number(
                payment.get("advanceFixed"),
                "payment.advanceFixed",
                0,
                100_000_000,
            )?;
        }
        other => {
            return Err(AppError::BadRequest(format!(
                "payment.advanceType must be fixed or percent (got {other})"
            )));
        }
    }
    whole_number(payment.get("fullDueDays"), "payment.fullDueDays", 0, 3650)?;
    whole_number(pkg.get("bookWindowMonths"), "bookWindowMonths", 1, 36)?;
    whole_number(pkg.get("minNoticeDays"), "minNoticeDays", 0, 365)?;
    validate_policy_rules(
        pkg.get("cancelRules").unwrap_or(&Value::Array(vec![])),
        "cancelRules",
    )?;
    validate_policy_rules(
        pkg.get("rescheduleRules").unwrap_or(&Value::Array(vec![])),
        "rescheduleRules",
    )?;
    validate_deduction_basis(pkg.get("deductionBasis"))?;
    Ok(())
}

pub(crate) async fn load_hall_package(
    tx: &mut sqlx::PgConnection,
    hall_id: Uuid,
) -> AppResult<Option<Value>> {
    let row = sqlx::query(
        r#"SELECT rev.package AS package
           FROM business_halls h
           LEFT JOIN business_hall_package_revisions rev ON rev.id = h."packageRevisionId"
           WHERE h.id = $1"#,
    )
    .bind(hall_id)
    .fetch_optional(&mut *tx)
    .await?;
    match row {
        None => Ok(None),
        Some(r) => Ok(r.try_get("package")?),
    }
}

pub(crate) fn ensure_package_window(pkg: Option<&Value>, start: DateTime<Utc>) -> AppResult<()> {
    if let Some(pkg) = pkg {
        enforce_booking_window(pkg, start, Utc::now())?;
    }
    Ok(())
}

#[derive(Deserialize)]
struct CalQuery {
    from: String,
    to: String,
}

async fn get_calendar(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
    Query(q): Query<CalQuery>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut conn = state.db.acquire().await?;
    require_perm(
        &mut *conn,
        business_id,
        Some(hall_id),
        uid,
        Perm::HallCalendar,
    )
    .await?;
    service_plans::require_calendar(&mut conn, business_id, false).await?;
    let from = parse_ts(&q.from)?;
    let to = parse_ts(&q.to)?;
    if to <= from {
        return Err(AppError::BadRequest("to must be after from".into()));
    }
    let tz: String =
        sqlx::query_scalar(r#"SELECT timezone FROM business_hall_venue WHERE "businessId" = $1"#)
            .bind(business_id)
            .fetch_optional(&mut *conn)
            .await?
            .unwrap_or_else(|| "Asia/Kolkata".into());

    let blocks = sqlx::query(
        r#"SELECT to_jsonb(b) || jsonb_build_object('offlineBookingId', o.id) AS data
           FROM hall_calendar_blocks b LEFT JOIN hall_offline_bookings o ON o.id=b.id
           WHERE b."businessId" = $1
             AND (b."hallId" = $2 OR b."hallId" IS NULL)
             AND b."startAt" < $4 AND b."endAt" > $3
           ORDER BY b."startAt""#,
    )
    .bind(business_id)
    .bind(hall_id)
    .bind(from)
    .bind(to)
    .fetch_all(&mut *conn)
    .await?;

    let reservations = sqlx::query(
        r#"SELECT to_jsonb(r) AS data FROM hall_reservations r
           WHERE r."hallId" = $1 AND r."businessId" = $4
             AND r.status IN ('HELD','CONFIRMED')
             AND (r.status = 'CONFIRMED' OR r."expiresAt" > NOW())
             AND r."startAt" < $3 AND r."endAt" > $2
           ORDER BY r."startAt""#,
    )
    .bind(hall_id)
    .bind(from)
    .bind(to)
    .bind(business_id)
    .fetch_all(&mut *conn)
    .await?;

    let hall = sqlx::query(
        r#"SELECT "packageSaved",
           (SELECT package FROM business_hall_package_revisions WHERE id = h."packageRevisionId") AS package
           FROM business_halls h WHERE h.id = $1"#,
    )
    .bind(hall_id)
    .fetch_optional(&mut *conn)
    .await?
    .ok_or_else(|| AppError::NotFound("Hall not found".into()))?;

    Ok(Json(json!({
        "venueTimezone": tz,
        "timezoneLabel": "Times shown in IST (Kolkata)",
        "packageSaved": hall.get::<bool,_>("packageSaved"),
        "package": hall.try_get::<Option<Value>,_>("package").ok().flatten(),
        "blocks": blocks.iter().map(|r| r.get::<Value,_>("data")).collect::<Vec<_>>(),
        "reservations": reservations.iter().map(|r| r.get::<Value,_>("data")).collect::<Vec<_>>(),
        "from": from,
        "to": to,
    })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BlockBody {
    start_at: String,
    end_at: String,
    #[serde(default = "default_offline")]
    reason: String,
    #[serde(default)]
    notes: String,
}
fn default_offline() -> String {
    "offline".into()
}

async fn create_block(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<BlockBody>,
) -> AppResult<Json<Value>> {
    create_block_inner(state, user, business_id, Some(hall_id), body).await
}

async fn create_venue_block(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business_id): Path<Uuid>,
    Json(body): Json<BlockBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, None, uid, Perm::Owner).await?;
    create_block_inner(state, user, business_id, None, body).await
}

async fn create_block_inner(
    state: AppState,
    user: AuthUser,
    business_id: Uuid,
    hall_id: Option<Uuid>,
    body: BlockBody,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    if let Some(hid) = hall_id {
        require_perm(&state.db, business_id, Some(hid), uid, Perm::HallCalendar).await?;
    }
    if !["offline", "temp", "maintenance", "other"].contains(&body.reason.as_str()) {
        return Err(AppError::BadRequest("Invalid block reason".into()));
    }
    let interval = Interval::new(parse_ts(&body.start_at)?, parse_ts(&body.end_at)?)?;
    let mut tx = state.db.begin().await?;
    let lock_ids = match hall_id {
        Some(h) => Some(vec![h]),
        None => None,
    };
    acquire_hall_scope_locks(&mut *tx, business_id, lock_ids.as_deref()).await?;
    // Operator removal takes these same locks. Re-read membership after waiting.
    require_perm(&mut *tx, business_id, hall_id, uid, Perm::HallCalendar).await?;
    service_plans::require_calendar(&mut tx, business_id, true).await?;
    availability_check(&mut *tx, business_id, hall_id, interval, None).await?;
    let id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO hall_calendar_blocks
           (id, "businessId", "hallId", "startAt", "endAt", reason, notes, "createdBy")
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8)"#,
    )
    .bind(id)
    .bind(business_id)
    .bind(hall_id)
    .bind(interval.start)
    .bind(interval.end)
    .bind(&body.reason)
    .bind(body.notes.trim())
    .bind(uid)
    .execute(&mut *tx)
    .await?;
    write_audit(
        &mut *tx,
        business_id,
        hall_id,
        "block",
        &id.to_string(),
        "create",
        uid,
        json!({"reason": body.reason}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, hall_id).await?;
    tx.commit().await?;
    service_plans::notify_calendar(&state, business_id);
    Ok(Json(json!({"id": id, "releasedAt": null})))
}

async fn release_block(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, block_id)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let block = sqlx::query(
        r#"SELECT "hallId" FROM hall_calendar_blocks
           WHERE id = $1 AND "businessId" = $2"#,
    )
    .bind(block_id)
    .bind(business_id)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Block not found".into()))?;
    let hall_id: Option<Uuid> = block.get("hallId");
    let perm = if hall_id.is_some() {
        Perm::HallCalendar
    } else {
        Perm::Owner
    };
    require_perm(&state.db, business_id, hall_id, uid, perm).await?;
    let mut tx = state.db.begin().await?;
    let lock = hall_id.map(|h| vec![h]);
    acquire_hall_scope_locks(&mut *tx, business_id, lock.as_deref()).await?;
    require_perm(&mut *tx, business_id, hall_id, uid, perm).await?;
    service_plans::require_calendar(&mut tx, business_id, true).await?;
    let result = sqlx::query(
        r#"UPDATE hall_calendar_blocks
           SET "releasedAt" = NOW(), "releasedBy" = $2
           WHERE id = $1 AND "releasedAt" IS NULL AND "businessId" = $3
                 AND "hallId" IS NOT DISTINCT FROM $4
                 AND NOT EXISTS (SELECT FROM hall_offline_bookings WHERE id=$1)"#,
    )
    .bind(block_id)
    .bind(uid)
    .bind(business_id)
    .bind(hall_id)
    .execute(&mut *tx)
    .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::Conflict("Block already released".into()));
    }
    write_audit(
        &mut *tx,
        business_id,
        hall_id,
        "block",
        &block_id.to_string(),
        "release",
        uid,
        json!({}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, hall_id).await?;
    tx.commit().await?;
    service_plans::notify_calendar(&state, business_id);
    Ok(Json(json!({"id": block_id, "released": true})))
}

async fn list_operators(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let rows = sqlx::query(
        r#"SELECT jsonb_build_object(
             'userId', o."userId", 'name', u.name, 'phoneNumber', u."phoneNumber",
             'planAllowed', o."userId" IN (SELECT user_id FROM service_operator_seats($2))
           ) AS data
           FROM business_hall_operators o
           JOIN users u ON u.id = o."userId"
           JOIN business_halls h ON h.id = o."hallId"
           WHERE o."hallId" = $1 AND h."businessId" = $2"#,
    )
    .bind(hall_id)
    .bind(business_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(|r| r.get("data")).collect()))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct OpBody {
    user_id: Uuid,
}

async fn add_operator(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<OpBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let mut tx = state.db.begin().await?;
    // Business, then venue, then this hall, before the operator row and its audit foreign keys.
    acquire_hall_scope_locks(&mut *tx, business_id, Some(&[hall_id])).await?;
    require_perm(&mut *tx, business_id, Some(hall_id), uid, Perm::Owner).await?;
    if body.user_id == uid {
        return Err(AppError::BadRequest("You already own this hall".into()));
    }
    service_plans::check_operator(&mut tx, business_id, body.user_id).await?;
    let result = sqlx::query(
        r#"INSERT INTO business_hall_operators ("hallId", "userId")
           SELECT $1, id FROM users WHERE id = $2
           ON CONFLICT DO NOTHING"#,
    )
    .bind(hall_id)
    .bind(body.user_id)
    .execute(&mut *tx)
    .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::Conflict(
            "User unavailable or already assigned to this hall".into(),
        ));
    }
    write_audit(
        &mut *tx,
        business_id,
        Some(hall_id),
        "operator",
        &body.user_id.to_string(),
        "add",
        uid,
        json!({}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(hall_id)).await?;
    tx.commit().await?;
    crate::businesses::business_changed(&state, business_id, [body.user_id]);
    Ok(Json(json!({"ok": true})))
}

async fn remove_operator(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id, user_id)): Path<(Uuid, Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut *tx, business_id, Some(&[hall_id])).await?;
    require_perm(&mut *tx, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let result = sqlx::query(
        r#"DELETE FROM business_hall_operators o
           USING business_halls h
           WHERE o."hallId" = h.id AND o."hallId" = $1 AND o."userId" = $2
             AND h."businessId" = $3"#,
    )
    .bind(hall_id)
    .bind(user_id)
    .bind(business_id)
    .execute(&mut *tx)
    .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::NotFound("Hall operator not found".into()));
    }
    write_audit(
        &mut *tx,
        business_id,
        Some(hall_id),
        "operator",
        &user_id.to_string(),
        "remove",
        uid,
        json!({}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(hall_id)).await?;
    tx.commit().await?;
    crate::businesses::business_changed(&state, business_id, [user_id]);
    Ok(Json(json!({"ok": true})))
}

async fn list_media(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::HallPhotos).await?;
    let rows = sqlx::query(
        r#"SELECT to_jsonb(m) AS data FROM business_hall_media m
           JOIN business_halls h ON h.id = m."hallId"
           WHERE m."hallId" = $1 AND h."businessId" = $2
           ORDER BY m."sortOrder", m."createdAt""#,
    )
    .bind(hall_id)
    .bind(business_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(|r| r.get("data")).collect()))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MediaBody {
    url: String,
    #[serde(default)]
    sort_order: i32,
}

async fn add_media(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id)): Path<(Uuid, Uuid)>,
    Json(body): Json<MediaBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let url = body.url.trim();
    if url.is_empty() || url.len() > 2000 {
        return Err(AppError::BadRequest("Media URL is required".into()));
    }
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut *tx, business_id, Some(&[hall_id])).await?;
    require_perm(&mut *tx, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let before = service_plans::usage(&mut tx, business_id).await?;
    let id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO business_hall_media (id, "hallId", url, "sortOrder")
           SELECT $1, $2, $3, $4 FROM business_halls
           WHERE id = $2 AND "businessId" = $5 AND "archivedAt" IS NULL"#,
    )
    .bind(id)
    .bind(hall_id)
    .bind(url)
    .bind(body.sort_order)
    .bind(business_id)
    .execute(&mut *tx)
    .await?;
    service_plans::check_changes(&mut tx, business_id, before).await?;
    write_audit(
        &mut *tx,
        business_id,
        Some(hall_id),
        "media",
        &id.to_string(),
        "add",
        uid,
        json!({"url": url}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(hall_id)).await?;
    tx.commit().await?;
    Ok(Json(json!({"id": id, "url": url})))
}

async fn remove_media(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business_id, hall_id, media_id)): Path<(Uuid, Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business_id, Some(hall_id), uid, Perm::Owner).await?;
    let mut tx = state.db.begin().await?;
    acquire_hall_scope_locks(&mut *tx, business_id, Some(&[hall_id])).await?;
    require_perm(&mut *tx, business_id, Some(hall_id), uid, Perm::Owner).await?;
    sqlx::query(
        r#"DELETE FROM business_hall_media m
           USING business_halls h
           WHERE m.id = $1 AND m."hallId" = $2 AND h.id = m."hallId" AND h."businessId" = $3"#,
    )
    .bind(media_id)
    .bind(hall_id)
    .bind(business_id)
    .execute(&mut *tx)
    .await?;
    write_audit(
        &mut *tx,
        business_id,
        Some(hall_id),
        "media",
        &media_id.to_string(),
        "remove",
        uid,
        json!({}),
    )
    .await?;
    bump_hall_caches(&mut tx, business_id, Some(hall_id)).await?;
    tx.commit().await?;
    Ok(Json(json!({"ok": true})))
}

fn parse_ts(value: &str) -> AppResult<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(value)
        .map(|d| d.with_timezone(&Utc))
        .map_err(|_| AppError::BadRequest("Timestamps must be RFC3339 with timezone".into()))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DiscoverQuery {
    city_id: Option<Uuid>,
    district_id: Option<String>,
    day: Option<NaiveDate>,
}

/// Customer discovery: active halls with a saved package on verified HALL businesses.
async fn discover_halls(
    State(state): State<AppState>,
    _user: AuthUser,
    Query(q): Query<DiscoverQuery>,
) -> AppResult<Json<Vec<Value>>> {
    const PAGE_SIZE: usize = 100;
    let mut offset = 0i64;
    let mut results = Vec::new();
    loop {
        let rows = sqlx::query(&format!(
            r#"SELECT jsonb_build_object(
             'hallId', h.id,
             'hallName', h.name,
             'spaceType', h."spaceType",
             'coverImageUrl', h."coverImageUrl",
             'businessId', b.id,
             'businessName', b.name,
             'location', b.location,
             'cityId', b."cityId",
             'venueTimezone', COALESCE(v.timezone, 'Asia/Kolkata'),
             'timezoneLabel', 'Times shown in IST (Kolkata)',
             'capacity', pr.package->'capacity',
             'facilities', pr.package->'facilities',
             'events', pr.package->'events',
             'slotOffers', pr.package->'slotOffers',
             'parking', COALESCE(v."commonParking", '{{}}'::jsonb)
           ) AS data, h.id AS hall_id, b.id AS business_id,
             CASE WHEN $2::date IS NOT NULL THEN pr.package END AS package
           FROM business_halls h
           JOIN businesses b ON b.id = h."businessId"
           JOIN business_hall_package_revisions pr ON pr.id = h."packageRevisionId"
           LEFT JOIN business_hall_venue v ON v."businessId" = b.id
           WHERE {OFFERS_HALL}
             AND b.status = 'VERIFIED'
             AND h."archivedAt" IS NULL
             AND h."listingActive" = true
             AND h."packageSaved" = true
             AND ($1::uuid IS NULL OR b."cityId" = $1)
             AND ($5::text IS NULL OR EXISTS (
                 SELECT FROM hiring_locations d
                 LEFT JOIN cities c ON b."locationId" IS NULL AND c.id=b."cityId" AND c."isActive"
                 LEFT JOIN verification_city_places city ON city.city_id=c.id
                 LEFT JOIN hiring_locations p ON p.id=coalesce(b."locationId",city.place_id)
                     AND p.kind='PLACE' AND p."isActive"
                 WHERE d.id=$5 AND d.kind='DISTRICT' AND d."isActive"
                   AND (p."districtId"=d.id OR (
                       city.place_id IS NULL AND lower(btrim(c.name))=lower(d.name)
                       AND lower(d."stateName")=CASE lower(btrim(c.state))
                           WHEN 'keralam' THEN 'kerala' ELSE lower(btrim(c.state)) END
                   ))
             ))
           ORDER BY COALESCE((SELECT MAX(CASE g.tier WHEN 'PRO' THEN 2 ELSE 1 END)
                    FROM platform_plan_grants g WHERE g.user_id=b."ownerId"
                      AND g.family='SERVICE' AND g.valid_until>NOW()),0) DESC,
                    b.name, h."hallNumber", h.id
           LIMIT $3 OFFSET $4"#,
        ))
        .bind(q.city_id)
        .bind(q.day)
        .bind(PAGE_SIZE as i64)
        .bind(offset)
        .bind(q.district_id.as_deref())
        .fetch_all(&state.db)
        .await?;
        let Some(day) = q.day else {
            return Ok(Json(rows.iter().map(|r| r.get("data")).collect()));
        };

        let page_len = rows.len();
        let mut slots = Vec::new();
        let mut offers = Vec::new();
        let mut halls = Vec::<Value>::with_capacity(rows.len());
        for row in rows {
            let hall_id = row.get("hall_id");
            let business_id = row.get("business_id");
            let package: Value = row.get("package");
            for offer in package["slotOffers"].as_array().into_iter().flatten() {
                let Some(interval) = customer::slot_interval(offer, day) else {
                    continue;
                };
                match customer::check_slot_window(&package, interval) {
                    Ok(()) => {
                        slots.push((business_id, hall_id, interval));
                        offers.push((halls.len(), offer.clone()));
                    }
                    Err(AppError::Conflict(_) | AppError::BadRequest(_)) => continue,
                    Err(error) => return Err(error),
                }
            }
            let mut hall: Value = row.get("data");
            hall["slotOffers"] = json!([]);
            halls.push(hall);
        }

        if !slots.is_empty() {
            let mut conn = state.db.acquire().await?;
            let conflicts = availability::hall_conflicts(&mut conn, &slots, None).await?;
            for ((hall_index, offer), conflict) in offers.into_iter().zip(conflicts) {
                if conflict == 0 {
                    halls[hall_index]["slotOffers"]
                        .as_array_mut()
                        .expect("discovery slot offers are initialized as an array")
                        .push(offer);
                }
            }
        }
        halls.retain(|hall| {
            hall["slotOffers"]
                .as_array()
                .is_some_and(|offers| !offers.is_empty())
        });
        results.extend(halls.into_iter().take(PAGE_SIZE - results.len()));
        if page_len < PAGE_SIZE || results.len() == PAGE_SIZE {
            return Ok(Json(results));
        }
        offset += page_len as i64;
    }
}
