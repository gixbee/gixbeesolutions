//! Offline studio work uses calendar rows, never customer event plans or
//! wallet transfers. All sessions in a booking share a stable ID and revision.
use super::*;
use chrono::{Duration, NaiveDate};
use serde::Serialize;

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/vendor/calendar/{business}/photography", post(add))
        .route("/vendor/calendar/{business}/photography/block", post(block))
        .route(
            "/vendor/calendar/{business}/photography/{entry}",
            axum::routing::put(edit),
        )
        .route(
            "/vendor/calendar/{business}/photography/{entry}/action",
            post(action),
        )
        .route(
            "/vendor/photography/{business}/requests/{plan}/decline",
            post(decline),
        )
}

pub(super) async fn require_studio(
    conn: &mut PgConnection,
    business: Uuid,
    actor: Uuid,
) -> AppResult<()> {
    let owner: Option<Uuid> = sqlx::query_scalar(
        r#"SELECT "ownerId" FROM businesses WHERE id=$1
        AND status='VERIFIED' AND "deletedAt" IS NULL AND type='SERVICE'
        AND ("serviceType"::text='PHOTOGRAPHY' OR "eventServices" ? 'PHOTOGRAPHY')"#,
    )
    .bind(business)
    .fetch_optional(conn)
    .await?;
    if owner != Some(actor) {
        return Err(AppError::Forbidden(
            "Only the studio owner can manage photography booking details".into(),
        ));
    }
    Ok(())
}

// Other business calendars need the occupied interval, never client contact,
// crew notes, payment references or private booking histories.
pub(super) fn redact(rows: &mut [Value]) {
    for row in rows {
        if row["details"]["service"] == "PHOTOGRAPHY" {
            row["title"] = json!("Reserved");
            row["details"] = json!({"service":"PHOTOGRAPHY"});
            row["readOnly"] = json!(true);
        } else if row["title"] == UNAVAILABLE_TITLE {
            row["details"] = Value::Null;
        }
    }
}

async fn access(conn: &mut PgConnection, business: Uuid, actor: Uuid) -> AppResult<()> {
    require_outside_calendar(conn, business, actor, true).await?;
    require_studio(conn, business, actor).await
}

async fn decline(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, plan)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    // The same plan -> business ordering as a simultaneous quote.
    sqlx::query("SELECT id FROM event_plans WHERE id=$1 FOR UPDATE")
        .bind(plan)
        .execute(&mut *tx)
        .await?;
    let allowed: Option<Uuid> = sqlx::query_scalar(
        r#"SELECT id FROM businesses
        WHERE id=$1 AND "ownerId"=$2 FOR UPDATE"#,
    )
    .bind(business)
    .bind(actor)
    .fetch_optional(&mut *tx)
    .await?;
    if allowed.is_none() {
        return Err(AppError::NotFound("Studio not found".into()));
    }
    require_studio(&mut tx, business, actor).await?;
    let saved=sqlx::query(&format!(r#"INSERT INTO event_photography_declines ("businessId","planId","actorId")
        SELECT $1,p.id,$2 FROM event_plans p JOIN businesses b ON b.id=$1
        WHERE p.id=$3 AND p."customerId"<>$2 AND p.services ? 'PHOTOGRAPHY'
          AND p."cancelledAt" IS NULL AND {ENQUIRY_DEADLINE}>NOW()
          AND (p."targetBusinessId"=$1 OR (p."targetBusinessId" IS NULL
               AND (p."cityId" IS NULL OR p."cityId"=b."cityId")))
          AND NOT EXISTS(SELECT FROM event_quotes q WHERE q."planId"=$3 AND q."serviceType"='PHOTOGRAPHY'
               AND (q."businessId"=$1 OR q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')))
        ON CONFLICT DO NOTHING"#))
        .bind(business).bind(actor).bind(plan).execute(&mut *tx).await?;
    if saved.rows_affected() != 1 {
        return Err(AppError::Conflict("This request is no longer open".into()));
    }
    tx.commit().await?;
    Ok(Json(json!({"status":"DECLINED"})))
}

#[derive(Deserialize)]
struct Block {
    start: NaiveDate,
    end: NaiveDate,
    blocked: bool,
    note: Option<String>,
}

fn today() -> NaiveDate {
    (Utc::now() + Duration::minutes(330)).date_naive()
}

async fn block(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(input): Json<Block>,
) -> AppResult<Json<Value>> {
    let days = (input.end - input.start).num_days() + 1;
    let note = input.note.as_deref().unwrap_or("").trim();
    if input.start < today() || !(1..=31).contains(&days) || note.chars().count() > 200 {
        return Err(AppError::BadRequest(
            "Choose up to 31 days from today and a note within 200 characters".into(),
        ));
    }
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    access(&mut tx, business, actor).await?;
    for offset in 0..days {
        let day = input.start + Duration::days(offset);
        set_unavailable_day(&mut tx, business, actor, day, input.blocked).await?;
        if input.blocked {
            let (start, end) = ist_day(day)?;
            sqlx::query(r#"UPDATE event_vendor_calendar SET details=jsonb_build_object('note',$4::text)
                WHERE "businessId"=$1 AND "startAt"=$2 AND "endAt"=$3 AND "cancelledAt" IS NULL AND title='Unavailable'"#)
                .bind(business).bind(start).bind(end).bind(note).execute(&mut *tx).await?;
        }
    }
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(json!({"days":days,"blocked":input.blocked})))
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Session {
    title: Option<String>,
    start_at: DateTime<Utc>,
    end_at: DateTime<Utc>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Input {
    title: String,
    client: Option<String>,
    phone: Option<String>,
    venue: Option<String>,
    notes: Option<String>,
    team_lead: Option<String>,
    offer_id: Option<String>,
    offer_mode: Option<String>,
    total: Option<i64>,
    schedule: Vec<Session>,
    #[serde(skip_serializing)]
    booking_state: Option<String>,
    #[serde(skip_serializing)]
    paid: Option<i64>,
    #[serde(skip_serializing)]
    method: Option<String>,
    #[serde(skip_serializing)]
    reference: Option<String>,
    #[serde(skip_serializing)]
    revision: Option<i64>,
}

impl Input {
    fn validate(&mut self) -> AppResult<()> {
        self.title = self.title.trim().to_owned();
        if self.title.is_empty()
            || self.title == UNAVAILABLE_TITLE
            || self.title.chars().count() > 100
            || [
                (&self.client, 100),
                (&self.phone, 20),
                (&self.venue, 240),
                (&self.notes, 1500),
                (&self.team_lead, 100),
                (&self.offer_id, 100),
                (&self.offer_mode, 20),
            ]
            .iter()
            .any(|(s, n)| s.as_deref().is_some_and(|t| t.chars().count() > *n))
            || self.phone.as_deref().is_some_and(|v| {
                !v.trim().is_empty()
                    && (!v.chars().all(|c| c.is_ascii_digit() || " +()-".contains(c))
                        || !(7..=15).contains(&v.chars().filter(char::is_ascii_digit).count()))
            })
            || self.total.is_some_and(|v| !(0..=100_000_000).contains(&v))
        {
            return Err(AppError::BadRequest(
                "Check the event name, contact details and agreed total".into(),
            ));
        }
        if !(1..=20).contains(&self.schedule.len()) {
            return Err(AppError::BadRequest("Choose 1 to 20 sessions".into()));
        }
        self.schedule.sort_by_key(|x| x.start_at);
        for (i, s) in self.schedule.iter().enumerate() {
            if s.title.as_ref().is_some_and(|v| v.chars().count() > 80)
                || s.end_at <= s.start_at
                || (s.start_at + Duration::minutes(330)).date_naive()
                    != (s.end_at + Duration::minutes(330) - Duration::microseconds(1)).date_naive()
                || i > 0 && self.schedule[i - 1].end_at > s.start_at
            {
                return Err(AppError::BadRequest(
                    "Use non-overlapping sessions ending on their start date".into(),
                ));
            }
        }
        Ok(())
    }
}

#[derive(Deserialize)]
struct Action {
    action: String,
    amount: Option<i64>,
    method: Option<String>,
    reference: Option<String>,
    phase: Option<String>,
    note: Option<String>,
    due: Option<String>,
    revision: Option<i64>,
}

fn record_payment(
    details: &mut Value,
    refund: bool,
    amount: i64,
    method: Option<&str>,
    reference: Option<&str>,
) -> AppResult<()> {
    let total = details["total"].as_i64().unwrap_or(0);
    let paid = details["paid"].as_i64().unwrap_or(0);
    let (entries, balance, ceiling) = if refund {
        ("refunds", "refunded", paid)
    } else {
        ("receipts", "paid", total)
    };
    let previous = details[balance].as_i64().unwrap_or_default();
    let method = method.unwrap_or("cash").to_ascii_lowercase();
    let reference = reference.unwrap_or("").trim();
    if amount <= 0
        || amount > ceiling - previous
        || !matches!(method.as_str(), "cash" | "upi" | "bank" | "card" | "other")
        || reference.chars().count() > 100
    {
        return Err(AppError::BadRequest(
            "Check payment details and the outstanding balance".into(),
        ));
    }
    let rows = details[entries]
        .as_array_mut()
        .ok_or_else(|| AppError::Conflict("Reload the receipts".into()))?;
    if !reference.is_empty()
        && rows
            .iter()
            .any(|r| r["reference"] == reference && r["method"] == method)
    {
        return Err(AppError::Conflict(
            "This transaction has already been recorded".into(),
        ));
    }
    rows.push(json!({"amount":amount,"method":method,"reference":reference,"at":Utc::now()}));
    details[balance] = json!(previous + amount);
    Ok(())
}

async fn add(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(input): Json<Input>,
) -> AppResult<Json<Value>> {
    save(state, user, business, None, input).await
}

async fn edit(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, id)): Path<(Uuid, Uuid)>,
    Json(input): Json<Input>,
) -> AppResult<Json<Value>> {
    save(state, user, business, Some(id), input).await
}

// Clients may open any session on the calendar. Resolve its canonical
// booking under the business write lock, never from a client-supplied group ID.
async fn sessions(
    conn: &mut PgConnection,
    business: Uuid,
    id: Uuid,
    cancelled: bool,
) -> AppResult<Vec<Value>> {
    let rows: Vec<Value> = sqlx::query_scalar(
        r#"SELECT to_jsonb(e) FROM event_vendor_calendar e
        WHERE e."businessId"=$1 AND e.details->>'service'='PHOTOGRAPHY'
          AND e.details->>'bookingId'=(SELECT details->>'bookingId' FROM event_vendor_calendar
            WHERE "businessId"=$1 AND id=$2 AND details->>'service'='PHOTOGRAPHY'
            AND details->>'removedSession' IS DISTINCT FROM 'true')
          AND e.details->>'removedSession' IS DISTINCT FROM 'true'
          AND (e."cancelledAt" IS NOT NULL)=$3
          AND (e.details->>'bookingState'<>'hold' OR (e.details->>'holdUntil')::timestamptz>clock_timestamp())
        ORDER BY e."startAt",e.id FOR UPDATE"#,
    )
    .bind(business)
    .bind(id)
    .bind(cancelled)
    .fetch_all(&mut *conn)
    .await?;
    let first = rows
        .first()
        .ok_or_else(|| AppError::NotFound("This booking is no longer active".into()))?;
    if first["details"]["bookingState"] == "completed" {
        return Err(AppError::Conflict(
            "This booking is already complete".into(),
        ));
    }
    Ok(rows)
}

fn next_revision(details: &mut Value, expected: Option<i64>) -> AppResult<()> {
    let current = details["revision"].as_i64().unwrap_or_default();
    if expected.is_some_and(|v| v != current) {
        return Err(AppError::Conflict(
            "This booking has changed. Reload it and try again".into(),
        ));
    }
    details["revision"] = json!(current + 1);
    Ok(())
}

fn row_id(row: &Value) -> AppResult<Uuid> {
    Ok(Uuid::parse_str(row["id"].as_str().unwrap_or_default())?)
}

fn row_time(value: &Value) -> AppResult<DateTime<Utc>> {
    value
        .as_str()
        .and_then(|v| v.parse().ok())
        .ok_or_else(|| AppError::Conflict("This calendar entry has invalid times".into()))
}

async fn save(
    state: AppState,
    user: AuthUser,
    business: Uuid,
    id: Option<Uuid>,
    mut input: Input,
) -> AppResult<Json<Value>> {
    input.validate()?;
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    access(&mut tx, business, actor).await?;
    let old = match id {
        Some(id) => sessions(&mut tx, business, id, false).await?,
        None => vec![],
    };
    let now = Utc::now();
    let mut details=old.first().map(|r|r["details"].clone()).unwrap_or_else(||json!({
        "service":"PHOTOGRAPHY","bookingId":Uuid::new_v4(),"paid":0,"receipts":[],"refunded":0,"refunds":[],
        "bookingState":input.booking_state.as_deref().unwrap_or("confirmed"),"delivery":{"phase":"pending"}
    }));
    next_revision(&mut details, input.revision)?;
    let paid = details["paid"].as_i64().unwrap_or_default();
    if !matches!(details["bookingState"].as_str(), Some("confirmed" | "hold"))
        || input
            .booking_state
            .as_deref()
            .is_some_and(|v| details["bookingState"] != v)
        || paid > input.total.unwrap_or_default()
        || (id.is_some() && input.paid.is_some_and(|v| v != paid))
    {
        return Err(AppError::BadRequest(
            "Use the booking actions to confirm a hold or add receipts".into(),
        ));
    }
    if details["bookingState"] == "hold" {
        if input.paid.unwrap_or_default() != 0 {
            return Err(AppError::BadRequest(
                "Confirm the hold before recording payment".into(),
            ));
        }
        let expiry = if id.is_some() {
            row_time(&details["holdUntil"])?
        } else {
            now + Duration::hours(24)
        };
        details["holdUntil"] = json!(expiry.min(input.schedule[0].start_at));
    }
    for (i, s) in input.schedule.iter().enumerate() {
        if s.start_at <= now
            && !old
                .get(i)
                .is_some_and(|r| r["details"]["schedule"][i] == json!(s))
        {
            return Err(AppError::BadRequest(
                "Choose a future start for each new session".into(),
            ));
        }
    }
    for (i, r) in old.iter().enumerate() {
        if row_time(&r["startAt"])? <= now
            && !input
                .schedule
                .get(i)
                .is_some_and(|s| json!(s) == r["details"]["schedule"][i])
        {
            return Err(AppError::Conflict(
                "Sessions that have started cannot be moved or removed".into(),
            ));
        }
    }
    if details["delivery"]["phase"] != "pending" && details["schedule"] != json!(&input.schedule) {
        return Err(AppError::Conflict(
            "Delivery is in progress. The session dates are locked".into(),
        ));
    }
    if let (Some(existing), Value::Object(fields)) = (details.as_object_mut(), json!(&input)) {
        existing.extend(fields);
    }
    if id.is_none() && input.paid.unwrap_or_default() != 0 {
        record_payment(
            &mut details,
            false,
            input.paid.unwrap_or_default(),
            input.method.as_deref(),
            input.reference.as_deref(),
        )?;
    }

    let booking = details["bookingId"].as_str().unwrap_or_default();
    // Release the prior slots inside this transaction. Check every proposed
    // session before reinserting any so two sessions still use one daily place.
    if !old.is_empty() {
        sqlx::query(
            r#"UPDATE event_vendor_calendar SET "cancelledAt"=NOW()
            WHERE "businessId"=$1 AND details->>'service'='PHOTOGRAPHY' AND details->>'bookingId'=$2
            AND "cancelledAt" IS NULL"#,
        )
        .bind(business)
        .bind(booking)
        .execute(&mut *tx)
        .await?;
    }
    for s in &input.schedule {
        if s.start_at > now {
            check_service_slot(
                &mut tx,
                business,
                "PHOTOGRAPHY",
                Uuid::nil(),
                s.start_at,
                s.end_at,
            )
            .await?;
        }
    }
    let mut first = Value::Null;
    for (i, s) in input.schedule.iter().enumerate() {
        let previous = old.get(i);
        let entry = match previous {
            Some(row) => row_id(row)?,
            None if i == 0 => Uuid::parse_str(booking)?,
            None => Uuid::new_v4(),
        };
        let row:Value=sqlx::query_scalar(r#"INSERT INTO event_vendor_calendar(id,"businessId",title,"startAt","endAt",details)
            VALUES ($1,$2,$3,$4,$5,$6) ON CONFLICT (id) DO UPDATE SET title=EXCLUDED.title,
            "startAt"=EXCLUDED."startAt","endAt"=EXCLUDED."endAt",details=EXCLUDED.details,"cancelledAt"=NULL
            WHERE event_vendor_calendar."businessId"=EXCLUDED."businessId" RETURNING to_jsonb(event_vendor_calendar)"#)
            .bind(entry).bind(business).bind(&input.title).bind(s.start_at).bind(s.end_at).bind(&details)
            .fetch_one(&mut *tx).await?;
        calendar_history::record(
            &mut tx,
            entry,
            actor,
            if previous.is_some() {
                "UPDATED"
            } else {
                "CREATED"
            },
            previous,
            &row,
        )
        .await?;
        if i == 0 {
            first = row;
        }
    }
    if old.len() > input.schedule.len() {
        let mut removed = details.clone();
        removed["removedSession"] = json!(true);
        change(&mut tx, &old[input.schedule.len()..], actor, &removed, true).await?;
    }
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(first))
}

async fn change(
    conn: &mut PgConnection,
    rows: &[Value],
    actor: Uuid,
    details: &Value,
    cancel: bool,
) -> AppResult<Value> {
    let mut first = Value::Null;
    for previous in rows {
        let id = row_id(previous)?;
        let current: Value = sqlx::query_scalar(
            r#"UPDATE event_vendor_calendar e SET details=$2,
            "cancelledAt"=CASE WHEN $3 THEN NOW() ELSE "cancelledAt" END WHERE id=$1 RETURNING to_jsonb(e)"#,
        )
        .bind(id)
        .bind(details)
        .bind(cancel)
        .fetch_one(&mut *conn)
        .await?;
        calendar_history::record(
            conn,
            id,
            actor,
            if cancel { "CANCELLED" } else { "UPDATED" },
            Some(previous),
            &current,
        )
        .await?;
        if first.is_null() {
            first = current;
        }
    }
    Ok(first)
}

pub(super) async fn cancel_booking(
    conn: &mut PgConnection,
    business: Uuid,
    actor: Uuid,
    previous: &Value,
) -> AppResult<()> {
    require_studio(conn, business, actor).await?;
    let rows = sessions(conn, business, row_id(previous)?, false).await?;
    let mut details = previous["details"].clone();
    next_revision(&mut details, None)?;
    change(conn, &rows, actor, &details, true).await?;
    Ok(())
}

async fn action(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, id)): Path<(Uuid, Uuid)>,
    Json(input): Json<Action>,
) -> AppResult<Json<Value>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    access(&mut tx, business, actor).await?;
    let refund = input.action == "refund";
    let rows = sessions(&mut tx, business, id, refund).await?;
    let mut details = rows[0]["details"].clone();
    next_revision(&mut details, input.revision)?;
    let ended = row_time(&rows[rows.len() - 1]["endAt"])?;
    match input.action.as_str() {
        "confirm" if details["bookingState"] == "hold" => {
            details["bookingState"] = json!("confirmed");
            details["holdUntil"] = Value::Null;
        }
        _ if details["bookingState"] != "confirmed" => {
            return Err(AppError::Conflict("Confirm this booking first".into()))
        }
        "receipt" | "refund" => {
            if input.revision.is_none() {
                return Err(AppError::BadRequest(
                    "Please reload the booking before recording a payment".into(),
                ));
            }
            record_payment(
                &mut details,
                refund,
                input.amount.unwrap_or_default(),
                input.method.as_deref(),
                input.reference.as_deref(),
            )?;
        }
        "delivery" => {
            let phase = input.phase.as_deref().unwrap_or("pending");
            let due = input
                .due
                .as_deref()
                .filter(|v| !v.is_empty())
                .map(parse_day)
                .transpose()?;
            if !matches!(phase, "pending" | "editing" | "ready" | "delivered")
                || input
                    .note
                    .as_deref()
                    .is_some_and(|s| s.chars().count() > 500)
                || due.is_some_and(|v| {
                    v < (ended + Duration::minutes(330) - Duration::microseconds(1)).date_naive()
                })
            {
                return Err(AppError::BadRequest(
                    "Check the delivery status, date and notes".into(),
                ));
            }
            if phase != "pending" && ended > Utc::now() {
                return Err(AppError::Conflict(
                    "Wait until all sessions have ended before starting delivery".into(),
                ));
            }
            details["delivery"] =
                json!({"phase":phase,"due":due,"note":input.note,"updatedAt":Utc::now()});
        }
        "complete" => {
            if ended > Utc::now()
                || details["delivery"]["phase"] != "delivered"
                || details["total"].is_null()
                || details["paid"] != details["total"]
            {
                return Err(AppError::Conflict(
                    "Finish delivery and settle the agreed total first".into(),
                ));
            }
            details["bookingState"] = json!("completed");
            details["completedAt"] = json!(Utc::now());
        }
        _ => return Err(AppError::BadRequest("Invalid booking action".into())),
    }
    let first = change(&mut tx, &rows, actor, &details, false).await?;
    tx.commit().await?;
    service_plans::notify_calendar(&state, business);
    Ok(Json(first))
}
