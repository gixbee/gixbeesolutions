//! Private booking details live separately from public availability. The same
//! calendar block is kept for the lifetime of the booking, including edits.
use super::*;
use sqlx::PgConnection;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Filter {
    hall_id: Option<Uuid>,
}

pub(super) async fn activity(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Query(filter): Query<Filter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    require_perm(&state.db, business, filter.hall_id, uid, Perm::Owner).await?;
    let rows = sqlx::query_scalar(
        r#"SELECT jsonb_build_object(
        'hallId',a."hallId",'entityType',a."entityType",'entityId',a."entityId",
        'action',a.action,'actorName',u.name,'createdAt',a."createdAt")
        FROM hall_audit_log a JOIN users u ON u.id=a."actorUserId"
        WHERE a."businessId"=$1 AND ($2::uuid IS NULL OR a."hallId"=$2)
        ORDER BY a."createdAt" DESC, a.id DESC LIMIT 50"#,
    )
    .bind(business)
    .bind(filter.hall_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows))
}

const READ: &str = r#"SELECT o.details || jsonb_build_object(
    'id',c.id,'hallId',c."hallId",'hallName',h.name,'startTime',c."startAt",'endTime',c."endAt",
    'status',CASE WHEN c."releasedAt" IS NULL THEN 'CONFIRMED' ELSE 'CANCELLED' END,
    'updatedAt',o."updatedAt",'cancelReason',o."cancelReason",'cancelledAt',c."releasedAt")
    FROM hall_offline_bookings o JOIN hall_calendar_blocks c ON c.id=o.id
    JOIN business_halls h ON h.id=c."hallId" AND h."businessId"=c."businessId"
    WHERE c."businessId"=$1 AND ($2::uuid IS NULL OR c."hallId"=$2)"#;

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Query(filter): Query<Filter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let perm = if filter.hall_id.is_none() {
        Perm::Owner
    } else {
        Perm::HallCalendar
    };
    require_perm(&mut *tx, business, filter.hall_id, uid, perm).await?;
    service_plans::require_calendar(&mut tx, business, true).await?;
    let rows = sqlx::query_scalar(&format!("{READ} ORDER BY c.\"startAt\" DESC,c.id"))
        .bind(business)
        .bind(filter.hall_id)
        .fetch_all(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(Json(rows))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Booking {
    date: NaiveDate,
    slot_id: String,
    name: Option<String>,
    phone: Option<String>,
    event: Option<String>,
    guests: Option<i64>,
    ac: Option<bool>,
    amount: Option<i64>,
    advance: Option<i64>,
    notes: Option<String>,
    updated_at: Option<DateTime<Utc>>,
}

fn clean(raw: &Option<String>, limit: usize) -> AppResult<Option<&str>> {
    let text = raw.as_deref().map(str::trim).filter(|s| !s.is_empty());
    if text.is_some_and(|s| s.chars().count() > limit) {
        return Err(AppError::BadRequest(format!(
            "Use at most {limit} characters"
        )));
    }
    Ok(text)
}

impl Booking {
    fn details(&self, package: &Value, outdoor: bool, label: &Value) -> AppResult<Value> {
        let phone = clean(&self.phone, 18)?;
        if phone.is_some_and(|s| {
            let rest = s.strip_prefix('+').unwrap_or(s);
            !rest
                .chars()
                .all(|c| c.is_ascii_digit() || " ()-".contains(c))
                || !(7..=15).contains(&rest.chars().filter(char::is_ascii_digit).count())
        }) {
            return Err(AppError::BadRequest("Enter a valid phone number".into()));
        }
        if self
            .guests
            .is_some_and(|n| n < 1 || n > package["capacity"]["seat"].as_i64().unwrap_or(0))
        {
            return Err(AppError::BadRequest(
                "Check guest count against seating capacity".into(),
            ));
        }
        if self.ac == Some(true)
            && (outdoor
                || !package["facilities"]
                    .as_array()
                    .is_some_and(|items| items.iter().any(|v| v == "AC")))
        {
            return Err(AppError::BadRequest(
                "AC is unavailable in this hall".into(),
            ));
        }
        if [self.amount, self.advance]
            .into_iter()
            .flatten()
            .any(|n| !(0..=100_000_000).contains(&n))
            || self
                .amount
                .zip(self.advance)
                .is_some_and(|(total, paid)| paid > total)
        {
            return Err(AppError::BadRequest(
                "Check the agreed rent and advance received".into(),
            ));
        }
        Ok(
            json!({"date":self.date,"slotId":self.slot_id,"slotLabel":label,
            "name":clean(&self.name,100)?,"phone":phone,"event":clean(&self.event,100)?,
            "guests":self.guests,"ac":self.ac,"amount":self.amount,"advance":self.advance,
            "notes":clean(&self.notes,600)?}),
        )
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Cancellation {
    reason: String,
    updated_at: DateTime<Utc>,
}

pub(super) async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, hall)): Path<(Uuid, Uuid)>,
    Json(data): Json<Booking>,
) -> AppResult<Json<Value>> {
    save(&state, user, business, hall, None, Change::Book(data)).await
}
pub(super) async fn update(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, hall, id)): Path<(Uuid, Uuid, Uuid)>,
    Json(data): Json<Booking>,
) -> AppResult<Json<Value>> {
    save(&state, user, business, hall, Some(id), Change::Book(data)).await
}
pub(super) async fn cancel(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, hall, id)): Path<(Uuid, Uuid, Uuid)>,
    Json(data): Json<Cancellation>,
) -> AppResult<Json<Value>> {
    if data.reason.trim().is_empty() || data.reason.chars().count() > 500 {
        return Err(AppError::BadRequest(
            "Enter a cancellation reason within 500 characters".into(),
        ));
    }
    save(&state, user, business, hall, Some(id), Change::Cancel(data)).await
}

async fn lock_existing(
    conn: &mut PgConnection,
    business: Uuid,
    hall: Uuid,
    id: Uuid,
    version: Option<DateTime<Utc>>,
) -> AppResult<Value> {
    let row=sqlx::query(r#"SELECT o.details, o."updatedAt", c."releasedAt" IS NULL
        AND (c."startAt" AT TIME ZONE 'Asia/Kolkata')::date >= (NOW() AT TIME ZONE 'Asia/Kolkata')::date AS editable
        FROM hall_offline_bookings o JOIN hall_calendar_blocks c ON c.id=o.id
        WHERE c."businessId"=$1 AND c."hallId"=$2 AND c.id=$3 FOR UPDATE"#)
        .bind(business).bind(hall).bind(id).fetch_optional(conn).await?
        .ok_or_else(|| AppError::NotFound("Offline booking not found".into()))?;
    if !row.get::<bool, _>("editable") || version != Some(row.get("updatedAt")) {
        return Err(AppError::Conflict(
            "This booking changed or is closed. Refresh bookings.".into(),
        ));
    }
    Ok(row.get("details"))
}

enum Change {
    Book(Booking),
    Cancel(Cancellation),
}

async fn save(
    state: &AppState,
    user: AuthUser,
    business: Uuid,
    hall: Uuid,
    existing: Option<Uuid>,
    change: Change,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    require_perm(&mut *tx, business, Some(hall), uid, Perm::HallCalendar).await?;
    acquire_hall_scope_locks(&mut tx, business, Some(&[hall])).await?;
    require_perm(&mut *tx, business, Some(hall), uid, Perm::HallCalendar).await?;
    service_plans::require_calendar(&mut tx, business, true).await?;
    let version = match &change {
        Change::Book(form) => form.updated_at,
        Change::Cancel(c) => Some(c.updated_at),
    };
    let old = if let Some(id) = existing {
        Some(lock_existing(&mut tx, business, hall, id, version).await?)
    } else {
        None
    };
    let id = existing.unwrap_or_else(Uuid::new_v4);
    let action = match change {
        Change::Cancel(c) => {
            sqlx::query(r#"UPDATE hall_calendar_blocks SET "releasedAt"=NOW(), "releasedBy"=$2 WHERE id=$1"#)
                .bind(id).bind(uid).execute(&mut *tx).await?;
            sqlx::query(r#"UPDATE hall_offline_bookings SET "cancelReason"=$2, "updatedAt"=clock_timestamp() WHERE id=$1"#)
                .bind(id).bind(c.reason.trim()).execute(&mut *tx).await?;
            "cancel"
        }
        Change::Book(form) => {
            let (pkg,outdoor):(Value,bool)=sqlx::query_as(r#"SELECT p.package,h."spaceType"='outdoor'
                FROM business_halls h JOIN business_hall_package_revisions p ON p.id=h."packageRevisionId"
                WHERE h.id=$1 AND h."packageSaved" AND h."archivedAt" IS NULL"#)
                .bind(hall).fetch_optional(&mut *tx).await?.ok_or_else(||
                AppError::Conflict("Complete the hall package first".into()))?;
            let moved = old.as_ref().is_none_or(|prev| {
                prev["date"] != json!(form.date) || prev["slotId"] != form.slot_id
            });
            let label = if moved {
                let offer = pkg["slotOffers"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|o| o["id"] == form.slot_id)
                    .ok_or_else(|| AppError::BadRequest("Choose an offered slot".into()))?;
                let slot = customer::slot_interval(offer, form.date)
                    .filter(|i| i.end > Utc::now())
                    .ok_or_else(|| {
                        AppError::Conflict("This slot is unavailable or has ended".into())
                    })?;
                if existing.is_some() {
                    // Ignore only this booking while checking overlap. A conflict
                    // rolls the transaction back, preserving the original block.
                    sqlx::query(r#"UPDATE hall_calendar_blocks SET "releasedAt"=NOW(),"releasedBy"=$2 WHERE id=$1"#)
                        .bind(id).bind(uid).execute(&mut *tx).await?;
                }
                availability_check(&mut tx, business, Some(hall), slot, None).await?;
                if existing.is_some() {
                    sqlx::query(r#"UPDATE hall_calendar_blocks SET "startAt"=$2,"endAt"=$3,"releasedAt"=NULL,"releasedBy"=NULL WHERE id=$1"#)
                        .bind(id).bind(slot.start).bind(slot.end).execute(&mut *tx).await?;
                } else {
                    sqlx::query(r#"INSERT INTO hall_calendar_blocks(id,"businessId","hallId","startAt","endAt",reason,"createdBy")
                        VALUES($1,$2,$3,$4,$5,'offline',$6)"#)
                        .bind(id).bind(business).bind(hall).bind(slot.start).bind(slot.end).bind(uid)
                        .execute(&mut *tx).await?;
                }
                offer["label"].clone()
            } else {
                old.as_ref()
                    .and_then(|x| x.get("slotLabel"))
                    .cloned()
                    .unwrap_or_default()
            };
            let details = form.details(&pkg, outdoor, &label)?;
            sqlx::query(r#"INSERT INTO hall_offline_bookings(id,details) VALUES($1,$2)
                ON CONFLICT(id) DO UPDATE SET details=EXCLUDED.details,"updatedAt"=clock_timestamp()"#)
                .bind(id).bind(details).execute(&mut *tx).await?;
            if existing.is_none() {
                "create"
            } else if moved {
                "reschedule"
            } else {
                "update"
            }
        }
    };
    let result = sqlx::query_scalar::<_, Value>(&format!("{READ} AND c.id=$3"))
        .bind(business)
        .bind(hall)
        .bind(id)
        .fetch_one(&mut *tx)
        .await?;
    write_audit(
        &mut tx,
        business,
        Some(hall),
        "offline_booking",
        &id.to_string(),
        action,
        uid,
        json!({"date":result["date"],"slotId":result["slotId"]}),
    )
    .await?;
    bump_hall_caches(&mut tx, business, Some(hall)).await?;
    tx.commit().await?;
    service_plans::notify_calendar(state, business);
    Ok(Json(result))
}
