use super::{reservation_json_view, ReservationView};
use crate::common::pg::RENTAL_RESERVATION_COLS;
use axum::{
    extract::{Path, State},
    Json,
};
use chrono::{DateTime, Duration, Utc};
use rand::Rng;
use rust_decimal::prelude::ToPrimitive;
use rust_decimal::Decimal;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;

pub const HOLD_MINUTES: i64 = 10;

/// The existing order API charges whole rupees. Keep any fractional remainder
/// in the rental balance instead of deducting more than the checkout collects.
pub fn advance_due(listed: Decimal, percent: Decimal, total: Decimal) -> Decimal {
    if total <= Decimal::ZERO {
        return Decimal::ZERO;
    }
    let listed = listed.round_dp(2);
    if listed > Decimal::ZERO {
        return listed.min(total).trunc();
    }
    let percent = if percent > Decimal::ZERO {
        percent.min(Decimal::from(100))
    } else {
        Decimal::from(20)
    };
    let amount = (total * percent / Decimal::from(100)).round_dp(2);
    amount.max(Decimal::ONE).min(total).trunc()
}

/// Older quotes may include an estimate even when no payment was taken.
pub(super) fn paid_advance(row: &sqlx::postgres::PgRow) -> Decimal {
    if row.get::<String, _>("paymentStatus") == "ADVANCE_PAID" {
        row.get::<Decimal, _>("advanceAmount").trunc()
    } else {
        Decimal::ZERO
    }
}

pub fn otp() -> String {
    format!("{:04}", rand::thread_rng().gen_range(0..10_000))
}

pub fn hold_deadline(now: DateTime<Utc>) -> DateTime<Utc> {
    now + Duration::minutes(HOLD_MINUTES)
}

/// Releases expired temp holds so the units return to the catalog.
pub async fn expire_holds(tx: &mut sqlx::Transaction<'_, sqlx::Postgres>) -> AppResult<()> {
    sqlx::query(
        r#"UPDATE rental_reservations
           SET status = 'CANCELLED'::rental_reservations_status_enum,
               "paymentStatus" = 'EXPIRED',
               "updatedAt" = NOW()
           WHERE status::text IN ('TEMP_HOLD','PAYMENT_PENDING')
             AND "holdExpiresAt" IS NOT NULL
             AND "holdExpiresAt" < NOW()"#,
    )
    .execute(&mut **tx)
    .await?;
    Ok(())
}

pub fn gateway_configured(state: &AppState) -> bool {
    crate::config::is_real_secret(state.config.razorpay_key_id.as_deref())
        && crate::config::is_real_secret(state.config.razorpay_key_secret.as_deref())
}

pub(crate) async fn expire_owner_requests(state: &AppState) -> AppResult<()> {
    let mut tx = state.db.begin().await?;
    let expired = sqlx::query(
        r#"WITH due AS (
             SELECT id FROM rental_reservations WHERE status IN ('PENDING','PENDING_OWNER_CONFIRMATION')
               AND "ownerConfirmationDueAt"<=NOW()
             ORDER BY "ownerConfirmationDueAt",id LIMIT 25 FOR UPDATE SKIP LOCKED
           )
           UPDATE rental_reservations r SET status='CANCELLED',"updatedAt"=NOW(),
             "priceBreakdown"=COALESCE("priceBreakdown",'{}'::jsonb)
               || jsonb_build_object('cancellationReason','OWNER_CONFIRMATION_TIMEOUT')
               || CASE WHEN "paymentStatus"='ADVANCE_PAID'
                    THEN jsonb_build_object('refundStatus','REFUND_REQUIRED')
                    ELSE '{}'::jsonb END
           FROM due WHERE r.id=due.id RETURNING r.id,r."renterId",r."paymentStatus""#,
    ).fetch_all(&mut *tx).await?;
    for row in expired {
        let reservation: Uuid = row.get("id");
        let paid = row.get::<String, _>("paymentStatus") == "ADVANCE_PAID";
        if paid {
            // Schedule the refund separately so the deadline job never takes
            // payment-order locks while holding reservation locks.
            enqueue_advance_refund(&mut tx, reservation).await?;
        }
        crate::outbox::notify(
            &mut tx, reservation, row.get("renterId"), "Rental request expired",
            if paid {
                "The shop did not confirm in time. Your advance refund has been queued."
            } else {
                "The shop did not confirm in time. You can make a new request."
            },
            json!({"type":"rental_status","reservationId":reservation,"status":"CANCELLED","audience":"renter"}),
        ).await?;
    }
    tx.commit().await?;
    Ok(())
}

pub(super) async fn enqueue_advance_refund(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    reservation: Uuid,
) -> AppResult<()> {
    sqlx::query(
        r#"INSERT INTO outbox_events (id,type,"aggregateId",payload)
           VALUES ($1,'rental.owner_confirmation_refund',$2,$3)"#,
    )
    .bind(Uuid::new_v4())
    .bind(reservation)
    .bind(json!({"reservationId": reservation}))
    .execute(&mut **tx)
    .await?;
    Ok(())
}
#[derive(Deserialize)]
pub(super) struct OtpBody {
    kind: String,
    code: String,
    #[serde(default)]
    usage: super::calendar::Usage,
    note: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SettleBody {
    #[serde(default)]
    late_fee: f64,
    #[serde(default)]
    damage_amount: f64,
}

pub async fn advance_order(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
) -> AppResult<Json<Value>> {
    let rid = Uuid::parse_str(&res_id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    expire_holds(&mut tx).await?;
    let row = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1 FOR UPDATE"#
    ))
    .bind(rid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Reservation not found".into()))?;
    if row.get::<Uuid, _>("renterId") != uid {
        return Err(AppError::Forbidden("You cannot pay for this rental".into()));
    }
    let status = row.get::<String, _>("status");
    if !matches!(status.as_str(), "TEMP_HOLD" | "PAYMENT_PENDING") {
        return Err(AppError::Conflict(
            "This rental is not waiting for an advance payment".into(),
        ));
    }
    if row
        .try_get::<Option<DateTime<Utc>>, _>("holdExpiresAt")
        .ok()
        .flatten()
        .is_some_and(|d| d < Utc::now())
    {
        return Err(AppError::Conflict(
            "This hold expired. Start a new reservation.".into(),
        ));
    }
    let advance = row
        .try_get::<Decimal, _>("advanceAmount")
        .unwrap_or(Decimal::ZERO)
        .trunc();
    let rupees = advance.to_i32().unwrap_or(0);
    if rupees < 1 {
        return Err(AppError::BadRequest(
            "No advance is due on this rental".into(),
        ));
    }
    sqlx::query(
        r#"UPDATE rental_reservations
           SET status = 'PAYMENT_PENDING'::rental_reservations_status_enum,
               "paymentStatus" = 'PAYMENT_PENDING',
               "updatedAt" = NOW()
           WHERE id = $1"#,
    )
    .bind(rid)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;

    crate::payments::create_razorpay_order(
        &state,
        &user.user_id,
        crate::payments::PURPOSE_RENTAL_ADVANCE,
        rupees,
        Some(json!({ "reservationId": rid })),
    )
    .await
}

pub async fn verify_otp(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
    Json(body): Json<OtpBody>,
) -> AppResult<Json<Value>> {
    let rid = Uuid::parse_str(&res_id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let kind = body.kind.trim().to_ascii_lowercase();
    let code = body.code.trim();
    if code.len() != 4 || !code.chars().all(|c| c.is_ascii_digit()) {
        return Err(AppError::BadRequest("Enter the 4-digit OTP".into()));
    }
    if !matches!(kind.as_str(), "handover" | "return") {
        return Err(AppError::BadRequest("Unknown rental OTP".into()));
    }
    let mut tx = state.db.begin().await?;
    let item = sqlx::query(
        r#"SELECT i.id, i."ownerId" FROM rental_items i
           JOIN rental_reservations r ON r."itemId" = i.id
           WHERE r.id = $1 FOR UPDATE OF i"#,
    )
    .bind(rid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Reservation not found".into()))?;
    if item.get::<Uuid, _>("ownerId") != uid {
        return Err(AppError::Forbidden(
            "Only the rental store can verify this OTP".into(),
        ));
    }
    let row = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1 FOR UPDATE"#
    ))
    .bind(rid)
    .fetch_one(&mut *tx)
    .await?;
    let status = row.get::<String, _>("status");
    let expected = if kind == "handover" {
        row.try_get::<Option<String>, _>("handoverOtp")
            .ok()
            .flatten()
    } else {
        row.try_get::<Option<String>, _>("returnOtp").ok().flatten()
    };
    if expected.as_deref() != Some(code) {
        return Err(AppError::Forbidden("That OTP does not match".into()));
    }
    sqlx::query("SELECT set_config('gixbee.rental_actor','Owner',true)")
        .execute(&mut *tx)
        .await?;
    let mut breakdown = row.get::<Value, _>("priceBreakdown");
    if breakdown["rentalTerms"]["track"].is_string() {
        let start = row.get::<chrono::NaiveDateTime, _>("startTime");
        let end = row.get::<chrono::NaiveDateTime, _>("endTime");
        let note = body.note.as_deref().unwrap_or_default().trim();
        if note.chars().count() > 300 {
            return Err(AppError::BadRequest(
                "Use up to 300 characters for the condition note".into(),
            ));
        }
        // Keep the agreed package and captured amounts immutable. Both sides
        // can review the metered estimate before settling any extras directly.
        let mut usage = breakdown["rentalTerms"].clone();
        if kind == "handover" {
            if Utc::now().naive_utc() < start || Utc::now().naive_utc() >= end {
                return Err(AppError::Conflict(
                    "Dispatch during the reserved time".into(),
                ));
            }
            super::calendar::dispatch(&body.usage, &mut usage)?;
            breakdown["dispatchMeter"] = usage["dispatchMeter"].clone();
            breakdown["walkaroundOk"] = usage["walkaroundOk"].clone();
            breakdown["conditionNote"] = json!(note);
        } else {
            if status != "ACTIVE" {
                return Err(AppError::Conflict(
                    "Dispatch this rental before recording a return".into(),
                ));
            }
            usage["dispatchMeter"] = breakdown["dispatchMeter"].clone();
            let extra = super::calendar::extra_price(
                &body.usage,
                &mut usage,
                (end - start).num_milliseconds(),
            )?;
            for field in ["returnMeter", "extraHours", "extraKm"] {
                breakdown[field] = usage[field].clone();
            }
            breakdown["returnNote"] = json!(note);
            breakdown["extras"] = json!(extra);
            breakdown["finalEstimate"] = json!(row.get::<Decimal, _>("totalPrice") + extra);
        }
        sqlx::query(r#"UPDATE rental_reservations SET "priceBreakdown"=$2 WHERE id=$1"#)
            .bind(rid)
            .bind(breakdown)
            .execute(&mut *tx)
            .await?;
    }
    if kind == "handover" {
        if status != "CONFIRMED" {
            return Err(AppError::Conflict(
                "Handover OTP is for a confirmed rental".into(),
            ));
        }
        sqlx::query(
            r#"UPDATE rental_reservations
               SET "ownerHandedOverAt" = COALESCE("ownerHandedOverAt", NOW()),
                   "renterCollectedAt" = COALESCE("renterCollectedAt", NOW()),
                   status = 'ACTIVE'::rental_reservations_status_enum,
                   "updatedAt" = NOW()
               WHERE id = $1"#,
        )
        .bind(rid)
        .execute(&mut *tx)
        .await?;
    } else {
        if !matches!(status.as_str(), "ACTIVE" | "CONFIRMED") {
            return Err(AppError::Conflict(
                "Return OTP is for an active rental".into(),
            ));
        }
        sqlx::query(
            r#"UPDATE rental_reservations
               SET "ownerReturnedAt" = COALESCE("ownerReturnedAt", NOW()),
                   "renterReturnedAt" = COALESCE("renterReturnedAt", NOW()),
                   status = (CASE WHEN "ownerPaidAt" IS NOT NULL AND "renterPaidAt" IS NOT NULL
                       AND (coalesce(("priceBreakdown"->>'deposit')::numeric,0)=0
                            OR ("ownerRefundedAt" IS NOT NULL AND "renterRefundedAt" IS NOT NULL))
                       THEN 'COMPLETED' ELSE 'RETURN_PENDING' END)::rental_reservations_status_enum,
                   "updatedAt" = NOW()
               WHERE id = $1"#,
        )
        .bind(rid)
        .execute(&mut *tx)
        .await?;
    }
    if kind == "return"
        && row
            .get::<Option<DateTime<Utc>>, _>("renterPaidAt")
            .is_none()
    {
        crate::outbox::notify(
            &mut tx,
            rid,
            row.get("renterId"),
            "Rental settlement needed",
            "Return OTP verified. Complete settlement to close the rental.",
            json!({"type":"rental_status","reservationId":rid,"audience":"renter"}),
        )
        .await?;
    }
    let out = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1"#
    ))
    .bind(rid)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(reservation_json_view(
        &out,
        Some(ReservationView::Owner),
    )))
}

pub async fn settle(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
    Json(body): Json<SettleBody>,
) -> AppResult<Json<Value>> {
    let rid = Uuid::parse_str(&res_id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    if !(0.0..=99_999_999.0).contains(&body.late_fee)
        || !(0.0..=99_999_999.0).contains(&body.damage_amount)
    {
        return Err(AppError::BadRequest(
            "Settlement amounts are invalid".into(),
        ));
    }
    let late = Decimal::from_f64_retain(body.late_fee)
        .unwrap_or(Decimal::ZERO)
        .round_dp(2);
    let damage = Decimal::from_f64_retain(body.damage_amount)
        .unwrap_or(Decimal::ZERO)
        .round_dp(2);
    let mut tx = state.db.begin().await?;
    let item = sqlx::query(
        r#"SELECT i."ownerId" FROM rental_items i
           JOIN rental_reservations r ON r."itemId" = i.id
           WHERE r.id = $1 FOR UPDATE OF i"#,
    )
    .bind(rid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Reservation not found".into()))?;
    if item.get::<Uuid, _>("ownerId") != uid {
        return Err(AppError::Forbidden(
            "Only the rental store can settle this booking".into(),
        ));
    }
    let row = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1 FOR UPDATE"#
    ))
    .bind(rid)
    .fetch_one(&mut *tx)
    .await?;
    let status = row.get::<String, _>("status");
    if !matches!(status.as_str(), "ACTIVE" | "RETURN_PENDING") {
        return Err(AppError::Conflict(
            "Settlement is available after handover".into(),
        ));
    }
    let total = row
        .try_get::<Decimal, _>("totalPrice")
        .unwrap_or(Decimal::ZERO);
    if row.get::<String, _>("paymentStatus") == "SETTLED" {
        return Err(AppError::Conflict("This rental is already settled".into()));
    }
    let advance = paid_advance(&row);
    let remaining = (total - advance + late + damage)
        .max(Decimal::ZERO)
        .round_dp(2);
    sqlx::query(
        r#"UPDATE rental_reservations
           SET "lateFee" = $1, "damageAmount" = $2, "remainingAmount" = $3, "updatedAt" = NOW()
           WHERE id = $4"#,
    )
    .bind(late)
    .bind(damage)
    .bind(remaining)
    .bind(rid)
    .execute(&mut *tx)
    .await?;
    let out = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1"#
    ))
    .bind(rid)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(reservation_json_view(
        &out,
        Some(ReservationView::Owner),
    )))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn twenty_percent_floor_when_the_store_did_not_set_an_advance() {
        assert_eq!(
            advance_due(Decimal::ZERO, Decimal::ZERO, Decimal::from(1000)),
            Decimal::from(200)
        );
        assert_eq!(
            advance_due(Decimal::from(50), Decimal::ZERO, Decimal::from(1000)),
            Decimal::from(50)
        );
        assert_eq!(
            advance_due(Decimal::from(5000), Decimal::ZERO, Decimal::from(1000)),
            Decimal::from(1000)
        );
        assert_eq!(
            advance_due(Decimal::ZERO, Decimal::ZERO, Decimal::ZERO),
            Decimal::ZERO
        );
        assert_eq!(
            advance_due(Decimal::ZERO, Decimal::ZERO, Decimal::new(4, 0)),
            Decimal::ONE
        );
        assert_eq!(
            advance_due(Decimal::ZERO, Decimal::from(10), Decimal::from(1000)),
            Decimal::from(100)
        );
    }

    #[test]
    fn advance_matches_the_amount_submitted_to_checkout() {
        let total = Decimal::new(99550, 2);
        assert_eq!(
            advance_due(Decimal::ZERO, Decimal::ZERO, total),
            Decimal::from(199)
        );
        assert_eq!(
            advance_due(Decimal::new(10050, 2), Decimal::ZERO, total),
            Decimal::from(100)
        );
        assert_eq!(
            advance_due(Decimal::ZERO, Decimal::from(10), total),
            Decimal::from(99)
        );
    }

    #[test]
    fn otp_is_always_four_digits() {
        for _ in 0..20 {
            let code = otp();
            assert_eq!(code.len(), 4);
            assert!(code.chars().all(|c| c.is_ascii_digit()));
        }
    }
}
