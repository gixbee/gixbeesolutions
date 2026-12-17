use super::poster_url;
use crate::{
    error::{AppError, AppResult},
    middleware::auth::AuthUser,
    state::AppState,
};
use axum::{
    extract::{Path, Query, State},
    http::header,
    response::{IntoResponse, Response},
    Json,
};
use chrono::{DateTime, Duration, Utc};
use hmac::{Hmac, Mac};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::Sha256;
use sqlx::{FromRow, PgConnection};
use uuid::Uuid;

const ELIGIBLE: &str = include_str!("eligible.sql");
const VIEW_WINDOW_SECS: i64 = 15 * 60;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Location {
    location_id: Option<String>,
    city_id: Option<Uuid>,
    #[serde(default)]
    selected: bool,
}

#[derive(FromRow)]
struct Ad {
    id: Uuid,
    title: String,
    description: String,
    revision: Uuid,
    redirect_url: Option<String>,
    expires_at: DateTime<Utc>,
}

fn customer(user: &AuthUser) -> AppResult<Uuid> {
    if user.role.as_deref() == Some("ADMIN") {
        return Err(AppError::Forbidden("Use a customer account".into()));
    }
    Ok(Uuid::parse_str(&user.user_id)?)
}

// A refresh can reload a visible card. Sign a repeatable, short-lived view
// instead of counting feed requests or creating a row for every prefetched ad.
fn view_id(key: &str, user: Uuid, ad: &Ad, window: i64) -> Uuid {
    let mut hmac =
        Hmac::<Sha256>::new_from_slice(key.as_bytes()).expect("HMAC supports any key length");
    hmac.update(b"gixbee:ad-view:v1");
    hmac.update(user.as_bytes());
    hmac.update(ad.id.as_bytes());
    hmac.update(ad.revision.as_bytes());
    hmac.update(&window.to_be_bytes());
    let digest = hmac.finalize().into_bytes();
    let mut bytes = [0; 16];
    bytes.copy_from_slice(&digest[..16]);
    Uuid::from_bytes(bytes)
}

async fn eligible(
    db: &mut PgConnection,
    uid: Uuid,
    location: &Location,
    ad_id: Option<Uuid>,
) -> AppResult<Vec<Ad>> {
    let selected =
        location.selected || location.location_id.is_some() || location.city_id.is_some();
    // The event transaction must finish against the revision it checked.
    let sql = if ad_id.is_some() {
        concat!(include_str!("eligible.sql"), "\nFOR SHARE OF a")
    } else {
        ELIGIBLE
    };
    Ok(sqlx::query_as::<_, Ad>(sql)
        .bind(uid)
        .bind(&location.location_id)
        .bind(location.city_id)
        .bind(selected)
        .bind(ad_id)
        .fetch_all(db)
        .await?)
}

// Every start/end boundary is midnight in India (UTC+05:30). Refresh then
// even when the feed was empty, so a newly scheduled campaign can appear.
fn refresh_at(now: DateTime<Utc>) -> DateTime<Utc> {
    let offset = Duration::minutes(330);
    let next_midnight = (now + offset)
        .date_naive()
        .succ_opt()
        .unwrap()
        .and_hms_opt(0, 0, 0)
        .unwrap()
        .and_utc()
        - offset;
    (now + Duration::minutes(5)).min(next_midnight)
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(location): Query<Location>,
) -> AppResult<Response> {
    let uid = customer(&user)?;
    let rows = eligible(&mut *state.db.acquire().await?, uid, &location, None).await?;
    let now = Utc::now();
    let window = now.timestamp().div_euclid(VIEW_WINDOW_SECS);
    let items: Vec<Value> = rows.into_iter().filter(|ad| ad.expires_at > now).map(|ad| {
        json!({
            "id": ad.id, "title": ad.title, "description": ad.description,
            "posterUrl": poster_url(ad.id, ad.revision), "redirectUrl": ad.redirect_url,
            "expiresAt": ad.expires_at, "viewId": view_id(&state.config.jwt_secret, uid, &ad, window)
        })
    }).collect();
    Ok((
        [(header::CACHE_CONTROL, "private, no-store")],
        Json(json!({
            "items": items, "serverTime": now, "refreshAt": refresh_at(now),
        })),
    )
        .into_response())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Event {
    view_id: Uuid,
    kind: String,
    #[serde(flatten)]
    location: Location,
}

pub(super) async fn record(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(event): Json<Event>,
) -> AppResult<Json<Value>> {
    let invalid = || AppError::BadRequest("Invalid or expired advertisement event".into());
    let uid = customer(&user)?;
    let clicked = match event.kind.as_str() {
        "click" => true,
        "impression" => false,
        _ => return Err(invalid()),
    };
    let mut tx = state.db.begin().await?;
    let ad = eligible(&mut tx, uid, &event.location, Some(id))
        .await?
        .pop()
        .ok_or_else(invalid)?;
    let window = Utc::now().timestamp().div_euclid(VIEW_WINDOW_SECS);
    if (clicked && ad.redirect_url.is_none())
        || ![window, window - 1]
            .iter()
            .any(|&n| view_id(&state.config.jwt_secret, uid, &ad, n) == event.view_id)
    {
        return Err(invalid());
    }
    // A tap proves a view, even if the two notifications arrive out of order.
    // An impression retry can never clear an already recorded click.
    sqlx::query(
        "INSERT INTO advertisement_views (view_id,ad_id,clicked) VALUES ($1,$2,$3)
        ON CONFLICT (view_id) DO UPDATE SET clicked=true
        WHERE excluded.clicked AND NOT advertisement_views.clicked",
    )
    .bind(event.view_id)
    .bind(id)
    .bind(clicked)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(json!({"ok": true})))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn refresh_never_skips_a_scheduled_midnight() {
        let before = "2026-12-17T18:29:00Z".parse::<DateTime<Utc>>().unwrap();
        assert_eq!(refresh_at(before), before + Duration::minutes(1));
        let at = before + Duration::minutes(1);
        assert_eq!(refresh_at(at), at + Duration::minutes(5));
    }
}
