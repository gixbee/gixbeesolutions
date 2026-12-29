//! Staff can only inspect reported job chats. Preservation never grants read access.
use axum::{
    extract::{Path, Query, State},
    http::header::CACHE_CONTROL,
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use chrono::{DateTime, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::{
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, require_super_admin, AuthUser},
    state::AppState,
};

const PAGE: &str = "chat-reports";
const PAGE_SIZE: usize = 25;

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/admin/chat-reports", get(queue))
        .route("/admin/chat-reports/{id}", post(review))
}

fn private_json(data: Value) -> Response {
    ([(CACHE_CONTROL, "private, no-store")], Json(data)).into_response()
}

#[derive(Deserialize)]
struct Filter {
    #[serde(default)]
    offset: u32,
    #[serde(default)]
    closed: bool,
}

async fn queue(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<Filter>,
) -> AppResult<Response> {
    require_admin_page(&user, PAGE)?;
    let mut items = sqlx::query_scalar::<_, Value>(
        r#"SELECT jsonb_build_object(
               'id', r.id, 'createdAt', r.created_at, 'reason', r.reason, 'status', r.status,
               'position', c.position,
               'reporter', CASE WHEN c.candidate_id = r.reporter_id THEN 'Candidate' ELSE 'Employer' END)
           FROM job_chat_reports r JOIN job_chats c ON c.id = r.chat_id
           WHERE (r.status <> 'OPEN') = $1
           ORDER BY r.created_at DESC, r.id DESC LIMIT $2 OFFSET $3"#,
    )
    .bind(filter.closed)
    .bind(PAGE_SIZE as i64 + 1)
    .bind(i64::from(filter.offset))
    .fetch_all(&state.db)
    .await?;
    let more = items.len() > PAGE_SIZE;
    items.truncate(PAGE_SIZE);
    Ok(private_json(json!({ "items": items, "hasMore": more })))
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "UPPERCASE", deny_unknown_fields)]
enum Action {
    View,
    Messages {
        offset: u32,
    },
    Resolved {
        note: String,
    },
    Dismissed {
        note: String,
    },
    Preserve {
        reason: String,
        reference: String,
        until: DateTime<Utc>,
    },
    Release {
        id: Uuid,
        reason: String,
    },
}

impl Action {
    fn authorize(&self, user: &AuthUser) -> AppResult<&'static str> {
        require_admin_page(user, PAGE)?;
        if matches!(self, Self::Preserve { .. } | Self::Release { .. }) {
            require_super_admin(user)?;
        }
        Ok(match self {
            Self::View => "VIEW",
            Self::Messages { .. } => "MESSAGES",
            Self::Resolved { .. } => "RESOLVED",
            Self::Dismissed { .. } => "DISMISSED",
            Self::Preserve { .. } => "PRESERVE",
            Self::Release { .. } => "RELEASE",
        })
    }
}

fn required(text: &str, limit: usize) -> AppResult<&str> {
    let text = text.trim();
    if text.is_empty() || text.contains('\0') || text.chars().count() > limit {
        return Err(AppError::BadRequest(format!(
            "Enter between 1 and {limit} characters."
        )));
    }
    Ok(text)
}

async fn review(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(action): Json<Action>,
) -> AppResult<Response> {
    let event = action.authorize(&user)?;
    let mut tx = state.db.begin().await?;
    // Serialize preservation with the chat cleanup worker, and decisions with each other.
    let row = sqlx::query(
        r#"SELECT r.status, c.delete_at
           FROM job_chats c JOIN job_chat_reports r ON c.id = r.chat_id
           WHERE r.id = $1 FOR UPDATE OF c, r"#,
    )
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Chat report not found.".into()))?;
    let open = row.try_get::<&str, _>("status")? == "OPEN";
    let delete_at: DateTime<Utc> = row.try_get("delete_at")?;
    let super_admin = require_super_admin(&user).is_ok();

    // Also record reads. Roll back the audit entry on a failed action.
    sqlx::query("INSERT INTO job_chat_review_events (report_id, actor, action) VALUES ($1,$2,$3)")
        .bind(id)
        .bind(&user.user_id)
        .bind(event)
        .execute(&mut *tx)
        .await?;

    let result = match action {
        Action::View => {
            sqlx::query_scalar::<_, Value>(
                r#"SELECT jsonb_build_object(
                'reporterId', r.reporter_id, 'reportedId', r.reported_id,
                'details', r.details, 'status', r.status, 'resolution', r.resolution,
                'reviewedBy', r.reviewed_by, 'reviewedAt', r.reviewed_at,
                'deleteAt', c.delete_at, 'now', clock_timestamp(),
                'events', (SELECT jsonb_agg(e ORDER BY e."at" DESC) FROM (
                    SELECT action, actor, created_at AS "at" FROM job_chat_review_events
                    WHERE report_id = r.id ORDER BY id DESC LIMIT 20
                ) e),
                'hold', (SELECT jsonb_build_object('id', p.id, 'until', p.ends_at,
                    'reference', CASE WHEN $2 THEN p.authority_reference END,
                    'reason', CASE WHEN $2 THEN p.reason END)
                    FROM job_chat_preservations p WHERE p.report_id = r.id
                       AND p.released_at IS NULL AND p.ends_at > clock_timestamp()
                    ORDER BY p.ends_at DESC LIMIT 1))
                FROM job_chat_reports r JOIN job_chats c ON c.id = r.chat_id WHERE r.id = $1"#,
            )
            .bind(id)
            .bind(super_admin)
            .fetch_one(&mut *tx)
            .await?
        }
        Action::Messages { offset } => {
            if !open {
                return Err(AppError::Forbidden("This review is closed.".into()));
            }
            // No read receipts, contact details or unrelated conversations. Only messages
            // present at the time of this report, with the participant deadline enforced.
            let mut items = sqlx::query_scalar::<_, Value>(
                r#"SELECT jsonb_build_object('body', m.body, 'at', m."createdAt",
                       'sender', CASE WHEN m."senderId" = c.candidate_id THEN 'Candidate' ELSE 'Employer' END)
                   FROM job_chat_reports r JOIN job_chats c ON c.id = r.chat_id
                   JOIN messages m ON m."jobChatId" = c.id
                   WHERE r.id = $1 AND NOT m."jobChatQuarantined"
                     AND (m."senderId", m."recipientId") IN
                         ((c.employer_id, c.candidate_id), (c.candidate_id, c.employer_id))
                     AND m."createdAt" BETWEEN c.accepted_at AND r.created_at
                     AND c.delete_at > clock_timestamp()
                   ORDER BY m."createdAt" DESC, m.id DESC LIMIT $2 OFFSET $3"#,
            )
            .bind(id)
            .bind(PAGE_SIZE as i64 + 1)
            .bind(i64::from(offset))
            .fetch_all(&mut *tx)
            .await?;
            let now: DateTime<Utc> = sqlx::query_scalar("SELECT clock_timestamp()")
                .fetch_one(&mut *tx)
                .await?;
            if now >= delete_at {
                return Err(AppError::Forbidden("This chat has expired.".into()));
            }
            let more = items.len() > PAGE_SIZE;
            items.truncate(PAGE_SIZE);
            json!({ "items": items, "hasMore": more, "now": now, "deleteAt": delete_at })
        }
        Action::Resolved { note } | Action::Dismissed { note } => {
            if !open {
                return Err(AppError::Conflict(
                    "Another reviewer already closed this report.".into(),
                ));
            }
            sqlx::query(
                "UPDATE job_chat_reports SET status = $2, resolution = $3, reviewed_by = $4,
                    reviewed_at = clock_timestamp() WHERE id = $1",
            )
            .bind(id)
            .bind(event)
            .bind(required(&note, 1000)?)
            .bind(&user.user_id)
            .execute(&mut *tx)
            .await?;
            json!({ "status": event })
        }
        Action::Preserve {
            reason,
            reference,
            until,
        } => {
            let added = sqlx::query(
                r#"INSERT INTO job_chat_preservations
                      (report_id, authority_reference, reason, authorized_by, ends_at)
                   SELECT $1, $2, $3, $4, $5::timestamptz
                   WHERE $5 > clock_timestamp() AND $6 > clock_timestamp()
                     AND NOT EXISTS (SELECT 1 FROM job_chat_preservations
                        WHERE report_id = $1 AND released_at IS NULL AND ends_at > clock_timestamp())"#,
            )
            .bind(id)
            .bind(required(&reference, 200)?)
            .bind(required(&reason, 1000)?)
            .bind(&user.user_id)
            .bind(until)
            .bind(delete_at)
            .execute(&mut *tx)
            .await?;
            if added.rows_affected() == 0 {
                return Err(AppError::Conflict(
                    "Check the end date, existing order and chat expiry.".into(),
                ));
            }
            json!({ "until": until })
        }
        Action::Release {
            id: hold_id,
            reason,
        } => {
            let released = sqlx::query(
                r#"UPDATE job_chat_preservations
                   SET released_at = clock_timestamp(), released_by = $3, release_reason = $4
                   WHERE id = $1 AND report_id = $2 AND released_at IS NULL AND ends_at > clock_timestamp()"#,
            )
            .bind(hold_id)
            .bind(id)
            .bind(&user.user_id)
            .bind(required(&reason, 1000)?)
            .execute(&mut *tx)
            .await?;
            if released.rows_affected() == 0 {
                return Err(AppError::Conflict("This order is no longer active.".into()));
            }
            json!({ "released": true })
        }
    };
    tx.commit().await?;
    Ok(private_json(result))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn report_permission_and_super_admin_authority_are_distinct() {
        let mut staff = AuthUser {
            user_id: "reviewer".into(),
            role: Some("ADMIN".into()),
            staff_role: Some("OPERATOR".into()),
            pages: vec!["disputes".into()],
            phone_number: None,
            username: None,
            display_name: None,
            blocked_scopes: vec![],
        };
        let read = Action::Messages { offset: 0 };
        let hold = Action::Preserve {
            reason: "Order".into(),
            reference: "123".into(),
            until: Utc::now(),
        };
        let release = Action::Release {
            id: Uuid::new_v4(),
            reason: "Withdrawal".into(),
        };
        assert!(read.authorize(&staff).is_err());
        staff.pages.push(PAGE.into());
        assert!(read.authorize(&staff).is_ok());
        assert!(hold.authorize(&staff).is_err());
        assert!(release.authorize(&staff).is_err());
        staff.staff_role = Some("SUPER_ADMIN".into());
        assert!(hold.authorize(&staff).is_ok());
        assert!(release.authorize(&staff).is_ok());
        staff.role = None;
        assert!(read.authorize(&staff).is_err());
    }

    #[test]
    fn reasons_and_hold_dates_are_required() {
        assert!(required("  ", 1000).is_err());
        assert!(required("abcd", 3).is_err());
        for until in [Value::Null, json!("infinity"), json!("2026-01-01")] {
            assert!(serde_json::from_value::<Action>(json!({
                "action": "PRESERVE", "reference": "123", "reason": "Order", "until": until
            }))
            .is_err());
        }
    }
}
