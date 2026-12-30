use serde::Serialize;
use socketioxide::SocketIo;
use socketioxide_redis::RedisAdapter;
use std::sync::OnceLock;
use tracing::warn;

type Io = SocketIo<RedisAdapter<socketioxide::adapter::Emitter>>;
static IO: OnceLock<(Io, sqlx::PgPool)> = OnceLock::new();

/// Cheaply cloneable handle for emitting Socket.IO events from HTTP handlers and background jobs.
pub struct RealtimeHub;

impl RealtimeHub {
    pub fn bind(io: Io, db: sqlx::PgPool) {
        let _ = IO.set((io, db));
    }

    pub async fn emit_to_user(&self, user_id: &str, event: &str, payload: &serde_json::Value) {
        if user_id.is_empty() || event.is_empty() {
            return;
        }
        let Some((io, db)) = IO.get() else {
            return;
        };
        // The offer broadcast already checks its entire recipient batch in SQL.
        // Access refresh hints must also reach a suspended user's open devices.
        if matches!(event, "new_message" | "job_chat_receipt") {
            let uuid = |s: Option<&str>| s.and_then(|v| uuid::Uuid::parse_str(v).ok());
            let Some(uid) = uuid(Some(user_id)) else {
                return;
            };
            let blocked = sqlx::query_scalar::<_,bool>("SELECT job_chat_blocked($1,$2) OR
                CASE WHEN $4::uuid IS NOT NULL THEN NOT EXISTS (
                  SELECT FROM job_chats WHERE id=$4 AND job_chat_accessible(id)
                  AND ((candidate_id=$1 AND employer_id=$2) OR (candidate_id=$2 AND employer_id=$1))
                ) ELSE user_chat_restriction($1,$2,$3,
                  ARRAY(SELECT scope FROM user_access_restrictions WHERE user_id=$1
                    AND ended_at IS NULL AND (expires_at IS NULL OR expires_at>now()))) IS NOT NULL END")
                .bind(uid).bind(uuid(payload["senderId"].as_str())).bind(uuid(payload["bookingId"].as_str()))
                .bind(uuid(payload["jobChatId"].as_str()))
                .fetch_one(db).await.unwrap_or(true);
            if blocked {
                return;
            }
        } else if !matches!(event, "access_changed" | "new_booking_request") {
            let Ok(uid) = uuid::Uuid::parse_str(user_id) else {
                return;
            };
            let scope = match event {
                "business_status" => "business",
                "hiring_offer" | "hiring_application" => "find_job",
                "hiring_request" => "hire_service",
                "booking_search_expanded" | "booking_accepted" => "instant_help",
                "booking_status_update" if payload["customerId"] == user_id => "instant_help",
                "booking_status_update" | "worker_job_access" => "earn_hourly",
                _ => "account",
            };
            if sqlx::query_scalar::<_, bool>("SELECT user_access_blocked($1,$2)")
                .bind(uid)
                .bind(scope)
                .fetch_one(db)
                .await
                .unwrap_or(true)
            {
                return;
            }
        }
        let room = format!("user_{}", user_id);
        let Some(ns) = io.of("/") else {
            warn!("socket namespace / not registered; skip emit {event} -> {user_id}");
            return;
        };
        if let Err(e) = ns.to(room).emit(event, &payload).await {
            warn!("socket emit {event} -> {user_id}: {e}");
        }
    }

    pub async fn emit_to_job(&self, job_id: &str, event: &str, payload: impl Serialize) {
        if job_id.is_empty() || event.is_empty() {
            return;
        }
        let Some((io, _)) = IO.get() else {
            return;
        };
        let room = format!("job_{}", job_id);
        let Some(ns) = io.of("/") else {
            warn!("socket namespace / not registered; skip emit {event} -> job {job_id}");
            return;
        };
        if let Err(e) = ns.to(room).emit(event, &payload).await {
            warn!("socket emit {event} -> job {job_id}: {e}");
        }
    }
}
