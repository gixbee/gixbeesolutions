use super::{
    overlay_offline_days, require_catering_verification, AppError, AppResult, AppState, AuthUser,
    Json, Path, Row, State, Uuid, OFFERS_CATERING,
};
use serde_json::{json, Value};
use sqlx::PgConnection;

pub(crate) struct ScheduleAccess {
    /// The general calendar represents the venue only for a hall-only listing.
    /// Mixed listings have a vendor calendar and dedicated hall calendars.
    pub is_hall: bool,
    pub outside_bookings: bool,
}

pub(crate) async fn require_schedule_access(
    conn: &mut PgConnection,
    business: Uuid,
    actor: Uuid,
    lock: bool,
) -> AppResult<ScheduleAccess> {
    // Operator removal also locks the business. For writes, take this lock
    // before reading membership so revocation and calendar changes are ordered.
    let query = format!(
        r#"SELECT "ownerId",status::text AS status,{OFFERS_CATERING} AS catering,
                  {venue_calendar} AS hall,
                  (COALESCE("serviceType"::text IN ('PHOTOGRAPHY','CATERING'),false)
                    OR COALESCE("eventServices" ?| ARRAY['PHOTOGRAPHY','CATERING'],false)) AS outside
           FROM businesses b WHERE id=$1 AND type='SERVICE' {}"#,
        if lock { "FOR UPDATE" } else { "" },
        venue_calendar = super::venue_calendar_sql(),
    );
    let row = sqlx::query(&query)
        .bind(business)
        .fetch_optional(&mut *conn)
        .await?;
    let unavailable = || AppError::NotFound("Service schedule not found on your account".into());
    let row = row.ok_or_else(unavailable)?;
    let status = row.get::<String, _>("status");
    if row.get::<Uuid, _>("ownerId") != actor {
        let active: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM business_operators
               WHERE "businessId"=$1 AND "userId"=$2 AND status='ACTIVE'
               AND role IN ('OPERATOR','MANAGER','RECEPTIONIST'))"#,
        )
        .bind(business)
        .bind(actor)
        .fetch_one(&mut *conn)
        .await?;
        if !active || status != "VERIFIED" {
            return Err(unavailable());
        }
    }
    require_catering_verification(&status, row.get("catering"))?;
    Ok(ScheduleAccess {
        is_hall: row.get("hall"),
        outside_bookings: row.get("outside"),
    })
}

pub(super) async fn get(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let access = require_schedule_access(&mut tx, business, actor, true).await?;
    let bookings: Vec<Value> = sqlx::query_scalar(
        r#"SELECT jsonb_build_object(
              'title',p."eventType",'service',q."serviceType",'status',q.status::text,
              'guestCount',p."guestCount",'location',p.location,'hallName',slot.name,
              'startAt',COALESCE(slot."startAt",q."intervalStart",p."startTime"),
              'endAt',COALESCE(slot."endAt",q."intervalEnd",p."endTime"))
           FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
           LEFT JOIN LATERAL (
              SELECT h.name,r."startAt",r."endAt"
              FROM hall_reservations r JOIN business_halls h ON h.id=r."hallId"
              WHERE r."quoteId"=q.id AND r."businessId"=q."businessId"
              ORDER BY (r.status='CONFIRMED') DESC,r."createdAt" DESC LIMIT 1
           ) slot ON q."serviceType"='HALL'
           WHERE q."businessId"=$1 AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')
             AND p."cancelledAt" IS NULL
           ORDER BY (COALESCE(slot."endAt",q."intervalEnd",p."endTime")>NOW()) DESC,
                    COALESCE(slot."startAt",q."intervalStart",p."startTime") DESC LIMIT 100"#,
    )
    .bind(business)
    .fetch_all(&mut *tx)
    .await?;
    let releasable_days: Vec<String> = sqlx::query_scalar(
        r#"SELECT DISTINCT to_char("startAt" AT TIME ZONE 'Asia/Kolkata','YYYY-MM-DD')
           FROM (
             SELECT "startAt","endAt" FROM hall_calendar_blocks
               WHERE $2 AND "businessId"=$1 AND "hallId" IS NULL AND "releasedAt" IS NULL
             UNION ALL
             SELECT "startAt","endAt" FROM event_vendor_calendar
               WHERE NOT $2 AND "businessId"=$1 AND "cancelledAt" IS NULL AND title='Unavailable'
           ) blocks
           WHERE ("startAt" AT TIME ZONE 'Asia/Kolkata')::time='00:00'
             AND "endAt"="startAt"+INTERVAL '24 hours'"#,
    )
    .bind(business)
    .bind(access.is_hall)
    .fetch_all(&mut *tx)
    .await?;
    let mut result = json!({
        "id": business,
        "outsideBookings": access.outside_bookings,
        "bookings": bookings,
        "releasableDays": releasable_days,
    });
    overlay_offline_days(&mut *tx, std::slice::from_mut(&mut result)).await?;
    tx.commit().await?;
    Ok(Json(result))
}
