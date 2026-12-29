use super::operators::{schedule_permissions, Permission};
use super::{
    overlay_offline_days, require_service_verification, AppError, AppResult, AppState, AuthUser,
    Json, Path, Row, State, Uuid, OFFERS_CATERING, OFFERS_DECORATION_OR_MAKEUP, OFFERS_HALL,
};
use serde_json::{json, Value};
use sqlx::PgConnection;

pub(crate) struct ScheduleAccess {
    /// The general calendar represents the venue only for a hall-only listing.
    /// Mixed listings have a vendor calendar and dedicated hall calendars.
    pub is_hall: bool,
    pub outside_bookings: bool,
    can_manage: bool,
}

pub(crate) async fn require_schedule_access(
    conn: &mut PgConnection,
    business: Uuid,
    actor: Uuid,
    lock: bool,
) -> AppResult<ScheduleAccess> {
    schedule_access(conn, business, actor, lock, Permission::ManageSchedule).await
}

async fn schedule_access(
    conn: &mut PgConnection,
    business: Uuid,
    actor: Uuid,
    lock: bool,
    required: Permission,
) -> AppResult<ScheduleAccess> {
    // Operator removal also locks the business. For writes, take this lock
    // before reading membership so revocation and calendar changes are ordered.
    let query = format!(
        r#"SELECT "ownerId",status::text AS status,{OFFERS_CATERING} AS catering,
                  {OFFERS_HALL} AS offers_hall, {OFFERS_DECORATION_OR_MAKEUP} AS decor_or_makeup,
                  {venue_calendar} AS hall,
                  (COALESCE("serviceType"::text IN ('PHOTOGRAPHY','CATERING','DECORATION','MAKEUP'),false)
                    OR COALESCE("eventServices" ?| ARRAY['PHOTOGRAPHY','CATERING','DECORATION','MAKEUP'],false)) AS outside
           FROM businesses b WHERE id=$1 AND type='SERVICE' AND "deletedAt" IS NULL {}"#,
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
    let can_manage = if row.get::<Uuid, _>("ownerId") == actor {
        true
    } else {
        let granted = schedule_permissions(conn, business, actor).await?;
        if status != "VERIFIED" || !granted.contains(&required) {
            return Err(unavailable());
        }
        granted.contains(&Permission::ManageSchedule)
    };
    require_service_verification(
        &status,
        row.get("catering"),
        row.get("offers_hall"),
        row.get("decor_or_makeup"),
    )?;
    Ok(ScheduleAccess {
        is_hall: row.get("hall"),
        outside_bookings: can_manage && row.get("outside"),
        can_manage,
    })
}

pub(super) async fn get(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let access = schedule_access(&mut tx, business, actor, true, Permission::ViewSchedule).await?;
    super::service_plans::require_calendar(&mut tx, business, false).await?;
    let bookings: Vec<Value> = sqlx::query_scalar(&format!(
        r#"SELECT jsonb_build_object(
              'title',p."eventType",'service',q."serviceType",'status',q.status::text,
              'guestCount',p."guestCount",'location',p.location,'hallName',slot.name,
              'startAt',COALESCE(slot."startAt",q."intervalStart",p."startTime"),
              'endAt',COALESCE(slot."endAt",q."intervalEnd",p."endTime"))
           FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
           JOIN businesses b ON b.id=q."businessId"
           LEFT JOIN LATERAL (
              SELECT h.name,r."startAt",r."endAt"
              FROM hall_reservations r JOIN business_halls h ON h.id=r."hallId"
              WHERE r."quoteId"=q.id AND r."businessId"=q."businessId"
              ORDER BY (r.status='CONFIRMED') DESC,r."createdAt" DESC LIMIT 1
           ) slot ON q."serviceType"='HALL'
           WHERE q."businessId"=$1 AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED')
             AND p."cancelledAt" IS NULL AND {}
           ORDER BY (COALESCE(slot."endAt",q."intervalEnd",p."endTime")>NOW()) DESC,
                    COALESCE(slot."startAt",q."intervalStart",p."startTime") DESC LIMIT 100"#,
        crate::events::vendor_quote_visible_sql(),
    ))
    .bind(business)
    .fetch_all(&mut *tx)
    .await?;
    let releasable_days: Vec<String> = if access.can_manage {
        sqlx::query_scalar(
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
        .await?
    } else {
        Vec::new()
    };
    let mut result = json!({
        "id": business,
        "canManageSchedule": access.can_manage,
        "outsideBookings": access.outside_bookings,
        "bookings": bookings,
        "releasableDays": releasable_days,
    });
    overlay_offline_days(&mut *tx, std::slice::from_mut(&mut result)).await?;
    tx.commit().await?;
    Ok(Json(result))
}
