use super::{employer_jobs, privacy::redact_job, PageQuery, ELIGIBLE_EMPLOYERS};
use crate::error::{AppError, AppResult};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;
use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Interest {
    profile_id: Option<Uuid>,
    #[serde(default)]
    share_contact: bool,
    cover_letter: Option<String>,
    resume_url: Option<String>,
}

// Both actions take the same lock so a retry or a stale client cannot apply and
// dismiss at the same time. Use the posting timestamp even if an employer edits a job.
pub(super) async fn lock_open_job(
    db: &mut sqlx::PgConnection,
    job: Uuid,
    candidate: Uuid,
) -> AppResult<Uuid> {
    let employer = sqlx::query_scalar::<_, Uuid>(&format!(
        r#"SELECT j."employerId" FROM job_posts j
           JOIN {ELIGIBLE_EMPLOYERS} b ON b.id=j."businessId" AND b."ownerId"=j."employerId"
           WHERE j.id=$1 AND j."isActive" AND j.status='PUBLISHED'
             AND NOT user_access_blocked(j."employerId",'hire_service')
             AND j."createdAt" > NOW() - INTERVAL '24 hours'
           FOR UPDATE OF j FOR SHARE OF b"#
    ))
    .bind(job)
    .fetch_optional(db)
    .await?
    .ok_or_else(|| AppError::NotFound("This job is no longer available".into()))?;
    if employer == candidate {
        return Err(AppError::BadRequest(
            "You cannot respond to your own job".into(),
        ));
    }
    Ok(employer)
}

// Freeze only role-specific fields. The seeker details document also contains
// personal information and unrelated preferences and must never be copied whole.
async fn shared_profile(db: &mut sqlx::PgConnection, id: Uuid, uid: Uuid) -> AppResult<Value> {
    let mut profile: Value = sqlx::query_scalar(
        r#"SELECT jsonb_build_object(
             'id',p.id, 'position',p."jobType",
             'name',coalesce(nullif(trim(p."seekerDetails"->>'profileName'),''),p."jobType"),
             'skills', ARRAY(SELECT trim(v) FROM unnest(string_to_array(p.skills, ',')) v WHERE trim(v) <> ''),
             'drivingPreferences', CASE WHEN EXISTS (
                 SELECT 1 FROM hiring_positions WHERE id=p."positionId" AND "drivingPreferencesEnabled"
             ) THEN p."drivingPreferences" ELSE '{}'::text[] END,
             'experienceYears',p."experienceYears", 'employmentType',p."employmentType",
             'preferredLocations',coalesce(
                (SELECT jsonb_agg(loc->>'label') FROM jsonb_array_elements(
                    CASE WHEN jsonb_typeof(p."seekerDetails"->'locations')='array'
                         THEN p."seekerDetails"->'locations' ELSE '[]'::jsonb END
                ) loc WHERE nullif(trim(loc->>'label'),'') IS NOT NULL),
                to_jsonb(array_remove(ARRAY[nullif(p."preferredLocation",'')], NULL))),
             'expectedSalary',p."expectedSalary", 'expectedSalaryPeriod',p."expectedSalaryPeriod",
             'noticePeriod',p."noticePeriod",
             'availableOn',CASE WHEN p."seekerDetails"->>'availableOn' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
                                THEN p."seekerDetails"->>'availableOn' END
           ) FROM job_preferences p WHERE p.id=$1 AND p."userId"=$2 AND p."isActive" AND NOT p."matchingPaused""#,
    )
    .bind(id).bind(uid).fetch_one(db).await?;
    redact_job(&mut profile);
    Ok(profile)
}

pub(super) async fn apply(
    State(state): State<AppState>,
    user: AuthUser,
    Path(pid): Path<Uuid>,
    Json(body): Json<Interest>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    if body.cover_letter.as_ref().is_some_and(|s| s.len() > 10000)
        || body.resume_url.as_ref().is_some_and(|s| s.len() > 2000)
    {
        return Err(AppError::BadRequest(
            "Application text or document reference is too long".into(),
        ));
    }
    let mut tx = state.db.begin().await?;
    let employer = lock_open_job(&mut tx, pid, uid).await?;
    let existing = sqlx::query_as::<_, (Uuid, String)>(
        r#"SELECT id,status::text FROM job_applications WHERE "jobPostId"=$1 AND "applicantId"=$2
           ORDER BY "createdAt" DESC LIMIT 1 FOR UPDATE"#,
    )
    .bind(pid)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some((id, status)) = &existing {
        if status != "WITHDRAWN" {
            // Duplicate submissions must never silently grant contact access.
            return Ok(Json(json!({"id":id,"status":status})));
        }
    }
    let profile_id =
        crate::match_engine::recommend::matching_profile(&mut tx, pid, uid, body.profile_id)
            .await?
            .ok_or_else(|| {
                AppError::Conflict("Choose an active profile matching this job.".into())
            })?;
    let profile = shared_profile(&mut tx, profile_id, uid).await?;
    let app_id = existing.map(|(id, _)| id).unwrap_or_else(Uuid::new_v4);
    sqlx::query(
        r#"INSERT INTO job_applications
             (id,"jobPostId","applicantId",status,"coverLetter","resumeUrl","sharedProfile","sharedWith","contactShared")
           VALUES ($1,$2,$3,'APPLIED',$4,$5,$6,$7,$8)
           ON CONFLICT (id) DO UPDATE SET status='APPLIED',
             "createdAt"=NOW(), "updatedAt"=NOW(),
             "coverLetter"=excluded."coverLetter", "resumeUrl"=excluded."resumeUrl",
             "sharedProfile"=excluded."sharedProfile", "sharedWith"=excluded."sharedWith",
             "contactShared"=excluded."contactShared""#,
    )
    .bind(app_id).bind(pid).bind(uid)
    .bind(body.cover_letter).bind(body.resume_url)
    .bind(profile).bind(employer).bind(body.share_contact)
    .execute(&mut *tx).await?;
    crate::outbox::notify(
        &mut tx,
        pid,
        employer,
        "New job application",
        "A candidate applied to your job post.",
        json!({"type":"board_application","jobId":pid,"audience":"employer"}),
    )
    .await?;
    tx.commit().await?;
    let _ = crate::match_engine::events::record(
        &state,
        Some(uid),
        Some(pid),
        None,
        None,
        "CANDIDATE_INTEREST",
        None,
    )
    .await;
    Ok(Json(json!({"id":app_id,"status":"APPLIED"})))
}

// Explicit public projection instead of serializing businesses, users or hiringProfile.
const APPLICATION: &str = r#"
    a.id,a."jobPostId",a."applicantId",a.status::text AS status,a."createdAt",
    a."sharedProfile",a."contactShared",
    jsonb_build_object(
        'id',j.id, 'businessId',j."businessId", 'employerId',j."employerId",
        'title',j.title, 'location',j.location, 'jobType',j."jobType",
        'qualificationId',j."qualificationId", 'qualificationRequired',j."qualificationRequired",
        'drivingPreferences',j."drivingPreferences",
        'openings',j.openings, 'createdAt',j."createdAt", 'description',j.description,
        'requiredSkills',string_to_array(j."requiredSkills",','),
        'salaryMin',j."salaryMin", 'salaryMax',j."salaryMax", 'salaryPeriod',j."salaryPeriod",
        'isWorkModeApplicable',coalesce(pos.is_work_mode_applicable, true),
        'workMode',CASE WHEN pos.is_work_mode_applicable IS NOT FALSE THEN j."workMode" END,
        'workModes',CASE WHEN pos.is_work_mode_applicable IS FALSE THEN ARRAY[]::text[]
                         ELSE hiring_post_modes(j."workModes", j."workMode") END,
        'workSchedule',j."workSchedule",
        'workSchedules',hiring_post_schedules(j."workSchedules", j."workSchedule"),
        'matchedProfileId',a."sharedProfile"->>'id', 'matchedProfileName',a."sharedProfile"->>'name',
        'matchedPosition',a."sharedProfile"->>'position',
        'businessName',b.name, 'businessLocation',b.location, 'businessDescription',b.description,
        'businessLogoUrl',CASE WHEN b."hiringProfile"->>'logoUrl' ~* '^(https?://|/uploads/)'
                           THEN b."hiringProfile"->>'logoUrl' END,
        'businessCategory',coalesce(nullif(b."hiringProfile"->'industries'->>0,''),
            nullif(b."hiringProfile"->>'industry',''),
            (SELECT string_agg(category_name, ', ' ORDER BY category_name)
             FROM business_verification_business_categories WHERE business_id=b.id))
    ) AS "jobPost"
"#;

pub(super) async fn my_applications(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<PageQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let (limit, offset) = q.bounds();
    let rows = sqlx::query(&format!(
        r#"SELECT {APPLICATION},a."coverLetter",a."resumeUrl"
           FROM job_applications a JOIN job_posts j ON j.id=a."jobPostId"
           LEFT JOIN hiring_positions pos ON pos.id=j."positionId"
           LEFT JOIN businesses b ON b.id=j."businessId"
           WHERE a."applicantId"=$1 AND job_application_expiry(a."createdAt") > NOW()
             AND a.status <> 'WITHDRAWN'
           ORDER BY a."createdAt" DESC, a.id DESC LIMIT $2 OFFSET $3"#
    ))
    .bind(Uuid::parse_str(&user.user_id)?)
    .bind(limit)
    .bind(offset)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(app_json).collect()))
}

pub(super) async fn job_applications(
    State(state): State<AppState>,
    user: AuthUser,
    Path(pid): Path<Uuid>,
    Query(q): Query<PageQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let (limit, offset) = q.bounds();
    let owns: bool = sqlx::query_scalar(&format!(
        r#"SELECT EXISTS(SELECT 1 FROM {} WHERE id=$1 AND "employerId"=$2)"#,
        employer_jobs()
    ))
    .bind(pid)
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    if !owns {
        return Err(AppError::NotFound(
            "Job post not found on your account".into(),
        ));
    }
    // Recheck ownership in the read itself. Consent belongs to this employer
    // for this submission and cannot follow a business to a different owner.
    let rows = sqlx::query(&format!(
        r#"SELECT {APPLICATION},
              CASE WHEN a."contactShared" THEN a."coverLetter" END AS "coverLetter",
              CASE WHEN a."contactShared" THEN a."resumeUrl" END AS "resumeUrl",
              jsonb_strip_nulls(jsonb_build_object(
                  'id',u.id, 'fullName',u.name,
                  'phoneNumber',CASE WHEN a."contactShared" AND a."sharedWith"=$4
                                     AND a.status<>'WITHDRAWN' THEN u."phoneNumber" END
              )) AS applicant
           FROM job_applications a JOIN job_posts j ON j.id=a."jobPostId"
           LEFT JOIN hiring_positions pos ON pos.id=j."positionId"
           JOIN users u ON u.id=a."applicantId"
           JOIN {ELIGIBLE_EMPLOYERS} b ON b.id=j."businessId" AND b."ownerId"=j."employerId"
           WHERE a."jobPostId"=$1 AND j."employerId"=$4
             AND a."sharedWith"=$4
             AND job_application_expiry(a."createdAt") > NOW()
           ORDER BY a."createdAt" DESC, a.id DESC LIMIT $2 OFFSET $3"#
    ))
    .bind(pid)
    .bind(limit)
    .bind(offset)
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(app_json).collect()))
}

fn app_json(row: &sqlx::postgres::PgRow) -> Value {
    let mut result = json!({
        "id":row.get::<Uuid,_>("id"), "jobPostId":row.get::<Uuid,_>("jobPostId"),
        "applicantId":row.get::<Uuid,_>("applicantId"), "status":row.get::<String,_>("status"),
        "coverLetter":row.get::<Option<String>,_>("coverLetter"),
        "resumeUrl":row.get::<Option<String>,_>("resumeUrl"),
        "createdAt":crate::common::pg::date_json(row,"createdAt"),
        "jobPost":row.get::<Value,_>("jobPost"),
        "applicant":row.try_get::<Value,_>("applicant").ok(),
        "contactShared":row.get::<bool,_>("contactShared"),
        "sharedProfile":row.get::<Option<Value>,_>("sharedProfile"),
    });
    redact_job(&mut result);
    result
}

pub(crate) async fn cleanup_applications(state: &AppState) -> AppResult<u64> {
    // Multiple API replicas can drain a backlog safely in bounded batches.
    let result = sqlx::query(
        r#"WITH expired AS (
             SELECT id FROM job_applications WHERE job_application_expiry("createdAt") <= NOW()
             ORDER BY job_application_expiry("createdAt") LIMIT 500 FOR UPDATE SKIP LOCKED
           )
           DELETE FROM job_applications a USING expired WHERE a.id=expired.id"#,
    )
    .execute(&state.db)
    .await?;
    Ok(result.rows_affected())
}
