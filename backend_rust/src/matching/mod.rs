use axum::{
    extract::{Path, Query, State},
    routing::{get, patch, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::common::pg::{HIRING_REQUEST_COLS, JOB_PREFERENCE_COLS};

use crate::error::{AppError, AppResult};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;
use rust_decimal::prelude::ToPrimitive;

mod engine;
mod flow;
mod profiles;
mod terms;
mod progress;
pub(crate) mod saved_offers;
pub use engine::run_scheduler;
#[cfg(test)]
pub async fn poll_for_tests(state: &AppState) -> AppResult<()> {
    engine::poll_due(state).await
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route(
            "/preferences",
            get(list_preferences).post(create_preference),
        )
        .route(
            "/preferences/{id}",
            patch(update_preference).delete(delete_preference),
        )
        .route("/catalog", get(catalog))
        .route("/pricing", get(pricing))
        .route("/credit", get(credit))
        .route("/estimate", get(estimate))
        .route("/offers", get(list_offers))
        .route("/offers/{request_id}/respond", post(respond_offer))
        .route("/offers/{request_id}/saved", post(saved_offers::save).delete(saved_offers::remove))
        .route("/requests", get(list_requests).post(create_request))
        .route("/requests/{id}", get(get_request))
        .route("/requests/{id}/close", post(close_request))
        .route("/interests/{id}/decision", patch(interest_decision))
        .route("/interests/{id}/progress", get(progress::detail))
        .route("/interests/{id}/progress/{action}", post(progress::action))
}

async fn list_preferences(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT {JOB_PREFERENCE_COLS} FROM job_preferences WHERE "userId" = $1 AND "isActive" = true ORDER BY "createdAt" ASC"#
    ))
        .bind(uid)
        .fetch_all(&state.db)
        .await?;
    let expiry: Option<chrono::DateTime<chrono::Utc>> = sqlx::query_scalar(
        "SELECT MAX(valid_until) FROM platform_plan_grants WHERE user_id=$1
            AND family='CAREER' AND valid_until>NOW()",
    ).bind(uid).fetch_one(&state.db).await?;
    Ok(Json(rows.iter().map(|row| {
        let mut profile = pref_json(row);
        if profile["requiresCareerPlan"].as_bool() == Some(true) {
            profile["careerPlanUntil"] = json!(expiry);
        }
        profile
    }).collect()))
}

async fn create_preference(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    Ok(Json(
        profiles::create(&state, &user.user_id, &body, false,None).await?,
    ))
}

async fn update_preference(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    Ok(Json(
        profiles::update(&state, &user.user_id, &id, &body).await?,
    ))
}

async fn delete_preference(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    profiles::delete(&state, &user.user_id, &id).await?;
    Ok(Json(json!({ "deleted": true })))
}

async fn catalog() -> Json<Value> {
    Json(json!({
        "employmentTypes": [{"code":"FT","label":"Full Time"},{"code":"PT","label":"Part Time"},{"code":"INTERN","label":"Intern"},{"code":"CONTRACT","label":"Contract"}],
        "categories": ["Electrician","Plumbing","Cleaning","Painting","Carpentry","AC & Appliances","Driving","Delivery","Cooking","Security","Retail & Sales","Office / Admin","Tech & IT","Teaching","Healthcare","Events","Fitness & Yoga","Beauty"],
    }))
}

async fn pricing(State(state): State<AppState>) -> AppResult<Json<Value>> {
    Ok(Json(json!({
        "tiers": [{"maxVacancies":1,"fee":49},{"maxVacancies":5,"fee":99},{"maxVacancies":10,"fee":199},{"maxVacancies":25,"fee":399}],
        "candidatePackages": HIRING_PACKAGES.map(|(candidates, fee)| json!({"candidates": candidates, "fee": fee})),
        "guaranteeHours": 24,
        "extraJobTypeFee": crate::master_admin::plan_value(&state.db, "extra_profile_fee").await?,
        "extraJobTypeDays": crate::master_admin::plan_value(&state.db, "extra_profile_days").await?,
    })))
}

async fn credit(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let balance = sqlx::query_scalar::<_, rust_decimal::Decimal>(
        r#"SELECT "hiringCreditBalance" FROM users WHERE id = $1"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    let reserved = reserved_hiring_credit(&state.db, uid, None).await?;
    Ok(Json(json!({
        "balance": balance,
        "availableHiringCoins": (balance - reserved).to_i32().unwrap_or(0).max(0),
    })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct EstimateQuery {
    job_type: Option<String>,
    position_id: Option<String>,
    specialization_ids: Option<String>,
    skill_ids: Option<String>,
    qualification_id: Option<String>,
    qualification_required: Option<String>,
    minimum_marks_bps: Option<i32>,
    qualification_course_status: Option<String>,
    hiring_terms: Option<String>,
    salary_period: Option<String>,
    location_id: Option<String>,
    salary: Option<String>,
    salary_min: Option<String>,
    salary_max: Option<String>,
    salary_negotiable: Option<String>,
    employment_type: Option<String>,
    location: Option<String>,
    experience_min: Option<i32>,
    skills: Option<String>,
    work_mode: Option<String>,
    language_ids: Option<String>,
}

fn id_list(value: Option<&Value>) -> String {
    match value {
        Some(Value::Array(items)) => items.iter().filter_map(|v| v.as_str()).collect::<Vec<_>>().join(","),
        Some(Value::String(text)) => text.clone(),
        _ => String::new(),
    }
}

fn split_csv(value: Option<&str>) -> Vec<String> {
    value
        .unwrap_or("")
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect()
}

async fn estimate(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<EstimateQuery>,
) -> AppResult<Json<Value>> {
    let number = |value: Option<&str>| -> AppResult<f64> {
        let value = value
            .unwrap_or("0")
            .parse::<f64>()
            .map_err(|_| AppError::BadRequest("Invalid salary".into()))?;
        if !value.is_finite() || !(0.0..=99_999_999.0).contains(&value) {
            return Err(AppError::BadRequest("Invalid salary".into()));
        }
        Ok(value)
    };
    let salary = engine::EmployerSalary {
        salary_min: number(q.salary_min.as_deref())?,
        salary_max: number(q.salary_max.as_deref().or(q.salary.as_deref()))?,
        salary_negotiable: matches!(q.salary_negotiable.as_deref(), Some("true" | "1")),
    };
    if salary.salary_min > salary.salary_max {
        return Err(AppError::BadRequest(
            "Salary minimum exceeds maximum".into(),
        ));
    }
    let employment = profiles::employment_type(q.employment_type.as_deref())?;
    validate_marks_requirement(
        q.qualification_id.as_deref(),
        employment.as_deref(),
        q.minimum_marks_bps,
        q.qualification_course_status.as_deref(),
        false,
    )?;
    let terms: Value = q.hiring_terms.as_deref().map(serde_json::from_str).transpose()
        .map_err(|_| AppError::BadRequest("Invalid hiring preferences".into()))?.unwrap_or(Value::Null);
    let hiring_terms = terms::HiringTerms::parse(&terms, employment.as_deref())?;
    let skills = q
        .skills
        .unwrap_or_default()
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect::<Vec<_>>();
    let specialization_ids = split_csv(q.specialization_ids.as_deref());
    let skill_ids = if q.skill_ids.as_deref().unwrap_or("").is_empty() {
        skills
    } else {
        split_csv(q.skill_ids.as_deref())
    };
    let language_ids = split_csv(q.language_ids.as_deref());
    let query = engine::MatchQuery {
        position_id: q.position_id.as_deref(),
        job_type: q.job_type.as_deref().unwrap_or(""),
        specialization_ids: &specialization_ids,
        skill_ids: &skill_ids,
        qualification_id: q.qualification_id.as_deref(),
        qualification_required: matches!(q.qualification_required.as_deref(), Some("true" | "1")),
        minimum_marks_bps: q.minimum_marks_bps,
        qualification_course_status: q.qualification_course_status.as_deref(),
        hiring_terms: hiring_terms.as_ref(),
        salary_period: q.salary_period.as_deref().unwrap_or("MONTHLY"),
        salary: &salary,
        employment_type: employment.as_deref(),
        location_id: q.location_id.as_deref(),
        location_text: q.location.as_deref(),
        experience_min: q.experience_min.unwrap_or(0),
        work_mode: q.work_mode.as_deref().unwrap_or("ONSITE"),
        language_ids: &language_ids,
    };
    let user_id = user.user_id.clone();
    let cache_key = format!(
        "gx:v1:est:{}:{}",
        user_id,
        crate::cache::cache_key_hash(&[
            query.job_type,
            query.position_id.unwrap_or(""),
            &specialization_ids.join(","),
            &skill_ids.join(","),
            query.qualification_id.unwrap_or(""),
            if query.qualification_required { "1" } else { "0" },
            &query.minimum_marks_bps.map(|marks| marks.to_string()).unwrap_or_default(),
            query.qualification_course_status.unwrap_or(""),
            &terms.to_string(),
            query.salary_period,
            &format!("{}:{}:{}", salary.salary_min, salary.salary_max, salary.salary_negotiable),
            query.employment_type.unwrap_or(""),
            query.location_id.unwrap_or(""),
            query.location_text.unwrap_or(""),
            &query.experience_min.to_string(),
            query.work_mode,
            &language_ids.join(","),
        ])
    );
    let state = state.clone();
    let ttl = state.cache.hiring_estimate_ttl_secs;
    let body = crate::cache::read_ephemeral(state.redis.clone(), &cache_key, ttl, || {
        let state = state.clone();
        let user_id = user_id.clone();
        let job_type = query.job_type.to_string();
        let position_id = query.position_id.map(str::to_owned);
        let specialization_ids = specialization_ids.clone();
        let skill_ids = skill_ids.clone();
        let qualification_id = query.qualification_id.map(str::to_owned);
        let qualification_required = query.qualification_required;
        let minimum_marks_bps = query.minimum_marks_bps;
        let qualification_course_status = query.qualification_course_status.map(str::to_owned);
        let hiring_terms = hiring_terms.clone();
        let salary_period = query.salary_period.to_string();
        let salary = salary.clone();
        let employment_type = query.employment_type.map(str::to_owned);
        let location_id = query.location_id.map(str::to_owned);
        let location_text = query.location_text.map(str::to_owned);
        let experience_min = query.experience_min;
        let work_mode = query.work_mode.to_string();
        let language_ids = language_ids.clone();
        Box::pin(async move {
            let query = engine::MatchQuery {
                position_id: position_id.as_deref(),
                job_type: &job_type,
                specialization_ids: &specialization_ids,
                skill_ids: &skill_ids,
                qualification_id: qualification_id.as_deref(),
                qualification_required,
                minimum_marks_bps,
                qualification_course_status: qualification_course_status.as_deref(),
                hiring_terms: hiring_terms.as_ref(),
                salary_period: &salary_period,
                salary: &salary,
                employment_type: employment_type.as_deref(),
                location_id: location_id.as_deref(),
                location_text: location_text.as_deref(),
                experience_min,
                work_mode: &work_mode,
                language_ids: &language_ids,
            };
            let matches = engine::find_matching_preferences(
                &state,
                &query,
                Uuid::parse_str(&user_id)?,
                &[],
                i32::MAX,
            )
            .await?;
            Ok(json!({"estimated": matches.len()}))
        })
    })
    .await?;
    Ok(Json(body))
}

async fn list_offers(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(r#"SELECT hi.id, hi."requestId", hi.response::text AS response, hi.decision::text AS decision, hi."notifiedAt",
        hi.progress, hi."savedOfferUntil", hr."employerId", hr."jobType", hr.description, hr.location, hr."salaryOffered", hr."salaryMin", hr."salaryMax", hr."salaryNegotiable", hr."salaryPeriod",
        hr."employmentType"::text AS "employmentType", hr.skills, b.name AS "businessName",
        hr."hiringTerms" - 'genders' - 'minimumAge' - 'maximumAge' AS "hiringTerms",
        (hr.status::text = 'COLLECTING' AND hr."deadlineAt" > NOW() AND hi.response::text = 'PENDING') AS open
        FROM hiring_interests hi JOIN hiring_requests hr ON hr.id = hi."requestId"
        LEFT JOIN businesses b ON b.id = hr."businessId"
        WHERE hi."candidateId" = $1 ORDER BY hi."notifiedAt" DESC"#)
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    let mut offers: Vec<Value> = rows.iter().map(|r| {
        let progress: Value = r.try_get("progress").ok().unwrap_or(json!({}));
        let response = r.get::<String, _>("response");
        let decision = r.get::<String, _>("decision");
        json!({
        "id": r.get::<Uuid, _>("id").to_string(),
        "requestId": r.get::<Uuid, _>("requestId").to_string(),
        "employerId": r.get::<Uuid, _>("employerId").to_string(),
        "response": response,
        "decision": decision,
        "pipelineStage": flow::pipeline_label(&response, &decision, &progress),
        "canChat": flow::can_chat(&response, &decision),
        "invited": progress.get("invited").and_then(Value::as_bool).unwrap_or(false),
        "contactRequested": progress.get("contactRequested").and_then(Value::as_bool).unwrap_or(false),
        "contactShared": progress.get("contactShared").and_then(Value::as_bool).unwrap_or(false),
        "notifiedAt": crate::common::pg::date_json(r, "notifiedAt"),
        "jobType": r.get::<String, _>("jobType"),
        "description": r.try_get::<Option<String>, _>("description").ok().flatten(),
        "location": r.get::<Option<String>, _>("location"),
        "businessName": r.get::<Option<String>, _>("businessName"),
        "salaryOffered": r.get::<rust_decimal::Decimal, _>("salaryOffered").to_f64(),
        "salaryMin": r.get::<rust_decimal::Decimal, _>("salaryMin").to_f64(),
        "salaryMax": r.get::<rust_decimal::Decimal, _>("salaryMax").to_f64(),
        "salaryNegotiable": r.get::<bool, _>("salaryNegotiable"),
        "hiringTerms": r.get::<Option<Value>, _>("hiringTerms"),
        "salaryPeriod": r.try_get::<String, _>("salaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
        "employmentType": r.get::<Option<String>, _>("employmentType"),
        "skills": crate::common::pg::string_list(r, "skills"), "open": r.get::<bool, _>("open"),
        "savedUntil": if r.get::<bool, _>("open") {
            crate::common::pg::date_json(r, "savedOfferUntil")
        } else { Value::Null },
        "boardInvite": false,
    })}).collect();
    let board = sqlx::query(
        r#"SELECT e."jobPostId", e."createdAt", j.title, j."jobType", j.location, j."salaryMin", j."salaryMax", j."salaryPeriod",
                  j."employerId", j."isActive", b.name AS "businessName",
                  (
                    j."isActive" = true
                    AND NOT EXISTS (
                      SELECT 1 FROM job_applications a
                      WHERE a."jobPostId" = j.id AND a."applicantId" = $1
                        AND a.status::text <> 'WITHDRAWN'
                    )
                    AND NOT EXISTS (
                      SELECT 1 FROM matching_events n
                      WHERE n."eventType" = 'JOB_NOT_INTERESTED'
                        AND n."jobPostId" = j.id AND n."candidateId" = $1
                    )
                  ) AS open
           FROM matching_events e
           JOIN job_posts j ON j.id = e."jobPostId"
           LEFT JOIN businesses b ON b.id = j."businessId"
           WHERE e."eventType" = 'EMPLOYER_INVITE' AND e."candidateId" = $1
           ORDER BY e."createdAt" DESC"#,
    )
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    for row in board {
        let job_id = row.get::<Uuid, _>("jobPostId");
        offers.insert(0, json!({
            "id": format!("board-{}", job_id),
            "jobId": job_id.to_string(),
            "requestId": Value::Null,
            "employerId": row.get::<Uuid, _>("employerId").to_string(),
            "response": Value::Null,
            "decision": Value::Null,
            "boardInvite": true,
            "invited": true,
            "open": row.try_get::<bool, _>("open").unwrap_or(false),
            "canChat": true,
            "jobType": row.try_get::<String, _>("title").unwrap_or_else(|_| row.try_get::<Option<String>, _>("jobType").ok().flatten().unwrap_or_default()),
            "businessName": row.try_get::<Option<String>, _>("businessName").ok().flatten(),
            "location": row.try_get::<Option<String>, _>("location").ok().flatten(),
            "salaryMin": row.try_get::<Option<f64>, _>("salaryMin").ok().flatten(),
            "salaryMax": row.try_get::<Option<f64>, _>("salaryMax").ok().flatten(),
            "salaryPeriod": row.try_get::<String, _>("salaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
            "notifiedAt": crate::common::pg::date_json(&row, "createdAt"),
        }));
    }
    Ok(Json(offers))
}

#[derive(Deserialize)]
struct RespondBody {
    interested: bool,
}

async fn respond_offer(
    State(state): State<AppState>,
    user: AuthUser,
    Path(request_id): Path<String>,
    Json(body): Json<RespondBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rid = Uuid::parse_str(&request_id)?;

    let mut tx = state.db.begin().await?;
    let interest = sqlx::query(
        r#"SELECT hi.id, hi.response::text AS response, hr.status::text AS request_status, hr."deadlineAt" > NOW() AS open,
                  hr."candidatePackage"
           FROM hiring_interests hi
           JOIN hiring_requests hr ON hr.id = hi."requestId"
           WHERE hi."requestId" = $1 AND hi."candidateId" = $2 FOR UPDATE OF hr, hi"#,
    )
    .bind(rid)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("This offer was not sent to you".into()))?;

    if interest.get::<String, _>("response") != "PENDING" {
        return Err(AppError::BadRequest(
            "You have already responded to this offer".into(),
        ));
    }
    if interest.get::<String, _>("request_status") != "COLLECTING"
        || !interest.get::<bool, _>("open")
    {
        return Err(AppError::BadRequest(
            "This opening is no longer accepting responses".into(),
        ));
    }
    if body.interested {
        if let Some(limit) = interest.get::<Option<i32>, _>("candidatePackage") {
            let count: i64 = sqlx::query_scalar(
                r#"SELECT COUNT(*) FROM hiring_interests WHERE "requestId"=$1 AND response='INTERESTED'"#,
            )
            .bind(rid)
            .fetch_one(&mut *tx)
            .await?;
            if count >= i64::from(limit) {
                return Err(AppError::Conflict("This hiring package is full".into()));
            }
        }
    }

    let response = if body.interested {
        "INTERESTED"
    } else {
        "NOT_INTERESTED"
    };
    sqlx::query(
        r#"UPDATE hiring_interests SET response = $1::hiring_interests_response_enum, "respondedAt" = NOW(), "updatedAt" = NOW(),
           progress = COALESCE(progress, '{}'::jsonb) || CASE WHEN $1 = 'INTERESTED'
             THEN jsonb_build_object('mutualInterest', true, 'stage', 'CHATTING')
             ELSE '{}'::jsonb END
           WHERE "requestId" = $2 AND "candidateId" = $3"#,
    )
    .bind(response)
    .bind(rid)
    .bind(uid)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;

    if body.interested {
        engine::maybe_deliver_on_response(&state, rid).await?;
    }

    Ok(Json(json!({ "response": response })))
}

async fn list_requests(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter):Query<RequestFilter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT {HIRING_REQUEST_COLS} FROM hiring_requests WHERE "employerId" = $1 AND ($2::uuid IS NULL OR "businessId"=$2) ORDER BY "createdAt" DESC LIMIT 100"#
    ))
    .bind(uid)
    .bind(filter.business_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(request_json).collect()))
}

async fn create_request(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    validate_new_request(&body)?;
    validate_catalogue(&state, &body).await?;
    let business=resolve_business(&state,&user.user_id,&body).await?;
    let vacancies = body.get("vacancies").and_then(Value::as_i64).unwrap_or(1) as i32;
    let (fee, credit_applied, amount_due) =
        quote_match_fee(&state, &user.user_id, vacancies, candidate_package(&body)?).await?;
    if amount_due > 0 {
        return Ok(Json(
            json!({"needsPayment":true,"fee":fee,"creditApplied":credit_applied,"amountDue":amount_due}),
        ));
    }
    let mut meta = body;
    meta["businessId"]=json!(business);
    meta["fee"] = json!(fee);
    meta["creditApplied"] = json!(credit_applied);
    let id = start_request(&state, &user.user_id, &meta, None, None).await?;
    let Json(request) = get_request(State(state), user, Path(id.to_string())).await?;
    Ok(Json(json!({"request":request})))
}

async fn get_request(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let rid = Uuid::parse_str(&id)?;
    let row = sqlx::query(&format!(
        r#"SELECT {HIRING_REQUEST_COLS} FROM hiring_requests WHERE id = $1 AND "employerId" = $2"#
    ))
    .bind(rid)
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Request not found".into()))?;
    let mut result = request_json(&row);
    let job_skills = crate::common::pg::string_list(&row, "skills");
    let job_loc = row
        .get::<Option<String>, _>("location")
        .unwrap_or_default()
        .to_lowercase();
    let job_emp = row.get::<Option<String>, _>("employmentType");
    let job_exp = row.get::<i32, _>("experienceMinYears");
    let salary_offered = row.get::<rust_decimal::Decimal, _>("salaryOffered");
    let salary_max_raw = row.get::<rust_decimal::Decimal, _>("salaryMax");
    let salary_max = if salary_max_raw > rust_decimal::Decimal::ZERO {
        salary_max_raw
    } else {
        salary_offered
    };
    let candidates = sqlx::query(r#"SELECT hi.id, hi."candidateId", hi.response::text AS response, hi.decision::text AS decision,
        hi."respondedAt", hi.progress, u.name, u."phoneNumber" AS phone,
        p.skills, p."expectedSalary", p."experienceYears", p."noticePeriod"::text AS "noticePeriod",
        p."preferredLocation", p."employmentType"::text AS "prefEmployment",
        p."expectedSalaryPeriod", p."seekerDetails"
        FROM hiring_interests hi JOIN users u ON u.id = hi."candidateId"
        LEFT JOIN job_preferences p ON p.id = hi."preferenceId"
        WHERE hi."requestId" = $1 ORDER BY hi."notifiedAt" ASC"#)
        .bind(rid).fetch_all(&state.db).await?;
    let notified: i64 =
        sqlx::query_scalar(r#"SELECT COUNT(*) FROM hiring_interests WHERE "requestId" = $1"#)
            .bind(rid)
            .fetch_one(&state.db)
            .await?;
    let hired: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*) FROM hiring_interests WHERE "requestId"=$1 AND decision='HIRED'"#,
    )
    .bind(rid)
    .fetch_one(&state.db)
    .await?;
    let vacancies = row.get::<i32, _>("vacancies");
    let filled = hired >= i64::from(vacancies.max(1));
    let status = row.get::<String, _>("status");
    result["notifiedCount"] = json!(notified);
    result["filled"] = json!(filled);
    result["jobStatus"] = json!(if status == "CLOSED" {
        "CLOSED"
    } else if filled {
        "FILLED"
    } else if status == "COLLECTING" {
        "LIVE"
    } else {
        status.as_str()
    });
    let mapped: Vec<Value> = candidates
        .iter()
        .map(|r| {
            let progress: Value = r.try_get("progress").ok().unwrap_or(json!({}));
            let response = r.get::<String, _>("response");
            let decision = r.get::<String, _>("decision");
            let unlocked = flow::contact_unlocked(&progress, &decision);
            let details: Option<Value> = r.get("seekerDetails");
            let cand_skills = crate::common::pg::string_list(r, "skills");
            let overlap = flow::skill_overlap(&job_skills, &cand_skills);
            let loc = r
                .get::<Option<String>, _>("preferredLocation")
                .unwrap_or_default()
                .to_lowercase();
            let salary_hit = r
                .get::<Option<rust_decimal::Decimal>, _>("expectedSalary")
                .map(|s| s <= salary_max)
                .unwrap_or(true);
            let exp_hit = r
                .get::<Option<i32>, _>("experienceYears")
                .map(|y| y >= job_exp)
                .unwrap_or(true);
            let emp = r.get::<Option<String>, _>("prefEmployment");
            json!({
                "interestId": r.get::<Uuid, _>("id").to_string(),
                "candidateId": r.get::<Uuid, _>("candidateId").to_string(),
                "name": r.get::<Option<String>, _>("name"),
                "phone": if unlocked { json!(r.get::<Option<String>, _>("phone")) } else { Value::Null },
                "phoneLocked": !unlocked,
                "emailLocked": !unlocked,
                "response": response,
                "decision": decision,
                "pipelineStage": flow::pipeline_label(&response, &decision, &progress),
                "canChat": flow::can_chat(&response, &decision),
                "invited": progress.get("invited").and_then(Value::as_bool).unwrap_or(false),
                "contactRequested": progress.get("contactRequested").and_then(Value::as_bool).unwrap_or(false),
                "contactShared": progress.get("contactShared").and_then(Value::as_bool).unwrap_or(false),
                "respondedAt": crate::common::pg::date_json(r, "respondedAt"),
                "skills": cand_skills,
                "expectedSalary": r.get::<Option<rust_decimal::Decimal>, _>("expectedSalary"),
                "expectedSalaryPeriod": r.get::<Option<String>, _>("expectedSalaryPeriod"),
                "availableOn": details.as_ref().and_then(|value| value.get("availableOn")),
                "bio": if response == "INTERESTED" {
                    details.as_ref().and_then(|value| value.get("bio"))
                } else { None },
                "experienceYears": r.get::<Option<i32>, _>("experienceYears"),
                "noticePeriod": r.get::<Option<String>, _>("noticePeriod"),
                "preferredLocation": r.get::<Option<String>, _>("preferredLocation"),
                "matchReasons": flow::match_reasons(
                    true,
                    &overlap,
                    !job_loc.is_empty() && loc.contains(&job_loc),
                    salary_hit,
                    job_emp.is_some() && emp == job_emp,
                    exp_hit,
                ),
            })
        })
        .collect();
    result["interestedCount"] = json!(mapped.iter().filter(|c| c["response"] == "INTERESTED").count());
    result["candidates"] = json!(mapped);
    Ok(Json(result))
}

async fn close_request(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let rid = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let close = r#"UPDATE hiring_requests SET status='CLOSED'::hiring_requests_status_enum, "updatedAt"=NOW()
        WHERE id=$1 AND "employerId"=$2
          AND (status='DELIVERED' OR (status='COLLECTING' AND "deadlineAt">NOW()))"#;
    let mut updated = sqlx::query(close).bind(rid).bind(uid).execute(&state.db).await?;
    if updated.rows_affected() == 0 {
        let reached_deadline: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_requests
               WHERE id=$1 AND "employerId"=$2 AND status IN ('COLLECTING','DELIVERED')
                 AND "deadlineAt"<=NOW())"#,
        )
        .bind(rid)
        .bind(uid)
        .fetch_one(&state.db)
        .await?;
        if reached_deadline {
            engine::finalize_request(&state, &id).await?;
            updated = sqlx::query(close).bind(rid).bind(uid).execute(&state.db).await?;
        }
    }
    if updated.rows_affected() == 0 {
        return Err(AppError::BadRequest(
            "This job cannot be closed in its current status".into(),
        ));
    }
    get_request(State(state), user, Path(id)).await
}

#[derive(Deserialize)]
struct DecisionBody {
    decision: String,
}

async fn interest_decision(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<DecisionBody>,
) -> AppResult<Json<Value>> {
    let iid = Uuid::parse_str(&id)?;
    if body.decision=="HIRED" {
        return Err(AppError::Conflict("Hiring completes after the candidate accepts an offer and both participants confirm joining".into()));
    }
    if !matches!(body.decision.as_str(), "SHORTLISTED" | "REJECTED" | "HIRED") {
        return Err(AppError::BadRequest(
            "Decision must be SHORTLISTED, REJECTED or HIRED".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    let changed = sqlx::query(r#"UPDATE hiring_interests hi SET decision = $1::hiring_interests_decision_enum, "updatedAt" = NOW(),
        progress = COALESCE(hi.progress, '{}'::jsonb) || CASE
            WHEN $1 = 'SHORTLISTED' THEN jsonb_build_object('stage', 'SHORTLISTED')
            WHEN $1 = 'REJECTED' THEN jsonb_build_object('stage', 'NOT_SELECTED')
            ELSE '{}'::jsonb END
        FROM hiring_requests hr WHERE hi.id = $2 AND hr.id = hi."requestId" AND hr."employerId" = $3
        AND hi.response::text = 'INTERESTED' AND hr.status::text IN ('COLLECTING', 'DELIVERED')
        AND (hi.decision::text = $1 OR hi.decision::text = 'PENDING' AND $1 IN ('SHORTLISTED','REJECTED')
             OR hi.decision::text = 'SHORTLISTED' AND $1 IN ('HIRED','REJECTED'))
        RETURNING hi."candidateId", hi."requestId""#)
        .bind(&body.decision)
        .bind(iid)
        .bind(Uuid::parse_str(&user.user_id)?)
        .fetch_optional(&mut *tx)
        .await?;
    let changed = changed.ok_or_else(|| {
        AppError::BadRequest("Candidate is unavailable or this decision is not allowed".into())
    })?;
    if body.decision == "REJECTED" {
        crate::outbox::notify(
            &mut tx,
            changed.get("requestId"),
            changed.get("candidateId"),
            "Hiring status update",
            "You were not selected for this opening.",
            json!({"type":"hiring_status","requestId":changed.get::<Uuid,_>("requestId"),"decision":body.decision}),
        ).await?;
    }
    tx.commit().await?;
    Ok(Json(json!({ "status": body.decision })))
}

fn pref_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "jobType": row.get::<String, _>("jobType"),
        "skills": crate::common::pg::string_list(row, "skills"),
        "preferredLocation": row.get::<Option<String>, _>("preferredLocation"),
        "expectedSalary": row.try_get::<rust_decimal::Decimal, _>("expectedSalary").ok(),
        "salaryNegotiable": row.get::<bool, _>("salaryNegotiable"),
        "expectedSalaryPeriod": row.try_get::<String, _>("expectedSalaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
        "employmentType": row.get::<Option<String>, _>("employmentType"),
        "experienceYears": row.get::<i32, _>("experienceYears"),
        "noticePeriod": row.get::<String, _>("noticePeriod"),
        "sectorId": row.try_get::<Option<String>, _>("sectorId").ok().flatten(),
        "positionId": row.try_get::<Option<String>, _>("positionId").ok().flatten(),
        "specializationIds": crate::common::pg::string_list(row, "specializationIds"),
        "skillIds": crate::common::pg::string_list(row, "skillIds"),
        "qualificationId": row.try_get::<Option<String>, _>("qualificationId").ok().flatten(),
        "locationId": row.try_get::<Option<String>, _>("locationId").ok().flatten(),
        "addressText": row.try_get::<Option<String>, _>("addressText").ok().flatten(),
        "locationMatchStatus": row.try_get::<String, _>("locationMatchStatus").unwrap_or_else(|_| "UNRESOLVED".into()),
        "languageIds": crate::common::pg::string_list(row, "languageIds"),
        "seekerDetails": row.get::<Option<Value>, _>("seekerDetails"),
        "isActive": row.get::<bool, _>("isActive"),
        "matchingPaused": row.try_get::<bool, _>("matchingPaused").unwrap_or(false),
        "requiresCareerPlan": row.get::<bool, _>("requiresCareerPlan"),
        "isPaid": row.get::<bool, _>("isPaid"),
        "paidUntil": row.try_get::<Option<chrono::DateTime<chrono::Utc>>, _>("paidUntil").ok().flatten(),
        "createdAt": crate::common::pg::date_json(row, "createdAt"),
    })
}

fn request_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "businessId":row.get::<Option<Uuid>,_>("businessId"),
        "id": row.get::<Uuid, _>("id").to_string(),
        "jobType": row.get::<String, _>("jobType"),
        "description": row.try_get::<Option<String>, _>("description").ok().flatten(),
        "status": row.get::<String, _>("status"),
        "feeAmount": row.try_get::<rust_decimal::Decimal, _>("feeAmount").ok(),
        "deadlineAt": row.try_get::<chrono::DateTime<chrono::Utc>, _>("deadlineAt").ok(),
        "vacancies": row.get::<i32, _>("vacancies"),
        "location": row.get::<Option<String>, _>("location"),
        "skills": crate::common::pg::string_list(row, "skills"),
        "salaryOffered": row.get::<rust_decimal::Decimal, _>("salaryOffered").to_f64(),
        "salaryMin": row.get::<rust_decimal::Decimal, _>("salaryMin").to_f64(),
        "salaryMax": row.get::<rust_decimal::Decimal, _>("salaryMax").to_f64(),
        "salaryNegotiable": row.get::<bool, _>("salaryNegotiable"),
        "employmentType": row.get::<Option<String>, _>("employmentType"),
        "experienceMinYears": row.get::<i32, _>("experienceMinYears"),
        "sectorId": row.try_get::<Option<String>, _>("sectorId").ok().flatten(),
        "positionId": row.try_get::<Option<String>, _>("positionId").ok().flatten(),
        "specializationIds": crate::common::pg::string_list(row, "specializationIds"),
        "skillIds": crate::common::pg::string_list(row, "skillIds"),
        "qualificationId": row.try_get::<Option<String>, _>("qualificationId").ok().flatten(),
        "qualificationRequired": row.try_get::<bool, _>("qualificationRequired").unwrap_or(false),
        "minimumMarksBps": row.get::<Option<i32>, _>("minimumMarksBps"),
        "hiringTerms": row.get::<Option<Value>, _>("hiringTerms"),
        "candidatePackage": row.get::<Option<i32>, _>("candidatePackage"),
        "qualificationCourseStatus": row.get::<Option<String>, _>("qualificationCourseStatus"),
        "salaryPeriod": row.try_get::<String, _>("salaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
        "locationId": row.try_get::<Option<String>, _>("locationId").ok().flatten(),
        "addressText": row.try_get::<Option<String>, _>("addressText").ok().flatten(),
        "locationMatchStatus": row.try_get::<String, _>("locationMatchStatus").unwrap_or_else(|_| "UNRESOLVED".into()),
        "languageIds": crate::common::pg::string_list(row, "languageIds"),
        "workMode": row.try_get::<String, _>("workMode").unwrap_or_else(|_| "ONSITE".into()),
        "targetInterested": row.get::<i32, _>("targetInterested"),
        "creditApplied": row.get::<rust_decimal::Decimal, _>("creditApplied").to_f64(),
        "hiringCoinsReturned": row.get::<rust_decimal::Decimal, _>("noResponseCredit").to_f64(),
        "createdAt": crate::common::pg::date_json(row, "createdAt"),
    })
}

pub fn fee_for_vacancies(vacancies: i32) -> AppResult<i32> {
    let v = vacancies.max(1);
    if v <= 1 {
        Ok(49)
    } else if v <= 5 {
        Ok(99)
    } else if v <= 10 {
        Ok(199)
    } else if v <= 25 {
        Ok(399)
    } else {
        Err(AppError::BadRequest(
            "Maximum 25 vacancies per hiring request".into(),
        ))
    }
}

#[derive(Deserialize)]
#[serde(rename_all="camelCase")]
struct RequestFilter {business_id:Option<Uuid>}

pub fn validate_preference(meta:&Value)->AppResult<()> {profiles::Preference::parse(meta)?;Ok(())}

pub async fn validate_seeker_checkout(state: &AppState, meta: &Value, uid: Uuid) -> AppResult<()> {
    let input = profiles::Preference::parse(meta)?;
    if input.seeker_details.is_some() {
        let mut conn = state.db.acquire().await?;
        profiles::validate_locations(&mut conn, &input, None).await?;
        profiles::validate_resume(&mut conn, uid, &input).await?;
    }
    Ok(())
}

pub async fn resolve_business(state:&AppState,owner:&str,meta:&Value)->AppResult<Uuid> {
    let chosen=meta.get("businessId").and_then(Value::as_str).map(Uuid::parse_str).transpose()?;
    let ids=sqlx::query_scalar::<_,Uuid>(r#"SELECT id FROM businesses WHERE "ownerId"=$1 AND type='HIRING' AND status='VERIFIED'
        AND ($2::uuid IS NULL OR id=$2) ORDER BY "createdAt" LIMIT 2"#)
        .bind(Uuid::parse_str(owner)?).bind(chosen).fetch_all(&state.db).await?;
    if ids.len()!=1 {return Err(AppError::BadRequest("Select the verified hiring business for this request".into()));}Ok(ids[0])
}

async fn assert_verified_hiring_business(state: &AppState, employer_id: &str) -> AppResult<()> {
    let uid = Uuid::parse_str(employer_id)?;
    let count: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*)::bigint FROM businesses
           WHERE "ownerId" = $1 AND type::text = 'HIRING' AND status::text = 'VERIFIED'"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    if count < 1 {
        return Err(AppError::BadRequest(
            "A verified Hiring business is required before you can run Smart Hiring.".into(),
        ));
    }
    Ok(())
}

const HIRING_PACKAGES: [(i32, i32); 3] = [(5, 40), (10, 70), (15, 90)];

pub(crate) fn candidate_package(meta: &Value) -> AppResult<Option<i32>> {
    match meta.get("candidatePackage").filter(|value| !value.is_null()) {
        None => Ok(None),
        Some(value) => {
            let count = value.as_i64().filter(|count| matches!(*count, 5 | 10 | 15))
                .ok_or_else(|| AppError::BadRequest("Choose a candidate package of 5, 10 or 15".into()))?;
            if meta["packageTermsAccepted"].as_bool() != Some(true) {
                return Err(AppError::BadRequest("Accept the hiring coin credit terms".into()));
            }
            Ok(Some(count as i32))
        }
    }
}

fn request_fee(vacancies: i32, package: Option<i32>) -> AppResult<i32> {
    match package {
        None => fee_for_vacancies(vacancies),
        Some(count) => HIRING_PACKAGES.iter().find_map(|(size, fee)| (*size == count).then_some(*fee))
            .ok_or_else(|| AppError::BadRequest("Invalid candidate package".into())),
    }
}

pub async fn quote_match_fee(
    state: &AppState,
    employer_id: &str,
    vacancies: i32,
    package: Option<i32>,
) -> AppResult<(i32, i32, i32)> {
    assert_verified_hiring_business(state, employer_id).await?;
    let fee = request_fee(vacancies, package)?;
    let uid = Uuid::parse_str(employer_id)?;
    let credit: rust_decimal::Decimal =
        sqlx::query_scalar(r#"SELECT "hiringCreditBalance" FROM users WHERE id = $1"#)
            .bind(uid)
            .fetch_one(&state.db)
            .await?;
    let reserved = reserved_hiring_credit(&state.db, uid, None).await?;
    let credit_i = (credit - reserved).to_i32().unwrap_or(0).max(0);
    let credit_applied = credit_i.min(fee);
    let amount_due = fee - credit_applied;
    Ok((fee, credit_applied, amount_due))
}

pub async fn preference_count(state: &AppState, user_id: &str) -> AppResult<i64> {
    let uid = Uuid::parse_str(user_id)?;
    let count: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*)::bigint FROM job_preferences WHERE "userId" = $1 AND "isActive" = true AND NOT "isPaid" AND NOT "requiresCareerPlan""#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    Ok(count)
}

pub async fn create_request_from_payment(
    state: &AppState,
    employer_id: &str,
    meta: &Value,
    payment_order_id: Uuid,
    razorpay_payment_id: Option<&str>,
) -> AppResult<()> {
    start_request(
        state,
        employer_id,
        meta,
        Some(payment_order_id),
        razorpay_payment_id,
    )
    .await?;
    Ok(())
}

pub async fn reserved_hiring_credit<'e, E>(
    executor: E,
    user_id: Uuid,
    except: Option<Uuid>,
) -> Result<rust_decimal::Decimal, sqlx::Error>
where
    E: sqlx::Executor<'e, Database = sqlx::Postgres>,
{
    sqlx::query_scalar(r#"SELECT COALESCE(SUM(COALESCE((p.meta->>'creditApplied')::numeric,0)),0)
        FROM payment_orders p WHERE p."userId"=$1 AND p.purpose::text='HIRING_MATCH_FEE' AND p.status::text='CREATED'
        AND p."creditReleasedAt" IS NULL
        AND ($2::uuid IS NULL OR p.id<>$2)
        AND NOT EXISTS(SELECT 1 FROM hiring_requests hr WHERE hr."paymentOrderId"=p.id)"#)
        .bind(user_id).bind(except).fetch_one(executor).await
}

pub(super) fn valid_marks(marks: i32) -> bool {
    (0..=10000).contains(&marks)
}

fn validate_marks_requirement(
    qualification_id: Option<&str>,
    employment_type: Option<&str>,
    marks: Option<i32>,
    course_status: Option<&str>,
    required: bool,
) -> AppResult<()> {
    if !required && marks.is_none() && course_status.is_none() {
        return Ok(());
    }
    if qualification_id.is_none_or(|id| id.trim().is_empty()) {
        return Err(AppError::BadRequest("Choose a qualification".into()));
    }
    if !marks.is_some_and(valid_marks) {
        return Err(AppError::BadRequest("Enter minimum marks from 0 to 100% with up to two decimal places".into()));
    }
    match (employment_type, course_status) {
        (Some("INTERN"), Some("PURSUING" | "COMPLETED")) => Ok(()),
        (Some("INTERN"), _) => Err(AppError::BadRequest("Choose the intern's course status".into())),
        (_, None) => Ok(()),
        _ => Err(AppError::BadRequest("Course status applies to internship requests".into())),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MarksRequirement {
    minimum_marks_bps: Option<i32>,
    qualification_course_status: Option<String>,
    #[serde(skip)]
    hiring_terms: Option<terms::HiringTerms>,
    #[serde(skip)]
    candidate_package: Option<i32>,
}

pub fn validate_new_request(meta: &Value) -> AppResult<()> {
    validate_request(meta, true).map(|_| ())
}

fn validate_request(meta: &Value, require_marks: bool) -> AppResult<MarksRequirement> {
    profiles::Preference::parse(&json!({
        "jobType": meta.get("jobType"), "skills": meta.get("skills").cloned().unwrap_or(json!([])),
        "expectedSalary": meta.get("salaryMax").or_else(||meta.get("salaryOffered")).cloned().unwrap_or(json!(0)),
        "employmentType": meta.get("employmentType"),
        "experienceYears": meta.get("experienceMinYears").cloned().unwrap_or(json!(0))
    }))?;
    let vacancies = meta.get("vacancies").and_then(Value::as_i64).unwrap_or(1);
    if !(1..=25).contains(&vacancies) {
        return Err(AppError::BadRequest(
            "Vacancies must be between 1 and 25".into(),
        ));
    }
    let min = meta.get("salaryMin").and_then(Value::as_f64).unwrap_or(0.0);
    let max = meta
        .get("salaryMax")
        .or_else(|| meta.get("salaryOffered"))
        .and_then(Value::as_f64)
        .unwrap_or(0.0);
    let employment = profiles::employment_type(meta["employmentType"].as_str())?;
    let hiring_terms = terms::HiringTerms::parse(&meta["hiringTerms"], employment.as_deref())?;
    let unpaid = hiring_terms.as_ref().is_some_and(terms::HiringTerms::unpaid);
    let is_intern = employment.as_deref() == Some("INTERN");
    if (unpaid && (min != 0.0 || max != 0.0
        || meta["salaryOffered"].as_f64().unwrap_or_default() != 0.0
        || meta["salaryNegotiable"].as_bool() == Some(true)))
        || (!unpaid && (min < 0.0 || max <= 0.0 || min > max))
        || (hiring_terms.is_some() && is_intern
            && (meta["salaryPeriod"].as_str() != Some("MONTHLY") || (!unpaid && min < 1.0)))
    {
        return Err(AppError::BadRequest(
            "Provide a valid salary or monthly stipend for the selected compensation type".into(),
        ));
    }
    let mut criteria: MarksRequirement = serde_json::from_value(meta.clone())
        .map_err(|_| AppError::BadRequest("Invalid qualification marks or course status".into()))?;
    criteria.hiring_terms = hiring_terms;
    criteria.candidate_package = candidate_package(meta)?;
    if criteria.candidate_package.is_some() && vacancies > 20 {
        return Err(AppError::BadRequest("Candidate packages support at most 20 vacancies".into()));
    }
    validate_marks_requirement(
        meta["qualificationId"].as_str(),
        employment.as_deref(),
        criteria.minimum_marks_bps,
        criteria.qualification_course_status.as_deref(),
        require_marks,
    )?;
    Ok(criteria)
}

pub async fn validate_catalogue(state: &AppState, meta: &Value) -> AppResult<()> {
    validate_catalogue_ids(state, meta, true).await
}

/// `required` is for a new Hire Employee request. Candidate profiles only
/// check the ids they actually send, including an explicit clear.
pub async fn validate_profile_catalogue(state: &AppState, meta: &Value) -> AppResult<()> {
    validate_catalogue_ids(state, meta, false).await
}

/// Paid renewal: catalogue rows may have been deactivated since the profile was saved.
pub async fn validate_renewal_profile_catalogue(
    state: &AppState,
    meta: &Value,
    preference_id: Uuid,
    user_id: Uuid,
) -> AppResult<()> {
    let row = sqlx::query(&format!(
        r#"SELECT {JOB_PREFERENCE_COLS} FROM job_preferences WHERE id = $1 AND "userId" = $2 AND "isActive" = true"#
    ))
    .bind(preference_id)
    .bind(user_id)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::BadRequest("Profile to renew was not found".into()))?;
    let previous = pref_json(&row);
    validate_merged_catalogue(state, meta, &previous).await
}

/// Check the profile that will be stored. Ids already saved may stay after
/// deactivation. A new id, or a skill kept after the position changes, must
/// still be an active catalogue row for that position.
pub async fn validate_merged_catalogue(
    state: &AppState,
    merged: &Value,
    previous: &Value,
) -> AppResult<()> {
    if merged.get("positionIds").is_some() || previous.get("positionIds").is_some() {
        return Err(AppError::BadRequest(
            "Job preferences use positionId, not positionIds".into(),
        ));
    }
    validate_position_set(
        state,
        merged,
        previous,
        &preference_position(merged),
        &preference_position(previous),
    )
    .await
}

async fn validate_position_set(
    state: &AppState,
    merged: &Value,
    previous: &Value,
    positions: &[String],
    prev_positions: &[String],
) -> AppResult<()> {
    let positions_same = same_ids(positions, prev_positions);
    let sector_id = text_field(merged, "sectorId");
    let prev_sector = text_field(previous, "sectorId");
    let sector_same = sector_id == prev_sector;
    let specs = id_values(merged.get("specializationIds"));
    let skills = id_values(merged.get("skillIds"));
    let prev_specs = id_values(previous.get("specializationIds"));
    let prev_skills = id_values(previous.get("skillIds"));
    if positions.is_empty() && (!specs.is_empty() || !skills.is_empty()) {
        return Err(AppError::BadRequest(
            "Choose a position before saving specializations or skills".into(),
        ));
    }
    for position_id in positions {
        let kept = prev_positions.iter().any(|id| id == position_id);
        if kept && positions_same && sector_same {
            continue;
        }
        if !kept || !sector_same {
            if sector_id.is_empty() {
                let active: bool = sqlx::query_scalar(
                    r#"SELECT EXISTS(SELECT 1 FROM hiring_positions WHERE id = $1 AND "isActive")"#,
                )
                .bind(position_id)
                .fetch_one(&state.db)
                .await?;
                if !active && !kept {
                    return Err(AppError::BadRequest("That position is not active".into()));
                }
            } else {
                let linked: bool = sqlx::query_scalar(
                    r#"SELECT EXISTS(
                         SELECT 1 FROM hiring_positions p
                         JOIN hiring_sector_positions sp ON sp."positionId" = p.id
                         JOIN hiring_sectors s ON s.id = sp."sectorId"
                         WHERE p.id = $1 AND p."isActive" AND s.id = $2 AND s."isActive"
                       )"#,
                )
                .bind(position_id)
                .bind(&sector_id)
                .fetch_one(&state.db)
                .await?;
                if !linked {
                    return Err(AppError::BadRequest(
                        "That position is not an active choice in the selected sector".into(),
                    ));
                }
            }
        }
    }
    for spec_id in &specs {
        if positions_same && prev_specs.iter().any(|id| id == spec_id) {
            continue;
        }
        let ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(
                 SELECT 1 FROM hiring_specializations
                 WHERE id = $1 AND "isActive" AND "positionId" = ANY($2)
               )"#,
        )
        .bind(spec_id)
        .bind(positions)
        .fetch_one(&state.db)
        .await?;
        if !ok {
            return Err(AppError::BadRequest(
                "A specialization does not belong to the selected position".into(),
            ));
        }
    }
    for skill_id in &skills {
        if positions_same && prev_skills.iter().any(|id| id == skill_id) {
            continue;
        }
        let ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(
                 SELECT 1 FROM hiring_position_skills ps
                 JOIN hiring_skills s ON s.id = ps."skillId"
                 WHERE s.id = $1 AND s."isActive" AND ps."isActive" AND ps."positionId" = ANY($2)
               )"#,
        )
        .bind(skill_id)
        .bind(positions)
        .fetch_one(&state.db)
        .await?;
        if !ok {
            return Err(AppError::BadRequest(
                "A skill is not on the selected position".into(),
            ));
        }
    }
    let qualification_id = text_field(merged, "qualificationId");
    let prev_qualification = text_field(previous, "qualificationId");
    if !qualification_id.is_empty() && qualification_id != prev_qualification {
        let ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_qualifications WHERE id = $1 AND "isActive")"#,
        )
        .bind(&qualification_id)
        .fetch_one(&state.db)
        .await?;
        if !ok {
            return Err(AppError::BadRequest("That qualification is not active".into()));
        }
    }
    let location_id = text_field(merged, "locationId");
    let prev_location = text_field(previous, "locationId");
    if !location_id.is_empty() && location_id != prev_location {
        let ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_locations WHERE id = $1 AND "isActive")"#,
        )
        .bind(&location_id)
        .fetch_one(&state.db)
        .await?;
        if !ok {
            return Err(AppError::BadRequest("That work location is not active".into()));
        }
    }
    let language_ids = id_values(merged.get("languageIds"));
    let prev_languages = id_values(previous.get("languageIds"));
    for lang_id in &language_ids {
        if prev_languages.iter().any(|id| id == lang_id) {
            continue;
        }
        let ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_languages WHERE id = $1 AND "isActive")"#,
        )
        .bind(lang_id)
        .fetch_one(&state.db)
        .await?;
        if !ok {
            return Err(AppError::BadRequest(
                "A language selection is not in the hiring language master".into(),
            ));
        }
    }
    Ok(())
}

fn preference_position(meta: &Value) -> Vec<String> {
    let one = text_field(meta, "positionId");
    if one.is_empty() {
        Vec::new()
    } else {
        vec![one]
    }
}

pub async fn validate_merged_talent(
    state: &AppState,
    merged: &Value,
    previous: &Value,
) -> AppResult<()> {
    let positions = id_values(merged.get("positionIds"));
    let prev_positions = id_values(previous.get("positionIds"));
    validate_position_set(state, merged, previous, &positions, &prev_positions).await
}

fn same_ids(left: &[String], right: &[String]) -> bool {
    let mut left = left.to_vec();
    let mut right = right.to_vec();
    left.sort();
    right.sort();
    left == right
}

async fn validate_catalogue_ids(state: &AppState, meta: &Value, required: bool) -> AppResult<()> {
    let sector_id = text_field(meta, "sectorId");
    let position_id = text_field(meta, "positionId");
    let location_id = text_field(meta, "locationId");
    if required && (position_id.is_empty() || sector_id.is_empty() || location_id.is_empty()) {
        return Err(AppError::BadRequest(
            "Choose a sector, position and work location from the catalogue".into(),
        ));
    }
    if position_id.is_empty() {
        let specs = id_values(meta.get("specializationIds"));
        let skills = id_values(meta.get("skillIds"));
        if !specs.is_empty() || !skills.is_empty() {
            return Err(AppError::BadRequest(
                "Choose a position before saving specializations or skills".into(),
            ));
        }
    } else if sector_id.is_empty() {
        let position_only: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_positions WHERE id = $1 AND "isActive")"#,
        )
        .bind(&position_id)
        .fetch_one(&state.db)
        .await?;
        if !position_only {
            return Err(AppError::BadRequest("That position is not active".into()));
        }
    } else {
        let position_ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(
                 SELECT 1 FROM hiring_positions p
                 JOIN hiring_sector_positions sp ON sp."positionId" = p.id
                 JOIN hiring_sectors s ON s.id = sp."sectorId"
                 WHERE p.id = $1 AND p."isActive" AND s.id = $2 AND s."isActive"
               )"#,
        )
        .bind(&position_id)
        .bind(&sector_id)
        .fetch_one(&state.db)
        .await?;
        if !position_ok {
            return Err(AppError::BadRequest(
                "That position is not an active choice in the selected sector".into(),
            ));
        }
    }
    let spec_ids = id_values(meta.get("specializationIds"));
    if required && spec_ids.len() > 1 {
        let allows_multiple: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_positions WHERE id=$1 AND "fieldPattern"='specializationMulti')"#,
        )
        .bind(&position_id)
        .fetch_one(&state.db)
        .await?;
        if !allows_multiple {
            return Err(AppError::BadRequest("Choose at most one position type".into()));
        }
    }
    if !spec_ids.is_empty() {
        let found: i64 = sqlx::query_scalar(
            r#"SELECT COUNT(*) FROM hiring_specializations
               WHERE "positionId" = $1 AND "isActive" AND id = ANY($2)"#,
        )
        .bind(&position_id)
        .bind(&spec_ids)
        .fetch_one(&state.db)
        .await?;
        if found != spec_ids.len() as i64 {
            return Err(AppError::BadRequest(
                "A specialization does not belong to the selected position".into(),
            ));
        }
    }
    let skill_ids = id_values(meta.get("skillIds"));
    if !skill_ids.is_empty() {
        let found: i64 = sqlx::query_scalar(
            r#"SELECT COUNT(*) FROM hiring_position_skills ps
               JOIN hiring_skills s ON s.id = ps."skillId"
               WHERE ps."positionId" = $1 AND s."isActive" AND ps."isActive" AND s.id = ANY($2)"#,
        )
        .bind(&position_id)
        .bind(&skill_ids)
        .fetch_one(&state.db)
        .await?;
        if found != skill_ids.len() as i64 {
            return Err(AppError::BadRequest(
                "A skill is not on the selected position".into(),
            ));
        }
    }
    let qualification_id = text_field(meta, "qualificationId");
    if !qualification_id.is_empty() {
        let ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_qualifications WHERE id = $1 AND "isActive")"#,
        )
        .bind(&qualification_id)
        .fetch_one(&state.db)
        .await?;
        if !ok {
            return Err(AppError::BadRequest(
                "That qualification is not active".into(),
            ));
        }
    }
    if !location_id.is_empty() {
        let location_ok: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM hiring_locations WHERE id = $1 AND "isActive")"#,
        )
        .bind(&location_id)
        .fetch_one(&state.db)
        .await?;
        if !location_ok {
            return Err(AppError::BadRequest(
                "That work location is not active".into(),
            ));
        }
    } else if required {
        return Err(AppError::BadRequest(
            "Choose a work location from the catalogue".into(),
        ));
    }
    let language_ids = id_values(meta.get("languageIds"));
    if !language_ids.is_empty() {
        let found: i64 = sqlx::query_scalar(
            r#"SELECT COUNT(*) FROM hiring_languages WHERE id = ANY($1) AND "isActive""#,
        )
        .bind(&language_ids)
        .fetch_one(&state.db)
        .await?;
        if found != language_ids.len() as i64 {
            return Err(AppError::BadRequest(
                "A language selection is not in the hiring language master".into(),
            ));
        }
    }
    Ok(())
}

fn id_values(value: Option<&Value>) -> Vec<String> {
    match value {
        Some(Value::Array(items)) => items
            .iter()
            .filter_map(|v| v.as_str().map(str::trim).filter(|s| !s.is_empty()).map(str::to_owned))
            .collect(),
        Some(Value::String(text)) => text
            .split(',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .collect(),
        _ => Vec::new(),
    }
}

fn text_field(meta: &Value, key: &str) -> String {
    meta.get(key).and_then(|v| v.as_str()).unwrap_or("").trim().to_string()
}

async fn start_request(
    state: &AppState,
    employer_id: &str,
    meta: &Value,
    payment_order_id: Option<Uuid>,
    razorpay_payment_id: Option<&str>,
) -> AppResult<Uuid> {
    if let Some(payment_id) = payment_order_id {
        if let Some(existing) = sqlx::query_scalar::<_, Uuid>(
            r#"SELECT id FROM hiring_requests WHERE "paymentOrderId" = $1"#,
        )
        .bind(payment_id)
        .fetch_optional(&state.db)
        .await?
        {
            return Ok(existing);
        }
    }
    let qualification = validate_request(meta, payment_order_id.is_none())?;
    // The order was checked before Razorpay opened. A later catalogue
    // deactivation must not strand a captured payment.
    if payment_order_id.is_none() {
        validate_catalogue(state, meta).await?;
    }
    let employer = Uuid::parse_str(employer_id)?;
    let job_type = meta
        .get("jobType")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    if job_type.is_empty() {
        return Err(AppError::BadRequest("jobType is required".into()));
    }
    let vacancies = meta
        .get("vacancies")
        .and_then(|v| v.as_i64())
        .unwrap_or(1)
        .max(1) as i32;
    let fee = meta.get("fee").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
    let credit_applied = meta
        .get("creditApplied")
        .and_then(|v| v.as_i64())
        .unwrap_or(0) as i32;
    let skills: Vec<String> = meta
        .get("skills")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(|s| s.trim().to_string()))
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default();
    let location = meta.get("location").and_then(|v| v.as_str());
    let salary_offered = meta
        .get("salaryOffered")
        .and_then(|v| v.as_f64())
        .unwrap_or(0.0);
    let salary_min = meta
        .get("salaryMin")
        .and_then(|v| v.as_f64())
        .unwrap_or(0.0);
    let salary_max = meta
        .get("salaryMax")
        .and_then(|v| v.as_f64())
        .unwrap_or(salary_offered);
    let salary_negotiable = meta
        .get("salaryNegotiable")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    if !salary_offered.is_finite()
        || !salary_min.is_finite()
        || !salary_max.is_finite()
        || salary_offered < 0.0
        || salary_min < 0.0
        || salary_max < 0.0
        || salary_max > 99_999_999.0
        || salary_min > salary_max
    {
        return Err(AppError::BadRequest(
            "Salary minimum cannot exceed the maximum".into(),
        ));
    }
    let employment_type =
        profiles::employment_type(meta.get("employmentType").and_then(Value::as_str))?;
    let experience_min = meta
        .get("experienceMinYears")
        .and_then(|v| v.as_i64())
        .unwrap_or(0)
        .max(0) as i32;
    let description = meta
        .get("description")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    if description.len() > 10000 {
        return Err(AppError::BadRequest("Description is too long".into()));
    }
    let target_interested = qualification.candidate_package.unwrap_or(vacancies * 3);
    let fee_dec = rust_decimal::Decimal::from(fee);
    let credit_dec = rust_decimal::Decimal::from(credit_applied);

    let basic = crate::master_admin::plan_value(&state.db, "hiring_basic_limit").await?;
    let mut tx = state.db.begin().await?;
    let balance: rust_decimal::Decimal =
        sqlx::query_scalar(r#"SELECT "hiringCreditBalance" FROM users WHERE id = $1 FOR UPDATE"#)
            .bind(employer)
            .fetch_one(&mut *tx)
            .await?;
    if let Some(payment_id) = payment_order_id {
        if let Some(existing) = sqlx::query_scalar::<_, Uuid>(
            r#"SELECT id FROM hiring_requests WHERE "paymentOrderId" = $1"#,
        )
        .bind(payment_id)
        .fetch_optional(&mut *tx)
        .await?
        {
            return Ok(existing);
        }
    }
    if let Some(payment_id) = payment_order_id {
        let credit_released: bool = sqlx::query_scalar(
            r#"SELECT "creditReleasedAt" IS NOT NULL FROM payment_orders WHERE id=$1"#,
        ).bind(payment_id).fetch_one(&mut *tx).await?;
        if credit_released {
            return Err(AppError::Conflict("HIRING_CHECKOUT_EXPIRED".into()));
        }
    }
    let business=resolve_business(state,employer_id,meta).await?;
    if payment_order_id.is_none() {
        crate::plans::check_hiring_limit(&mut tx, employer, business, basic).await?;
    }
    let other_reserved = reserved_hiring_credit(&mut *tx, employer, payment_order_id).await?;
    if fee != request_fee(vacancies, qualification.candidate_package)?
        || credit_applied < 0
        || credit_applied > fee
        || balance - other_reserved < credit_dec
    {
        return Err(AppError::Conflict(
            "Hiring credit changed; request could not be funded".into(),
        ));
    }
    if payment_order_id.is_none() && credit_applied != fee {
        return Err(AppError::BadRequest(
            "Payment is required before matching starts".into(),
        ));
    }
    if credit_applied > 0 {
        sqlx::query(
            r#"UPDATE users SET "hiringCreditBalance" = "hiringCreditBalance" - $1
               WHERE id = $2"#,
        )
        .bind(credit_dec)
        .bind(employer)
        .execute(&mut *tx)
        .await?;
    }

    let sector_id = meta.get("sectorId").and_then(|v| v.as_str()).map(str::to_owned);
    let position_id = meta.get("positionId").and_then(|v| v.as_str()).map(str::to_owned);
    let specialization_ids = id_list(meta.get("specializationIds"));
    let skill_ids = id_list(meta.get("skillIds"));
    let qualification_id = meta.get("qualificationId").and_then(|v| v.as_str()).map(str::to_owned);
    let qualification_required = qualification.minimum_marks_bps.is_some()
        || meta["qualificationRequired"].as_bool().unwrap_or(false);
    let salary_period = meta.get("salaryPeriod").and_then(|v| v.as_str()).unwrap_or("MONTHLY");
    let location_id = meta.get("locationId").and_then(|v| v.as_str()).map(str::to_owned);
    let address_text = meta.get("addressText").and_then(|v| v.as_str()).map(str::to_owned);
    let location_status = if location_id.is_some() { "MAPPED" } else { "UNRESOLVED" };
    let work_mode = match meta.get("workMode").and_then(|v| v.as_str()).unwrap_or("ONSITE") {
        "REMOTE" => "REMOTE",
        "HYBRID" => "HYBRID",
        _ => "ONSITE",
    };
    let language_ids = id_list(meta.get("languageIds"));
    let request_id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO hiring_requests (
            id, "employerId", "jobType", skills, location, "salaryOffered", "salaryMin", "salaryMax",
            "salaryNegotiable", "employmentType", "experienceMinYears", vacancies, "targetInterested",
            "feeAmount", "creditApplied", "paymentOrderId", "razorpayPaymentId", status, "deadlineAt", "businessId", description,
            "sectorId", "positionId", "specializationIds", "skillIds", "qualificationId", "qualificationRequired",
            "salaryPeriod", "locationId", "addressText", "locationMatchStatus", "workMode", "languageIds",
            "minimumMarksBps", "qualificationCourseStatus", "hiringTerms", "candidatePackage"
        ) VALUES (
            $1, $2, $3, $4, $5, $6, $7, $8, $9, $10::hiring_requests_employmenttype_enum, $11, $12, $13, $14, $15, $16, $17, 'COLLECTING',
            NOW() + INTERVAL '24 hours', $18, $19,
            $20, $21, $22, $23, $24, $25, $26, $27, $28, $29, $30, $31, $32, $33, $34, $35
        )"#,
    )
    .bind(request_id)
    .bind(employer)
    .bind(job_type)
    .bind(skills.join(","))
    .bind(location)
    .bind(salary_offered)
    .bind(salary_min)
    .bind(salary_max)
    .bind(salary_negotiable)
    .bind(employment_type)
    .bind(experience_min)
    .bind(vacancies)
    .bind(target_interested)
    .bind(fee_dec)
    .bind(credit_dec)
    .bind(payment_order_id)
    .bind(razorpay_payment_id)
    .bind(business)
    .bind(description)
    .bind(sector_id)
    .bind(position_id)
    .bind(specialization_ids)
    .bind(skill_ids)
    .bind(qualification_id)
    .bind(qualification_required)
    .bind(salary_period)
    .bind(location_id)
    .bind(address_text)
    .bind(location_status)
    .bind(work_mode)
    .bind(language_ids)
    .bind(qualification.minimum_marks_bps)
    .bind(qualification.qualification_course_status)
    .bind(qualification.hiring_terms.map(sqlx::types::Json))
    .bind(qualification.candidate_package)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    engine::schedule_hiring_engine(state.clone(), request_id.to_string());
    Ok(request_id)
}

pub async fn create_preference_from_payment(
    state: &AppState,
    user_id: &str,
    meta: &Value,
    payment_id:Uuid,
) -> AppResult<()> {
    profiles::create(state, user_id, meta, true,Some(payment_id)).await?;
    Ok(())
}
