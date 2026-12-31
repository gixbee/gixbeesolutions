use super::*;
use chrono::{DateTime, Utc};
use sqlx::Row;

const COLLECTING: &str = r#"hr.status='COLLECTING' AND
    LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours')>statement_timestamp()"#;

fn allows_contact_request(decision: &str, collecting: bool) -> bool {
    matches!(decision, "PENDING" | "SHORTLISTED") || (decision == "SELECTED" && collecting)
}

// Progress is visible to both participants. Keep only the validated fields
// for each event, including when reading history written by earlier clients.
fn history_details(action: &str, data: &Value) -> Value {
    let keys: &[&str] = match action {
        "interview" => &["interviewAt", "interviewPlace", "interviewType"],
        "offer" => &["salary", "joiningAt", "offerTerms"],
        "withdraw" => &["reason"],
        _ => return Value::Null,
    };
    Value::Object(
        keys.iter()
            .filter_map(|&key| {
                let value = data.get(key)?;
                (if key == "salary" {
                    value.is_number()
                } else {
                    value.is_string()
                })
                .then(|| (key.to_owned(), value.clone()))
            })
            .collect(),
    )
}

fn sanitize_history(progress: &mut Value) {
    if let Some(events) = progress.get_mut("history").and_then(Value::as_array_mut) {
        for event in events.iter_mut().filter(|v| v.is_object()) {
            event["details"] =
                history_details(event["action"].as_str().unwrap_or(""), &event["details"]);
        }
    }
}

pub(super) async fn detail(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let row = sqlx::query(&format!(
        r#"SELECT hi.progress, hi.revision, hi.decision::text AS decision, hi.response::text AS response,
        hi."requestId", hi."candidateId", hr."jobType", hr.description, hr."displayLocation" AS location, hr."employerId",
        u.name AS "candidateName", hr."businessName",
        CASE WHEN hr."employerId"=$2 THEN u."phoneNumber" END AS "candidatePhoneRaw",
        chat.id AS "jobChatId", {CONTACT_SHARED_AT} AS "contactSharedAt",
        COALESCE(chat.sendable,false) AND NOT job_chat_blocked(hr."employerId",hi."candidateId") AS "canChat",
        ({COLLECTING}) AS collecting,
        CASE WHEN hi."candidateId"=$2 THEN p."seekerDetails"->>'resumeId' END AS "profileResumeId"
        FROM hiring_interests hi JOIN {} ON hr.id=hi."requestId"
        LEFT JOIN LATERAL job_chat_link(hi.id) chat ON true
        JOIN users u ON u.id=hi."candidateId"
        LEFT JOIN job_preferences p ON p.id=hi."preferenceId" AND p."userId"=hi."candidateId"
        WHERE hi.id=$1 AND {SAME_EMPLOYER}
          AND {PENDING_PROFILE_MATCH}
          AND (hi."candidateId"=$2 OR (hr."employerId"=$2 AND {SHARED_PROFILE}))"#, eligible_requests()
    ))
    .bind(Uuid::parse_str(&id)?)
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Application not found".into()))?;
    let mut progress: Value = row.try_get("progress").ok().unwrap_or(json!({}));
    sanitize_history(&mut progress);
    let decision = row.get::<String, _>("decision");
    let response = row.get::<String, _>("response");
    let is_employer = row.get::<Uuid, _>("employerId").to_string() == user.user_id;
    let can_chat = row.get::<bool, _>("canChat");
    // Candidate consent is one-way. It never discloses the business phone.
    let shared = can_chat && super::flow::contact_unlocked(&progress);
    let unlocked = is_employer && shared;
    let requested = can_chat && super::flow::contact_requested(&progress);
    let can_request = is_employer
        && can_chat
        && !shared
        && !requested
        && allows_contact_request(&decision, row.get("collecting"));
    let profile_resume_id: Option<String> = row.try_get("profileResumeId")?;
    let can_share_resume = can_chat
        && profile_resume_id
            .as_deref()
            .is_some_and(|id| progress["sharedResumeId"].as_str() != Some(id));
    let mut detail = json!({
        "interestId": id,
        "requestId": row.get::<Uuid, _>("requestId"),
        "candidateId": row.get::<Uuid, _>("candidateId"),
        "employerId": row.get::<Uuid, _>("employerId"),
        "progress": progress,
        "revision": row.get::<i32, _>("revision"),
        "decision": decision,
        "response": response,
        "pipelineStage": super::flow::pipeline_label(&response, &decision, &progress),
        "jobChatId": row.get::<Option<Uuid>, _>("jobChatId"),
        "canChat": can_chat,
        "contactShared": shared,
        "contactSharedAt": row.get::<Option<Value>, _>("contactSharedAt"),
        "contactRequested": requested,
        "canRequestContact": can_request,
        "canShareResume": can_share_resume,
        "phoneLocked": !unlocked,
        "emailLocked": !unlocked,
        "jobType": row.get::<String, _>("jobType"),
        "description": row.try_get::<Option<String>, _>("description").ok().flatten(),
        "location": row.get::<Option<String>, _>("location"),
        "candidateName": row.get::<Option<String>, _>("candidateName"),
        "businessName": row.get::<Option<String>, _>("businessName"),
        "businessPhone": Value::Null,
        "candidatePhone": if unlocked { json!(row.get::<Option<String>, _>("candidatePhoneRaw")) } else { Value::Null },
        "isEmployer": is_employer,
    });
    if !unlocked {
        crate::hiring::redact_job(&mut detail);
    }
    Ok(Json(detail))
}

pub(super) async fn action(
    State(state): State<AppState>,
    user: AuthUser,
    Path((id, action)): Path<(String, String)>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let iid = Uuid::parse_str(&id)?;
    let mut tx = state.db.begin().await?;
    let request = sqlx::query(&format!(
        r#"SELECT hr.id, hr."employerId", hr."businessId", hr.vacancies
           FROM hiring_requests hr JOIN hiring_interests hi ON hi."requestId"=hr.id
           JOIN {ELIGIBLE_EMPLOYERS} b ON b.id=hr."businessId" AND b."ownerId"=hr."employerId"
           WHERE hi.id=$1 AND {SAME_EMPLOYER}
             AND {PENDING_PROFILE_MATCH}
           FOR UPDATE OF hr FOR SHARE OF b"#
    ))
    .bind(iid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Application not found".into()))?;
    let interest = sqlx::query(
        r#"SELECT "candidateId", decision::text AS decision, response::text AS response, progress, revision
           FROM hiring_interests WHERE id=$1 FOR UPDATE"#,
    )
    .bind(iid)
    .fetch_one(&mut *tx)
    .await?;
    let employer = request.get::<Uuid, _>("employerId");
    let candidate = interest.get::<Uuid, _>("candidateId");
    let is_employer = uid == employer;
    let mut progress: Value = interest.get("progress");
    let response = interest.get::<String, _>("response");
    if (!is_employer && uid != candidate)
        || (is_employer && (response != "INTERESTED" || progress["stage"] == "WITHDRAWN"))
    {
        return Err(AppError::NotFound("Application not found".into()));
    }
    let decision = interest.get::<String, _>("decision");
    let revision = interest.get::<i32, _>("revision");
    let early = matches!(
        action.as_str(),
        "view"
            | "invite"
            | "accept-invite"
            | "request-contact"
            | "share-contact"
            | "share-resume"
            | "decline-contact"
    );
    if !early {
        if response != "INTERESTED" {
            return Err(AppError::NotFound("Application not found".into()));
        }
        if decision != "SHORTLISTED" {
            return Err(AppError::Conflict(
                "This action requires an active shortlisted application".into(),
            ));
        }
        if body.get("revision").and_then(Value::as_i64) != Some(i64::from(revision)) {
            return Err(AppError::Conflict(
                "The application has changed. Refresh and review the latest details".into(),
            ));
        }
    }
    let notify_counterpart = match action.as_str() {
        "invite" => progress["invited"].as_bool() != Some(true),
        "request-contact" => progress["contactRequested"].as_bool() != Some(true),
        "joined" => {
            progress["employerJoinedAt"].is_null() && progress["candidateJoinedAt"].is_null()
        }
        "accept-invite" | "interview" | "accept-interview" | "decline-interview" | "offer"
        | "accept-offer" | "decline-offer" | "withdraw" => true,
        _ => false,
    };
    let stage = progress
        .get("stage")
        .and_then(Value::as_str)
        .unwrap_or("SHORTLISTED")
        .to_string();
    let mut next_decision = decision.clone();
    let mut next_response = response.clone();
    let request_id: Uuid = request.get("id");
    // Withdrawal stays available, but a block must also suppress invitations,
    // free-text reasons and follow-up notifications to the other participant.
    let blocked = if notify_counterpart {
        crate::messages::lock_pair(&mut tx, employer, candidate).await?;
        sqlx::query_scalar::<_, bool>("SELECT job_chat_blocked($1,$2)")
            .bind(employer)
            .bind(candidate)
            .fetch_one(&mut *tx)
            .await?
    } else {
        false
    };
    if blocked && action != "withdraw" {
        return Err(AppError::Forbidden("Communication is blocked".into()));
    }
    match action.as_str() {
        "view" => {
            let key = if is_employer {
                "viewedByEmployer"
            } else {
                "viewedByCandidate"
            };
            let mut patch = serde_json::Map::new();
            patch.insert(key.into(), json!(true));
            super::flow::merge_progress(&mut progress, Value::Object(patch));
            if progress
                .get("stage")
                .and_then(Value::as_str)
                .unwrap_or("")
                .is_empty()
                && next_response == "PENDING"
            {
                progress["stage"] = json!("VIEWED");
            }
        }
        "invite" => {
            require_role(is_employer, true)?;
            if next_response == "NOT_INTERESTED" {
                return Err(AppError::Conflict(
                    "This candidate passed on the job".into(),
                ));
            }
            if next_response == "INTERESTED" {
                return Err(AppError::Conflict("Chat is already open".into()));
            }
            super::flow::merge_progress(
                &mut progress,
                json!({"invited": true, "stage": "INVITED"}),
            );
        }
        "accept-invite" => {
            require_role(is_employer, false)?;
            if next_response != "PENDING"
                || progress.get("invited").and_then(Value::as_bool) != Some(true)
            {
                return Err(AppError::Conflict("No open invite to accept".into()));
            }
            next_response = "INTERESTED".into();
            super::flow::merge_progress(
                &mut progress,
                json!({"mutualInterest": true, "stage": "CHATTING", "sharedWith":employer}),
            );
        }
        "request-contact" => {
            require_role(is_employer, true)?;
            crate::hiring::require_open_chat(&mut tx, iid, employer, candidate).await?;
            if super::flow::contact_unlocked(&progress) {
                return Err(AppError::Conflict(
                    "Contact has already been shared for this application".into(),
                ));
            }
            let pending = super::flow::contact_requested(&progress);
            // Check the cutoff after locking. A retry of an outstanding request
            // can still return its original state after collection ends.
            let collecting = decision == "SELECTED"
                && (pending
                    || sqlx::query_scalar::<_, bool>(&format!(
                        "SELECT {COLLECTING} FROM hiring_requests hr WHERE hr.id=$1"
                    ))
                    .bind(request_id)
                    .fetch_one(&mut *tx)
                    .await?);
            if !allows_contact_request(&decision, collecting) {
                return Err(AppError::Conflict(
                    "Contact requests are unavailable for this application".into(),
                ));
            }
            if pending {
                // Retried requests must not invalidate an open consent sheet.
                tx.commit().await?;
                return detail(State(state), user, Path(id)).await;
            }
            super::flow::merge_progress(
                &mut progress,
                json!({"contactRequested": true, "contactDeclined": false}),
            );
        }
        "share-contact" => {
            require_role(is_employer, false)?;
            if !super::flow::can_chat(&next_response, &decision) || stage == "WITHDRAWN" {
                return Err(AppError::Conflict(
                    "Contact sharing is unavailable for this application".into(),
                ));
            }
            crate::hiring::require_open_chat(&mut tx, iid, employer, candidate).await?;
            if !super::flow::contact_requested(&progress)
                || body.get("revision").and_then(Value::as_i64) != Some(i64::from(revision))
            {
                return Err(AppError::Conflict(
                    "Refresh and confirm the current contact request for this application".into(),
                ));
            }
            super::flow::merge_progress(
                &mut progress,
                json!({"contactShared": true, "contactRequested": false, "contactDeclined": false, "sharedWith":employer}),
            );
        }
        "share-resume" => {
            require_role(is_employer, false)?;
            crate::hiring::require_open_chat(&mut tx, iid, employer, candidate).await?;
            if response != "INTERESTED" || stage == "WITHDRAWN" {
                return Err(AppError::Conflict(
                    "This application cannot share a résumé".into(),
                ));
            }
            let resume: Uuid = sqlx::query_scalar(
                r#"SELECT r.id FROM hiring_interests hi JOIN job_preferences p ON p.id=hi."preferenceId"
                   JOIN seeker_resume_uploads r ON r.id::text=p."seekerDetails"->>'resumeId'
                   WHERE hi.id=$1 AND p."userId"=$2 AND r."userId"=$2"#,
            ).bind(iid).bind(uid).fetch_optional(&mut *tx).await?
                .ok_or_else(|| AppError::NotFound("Attach a résumé to the job profile first".into()))?;
            super::flow::merge_progress(&mut progress, json!({"sharedResumeId": resume}));
        }
        "decline-contact" => {
            require_role(is_employer, false)?;
            super::flow::merge_progress(
                &mut progress,
                json!({"contactDeclined": true, "contactRequested": false, "contactShared":false}),
            );
        }
        "interview" => {
            require_role(is_employer, true)?;
            crate::hiring::require_open_chat(&mut tx, iid, employer, candidate).await?;
            if ["OFFERED", "ACCEPTED", "JOINED", "WITHDRAWN"].contains(&stage.as_str()) {
                return Err(AppError::Conflict(
                    "Resolve the current offer before scheduling an interview".into(),
                ));
            }
            let at = future_time(&body, "interviewAt")?;
            let place = required_text(&body, "interviewPlace", 2000)?;
            let kind = body
                .get("interviewType")
                .and_then(Value::as_str)
                .unwrap_or("IN_PERSON");
            if !matches!(kind, "IN_PERSON" | "PHONE" | "VIDEO") {
                return Err(AppError::BadRequest(
                    "Interview type must be IN_PERSON, PHONE or VIDEO".into(),
                ));
            }
            progress["interviewAt"] = json!(at);
            progress["interviewPlace"] = json!(place);
            progress["interviewType"] = json!(kind);
            progress["stage"] = json!("INTERVIEW_PROPOSED");
        }
        "accept-interview" | "decline-interview" => {
            require_role(is_employer, false)?;
            require_stage(&stage, &["INTERVIEW_PROPOSED"])?;
            if saved_time(&progress, "interviewAt")? <= Utc::now() {
                return Err(AppError::Conflict(
                    "This interview time has passed. Ask the employer to reschedule".into(),
                ));
            }
            progress["stage"] = json!(if action == "accept-interview" {
                "INTERVIEW_ACCEPTED"
            } else {
                "INTERVIEW_DECLINED"
            });
        }
        "complete-interview" => {
            require_role(is_employer, true)?;
            require_stage(&stage, &["INTERVIEW_ACCEPTED"])?;
            if saved_time(&progress, "interviewAt")? > Utc::now() {
                return Err(AppError::Conflict("The interview has not started".into()));
            }
            progress["stage"] = json!("INTERVIEW_COMPLETED");
        }
        "offer" => {
            require_role(is_employer, true)?;
            crate::hiring::require_open_chat(&mut tx, iid, employer, candidate).await?;
            require_stage(
                &stage,
                &[
                    "SHORTLISTED",
                    "INTERVIEW_COMPLETED",
                    "OFFER_DECLINED",
                    "OFFERED",
                ],
            )?;
            let occupied: i64 = sqlx::query_scalar(
                r#"SELECT count(*) FROM hiring_interests WHERE "requestId"=$1 AND id<>$2
                AND (decision='HIRED' OR (decision='SHORTLISTED' AND progress->>'stage' IN ('OFFERED','ACCEPTED','JOINED')))"#,
            )
            .bind(request_id)
            .bind(iid)
            .fetch_one(&mut *tx)
            .await?;
            if occupied >= i64::from(request.get::<i32, _>("vacancies")) {
                return Err(AppError::Conflict(
                    "All vacancies have an outstanding offer or a joined candidate".into(),
                ));
            }
            let salary = body.get("salary").and_then(Value::as_f64).unwrap_or(0.0);
            if !salary.is_finite() || !(0.01..=99_999_999.0).contains(&salary) {
                return Err(AppError::BadRequest(
                    "Enter a positive monthly salary".into(),
                ));
            }
            let at = future_time(&body, "joiningAt")?;
            let terms = required_text(&body, "offerTerms", 5000)?;
            progress["salary"] = json!(salary);
            progress["joiningAt"] = json!(at);
            progress["offerTerms"] = json!(terms);
            progress["employerJoinedAt"] = Value::Null;
            progress["candidateJoinedAt"] = Value::Null;
            progress["stage"] = json!("OFFERED");
        }
        "accept-offer" | "decline-offer" => {
            require_role(is_employer, false)?;
            require_stage(&stage, &["OFFERED"])?;
            if action == "accept-offer" && saved_time(&progress, "joiningAt")? <= Utc::now() {
                return Err(AppError::Conflict(
                    "The joining time has passed. Ask the employer for an updated offer".into(),
                ));
            }
            progress["stage"] = json!(if action == "accept-offer" {
                "ACCEPTED"
            } else {
                "OFFER_DECLINED"
            });
        }
        "joined" => {
            require_stage(&stage, &["ACCEPTED"])?;
            if saved_time(&progress, "joiningAt")? > Utc::now() {
                return Err(AppError::Conflict(
                    "The agreed joining time has not arrived".into(),
                ));
            }
            progress[if is_employer {
                "employerJoinedAt"
            } else {
                "candidateJoinedAt"
            }] = json!(Utc::now());
            if !progress["employerJoinedAt"].is_null() && !progress["candidateJoinedAt"].is_null() {
                progress["stage"] = json!("JOINED");
                next_decision = "HIRED".into();
            }
        }
        "withdraw" => {
            if stage == "JOINED" {
                return Err(AppError::Conflict("Joining is already confirmed".into()));
            }
            progress["withdrawalReason"] = if blocked {
                Value::Null
            } else {
                json!(required_text(&body, "reason", 2000)?)
            };
            progress["stage"] = json!("WITHDRAWN");
            progress["contactShared"] = json!(false);
            progress["sharedResumeId"] = Value::Null;
            next_decision = "REJECTED".into();
        }
        _ => return Err(AppError::BadRequest("Unknown hiring action".into())),
    }
    sanitize_history(&mut progress);
    let details = match action.as_str() {
        "withdraw" => json!({"reason": progress["withdrawalReason"]}),
        _ => history_details(&action, &progress),
    };
    let mut history = progress["history"].as_array().cloned().unwrap_or_default();
    history.push(json!({
        "action": action,
        "by": if is_employer { "Employer" } else { "Candidate" },
        "at": Utc::now(),
        "stage": progress["stage"],
        "details": details
    }));
    if history.len() > 256 {
        return Err(AppError::Conflict(
            "Application update limit reached. Contact support".into(),
        ));
    }
    progress["history"] = json!(history);
    // For invite acceptance check the same deadline and available places as
    // a direct response, in the statement that records the acceptance time.
    let saved = sqlx::query_scalar(&format!(
        r#"UPDATE hiring_interests SET
           progress=CASE WHEN $5 THEN $1::jsonb || jsonb_build_object('withdrawnAt', statement_timestamp())
                         ELSE $1::jsonb END, revision=revision+1,
           decision=$2::hiring_interests_decision_enum,
           response=$3::hiring_interests_response_enum,
           "respondedAt"=CASE WHEN $3='INTERESTED' AND response<>'INTERESTED' THEN statement_timestamp() ELSE "respondedAt" END,
           "updatedAt"=statement_timestamp()
           WHERE id=$4 AND (NOT $6 OR EXISTS (
             SELECT FROM hiring_requests hr WHERE hr.id=$7 AND hr.status='COLLECTING'
               AND LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours')>statement_timestamp()
               AND NOT user_access_blocked(hr."employerId",'hire_service')
               AND (hr."candidatePackage" IS NULL OR hr."candidatePackage">{})
           )) RETURNING "updatedAt""#,
        engine::INTERESTED_COUNT
    ))
    .bind(&progress)
    .bind(&next_decision)
    .bind(&next_response)
    .bind(iid)
    .bind(action == "withdraw")
    .bind(action == "accept-invite")
    .bind(request_id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::Conflict("This opening is no longer accepting responses".into()))?;
    let accepted = action == "accept-invite";
    let declined = action == "decline-offer";
    if accepted || declined {
        let event = if accepted { "INTERESTED" } else { "REJECTED" };
        crate::hiring::record_offer_action(
            &mut tx,
            candidate,
            request.get("businessId"),
            event,
            saved,
            accepted,
        )
        .await?;
    }
    if notify_counterpart && !blocked {
        let (title, message) = if action == "request-contact" {
            (
                "Contact number requested",
                "An employer requested your contact number. Open Applications to decide whether to share it.",
            )
        } else {
            (
                "Hiring application update",
                "Open the application to review the latest invite, chat or offer update.",
            )
        };
        crate::outbox::notify(
            &mut tx,
            request_id,
            if is_employer { candidate } else { employer },
            title,
            message,
            json!({"type":"hiring_progress","interestId":iid,"requestId":request_id,
                "audience":if is_employer { "candidate" } else { "employer" }}),
        )
        .await?;
    }
    tx.commit().await?;
    if matches!(
        action.as_str(),
        "accept-invite"
            | "withdraw"
            | "request-contact"
            | "share-contact"
            | "decline-contact"
            | "share-resume"
    ) {
        engine::refresh_employer(state.clone(), employer, request_id);
    }
    if (is_employer && action != "view")
        || accepted
        || declined
        || matches!(action.as_str(), "share-contact" | "decline-contact")
    {
        crate::hiring::refresh_applications(&state, candidate);
    }
    if action == "accept-invite" {
        super::engine::maybe_deliver_on_response(&state, request_id).await?;
    }
    detail(State(state), user, Path(id)).await
}

fn require_role(is_employer: bool, expected: bool) -> AppResult<()> {
    if is_employer != expected {
        return Err(AppError::Forbidden(
            "Only the other participant can take this action".into(),
        ));
    }
    Ok(())
}
fn require_stage(stage: &str, allowed: &[&str]) -> AppResult<()> {
    if !allowed.contains(&stage) {
        return Err(AppError::Conflict(
            "This action is not available at the current application stage".into(),
        ));
    }
    Ok(())
}
fn required_text(body: &Value, key: &str, max: usize) -> AppResult<String> {
    let value = body.get(key).and_then(Value::as_str).unwrap_or("").trim();
    if value.is_empty() || value.len() > max {
        return Err(AppError::BadRequest(format!("Provide valid {key}")));
    }
    Ok(value.to_string())
}
fn saved_time(body: &Value, key: &str) -> AppResult<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(body.get(key).and_then(Value::as_str).unwrap_or(""))
        .map(|d| d.with_timezone(&Utc))
        .map_err(|_| AppError::BadRequest(format!("Provide {key} with a timezone")))
}
fn future_time(body: &Value, key: &str) -> AppResult<DateTime<Utc>> {
    let at = saved_time(body, key)?;
    if at <= Utc::now() || at > Utc::now() + chrono::Duration::days(730) {
        return Err(AppError::BadRequest(
            "Choose a future time within two years".into(),
        ));
    }
    Ok(at)
}

#[test]
fn contact_request_requires_an_eligible_decision_and_collection_window() {
    for collecting in [false, true] {
        assert!(allows_contact_request("PENDING", collecting));
        assert!(allows_contact_request("SHORTLISTED", collecting));
        assert_eq!(allows_contact_request("SELECTED", collecting), collecting);
        assert!(!allows_contact_request("REJECTED", collecting));
        assert!(!allows_contact_request("HIRED", collecting));
    }
}

#[test]
fn job_chat_progress_does_not_echo_unrelated_contact_fields() {
    let mut progress = json!({"history": [
        {"action":"view","details":{"phoneNumber":"private"}},
        {"action":"interview","details":{"interviewPlace":"Office","phoneNumber":"private"}},
        {"action":"offer","details":{"salary":20000,"offerTerms":{"phoneNumber":"private"}}}
    ]});
    sanitize_history(&mut progress);
    assert!(progress["history"][0]["details"].is_null());
    assert_eq!(
        progress["history"][1]["details"],
        json!({"interviewPlace":"Office"})
    );
    assert_eq!(progress["history"][2]["details"], json!({"salary":20000}));
}
