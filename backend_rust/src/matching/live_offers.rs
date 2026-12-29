//! Candidate-only projection of Smart Hiring invitations into the Jobs feed.
//! An interest is never a job_posts row. Its requestId identifies the response
//! and bookmark APIs, and its original preference identifies the profile chip.
use super::{
    eligible_requests, AppError, AppResult, AppState, AuthUser, Json, Path, State, Uuid,
    OFFER_OPEN, PENDING_PROFILE_MATCH, SAME_EMPLOYER, SHARED_PROFILE,
};
use futures::{stream, StreamExt};
use serde_json::{json, Value};

// Keep job details identical in the feed and the candidate's application history.
// An answered offer is no longer actionable as an open job.
fn job_projection() -> String {
    let types = crate::hiring::specialization_labels_sql("hr");
    format!(
        r#"jsonb_build_object(
            'id', hi.id, 'requestId', hr.id, 'matchedProfileId', hi."preferenceId",
            'matchedProfileName', COALESCE(NULLIF(btrim(profile."seekerDetails"->>'profileName'),''), profile."jobType"),
            'matchedPosition', hr."jobType", 'title', hr."jobType", 'positionId', hr."positionId",
            'sectorId', hr."sectorId", 'description', hr.description,
            'typeLabel', pos."typeLabel", 'specializationLabels', {types},
            'requiredSkills', COALESCE((SELECT array_agg(k.label ORDER BY v.n)
                FROM unnest(string_to_array(hr."skillIds", ',')) WITH ORDINALITY v(id,n)
                JOIN hiring_skills k ON k.id=btrim(v.id)), string_to_array(hr.skills, ',')),
            'employerId', hr."employerId", 'businessName', hr."businessName", 'businessVerified', hr."businessVerified",
            'location', hr."displayLocation", 'salaryMin', hr."salaryMin",
            'salaryMax', COALESCE(NULLIF(hr."salaryMax",0),hr."salaryOffered"), 'salaryPeriod', hr."salaryPeriod",
            'salaryNegotiable', hr."salaryNegotiable", 'internshipPay', hr."hiringTerms"->>'internshipPay',
            'joiningDate', hr."hiringTerms"->>'joiningDate',
            'jobType', CASE hr."employmentType"::text WHEN 'FT' THEN 'Full Time' WHEN 'PT' THEN 'Part Time'
                WHEN 'INTERN' THEN 'Intern' WHEN 'CONTRACT' THEN 'Contract' WHEN 'GIG' THEN 'Gig'
                ELSE COALESCE(hr."employmentType"::text,'') END,
            'experienceMin', hr."experienceMinYears",
            'experience', CASE WHEN hr."experienceMinYears">0 THEN hr."experienceMinYears"||'+ years' ELSE '' END,
            'qualificationLabel', q.label, 'qualificationId', hr."qualificationId",
            'minimumMarksBps', hr."minimumMarksBps", 'qualificationCourseStatus', hr."qualificationCourseStatus",
            'qualificationRequired', hr."qualificationRequired", 'openings', hr.vacancies,
            'workSchedules', hiring_work_schedules(hr."hiringTerms"),
            'isWorkModeApplicable', hr.mode_applicable,
            'workModes', CASE WHEN hr.mode_applicable THEN hiring_post_modes(hr."workModes",hr."workMode")
                              ELSE ARRAY[]::text[] END,
            'drivingPreferences', hr."drivingPreferences",
            'isActive', hi.response='PENDING',
            'isSaved', hi.response='PENDING' AND COALESCE(hi."savedOfferUntil">NOW(),false),
            'createdAt', hr."createdAt", 'expiresAt', LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours')
        )"#
    )
}

// Both Interested and Accept Invite update this unique (request, candidate) row.
// Reuse it, including for past submissions, without copying private progress or
// applying the 24-hour availability and current profile filters to history.
pub(crate) fn application_history() -> String {
    let submitted = r#"COALESCE(hi."respondedAt", hi."notifiedAt", hi."createdAt")"#;
    let job = job_projection();
    format!(
        r#"SELECT hi.id, NULL::uuid AS "jobPostId", hi."candidateId" AS "applicantId",
                  hi.response::text AS status, {submitted} AS "createdAt",
                  NULL::jsonb AS "sharedProfile", COALESCE(hi.progress->'contactShared'='true'::jsonb,false) AS "contactShared",
                  {job} AS "jobPost", NULL::text AS "coverLetter", NULL::text AS "resumeUrl",
                  hi.decision::text AS decision, hi.progress->>'stage' AS stage,
                  COALESCE(hi.progress->'contactRequested'='true'::jsonb,false) AS "contactRequested",
                  hi.revision,
                  NOT user_access_blocked(hr."employerId",'hire_service')
                  AND (hi.decision<>'REJECTED' OR EXISTS (
                      SELECT FROM messages m WHERE m."bookingId" IS NULL AND
                        ((m."senderId"=$1 AND m."recipientId"=hr."employerId")
                         OR (m."senderId"=hr."employerId" AND m."recipientId"=$1))
                  )) AS "canChat"
           FROM hiring_interests hi JOIN {} ON hr.id=hi."requestId"
           LEFT JOIN job_preferences profile ON profile.id=hi."preferenceId" AND profile."userId"=hi."candidateId"
           LEFT JOIN hiring_qualifications q ON q.id=hr."qualificationId"
           LEFT JOIN hiring_positions pos ON pos.id=hr."positionId"
           WHERE hi."candidateId"=$1 AND {SHARED_PROFILE} AND {SAME_EMPLOYER}
             AND job_application_expiry({submitted}) > NOW()"#,
        eligible_requests()
    )
}

pub(crate) async fn cards(
    state: &AppState,
    candidate: Uuid,
    request: Option<Uuid>,
    saved_only: bool,
) -> AppResult<Vec<(Uuid, Value)>> {
    let job = job_projection();
    sqlx::query_as(&format!(
        r#"SELECT hi."preferenceId", {job}
        FROM hiring_interests hi JOIN {} ON hr.id=hi."requestId"
        JOIN job_preferences profile ON profile.id=hi."preferenceId" AND profile."userId"=hi."candidateId"
        LEFT JOIN hiring_qualifications q ON q.id=hr."qualificationId"
        LEFT JOIN hiring_positions pos ON pos.id=hr."positionId"
        WHERE hi."candidateId"=$1 AND ($2::uuid IS NULL OR hr.id=$2)
          AND (NOT $3 OR hi."savedOfferUntil">NOW())
          AND {OFFER_OPEN} AND {SAME_EMPLOYER} AND {PENDING_PROFILE_MATCH}
          AND NOT user_access_blocked(hr."employerId",'hire_service')
        ORDER BY hi."notifiedAt" DESC, hi.id"#,
        eligible_requests()
    ))
    .bind(candidate)
    .bind(request)
    .bind(saved_only)
    .fetch_all(&state.db)
    .await
    .map_err(Into::into)
}

pub(super) async fn detail(
    State(state): State<AppState>,
    user: AuthUser,
    Path(request): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let candidate = Uuid::parse_str(&user.user_id)?;
    let (_, mut job) = cards(&state, candidate, Some(request), false)
        .await?
        .pop()
        .ok_or_else(|| AppError::NotFound("This job is no longer available".into()))?;
    crate::hiring::redact_job(&mut job);
    Ok(Json(job))
}

// Once committed, invalidate visible offers without sending another push.
// Missed socket events are reconciled on resume/reconnect.
pub(super) fn refresh_candidates(state: AppState, request: Uuid, closed: bool) {
    tokio::spawn(async move {
        let recipients = sqlx::query_scalar::<_, Uuid>(
            r#"SELECT "candidateId" FROM hiring_interests WHERE "requestId"=$1 AND response='PENDING'"#,
        )
        .bind(request)
        .fetch_all(&state.db)
        .await;
        let recipients = match recipients {
            Ok(ids) => ids,
            Err(err) => {
                tracing::warn!(%request, %err, "Could not refresh hiring offers");
                return;
            }
        };
        let hint = &json!({"requestId":request, "closed":closed});
        let realtime = &state.realtime;
        stream::iter(recipients)
            .for_each_concurrent(8, |id| async move {
                let _ = tokio::time::timeout(
                    crate::redis::OPTIONAL_REDIS_TIMEOUT,
                    realtime.emit_to_user(&id.to_string(), "hiring_offer", hint),
                )
                .await;
            })
            .await;
    });
}
