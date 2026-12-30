use std::time::Duration;

use rust_decimal::prelude::{FromPrimitive, ToPrimitive};
use sqlx::Row;
use tracing::{info, warn};
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::hiring::ELIGIBLE_EMPLOYERS;
use crate::state::AppState;

pub const BATCH_SIZES: [i32; 3] = [40, 20, 15];

// A candidate can respond only once per request. Decisions made by the
// employer don't undo interest. A withdrawal after the cutoff must not change
// the bill even if the scheduler is catching up after downtime.
pub(super) const INTERESTED_COUNT: &str = include_str!("interested_count.sql");

#[derive(Clone)]
pub(super) struct EmployerSalary {
    pub salary_min: f64,
    pub salary_max: f64,
    pub salary_negotiable: bool,
}

pub(super) struct MatchedPreference {
    preference_id: Uuid,
    user_id: Uuid,
}

pub fn schedule_hiring_engine(state: AppState, request_id: String) {
    // Immediate wake-up is only an optimization. The database poller recovers every pending batch.
    tokio::spawn(async move {
        if let Err(e) = send_batch(&state, &request_id, 0).await {
            warn!("hiring initial batch: {}", e);
        }
    });
}

pub(super) fn refresh_employer(state: AppState, employer: Uuid, request: Uuid) {
    tokio::spawn(async move {
        let hint = serde_json::json!({"requestId":request});
        let _ = tokio::time::timeout(
            crate::redis::OPTIONAL_REDIS_TIMEOUT,
            state
                .realtime
                .emit_to_user(&employer.to_string(), "hiring_request", &hint),
        )
        .await;
    });
}

pub async fn run_scheduler(state: AppState) {
    let mut tick = tokio::time::interval(Duration::from_secs(30));
    loop {
        tick.tick().await;
        if let Err(e) = poll_due(&state).await {
            warn!("hiring scheduler: {}", e);
        }
        if let Err(e) = crate::messages::cleanup_job_chats(&state).await {
            warn!("job chat cleanup: {}", e);
        }
        if let Err(e) = crate::hiring::cleanup_applications(&state).await {
            warn!("job application cleanup: {}", e);
        }
    }
}

pub(super) async fn poll_due(state: &AppState) -> AppResult<()> {
    // Disabled organisations still need their previous payments settled.
    // Only eligible employers can send a new batch to candidates.
    let rows = sqlx::query(&format!(
        r#"SELECT id,"batchesSent",cutoff<=NOW() AS expired
        FROM hiring_requests hr
        CROSS JOIN LATERAL (SELECT LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours') AS cutoff) t
        WHERE status='COLLECTING' AND (
          cutoff<=NOW() OR (
            NOT user_access_blocked("employerId",'hire_service')
            AND EXISTS (SELECT FROM {ELIGIBLE_EMPLOYERS} b
                        WHERE b.id=hr."businessId" AND b."ownerId"=hr."employerId")
            AND ("batchesSent"=0
              OR "batchesSent"=1 AND cutoff-INTERVAL '16 hours'<=NOW()
              OR "batchesSent"=2 AND cutoff-INTERVAL '6 hours'<=NOW())
            AND {INTERESTED_COUNT}<hr."targetInterested"))
        ORDER BY cutoff ASC LIMIT 100"#
    ))
    .fetch_all(&state.db)
    .await?;
    for row in rows {
        let id = row.get::<Uuid, _>("id").to_string();
        let result = if row.get::<bool, _>("expired") {
            finalize_request(state, &id).await
        } else {
            send_batch(state, &id, row.get::<i32, _>("batchesSent") as usize).await
        };
        if let Err(e) = result {
            warn!("hiring request {}: {}", id, e);
        }
    }
    Ok(())
}

pub async fn send_batch(state: &AppState, request_id: &str, batch_index: usize) -> AppResult<()> {
    let rid = Uuid::parse_str(request_id)?;
    let mut tx = state.db.begin().await?;
    let request = sqlx::query(&format!(
        r#"SELECT status::text AS status, "employerId", "businessId", "jobType", skills, "displayLocation" AS location,
                  "salaryOffered", "salaryMin", "salaryMax", "salaryNegotiable",
                  "employmentType"::text AS "employmentType", "experienceMinYears",
                  "targetInterested", "batchesSent", LEAST("deadlineAt","createdAt"+INTERVAL '24 hours') > NOW() AS open,
                  "positionId", "drivingPreferences", "specializationIds", "skillIds", "qualificationId",
                  "qualificationRequired", "salaryPeriod", "locationId", "languageIds",
                  hiring_post_modes("workModes", "workMode") AS modes,
                  "minimumMarksBps", "qualificationCourseStatus", "hiringTerms"
           FROM {} WHERE id = $1 AND NOT user_access_blocked("employerId",'hire_service')
           FOR UPDATE SKIP LOCKED"#,
        super::eligible_requests()
    ))
    .bind(rid)
    .fetch_optional(&mut *tx)
    .await?;

    let request = match request {
        Some(r) => r,
        None => return Ok(()),
    };
    if request.get::<String, _>("status") != "COLLECTING"
        || !request.get::<bool, _>("open")
        || request.get::<i32, _>("batchesSent") != batch_index as i32
        || batch_index >= BATCH_SIZES.len()
    {
        return Ok(());
    }

    let interested: i32 = sqlx::query_scalar(&format!(
        r#"SELECT {INTERESTED_COUNT} FROM hiring_requests hr WHERE id=$1"#
    ))
    .bind(rid)
    .fetch_one(&mut *tx)
    .await?;
    let target = request.get::<i32, _>("targetInterested");
    if interested >= target {
        return Ok(());
    }

    let employer_id = request.get::<Uuid, _>("employerId");
    let already_notified: Vec<Uuid> =
        sqlx::query_scalar(r#"SELECT "candidateId" FROM hiring_interests WHERE "requestId" = $1"#)
            .bind(rid)
            .fetch_all(&mut *tx)
            .await?;

    let batch_size = BATCH_SIZES
        .get(batch_index)
        .copied()
        .unwrap_or(BATCH_SIZES[BATCH_SIZES.len() - 1]);

    let salary = employer_salary_from_row(&request);
    let employment_type = request.get::<Option<String>, _>("employmentType");
    let experience_min = request.get::<i32, _>("experienceMinYears");
    let location = request.get::<Option<String>, _>("location");

    let position_id = request
        .try_get::<Option<String>, _>("positionId")
        .ok()
        .flatten();
    let driving_preferences: Vec<String> = request.try_get("drivingPreferences")?;
    let specialization_ids = split_ids(
        request
            .try_get::<String, _>("specializationIds")
            .unwrap_or_default(),
    );
    let skill_ids = split_ids(request.try_get::<String, _>("skillIds").unwrap_or_default());
    let qualification_id = request
        .try_get::<Option<String>, _>("qualificationId")
        .ok()
        .flatten();
    let qualification_required = request
        .try_get::<bool, _>("qualificationRequired")
        .unwrap_or(false);
    let qualification_course_status: Option<String> = request.get("qualificationCourseStatus");
    let hiring_terms: Option<sqlx::types::Json<super::terms::HiringTerms>> =
        request.try_get("hiringTerms")?;
    let salary_period = request
        .try_get::<String, _>("salaryPeriod")
        .unwrap_or_else(|_| "MONTHLY".into());
    let location_id = request
        .try_get::<Option<String>, _>("locationId")
        .ok()
        .flatten();
    let work_modes = request.get::<Vec<String>, _>("modes");
    let language_ids = split_ids(
        request
            .try_get::<String, _>("languageIds")
            .unwrap_or_default(),
    );
    let query = MatchQuery {
        business_id: request.get("businessId"),
        position_id: position_id.as_deref(),
        driving_preferences: &driving_preferences,
        job_type: &request.get::<String, _>("jobType"),
        specialization_ids: &specialization_ids,
        skill_ids: &skill_ids,
        qualification_id: qualification_id.as_deref(),
        qualification_required,
        minimum_marks_bps: request.get("minimumMarksBps"),
        qualification_course_status: qualification_course_status.as_deref(),
        hiring_terms: hiring_terms.as_ref().map(|terms| &terms.0),
        salary_period: &salary_period,
        salary: &salary,
        employment_type: employment_type.as_deref(),
        location_id: location_id.as_deref(),
        location_text: location.as_deref(),
        experience_min,
        work_modes: &work_modes,
        language_ids: &language_ids,
    };
    let matches =
        find_matching_preferences(state, &query, employer_id, &already_notified, batch_size)
            .await?;

    if matches.is_empty() {
        info!(
            "[Hiring {}] batch {}: no fresh matches",
            request_id, batch_index
        );
    }

    let mut notified = 0;
    for m in &matches {
        // Ranking ran outside this transaction. Recheck and lock the specific
        // preference until both the invitation and its notification commit.
        let inserted = sqlx::query(concat!(
            r#"INSERT INTO hiring_interests (id, "requestId", "candidateId", "preferenceId", response, "notifiedAt")
               SELECT $1, $2, p."userId", p.id, 'PENDING', NOW()
               FROM job_preferences p JOIN hiring_requests hr ON hr.id=$2
               "#,
            include_str!("stored_opening.sql"),
            include_str!("work_location.sql"),
            include_str!("eligible_profile.sql"),
            r#"
                 AND p."userId"=$3 AND p.id=$4
                 AND hr.status='COLLECTING'
                 AND LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours')>statement_timestamp()
               FOR SHARE OF p
               ON CONFLICT ("requestId", "candidateId") DO NOTHING"#
        ))
        .bind(Uuid::new_v4())
        .bind(rid)
        .bind(m.user_id)
        .bind(m.preference_id)
        .execute(&mut *tx)
        .await?;
        if inserted.rows_affected() == 0 {
            continue;
        }
        notified += 1;
        crate::outbox::notify(
            &mut tx,
            rid,
            m.user_id,
            &format!("New {} opening", request.get::<String, _>("jobType")),
            &format!(
                "{} · {} — tap Interested if you want this job.",
                format_salary_label(&salary, &salary_period),
                location.as_deref().unwrap_or("your area")
            ),
            serde_json::json!({"type":"hiring_offer","requestId":request_id}),
        )
        .await?;
    }

    sqlx::query(
        r#"UPDATE hiring_requests SET "batchesSent" = COALESCE("batchesSent", 0) + 1 WHERE id = $1"#,
    )
    .bind(rid)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;

    info!(
        "[Hiring {}] batch {}: notified {} candidates",
        request_id, batch_index, notified
    );
    Ok(())
}

pub async fn finalize_request(state: &AppState, request_id: &str) -> AppResult<()> {
    finish_request(state, Uuid::parse_str(request_id)?, Finish::Deadline).await
}

pub async fn maybe_deliver_on_response(state: &AppState, request_id: Uuid) -> AppResult<()> {
    finish_request(state, request_id, Finish::Response).await
}

pub(super) async fn close_request(
    state: &AppState,
    request_id: Uuid,
    employer_id: Uuid,
) -> AppResult<()> {
    finish_request(state, request_id, Finish::Manual(employer_id)).await
}

enum Finish {
    Deadline,
    Response,
    Manual(Uuid),
}

/// Quote the same credit for the live preview and the final wallet write.
/// The fee is the original reservation, even if package pricing has changed.
pub(super) fn refundable_coins(
    fee: rust_decimal::Decimal,
    package: Option<i32>,
    count: i32,
    expired: bool,
) -> rust_decimal::Decimal {
    use rust_decimal::Decimal;
    match package {
        Some(size) if size > 0 => {
            let unused = (size - count).max(0);
            (fee * Decimal::from(unused) / Decimal::from(size)).round_dp(2)
        }
        // Legacy vacancy fees only guaranteed a return for no responses.
        None if expired && count == 0 => fee,
        _ => Decimal::ZERO,
    }
}

async fn finish_request(state: &AppState, request_id: Uuid, reason: Finish) -> AppResult<()> {
    let mut tx = state.db.begin().await?;
    let closing_user = match reason {
        Finish::Manual(id) => Some(id),
        _ => None,
    };
    // Every response, withdrawal, manual close and scheduled settlement locks
    // this request first. Never adjust a wallet for a previously settled row.
    let row = sqlx::query(&format!(
        r#"SELECT "employerId","jobType",status::text AS status,"feeAmount","targetInterested",
        "candidatePackage",
        EXISTS (SELECT FROM {ELIGIBLE_EMPLOYERS} b WHERE b.id=r."businessId"
                    AND b."ownerId"=r."employerId") AS eligible
        FROM hiring_requests r WHERE id=$1 AND ($2::uuid IS NULL OR "employerId"=$2)
        FOR UPDATE"#
    ))
    .bind(request_id)
    .bind(closing_user)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some(employer_id) = closing_user {
        match row
            .as_ref()
            .filter(|r| r.get::<bool, _>("eligible"))
            .map(|r| r.get::<String, _>("status"))
            .as_deref()
        {
            Some("DELIVERED") => {
                sqlx::query(r#"UPDATE hiring_requests SET status='CLOSED',"updatedAt"=statement_timestamp() WHERE id=$1"#)
                    .bind(request_id)
                    .execute(&mut *tx)
                    .await?;
                tx.commit().await?;
                refresh_employer(state.clone(), employer_id, request_id);
                return Ok(());
            }
            Some("COLLECTING") => {}
            _ => {
                return Err(AppError::BadRequest(
                    "This job cannot be closed in its current status".into(),
                ))
            }
        }
    }
    let Some(row) = row else {
        return Ok(());
    };
    if row.get::<String, _>("status") != "COLLECTING" {
        return Ok(());
    }

    // A separate statement sees responses committed while waiting for the
    // lock. Use the database clock and record the cutoff, not the poll time.
    let (count, expired, completed_at): (i32, bool, chrono::DateTime<chrono::Utc>) =
        sqlx::query_as(&format!(
            r#"SELECT {INTERESTED_COUNT}, cutoff<=statement_timestamp(), LEAST(cutoff,statement_timestamp())
               FROM hiring_requests hr
               CROSS JOIN LATERAL (SELECT LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours') AS cutoff) t
               WHERE id=$1"#
        ))
        .bind(request_id)
        .fetch_one(&mut *tx)
        .await?;
    let package: Option<i32> = row.get("candidatePackage");
    let manual = closing_user.is_some();
    if !expired && !manual {
        if matches!(reason, Finish::Deadline) || count < row.get::<i32, _>("targetInterested") {
            return Ok(());
        }
        if package.is_some() {
            // The package is full. Hide remaining invitations, but keep the
            // collection open until its own deadline in case someone withdraws.
            tx.commit().await?;
            super::live_offers::refresh_candidates(state.clone(), request_id, true);
            return Ok(());
        }
    }
    let employer_id: Uuid = row.get("employerId");
    let fee = row.get::<rust_decimal::Decimal, _>("feeAmount");
    let coins = refundable_coins(fee, package, count, expired);
    if coins > rust_decimal::Decimal::ZERO {
        sqlx::query(
            r#"UPDATE users SET "hiringCreditBalance" = "hiringCreditBalance" + $2
               WHERE id=$1"#,
        )
        .bind(employer_id)
        .bind(coins)
        .execute(&mut *tx)
        .await?;
    }
    sqlx::query(
        r#"UPDATE hiring_requests SET status=$2::hiring_requests_status_enum,
        "noResponseCredit"=$3,"settledInterested"=$4,"deliveredAt"=$5,
        "updatedAt"=statement_timestamp() WHERE id=$1"#,
    )
    .bind(request_id)
    .bind(if manual { "CLOSED" } else { "DELIVERED" })
    .bind(coins)
    .bind(count)
    .bind(completed_at)
    .execute(&mut *tx)
    .await?;

    if !coins.is_zero() || (!manual && row.get::<bool, _>("eligible")) {
        let job_type = row.get::<String, _>("jobType");
        let summary = format!(
            "{count} interested candidate{} for {job_type}.",
            if count == 1 { "" } else { "s" }
        );
        let (title, body) = if coins > rust_decimal::Decimal::ZERO {
            (
                "Hiring Coins credited",
                format!(
                    "{summary} {} Hiring Coins used, {} returned to your wallet.",
                    (fee - coins).normalize(),
                    coins.normalize()
                ),
            )
        } else {
            (
                "Your candidate shortlist is ready",
                format!("{summary} Review and shortlist in the app."),
            )
        };
        crate::outbox::notify(
            &mut tx,
            request_id,
            employer_id,
            title,
            &body,
            serde_json::json!({
                "type":"hiring_delivered",
                "requestId":request_id,
                "hiringCoinsReturned":coins.to_f64()
            }),
        )
        .await?;
    }
    tx.commit().await?;
    refresh_employer(state.clone(), employer_id, request_id);
    if !manual {
        super::live_offers::refresh_candidates(state.clone(), request_id, true);
    }
    Ok(())
}

pub struct MatchQuery<'a> {
    pub business_id: Uuid,
    pub position_id: Option<&'a str>,
    pub driving_preferences: &'a [String],
    pub job_type: &'a str,
    pub specialization_ids: &'a [String],
    pub skill_ids: &'a [String],
    pub qualification_id: Option<&'a str>,
    pub qualification_required: bool,
    pub minimum_marks_bps: Option<i32>,
    pub qualification_course_status: Option<&'a str>,
    pub(super) hiring_terms: Option<&'a super::terms::HiringTerms>,
    pub salary_period: &'a str,
    pub salary: &'a EmployerSalary,
    pub employment_type: Option<&'a str>,
    pub location_id: Option<&'a str>,
    pub location_text: Option<&'a str>,
    pub experience_min: i32,
    pub work_modes: &'a [String],
    pub language_ids: &'a [String],
}

fn split_ids(value: String) -> Vec<String> {
    value
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect()
}

// Use the same eligibility checks for an estimate, a ranked invitation and
// the saved request behind a notification. Only ranking needs scoring.
const ELIGIBLE_PREFERENCES: &str = concat!(
    r#"
    CROSS JOIN (SELECT
        $1::int AS experience_min, $2::uuid[] AS excluded, $3::text AS salary_period,
        $4::numeric AS salary_max, $5::numeric AS salary_floor, $6::text AS employment,
        $7::text AS position_id, $8::text AS job_title, $9::text[] AS specializations,
        $10::boolean AS qualification_required, $11::text AS qualification_id,
        $12::text AS place_id, $13::text AS place_text, $14::text[] AS modes,
        $15::int AS marks, $16::text AS course_status, $17::jsonb AS terms, $18::text[] AS driving, $19::uuid AS business_id,
        NOT EXISTS (SELECT FROM hiring_positions WHERE id=$7 AND NOT is_work_mode_applicable)
            AS mode_applicable) opening
    "#,
    include_str!("work_location.sql"),
    include_str!("eligible_profile.sql"),
);

pub(super) async fn find_matching_preferences(
    state: &AppState,
    query: &MatchQuery<'_>,
    employer_id: Uuid,
    exclude_user_ids: &[Uuid],
    limit: i32,
) -> AppResult<Vec<MatchedPreference>> {
    let sql = format!(
        r#"SELECT id, "userId" FROM (
        SELECT DISTINCT ON (p."userId")
          p.id,
          p."userId",
          (
            SELECT COUNT(*) FROM unnest(string_to_array(COALESCE(p."skillIds",''), ',')) AS skill
            WHERE btrim(skill) <> '' AND btrim(skill) = ANY($20)
          ) AS skill_score,
          (
            SELECT COUNT(*) FROM unnest($21::text[]) AS want
            WHERE btrim(want) <> '' AND (
              CASE WHEN candidate."jobMatchingDetails" IS NOT NULL THEN
                (candidate."jobMatchingDetails"->'languageIds') ? btrim(want)
              ELSE (btrim(want) = ANY(string_to_array(COALESCE(p."languageIds", ''), ','))
              OR btrim(want) = ANY(string_to_array(COALESCE(t."languageIds", ''), ','))
              OR EXISTS (
                SELECT 1 FROM hiring_languages hl
                WHERE hl.id = btrim(want) AND hl."isActive"
                  AND POSITION(LOWER(hl.label) IN LOWER(COALESCE(w.languages, ''))) > 0
              )) END
            )
          ) AS lang_score,
          CASE COALESCE(
            CASE WHEN p."seekerDetails" IS NULL THEN t.availability ELSE p."noticePeriod"::text END,
            'IMMEDIATE')
            WHEN 'IMMEDIATE' THEN 0 WHEN 'DAYS_7' THEN 1 ELSE 2 END AS avail_rank,
          COALESCE(ranked.priority, 1) AS location_rank,
          COALESCE(career.active, false) AS career_priority,
          p."createdAt" AS pref_created
        FROM job_preferences p
        LEFT JOIN worker_profiles w ON w."userId" = p."userId"
{ELIGIBLE_PREFERENCES}
        ORDER BY p."userId",
          location_rank ASC,
          skill_score DESC,
          lang_score DESC,
          avail_rank ASC,
          pref_created ASC,
          p.id ASC
        ) best
        ORDER BY career_priority DESC, location_rank ASC, skill_score DESC, lang_score DESC, avail_rank ASC, pref_created ASC, id ASC
        LIMIT $22"#
    );
    let rows = matching_query(&sql, query, employer_id, exclude_user_ids)
        .bind(query.skill_ids)
        .bind(query.language_ids)
        .bind(i64::from(limit.max(1)))
        .fetch_all(&state.db)
        .await?;
    Ok(rows
        .iter()
        .map(|row| MatchedPreference {
            preference_id: row.get("id"),
            user_id: row.get("userId"),
        })
        .collect())
}

pub(super) async fn count_matching_preferences(
    state: &AppState,
    query: &MatchQuery<'_>,
    employer_id: Uuid,
) -> AppResult<i64> {
    let sql = format!(
        r#"SELECT COUNT(DISTINCT p."userId") AS count FROM job_preferences p {ELIGIBLE_PREFERENCES}"#
    );
    let row = matching_query(&sql, query, employer_id, &[])
        .fetch_one(&state.db)
        .await?;
    Ok(row.try_get("count")?)
}

fn matching_query<'a>(
    sql: &'a str,
    query: &MatchQuery<'a>,
    employer_id: Uuid,
    exclude_user_ids: &[Uuid],
) -> sqlx::query::Query<'a, sqlx::Postgres, sqlx::postgres::PgArguments> {
    let excluded = exclude_user_ids
        .iter()
        .copied()
        .chain(std::iter::once(employer_id))
        .collect::<Vec<_>>();
    let salary_floor = if query.salary.salary_negotiable {
        0.0
    } else {
        query.salary.salary_min
    };
    // Use the same precision as the saved expected salary at both endpoints.
    let amount = |value| {
        rust_decimal::Decimal::from_f64(value)
            .unwrap_or_default()
            .round_dp(2)
    };
    sqlx::query(sql)
        .bind(query.experience_min.max(0))
        .bind(excluded)
        .bind(query.salary_period)
        .bind(amount(query.salary.salary_max))
        .bind(amount(salary_floor))
        .bind(query.employment_type)
        .bind(query.position_id)
        .bind(query.job_type.trim())
        .bind(query.specialization_ids)
        .bind(query.qualification_required)
        .bind(query.qualification_id)
        .bind(query.location_id)
        .bind(query.location_text.unwrap_or("").trim().to_lowercase())
        .bind(query.work_modes)
        .bind(query.minimum_marks_bps)
        .bind(query.qualification_course_status)
        .bind(query.hiring_terms.map(sqlx::types::Json))
        .bind(query.driving_preferences)
        .bind(query.business_id)
}

fn employer_salary_from_row(row: &sqlx::postgres::PgRow) -> EmployerSalary {
    let salary_max = row
        .try_get::<Option<rust_decimal::Decimal>, _>("salaryMax")
        .ok()
        .flatten()
        .and_then(|d| d.to_f64())
        .unwrap_or(0.0);
    let salary_offered = row
        .try_get::<Option<rust_decimal::Decimal>, _>("salaryOffered")
        .ok()
        .flatten()
        .and_then(|d| d.to_f64())
        .unwrap_or(0.0);
    let salary_min = row
        .try_get::<Option<rust_decimal::Decimal>, _>("salaryMin")
        .ok()
        .flatten()
        .and_then(|d| d.to_f64())
        .unwrap_or(0.0);
    let max = if salary_max > 0.0 {
        salary_max
    } else {
        salary_offered
    };
    EmployerSalary {
        salary_min,
        salary_max: max,
        salary_negotiable: row.get::<bool, _>("salaryNegotiable"),
    }
}

fn format_salary_label(salary: &EmployerSalary, salary_period: &str) -> String {
    let suffix = match salary_period.trim().to_ascii_uppercase().as_str() {
        "HOURLY" => "/hour",
        "DAILY" => "/day",
        "WEEKLY" => "/week",
        "PER_JOB" => "/job",
        _ => "/month",
    };
    if salary.salary_min > 0.0 && salary.salary_min <= salary.salary_max {
        format!(
            "₹{}–₹{}{suffix}",
            salary.salary_min.round(),
            salary.salary_max.round()
        )
    } else {
        format!("₹{}{suffix}", salary.salary_max.round())
    }
}
