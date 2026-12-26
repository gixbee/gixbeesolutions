use serde_json::{json, Value};
use tracing::error;

use crate::redis::OPTIONAL_REDIS_TIMEOUT;
use crate::state::AppState;
use crate::workers;

pub(super) mod dispatch;

pub async fn handle(state: &AppState, event_type: &str, payload: &Value) -> Result<(), String> {
    match event_type {
        "booking.gps_progress" => crate::bookings::progress::dispatch_gps_progress(state, payload)
            .await
            .map_err(|e| e.to_string()),
        "hiring.refund" => Ok(()),
        "payment.captured" => {
            let order_id = str_field(payload, "orderId")?;
            let payment = payload.get("payment").ok_or("Missing captured payment")?;
            crate::payments::fulfil_captured_order(state, &order_id, payment)
                .await
                .map_err(|error| error.to_string())
        }
        "payment.refund_required" => crate::payments::process_refund_required(state, payload)
            .await
            .map_err(|error| error.to_string()),
        "rental.owner_confirmation_refund" => {
            crate::payments::queue_rental_advance_refund(state, payload)
                .await
                .map_err(|error| error.to_string())
        }
        "marketplace.notify" | "hiring.saved_offer_reminder" => {
            let uid = str_field(payload, "userId")?;
            let mut offer_deadline = None;
            let current = match (event_type, payload["data"]["type"].as_str()) {
                ("hiring.saved_offer_reminder", _) | (_, Some("hiring_offer")) => {
                    offer_deadline = crate::matching::saved_offers::delivery_deadline(
                        state,
                        payload,
                        event_type == "hiring.saved_offer_reminder",
                    )
                    .await
                    .map_err(|error| error.to_string())?;
                    Ok(offer_deadline.is_some())
                }
                (_, Some("board_invite")) => {
                    let job = uuid::Uuid::parse_str(&str_field(&payload["data"], "jobId")?)
                        .map_err(|e| e.to_string())?;
                    let user = uuid::Uuid::parse_str(&uid).map_err(|e| e.to_string())?;
                    let mut db = state.db.acquire().await.map_err(|e| e.to_string())?;
                    crate::match_engine::recommend::available_for_invite(&mut db, job, user).await
                }
                _ => Ok(true),
            }
            .map_err(|error| error.to_string())?;
            if !current {
                return Ok(());
            }
            if !dispatch::worker_push_is_current(state, &uid, &payload["data"]).await? {
                return Ok(());
            }
            // A foreground owner may not have enabled device notifications.
            // Send only a refresh hint; authorization always uses the database.
            if payload["data"]["type"] == "business_status" {
                let hint = json!({ "businessId": payload["data"]["businessId"] });
                let _ = tokio::time::timeout(
                    OPTIONAL_REDIS_TIMEOUT,
                    state.realtime.emit_to_user(&uid, "business_status", &hint),
                )
                .await;
            }
            if payload["data"]["type"] == "hiring_offer" {
                let hint = json!({"requestId": payload["data"]["requestId"]});
                let _ = tokio::time::timeout(
                    OPTIONAL_REDIS_TIMEOUT,
                    state.realtime.emit_to_user(&uid, "hiring_offer", &hint),
                )
                .await;
            }
            // An account without a registered device still sees the durable offer/status in the app.
            let recipient = uuid::Uuid::parse_str(&uid).map_err(|e| e.to_string())?;
            let token: Option<String> = sqlx::query_scalar(
                r#"SELECT "fcmToken" FROM users WHERE id=$1
                       AND NOT user_access_blocked(id,user_notification_scope($2,$3))"#,
            )
            .bind(recipient)
            .bind(payload["data"]["type"].as_str())
            .bind(payload["data"]["audience"].as_str())
            .fetch_optional(&state.db)
            .await
            .map_err(|e| e.to_string())?
            .flatten();
            let Some(token) = token.filter(|value| !value.is_empty()) else {
                return Ok(());
            };
            let (title, body) = if payload["data"]["type"] == "worker_job_access" {
                let Some(notice) =
                    super::current_job_access_notice(state, recipient, &payload["data"]["jobs"])
                        .await
                        .map_err(|e| e.to_string())?
                else {
                    return Ok(());
                };
                notice
            } else {
                (str_field(payload, "title")?, str_field(payload, "body")?)
            };
            let mut data = payload
                .get("data")
                .and_then(Value::as_object)
                .map(|o| {
                    o.iter()
                        .filter_map(|(k, v)| v.as_str().map(|v| (k.as_str(), v)))
                        .collect::<Vec<_>>()
                })
                .unwrap_or_default();
            if let Some(event_id) = payload.get("eventId").and_then(Value::as_str) {
                data.push(("eventId", event_id));
            }
            // Limit delivery to the remaining window, even if a device is
            // offline or the offer was queued in a later matching batch.
            if let Some(deadline) = offer_deadline {
                use crate::notifications::PushOutcome;
                data.push(("recipientId", &uid));
                return match state
                    .fcm
                    .send_tracked_push(&token, &title, &body, Some(&data), Some(deadline))
                    .await
                {
                    PushOutcome::Accepted | PushOutcome::Expired => Ok(()),
                    _ => Err("Hiring offer push delivery failed".into()),
                };
            }
            if state
                .fcm
                .send_to_user(state, &uid, &title, &body, Some(&data))
                .await
            {
                Ok(())
            } else {
                Err("Marketplace push delivery failed".into())
            }
        }
        "booking.broadcast_created" => on_broadcast_created(state, payload).await,
        "booking.accepted" => on_accepted(state, payload).await,
        "booking.cancelled" => on_cancelled(state, payload).await,
        "booking.completed" => on_completed(state, payload).await,
        "booking.payment_confirmed" => on_payment_confirmed(state, payload).await,
        other => {
            error!("unknown outbox type {} — marking processed", other);
            Ok(())
        }
    }
}

async fn on_broadcast_created(state: &AppState, p: &Value) -> Result<(), String> {
    let booking_id = str_field(p, "bookingId")?;
    let customer_id = str_field(p, "customerId")?;
    let attempt = p.get("attempt").and_then(|v| v.as_u64()).unwrap_or(1) as u32;
    let arrival_otp = str_field(p, "arrivalOtp")?;
    let batch_ids: Vec<uuid::Uuid> = p
        .get("notifiedWorkerIds")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .filter_map(|id| uuid::Uuid::parse_str(id).ok())
        .collect();
    let booking_uuid = uuid::Uuid::parse_str(&booking_id).map_err(|e| e.to_string())?;
    sqlx::query(
        r#"UPDATE booking_offer_recipients SET push_status='EXPIRED',push_retry_at=NULL
           WHERE booking_id=$1 AND worker_id=ANY($2) AND expires_at<=NOW()
             AND (push_status IS NULL OR push_status='RETRY')"#,
    )
    .bind(booking_uuid)
    .bind(&batch_ids)
    .execute(&state.db)
    .await
    .map_err(|e| e.to_string())?;
    // A profile can change while the event is queued or awaiting a retry.
    let matches = workers::matches_sub_skills("o.worker_id");
    // An admin can close this search while a broadcast is in the queue.
    // Only pin the request during the bounded cache and socket writes.
    let mut tx = state.db.begin().await.map_err(|e| e.to_string())?;
    let recipients = sqlx::query(&format!(
        r#"SELECT o.worker_id,o.expires_at,
                  COALESCE(o.push_retry_at<=NOW(),true) AS due
           FROM booking_offer_recipients o
           JOIN bookings b ON b.id=o.booking_id
           WHERE o.booking_id=$1 AND o.worker_id=ANY($2) AND o.dismissed_at IS NULL
             AND NOT user_access_blocked(o.worker_id,'earn_hourly')
             AND NOT user_access_blocked(b."customerId",'instant_help')
             AND o.expires_at>NOW() AND b.status='REQUESTED' AND b."operatorId" IS NULL
             AND (o.push_status IS NULL OR o.push_status='RETRY')
             AND {matches} FOR SHARE OF b"#,
    ))
    .bind(booking_uuid)
    .bind(batch_ids)
    .fetch_all(&mut *tx)
    .await
    .map_err(|e| e.to_string())?;

    if recipients.is_empty() {
        tx.commit().await.map_err(|e| e.to_string())?;
        return Ok(());
    }
    use sqlx::Row;
    let worker_ids: Vec<String> = recipients
        .iter()
        .map(|row| row.get::<uuid::Uuid, _>("worker_id").to_string())
        .collect();

    if attempt == 1 {
        cache_and_emit(
            state,
            &booking_id,
            json!({
                "status": "REQUESTED",
                "operatorName": null,
                "operatorId": null,
                "customerId": customer_id,
                "arrivalOtp": arrival_otp,
            }),
        )
        .await;
    }

    let notified_at = p
        .get("notifiedAt")
        .and_then(|v| v.as_str())
        .map(String::from)
        .unwrap_or_else(|| chrono::Utc::now().to_rfc3339());
    let sub_skill_ids = p.get("subSkillIds").cloned().unwrap_or(json!([]));
    let socket_payload = json!({
        "id": booking_id,
        "skill": p.get("skill").cloned().unwrap_or(Value::Null),
        "subSkillIds": sub_skill_ids,
        "serviceLocation": p.get("serviceLocation").cloned().unwrap_or(Value::Null),
        "serviceLat": p.get("serviceLat").cloned().unwrap_or(Value::Null),
        "serviceLng": p.get("serviceLng").cloned().unwrap_or(Value::Null),
        "amount": p.get("amount").cloned().unwrap_or(json!(0)),
        "type": "INSTANT",
        "customer_name": p.get("customerName").and_then(|v| v.as_str()).unwrap_or("Customer"),
        "description": p.get("description").cloned().unwrap_or(Value::Null),
        "preferredLanguages": p.get("preferredLanguages").cloned().unwrap_or(json!([])),
        "createdAt": p.get("createdAt").and_then(|v| v.as_str()).unwrap_or(notified_at.as_str()),
        "notifiedAt": notified_at,
        "attempt": attempt,
    });

    let _ = tokio::time::timeout(
        OPTIONAL_REDIS_TIMEOUT,
        futures::future::join_all(worker_ids.iter().map(|wid| {
            state
                .realtime
                .emit_to_user(wid, "new_booking_request", &socket_payload)
        })),
    )
    .await;

    tx.commit().await.map_err(|e| e.to_string())?;

    let customer_name = p
        .get("customerName")
        .and_then(|v| v.as_str())
        .unwrap_or("A customer");
    let skill = p.get("skill").and_then(|v| v.as_str()).unwrap_or("help");
    let amount = p
        .get("amount")
        .and_then(|v| v.as_f64().or_else(|| v.as_i64().map(|i| i as f64)))
        .unwrap_or(0.0);
    let service_location = p
        .get("serviceLocation")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let service_lat = p
        .get("serviceLat")
        .map(|v| v.to_string())
        .unwrap_or_default();
    let service_lng = p
        .get("serviceLng")
        .map(|v| v.to_string())
        .unwrap_or_default();
    let amount_str = amount.to_string();
    let created_at = p
        .get("createdAt")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let attempt_str = attempt.to_string();
    let description = p
        .get("description")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let preferred_languages = p
        .get("preferredLanguages")
        .map(|v| v.to_string())
        .unwrap_or_else(|| "[]".to_string());
    let sub_skill_ids = sub_skill_ids.to_string();
    let fcm_data = [
        (
            "eventId",
            p.get("eventId")
                .and_then(Value::as_str)
                .unwrap_or(&booking_id),
        ),
        ("type", "new_booking"),
        ("bookingId", booking_id.as_str()),
        ("skill", skill),
        ("subSkillIds", sub_skill_ids.as_str()),
        ("serviceLocation", service_location.as_str()),
        ("serviceLat", service_lat.as_str()),
        ("serviceLng", service_lng.as_str()),
        ("amount", amount_str.as_str()),
        ("createdAt", created_at.as_str()),
        ("notifiedAt", notified_at.as_str()),
        ("attempt", attempt_str.as_str()),
        ("customer_name", customer_name),
        ("description", description.as_str()),
        ("preferredLanguages", preferred_languages.as_str()),
    ];
    use crate::notifications::PushOutcome;
    let message = format!("{customer_name} needs {skill} help nearby · ₹{amount}/hr");
    // Owned recipient fields so push work stays `Send` for the outbox poller task.
    let jobs: Vec<(uuid::Uuid, chrono::DateTime<chrono::Utc>, bool)> = recipients
        .iter()
        .map(|row| {
            (
                row.get::<uuid::Uuid, _>("worker_id"),
                row.get::<chrono::DateTime<chrono::Utc>, _>("expires_at"),
                row.get::<bool, _>("due"),
            )
        })
        .collect();
    let mut needs_retry = false;
    let token_query = format!(
        r#"SELECT u."fcmToken" FROM users u
           JOIN booking_offer_recipients o ON o.worker_id=u.id
           JOIN bookings b ON b.id=o.booking_id
           WHERE o.worker_id=$1 AND o.booking_id=$2 AND o.dismissed_at IS NULL
             AND NOT user_access_blocked(o.worker_id,'earn_hourly')
             AND NOT user_access_blocked(b."customerId",'instant_help')
             AND o.expires_at>NOW() AND b.status='REQUESTED' AND b."operatorId" IS NULL
             AND {matches}"#
    );
    for (worker_id, expires_at, due) in jobs {
        if !due {
            continue;
        }
        // Other sends in this batch may have taken seconds. Recheck the
        // offer and current device registration just before sending.
        let Some(token) = sqlx::query_scalar::<_, Option<String>>(&token_query)
            .bind(worker_id)
            .bind(booking_uuid)
            .fetch_optional(&state.db)
            .await
            .map_err(|error| error.to_string())?
        else {
            continue;
        };
        let recipient = worker_id.to_string();
        let mut fields = fcm_data.to_vec();
        fields.push(("recipientId", &recipient));
        let (status, retry) = match token.as_deref().filter(|token| !token.is_empty()) {
            Some(token) => match state
                .fcm
                .send_tracked_push(
                    token,
                    "New Job Request",
                    &message,
                    Some(&fields),
                    Some(expires_at),
                )
                .await
            {
                PushOutcome::Accepted => ("ACCEPTED", None),
                PushOutcome::InvalidToken => ("INVALID_TOKEN", None),
                PushOutcome::Rejected => ("REJECTED", None),
                PushOutcome::Expired => ("EXPIRED", None),
                PushOutcome::RetryAfter(seconds) => ("RETRY", Some(seconds.min(86_400) as i32)),
            },
            None => ("MISSING_TOKEN", None),
        };
        sqlx::query(
            r#"UPDATE booking_offer_recipients SET push_status=$3,push_attempted_at=NOW(),
                     push_retry_at=NOW()+($4::integer * INTERVAL '1 second')
               WHERE booking_id=$1 AND worker_id=$2 AND (push_status IS NULL OR push_status='RETRY')"#,
        )
        .bind(booking_uuid)
        .bind(worker_id)
        .bind(status)
        .bind(retry)
        .execute(&state.db)
        .await
        .map_err(|error| error.to_string())?;
        if retry.is_some() {
            needs_retry = true;
        }
    }
    if needs_retry {
        Err("Some active booking offers still need push delivery".into())
    } else {
        Ok(())
    }
}

async fn on_accepted(state: &AppState, p: &Value) -> Result<(), String> {
    let booking_id = str_field(p, "bookingId")?;
    let worker_id = str_field(p, "workerId")?;
    let customer_id = p.get("customerId").and_then(|v| v.as_str());
    let operator_name = p.get("operatorName").and_then(|v| v.as_str());
    workers::sync_worker_availability(state, &worker_id).await;

    let cancelled_customer_ids: Vec<String> = p
        .get("cancelledCustomerIds")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(String::from))
                .collect()
        })
        .unwrap_or_default();
    if !cancelled_customer_ids.is_empty() {
        state
            .fcm
            .send_to_users(
                state,
                &cancelled_customer_ids,
                "Booking Cancelled",
                "The worker accepted another job. Please try booking again.",
                Some(&[("type", "booking_cancelled")]),
            )
            .await;
    }

    let cancelled_booking_ids: Vec<String> = p
        .get("cancelledBookingIds")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(String::from))
                .collect()
        })
        .unwrap_or_default();
    for cancelled_id in &cancelled_booking_ids {
        cache_and_emit(
            state,
            cancelled_id,
            json!({
                "status": "CANCELLED",
                "operatorName": null,
                "operatorId": worker_id,
                "customerId": null,
            }),
        )
        .await;
    }

    // The other requests cancelled on acceptance still need their updates
    // even if an admin has since assigned someone else to this booking.
    if !dispatch::publish_assignment(state, p, &booking_id, &worker_id, true).await? {
        return Ok(());
    }
    if let Some(cid) = customer_id {
        let title = if p["previousWorkerId"].is_string() {
            "Worker reassigned"
        } else if p["adminAssigned"] == true {
            "Worker assigned"
        } else {
            "Request Accepted!"
        };
        let name = operator_name.unwrap_or("Your worker");
        let message = if p["adminAssigned"] == true {
            format!("{name} has been assigned to your job.")
        } else {
            format!("{name} is on the way.")
        };
        state
            .fcm
            .send_to_user(
                state,
                cid,
                title,
                &message,
                Some(&[
                    ("type", "booking_accepted"),
                    ("bookingId", booking_id.as_str()),
                    ("operatorName", operator_name.unwrap_or("")),
                    ("operatorId", worker_id.as_str()),
                ]),
            )
            .await;
    }

    Ok(())
}

async fn on_cancelled(state: &AppState, p: &Value) -> Result<(), String> {
    let booking_id = str_field(p, "bookingId")?;
    let source = p.get("source").and_then(|v| v.as_str()).unwrap_or("system");
    let operator_id = p.get("operatorId").and_then(|v| v.as_str());
    let customer_id = p.get("customerId").and_then(|v| v.as_str());
    let operator_name = p.get("operatorName").and_then(|v| v.as_str());

    if source == "admin" {
        dispatch::close_offers(state, p, &booking_id, None).await;
        let recipients = customer_id
            .into_iter()
            .chain(operator_id)
            .map(str::to_owned)
            .collect::<Vec<_>>();
        state
            .fcm
            .send_to_users(
                state,
                &recipients,
                "Booking cancelled",
                "Gixbee support cancelled this job.",
                Some(&[
                    ("type", "booking_cancelled"),
                    ("bookingId", booking_id.as_str()),
                ]),
            )
            .await;
    }

    if let Some(op) = operator_id {
        if source == "customer" || source == "WORKER_NO_PROGRESS" {
            let body = if source == "WORKER_NO_PROGRESS" {
                "The customer cancelled — GPS showed you were not heading to the job."
            } else {
                "A customer cancelled their booking."
            };
            state
                .fcm
                .send_to_user(
                    state,
                    op,
                    "Booking cancelled",
                    body,
                    Some(&[
                        ("type", "booking_cancelled"),
                        ("bookingId", booking_id.as_str()),
                    ]),
                )
                .await;
        }
    }

    if source == "customer" {
        let extras = p["notifyWorkerIds"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .map(str::to_owned);
        let others: Vec<_> = get_notified_worker_ids(state, &booking_id)
            .await
            .into_iter()
            .chain(extras)
            .filter(|wid| operator_id != Some(wid.as_str()))
            .collect::<std::collections::HashSet<_>>()
            .into_iter()
            .collect();
        state
            .fcm
            .send_to_users(
                state,
                &others,
                "Booking cancelled",
                "A customer cancelled their request.",
                Some(&[
                    ("type", "booking_cancelled"),
                    ("bookingId", booking_id.as_str()),
                ]),
            )
            .await;
    }

    if source == "timeout" {
        if let Some(cid) = customer_id {
            state
                .fcm
                .send_to_user(
                    state,
                    cid,
                    "No Workers Available",
                    "No worker accepted your request within the time limit. Please try again.",
                    Some(&[
                        ("type", "booking_cancelled"),
                        ("bookingId", booking_id.as_str()),
                    ]),
                )
                .await;
        }
    }

    cache_and_emit(
        state,
        &booking_id,
        json!({
            "status": "CANCELLED",
            "operatorName": operator_name,
            "operatorId": operator_id,
            "customerId": customer_id,
            "cancelRequested": false,
            "arrivalOtp": null,
            "completionOtp": null,
        }),
    )
    .await;

    if let Some(op) = operator_id {
        workers::sync_worker_availability(state, op).await;
    }

    Ok(())
}

async fn on_completed(state: &AppState, p: &Value) -> Result<(), String> {
    let booking_id = str_field(p, "bookingId")?;
    cache_and_emit(
        state,
        &booking_id,
        json!({
            "status": "COMPLETED",
            "operatorName": p.get("operatorName").cloned().unwrap_or(Value::Null),
            "operatorId": p.get("operatorId").cloned().unwrap_or(Value::Null),
            "customerId": p.get("customerId").cloned().unwrap_or(Value::Null),
            "isPaid": p.get("isPaid").and_then(|v| v.as_bool()).unwrap_or(false),
            "workerPaidConfirmed": p.get("workerPaidConfirmed").and_then(|v| v.as_bool()).unwrap_or(false),
            "customerPaidConfirmed": p.get("customerPaidConfirmed").and_then(|v| v.as_bool()).unwrap_or(false),
        }),
    )
    .await;

    if let Some(op) = p.get("operatorId").and_then(|v| v.as_str()) {
        workers::sync_worker_availability(state, op).await;
    }
    Ok(())
}

async fn on_payment_confirmed(state: &AppState, p: &Value) -> Result<(), String> {
    let booking_id = str_field(p, "bookingId")?;
    cache_and_emit(
        state,
        &booking_id,
        json!({
            "status": p.get("status").and_then(|v| v.as_str()).unwrap_or("COMPLETED"),
            "operatorName": p.get("operatorName").cloned().unwrap_or(Value::Null),
            "operatorId": p.get("operatorId").cloned().unwrap_or(Value::Null),
            "customerId": p.get("customerId").cloned().unwrap_or(Value::Null),
            "isPaid": p.get("isPaid").and_then(|v| v.as_bool()).unwrap_or(false),
            "workerPaidConfirmed": p.get("workerPaidConfirmed").and_then(|v| v.as_bool()).unwrap_or(false),
            "customerPaidConfirmed": p.get("customerPaidConfirmed").and_then(|v| v.as_bool()).unwrap_or(false),
        }),
    )
    .await;
    Ok(())
}

async fn cache_and_emit(state: &AppState, booking_id: &str, payload: Value) {
    let status = payload
        .get("status")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_uppercase();
    let customer_id = payload.get("customerId").and_then(|v| v.as_str());
    let operator_id = payload.get("operatorId").and_then(|v| v.as_str());
    let customer_update = async {
        if let Some(cid) = customer_id {
            let mut customer_payload = payload.clone();
            customer_payload["bookingId"] = json!(booking_id);
            customer_payload["id"] = json!(booking_id);
            if status != "ACCEPTED" && status != "ARRIVED" {
                customer_payload["arrivalOtp"] = Value::Null;
            }
            state
                .realtime
                .emit_to_user(cid, "booking_status_update", &customer_payload)
                .await;
        }
    };
    let worker_update = async {
        if let Some(oid) = operator_id {
            let mut worker_payload = payload.clone();
            worker_payload["bookingId"] = json!(booking_id);
            worker_payload["id"] = json!(booking_id);
            worker_payload["arrivalOtp"] = Value::Null;
            state
                .realtime
                .emit_to_user(oid, "booking_status_update", &worker_payload)
                .await;
        }
    };
    let _ = tokio::time::timeout(OPTIONAL_REDIS_TIMEOUT, async {
        tokio::join!(
            state.redis.cache_booking_status(booking_id, &payload),
            customer_update,
            worker_update,
        )
    })
    .await;
}

async fn get_notified_worker_ids(state: &AppState, booking_id: &str) -> Vec<String> {
    let Ok(id) = uuid::Uuid::parse_str(booking_id) else {
        return vec![];
    };
    sqlx::query_scalar("SELECT worker_id::text FROM booking_offer_recipients WHERE booking_id=$1")
        .bind(id)
        .fetch_all(&state.db)
        .await
        .unwrap_or_default()
}

fn str_field(p: &Value, key: &str) -> Result<String, String> {
    p.get(key)
        .and_then(|v| v.as_str())
        .map(String::from)
        .ok_or_else(|| format!("missing {}", key))
}
