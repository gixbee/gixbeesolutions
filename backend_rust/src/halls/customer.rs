use super::*;
use chrono::{FixedOffset, NaiveDate, NaiveTime, TimeZone};
use sqlx::PgConnection;

#[derive(Deserialize)]
pub(super) struct DayQuery {
    day: NaiveDate,
}

pub(super) async fn detail(
    State(state): State<AppState>,
    _user: AuthUser,
    Path(hall): Path<Uuid>,
    Query(query): Query<DayQuery>,
) -> AppResult<Json<Value>> {
    let mut conn = state.db.acquire().await?;
    let (mut details, package) = listed_hall(&mut conn, hall).await?;
    let business: Uuid = serde_json::from_value(details["businessId"].clone())
        .map_err(|_| AppError::NotFound("Hall not found".into()))?;
    let mut slots = Vec::new();
    for offer in package["slotOffers"].as_array().into_iter().flatten() {
        if let Some(interval) = slot_interval(offer, query.day) {
            let available = match check_slot(&mut conn, business, hall, &package, interval).await {
                Ok(()) => true,
                Err(AppError::Conflict(_) | AppError::BadRequest(_)) => false,
                Err(error) => return Err(error),
            };
            let mut display = offer.clone();
            display["offerNoAc"] = json!(offer["offerNoAc"].as_bool().unwrap_or(true));
            // Preserve owner list prices alongside the discounted customer
            // prices; do not apply the percentage discount twice in Flutter.
            display["listPriceNoAc"] = offer["priceNoAc"].clone();
            display["listPriceAc"] = offer["priceAc"].clone();
            display["priceNoAc"] = json!(rent(offer, false));
            display["priceAc"] = json!(rent(offer, true));
            slots.push(json!({"offer": display, "start": interval.start, "end": interval.end, "available": available}));
        }
    }
    details["package"] = package;
    details["slots"] = json!(slots);
    details["photos"] = json!(sqlx::query_scalar::<_, String>(
        r#"SELECT url FROM business_hall_media WHERE "hallId"=$1 ORDER BY "createdAt" DESC LIMIT 24"#,
    )
    .bind(hall)
    .fetch_all(&mut *conn)
    .await?);
    Ok(Json(details))
}

async fn listed_hall(conn: &mut PgConnection, hall: Uuid) -> AppResult<(Value, Value)> {
    let row = sqlx::query(&format!(
        r#"SELECT jsonb_build_object('hallId',h.id,'hallName',h.name,'spaceType',h."spaceType",
               'coverImageUrl',h."coverImageUrl",'businessId',b.id,'businessName',b.name,
               'location',b.location,'cityId',b."cityId",'parking',v."commonParking") AS details, r.package
           FROM business_halls h JOIN businesses b ON b.id=h."businessId"
           JOIN business_hall_package_revisions r ON r.id=h."packageRevisionId"
           LEFT JOIN business_hall_venue v ON v."businessId"=b.id
           WHERE h.id=$1 AND h."listingActive" AND h."packageSaved" AND h."archivedAt" IS NULL
             AND {hall} AND b.status='VERIFIED'"#,
        hall = super::OFFERS_HALL,
    ))
    .bind(hall)
    .fetch_optional(conn)
    .await?
    .ok_or_else(|| AppError::NotFound("Hall is no longer listed".into()))?;
    Ok((row.get("details"), row.get("package")))
}

pub(super) fn slot_interval(offer: &Value, day: NaiveDate) -> Option<Interval> {
    if offer["enabled"].as_bool() == Some(false) {
        return None;
    }
    let to_utc = |key: &str| {
        let time = NaiveTime::parse_from_str(offer[key].as_str()?, "%H:%M").ok()?;
        FixedOffset::east_opt(19800)?
            .from_local_datetime(&day.and_time(time))
            .single()
            .map(|date| date.with_timezone(&Utc))
    };
    Interval::new(to_utc("hallFrom")?, to_utc("hallTo")?).ok()
}

fn rent(offer: &Value, with_ac: bool) -> Option<i64> {
    let (enabled, price, discount) = if with_ac {
        ("offerAc", "priceAc", "discountAcPct")
    } else {
        ("offerNoAc", "priceNoAc", "discountNoAcPct")
    };
    if !offer[enabled].as_bool().unwrap_or(!with_ac) {
        return None;
    }
    let switch = if with_ac {
        "discountAcEnabled"
    } else {
        "discountNoAcEnabled"
    };
    let percent = if offer[switch] == false {
        0
    } else {
        offer[discount].as_i64().unwrap_or(0).clamp(0, 99)
    };
    offer[price]
        .as_i64()
        .map(|base| (base * (100 - percent) + 50) / 100)
}

pub(super) fn check_slot_window(package: &Value, interval: Interval) -> AppResult<()> {
    if interval.start <= Utc::now() {
        return Err(AppError::Conflict("That slot has already started".into()));
    }
    ensure_package_window(Some(package), interval.start)
}

async fn check_slot(
    conn: &mut PgConnection,
    business: Uuid,
    hall: Uuid,
    package: &Value,
    interval: Interval,
) -> AppResult<()> {
    check_slot_window(package, interval)?;
    availability_check(conn, business, Some(hall), interval, None).await
}

pub(crate) async fn requested_slot(
    conn: &mut PgConnection,
    business: Uuid,
    guests: i32,
    interval: Interval,
    request: &Value,
) -> AppResult<Value> {
    let hall: Uuid = serde_json::from_value(request["hallId"].clone())
        .map_err(|_| AppError::BadRequest("Choose a hall".into()))?;
    let (details, package) = listed_hall(conn, hall).await?;
    if details["businessId"] != json!(business) {
        return Err(AppError::BadRequest("Choose a hall from this venue".into()));
    }
    let day = interval
        .start
        .with_timezone(&FixedOffset::east_opt(19800).unwrap())
        .date_naive();
    let offer = package["slotOffers"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|offer| {
            offer["id"] == request["slotId"]
                && slot_interval(offer, day)
                    .is_some_and(|slot| slot.start == interval.start && slot.end == interval.end)
        })
        .ok_or_else(|| AppError::Conflict("This hall slot changed. Choose it again.".into()))?;
    let with_ac = request["withAc"]
        .as_bool()
        .ok_or_else(|| AppError::BadRequest("Choose a slot price".into()))?;
    let estimate = rent(offer, with_ac)
        .ok_or_else(|| AppError::Conflict("That pricing option is unavailable".into()))?;
    if package["capacity"]["seat"]
        .as_i64()
        .is_some_and(|seat| seat > 0 && seat < i64::from(guests))
    {
        return Err(AppError::BadRequest(
            "Guest count exceeds the hall seating capacity".into(),
        ));
    }
    check_slot(conn, business, hall, &package, interval).await?;
    // Capture only the published terms of this selection. Booking history must
    // not change when the owner edits a package or removes the hall later.
    let mut selection = json!({
        "kind": "HALL", "hallId": hall, "hallName": details["hallName"],
        "spaceType": details["spaceType"], "slot": offer["label"], "slotId": offer["id"],
        "withAc": with_ac, "estimate": estimate, "payment": package["payment"],
        "deductionBasis": package["deductionBasis"],
        "cancelRules": package["cancelRules"], "rescheduleRules": package["rescheduleRules"],
        "cancelPolicyNote": package["cancelPolicyNote"].as_str(),
        "reschedulePolicyNote": package["reschedulePolicyNote"].as_str(),
        "venueSnapshot": {
            "seat": package["capacity"]["seat"], "dine": package["capacity"]["dine"],
            "amenities": package["facilities"],
        },
    });
    if with_ac {
        for key in ["acUsage", "acHours", "acTiming", "acFrom", "acTo"] {
            if let Some(value) = offer.get(key) {
                selection[key] = value.clone();
            }
        }
    }
    Ok(selection)
}

/// A request checks the current listing and availability without moving or
/// holding either date. All package choices come from the original booking.
pub(crate) async fn check_reschedule(
    conn: &mut PgConnection,
    plan: &sqlx::postgres::PgRow,
    business: Uuid,
    hall: Uuid,
    request: &Value,
    day: NaiveDate,
) -> AppResult<()> {
    let start: DateTime<Utc> = plan.get("startTime");
    let end: DateTime<Utc> = plan.get("endTime");
    let original = start
        .with_timezone(&FixedOffset::east_opt(19800).unwrap())
        .date_naive();
    if day == original {
        return Err(AppError::BadRequest("Choose a different event date".into()));
    }
    let (details, package) = listed_hall(conn, hall).await?;
    let event_key = |event: &str| match event.trim().to_lowercase().as_str() {
        "corporate event" => "corporate".to_string(),
        "religious function" => "religious".to_string(),
        other => other.to_string(),
    };
    let event = event_key(plan.get("eventType"));
    if details["businessId"] != json!(business)
        || details["cityId"] != json!(plan.get::<Option<Uuid>, _>("cityId"))
        || (!request["spaceType"].is_null() && request["spaceType"] != details["spaceType"])
        || package["capacity"]["seat"]
            .as_i64()
            .is_some_and(|seat| seat > 0 && seat < i64::from(plan.get::<i32, _>("guestCount")))
        || !package["events"].as_array().is_some_and(|events| {
            events
                .iter()
                .filter_map(Value::as_str)
                .any(|v| event_key(v) == event)
        })
    {
        return Err(AppError::Conflict(
            "The hall no longer matches this event".into(),
        ));
    }
    let with_ac = request["withAc"]
        .as_bool()
        .ok_or_else(|| AppError::Conflict("The original hall package is unavailable".into()))?;
    let interval = package["slotOffers"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|offer| {
            // Older saved requests only have the slot name and exact interval.
            let same_slot = if request["slotId"].is_null() {
                offer["label"] == request["slot"]
            } else {
                offer["id"] == request["slotId"]
            };
            same_slot
                && rent(offer, with_ac).is_some()
                && slot_interval(offer, original).is_some_and(|i| i.start == start && i.end == end)
                && (!with_ac
                    || ["acUsage", "acHours", "acTiming", "acFrom", "acTo"]
                        .iter()
                        .all(|&key| request[key].is_null() || offer[key] == request[key]))
        })
        .and_then(|offer| slot_interval(offer, day))
        .ok_or_else(|| {
            AppError::Conflict("The same hall slot and package are unavailable".into())
        })?;
    check_slot(conn, business, hall, &package, interval).await
}

#[cfg(test)]
mod customer_contract_tests {
    use super::*;

    #[test]
    fn discount_rounds_half_up_and_never_double_discounts() {
        let offer = json!({
            "enabled":true,"offerNoAc":true,"offerAc":true,
            "priceNoAc":101,"discountNoAcPct":50,
            "priceAc":75000,"discountAcPct":20
        });
        assert_eq!(rent(&offer, false), Some(51));
        assert_eq!(rent(&offer, true), Some(60000));
        let already_discounted = json!({
            "offerNoAc":true,"priceNoAc":60000,"discountNoAcPct":0
        });
        assert_eq!(rent(&already_discounted, false), Some(60000));
    }

    #[test]
    fn disabled_ac_and_inactive_slots_cannot_be_requested() {
        let slot = json!({
            "enabled":true,"offerNoAc":true,"offerAc":false,
            "priceNoAc":50000,"priceAc":70000
        });
        assert_eq!(rent(&slot, false), Some(50000));
        assert_eq!(rent(&slot, true), None);
        let day = NaiveDate::from_ymd_opt(2027, 3, 2).unwrap();
        let disabled = json!({"enabled":false,"hallFrom":"09:00","hallTo":"14:00"});
        assert!(slot_interval(&disabled, day).is_none());
    }

    #[test]
    fn hall_slot_times_are_ist_utc_instants() {
        let slot = json!({
            "id":"morning","enabled":true,
            "hallFrom":"09:00","hallTo":"14:00"
        });
        let day = NaiveDate::from_ymd_opt(2027, 3, 2).unwrap();
        let interval = slot_interval(&slot, day).unwrap();
        assert_eq!(interval.start.to_rfc3339(), "2027-03-02T03:30:00+00:00");
        assert_eq!(interval.end.to_rfc3339(), "2027-03-02T08:30:00+00:00");
        let backwards = json!({
            "hallFrom":"14:00","hallTo":"09:00"
        });
        assert!(slot_interval(&backwards, day).is_none());
    }
}
