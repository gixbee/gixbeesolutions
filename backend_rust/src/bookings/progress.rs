use rust_decimal::prelude::ToPrimitive;
use serde_json::json;
use sqlx::Row;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::redis::{WorkerLocationSnapshot, OPTIONAL_REDIS_TIMEOUT};
use crate::state::AppState;
use crate::workers;

const GPS_LOCATION_MAX_AGE_MS: i64 = 90_000;
const PROGRESS_NEAR_JOB_KM: f64 = 0.5;
const PROGRESS_MIN_CLOSER_KM: f64 = 0.3;
const PROGRESS_STRIKE_THRESHOLD: i32 = 2;

pub struct ProgressEvaluation {
    pub progressing: bool,
    pub reason: String,
    pub distance_km: Option<f64>,
}

pub fn evaluate_worker_progress(
    service_lat: Option<f64>,
    service_lng: Option<f64>,
    accept_distance_km: Option<f64>,
    location: Option<&WorkerLocationSnapshot>,
    now_ms: i64,
) -> ProgressEvaluation {
    let location = match location {
        Some(loc) if loc.lat.is_finite() && loc.lng.is_finite() => loc,
        _ => {
            return ProgressEvaluation {
                progressing: false,
                reason: "No recent location update found.".into(),
                distance_km: None,
            };
        }
    };

    if let Some(ts) = location.timestamp_ms {
        let age = now_ms - ts;
        if age > GPS_LOCATION_MAX_AGE_MS {
            return ProgressEvaluation {
                progressing: false,
                reason: "Location update is stale (GPS not fresh).".into(),
                distance_km: None,
            };
        }
    }

    let job_lat = service_lat.filter(|v| v.is_finite());
    let job_lng = service_lng.filter(|v| v.is_finite());
    if job_lat.is_none() || job_lng.is_none() {
        return ProgressEvaluation {
            progressing: true,
            reason: "No job coordinates — skip check.".into(),
            distance_km: None,
        };
    }

    let distance_km = haversine_km(
        location.lat,
        location.lng,
        job_lat.unwrap(),
        job_lng.unwrap(),
    );
    if distance_km <= PROGRESS_NEAR_JOB_KM {
        return ProgressEvaluation {
            progressing: true,
            reason: format!("Worker is near the job ({:.2} km).", distance_km),
            distance_km: Some(distance_km),
        };
    }

    if let Some(accept_dist) = accept_distance_km.filter(|d| d.is_finite()) {
        let closer_by = accept_dist - distance_km;
        if closer_by >= PROGRESS_MIN_CLOSER_KM {
            return ProgressEvaluation {
                progressing: true,
                reason: format!("Worker moved {:.2} km closer.", closer_by),
                distance_km: Some(distance_km),
            };
        }
        return ProgressEvaluation {
            progressing: false,
            reason: format!(
                "Worker has not progressed (only {:.2} km closer; still {:.2} km away).",
                closer_by, distance_km
            ),
            distance_km: Some(distance_km),
        };
    }

    if distance_km <= 5.0 {
        return ProgressEvaluation {
            progressing: true,
            reason: "Within 5 km (legacy, no accept baseline).".into(),
            distance_km: Some(distance_km),
        };
    }

    ProgressEvaluation {
        progressing: false,
        reason: format!(
            "Worker is too far ({:.2} km) without accept baseline.",
            distance_km
        ),
        distance_km: Some(distance_km),
    }
}

pub struct GpsStrikeResult {
    pub strikes: i32,
    pub free_cancel_enabled: bool,
}

pub async fn add_gps_strike(
    state: &AppState,
    booking_id: &str,
    version: i64,
    expected_strikes: i32,
) -> AppResult<Option<GpsStrikeResult>> {
    let bid = Uuid::parse_str(booking_id)?;
    let mut tx = state.db.begin().await?;
    // GPS was read outside the transaction. The next worker can also have zero
    // strikes, so the strike count alone cannot identify the assignment.
    let row = sqlx::query(
        r#"SELECT "customerId", "operatorId", skill FROM bookings
           WHERE id=$1 AND status='ACCEPTED' AND "gpsStrikes"=$2
             AND "dispatchVersion"=$3 AND "workerNoProgressAt" IS NULL FOR UPDATE"#,
    )
    .bind(bid)
    .bind(expected_strikes)
    .bind(version)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(row) = row else {
        return Ok(None);
    };
    let strikes = expected_strikes + 1;
    let free = strikes >= PROGRESS_STRIKE_THRESHOLD;
    sqlx::query(r#"UPDATE bookings SET "gpsStrikes"=$2,"workerNoProgressAt"=CASE WHEN $3 THEN NOW() ELSE NULL END WHERE id=$1"#)
        .bind(bid).bind(strikes).bind(free).execute(&mut *tx).await?;
    sqlx::query(r#"INSERT INTO outbox_events (id,type,"aggregateId",payload) VALUES ($1,'booking.gps_progress',$2,$3)"#)
        .bind(Uuid::new_v4()).bind(bid).bind(json!({"bookingId":bid,"customerId":row.get::<Uuid,_>("customerId"),
            "operatorId":row.get::<Option<Uuid>,_>("operatorId"),"skill":row.get::<Option<String>,_>("skill"),
            "dispatchVersion":version,"strikes":strikes,"freeCancel":free}))
        .execute(&mut *tx).await?;
    tx.commit().await?;
    Ok(Some(GpsStrikeResult {
        strikes,
        free_cancel_enabled: free,
    }))
}

pub async fn dispatch_gps_progress(state: &AppState, payload: &serde_json::Value) -> AppResult<()> {
    let booking_id = payload["bookingId"]
        .as_str()
        .ok_or_else(|| AppError::BadRequest("Missing booking ID".into()))?;
    let customer = payload["customerId"]
        .as_str()
        .ok_or_else(|| AppError::BadRequest("Missing customer ID".into()))?;
    let Some(operator) = payload["operatorId"].as_str() else {
        return Ok(());
    };
    let strikes = payload["strikes"].as_i64().unwrap_or(0);
    let free = payload["freeCancel"].as_bool() == Some(true);
    // Suppress obsolete warnings, including pre-upgrade events without a version.
    // Keep the lock through the bounded cache write, never through FCM delivery.
    let mut tx = state.db.begin().await?;
    let current = sqlx::query_as::<_, (bool, Option<String>)>(
        r#"SELECT b.status='ACCEPTED', u.name
           FROM bookings b JOIN users u ON u.id=b."operatorId"
           WHERE b.id=$1 AND b."operatorId"=$2 AND b."customerId"=$3
             AND b."gpsStrikes"=$4 AND (b."workerNoProgressAt" IS NOT NULL)=$5
             AND (b.status<>'ACCEPTED' OR $6::bigint IS NULL OR b."dispatchVersion"=$6)
           FOR SHARE OF b"#,
    )
    .bind(Uuid::parse_str(booking_id)?)
    .bind(Uuid::parse_str(operator)?)
    .bind(Uuid::parse_str(customer)?)
    .bind(strikes)
    .bind(free)
    .bind(payload["dispatchVersion"].as_i64())
    .fetch_optional(&mut *tx)
    .await?;
    let Some((accepted, name)) = current else {
        return Ok(());
    };
    if free && accepted {
        let _ = tokio::time::timeout(
            OPTIONAL_REDIS_TIMEOUT,
            emit_worker_no_progress(state, booking_id, customer, Some(operator), name.as_deref()),
        )
        .await;
    }
    tx.commit().await?;
    if free {
        // A valid forfeit can still be recorded after the customer cancelled.
        let reason = format!(
            "A {} job showed no GPS progress toward the customer; customer may cancel free.",
            payload["skill"].as_str().unwrap_or("service")
        );
        workers::record_strike(state, operator, "GPS_FORFEIT", booking_id, &reason).await?;
        if accepted {
            state.fcm.send_to_user(state, customer, "Pro not moving", "Your pro does not appear to be heading your way. You can cancel this booking at no cost.",
                Some(&[("type","worker_no_progress"),("bookingId",booking_id)])).await;
        }
    } else if accepted {
        state.fcm.send_to_user(state, operator, "GPS warning",
            &format!("Progress warning {strikes}/{PROGRESS_STRIKE_THRESHOLD}: please head to the service location."),
            Some(&[("type","gps_strike"),("bookingId",booking_id)])).await;
    }
    Ok(())
}
async fn emit_worker_no_progress(
    state: &AppState,
    booking_id: &str,
    customer_id: &str,
    operator_id: Option<&str>,
    operator_name: Option<&str>,
) {
    let patch = json!({
        "status": "ACCEPTED",
        "bookingId": booking_id,
        "id": booking_id,
        "operatorId": operator_id,
        "operatorName": operator_name,
        "customerId": customer_id,
        "workerNoProgress": true,
    });
    let _ = state.redis.cache_booking_status(booking_id, &patch).await;
    state
        .realtime
        .emit_to_user(customer_id, "booking_status_update", &patch)
        .await;
    if let Some(oid) = operator_id {
        state
            .realtime
            .emit_to_user(oid, "booking_status_update", &patch)
            .await;
    }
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

pub async fn load_progress_context(
    state: &AppState,
    booking_id: &str,
    version: i64,
) -> AppResult<
    Option<(
        Uuid,
        Option<WorkerLocationSnapshot>,
        Option<f64>,
        Option<f64>,
        Option<f64>,
    )>,
> {
    let bid = Uuid::parse_str(booking_id)?;
    let row = sqlx::query(
        r#"SELECT "operatorId", "serviceLat", "serviceLng", "acceptDistanceKm"
           FROM bookings WHERE id=$1 AND "dispatchVersion"=$2
             AND status='ACCEPTED' AND "workerNoProgressAt" IS NULL"#,
    )
    .bind(bid)
    .bind(version)
    .fetch_optional(&state.db)
    .await?;

    let row = match row {
        Some(r) => r,
        None => return Ok(None),
    };

    let operator_id = row.try_get::<Option<Uuid>, _>("operatorId").ok().flatten();
    let worker_id = match operator_id {
        Some(id) => id,
        None => return Ok(None),
    };

    let service_lat = row
        .try_get::<Option<rust_decimal::Decimal>, _>("serviceLat")
        .ok()
        .flatten()
        .and_then(|d| d.to_f64());
    let service_lng = row
        .try_get::<Option<rust_decimal::Decimal>, _>("serviceLng")
        .ok()
        .flatten()
        .and_then(|d| d.to_f64());
    let accept_distance = row
        .try_get::<Option<rust_decimal::Decimal>, _>("acceptDistanceKm")
        .ok()
        .flatten()
        .and_then(|d| d.to_f64());

    let location = state
        .redis
        .get_worker_location_detail(&worker_id.to_string())
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?;

    Ok(Some((
        worker_id,
        location,
        service_lat,
        service_lng,
        accept_distance,
    )))
}
