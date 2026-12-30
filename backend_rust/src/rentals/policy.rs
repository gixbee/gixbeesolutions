use chrono::{DateTime, Utc};
use rust_decimal::Decimal;

use crate::error::{AppError, AppResult};
use serde_json::Value;

fn bad_package() -> AppError {
    AppError::BadRequest("Invalid rental package, rate or duration".into())
}

fn vehicle_hours(mode: &str) -> Option<i64> {
    match mode {
        "4h_40km" => Some(4),
        "8h_80km" => Some(8),
        "per_day" => Some(12),
        _ => None,
    }
}

fn amount(raw: &Value) -> AppResult<Decimal> {
    raw.as_number()
        .and_then(|n| n.to_string().parse::<Decimal>().ok())
        .filter(|n| n.scale() <= 2 && (Decimal::ZERO..=Decimal::from(99_999_999)).contains(n))
        .ok_or_else(bad_package)
}

pub(super) fn validate_terms(terms: &Value) -> AppResult<()> {
    let fields = terms.as_object().ok_or_else(bad_package)?;
    // Existing hourly / daily listings keep the original price engine.
    if fields.is_empty() {
        return Ok(());
    }
    if terms.to_string().len() > 8192 {
        return Err(bad_package());
    }
    let vehicle = match terms["track"].as_str() {
        Some("vehicle") => true,
        Some("equipment") => false,
        _ => return Err(bad_package()),
    };
    let rates = terms["rates"]
        .as_object()
        .filter(|r| !r.is_empty())
        .ok_or_else(bad_package)?;
    for (key, rate) in rates {
        let valid = if vehicle {
            vehicle_hours(key).is_some()
        } else if terms["perUnitOnly"] == true {
            key == "per_unit_per_day"
        } else {
            matches!(
                key.as_str(),
                "hourly" | "full_day" | "half_day" | "per_unit_per_day"
            )
        };
        if !valid || amount(rate)? <= Decimal::ZERO {
            return Err(bad_package());
        }
    }
    for key in [
        "extraKmRate",
        "extraHourRate",
        "driverBatta",
        "nightHaltRate",
        "overtimeRate",
    ] {
        if let Some(rate) = fields.get(key) {
            amount(rate)?;
        }
    }
    if vehicle {
        match terms["rentalMode"].as_str() {
            Some("self_drive") if terms["blackPlateConfirmed"] != true => {
                return Err(AppError::BadRequest(
                    "Confirm commercial black-plate registration for self-drive rentals".into(),
                ));
            }
            Some("self_drive" | "with_driver") => (),
            _ => return Err(bad_package()),
        }
    } else {
        if rates.contains_key("full_day") && !matches!(terms["fullDayHours"].as_i64(), Some(1..=24))
        {
            return Err(bad_package());
        }
        match terms["minBillingMode"].as_str() {
            Some("min_hours") if matches!(terms["minHours"].as_i64(), Some(1..=8784)) => (),
            Some("min_half_day") if rates.contains_key("half_day") => (),
            Some("none") | None => (),
            _ => return Err(bad_package()),
        }
    }
    Ok(())
}

/// Price per item. Deposit, quantity and delivery are applied once by reserve.
pub(super) fn package_price(
    terms: &Value,
    mode: &str,
    duration_ms: i64,
    night_halt: bool,
) -> AppResult<Decimal> {
    validate_terms(terms)?;
    if duration_ms <= 0 {
        return Err(bad_package());
    }
    let rates = &terms["rates"];
    let price = amount(&rates[mode])?;
    const HOUR: i64 = 3_600_000;
    if let Some(hours) = vehicle_hours(mode) {
        if duration_ms != hours * HOUR {
            return Err(bad_package());
        }
        let mut total = price;
        if terms["rentalMode"] == "with_driver" && terms.get("driverBatta").is_some() {
            total += amount(&terms["driverBatta"])?;
        }
        if night_halt {
            total += amount(&terms["nightHaltRate"])?;
        }
        return Ok(total);
    }
    if night_halt {
        return Err(bad_package());
    }
    let blocks = |hrs: i64| Decimal::from(1 + (duration_ms - 1) / (hrs * HOUR));
    let total = match mode {
        "half_day" => blocks(4) * price,
        "per_unit_per_day" => blocks(24) * price,
        "full_day" => blocks(terms["fullDayHours"].as_i64().ok_or_else(bad_package)?) * price,
        "hourly" if terms["minBillingMode"] == "min_half_day" && duration_ms < 4 * HOUR => {
            amount(&rates["half_day"])?
        }
        "hourly" => {
            let min = if terms["minBillingMode"] == "min_hours" {
                terms["minHours"].as_i64().ok_or_else(bad_package)?
            } else {
                0
            };
            price * Decimal::from(duration_ms.max(min * HOUR)) / Decimal::from(HOUR)
        }
        _ => return Err(bad_package()),
    };
    Ok(total.round_dp_with_strategy(2, rust_decimal::RoundingStrategy::MidpointAwayFromZero))
}

#[cfg(test)]
mod package_tests {
    use super::*;
    use serde_json::json;
    const HOUR: i64 = 3_600_000;

    #[test]
    fn equipment_blocks_and_minimums() {
        let mut t = json!({"track":"equipment","rates":{"hourly":100,"half_day":340,"full_day":600,"per_unit_per_day":35},"minBillingMode":"min_hours","minHours":3,"fullDayHours":8});
        for (mode, hours, expected) in [
            ("hourly", 2, 300),
            ("half_day", 5, 680),
            ("full_day", 9, 1200),
            ("per_unit_per_day", 25, 70),
        ] {
            assert_eq!(
                package_price(&t, mode, HOUR * hours, false).unwrap(),
                Decimal::from(expected)
            );
        }
        t["minBillingMode"] = json!("min_half_day");
        assert_eq!(
            package_price(&t, "hourly", HOUR, false).unwrap(),
            Decimal::from(340)
        );
        assert!(package_price(&t, "hourly", HOUR, true).is_err());
        t["rates"]["half_day"] = json!(0);
        assert!(validate_terms(&t).is_err());
    }

    #[test]
    fn vehicle_slab_and_mode() {
        let mut t = json!({"track":"vehicle","rates":{"4h_40km":1200}, "driverBatta":200,"nightHaltRate":300,"rentalMode":"with_driver"});
        assert_eq!(
            package_price(&t, "4h_40km", HOUR * 4, true).unwrap(),
            Decimal::from(1700)
        );
        assert!(package_price(&t, "4h_40km", HOUR * 5, false).is_err());
        assert!(package_price(&t, "8h_80km", HOUR * 8, false).is_err());
        t["rentalMode"] = json!("self_drive");
        assert!(validate_terms(&t).is_err());
        t["blackPlateConfirmed"] = json!(true);
        assert_eq!(
            package_price(&t, "4h_40km", HOUR * 4, false).unwrap(),
            Decimal::from(1200)
        );
    }
}

pub fn deposit_terms(policy: &str) -> &'static str {
    match policy {
        "MODERATE" => {
            "Refundable deposit after return. Advance: full refund until 24 hours before start, then 50% until handover."
        }
        "STRICT" => {
            "Refundable deposit after return. Advance is refundable only before the store confirms."
        }
        "NON_REFUNDABLE" => {
            "Refundable deposit after return. Booking advance is kept once paid."
        }
        _ => "Refundable deposit after return. Cancel before handover for a full refund of amounts paid.",
    }
}

pub fn cancel_refund(
    policy: &str,
    status: &str,
    start: DateTime<Utc>,
    now: DateTime<Utc>,
    advance: Decimal,
) -> Decimal {
    if advance <= Decimal::ZERO {
        return Decimal::ZERO;
    }
    let unpaid = matches!(status, "TEMP_HOLD" | "PAYMENT_PENDING");
    match policy {
        "NON_REFUNDABLE" => {
            if unpaid {
                advance
            } else {
                Decimal::ZERO
            }
        }
        "STRICT" => {
            if matches!(
                status,
                "PENDING" | "PENDING_OWNER_CONFIRMATION" | "TEMP_HOLD" | "PAYMENT_PENDING"
            ) {
                advance
            } else {
                Decimal::ZERO
            }
        }
        "MODERATE" => {
            if now <= start - chrono::Duration::hours(24)
                || matches!(
                    status,
                    "PENDING" | "PENDING_OWNER_CONFIRMATION" | "TEMP_HOLD" | "PAYMENT_PENDING"
                )
            {
                advance
            } else {
                (advance * Decimal::new(5, 1)).round_dp(2)
            }
        }
        _ => advance,
    }
}

pub fn parse_window(
    start: &str,
    end: &str,
    now: DateTime<Utc>,
) -> AppResult<(DateTime<Utc>, DateTime<Utc>)> {
    let parse = |value: &str| {
        DateTime::parse_from_rfc3339(value)
            .map(|d| d.with_timezone(&Utc))
            .map_err(|_| {
                AppError::BadRequest(
                    "Rental times must include a valid date, time and timezone".into(),
                )
            })
    };
    let start = parse(start)?;
    let end = parse(end)?;
    if end <= start {
        return Err(AppError::BadRequest(
            "End time must be after start time".into(),
        ));
    }
    if start < now - chrono::Duration::minutes(1) {
        return Err(AppError::BadRequest(
            "Start time cannot be in the past".into(),
        ));
    }
    if end - start > chrono::Duration::days(366) {
        return Err(AppError::BadRequest(
            "Rentals cannot exceed 366 days".into(),
        ));
    }
    Ok((start, end))
}

pub fn price(
    start: DateTime<Utc>,
    end: DateTime<Utc>,
    hourly: Decimal,
    daily: Option<Decimal>,
    minimum_hours: i32,
) -> AppResult<Decimal> {
    let milliseconds = (end - start).num_milliseconds();
    if milliseconds <= 0
        || hourly < Decimal::ZERO
        || daily.is_some_and(|r| r <= Decimal::ZERO)
        || minimum_hours < 1
    {
        return Err(AppError::BadRequest(
            "Invalid rental duration or pricing".into(),
        ));
    }
    if milliseconds < i64::from(minimum_hours) * 3_600_000 {
        return Err(AppError::BadRequest(format!(
            "Minimum rental period is {minimum_hours} hours"
        )));
    }
    let amount = if let Some(rate) = daily.filter(|_| milliseconds >= 86_400_000) {
        rate * Decimal::from((milliseconds + 86_399_999) / 86_400_000)
    } else {
        hourly * Decimal::from(milliseconds) / Decimal::from(3_600_000)
    };
    if amount <= Decimal::ZERO || amount > Decimal::from(99_999_999) {
        return Err(AppError::BadRequest(
            "Rental total is outside the supported range".into(),
        ));
    }
    Ok(amount.round_dp(2))
}

pub fn transition(current: &str, next: &str, is_owner: bool, is_renter: bool) -> AppResult<()> {
    let authorized = if next == "CANCELLED" {
        is_renter || (is_owner && current == "CONFIRMED")
    } else {
        is_owner
    };
    if !authorized {
        return Err(AppError::Forbidden(
            "You cannot perform this rental action".into(),
        ));
    }
    let valid = matches!(
        (current, next),
        (
            "PENDING" | "PENDING_OWNER_CONFIRMATION",
            "CONFIRMED" | "REJECTED" | "CANCELLED"
        ) | ("TEMP_HOLD" | "PAYMENT_PENDING", "CANCELLED" | "REJECTED")
            | ("CONFIRMED", "ACTIVE" | "CANCELLED")
            | ("ACTIVE", "COMPLETED" | "RETURN_PENDING")
            | ("RETURN_PENDING", "COMPLETED")
    );
    if !valid {
        return Err(AppError::Conflict(format!(
            "Cannot change rental from {current} to {next}"
        )));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn multi_day_and_partial_hour_totals_use_the_whole_interval() {
        let start = DateTime::parse_from_rfc3339("2026-10-01T09:00:00+05:30")
            .unwrap()
            .with_timezone(&Utc);
        assert_eq!(
            price(
                start,
                start + chrono::Duration::days(3),
                Decimal::from(100),
                Some(Decimal::from(800)),
                1
            )
            .unwrap(),
            Decimal::from(2400)
        );
        assert_eq!(
            price(
                start,
                start + chrono::Duration::hours(25),
                Decimal::from(100),
                Some(Decimal::from(800)),
                1
            )
            .unwrap(),
            Decimal::from(1600)
        );
        assert_eq!(
            price(
                start,
                start + chrono::Duration::minutes(90),
                Decimal::from(101),
                None,
                1
            )
            .unwrap(),
            Decimal::new(15150, 2)
        );
        assert!(price(
            start,
            start + chrono::Duration::hours(2),
            Decimal::from(100),
            None,
            4
        )
        .is_err());
    }

    #[test]
    fn times_are_validated_before_any_reservation_is_created() {
        let now = DateTime::parse_from_rfc3339("2026-10-01T00:00:00Z")
            .unwrap()
            .with_timezone(&Utc);
        assert!(parse_window("2026-10-01T12:00:00", "2026-10-01T13:00:00", now).is_err());
        assert!(parse_window("2026-09-01T12:00:00Z", "2026-10-01T13:00:00Z", now).is_err());
        assert!(parse_window("2026-10-01T12:00:00Z", "2026-10-01T12:00:00Z", now).is_err());
        let (start, _) = parse_window(
            "2026-10-01T10:00:00+05:30",
            "2026-10-01T12:00:00+05:30",
            now,
        )
        .unwrap();
        assert_eq!(start.to_rfc3339(), "2026-10-01T04:30:00+00:00");
    }

    #[test]
    fn participants_cannot_skip_or_reverse_fulfillment() {
        assert!(transition("PENDING", "CONFIRMED", false, true).is_err());
        assert!(transition("PENDING", "CONFIRMED", true, false).is_ok());
        assert!(transition("CONFIRMED", "COMPLETED", true, false).is_err());
        assert!(transition("ACTIVE", "CANCELLED", false, true).is_err());
        assert!(transition("COMPLETED", "ACTIVE", true, false).is_err());
        assert!(transition("PENDING", "CANCELLED", false, true).is_ok());
        assert!(transition("ACTIVE", "COMPLETED", true, false).is_ok());
        assert!(transition("PENDING_OWNER_CONFIRMATION", "CONFIRMED", true, false).is_ok());
        assert!(transition("TEMP_HOLD", "CONFIRMED", true, false).is_err());
        assert!(transition("TEMP_HOLD", "CANCELLED", false, true).is_ok());
        assert!(transition("PAYMENT_PENDING", "REJECTED", true, false).is_ok());
        assert!(transition("RETURN_PENDING", "COMPLETED", true, false).is_ok());
    }

    #[test]
    fn cancel_refund_follows_the_listed_policy() {
        let start = DateTime::parse_from_rfc3339("2026-10-10T10:00:00Z")
            .unwrap()
            .with_timezone(&Utc);
        let early = start - chrono::Duration::hours(30);
        let late = start - chrono::Duration::hours(2);
        let advance = Decimal::from(200);
        assert_eq!(
            cancel_refund("FLEXIBLE", "CONFIRMED", start, late, advance),
            advance
        );
        assert_eq!(
            cancel_refund("STRICT", "CONFIRMED", start, late, advance),
            Decimal::ZERO
        );
        assert_eq!(
            cancel_refund("STRICT", "PENDING_OWNER_CONFIRMATION", start, late, advance),
            advance
        );
        assert_eq!(
            cancel_refund("MODERATE", "CONFIRMED", start, early, advance),
            advance
        );
        assert_eq!(
            cancel_refund("MODERATE", "CONFIRMED", start, late, advance),
            Decimal::from(100)
        );
        assert_eq!(
            cancel_refund("NON_REFUNDABLE", "CONFIRMED", start, late, advance),
            Decimal::ZERO
        );
        assert_eq!(
            cancel_refund("NON_REFUNDABLE", "TEMP_HOLD", start, late, advance),
            advance
        );
    }
}
