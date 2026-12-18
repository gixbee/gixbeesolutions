//! Admin-assisted Instant Help requests use the same booking, credit ledger,
//! presence checks and transaction outbox as a worker's own acceptance.
mod workers;

use axum::{
    extract::{Path, Query, State},
    http::header::{HeaderMap, CACHE_CONTROL},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{postgres::PgRow, Postgres, Row, Transaction};
use uuid::Uuid;

use crate::{
    billing::{consume_at_cost, get_credits_per_accept, refund_credit},
    common::pagination::checked_pagination,
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
    workers::sync_worker_availability,
};

type PrivateResponse = AppResult<(HeaderMap, Json<Value>)>;

fn private(value: Value) -> PrivateResponse {
    let mut headers = HeaderMap::new();
    headers.insert(CACHE_CONTROL, "private, no-store".parse().unwrap());
    Ok((headers, Json(value)))
}

fn not_found() -> AppError {
    AppError::NotFound("Instant job not found".into())
}

fn changed() -> AppError {
    AppError::Conflict(
        "This job changed or cannot be updated at this stage. Refresh the job.".into(),
    )
}

fn can_assign(row: &PgRow) -> bool {
    !row.get::<bool, _>("locked")
        && !row.get::<bool, _>("pending")
        && matches!(row.get::<&str, _>("stage"), "REQUESTED" | "ACCEPTED")
}

fn can_cancel(row: &PgRow) -> bool {
    !row.get::<bool, _>("locked")
        && matches!(
            row.get::<&str, _>("stage"),
            "REQUESTED" | "ACCEPTED" | "ARRIVED"
        )
}

pub(super) async fn detail(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> PrivateResponse {
    require_admin_page(&user, "bookings")?;
    let contact = require_admin_page(&user, "users").is_ok();
    let directory = require_admin_page(&user, "workers").is_ok();
    let row = sqlx::query(include_str!("detail.sql"))
        .bind(id)
        .bind(contact)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(not_found)?;
    let mut detail: Value = row.get("detail");
    detail["canAssign"] = json!(directory && can_assign(&row));
    detail["canCancel"] = json!(can_cancel(&row));
    if let Some(uid) = row
        .get::<Option<Uuid>, _>("operatorId")
        .filter(|_| directory)
    {
        detail["worker"] = workers::profile(
            &state,
            uid,
            row.get::<Option<&str>, _>("skill").unwrap_or_default(),
            contact,
        )
        .await?
        .unwrap_or(Value::Null);
    } else {
        detail["worker"] = Value::Null;
    }
    private(detail)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Search {
    #[serde(default)]
    q: String,
    page: Option<i64>,
    limit: Option<i64>,
}

pub(super) async fn candidates(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Query(search): Query<Search>,
) -> PrivateResponse {
    require_admin_page(&user, "bookings")?;
    require_admin_page(&user, "workers")?;
    if search.q.chars().count() > 100 {
        return Err(AppError::BadRequest(
            "Worker search must be 100 characters or fewer".into(),
        ));
    }
    let (page, limit, offset) = checked_pagination(search.page, search.limit.unwrap_or(10))?;
    let mut result = workers::candidates(
        &state,
        id,
        &search.q,
        limit,
        offset,
        require_admin_page(&user, "users").is_ok(),
    )
    .await?;
    result["page"] = json!(page);
    result["limit"] = json!(limit);
    private(result)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Change {
    version: i64,
    reason: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Assignment {
    worker_id: Uuid,
    version: i64,
    reason: String,
}

// The version includes non-admin transitions. Even an ACCEPTED -> ACCEPTED
// reassignment invalidates any dialog that was already open.
async fn lock_job(
    tx: &mut Transaction<'_, Postgres>,
    user: &AuthUser,
    id: Uuid,
    version: i64,
    reason: &str,
) -> AppResult<PgRow> {
    if !(1..=500).contains(&reason.chars().count()) {
        return Err(AppError::BadRequest(
            "Enter a reason of 1 to 500 characters".into(),
        ));
    }
    let row = sqlx::query(
        r#"SELECT b.id, b."operatorId", b."customerId", b.status::text AS stage, b."dispatchVersion",
            b."serviceLat", b."serviceLng", b.skill, b."subSkillIds", b."preferredLanguages",
            b."arrivalOtp", b."completionOtp",
            b."cancelRequestedAt" IS NOT NULL AS pending,
            b."isPaid" OR b."startedAt" IS NOT NULL OR b."workerPaidConfirmed" OR b."customerPaidConfirmed" AS locked,
            (SELECT name FROM users WHERE id=b."operatorId") AS previous_name
            FROM bookings b WHERE b.id=$1 AND b.type='INSTANT' FOR UPDATE OF b"#,
    ).bind(id).fetch_optional(&mut **tx).await?.ok_or_else(not_found)?;
    if row.get::<i64, _>("dispatchVersion") != version {
        return Err(changed());
    }
    // Transaction-local so no staff identity can leak into another pooled request.
    let actor = user.username.as_deref().unwrap_or(&user.user_id);
    sqlx::query("SELECT set_config('gixbee.dispatch_actor',$1,true), set_config('gixbee.dispatch_reason',$2,true)")
        .bind(actor).bind(reason).execute(&mut **tx).await?;
    Ok(row)
}

async fn open_offers(tx: &mut Transaction<'_, Postgres>, row: &PgRow) -> AppResult<Vec<Uuid>> {
    if row.get::<&str, _>("stage") != "REQUESTED" {
        return Ok(Vec::new());
    }
    Ok(sqlx::query_scalar(
        "SELECT worker_id FROM booking_offer_recipients WHERE booking_id=$1 AND dismissed_at IS NULL AND expires_at>NOW()"
    ).bind(row.get::<Uuid,_>("id")).fetch_all(&mut **tx).await?)
}

async fn enqueue(
    tx: &mut Transaction<'_, Postgres>,
    id: Uuid,
    kind: &str,
    payload: Value,
) -> AppResult<()> {
    sqlx::query(
        r#"INSERT INTO outbox_events (id, type, "aggregateId", payload) VALUES ($1,$2,$3,$4)"#,
    )
    .bind(Uuid::new_v4())
    .bind(kind)
    .bind(id)
    .bind(payload)
    .execute(&mut **tx)
    .await?;
    Ok(())
}

pub(super) async fn assign(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<Assignment>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "bookings")?;
    require_admin_page(&user, "workers")?;
    let uid = input.worker_id;
    let cost = get_credits_per_accept(&state).await;
    let rate = super::settlement::config_number(&state, "instant_petrol_per_km", 10.0).await;
    let mut tx = state.db.begin().await?;
    // Same lock order as accept(). This also serializes two jobs competing for one worker.
    let name: Option<String> =
        sqlx::query_scalar("SELECT name FROM users WHERE id=$1 FOR NO KEY UPDATE")
            .bind(uid)
            .fetch_optional(&mut *tx)
            .await?
            .ok_or_else(|| AppError::NotFound("Worker not found".into()))?;
    let row = lock_job(&mut tx, &user, id, input.version, input.reason.trim()).await?;
    if !can_assign(&row) {
        return Err(changed());
    }
    let customer = row.get::<Uuid, _>("customerId");
    let previous = row.get::<Option<Uuid>, _>("operatorId");
    let (lat, lng, distance) = workers::validate(&state, &mut tx, &row, uid).await?;
    let offers = open_offers(&mut tx, &row).await?;
    let remaining = consume_at_cost(&mut tx, uid, id, cost).await?;
    if let Some(old) = previous {
        refund_credit(&mut tx, old, id, "REFUND_ADMIN_REASSIGN").await?;
    }
    // A code already seen by a prior worker cannot start or finish this assignment.
    let previous_codes = [
        row.get::<Option<&str>, _>("arrivalOtp"),
        row.get("completionOtp"),
    ];
    let fresh_code = |other: Option<&str>| loop {
        let code = super::generate_otp();
        if !previous_codes.contains(&Some(code.as_str())) && other != Some(code.as_str()) {
            break code;
        }
    };
    let arrival = fresh_code(None);
    let completion = fresh_code(Some(&arrival));
    let version = super::Acceptance {
        worker: uid,
        lat: Some(lat),
        lng: Some(lng),
        distance: Some(distance),
        rate,
        arrival: Some(&arrival),
        completion: Some(&completion),
    }
    .save(&mut tx, id)
    .await?;

    enqueue(
        &mut tx,
        id,
        "booking.accepted",
        json!({
            "bookingId":id, "customerId":customer, "workerId":uid, "operatorName":name,
            "arrivalOtp":arrival,"adminAssigned":true,"previousWorkerId":previous,
            "dispatchVersion":version,"notifyWorkerIds":offers
        }),
    )
    .await?;
    crate::outbox::notify(
        &mut tx,
        id,
        uid,
        "Instant job assigned",
        "The operations team assigned you a job. Open it to review the work and location.",
        json!({"type":"booking_assigned","bookingId":id,"dispatchVersion":version.to_string()}),
    )
    .await?;
    if let Some(old) = previous {
        crate::outbox::notify(&mut tx,id,old,"Instant job reassigned",
            "The operations team reassigned this job. You no longer need to travel to it.",
            json!({"type":"booking_reassigned_away","bookingId":id,"dispatchVersion":version.to_string()})).await?;
    }
    tx.commit().await?;

    // The outbox owns customer and worker updates, including retries. Refresh
    // availability now so a second search doesn't wait for the outbox poller.
    let worker_id = uid.to_string();
    if cost > 0 && remaining == 0 {
        let _ = crate::workers::force_offline(&state, &worker_id).await;
    } else {
        sync_worker_availability(&state, &worker_id).await;
    }
    if let Some(old) = previous {
        sync_worker_availability(&state, &old.to_string()).await;
    }
    Ok(Json(
        json!({"status":"ACCEPTED","operatorId":uid,"version":version}),
    ))
}

pub(super) async fn cancel(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(change): Json<Change>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "bookings")?;
    let reason = change.reason.trim();
    let mut tx = state.db.begin().await?;
    let row = lock_job(&mut tx, &user, id, change.version, reason).await?;
    if !can_cancel(&row) {
        return Err(changed());
    }
    let worker = row.get::<Option<Uuid>, _>("operatorId");
    let customer = row.get::<Uuid, _>("customerId");
    let name = row.get::<Option<&str>, _>("previous_name");
    let offers = open_offers(&mut tx, &row).await?;
    let version:i64 = sqlx::query_scalar(
        r#"UPDATE bookings SET status='CANCELLED',"cancellationReason"=$2,"cancelRequestedAt"=NULL,
             "arrivalOtp"=NULL,"completionOtp"=NULL,"updatedAt"=NOW() WHERE id=$1 RETURNING "dispatchVersion""#
    ).bind(id).bind(reason).fetch_one(&mut *tx).await?;
    if let Some(uid) = worker {
        refund_credit(&mut tx, uid, id, "REFUND_ADMIN_CANCEL").await?;
    }
    enqueue(
        &mut tx,
        id,
        "booking.cancelled",
        json!({
            "bookingId":id,"customerId":customer,"operatorId":worker,"operatorName":name,
            "source":"admin","reason":reason,"notifyWorkerIds":offers,"dispatchVersion":version
        }),
    )
    .await?;
    tx.commit().await?;
    let worker_id = worker.map(|uid| uid.to_string());
    super::cancel::publish_cancelled(
        &state,
        &id.to_string(),
        worker_id.as_deref(),
        name,
        Some(&customer.to_string()),
    )
    .await;
    Ok(Json(json!({"status":"CANCELLED","version":version})))
}
