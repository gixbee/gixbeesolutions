use axum::{
    extract::{Path, State},
    routing::{get, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;

mod jobs;
mod moderation;
pub(crate) use jobs::{cleanup_job_chats, lock_pair};

pub fn routes() -> Router<AppState> {
    Router::new()
        .merge(jobs::routes())
        .merge(moderation::routes())
        .route("/conversations", get(list_conversations))
        .route("/thread/{userId}", get(get_thread))
        .route("/", post(send_message))
        .layer(axum::middleware::map_response(no_store))
}

async fn no_store(mut response: axum::response::Response) -> axum::response::Response {
    use axum::http::{header::CACHE_CONTROL, HeaderValue};
    response
        .headers_mut()
        .insert(CACHE_CONTROL, HeaderValue::from_static("private, no-store"));
    response
}

// Admin and user identities are issued from different tables. Even staff
// entitled to review reports must go through the audited moderation routes.
fn participant_id(user: &AuthUser) -> AppResult<Uuid> {
    if user.role.as_deref() == Some("ADMIN") {
        return Err(AppError::Forbidden(
            "A participant account is required.".into(),
        ));
    }
    Ok(Uuid::parse_str(&user.user_id)?)
}

async fn list_conversations(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let uid = participant_id(&user)?;
    // Partition by both the peer and the accepted application. A generic
    // conversation never inherits a hiring thread's contact-sharing consent.
    let mut rows = sqlx::query_scalar::<_, Value>(
        r#"
        WITH threads AS (
          SELECT DISTINCT ON (u.id, m."jobChatId")
            u.id AS peer, m."jobChatId" AS chat, m."createdAt" AS sent,
            CASE WHEN c.candidate_id=$1 THEN c.employer_name ELSE u.name END AS name,
            c.position, c.delete_at, m.body,
            count(*) FILTER (WHERE m."recipientId"=$1 AND NOT m."isRead")
              OVER (PARTITION BY u.id, m."jobChatId") AS unread
          FROM messages m
          JOIN users u ON u.id=CASE WHEN m."senderId"=$1 THEN m."recipientId" ELSE m."senderId" END
          LEFT JOIN job_chats c ON c.id=m."jobChatId"
          WHERE (m."senderId"=$1 OR m."recipientId"=$1) AND NOT m."jobChatQuarantined"
            AND (m."jobChatId" IS NULL OR (c.delete_at>statement_timestamp()
                 AND m."createdAt" BETWEEN c.accepted_at AND statement_timestamp()
                 AND (m."senderId",m."recipientId") IN
                      ((c.employer_id,c.candidate_id),(c.candidate_id,c.employer_id))))
            AND (m."jobChatId" IS NOT NULL OR cardinality($2::text[])=0
                 OR user_chat_restriction($1,u.id,m."bookingId",$2) IS NULL)
          ORDER BY u.id, m."jobChatId", m."createdAt" DESC, m.id DESC
        )
        SELECT jsonb_build_object('userId',peer, 'name',name, 'phoneNumber',NULL,
                  'lastMessage',body,'lastAt',sent,'unread',unread,
                  'jobChatId',chat,'position',position,'deleteAt',delete_at,'serverTime',clock_timestamp())
        FROM threads
        WHERE chat IS NULL OR (delete_at>clock_timestamp() AND job_chat_accessible(chat))
        ORDER BY sent DESC
        "#,
    )
    .bind(uid)
    .bind(&user.blocked_scopes)
    .fetch_all(&state.db)
    .await?;
    for row in &mut rows {
        if !row["jobChatId"].is_null() {
            crate::hiring::redact_job(&mut row["name"]);
            crate::hiring::redact_job(&mut row["position"]);
        }
    }
    Ok(Json(rows))
}

async fn get_thread(
    State(state): State<AppState>,
    user: AuthUser,
    Path(other_id): Path<String>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = participant_id(&user)?;
    let oid = Uuid::parse_str(&other_id)?;
    sqlx::query(
        r#"UPDATE messages SET "isRead" = true WHERE "senderId" = $2 AND "recipientId" = $1 AND "isRead" = false
           AND "jobChatId" IS NULL AND NOT "jobChatQuarantined"
           AND (cardinality($3::text[])=0 OR user_chat_restriction($1,$2,"bookingId",$3) IS NULL)"#,
    )
    .bind(uid)
    .bind(oid)
    .bind(&user.blocked_scopes)
    .execute(&state.db)
    .await?;

    let rows = sqlx::query(
        r#"SELECT id, "senderId", "recipientId", body, "bookingId", "isRead", "createdAt"
           FROM messages
           WHERE (("senderId" = $1 AND "recipientId" = $2) OR ("senderId" = $2 AND "recipientId" = $1))
             AND "jobChatId" IS NULL AND NOT "jobChatQuarantined"
             AND (cardinality($3::text[])=0 OR user_chat_restriction($1,$2,"bookingId",$3) IS NULL)
           ORDER BY "createdAt""#,
    )
    .bind(uid)
    .bind(oid)
    .bind(&user.blocked_scopes)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(message_dto).collect()))
}

#[derive(Deserialize)]
struct SendBody {
    recipientId: String,
    body: String,
    bookingId: Option<String>,
    jobChatId: Option<Uuid>,
    #[serde(default)]
    sharePhoneConfirmed: bool,
}

async fn send_message(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<SendBody>,
) -> AppResult<Json<Value>> {
    let uid = participant_id(&user)?;
    let rid = Uuid::parse_str(&body.recipientId)?;
    let booking_id = body.bookingId.as_deref().map(Uuid::parse_str).transpose()?;
    let content = body.body.trim();
    if content.is_empty()
        || content.contains('\0')
        || uid == rid
        || (body.jobChatId.is_some() && booking_id.is_some())
    {
        return Err(AppError::BadRequest(
            "Choose one conversation and enter a message.".into(),
        ));
    }
    if let Some(chat) = body.jobChatId {
        jobs::check_text(content, body.sharePhoneConfirmed)?;
        return jobs::send(&state, uid, rid, chat, content).await;
    }
    if let Some(bid) = booking_id {
        let valid: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT FROM bookings WHERE id=$1 AND
            (("customerId"=$2 AND "operatorId"=$3) OR ("customerId"=$3 AND "operatorId"=$2)))"#,
        )
        .bind(bid)
        .bind(uid)
        .bind(rid)
        .fetch_one(&state.db)
        .await?;
        if !valid {
            return Err(AppError::Forbidden("Booking unavailable.".into()));
        }
    }
    if !user.blocked_scopes.is_empty() {
        let denied: Option<String> =
            sqlx::query_scalar("SELECT user_chat_restriction($1,$2,$3,$4)")
                .bind(uid)
                .bind(rid)
                .bind(booking_id)
                .bind(&user.blocked_scopes)
                .fetch_one(&state.db)
                .await?;
        if let Some(scope) = crate::access_control::SCOPES
            .iter()
            .find(|s| Some(**s) == denied.as_deref())
        {
            return Err(AppError::AccessRestricted(scope));
        }
    }
    let exists = sqlx::query_scalar::<_, i64>(r#"SELECT COUNT(*) FROM users WHERE id = $1"#)
        .bind(rid)
        .fetch_one(&state.db)
        .await?;
    if exists == 0 {
        return Err(AppError::NotFound("Recipient not found".into()));
    }
    let eligible = crate::events::photography_discussion::ELIGIBLE;
    let allowed: bool = sqlx::query_scalar(&format!(
        r#"SELECT
            (EXISTS(SELECT 1 FROM messages WHERE "jobChatId" IS NULL AND NOT "jobChatQuarantined"
                 AND (("senderId"=$1 AND "recipientId"=$2) OR ("senderId"=$2 AND "recipientId"=$1)))
              AND NOT EXISTS(SELECT FROM job_chats WHERE
                     (candidate_id=$1 AND employer_id=$2) OR (candidate_id=$2 AND employer_id=$1)))
            OR EXISTS(SELECT 1 FROM bookings WHERE ("customerId"=$1 AND "operatorId"=$2) OR ("customerId"=$2 AND "operatorId"=$1))
            OR EXISTS(
              SELECT 1 FROM event_plans p JOIN businesses b ON b.id=p."targetBusinessId"
              WHERE ((p."customerId"=$1 AND b."ownerId"=$2)
                     OR (p."customerId"=$2 AND b."ownerId"=$1)) AND ({eligible})
            )"#,
    ))
    .bind(uid)
    .bind(rid)
    .fetch_one(&state.db)
    .await?;
    if !allowed {
        return Err(AppError::Forbidden(
            "You can only message someone you already work with".into(),
        ));
    }

    let mut tx = state.db.begin().await?;
    jobs::lock_pair(&mut tx, uid, rid).await?;
    let row = sqlx::query(
        r#"INSERT INTO messages (id, "senderId", "recipientId", body, "bookingId", "isRead")
           SELECT $1, $2, $3, $4, $5, false WHERE NOT job_chat_blocked($2,$3)
           RETURNING *"#,
    )
    .bind(Uuid::new_v4())
    .bind(uid)
    .bind(rid)
    .bind(content)
    .bind(booking_id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::Forbidden("Messaging is blocked.".into()))?;
    tx.commit().await?;
    let dto = message_dto(&row);
    state
        .realtime
        .emit_to_user(&body.recipientId, "new_message", &dto)
        .await;

    Ok(Json(dto))
}

fn message_dto(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "body": row.get::<String, _>("body"),
        "bookingId": row.try_get::<Option<Uuid>, _>("bookingId").ok().flatten().map(|u| u.to_string()),
        "jobChatId": row.try_get::<Option<Uuid>, _>("jobChatId").ok().flatten(),
        "isRead": row.get::<bool, _>("isRead"),
        "createdAt": row.get::<chrono::DateTime<chrono::Utc>, _>("createdAt"),
        "senderId": row.get::<Uuid, _>("senderId").to_string(),
        "recipientId": row.get::<Uuid, _>("recipientId").to_string(),
    })
}
