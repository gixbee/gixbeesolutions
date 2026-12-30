use super::{message_dto, participant_id, AppError, AppResult, AppState, AuthUser};
use axum::{
    extract::{Path, State},
    routing::{delete, get, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/blocks", get(list_blocks))
        .route("/blocks/{peer}", delete(unblock))
        .route("/jobs/{chat}", get(thread))
        .route("/jobs/{chat}/delivered", post(delivered))
        .route("/jobs/{chat}/report", post(report))
        .route("/jobs/{chat}/block", post(set_block))
}

fn unavailable() -> AppError {
    AppError::NotFound("This job chat is unavailable or has expired.".into())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Delivery {
    message_id: Uuid,
}

// The recipient can acknowledge a single socket delivery. Only opening the
// thread reads all visible incoming messages. Never downgrade a read receipt
// when an acknowledgement from another device arrives late.
async fn record_receipt(
    tx: &mut Transaction<'_, Postgres>,
    chat: Uuid,
    uid: Uuid,
    delivered: Option<Uuid>,
) -> AppResult<Option<Uuid>> {
    let (visible, changed) = sqlx::query_as::<_, (bool, Option<Uuid>)>(
        r#"WITH incoming AS (
            SELECT m.id FROM messages m JOIN job_chats c ON c.id=m."jobChatId"
            WHERE c.id=$1 AND m."recipientId"=$2 AND NOT m."jobChatQuarantined"
              AND CASE WHEN $3::uuid IS NULL THEN NOT m."isRead" ELSE m.id=$3 END
              AND m."createdAt" BETWEEN c.accepted_at AND statement_timestamp()
              AND m."senderId"=CASE WHEN c.candidate_id=$2 THEN c.employer_id ELSE c.candidate_id END
              AND $2 IN (c.candidate_id,c.employer_id) AND job_chat_accessible(c.id)
              AND NOT job_chat_blocked(c.employer_id,c.candidate_id)
        ), changed AS (
            UPDATE messages m SET "jobChatDelivered"=true, "isRead"=($3 IS NULL)
            FROM incoming i WHERE m.id=i.id AND NOT m."isRead"
              AND ($3 IS NULL OR NOT m."jobChatDelivered")
            RETURNING m."senderId"
        )
        SELECT EXISTS(SELECT FROM incoming), (SELECT "senderId" FROM changed LIMIT 1)"#,
    )
    .bind(chat)
    .bind(uid)
    .bind(delivered)
    .fetch_one(&mut **tx)
    .await?;
    if delivered.is_some() && !visible {
        return Err(unavailable());
    }
    Ok(changed)
}

async fn notify_receipt(state: &AppState, chat: Uuid, uid: Uuid, changed: Option<Uuid>) {
    // No event for duplicate acknowledgements or a refresh of an already-read
    // thread. The sender fetches the authoritative state after commit.
    if let Some(peer) = changed {
        state
            .realtime
            .emit_to_user(
                &peer.to_string(),
                "job_chat_receipt",
                &json!({"jobChatId":chat,"senderId":uid}),
            )
            .await;
    }
}

async fn delivered(
    State(state): State<AppState>,
    user: AuthUser,
    Path(chat): Path<Uuid>,
    Json(body): Json<Delivery>,
) -> AppResult<Json<Value>> {
    let uid = participant_id(&user)?;
    let mut tx = state.db.begin().await?;
    let changed = record_receipt(&mut tx, chat, uid, Some(body.message_id)).await?;
    tx.commit().await?;
    notify_receipt(&state, chat, uid, changed).await;
    Ok(Json(json!({"updated":changed.is_some()})))
}

async fn thread(
    State(state): State<AppState>,
    user: AuthUser,
    Path(chat): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let uid = participant_id(&user)?;
    let mut tx = state.db.begin().await?;
    let changed = record_receipt(&mut tx, chat, uid, None).await?;

    // job_chat_link joins the current verified direct employer. An
    // unverified account cannot produce a thread or a verification badge.
    let mut result = sqlx::query_scalar::<_,Value>(r#"
        WITH snapshot AS MATERIALIZED (
        SELECT c.delete_at, jsonb_build_object(
            'jobChatId',c.id,'candidateId',c.candidate_id,'employerId',c.employer_id,
            'candidateName',u.name,'candidatePhotoUrl',COALESCE(NULLIF(u."profileImageUrl",''),t."photoUrl"),
            'employerName',c.employer_name,'position',c.position,'verifiedEmployer',true,
            'acceptedAt',c.accepted_at,'deleteAt',c.delete_at,'serverTime',clock_timestamp(),
            'blocked',job_chat_blocked(c.candidate_id,c.employer_id),
            'blockedByMe',EXISTS(SELECT FROM job_chat_blocks WHERE blocker_id=$2 AND
                blocked_id=CASE WHEN $2=c.candidate_id THEN c.employer_id ELSE c.candidate_id END),
            'canSend',link.sendable AND NOT job_chat_blocked(c.candidate_id,c.employer_id),
            'messages',COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id',m.id,'jobChatId',c.id,'senderId',m."senderId",'recipientId',m."recipientId",
                    'body',m.body,'isRead',m."isRead",'isDelivered',m."jobChatDelivered" OR m."isRead",
                    'createdAt',m."createdAt")
                    ORDER BY m."createdAt",m.id)
                FROM messages m WHERE m."jobChatId"=c.id AND NOT m."jobChatQuarantined"
                  AND m."createdAt" BETWEEN c.accepted_at AND statement_timestamp()
                  AND (m."senderId",m."recipientId") IN
                      ((c.employer_id,c.candidate_id),(c.candidate_id,c.employer_id))
            ),'[]'::jsonb)) AS payload
        FROM job_chats c JOIN LATERAL job_chat_link(c.id) link ON true
        LEFT JOIN users u ON u.id=c.candidate_id AND c.employer_id=$2
        LEFT JOIN talent_profiles t ON t."userId"=u.id
        WHERE c.id=$1 AND $2 IN (c.candidate_id,c.employer_id) AND c.delete_at>clock_timestamp()
        )
        SELECT payload FROM snapshot WHERE delete_at>clock_timestamp()
        "#).bind(chat).bind(uid).fetch_optional(&mut *tx).await?.ok_or_else(unavailable)?;
    tx.commit().await?;
    notify_receipt(&state, chat, uid, changed).await;
    crate::hiring::redact_job(&mut result["candidateName"]);
    crate::hiring::redact_job(&mut result["employerName"]);
    crate::hiring::redact_job(&mut result["position"]);
    Ok(Json(result))
}

pub(super) fn check_text(text: &str, confirmed: bool) -> AppResult<()> {
    if text.is_empty() || text.chars().count() > 4000 {
        return Err(AppError::BadRequest(
            "Enter a message of up to 4,000 characters.".into(),
        ));
    }
    if !confirmed && text.bytes().filter(u8::is_ascii_digit).count() >= 10 {
        return Err(AppError::BadRequest(
            "Confirm before sharing a possible phone number.".into(),
        ));
    }
    Ok(())
}

// Serialize block/unblock with sends, even across jobs, booking channels and
// multiple API replicas. The next statement reads the committed block state.
pub(crate) async fn lock_pair(
    tx: &mut Transaction<'_, Postgres>,
    a: Uuid,
    b: Uuid,
) -> AppResult<()> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::text,0))")
        .bind(format!("dm:{}:{}", a.min(b), a.max(b)))
        .execute(&mut **tx)
        .await?;
    Ok(())
}

pub(super) async fn send(
    state: &AppState,
    uid: Uuid,
    peer: Uuid,
    chat: Uuid,
    text: &str,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    lock_pair(&mut tx, uid, peer).await?;
    sqlx::query_scalar::<_, Uuid>(
        "SELECT id FROM job_chats WHERE id=$1
        AND ((candidate_id=$2 AND employer_id=$3) OR (candidate_id=$3 AND employer_id=$2))
        FOR UPDATE",
    )
    .bind(chat)
    .bind(uid)
    .bind(peer)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(unavailable)?;
    let id = Uuid::new_v4();
    let row = sqlx::query(
        r#"INSERT INTO messages
             (id,"senderId","recipientId","jobChatId",body,"isRead","createdAt")
        SELECT $1,$2,$3,c.id,$5,false,clock_timestamp() FROM job_chats c
        WHERE c.id=$4 AND job_chat_sendable(c.id) AND NOT job_chat_blocked($2,$3)
          AND c.delete_at>clock_timestamp()
        RETURNING *"#,
    )
    .bind(id)
    .bind(uid)
    .bind(peer)
    .bind(chat)
    .bind(text)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::Forbidden("This conversation is read-only or has expired.".into()))?;
    tx.commit().await?;
    // Don't put private message bodies on Redis or queue them for stale sockets.
    let hint = json!({"id":id,"senderId":uid,"recipientId":peer,"jobChatId":chat});
    state
        .realtime
        .emit_to_user(&peer.to_string(), "new_message", &hint)
        .await;
    let mut message = message_dto(&row);
    message["isDelivered"] = json!(false);
    Ok(Json(message))
}

#[derive(Deserialize)]
struct Report {
    reason: String,
    details: Option<String>,
}

async fn report(
    State(state): State<AppState>,
    user: AuthUser,
    Path(chat): Path<Uuid>,
    Json(body): Json<Report>,
) -> AppResult<Json<Value>> {
    let uid = participant_id(&user)?;
    let details = body
        .details
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    if !matches!(
        body.reason.as_str(),
        "SPAM" | "FRAUD" | "HARASSMENT" | "INAPPROPRIATE" | "SUSPICIOUS" | "OTHER"
    ) || details.is_some_and(|s| s.contains('\0') || s.chars().count() > 1000)
    {
        return Err(AppError::BadRequest(
            "Select a valid reason and use up to 1,000 characters.".into(),
        ));
    }
    // The opposite participant is derived exclusively from the accepted job.
    let allowed=sqlx::query_scalar::<_,bool>(
        "WITH participant AS (
            SELECT id,CASE WHEN candidate_id=$2 THEN employer_id ELSE candidate_id END AS peer
            FROM job_chats WHERE id=$1 AND $2 IN (candidate_id,employer_id) AND job_chat_accessible(id)
         ), submitted AS (
            INSERT INTO job_chat_reports(chat_id,reporter_id,reported_id,reason,details)
            SELECT id,$2,peer,$3,$4 FROM participant
            ON CONFLICT (chat_id,reporter_id,reason) WHERE status='OPEN' DO NOTHING
         )
         SELECT EXISTS(SELECT FROM participant)")
        .bind(chat).bind(uid).bind(body.reason).bind(details).fetch_one(&state.db).await?;
    if !allowed {
        return Err(unavailable());
    }
    Ok(Json(json!({"submitted":true})))
}

#[derive(Deserialize)]
struct Block {
    blocked: bool,
}

// Blocks apply to the account pair. Managing one's own list must still work
// after the original chat expires, without granting any access to its content.
async fn list_blocks(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Vec<Value>>> {
    let uid = participant_id(&user)?;
    let mut blocks = sqlx::query_scalar::<_, Value>(
        "SELECT jsonb_build_object('userId',b.blocked_id,'blockedAt',b.created_at,
            'name',COALESCE((
                SELECT c.employer_name FROM job_chats c
                WHERE c.candidate_id=b.blocker_id AND c.employer_id=b.blocked_id
                  AND c.accepted_at<=b.created_at
                ORDER BY c.accepted_at DESC,c.id LIMIT 1
            ),u.name))
        FROM job_chat_blocks b JOIN users u ON u.id=b.blocked_id
        WHERE b.blocker_id=$1 ORDER BY b.created_at DESC,b.blocked_id",
    )
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    for row in &mut blocks {
        crate::hiring::redact_job(&mut row["name"]);
    }
    Ok(Json(blocks))
}

async fn remove_own_block(
    tx: &mut Transaction<'_, Postgres>,
    uid: Uuid,
    peer: Uuid,
) -> AppResult<bool> {
    let removed = sqlx::query("DELETE FROM job_chat_blocks WHERE blocker_id=$1 AND blocked_id=$2")
        .bind(uid)
        .bind(peer)
        .execute(&mut **tx)
        .await?;
    Ok(removed.rows_affected() > 0)
}

async fn unblock(
    State(state): State<AppState>,
    user: AuthUser,
    Path(peer): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let uid = participant_id(&user)?;
    let mut tx = state.db.begin().await?;
    lock_pair(&mut tx, uid, peer).await?;
    let removed = remove_own_block(&mut tx, uid, peer).await?;
    tx.commit().await?;
    if removed {
        notify_block_change(&state, uid, peer).await;
    }
    // Idempotent, without disclosing whether this peer exists or blocked us.
    Ok(Json(json!({"blockedByMe":false})))
}

async fn set_block(
    State(state): State<AppState>,
    user: AuthUser,
    Path(chat): Path<Uuid>,
    Json(body): Json<Block>,
) -> AppResult<Json<Value>> {
    let uid = participant_id(&user)?;
    let mut tx = state.db.begin().await?;
    let peer=sqlx::query_scalar::<_,Uuid>("SELECT CASE WHEN candidate_id=$2 THEN employer_id ELSE candidate_id END
        FROM job_chats WHERE id=$1 AND $2 IN (candidate_id,employer_id) AND job_chat_accessible(id)")
        .bind(chat).bind(uid).fetch_optional(&mut *tx).await?.ok_or_else(unavailable)?;
    lock_pair(&mut tx, uid, peer).await?;
    sqlx::query(
        "SELECT id FROM job_chats WHERE (candidate_id=$1 AND employer_id=$2)
        OR (candidate_id=$2 AND employer_id=$1) ORDER BY id FOR UPDATE",
    )
    .bind(uid)
    .bind(peer)
    .fetch_all(&mut *tx)
    .await?;
    let changed = if body.blocked {
        sqlx::query("INSERT INTO job_chat_blocks(blocker_id,blocked_id) VALUES ($1,$2) ON CONFLICT DO NOTHING")
            .bind(uid).bind(peer).execute(&mut *tx).await?.rows_affected() > 0
    } else {
        remove_own_block(&mut tx, uid, peer).await?
    };
    let blocked = sqlx::query_scalar::<_, bool>(
        "SELECT job_chat_blocked($1,$2) WHERE job_chat_accessible($3)",
    )
    .bind(uid)
    .bind(peer)
    .bind(chat)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(unavailable)?;
    tx.commit().await?;
    if changed {
        notify_block_change(&state, uid, peer).await;
    }
    Ok(Json(json!({"blocked":blocked,"blockedByMe":body.blocked})))
}

async fn notify_block_change(state: &AppState, uid: Uuid, peer: Uuid) {
    for (recipient, other) in [(peer, uid), (uid, peer)] {
        state
            .realtime
            .emit_to_user(
                &recipient.to_string(),
                "chat_status",
                &json!({"userId":other}),
            )
            .await;
    }
}

pub(crate) async fn cleanup_job_chats(state: &AppState) -> AppResult<i64> {
    let mut tx = state.db.begin().await?;
    let ids = sqlx::query_scalar::<_, Uuid>(
        r#"SELECT c.id FROM job_chats c
        WHERE c.delete_at<=now() AND c.cleared_at IS NULL
        ORDER BY c.delete_at,c.id LIMIT 500 FOR UPDATE OF c SKIP LOCKED"#,
    )
    .fetch_all(&mut *tx)
    .await?;
    let removed = sqlx::query_scalar::<_, i64>("SELECT purge_job_chat_messages($1)")
        .bind(&ids)
        .fetch_one(&mut *tx)
        .await?;
    tx.commit().await?;
    sqlx::query("SELECT purge_expired_chat_preservations()")
        .execute(&state.db)
        .await?;
    sqlx::query("SELECT purge_closed_job_chat_reports()")
        .execute(&state.db)
        .await?;
    Ok(removed)
}

#[cfg(test)]
mod tests {
    use super::check_text;

    #[test]
    fn possible_contact_details_require_a_separate_confirmation() {
        assert!(check_text("+91 98765-43210", false).is_err());
        assert!(check_text("+91 98765-43210", true).is_ok());
        assert!(check_text("Available at 10 am", false).is_ok());
        assert!(check_text(&"🟢".repeat(4001), true).is_err());
    }
}
