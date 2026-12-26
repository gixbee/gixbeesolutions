use std::collections::HashSet;

use axum::{
    extract::{DefaultBodyLimit, Multipart, Path, State},
    http::header,
    response::Response,
    routing::{get, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{PgConnection, Row};
use uuid::Uuid;

use super::{begin_skill_write, parse_list, skill_json, PROFESSIONAL_SKILL_COLS};
use crate::{
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
    uploads::{private_attachment, verification_mime, MAX_IMAGE_UPLOAD_BYTES},
};

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/pro-registration", get(mine).post(submit))
        .route("/pro-registration/{user_id}", get(review))
        .route("/pro-registration/jobs/{job_id}/resubmit", post(resubmit))
        .route(
            "/pro-documents",
            post(upload).layer(DefaultBodyLimit::max(MAX_IMAGE_UPLOAD_BYTES + 65536)),
        )
        .route("/pro-documents/{id}", get(document))
}

async fn upload(
    State(state): State<AppState>,
    user: AuthUser,
    mut multipart: Multipart,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let field = multipart
        .next_field()
        .await
        .ok()
        .flatten()
        .filter(|field| field.name() == Some("file"))
        .ok_or_else(|| AppError::BadRequest("Choose a document".into()))?;
    let bytes = field.bytes().await.map_err(|_| {
        AppError::BadRequest("Could not read the file. Use a document of 5 MB or less.".into())
    })?;
    let mime = verification_mime(&bytes)?;
    let mut tx = begin_skill_write(&state, uid).await?;
    // Only unsubmitted drafts expire. Avoid accumulating abandoned ID scans.
    sqlx::query(
        "DELETE FROM pro_documents WHERE NOT attached AND created_at < NOW() - interval '24 hours'",
    )
    .execute(&mut *tx)
    .await?;
    let id: Uuid = sqlx::query_scalar(
        "INSERT INTO pro_documents (owner_id,mime,content)
         SELECT $1,$2,$3 WHERE (SELECT count(*) FROM pro_documents WHERE owner_id=$1 AND NOT attached) < 50
         RETURNING id",
    )
    .bind(uid).bind(mime).bind(bytes.as_ref())
    .fetch_optional(&mut *tx).await?
    .ok_or_else(|| AppError::TooManyRequests("Too many unsaved uploads. Please try later.".into()))?;
    tx.commit().await?;
    Ok(Json(json!({"id": id})))
}

async fn document(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Response> {
    // Admin tokens can have non-UUID subjects. Never expose unsubmitted files to reviewers.
    let owner = Uuid::parse_str(&user.user_id).ok();
    let reviewer = require_admin_page(&user, "verifications").is_ok();
    let (mime, bytes) = sqlx::query_as(
        "SELECT mime,content FROM pro_documents WHERE id=$1 AND
          ((owner_id=$2 AND (attached OR created_at >= NOW() - interval '24 hours')) OR ($3 AND attached))",
    ).bind(id).bind(owner).bind(reviewer).fetch_optional(&state.db).await?
        .ok_or_else(|| AppError::NotFound("Document unavailable".into()))?;
    Ok(private_attachment(mime, bytes))
}

type Registration = ([(header::HeaderName, &'static str); 1], Json<Value>);

async fn mine(State(state): State<AppState>, user: AuthUser) -> AppResult<Registration> {
    registration(&state, Uuid::parse_str(&user.user_id)?, true).await
}

async fn review(
    State(state): State<AppState>,
    user: AuthUser,
    Path(uid): Path<Uuid>,
) -> AppResult<Registration> {
    require_admin_page(&user, "verifications")?;
    registration(&state, uid, false).await
}

async fn registration(state: &AppState, uid: Uuid, own: bool) -> AppResult<Registration> {
    // The admin must read exactly the jobs belonging to the revision being approved.
    let mut tx = state.db.begin().await?;
    sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        .execute(&mut *tx)
        .await?;
    let row = sqlx::query(
        r#"SELECT r.revision, COALESCE(r.full_name,u.name) AS name, r.location,
             COALESCE(r.photo_url,NULLIF(t."photoUrl",''),u."profileImageUrl") AS photo,
             COALESCE(r.bio,w.bio) AS bio, r.identity_type,r.identity_document_id,r.rejection_reason,
             EXISTS(SELECT FROM verified_aadhaar_ages WHERE user_id=u.id) AS verified,
             COALESCE(w."verificationStatus"::text,'NOT_STARTED') AS status,
             w.skills, w."hourlyRate"::float8 AS rate, t.certificates, t.id AS talent
           FROM users u
           LEFT JOIN talent_profiles t ON t."userId"=u.id
           LEFT JOIN worker_profiles w ON w."userId"=u.id
           LEFT JOIN pro_registrations r ON r.user_id=u.id
           WHERE u.id=$1 AND ($2 OR w.id IS NOT NULL)"#,
    ).bind(uid).bind(own).fetch_optional(&mut *tx).await?
        .ok_or_else(|| AppError::NotFound("Account unavailable".into()))?;
    let skills = sqlx::query(&format!(
        r#"SELECT {PROFESSIONAL_SKILL_COLS},document_ids,review_note FROM professional_skills
           WHERE "talentProfileId"=$1 ORDER BY "createdAt",name"#,
    ))
    .bind(row.try_get::<Option<Uuid>, _>("talent")?)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;
    let mut jobs: Vec<Value> = skills
        .iter()
        .map(|skill| {
            let mut value = skill_json(skill);
            value["documentIds"] = json!(skill.get::<Vec<Uuid>, _>("document_ids"));
            value["reviewNote"] = json!(skill.get::<Option<String>, _>("review_note"));
            value
        })
        .collect();
    if jobs.is_empty() {
        // Earlier workers may only have a trade list and a representative hourly rate.
        for name in parse_list(row.try_get("skills")?) {
            jobs.push(
                json!({"name":name, "hourlyRate":row.try_get::<Option<f64>,_>("rate")?,
                "subSkillIds": [],"subSkillLabels": [],"documentIds": []}),
            );
        }
    }
    let revision = row.try_get::<Option<Uuid>, _>("revision")?;
    Ok((
        [(header::CACHE_CONTROL, "private, no-store")],
        Json(json!({
            "submitted": revision.is_some(),
            "revision": revision,
            "fullName": row.try_get::<Option<String>,_>("name")?,
            "location": row.try_get::<Option<String>,_>("location")?,
            "photoUrl": row.try_get::<Option<String>,_>("photo")?,
            "bio": row.try_get::<Option<String>,_>("bio")?,
            "identityType": row.try_get::<Option<String>,_>("identity_type")?,
            "identityDocumentId": row.try_get::<Option<Uuid>,_>("identity_document_id")?,
            "aadhaarVerified": row.try_get::<bool,_>("verified")?,
            "rejectionReason": row.try_get::<Option<String>,_>("rejection_reason")?,
            "professionalStatus": row.try_get::<String,_>("status")?,
            "certificates": parse_list(row.try_get("certificates")?),
            "professionalSkills": jobs,
        })),
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Submission {
    revision: Option<Uuid>,
    full_name: String,
    location: String,
    photo_url: Option<String>,
    bio: Option<String>,
    identity_type: String,
    identity_document_id: Option<Uuid>,
    professional_skills: Vec<Job>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Job {
    name: String,
    hourly_rate: f64,
    sub_skill_ids: Vec<Uuid>,
    #[serde(default)]
    document_ids: Vec<Uuid>,
}

#[derive(Deserialize)]
struct Resubmission {
    revision: Uuid,
    #[serde(flatten)]
    job: Job,
}

impl Job {
    fn validate(&self, identity_id: Option<Uuid>) -> AppResult<()> {
        if self.name.is_empty() || self.name.contains(',') {
            return Err(AppError::BadRequest("Choose a valid job.".into()));
        }
        if !(100.0..=500.0).contains(&self.hourly_rate) || self.hourly_rate.fract() != 0.0 {
            return Err(AppError::BadRequest(
                "Set each hourly rate between ₹100 and ₹500 in whole rupees.".into(),
            ));
        }
        if self.document_ids.len() > 5
            || self.document_ids.iter().collect::<HashSet<_>>().len() != self.document_ids.len()
            || identity_id.is_some_and(|id| self.document_ids.contains(&id))
        {
            return Err(AppError::BadRequest(
                "Use up to five distinct supporting documents per job, separate from your ID."
                    .into(),
            ));
        }
        Ok(())
    }
}

impl Submission {
    fn bio(&self) -> &str {
        self.bio.as_deref().unwrap_or_default().trim()
    }

    fn validate(&self) -> AppResult<Vec<Uuid>> {
        if !(1..=100).contains(&self.full_name.trim().chars().count())
            || !(1..=500).contains(&self.location.trim().chars().count())
        {
            return Err(AppError::BadRequest("Enter your name and location.".into()));
        }
        if self.bio().chars().count() > 250 {
            return Err(AppError::BadRequest(
                "Keep About You to 250 characters or fewer.".into(),
            ));
        }
        if !matches!(
            self.identity_type.as_str(),
            "AADHAAR" | "PAN" | "DRIVING_LICENCE" | "VOTER_ID"
        ) || (self.identity_type != "AADHAAR" && self.identity_document_id.is_none())
        {
            return Err(AppError::BadRequest(
                "Choose an accepted government ID and provide proof.".into(),
            ));
        }
        if self.professional_skills.is_empty() {
            return Err(AppError::BadRequest("Add at least one job.".into()));
        }
        let mut names = HashSet::new();
        let mut uploads: HashSet<Uuid> = self.identity_document_id.into_iter().collect();
        for job in &self.professional_skills {
            job.validate(self.identity_document_id)?;
            if !names.insert(&job.name) {
                return Err(AppError::BadRequest("Choose distinct jobs.".into()));
            }
            uploads.extend(&job.document_ids);
        }
        Ok(uploads.into_iter().collect())
    }
}

// Validate the whole catalogue selection under the same transaction as the save.
// A trade with no configured skills accepts general requests, never a wildcard for a mapped trade.
async fn check_skills(conn: &mut PgConnection, jobs: &[Job], names: &[&str]) -> AppResult<()> {
    let trades = sqlx::query_scalar::<_, String>(
        r#"SELECT label::text FROM master_entries WHERE type='PRO_TRADE'
           AND "isActive" AND label = ANY($1) FOR SHARE"#,
    )
    .bind(names)
    .fetch_all(&mut *conn)
    .await?;
    if jobs.iter().any(|job| !trades.contains(&job.name)) {
        return Err(AppError::BadRequest(
            "A job is no longer available. Review your jobs.".into(),
        ));
    }
    let mappings = sqlx::query_as::<_,(String,Uuid)>(
        r#"SELECT category::text,id FROM master_entries WHERE type='PRO_SUB_SKILL'
           AND "isActive" AND lower(trim(label)) NOT IN ('','other') AND category=ANY($1) FOR SHARE"#,
    ).bind(names).fetch_all(conn).await?;
    for job in jobs {
        let options: HashSet<Uuid> = mappings
            .iter()
            .filter(|(trade, _)| trade == &job.name)
            .map(|(_, id)| *id)
            .collect();
        let selected: HashSet<Uuid> = job.sub_skill_ids.iter().copied().collect();
        if selected.is_empty() != options.is_empty()
            || selected.len() != job.sub_skill_ids.len()
            || !selected.is_subset(&options)
        {
            return Err(AppError::BadRequest(format!(
                "Review the selected skills for {}.",
                job.name
            )));
        }
    }
    Ok(())
}

// The user's row is locked by begin_skill_write. All decisions and edits
// acquire the same lock, then compare the last application the editor saw.
#[derive(sqlx::FromRow)]
struct Application {
    revision: Uuid,
    full_name: String,
    identity_type: String,
    identity_document_id: Option<Uuid>,
}

async fn current_application(
    conn: &mut PgConnection,
    uid: Uuid,
    revision: Option<Uuid>,
) -> AppResult<Option<Application>> {
    let current = sqlx::query_as::<_, Application>(
        "SELECT revision,full_name,identity_type,identity_document_id
           FROM pro_registrations WHERE user_id=$1 FOR UPDATE",
    )
    .bind(uid)
    .fetch_optional(conn)
    .await?;
    if revision.is_some() && current.as_ref().map(|r| r.revision) != revision {
        return Err(AppError::Conflict(
            "Your application has changed. Refresh it and try again.".into(),
        ));
    }
    Ok(current)
}

#[derive(sqlx::FromRow)]
struct SavedJob {
    id: Uuid,
    name: String,
    status: String,
    hourly_rate: f64,
    sub_skill_ids: Vec<Uuid>,
    document_ids: Vec<Uuid>,
}

impl SavedJob {
    fn changed(&self, job: &Job) -> bool {
        // The order of skills and files is only a display preference.
        self.hourly_rate != job.hourly_rate
            || self.sub_skill_ids.len() != job.sub_skill_ids.len()
            || job
                .sub_skill_ids
                .iter()
                .any(|id| !self.sub_skill_ids.contains(id))
            || self.document_ids.len() != job.document_ids.len()
            || job
                .document_ids
                .iter()
                .any(|id| !self.document_ids.contains(id))
    }
}

// A document request needs a fresh upload. Reattaching an old certificate
// from another job or changing only the rate cannot satisfy the request.
async fn attach_documents(
    conn: &mut PgConnection,
    uid: Uuid,
    ids: &[Uuid],
) -> AppResult<HashSet<Uuid>> {
    let available: Vec<(Uuid, bool)> = sqlx::query_as(
        "SELECT id,attached FROM pro_documents WHERE owner_id=$1 AND id=ANY($2)
          AND (attached OR created_at >= NOW() - interval '24 hours') FOR UPDATE",
    )
    .bind(uid)
    .bind(ids)
    .fetch_all(&mut *conn)
    .await?;
    if available.len() != ids.len() {
        return Err(AppError::BadRequest(
            "A document is unavailable. Upload it again.".into(),
        ));
    }
    let drafts: Vec<_> = available
        .into_iter()
        .filter_map(|(id, attached)| (!attached).then_some(id))
        .collect();
    if !drafts.is_empty() {
        sqlx::query("UPDATE pro_documents SET attached=true WHERE owner_id=$1 AND id=ANY($2)")
            .bind(uid)
            .bind(&drafts)
            .execute(conn)
            .await?;
    }
    Ok(drafts.into_iter().collect())
}

async fn replace_job(
    conn: &mut PgConnection,
    saved: &SavedJob,
    job: &Job,
    drafts: &HashSet<Uuid>,
    bio: &str,
) -> AppResult<()> {
    if saved.status == "DOCUMENTS_REQUIRED"
        && !job.document_ids.iter().any(|id| drafts.contains(id))
    {
        return Err(AppError::BadRequest(format!(
            "Upload the additional documents requested for {}.",
            job.name
        )));
    }
    sqlx::query(
        r#"UPDATE professional_skills SET "hourlyRate"=$2, bio=$3, "subSkillIds"=$4,
           document_ids=$5, status='PENDING', review_note=NULL, "updatedAt"=NOW()
           WHERE id=$1"#,
    )
    .bind(saved.id)
    .bind(job.hourly_rate)
    .bind(bio)
    .bind(&job.sub_skill_ids)
    .bind(&job.document_ids)
    .execute(conn)
    .await?;
    Ok(())
}

const JOB_COLUMNS: &str = r#"ps.id,ps.name,ps.status::text AS status,ps."hourlyRate"::float8 AS hourly_rate,
    ps."subSkillIds" AS sub_skill_ids,ps.document_ids"#;

async fn save_jobs(
    conn: &mut PgConnection,
    profile: Uuid,
    form: &Submission,
    names: &[&str],
    drafts: &HashSet<Uuid>,
    identity_changed: bool,
) -> AppResult<()> {
    sqlx::query(
        r#"DELETE FROM professional_skills WHERE "talentProfileId"=$1 AND NOT (name=ANY($2))"#,
    )
    .bind(profile)
    .bind(names)
    .execute(&mut *conn)
    .await?;
    let existing = sqlx::query_as::<_, SavedJob>(&format!(
        r#"SELECT {JOB_COLUMNS} FROM professional_skills ps WHERE ps."talentProfileId"=$1 FOR UPDATE"#,
    )).bind(profile).fetch_all(&mut *conn).await?;
    for job in &form.professional_skills {
        if let Some(saved) = existing.iter().find(|s| s.name == job.name) {
            if saved.changed(job) || (identity_changed && saved.status != "DOCUMENTS_REQUIRED") {
                replace_job(conn, saved, job, drafts, form.bio()).await?;
            }
        } else {
            sqlx::query(
                r#"INSERT INTO professional_skills ("talentProfileId",name,"hourlyRate",bio,"subSkillIds",document_ids,status)
                   VALUES($1,$2,$3,$4,$5,$6,'PENDING')"#,
            ).bind(profile).bind(&job.name).bind(job.hourly_rate).bind(form.bio())
                .bind(&job.sub_skill_ids).bind(&job.document_ids).execute(&mut *conn).await?;
        }
    }
    Ok(())
}

async fn finish(
    state: &AppState,
    mut tx: sqlx::Transaction<'_, sqlx::Postgres>,
    uid: Uuid,
    revision: Uuid,
) -> AppResult<Json<Value>> {
    // Retain an attachment if any other service still references it.
    sqlx::query(
        r#"DELETE FROM pro_documents d WHERE d.owner_id=$1 AND d.attached
           AND NOT EXISTS (SELECT FROM pro_registrations r WHERE r.user_id=$1 AND r.identity_document_id=d.id)
           AND NOT EXISTS (SELECT FROM professional_skills ps JOIN talent_profiles tp ON tp.id=ps."talentProfileId"
                           WHERE tp."userId"=$1 AND d.id=ANY(ps.document_ids))"#,
    ).bind(uid).execute(&mut *tx).await?;
    let previous: Option<String> =
        sqlx::query_scalar(r#"SELECT skills FROM worker_profiles WHERE "userId"=$1 FOR UPDATE"#)
            .bind(uid)
            .fetch_one(&mut *tx)
            .await?;
    let status = crate::workers::sync_pro_jobs(&mut tx, uid).await?;
    tx.commit().await?;
    crate::workers::refresh_job_presence(state, uid, previous).await;
    Ok(Json(
        json!({"professionalStatus":status,"submitted":true,"revision":revision}),
    ))
}

async fn resubmit(
    State(state): State<AppState>,
    user: AuthUser,
    Path(job_id): Path<Uuid>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let Resubmission { revision, job } = serde_json::from_value(body)
        .map_err(|_| AppError::BadRequest("Check your job and supporting documents.".into()))?;
    let mut tx = begin_skill_write(&state, uid).await?;
    let current = current_application(&mut tx, uid, Some(revision))
        .await?
        .ok_or_else(|| AppError::NotFound("Application unavailable.".into()))?;
    job.validate(current.identity_document_id)?;
    let saved = sqlx::query_as::<_, SavedJob>(&format!(
        r#"SELECT {JOB_COLUMNS} FROM professional_skills ps
           JOIN talent_profiles tp ON tp.id=ps."talentProfileId"
           WHERE tp."userId"=$1 AND ps.id=$2 FOR UPDATE OF ps"#,
    ))
    .bind(uid)
    .bind(job_id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Job unavailable.".into()))?;
    if saved.status != "DOCUMENTS_REQUIRED" || saved.name != job.name {
        return Err(AppError::Conflict(
            "This job does not have an open document request.".into(),
        ));
    }
    check_skills(&mut tx, std::slice::from_ref(&job), &[&job.name]).await?;
    let drafts = attach_documents(&mut tx, uid, &job.document_ids).await?;
    let (revision, bio): (Uuid, String) = sqlx::query_as(
        "UPDATE pro_registrations SET revision=gen_random_uuid(),submitted_at=NOW(),rejection_reason=NULL
         WHERE user_id=$1 RETURNING revision,bio",
    ).bind(uid).fetch_one(&mut *tx).await?;
    replace_job(&mut tx, &saved, &job, &drafts, &bio).await?;
    finish(&state, tx, uid, revision).await
}

async fn submit(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let form: Submission = serde_json::from_value(body).map_err(|_| {
        AppError::BadRequest("Check your profile, job selections and identity document.".into())
    })?;
    let uploads = form.validate()?;
    let names: Vec<&str> = form
        .professional_skills
        .iter()
        .map(|job| job.name.as_str())
        .collect();
    let mut tx = begin_skill_write(&state, uid).await?;
    let current = current_application(&mut tx, uid, form.revision).await?;
    // A different identity cannot inherit the previous person's approvals.
    let identity_changed = current.as_ref().is_none_or(|previous| {
        previous.identity_type != form.identity_type
            || previous.identity_document_id != form.identity_document_id
            || previous.full_name != form.full_name.trim()
    });
    if let Some(previous_id) = current.as_ref().and_then(|p| p.identity_document_id) {
        if form
            .professional_skills
            .iter()
            .any(|j| j.document_ids.contains(&previous_id))
        {
            return Err(AppError::BadRequest(
                "Keep identity proof separate from service documents.".into(),
            ));
        }
    }
    check_skills(&mut tx, &form.professional_skills, &names).await?;

    let photo = form
        .photo_url
        .as_deref()
        .map(str::trim)
        .filter(|p| !p.is_empty());
    if let Some(path) = photo {
        let uploaded = path
            .strip_prefix("/uploads/")
            .and_then(|name| name.rsplit_once('.'))
            .is_some_and(|(id, ext)| {
                matches!(ext, "jpg" | "jpeg" | "png" | "webp") && Uuid::parse_str(id).is_ok()
            });
        if !uploaded
            && !sqlx::query_scalar::<_, bool>(
                r#"SELECT EXISTS(SELECT FROM users WHERE id=$1 AND "profileImageUrl"=$2)
              OR EXISTS(SELECT FROM talent_profiles WHERE "userId"=$1 AND "photoUrl"=$2)
              OR EXISTS(SELECT FROM pro_registrations WHERE user_id=$1 AND photo_url=$2)"#,
            )
            .bind(uid)
            .bind(path)
            .fetch_one(&mut *tx)
            .await?
        {
            return Err(AppError::BadRequest("Upload a valid profile photo.".into()));
        }
    }
    if form.identity_document_id.is_none()
        && !sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS(SELECT FROM verified_aadhaar_ages WHERE user_id=$1)",
        )
        .bind(uid)
        .fetch_one(&mut *tx)
        .await?
    {
        return Err(AppError::BadRequest(
            "Upload masked Aadhaar or choose another government ID.".into(),
        ));
    }
    let drafts = attach_documents(&mut tx, uid, &uploads).await?;
    let revision: Uuid = sqlx::query_scalar(
        r#"INSERT INTO pro_registrations(user_id,full_name,location,photo_url,bio,identity_type,identity_document_id)
            VALUES ($1,$2,$3,$4,$5,$6,$7)
            ON CONFLICT(user_id) DO UPDATE SET full_name=$2,location=$3,photo_url=$4,bio=$5,
              identity_type=$6,identity_document_id=$7,revision=EXCLUDED.revision,
              submitted_at=NOW(),rejection_reason=NULL RETURNING revision"#,
    ).bind(uid).bind(form.full_name.trim()).bind(form.location.trim()).bind(photo).bind(form.bio())
    .bind(&form.identity_type).bind(form.identity_document_id).fetch_one(&mut *tx).await?;

    // Skills use the shared talent profile ID. Keep the reviewed photo separate
    // from the candidate photo used by Find a Job.
    let profile: Uuid = sqlx::query_scalar(
        r#"INSERT INTO talent_profiles("userId","jobAlertsEnabled","profileStatus")
           VALUES ($1,true,'INCOMPLETE')
           ON CONFLICT ("userId") DO UPDATE SET "updatedAt"=NOW() RETURNING id"#,
    )
    .bind(uid)
    .fetch_one(&mut *tx)
    .await?;
    save_jobs(&mut tx, profile, &form, &names, &drafts, identity_changed).await?;
    sqlx::query(
        r#"INSERT INTO worker_profiles ("userId",bio,"activeSkills","verificationStatus","isActive")
           VALUES ($1,$2,'','PENDING',false)
           ON CONFLICT ("userId") DO UPDATE SET bio=$2, "updatedAt"=NOW()"#,
    )
    .bind(uid)
    .bind(form.bio())
    .execute(&mut *tx)
    .await?;
    sqlx::query(r#"UPDATE users SET "hasWorkerProfile"=true WHERE id=$1"#)
        .bind(uid)
        .execute(&mut *tx)
        .await?;
    finish(&state, tx, uid, revision).await
}
