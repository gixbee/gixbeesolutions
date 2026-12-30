use axum::{
    extract::{Path, Query, State},
    routing::{get, patch, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

mod applications;
mod privacy;

use crate::common::pg::JOB_POST_COLS;
use crate::error::{AppError, AppResult};
use crate::match_engine::recommend::{salary_amount, MatchPage};
use crate::matching::terms::{request_modes, work_modes, work_schedules};
use crate::matching::{id_list, validate_catalogue_fields, validate_job_mapping};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;
use applications::{apply, job_applications, my_applications};
pub(crate) use applications::{
    cleanup_applications, notify_status, refresh_applications, ApplicationSource,
};
pub(crate) use privacy::redact_job;

/// Use the timestamp returned by the action write. A stale submission in
/// another position must roll back if a concurrent response won the race.
/// Employer decisions on existing applications always remain possible.
pub(crate) async fn record_offer_action(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    candidate: Uuid,
    company: Uuid,
    action: &str,
    occurred: chrono::DateTime<chrono::Utc>,
    new_offer: bool,
) -> AppResult<()> {
    let allowed: bool =
        sqlx::query_scalar("SELECT record_hiring_offer_restriction($1,$2,$3,$4,$5)")
            .bind(candidate)
            .bind(company)
            .bind(action)
            .bind(occurred)
            .bind(new_offer)
            .fetch_one(&mut **tx)
            .await?;
    if !allowed {
        return Err(AppError::Conflict(
            "This company's offers are temporarily unavailable.".into(),
        ));
    }
    Ok(())
}

// Contact requests, explicit consent and résumé sharing follow the same
// restrictions as sending a message. Serialize with pair-wide block changes,
// then recheck against a fresh snapshot in case the lock had to wait.
pub(crate) async fn require_open_chat(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    id: Uuid,
    employer: Uuid,
    candidate: Uuid,
) -> AppResult<()> {
    crate::messages::lock_pair(tx, employer, candidate).await?;
    let allowed: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM job_chats
            WHERE id=$1 AND employer_id=$2 AND candidate_id=$3
              AND job_chat_sendable(id) AND NOT job_chat_blocked(employer_id,candidate_id))",
    )
    .bind(id)
    .bind(employer)
    .bind(candidate)
    .fetch_one(&mut **tx)
    .await?;
    if !allowed {
        return Err(AppError::Forbidden(
            "Sharing is unavailable for this application".into(),
        ));
    }
    Ok(())
}

// Shared by the board, Smart Hiring and employer workspaces. An absent or
// unknown kind is never evidence that the business hires for itself.
pub(crate) const ELIGIBLE_EMPLOYERS: &str = if crate::businesses::STAFFING_ENABLED {
    r#"(SELECT * FROM businesses WHERE type='HIRING' AND status='VERIFIED'
        AND "hiringProfile"->>'employerKind' IN ('DIRECT','STAFFING'))"#
} else {
    r#"(SELECT * FROM businesses WHERE type='HIRING' AND status='VERIFIED'
        AND "hiringProfile"->>'employerKind'='DIRECT')"#
};

// Job posts and live requests store the selected catalogue IDs in order.
pub(crate) fn specialization_labels_sql(job: &'static str) -> String {
    format!(
        r#"ARRAY(SELECT a.label FROM unnest(string_to_array({job}."specializationIds", ','))
            WITH ORDINALITY v(id,n) JOIN hiring_specializations a
            ON a.id=btrim(v.id) AND a."positionId"={job}."positionId" ORDER BY v.n)"#
    )
}

fn employer_jobs() -> String {
    let types = specialization_labels_sql("j");
    format!(
        r#"(SELECT j.*, b.name AS "businessName", q.label AS "qualificationLabel",
                   b.status='VERIFIED' AS "businessVerified", p."typeLabel", {types} AS "specializationLabels",
                   COALESCE(p.is_work_mode_applicable, TRUE) AS "isWorkModeApplicable"
            FROM (SELECT {JOB_POST_COLS} FROM job_posts) j
            JOIN {ELIGIBLE_EMPLOYERS} b ON b.id=j."businessId" AND b."ownerId"=j."employerId"
            LEFT JOIN hiring_positions p ON p.id=j."positionId"
            LEFT JOIN hiring_qualifications q ON q.id=j."qualificationId") jobs"#
    )
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/businesses", get(hiring_businesses))
        .route("/jobs", get(list_jobs).post(create_job))
        .route("/jobs/matched", get(matched_jobs))
        .route("/my-jobs", get(my_jobs))
        .route("/my-applications", get(my_applications))
        .route(
            "/jobs/{id}/matches/{candidate_id}/invite",
            post(invite_candidate),
        )
        .route(
            "/jobs/{id}/matches/{candidate_id}/not-suitable",
            post(not_suitable),
        )
        .route("/jobs/{id}/matches", get(job_matches))
        .route("/jobs/{id}/interest", post(apply))
        .route("/jobs/{id}/not-interested", post(job_not_interested))
        .route("/jobs/{id}", get(get_job).patch(close_job))
        .route("/jobs/{id}/schedules", patch(update_schedules))
        .route("/jobs/{id}/work-modes", patch(update_work_modes))
        .route("/jobs/{id}/apply", post(apply))
        .route("/jobs/{id}/applications", get(job_applications))
        .route("/applications/{id}/withdraw", post(withdraw))
        .route(
            "/applications/{id}/status",
            patch(update_application_status),
        )
}

// Hire Service can operate independently of the business management screens.
// Only include the identity of employers this user may hire for.
async fn hiring_businesses(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let rows = sqlx::query_scalar(&format!(
        r#"SELECT jsonb_build_object('id',id,'name',name,'type',type,'status',status,
               'hiringProfile',jsonb_build_object('employerKind',"hiringProfile"->>'employerKind'))
           FROM {ELIGIBLE_EMPLOYERS} b WHERE "ownerId"=$1 ORDER BY name,id"#
    ))
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows))
}

async fn list_jobs(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<MatchPage>,
) -> AppResult<Json<Vec<Value>>> {
    let schedules = q.schedules()?;
    let rows = sqlx::query(&format!(
        r#"SELECT * FROM {} WHERE "isActive" AND status='PUBLISHED'
        AND "createdAt" > NOW() - INTERVAL '24 hours'
        AND NOT user_access_blocked("employerId",'hire_service')
        AND NOT hiring_offer_restricted($2,"businessId")
        AND (cardinality($1::text[]) = 0 OR "workSchedules" && $1)
        ORDER BY "createdAt" DESC LIMIT 100"#,
        employer_jobs()
    ))
    .bind(schedules)
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|row| {
                let mut job = post_json(row, false);
                redact_job(&mut job);
                job
            })
            .collect(),
    ))
}

async fn matched_jobs(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<MatchPage>,
) -> AppResult<Json<Value>> {
    let mut body =
        crate::match_engine::recommend::jobs_for_seeker(&state, Uuid::parse_str(&user.user_id)?, q)
            .await?;
    redact_job(&mut body);
    Ok(Json(body))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BusinessFilter {
    business_id: Option<Uuid>,
}
async fn my_jobs(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<BusinessFilter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT * FROM {} WHERE "employerId" = $1 AND ($2::uuid IS NULL OR "businessId"=$2) ORDER BY "createdAt" DESC LIMIT 100"#,
        employer_jobs()
    ))
    .bind(uid)
    .bind(filter.business_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(|row| post_json(row, true)).collect()))
}

// Only an explicit remote-only posting can waive the physical location.
fn post_location(body: &mut Value, modes: &[String]) -> AppResult<()> {
    if modes == ["REMOTE"] {
        body["location"] = json!("Remote");
        for key in ["locationId", "addressText", "lat", "lng"] {
            body[key] = Value::Null;
        }
        return Ok(());
    }
    let pin = body["lat"].as_f64().zip(body["lng"].as_f64());
    if (!body["lat"].is_null() || !body["lng"].is_null())
        && !pin.is_some_and(|(lat, lng)| lat.abs() <= 90.0 && lng.abs() <= 180.0)
    {
        return Err(AppError::BadRequest(
            "Provide a valid work location pin".into(),
        ));
    }
    let place = body["locationId"]
        .as_str()
        .map(str::trim)
        .filter(|id| !id.is_empty());
    let location = body["location"].as_str().unwrap_or_default().trim();
    if location.eq_ignore_ascii_case("Remote")
        || (location.is_empty() && place.is_none() && pin.is_none())
    {
        return Err(AppError::BadRequest("Provide a work location".into()));
    }
    body["locationId"] = json!(place);
    Ok(())
}

async fn create_job(
    State(state): State<AppState>,
    user: AuthUser,
    Json(mut body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let id = Uuid::new_v4();
    let schedules = work_schedules(&body)?;
    let settings = validate_job_mapping(&state, &body).await?;
    let modes = request_modes(&body, settings.is_work_mode_applicable)?;
    if !settings.is_work_mode_applicable || body.get("workModes").is_some() {
        post_location(&mut body, &modes)?;
    }
    let title = body
        .get("title")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    let description = body
        .get("description")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    if title.is_empty() || title.len() > 200 || description.is_empty() || description.len() > 10000
    {
        return Err(AppError::BadRequest(
            "Provide a job title and description".into(),
        ));
    }
    let salary_min = body.get("salaryMin").and_then(Value::as_f64);
    let salary_max = body.get("salaryMax").and_then(Value::as_f64);
    if [salary_min, salary_max]
        .into_iter()
        .flatten()
        .any(|v| !v.is_finite() || v < 0.0 || v > 99_999_999.0)
        || salary_min
            .zip(salary_max)
            .is_some_and(|(min, max)| min > max)
    {
        return Err(AppError::BadRequest(
            "Provide a valid monthly salary range".into(),
        ));
    }
    let openings = match body.get("openings") {
        None => 1,
        Some(n) => n
            .as_i64()
            .and_then(|v| i32::try_from(v).ok())
            .filter(|v| *v > 0)
            .ok_or_else(|| AppError::BadRequest("Provide a positive number of openings".into()))?,
    };
    // The board allows free-text jobs, but any selected catalogue IDs must
    // still be valid at publication time.
    let qualification = body["qualificationId"]
        .as_str()
        .map(str::trim)
        .filter(|id| !id.is_empty());
    let qualification_required = body["qualificationRequired"] == true;
    if qualification_required && qualification.is_none() {
        return Err(AppError::BadRequest(
            "Choose a minimum qualification".into(),
        ));
    }
    validate_catalogue_fields(&state, &body, false, &settings).await?;
    let skills: Vec<String> = body
        .get("requiredSkills")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|s| s.as_str().map(String::from))
                .collect()
        })
        .unwrap_or_default();
    let mut tx = state.db.begin().await?;
    let business = crate::matching::lock_hiring_business(&mut tx, uid, &body).await?;
    sqlx::query(
        r#"INSERT INTO job_posts (id, "employerId", title, description, "requiredSkills", "jobType", experience, location, "salaryMin", "salaryMax", "isActive","businessId","workMode","salaryPeriod",lat,lng,"experienceMin",status,openings,
              "sectorId","positionId","specializationIds","skillIds","qualificationId","qualificationRequired","locationId","addressText","locationMatchStatus","workSchedules","workSchedule","drivingPreferences","workModes")
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, true,$11,COALESCE(($12::text[])[1],'ONSITE'),$13,$14,$15,$16,'PUBLISHED',$26,
              $17,$18,$19,$20,$21,$22,$23,$24,CASE WHEN $23 IS NULL THEN 'UNRESOLVED' ELSE 'MAPPED' END,$25,($25::text[])[1],$27,$12)"#,
    )
    .bind(id)
    .bind(uid)
    .bind(body.get("title").and_then(|v| v.as_str()).unwrap_or(""))
    .bind(body.get("description").and_then(|v| v.as_str()).unwrap_or(""))
    .bind(skills.join(","))
    .bind(body.get("jobType").and_then(|v| v.as_str()))
    .bind(body.get("experience").and_then(|v| v.as_str()))
    .bind(body.get("location").and_then(|v| v.as_str()))
    .bind(body.get("salaryMin").and_then(|v| v.as_f64()))
    .bind(body.get("salaryMax").and_then(|v| v.as_f64()))
    .bind(business)
    .bind(settings.is_work_mode_applicable.then_some(modes))
    .bind(body.get("salaryPeriod").and_then(|v| v.as_str()).unwrap_or("MONTHLY"))
    .bind(body.get("lat").and_then(|v| v.as_f64()))
    .bind(body.get("lng").and_then(|v| v.as_f64()))
    .bind(body.get("experienceMin").and_then(|v| v.as_f64()).or_else(|| {
        body.get("experience").and_then(|v| v.as_str()).map(|label| {
            crate::match_engine::skills::parse_years(label) as f64
        })
    }))
    .bind(body["sectorId"].as_str().map(str::trim).filter(|id| !id.is_empty()))
    .bind(body["positionId"].as_str().map(str::trim).filter(|id| !id.is_empty()))
    .bind(id_list(body.get("specializationIds")))
    .bind(id_list(body.get("skillIds")))
    .bind(qualification)
    .bind(qualification_required)
    .bind(body.get("locationId").and_then(|v| v.as_str()))
    .bind(body.get("addressText").and_then(|v| v.as_str()))
    .bind(schedules)
    .bind(openings)
    .bind(settings.driving_preferences)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    crate::match_engine::persist::sync_job_skills(&state, id, &skills).await;
    crate::match_engine::persist::save_job_embedding(
        &state,
        id,
        &crate::match_engine::embeddings::job_text(
            title,
            body.get("jobType").and_then(|v| v.as_str()).unwrap_or(""),
            description,
            &skills,
        ),
    )
    .await;
    get_job(State(state), user, Path(id.to_string())).await
}

async fn get_job(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let pid = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let row = sqlx::query(&format!(
        r#"SELECT * FROM {} WHERE id = $1 AND ("employerId"=$2 OR (
          "isActive" AND status='PUBLISHED' AND "createdAt" > NOW() - INTERVAL '24 hours'
          AND NOT user_access_blocked("employerId",'hire_service')
          AND NOT hiring_offer_restricted($2,"businessId")
          AND NOT EXISTS(SELECT FROM matching_events e WHERE e."jobPostId"=$1
              AND e."candidateId"=$2 AND e."eventType"='JOB_NOT_INTERESTED')
        ))"#,
        employer_jobs()
    ))
    .bind(pid)
    .bind(uid)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Job post not found".into()))?;
    let owner = row.get::<Uuid, _>("employerId") == uid;
    let mut value = post_json(&row, owner);
    if !owner {
        if let Some(block) = crate::match_engine::recommend::annotate_job(&state, uid, pid).await? {
            value["match"] = block;
        }
        redact_job(&mut value);
    }
    Ok(Json(value))
}

#[derive(Deserialize)]
struct PageQuery {
    page: Option<i64>,
    limit: Option<i64>,
}

impl PageQuery {
    fn bounds(&self) -> (i64, i64) {
        let limit = self.limit.unwrap_or(100).clamp(1, 100);
        let offset = self
            .page
            .unwrap_or(1)
            .max(1)
            .saturating_sub(1)
            .saturating_mul(limit);
        (limit, offset)
    }
}

async fn withdraw(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let aid = Uuid::parse_str(&id)?;
    let mut tx = state.db.begin().await?;
    let changed=sqlx::query_scalar::<_,Uuid>(r#"UPDATE job_applications SET status='WITHDRAWN',"updatedAt"=NOW(),
            "sharedProfile"=NULL,"contactShared"=false
        WHERE id=$1 AND "applicantId"=$2 AND job_application_expiry("createdAt") > NOW() AND status IN ('APPLIED','INTERVIEW','SELECTED') RETURNING "jobPostId""#)
        .bind(aid)
        .bind(Uuid::parse_str(&user.user_id)?).fetch_optional(&mut *tx).await?
        .ok_or_else(||AppError::Conflict("Your application cannot be withdrawn at this stage".into()))?;
    let employer: Uuid = sqlx::query_scalar(r#"SELECT "employerId" FROM job_posts WHERE id=$1"#)
        .bind(changed)
        .fetch_one(&mut *tx)
        .await?;
    crate::outbox::notify(
        &mut tx,
        changed,
        employer,
        "Application withdrawn",
        "A candidate withdrew their application.",
        json!({"type":"board_application","jobId":changed,"audience":"employer"}),
    )
    .await?;
    tx.commit().await?;
    let _ = crate::match_engine::events::record(
        &state,
        Some(Uuid::parse_str(&user.user_id)?),
        Some(changed),
        None,
        None,
        "WITHDRAWN",
        None,
    )
    .await;
    Ok(Json(json!({ "status": "WITHDRAWN" })))
}

#[derive(Deserialize)]
struct StatusBody {
    status: String,
}

async fn update_application_status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<StatusBody>,
) -> AppResult<Json<Value>> {
    let aid = Uuid::parse_str(&id)?;
    if !["INTERVIEW", "SELECTED", "REJECTED"].contains(&body.status.as_str()) {
        return Err(AppError::BadRequest(
            "Unsupported application status".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    // Serialize decisions so a retry cannot send the same status alert twice.
    let application = sqlx::query(&format!(
        r#"SELECT a."applicantId",a."jobPostId",a.status::text AS status,
            (SELECT "businessId" FROM job_posts WHERE id=a."jobPostId") AS company
        FROM job_applications a
        WHERE a.id=$2 AND job_application_expiry(a."createdAt") > NOW()
          AND a."sharedWith"=$3 AND EXISTS (
            SELECT 1 FROM job_posts j JOIN {ELIGIBLE_EMPLOYERS} b
              ON b.id=j."businessId" AND b."ownerId"=j."employerId"
            WHERE j.id=a."jobPostId" AND j."employerId"=$3 FOR SHARE
        )
        AND (a.status::text=$1 OR (a.status='APPLIED' AND $1 IN ('INTERVIEW','REJECTED'))
            OR (a.status='INTERVIEW' AND $1 IN ('SELECTED','REJECTED')))
        FOR UPDATE OF a"#
    ))
    .bind(&body.status)
    .bind(aid)
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| {
        AppError::Conflict("Application unavailable or transition not allowed".into())
    })?;
    let previous = application.get::<&str, _>("status");
    if previous == body.status {
        tx.commit().await?;
        return Ok(Json(json!({ "status": body.status })));
    }
    let job: Uuid = application.get("jobPostId");
    let candidate: Uuid = application.get("applicantId");
    let changed_at = sqlx::query_scalar(
        r#"UPDATE job_applications SET status=$1::job_applications_status_enum,"updatedAt"=statement_timestamp()
           WHERE id=$2 RETURNING "updatedAt""#,
    )
    .bind(&body.status)
    .bind(aid)
    .fetch_one(&mut *tx)
    .await?;
    let action = if body.status == "INTERVIEW" {
        "SHORTLISTED"
    } else {
        &body.status
    };
    record_offer_action(
        &mut tx,
        candidate,
        application.get("company"),
        action,
        changed_at,
        false,
    )
    .await?;
    if applications::candidate_status(previous) != applications::candidate_status(&body.status) {
        notify_status(
            &mut tx,
            ApplicationSource::Board(job),
            candidate,
            aid,
            &body.status,
        )
        .await?;
    }
    tx.commit().await?;
    refresh_applications(&state, candidate);
    if let Some(kind) = crate::match_engine::events::pipeline_event(&body.status) {
        let _ = crate::match_engine::events::record(
            &state,
            Some(Uuid::parse_str(&user.user_id)?),
            Some(job),
            Some(candidate),
            None,
            kind,
            None,
        )
        .await;
    }
    Ok(Json(json!({ "status": body.status })))
}

fn post_json(row: &sqlx::postgres::PgRow, owner: bool) -> Value {
    let applicable: bool = row.get("isWorkModeApplicable");
    let modes: Vec<String> = if applicable {
        row.get("workModes")
    } else {
        Vec::new()
    };
    let schedules: Vec<String> = row.get("workSchedules");
    let expires = crate::common::pg::timestamp_utc(row, "createdAt")
        .map(|dt| dt + chrono::Duration::hours(24));
    let expired = expires.is_some_and(|dt| dt <= chrono::Utc::now());
    let mut post = json!({
        "expiresAt":expires,
        "id": row.get::<Uuid, _>("id").to_string(),
        "employerId": row.get::<Uuid, _>("employerId").to_string(),
        "title": row.get::<String, _>("title"),
        "description": row.get::<String, _>("description"),
        "businessId":row.get::<Option<Uuid>,_>("businessId"),
        "businessName":row.get::<String,_>("businessName"),
        "businessVerified": row.get::<bool, _>("businessVerified"),
        "requiredSkills": crate::common::pg::string_list(row,"requiredSkills"),
        "sectorId": row.get::<Option<String>, _>("sectorId"),
        "positionId": row.get::<Option<String>, _>("positionId"),
        "qualificationId": row.get::<Option<String>, _>("qualificationId"),
        "qualificationLabel": row.get::<Option<String>, _>("qualificationLabel"),
        "qualificationRequired": row.get::<bool, _>("qualificationRequired"),
        "specializationIds": crate::common::pg::string_list(row, "specializationIds"),
        "typeLabel": row.get::<Option<String>, _>("typeLabel"),
        "specializationLabels": row.get::<Vec<String>, _>("specializationLabels"),
        "drivingPreferences": row.get::<Vec<String>, _>("drivingPreferences"),
        "skillIds": crate::common::pg::string_list(row, "skillIds"),
        "jobType": row.get::<Option<String>, _>("jobType"),
        "experience": row.get::<Option<String>, _>("experience"),
        "location": row.get::<Option<String>, _>("location"),
        "salaryMin": salary_amount(row, "salaryMin"),
        "salaryMax": salary_amount(row, "salaryMax"),
        "isActive": !expired && row.get::<bool, _>("isActive"),
        "isWorkModeApplicable": applicable,
        "workMode": modes.first(),
        "workModes": modes,
        "workSchedules": schedules,
        "workSchedule": schedules.first(),
        "salaryPeriod": row.try_get::<String, _>("salaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
        "experienceMin": row.try_get::<Option<f64>, _>("experienceMin").ok().flatten(),
        "experienceMax": row.try_get::<Option<f64>, _>("experienceMax").ok().flatten(),
        "lat": row.try_get::<Option<f64>, _>("lat").ok().flatten(),
        "lng": row.try_get::<Option<f64>, _>("lng").ok().flatten(),
        "openings": row.try_get::<i32, _>("openings").unwrap_or(1),
        "status": if expired { "CLOSED".into() } else { row.try_get::<String, _>("status").unwrap_or_else(|_| "PUBLISHED".into()) },
        "createdAt": crate::common::pg::date_json(row,"createdAt"),
        "updatedAt": crate::common::pg::date_json(row,"updatedAt"),
    });
    if owner {
        post["locationId"] = json!(row.get::<Option<String>, _>("locationId"));
        post["addressText"] = json!(row.get::<Option<String>, _>("addressText"));
    }
    post
}

async fn update_schedules(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let schedules = work_schedules(&body)?;
    if schedules.is_empty() {
        return Err(AppError::BadRequest(
            "Choose at least one work schedule".into(),
        ));
    }
    let result = sqlx::query(&format!(
        r#"UPDATE job_posts j SET "workSchedules"=$3, "workSchedule"=($3::text[])[1], "updatedAt"=NOW()
           FROM {ELIGIBLE_EMPLOYERS} b
           WHERE j.id=$1 AND j."employerId"=$2 AND b.id=j."businessId" AND b."ownerId"=$2
             AND j."isActive" AND j.status='PUBLISHED' AND j."createdAt" > NOW()-INTERVAL '24 hours'"#
    ))
    .bind(Uuid::parse_str(&id)?)
    .bind(Uuid::parse_str(&user.user_id)?)
    .bind(schedules)
    .execute(&state.db)
    .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::NotFound(
            "Active job post not found on your account".into(),
        ));
    }
    get_job(State(state), user, Path(id)).await
}

async fn update_work_modes(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(mut body): Json<Value>,
) -> AppResult<Json<Value>> {
    let job_id = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let new_location = ["location", "locationId", "lat", "lng"]
        .iter()
        .any(|key| !body[*key].is_null());
    let mut tx = state.db.begin().await?;
    let (applicable, current): (bool, Value) = sqlx::query_as(&format!(
        r#"SELECT COALESCE(p.is_work_mode_applicable, TRUE),
                  jsonb_build_object('location', j.location, 'locationId', j."locationId",
                                      'addressText', j."addressText", 'lat', j.lat, 'lng', j.lng)
           FROM job_posts j JOIN {ELIGIBLE_EMPLOYERS} b
             ON b.id=j."businessId" AND b."ownerId"=j."employerId"
           LEFT JOIN hiring_positions p ON p.id=j."positionId"
           WHERE j.id=$1 AND j."employerId"=$2
             AND j."isActive" AND j.status='PUBLISHED' AND j."createdAt" > NOW()-INTERVAL '24 hours'
           FOR UPDATE OF j FOR SHARE OF b"#
    ))
    .bind(job_id)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Active job post not found on your account".into()))?;
    if !applicable && !new_location {
        tx.commit().await?;
        return get_job(State(state), user, Path(id)).await;
    }
    let modes = work_modes(&body, applicable)?;
    if applicable && modes.is_empty() {
        return Err(AppError::BadRequest(
            "Choose at least one work arrangement".into(),
        ));
    }
    // Reuse the previous location only as a unit. A changed place must not
    // inherit the previous pin, which would take precedence over the new ID.
    if !new_location {
        body = current;
    }
    post_location(&mut body, &modes)?;
    if new_location {
        if let Some(place) = body["locationId"].as_str() {
            sqlx::query(r#"SELECT id FROM hiring_locations WHERE id=$1 AND "isActive" FOR SHARE"#)
                .bind(place)
                .fetch_optional(&mut *tx)
                .await?
                .ok_or_else(|| AppError::BadRequest("That work location is not active".into()))?;
        }
    }
    sqlx::query(
        r#"UPDATE job_posts SET "workModes"=COALESCE($2::text[], "workModes"), "workMode"=COALESCE(($2::text[])[1], "workMode"),
              location=$3, "locationId"=$4, "addressText"=$5, lat=$6, lng=$7,
              "locationMatchStatus"=CASE WHEN $4 IS NULL THEN 'UNRESOLVED' ELSE 'MAPPED' END,
              "updatedAt"=NOW() WHERE id=$1"#,
    )
    .bind(job_id)
    .bind(applicable.then_some(modes))
    .bind(body["location"].as_str())
    .bind(body["locationId"].as_str())
    .bind(body["addressText"].as_str())
    .bind(body["lat"].as_f64())
    .bind(body["lng"].as_f64())
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    get_job(State(state), user, Path(id)).await
}

async fn close_job(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let result=sqlx::query(r#"UPDATE job_posts SET "isActive"=false, status='CLOSED',"updatedAt"=NOW() WHERE id=$1 AND "employerId"=$2"#)
        .bind(Uuid::parse_str(&id)?).bind(Uuid::parse_str(&user.user_id)?).execute(&state.db).await?;
    if result.rows_affected() == 0 {
        return Err(AppError::NotFound(
            "Job post not found on your account".into(),
        ));
    }
    Ok(Json(json!({"isActive":false,"status":"CLOSED"})))
}

async fn job_matches(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let mut body = crate::match_engine::recommend::candidates_for_job(
        &state,
        Uuid::parse_str(&user.user_id)?,
        Uuid::parse_str(&id)?,
    )
    .await?;
    redact_job(&mut body);
    Ok(Json(body))
}

#[derive(Deserialize)]
struct ReasonBody {
    reason: String,
}

#[derive(Deserialize, Default)]
struct Dismissal {
    reason: Option<String>,
}

async fn job_not_interested(
    State(state): State<AppState>,
    user: AuthUser,
    Path(job_id): Path<Uuid>,
    body: Option<Json<Dismissal>>,
) -> AppResult<Json<Value>> {
    let input = body.map(|Json(body)| body).unwrap_or_default();
    let reason = input
        .reason
        .as_deref()
        .map(str::trim)
        .filter(|r| !r.is_empty());
    if reason.is_some_and(|r| !crate::match_engine::events::allowed_seeker_reason(r)) {
        return Err(AppError::BadRequest("Unsupported reason".into()));
    }
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let (_, company) = applications::lock_open_job(&mut tx, job_id, uid).await?;
    let applied: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT FROM job_applications
           WHERE "jobPostId"=$1 AND "applicantId"=$2 AND status <> 'WITHDRAWN')"#,
    )
    .bind(job_id)
    .bind(uid)
    .fetch_one(&mut *tx)
    .await?;
    if applied {
        return Err(AppError::Conflict(
            "You have already applied to this job.".into(),
        ));
    }
    // Feedback is optional. The event is the durable per-candidate exclusion.
    let dismissed_at = sqlx::query_scalar(
        r#"INSERT INTO matching_events (id,"userId","jobPostId","candidateId","eventType","businessId","createdAt")
           SELECT $1,$2,$3,$2,'JOB_NOT_INTERESTED',$4,statement_timestamp()
           WHERE NOT EXISTS (SELECT FROM matching_events WHERE "candidateId"=$2
                             AND "jobPostId"=$3 AND "eventType"='JOB_NOT_INTERESTED')
           RETURNING "createdAt""#,
    )
    .bind(Uuid::new_v4())
    .bind(uid)
    .bind(job_id)
    .bind(company)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(dismissed_at) = dismissed_at else {
        return Ok(Json(json!({"ok":true})));
    };
    record_offer_action(&mut tx, uid, company, "REJECTED", dismissed_at, true).await?;
    if let Some(reason) = reason {
        sqlx::query(
            r#"INSERT INTO matching_feedback (id,"userId","jobPostId","candidateId",side,reason)
               VALUES ($1,$2,$3,$2,'CANDIDATE',$4)"#,
        )
        .bind(Uuid::new_v4())
        .bind(uid)
        .bind(job_id)
        .bind(reason)
        .execute(&mut *tx)
        .await?;
    }
    tx.commit().await?;
    refresh_applications(&state, uid);
    Ok(Json(json!({"ok":true})))
}

async fn invite_candidate(
    State(state): State<AppState>,
    user: AuthUser,
    Path((id, candidate_id)): Path<(String, String)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let job_id = Uuid::parse_str(&id)?;
    let candidate = Uuid::parse_str(&candidate_id)?;
    let mut tx = state.db.begin().await?;
    // Serialize invitations for this job across replicas. The subsequent
    // existence check sees the previous transaction's committed invitation.
    let job = sqlx::query(&format!(
        r#"SELECT j.title, b.name AS "businessName" FROM job_posts j
           JOIN {ELIGIBLE_EMPLOYERS} b ON b.id=j."businessId" AND b."ownerId"=j."employerId"
           WHERE j.id = $1 AND j."employerId" = $2
             AND j."isActive" = true AND j.status = 'PUBLISHED'
             AND j."createdAt" > NOW() - INTERVAL '24 hours'
           FOR UPDATE OF j FOR SHARE OF b"#
    ))
    .bind(job_id)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Job post not found on your account".into()))?;
    let dismissed: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT FROM matching_events WHERE "candidateId"=$1
           AND "jobPostId"=$2 AND "eventType"='JOB_NOT_INTERESTED')"#,
    )
    .bind(candidate)
    .bind(job_id)
    .fetch_one(&mut *tx)
    .await?;
    if dismissed
        || !crate::match_engine::recommend::available_for_invite(&mut tx, job_id, candidate).await?
    {
        return Err(AppError::Conflict(
            "This candidate is no longer available for this position.".into(),
        ));
    }
    let mutual: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM job_applications WHERE "jobPostId"=$1 AND "applicantId"=$2
           AND "sharedWith"=$3 AND status <> 'WITHDRAWN' AND job_application_expiry("createdAt") > NOW())"#,
    )
    .bind(job_id)
    .bind(candidate)
    .bind(uid)
    .fetch_one(&mut *tx)
    .await?;
    let title = job.try_get::<String, _>("title").unwrap_or_default();
    let business = job
        .try_get::<Option<String>, _>("businessName")
        .ok()
        .flatten()
        .unwrap_or_else(|| "An employer".into());
    let inserted = sqlx::query(
        r#"INSERT INTO matching_events
           (id, "userId", "jobPostId", "candidateId", "businessId", "eventType")
           SELECT $1,$2,$3,$4,$5,'EMPLOYER_INVITE'
           WHERE NOT EXISTS (
             SELECT 1 FROM matching_events
             WHERE "eventType" = 'EMPLOYER_INVITE' AND "jobPostId" = $3 AND "candidateId" = $4
           )"#,
    )
    .bind(Uuid::new_v4())
    .bind(uid)
    .bind(job_id)
    .bind(candidate)
    .bind(Option::<Uuid>::None)
    .execute(&mut *tx)
    .await?;
    if inserted.rows_affected() > 0 {
        let mut message = json!(format!("{business} invited you to apply for {title}"));
        redact_job(&mut message);
        crate::outbox::notify(
            &mut tx,
            job_id,
            candidate,
            "Job invite",
            message.as_str().unwrap_or("You received a job invitation."),
            json!({"type":"board_invite","jobId":job_id,"audience":"candidate"}),
        )
        .await?;
    }
    tx.commit().await?;
    Ok(Json(json!({
        "invited": true,
        "mutualInterest": mutual,
        "candidateId": candidate.to_string(),
    })))
}

async fn not_suitable(
    State(state): State<AppState>,
    user: AuthUser,
    Path((id, candidate_id)): Path<(String, String)>,
    Json(body): Json<ReasonBody>,
) -> AppResult<Json<Value>> {
    if !crate::match_engine::events::allowed_employer_reason(&body.reason) {
        return Err(AppError::BadRequest("Unsupported reason".into()));
    }
    let uid = Uuid::parse_str(&user.user_id)?;
    let job_id = Uuid::parse_str(&id)?;
    let candidate = Uuid::parse_str(&candidate_id)?;
    let owns: bool = sqlx::query_scalar(&format!(
        r#"SELECT EXISTS(SELECT 1 FROM {} WHERE id=$1 AND "employerId"=$2)"#,
        employer_jobs()
    ))
    .bind(job_id)
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    if !owns {
        return Err(AppError::NotFound(
            "Job post not found on your account".into(),
        ));
    }
    crate::match_engine::events::feedback(
        &state,
        uid,
        job_id,
        Some(candidate),
        "EMPLOYER",
        &body.reason,
    )
    .await?;
    crate::match_engine::events::record(
        &state,
        Some(uid),
        Some(job_id),
        Some(candidate),
        None,
        "NOT_SELECTED",
        None,
    )
    .await?;
    Ok(Json(json!({"ok": true})))
}
