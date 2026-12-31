use super::{
    employer_jobs, privacy::redact_job, record_offer_action, PageQuery, ELIGIBLE_EMPLOYERS,
};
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
) -> AppResult<(Uuid, Uuid)> {
    let (employer, company) = sqlx::query_as::<_, (Uuid, Uuid)>(&format!(
        r#"SELECT j."employerId", j."businessId" FROM job_posts j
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
    Ok((employer, company))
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
    let (employer, company) = lock_open_job(&mut tx, pid, uid).await?;
    let existing = sqlx::query_as::<_, (Uuid, String, Option<Uuid>)>(
        r#"SELECT id,status::text,CASE WHEN job_chat_accessible(id) THEN id END
           FROM job_applications WHERE "jobPostId"=$1 AND "applicantId"=$2
           ORDER BY "createdAt" DESC, id DESC LIMIT 1 FOR UPDATE"#,
    )
    .bind(pid)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?;
    if let Some((id, status, chat)) = &existing {
        if status != "WITHDRAWN" {
            // Duplicate submissions must never silently grant contact access.
            return Ok(Json(json!({"id":id,"status":status,"jobChatId":chat})));
        }
    }
    let profile_id =
        crate::match_engine::recommend::matching_profile(&mut tx, pid, uid, body.profile_id)
            .await?
            .ok_or_else(|| {
                AppError::Conflict("Choose an active profile matching this job.".into())
            })?;
    let profile = shared_profile(&mut tx, profile_id, uid).await?;
    // Reuse the withdrawn row, but assign fresh consent its own identity.
    // A reapplication must never reopen a withdrawn chat or reset its deadline.
    let (app_id, applied_at) = sqlx::query_as::<_, (Uuid, chrono::DateTime<chrono::Utc>)>(
        r#"INSERT INTO job_applications
             (id,"jobPostId","applicantId",status,"coverLetter","resumeUrl","sharedProfile","sharedWith","contactShared","createdAt")
           VALUES ($1,$2,$3,'APPLIED',$4,$5,$6,$7,$8,statement_timestamp())
           ON CONFLICT (id) DO UPDATE SET id=gen_random_uuid(), status='APPLIED',
             "createdAt"=excluded."createdAt", "updatedAt"=excluded."createdAt",
             "coverLetter"=excluded."coverLetter", "resumeUrl"=excluded."resumeUrl",
             "sharedProfile"=excluded."sharedProfile", "sharedWith"=excluded."sharedWith",
             "contactShared"=excluded."contactShared"
           WHERE job_applications.status='WITHDRAWN'
             AND job_applications."applicantId"=excluded."applicantId"
             AND job_applications."jobPostId"=excluded."jobPostId"
           RETURNING id,"createdAt""#,
    )
    .bind(existing.map(|(id, ..)| id).unwrap_or_else(Uuid::new_v4)).bind(pid).bind(uid)
    .bind(body.cover_letter).bind(body.resume_url)
    .bind(profile).bind(employer).bind(body.share_contact)
    .fetch_one(&mut *tx).await?;
    record_offer_action(&mut tx, uid, company, "INTERESTED", applied_at, true).await?;
    if body.share_contact {
        super::require_open_chat(&mut tx, app_id, employer, uid).await?;
    }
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
    super::refresh_applications(&state, uid);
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
    Ok(Json(
        json!({"id":app_id,"jobChatId":app_id,"status":"APPLIED"}),
    ))
}

// Explicit public projection instead of serializing businesses, users or hiringProfile.
const APPLICATION: &str = r#"
    a.id,a."jobPostId",a."applicantId",a.status::text AS status,a."createdAt",
    a."sharedProfile",a."contactShared",chat.id AS "jobChatId",
    coalesce(chat.sendable,false) AND NOT job_chat_blocked(j."employerId",a."applicantId") AS "canChat",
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
    // Keep only the last submission per board posting (including a withdrawal).
    // Page both sources together so the client can count and group by submission day.
    let interests = crate::matching::live_offers::application_history();
    let rows = sqlx::query(&format!(
        r#"SELECT {APPLICATION},a."coverLetter",a."resumeUrl",NULL::text AS decision,NULL::text AS stage,
                  false AS "contactRequested", NULL::int AS revision,
                  -- Board contact consent is granted only at submission, in the same INSERT.
                  CASE WHEN a."contactShared" AND a."sharedWith"=j."employerId"
                       THEN to_jsonb(a."createdAt") END AS "contactSharedAt"
           FROM (
               SELECT DISTINCT ON ("jobPostId") * FROM job_applications
               WHERE "applicantId"=$1 AND job_application_expiry("createdAt") > NOW()
               ORDER BY "jobPostId", "createdAt" DESC, id DESC
           ) a JOIN job_posts j ON j.id=a."jobPostId"
           LEFT JOIN LATERAL job_chat_link(a.id) chat ON true
           LEFT JOIN hiring_positions pos ON pos.id=j."positionId"
           LEFT JOIN businesses b ON b.id=j."businessId"
           WHERE a.status <> 'WITHDRAWN'
           UNION ALL
           {interests}
           ORDER BY "createdAt" DESC, id DESC LIMIT $2 OFFSET $3"#
    ))
    .bind(Uuid::parse_str(&user.user_id)?)
    .bind(limit)
    .bind(offset)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(tracker_json).collect()))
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
              CASE WHEN consent.unlocked THEN a."coverLetter" END AS "coverLetter",
              CASE WHEN consent.unlocked THEN a."resumeUrl" END AS "resumeUrl",
              jsonb_strip_nulls(jsonb_build_object(
                  'id',u.id, 'fullName',u.name,
                  'phoneNumber',CASE WHEN consent.unlocked THEN u."phoneNumber" END
              )) AS applicant
           FROM job_applications a JOIN job_posts j ON j.id=a."jobPostId"
           LEFT JOIN LATERAL job_chat_link(a.id) chat ON true
           CROSS JOIN LATERAL (
               SELECT a."contactShared" AND chat.sendable
                   AND NOT job_chat_blocked(j."employerId",a."applicantId") AS unlocked
           ) consent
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
    let post_id = row.get::<Option<Uuid>, _>("jobPostId");
    let mut result = json!({
        "id":row.get::<Uuid,_>("id"), "jobPostId":post_id,
        "applicantId":row.get::<Uuid,_>("applicantId"), "status":row.get::<String,_>("status"),
        "coverLetter":row.get::<Option<String>,_>("coverLetter"),
        "resumeUrl":row.get::<Option<String>,_>("resumeUrl"),
        "createdAt":crate::common::pg::date_json(row,"createdAt"),
        "jobPost":row.get::<Value,_>("jobPost"),
        "jobChatId":row.get::<Option<Uuid>,_>("jobChatId"),
        "canChat":row.get::<bool,_>("canChat"),
        "applicant":row.try_get::<Value,_>("applicant").ok(),
        "contactShared":row.get::<bool,_>("contactShared"),
        "sharedProfile":row.get::<Option<Value>,_>("sharedProfile"),
    });
    if post_id.is_none() {
        let stage = crate::matching::pipeline_label(
            "INTERESTED",
            row.get("decision"),
            &json!({"stage":row.get::<Option<&str>, _>("stage")}),
        );
        // Older clients read the board status. The tracker can also show the
        // exact progress label used by Invites, including interview and offer stages.
        result["status"] = json!(match stage.as_str() {
            "NOT_SELECTED" => "REJECTED",
            "HIRED" | "SELECTED" => "SELECTED",
            s if s.starts_with("INTERVIEW_") => "INTERVIEW",
            _ => "APPLIED",
        });
        result["pipelineStage"] = json!(stage);
    }
    redact_job(&mut result);
    result
}

// This is a presentation of the existing pipeline, not a new hiring decision.
// Keep later stages for older clients without adding extra statuses to the tracker.
pub(super) fn candidate_status(code: &str) -> &'static str {
    match code {
        "REJECTED" | "NOT_SELECTED" | "NO_SHOW" => "REJECTED",
        "SHORTLISTED" | "INTERVIEW" | "SELECTED" | "OFFERED" | "ACCEPTED" | "OFFER_DECLINED"
        | "HIRED" | "JOINED" => "SHORTLISTED",
        stage if stage.starts_with("INTERVIEW_") => "SHORTLISTED",
        _ => "UNDER_REVIEW",
    }
}

fn tracker_json(row: &sqlx::postgres::PgRow) -> Value {
    let mut result = app_json(row);
    let status = candidate_status(
        result["pipelineStage"]
            .as_str()
            .unwrap_or_else(|| row.get("status")),
    );
    result["candidateStatus"] = json!(status);
    result["contactSharedAt"] = row
        .get::<Option<Value>, _>("contactSharedAt")
        .unwrap_or(Value::Null);
    result["contactRequested"] = json!(
        result["canChat"] == true
            && status != "REJECTED"
            && result["contactShared"] != true
            && row.get::<bool, _>("contactRequested")
    );
    if let Some(revision) = row.get::<Option<i32>, _>("revision") {
        result["revision"] = json!(revision);
    }
    result
}

pub(crate) enum ApplicationSource {
    Board(Uuid),
    Match(Uuid),
}

pub(crate) async fn notify_status(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    source: ApplicationSource,
    candidate: Uuid,
    application: Uuid,
    code: &str,
) -> Result<(), sqlx::Error> {
    let status = candidate_status(code);
    let (title, body) = match status {
        "SHORTLISTED" if code == "SELECTED" && matches!(source, ApplicationSource::Match(_)) => (
            "Application update",
            "The employer has selected your profile. Open Applications to discuss the next steps.",
        ),
        "SHORTLISTED" => (
            "You've been shortlisted!",
            "The employer may contact you about the next steps. Open Applications to chat.",
        ),
        "REJECTED" => (
            "Application update",
            "You weren't selected for this job. Keep exploring other opportunities on Gixbee.",
        ),
        _ => (
            "Application under review",
            "The employer is reviewing your application again. Check Applications for updates.",
        ),
    };
    let (job, mut data) = match source {
        ApplicationSource::Board(id) => (id, json!({"type":"board_application","jobId":id})),
        ApplicationSource::Match(id) => (
            id,
            json!({"type":"hiring_status","requestId":id,"decision":code}),
        ),
    };
    data["applicationId"] = json!(application);
    data["audience"] = json!("candidate");
    data["candidateStatus"] = json!(status);
    crate::outbox::notify(tx, job, candidate, title, body, data).await
}

// Send only an invalidation after commit. Both lists re-read their authorized
// view, including when the employer action has no associated push notification.
pub(crate) fn refresh_applications(state: &AppState, candidate: Uuid) {
    let realtime = state.realtime.clone();
    tokio::spawn(async move {
        let _ = tokio::time::timeout(
            crate::redis::OPTIONAL_REDIS_TIMEOUT,
            realtime.emit_to_user(&candidate.to_string(), "hiring_application", &json!({})),
        )
        .await;
    });
}

pub(crate) async fn cleanup_applications(state: &AppState) -> AppResult<u64> {
    // Three calendar months can be shorter than 90 days. Retain consent for
    // an open chat until its deadline without extending application history.
    let result = sqlx::query(
        r#"WITH expired AS (
             SELECT id FROM job_applications a WHERE job_application_expiry("createdAt") <= NOW()
               AND NOT EXISTS (SELECT FROM job_chats c WHERE c.id=a.id AND c.source='APPLICATION'
                               AND c.delete_at>NOW())
             ORDER BY job_application_expiry("createdAt") LIMIT 500 FOR UPDATE SKIP LOCKED
           )
           DELETE FROM job_applications a USING expired WHERE a.id=expired.id"#,
    )
    .execute(&state.db)
    .await?;
    Ok(result.rows_affected())
}

#[cfg(test)]
mod tests {
    use super::candidate_status;

    #[test]
    fn tracker_shows_only_three_statuses_across_both_pipelines() {
        for code in ["APPLIED", "PENDING", "CHATTING"] {
            assert_eq!(candidate_status(code), "UNDER_REVIEW");
        }
        for code in [
            "SHORTLISTED",
            "INTERVIEW",
            "INTERVIEW_PROPOSED",
            "OFFERED",
            "SELECTED",
            "HIRED",
        ] {
            assert_eq!(candidate_status(code), "SHORTLISTED");
        }
        for code in ["NO_SHOW", "REJECTED", "NOT_SELECTED"] {
            assert_eq!(candidate_status(code), "REJECTED");
        }
    }
}
