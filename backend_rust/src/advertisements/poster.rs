use crate::{
    error::{AppError, AppResult},
    state::AppState,
};
use axum::{
    extract::{Path, Query, State},
    http::header,
    response::{IntoResponse, Response},
};
use serde::Deserialize;
use uuid::Uuid;

pub(super) const MAX_BYTES: usize = 5 * 1024 * 1024;

// Use the file signatures and container boundaries, never the multipart MIME
// type or filename. Do not accept document formats supported by /uploads.
pub(super) fn validate(bytes: &[u8]) -> AppResult<&'static str> {
    if bytes.len() > MAX_BYTES {
        return Err(AppError::BadRequest(
            "Poster must be 5 MB or smaller".into(),
        ));
    }
    if bytes.len() >= 57
        && bytes.starts_with(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR")
        && bytes.ends_with(b"\0\0\0\0IEND\xaeB\x60\x82")
        && bytes[33..].windows(4).any(|w| w == b"IDAT")
    {
        return Ok("image/png");
    }
    if bytes.len() >= 32
        && bytes.starts_with(&[0xff, 0xd8, 0xff])
        && bytes.ends_with(&[0xff, 0xd9])
        && bytes.windows(2).any(|w| w == [0xff, 0xda])
    {
        return Ok("image/jpeg");
    }
    if bytes.len() >= 26
        && bytes.starts_with(b"RIFF")
        && &bytes[8..12] == b"WEBP"
        && matches!(&bytes[12..16], b"VP8 " | b"VP8L" | b"VP8X")
        && bytes[4..8] == ((bytes.len() - 8) as u32).to_le_bytes()
    {
        return Ok("image/webp");
    }
    Err(AppError::BadRequest(
        "Choose a JPEG, PNG or WebP image".into(),
    ))
}

#[derive(Deserialize)]
pub(super) struct Version {
    v: Uuid,
}

// A poster URL is issued by the admin list or the authenticated Home feed.
// Replacing a poster also changes its version, including in mobile image caches.
pub(super) async fn get(
    State(state): State<AppState>,
    Path(id): Path<Uuid>,
    Query(version): Query<Version>,
) -> AppResult<Response> {
    let (mime, bytes) = sqlx::query_as::<_, (String, Vec<u8>)>(
        "SELECT mime, poster FROM advertisements WHERE id=$1 AND revision=$2",
    )
    .bind(id)
    .bind(version.v)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Poster not found".into()))?;
    Ok((
        [
            (header::CONTENT_TYPE, mime),
            (header::X_CONTENT_TYPE_OPTIONS, "nosniff".to_owned()),
            (
                header::CACHE_CONTROL,
                "private, max-age=3600, immutable".to_owned(),
            ),
            (
                header::CONTENT_SECURITY_POLICY,
                "default-src 'none'; sandbox".to_owned(),
            ),
        ],
        bytes,
    )
        .into_response())
}
