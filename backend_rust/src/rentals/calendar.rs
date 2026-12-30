//! Rental inventory uses half-open UTC slots, with Indian calendar dates for
//! overrides. Both booking paths lock the listing before checking stock.
use super::{booking, listing, policy, AppError, AppResult, AppState, AuthUser, RENTAL_ITEM_COLS};
use crate::businesses::operator_rentals::calendar_access;
use axum::{
    extract::{Path, Query, State},
    routing::{get, patch},
    Json, Router,
};
use chrono::{DateTime, NaiveDate, NaiveDateTime, Utc};
use rust_decimal::Decimal;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{postgres::PgRow, Postgres, Row, Transaction};
use uuid::Uuid;

type Tx<'a> = Transaction<'a, Postgres>;

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/calendar", get(month))
        .route("/calendar/offline", get(history).post(add))
        .route("/calendar/offline/{id}", patch(change))
        .route("/calendar/assign/{id}", patch(assign))
        .route("/calendar/override", patch(day_override))
        .route("/calendar/buffer", patch(buffer))
}

pub(super) fn check_window(
    item: &PgRow,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> AppResult<()> {
    if !item.get::<bool, _>("isAvailable") {
        return Err(AppError::BadRequest(
            "This item is currently listed as unavailable.".into(),
        ));
    }
    let minimum = item.get::<i32, _>("minHoursToRent");
    if end - start < chrono::Duration::hours(i64::from(minimum)) {
        return Err(AppError::BadRequest(format!(
            "Minimum rental period is {minimum} hours"
        )));
    }
    listing::listing_window_ok(
        item.get("availableFrom"),
        item.get("availableUntil"),
        &item.get::<Vec<i16>, _>("availableWeekdays"),
        item.get("slotStartMinute"),
        item.get("slotEndMinute"),
        start,
        end,
    )
}

/// Return anonymized occupancy only. An overdue rental has no known end
/// until the equipment is returned. Use an ISO-compatible upper bound.
pub(super) async fn public_ranges(state: &AppState, item: Uuid) -> AppResult<Vec<Value>> {
    let slots=sqlx::query_scalar(
        r#"SELECT jsonb_build_object('start',a AT TIME ZONE 'UTC','end',b AT TIME ZONE 'UTC',
                       'quantity',quantity,'isOverride',blocked)
           FROM (
             SELECT starts_at AS a,least(busy_until,timestamp '9999-12-31') AS b,h.quantity,false AS blocked
             FROM rental_calendar_holds h JOIN rental_items i ON i.id=h.item_id
             WHERE item_id=$1 AND busy_until+make_interval(mins=>i."bufferMinutes")>now() AT TIME ZONE 'UTC'
             UNION ALL
             SELECT day-interval '330 minutes',day+interval '1 day'-interval '330 minutes',i.quantity,true
             FROM rental_day_overrides o JOIN rental_items i ON i.id=o.item_id
             WHERE item_id=$1 AND state<>'open' AND day>=(now() AT TIME ZONE 'Asia/Kolkata')::date
           ) slots ORDER BY a,b"#,
    )
    .bind(item).fetch_all(&state.db).await?;
    Ok(slots)
}

// Sweep inventory events in timestamp order. Aggregate ends and starts at
// equal times together so an exact turnaround boundary is always bookable.
async fn peak(
    tx: &mut Tx<'_>,
    item: Uuid,
    start: NaiveDateTime,
    end: Option<NaiveDateTime>,
    exclude: Option<Uuid>,
    buffer: Option<i32>,
) -> AppResult<i64> {
    let used = sqlx::query_scalar(
        r#"WITH config AS (
               SELECT make_interval(mins=>coalesce($5::int,"bufferMinutes")) AS gap
               FROM rental_items WHERE id=$1
           ), slots AS (
               SELECT starts_at, busy_until+gap AS finish, quantity
               FROM rental_calendar_holds CROSS JOIN config
               WHERE item_id=$1 AND ($4::uuid IS NULL OR offline OR id<>$4)
                 AND busy_until+gap>$2::timestamp
                 AND starts_at<coalesce($3::timestamp,'infinity'::timestamp)+gap
           ), edges AS (
               SELECT starts_at AS t, quantity AS delta FROM slots
               UNION ALL SELECT finish,-quantity FROM slots
           ), occupancy AS (
               SELECT sum(sum(delta)) OVER (ORDER BY t) AS units FROM edges GROUP BY t
           ) SELECT coalesce(max(units),0)::bigint FROM occupancy"#,
    )
    .bind(item)
    .bind(start)
    .bind(end)
    .bind(exclude)
    .bind(buffer)
    .fetch_one(&mut **tx)
    .await?;
    Ok(used)
}

pub(super) async fn ensure_available(
    tx: &mut Tx<'_>,
    item: Uuid,
    start: NaiveDateTime,
    end: NaiveDateTime,
    requested: i32,
    capacity: i32,
    exclude: Option<Uuid>,
) -> AppResult<()> {
    booking::expire_holds(tx).await?;
    let blocked: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM rental_day_overrides WHERE item_id=$1 AND state<>'open'
           AND day BETWEEN ($2::timestamp+interval '330 minutes')::date
                       AND ($3::timestamp+interval '330 minutes'-interval '1 microsecond')::date)"#,
    )
    .bind(item)
    .bind(start)
    .bind(end)
    .fetch_one(&mut **tx)
    .await?;
    if blocked {
        return Err(AppError::Conflict(
            "The item is full or unavailable on a selected date".into(),
        ));
    }
    let used = peak(tx, item, start, Some(end), exclude, None).await?;
    if used + i64::from(requested) > i64::from(capacity) {
        return Err(AppError::Conflict(
            "There are not enough available units for this interval".into(),
        ));
    }
    Ok(())
}

pub(super) async fn check_buffer(tx: &mut Tx<'_>, item: Uuid, minutes: i32) -> AppResult<()> {
    if !(0..=10080).contains(&minutes) {
        return Err(AppError::BadRequest(
            "Enter a buffer between 0 and 10080 minutes".into(),
        ));
    }
    let (capacity, previous): (i32, i32) = sqlx::query_as(
        r#"SELECT quantity,"bufferMinutes" FROM rental_items WHERE id=$1 FOR UPDATE"#,
    )
    .bind(item)
    .fetch_one(&mut **tx)
    .await?;
    if minutes > previous
        && peak(tx, item, Utc::now().naive_utc(), None, None, Some(minutes)).await?
            > i64::from(capacity)
    {
        return Err(AppError::Conflict(
            "This turnaround time would overlap existing bookings".into(),
        ));
    }
    Ok(())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Calendar {
    business_id: Uuid,
    month: Option<String>,
}

// Owners may assign any active member. Delegated staff can create work
// assigned to themselves but cannot redirect work to another account.
async fn validate_assignee(
    tx: &mut Tx<'_>,
    business: Uuid,
    owner: Uuid,
    actor: Uuid,
    assigned: Uuid,
) -> AppResult<()> {
    if actor != owner && assigned != actor {
        return Err(AppError::Forbidden(
            "Only the owner can assign other operators".into(),
        ));
    }
    if assigned != owner {
        calendar_access(tx, business, assigned).await?;
    }
    Ok(())
}

async fn lock_item(tx: &mut Tx<'_>, business: Uuid, owner: Uuid, item: Uuid) -> AppResult<PgRow> {
    sqlx::query(&format!(
        r#"SELECT {RENTAL_ITEM_COLS} FROM rental_items
        WHERE id=$1 AND "businessId"=$2 AND "ownerId"=$3 FOR UPDATE"#
    ))
    .bind(item)
    .bind(business)
    .bind(owner)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Item not found".into()))
}

async fn month(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<Calendar>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let first = NaiveDate::parse_from_str(
        &format!("{}-01", q.month.as_deref().unwrap_or("")),
        "%Y-%m-%d",
    )
    .map_err(|_| AppError::BadRequest("Specify a calendar month as YYYY-MM".into()))?;
    let mut tx = state.db.begin().await?;
    let owner = calendar_access(&mut tx, q.business_id, uid).await?;
    let items:Vec<Value>=sqlx::query_scalar(
        r#"SELECT jsonb_build_object('id',id,'name',name,'quantity',quantity,'isAvailable',"isAvailable",
             'bufferMinutes',"bufferMinutes",'rentalTerms',"rentalTerms",'hourlyRate',"hourlyRate",
             'dailyRate',"dailyRate",'depositPerUnit',"depositPerUnit",'minHoursToRent',"minHoursToRent",
             'availableFrom',"availableFrom",'availableUntil',"availableUntil",
             'availableWeekdays',"availableWeekdays",'slotStartMinute',"slotStartMinute",'slotEndMinute',"slotEndMinute")
           FROM rental_items WHERE "businessId"=$1 AND "ownerId"=$2 ORDER BY name,id"#,
    ).bind(q.business_id).bind(owner).fetch_all(&mut *tx).await?;
    let operators:Vec<Value>=sqlx::query_scalar(
        r#"SELECT jsonb_build_object('id',u.id,'name',coalesce(nullif(trim(u.name),''),'Owner'),'isOwner',u.id=$2)
           FROM users u WHERE (u.id=$2 OR EXISTS(
             SELECT 1 FROM business_operators o WHERE o."businessId"=$1 AND o."userId"=u.id
             AND o.status='ACTIVE' AND o.role IN ('OPERATOR','MANAGER')))
             AND ($2=$3 OR u.id=$3)
           ORDER BY u.id=$2 DESC,u.name,u.id"#,
    ).bind(q.business_id).bind(owner).bind(uid).fetch_all(&mut *tx).await?;
    let overrides:Vec<Value>=sqlx::query_scalar(
        r#"SELECT jsonb_build_object('itemId',item_id,'date',day,'state',state,'note',note)
           FROM rental_day_overrides o JOIN rental_items i ON i.id=o.item_id
           WHERE i."businessId"=$1 AND i."ownerId"=$2 AND day>=$3::date AND day<$3::date+interval '1 month'
           ORDER BY day,item_id"#,
    ).bind(q.business_id).bind(owner).bind(first).fetch_all(&mut *tx).await?;
    let bookings:Vec<Value>=sqlx::query_scalar(
        r#"SELECT jsonb_build_object('id',h.id,'itemId',h.item_id,'name',i.name,
              'clientName',CASE WHEN $2::uuid=$4::uuid OR b.operator_id=$4 THEN coalesce(b.client_name,split_part(u.name,' ',1)) END,
              'startTime',h.starts_at AT TIME ZONE 'UTC','endTime',h.ends_at AT TIME ZONE 'UTC',
              'busyUntil',least(h.busy_until,timestamp '9999-12-31') AT TIME ZONE 'UTC',
              'quantity',h.quantity,'status',h.status,'source',coalesce(b.source,'gixbee'),
              'operatorId',coalesce(b.operator_id,r."operatorId"),'offline',h.offline,
              'canManage',CASE WHEN h.offline THEN $2=$4 OR b.operator_id=$4
                               ELSE $2=$4 AND h.status NOT IN ('TEMP_HOLD','PAYMENT_PENDING') END,
              'rentalTerms',CASE WHEN $2=$4 OR b.operator_id=$4 THEN b.rental_terms END,
              'notes',CASE WHEN $2=$4 OR b.operator_id=$4 THEN b.notes END)
           FROM rental_calendar_holds h JOIN rental_items i ON i.id=h.item_id
           LEFT JOIN rental_offline_bookings b ON h.offline AND b.id=h.id AND b.owner_id=$2
           LEFT JOIN rental_reservations r ON NOT h.offline AND r.id=h.id
           LEFT JOIN users u ON u.id=r."renterId"
           WHERE i."businessId"=$1 AND i."ownerId"=$2
             AND h.busy_until+make_interval(mins=>i."bufferMinutes")>$3::date-interval '330 minutes'
             AND h.starts_at<$3::date+interval '1 month'-interval '330 minutes'
           ORDER BY h.starts_at,h.id"#,
    ).bind(q.business_id).bind(owner).bind(first).bind(uid).fetch_all(&mut *tx).await?;
    tx.commit().await?;
    Ok(Json(
        json!({"items":items,"operators":operators,"bookings":bookings,"overrides":overrides,"isOwner":uid==owner}),
    ))
}

async fn history(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<Calendar>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let owner = calendar_access(&mut tx, q.business_id, uid).await?;
    let bookings:Vec<Value>=sqlx::query_scalar(
        r#"SELECT jsonb_build_object('id',b.id,'code',b.code,'itemId',b.item_id,'name',i.name,
              'clientName',b.client_name,'startTime',b.starts_at AT TIME ZONE 'UTC','endTime',b.ends_at AT TIME ZONE 'UTC',
              'quantity',b.quantity,'status',b.status,'source',b.source,'operatorId',b.operator_id,
              'notes',b.notes,'offline',true,'canManage',b.status IN ('CONFIRMED','DISPATCHED'),
              'createdAt',b.created_at,'rentalTerms',b.rental_terms,
              'phoneLast4',CASE WHEN $2::uuid=$3::uuid THEN b.phone_last4 END,
              'price',CASE WHEN $2=$3 THEN b.price END,'audit',b.audit)
           FROM rental_offline_bookings b JOIN rental_items i ON i.id=b.item_id
           WHERE i."businessId"=$1 AND i."ownerId"=$2 AND b.owner_id=$2 AND ($2=$3 OR b.operator_id=$3)
           ORDER BY b.created_at DESC,b.id"#,
    ).bind(q.business_id).bind(owner).bind(uid).fetch_all(&mut *tx).await?;
    tx.commit().await?;
    Ok(Json(json!(bookings)))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Add {
    business_id: Uuid,
    item_id: Uuid,
    client_name: String,
    phone: Option<String>,
    start_time: String,
    end_time: String,
    quantity: i32,
    operator_id: Uuid,
    #[serde(default = "offline_source")]
    source: String,
    notes: Option<String>,
    #[serde(alias = "pricingMode")]
    mode: Option<String>,
    #[serde(default)]
    night_halt: bool,
}

fn offline_source() -> String {
    "offline".to_owned()
}

fn note(value: Option<&str>) -> AppResult<&str> {
    let value = value.unwrap_or_default().trim();
    if value.chars().count() > 1000 {
        return Err(AppError::BadRequest(
            "Notes must not exceed 1000 characters".into(),
        ));
    }
    Ok(value)
}

fn phone_suffix(value: Option<&str>) -> AppResult<Option<String>> {
    let value = value.unwrap_or_default().trim();
    if value.is_empty() {
        return Ok(None);
    }
    let digits: String = value.chars().filter(char::is_ascii_digit).collect();
    if !(10..=15).contains(&digits.len())
        || !value
            .chars()
            .all(|c| c.is_ascii_digit() || "+- ()".contains(c))
    {
        return Err(AppError::BadRequest("Enter a valid phone number".into()));
    }
    Ok(Some(digits[digits.len() - 4..].to_string()))
}

fn check_price(price: Decimal) -> AppResult<()> {
    if price <= Decimal::ZERO || price > Decimal::from(99_999_999) {
        return Err(AppError::BadRequest(
            "Rental total is outside the supported range".into(),
        ));
    }
    Ok(())
}

fn quote(
    item: &PgRow,
    input: &Add,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> AppResult<(Value, Decimal)> {
    let mut terms: Value = item.get("rentalTerms");
    let duration = (end - start).num_milliseconds();
    let mode = input
        .mode
        .as_deref()
        .filter(|name| !name.is_empty())
        .unwrap_or_else(|| {
            if terms["track"] == "vehicle" {
                match duration {
                    14_400_000 => "4h_40km",
                    28_800_000 => "8h_80km",
                    43_200_000 => "per_day",
                    _ => "",
                }
            } else {
                ["hourly", "half_day", "full_day", "per_unit_per_day"]
                    .into_iter()
                    .find(|key| terms["rates"][*key].is_number())
                    .unwrap_or("")
            }
        });
    let unit = if terms["track"].is_string() {
        policy::package_price(&terms, mode, duration, input.night_halt)?
    } else {
        policy::price(
            start,
            end,
            item.get("hourlyRate"),
            item.get("dailyRate"),
            item.get("minHoursToRent"),
        )?
    };
    let qty = Decimal::from(input.quantity);
    let rent = unit * qty;
    let deposit = item.get::<Decimal, _>("depositPerUnit") * qty;
    let total = rent + deposit;
    check_price(total)?;
    terms["pricingMode"] = json!(mode);
    terms["nightHalt"] = json!(input.night_halt);
    terms["unitRental"] = json!(unit);
    terms["rent"] = json!(rent);
    terms["deposit"] = json!(deposit);
    terms["total"] = json!(total);
    terms["bufferMinutes"] = json!(item.get::<i32, _>("bufferMinutes"));
    Ok((terms, total))
}

fn event(action: &str, uid: Uuid, owner: Uuid, assigned: Option<Uuid>, note: &str) -> Value {
    json!([{"action":action,"at":Utc::now(),"by":if uid==owner {"Owner"} else {"Operator"},
           "actorId":uid,"operatorId":assigned,"note":note}])
}

async fn add(
    State(state): State<AppState>,
    user: AuthUser,
    Json(input): Json<Add>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let name = input.client_name.trim();
    if name.is_empty()
        || name.chars().count() > 120
        || input.quantity < 1
        || !matches!(input.source.as_str(), "offline" | "gixbee")
    {
        return Err(AppError::BadRequest(
            "Enter a client name, positive quantity and valid booking source".into(),
        ));
    }
    let phone = phone_suffix(input.phone.as_deref())?;
    let notes = note(input.notes.as_deref())?;
    let (start, end) = policy::parse_window(&input.start_time, &input.end_time, Utc::now())?;
    let mut tx = state.db.begin().await?;
    let owner = calendar_access(&mut tx, input.business_id, uid).await?;
    validate_assignee(&mut tx, input.business_id, owner, uid, input.operator_id).await?;
    let item = lock_item(&mut tx, input.business_id, owner, input.item_id).await?;
    check_window(&item, start, end)?;
    ensure_available(
        &mut tx,
        input.item_id,
        start.naive_utc(),
        end.naive_utc(),
        input.quantity,
        item.get("quantity"),
        None,
    )
    .await?;
    let (terms, total) = quote(&item, &input, start, end)?;
    let booking:Value=sqlx::query_scalar(
        r#"INSERT INTO rental_offline_bookings
             (item_id,owner_id,client_name,phone_last4,starts_at,ends_at,quantity,operator_id,source,notes,price,rental_terms,audit)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
           RETURNING jsonb_build_object('id',id,'code',code,'status',status,'price',price,'rentalTerms',rental_terms)"#,
    ).bind(input.item_id).bind(owner).bind(name).bind(phone).bind(start.naive_utc()).bind(end.naive_utc())
     .bind(input.quantity).bind(input.operator_id).bind(&input.source).bind(notes).bind(total).bind(terms)
     .bind(event("Offline booking added",uid,owner,Some(input.operator_id),notes))
     .fetch_one(&mut *tx).await?;
    tx.commit().await?;
    Ok(Json(booking))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Change {
    business_id: Uuid,
    action: String,
    operator_id: Option<Uuid>,
    note: Option<String>,
    #[serde(flatten)]
    usage: Usage,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub(super) struct Usage {
    meter: Option<Decimal>,
    walkaround_ok: Option<bool>,
    extra_km: Option<Decimal>,
    extra_hours: Option<Decimal>,
}

fn reading(value: Option<Decimal>) -> AppResult<Option<Decimal>> {
    if value.is_some_and(|v| {
        v < Decimal::ZERO || v > Decimal::from(99_999_999) || v.normalize().scale() > 2
    }) {
        return Err(AppError::BadRequest(
            "Enter a non-negative reading with up to two decimal places".into(),
        ));
    }
    Ok(value)
}

pub(super) fn dispatch(input: &Usage, terms: &mut Value) -> AppResult<()> {
    let meter = reading(input.meter)?;
    if terms["track"] == "vehicle" && (meter.is_none() || input.walkaround_ok != Some(true)) {
        return Err(AppError::BadRequest(
            "Record the odometer and confirm the vehicle walkaround".into(),
        ));
    }
    terms["dispatchMeter"] = json!(meter);
    terms["walkaroundOk"] = json!(input.walkaround_ok);
    Ok(())
}

pub(super) fn extra_price(
    input: &Usage,
    terms: &mut Value,
    duration_ms: i64,
) -> AppResult<Decimal> {
    let vehicle = terms["track"] == "vehicle";
    let meter = reading(input.meter)?;
    let from_json = |value: &Value| value.to_string().trim_matches('"').parse::<Decimal>().ok();
    let mut hours = reading(input.extra_hours)?.unwrap_or_default();
    let km = reading(input.extra_km)?.unwrap_or_default();
    if !vehicle && km > Decimal::ZERO {
        return Err(AppError::BadRequest(
            "Extra distance only applies to vehicles".into(),
        ));
    }
    if let (Some(start), Some(end)) = (from_json(&terms["dispatchMeter"]), meter) {
        if end < start {
            return Err(AppError::BadRequest(
                "Return reading cannot be below the dispatch reading".into(),
            ));
        }
        if !vehicle && hours.is_zero() {
            let overtime = end - start - Decimal::from(duration_ms) / Decimal::from(3_600_000);
            hours = (overtime.max(Decimal::ZERO) * Decimal::TWO)
                .round_dp_with_strategy(0, rust_decimal::RoundingStrategy::MidpointAwayFromZero)
                / Decimal::TWO;
        }
    }
    let rate = if vehicle {
        "extraHourRate"
    } else {
        "overtimeRate"
    };
    let extras = hours * from_json(&terms[rate]).unwrap_or_default()
        + km * from_json(&terms["extraKmRate"]).unwrap_or_default();
    terms["returnMeter"] = json!(meter);
    terms["extraKm"] = json!(km);
    terms["extraHours"] = json!(hours);
    Ok(extras.round_dp_with_strategy(2, rust_decimal::RoundingStrategy::MidpointAwayFromZero))
}

async fn change(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<Change>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let owner = calendar_access(&mut tx, input.business_id, uid).await?;
    let row = sqlx::query(
        r#"SELECT b.status,b.operator_id,b.price,b.rental_terms,b.starts_at,b.ends_at
           FROM rental_offline_bookings b JOIN rental_items i ON b.item_id=i.id
           WHERE b.id=$1 AND i."businessId"=$2 AND i."ownerId"=$3 AND b.owner_id=$3
             AND ($3=$4 OR b.operator_id=$4) FOR UPDATE OF i,b"#,
    )
    .bind(id)
    .bind(input.business_id)
    .bind(owner)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Booking not found".into()))?;
    let mut operator = row.get::<Uuid, _>("operator_id");
    let mut price = row.get::<Decimal, _>("price");
    let mut terms: Value = row.get("rental_terms");
    let current = row.get::<&str, _>("status");
    let (status, action) = match (current, input.action.as_str()) {
        ("CONFIRMED", "dispatch") => {
            dispatch(&input.usage, &mut terms)?;
            ("DISPATCHED", "Dispatched")
        }
        ("DISPATCHED", "return") => {
            let duration =
                row.get::<NaiveDateTime, _>("ends_at") - row.get::<NaiveDateTime, _>("starts_at");
            let extras = extra_price(&input.usage, &mut terms, duration.num_milliseconds())?;
            price += extras;
            check_price(price)?;
            terms["extras"] = json!(extras);
            terms["finalTotal"] = json!(price);
            ("RETURNED", "Returned")
        }
        ("CONFIRMED", "cancel") => ("CANCELLED", "Cancelled"),
        ("CONFIRMED" | "DISPATCHED", "assign") if uid == owner => {
            operator = input
                .operator_id
                .ok_or_else(|| AppError::BadRequest("Select an operator".into()))?;
            validate_assignee(&mut tx, input.business_id, owner, uid, operator).await?;
            (current, "Operator assigned")
        }
        _ => {
            return Err(AppError::Conflict(
                "This booking cannot be changed in its current state".into(),
            ))
        }
    };
    let audit = event(
        action,
        uid,
        owner,
        Some(operator),
        note(input.note.as_deref())?,
    );
    sqlx::query("UPDATE rental_offline_bookings SET status=$2,operator_id=$3,price=$4,rental_terms=$5,audit=audit || $6::jsonb WHERE id=$1")
        .bind(id).bind(status).bind(operator).bind(price).bind(&terms).bind(audit).execute(&mut *tx).await?;
    tx.commit().await?;
    Ok(Json(
        json!({"id":id,"status":status,"operatorId":operator,"price":price,"rentalTerms":terms}),
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Assignment {
    business_id: Uuid,
    operator_id: Uuid,
    note: Option<String>,
}

async fn assign(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<Assignment>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let owner = calendar_access(&mut tx, input.business_id, uid).await?;
    if owner != uid {
        return Err(AppError::Forbidden(
            "Only the owner may assign online requests".into(),
        ));
    }
    validate_assignee(&mut tx, input.business_id, owner, uid, input.operator_id).await?;
    let audit = event(
        "Operator assigned",
        uid,
        owner,
        Some(input.operator_id),
        note(input.note.as_deref())?,
    );
    let changed=sqlx::query(
        r#"UPDATE rental_reservations r SET "operatorId"=$4,"updatedAt"=now(),"rentalAudit"="rentalAudit" || $5::jsonb
           FROM rental_items i WHERE r.id=$1 AND r."itemId"=i.id AND i."businessId"=$2 AND i."ownerId"=$3
           AND r.status::text IN ('PENDING','PENDING_OWNER_CONFIRMATION','CONFIRMED','ACTIVE','RETURN_PENDING')
           AND EXISTS(SELECT 1 FROM rental_calendar_holds h WHERE h.id=r.id AND NOT h.offline)"#,
    ).bind(id).bind(input.business_id).bind(owner).bind(input.operator_id).bind(audit).execute(&mut *tx).await?;
    if changed.rows_affected() == 0 {
        return Err(AppError::NotFound("Active rental not found".into()));
    }
    tx.commit().await?;
    Ok(Json(json!({"id":id,"operatorId":input.operator_id})))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct DayOverride {
    business_id: Uuid,
    item_id: Uuid,
    date: NaiveDate,
    state: String,
    note: Option<String>,
}

async fn day_override(
    State(state): State<AppState>,
    user: AuthUser,
    Json(input): Json<DayOverride>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let owner = calendar_access(&mut tx, input.business_id, uid).await?;
    lock_item(&mut tx, input.business_id, owner, input.item_id).await?;
    match input.state.as_str() {
        "clear" => {
            sqlx::query("DELETE FROM rental_day_overrides WHERE item_id=$1 AND day=$2")
                .bind(input.item_id)
                .bind(input.date)
                .execute(&mut *tx)
                .await?;
        }
        "open" | "full" | "disabled" => {
            sqlx::query(
                "INSERT INTO rental_day_overrides(item_id,day,state,note,updated_by)
                 VALUES ($1,$2,$3,$4,$5) ON CONFLICT(item_id,day) DO UPDATE
                 SET state=excluded.state,note=excluded.note,updated_by=excluded.updated_by,updated_at=now()",
            ).bind(input.item_id).bind(input.date).bind(&input.state).bind(note(input.note.as_deref())?)
            .bind(uid).execute(&mut *tx).await?;
        }
        _ => return Err(AppError::BadRequest("Invalid date override".into())),
    }
    tx.commit().await?;
    Ok(Json(
        json!({"itemId":input.item_id,"date":input.date,"state":input.state}),
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Buffer {
    business_id: Uuid,
    item_id: Uuid,
    buffer_minutes: i32,
}

async fn buffer(
    State(state): State<AppState>,
    user: AuthUser,
    Json(input): Json<Buffer>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let owner = calendar_access(&mut tx, input.business_id, uid).await?;
    if uid != owner {
        return Err(AppError::Forbidden(
            "Only the owner may update turnaround times".into(),
        ));
    }
    lock_item(&mut tx, input.business_id, owner, input.item_id).await?;
    check_buffer(&mut tx, input.item_id, input.buffer_minutes).await?;
    sqlx::query(r#"UPDATE rental_items SET "bufferMinutes"=$2,"updatedAt"=now() WHERE id=$1"#)
        .bind(input.item_id)
        .bind(input.buffer_minutes)
        .execute(&mut *tx)
        .await?;
    crate::cache::versions::bump_in_tx(&mut tx, crate::cache::versions::Domain::PublicListings)
        .await?;
    tx.commit().await?;
    Ok(Json(
        json!({"itemId":input.item_id,"bufferMinutes":input.buffer_minutes}),
    ))
}
