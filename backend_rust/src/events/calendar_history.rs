use super::{
    calendar::require_outside_access, AppError, AppResult, AppState, AuthUser, Json, Path, State,
    Uuid,
};
use serde_json::{json, Value};
use sqlx::PgConnection;

pub(super) async fn record(
    conn: &mut PgConnection,
    entry: Uuid,
    actor: Uuid,
    action: &str,
    previous: Option<&Value>,
    current: &Value,
) -> AppResult<()> {
    let snapshot = |row: &Value| {
        json!({
            "title": row["title"],
            "startAt": row["startAt"],
            "endAt": row["endAt"],
            "details": row["details"],
            "cancelledAt": row["cancelledAt"],
        })
    };
    sqlx::query(
        r#"INSERT INTO event_vendor_calendar_history ("entryId","actorId",action,"actorName",previous,current)
           VALUES ($1,$2,$3,(SELECT NULLIF(btrim(name),'') FROM users WHERE id=$2),$4,$5)"#,
    ).bind(entry).bind(actor).bind(action).bind(previous.map(snapshot)).bind(snapshot(current))
        .execute(conn).await?;
    Ok(())
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, entry)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let mut conn = state.db.acquire().await?;
    let actor = Uuid::parse_str(&user.user_id)?;
    require_outside_access(&mut conn, business, actor, false).await?;
    let data: Option<Value> = sqlx::query_scalar(
        r#"SELECT COALESCE((
             SELECT jsonb_agg(jsonb_build_object('action',h.action,'actorName',h."actorName",
                      'createdAt',h."createdAt",'previous',h.previous,'current',h.current) ORDER BY h.id DESC)
             FROM event_vendor_calendar_history h WHERE h."entryId"=e.id
           ), '[]'::jsonb)
           FROM event_vendor_calendar e WHERE e."businessId"=$1 AND e.id=$2 AND e.title<>'Unavailable'
           AND (e.details->>'service' IS DISTINCT FROM 'PHOTOGRAPHY'
                OR EXISTS (SELECT FROM businesses WHERE id=$1 AND "ownerId"=$3))"#,
    ).bind(business).bind(entry).bind(actor).fetch_optional(&mut *conn).await?;
    let value = data.ok_or_else(|| AppError::NotFound("Outside booking not found".into()))?;
    Ok(Json(value))
}
