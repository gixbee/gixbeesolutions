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

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/conversations", get(list_conversations))
        .route("/thread/{userId}", get(get_thread))
        .route("/", post(send_message))
}

async fn list_conversations(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(
        r#"
        SELECT DISTINCT ON (partner_id)
            partner_id,
            partner_name,
            partner_phone,
            body,
            "createdAt",
            unread
        FROM (
            SELECT
                CASE WHEN m."senderId" = $1 THEN m."recipientId" ELSE m."senderId" END AS partner_id,
                u.name AS partner_name,
                u."phoneNumber" AS partner_phone,
                m.body,
                m."createdAt",
                (m."recipientId" = $1 AND NOT m."isRead")::int AS unread
            FROM messages m
            JOIN users u ON u.id = CASE WHEN m."senderId" = $1 THEN m."recipientId" ELSE m."senderId" END
            WHERE (m."senderId" = $1 OR m."recipientId" = $1)
              AND (cardinality($2::text[])=0 OR user_chat_restriction($1,u.id,m."bookingId",$2) IS NULL)
        ) sub
        ORDER BY partner_id, "createdAt" DESC
        "#,
    )
    .bind(uid)
    .bind(&user.blocked_scopes)
    .fetch_all(&state.db)
    .await?;

    let mut out = Vec::with_capacity(rows.len());
    for r in &rows {
        let partner = r.get::<Uuid, _>("partner_id");
        let shared = contact_shared(&state, uid, partner, &user.blocked_scopes).await;
        out.push(json!({
            "userId": partner.to_string(),
            "name": r.get::<Option<String>, _>("partner_name"),
            "phoneNumber": phone_if_shared(r.get::<Option<String>, _>("partner_phone"), shared),
            "lastMessage": r.get::<String, _>("body"),
            "lastAt": r.try_get::<chrono::DateTime<chrono::Utc>, _>("createdAt").ok(),
            "unread": r.get::<i32, _>("unread"),
        }));
    }
    Ok(Json(out))
}

fn phone_if_shared(phone: Option<String>, unlocked: bool) -> Option<String> {
    if unlocked {
        phone.filter(|value| !value.is_empty())
    } else {
        None
    }
}

async fn contact_shared(state: &AppState, left: Uuid, right: Uuid, denied: &[String]) -> bool {
    let employers = crate::hiring::ELIGIBLE_EMPLOYERS;
    sqlx::query_scalar(&format!(
        r#"SELECT EXISTS(
            SELECT 1 FROM hiring_interests hi
            JOIN hiring_requests hr ON hr.id = hi."requestId"
            JOIN {employers} b ON b.id=hr."businessId" AND b."ownerId"=hr."employerId"
            WHERE (
              (hi."candidateId" = $1 AND hr."employerId" = $2 AND NOT ('find_job'=ANY($3::text[])))
              OR (hi."candidateId" = $2 AND hr."employerId" = $1 AND NOT ('hire_service'=ANY($3::text[])))
            )
            AND hi.response='INTERESTED' AND hi.progress->>'stage' IS DISTINCT FROM 'WITHDRAWN'
            AND (hi.progress->>'sharedWith' IS NULL OR hi.progress->>'sharedWith'=hr."employerId"::text)
            AND hi.progress->'contactShared'='true'::jsonb
        )"#
    ))
    .bind(left)
    .bind(right)
    .bind(denied)
    .fetch_one(&state.db)
    .await
    .unwrap_or(false)
}

async fn get_thread(
    State(state): State<AppState>,
    user: AuthUser,
    Path(other_id): Path<String>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let oid = Uuid::parse_str(&other_id)?;
    sqlx::query(
        r#"UPDATE messages SET "isRead" = true WHERE "senderId" = $2 AND "recipientId" = $1 AND "isRead" = false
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
}

async fn send_message(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<SendBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rid = Uuid::parse_str(&body.recipientId)?;
    let booking_id = body.bookingId.as_deref().map(Uuid::parse_str).transpose()?;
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
    let employers = crate::hiring::ELIGIBLE_EMPLOYERS;
    let allowed: bool = sqlx::query_scalar(&format!(
        r#"SELECT
            EXISTS(SELECT 1 FROM messages WHERE ("senderId"=$1 AND "recipientId"=$2) OR ("senderId"=$2 AND "recipientId"=$1))
            OR EXISTS(SELECT 1 FROM bookings WHERE ("customerId"=$1 AND "operatorId"=$2) OR ("customerId"=$2 AND "operatorId"=$1))
            OR EXISTS(
              SELECT 1 FROM hiring_interests hi
              JOIN hiring_requests hr ON hr.id = hi."requestId"
              JOIN {employers} b ON b.id=hr."businessId" AND b."ownerId"=hr."employerId"
              WHERE hi.response::text = 'INTERESTED' AND hi.decision::text <> 'REJECTED'
                AND hi.progress->>'stage' IS DISTINCT FROM 'WITHDRAWN'
                AND (hi.progress->>'sharedWith' IS NULL OR hi.progress->>'sharedWith'=hr."employerId"::text)
                AND ((hi."candidateId"=$1 AND hr."employerId"=$2) OR (hi."candidateId"=$2 AND hr."employerId"=$1))
            )
            OR EXISTS(
              SELECT 1 FROM job_applications a
              JOIN job_posts j ON j.id = a."jobPostId"
              JOIN {employers} b ON b.id=j."businessId" AND b."ownerId"=j."employerId"
              WHERE a.status::text <> 'WITHDRAWN'
                AND a."sharedWith"=j."employerId"
                AND job_application_expiry(a."createdAt") > NOW()
                AND ((a."applicantId"=$1 AND j."employerId"=$2) OR (a."applicantId"=$2 AND j."employerId"=$1))
            )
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

    let id = Uuid::new_v4();
    let content = body.body.trim();
    sqlx::query(
        r#"INSERT INTO messages (id, "senderId", "recipientId", body, "bookingId", "isRead") VALUES ($1, $2, $3, $4, $5, false)"#,
    )
    .bind(id)
    .bind(uid)
    .bind(rid)
    .bind(content)
    .bind(booking_id)
    .execute(&state.db)
    .await?;

    let dto = message_dto(
        &sqlx::query(
            r#"SELECT id, "senderId", "recipientId", body, "bookingId", "isRead", "createdAt" FROM messages WHERE id = $1"#,
        )
        .bind(id)
        .fetch_one(&state.db)
        .await?,
    );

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
        "isRead": row.get::<bool, _>("isRead"),
        "createdAt": row.get::<chrono::DateTime<chrono::Utc>, _>("createdAt"),
        "senderId": row.get::<Uuid, _>("senderId").to_string(),
        "recipientId": row.get::<Uuid, _>("recipientId").to_string(),
    })
}

#[cfg(test)]
mod tests {
    #[test]
    fn phone_stays_hidden_until_contact_is_shared() {
        assert!(super::phone_if_shared(Some("999".into()), false).is_none());
        assert_eq!(
            super::phone_if_shared(Some("999".into()), true).as_deref(),
            Some("999")
        );
    }
}
