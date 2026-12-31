use axum::{
    extract::{Path, Query, State},
    http::HeaderMap,
    response::Response,
    routing::{get, patch, post},
    Json, Router,
};
use chrono::NaiveDate;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::common::pg::{RENTAL_ITEM_COLS, RENTAL_RESERVATION_COLS};
use crate::error::{AppError, AppResult};
use crate::middleware::auth::AuthUser;
use crate::state::AppState;

mod booking;
mod calendar;
mod fulfillment;
mod listing;
mod policy;
pub(crate) use booking::expire_owner_requests;
use calendar::ensure_available;

pub fn routes() -> Router<AppState> {
    Router::new()
        .merge(calendar::routes())
        .route("/", get(list_items).post(create_item))
        .route("/stores", get(list_stores))
        .route("/catalog", get(district_catalog))
        .route("/my-items", get(my_items))
        .route("/reservations/my", get(my_reservations))
        .route("/reservations/owner", get(owner_reservations))
        .route(
            "/reservations/{res_id}/ack/{action}",
            patch(fulfillment::acknowledge),
        )
        .route(
            "/reservations/{res_id}/advance-order",
            post(booking::advance_order),
        )
        .route("/reservations/{res_id}/otp", post(booking::verify_otp))
        .route("/reservations/{res_id}/settle", post(booking::settle))
        .route("/reservations/{res_id}/confirm", patch(confirm_reservation))
        .route("/reservations/{res_id}/reject", patch(reject_reservation))
        .route("/reservations/{res_id}/start", patch(start_reservation))
        .route(
            "/reservations/{res_id}/complete",
            patch(complete_reservation),
        )
        .route("/reservations/{res_id}/cancel", patch(cancel_reservation))
        .route("/{id}/reserve", post(create_reservation))
        .route("/{id}", get(get_item).patch(update_item))
}

#[derive(Clone, Deserialize, Default)]
struct CatalogQuery {
    lat: Option<f64>,
    lng: Option<f64>,
    #[serde(rename = "districtId")]
    district_id: Option<String>,
    #[serde(rename = "cityId", default)]
    city_id: Option<Uuid>,
    #[serde(rename = "businessId", default)]
    business_id: Option<Uuid>,
    #[serde(rename = "radiusKm", default)]
    radius_km: Option<String>,
    page: Option<u32>,
    limit: Option<u32>,
}

impl CatalogQuery {
    fn bounds(&self) -> (i64, i64) {
        let limit = self.limit.unwrap_or(100).clamp(1, 100) as i64;
        let offset = self.page.unwrap_or(1).saturating_sub(1) as i64 * limit;
        (limit, offset)
    }

    fn radius(&self) -> f64 {
        listing::parse_radius_km(self.radius_km.as_deref())
    }
}

// Haversine in km. Keep missing pins null so they sort after known pickups.
// Same-city stock remains available even if the pickup is outside the radius.
const PICKUP_DISTANCE: &str = r#"
    CASE WHEN $1::float8 IS NOT NULL AND $2::float8 IS NOT NULL
          AND i."pickupLat" BETWEEN -90 AND 90 AND i."pickupLng" BETWEEN -180 AND 180
    THEN 12742 * asin(sqrt(least(1.0,
        sin(radians(i."pickupLat"-$1)/2)^2 +
        cos(radians(i."pickupLat"))*cos(radians($1))*sin(radians(i."pickupLng"-$2)/2)^2
    ))) END"#;

fn with_distance(mut item: Value, row: &sqlx::postgres::PgRow) -> Value {
    if let Some(km) = row.get::<Option<f64>, _>("distance") {
        item["distanceKm"] = json!((km * 10.0).round() / 10.0);
    }
    item
}

fn aliased_rental_cols() -> String {
    RENTAL_ITEM_COLS
        .split(',')
        .map(|c| format!("i.{}", c.trim()))
        .collect::<Vec<_>>()
        .join(", ")
}

// Include future stock for advance requests, but stop advertising it at the
// end of the provider's final local day on every discovery path.
const PUBLIC_STOCK: &str = r#"i."isAvailable" AND
    (i."availableUntil" IS NULL OR i."availableUntil" >= (now() AT TIME ZONE 'Asia/Kolkata')::date)"#;

/// The district picker uses hiring location IDs, not city UUIDs. Return each
/// listing with its public provider card so discovery needs no per-store calls.
async fn district_catalog(
    State(state): State<AppState>,
    Query(q): Query<CatalogQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let district = q
        .district_id
        .as_deref()
        .map(str::trim)
        .filter(|id| !id.is_empty())
        .ok_or_else(|| AppError::BadRequest("Choose a delivery district".into()))?;
    let (limit, offset) = q.bounds();
    let rows = sqlx::query_scalar(&format!(
        include_str!("district_catalog.sql"),
        stock = PUBLIC_STOCK
    ))
    .bind(district)
    .bind(limit)
    .bind(offset)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows))
}

async fn list_items(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<CatalogQuery>,
) -> AppResult<Response> {
    listing::parse_pin(q.lat, q.lng)?;
    let suffix = format!(
        "items:v4:{}:{:?}:{:?}:{:?}:{:?}:{}:{:?}",
        (chrono::Utc::now() + chrono::Duration::minutes(330)).date_naive(),
        q.city_id,
        q.business_id,
        q.lat,
        q.lng,
        q.radius(),
        q.bounds(),
    );
    let if_none = headers
        .get(axum::http::header::IF_NONE_MATCH)
        .and_then(|v| v.to_str().ok());
    let db_state = state.clone();
    let query = q;
    let cached = crate::cache::read_through(
        &state,
        crate::cache::versions::Domain::PublicListings,
        &suffix,
        state.cache.public_listing_ttl_secs,
        None,
        if_none,
        || {
            let state = db_state.clone();
            Box::pin(async move {
                let items = load_list_items_uncached(&state, &query).await?;
                Ok(serde_json::Value::Array(items))
            })
        },
    )
    .await?;
    if cached.json.is_null() {
        return Ok(crate::cache::http::not_modified(&cached.etag));
    }
    Ok(crate::cache::http::json_cached(
        cached.json,
        &cached.etag,
        cached.outcome,
    ))
}

// Both item discovery and store discovery resolve the same selected city.
// Keep this outside the stock join so each service area is resolved once.
const RENTAL_COVERAGE: &str = include_str!("service_areas.sql");

async fn load_list_items_uncached(state: &AppState, q: &CatalogQuery) -> AppResult<Vec<Value>> {
    if q.lat.is_none() && q.city_id.is_none() && q.business_id.is_none() {
        return Ok(vec![]);
    }
    let (limit, offset) = q.bounds();
    let cols = aliased_rental_cols();
    // A specific store returns all its stock, ordered from the nearest pickup.
    // The public catalogue includes the chosen city, served areas and nearby pickups.
    let rows = sqlx::query(&format!(
        r#"{RENTAL_COVERAGE}, available AS (
             SELECT i.id, i."createdAt", b.serves, {PICKUP_DISTANCE} AS distance
             FROM rental_items i
             LEFT JOIN stores b ON b.id=i."businessId"
             WHERE {PUBLIC_STOCK}
               AND (i."businessId" IS NULL OR b.id IS NOT NULL)
               AND ($7::uuid IS NULL OR i."businessId"=$7)
               AND ($7 IS NOT NULL OR b.serves OR
                    i."pickupLat" BETWEEN $1-$4::float8/110 AND $1+$4/110)
           ), page AS (
             SELECT id, distance FROM available
             WHERE $7 IS NOT NULL OR serves OR distance <= $4
             ORDER BY distance NULLS LAST, "createdAt" DESC, id
             LIMIT $5 OFFSET $6
           )
           SELECT {cols}, p.distance FROM page p JOIN rental_items i ON i.id=p.id
           ORDER BY p.distance NULLS LAST, i."createdAt" DESC, i.id"#
    ))
    .bind(q.lat)
    .bind(q.lng)
    .bind(q.city_id)
    .bind(q.radius())
    .bind(limit)
    .bind(offset)
    .bind(q.business_id)
    .fetch_all(&state.db)
    .await?;
    Ok(rows
        .iter()
        .map(|row| with_distance(item_json(row), row))
        .collect())
}

async fn list_stores(
    State(state): State<AppState>,
    Query(q): Query<CatalogQuery>,
) -> AppResult<Json<Vec<Value>>> {
    listing::parse_pin(q.lat, q.lng)?;
    if q.lat.is_none() && q.city_id.is_none() {
        return Ok(Json(vec![]));
    }
    let (limit, offset) = q.bounds();
    let rows = sqlx::query(&format!(
        r#"{RENTAL_COVERAGE}, stock AS (
             SELECT i."businessId", count(*)::int AS count, min({PICKUP_DISTANCE}) AS distance
             FROM rental_items i WHERE {PUBLIC_STOCK} AND i."businessId" IS NOT NULL
             GROUP BY i."businessId"
           )
           SELECT b.id, b.name, b.location, b."cityId", b.phone, b.status::text AS status,
                  b.rental_profile->>'openingHours' AS hours, b.rental_profile->'photos' AS photos,
                  s.distance, s.count AS "itemCount"
           FROM stores b JOIN stock s ON s."businessId"=b.id
           WHERE b.serves OR s.distance <= $4::float8
           ORDER BY s.distance NULLS LAST, b."createdAt" DESC, b.id
           LIMIT $5 OFFSET $6"#
    ))
    .bind(q.lat)
    .bind(q.lng)
    .bind(q.city_id)
    .bind(q.radius())
    .bind(limit)
    .bind(offset)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|row| {
                with_distance(
                    json!({
                        "id": row.get::<Uuid, _>("id"),
                        "name": row.get::<String, _>("name"),
                        "location": row.get::<String, _>("location"),
                        "cityId": row.get::<Option<Uuid>, _>("cityId"),
                        "phone": row.try_get::<Option<String>, _>("phone").ok().flatten(),
                        "status": row.get::<String, _>("status"),
                        "itemCount": row.get::<i32, _>("itemCount"),
                        "openingHours": row.get::<Option<String>, _>("hours"),
                        "photos": row.get::<Option<Value>, _>("photos").unwrap_or_else(|| json!([])),
                    }),
                    row,
                )
            })
            .collect(),
    ))
}

#[cfg(test)]
mod discovery_tests {
    use super::*;

    #[test]
    fn rental_pages_use_the_same_bounds_for_sql_and_cache() {
        let mut q = CatalogQuery::default();
        assert_eq!(q.bounds(), (100, 0));
        q.page = Some(0);
        q.limit = Some(0);
        assert_eq!(q.bounds(), (1, 0));
        q.page = Some(3);
        q.limit = Some(21);
        assert_eq!(q.bounds(), (21, 42));
        q.limit = Some(300);
        assert_eq!(q.bounds(), (100, 200));
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct BusinessFilter {
    business_id: Option<Uuid>,
    offset: Option<i64>,
}

async fn my_items(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<BusinessFilter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT {RENTAL_ITEM_COLS} FROM rental_items WHERE "ownerId" = $1 AND ($2::uuid IS NULL OR "businessId"=$2) ORDER BY "createdAt" DESC LIMIT 100"#
    ))
    .bind(uid)
    .bind(filter.business_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows.iter().map(item_json).collect()))
}

async fn get_item(State(state): State<AppState>, Path(id): Path<String>) -> AppResult<Json<Value>> {
    let rid = Uuid::parse_str(&id)?;
    let mut tx = state.db.begin().await?;
    booking::expire_holds(&mut tx).await?;
    tx.commit().await?;
    let row = sqlx::query(&format!(
        r#"SELECT {RENTAL_ITEM_COLS} FROM rental_items i WHERE id = $1
           AND (i."businessId" IS NULL OR EXISTS (SELECT 1 FROM businesses b
           WHERE b.id=i."businessId" AND b.type='RENTAL' AND b.status='VERIFIED' AND b."deletedAt" IS NULL))"#
    ))
    .bind(rid)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Item not found".into()))?;

    let mut item = item_json(&row);
    if let Some(business) = row.get::<Option<Uuid>, _>("businessId") {
        let vendor: Option<Value> = sqlx::query_scalar(&format!(
            r#"SELECT jsonb_build_object('name', b.name, 'phone', b.phone, 'items', COALESCE((
                 SELECT jsonb_agg(a.card ORDER BY a.same_category DESC, a.added DESC, a.id)
                 FROM (
                   SELECT jsonb_build_object('id',i.id,'name',i.name,'imageUrl',i."imageUrl",
                              'hourlyRate',i."hourlyRate",'dailyRate',i."dailyRate",'rentalTerms',i."rentalTerms") AS card,
                          i.category=$3 AS same_category,i."createdAt" AS added,i.id
                   FROM rental_items i
                   WHERE i."businessId"=b.id AND i.id<>$2 AND {PUBLIC_STOCK}
                   ORDER BY same_category DESC,added DESC,i.id LIMIT 6
                 ) a
               ),'[]'::jsonb))
               FROM businesses b WHERE b.id=$1 AND b.type='RENTAL' AND b.status='VERIFIED' AND b."deletedAt" IS NULL"#
        ))
        .bind(business)
        .bind(rid)
        .bind(row.get::<String, _>("category"))
        .fetch_optional(&state.db)
        .await?;
        if let Some(vendor) = vendor {
            item["vendorName"] = vendor["name"].clone();
            item["vendorPhone"] = vendor["phone"].clone();
            item["moreFromVendor"] = vendor["items"].clone();
        }
    }
    item["bookedRanges"] = json!(calendar::public_ranges(&state, rid).await?);
    Ok(Json(item))
}

async fn create_item(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let id = Uuid::new_v4();
    let input = listing::Listing::parse(&body)?;
    let basic = crate::master_admin::plan_value(&state.db, "rental_basic_limit").await?;
    let business = input
        .business_id
        .ok_or_else(|| AppError::BadRequest("Select your verified rental business".into()))?;
    let mut tx = state.db.begin().await?;
    crate::plans::lock_account(&mut tx, uid).await?;
    validate_business(&mut tx, Some(business), uid, BusinessAccess::Link).await?;
    validate_track(&mut tx, &input).await?;
    let limit = crate::plans::capacity(&mut tx, uid, "RENTAL")
        .await?
        .unwrap_or(basic);
    let count: i64 =
        sqlx::query_scalar(r#"SELECT COUNT(*) FROM rental_items WHERE "businessId"=$1"#)
            .bind(business)
            .fetch_one(&mut *tx)
            .await?;
    crate::plans::check_limit(count, limit)?;
    if input.pickup_address.trim().is_empty() {
        return Err(AppError::BadRequest("Provide the pickup address".into()));
    }
    let pin = listing::parse_pin(input.pickup_lat, input.pickup_lng)?;
    let (pickup_lat, pickup_lng) = required_pickup_pin(pin)?;
    sqlx::query(
        r#"INSERT INTO rental_items (id, "ownerId", name, description, "imageUrl", "imageUrls", "hourlyRate", "dailyRate", "minHoursToRent", "isAvailable",
          "businessId",quantity,"pickupAddress","deliveryAvailable","deliveryFee","depositPerUnit","pickupLat","pickupLng","advanceAmount",
          "advancePercent","pickupInstructions","lateFeePerHour",condition,category,"cancellationPolicy","availableFrom","availableUntil",
          "availableWeekdays","slotStartMinute","slotEndMinute",specifications,"rentalTerms","bufferMinutes")
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $33,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27,$28,$29,$30,$31,$32)"#,
    )
    .bind(id)
    .bind(uid)
    .bind(&input.name)
    .bind(&input.description)
    .bind(&input.image_url)
    .bind(input.image_urls_json())
    .bind(input.hourly())
    .bind(input.daily())
    .bind(input.min_hours_to_rent)
    .bind(input.business_id).bind(input.quantity).bind(input.pickup_address.trim())
    .bind(input.delivery_available).bind(input.delivery()).bind(input.deposit())
    .bind(pickup_lat).bind(pickup_lng).bind(input.advance())
    .bind(input.percent()).bind(input.pickup_instructions.trim()).bind(input.late_fee())
    .bind(&input.condition).bind(&input.category).bind(&input.cancellation_policy)
    .bind(input.available_from).bind(input.available_until).bind(&input.available_weekdays)
    .bind(input.slot_start_minute).bind(input.slot_end_minute)
    .bind(json!(input.specifications))
    .bind(&input.rental_terms).bind(input.buffer_minutes).bind(input.is_available)
    .execute(&mut *tx)
    .await?;
    crate::cache::versions::bump_in_tx(&mut tx, crate::cache::versions::Domain::PublicListings)
        .await?;
    tx.commit().await?;
    get_item(State(state), Path(id.to_string())).await
}

async fn update_item(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let item_id = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let row = sqlx::query(&format!(
        r#"SELECT {RENTAL_ITEM_COLS} FROM rental_items WHERE id=$1 AND "ownerId"=$2 FOR UPDATE"#
    ))
    .bind(item_id)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Item not found".into()))?;
    let mut merged = item_json(&row);
    for key in [
        "hourlyRate",
        "dailyRate",
        "deliveryFee",
        "depositPerUnit",
        "advanceAmount",
        "advancePercent",
        "lateFeePerHour",
    ] {
        if let Some(number) = merged[key].as_str().and_then(|s| s.parse::<f64>().ok()) {
            merged[key] = json!(number);
        }
    }
    let fields = body
        .as_object()
        .ok_or_else(|| AppError::BadRequest("Invalid rental listing".into()))?;
    for (key, value) in fields {
        merged[key] = value.clone();
    }
    let input = listing::Listing::parse(&merged)?;
    let pin = listing::parse_pin(input.pickup_lat, input.pickup_lng)?;
    let (pickup_lat, pickup_lng) = required_pickup_pin(pin)?;
    if input.pickup_address.trim().is_empty() {
        return Err(AppError::BadRequest("Provide the pickup address".into()));
    }
    if input.business_id != row.get::<Option<Uuid>, _>("businessId") {
        if row.get::<Option<Uuid>, _>("businessId").is_some() || input.business_id.is_none() {
            return Err(AppError::BadRequest(
                "A listed item's business cannot be reassigned".into(),
            ));
        }
        // This legacy item is still unlinked, so a transfer cannot already be waiting for it.
        validate_business(&mut tx, input.business_id, uid, BusinessAccess::Link).await?;
    }
    if input.rental_terms != row.get::<Value, _>("rentalTerms") {
        validate_track(&mut tx, &input).await?;
    }
    if input.buffer_minutes > row.get::<i32, _>("bufferMinutes") {
        calendar::check_buffer(&mut tx, item_id, input.buffer_minutes).await?;
    }
    if input.quantity < row.get::<i32, _>("quantity") {
        let booked: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM rental_calendar_holds WHERE item_id=$1)",
        )
        .bind(item_id)
        .fetch_one(&mut *tx)
        .await?;
        if booked {
            return Err(AppError::Conflict(
                "Resolve confirmed and active rentals before reducing inventory".into(),
            ));
        }
    }
    sqlx::query(
        r#"UPDATE rental_items SET name=$1,description=$2,"imageUrl"=$3,"imageUrls"=$4,"hourlyRate"=$5,
        "dailyRate"=$6,"minHoursToRent"=$7,"isAvailable"=$8,"updatedAt"=NOW(),"businessId"=$10,
        quantity=$11,"pickupAddress"=$12,"deliveryAvailable"=$13,"deliveryFee"=$14,"depositPerUnit"=$15,
        "pickupLat"=$16,"pickupLng"=$17,"advanceAmount"=$18,"advancePercent"=$19,"pickupInstructions"=$20,
        "lateFeePerHour"=$21,condition=$22,category=$23,"cancellationPolicy"=$24,"availableFrom"=$25,
        "availableUntil"=$26,"availableWeekdays"=$27,"slotStartMinute"=$28,"slotEndMinute"=$29,specifications=$30,
        "rentalTerms"=$31,"bufferMinutes"=$32 WHERE id=$9"#,
    )
    .bind(&input.name)
    .bind(&input.description)
    .bind(&input.image_url)
    .bind(input.image_urls_json())
    .bind(input.hourly())
    .bind(input.daily())
    .bind(input.min_hours_to_rent)
    .bind(input.is_available)
    .bind(item_id)
    .bind(input.business_id).bind(input.quantity).bind(input.pickup_address.trim())
    .bind(input.delivery_available).bind(input.delivery()).bind(input.deposit())
    .bind(pickup_lat).bind(pickup_lng).bind(input.advance())
    .bind(input.percent()).bind(input.pickup_instructions.trim()).bind(input.late_fee())
    .bind(&input.condition).bind(&input.category).bind(&input.cancellation_policy)
    .bind(input.available_from).bind(input.available_until).bind(&input.available_weekdays)
    .bind(input.slot_start_minute).bind(input.slot_end_minute)
    .bind(json!(input.specifications))
    .bind(&input.rental_terms).bind(input.buffer_minutes)
    .execute(&mut *tx)
    .await?;
    crate::cache::versions::bump_in_tx(&mut tx, crate::cache::versions::Domain::PublicListings)
        .await?;
    tx.commit().await?;
    get_item(State(state), Path(id)).await
}

#[derive(Deserialize)]
struct ReserveBody {
    pricingMode: Option<String>,
    nightHalt: Option<bool>,
    #[serde(default, rename = "licenceConfirmed")]
    licence_confirmed: bool,
    tripType: Option<String>,
    startTime: String,
    endTime: String,
    #[serde(default = "one")]
    quantity: i32,
    #[serde(default = "pickup")]
    fulfillment: String,
    #[serde(default)]
    deliveryAddress: String,
}
fn one() -> i32 {
    1
}
fn pickup() -> String {
    "PICKUP".into()
}

async fn create_reservation(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<ReserveBody>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let item_id = Uuid::parse_str(&id)?;
    let res_id = Uuid::new_v4();
    let (start, end) = policy::parse_window(&body.startTime, &body.endTime, chrono::Utc::now())?;
    let mut tx = state.db.begin().await?;

    let item = sqlx::query(&format!(
        r#"SELECT {RENTAL_ITEM_COLS} FROM rental_items WHERE id = $1 FOR UPDATE"#
    ))
    .bind(item_id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Item not found".into()))?;

    let owner_id = item.get::<Uuid, _>("ownerId");
    validate_business(
        &mut tx,
        item.get("businessId"),
        owner_id,
        BusinessAccess::LockedItem,
    )
    .await?;
    if owner_id == uid {
        return Err(AppError::BadRequest(
            "You cannot reserve your own item.".into(),
        ));
    }
    calendar::check_window(&item, start, end)?;

    let hourly = item
        .try_get::<rust_decimal::Decimal, _>("hourlyRate")
        .ok()
        .unwrap_or_default();
    let daily = item
        .try_get::<Option<rust_decimal::Decimal>, _>("dailyRate")
        .ok()
        .flatten();
    if body.quantity < 1
        || body.quantity > item.get::<i32, _>("quantity")
        || !["PICKUP", "DELIVERY"].contains(&body.fulfillment.as_str())
    {
        return Err(AppError::BadRequest(
            "Select an available quantity and pickup or delivery".into(),
        ));
    }
    if body.fulfillment == "DELIVERY"
        && (!item.get::<bool, _>("deliveryAvailable")
            || body.deliveryAddress.trim().is_empty()
            || body.deliveryAddress.len() > 2000)
    {
        return Err(AppError::BadRequest(
            "Delivery requires an address and an item offering delivery".into(),
        ));
    }
    let terms = item.get::<Value, _>("rentalTerms");
    let night_halt = body.nightHalt.unwrap_or(false);
    let vehicle = terms["track"] == "vehicle";
    let self_drive = vehicle && terms["rentalMode"] == "self_drive";
    if self_drive && !body.licence_confirmed {
        return Err(AppError::BadRequest(
            "Confirm that you meet the owner's self-drive licence requirements".into(),
        ));
    }
    if (night_halt && (!vehicle || self_drive))
        || body
            .tripType
            .as_deref()
            .is_some_and(|trip| !vehicle || !matches!(trip, "local" | "outstation"))
    {
        return Err(AppError::BadRequest("Invalid vehicle trip options".into()));
    }
    let unit = if terms["track"].is_string() {
        policy::package_price(
            &terms,
            body.pricingMode.as_deref().unwrap_or(""),
            (end - start).num_milliseconds(),
            night_halt,
        )?
    } else {
        policy::price(start, end, hourly, daily, item.get("minHoursToRent"))?
    };
    let rent = unit * rust_decimal::Decimal::from(body.quantity);
    let deposit = item.get::<rust_decimal::Decimal, _>("depositPerUnit")
        * rust_decimal::Decimal::from(body.quantity);
    let delivery = if body.fulfillment == "DELIVERY" {
        item.get::<rust_decimal::Decimal, _>("deliveryFee")
    } else {
        rust_decimal::Decimal::ZERO
    };
    let total = rent + deposit + delivery;
    if total > rust_decimal::Decimal::from(99_999_999) {
        return Err(AppError::BadRequest(
            "Rental total is outside the supported range".into(),
        ));
    }
    let address = if body.fulfillment == "DELIVERY" {
        body.deliveryAddress.trim().to_string()
    } else {
        item.get::<String, _>("pickupAddress")
    };
    let cancel_policy = item
        .try_get::<String, _>("cancellationPolicy")
        .unwrap_or_else(|_| "FLEXIBLE".into());
    let breakdown = json!({"unitRental":unit,"rent":rent,"delivery":delivery,"deposit":deposit,"total":total,
        "itemName":item.get::<String,_>("name"),"depositTerms":policy::deposit_terms(&cancel_policy),
        "rentalTerms": terms, "bufferMinutes":item.get::<i32,_>("bufferMinutes"),
        "pricingMode": body.pricingMode, "nightHalt":night_halt,"tripType":body.tripType,
        "cancellationPolicy":cancel_policy,
        "lateFeePerHour":item.try_get::<rust_decimal::Decimal,_>("lateFeePerHour").unwrap_or_default()});
    ensure_available(
        &mut tx,
        item_id,
        start.naive_utc(),
        end.naive_utc(),
        body.quantity,
        item.get("quantity"),
        None,
    )
    .await?;

    let listed = item
        .try_get::<rust_decimal::Decimal, _>("advanceAmount")
        .unwrap_or(rust_decimal::Decimal::ZERO)
        * rust_decimal::Decimal::from(body.quantity);
    let percent = item
        .try_get::<rust_decimal::Decimal, _>("advancePercent")
        .unwrap_or(rust_decimal::Decimal::ZERO);
    let advance = if booking::gateway_configured(&state) {
        booking::advance_due(listed, percent, total)
    } else {
        rust_decimal::Decimal::ZERO
    };
    let remaining = (total - advance).max(rust_decimal::Decimal::ZERO);
    let pay_now = advance >= rust_decimal::Decimal::ONE;
    let (status, payment_status, hold_expires) = if pay_now {
        (
            "TEMP_HOLD",
            "PAYMENT_PENDING",
            Some(booking::hold_deadline(chrono::Utc::now())),
        )
    } else {
        ("PENDING_OWNER_CONFIRMATION", "NONE", None)
    };
    let mut breakdown = breakdown;
    if self_drive {
        breakdown["licenceConfirmed"] = json!(true);
    }
    breakdown["advance"] = json!(advance);
    breakdown["remaining"] = json!(remaining);
    breakdown["holdMinutes"] = json!(booking::HOLD_MINUTES);

    sqlx::query(
        r#"INSERT INTO rental_reservations (id, "itemId", "renterId", "startTime", "endTime", "totalPrice", status,
          quantity,fulfillment,"fulfillmentAddress","priceBreakdown","paymentStatus","holdExpiresAt","advanceAmount","remainingAmount")
           VALUES ($1, $2, $3, $4, $5, $6, $7::rental_reservations_status_enum,$8,$9,$10,$11,$12,$13,$14,$15)"#,
    )
    .bind(res_id)
    .bind(item_id)
    .bind(uid)
    .bind(start.naive_utc())
    .bind(end.naive_utc())
    .bind(total)
    .bind(status)
    .bind(body.quantity).bind(&body.fulfillment).bind(address).bind(breakdown)
    .bind(payment_status)
    .bind(hold_expires)
    .bind(advance)
    .bind(remaining)
    .execute(&mut *tx)
    .await?;
    if status == "PENDING_OWNER_CONFIRMATION" {
        crate::outbox::notify(
            &mut tx,
            res_id,
            owner_id,
            "New rental request",
            "A customer requested your item. Review its dates and confirm availability.",
            json!({"type":"rental_request","reservationId":res_id,"audience":"owner"}),
        )
        .await?;
    }
    tx.commit().await?;

    let row = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1"#
    ))
    .bind(res_id)
    .fetch_one(&state.db)
    .await?;
    Ok(Json(reservation_json_view(
        &row,
        Some(ReservationView::Renter),
    )))
}

async fn my_reservations(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<BusinessFilter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    booking::expire_holds(&mut tx).await?;
    tx.commit().await?;
    let rows = sqlx::query(
        r#"SELECT r.*,r.status::text AS status,
            to_jsonb(i) || jsonb_build_object('businessName', b.name) AS item
            FROM rental_reservations r JOIN rental_items i ON i.id=r."itemId"
            LEFT JOIN businesses b ON b.id=i."businessId"
            WHERE r."renterId" = $1 ORDER BY r."createdAt" DESC, r.id DESC LIMIT 50 OFFSET $2"#,
    )
    .bind(uid)
    .bind(filter.offset.unwrap_or(0).max(0))
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|r| reservation_json_view(r, Some(ReservationView::Renter)))
            .collect(),
    ))
}

async fn owner_reservations(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<BusinessFilter>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    booking::expire_holds(&mut tx).await?;
    tx.commit().await?;
    let rows = sqlx::query(&format!(
        r#"SELECT r.*,r.status::text AS status,
            to_jsonb(i) AS item, jsonb_build_object('id',u.id,'name',u.name,'phoneLast4',right(u."phoneNumber",4)) AS renter
           FROM rental_reservations r
           JOIN rental_items i ON i.id = r."itemId"
           JOIN users u ON u.id = r."renterId"
           WHERE i."ownerId" = $1 AND ($2::uuid IS NULL OR i."businessId"=$2)
           ORDER BY r."createdAt" DESC, r.id DESC LIMIT 100 OFFSET $3"#
    ))
    .bind(uid)
    .bind(filter.business_id)
    .bind(filter.offset.unwrap_or(0).max(0))
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|r| reservation_json_view(r, Some(ReservationView::Owner)))
            .collect(),
    ))
}
async fn confirm_reservation(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
) -> AppResult<Json<Value>> {
    update_reservation_status(&state, &user, &res_id, "CONFIRMED", None).await
}

#[derive(Deserialize)]
struct Cancellation {
    note: Option<String>,
}

// Older apps send either an empty body or JSON null for these actions.
fn cancellation_note(body: &[u8]) -> AppResult<Option<String>> {
    if body.is_empty() {
        return Ok(None);
    }
    serde_json::from_slice::<Option<Cancellation>>(body)
        .map(|value| value.and_then(|c| c.note))
        .map_err(|_| AppError::BadRequest("Invalid cancellation details".into()))
}

async fn reject_reservation(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
    body: axum::body::Bytes,
) -> AppResult<Json<Value>> {
    update_reservation_status(
        &state,
        &user,
        &res_id,
        "REJECTED",
        cancellation_note(&body)?,
    )
    .await
}

async fn start_reservation(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
) -> AppResult<Json<Value>> {
    fulfillment::change(&state, &user, &res_id, "handover").await
}

async fn complete_reservation(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
) -> AppResult<Json<Value>> {
    fulfillment::change(&state, &user, &res_id, "return").await
}

async fn cancel_reservation(
    State(state): State<AppState>,
    user: AuthUser,
    Path(res_id): Path<String>,
    body: axum::body::Bytes,
) -> AppResult<Json<Value>> {
    update_reservation_status(
        &state,
        &user,
        &res_id,
        "CANCELLED",
        cancellation_note(&body)?,
    )
    .await
}

async fn update_reservation_status(
    state: &AppState,
    user: &AuthUser,
    res_id: &str,
    status: &str,
    note: Option<String>,
) -> AppResult<Json<Value>> {
    let note = note.as_deref().map(str::trim).filter(|s| !s.is_empty());
    if note.is_some_and(|s| s.chars().count() > 300) {
        return Err(AppError::BadRequest(
            "Use at most 300 characters for the reason".into(),
        ));
    }
    let rid = Uuid::parse_str(res_id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    // Every decision takes the item lock before the reservation lock. This
    // serializes confirm/cancel/start/return with reserve and competing confirms.
    let item = sqlx::query(
        r#"SELECT i.id, i."ownerId", i."isAvailable",i.quantity,i."businessId",i."cancellationPolicy" FROM rental_items i
        JOIN rental_reservations r ON r."itemId" = i.id WHERE r.id = $1 FOR UPDATE OF i"#,
    )
    .bind(rid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Reservation not found".into()))?;
    booking::expire_holds(&mut tx).await?;
    let reservation = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1 FOR UPDATE"#
    ))
    .bind(rid)
    .fetch_one(&mut *tx)
    .await?;
    let prior_status: String = reservation.get("status");
    let owner = item.get::<Uuid, _>("ownerId") == uid;
    let renter = reservation.get::<Uuid, _>("renterId") == uid;
    sqlx::query("SELECT set_config('gixbee.rental_actor',$1,true)")
        .bind(if owner { "Owner" } else { "Customer" })
        .execute(&mut *tx)
        .await?;
    if owner
        && status == "REJECTED"
        && prior_status == "REJECTED"
        && reservation.get::<Value, _>("priceBreakdown")["cancellationReason"] == "OWNER_REJECTED"
    {
        tx.commit().await?;
        return Ok(Json(reservation_json_view(
            &reservation,
            Some(ReservationView::Owner),
        )));
    }
    if renter
        && status == "CANCELLED"
        && prior_status == "CANCELLED"
        && reservation
            .get::<Value, _>("priceBreakdown")
            .get("cancellationRefund")
            .is_some()
    {
        tx.commit().await?;
        return Ok(Json(reservation_json_view(
            &reservation,
            Some(ReservationView::Renter),
        )));
    }
    policy::transition(&prior_status, status, owner, renter)?;
    if matches!(
        prior_status.as_str(),
        "PENDING" | "PENDING_OWNER_CONFIRMATION"
    ) && reservation
        .get::<Option<chrono::DateTime<chrono::Utc>>, _>("ownerConfirmationDueAt")
        .is_some_and(|due| due <= chrono::Utc::now())
    {
        return Err(AppError::Conflict(
            "The owner's response window has ended".into(),
        ));
    }
    let refund_on_rejection =
        status == "REJECTED" && reservation.get::<String, _>("paymentStatus") == "ADVANCE_PAID";
    if status == "CONFIRMED" {
        validate_business(
            &mut tx,
            item.get("businessId"),
            item.get("ownerId"),
            BusinessAccess::LockedItem,
        )
        .await?;
        if !item.get::<bool, _>("isAvailable") {
            return Err(AppError::Conflict(
                "This item is no longer available".into(),
            ));
        }
        let start = reservation.get::<chrono::NaiveDateTime, _>("startTime");
        let end = reservation.get::<chrono::NaiveDateTime, _>("endTime");
        if end <= chrono::Utc::now().naive_utc() {
            return Err(AppError::Conflict("This reservation has expired".into()));
        }
        ensure_available(
            &mut tx,
            item.get("id"),
            start,
            end,
            reservation.get("quantity"),
            item.get("quantity"),
            Some(rid),
        )
        .await?;
    }
    if status == "CANCELLED"
        && (reservation
            .get::<Option<chrono::DateTime<chrono::Utc>>, _>("ownerHandedOverAt")
            .is_some()
            || reservation
                .get::<Option<chrono::DateTime<chrono::Utc>>, _>("renterCollectedAt")
                .is_some())
    {
        return Err(AppError::Conflict(
            "Handover has begun. Record the return to close this rental".into(),
        ));
    }
    if status == "CONFIRMED" {
        let changed = sqlx::query(
            r#"UPDATE rental_reservations
               SET status = $1::rental_reservations_status_enum,
                   "handoverOtp" = $3,
                   "returnOtp" = $4,
                   "holdExpiresAt" = NULL,
                   "updatedAt" = NOW()
               WHERE id = $2 AND ("ownerConfirmationDueAt" IS NULL OR "ownerConfirmationDueAt">clock_timestamp())"#,
        )
        .bind(status)
        .bind(rid)
        .bind(booking::otp())
        .bind(booking::otp())
        .execute(&mut *tx)
        .await?;
        if changed.rows_affected() == 0 {
            return Err(AppError::Conflict(
                "The owner's response window has ended".into(),
            ));
        }
    } else if status == "REJECTED" {
        let changed = sqlx::query(
            r#"UPDATE rental_reservations SET status='REJECTED',"updatedAt"=NOW(),
                 "priceBreakdown"=COALESCE("priceBreakdown",'{}'::jsonb)
                   || jsonb_build_object('cancellationReason','OWNER_REJECTED','cancellationNote',$3::text)
                   || CASE WHEN $2 THEN jsonb_build_object('refundStatus','REFUND_REQUIRED')
                           ELSE '{}'::jsonb END
               WHERE id=$1 AND status IN ('PENDING','PENDING_OWNER_CONFIRMATION')
                 AND ("ownerConfirmationDueAt" IS NULL OR "ownerConfirmationDueAt">clock_timestamp())"#,
        ).bind(rid).bind(refund_on_rejection).bind(note).execute(&mut *tx).await?;
        if changed.rows_affected() == 0 {
            return Err(AppError::Conflict(
                "The owner's response window has ended".into(),
            ));
        }
        if refund_on_rejection {
            booking::enqueue_advance_refund(&mut tx, rid).await?;
        }
    } else if status == "CANCELLED" {
        let mut breakdown = reservation.get::<Value, _>("priceBreakdown");
        let policy = breakdown["cancellationPolicy"]
            .as_str()
            .map(str::to_owned)
            .or_else(|| item.try_get::<String, _>("cancellationPolicy").ok())
            .unwrap_or_else(|| "FLEXIBLE".into());
        let start = reservation
            .get::<chrono::NaiveDateTime, _>("startTime")
            .and_utc();
        let advance = booking::paid_advance(&reservation);
        let refund = if owner {
            advance
        } else {
            policy::cancel_refund(&policy, &prior_status, start, chrono::Utc::now(), advance)
        };
        let automatic_refund = refund > rust_decimal::Decimal::ZERO;
        if let Some(obj) = breakdown.as_object_mut() {
            obj.insert("cancellationRefund".into(), json!(refund));
            obj.insert("cancellationPolicy".into(), json!(policy));
            obj.insert("cancellationNote".into(), json!(note));
            obj.insert(
                "cancellationReason".into(),
                json!(if owner {
                    "OWNER_CANCELLED"
                } else {
                    "RENTER_CANCELLED"
                }),
            );
            if automatic_refund {
                obj.insert("refundStatus".into(), json!("REFUND_REQUIRED"));
            }
        }
        sqlx::query(
            r#"UPDATE rental_reservations
               SET status = $1::rental_reservations_status_enum,
                   "priceBreakdown" = $3,
                   "updatedAt" = NOW()
               WHERE id = $2"#,
        )
        .bind(status)
        .bind(rid)
        .bind(breakdown)
        .execute(&mut *tx)
        .await?;
        if automatic_refund {
            booking::enqueue_advance_refund(&mut tx, rid).await?;
        }
    } else {
        sqlx::query(r#"UPDATE rental_reservations SET status = $1::rental_reservations_status_enum, "updatedAt" = NOW() WHERE id = $2"#)
            .bind(status)
            .bind(rid)
            .execute(&mut *tx)
            .await?;
    }
    let row = sqlx::query(&format!(
        r#"SELECT {RENTAL_RESERVATION_COLS} FROM rental_reservations WHERE id = $1"#
    ))
    .bind(rid)
    .fetch_one(&mut *tx)
    .await?;
    let recipient = if !owner {
        item.get("ownerId")
    } else {
        reservation.get("renterId")
    };
    let message = match status {
        "REJECTED" if refund_on_rejection => {
            "The shop declined your rental request. Your advance refund has been queued."
                .to_string()
        }
        "REJECTED" => "The shop declined your rental request.".to_string(),
        _ => format!("Your rental is now {}.", status.to_lowercase()),
    };
    crate::outbox::notify(
        &mut tx,
        rid,
        recipient,
        "Rental status update",
        &message,
        json!({"type":"rental_status","reservationId":rid,"status":status,"audience":if owner {"renter"} else {"owner"}}),
    )
    .await?;
    tx.commit().await?;
    let view = if item.get::<Uuid, _>("ownerId") == uid {
        ReservationView::Owner
    } else {
        ReservationView::Renter
    };
    Ok(Json(reservation_json_view(&row, Some(view))))
}

fn item_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "ownerId": row.get::<Uuid, _>("ownerId").to_string(),
        "businessId": row.get::<Option<Uuid>,_>("businessId"),
        "quantity": row.get::<i32,_>("quantity"),
        "pickupAddress": row.get::<String,_>("pickupAddress"),
        "deliveryAvailable": row.get::<bool,_>("deliveryAvailable"),
        "deliveryFee": row.get::<rust_decimal::Decimal,_>("deliveryFee"),
        "depositPerUnit": row.get::<rust_decimal::Decimal,_>("depositPerUnit"),
        "advanceAmount": row.try_get::<rust_decimal::Decimal,_>("advanceAmount").unwrap_or(rust_decimal::Decimal::ZERO),
        "advancePercent": row.try_get::<rust_decimal::Decimal,_>("advancePercent").unwrap_or(rust_decimal::Decimal::ZERO),
        "pickupInstructions": row.try_get::<String,_>("pickupInstructions").unwrap_or_default(),
        "lateFeePerHour": row.try_get::<rust_decimal::Decimal,_>("lateFeePerHour").unwrap_or(rust_decimal::Decimal::ZERO),
        "condition": row.try_get::<String,_>("condition").unwrap_or_else(|_| "GOOD".into()),
        "category": row.try_get::<String,_>("category").unwrap_or_else(|_| "OTHER".into()),
        "cancellationPolicy": row.try_get::<String,_>("cancellationPolicy").unwrap_or_else(|_| "FLEXIBLE".into()),
        "availableFrom": row.try_get::<Option<NaiveDate>,_>("availableFrom").ok().flatten().map(|d| d.to_string()),
        "availableUntil": row.try_get::<Option<NaiveDate>,_>("availableUntil").ok().flatten().map(|d| d.to_string()),
        "availableWeekdays": row.try_get::<Vec<i16>,_>("availableWeekdays").unwrap_or_else(|_| vec![1, 2, 3, 4, 5, 6, 7]),
        "slotStartMinute": row.try_get::<Option<i32>,_>("slotStartMinute").ok().flatten(),
        "slotEndMinute": row.try_get::<Option<i32>,_>("slotEndMinute").ok().flatten(),
        "pickupLat": row.try_get::<Option<f64>, _>("pickupLat").ok().flatten(),
        "pickupLng": row.try_get::<Option<f64>, _>("pickupLng").ok().flatten(),
        "name": row.get::<String, _>("name"),
        "description": row.get::<Option<String>, _>("description"),
        "specifications": row.try_get::<Value, _>("specifications").unwrap_or_else(|_| json!([])),
        "imageUrl": row.get::<Option<String>, _>("imageUrl"),
        "imageUrls": row.try_get::<Value, _>("imageUrls").ok().unwrap_or_else(|| json!([])),
        "hourlyRate": row.get::<rust_decimal::Decimal, _>("hourlyRate"),
        "dailyRate": row.try_get::<Option<rust_decimal::Decimal>, _>("dailyRate").ok().flatten(),
        "minHoursToRent": row.get::<i32, _>("minHoursToRent"),
        "isAvailable": row.get::<bool, _>("isAvailable"),
        "rentalTerms": row.get::<Value,_>("rentalTerms"),
        "bufferMinutes":row.get::<i32,_>("bufferMinutes"),
        "createdAt": crate::common::pg::date_json(row,"createdAt"),
        "updatedAt": crate::common::pg::date_json(row,"updatedAt"),
    })
}

pub(super) enum ReservationView {
    Renter,
    Owner,
}

fn reservation_json(row: &sqlx::postgres::PgRow) -> Value {
    reservation_json_view(row, None)
}

pub(super) fn reservation_json_view(
    row: &sqlx::postgres::PgRow,
    view: Option<ReservationView>,
) -> Value {
    let mut value = json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "itemId": row.get::<Uuid, _>("itemId").to_string(),
        "renterId": row.get::<Uuid, _>("renterId").to_string(),
        "startTime": crate::common::pg::date_json(row, "startTime"),
        "endTime": crate::common::pg::date_json(row, "endTime"),
        "totalPrice": row.try_get::<rust_decimal::Decimal, _>("totalPrice").ok(),
        "status": row.get::<String, _>("status"),
        "createdAt": crate::common::pg::date_json(row,"createdAt"),
        "item": row.try_get::<Value,_>("item").ok(),
        "renter": row.try_get::<Value,_>("renter").ok(),
        "quantity":row.get::<i32,_>("quantity"),"fulfillment":row.get::<String,_>("fulfillment"),
        "fulfillmentAddress":row.get::<String,_>("fulfillmentAddress"),"priceBreakdown":row.get::<Value,_>("priceBreakdown"),
        "ownerHandedOverAt":crate::common::pg::date_json(row,"ownerHandedOverAt"),
        "renterCollectedAt":crate::common::pg::date_json(row,"renterCollectedAt"),
        "ownerReturnedAt":crate::common::pg::date_json(row,"ownerReturnedAt"),
        "renterReturnedAt":crate::common::pg::date_json(row,"renterReturnedAt"),
        "ownerPaidAt":crate::common::pg::date_json(row,"ownerPaidAt"),"renterPaidAt":crate::common::pg::date_json(row,"renterPaidAt"),
        "ownerRefundedAt":crate::common::pg::date_json(row,"ownerRefundedAt"),"renterRefundedAt":crate::common::pg::date_json(row,"renterRefundedAt"),
        "paymentStatus": row.try_get::<String,_>("paymentStatus").ok().or_else(|| row.try_get::<Option<String>,_>("paymentStatus").ok().flatten()),
        "holdExpiresAt": crate::common::pg::date_json(row,"holdExpiresAt"),
        "ownerConfirmationDueAt": crate::common::pg::date_json(row,"ownerConfirmationDueAt"),
        "advanceAmount": row.try_get::<rust_decimal::Decimal,_>("advanceAmount").ok(),
        "remainingAmount": row.try_get::<rust_decimal::Decimal,_>("remainingAmount").ok(),
        "lateFee": row.try_get::<rust_decimal::Decimal,_>("lateFee").ok(),
        "damageAmount": row.try_get::<rust_decimal::Decimal,_>("damageAmount").ok(),
    });
    if view.is_some() {
        value["code"] = json!(row.try_get::<String, _>("requestCode").ok());
    }
    if matches!(view, Some(ReservationView::Owner)) {
        value["audit"] = json!(row.try_get::<Value, _>("rentalAudit").ok());
    }
    if matches!(view, Some(ReservationView::Renter)) {
        value["handoverOtp"] = json!(row
            .try_get::<Option<String>, _>("handoverOtp")
            .ok()
            .flatten());
        value["returnOtp"] = json!(row.try_get::<Option<String>, _>("returnOtp").ok().flatten());
    }
    value
}

/// A service city is never a pickup pin.
fn required_pickup_pin(pin: Option<(f64, f64)>) -> AppResult<(f64, f64)> {
    pin.filter(|p| *p != (0.0, 0.0))
        .ok_or_else(|| AppError::BadRequest("Pin the exact pickup location".into()))
}

enum BusinessAccess {
    Link,
    LockedItem,
}

async fn validate_track(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    input: &listing::Listing,
) -> AppResult<()> {
    if let (Some(id), Some(track)) = (input.business_id, input.rental_terms["track"].as_str()) {
        let mismatch = sqlx::query_scalar::<_,bool>(
            "SELECT EXISTS(SELECT 1 FROM businesses WHERE id=$1 AND specialty IN ('vehicle','equipment') AND specialty<>$2)")
            .bind(id).bind(track).fetch_one(&mut **tx).await?;
        if mismatch {
            return Err(AppError::BadRequest(
                "Choose a listing matching the rental business type".into(),
            ));
        }
    }
    Ok(())
}

async fn validate_business(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    id: Option<Uuid>,
    owner: Uuid,
    access: BusinessAccess,
) -> AppResult<()> {
    if let Some(id) = id {
        // Transfers lock the business before its items. Never reverse that order on reservations.
        let lock = match access {
            BusinessAccess::Link => "FOR SHARE",
            BusinessAccess::LockedItem => "",
        };
        let business = sqlx::query_scalar::<_, Uuid>(&format!(
            r#"SELECT id FROM businesses WHERE id=$1 AND "ownerId"=$2
               AND type='RENTAL' AND status='VERIFIED' AND "deletedAt" IS NULL {lock}"#
        ))
        .bind(id)
        .bind(owner)
        .fetch_optional(&mut **tx)
        .await?;
        if business.is_none() {
            return Err(AppError::Forbidden(
                "A verified rental business on your account is required".into(),
            ));
        }
    }
    Ok(())
}
