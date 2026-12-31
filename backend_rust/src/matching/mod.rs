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
use crate::hiring::ELIGIBLE_EMPLOYERS;
use crate::middleware::auth::AuthUser;
use crate::state::AppState;
use rust_decimal::prelude::ToPrimitive;

mod account_details;
mod engine;
mod estimate;
mod flow;
pub(crate) mod live_offers;
mod profiles;
mod progress;
pub(crate) mod saved_offers;
pub(crate) mod terms;
pub use engine::run_scheduler;
#[cfg(test)]
pub(crate) use engine::send_batch as send_batch_for_tests;
pub(crate) use flow::pipeline_label;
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
        .route(
            "/account-details",
            get(account_details::get).put(account_details::save),
        )
        .route("/pricing", get(pricing))
        .route("/credit", get(credit))
        .route("/estimate", get(estimate::estimate))
        .route("/offers", get(list_offers))
        .route("/offers/{request_id}", get(live_offers::detail))
        .route("/offers/{request_id}/respond", post(respond_offer))
        .route(
            "/offers/{request_id}/saved",
            post(saved_offers::save).delete(saved_offers::remove),
        )
        .route("/requests", get(list_requests).post(create_request))
        .route(
            "/requests/{id}",
            get(get_request).patch(update_request_preferences),
        )
        .route("/requests/{id}/close", post(close_request))
        .route("/interests/{id}/decision", patch(interest_decision))
        .route("/interests/{id}/progress", get(progress::detail))
        .route("/interests/{id}/resume", get(download_resume))
        .route("/interests/{id}/progress/{action}", post(progress::action))
}

async fn list_preferences(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let types = crate::hiring::specialization_labels_sql("p");
    let rows = sqlx::query(&format!(
        r#"SELECT p.*, s.label AS "sectorLabel", s.icon AS "sectorIcon",
                  pos.label AS "positionLabel", pos."drivingPreferencesEnabled",
                  q.label AS "qualificationLabel", tp."availableOn",
                  octet_length(r.content) AS "resumeSizeBytes",
                  {types} AS "specializationLabels",
                  ARRAY(SELECT k.label FROM unnest(string_to_array(p."skillIds", ','))
                        WITH ORDINALITY v(id,n) JOIN hiring_skills k ON k.id=btrim(v.id)
                        ORDER BY v.n) AS "skillLabels"
           FROM (SELECT {JOB_PREFERENCE_COLS},
                        CASE WHEN jp."seekerDetails" IS NULL THEN hiring_profile_modes(jp,
                            (SELECT t FROM talent_profiles t WHERE t."userId"=jp."userId"))
                        END AS "legacyWorkModes"
                 FROM job_preferences jp
                 WHERE "userId"=$1 AND "isActive") p
           LEFT JOIN hiring_sectors s ON s.id=p."sectorId"
           LEFT JOIN hiring_positions pos ON pos.id=p."positionId"
           LEFT JOIN hiring_qualifications q ON q.id=p."qualificationId"
           LEFT JOIN talent_profiles tp ON tp."userId"=p."userId" AND p."noticePeriod"='CUSTOM_DATE'
               AND p."seekerDetails"->>'availableOn' IS NULL
           LEFT JOIN seeker_resume_uploads r ON r."userId"=p."userId" AND r.id=CASE
               WHEN p."seekerDetails"->>'resumeId' ~* '^[0-9a-f]{{8}}(-[0-9a-f]{{4}}){{3}}-[0-9a-f]{{12}}$'
               THEN (p."seekerDetails"->>'resumeId')::uuid END
           ORDER BY p."createdAt", p.id"#
    ))
        .bind(uid)
        .fetch_all(&state.db)
        .await?;
    let expiry: Option<chrono::DateTime<chrono::Utc>> = sqlx::query_scalar(
        "SELECT MAX(valid_until) FROM platform_plan_grants WHERE user_id=$1
            AND family='CAREER' AND valid_until>NOW()",
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|row| {
                let mut profile = pref_json(row);
                // Preserve null details on old profiles: renewal reuses this
                // payload and a partial seekerDetails object is not valid.
                if let Some(modes) = row
                    .get::<Option<Vec<String>>, _>("legacyWorkModes")
                    .filter(|_| row.get::<bool, _>("isWorkModeApplicable"))
                {
                    profile["workMode"] = json!(modes.first());
                    profile["workModes"] = json!(modes);
                }
                // Renewal reuses this payload. Express an unrestricted legacy
                // schedule as all choices so a new write never submits [].
                if profile["seekerDetails"]["workSchedules"]
                    .as_array()
                    .is_some_and(Vec::is_empty)
                {
                    profile["seekerDetails"]["workSchedules"] = json!(terms::SCHEDULES);
                }
                for key in [
                    "sectorLabel",
                    "sectorIcon",
                    "positionLabel",
                    "qualificationLabel",
                ] {
                    profile[key] = json!(row.get::<Option<String>, _>(key));
                }
                for key in ["specializationLabels", "skillLabels"] {
                    profile[key] = json!(row.get::<Vec<String>, _>(key));
                }
                profile["drivingPreferencesEnabled"] = json!(row
                    .get::<Option<bool>, _>("drivingPreferencesEnabled")
                    .unwrap_or(false));
                profile["resumeSizeBytes"] = json!(row.get::<Option<i32>, _>("resumeSizeBytes"));
                if let Some(date) = row.get::<Option<chrono::NaiveDate>, _>("availableOn") {
                    profile["availableOn"] = json!(date);
                }
                if profile["requiresCareerPlan"].as_bool() == Some(true) {
                    profile["careerPlanUntil"] = json!(expiry);
                }
                profile
            })
            .collect(),
    ))
}

async fn create_preference(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    Ok(Json(
        profiles::create(&state, &user.user_id, &body, false, None).await?,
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

async fn pricing(State(state): State<AppState>, _user: AuthUser) -> AppResult<Json<Value>> {
    let mut packages = Vec::with_capacity(HIRING_PACKAGES.len());
    for (candidates, setting) in HIRING_PACKAGES {
        let fee = crate::master_admin::plan_value(&state.db, setting).await?;
        packages.push(json!({"candidates": candidates, "fee": fee}));
    }
    Ok(Json(json!({
        "tiers": [{"maxVacancies":1,"fee":49},{"maxVacancies":5,"fee":99},{"maxVacancies":10,"fee":199},{"maxVacancies":25,"fee":399}],
        "candidatePackages": packages,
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

pub(crate) fn id_list(value: Option<&Value>) -> String {
    id_values(value).join(",")
}

// Live offers and employer actions must use the registered organisation,
// including when an old link is reopened after verification or ownership changes.
fn eligible_requests() -> String {
    format!(
        r#"(SELECT r.*, b.name AS "businessName",
            b.status='VERIFIED' AS "businessVerified", config.mode_applicable,
            CASE WHEN config.mode_applicable AND hiring_post_modes(r."workModes",r."workMode")=ARRAY['REMOTE']
                 THEN 'Remote' ELSE r.location END AS "displayLocation"
            FROM hiring_requests r JOIN {ELIGIBLE_EMPLOYERS} b
            ON b.id=r."businessId" AND b."ownerId"=r."employerId"
            CROSS JOIN LATERAL (SELECT NOT EXISTS (
                SELECT FROM hiring_positions WHERE id=r."positionId" AND NOT is_work_mode_applicable
            ) AS mode_applicable) config) hr"#
    )
}

// Older responses predate sharedWith. Transfers pin those responses to the
// previous employer before assigning the request to a new business owner.
const SAME_EMPLOYER: &str =
    r#"(hi.progress->>'sharedWith' IS NULL OR hi.progress->>'sharedWith'=hr."employerId"::text)"#;
const SHARED_PROFILE: &str =
    "hi.response='INTERESTED' AND COALESCE(hi.progress->>'stage','')<>'WITHDRAWN'";

// The row lock, revision check and write in progress::action commit the grant
// and its server-stamped history entry together. Reuse that event for existing
// and new grants alike. Both queries apply SAME_EMPLOYER. For older rows
// without sharedWith, require the chat's pinned participant pair as proof.
const CONTACT_SHARED_AT: &str = r#"
    CASE WHEN hi.progress->'contactShared'='true'::jsonb
          AND hi.progress->'contactRequested' IS DISTINCT FROM 'true'::jsonb
          AND hi.progress->'contactDeclined' IS DISTINCT FROM 'true'::jsonb
          AND hi.progress->>'stage' IS DISTINCT FROM 'WITHDRAWN'
          AND (hi.progress->>'sharedWith' IS NOT NULL OR chat.id IS NOT NULL)
         THEN jsonb_path_query_array(hi.progress,
              '$.history[*] ? (@.action == "share-contact" && @.by == "Candidate").at')->-1
    END"#;

// Recheck the invited profile after edits. Already answered offers remain
// part of the application history even when preferences change.
const PENDING_PROFILE_MATCH: &str = concat!(
    r#"(hi.response <> 'PENDING' OR EXISTS (
    SELECT FROM job_preferences p
    "#,
    include_str!("stored_opening.sql"),
    include_str!("work_location.sql"),
    include_str!("eligible_profile.sql"),
    r#"
      AND p.id=hi."preferenceId" AND p."userId"=hi."candidateId"
    ))"#
);

// Start the 24-hour window at publication, including invitations in later batches.
const OFFER_OPEN: &str = concat!(
    r#"hi.response='PENDING' AND hr.status='COLLECTING'
    AND hr."deadlineAt">NOW() AND hr."createdAt">NOW()-INTERVAL '24 hours'
    AND (hr."candidatePackage" IS NULL OR hr."candidatePackage" > "#,
    include_str!("interested_count.sql"),
    ")"
);

async fn list_offers(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(r#"SELECT hi.id, hi.revision, hi."requestId", hi.response::text AS response, hi.decision::text AS decision, hi."notifiedAt",
        hi.progress, hi."savedOfferUntil", hr."employerId", hr."jobType", hr.description, hr."displayLocation" AS location, hr."salaryOffered", hr."salaryMin", hr."salaryMax", hr."salaryNegotiable", hr."salaryPeriod",
        hr."employmentType"::text AS "employmentType", hr.skills, hr."businessName", hr."drivingPreferences",
        hr.mode_applicable, CASE WHEN hr.mode_applicable THEN hiring_post_modes(hr."workModes", hr."workMode")
                               ELSE ARRAY[]::text[] END AS modes,
        hr."hiringTerms" - 'genders' - 'minimumAge' - 'maximumAge' AS "hiringTerms",
        ({OFFER_OPEN}) AS open, chat.id AS "jobChatId",
        COALESCE(chat.sendable,false) AND NOT job_chat_blocked(hr."employerId",hi."candidateId") AS "canChat"
        FROM hiring_interests hi JOIN {} ON hr.id = hi."requestId"
        LEFT JOIN LATERAL job_chat_link(hi.id) chat ON true
        WHERE hi."candidateId" = $1
          AND {SAME_EMPLOYER}
          AND {PENDING_PROFILE_MATCH}
          AND (hi.response::text <> 'PENDING' OR NOT user_access_blocked(hr."employerId",'hire_service'))
        ORDER BY hi."notifiedAt" DESC"#, eligible_requests()))
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    let mut offers: Vec<Value> = rows.iter().map(|r| {
        let progress: Value = r.try_get("progress").ok().unwrap_or(json!({}));
        let modes = r.get::<Vec<String>, _>("modes");
        let response = r.get::<String, _>("response");
        let decision = r.get::<String, _>("decision");
        let can_chat = r.get::<bool, _>("canChat");
        let mut offer = json!({
        "id": r.get::<Uuid, _>("id").to_string(),
        "revision": r.get::<i32, _>("revision"),
        "requestId": r.get::<Uuid, _>("requestId").to_string(),
        "employerId": r.get::<Uuid, _>("employerId").to_string(),
        "response": response,
        "decision": decision,
        "pipelineStage": flow::pipeline_label(&response, &decision, &progress),
        "jobChatId": r.get::<Option<Uuid>, _>("jobChatId"),
        "canChat": can_chat,
        "invited": progress.get("invited").and_then(Value::as_bool).unwrap_or(false),
        "contactRequested": can_chat && flow::contact_requested(&progress),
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
        "hiringTerms": r.get::<Option<Value>, _>("hiringTerms").map(terms::for_display),
        "drivingPreferences": r.get::<Vec<String>, _>("drivingPreferences"),
        "isWorkModeApplicable": r.get::<bool, _>("mode_applicable"),
        "workMode": modes.first(), "workModes": modes,
        "salaryPeriod": r.try_get::<String, _>("salaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
        "employmentType": r.get::<Option<String>, _>("employmentType"),
        "skills": crate::common::pg::string_list(r, "skills"), "open": r.get::<bool, _>("open"),
        "savedUntil": if r.get::<bool, _>("open") {
            crate::common::pg::date_json(r, "savedOfferUntil")
        } else { Value::Null },
        "boardInvite": false,
        });
        crate::hiring::redact_job(&mut offer);
        offer
    }).collect();
    let board = sqlx::query(&format!(
        r#"SELECT e."jobPostId", e."createdAt", j.title, j."jobType", j.location, j."salaryMin", j."salaryMax", j."salaryPeriod",
                  j."employerId", j."isActive", b.name AS "businessName", j."drivingPreferences",
                  hiring_post_schedules(j."workSchedules", j."workSchedule") AS schedules,
                  COALESCE(pos.is_work_mode_applicable, true) AS mode_applicable,
                  CASE WHEN pos.is_work_mode_applicable IS FALSE THEN ARRAY[]::text[]
                       ELSE hiring_post_modes(j."workModes", j."workMode") END AS modes,
                  applied.id AS "applicationId", applied.status::text AS "applicationStatus",
                  chat.id AS "jobChatId",
                  COALESCE(chat.sendable,false) AND NOT job_chat_blocked(j."employerId",$1) AS "canChat"
           FROM matching_events e
           JOIN job_posts j ON j.id = e."jobPostId"
           LEFT JOIN LATERAL (
               SELECT a.id, a.status FROM job_applications a
               WHERE a."jobPostId" = j.id AND a."applicantId" = $1
               ORDER BY a."createdAt" DESC, a.id DESC LIMIT 1
           ) applied ON applied.status <> 'WITHDRAWN'
           LEFT JOIN LATERAL job_chat_link(applied.id) chat ON true
           LEFT JOIN hiring_positions pos ON pos.id = j."positionId"
           JOIN {ELIGIBLE_EMPLOYERS} b ON b.id = j."businessId" AND b."ownerId" = j."employerId"
           WHERE e."eventType" = 'EMPLOYER_INVITE' AND e."candidateId" = $1 AND e."userId" = j."employerId"
             AND j."isActive" AND j.status='PUBLISHED'
             AND j."createdAt" > NOW() - INTERVAL '24 hours'
             AND NOT user_access_blocked(j."employerId",'hire_service')
             AND NOT EXISTS (SELECT FROM matching_events n
                 WHERE n."eventType"='JOB_NOT_INTERESTED' AND n."jobPostId"=j.id AND n."candidateId"=$1)
           ORDER BY e."createdAt" DESC"#
    ))
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    let ids = board
        .iter()
        .filter(|row| row.get::<Option<Uuid>, _>("applicationId").is_none())
        .map(|row| row.get::<Uuid, _>("jobPostId"))
        .collect::<Vec<_>>();
    let eligible = crate::match_engine::recommend::eligible_invites(&state, uid, &ids).await?;
    for row in board {
        let job_id = row.get::<Uuid, _>("jobPostId");
        let application_id = row.get::<Option<Uuid>, _>("applicationId");
        if application_id.is_none() && !eligible.contains(&job_id) {
            continue;
        }
        let status = row.get::<Option<&str>, _>("applicationStatus");
        let decision = status.map(|s| match s {
            "REJECTED" | "NO_SHOW" => "REJECTED",
            "SELECTED" => "HIRED",
            "INTERVIEW" => "SHORTLISTED",
            _ => "PENDING",
        });
        let schedules = row.get::<Vec<String>, _>("schedules");
        let modes = row.get::<Vec<String>, _>("modes");
        let mut invite = json!({
            "id": format!("board-{}", job_id),
            "jobId": job_id.to_string(),
            "requestId": Value::Null,
            "employerId": row.get::<Uuid, _>("employerId").to_string(),
            "applicationId": application_id,
            "applicationStatus": status,
            "response": application_id.map(|_| "INTERESTED"),
            "decision": decision,
            "boardInvite": true,
            "isWorkModeApplicable": row.get::<bool, _>("mode_applicable"),
            "workModes": modes,
            "workMode": modes.first(),
            "workSchedules": schedules,
            "workSchedule": schedules.first(),
            "drivingPreferences": row.get::<Vec<String>, _>("drivingPreferences"),
            "invited": true,
            "open": application_id.is_none(),
            "jobChatId": row.get::<Option<Uuid>, _>("jobChatId"),
            "canChat": row.get::<bool, _>("canChat"),
            "jobType": row.try_get::<String, _>("title").unwrap_or_else(|_| row.try_get::<Option<String>, _>("jobType").ok().flatten().unwrap_or_default()),
            "businessName": row.try_get::<Option<String>, _>("businessName").ok().flatten(),
            "location": row.try_get::<Option<String>, _>("location").ok().flatten(),
            "salaryMin": crate::match_engine::recommend::salary_amount(&row, "salaryMin"),
            "salaryMax": crate::match_engine::recommend::salary_amount(&row, "salaryMax"),
            "salaryPeriod": row.try_get::<String, _>("salaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
            "notifiedAt": crate::common::pg::date_json(&row, "createdAt"),
        });
        crate::hiring::redact_job(&mut invite);
        offers.insert(0, invite);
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
    let interest = sqlx::query(&format!(
        r#"SELECT hi.id, hi.response::text AS response, ({OFFER_OPEN}) AS open,
                  hr."candidatePackage", hr."employerId", hr."businessId"
           FROM hiring_requests hr
           JOIN {ELIGIBLE_EMPLOYERS} b ON b.id=hr."businessId" AND b."ownerId"=hr."employerId"
           JOIN hiring_interests hi ON hi."requestId" = hr.id
           WHERE hi."requestId" = $1 AND hi."candidateId" = $2
             AND {SAME_EMPLOYER}
             AND {PENDING_PROFILE_MATCH}
             AND NOT user_access_blocked(hr."employerId",'hire_service')
           FOR UPDATE OF hr, hi FOR SHARE OF b"#
    ))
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
    if !interest.get::<bool, _>("open") {
        return Err(AppError::BadRequest(
            "This opening is no longer accepting responses".into(),
        ));
    }

    // A concurrent acceptance may have committed while we waited for the
    // request lock. Recount in a fresh statement before sharing a profile.
    if body.interested {
        if let Some(limit) = interest.get::<Option<i32>, _>("candidatePackage") {
            let count: i32 = sqlx::query_scalar(&format!(
                "SELECT {} FROM hiring_requests hr WHERE hr.id=$1",
                engine::INTERESTED_COUNT,
            ))
            .bind(rid)
            .fetch_one(&mut *tx)
            .await?;
            if count >= limit {
                return Err(AppError::Conflict("This hiring package is full".into()));
            }
        }
    }

    let response = if body.interested {
        "INTERESTED"
    } else {
        "NOT_INTERESTED"
    };
    // The transaction can start before the deadline and still wait on a
    // concurrent response. Use the same instant for admission and billing.
    let responded_at = sqlx::query_scalar(
        r#"UPDATE hiring_interests SET response = $1::hiring_interests_response_enum, "respondedAt" = statement_timestamp(), "updatedAt" = statement_timestamp(),
           progress = COALESCE(progress, '{}'::jsonb) || CASE WHEN $1 = 'INTERESTED'
             THEN jsonb_build_object('mutualInterest', true, 'stage', 'CHATTING', 'sharedWith', $4::uuid)
             ELSE '{}'::jsonb END
           WHERE "requestId" = $2 AND "candidateId" = $3 AND response='PENDING'
             AND EXISTS (SELECT FROM hiring_requests WHERE id=$2 AND status='COLLECTING'
                 AND LEAST("deadlineAt","createdAt"+INTERVAL '24 hours') > statement_timestamp())
           RETURNING "respondedAt""#,
    )
    .bind(response)
    .bind(rid)
    .bind(uid)
    .bind(interest.get::<Uuid, _>("employerId"))
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::BadRequest("This opening is no longer accepting responses".into()))?;
    let action = if body.interested {
        "INTERESTED"
    } else {
        "REJECTED"
    };
    crate::hiring::record_offer_action(
        &mut tx,
        uid,
        interest.get("businessId"),
        action,
        responded_at,
        true,
    )
    .await?;
    tx.commit().await?;
    crate::hiring::refresh_applications(&state, uid);

    if body.interested {
        engine::maybe_deliver_on_response(&state, rid).await?;
        engine::refresh_employer(state.clone(), interest.get::<Uuid, _>("employerId"), rid);
    }

    let application_id = body.interested.then(|| interest.get::<Uuid, _>("id"));
    Ok(Json(json!({
        "response": response,
        "applicationId": application_id,
        "jobChatId": application_id,
    })))
}

async fn list_requests(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<RequestFilter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = employer_requests(&state, uid, filter.business_id, None).await?;
    Ok(Json(
        rows.iter()
            .map(|row| request_json(row, row.get("interestedCount")))
            .collect(),
    ))
}

// The scheduler settles requests even if the app is closed. Reconcile on
// the first read at the deadline as well, before returning wallet totals.
async fn employer_requests(
    state: &AppState,
    employer: Uuid,
    business: Option<Uuid>,
    request: Option<Uuid>,
) -> AppResult<Vec<sqlx::postgres::PgRow>> {
    let query = format!(
        r#"SELECT {HIRING_REQUEST_COLS}, hr."businessName", hr."batchesSent",
             hr."deliveredAt", statement_timestamp() AS "serverNow",
             COALESCE(hr."settledInterested", {}) AS "interestedCount",
             hr.status='COLLECTING' AND LEAST(hr."deadlineAt",hr."createdAt"+INTERVAL '24 hours')
                 <= statement_timestamp() AS due
           FROM {} WHERE "employerId"=$1 AND ($2::uuid IS NULL OR "businessId"=$2)
             AND ($3::uuid IS NULL OR id=$3)
           ORDER BY "createdAt" DESC, id DESC"#,
        engine::INTERESTED_COUNT,
        eligible_requests()
    );
    let fetch = || {
        sqlx::query(&query)
            .bind(employer)
            .bind(business)
            .bind(request)
            .fetch_all(&state.db)
    };
    let rows = fetch().await?;
    let mut settled = false;
    for row in rows.iter().filter(|row| row.get::<bool, _>("due")) {
        engine::finalize_request(state, &row.get::<Uuid, _>("id").to_string()).await?;
        settled = true;
    }
    Ok(if settled { fetch().await? } else { rows })
}

async fn create_request(
    State(state): State<AppState>,
    user: AuthUser,
    Json(mut body): Json<Value>,
) -> AppResult<Json<Value>> {
    validate_new_request(&state, &mut body).await?;
    let business = resolve_business(&state, &user.user_id, &body).await?;
    let vacancies = body.get("vacancies").and_then(Value::as_i64).unwrap_or(1) as i32;
    let (fee, credit_applied, amount_due) =
        quote_match_fee(&state, &user.user_id, vacancies, candidate_package(&body)?).await?;
    validate_expected_package_fee(body["expectedPackageFee"].as_i64(), fee)?;
    if amount_due > 0 {
        return Ok(Json(
            json!({"needsPayment":true,"fee":fee,"creditApplied":credit_applied,"amountDue":amount_due}),
        ));
    }
    let mut meta = body;
    meta["businessId"] = json!(business);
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
    let row = employer_requests(&state, Uuid::parse_str(&user.user_id)?, None, Some(rid))
        .await?
        .pop()
        .ok_or_else(|| AppError::NotFound("Request not found".into()))?;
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
    let candidates = sqlx::query(&format!(
        include_str!("request_candidates.sql"),
        requests = eligible_requests(),
        types = crate::hiring::specialization_labels_sql("p"),
        shared = SHARED_PROFILE,
        same_employer = SAME_EMPLOYER,
    ))
    .bind(rid)
    .bind(row.get::<Uuid, _>("employerId"))
    .fetch_all(&state.db)
    .await?;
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
    // A response may arrive between reads. Keep the live preview in sync
    // with the cards, but never replace a settled count with a fresh one.
    let interested = if status == "COLLECTING" {
        candidates.len() as i32
    } else {
        row.get("interestedCount")
    };
    let mut result = request_json(&row, interested);
    result["allInvitationsSent"] =
        json!(row.get::<i32, _>("batchesSent") >= engine::BATCH_SIZES.len() as i32);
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
            let can_chat = r.get::<bool, _>("canChat");
            let unlocked = can_chat && flow::contact_unlocked(&progress);
            let requested = can_chat && flow::contact_requested(&progress);
            let can_request = can_chat
                && !unlocked
                && !requested
                && match decision.as_str() {
                    "SELECTED" => status == "COLLECTING",
                    "REJECTED" | "HIRED" => false,
                    _ => true,
                };
            let resume_id: Option<String> = r.get("resumeId");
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
            let mut candidate = json!({
                "interestId": r.get::<Uuid, _>("id").to_string(),
                "candidateId": r.get::<Uuid, _>("candidateId").to_string(),
                "name": r.get::<Option<String>, _>("name"),
                "phone": if unlocked { json!(r.get::<Option<String>, _>("phone")) } else { Value::Null },
                "phoneLocked": !unlocked,
                "emailLocked": !unlocked,
                "response": response,
                "decision": decision,
                "revision": r.get::<i32, _>("revision"),
                "pipelineStage": flow::pipeline_label(&response, &decision, &progress),
                "jobChatId": r.get::<Option<Uuid>, _>("jobChatId"),
                "canChat": can_chat,
                "chatStarted": r.get::<bool, _>("chatStarted"),
                "invited": progress.get("invited").and_then(Value::as_bool).unwrap_or(false),
                "contactRequested": requested,
                "canRequestContact": can_request,
                "contactShared": unlocked,
                "respondedAt": crate::common::pg::date_json(r, "respondedAt"),
                "skills": cand_skills,
                "drivingPreferences": r.get::<Vec<String>, _>("drivingPreferences"),
                "expectedSalary": r.get::<Option<rust_decimal::Decimal>, _>("expectedSalary"),
                "expectedSalaryPeriod": r.get::<Option<String>, _>("expectedSalaryPeriod"),
                "resumeName": if can_chat && resume_id.as_deref().is_some_and(|id|
                        progress["sharedResumeId"].as_str() == Some(id)) {
                    r.get::<Option<String>, _>("resumeName")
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
            });
            if let (Some(fields), Value::Object(profile)) =
                (candidate.as_object_mut(), r.get::<Value, _>("profile"))
            {
                fields.extend(profile);
            }
            if !unlocked {
                crate::hiring::redact_job(&mut candidate);
            }
            candidate
        })
        .collect();
    result["candidates"] = json!(mapped);
    Ok(Json(result))
}

async fn download_resume(
    State(state): State<AppState>,
    user: AuthUser,
    Path(interest): Path<Uuid>,
) -> AppResult<axum::response::Response> {
    let owner = Uuid::parse_str(&user.user_id)?;
    let file = sqlx::query(&format!(
        r#"SELECT resume.filename, resume.content
           FROM hiring_interests hi JOIN {} ON hr.id=hi."requestId"
           JOIN job_preferences p ON p.id=hi."preferenceId" AND p."userId"=hi."candidateId"
           JOIN seeker_resume_uploads resume ON resume.id::text=p."seekerDetails"->>'resumeId'
             AND resume."userId"=hi."candidateId"
           WHERE hi.id=$1 AND hr."employerId"=$2 AND {SHARED_PROFILE} AND {SAME_EMPLOYER}
             AND job_chat_sendable(hi.id) AND NOT job_chat_blocked(hr."employerId",hi."candidateId")
             AND hi.progress->>'sharedResumeId'=resume.id::text"#,
        eligible_requests()
    ))
    .bind(interest)
    .bind(owner)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Résumé not available".into()))?;
    let filename: String = file.try_get("filename")?;
    let mime = mime_guess::from_path(filename)
        .first_or_octet_stream()
        .to_string();
    Ok(crate::uploads::private_attachment(
        mime,
        file.try_get("content")?,
    ))
}

async fn update_request_preferences(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let schedules = terms::work_schedules(&body)?;
    let rid = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let (open, saved_place, applicable) =
        sqlx::query_as::<_, (bool, Option<String>, bool)>(&format!(
            r#"SELECT r.status='COLLECTING' AND r."deadlineAt">NOW()
              AND (SELECT COUNT(*) FROM hiring_interests hi
                   WHERE hi."requestId"=r.id AND hi.decision='HIRED') < r.vacancies, r."locationId",
                   COALESCE(p.is_work_mode_applicable, TRUE)
           FROM hiring_requests r JOIN {ELIGIBLE_EMPLOYERS} b
             ON b.id=r."businessId" AND b."ownerId"=r."employerId"
           LEFT JOIN hiring_positions p ON p.id=r."positionId"
           WHERE r.id=$1 AND r."employerId"=$2 AND NOT user_access_blocked($2,'hire_service')
           FOR UPDATE OF r FOR SHARE OF b"#
        ))
        .bind(rid)
        .bind(uid)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| AppError::NotFound("Hiring request not found".into()))?;
    if !open {
        return Err(AppError::Conflict(
            "Only an open request can change work arrangements or schedules".into(),
        ));
    }
    let modes = terms::work_modes(&body, applicable)?;
    let needs_place =
        modes.iter().any(|mode| mode != "REMOTE") || (!applicable && !body["locationId"].is_null());
    let hidden_modes =
        !applicable && (body.get("workMode").is_some() || body.get("workModes").is_some());
    if (schedules.is_empty() && modes.is_empty() && !needs_place && !hidden_modes)
        || !body.as_object().is_some_and(|fields| {
            fields.iter().all(|(key, value)| match key.as_str() {
                "workSchedules" | "workSchedule" | "workModes" | "workMode" => true,
                "locationId" | "location" | "addressText" => {
                    value.is_null()
                        || (needs_place && value.as_str().is_some_and(|v| v.chars().count() <= 300))
                }
                _ => false,
            })
        })
    {
        return Err(AppError::BadRequest(
            "Submit the work arrangements or schedules to change".into(),
        ));
    }
    if hidden_modes && schedules.is_empty() && !needs_place {
        tx.commit().await?;
        return get_request(State(state), user, Path(id)).await;
    }
    let mut place_id = None;
    let mut place_label = None;
    let mut address = None;
    if needs_place {
        let supplied = text_field(&body, "locationId");
        let chosen = if supplied.is_empty() {
            saved_place.as_deref().unwrap_or_default()
        } else {
            &supplied
        };
        let name = sqlx::query_scalar::<_, String>(
            r#"SELECT name FROM hiring_locations WHERE id=$1 AND "isActive" FOR SHARE"#,
        )
        .bind(chosen)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| AppError::BadRequest("Choose an active work location".into()))?;
        if !supplied.is_empty() {
            let label = text_field(&body, "location");
            let text = text_field(&body, "addressText");
            let label = if label.is_empty() { name } else { label };
            address = Some(if text.is_empty() { label.clone() } else { text });
            place_id = Some(supplied);
            place_label = Some(label);
        }
    }
    // Preserve unrelated terms, the last mapped place, paid entitlements and batch counters.
    let updated = sqlx::query(
        r#"UPDATE hiring_requests SET
           "hiringTerms"=CASE WHEN $2::jsonb IS NULL THEN "hiringTerms"
                              ELSE COALESCE("hiringTerms",'{}'::jsonb) || $2 END,
           "workModes"=COALESCE($3::text[], "workModes"),
           "workMode"=COALESCE(($3::text[])[1], "workMode"),
           "locationId"=COALESCE($4::text, "locationId"),
           "locationMatchStatus"=CASE WHEN $4 IS NULL THEN "locationMatchStatus" ELSE 'MAPPED' END,
           location=COALESCE($5, location), "addressText"=COALESCE($6, "addressText"),
           "updatedAt"=statement_timestamp() WHERE id=$1 AND status='COLLECTING'
             AND LEAST("deadlineAt","createdAt"+INTERVAL '24 hours')>statement_timestamp()"#,
    )
    .bind(rid)
    .bind(
        schedules
            .first()
            .map(|first| json!({"workSchedule": first, "workSchedules":schedules})),
    )
    .bind((!modes.is_empty()).then_some(&modes))
    .bind(place_id)
    .bind(place_label)
    .bind(address)
    .execute(&mut *tx)
    .await?;
    if updated.rows_affected() == 0 {
        return Err(AppError::Conflict("Collection has ended".into()));
    }
    tx.commit().await?;
    live_offers::refresh_candidates(state.clone(), rid, false);
    get_request(State(state), user, Path(id)).await
}

async fn close_request(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let rid = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    engine::close_request(&state, rid, uid).await?;
    live_offers::refresh_candidates(state.clone(), rid, true);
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
    if body.decision == "HIRED" {
        return Err(AppError::Conflict("Hiring completes after the candidate accepts an offer and both participants confirm joining".into()));
    }
    if !matches!(
        body.decision.as_str(),
        "SHORTLISTED" | "SELECTED" | "REJECTED"
    ) {
        return Err(AppError::BadRequest(
            "Decision must be SHORTLISTED, SELECTED or REJECTED".into(),
        ));
    }
    let employer = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    // Take the same row lock as progress actions. Replaying a shortlist must
    // not reset a later interview stage or generate a second notification.
    let interest = sqlx::query(&format!(r#"SELECT hi."candidateId", hi."requestId",
        (SELECT "businessId" FROM hiring_requests WHERE id=hi."requestId") AS company,
        hi.decision::text AS decision,
        job_application_expiry(COALESCE(hi."respondedAt",hi."notifiedAt",hi."createdAt"))>NOW() AS retained
        FROM hiring_interests hi
        WHERE hi.id = $2 AND {SHARED_PROFILE} AND EXISTS (
            SELECT 1 FROM {} WHERE hr.id = hi."requestId" AND hr."employerId" = $3
            AND {SAME_EMPLOYER}
            AND hr.status::text IN ('COLLECTING', 'DELIVERED') FOR SHARE
        )
        AND (hi.decision::text = $1
             OR hi.decision='PENDING' AND $1 IN ('SHORTLISTED','REJECTED')
             OR hi.decision='SHORTLISTED' AND $1 IN ('SELECTED','REJECTED'))
        FOR UPDATE OF hi"#, eligible_requests()))
        .bind(&body.decision)
        .bind(iid)
        .bind(employer)
        .fetch_optional(&mut *tx)
        .await?;
    let interest = interest.ok_or_else(|| {
        AppError::BadRequest("Candidate is unavailable or this decision is not allowed".into())
    })?;
    if interest.get::<&str, _>("decision") == body.decision {
        tx.commit().await?;
        return Ok(Json(json!({ "status": body.decision })));
    }
    let candidate: Uuid = interest.get("candidateId");
    let request: Uuid = interest.get("requestId");
    let changed_at = sqlx::query_scalar(
        r#"UPDATE hiring_interests SET decision=$1::hiring_interests_decision_enum,
            "updatedAt"=statement_timestamp(), revision=revision+1,
            progress=COALESCE(progress,'{}'::jsonb) || jsonb_build_object('stage',
                CASE WHEN $1='REJECTED' THEN 'NOT_SELECTED' ELSE $1::text END)
            WHERE id=$2 RETURNING "updatedAt""#,
    )
    .bind(&body.decision)
    .bind(iid)
    .fetch_one(&mut *tx)
    .await?;
    crate::hiring::record_offer_action(
        &mut tx,
        candidate,
        interest.get("company"),
        &body.decision,
        changed_at,
        false,
    )
    .await?;
    if interest.get::<bool, _>("retained") {
        crate::hiring::notify_status(
            &mut tx,
            crate::hiring::ApplicationSource::Match(request),
            candidate,
            iid,
            &body.decision,
        )
        .await?;
    }
    tx.commit().await?;
    crate::hiring::refresh_applications(&state, candidate);
    engine::refresh_employer(state.clone(), employer, request);
    Ok(Json(json!({ "status": body.decision })))
}

fn pref_json(row: &sqlx::postgres::PgRow) -> Value {
    let applicable = row.get::<bool, _>("isWorkModeApplicable");
    let mut details = row.get::<Option<Value>, _>("seekerDetails");
    if let Some(details) = &mut details {
        profiles::expand_work_choices(details, applicable);
    }
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "jobType": row.get::<String, _>("jobType"),
        "skills": crate::common::pg::string_list(row, "skills"),
        "preferredLocation": row.get::<Option<String>, _>("preferredLocation")
            .filter(|place| applicable || !place.eq_ignore_ascii_case("remote")),
        "expectedSalary": row.try_get::<rust_decimal::Decimal, _>("expectedSalary").ok(),
        "salaryNegotiable": row.get::<bool, _>("salaryNegotiable"),
        "expectedSalaryPeriod": row.try_get::<String, _>("expectedSalaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
        "employmentType": row.get::<Option<String>, _>("employmentType"),
        "experienceYears": row.get::<i32, _>("experienceYears"),
        "noticePeriod": row.get::<String, _>("noticePeriod"),
        "sectorId": row.try_get::<Option<String>, _>("sectorId").ok().flatten(),
        "positionId": row.try_get::<Option<String>, _>("positionId").ok().flatten(),
        "specializationIds": crate::common::pg::string_list(row, "specializationIds"),
        "drivingPreferences": row.get::<Vec<String>, _>("drivingPreferences"),
        "skillIds": crate::common::pg::string_list(row, "skillIds"),
        "qualificationId": row.try_get::<Option<String>, _>("qualificationId").ok().flatten(),
        "locationId": row.try_get::<Option<String>, _>("locationId").ok().flatten(),
        "addressText": row.try_get::<Option<String>, _>("addressText").ok().flatten(),
        "locationMatchStatus": row.try_get::<String, _>("locationMatchStatus").unwrap_or_else(|_| "UNRESOLVED".into()),
        "languageIds": crate::common::pg::string_list(row, "languageIds"),
        "seekerDetails": details,
        "isWorkModeApplicable": applicable,
        "isActive": row.get::<bool, _>("isActive"),
        "matchingPaused": row.try_get::<bool, _>("matchingPaused").unwrap_or(false),
        "requiresCareerPlan": row.get::<bool, _>("requiresCareerPlan"),
        "isPaid": row.get::<bool, _>("isPaid"),
        "paidUntil": row.try_get::<Option<chrono::DateTime<chrono::Utc>>, _>("paidUntil").ok().flatten(),
        "createdAt": crate::common::pg::date_json(row, "createdAt"),
    })
}

fn request_json(row: &sqlx::postgres::PgRow, interested: i32) -> Value {
    let status = row.get::<String, _>("status");
    let reserved = row.get::<rust_decimal::Decimal, _>("feeAmount");
    let returned = row.get::<rust_decimal::Decimal, _>("noResponseCredit");
    let completed = row.get::<Option<chrono::DateTime<chrono::Utc>>, _>("deliveredAt");
    let settled = status == "DELIVERED" || (status == "CLOSED" && completed.is_some());
    let refundable = if status == "COLLECTING" {
        engine::refundable_coins(reserved, row.get("candidatePackage"), interested, true)
    } else {
        rust_decimal::Decimal::ZERO
    };
    let applicable: bool = row.get("isWorkModeApplicable");
    let modes: Vec<String> = if applicable {
        row.get("workModes")
    } else {
        Vec::new()
    };
    let mut result = json!({
        "businessId":row.get::<Option<Uuid>,_>("businessId"),
        "businessName":row.get::<String,_>("businessName"),
        "interestedCount":interested,
        "id": row.get::<Uuid, _>("id").to_string(),
        "jobType": row.get::<String, _>("jobType"),
        "description": row.try_get::<Option<String>, _>("description").ok().flatten(),
        "status": status,
        "feeAmount": reserved,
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
        "drivingPreferences": row.get::<Vec<String>, _>("drivingPreferences"),
        "skillIds": crate::common::pg::string_list(row, "skillIds"),
        "qualificationId": row.try_get::<Option<String>, _>("qualificationId").ok().flatten(),
        "qualificationRequired": row.try_get::<bool, _>("qualificationRequired").unwrap_or(false),
        "minimumMarksBps": row.get::<Option<i32>, _>("minimumMarksBps"),
        "hiringTerms": row.get::<Option<Value>, _>("hiringTerms").map(terms::for_display),
        "candidatePackage": row.get::<Option<i32>, _>("candidatePackage"),
        "qualificationCourseStatus": row.get::<Option<String>, _>("qualificationCourseStatus"),
        "salaryPeriod": row.try_get::<String, _>("salaryPeriod").unwrap_or_else(|_| "MONTHLY".into()),
        "locationId": row.try_get::<Option<String>, _>("locationId").ok().flatten(),
        "addressText": row.try_get::<Option<String>, _>("addressText").ok().flatten(),
        "locationMatchStatus": row.try_get::<String, _>("locationMatchStatus").unwrap_or_else(|_| "UNRESOLVED".into()),
        "languageIds": crate::common::pg::string_list(row, "languageIds"),
        "isWorkModeApplicable": applicable,
        "workMode": modes.first(),
        "workModes": modes,
        "targetInterested": row.get::<i32, _>("targetInterested"),
        "creditApplied": row.get::<rust_decimal::Decimal, _>("creditApplied").to_f64(),
        "hiringCoinsReturned": returned.to_f64(),
        "createdAt": crate::common::pg::date_json(row, "createdAt"),
    });
    result["collectionStatus"] = json!(if settled { "COINS_RETURNED" } else { &status });
    result["completedAt"] = json!(completed);
    result["serverNow"] = crate::common::pg::date_json(row, "serverNow");
    result["hiringCoinsReserved"] = json!(reserved.to_f64());
    result["hiringCoinsRefundable"] = json!(refundable.to_f64());
    result["hiringCoinsUsed"] = json!(if settled {
        (reserved - returned).to_f64()
    } else if status == "COLLECTING" {
        (reserved - refundable).to_f64()
    } else {
        None
    });
    result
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
#[serde(rename_all = "camelCase")]
struct RequestFilter {
    business_id: Option<Uuid>,
}

pub async fn validate_seeker_checkout(
    state: &AppState,
    meta: &Value,
    uid: Uuid,
) -> AppResult<PositionSettings> {
    let settings = validate_profile_catalogue(state, meta).await?;
    let input = profiles::Preference::parse(meta, settings.is_work_mode_applicable)?;
    if input.seeker_details.is_some() {
        let mut conn = state.db.acquire().await?;
        input.validate_account(&mut conn, uid).await?;
        profiles::validate_locations(&mut conn, &input, None).await?;
        profiles::validate_resume(&mut conn, uid, &input).await?;
    }
    Ok(settings)
}

pub async fn resolve_business(state: &AppState, owner: &str, meta: &Value) -> AppResult<Uuid> {
    let mut conn = state.db.acquire().await?;
    lock_hiring_business(&mut conn, Uuid::parse_str(owner)?, meta).await
}

/// Writers must hold this shared lock through the insert so a transfer sees the new record.
pub(crate) async fn lock_hiring_business(
    db: &mut sqlx::PgConnection,
    owner: Uuid,
    meta: &Value,
) -> AppResult<Uuid> {
    let chosen = match &meta["businessId"] {
        Value::String(id) => Some(Uuid::parse_str(id)?),
        Value::Null => None,
        _ => return Err(AppError::BadRequest("Invalid hiring business".into())),
    };
    let ids = sqlx::query_scalar::<_, Uuid>(&format!(
        r#"SELECT id FROM {ELIGIBLE_EMPLOYERS} b WHERE "ownerId"=$1
        AND ($2::uuid IS NULL OR id=$2) ORDER BY "createdAt", id LIMIT 2 FOR SHARE"#
    ))
    .bind(owner)
    .bind(chosen)
    .fetch_all(db)
    .await?;
    if ids.len() != 1 {
        return Err(AppError::BadRequest(
            "Select your verified direct employer business for this request".into(),
        ));
    }
    Ok(ids[0])
}

async fn assert_verified_hiring_business(state: &AppState, employer_id: &str) -> AppResult<()> {
    let uid = Uuid::parse_str(employer_id)?;
    let eligible: bool = sqlx::query_scalar(&format!(
        r#"SELECT EXISTS(SELECT FROM {ELIGIBLE_EMPLOYERS} b WHERE "ownerId" = $1)"#
    ))
    .bind(uid)
    .fetch_one(&state.db)
    .await?;
    if !eligible {
        return Err(AppError::BadRequest(
            "A verified direct employer business is required to use Smart Hiring.".into(),
        ));
    }
    Ok(())
}

const HIRING_PACKAGES: [(i32, &str); 3] = [
    (5, "hiring_package_5_coins"),
    (10, "hiring_package_10_coins"),
    (15, "hiring_package_15_coins"),
];

pub(crate) fn candidate_package(meta: &Value) -> AppResult<Option<i32>> {
    match meta
        .get("candidatePackage")
        .filter(|value| !value.is_null())
    {
        None => Ok(None),
        Some(value) => {
            let count = value
                .as_i64()
                .filter(|count| matches!(*count, 5 | 10 | 15))
                .ok_or_else(|| {
                    AppError::BadRequest("Choose a candidate package of 5, 10 or 15".into())
                })?;
            if meta["packageTermsAccepted"].as_bool() != Some(true) {
                return Err(AppError::BadRequest(
                    "Accept the hiring coin credit terms".into(),
                ));
            }
            Ok(Some(count as i32))
        }
    }
}

pub(crate) fn validate_expected_package_fee(expected: Option<i64>, fee: i32) -> AppResult<()> {
    if expected.is_some_and(|value| value != i64::from(fee)) {
        return Err(AppError::Conflict("HIRING_PACKAGE_PRICE_CHANGED".into()));
    }
    Ok(())
}

async fn request_fee(state: &AppState, vacancies: i32, package: Option<i32>) -> AppResult<i32> {
    let Some(count) = package else {
        return fee_for_vacancies(vacancies);
    };
    let setting = HIRING_PACKAGES
        .into_iter()
        .find_map(|(size, setting)| (size == count).then_some(setting))
        .ok_or_else(|| AppError::BadRequest("Invalid candidate package".into()))?;
    crate::master_admin::plan_value(&state.db, setting).await
}

pub async fn quote_match_fee(
    state: &AppState,
    employer_id: &str,
    vacancies: i32,
    package: Option<i32>,
) -> AppResult<(i32, i32, i32)> {
    assert_verified_hiring_business(state, employer_id).await?;
    let fee = request_fee(state, vacancies, package).await?;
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

fn valid_intern_course_status(status: Option<&str>) -> bool {
    matches!(status, Some("PURSUING" | "FINAL_YEAR" | "COMPLETED"))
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
        return Err(AppError::BadRequest(
            "Enter minimum marks from 0 to 100% with up to two decimal places".into(),
        ));
    }
    match (employment_type, course_status) {
        (Some("INTERN"), status) if valid_intern_course_status(status) => Ok(()),
        (Some("INTERN"), _) => Err(AppError::BadRequest(
            "Choose the intern's course status".into(),
        )),
        (_, None) => Ok(()),
        _ => Err(AppError::BadRequest(
            "Course status applies to internship requests".into(),
        )),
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

/// Both immediate and paid requests use the same server-validated snapshot.
/// Hidden inputs may still be sent by older clients or an open form.
pub async fn validate_new_request(state: &AppState, meta: &mut Value) -> AppResult<()> {
    validate_request(meta, true)?;
    let settings = validate_catalogue_ids(state, meta, true).await?;
    meta["drivingPreferences"] = json!(settings.driving_preferences);
    meta["isWorkModeApplicable"] = json!(settings.is_work_mode_applicable);
    if !settings.is_work_mode_applicable {
        if let Some(fields) = meta.as_object_mut() {
            fields.remove("workMode");
            fields.remove("workModes");
        }
    }
    Ok(())
}

fn validate_request(meta: &Value, require_marks: bool) -> AppResult<MarksRequirement> {
    profiles::Preference::parse(
        &json!({
            "jobType": meta.get("jobType"), "skills": meta.get("skills").cloned().unwrap_or(json!([])),
            "expectedSalary": meta.get("salaryMax").or_else(||meta.get("salaryOffered")).cloned().unwrap_or(json!(0)),
            "employmentType": meta.get("employmentType"),
            "experienceYears": meta.get("experienceMinYears").cloned().unwrap_or(json!(0))
        }),
        true,
    )?;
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
    let unpaid = hiring_terms
        .as_ref()
        .is_some_and(terms::HiringTerms::unpaid);
    let is_intern = employment.as_deref() == Some("INTERN");
    if (unpaid
        && (min != 0.0
            || max != 0.0
            || meta["salaryOffered"].as_f64().unwrap_or_default() != 0.0
            || meta["salaryNegotiable"].as_bool() == Some(true)))
        || (!unpaid && (min < 0.0 || max <= 0.0 || min > max))
        || (hiring_terms.is_some()
            && is_intern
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
        return Err(AppError::BadRequest(
            "Candidate packages support at most 20 vacancies".into(),
        ));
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

pub struct PositionSettings {
    pub driving_preferences: Vec<String>,
    pub is_work_mode_applicable: bool,
}

/// Existing profiles and paid fulfillments can reference a retired position.
/// Free-text legacy roles retain the original work-mode behavior.
pub async fn position_work_mode_applicable(state: &AppState, meta: &Value) -> AppResult<bool> {
    let position = text_field(meta, "positionId");
    if position.is_empty() {
        return Ok(true);
    }
    Ok(sqlx::query_scalar::<_, bool>(
        "SELECT is_work_mode_applicable FROM hiring_positions WHERE id = $1",
    )
    .bind(position)
    .fetch_optional(&state.db)
    .await?
    .unwrap_or(true))
}

/// Candidate profiles only check the ids they actually send, including an explicit clear.
pub async fn validate_profile_catalogue(
    state: &AppState,
    meta: &Value,
) -> AppResult<PositionSettings> {
    validate_catalogue_ids(state, meta, false).await
}

/// Paid renewal: catalogue rows may have been deactivated since the profile was saved.
pub async fn validate_renewal_profile_catalogue(
    state: &AppState,
    meta: &Value,
    preference_id: Uuid,
    user_id: Uuid,
) -> AppResult<bool> {
    let row = sqlx::query(&format!(
        r#"SELECT {JOB_PREFERENCE_COLS} FROM job_preferences WHERE id = $1 AND "userId" = $2 AND "isActive" = true"#
    ))
    .bind(preference_id)
    .bind(user_id)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::BadRequest("Profile to renew was not found".into()))?;
    let previous = pref_json(&row);
    let applicable = if preference_position(meta) == preference_position(&previous) {
        row.get("isWorkModeApplicable")
    } else {
        position_work_mode_applicable(state, meta).await?
    };
    profiles::Preference::parse(meta, applicable)?;
    validate_merged_catalogue(state, meta, &previous).await?;
    Ok(applicable)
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

/// Validate the entire hierarchy in a single database snapshot. Old preferences
/// may keep deactivated selections. Newly selected skills still need an active
/// link through at least one of the currently selected positions.
async fn validate_position_mapping(
    state: &AppState,
    merged: &Value,
    previous: &Value,
    positions: &[String],
    prev_positions: &[String],
) -> AppResult<(bool, bool)> {
    for key in ["sectorId", "positionId"] {
        if merged
            .get(key)
            .is_some_and(|id| !id.is_null() && !id.is_string())
        {
            return Err(AppError::BadRequest(format!("Invalid {key}")));
        }
    }
    for key in ["positionIds", "specializationIds", "skillIds"] {
        match merged.get(key) {
            None | Some(Value::Null | Value::String(_)) => {}
            Some(Value::Array(ids)) if ids.iter().all(Value::is_string) => {}
            _ => return Err(AppError::BadRequest(format!("Invalid {key}"))),
        }
    }
    let sector = text_field(merged, "sectorId");
    let same_sector = sector == text_field(previous, "sectorId");
    let unchanged = same_sector && same_ids(positions, prev_positions);
    let mut specs = id_values(merged.get("specializationIds"));
    let mut skills = id_values(merged.get("skillIds"));
    if positions.is_empty() && (!specs.is_empty() || !skills.is_empty()) {
        return Err(AppError::BadRequest(
            "Choose a position before saving specializations or skills".into(),
        ));
    }
    if unchanged {
        let old_specs = id_values(previous.get("specializationIds"));
        let old_skills = id_values(previous.get("skillIds"));
        specs.retain(|id| !old_specs.contains(id));
        skills.retain(|id| !old_skills.contains(id));
        if specs.is_empty() && skills.is_empty() {
            // Unchanged selections are validated separately for retained profiles.
            return Ok((false, true));
        }
    }
    // A position-only legacy submission may refer to a role that predates
    // sector mapping, but not to a role whose sectors have all been disabled.
    let (roles_ok, specs_ok, skills_ok, driving_enabled, work_mode_applicable): (bool, bool, bool, bool, bool) = sqlx::query_as(
        r#"WITH active_roles AS (
             SELECT p.id, p."drivingPreferencesEnabled", p.is_work_mode_applicable FROM hiring_positions p
             WHERE p.id = ANY($2::text[]) AND p."isActive" AND (
               EXISTS (SELECT 1 FROM hiring_sector_positions sp
                       JOIN hiring_sectors s ON s.id = sp."sectorId" AND s."isActive"
                       WHERE sp."positionId" = p.id AND ($1::text = '' OR s.id = $1))
               OR ($1 = '' AND NOT EXISTS (
                     SELECT 1 FROM hiring_sector_positions sp WHERE sp."positionId" = p.id))
             )
           )
           SELECT ($1 = '' OR EXISTS (SELECT 1 FROM hiring_sectors WHERE id = $1 AND "isActive"))
             AND NOT EXISTS (SELECT 1 FROM unnest($2::text[]) candidate(id)
                             WHERE NOT (id = ANY($3::text[]))
                               AND NOT EXISTS (SELECT 1 FROM active_roles r WHERE r.id = candidate.id)),
             (SELECT COUNT(*) FROM hiring_specializations s
              JOIN active_roles r ON r.id = s."positionId"
              WHERE s."isActive" AND s.id = ANY($4::text[])) = cardinality($4::text[]),
             (SELECT COUNT(DISTINCT ps."skillId") FROM hiring_position_skills ps
              JOIN active_roles r ON r.id = ps."positionId"
              JOIN hiring_skills s ON s.id = ps."skillId"
              WHERE ps."isActive" AND s."isActive" AND ps."skillId" = ANY($5::text[]))
              = cardinality($5::text[]),
             EXISTS(SELECT 1 FROM active_roles WHERE "drivingPreferencesEnabled"),
             NOT EXISTS(SELECT 1 FROM active_roles WHERE NOT is_work_mode_applicable)"#,
    )
    .bind(&sector)
    .bind(positions)
    .bind(if same_sector { prev_positions } else { &[] })
    .bind(&specs)
    .bind(&skills)
    .fetch_one(&state.db)
    .await?;
    if !roles_ok {
        let message = if positions.is_empty() {
            "That sector is not active"
        } else if sector.is_empty() {
            "That position is not active"
        } else {
            "That position is not an active choice in the selected sector"
        };
        return Err(AppError::BadRequest(message.into()));
    }
    if !specs_ok {
        return Err(AppError::BadRequest(
            "A specialization does not belong to the selected position".into(),
        ));
    }
    if !skills_ok {
        return Err(AppError::BadRequest(
            "A skill is not on the selected position".into(),
        ));
    }
    Ok((driving_enabled, work_mode_applicable))
}

/// The jobs board and estimates can also use legacy free-text descriptions.
/// Only structured roles can require driving preferences.
pub(crate) async fn validate_job_mapping(
    state: &AppState,
    meta: &Value,
) -> AppResult<PositionSettings> {
    let (driving_enabled, is_work_mode_applicable) =
        validate_position_mapping(state, meta, &Value::Null, &preference_position(meta), &[])
            .await?;
    Ok(PositionSettings {
        driving_preferences: driving_preferences(driving_enabled, meta)?,
        is_work_mode_applicable,
    })
}

fn driving_preferences(enabled: bool, meta: &Value) -> AppResult<Vec<String>> {
    if !enabled {
        return Ok(Vec::new());
    }
    let invalid = || AppError::BadRequest("Choose Local, Long Distance or both".into());
    let choices = meta["drivingPreferences"].as_array().ok_or_else(invalid)?;
    if choices.is_empty() || choices.len() > 2 {
        return Err(invalid());
    }
    let selected: Vec<_> = ["local", "long_distance"]
        .into_iter()
        .filter(|&key| choices.iter().any(|choice| choice == key))
        .map(str::to_owned)
        .collect();
    if selected.len() != choices.len() {
        return Err(invalid());
    }
    Ok(selected)
}

async fn validate_position_set(
    state: &AppState,
    merged: &Value,
    previous: &Value,
    positions: &[String],
    prev_positions: &[String],
) -> AppResult<()> {
    validate_position_mapping(state, merged, previous, positions, prev_positions).await?;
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
            return Err(AppError::BadRequest(
                "That qualification is not active".into(),
            ));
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
            return Err(AppError::BadRequest(
                "That work location is not active".into(),
            ));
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

async fn validate_catalogue_ids(
    state: &AppState,
    meta: &Value,
    required: bool,
) -> AppResult<PositionSettings> {
    let settings = validate_job_mapping(state, meta).await?;
    validate_catalogue_fields(state, meta, required, &settings).await?;
    Ok(settings)
}

pub(crate) async fn validate_catalogue_fields(
    state: &AppState,
    meta: &Value,
    required: bool,
    settings: &PositionSettings,
) -> AppResult<()> {
    let sector_id = text_field(meta, "sectorId");
    let position_id = text_field(meta, "positionId");
    let location_id = text_field(meta, "locationId");
    let needs_place =
        required && terms::request_modes(meta, settings.is_work_mode_applicable)? != ["REMOTE"];
    if required
        && (position_id.is_empty()
            || sector_id.is_empty()
            || (needs_place && location_id.is_empty()))
    {
        return Err(AppError::BadRequest(
            "Choose a sector, position and work location from the catalogue".into(),
        ));
    }
    let qualification_id = text_field(meta, "qualificationId");
    if required && qualification_id == "below-class-10" {
        return Err(AppError::BadRequest(
            "Choose a qualification with marks".into(),
        ));
    }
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
    } else if needs_place {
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
            .filter_map(|v| {
                v.as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
            })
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
    meta.get(key)
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string()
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
    // Both entry points stored the validated selections before checkout.
    // Rechecking the master here could strand a captured payment.
    let driving_preferences = id_values(meta.get("drivingPreferences"));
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
    let business = if let Some(payment_id) = payment_order_id {
        // A captured checkout must stay tied to the organisation that ordered
        // it. Never substitute a different company owned by the same user.
        let (credit_released, order_amount, company): (bool, rust_decimal::Decimal, Option<Uuid>) =
            sqlx::query_as(&format!(
                r#"SELECT "creditReleasedAt" IS NOT NULL, amount,
                 (SELECT b.id FROM {ELIGIBLE_EMPLOYERS} b WHERE b."ownerId"=p."userId"
                   AND b.id::text=p.meta->>'businessId' FOR SHARE)
               FROM payment_orders p WHERE id=$1 AND "userId"=$2 AND purpose='HIRING_MATCH_FEE'"#
            ))
            .bind(payment_id)
            .bind(employer)
            .fetch_one(&mut *tx)
            .await?;
        if credit_released {
            return Err(AppError::Conflict("HIRING_CHECKOUT_EXPIRED".into()));
        }
        if order_amount != fee_dec - credit_dec || order_amount <= rust_decimal::Decimal::ZERO {
            return Err(AppError::Conflict(
                "Hiring checkout amount does not match the saved quote".into(),
            ));
        }
        let Some(company) = company else {
            // Reuse checkout expiry so payment recovery can queue a refund.
            sqlx::query(
                r#"UPDATE payment_orders SET "creditReleasedAt"=NOW(),"updatedAt"=NOW()
                  WHERE id=$1 AND status='CREATED' AND "creditReleasedAt" IS NULL"#,
            )
            .bind(payment_id)
            .execute(&mut *tx)
            .await?;
            tx.commit().await?;
            return Err(AppError::Conflict("HIRING_CHECKOUT_EXPIRED".into()));
        };
        company
    } else {
        let business = lock_hiring_business(&mut tx, employer, meta).await?;
        crate::plans::check_hiring_limit(&mut tx, employer, business, basic).await?;
        business
    };
    let other_reserved = reserved_hiring_credit(&mut *tx, employer, payment_order_id).await?;
    // Fee and credit split were calculated by the server at checkout. Paid
    // orders must still fulfill when a package setting changes afterward.
    if fee <= 0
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

    let sector_id = meta
        .get("sectorId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .map(str::to_owned);
    let position_id = meta
        .get("positionId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .map(str::to_owned);
    let specialization_ids = id_list(meta.get("specializationIds"));
    let skill_ids = id_list(meta.get("skillIds"));
    let qualification_id = meta
        .get("qualificationId")
        .and_then(|v| v.as_str())
        .map(str::to_owned);
    let qualification_required = qualification.minimum_marks_bps.is_some()
        || meta["qualificationRequired"].as_bool().unwrap_or(false);
    let salary_period = meta
        .get("salaryPeriod")
        .and_then(|v| v.as_str())
        .unwrap_or("MONTHLY");
    let location_id = meta
        .get("locationId")
        .and_then(|v| v.as_str())
        .map(str::to_owned);
    let address_text = meta
        .get("addressText")
        .and_then(|v| v.as_str())
        .map(str::to_owned);
    let location_status = if location_id.is_some() {
        "MAPPED"
    } else {
        "UNRESOLVED"
    };
    // Legacy orders predate the flag. New orders always overwrite it at checkout.
    let work_modes =
        terms::request_modes(meta, meta["isWorkModeApplicable"].as_bool().unwrap_or(true))?;
    let language_ids = id_list(meta.get("languageIds"));
    let request_id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO hiring_requests (
            id, "employerId", "jobType", skills, location, "salaryOffered", "salaryMin", "salaryMax",
            "salaryNegotiable", "employmentType", "experienceMinYears", vacancies, "targetInterested",
            "feeAmount", "creditApplied", "paymentOrderId", "razorpayPaymentId", status, "deadlineAt", "businessId", description,
            "sectorId", "positionId", "specializationIds", "skillIds", "qualificationId", "qualificationRequired",
            "salaryPeriod", "locationId", "addressText", "locationMatchStatus", "workMode", "languageIds",
            "minimumMarksBps", "qualificationCourseStatus", "hiringTerms", "candidatePackage", "drivingPreferences", "workModes", "createdAt"
        ) VALUES (
            $1, $2, $3, $4, $5, $6, $7, $8, $9, $10::hiring_requests_employmenttype_enum, $11, $12, $13, $14, $15, $16, $17, 'COLLECTING',
            statement_timestamp() + INTERVAL '24 hours', $18, $19,
            $20, $21, $22, $23, $24, $25, $26, $27, $28, $29, $30, $31, $32, $33, $34, $35, $36, $37, statement_timestamp()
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
    .bind(work_modes.first().map(String::as_str).unwrap_or("ONSITE"))
    .bind(language_ids)
    .bind(qualification.minimum_marks_bps)
    .bind(qualification.qualification_course_status)
    .bind(qualification.hiring_terms.map(sqlx::types::Json))
    .bind(qualification.candidate_package)
    .bind(driving_preferences)
    .bind((!work_modes.is_empty()).then_some(&work_modes))
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    engine::schedule_hiring_engine(state.clone(), request_id.to_string());
    engine::refresh_employer(state.clone(), employer, request_id);
    Ok(request_id)
}

pub async fn create_preference_from_payment(
    state: &AppState,
    user_id: &str,
    meta: &Value,
    payment_id: Uuid,
) -> AppResult<()> {
    profiles::create(state, user_id, meta, true, Some(payment_id)).await?;
    Ok(())
}

#[cfg(test)]
mod marks_requirement_tests {
    use super::validate_marks_requirement;

    #[test]
    fn hiring_requests_require_a_valid_course_status_only_for_internships() {
        let criteria = |employment, status| {
            validate_marks_requirement(Some("diploma"), Some(employment), Some(7000), status, true)
        };
        for status in ["PURSUING", "FINAL_YEAR", "COMPLETED"] {
            assert!(criteria("INTERN", Some(status)).is_ok());
            assert!(criteria("FT", Some(status)).is_err());
        }
        assert!(criteria("INTERN", Some("UNKNOWN")).is_err());
        assert!(criteria("INTERN", None).is_err());
        assert!(criteria("FT", None).is_ok());
    }
}

#[cfg(test)]
mod driving_preference_tests {
    use super::*;

    #[test]
    fn configured_positions_allow_either_or_both_choices() {
        for choices in [
            json!(["local"]),
            json!(["long_distance"]),
            json!(["local", "long_distance"]),
        ] {
            let input = json!({"drivingPreferences": choices});
            assert_eq!(json!(driving_preferences(true, &input).unwrap()), choices);
        }
        let reversed = json!({"drivingPreferences": ["long_distance", "local"]});
        assert_eq!(
            driving_preferences(true, &reversed).unwrap(),
            ["local", "long_distance"]
        );
    }

    #[test]
    fn configured_positions_reject_missing_invalid_or_repeated_choices() {
        assert!(driving_preferences(true, &json!({})).is_err());
        for choices in [
            json!([]),
            json!("local"),
            json!([false]),
            json!(["local", "unknown"]),
            json!(["local", "local"]),
        ] {
            assert!(driving_preferences(true, &json!({"drivingPreferences": choices})).is_err());
        }
    }

    #[test]
    fn stale_choices_and_client_flags_cannot_enable_a_position() {
        let input = json!({"drivingPreferencesEnabled": true, "drivingPreferences": ["local"]});
        assert!(driving_preferences(false, &input).unwrap().is_empty());
    }
}
