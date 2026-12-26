use axum::{
    extract::{Path, Query, State},
    routing::{get, patch, post},
    Json, Router,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::Row;
use uuid::Uuid;

pub mod cancel;
mod dispatch;
pub mod progress;
mod ratings;
mod settlement;

pub use cancel::timeout_cancel_booking;

async fn live_worker_location(state: &AppState, worker: &str) -> Option<(f64, f64)> {
    tokio::time::timeout(
        OPTIONAL_REDIS_TIMEOUT,
        state.redis.get_worker_location(worker),
    )
    .await
    .ok()?
    .ok()
    .flatten()
}

pub async fn rebroadcast_booking(state: &AppState, booking_id: &str) -> AppResult<(bool, usize)> {
    let bid = Uuid::parse_str(booking_id)?;
    let row = sqlx::query(
        r#"SELECT "customerId", "operatorId", skill, "subSkillIds", "serviceLocation", "serviceLat", "serviceLng",
                  amount, type::text AS type, status::text AS status, description,
                  "arrivalOtp", "completionOtp", "preferredLanguages", "createdAt"
           FROM bookings WHERE id = $1"#,
    )
    .bind(bid)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Booking not found".into()))?;

    if row.get::<String, _>("status") != "REQUESTED"
        || row
            .try_get::<Option<Uuid>, _>("operatorId")
            .ok()
            .flatten()
            .is_some()
        || row.get::<String, _>("type") != "INSTANT"
    {
        return Ok((false, 0));
    }

    let customer_id = row.get::<Uuid, _>("customerId").to_string();
    let skill = row.get::<String, _>("skill");
    let ids = row.get::<Vec<Uuid>, _>("subSkillIds");
    let service_lat = row
        .try_get::<Option<rust_decimal::Decimal>, _>("serviceLat")
        .ok()
        .flatten()
        .and_then(|d| d.to_string().parse::<f64>().ok())
        .unwrap_or(0.0);
    let service_lng = row
        .try_get::<Option<rust_decimal::Decimal>, _>("serviceLng")
        .ok()
        .flatten()
        .and_then(|d| d.to_string().parse::<f64>().ok())
        .unwrap_or(0.0);
    let preferred_langs = parse_preferred_languages(
        row.try_get::<Option<String>, _>("preferredLanguages")
            .ok()
            .flatten(),
    );

    let already_notified: std::collections::HashSet<String> = sqlx::query_scalar::<_, Uuid>(
        "SELECT worker_id FROM booking_offer_recipients WHERE booking_id=$1",
    )
    .bind(bid)
    .fetch_all(&state.db)
    .await?
    .into_iter()
    .map(|id| id.to_string())
    .collect();
    let nearby_ids = workers::find_broadcast_target_ids(
        state,
        &customer_id,
        DispatchSkills {
            trade: &skill,
            ids: &ids,
        },
        service_lat,
        service_lng,
        &preferred_langs,
        workers::REBROADCAST_RADIUS_STRETCH,
    )
    .await?;
    let fresh_ids: Vec<String> = nearby_ids
        .into_iter()
        .filter(|id| !already_notified.contains(id))
        .collect();

    if fresh_ids.is_empty() {
        notify_search_expanded(state, &customer_id, booking_id, 0).await;
        return Ok((true, 0));
    }

    let customer_name: Option<String> =
        sqlx::query_scalar(r#"SELECT split_part(trim(name), ' ', 1) FROM users WHERE id = $1"#)
            .bind(Uuid::parse_str(&customer_id)?)
            .fetch_optional(&state.db)
            .await?
            .flatten();

    let notified_at = chrono::Utc::now().to_rfc3339();
    let arrival_otp = row
        .get::<Option<String>, _>("arrivalOtp")
        .unwrap_or_default();
    let completion_otp = row
        .get::<Option<String>, _>("completionOtp")
        .unwrap_or_default();
    let amount = row
        .try_get::<Option<rust_decimal::Decimal>, _>("amount")
        .ok()
        .flatten()
        .map(|d| d.to_string().parse::<f64>().unwrap_or(0.0))
        .unwrap_or(0.0);

    let outbox_payload = json!({
        "bookingId": booking_id,
        "customerId": customer_id,
        "customerName": customer_name,
        "skill": skill,
        "subSkillIds": ids,
        "serviceLocation": row.get::<Option<String>, _>("serviceLocation"),
        "serviceLat": service_lat,
        "serviceLng": service_lng,
        "amount": amount,
        "description": row.get::<Option<String>, _>("description"),
        "preferredLanguages": preferred_langs,
        "createdAt": row
            .try_get::<Option<chrono::DateTime<chrono::Utc>>, _>("createdAt")
            .ok()
            .flatten()
            .map(|t| t.to_rfc3339())
            .unwrap_or_else(|| notified_at.clone()),
        "notifiedAt": notified_at,
        "arrivalOtp": arrival_otp,
        "completionOtp": completion_otp,
        "attempt": 2,
    });
    let mut tx = state.db.begin().await?;
    let still_open = sqlx::query_scalar::<_, Uuid>(
        r#"SELECT id FROM bookings
           WHERE id=$1 AND status='REQUESTED' AND "operatorId" IS NULL
             AND "createdAt" + INTERVAL '180 seconds' > NOW()
           FOR UPDATE"#,
    )
    .bind(bid)
    .fetch_optional(&mut *tx)
    .await?;
    if still_open.is_none() {
        return Ok((false, 0));
    }
    let notified = save_broadcast(&mut tx, bid, &fresh_ids, outbox_payload).await?;
    tx.commit().await?;

    notify_search_expanded(state, &customer_id, booking_id, notified).await;
    Ok((true, notified))
}

async fn notify_search_expanded(state: &AppState, customer: &str, booking: &str, notified: usize) {
    let payload = json!({
        "bookingId": booking,
        "id": booking,
        "newWorkersNotified": notified,
    });
    state
        .realtime
        .emit_to_user(customer, "booking_search_expanded", &payload)
        .await;
}

fn parse_preferred_languages(raw: Option<String>) -> Vec<String> {
    raw.map(|s| {
        s.split(',')
            .map(|part| part.trim().to_string())
            .filter(|part| !part.is_empty())
            .collect()
    })
    .unwrap_or_default()
}

use crate::billing::consume_credit;
use crate::common::money::DEFAULT_BOOKING_PAYMENT_METHOD;
use crate::common::pg::BOOKING_COLS;
use crate::error::{AppError, AppResult};
use crate::middleware::auth::{require_admin_page, AuthUser};
use crate::redis::OPTIONAL_REDIS_TIMEOUT;
use crate::state::AppState;
use crate::workers::{self, DispatchSkills};
use cancel::{
    approve_cancel_request, assert_participant, cancel_booking, decline_cancel_request,
    request_cancel, withdraw_cancel_request, CancelOptions,
};

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/", post(create))
        .route("/instant", post(create_instant))
        .route("/my", get(list_my))
        .route("/pending", get(list_pending))
        .route("/me/late-cancel-compensation", get(late_cancel_quote))
        .route("/admin/all", get(admin_list))
        .route("/admin/instant/{id}", get(dispatch::detail))
        .route("/admin/instant/{id}/workers", get(dispatch::candidates))
        .route("/admin/instant/{id}/assign", post(dispatch::assign))
        .route("/admin/instant/{id}/cancel", post(dispatch::cancel))
        .route("/admin/disputes", get(admin_disputes))
        .route("/admin/disputes/{id}/resolve", patch(admin_resolve_dispute))
        .route("/{id}/accept", patch(accept))
        .route("/{id}/reject", patch(reject))
        .route("/{id}/cancel", patch(cancel))
        .route("/{id}/cancel-request", patch(cancel_request))
        .route("/{id}/cancel-approve", patch(cancel_approve))
        .route("/{id}/cancel-decline", patch(cancel_decline))
        .route("/{id}/cancel-request-withdraw", patch(cancel_withdraw))
        .route("/{id}/arrive", patch(arrive))
        .route("/{id}/arrival", post(arrival_otp))
        .route("/{id}/complete", patch(complete))
        .route("/{id}/completion", post(completion_otp))
        .route(
            "/{id}/refresh-completion-otp",
            patch(refresh_completion_otp),
        )
        .route("/{id}/mark-paid", patch(mark_paid))
        .route("/{id}/status", get(get_status).patch(update_status))
        .route("/{id}/rating", post(submit_worker_rating))
        .route("/{id}/rate-customer", post(rate_customer))
        .route("/{id}/dispute", post(submit_dispute))
        .route("/{id}", get(get_one))
}

#[derive(Deserialize, Serialize)]
struct SkillSelection {
    // Omitted fields preserve existing clientRequestId fingerprints and
    // category-only requests from versions before skill selection.
    #[serde(skip_serializing_if = "Option::is_none")]
    subSkillIds: Option<Vec<Uuid>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    otherIssue: Option<String>,
}

impl SkillSelection {
    fn specified(&self) -> bool {
        self.subSkillIds.is_some() || self.otherIssue.is_some()
    }

    fn requested<'a>(&'a self, trade: &'a str) -> DispatchSkills<'a> {
        DispatchSkills {
            trade,
            ids: self.subSkillIds.as_deref().unwrap_or_default(),
        }
    }

    async fn description(
        &self,
        db: &sqlx::PgPool,
        trade: &str,
        notes: Option<String>,
    ) -> AppResult<Option<String>> {
        if !self.specified() {
            return Ok(notes);
        }
        let ids = self.requested(trade).ids;
        let issue = self.otherIssue.as_deref().map(str::trim);
        match (ids.is_empty(), issue) {
            (true, None | Some("")) => {
                return Err(AppError::BadRequest(
                    "Select a skill or describe the issue under Other.".into(),
                ))
            }
            (false, Some(_)) => {
                return Err(AppError::BadRequest(
                    "Other cannot be combined with selected skills.".into(),
                ))
            }
            _ => {}
        }
        let labels = crate::master_entries::validate_sub_skills(db, trade, ids).await?;
        // Keep a readable snapshot for existing clients even if a label changes.
        let mut description = match issue {
            Some(issue) => format!("Other: {issue}"),
            None => labels.join(", "),
        };
        if let Some(note) = notes.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
            description.push('\n');
            description.push_str(note);
        }
        Ok(Some(description))
    }
}

#[derive(Deserialize)]
struct CreateBooking {
    workerId: Option<String>,
    skill: Option<String>,
    serviceLocation: Option<String>,
    serviceLat: Option<f64>,
    serviceLng: Option<f64>,
    scheduledAt: Option<String>,
    amount: Option<f64>,
    r#type: Option<String>,
    addressId: Option<String>,
    paymentMethod: Option<String>,
    description: Option<String>,
    #[serde(flatten)]
    selection: SkillSelection,
}

async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<CreateBooking>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let id = Uuid::new_v4();
    let operator_id = body.workerId.as_deref().map(Uuid::parse_str).transpose()?;
    let booking_type = body.r#type.as_deref().unwrap_or("CUSTOM");
    let trade = body.skill.as_deref().unwrap_or_default();
    if body.selection.specified() && booking_type != "INSTANT" {
        return Err(AppError::BadRequest(
            "Skill selection requires an instant booking.".into(),
        ));
    }
    let description = body
        .selection
        .description(&state.db, trade, body.description)
        .await?;
    let requested = body.selection.requested(trade);
    let mut tx = state.db.begin().await?;
    if let Some(worker) = operator_id {
        if body.selection.specified() {
            sqlx::query("SELECT id FROM users WHERE id=$1 FOR NO KEY UPDATE")
                .bind(worker)
                .fetch_one(&mut *tx)
                .await?;
            workers::require_instant_eligibility(&mut tx, worker, requested).await?;
        } else if sqlx::query_scalar::<_, bool>(
            "SELECT user_access_blocked($1, 'earn_hourly') OR NOT worker_job_enabled($1,$2)",
        )
            .bind(worker)
            .bind(trade)
            .fetch_one(&mut *tx)
            .await?
        {
            return Err(AppError::Conflict("This worker is unavailable.".into()));
        }
    }
    sqlx::query(
        r#"
        INSERT INTO bookings (id, "customerId", "operatorId", skill, "serviceLocation", "serviceLat", "serviceLng",
            amount, type, status, "paymentMethod", "addressId", "scheduledAt", description, "subSkillIds")
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9::text::bookings_type_enum, 'REQUESTED',
                $10, $11, COALESCE($12::timestamptz, NOW()), $13, $14)
        "#,
    )
    .bind(id)
    .bind(uid)
    .bind(operator_id)
    .bind(body.skill.as_deref())
    .bind(body.serviceLocation.as_deref())
    .bind(body.serviceLat)
    .bind(body.serviceLng)
    .bind(body.amount)
    .bind(booking_type)
    .bind(body.paymentMethod.as_deref().unwrap_or(DEFAULT_BOOKING_PAYMENT_METHOD))
    .bind(body.addressId.as_deref())
    .bind(body.scheduledAt.as_deref())
    .bind(description)
    .bind(requested.ids)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    get_one(State(state), user, Path(id.to_string())).await
}

#[derive(Deserialize, Serialize)]
struct OnSiteContact {
    name: String,
    relation: String,
    phone: String,
}

#[derive(Deserialize, Serialize)]
struct InstantBody {
    clientRequestId: Option<Uuid>,
    skill: String,
    serviceLocation: String,
    serviceLat: f64,
    serviceLng: f64,
    amount: f64,
    description: Option<String>,
    preferredLanguages: Option<Vec<String>>,
    addressId: Option<String>,
    paymentMethod: Option<String>,
    onSiteContact: Option<OnSiteContact>,
    #[serde(flatten)]
    selection: SkillSelection,
}

// Never replay another customer's booking, or silently reuse a key after an edit.
async fn existing_instant(
    state: &AppState,
    user: &AuthUser,
    request: Uuid,
    fingerprint: &str,
) -> AppResult<Option<Json<Value>>> {
    let existing = sqlx::query(
        r#"SELECT id, "requestFingerprint", "initialRecipientCount" FROM bookings
           WHERE "customerId"=$1 AND "clientRequestId"=$2"#,
    )
    .bind(Uuid::parse_str(&user.user_id)?)
    .bind(request)
    .fetch_optional(&state.db)
    .await?;
    let Some(row) = existing else { return Ok(None) };
    if row
        .get::<Option<String>, _>("requestFingerprint")
        .as_deref()
        != Some(fingerprint)
    {
        return Err(AppError::Conflict(
            "The request details changed. Review your booking.".into(),
        ));
    }
    let id = row.get::<Uuid, _>("id");
    let booking = get_one_inner(state, &id.to_string(), &user.user_id).await?;
    Ok(Some(Json(json!({
        "booking": booking, "notified": row.get::<Option<i32>, _>("initialRecipientCount")
    }))))
}

fn generate_otp() -> String {
    format!("{:04}", rand::random::<u16>() % 9000 + 1000)
}

async fn create_instant(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<InstantBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let fingerprint = hex::encode(Sha256::digest(
        serde_json::to_vec(&body).map_err(|e| AppError::BadRequest(e.to_string()))?,
    ));
    if let Some(key) = body.clientRequestId {
        if let Some(result) = existing_instant(&state, &user, key, &fingerprint).await? {
            return Ok(result);
        }
    }
    let blocked = sqlx::query_scalar::<_, bool>(
        r#"SELECT COALESCE("instantHelpBlocked", false) FROM users WHERE id = $1"#,
    )
    .bind(uid)
    .fetch_optional(&state.db)
    .await?
    .unwrap_or(false);
    if blocked {
        return Err(AppError::Forbidden(
            "Instant Help is blocked on your account".into(),
        ));
    }

    let description = body
        .selection
        .description(&state.db, &body.skill, body.description)
        .await?;
    let requested = body.selection.requested(&body.skill);
    let preferred_langs = body.preferredLanguages.clone().unwrap_or_default();
    let notified_worker_ids = workers::find_broadcast_target_ids(
        &state,
        &user.user_id,
        requested,
        body.serviceLat,
        body.serviceLng,
        &preferred_langs,
        1.0,
    )
    .await?;

    let customer_name: Option<String> =
        sqlx::query_scalar(r#"SELECT split_part(trim(name), ' ', 1) FROM users WHERE id = $1"#)
            .bind(uid)
            .fetch_optional(&state.db)
            .await?
            .flatten();

    let id = Uuid::new_v4();
    let arrival_otp = generate_otp();
    let completion_otp = generate_otp();
    let notified_at = chrono::Utc::now().to_rfc3339();

    let mut tx = state.db.begin().await?;
    let inserted = sqlx::query(
        r#"
        INSERT INTO bookings (
            id, "customerId", skill, "serviceLocation", "serviceLat", "serviceLng",
            amount, type, status, description, "paymentMethod", "addressId",
            "arrivalOtp", "completionOtp", "preferredLanguages", "onSiteContact", "scheduledAt",
            "clientRequestId", "requestFingerprint", "initialRecipientCount", "subSkillIds"
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, 'INSTANT', 'REQUESTED', $8, $9, $10, $11, $12, $13, $14, NOW(), $15, $16, $17, $18)
        ON CONFLICT ("customerId", "clientRequestId") WHERE "clientRequestId" IS NOT NULL DO NOTHING
        "#,
    )
    .bind(id)
    .bind(uid)
    .bind(&body.skill)
    .bind(&body.serviceLocation)
    .bind(body.serviceLat)
    .bind(body.serviceLng)
    .bind(body.amount)
    .bind(description.as_deref())
    .bind(body.paymentMethod.as_deref().unwrap_or(DEFAULT_BOOKING_PAYMENT_METHOD))
    .bind(body.addressId.as_deref())
    .bind(&arrival_otp)
    .bind(&completion_otp)
    .bind(body.preferredLanguages.as_ref().map(|langs| langs.join(",")))
    .bind(
        body.onSiteContact
            .as_ref()
            .map(|c| json!({ "name": c.name, "relation": c.relation, "phone": c.phone })),
    )
    .bind(body.clientRequestId)
    .bind(&fingerprint)
    .bind(notified_worker_ids.len() as i32)
    .bind(requested.ids)
    .execute(&mut *tx)
    .await?;

    if inserted.rows_affected() == 0 {
        tx.rollback().await?;
        if let Some(key) = body.clientRequestId {
            if let Some(result) = existing_instant(&state, &user, key, &fingerprint).await? {
                return Ok(result);
            }
        }
        return Err(AppError::Conflict(
            "Could not recover your booking. Please retry.".into(),
        ));
    }

    let outbox_payload = json!({
        "bookingId": id.to_string(),
        "customerId": user.user_id,
        "customerName": customer_name,
        "skill": body.skill,
        "subSkillIds": requested.ids,
        "serviceLocation": body.serviceLocation,
        "serviceLat": body.serviceLat,
        "serviceLng": body.serviceLng,
        "amount": body.amount,
        "description": description,
        "preferredLanguages": body.preferredLanguages.clone().unwrap_or_default(),
        "createdAt": notified_at,
        "notifiedAt": notified_at,
        "arrivalOtp": arrival_otp,
        "completionOtp": completion_otp,
        "attempt": 1,
    });
    let notified = save_broadcast(&mut tx, id, &notified_worker_ids, outbox_payload).await?;
    if notified != notified_worker_ids.len() {
        sqlx::query(r#"UPDATE bookings SET "initialRecipientCount"=$2 WHERE id=$1"#)
            .bind(id)
            .bind(notified as i32)
            .execute(&mut *tx)
            .await?;
    }
    tx.commit().await?;

    let booking_id = id.to_string();
    let status_patch = json!({
        "status": "REQUESTED",
        "operatorName": null,
        "operatorId": null,
        "customerId": user.user_id,
        "arrivalOtp": arrival_otp,
        "bookingId": booking_id,
        "id": booking_id,
    });
    let _ = tokio::time::timeout(OPTIONAL_REDIS_TIMEOUT, async {
        let _ = state
            .redis
            .cache_booking_status(&booking_id, &status_patch)
            .await;
        state
            .realtime
            .emit_to_user(&user.user_id, "booking_status_update", &status_patch)
            .await;
    })
    .await;

    let booking = get_one_inner(&state, &id.to_string(), &user.user_id).await?;
    Ok(Json(json!({
        "booking": booking,
        "notified": notified,
    })))
}

async fn list_my(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<Value>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let page = q
        .get("page")
        .and_then(|v| v.as_str())
        .and_then(|s| s.parse::<i64>().ok())
        .unwrap_or(1)
        .max(1);
    let limit = q
        .get("limit")
        .and_then(|v| v.as_str())
        .and_then(|s| s.parse::<i64>().ok())
        .unwrap_or(50)
        .clamp(1, 100);
    let offset = (page - 1) * limit;

    let statuses: Vec<String> = q
        .get("status")
        .and_then(|v| v.as_str())
        .map(|raw| {
            raw.split(',')
                .map(|s| s.trim().to_uppercase())
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default();

    // A member may be a customer on one booking and the worker on another.
    // Filter before LIMIT to avoid leaking details or losing permitted records.
    let participant = match (user.blocked("instant_help"), user.blocked("earn_hourly")) {
        (false, false) => r#"(b."customerId" = $1 OR b."operatorId" = $1)"#,
        (true, false) => r#"b."operatorId" = $1"#,
        (false, true) => r#"b."customerId" = $1"#,
        (true, true) => return Ok(Json(vec![])),
    };
    let rows = if statuses.is_empty() {
        sqlx::query(&format!(
            r#"SELECT {MY_BOOKING_COLS}
               FROM bookings b
               LEFT JOIN users cu ON cu.id = b."customerId"
               LEFT JOIN users op ON op.id = b."operatorId"
               WHERE {participant}
               ORDER BY b."scheduledAt" DESC NULLS LAST, b."createdAt" DESC, b.id DESC
               LIMIT $2 OFFSET $3"#
        ))
        .bind(uid)
        .bind(limit)
        .bind(offset)
        .fetch_all(&state.db)
        .await?
    } else {
        sqlx::query(&format!(
            r#"SELECT {MY_BOOKING_COLS}
               FROM bookings b
               LEFT JOIN users cu ON cu.id = b."customerId"
               LEFT JOIN users op ON op.id = b."operatorId"
               WHERE {participant} AND b.status::text = ANY($2)
               ORDER BY b."scheduledAt" DESC NULLS LAST, b."createdAt" DESC, b.id DESC
               LIMIT $3 OFFSET $4"#
        ))
        .bind(uid)
        .bind(&statuses)
        .bind(limit)
        .bind(offset)
        .fetch_all(&state.db)
        .await?
    };
    Ok(Json(
        rows.iter()
            .map(|row| my_booking_json(row, &user.user_id))
            .collect(),
    ))
}

const MY_BOOKING_COLS: &str = r#"
    b.id, b."customerId", b."operatorId", b.skill, b."subSkillIds", b."serviceLocation", b."serviceLat", b."serviceLng",
    b.amount, b."totalAmount", b.type::text AS type, b.status::text AS status, b."paymentMethod", b.description,
    b."isPaid", b."workerPaidConfirmed", b."customerPaidConfirmed",
    b."paymentCollectionMethod", b."workerHonestyCheck", b."customerSafetyCheck",
    b."billingHours", b."workedMinutes", b."petrolDistanceKm", b."petrolRatePerKm", b."petrolAmount",
    b."scheduledAt", b."createdAt", b."updatedAt", b."completedAt", b."acceptedAt", b."startedAt", b."arrivalOtp", b."completionOtp",
    cu.name AS "customerName", cu."profileImageUrl" AS "customerProfileImageUrl",
    op.name AS "operatorName", op."profileImageUrl" AS "operatorProfileImageUrl"
"#;

async fn list_pending(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let worker = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT {BOOKING_COLS} FROM bookings b
           WHERE b.status='REQUESTED' AND NOT user_access_blocked(b."customerId", 'instant_help') AND b.id IN (
               SELECT assigned.id FROM bookings assigned
               WHERE assigned."operatorId"=$1 AND assigned.status='REQUESTED'
               UNION ALL
               SELECT o.booking_id FROM booking_offer_recipients o
               JOIN bookings offered ON offered.id=o.booking_id
               WHERE offered."operatorId" IS NULL AND o.worker_id=$1
                 AND o.dismissed_at IS NULL AND o.expires_at>NOW()
           ) AND {}
           ORDER BY b."createdAt" DESC, b.id DESC"#,
        workers::matches_sub_skills("$1"),
    ))
    .bind(worker)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(booking_json).collect()))
}

async fn reject(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let bid = Uuid::parse_str(&id)?;
    let worker = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let row = sqlx::query(
        r#"SELECT status::text AS status, "operatorId", "customerId", skill
           FROM bookings WHERE id=$1 FOR UPDATE"#,
    )
    .bind(bid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Booking not found".into()))?;
    if row.get::<String, _>("status") != "REQUESTED" {
        return Err(AppError::BadRequest(
            "Only pending requests can be declined.".into(),
        ));
    }
    match row.get::<Option<Uuid>, _>("operatorId") {
        Some(assigned) if assigned == worker => {
            sqlx::query("UPDATE bookings SET status='REJECTED' WHERE id=$1")
                .bind(bid)
                .execute(&mut *tx)
                .await?;
        }
        None => {
            let changed = sqlx::query(
                "UPDATE booking_offer_recipients SET dismissed_at=NOW()
                 WHERE booking_id=$1 AND worker_id=$2 AND dismissed_at IS NULL AND expires_at>NOW()",
            )
            .bind(bid)
            .bind(worker)
            .execute(&mut *tx)
            .await?;
            if changed.rows_affected() == 0 {
                return Err(AppError::NotFound("Pending offer not found".into()));
            }
        }
        Some(_) => return Err(AppError::NotFound("Pending offer not found".into())),
    }
    tx.commit().await?;
    if let Some(skill) = row.get::<Option<String>, _>("skill") {
        let customer = row.get::<Uuid, _>("customerId").to_string();
        let _ = tokio::time::timeout(
            OPTIONAL_REDIS_TIMEOUT,
            state
                .redis
                .mark_worker_rejected_job(&customer, &skill, &user.user_id),
        )
        .await;
    }

    Ok(Json(json!({ "message": "Booking declined." })))
}

#[derive(Deserialize)]
struct OtpBody {
    otp: String,
}

async fn arrival_otp(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<OtpBody>,
) -> AppResult<Json<Value>> {
    settlement::verify_arrival_otp(&state, &id, &user.user_id, &body.otp)
        .await
        .map(Json)
}

async fn completion_otp(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<OtpBody>,
) -> AppResult<Json<Value>> {
    settlement::verify_completion_otp(&state, &id, &user.user_id, &body.otp)
        .await
        .map(Json)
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
    // Legacy status updates must go through the same offer and credit checks.
    if body.status.eq_ignore_ascii_case("ACCEPTED") {
        return accept(State(state), user, Path(id)).await;
    }
    let bid = Uuid::parse_str(&id)?;
    // Instant jobs have dedicated arrival, completion and cancellation checks.
    // A removed operator must not be able to change a job through this route.
    let changed = sqlx::query(
        r#"UPDATE bookings SET status = $1::text::bookings_status_enum
        WHERE id=$2 AND type <> 'INSTANT' AND ("customerId"=$3 OR "operatorId"=$3)"#,
    )
    .bind(&body.status)
    .bind(bid)
    .bind(Uuid::parse_str(&user.user_id)?)
    .execute(&state.db)
    .await?;
    if changed.rows_affected() == 0 {
        return Err(AppError::Forbidden(
            "Use the current booking's permitted actions".into(),
        ));
    }
    get_one(State(state), user, Path(id)).await
}

#[derive(Deserialize)]
struct RatingBody {
    rating: i32,
}

async fn submit_worker_rating(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<RatingBody>,
) -> AppResult<Json<Value>> {
    assert_participant(&state, &id, &user.user_id).await?;
    ratings::submit_worker_rating(&state, &id, &user.user_id, body.rating)
        .await
        .map(Json)
}

async fn rate_customer(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<RatingBody>,
) -> AppResult<Json<Value>> {
    ratings::rate_customer(&state, &id, &user.user_id, body.rating)
        .await
        .map(Json)
}

#[derive(Deserialize)]
struct DisputeBody {
    reason: String,
}

async fn submit_dispute(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<DisputeBody>,
) -> AppResult<Json<Value>> {
    ratings::report_dispute(&state, &id, &user.user_id, &body.reason)
        .await
        .map(Json)
}

async fn late_cancel_quote(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Value>> {
    cancel::get_late_cancel_compensation_quote(&state, &user.user_id)
        .await
        .map(Json)
}

#[derive(Deserialize)]
struct AdminBookingsQuery {
    page: Option<i64>,
    limit: Option<i64>,
    status: Option<String>,
    r#type: Option<String>,
}

async fn admin_list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<AdminBookingsQuery>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "bookings")?;
    if !matches!(q.r#type.as_deref(), None | Some("INSTANT")) {
        return Err(AppError::BadRequest("Invalid booking filter".into()));
    }
    let page = q.page.unwrap_or(1).max(1);
    let limit = q.limit.unwrap_or(50).clamp(1, 100);
    let statuses: Vec<_> = q
        .status
        .as_deref()
        .unwrap_or_default()
        .split(',')
        .map(|part| part.trim().to_uppercase())
        .filter(|part| !part.is_empty())
        .collect();
    // Project only the fields the monitor needs. Never include booking OTPs.
    let mut rows = sqlx::query_scalar::<_, Value>(
        r#"SELECT jsonb_build_object(
                'id', b.id, 'skill', b.skill, 'subSkillIds', b."subSkillIds", 'status', b.status, 'type', b.type,
                'serviceLocation', b."serviceLocation", 'description', b.description,
                'amount', b.amount, 'totalAmount', b."totalAmount",
                'isPaid', b."isPaid", 'paymentMethod', b."paymentMethod",
                'createdAt', b."createdAt", 'scheduledAt', b."scheduledAt",
                'disputedAt', b."disputedAt", 'disputeResolvedAt', b."disputeResolvedAt",
                'customer', jsonb_build_object('id', b."customerId", 'name', cu.name),
                'operator', CASE WHEN b."operatorId" IS NOT NULL
                    THEN jsonb_build_object('id', b."operatorId", 'name', op.name) END)
           FROM bookings b
           LEFT JOIN users cu ON cu.id = b."customerId"
           LEFT JOIN users op ON op.id = b."operatorId"
           WHERE (cardinality($1::text[]) = 0 OR b.status::text = ANY($1))
             AND (NOT $4::boolean OR b.type = 'INSTANT')
           ORDER BY b."createdAt" DESC, b.id DESC LIMIT $2 OFFSET $3"#,
    )
    .bind(statuses)
    .bind(limit + 1)
    .bind((page - 1).saturating_mul(limit))
    .bind(q.r#type.is_some())
    .fetch_all(&state.db)
    .await?;
    let has_more = rows.len() > limit as usize;
    rows.truncate(limit as usize);
    Ok(Json(
        json!({ "data": rows, "page": page, "limit": limit, "hasMore": has_more }),
    ))
}

async fn admin_disputes(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<ratings::DisputesQuery>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "disputes")?;
    let open_only = q.open.as_deref() == Some("true");
    let page = q
        .page
        .as_deref()
        .and_then(|s| s.parse::<i64>().ok())
        .unwrap_or(1)
        .max(1);
    let limit = q
        .limit
        .as_deref()
        .and_then(|s| s.parse::<i64>().ok())
        .unwrap_or(50)
        .clamp(1, 100);
    let data = ratings::list_disputes(&state, open_only, page, limit).await?;
    Ok(Json(json!(data)))
}

#[derive(Deserialize)]
struct ResolveDisputeBody {
    resolution: String,
}

async fn admin_resolve_dispute(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<ResolveDisputeBody>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "disputes")?;
    ratings::resolve_dispute(&state, &id, &body.resolution)
        .await
        .map(Json)
}

async fn get_one(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    Ok(Json(get_one_inner(&state, &id, &user.user_id).await?))
}

async fn get_one_inner(state: &AppState, id: &str, viewer_id: &str) -> AppResult<Value> {
    let bid = Uuid::parse_str(id)?;
    let row = sqlx::query(&format!(
        r#"SELECT {MY_BOOKING_COLS}
           FROM bookings b
           LEFT JOIN users cu ON cu.id = b."customerId"
           LEFT JOIN users op ON op.id = b."operatorId"
           WHERE b.id = $1 AND (b."customerId" = $2 OR b."operatorId" = $2)"#
    ))
    .bind(bid)
    .bind(Uuid::parse_str(viewer_id)?)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Booking not found".into()))?;
    Ok(my_booking_json(&row, viewer_id))
}

async fn save_broadcast(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    booking: Uuid,
    recipients: &[String],
    mut payload: Value,
) -> AppResult<usize> {
    let recipients = recipients
        .iter()
        .map(|id| Uuid::parse_str(id))
        .collect::<Result<Vec<_>, _>>()?;
    // Save only current matches. A concurrent profile edit or rebroadcast can
    // change the final recipients after the nearby lookup.
    let offered = sqlx::query_scalar::<_, Uuid>(&format!(
        r#"INSERT INTO booking_offer_recipients (booking_id, worker_id, expires_at)
           SELECT b.id, r.worker_id, b."createdAt" + INTERVAL '180 seconds'
           FROM bookings b CROSS JOIN unnest($2::uuid[]) AS r(worker_id)
           WHERE b.id=$1 AND {}
             AND NOT user_access_blocked(b."customerId", 'instant_help')
             AND NOT user_access_blocked(r.worker_id, 'earn_hourly')
           ON CONFLICT (booking_id, worker_id) DO NOTHING
           RETURNING worker_id"#,
        workers::matches_sub_skills("r.worker_id"),
    ))
    .bind(booking)
    .bind(recipients)
    .fetch_all(&mut **tx)
    .await?;
    payload["notifiedWorkerIds"] = json!(offered);
    sqlx::query(
        r#"INSERT INTO outbox_events (type, "aggregateId", payload, status, attempts)
           VALUES ('booking.broadcast_created', $1, $2, 'pending', 0)"#,
    )
    .bind(booking)
    .bind(payload)
    .execute(&mut **tx)
    .await?;
    Ok(offered.len())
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

async fn accept_response(
    state: &AppState,
    bid: Uuid,
    worker_id: &str,
    operator_name: Option<String>,
) -> AppResult<Json<Value>> {
    let row = sqlx::query(&format!(
        r#"SELECT {BOOKING_COLS} FROM bookings WHERE id = $1 AND "operatorId"=$2 AND status='ACCEPTED'"#
    ))
    .bind(bid)
    .bind(Uuid::parse_str(worker_id)?)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::Conflict("The assignment changed. Refresh your jobs.".into()))?;
    let customer_id = row.get::<Uuid, _>("customerId").to_string();
    Ok(Json(json!({
        "message": "Booking accepted. Head to the service location now.",
        "status": "ACCEPTED",
        "booking": {
            "id": bid.to_string(),
            "status": "ACCEPTED",
            "skill": row.get::<Option<String>, _>("skill"),
            "subSkillIds": row.get::<Vec<Uuid>, _>("subSkillIds"),
            "description": row.get::<Option<String>, _>("description"),
            "amount": row.get::<Option<rust_decimal::Decimal>, _>("amount"),
            "serviceLocation": row.get::<Option<String>, _>("serviceLocation"),
            "serviceLat": row.try_get::<Option<rust_decimal::Decimal>, _>("serviceLat").ok().flatten(),
            "serviceLng": row.try_get::<Option<rust_decimal::Decimal>, _>("serviceLng").ok().flatten(),
            "createdAt": row.try_get::<chrono::DateTime<chrono::Utc>, _>("createdAt").ok(),
            "customer": { "id": customer_id },
            "operator": { "id": worker_id, "name": operator_name },
        },
    })))
}

struct Acceptance<'a> {
    worker: Uuid,
    lat: Option<f64>,
    lng: Option<f64>,
    distance: Option<f64>,
    rate: f64,
    arrival: Option<&'a str>,
    completion: Option<&'a str>,
}

impl Acceptance<'_> {
    // Worker acceptance and admin dispatch must start the same travel and GPS
    // lifecycle. Only an admin replacement supplies new verification codes.
    async fn save(
        &self,
        tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
        bid: Uuid,
    ) -> AppResult<i64> {
        let version = sqlx::query_scalar(
            r#"UPDATE bookings
               SET status='ACCEPTED', "operatorId"=$1, "updatedAt"=NOW(), "acceptedAt"=NOW(),
                   "gpsStrikes"=0, "workerNoProgressAt"=NULL, "cancelRequestedAt"=NULL, "cancellationReason"=NULL,
                   "acceptLat"=$2, "acceptLng"=$3, "acceptDistanceKm"=$4,
                   "petrolRatePerKm"=CASE WHEN type='INSTANT' THEN $6 END,
                   "petrolDistanceKm"=CASE WHEN type='INSTANT' THEN coalesce($4,0) END,
                   "petrolAmount"=CASE WHEN type='INSTANT' THEN round(coalesce($4,0)::numeric * $6::numeric) END,
                   "arrivalOtp"=coalesce($7,"arrivalOtp"), "completionOtp"=coalesce($8,"completionOtp")
               WHERE id=$5 RETURNING "dispatchVersion""#,
        )
        .bind(self.worker).bind(self.lat).bind(self.lng).bind(self.distance)
        .bind(bid).bind(self.rate).bind(self.arrival).bind(self.completion)
        .fetch_one(&mut **tx).await?;
        sqlx::query(
            "UPDATE booking_offer_recipients SET dismissed_at=NOW()
             WHERE worker_id=$1 AND dismissed_at IS NULL AND expires_at>NOW()",
        )
        .bind(self.worker)
        .execute(&mut **tx)
        .await?;
        Ok(version)
    }
}

async fn accept(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    // Also called by legacy PATCH /bookings/{id}/status before assignment.
    if user.blocked("earn_hourly") {
        return Err(AppError::AccessRestricted("earn_hourly"));
    }
    let bid = Uuid::parse_str(&id)?;
    let worker_id = Uuid::parse_str(&user.user_id)?;
    let worker_id_str = user.user_id.clone();

    let mut tx = state.db.begin().await?;
    // Serialize accepts by the same worker before locking the booking.
    sqlx::query("SELECT id FROM users WHERE id=$1 FOR NO KEY UPDATE")
        .bind(worker_id)
        .fetch_one(&mut *tx)
        .await?;

    let locked = sqlx::query(
        r#"SELECT id, status::text AS status, "operatorId", "customerId", skill, "subSkillIds", amount,
                  "serviceLocation", "serviceLat", "serviceLng", "arrivalOtp", type::text AS type,
                  "createdAt", user_access_blocked("customerId", 'instant_help') AS customer_restricted
           FROM bookings WHERE id = $1 FOR UPDATE"#,
    )
    .bind(bid)
    .fetch_optional(&mut *tx)
    .await?;

    let locked = locked.ok_or_else(|| AppError::NotFound("Booking not found".into()))?;
    let status = locked.get::<String, _>("status");

    if status != "REQUESTED" {
        if status == "ACCEPTED" {
            let op = locked
                .try_get::<Option<Uuid>, _>("operatorId")
                .ok()
                .flatten();
            if op == Some(worker_id) {
                tx.rollback().await?;
                let operator_name: Option<String> =
                    sqlx::query_scalar(r#"SELECT name FROM users WHERE id = $1"#)
                        .bind(worker_id)
                        .fetch_optional(&state.db)
                        .await?;
                return accept_response(&state, bid, &worker_id_str, operator_name).await;
            }
        }
        tx.rollback().await?;
        return Err(AppError::BadRequest(
            "This booking is no longer available — it may have been accepted or cancelled.".into(),
        ));
    }

    let existing_operator = locked
        .try_get::<Option<Uuid>, _>("operatorId")
        .ok()
        .flatten();
    if existing_operator.is_none() {
        let eligible: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM booking_offer_recipients
             WHERE booking_id=$1 AND worker_id=$2 AND dismissed_at IS NULL AND expires_at>NOW())",
        )
        .bind(bid)
        .bind(worker_id)
        .fetch_one(&mut *tx)
        .await?;
        if !eligible {
            tx.rollback().await?;
            return Err(AppError::BadRequest(
                "You are not eligible to accept this booking.".into(),
            ));
        }
    } else if existing_operator != Some(worker_id) {
        tx.rollback().await?;
        return Err(AppError::BadRequest(
            "You are not assigned to this booking.".into(),
        ));
    }

    if locked.get::<bool, _>("customer_restricted") {
        return Err(AppError::Conflict("This booking is unavailable.".into()));
    }
    // Review, enabled categories or selected skills may have changed since dispatch.
    if locked.get::<String, _>("type") == "INSTANT" {
        let requested = DispatchSkills {
            trade: locked
                .get::<Option<&str>, _>("skill")
                .unwrap_or_default()
                .trim(),
            ids: &locked.get::<Vec<Uuid>, _>("subSkillIds"),
        };
        workers::require_instant_eligibility(&mut tx, worker_id, requested).await?;
    }

    let already_assigned: bool = sqlx::query_scalar(
        r#"SELECT EXISTS (SELECT 1 FROM bookings
           WHERE "operatorId"=$1 AND status IN ('ACCEPTED','ARRIVED','ACTIVE') AND id<>$2)"#,
    )
    .bind(worker_id)
    .bind(bid)
    .fetch_one(&mut *tx)
    .await?;
    if already_assigned {
        return Err(AppError::Conflict(
            "Finish your current job before accepting another.".into(),
        ));
    }

    let remaining = consume_credit(&state, &mut tx, worker_id, bid).await?;
    let force_offline = remaining == 0;

    let customer_id = locked.get::<Uuid, _>("customerId");
    let arrival_otp = locked
        .try_get::<Option<String>, _>("arrivalOtp")
        .ok()
        .flatten();

    let (accept_lat, accept_lng, accept_distance_km) =
        if let Some((lat, lng)) = live_worker_location(&state, &worker_id_str).await {
            let job_lat = locked
                .try_get::<Option<rust_decimal::Decimal>, _>("serviceLat")
                .ok()
                .flatten()
                .and_then(|d| d.to_string().parse::<f64>().ok());
            let job_lng = locked
                .try_get::<Option<rust_decimal::Decimal>, _>("serviceLng")
                .ok()
                .flatten()
                .and_then(|d| d.to_string().parse::<f64>().ok());
            let dist = match (job_lat, job_lng) {
                (Some(jlat), Some(jlng)) => {
                    Some((haversine_km(lat, lng, jlat, jlng) * 100.0).round() / 100.0)
                }
                _ => None,
            };
            (Some(lat), Some(lng), dist)
        } else {
            (None, None, None)
        };

    let travel_rate = settlement::config_number(&state, "instant_petrol_per_km", 10.0).await;
    let dispatch_version = Acceptance {
        worker: worker_id,
        lat: accept_lat,
        lng: accept_lng,
        distance: accept_distance_km,
        rate: travel_rate,
        arrival: None,
        completion: None,
    }
    .save(&mut tx, bid)
    .await?;

    let other_pending = sqlx::query(
        r#"SELECT id, "customerId" FROM bookings
           WHERE "operatorId" = $1 AND status = 'REQUESTED' AND id != $2"#,
    )
    .bind(worker_id)
    .bind(bid)
    .fetch_all(&mut *tx)
    .await?;

    let cancelled_booking_ids: Vec<String> = other_pending
        .iter()
        .map(|r| r.get::<Uuid, _>("id").to_string())
        .collect();
    let cancelled_customer_ids: Vec<String> = other_pending
        .iter()
        .filter_map(|r| {
            r.try_get::<Uuid, _>("customerId")
                .ok()
                .map(|u| u.to_string())
        })
        .collect();

    if !cancelled_booking_ids.is_empty() {
        sqlx::query(
            r#"UPDATE bookings SET status = 'CANCELLED'
               WHERE "operatorId" = $1 AND status = 'REQUESTED' AND id != $2"#,
        )
        .bind(worker_id)
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    }

    let operator_name: Option<String> =
        sqlx::query_scalar(r#"SELECT name FROM users WHERE id = $1"#)
            .bind(worker_id)
            .fetch_optional(&mut *tx)
            .await?;

    let outbox_payload = json!({
        "bookingId": id,
        "workerId": worker_id_str,
        "customerId": customer_id.to_string(),
        "operatorName": operator_name,
        "arrivalOtp": arrival_otp,
        "cancelledBookingIds": cancelled_booking_ids,
        "dispatchVersion": dispatch_version,
        "cancelledCustomerIds": cancelled_customer_ids,
    });
    sqlx::query(
        r#"INSERT INTO outbox_events (type, "aggregateId", payload, status, attempts)
           VALUES ($1, $2, $3, 'pending', 0)"#,
    )
    .bind("booking.accepted")
    .bind(bid)
    .bind(&outbox_payload)
    .execute(&mut *tx)
    .await?;

    tx.commit().await?;

    let _ = tokio::join!(
        tokio::time::timeout(
            OPTIONAL_REDIS_TIMEOUT,
            crate::outbox::publish_assignment(&state, &outbox_payload, &id, &worker_id_str, false),
        ),
        workers::sync_worker_availability(&state, &worker_id_str),
    );

    if force_offline {
        let _ = workers::force_offline(&state, &worker_id_str).await;
        state
            .fcm
            .send_to_user(
                &state,
                &worker_id_str,
                "Out of credits",
                "You have been taken offline because you have no job credits left. Buy a pack to receive new jobs.",
                Some(&[("type", "out_of_credits")]),
            )
            .await;
    }

    accept_response(&state, bid, &worker_id_str, operator_name).await
}

#[derive(Deserialize)]
struct CancelBody {
    reason: Option<String>,
}

async fn cancel(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<CancelBody>,
) -> AppResult<Json<Value>> {
    assert_participant(&state, &id, &user.user_id).await?;
    let reason = body.reason.as_deref().unwrap_or("Not specified");
    let source = if user.role.as_deref() == Some("CUSTOMER") {
        "customer"
    } else {
        "operator"
    };
    let opts = if source == "operator" {
        CancelOptions {
            apply_late_cancel_strike: false,
            skip_stage_gate: true,
            refund_job_credit: true,
        }
    } else {
        CancelOptions::default()
    };
    cancel_booking(
        &state,
        &id,
        reason,
        source,
        opts,
        Uuid::parse_str(&user.user_id)?,
    )
    .await
    .map(Json)
}

async fn cancel_request(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<CancelBody>,
) -> AppResult<Json<Value>> {
    assert_participant(&state, &id, &user.user_id).await?;
    request_cancel(&state, &id, &user.user_id, body.reason.as_deref())
        .await
        .map(Json)
}

async fn cancel_approve(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    assert_participant(&state, &id, &user.user_id).await?;
    approve_cancel_request(&state, &id, &user.user_id)
        .await
        .map(Json)
}

async fn cancel_decline(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    assert_participant(&state, &id, &user.user_id).await?;
    decline_cancel_request(&state, &id, &user.user_id)
        .await
        .map(Json)
}

async fn cancel_withdraw(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    assert_participant(&state, &id, &user.user_id).await?;
    withdraw_cancel_request(&state, &id, &user.user_id)
        .await
        .map(Json)
}

async fn arrive(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    settlement::notify_arrival(&state, &id, &user.user_id)
        .await
        .map(Json)
}

async fn complete(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    settlement::notify_completion(&state, &id, &user.user_id)
        .await
        .map(Json)
}

async fn refresh_completion_otp(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    assert_participant(&state, &id, &user.user_id).await?;
    settlement::refresh_completion_otp(&state, &id, &user.user_id)
        .await
        .map(Json)
}

#[derive(Deserialize, Default)]
struct MarkPaidBody {
    collectionMethod: Option<String>,
    honestyCheck: Option<String>,
    safetyCheck: Option<String>,
}

async fn mark_paid(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<MarkPaidBody>,
) -> AppResult<Json<Value>> {
    let bid = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;

    let mut tx = state.db.begin().await?;
    let row = sqlx::query(
        r#"SELECT status::text AS status, "customerId", "operatorId", "isPaid",
                  "workerPaidConfirmed", "customerPaidConfirmed"
           FROM bookings WHERE id = $1 FOR UPDATE"#,
    )
    .bind(bid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Booking not found".into()))?;

    let customer_id = row.get::<Uuid, _>("customerId");
    let operator_id = row.try_get::<Option<Uuid>, _>("operatorId").ok().flatten();
    let is_worker = operator_id == Some(uid);
    let is_customer = customer_id == uid;
    if !is_worker && !is_customer {
        return Err(AppError::BadRequest(
            "Only participants of this booking can mark it paid".into(),
        ));
    }
    if row.get::<String, _>("status") != "COMPLETED" {
        return Err(AppError::BadRequest(
            "Only completed bookings can be marked paid".into(),
        ));
    }

    let prev_worker = row.get::<bool, _>("workerPaidConfirmed");
    let prev_customer = row.get::<bool, _>("customerPaidConfirmed");
    let prev_paid = row.get::<bool, _>("isPaid");
    let mut worker_confirmed = prev_worker;
    let mut customer_confirmed = prev_customer;
    let mut is_paid = prev_paid;

    if is_worker {
        worker_confirmed = true;
    }
    if is_customer {
        customer_confirmed = true;
    }

    let both_confirmed = worker_confirmed && customer_confirmed;
    let other_missing = is_customer && operator_id.is_none();

    if both_confirmed || other_missing || is_paid {
        is_paid = true;
    }

    let changed = worker_confirmed != prev_worker
        || customer_confirmed != prev_customer
        || is_paid != prev_paid
        || (is_worker && body.honestyCheck.is_some())
        || (is_customer && (body.collectionMethod.is_some() || body.safetyCheck.is_some()));

    if changed {
        sqlx::query(
            r#"UPDATE bookings SET
                "isPaid" = $1,
                "workerPaidConfirmed" = $2,
                "customerPaidConfirmed" = $3,
                "workerHonestyCheck" = COALESCE($4, "workerHonestyCheck"),
                "paymentCollectionMethod" = COALESCE($5, "paymentCollectionMethod"),
                "customerSafetyCheck" = COALESCE($6, "customerSafetyCheck")
               WHERE id = $7"#,
        )
        .bind(is_paid)
        .bind(worker_confirmed)
        .bind(customer_confirmed)
        .bind(if is_worker {
            body.honestyCheck.as_deref()
        } else {
            None
        })
        .bind(if is_customer {
            body.collectionMethod.as_deref()
        } else {
            None
        })
        .bind(if is_customer {
            body.safetyCheck.as_deref()
        } else {
            None
        })
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    }

    let operator_name: Option<String> = if let Some(op) = operator_id {
        sqlx::query_scalar(r#"SELECT name FROM users WHERE id = $1"#)
            .bind(op)
            .fetch_optional(&mut *tx)
            .await?
    } else {
        None
    };

    // Emit only when payment state advances — avoid duplicate settlement noise.
    if changed
        && (is_paid != prev_paid
            || worker_confirmed != prev_worker
            || customer_confirmed != prev_customer)
    {
        let outbox_payload = json!({
            "bookingId": id,
            "customerId": customer_id.to_string(),
            "operatorId": operator_id.map(|u| u.to_string()),
            "operatorName": operator_name,
            "status": "COMPLETED",
            "isPaid": is_paid,
            "workerPaidConfirmed": worker_confirmed,
            "customerPaidConfirmed": customer_confirmed,
        });
        sqlx::query(
            r#"INSERT INTO outbox_events (type, "aggregateId", payload, status, attempts) VALUES ($1, $2, $3, 'pending', 0)"#,
        )
        .bind("booking.payment_confirmed")
        .bind(bid)
        .bind(outbox_payload)
        .execute(&mut *tx)
        .await?;
    }

    tx.commit().await?;

    settlement::cache_and_emit_status(
        &state,
        &id,
        "COMPLETED",
        operator_id.map(|u| u.to_string()).as_deref(),
        operator_name.as_deref(),
        Some(&customer_id.to_string()),
        None,
        Some(is_paid),
        Some(worker_confirmed),
        Some(customer_confirmed),
    )
    .await;

    Ok(Json(json!({
        "message": if is_paid {
            "Booking marked as paid."
        } else {
            "Payment confirmation recorded. Waiting for the other party."
        },
        "isPaid": is_paid,
        "workerPaidConfirmed": worker_confirmed,
        "customerPaidConfirmed": customer_confirmed,
    })))
}

async fn get_status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let bid = Uuid::parse_str(&id)?;
    let key = format!("booking:status:{id}");
    let cached = tokio::time::timeout(OPTIONAL_REDIS_TIMEOUT, state.redis.get(&key))
        .await
        .ok()
        .and_then(Result::ok)
        .flatten()
        .and_then(|raw| serde_json::from_str::<Value>(&raw).ok())
        .filter(Value::is_object);
    let mut payload = match cached {
        Some(value) => value,
        None => get_one_inner(&state, &id, &user.user_id).await?,
    };

    let row = sqlx::query(
        r#"SELECT status::text AS status, "isPaid", "workerPaidConfirmed", "customerPaidConfirmed",
                  "customerId", "operatorId", "arrivalOtp", "completionOtp", "cancelRequestedAt", "workerNoProgressAt",
                  (SELECT name FROM users WHERE id = bookings."operatorId") AS "operatorName",
                  "startedAt", type::text AS type, skill, "subSkillIds", description, amount,
                  "acceptDistanceKm", "petrolRatePerKm", "petrolAmount"
           FROM bookings WHERE id = $1"#,
    )
    .bind(bid)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Booking not found".into()))?;

    let customer_id = row.get::<Uuid, _>("customerId").to_string();
    let operator_id = row
        .try_get::<Option<Uuid>, _>("operatorId")
        .ok()
        .flatten()
        .map(|u| u.to_string());
    if user.user_id != customer_id && operator_id.as_deref() != Some(user.user_id.as_str()) {
        return Err(AppError::Forbidden(
            "Not a participant on this booking".into(),
        ));
    }
    let is_customer = user.user_id == customer_id;
    let status = row.get::<String, _>("status");
    let status_upper = status.to_uppercase();

    if let Some(obj) = payload.as_object_mut() {
        obj.insert("status".into(), json!(status));
        obj.insert("isPaid".into(), json!(row.get::<bool, _>("isPaid")));
        obj.insert(
            "workerPaidConfirmed".into(),
            json!(row.get::<bool, _>("workerPaidConfirmed")),
        );
        obj.insert(
            "customerPaidConfirmed".into(),
            json!(row.get::<bool, _>("customerPaidConfirmed")),
        );
        obj.insert("customerId".into(), json!(customer_id));
        if obj.get("operatorId").and_then(Value::as_str) != operator_id.as_deref() {
            obj.remove("operator");
        }
        obj.remove("operatorLat");
        obj.remove("operatorLng");
        obj.insert("operatorId".into(), json!(operator_id));
        obj.insert(
            "operatorName".into(),
            json!(row.get::<Option<String>, _>("operatorName")),
        );
        obj.insert(
            "cancelRequested".into(),
            json!(crate::common::pg::timestamp_utc(&row, "cancelRequestedAt").is_some()),
        );
        obj.insert(
            "workerNoProgress".into(),
            json!(crate::common::pg::timestamp_utc(&row, "workerNoProgressAt").is_some()),
        );
        obj.insert("type".into(), json!(row.get::<String, _>("type")));
        obj.insert("skill".into(), json!(row.get::<Option<String>, _>("skill")));
        obj.insert(
            "subSkillIds".into(),
            json!(row.get::<Vec<Uuid>, _>("subSkillIds")),
        );
        obj.insert(
            "description".into(),
            json!(row.get::<Option<String>, _>("description")),
        );
        for (column, field) in [
            ("amount", "hourlyRate"),
            ("acceptDistanceKm", "acceptDistanceKm"),
            ("petrolRatePerKm", "petrolRatePerKm"),
        ] {
            let number = row
                .try_get::<Option<rust_decimal::Decimal>, _>(column)
                .ok()
                .flatten()
                .and_then(|d| d.to_string().parse::<f64>().ok());
            obj.insert(field.into(), json!(number));
        }
        obj.insert(
            "estimatedPetrolAmount".into(),
            json!(row.get::<Option<i32>, _>("petrolAmount")),
        );
        obj.insert("bookingId".into(), json!(id));
        obj.insert("id".into(), json!(id));
        obj.insert(
            "startedAt".into(),
            crate::common::pg::date_json(&row, "startedAt"),
        );

        obj.insert(
            "completionOtp".into(),
            if is_customer && status_upper == "ACTIVE" {
                json!(row.get::<Option<String>, _>("completionOtp"))
            } else {
                Value::Null
            },
        );
        let show_otp = is_customer && (status_upper == "ACCEPTED" || status_upper == "ARRIVED");
        obj.insert(
            "arrivalOtp".into(),
            if show_otp {
                json!(row.get::<Option<String>, _>("arrivalOtp"))
            } else {
                Value::Null
            },
        );

        if matches!(
            status_upper.as_str(),
            "ACCEPTED" | "ARRIVED" | "ACTIVE" | "IN_PROGRESS"
        ) {
            if let Some(op) = operator_id.as_deref() {
                if let Some((lat, lng)) = live_worker_location(&state, op).await {
                    obj.insert("operatorLat".into(), json!(lat));
                    obj.insert("operatorLng".into(), json!(lng));
                }
            }
        }
    }

    Ok(Json(payload))
}

fn my_booking_json(row: &sqlx::postgres::PgRow, viewer_id: &str) -> Value {
    let mut value = booking_json(row);
    value["updatedAt"] = crate::common::pg::date_json(row, "updatedAt");
    let customer_id = row.get::<Uuid, _>("customerId").to_string();
    let operator_id = row
        .try_get::<Option<Uuid>, _>("operatorId")
        .ok()
        .flatten()
        .map(|u| u.to_string());
    let is_customer = customer_id == viewer_id;
    let customer_name = row
        .try_get::<Option<String>, _>("customerName")
        .ok()
        .flatten();
    let customer_image = row
        .try_get::<Option<String>, _>("customerProfileImageUrl")
        .ok()
        .flatten();
    let operator_name = row
        .try_get::<Option<String>, _>("operatorName")
        .ok()
        .flatten();
    let operator_image = row
        .try_get::<Option<String>, _>("operatorProfileImageUrl")
        .ok()
        .flatten();

    if let Some(obj) = value.as_object_mut() {
        obj.insert(
            "customer".into(),
            json!({
                "id": customer_id,
                "name": customer_name,
                "profileImageUrl": customer_image,
            }),
        );
        if let Some(op_id) = operator_id.as_ref() {
            obj.insert(
                "operator".into(),
                json!({
                    "id": op_id,
                    "name": operator_name,
                    "profileImageUrl": operator_image,
                }),
            );
        }
        if !is_customer {
            obj.insert("arrivalOtp".into(), Value::Null);
        } else if let Ok(otp) = row.try_get::<Option<String>, _>("arrivalOtp") {
            obj.insert("arrivalOtp".into(), json!(otp));
        }
        // Completion OTP is the customer's to share; the operator never sees it.
        if !is_customer {
            obj.insert("completionOtp".into(), Value::Null);
        } else if let Ok(otp) = row.try_get::<Option<String>, _>("completionOtp") {
            obj.insert("completionOtp".into(), json!(otp));
        }
    }
    value
}

fn booking_json(row: &sqlx::postgres::PgRow) -> Value {
    let id = row.get::<Uuid, _>("id").to_string();
    let hourly_rate = row
        .try_get::<Option<rust_decimal::Decimal>, _>("amount")
        .ok()
        .flatten();
    let stored_total = row
        .try_get::<Option<rust_decimal::Decimal>, _>("totalAmount")
        .ok()
        .flatten();
    let petrol_amount = row.try_get::<Option<i32>, _>("petrolAmount").ok().flatten();
    let petrol_distance = row
        .try_get::<Option<rust_decimal::Decimal>, _>("petrolDistanceKm")
        .ok()
        .flatten();
    let petrol_rate = row
        .try_get::<Option<rust_decimal::Decimal>, _>("petrolRatePerKm")
        .ok()
        .flatten();
    let billing_hours = row.try_get::<Option<i32>, _>("billingHours").ok().flatten();
    let worked_minutes = row
        .try_get::<Option<i32>, _>("workedMinutes")
        .ok()
        .flatten();
    let booking_type = row.get::<String, _>("type");
    let total_amount = stored_total.or(hourly_rate);
    json!({
        "id": id,
        "bookingId": id,
        "customerId": row.get::<Uuid, _>("customerId").to_string(),
        "operatorId": row.try_get::<Option<Uuid>, _>("operatorId").ok().flatten().map(|u| u.to_string()),
        "skill": row.get::<Option<String>, _>("skill"),
        "subSkillIds": row.get::<Vec<Uuid>, _>("subSkillIds"),
        "serviceLocation": row.get::<Option<String>, _>("serviceLocation"),
        "serviceLat": row.try_get::<Option<rust_decimal::Decimal>, _>("serviceLat").ok().flatten().map(|d| d.to_string().parse::<f64>().unwrap_or(0.0)),
        "serviceLng": row.try_get::<Option<rust_decimal::Decimal>, _>("serviceLng").ok().flatten().map(|d| d.to_string().parse::<f64>().unwrap_or(0.0)),
        "amount": hourly_rate,
        "hourlyRate": match (booking_type.as_str(), hourly_rate) {
            ("INSTANT", Some(d)) => json!(d.to_string().parse::<f64>().unwrap_or(0.0)),
            _ => Value::Null,
        },
        "totalAmount": total_amount,
        "petrolAmount": petrol_amount,
        "petrolDistanceKm": petrol_distance,
        "petrolRatePerKm": petrol_rate,
        "billingHours": billing_hours,
        "workedMinutes": worked_minutes,
        "type": booking_type,
        "status": row.get::<String, _>("status"),
        "paymentMethod": row.get::<Option<String>, _>("paymentMethod"),
        "description": row.get::<Option<String>, _>("description"),
        "isPaid": row.try_get::<bool, _>("isPaid").ok().unwrap_or(false),
        "workerPaidConfirmed": row.try_get::<bool, _>("workerPaidConfirmed").ok().unwrap_or(false),
        "customerPaidConfirmed": row.try_get::<bool, _>("customerPaidConfirmed").ok().unwrap_or(false),
        "paymentCollectionMethod": row.try_get::<Option<String>, _>("paymentCollectionMethod").ok().flatten(),
        "workerHonestyCheck": row.try_get::<Option<String>, _>("workerHonestyCheck").ok().flatten(),
        "customerSafetyCheck": row.try_get::<Option<String>, _>("customerSafetyCheck").ok().flatten(),
        "scheduledAt": crate::common::pg::date_json(row, "scheduledAt"),
        "createdAt": crate::common::pg::date_json(row, "createdAt"),
        "completedAt": crate::common::pg::date_json(row, "completedAt"),
        "acceptedAt": crate::common::pg::date_json(row, "acceptedAt"),
        "startedAt": crate::common::pg::date_json(row, "startedAt"),
    })
}
