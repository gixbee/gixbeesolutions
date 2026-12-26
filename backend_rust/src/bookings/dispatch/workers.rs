use rust_decimal::{prelude::ToPrimitive, Decimal};
use serde_json::Value;
use sqlx::{postgres::PgRow, PgConnection, Postgres, Row, Transaction};
use std::collections::HashMap;
use uuid::Uuid;

use crate::{
    billing::get_credits_per_accept,
    bookings::parse_preferred_languages,
    error::{AppError, AppResult},
    state::AppState,
    workers::{self, DispatchSkills},
};

struct Job {
    id: Uuid,
    customer: Uuid,
    trade: String,
    skills: Vec<Uuid>,
    languages: Vec<String>,
    site: (f64, f64),
}

impl Job {
    fn read(row: &PgRow) -> AppResult<Self> {
        let coordinate = |key: &str, limit: f64| {
            row.get::<Option<Decimal>, _>(key)
                .and_then(|v| v.to_f64())
                .filter(|v| v.abs() <= limit)
                .ok_or_else(|| {
                    AppError::Conflict("This request needs a valid service location.".into())
                })
        };
        let trade = row
            .get::<Option<&str>, _>("skill")
            .unwrap_or_default()
            .trim();
        if trade.is_empty() {
            return Err(AppError::Conflict("This request has no job type.".into()));
        }
        Ok(Self {
            id: row.get("id"),
            customer: row.get("customerId"),
            trade: trade.to_owned(),
            skills: row.get("subSkillIds"),
            languages: parse_preferred_languages(row.get("preferredLanguages")),
            site: (
                coordinate("serviceLat", 90.0)?,
                coordinate("serviceLng", 180.0)?,
            ),
        })
    }

    fn requested(&self) -> DispatchSkills<'_> {
        DispatchSkills {
            trade: &self.trade,
            ids: &self.skills,
        }
    }

    // Apply the same directory and booking exclusions on search and on save.
    // The final credit deduction checks the balance under lock in the caller.
    async fn eligible(
        &self,
        db: &mut PgConnection,
        ids: &[Uuid],
        cost: i32,
    ) -> AppResult<Vec<(Uuid, i32)>> {
        let rows = sqlx::query_as::<_, (Uuid, i32, Option<String>)>(
            r#"SELECT w."userId", w."serviceRadiusKm", w.languages
               FROM worker_profiles w
               JOIN bookings b ON b.id = $2
               LEFT JOIN job_credits c ON c."userId" = w."userId"
               WHERE w."userId" = ANY($1) AND w."userId" <> b."customerId"
                 AND NOT user_access_blocked(w."userId", 'earn_hourly')
                 AND worker_job_enabled(w."userId",$3)
                 AND NOT user_access_blocked(b."customerId", 'instant_help')
                 AND w."userId" IS DISTINCT FROM b."operatorId"
                 AND coalesce(c.balance, 0) >= $4
                 AND EXISTS (
                     SELECT FROM earn_hourly_jobs j
                     WHERE j.user_id = w."userId" AND lower(j.name) = lower($3)
                       AND j.status <> 'REJECTED'
                       AND (NOT EXISTS (SELECT FROM pro_registrations WHERE user_id=w."userId")
                            OR (j.status='APPROVED' AND j.name=ANY(string_to_array(w."activeSkills",',')))))
                 AND NOT EXISTS (
                     SELECT FROM bookings other WHERE other."operatorId" = w."userId"
                       AND other.id <> b.id AND other.status IN ('REQUESTED','ACCEPTED','ARRIVED','ACTIVE'))
                 AND NOT EXISTS (
                     SELECT FROM booking_offer_recipients o WHERE o.booking_id = b.id
                       AND o.worker_id = w."userId" AND o.dismissed_at IS NOT NULL)"#,
        )
        .bind(ids)
        .bind(self.id)
        .bind(&self.trade)
        .bind(cost)
        .fetch_all(db)
        .await?;
        Ok(rows
            .into_iter()
            .filter_map(|(id, radius, languages)| {
                workers::language_match(&parse_preferred_languages(languages), &self.languages)
                    .then_some((id, radius))
            })
            .collect())
    }
}

pub(super) async fn candidates(
    state: &AppState,
    bid: Uuid,
    q: &str,
    limit: i64,
    offset: i64,
    contact: bool,
) -> AppResult<Value> {
    let row = sqlx::query(
        r#"SELECT id, "customerId", skill, "subSkillIds", "preferredLanguages", "serviceLat", "serviceLng"
           FROM bookings WHERE id = $1 AND type = 'INSTANT' AND status IN ('REQUESTED', 'ACCEPTED')
             AND NOT "isPaid" AND "startedAt" IS NULL AND "cancelRequestedAt" IS NULL
             AND NOT "workerPaidConfirmed" AND NOT "customerPaidConfirmed""#,
    )
    .bind(bid)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::Conflict("This request is no longer available.".into()))?;
    let job = Job::read(&row)?;
    let nearby = workers::all_nearby_workers(
        state,
        &job.customer.to_string(),
        job.requested(),
        job.site.0,
        job.site.1,
        1.0,
    )
    .await?;
    let distances: HashMap<Uuid, f64> = nearby
        .into_iter()
        .map(|w| Ok((Uuid::parse_str(&w.id)?, w.distance_km)))
        .collect::<AppResult<_>>()?;
    if distances.is_empty() {
        return Ok(serde_json::json!({"items": [], "total": 0}));
    }
    let cost = get_credits_per_accept(state).await;
    let ids: Vec<Uuid> = distances.keys().copied().collect();
    let matches = job
        .eligible(&mut *state.db.acquire().await?, &ids, cost)
        .await?;
    let (ids, km): (Vec<_>, Vec<_>) = matches
        .into_iter()
        .map(|(uid, _)| (uid, distances[&uid]))
        .unzip();
    Ok(sqlx::query_scalar(include_str!("workers.sql"))
        .bind(ids)
        .bind(km)
        .bind(&job.trade)
        .bind(q.trim())
        .bind(limit)
        .bind(offset)
        .bind(contact)
        .fetch_one(&state.db)
        .await?)
}

// Show the current assignment even after a worker goes offline or becomes busy.
pub(super) async fn profile(
    state: &AppState,
    uid: Uuid,
    trade: &str,
    contact: bool,
) -> AppResult<Option<Value>> {
    let result: Value = sqlx::query_scalar(include_str!("workers.sql"))
        .bind(vec![uid])
        .bind(vec![None::<f64>])
        .bind(trade)
        .bind("")
        .bind(1_i64)
        .bind(0_i64)
        .bind(contact)
        .fetch_one(&state.db)
        .await?;
    Ok(result["items"].get(0).cloned())
}

fn unavailable() -> AppError {
    AppError::Conflict("This worker no longer matches the request. Refresh the worker list.".into())
}

pub(super) async fn validate(
    state: &AppState,
    tx: &mut Transaction<'_, Postgres>,
    booking: &PgRow,
    uid: Uuid,
) -> AppResult<(f64, f64, f64)> {
    let job = Job::read(booking)?;
    workers::require_instant_eligibility(tx, uid, job.requested())
        .await
        .map_err(|e| match e {
            AppError::Forbidden(_) => unavailable(),
            _ => e,
        })?;
    let (_, radius) = job
        .eligible(tx, &[uid], 0)
        .await?
        .pop()
        .ok_or_else(unavailable)?;

    // A direct lookup must use the same fresh heartbeat and explicit online
    // signal as automatic dispatch. A missing status is never "available".
    let ids = [uid.to_string()];
    let customer = job.customer.to_string();
    let (statuses, locations, rejected) =
        tokio::time::timeout(std::time::Duration::from_secs(3), async {
            tokio::try_join!(
                state.redis.mget_worker_statuses(&ids),
                state.redis.mget_worker_locations(&ids),
                state
                    .redis
                    .get_rejected_workers_for_job(&customer, &job.trade),
            )
        })
        .await
        .ok()
        .and_then(Result::ok)
        .ok_or_else(|| {
            AppError::ServiceUnavailable("Unable to verify live worker availability.".into())
        })?;
    if statuses.get(&ids[0]).map(String::as_str) != Some("available") || rejected.contains(&ids[0])
    {
        return Err(unavailable());
    }
    let coords = locations.get(&ids[0]).copied().ok_or_else(unavailable)?;
    let km = workers::dispatch_distance_km(job.site, coords, Some(radius), 1.0)
        .ok_or_else(unavailable)?;
    Ok((coords.0, coords.1, (km * 100.0).round() / 100.0))
}
