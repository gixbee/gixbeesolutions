mod admin;
mod feed;
mod poster;

use crate::state::AppState;
use axum::{
    extract::DefaultBodyLimit,
    routing::{get, patch, post, put},
    Router,
};
use uuid::Uuid;

pub fn routes() -> Router<AppState> {
    let upload = DefaultBodyLimit::max(poster::MAX_BYTES + 128 * 1024);
    Router::new()
        .route("/locations", get(admin::locations))
        .route(
            "/admin",
            get(admin::list).post(admin::create).layer(upload.clone()),
        )
        .route("/admin/{id}", put(admin::edit).layer(upload))
        .route("/admin/{id}/status", patch(admin::status))
        .route("/feed", get(feed::list))
        .route("/{id}/poster", get(poster::get))
        .route("/{id}/events", post(feed::record))
}

fn poster_url(id: Uuid, revision: Uuid) -> String {
    format!("/advertisements/{id}/poster?v={revision}")
}
