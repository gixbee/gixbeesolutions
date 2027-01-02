use super::*;
use axum::routing::put;
use chrono::{Datelike, Months, NaiveDate};

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route(
            "/vendor/calendar/{business}/makeup",
            get(month).post(add).put(set_day),
        )
        .route("/vendor/calendar/{business}/makeup/{entry}", put(edit))
}

#[derive(Deserialize)]
struct Month {
    month: NaiveDate,
}

#[derive(Deserialize)]
struct Day {
    date: NaiveDate,
    status: String,
    #[serde(default)]
    note: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Booking {
    date: NaiveDate,
    client: String,
    operator_id: Uuid,
    source: String,
    start_minute: Option<i64>,
    end_minute: Option<i64>,
    #[serde(default)]
    phone: String,
    #[serde(default)]
    event: String,
    #[serde(default)]
    notes: String,
}

async fn access(
    conn: &mut PgConnection,
    business: Uuid,
    actor: Uuid,
    lock: bool,
) -> AppResult<Uuid> {
    require_outside_calendar(conn, business, actor, lock).await?;
    sqlx::query_scalar(
        r#"SELECT "ownerId" FROM businesses WHERE id=$1 AND status='VERIFIED'
             AND ("serviceType"::text = 'MAKEUP' OR "eventServices" ? 'MAKEUP')"#,
    )
    .bind(business)
    .fetch_optional(conn)
    .await?
    .ok_or_else(|| AppError::NotFound("Makeup calendar not found".into()))
}

async fn staff(conn: &mut PgConnection, business: Uuid, owner: Uuid) -> AppResult<Vec<Value>> {
    Ok(sqlx::query_scalar(
        r#"SELECT jsonb_build_object('id',u.id,'name',COALESCE(NULLIF(TRIM(u.name),''),
                 CASE WHEN u.id=$2 THEN 'Owner' ELSE 'Operator' END),'owner',u.id=$2)
           FROM users u WHERE u.id=$2 OR u.id IN (
             SELECT "userId" FROM business_operators
             WHERE "businessId"=$1 AND status='ACTIVE'
               AND "userId" IN (SELECT user_id FROM service_operator_seats($1))
               AND role IN ('OPERATOR','MANAGER','RECEPTIONIST'))
           ORDER BY u.id=$2 DESC, u.name, u.id"#,
    )
    .bind(business)
    .bind(owner)
    .fetch_all(conn)
    .await?)
}

async fn month(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Query(query): Query<Month>,
) -> AppResult<Json<Value>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let first = query.month;
    let next = first
        .checked_add_months(Months::new(1))
        .filter(|_| first.day() == 1)
        .ok_or_else(|| AppError::BadRequest("Select the first day of a valid month".into()))?;
    let mut conn = state.db.acquire().await?;
    let owner = access(&mut conn, business, actor, false).await?;
    let staff = staff(&mut conn, business, owner).await?;
    let range = (ist_day(first)?.0, ist_day(next)?.0);
    let rows = schedule(&mut conn, business, "MAKEUP", Some(range), false).await?;
    let days: Vec<Value> = sqlx::query_scalar(
        r#"SELECT jsonb_build_object('date',day,'status',status,'note',note) FROM event_makeup_days
           WHERE "businessId"=$1 AND day >= $2 AND day < $3"#,
    )
    .bind(business)
    .bind(first)
    .bind(next)
    .fetch_all(&mut *conn)
    .await?;
    // Only return the settings, not draft packages, to calendar operators.
    let settings: Option<Value> = sqlx::query_scalar(
        r#"SELECT jsonb_build_object('maxBookingsPerDay',catalogue->'maxBookingsPerDay',
            'maxAdvanceDays',catalogue->'maxAdvanceDays','minNoticeDays',catalogue->'minNoticeDays')
           FROM event_service_catalogues WHERE "businessId"=$1 AND "serviceType"='MAKEUP'"#,
    )
    .bind(business)
    .fetch_optional(&mut *conn)
    .await?;
    Ok(Json(
        json!({"actorId":actor,"operators":staff,"bookings":rows,"days":days,"settings":settings}),
    ))
}

async fn set_day(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(input): Json<Day>,
) -> AppResult<Json<Value>> {
    let note = input.note.trim();
    if !matches!(input.status.as_str(), "OPEN" | "FULL" | "UNAVAILABLE")
        || note.chars().count() > 500
    {
        return Err(AppError::BadRequest(
            "Check availability and the day note".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    access(&mut tx, business, Uuid::parse_str(&user.user_id)?, true).await?;
    if input.status == "OPEN" && note.is_empty() {
        sqlx::query(r#"DELETE FROM event_makeup_days WHERE "businessId"=$1 AND day=$2"#)
            .bind(business)
            .bind(input.date)
            .execute(&mut *tx)
            .await?;
    } else {
        sqlx::query(
            r#"INSERT INTO event_makeup_days ("businessId",day,status,note) VALUES ($1,$2,$3,$4)
               ON CONFLICT ("businessId",day) DO UPDATE SET status=EXCLUDED.status,note=EXCLUDED.note"#,
        )
        .bind(business).bind(input.date).bind(&input.status).bind(note).execute(&mut *tx).await?;
    }
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(
        json!({"date":input.date,"status":input.status,"note":note}),
    ))
}

async fn add(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(input): Json<Booking>,
) -> AppResult<Json<Value>> {
    save(state, business, user, None, input).await
}

async fn edit(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, entry)): Path<(Uuid, Uuid)>,
    Json(input): Json<Booking>,
) -> AppResult<Json<Value>> {
    save(state, business, user, Some(entry), input).await
}

async fn save(
    state: AppState,
    business: Uuid,
    user: AuthUser,
    entry: Option<Uuid>,
    input: Booking,
) -> AppResult<Json<Value>> {
    let invalid = || AppError::BadRequest("Check the client, time and booking details".into());
    if input.client.trim().is_empty()
        || input.client.chars().count() > 120
        || input.event.chars().count() > 100
        || input.phone.chars().count() > 24
        || input.notes.chars().count() > 1500
        || !matches!(input.source.as_str(), "offline" | "gixbee")
    {
        return Err(invalid());
    }
    let day = ist_day(input.date)?;
    let (start, end) = match (input.start_minute, input.end_minute) {
        (None, None) => day,
        (Some(a), Some(b)) if a >= 0 && a < b && b <= 1440 => (
            day.0 + chrono::Duration::minutes(a),
            day.0 + chrono::Duration::minutes(b),
        ),
        _ => return Err(invalid()),
    };
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    // The same business lock serializes calendar assignments, membership
    // changes, online confirmations and checks on the remaining daily slots.
    let owner = access(&mut tx, business, actor, true).await?;
    let operator = staff(&mut tx, business, owner)
        .await?
        .into_iter()
        .find(|op| op["id"] == input.operator_id.to_string())
        .ok_or_else(|| {
            AppError::BadRequest("Choose an active operator for this business".into())
        })?;
    let previous = if let Some(id) = entry {
        let old = outside_booking_for_update(&mut tx, business, id).await?;
        if !old["cancelledAt"].is_null() || old["details"]["service"] != "MAKEUP" {
            return Err(AppError::NotFound("Makeup booking not found".into()));
        }
        Some(old)
    } else {
        None
    };
    // Editing a booking already on this day does not consume another slot.
    let same_day = previous
        .as_ref()
        .and_then(|row| row["startAt"].as_str()?.parse::<DateTime<Utc>>().ok())
        .is_some_and(|t| day.0 <= t && t < day.1);
    if !same_day {
        let full: bool = sqlx::query_scalar(
            r#"SELECT EXISTS (SELECT 1 FROM event_makeup_days
               WHERE "businessId"=$1 AND day=$2 AND status='FULL')
               OR (SELECT count(DISTINCT COALESCE(details->>'bookingId',id::text)) FROM event_active_vendor_calendar WHERE "businessId"=$1
                   AND title<>'Unavailable' AND "cancelledAt" IS NULL AND "startAt"<$4 AND "endAt">$3)
                + (SELECT count(*) FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
                   WHERE q."businessId"=$1 AND q."serviceType"='MAKEUP'
                     AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED') AND p."cancelledAt" IS NULL
                     AND COALESCE(q."intervalStart",p."startTime")<$4 AND COALESCE(q."intervalEnd",p."endTime")>$3)
               >= COALESCE((SELECT (catalogue->>'maxBookingsPerDay')::int FROM event_service_catalogues
                       WHERE "businessId"=$1 AND "serviceType"='MAKEUP'),3)"#,
        ).bind(business).bind(input.date).bind(day.0).bind(day.1).fetch_one(&mut *tx).await?;
        if full {
            return Err(AppError::Conflict(
                "The date is full. Choose another day or change the booking limit.".into(),
            ));
        }
    }
    check_makeup_overlap(&mut tx, business, start, end).await?;

    let details = json!({"service":"MAKEUP","client":input.client.trim(),"event":input.event.trim(),
        "phone":input.phone.trim(),"notes":input.notes.trim(),"source":input.source,
        "operatorId":input.operator_id,"operatorName":operator["name"],"hasTime":input.start_minute.is_some()});
    let id = entry.unwrap_or_else(Uuid::new_v4);
    let row: Value =
        if previous.is_none() {
            sqlx::query_scalar(
            r#"INSERT INTO event_vendor_calendar (id,"businessId",title,"startAt","endAt",details)
               VALUES ($1,$2,'Makeup booking',$3,$4,$5) RETURNING to_jsonb(event_vendor_calendar)"#,
        ).bind(id).bind(business).bind(start).bind(end).bind(details).fetch_one(&mut *tx).await?
        } else {
            sqlx::query_scalar(
                r#"UPDATE event_vendor_calendar SET "startAt"=$3,"endAt"=$4,details=$5
               WHERE id=$1 AND "businessId"=$2 RETURNING to_jsonb(event_vendor_calendar)"#,
            )
            .bind(id)
            .bind(business)
            .bind(start)
            .bind(end)
            .bind(details)
            .fetch_one(&mut *tx)
            .await?
        };
    if previous.as_ref() != Some(&row) {
        let action = if previous.is_some() {
            "UPDATED"
        } else {
            "CREATED"
        };
        calendar_history::record(&mut tx, id, actor, action, previous.as_ref(), &row).await?;
    }
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(row))
}
