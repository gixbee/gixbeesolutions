//! Delegated hiring never reuses an owner response containing applicant contacts,
//! payment details, chat, or private documents.
use super::operators::{require_access, Permission};
use super::{
    get, json, patch, AppError, AppResult, AppState, AuthUser, Deserialize, Json, Path, Query,
    Router, Row, State, Uuid, Value,
};
use crate::common::pg::string_list;

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/{id}/operator-hiring", get(openings))
        .route("/{id}/operator-hiring/{kind}/{opening}", get(applicants))
        .route(
            "/{id}/operator-hiring/shortlist/{interest}",
            patch(shortlist),
        )
}

#[derive(Deserialize)]
struct Page {
    #[serde(default)]
    offset: u32,
}

const PAGE_SIZE: usize = 25;

fn page(mut items: Vec<Value>) -> Json<Value> {
    let more = items.len() > PAGE_SIZE;
    items.truncate(PAGE_SIZE);
    Json(json!({"items": items, "hasMore": more}))
}

async fn openings(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Query(query): Query<Page>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    require_access(&mut *tx, business, uid, Permission::Hiring, false).await?;
    let items = sqlx::query_scalar(
        r#"WITH openings AS (
            SELECT r.id, 'request' AS kind, r."jobType" AS title, r.status::text AS status,
                   r."createdAt", r.vacancies, r.location
            FROM hiring_requests r JOIN businesses b ON b.id=r."businessId" AND b."ownerId"=r."employerId"
            WHERE b.id=$1
            UNION ALL
            SELECT j.id, 'board', j.title, CASE WHEN j."isActive" AND j."createdAt" > NOW() - INTERVAL '24 hours'
                THEN j.status::text ELSE 'CLOSED' END,
                   j."createdAt", j.openings, j.location
            FROM job_posts j JOIN businesses b ON b.id=j."businessId" AND b."ownerId"=j."employerId"
            WHERE b.id=$1
            ORDER BY "createdAt" DESC, id DESC, kind LIMIT $3 OFFSET $4
        )
        SELECT jsonb_build_object(
            'id', o.id, 'kind', o.kind, 'title', o.title, 'status', o.status,
            'location', o.location, 'vacancies', o.vacancies, 'createdAt', o."createdAt",
            'count', CASE WHEN o.kind='request' THEN
                (SELECT count(*) FROM hiring_interests i WHERE i."requestId"=o.id
                    AND i.response='INTERESTED' AND i."candidateId"<>$2
                    AND (i.progress->>'sharedWith' IS NULL OR i.progress->>'sharedWith'=(SELECT "ownerId"::text FROM businesses WHERE id=$1))
                    AND i.progress->>'stage' IS DISTINCT FROM 'WITHDRAWN')
                ELSE (SELECT count(*) FROM job_applications a WHERE a."jobPostId"=o.id
                    AND job_application_expiry(a."createdAt") > NOW()
                    AND a."sharedWith"=(SELECT "ownerId" FROM businesses WHERE id=$1)
                    AND a.status<>'WITHDRAWN' AND a."applicantId"<>$2) END)
        FROM openings o ORDER BY o."createdAt" DESC, o.id DESC, o.kind"#,
    )
    .bind(business).bind(uid).bind(PAGE_SIZE as i64 + 1).bind(i64::from(query.offset))
    .fetch_all(&mut *tx).await?;
    tx.commit().await?;
    Ok(page(items))
}

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum Kind {
    Request,
    Board,
}

// Only a staff-created shortlist can be undone. Owner decisions and later stages
// (including interviews and offers) cannot be overwritten from this workspace.
fn change_allowed(status: &str, decision: &str, progress: &Value) -> Option<bool> {
    if !matches!(status, "COLLECTING" | "DELIVERED") {
        return None;
    }
    match (decision, progress["stage"].as_str()) {
        ("PENDING", None | Some("CHATTING")) => Some(true),
        ("SHORTLISTED", Some("SHORTLISTED")) if progress["operatorShortlisted"] == true => {
            Some(false)
        }
        _ => None,
    }
}

async fn applicants(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, kind, opening)): Path<(Uuid, Kind, Uuid)>,
    Query(query): Query<Page>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    require_access(&mut *tx, business, uid, Permission::Hiring, false).await?;
    let limit = PAGE_SIZE as i64 + 1;
    let offset = i64::from(query.offset);
    let items = match kind {
        Kind::Board => sqlx::query_scalar(
            r#"SELECT jsonb_build_object('id', a.id, 'status', a.status, 'appliedAt', a."createdAt")
               FROM job_applications a JOIN job_posts j ON j.id=a."jobPostId"
               JOIN businesses b ON b.id=j."businessId" AND b."ownerId"=j."employerId"
               WHERE b.id=$1 AND j.id=$2 AND a.status<>'WITHDRAWN' AND a."applicantId"<>$3
                 AND job_application_expiry(a."createdAt") > NOW()
                 AND a."sharedWith"=j."employerId"
               ORDER BY a."createdAt" DESC, a.id DESC LIMIT $4 OFFSET $5"#,
        )
        .bind(business)
        .bind(opening)
        .bind(uid)
        .bind(limit)
        .bind(offset)
        .fetch_all(&mut *tx)
        .await?,
        Kind::Request => {
            let rows = sqlx::query(
                r#"SELECT i.id, i.decision::text, i.revision, i.progress, r.status::text,
                          r.skills AS required, p.skills, p."experienceYears", p."noticePeriod"::text
                   FROM hiring_interests i JOIN hiring_requests r ON r.id=i."requestId"
                   JOIN businesses b ON b.id=r."businessId" AND b."ownerId"=r."employerId"
                   LEFT JOIN job_preferences p ON p.id=i."preferenceId" AND p."userId"=i."candidateId"
                   WHERE b.id=$1 AND r.id=$2 AND i."candidateId"<>$3 AND i.response='INTERESTED'
                       AND (i.progress->>'sharedWith' IS NULL OR i.progress->>'sharedWith'=r."employerId"::text)
                       AND i.progress->>'stage' IS DISTINCT FROM 'WITHDRAWN'
                   ORDER BY i."respondedAt" DESC, i.id DESC LIMIT $4 OFFSET $5"#,
            ).bind(business).bind(opening).bind(uid).bind(limit).bind(offset)
                .fetch_all(&mut *tx).await?;
            rows.iter().map(|row| {
                let progress: Value = row.get("progress");
                let decision: &str = row.get("decision");
                let status = match decision {
                    "PENDING" => "INTERESTED",
                    "SHORTLISTED" => progress["stage"].as_str().unwrap_or(decision),
                    _ => decision,
                };
                let skills = string_list(row, "skills");
                let matches: Vec<_> = string_list(row, "required").into_iter()
                    .filter(|required| skills.iter().any(|skill| skill.eq_ignore_ascii_case(required)))
                    .collect();
                json!({
                    "id": row.get::<Uuid,_>("id"), "revision": row.get::<i32,_>("revision"),
                    "status": status, "experienceYears": row.get::<Option<i32>,_>("experienceYears"),
                    "noticePeriod": row.get::<Option<String>,_>("noticePeriod"),
                    "matchedSkills": matches,
                    "shortlistAction": change_allowed(row.get("status"), decision, &progress),
                })
            }).collect()
        }
    };
    tx.commit().await?;
    Ok(page(items))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Shortlist {
    shortlisted: bool,
    revision: i32,
}

async fn shortlist(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, interest)): Path<(Uuid, Uuid)>,
    Json(body): Json<Shortlist>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    require_access(&mut *tx, business, uid, Permission::Hiring, true).await?;
    let row = sqlx::query(
        r#"SELECT r.status::text, i.decision::text, i.progress, i.revision, i."requestId", i."candidateId",
                  job_application_expiry(COALESCE(i."respondedAt",i."notifiedAt",i."createdAt"))>NOW() AS retained
           FROM hiring_requests r JOIN hiring_interests i ON r.id=i."requestId"
           JOIN businesses b ON b.id=r."businessId" AND b."ownerId"=r."employerId"
           WHERE b.id=$1 AND i.id=$2 AND i."candidateId"<>$3 AND i.response='INTERESTED'
             AND (i.progress->>'sharedWith' IS NULL OR i.progress->>'sharedWith'=r."employerId"::text)
           FOR UPDATE OF r, i"#,
    )
    .bind(business)
    .bind(interest)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Application not found".into()))?;
    let progress: Value = row.get("progress");
    if row.get::<i32, _>("revision") != body.revision
        || change_allowed(row.get("status"), row.get("decision"), &progress)
            != Some(body.shortlisted)
    {
        return Err(AppError::Conflict(
            "Application changed. Refresh before continuing.".into(),
        ));
    }
    let (revision, changed_at): (i32, _) = sqlx::query_as(
        r#"UPDATE hiring_interests SET
           decision=CASE WHEN $2 THEN 'SHORTLISTED' ELSE 'PENDING' END::hiring_interests_decision_enum,
           progress=CASE WHEN $2 THEN progress || '{"stage":"SHORTLISTED","operatorShortlisted":true}'::jsonb
                         ELSE (progress - 'operatorShortlisted') || '{"stage":"CHATTING"}'::jsonb END,
           revision=revision+1, "updatedAt"=statement_timestamp() WHERE id=$1 RETURNING revision, "updatedAt""#,
    ).bind(interest).bind(body.shortlisted).fetch_one(&mut *tx).await?;
    let candidate: Uuid = row.get("candidateId");
    if body.shortlisted {
        crate::hiring::record_offer_action(
            &mut tx,
            candidate,
            business,
            "SHORTLISTED",
            changed_at,
            false,
        )
        .await?;
    }
    if row.get::<bool, _>("retained") {
        let request: Uuid = row.get("requestId");
        let decision = if body.shortlisted {
            "SHORTLISTED"
        } else {
            "PENDING"
        };
        crate::hiring::notify_status(
            &mut tx,
            crate::hiring::ApplicationSource::Match(request),
            candidate,
            interest,
            decision,
        )
        .await?;
    }
    tx.commit().await?;
    crate::hiring::refresh_applications(&state, candidate);
    Ok(Json(
        json!({"shortlisted": body.shortlisted, "revision": revision}),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn operator_shortlist_excludes_final_and_owner_decisions() {
        let mut progress = json!({"stage":"CHATTING"});
        assert_eq!(
            change_allowed("COLLECTING", "PENDING", &progress),
            Some(true)
        );
        assert_eq!(change_allowed("CLOSED", "PENDING", &progress), None);
        progress["stage"] = json!("SHORTLISTED");
        assert_eq!(change_allowed("DELIVERED", "SHORTLISTED", &progress), None);
        progress["operatorShortlisted"] = json!(true);
        assert_eq!(
            change_allowed("DELIVERED", "SHORTLISTED", &progress),
            Some(false)
        );
        for decision in ["HIRED", "REJECTED"] {
            assert_eq!(change_allowed("DELIVERED", decision, &progress), None);
        }
        for stage in [
            "WITHDRAWN",
            "INTERVIEW_PROPOSED",
            "OFFERED",
            "ACCEPTED",
            "JOINED",
        ] {
            progress["stage"] = json!(stage);
            assert_eq!(change_allowed("DELIVERED", "SHORTLISTED", &progress), None);
            assert_eq!(change_allowed("DELIVERED", "PENDING", &progress), None);
        }
    }
}
