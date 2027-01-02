use super::*;
use crate::businesses::service_plans;
use axum::routing::delete;
use sqlx::PgConnection;

use super::calendar_history;

#[path = "calendar_makeup.rs"]
mod makeup;

#[path = "calendar_photography.rs"]
mod photo;

pub(super) const UNAVAILABLE_TITLE: &str = "Unavailable";

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .merge(makeup::routes())
        .merge(photo::routes())
        .route("/vendor/calendar/{business}", get(entries).post(add))
        .route("/vendor/calendar/{business}/overview", get(overview))
        .route(
            "/vendor/calendar/{business}/unavailable",
            post(block_day).delete(release_day),
        )
        .route(
            "/vendor/calendar/{business}/{entry}",
            delete(cancel).put(edit),
        )
        .route(
            "/vendor/calendar/{business}/{entry}/history",
            get(calendar_history::list),
        )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct EntryInput {
    title: String,
    start_at: DateTime<Utc>,
    end_at: DateTime<Utc>,
}

#[derive(Deserialize, Default)]
struct OverviewQuery {
    service: Option<String>,
    #[serde(default)]
    studio: bool,
}

// Keep past booking audit records accessible to authorized users after expiry.
pub(super) async fn require_outside_access(
    conn: &mut PgConnection,
    business: Uuid,
    uid: Uuid,
    lock: bool,
) -> AppResult<()> {
    let access = crate::businesses::require_schedule_access(conn, business, uid, lock).await?;
    if !access.outside_bookings {
        return Err(AppError::NotFound("Business calendar not found".into()));
    }
    Ok(())
}

async fn require_outside_calendar(
    conn: &mut PgConnection,
    business: Uuid,
    uid: Uuid,
    write: bool,
) -> AppResult<()> {
    require_outside_access(conn, business, uid, write).await?;
    // Reads expose the online schedule. Writes here record manual bookings.
    service_plans::require_calendar(conn, business, write).await
}

async fn entries(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Json<Vec<Value>>> {
    let mut conn = state.db.acquire().await?;
    require_outside_calendar(&mut conn, business, Uuid::parse_str(&user.user_id)?, false).await?;
    let mut data: Vec<Value> = sqlx::query_scalar(
        r#"SELECT to_jsonb(e) FROM event_vendor_calendar e WHERE "businessId"=$1
           AND e.details->>'removedSession' IS DISTINCT FROM 'true'
           AND (e."cancelledAt" IS NOT NULL OR e.details->>'bookingState' IS DISTINCT FROM 'hold'
                OR (e.details->>'holdUntil')::timestamptz>NOW())
           AND e.title <> 'Unavailable'
           ORDER BY (e."endAt">NOW() AND e."cancelledAt" IS NULL) DESC, e."startAt" DESC LIMIT 200"#,
    )
    .bind(business).fetch_all(&mut *conn).await?;
    photo::redact(&mut data);
    Ok(Json(data))
}

/// Read-only schedule for the assigned business, including Gixbee bookings
/// and manually entered outside shoots.
async fn overview(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Query(query): Query<OverviewQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let service = query
        .service
        .as_deref()
        .filter(|value| !value.is_empty())
        .unwrap_or("PHOTOGRAPHY");
    super::catalogues::validate_service(service)?;
    let mut conn = state.db.acquire().await?;
    let actor = Uuid::parse_str(&user.user_id)?;
    require_outside_calendar(&mut conn, business, actor, false).await?;
    if query.studio {
        if service != "PHOTOGRAPHY" {
            return Err(AppError::BadRequest(
                "Select photography for the studio calendar".into(),
            ));
        }
        photo::require_studio(&mut conn, business, actor).await?;
    }
    Ok(Json(
        schedule(&mut conn, business, service, None, query.studio).await?,
    ))
}

/// A month request is bounded by IST dates. Never drop early bookings from a
/// busy month because of the default rolling overview limit.
async fn schedule(
    conn: &mut PgConnection,
    business: Uuid,
    service: &str,
    range: Option<(DateTime<Utc>, DateTime<Utc>)>,
    studio: bool,
) -> AppResult<Vec<Value>> {
    let (from, until) = range.unzip();
    let limit = (range.is_none() && !studio).then_some(500_i64);
    let mut rows: Vec<Value> = sqlx::query_scalar(
        r#"SELECT to_jsonb(e) || jsonb_build_object('source','offline','cancelledAt',COALESCE(e."cancelledAt",
              CASE WHEN e.details->>'bookingState'='hold' AND (e.details->>'holdUntil')::timestamptz<=NOW()
                   THEN (e.details->>'holdUntil')::timestamptz END))
           FROM event_vendor_calendar e
           WHERE e."businessId"=$1 AND e.details->>'removedSession' IS DISTINCT FROM 'true'
             AND (($5 AND e.details->>'service'='PHOTOGRAPHY' AND e.title<>'Unavailable')
                  OR (e."cancelledAt" IS NULL AND (e.details->>'bookingState' IS DISTINCT FROM 'hold'
                    OR (e.details->>'holdUntil')::timestamptz>NOW())))
             AND (e.title <> 'Unavailable' OR $2::timestamptz IS NOT NULL OR $5)
             AND ($2::timestamptz IS NULL OR (e."endAt">$2 AND e."startAt"<$3))
           ORDER BY e."startAt" DESC LIMIT $4"#,
    )
    .bind(business)
    .bind(from)
    .bind(until)
    .bind(limit)
    .bind(studio)
    .fetch_all(&mut *conn)
    .await?;
    if !studio {
        photo::redact(&mut rows);
    }
    let booked: Vec<Value> = sqlx::query_scalar(
        r#"SELECT jsonb_build_object(
            'id', q.id, 'source', 'gixbee',
            'title', p."eventType",
            'startAt', COALESCE(q."intervalStart",p."startTime"),
            'endAt', COALESCE(q."intervalEnd",p."endTime"),
            'status', q.status::text,
            'location', p.location,
            'guestCount', p."guestCount",
            'planId', p.id)
          FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
          WHERE q."businessId"=$1 AND q."serviceType"=$2
            AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')
            AND p."cancelledAt" IS NULL
            AND ($3::timestamptz IS NULL OR (COALESCE(q."intervalEnd",p."endTime")>$3
                 AND COALESCE(q."intervalStart",p."startTime")<$4))
          ORDER BY p."startTime" DESC LIMIT $5"#,
    )
    .bind(business)
    .bind(service)
    .bind(from)
    .bind(until)
    .bind(limit)
    .fetch_all(&mut *conn)
    .await?;
    rows.extend(booked);
    Ok(rows)
}

async fn add(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(input): Json<EntryInput>,
) -> AppResult<Json<Value>> {
    let title = input.title.trim();
    if title.is_empty()
        || title == UNAVAILABLE_TITLE
        || title.chars().count() > 160
        || input.start_at <= Utc::now()
        || input.end_at <= input.start_at
        || input.end_at - input.start_at > chrono::Duration::days(14)
    {
        return Err(AppError::BadRequest(
            "Enter a title and future booking times".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    let actor = Uuid::parse_str(&user.user_id)?;
    require_outside_calendar(&mut tx, business, actor, true).await?;
    check_overlap(&mut tx, business, input.start_at, input.end_at).await?;
    let confirmed: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
             WHERE q."businessId"=$1 AND q.status IN ('CONFIRMED','CANCEL_REQUESTED')
             AND q."serviceType"<>'HALL'
             AND COALESCE(q."intervalStart",p."startTime")<$3
             AND COALESCE(q."intervalEnd",p."endTime")>$2)"#,
    )
    .bind(business)
    .bind(input.start_at)
    .bind(input.end_at)
    .fetch_one(&mut *tx)
    .await?;
    if confirmed {
        return Err(AppError::Conflict(
            "A confirmed booking already uses this time".into(),
        ));
    }
    let entry_id = Uuid::new_v4();
    let entry: Value = sqlx::query_scalar(
        r#"INSERT INTO event_vendor_calendar (id,"businessId",title,"startAt","endAt")
           VALUES ($1,$2,$3,$4,$5) RETURNING to_jsonb(event_vendor_calendar)"#,
    )
    .bind(entry_id)
    .bind(business)
    .bind(title)
    .bind(input.start_at)
    .bind(input.end_at)
    .fetch_one(&mut *tx)
    .await?;
    calendar_history::record(&mut tx, entry_id, actor, "CREATED", None, &entry).await?;
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(entry))
}

/// Owners can reschedule an outside shoot without creating a duplicate.
/// The business row is locked, then the original entry is excluded from
/// interval collision checks. Confirmed Gixbee bookings remain protected.
async fn edit(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, entry)): Path<(Uuid, Uuid)>,
    Json(input): Json<EntryInput>,
) -> AppResult<Json<Value>> {
    let title = input.title.trim();
    if title.is_empty()
        || title == UNAVAILABLE_TITLE
        || title.chars().count() > 160
        || input.start_at <= Utc::now()
        || input.end_at <= input.start_at
        || input.end_at - input.start_at > chrono::Duration::days(14)
    {
        return Err(AppError::BadRequest(
            "Enter a title and future booking times".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    let actor = Uuid::parse_str(&user.user_id)?;
    require_outside_calendar(&mut tx, business, actor, true).await?;
    let previous = outside_booking_for_update(&mut tx, business, entry).await?;
    if previous["details"]["service"] == "PHOTOGRAPHY" {
        return Err(AppError::BadRequest(
            "Edit this booking in the photography calendar".into(),
        ));
    }
    if previous["details"]["service"] == "MAKEUP" {
        return Err(AppError::BadRequest(
            "Edit this booking in the makeup calendar".into(),
        ));
    }
    if !previous["cancelledAt"].is_null() {
        return Err(AppError::NotFound("Outside booking not found".into()));
    }
    check_overlap_except(
        &mut tx,
        business,
        input.start_at,
        input.end_at,
        Some(entry),
        false,
    )
    .await?;
    let confirmed: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM event_quotes q JOIN event_plans p
             ON p.id=q."planId"
             WHERE q."businessId"=$1
               AND q.status IN ('CONFIRMED','CANCEL_REQUESTED')
               AND q."serviceType"<>'HALL'
               AND COALESCE(q."intervalStart",p."startTime")<$3
               AND COALESCE(q."intervalEnd",p."endTime")>$2)"#,
    )
    .bind(business)
    .bind(input.start_at)
    .bind(input.end_at)
    .fetch_one(&mut *tx)
    .await?;
    if confirmed {
        return Err(AppError::Conflict(
            "A confirmed booking already uses this time".into(),
        ));
    }
    let result: Value = sqlx::query_scalar(
        r#"UPDATE event_vendor_calendar
           SET title=$3,"startAt"=$4,"endAt"=$5
           WHERE "businessId"=$1 AND id=$2 AND "cancelledAt" IS NULL
           RETURNING to_jsonb(event_vendor_calendar)"#,
    )
    .bind(business)
    .bind(entry)
    .bind(title)
    .bind(input.start_at)
    .bind(input.end_at)
    .fetch_one(&mut *tx)
    .await?;
    if result != previous {
        calendar_history::record(&mut tx, entry, actor, "UPDATED", Some(&previous), &result)
            .await?;
    }
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(result))
}

async fn cancel(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, entry)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    let actor = Uuid::parse_str(&user.user_id)?;
    require_outside_calendar(&mut tx, business, actor, true).await?;
    let previous = outside_booking_for_update(&mut tx, business, entry).await?;
    if previous["details"]["service"] == "PHOTOGRAPHY" && previous["cancelledAt"].is_null() {
        photo::cancel_booking(&mut tx, business, actor, &previous).await?;
    } else if previous["cancelledAt"].is_null() {
        let current: Value = sqlx::query_scalar(
            r#"UPDATE event_vendor_calendar e SET "cancelledAt"=NOW()
               WHERE id=$1 AND "businessId"=$2 RETURNING to_jsonb(e)"#,
        )
        .bind(entry)
        .bind(business)
        .fetch_one(&mut *tx)
        .await?;
        calendar_history::record(
            &mut tx,
            entry,
            actor,
            "CANCELLED",
            Some(&previous),
            &current,
        )
        .await?;
    }
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(json!({"cancelled": true})))
}

async fn outside_booking_for_update(
    conn: &mut PgConnection,
    business: Uuid,
    entry: Uuid,
) -> AppResult<Value> {
    sqlx::query_scalar(
        r#"SELECT to_jsonb(e) FROM event_vendor_calendar e
           WHERE "businessId"=$1 AND id=$2 AND title<>'Unavailable' FOR UPDATE"#,
    )
    .bind(business)
    .bind(entry)
    .fetch_optional(conn)
    .await?
    .ok_or_else(|| AppError::NotFound("Outside booking not found".into()))
}
pub(super) async fn check_overlap(
    conn: &mut PgConnection,
    business: Uuid,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> AppResult<()> {
    check_overlap_except(conn, business, start, end, None, false).await
}

/// Both named enquiries and confirmations hold the business lock. Recheck
/// the same slots and daily capacity even if the listing was opened earlier.
/// Hall reservations and makeup teams use their own availability rules.
pub(super) async fn check_service_slot(
    conn: &mut PgConnection,
    business: Uuid,
    service: &str,
    plan: Uuid,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> AppResult<()> {
    if service == "PHOTOGRAPHY" {
        // A studio can explicitly offer parallel coverage. Legacy untyped
        // reservations and other services still block the whole business.
        let blocked: bool = sqlx::query_scalar(
            r#"SELECT EXISTS (
            SELECT FROM event_active_vendor_calendar
            WHERE "businessId"=$1 AND "startAt"<$3 AND "endAt">$2
              AND (title='Unavailable' OR details->>'service' IS DISTINCT FROM 'PHOTOGRAPHY'))"#,
        )
        .bind(business)
        .bind(start)
        .bind(end)
        .fetch_one(&mut *conn)
        .await?;
        if blocked {
            return Err(AppError::Conflict("This time is unavailable".into()));
        }
    } else {
        check_overlap(conn, business, start, end).await?;
    }
    super::catalogues::check_daily_limit(conn, business, service, plan, start, end).await?;
    let conflict: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
           WHERE q."businessId"=$1 AND q."planId"<>$4 AND q."serviceType"<>'HALL'
             AND ($5<>'PHOTOGRAPHY' OR q."serviceType"<>'PHOTOGRAPHY')
             AND q.status IN ('CONFIRMED','CANCEL_REQUESTED') AND p."cancelledAt" IS NULL
             AND COALESCE(q."intervalStart",p."startTime")<$3
             AND COALESCE(q."intervalEnd",p."endTime")>$2)"#,
    )
    .bind(business)
    .bind(start)
    .bind(end)
    .bind(plan)
    .bind(service)
    .fetch_one(conn)
    .await?;
    if conflict {
        return Err(AppError::Conflict(
            "The business has another event at this time".into(),
        ));
    }
    Ok(())
}

/// Makeup uses a daily team limit. A booking for a different service or a
/// business-wide closure still blocks the requested interval.
pub(super) async fn check_makeup_overlap(
    conn: &mut PgConnection,
    business: Uuid,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> AppResult<()> {
    check_overlap_except(conn, business, start, end, None, true).await?;
    let other_service: bool = sqlx::query_scalar(
        r#"SELECT EXISTS (SELECT 1 FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
           WHERE q."businessId"=$1 AND q."serviceType" NOT IN ('MAKEUP','HALL')
             AND q.status IN ('CONFIRMED','CANCEL_REQUESTED') AND p."cancelledAt" IS NULL
             AND COALESCE(q."intervalStart",p."startTime")<$3
             AND COALESCE(q."intervalEnd",p."endTime")>$2)"#,
    )
    .bind(business)
    .bind(start)
    .bind(end)
    .fetch_one(conn)
    .await?;
    if other_service {
        return Err(AppError::Conflict(
            "Another service is booked during this time".into(),
        ));
    }
    Ok(())
}

async fn check_overlap_except(
    conn: &mut PgConnection,
    business: Uuid,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
    exclude: Option<Uuid>,
    makeup: bool,
) -> AppResult<()> {
    let conflict: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM event_active_vendor_calendar WHERE "businessId"=$1
           AND "cancelledAt" IS NULL AND "startAt"<$3 AND "endAt">$2
           AND ($4::uuid IS NULL OR id<>$4)
           AND (NOT $5 OR details->>'service' IS DISTINCT FROM 'MAKEUP'))"#,
    )
    .bind(business)
    .bind(start)
    .bind(end)
    .bind(exclude)
    .bind(makeup)
    .fetch_one(conn)
    .await?;
    if conflict {
        return Err(AppError::Conflict(
            "The provider has a calendar booking at this time".into(),
        ));
    }
    Ok(())
}

fn parse_day(date: &str) -> AppResult<chrono::NaiveDate> {
    let key = date
        .get(..10)
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?;
    chrono::NaiveDate::parse_from_str(key, "%Y-%m-%d")
        .map_err(|_| AppError::BadRequest("A valid date is required".into()))
}

pub(super) fn ist_day(day: chrono::NaiveDate) -> AppResult<(DateTime<Utc>, DateTime<Utc>)> {
    use chrono::TimeZone;
    let offset = chrono::FixedOffset::east_opt(19800).unwrap();
    let next = day
        .succ_opt()
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?;
    let start = day
        .and_hms_opt(0, 0, 0)
        .unwrap()
        .and_local_timezone(offset)
        .single()
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?;
    let end = next
        .and_hms_opt(0, 0, 0)
        .unwrap()
        .and_local_timezone(offset)
        .single()
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?;
    Ok((start.with_timezone(&Utc), end.with_timezone(&Utc)))
}

/// Full IST day on `event_vendor_calendar`. The title is reserved so the row
/// is unavailability, not an outside shoot. The caller holds the transaction.
pub(super) async fn set_unavailable_day(
    conn: &mut PgConnection,
    business: Uuid,
    actor: Uuid,
    day: chrono::NaiveDate,
    add: bool,
) -> AppResult<()> {
    let access = crate::businesses::require_schedule_access(conn, business, actor, true).await?;
    if access.is_hall {
        return Err(AppError::NotFound("Business calendar not found".into()));
    }
    service_plans::require_calendar(conn, business, true).await?;
    let (start, end) = ist_day(day)?;
    if add {
        let exists: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM event_vendor_calendar
               WHERE "businessId"=$1 AND "cancelledAt" IS NULL AND title=$2
                 AND "startAt"=$3 AND "endAt"=$4)"#,
        )
        .bind(business)
        .bind(UNAVAILABLE_TITLE)
        .bind(start)
        .bind(end)
        .fetch_one(&mut *conn)
        .await?;
        if exists {
            return Ok(());
        }
        let confirmed: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
               WHERE q."businessId"=$1 AND q.status IN ('CONFIRMED','CANCEL_REQUESTED')
                 AND q."serviceType"<>'HALL'
                 AND COALESCE(q."intervalStart",p."startTime")<$3
                 AND COALESCE(q."intervalEnd",p."endTime")>$2)"#,
        )
        .bind(business)
        .bind(start)
        .bind(end)
        .fetch_one(&mut *conn)
        .await?;
        if confirmed {
            return Err(AppError::Conflict(
                "This date has a confirmed event. Resolve the booking before marking it unavailable".into(),
            ));
        }
        check_overlap(conn, business, start, end).await?;
        sqlx::query(
            r#"INSERT INTO event_vendor_calendar (id,"businessId",title,"startAt","endAt")
               VALUES ($1,$2,$3,$4,$5)"#,
        )
        .bind(Uuid::new_v4())
        .bind(business)
        .bind(UNAVAILABLE_TITLE)
        .bind(start)
        .bind(end)
        .execute(&mut *conn)
        .await?;
    } else {
        sqlx::query(
            r#"UPDATE event_vendor_calendar SET "cancelledAt"=COALESCE("cancelledAt",NOW())
               WHERE "businessId"=$1 AND title=$2 AND "cancelledAt" IS NULL
                 AND "startAt"=$3 AND "endAt"=$4"#,
        )
        .bind(business)
        .bind(UNAVAILABLE_TITLE)
        .bind(start)
        .bind(end)
        .execute(&mut *conn)
        .await?;
    }
    Ok(())
}

#[derive(Deserialize)]
struct DayBody {
    date: String,
}

#[derive(Deserialize)]
struct DayQuery {
    date: String,
}

async fn block_day(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(body): Json<DayBody>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    set_unavailable_day(
        &mut tx,
        business,
        Uuid::parse_str(&user.user_id)?,
        parse_day(&body.date)?,
        true,
    )
    .await?;
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(json!({"blocked": true})))
}

async fn release_day(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Query(query): Query<DayQuery>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    set_unavailable_day(
        &mut tx,
        business,
        Uuid::parse_str(&user.user_id)?,
        parse_day(&query.date)?,
        false,
    )
    .await?;
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(json!({"blocked": false})))
}
