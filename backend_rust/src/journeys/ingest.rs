use super::catalog::{kind, Kind};
use crate::{
    error::{AppError, AppResult},
    middleware::auth::AuthUser,
    state::AppState,
};
use axum::{extract::State, http::HeaderMap, Json};
use chrono::{DateTime, Duration, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::{PgConnection, Row};
use uuid::Uuid;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Touch {
    event_id: Uuid,
    session_id: Uuid,
    journey_id: Uuid,
    anonymous_key: Option<Uuid>,
    module: String,
    event: String,
    #[serde(default)]
    failed: bool,
    selection: Option<String>,
    occurred_at: Option<DateTime<Utc>>,
    platform: String,
    device: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Claim {
    anonymous_key: Uuid,
}

fn account(user: &AuthUser) -> AppResult<Uuid> {
    if user.role.as_deref() == Some("ADMIN") {
        return Err(AppError::Forbidden("A customer account is required".into()));
    }
    Ok(Uuid::parse_str(&user.user_id)?)
}

fn hash_key(key: Uuid) -> AppResult<Vec<u8>> {
    if key.get_version_num() != 4 || key.get_variant() != uuid::Variant::RFC4122 {
        return Err(AppError::BadRequest(
            "A random anonymous key is required".into(),
        ));
    }
    Ok(Sha256::digest(key.as_bytes()).to_vec())
}

pub(super) async fn signed_in(
    State(state): State<AppState>,
    user: AuthUser,
    headers: HeaderMap,
    Json(input): Json<Touch>,
) -> AppResult<Json<Value>> {
    if input.anonymous_key.is_some() {
        return Err(AppError::BadRequest(
            "Link anonymous activity separately".into(),
        ));
    }
    record(&state, Some(account(&user)?), None, headers, input).await
}

pub(super) async fn anonymous(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(input): Json<Touch>,
) -> AppResult<Json<Value>> {
    let key = input
        .anonymous_key
        .ok_or_else(|| AppError::BadRequest("Anonymous key required".into()))?;
    record(&state, None, Some(hash_key(key)?), headers, input).await
}

// Scope writes to the subject, never a session ID supplied by the caller.
// Claim takes both locks in anonymous-then-user order, so concurrent retries
// cannot create two active journeys for the same person and module.
async fn lock(db: &mut PgConnection, subject: &str) -> AppResult<()> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 23531))")
        .bind(subject)
        .execute(db)
        .await?;
    Ok(())
}

fn valid_selection(event: &str, value: &str) -> bool {
    // Only identifiers from a picker or the hiring API belong here.
    // In particular, never accept a typed location or salary as metadata.
    matches!(
        event,
        "category_selected"
            | "registration_started"
            | "skill_selected"
            | "add_skill_clicked"
            | "skill_added"
            | "section_selected"
            | "sector_selected"
            | "position_selected"
            | "job_type_selected"
            | "qualification_entered"
            | "qualification_submitted"
            | "request_submitted"
            | "search_started"
            | "search_completed"
            | "search_failed"
    ) && !value.trim().is_empty()
        && value.chars().count() <= 100
        && !value
            .chars()
            .any(|c| c.is_control() || matches!(c, '@' | '<' | '>' | '\\'))
        && !value.contains("://")
        && (Uuid::parse_str(value).is_ok()
            || value
                .split(|c: char| !c.is_ascii_digit())
                .all(|n| n.len() < 10))
}

// The device supplies catalog codes only, never a step label, status, user id,
// error message, coordinates, document or form contents.
fn validate(t: &Touch) -> AppResult<Kind> {
    let event = kind(&t.module, &t.event)
        .ok_or_else(|| AppError::BadRequest("Unknown journey event".into()))?;
    if t.session_id.is_nil()
        || t.event_id.is_nil()
        || t.journey_id.is_nil()
        || !matches!(
            t.platform.to_ascii_lowercase().as_str(),
            "android" | "ios" | "web" | "windows" | "macos" | "linux" | "fuchsia"
        )
        || !matches!(
            t.device.as_str(),
            "phone" | "mobile" | "tablet" | "browser" | "desktop"
        )
        || t.selection
            .as_deref()
            .is_some_and(|s| !valid_selection(&t.event, s))
    {
        return Err(AppError::BadRequest("Invalid journey metadata".into()));
    }
    Ok(event)
}

fn reply(id: Uuid, status: &str, accepted: bool) -> Json<Value> {
    Json(json!({"accepted":accepted,"journeyId":id,"status":status}))
}

async fn record(
    state: &AppState,
    user: Option<Uuid>,
    hash: Option<Vec<u8>>,
    headers: HeaderMap,
    t: Touch,
) -> AppResult<Json<Value>> {
    let kind = validate(&t)?;
    let subject = match user {
        Some(id) => id.to_string(),
        None => hex::encode(hash.as_deref().unwrap_or_default()),
    };
    if state.config.is_production {
        // Short-lived counters contain no raw IP, session token or user ID.
        let fingerprint = |value: &str| {
            hex::encode(Sha256::digest(format!(
                "{}:{value}",
                state.config.jwt_secret
            )))
        };
        let ip = headers
            .get("x-real-ip")
            .and_then(|h| h.to_str().ok())
            .and_then(|s| s.parse::<std::net::IpAddr>().ok())
            .map(|ip| format!("journey:ip:{}", fingerprint(&ip.to_string())));
        let key = format!("journey:subject:{}", fingerprint(&subject));
        match tokio::time::timeout(
            crate::redis::OPTIONAL_REDIS_TIMEOUT,
            state.redis.allow_attempt(&key, ip.as_deref(), 600, 12000),
        )
        .await
        {
            Ok(Ok(true)) => (),
            Ok(Ok(false)) => {
                return Err(AppError::TooManyRequests("Tracking limit reached".into()))
            }
            _ => return Err(AppError::ServiceUnavailable("Tracking unavailable".into())),
        }
    }
    let mut tx = state.db.begin().await?;
    // Consult the singleton on every write so cached mobile flags cannot
    // override an administrator's decision, even on another API replica.
    let (enabled, search_start_disabled): (bool, bool) = sqlx::query_as(
        "SELECT enabled AND NOT ($1=ANY(disabled) OR $2=ANY(disabled)),
            'hire_service.search_started'=ANY(disabled)
        FROM journey_settings WHERE singleton FOR SHARE",
    )
    .bind(&t.module)
    .bind(format!("{}.{}", t.module, t.event))
    .fetch_one(&mut *tx)
    .await?;
    if !enabled {
        return Ok(Json(json!({"accepted":false})));
    }
    lock(&mut tx, &subject).await?;
    let mut id = t.journey_id;
    let mut last_completed = None::<String>;
    let failed = t.failed || kind == Kind::Failure;
    let status = if failed {
        "FAILED"
    } else if kind == Kind::Complete {
        "COMPLETED"
    } else {
        "IN_PROGRESS"
    };
    let now = Utc::now();
    let mut at = t
        .occurred_at
        .filter(|at| *at > now - Duration::days(1) && *at <= now)
        .unwrap_or(now);

    // Check both delivery and journey identifiers, including completed rows.
    // A supplied UUID is never authorization to append to another account.
    let known=sqlx::query(r#"SELECT j.id,j.status,
            (j.user_id IS NOT DISTINCT FROM $3 AND j.anonymous_hash IS NOT DISTINCT FROM $4 AND module=$5) AS owned,
            EXISTS(SELECT FROM user_journey_events e WHERE e.id=$2 AND e.journey_id=j.id) AS replay
        FROM user_journeys j
        WHERE j.id=$1 OR j.id=(SELECT journey_id FROM user_journey_events WHERE id=$2)"#)
        .bind(id).bind(t.event_id).bind(user).bind(&hash).bind(&t.module).fetch_all(&mut *tx).await?;
    for row in known {
        if !row.get::<bool, _>("owned") {
            return Err(AppError::Conflict("Use a fresh journey identifier".into()));
        }
        let previous = row.get::<String, _>("status");
        if row.get::<bool, _>("replay")
            || (previous == "COMPLETED" && (kind == Kind::Complete || kind == Kind::Failure))
        {
            return Ok(reply(row.get("id"), &previous, false));
        }
        if previous == "COMPLETED" {
            // Smart search may have finished after the app was closed.
            id = Uuid::new_v4();
        }
    }
    let open=sqlx::query(r#"SELECT j.id,status,current_step,last_completed_step,last_activity_at,session_id,
          (SELECT selection FROM user_journey_events WHERE journey_id=j.id ORDER BY occurred_at DESC,id DESC LIMIT 1) AS selection,
          last_activity_at < now()-make_interval(days => (SELECT retention_days FROM journey_settings WHERE singleton)) AS expired
        FROM user_journeys j WHERE module=$1 AND status<>'COMPLETED'
          AND (user_id=$2 OR anonymous_hash=$3) FOR UPDATE"#)
        .bind(&t.module).bind(user).bind(&hash).fetch_optional(&mut *tx).await?;
    if let Some(row) = open {
        let existing: Uuid = row.get("id");
        if row.get::<bool, _>("expired") {
            sqlx::query("DELETE FROM user_journeys WHERE id=$1")
                .bind(existing)
                .execute(&mut *tx)
                .await?;
            if id == existing {
                id = Uuid::new_v4();
            }
        } else {
            id = existing;
            let latest = row.get::<DateTime<Utc>, _>("last_activity_at");
            let previous = row.get::<String, _>("status");
            let duplicate = row.get::<Uuid, _>("session_id") == t.session_id
                && row.get::<String, _>("current_step") == t.event
                && previous == status
                && row.get::<Option<String>, _>("selection") == t.selection
                && at - latest < Duration::seconds(30);
            if duplicate || at < latest - Duration::seconds(1) {
                return Ok(reply(id, &previous, false));
            }
            at = at.max(latest + Duration::microseconds(1));
            last_completed = row.get("last_completed_step");
        }
    }
    if !failed && matches!(kind, Kind::Milestone | Kind::Complete) {
        last_completed = Some(t.event.clone());
    }
    // Never resolve a submission between the two consecutive callbacks.
    // When search-start tracking is off, submission is the last available
    // touchpoint for this request and the engine can resolve it directly.
    let smart = t.module == "hire_service"
        && !failed
        && (t.event == "search_started"
            || (t.event == "request_submitted" && search_start_disabled));
    let request = if smart {
        t.selection.as_deref().and_then(|s| Uuid::parse_str(s).ok())
    } else {
        None
    };
    // An unrelated manual job ID must never expose or resolve somebody
    // else's search. We only join the authenticated employer's own request.
    let saved=sqlx::query(r#"INSERT INTO user_journeys AS j
        (id,user_id,anonymous_hash,module,session_id,status,current_step,last_completed_step,
         started_at,last_activity_at,platform,device,search_request_id)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$9,$10,$11,
          (SELECT id FROM hiring_requests WHERE id=$12 AND "employerId"=$2))
        ON CONFLICT(id) DO UPDATE SET session_id=excluded.session_id,status=excluded.status,
          current_step=excluded.current_step,last_completed_step=excluded.last_completed_step,
          last_activity_at=excluded.last_activity_at,platform=excluded.platform,device=excluded.device,
          search_request_id=excluded.search_request_id
        WHERE j.module=excluded.module AND j.status<>'COMPLETED'
          AND j.user_id IS NOT DISTINCT FROM excluded.user_id
          AND j.anonymous_hash IS NOT DISTINCT FROM excluded.anonymous_hash"#)
        .bind(id).bind(user).bind(&hash).bind(&t.module).bind(t.session_id).bind(status)
        .bind(&t.event).bind(&last_completed).bind(at).bind(&t.platform).bind(&t.device)
        .bind(request).execute(&mut *tx).await?;
    if saved.rows_affected() == 0 {
        return Err(AppError::Conflict("Journey already closed".into()));
    }
    sqlx::query("INSERT INTO user_journey_events
        (id,journey_id,user_id,session_id,event,selection,status,last_completed_step,occurred_at,platform,device)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)")
        .bind(t.event_id).bind(id).bind(user).bind(t.session_id).bind(&t.event).bind(&t.selection)
        .bind(status).bind(last_completed).bind(at).bind(t.platform).bind(t.device)
        .execute(&mut *tx).await?;
    tx.commit().await?;
    Ok(reply(id, status, true))
}

pub(super) async fn claim(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Claim>,
) -> AppResult<Json<Value>> {
    let uid = account(&user)?;
    let hash = hash_key(body.anonymous_key)?;
    let mut tx = state.db.begin().await?;
    lock(&mut tx, &hex::encode(&hash)).await?;
    lock(&mut tx, &uid.to_string()).await?;
    let sources = sqlx::query(
        "SELECT j.id,j.module,j.status FROM user_journeys j CROSS JOIN journey_settings s
        WHERE j.anonymous_hash=$1 AND s.enabled AND NOT (j.module=ANY(s.disabled))
          AND j.last_activity_at >= now() - make_interval(days => s.retention_days)
        ORDER BY j.started_at FOR UPDATE OF j",
    )
    .bind(&hash)
    .fetch_all(&mut *tx)
    .await?;
    for source in &sources {
        let from = source.get::<Uuid, _>("id");
        let to: Option<Uuid> = if source.get::<String, _>("status") == "COMPLETED" {
            None
        } else {
            // Never revive expired account history through a guest merge.
            sqlx::query(
                "DELETE FROM user_journeys WHERE user_id=$1 AND module=$2
                AND status<>'COMPLETED' AND last_activity_at < now() - make_interval(days =>
                  (SELECT retention_days FROM journey_settings WHERE singleton))",
            )
            .bind(uid)
            .bind(source.get::<String, _>("module"))
            .execute(&mut *tx)
            .await?;
            sqlx::query_scalar(
                "SELECT id FROM user_journeys WHERE user_id=$1 AND module=$2
                AND status<>'COMPLETED' FOR UPDATE",
            )
            .bind(uid)
            .bind(source.get::<String, _>("module"))
            .fetch_optional(&mut *tx)
            .await?
        };
        sqlx::query("UPDATE user_journey_events SET user_id=$1,journey_id=$2 WHERE journey_id=$3")
            .bind(uid)
            .bind(to.unwrap_or(from))
            .bind(from)
            .execute(&mut *tx)
            .await?;
        if let Some(to) = to {
            // Keep the original account journey ID and the latest touchpoint.
            sqlx::query("UPDATE user_journeys j SET started_at=least(j.started_at,a.started_at),
                 last_activity_at=greatest(j.last_activity_at,a.last_activity_at),
                 (session_id,status,current_step,last_completed_step,platform,device,search_request_id)=
                    (SELECT session_id,status,current_step,coalesce(last_completed_step,j.last_completed_step,a.last_completed_step),
                            platform,device,search_request_id
                      FROM user_journeys WHERE id IN ($1,$2) ORDER BY last_activity_at DESC LIMIT 1)
                 FROM user_journeys a WHERE j.id=$1 AND a.id=$2")
                .bind(to).bind(from).execute(&mut *tx).await?;
            sqlx::query("DELETE FROM user_journeys WHERE id=$1")
                .bind(from)
                .execute(&mut *tx)
                .await?;
        } else {
            sqlx::query("UPDATE user_journeys SET user_id=$1,anonymous_hash=NULL WHERE id=$2")
                .bind(uid)
                .bind(from)
                .execute(&mut *tx)
                .await?;
        }
    }
    tx.commit().await?;
    Ok(Json(json!({"claimed":sources.len()})))
}

#[cfg(test)]
mod tests {
    use super::valid_selection;

    #[test]
    fn field_values_are_not_selection_metadata() {
        assert!(!valid_selection("location_entered", "Town Square"));
        assert!(!valid_selection("salary_entered", "10000"));
        assert!(!valid_selection("skill_selected", "person@example.org"));
        assert!(!valid_selection("position_selected", "9876543210"));
        assert!(valid_selection("skill_selected", "Wiring & installation"));
        assert!(valid_selection(
            "search_started",
            "abcd0123-aaaa-4000-abcd-123456789012"
        ));
    }
}
