use serde_json::{json, Value};
use sqlx::PgConnection;
use uuid::Uuid;

use super::{cache_and_emit, str_field, workers, AppState, OPTIONAL_REDIS_TIMEOUT};

// A delayed A -> B event must still release A after B -> C, but must
// never close A's live job after the dispatcher has moved it back to A.
async fn still_released(
    db: &mut PgConnection,
    booking: Uuid,
    worker: Uuid,
    version: i64,
) -> Result<bool, String> {
    sqlx::query_scalar(
        r#"SELECT EXISTS (
            SELECT FROM booking_dispatch_history h
            WHERE h.booking_id=$1 AND h.version=$3 AND h.action='REASSIGNED'
              AND h.previous_worker_id=$2 AND NOT EXISTS (
                SELECT FROM booking_dispatch_history newer
                WHERE newer.booking_id=h.booking_id AND newer.version>h.version
                  AND newer.worker_id=$2
              )
        )"#,
    )
    .bind(booking)
    .bind(worker)
    .bind(version)
    .fetch_one(db)
    .await
    .map_err(|e| e.to_string())
}

pub(crate) async fn worker_push_is_current(
    state: &AppState,
    uid: &str,
    data: &Value,
) -> Result<bool, String> {
    let release = match data["type"].as_str() {
        Some("booking_assigned") => false,
        Some("booking_reassigned_away") => true,
        _ => return Ok(true),
    };
    let booking = Uuid::parse_str(&str_field(data, "bookingId")?).map_err(|e| e.to_string())?;
    let worker = Uuid::parse_str(uid).map_err(|e| e.to_string())?;
    let version = str_field(data, "dispatchVersion")?
        .parse::<i64>()
        .map_err(|e| e.to_string())?;
    if release {
        let mut db = state.db.acquire().await.map_err(|e| e.to_string())?;
        return still_released(&mut db, booking, worker, version).await;
    }
    sqlx::query_scalar(
        r#"SELECT EXISTS (
            SELECT FROM bookings WHERE id=$1 AND type='INSTANT' AND status='ACCEPTED'
              AND "operatorId"=$2 AND "dispatchVersion"=$3
        )"#,
    )
    .bind(booking)
    .bind(worker)
    .bind(version)
    .fetch_one(&state.db)
    .await
    .map_err(|e| e.to_string())
}

// These recipients lost an offer or their assignment, not the booking itself.
// Do not write CANCELLED to the shared status cache or include either OTP.
pub(super) async fn close_offers(
    state: &AppState,
    event: &Value,
    booking_id: &str,
    released: Option<&str>,
) {
    let excluded =
        ["workerId", "operatorId", "customerId", "previousWorkerId"].map(|key| event[key].as_str());
    let recipients = event["notifyWorkerIds"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .filter(|id| !excluded.contains(&Some(*id)))
        .chain(released);
    let patch = json!({"id":booking_id, "bookingId":booking_id, "status":"CANCELLED"});
    let _ = tokio::time::timeout(
        OPTIONAL_REDIS_TIMEOUT,
        futures::future::join_all(recipients.map(|id| {
            state
                .realtime
                .emit_to_user(id, "booking_status_update", &patch)
        })),
    )
    .await;
}

pub(crate) async fn publish_assignment(
    state: &AppState,
    event: &Value,
    booking_id: &str,
    worker_id: &str,
    emit_accepted: bool,
) -> Result<bool, String> {
    let booking = Uuid::parse_str(booking_id).map_err(|e| e.to_string())?;
    let previous = event["previousWorkerId"].as_str();
    if let Some(id) = previous {
        workers::sync_worker_availability(state, id).await;
    }
    // Serialize the bounded cache/socket writes with job changes. A push can
    // take much longer, so release the lock before any Firebase request.
    let mut tx = state.db.begin().await.map_err(|e| e.to_string())?;
    let version = event["dispatchVersion"].as_i64();
    let (current, no_progress, cancel_requested) = sqlx::query_as::<_, (bool, bool, bool)>(
        r#"SELECT coalesce(status='ACCEPTED' AND "operatorId"::text=$2 AND "customerId"::text=$3
              AND CASE WHEN $4::bigint IS NULL THEN "arrivalOtp" IS NOT DISTINCT FROM $5::text
                       ELSE "dispatchVersion"=$4 END, false),
                  "workerNoProgressAt" IS NOT NULL, "cancelRequestedAt" IS NOT NULL
           FROM bookings WHERE id=$1 FOR SHARE"#,
    )
    .bind(booking)
    .bind(worker_id)
    .bind(event["customerId"].as_str())
    .bind(version)
    .bind(event["arrivalOtp"].as_str())
    .fetch_optional(&mut *tx)
    .await
    .map_err(|e| e.to_string())?
    .unwrap_or_default();

    if let (Some(id), Some(version)) = (previous, version) {
        let uid = Uuid::parse_str(id).map_err(|e| e.to_string())?;
        if still_released(&mut tx, booking, uid, version).await? {
            close_offers(state, event, booking_id, Some(id)).await;
        }
    } else if current && event["adminAssigned"] == true {
        close_offers(state, event, booking_id, None).await;
    }

    if current {
        let customer_id = str_field(event, "customerId")?;
        let patch = json!({
            "id":booking_id,
            "bookingId":booking_id,
            "status":"ACCEPTED",
            "operatorName":event["operatorName"],
            "operatorId":worker_id,
            "customerId":customer_id,
            "workerNoProgress":no_progress,
            "cancelRequested":cancel_requested,
            "arrivalOtp":event["arrivalOtp"]
        });
        let _ = tokio::time::timeout(OPTIONAL_REDIS_TIMEOUT, async {
            tokio::join!(cache_and_emit(state, booking_id, patch.clone()), async {
                if emit_accepted {
                    state
                        .realtime
                        .emit_to_user(&customer_id, "booking_accepted", &patch)
                        .await;
                }
            })
        })
        .await;
    }
    tx.commit().await.map_err(|e| e.to_string())?;
    Ok(current)
}
