use super::catalog::read_config;
use crate::{
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};
use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::types::Json as DbJson;
use std::collections::HashMap;
use uuid::Uuid;

#[derive(Deserialize)]
pub(super) struct Filters {
    days: Option<i32>,
    module: Option<String>,
    status: Option<String>,
    page: Option<u32>,
    limit: Option<u32>,
}

impl Filters {
    fn days(&self) -> AppResult<i32> {
        let days = self.days.unwrap_or(30);
        if !(1..=365).contains(&days) {
            return Err(AppError::BadRequest("Choose 1 to 365 days".into()));
        }
        Ok(days)
    }
}

// Re-evaluate inactivity on every read. A failed submission is never an
// inferred abandonment, even when the admin shortens the threshold later.
const JOURNEYS: &str = r#"
    SELECT j.id, j.module, j.user_id, j.anonymous_hash,
        j.current_step, j.last_completed_step, j.started_at, j.last_activity_at,
        CASE WHEN j.status='IN_PROGRESS'
                 AND j.last_activity_at <= now() - make_interval(mins => $2)
             THEN 'INACTIVE' ELSE j.status END AS outcome
    FROM user_journeys j
    WHERE j.last_activity_at >= now() - make_interval(days => $3)
"#;

// Select by start date, not last activity. Returning to an old journey must
// not count it as a new start. Calendar days are in Gixbee's India time zone.
const WINDOW: &str = r#"
    AND j.started_at >= (((now() AT TIME ZONE 'Asia/Kolkata')::date
        - ($1::int - 1))::timestamp AT TIME ZONE 'Asia/Kolkata')
"#;

const LOG_ROW: &str = r#"
    jsonb_build_object(
        'id', p.id, 'userId', p.user_id, 'userName', nullif(trim(u.name),''),
        'module', p.module, 'status', p.outcome, 'currentStep', p.current_step,
        'lastCompletedStep', p.last_completed_step, 'startedAt', p.started_at,
        'lastActivity', p.last_activity_at,
        'inactivityMinutes', greatest(0, floor(extract(epoch FROM now()-p.last_activity_at)/60))
    )
"#;

fn log_items() -> String {
    format!(
        r#"(SELECT coalesce(jsonb_agg({LOG_ROW} ORDER BY p.last_activity_at DESC, p.id DESC),'[]')
            FROM page p LEFT JOIN users u ON u.id=p.user_id)"#
    )
}

fn percent(part: i64, total: i64) -> f64 {
    if total == 0 {
        return 0.0;
    }
    (part as f64 * 10_000.0 / total as f64).round() / 100.0
}

#[derive(Default, Deserialize)]
struct Totals {
    users: i64,
    started: i64,
    completed: i64,
    completed_users: i64,
    in_progress: i64,
    inactive: i64,
    failed: i64,
}

impl Totals {
    fn metrics(&self, visits: i64) -> Value {
        json!({
            "visits":visits, "users":self.users, "started":self.started,
            "completed":self.completed, "completedUsers":self.completed_users,
            "incomplete":self.in_progress + self.inactive,
            "inProgress":self.in_progress, "inactive":self.inactive, "failed":self.failed,
            "completionRate":percent(self.completed, self.started),
            "dropoffRate":percent(self.inactive, self.started)
        })
    }
}

#[derive(Default, Deserialize)]
struct Step {
    hits: i64,
    users: i64,
    reached: i64,
    advanced: i64,
    inactive: i64,
    failed: i64,
}

pub(super) async fn analytics(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filters): Query<Filters>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "user-journeys")?;
    let days = filters.days()?;
    let config = read_config(&state.db).await?;
    let order: Vec<_> = config
        .modules
        .iter()
        .flat_map(|m| m.events.iter().map(move |e| format!("{}:{}", m.key, e.key)))
        .collect();

    // Use a single snapshot for all panels. Collapse repeated touchpoints
    // before counting funnel reach. A later successful milestone also counts
    // when fields arrive out of catalogue order (e.g. inline document upload
    // before submitting details). A failed call or simply going back does not.
    let sql = format!(
        r#"WITH cohort AS ({JOURNEYS} {WINDOW}),
        totals AS (
            SELECT module, count(*) AS started,
                count(DISTINCT (user_id, anonymous_hash)) AS users,
                count(DISTINCT (user_id, anonymous_hash)) FILTER (WHERE outcome='COMPLETED') AS completed_users,
                count(*) FILTER (WHERE outcome='COMPLETED') AS completed,
                count(*) FILTER (WHERE outcome='IN_PROGRESS') AS in_progress,
                count(*) FILTER (WHERE outcome='INACTIVE') AS inactive,
                count(*) FILTER (WHERE outcome='FAILED') AS failed
            FROM cohort GROUP BY GROUPING SETS ((module), ())
        ), ordered AS (
            SELECT e.journey_id, e.event, e.status, k.ordinal,
                max(k.ordinal) FILTER (WHERE e.status<>'FAILED') OVER later AS furthest,
                bool_or(e.last_completed_step=e.event) FILTER (WHERE e.status<>'FAILED')
                    OVER later AS milestone
            FROM user_journey_events e JOIN cohort c ON c.id=e.journey_id
            JOIN unnest($4::text[]) WITH ORDINALITY AS k(code,ordinal)
                ON k.code = c.module || ':' || e.event
            WINDOW later AS (PARTITION BY e.journey_id ORDER BY e.occurred_at DESC, e.id DESC
                ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)
        ), reached AS (
            SELECT journey_id, event, count(*) AS hits, bool_or(status='FAILED') AS failed,
                bool_or(milestone OR furthest>ordinal) AS advanced
            FROM ordered GROUP BY journey_id, event
        ), steps AS (
            SELECT c.module, r.event, sum(r.hits)::bigint AS hits,
                count(DISTINCT (c.user_id, c.anonymous_hash)) AS users, count(*) AS reached,
                count(*) FILTER (WHERE c.outcome='COMPLETED'
                    OR (c.current_step<>r.event AND r.advanced)) AS advanced,
                count(*) FILTER (WHERE c.outcome='INACTIVE' AND c.current_step=r.event) AS inactive,
                count(*) FILTER (WHERE r.failed) AS failed
            FROM reached r JOIN cohort c ON c.id=r.journey_id
            GROUP BY c.module, r.event
        ), daily AS (
            SELECT (started_at AT TIME ZONE 'Asia/Kolkata')::date AS day, count(*) AS started,
                count(*) FILTER (WHERE outcome='COMPLETED') AS completed
            FROM cohort GROUP BY 1
        ), dates AS (
            SELECT (now() AT TIME ZONE 'Asia/Kolkata')::date - n AS day
            FROM generate_series(0,$1::int - 1) AS days(n)
        ), page AS (
            SELECT * FROM cohort WHERE outcome='INACTIVE'
            ORDER BY last_activity_at DESC, id DESC LIMIT 5
        )
        SELECT
            (SELECT jsonb_object_agg(coalesce(module,''), to_jsonb(t)) FROM totals t),
            (SELECT coalesce(jsonb_object_agg(module || ':' || event, to_jsonb(s)), '{{}}') FROM steps s),
            (SELECT jsonb_agg(jsonb_build_object('date', day, 'started', coalesce(started,0),
                'completed', coalesce(completed,0)) ORDER BY day)
             FROM dates LEFT JOIN daily USING (day)),
            {items}"#,
        items = log_items()
    );
    type Report = (
        DbJson<HashMap<String, Totals>>,
        DbJson<HashMap<String, Step>>,
        Value,
        Value,
    );
    let (DbJson(mut totals), DbJson(mut steps), trend, recent) = sqlx::query_as::<_, Report>(&sql)
        .bind(days)
        .bind(config.inactivity_minutes)
        .bind(config.retention_days)
        .bind(order)
        .fetch_one(&state.db)
        .await?;
    // Always return the complete ordered catalogue, including empty modules,
    // disabled steps with historical observations and zero-denominator steps.
    let mut modules = Vec::new();
    let mut visits = 0;
    for module in &config.modules {
        let mut funnel = Vec::new();
        let mut entries = 0;
        for event in &module.events {
            let key = format!("{}:{}", module.key, event.key);
            let step = steps.remove(&key).unwrap_or_default();
            if event.key == "entered" {
                entries = step.hits;
            }
            funnel.push(json!({
                "event":event.key, "users":step.users, "reached":step.reached,
                "advanced":step.advanced, "inactive":step.inactive, "failed":step.failed,
                "conversionRate":percent(step.advanced, step.reached),
                "dropoffRate":percent(step.inactive, step.reached)
            }));
        }
        visits += entries;
        let mut metrics = totals
            .remove(&module.key)
            .unwrap_or_default()
            .metrics(entries);
        metrics["module"] = json!(module.key);
        metrics["steps"] = Value::Array(funnel);
        modules.push(metrics);
    }
    let overall = totals.remove("").unwrap_or_default().metrics(visits);
    Ok(Json(json!({
        "days":days, "thresholdMinutes":config.inactivity_minutes, "overall":overall,
        "modules":modules, "trend":trend, "recent":recent
    })))
}

pub(super) async fn logs(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filters): Query<Filters>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "user-journeys")?;
    let days = filters.days()?;
    let config = read_config(&state.db).await?;
    let page = i64::from(filters.page.unwrap_or(1).max(1));
    let limit = i64::from(filters.limit.unwrap_or(20).clamp(1, 100));
    let module = filters.module.filter(|s| !s.is_empty());
    let status = filters.status.filter(|s| !s.is_empty());
    if module
        .as_ref()
        .is_some_and(|key| !config.modules.iter().any(|m| m.key == *key))
    {
        return Err(AppError::BadRequest("Unknown module".into()));
    }
    if !matches!(
        status.as_deref(),
        None | Some("IN_PROGRESS" | "INACTIVE" | "COMPLETED" | "FAILED")
    ) {
        return Err(AppError::BadRequest("Unknown journey status".into()));
    }
    let sql = format!(
        r#"WITH cohort AS ({JOURNEYS} {WINDOW} AND ($4::text IS NULL OR j.module=$4)),
        filtered AS NOT MATERIALIZED (
            SELECT * FROM cohort WHERE ($5::text IS NULL OR outcome=$5)
        ), page AS (
            SELECT * FROM filtered ORDER BY last_activity_at DESC, id DESC LIMIT $6 OFFSET $7
        )
        SELECT (SELECT count(*) FROM filtered), {items}"#,
        items = log_items()
    );
    let (total, items): (i64, Value) = sqlx::query_as(&sql)
        .bind(days)
        .bind(config.inactivity_minutes)
        .bind(config.retention_days)
        .bind(module)
        .bind(status)
        .bind(limit)
        .bind((page - 1) * limit)
        .fetch_one(&state.db)
        .await?;
    Ok(Json(
        json!({"page":page,"limit":limit,"total":total,"items":items}),
    ))
}

pub(super) async fn detail(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "user-journeys")?;
    let config = read_config(&state.db).await?;
    let sql = format!(
        r#"WITH journey AS ({JOURNEYS} AND j.id=$1)
        SELECT {LOG_ROW} || jsonb_build_object('events', (
            SELECT coalesce(jsonb_agg(jsonb_build_object(
                'sessionId', e.session_id, 'event', e.event, 'currentStep', e.event,
                'timestamp', e.occurred_at, 'lastCompletedStep', e.last_completed_step,
                -- Resolve the original picker ID even if the skill has since been deactivated.
                'selection', CASE
                    WHEN e.event NOT IN ('skill_selected', 'skill_added') THEN e.selection
                    WHEN e.selection='OTHER' THEN 'Other'
                    WHEN pg_input_is_valid(e.selection, 'uuid') THEN coalesce((
                        SELECT concat_ws(' · ', nullif(trim(m.category), ''), m.label)
                        FROM master_entries m
                        WHERE m.id=e.selection::uuid AND m.type='PRO_SUB_SKILL'
                    ), 'Skill unavailable')
                    ELSE e.selection
                END,
                'platform', e.platform, 'device', e.device,
                'failed', e.status='FAILED', 'status', e.status
            ) ORDER BY e.occurred_at, e.id),'[]')
            FROM user_journey_events e WHERE e.journey_id=p.id
        ))
        FROM journey p LEFT JOIN users u ON u.id=p.user_id"#
    );
    let row = sqlx::query_scalar::<_, Value>(&sql)
        .bind(id)
        .bind(config.inactivity_minutes)
        .bind(config.retention_days)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(|| AppError::NotFound("Journey unavailable".into()))?;
    Ok(Json(row))
}
