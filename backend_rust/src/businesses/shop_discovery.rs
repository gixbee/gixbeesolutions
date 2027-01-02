//! Customer view of verified shops, including listings without offers.
use super::{AppResult, AppState, AuthUser, Deserialize, Json, Query, State, Uuid, Value};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Filters {
    district_id: Option<String>,
    location_id: Option<String>,
    city_id: Option<Uuid>,
    business_id: Option<Uuid>,
    #[serde(default)]
    has_pin: bool,
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filters): Query<Filters>,
) -> AppResult<Json<Value>> {
    let use_saved = !filters.has_pin
        && filters.location_id.is_none()
        && filters.city_id.is_none()
        && filters.district_id.is_none();
    let feed = sqlx::query_scalar(include_str!("shop_discovery.sql"))
        .bind(Uuid::parse_str(&user.user_id)?)
        .bind(filters.district_id)
        .bind(filters.location_id)
        .bind(filters.city_id)
        .bind(filters.business_id)
        .bind(use_saved)
        .fetch_one(&state.db)
        .await?;
    Ok(Json(feed))
}
