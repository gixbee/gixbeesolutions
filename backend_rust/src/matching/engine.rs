use std::time::Duration;

use rust_decimal::prelude::ToPrimitive;
use sqlx::Row;
use tracing::{info, warn};
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::hiring::ELIGIBLE_EMPLOYERS;
use crate::state::AppState;

pub const BATCH_SIZES: [i32; 3] = [40, 20, 15];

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

pub async fn run_scheduler(state: AppState) {
    let mut tick = tokio::time::interval(Duration::from_secs(30));
    loop {
        tick.tick().await;
        if let Err(e) = poll_due(&state).await {
            warn!("hiring scheduler: {}", e);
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
        r#"SELECT id,"batchesSent","deadlineAt"<=NOW() AS expired
        FROM hiring_requests r WHERE status='COLLECTING' AND (
          "deadlineAt"<=NOW() OR (
            NOT user_access_blocked("employerId",'hire_service')
            AND EXISTS (SELECT FROM {ELIGIBLE_EMPLOYERS} b
                        WHERE b.id=r."businessId" AND b."ownerId"=r."employerId")
            AND ("batchesSent"=0
              OR "batchesSent"=1 AND "deadlineAt"-INTERVAL '16 hours'<=NOW()
              OR "batchesSent"=2 AND "deadlineAt"-INTERVAL '6 hours'<=NOW())))
        ORDER BY "deadlineAt" ASC LIMIT 100"#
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
        r#"SELECT status::text AS status, "employerId", "jobType", skills, location,
                  "salaryOffered", "salaryMin", "salaryMax", "salaryNegotiable",
                  "employmentType"::text AS "employmentType", "experienceMinYears",
                  "targetInterested", "batchesSent", "deadlineAt" > NOW() AS open,
                  "positionId", "specializationIds", "skillIds", "qualificationId",
                  "qualificationRequired", "salaryPeriod", "locationId", "workMode", "languageIds",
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

    let interested = count_interested(state, rid).await?;
    let target = request.get::<i32, _>("targetInterested");
    if interested >= i64::from(target) {
        return Ok(());
    }

    let employer_id = request.get::<Uuid, _>("employerId");
    let already_notified: Vec<Uuid> =
        sqlx::query_scalar(r#"SELECT "candidateId" FROM hiring_interests WHERE "requestId" = $1"#)
            .bind(rid)
            .fetch_all(&state.db)
            .await?;

    let batch_size = BATCH_SIZES
        .get(batch_index)
        .copied()
        .unwrap_or(BATCH_SIZES[BATCH_SIZES.len() - 1]);

    let salary = employer_salary_from_row(&request);
    let skills = crate::common::pg::string_list(&request, "skills");
    let employment_type = request.get::<Option<String>, _>("employmentType");
    let experience_min = request.get::<i32, _>("experienceMinYears");
    let location = request.get::<Option<String>, _>("location");

    let position_id = request
        .try_get::<Option<String>, _>("positionId")
        .ok()
        .flatten();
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
    let work_mode = request
        .try_get::<String, _>("workMode")
        .unwrap_or_else(|_| "ONSITE".into());
    let language_ids = split_ids(
        request
            .try_get::<String, _>("languageIds")
            .unwrap_or_default(),
    );
    let query = MatchQuery {
        position_id: position_id.as_deref(),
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
        work_mode: &work_mode,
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
        let inserted = sqlx::query(
            r#"INSERT INTO hiring_interests (id, "requestId", "candidateId", "preferenceId", response, "notifiedAt")
               SELECT $1, $2, p."userId", p.id, 'PENDING', NOW()
               FROM job_preferences p
               WHERE p."userId"=$3 AND p.id=$4 AND p."isActive" AND NOT p."matchingPaused"
               FOR SHARE OF p
               ON CONFLICT ("requestId", "candidateId") DO NOTHING"#,
        )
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
    finish_request(state, Uuid::parse_str(request_id)?, true).await
}

pub async fn maybe_deliver_on_response(state: &AppState, request_id: Uuid) -> AppResult<()> {
    finish_request(state, request_id, false).await
}

async fn finish_request(state: &AppState, request_id: Uuid, at_deadline: bool) -> AppResult<()> {
    let mut tx = state.db.begin().await?;
    let row = sqlx::query(&format!(
        r#"SELECT "employerId","jobType",status::text AS status,"feeAmount","targetInterested",
        "candidatePackage", "deadlineAt"<=NOW() AS expired,
        EXISTS (SELECT FROM {ELIGIBLE_EMPLOYERS} b WHERE b.id=r."businessId"
                    AND b."ownerId"=r."employerId") AS eligible
        FROM hiring_requests r WHERE id=$1 FOR UPDATE"#
    ))
    .bind(request_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(row) = row else {
        return Ok(());
    };
    if row.get::<String, _>("status") != "COLLECTING" {
        return Ok(());
    }
    let expired = row.get::<bool, _>("expired");
    if at_deadline && !expired {
        return Ok(());
    }
    let count: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*) FROM hiring_interests WHERE "requestId"=$1 AND response='INTERESTED'"#,
    )
    .bind(request_id)
    .fetch_one(&mut *tx)
    .await?;
    if !expired && count < i64::from(row.get::<i32, _>("targetInterested")) {
        return Ok(());
    }
    // The request row is locked until the balance, request and notification
    // commit together. Another scheduler run will see DELIVERED and exit.
    let employer_id: Uuid = row.get("employerId");
    let fee = row.get::<rust_decimal::Decimal, _>("feeAmount");
    let coins = match (expired, row.get::<Option<i32>, _>("candidatePackage")) {
        (true, Some(package)) if package > 0 => {
            let unused = (i64::from(package) - count).max(0);
            (fee * rust_decimal::Decimal::from(unused) / rust_decimal::Decimal::from(package))
                .round_dp(2)
        }
        (true, None) if count == 0 => fee,
        _ => rust_decimal::Decimal::ZERO,
    };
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
        r#"UPDATE hiring_requests SET status='DELIVERED'::hiring_requests_status_enum,
        "noResponseCredit"=$2,"deliveredAt"=NOW(),"updatedAt"=NOW() WHERE id=$1"#,
    )
    .bind(request_id)
    .bind(coins)
    .execute(&mut *tx)
    .await?;
    if !row.get::<bool, _>("eligible") && coins.is_zero() {
        tx.commit().await?;
        return Ok(());
    }
    let job_type = row.get::<String, _>("jobType");
    let (title, body) = if coins > rust_decimal::Decimal::ZERO {
        (
            "Hiring Coins credited",
            format!(
                "No candidates expressed interest in {job_type}. {} Hiring Coins are available for your next request.",
                coins.normalize()
            ),
        )
    } else {
        (
            "Your candidate shortlist is ready",
            format!(
                "{} interested candidate{} for {} — review and shortlist in the app.",
                count,
                if count == 1 { "" } else { "s" },
                job_type
            ),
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
    tx.commit().await?;
    Ok(())
}

async fn count_interested(state: &AppState, request_id: Uuid) -> AppResult<i64> {
    let count: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*)::bigint FROM hiring_interests
           WHERE "requestId" = $1 AND response::text = 'INTERESTED'"#,
    )
    .bind(request_id)
    .fetch_one(&state.db)
    .await?;
    Ok(count)
}

pub struct MatchQuery<'a> {
    pub position_id: Option<&'a str>,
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
    pub work_mode: &'a str,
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

// Compare the cosine of the central angle against the allowed radius
// (same 6371 km sphere as the board). This also works without PostGIS.
const MATCHING_SQL: &str = r#"SELECT id, "userId" FROM (
        SELECT DISTINCT ON (p."userId")
          p.id,
          p."userId",
          (
            SELECT COUNT(*) FROM unnest(string_to_array(COALESCE(p."skillIds",''), ',')) AS skill
            WHERE btrim(skill) <> '' AND btrim(skill) = ANY($14)
          ) AS skill_score,
          (
            SELECT COUNT(*) FROM unnest($17::text[]) AS want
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
        JOIN users candidate ON candidate.id = p."userId"
        LEFT JOIN LATERAL (
            SELECT true AS active FROM platform_plan_grants g
            WHERE g.user_id=p."userId" AND g.family='CAREER' AND g.valid_until>NOW()
            LIMIT 1
        ) career ON true
        LEFT JOIN talent_profiles t ON t."userId" = p."userId"
        LEFT JOIN worker_profiles w ON w."userId" = p."userId"
        LEFT JOIN LATERAL (
          SELECT min(place.priority) AS priority
          FROM jsonb_array_elements(COALESCE(p."seekerDetails"->'locations', '[]'::jsonb))
            WITH ORDINALITY AS place(item, priority)
          JOIN hiring_locations cand ON cand.id = place.item->>'id'
          LEFT JOIN hiring_locations req ON req.id = $12
          WHERE $16 = 'REMOTE'
             OR ($12::text IS NULL AND (
                 $13 = '' OR POSITION($13 IN LOWER(place.item->>'label')) > 0
             ))
             OR req.id = cand.id
             OR (p."seekerDetails"->>'travelRadiusKm' IS NULL AND req."districtId" IS NOT NULL AND req."districtId" = cand."districtId")
             OR (req.lat IS NOT NULL AND req.lng IS NOT NULL
                 AND cand.lat IS NOT NULL AND cand.lng IS NOT NULL
                 AND sin(radians(req.lat)) * sin(radians(cand.lat))
                     + cos(radians(req.lat)) * cos(radians(cand.lat)) * cos(radians(req.lng - cand.lng))
                     >= cos(least(pi(), COALESCE((p."seekerDetails"->>'travelRadiusKm')::integer,
                                                t."travelRadiusKm", 25) / 6371.0)))
        ) ranked ON true
        WHERE p."isActive" = true
          AND NOT user_access_blocked(p."userId",'find_job')
          AND jsonb_typeof(candidate."jobMatchingDetails"->'consentAt') = 'string'
          AND jsonb_typeof(candidate."jobMatchingDetails"->'integrityAcceptedAt') = 'string'
          AND (NOT p."requiresCareerPlan" OR career.active = true)
          AND COALESCE(p."matchingPaused", false) = false
          AND p."experienceYears" >= $1 AND NOT (p."userId" = ANY($2))
          AND CASE WHEN $20::jsonb->>'internshipPay' = 'UNPAID' THEN
                p."seekerDetails"->'acceptUnpaidInternships' = 'true'::jsonb
              ELSE (p."seekerDetails"->>'internshipPay') IS DISTINCT FROM 'UNPAID'
                AND COALESCE(p."expectedSalaryPeriod", 'MONTHLY') = $3
                AND p."expectedSalary" <= $4 AND (p."salaryNegotiable" OR p."expectedSalary" >= $5)
              END
          AND ($20::jsonb IS NULL OR (
                (p."seekerDetails"->>'workSchedule' IS NULL
                  OR p."seekerDetails"->>'workSchedule' = $20::jsonb->>'workSchedule')
                AND ($20::jsonb->'genders') ? COALESCE(
                    NULLIF(candidate.gender::text, ''), candidate."jobMatchingDetails"->>'gender')
                AND EXTRACT(YEAR FROM age((now() AT TIME ZONE 'Asia/Kolkata')::date,
                    COALESCE(candidate."dateOfBirth", (candidate."jobMatchingDetails"->>'dateOfBirth')::date)))
                    BETWEEN ($20::jsonb->>'minimumAge')::int AND ($20::jsonb->>'maximumAge')::int
              ))
          AND (NOT p."isPaid" OR p."paidUntil" IS NULL OR p."paidUntil" > NOW())
          AND ($6::text IS NULL OR p."employmentType" IS NULL OR p."employmentType"::text = $6
               OR (p."seekerDetails" IS NULL AND t."employmentTypes" IS NOT NULL
                   AND $6 = ANY(string_to_array(t."employmentTypes", ','))))
          AND (
            NULLIF(BTRIM(COALESCE(p."seekerDetails"->>'workMode', t."preferredWorkMode", '')), '') IS NULL
            OR UPPER(COALESCE(p."seekerDetails"->>'workMode', t."preferredWorkMode")) = UPPER($16)
          )
          AND (
            ($7::text IS NOT NULL AND p."positionId" = $7)
            OR ($7::text IS NOT NULL AND EXISTS (
                   SELECT 1 FROM hiring_aliases a
                   WHERE a."isActive" AND a."entityType" = 'position' AND a."entityId" = $7
                     AND a.alias = p."positionId"
                 ))
            OR ($7::text IS NOT NULL AND p."positionId" IS NULL AND (
                 LOWER(p."jobType") = LOWER($8)
                 OR EXISTS (
                   SELECT 1 FROM hiring_aliases a
                   WHERE a."isActive" AND a."entityType" = 'position' AND a."entityId" = $7
                     AND LOWER(a.alias) = LOWER(p."jobType")
                 )
               ))
            OR ($7::text IS NULL AND LOWER(p."jobType") = LOWER($8))
          )
          AND (
            cardinality($9::text[]) = 0
            OR COALESCE(p."specializationIds", '') = ''
            OR EXISTS (
              SELECT 1
              FROM unnest(string_to_array(p."specializationIds", ',')) AS cand_spec
              CROSS JOIN unnest($9::text[]) AS req_spec
              WHERE btrim(cand_spec) <> '' AND btrim(req_spec) <> '' AND (
                btrim(cand_spec) = btrim(req_spec)
                OR EXISTS (
                  SELECT 1 FROM hiring_aliases sa
                  WHERE sa."entityType" = 'specialization' AND sa."isActive"
                    AND sa."entityId" = btrim(req_spec) AND sa.alias = btrim(cand_spec)
                )
              )
            )
          )
          AND (
            NOT $10
            OR $11::text IS NULL
            OR p."qualificationId" = $11
            OR (p."seekerDetails" IS NULL AND t."qualificationId" = $11)
            OR (
              (SELECT rank FROM hiring_qualifications WHERE id = COALESCE(
                p."qualificationId", CASE WHEN p."seekerDetails" IS NULL THEN t."qualificationId" END))
              >= (SELECT rank FROM hiring_qualifications WHERE id = $11)
            )
          )
          AND (
            $18::int IS NULL
            OR (
              p."qualificationId" = $11
              AND p."seekerDetails"->>'qualificationCourseStatus' = COALESCE($19::text, 'COMPLETED')
              AND jsonb_typeof(p."seekerDetails"->'qualificationMarksBps') = 'number'
              AND p."seekerDetails"->'qualificationMarksBps' >= to_jsonb($18::int)
            )
          )
          AND (
            $16 = 'REMOTE'
            OR (p."seekerDetails" IS NOT NULL AND ranked.priority IS NOT NULL)
            OR (p."seekerDetails" IS NULL AND ((
              $12::text IS NOT NULL AND (
                p."locationId" = $12 OR t."locationId" = $12
                OR EXISTS (
                  SELECT 1 FROM hiring_locations req
                  JOIN hiring_locations cand ON cand.id = COALESCE(p."locationId", t."locationId")
                  WHERE req.id = $12 AND req."districtId" IS NOT NULL AND req."districtId" = cand."districtId"
                )
                OR EXISTS (
                  SELECT 1 FROM hiring_locations req
                  JOIN hiring_locations cand ON cand.id = COALESCE(p."locationId", t."locationId")
                  WHERE req.id = $12 AND req.lat IS NOT NULL AND req.lng IS NOT NULL
                    AND cand.lat IS NOT NULL AND cand.lng IS NOT NULL
                    AND sin(radians(req.lat)) * sin(radians(cand.lat))
                        + cos(radians(req.lat)) * cos(radians(cand.lat)) * cos(radians(req.lng - cand.lng))
                        >= cos(least(pi(), COALESCE(t."travelRadiusKm", 25) / 6371.0))
                )
                OR (
                  COALESCE(NULLIF(p."locationId", ''), NULLIF(t."locationId", '')) IS NULL
                  AND t.lat IS NOT NULL AND t.lng IS NOT NULL
                  AND EXISTS (
                    SELECT 1 FROM hiring_locations req
                    WHERE req.id = $12 AND req.lat IS NOT NULL AND req.lng IS NOT NULL
                      AND sin(radians(req.lat)) * sin(radians(t.lat))
                          + cos(radians(req.lat)) * cos(radians(t.lat)) * cos(radians(req.lng - t.lng))
                          >= cos(least(pi(), COALESCE(t."travelRadiusKm", 25) / 6371.0))
                  )
                )
              )
            )
            OR (
              $12::text IS NULL AND (
                $13 = ''
                OR POSITION($13 IN LOWER(COALESCE(p."preferredLocation",''))) > 0
                OR POSITION($13 IN LOWER(COALESCE(t."addressText",''))) > 0
              )
            )))
          )
        ORDER BY p."userId",
          location_rank ASC,
          skill_score DESC,
          lang_score DESC,
          avail_rank ASC,
          pref_created ASC,
          p.id ASC
        ) best
        ORDER BY career_priority DESC, location_rank ASC, skill_score DESC, lang_score DESC, avail_rank ASC, pref_created ASC, id ASC
        LIMIT $15"#;

pub(super) async fn find_matching_preferences(
    state: &AppState,
    query: &MatchQuery<'_>,
    employer_id: Uuid,
    exclude_user_ids: &[Uuid],
    limit: i32,
) -> AppResult<Vec<MatchedPreference>> {
    let rows = matching_query(
        MATCHING_SQL,
        query,
        employer_id,
        exclude_user_ids,
        Some(i64::from(limit.max(1))),
    )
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
    let sql = format!("SELECT COUNT(*) AS count FROM ({MATCHING_SQL}) eligible");
    let row = matching_query(&sql, query, employer_id, &[], None)
        .fetch_one(&state.db)
        .await?;
    Ok(row.try_get("count")?)
}

fn matching_query<'a>(
    sql: &'a str,
    query: &MatchQuery<'a>,
    employer_id: Uuid,
    exclude_user_ids: &[Uuid],
    limit: Option<i64>,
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
    let specialization_ids = query.specialization_ids.to_vec();
    let skill_ids = query.skill_ids.to_vec();
    let language_ids = query.language_ids.to_vec();
    sqlx::query(sql)
        .bind(query.experience_min.max(0))
        .bind(excluded)
        .bind(query.salary_period)
        .bind(rust_decimal::Decimal::from_f64_retain(query.salary.salary_max).unwrap_or_default())
        .bind(rust_decimal::Decimal::from_f64_retain(salary_floor).unwrap_or_default())
        .bind(query.employment_type)
        .bind(query.position_id)
        .bind(query.job_type.trim())
        .bind(specialization_ids)
        .bind(query.qualification_required)
        .bind(query.qualification_id)
        .bind(query.location_id)
        .bind(query.location_text.unwrap_or("").trim().to_lowercase())
        .bind(skill_ids)
        .bind(limit)
        .bind(query.work_mode)
        .bind(language_ids)
        .bind(query.minimum_marks_bps)
        .bind(query.qualification_course_status)
        .bind(query.hiring_terms.map(sqlx::types::Json))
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
