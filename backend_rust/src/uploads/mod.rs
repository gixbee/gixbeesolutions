use axum::{
    extract::{DefaultBodyLimit, Multipart, Path, State},
    http::header,
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use serde_json::{json, Value};
use sqlx::{PgConnection, Row};
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;

pub(crate) const MAX_IMAGE_UPLOAD_BYTES: usize = 5 * 1024 * 1024;

pub fn routes() -> Router<AppState> {
    Router::new()
        .route(
            "/uploads/image",
            post(upload_image).layer(DefaultBodyLimit::max(MAX_IMAGE_UPLOAD_BYTES + 65536)),
        )
        .route("/uploads/resume", post(upload_resume))
        .route("/uploads/{name}", get(public_upload))
        .route(
            "/business-verification-uploads",
            post(upload_business_document).layer(DefaultBodyLimit::max(5 * 1024 * 1024 + 65536)),
        )
        .route(
            "/hiring/seeker-resumes",
            post(upload_seeker_resume).layer(DefaultBodyLimit::max(5 * 1024 * 1024 + 64 * 1024)),
        )
        .route("/hiring/seeker-resumes/{id}", get(seeker_resume))
}

fn upload_filename(name: &str) -> AppResult<&str> {
    if name.is_empty()
        || name.len() > 100
        || name.starts_with('.')
        || !name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'-' | b'_'))
    {
        return Err(AppError::NotFound("File not found".into()));
    }
    Ok(name)
}

async fn public_upload(
    State(state): State<AppState>,
    Path(name): Path<String>,
) -> AppResult<Response> {
    let name = upload_filename(&name)?;
    let private: bool = sqlx::query_scalar(
        "SELECT EXISTS(SELECT 1 FROM private_legacy_upload_names WHERE name=$1)",
    )
    .bind(name)
    .fetch_one(&state.db)
    .await?;
    if private {
        return Err(AppError::NotFound("File not found".into()));
    }
    let bytes = read_legacy(&state, name).await?;
    let mime = mime_guess::from_path(name).first_or_octet_stream();
    Ok((
        [
            (header::CONTENT_TYPE, mime.to_string()),
            (header::X_CONTENT_TYPE_OPTIONS, "nosniff".into()),
        ],
        bytes,
    )
        .into_response())
}

async fn read_legacy(state: &AppState, name: &str) -> AppResult<Vec<u8>> {
    let path = std::path::Path::new(&state.config.uploads_dir).join(upload_filename(name)?);
    tokio::fs::read(path).await.map_err(|err| match err.kind() {
        std::io::ErrorKind::NotFound => AppError::NotFound("File not found".into()),
        _ => AppError::Internal("File could not be read".into()),
    })
}

pub(crate) fn verification_mime(bytes: &[u8]) -> AppResult<&'static str> {
    let mime = if bytes.starts_with(b"%PDF-") {
        "application/pdf"
    } else if bytes.starts_with(&[0xff, 0xd8, 0xff]) {
        "image/jpeg"
    } else if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        "image/png"
    } else if bytes.starts_with(b"RIFF") && bytes.get(8..12) == Some(b"WEBP") {
        "image/webp"
    } else {
        return Err(AppError::BadRequest(
            "Choose a PDF, JPEG, PNG or WebP file".into(),
        ));
    };
    if bytes.len() > MAX_IMAGE_UPLOAD_BYTES {
        return Err(AppError::BadRequest("File must be 5MB or smaller".into()));
    }
    Ok(mime)
}

async fn upload_business_document(
    State(state): State<AppState>,
    user: AuthUser,
    mut multipart: Multipart,
) -> AppResult<Json<Value>> {
    while let Some(field) = multipart
        .next_field()
        .await
        .map_err(|e| AppError::BadRequest(e.to_string()))?
    {
        if field.name() != Some("file") {
            continue;
        }
        let bytes = field
            .bytes()
            .await
            .map_err(|e| AppError::BadRequest(e.to_string()))?;
        let mime = verification_mime(&bytes)?;
        let id = Uuid::new_v4();
        sqlx::query(r#"INSERT INTO business_verification_uploads (id,"ownerId",mime,content) VALUES ($1,$2,$3,$4)"#)
            .bind(id).bind(Uuid::parse_str(&user.user_id)?).bind(mime).bind(bytes.as_ref())
            .execute(&state.db).await?;
        return Ok(Json(
            json!({"url":format!("/business-verification-uploads/{id}")}),
        ));
    }
    Err(AppError::BadRequest("File required".into()))
}

pub(crate) async fn validate_business_document(
    conn: &mut PgConnection,
    owner: Uuid,
    url: &str,
) -> AppResult<()> {
    let id = url
        .strip_prefix("/business-verification-uploads/")
        .and_then(|id| Uuid::parse_str(id).ok())
        .ok_or_else(|| {
            AppError::BadRequest("Upload the verification document using the current app".into())
        })?;
    let exists: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM business_verification_uploads WHERE id=$1 AND "ownerId"=$2)"#,
    ).bind(id).bind(owner).fetch_one(conn).await?;
    if !exists {
        return Err(AppError::BadRequest(
            "Choose a document uploaded to your account".into(),
        ));
    }
    Ok(())
}

pub(crate) async fn business_document(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Response> {
    // Keep ownership and the document reference stable until the assignment check finishes.
    // Transfers and reviewer assignments both take an exclusive lock on the business first.
    let mut tx = state.db.begin().await?;
    let row =
        sqlx::query(r#"SELECT "ownerId","documentUrl" FROM businesses WHERE id=$1 FOR SHARE"#)
            .bind(business)
            .fetch_optional(&mut *tx)
            .await?
            .ok_or_else(|| AppError::NotFound("Document not found".into()))?;
    let owner: Uuid = row.try_get("ownerId")?;
    if owner.to_string() != user.user_id {
        if let Some(staff) = crate::businesses::verification::reviewer(&user)? {
            crate::businesses::verification::require_assignment(&mut tx, staff, business).await?;
        }
    }
    tx.commit().await?;
    let url = row
        .try_get::<Option<String>, _>("documentUrl")?
        .ok_or_else(|| AppError::NotFound("Document not found".into()))?;
    let (mime, content) = if let Some(id) = url.strip_prefix("/business-verification-uploads/") {
        sqlx::query_as::<_, (String, Vec<u8>)>(
            r#"SELECT mime,content FROM business_verification_uploads WHERE id=$1 AND "ownerId"=$2"#,
        ).bind(Uuid::parse_str(id)?).bind(owner).fetch_optional(&state.db).await?
            .ok_or_else(|| AppError::NotFound("Document not found".into()))?
    } else {
        let name = url
            .split_once("/uploads/")
            .and_then(|(_, path)| path.split('?').next())
            .ok_or_else(|| AppError::NotFound("Document not found".into()))?;
        (
            mime_guess::from_path(name)
                .first_or_octet_stream()
                .to_string(),
            read_legacy(&state, name).await?,
        )
    };
    Ok(private_attachment(mime, content))
}

pub(crate) fn private_attachment(mime: String, content: Vec<u8>) -> Response {
    (
        [
            (header::CONTENT_TYPE, mime),
            (header::CONTENT_DISPOSITION, "attachment".into()),
            (header::CACHE_CONTROL, "private, no-store".into()),
            (header::X_CONTENT_TYPE_OPTIONS, "nosniff".into()),
        ],
        content,
    )
        .into_response()
}

async fn seeker_resume(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Response> {
    let (name, content): (String, Vec<u8>) = sqlx::query_as(
        r#"SELECT filename, content FROM seeker_resume_uploads WHERE id=$1 AND "userId"=$2"#,
    )
    .bind(id)
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Resume not available".into()))?;
    let mime = mime_guess::from_path(name).first_or_octet_stream();
    Ok(private_attachment(mime.to_string(), content))
}

async fn upload_seeker_resume(
    State(state): State<AppState>,
    user: AuthUser,
    mut multipart: Multipart,
) -> AppResult<Json<Value>> {
    while let Some(field) = multipart
        .next_field()
        .await
        .map_err(|e| AppError::BadRequest(e.to_string()))?
    {
        if field.name() != Some("file") {
            continue;
        }
        let name = field.file_name().unwrap_or("").to_owned();
        let data = field
            .bytes()
            .await
            .map_err(|e| AppError::BadRequest(e.to_string()))?;
        let extension = name
            .rsplit_once('.')
            .map(|(_, ext)| ext.to_ascii_lowercase());
        let valid = match extension.as_deref() {
            Some("pdf") => data.starts_with(b"%PDF-"),
            Some("doc") => data.starts_with(&[0xd0, 0xcf, 0x11, 0xe0]),
            Some("docx") => data.starts_with(b"PK\x03\x04"),
            Some("jpg" | "jpeg") => data.starts_with(&[0xff, 0xd8, 0xff]),
            Some("png") => data.starts_with(b"\x89PNG\r\n\x1a\n"),
            Some("webp") => data.starts_with(b"RIFF") && data.get(8..12) == Some(b"WEBP"),
            _ => false,
        };
        if !valid || name.chars().count() > 255 || data.len() > 5 * 1024 * 1024 {
            return Err(AppError::BadRequest(
                "Choose a PDF, Word document or supported image up to 5 MB".into(),
            ));
        }
        let id = Uuid::new_v4();
        sqlx::query(r#"INSERT INTO seeker_resume_uploads (id,"userId",filename,content) VALUES ($1,$2,$3,$4)"#)
            .bind(id)
            .bind(Uuid::parse_str(&user.user_id)?)
            .bind(&name)
            .bind(data.as_ref())
            .execute(&state.db)
            .await?;
        return Ok(Json(json!({ "resumeId": id, "fileName": name })));
    }
    Err(AppError::BadRequest("file required".into()))
}

async fn upload_image(
    State(state): State<AppState>,
    _user: AuthUser,
    mut multipart: Multipart,
) -> AppResult<Json<Value>> {
    while let Some(field) = multipart
        .next_field()
        .await
        .map_err(|e| AppError::BadRequest(e.to_string()))?
    {
        if field.name() == Some("file") {
            let file_name = field.file_name().map(|n| n.to_string());
            let data = field
                .bytes()
                .await
                .map_err(|e| AppError::BadRequest(e.to_string()))?;
            let ext = file_name
                .as_deref()
                .and_then(|n| n.rsplit('.').next())
                .map(|e| e.to_ascii_lowercase())
                .filter(|e| ["jpg", "jpeg", "png", "webp", "pdf"].contains(&e.as_str()))
                .ok_or_else(|| AppError::BadRequest("JPG, PNG or PDF only".into()))?;
            if data.len() > MAX_IMAGE_UPLOAD_BYTES {
                return Err(AppError::BadRequest("File must be 5MB or smaller".into()));
            }
            let filename = format!("{}.{}", Uuid::new_v4(), ext);
            let path = format!("{}/{}", state.config.uploads_dir, filename);
            write_upload(&state, &path, &data).await?;
            return Ok(Json(json!({ "url": format!("/uploads/{}", filename) })));
        }
    }
    Err(AppError::BadRequest("file required".into()))
}

async fn upload_resume(
    State(state): State<AppState>,
    _user: AuthUser,
    mut multipart: Multipart,
) -> AppResult<Json<Value>> {
    while let Some(field) = multipart
        .next_field()
        .await
        .map_err(|e| AppError::BadRequest(e.to_string()))?
    {
        if field.name() == Some("file") {
            let file_name = field.file_name().map(|n| n.to_string());
            let data = field
                .bytes()
                .await
                .map_err(|e| AppError::BadRequest(e.to_string()))?;
            let ext = file_name
                .as_deref()
                .and_then(|n| n.rsplit('.').next())
                .map(|e| e.to_ascii_lowercase())
                .filter(|e| ["pdf", "doc", "docx"].contains(&e.as_str()))
                .ok_or_else(|| AppError::BadRequest("PDF, DOC or DOCX only".into()))?;
            if data.len() > 5 * 1024 * 1024 {
                return Err(AppError::BadRequest("File must be 5MB or smaller".into()));
            }
            let stored = format!("{}.{}", Uuid::new_v4(), ext);
            let path = format!("{}/{}", state.config.uploads_dir, stored);
            write_upload(&state, &path, &data).await?;
            let mime = match ext.as_str() {
                "pdf" => "application/pdf",
                "doc" => "application/msword",
                _ => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            };
            return Ok(Json(json!({
                "fileUrl": format!("/uploads/{stored}"),
                "fileName": file_name.unwrap_or(stored),
                "mimeType": mime,
                "uploadedAt": chrono::Utc::now().to_rfc3339(),
            })));
        }
    }
    Err(AppError::BadRequest("file required".into()))
}

async fn write_upload(state: &AppState, path: &str, data: &[u8]) -> AppResult<()> {
    tokio::fs::create_dir_all(&state.config.uploads_dir)
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?;
    tokio::fs::write(path, data)
        .await
        .map_err(|e| AppError::Internal(e.to_string()))?;
    Ok(())
}
