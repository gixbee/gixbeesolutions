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
        r#"SELECT {PROFESSIONAL_SKILL_COLS},document_ids FROM professional_skills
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
    full_name: String,
    location: String,
    photo_url: Option<String>,
    bio: String,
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

impl Submission {
    fn validate(&self) -> AppResult<Vec<Uuid>> {
        if !(1..=100).contains(&self.full_name.trim().chars().count())
            || !(1..=500).contains(&self.location.trim().chars().count())
            || !(1..=250).contains(&self.bio.trim().chars().count())
        {
            return Err(AppError::BadRequest(
                "Enter your name, location and an introduction of up to 250 characters.".into(),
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
            if job.name.is_empty() || job.name.contains(',') || !names.insert(&job.name) {
                return Err(AppError::BadRequest("Choose distinct jobs.".into()));
            }
            if !(100.0..=500.0).contains(&job.hourly_rate) || job.hourly_rate.fract() != 0.0 {
                return Err(AppError::BadRequest(
                    "Set each hourly rate between ₹100 and ₹500 in whole rupees.".into(),
                ));
            }
            if job.document_ids.len() > 5
                || job.document_ids.iter().collect::<HashSet<_>>().len() != job.document_ids.len()
                || self
                    .identity_document_id
                    .is_some_and(|id| job.document_ids.contains(&id))
            {
                return Err(AppError::BadRequest(
                    "Use up to five distinct supporting documents per job, separate from your ID."
                        .into(),
                ));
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

async fn save_jobs(
    conn: &mut PgConnection,
    profile: Uuid,
    form: &Submission,
    names: &[&str],
) -> AppResult<()> {
    sqlx::query(
        r#"DELETE FROM professional_skills WHERE "talentProfileId"=$1 AND NOT (name=ANY($2))"#,
    )
    .bind(profile)
    .bind(names)
    .execute(&mut *conn)
    .await?;
    for job in &form.professional_skills {
        // Updating in place preserves IDs, review references and legacy rate charts.
        sqlx::query(
            r#"WITH saved AS (
               UPDATE professional_skills SET "hourlyRate"=$3, bio=$4, "subSkillIds"=$5,
                 document_ids=$6, status='PENDING', "updatedAt"=NOW()
               WHERE "talentProfileId"=$1 AND name=$2 RETURNING id
             )
             INSERT INTO professional_skills ("talentProfileId",name,"hourlyRate",bio,"subSkillIds",document_ids,status)
             SELECT $1,$2,$3,$4,$5,$6,'PENDING' WHERE NOT EXISTS (SELECT FROM saved)"#,
        ).bind(profile).bind(&job.name).bind(job.hourly_rate).bind(form.bio.trim())
        .bind(&job.sub_skill_ids).bind(&job.document_ids).execute(&mut *conn).await?;
    }
    Ok(())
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
    let average = (form
        .professional_skills
        .iter()
        .map(|job| job.hourly_rate)
        .sum::<f64>()
        / names.len() as f64)
        .round();
    let mut tx = begin_skill_write(&state, uid).await?;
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
    let attached = sqlx::query(
        "UPDATE pro_documents SET attached=true WHERE owner_id=$1 AND id=ANY($2)
          AND (attached OR created_at >= NOW() - interval '24 hours')",
    )
    .bind(uid)
    .bind(&uploads)
    .execute(&mut *tx)
    .await?;
    if attached.rows_affected() != uploads.len() as u64 {
        return Err(AppError::BadRequest(
            "A document is unavailable. Upload it again.".into(),
        ));
    }
    let revision: Uuid = sqlx::query_scalar(
        r#"INSERT INTO pro_registrations(user_id,full_name,location,photo_url,bio,identity_type,identity_document_id)
            VALUES ($1,$2,$3,$4,$5,$6,$7)
            ON CONFLICT(user_id) DO UPDATE SET full_name=$2,location=$3,photo_url=$4,bio=$5,
              identity_type=$6,identity_document_id=$7,revision=EXCLUDED.revision,
              submitted_at=NOW(),rejection_reason=NULL RETURNING revision"#,
    ).bind(uid).bind(form.full_name.trim()).bind(form.location.trim()).bind(photo).bind(form.bio.trim())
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
    save_jobs(&mut tx, profile, &form, &names).await?;
    sqlx::query("DELETE FROM pro_documents WHERE owner_id=$1 AND attached AND NOT(id=ANY($2))")
        .bind(uid)
        .bind(&uploads)
        .execute(&mut *tx)
        .await?;

    let previous = sqlx::query_scalar::<_, Option<String>>(
        r#"SELECT skills FROM worker_profiles WHERE "userId"=$1 FOR UPDATE"#,
    )
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .flatten();
    sqlx::query(
        r#"INSERT INTO worker_profiles ("userId",skills,"hourlyRate",bio,"verificationStatus","isActive")
           VALUES ($1,$2,$3::float8,$4,'PENDING',false)
           ON CONFLICT ("userId") DO UPDATE SET skills=$2,"hourlyRate"=$3::float8,bio=$4,
             "verificationStatus"='PENDING',"isActive"=false,"activeSkills"=NULL,"updatedAt"=NOW()"#,
    ).bind(uid).bind(names.join(",")).bind(average).bind(form.bio.trim()).execute(&mut *tx).await?;
    sqlx::query(r#"UPDATE users SET "hasWorkerProfile"=true WHERE id=$1"#)
        .bind(uid)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    crate::workers::clear_presence(&state, uid, previous).await;
    Ok(Json(
        json!({"professionalStatus":"PENDING","submitted":true,"revision":revision}),
    ))
}
