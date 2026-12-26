use super::{
    clear_presence, parse_skills, refresh_worker_snapshot, AppError, AppResult, AppState, Uuid,
    VerificationBody, SUSPENSION_STRIKE_THRESHOLD,
};
use sqlx::{PgConnection, Row};

/// Called under the same user lock as registration and service selection.
/// Preserve the professional's choices even while a service is restricted.
pub(crate) async fn sync_job_restrictions(
    conn: &mut PgConnection,
    uid: Uuid,
) -> AppResult<Option<String>> {
    let skills = sqlx::query_scalar::<_, Option<String>>(
        r#"UPDATE worker_profiles SET
                "isActive" = "isActive" AND worker_offered_skills(
                    $1, skills, "activeSkills", EXISTS(SELECT FROM pro_registrations WHERE user_id=$1)
                ) <> ''
           WHERE "userId"=$1 RETURNING skills"#,
    )
    .bind(uid)
    .fetch_optional(conn)
    .await?;
    Ok(skills.flatten())
}

/// Project the review decisions into the existing worker directory. All writers
/// lock the applicant's users row before changing jobs or activation choices.
/// An approval never opts a worker into offering another service.
pub(crate) async fn sync_pro_jobs(conn: &mut PgConnection, uid: Uuid) -> AppResult<String> {
    let status = sqlx::query_scalar::<_,String>(
        r#"WITH jobs AS (
           SELECT ps.name, ps."hourlyRate", ps.status, ps."createdAt",
                  ps.name = ANY(string_to_array(w."activeSkills", ',')) AS enabled
           FROM worker_profiles w
           JOIN talent_profiles tp ON tp."userId"=w."userId"
           JOIN professional_skills ps ON ps."talentProfileId"=tp.id
           WHERE w."userId"=$1
        ), summary AS (
           SELECT CASE WHEN bool_or(status='APPROVED') THEN 'VERIFIED'
                       WHEN bool_and(status='REJECTED') THEN 'REJECTED'
                       ELSE 'PENDING' END AS verification,
                  string_agg(name,',' ORDER BY "createdAt",name) FILTER (WHERE status='APPROVED') AS approved,
                  string_agg(name,',' ORDER BY "createdAt",name) FILTER (WHERE status='APPROVED' AND enabled) AS active,
                  round(avg("hourlyRate") FILTER (WHERE status='APPROVED')) AS rate
           FROM jobs
        )
        UPDATE worker_profiles w SET skills=coalesce(s.approved,''),
               "activeSkills"=coalesce(s.active,''), "hourlyRate"=coalesce(s.rate,0),
               "verificationStatus"=s.verification::worker_profiles_verificationstatus_enum,
               "isActive"=w."isActive" AND worker_enabled_skills($1,s.active)<>'' AND w."strikeCount"<$2,
               "updatedAt"=NOW()
        FROM summary s WHERE w."userId"=$1 RETURNING w."verificationStatus"::text"#,
    )
    .bind(uid)
    .bind(SUSPENSION_STRIKE_THRESHOLD)
    .fetch_one(conn)
    .await?;
    Ok(status)
}

/// Update the search index after commit without discarding a live worker's
/// location or outstanding offers for other trades. SQL gates every dispatch.
pub(crate) async fn refresh_job_presence(state: &AppState, uid: Uuid, previous: Option<String>) {
    let Ok(Some((live, active))) = sqlx::query_as::<_, (bool, Option<String>)>(
        r#"SELECT "isActive",worker_offered_skills($1, skills, "activeSkills",
                   EXISTS(SELECT FROM pro_registrations WHERE user_id=$1))
           FROM worker_profiles WHERE "userId"=$1"#,
    )
    .bind(uid)
    .fetch_optional(&state.db)
    .await
    else {
        return;
    };
    let key = uid.to_string();
    if live {
        let selected = parse_skills(active);
        let removed: Vec<_> = parse_skills(previous)
            .into_iter()
            .filter(|skill| !selected.contains(skill))
            .collect();
        let _ = tokio::time::timeout(crate::redis::OPTIONAL_REDIS_TIMEOUT, async {
            let _ = state.redis.unindex_worker_skills(&key, &removed).await;
            let _ = state.redis.index_worker_skills(&key, &selected).await;
        })
        .await;
    } else {
        clear_presence(state, uid, previous).await;
    }
    let _ = refresh_worker_snapshot(state, &key).await;
    // Counts for several nearby map cells can include this worker. Rotate the
    // cache namespace so an in-flight read cannot restore an obsolete count.
    let _ = state
        .redis
        .set(super::NEARBY_VERSION, &Uuid::new_v4().to_string(), 120)
        .await;
}

/// Bulk approval intentionally skips jobs waiting on the applicant, previously
/// rejected jobs and earlier approvals. A protected reversal needs confirmation.
pub(super) async fn review_jobs(
    conn: &mut PgConnection,
    uid: Uuid,
    body: &VerificationBody,
    decision: &str,
    note: Option<&str>,
) -> AppResult<(String, Uuid)> {
    let next = if decision == "VERIFIED" {
        "APPROVED"
    } else {
        decision
    };
    if next == "DOCUMENTS_REQUIRED" && (body.job_id.is_none() || note.is_none()) {
        return Err(AppError::BadRequest(
            "Choose a job and describe the required documents.".into(),
        ));
    }
    let rows = sqlx::query(
        r#"SELECT ps.id,ps.status::text AS status FROM professional_skills ps
           JOIN talent_profiles tp ON tp.id=ps."talentProfileId"
           WHERE tp."userId"=$1 AND ($2::uuid IS NULL OR ps.id=$2)
           FOR UPDATE OF ps"#,
    )
    .bind(uid)
    .bind(body.job_id)
    .fetch_all(&mut *conn)
    .await?;
    let mut ids = Vec::new();
    for row in rows {
        let old = row.get::<&str, _>("status");
        // A reviewer may correct an outstanding request without changing the
        // job's status. It still needs confirmation and a fresh revision.
        if (next == old && next != "DOCUMENTS_REQUIRED")
            || (body.job_id.is_none() && next == "APPROVED" && old != "PENDING")
        {
            continue;
        }
        if old != "PENDING" && !body.confirm_override {
            return Err(AppError::Conflict(
                "Confirm this change to an existing job decision.".into(),
            ));
        }
        ids.push(row.get::<Uuid, _>("id"));
    }
    if ids.is_empty() {
        return Err(AppError::BadRequest(
            "No eligible jobs found for this decision.".into(),
        ));
    }
    let note = if next == "APPROVED" { None } else { note };
    sqlx::query(
        r#"UPDATE professional_skills SET status=$2::text::professional_skills_status_enum,
                  review_note=$3, "updatedAt"=NOW() WHERE id=ANY($1)"#,
    )
    .bind(ids)
    .bind(next)
    .bind(note)
    .execute(&mut *conn)
    .await?;
    let aggregate = sync_pro_jobs(conn, uid).await?;
    let revision = sqlx::query_scalar(
        "UPDATE pro_registrations SET revision=gen_random_uuid(), rejection_reason=$2
         WHERE user_id=$1 RETURNING revision",
    )
    .bind(uid)
    .bind(if aggregate == "REJECTED" { note } else { None })
    .fetch_one(conn)
    .await?;
    Ok((aggregate, revision))
}
