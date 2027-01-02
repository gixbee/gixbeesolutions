use axum::{
    extract::{Path, Query, State},
    routing::{get, patch, post},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::common::pg::BUSINESS_COLS;
use crate::error::{AppError, AppResult};
use crate::hiring::ELIGIBLE_EMPLOYERS;
use crate::middleware::auth::AuthUser;
use crate::state::AppState;

mod archive;
mod hiring_admin;
mod operator_hiring;
pub(crate) mod operator_rentals;
mod operators;
mod ownership_transfer;
mod rental_details;
mod transfer_otp;
mod transfer_records;
pub(crate) mod verification;

pub(crate) mod service_plans;
mod service_schedule;
mod shop_claims;
mod shop_discovery;
mod shop_flow;
mod shop_plans;
mod shop_profile;
mod subscription_admin;
pub(crate) use service_schedule::require_schedule_access;

// Dashboard thumbnails are listing photos only. Verification documents are private.
const LISTING_COVER: &str = r#"CASE WHEN businesses.type='SHOP' THEN businesses.shop_photos[1]
    WHEN businesses.type='RENTAL' THEN businesses.rental_profile->'photos'->>0 ELSE (SELECT h."coverImageUrl" FROM business_halls h
    WHERE h."businessId"=businesses.id AND h."archivedAt" IS NULL
      AND h."listingActive" AND NULLIF(btrim(h."coverImageUrl"), '') IS NOT NULL
    ORDER BY h."hallNumber", h.id LIMIT 1) END"#;

/// An invalidation hint, never an access grant. Only send after committing the
/// change. A slow or disconnected device must not block the HTTP response.
pub(crate) fn business_changed(
    state: &AppState,
    business: Uuid,
    users: impl IntoIterator<Item = Uuid>,
) {
    use futures::StreamExt;
    let recipients: std::collections::HashSet<_> = users.into_iter().collect();
    if recipients.is_empty() {
        return;
    }
    let realtime = state.realtime.clone();
    tokio::spawn(
        futures::stream::iter(recipients).for_each_concurrent(8, move |uid| {
            let realtime = realtime.clone();
            async move {
                let _ = tokio::time::timeout(
                    crate::redis::OPTIONAL_REDIS_TIMEOUT,
                    realtime.emit_to_user(
                        &uid.to_string(),
                        "business_status",
                        &json!({"businessId":business}),
                    ),
                )
                .await;
            }
        }),
    );
}

// Keep the agency model available for a later rollout. Unknown kinds always fail closed.
pub(crate) const STAFFING_ENABLED: bool = false;

pub(crate) fn employer_kind_enabled(kind: &str) -> bool {
    kind == "DIRECT" || (STAFFING_ENABLED && kind == "STAFFING")
}

pub(crate) const OFFERS_CATERING: &str = r#"(b.type='SERVICE'
    AND (COALESCE(b."serviceType"::text='CATERING',false)
    OR COALESCE(b."eventServices" ? 'CATERING',false)))"#;

pub(crate) const OFFERS_DECORATION_OR_MAKEUP: &str = r#"(b.type='SERVICE'
    AND (COALESCE(b."serviceType"::text='DECORATION',false)
    OR COALESCE(b."eventServices" ?| ARRAY['DECORATION','MAKEUP'],false)))"#;

// Legacy listings may only have serviceType. A hall can also be one of
// several services, even when another category is the primary label.
pub(crate) const OFFERS_HALL: &str = r#"(b.type='SERVICE'
    AND (COALESCE(b."serviceType"::text='HALL',false)
    OR COALESCE(b."eventServices" ? 'HALL',false)))"#;

// Only hall-only listings use venue blocks on the general calendar. Mixed
// businesses manage their hall blocks separately from vendor availability.
fn venue_calendar_sql() -> String {
    format!(
        r#"({OFFERS_HALL} AND COALESCE(b."serviceType"::text, 'HALL')='HALL'
            AND (COALESCE(b."eventServices", '[]'::jsonb) - 'HALL')='[]'::jsonb)"#
    )
}

pub(crate) fn require_service_verification(
    status: &str,
    offers_catering: bool,
    offers_hall: bool,
    offers_decoration_or_makeup: bool,
) -> AppResult<()> {
    if offers_hall {
        crate::halls::require_hall_verification(status)?;
    }
    if offers_catering && status != "VERIFIED" {
        return Err(AppError::Forbidden(
            "Catering management is available after business verification".into(),
        ));
    }
    if offers_decoration_or_makeup && status != "VERIFIED" {
        return Err(AppError::Forbidden(
            "Service management is available after business verification".into(),
        ));
    }
    Ok(())
}

pub fn routes() -> Router<AppState> {
    Router::new()
        .merge(operator_hiring::routes())
        .merge(ownership_transfer::routes())
        .merge(operator_rentals::routes())
        .merge(subscription_admin::routes())
        .merge(shop_plans::routes())
        .route(
            "/{id}/shop-profile",
            get(shop_profile::get_profile).patch(shop_profile::update),
        )
        .route("/{id}/shop-offers", post(shop_flow::save))
        .route("/{id}/shop-offers/{offer}", patch(shop_flow::change))
        .route(
            "/{id}/operators/{user_id}/access",
            patch(shop_flow::set_operator),
        )
        .route("/shop-coins", get(shop_claims::balance))
        .merge(service_plans::routes())
        .merge(verification::routes())
        .route("/", post(create))
        .route("/my", get(list))
        .route("/deleted", get(archive::list))
        .route("/{id}/archive", post(archive::archive))
        .route("/{id}/restore", post(archive::restore))
        .route("/{id}/admin-hiring", get(hiring_admin::list))
        .route("/my-operator-access", get(operators::my_access))
        .route("/shop-directory", get(shop_directory))
        .route("/shop-discovery", get(shop_discovery::list))
        .route("/shop-offers", get(list_shop_offers))
        .route("/shop-offers/{id}/claim", post(shop_claims::claim))
        .route("/shop-offer-claims", get(shop_claims::mine))
        .route("/shop-enquiries", post(create_shop_enquiry))
        .route("/admin/all", get(admin_list))
        .route("/admin/{id}/status", patch(admin_status))
        .route(
            "/{id}/verification-document",
            get(crate::uploads::business_document),
        )
        .route("/{id}", get(get_one).patch(update).delete(remove))
        .route(
            "/{id}/operators",
            get(operators::list).post(operators::invite),
        )
        .route(
            "/{id}/operators/{user_id}",
            patch(operators::change_role).delete(operators::remove),
        )
        .route("/{id}/operator-invitation", patch(operators::respond))
        .route(
            "/{id}/operator-redemptions",
            post(shop_claims::redeem_as_operator),
        )
        .route("/{id}/operator-schedule", get(service_schedule::get))
        .route("/{id}/offers", get(shop_flow::list).post(create_shop_offer))
        .route("/{id}/offer-claims", get(shop_claims::list))
        .route(
            "/{id}/offer-claims/{claim_id}/cancel",
            post(shop_claims::cancel),
        )
        .route(
            "/{id}/offer-claims/{claim_id}/redeem",
            post(shop_claims::redeem),
        )
        .route("/{id}/enquiries", get(list_shop_enquiries))
        .route(
            "/{id}/calendar/offline",
            post(add_offline_day).delete(remove_offline_day),
        )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MyBusinessesQuery {
    #[serde(default)]
    include_pending_actions: bool,
}

async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(options): Query<MyBusinessesQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT {BUSINESS_COLS}, rental_profile, {LISTING_COVER} AS "coverImageUrl",
           CASE
             WHEN NOT $2::bool THEN 0
             WHEN type::text = 'HIRING' THEN (
               SELECT count(*) FROM hiring_requests hr
               JOIN {ELIGIBLE_EMPLOYERS} b ON b.id=hr."businessId" AND b."ownerId"=hr."employerId"
               WHERE hr."businessId" = businesses.id AND hr."employerId" = $1
                 AND hr.status::text IN ('COLLECTING','DELIVERED')
                 AND EXISTS (
                   SELECT 1 FROM hiring_interests hi WHERE hi."requestId" = hr.id
                     AND hi.response::text = 'INTERESTED' AND hi.decision::text = 'PENDING'
                     AND hi.progress->>'stage' IS DISTINCT FROM 'WITHDRAWN'
                     AND (hi.progress->>'sharedWith' IS NULL OR hi.progress->>'sharedWith'=hr."employerId"::text)
                 )
             )
             WHEN type::text = 'RENTAL' THEN (
               SELECT count(*) FROM rental_items i
               JOIN rental_reservations r ON r."itemId" = i.id
               WHERE i."businessId" = businesses.id
                 AND r.status IN ('PENDING','PENDING_OWNER_CONFIRMATION')
                 AND (r."ownerConfirmationDueAt" IS NULL OR r."ownerConfirmationDueAt" > NOW())
             )
             WHEN type::text = 'SERVICE' AND "serviceType"::text = 'HALL' AND status = 'VERIFIED' THEN (
               SELECT count(*) FROM hall_enquiries e
               JOIN event_plans p ON p.id = e."eventPlanId"
               WHERE e."businessId" = businesses.id AND e.status = 'PENDING_OWNER'
                 AND p."cancelledAt" IS NULL AND p."startTime" > NOW()
             )
             WHEN type::text = 'SERVICE' AND status::text = 'VERIFIED' THEN (
               SELECT count(*) FROM event_plans p
               WHERE p."targetBusinessId" = businesses.id AND p."customerId" <> $1
                 AND p."cancelledAt" IS NULL AND {enquiry_deadline} > NOW()
                 AND NOT EXISTS (
                   SELECT 1 FROM event_makeup_declines d
                   WHERE d."planId"=p.id AND d."businessId"=businesses.id
                 )
                 AND NOT EXISTS (
                   SELECT 1 FROM event_quotes q
                   WHERE q."planId" = p.id AND q."businessId" = businesses.id
                 )
             )
             ELSE 0
           END AS "pendingActionCount"
           FROM businesses WHERE "ownerId" = $1 AND "deletedAt" IS NULL ORDER BY "createdAt" DESC"#,
        enquiry_deadline = crate::events::ENQUIRY_DEADLINE
    ))
    .bind(uid)
    .bind(options.include_pending_actions)
    .fetch_all(&state.db)
    .await?;
    let mut items: Vec<Value> = rows
        .iter()
        .map(|row| {
            let mut business = business_json(row);
            business["coverImageUrl"] = json!(row.get::<Option<&str>, _>("coverImageUrl"));
            business["pendingActionCount"] = json!(row.get::<i64, _>("pendingActionCount"));
            business
        })
        .collect();
    overlay_offline_days(&state.db, &mut items).await?;
    Ok(Json(items))
}

// Rejected listings no longer count toward the plan. Recheck capacity under
// the same account lock when returning one to the review queue.
async fn check_service_capacity(db: &mut sqlx::PgConnection, uid: Uuid) -> AppResult<()> {
    let limit = match crate::plans::capacity(db, uid, "SERVICE").await? {
        Some(limit) => limit,
        None => crate::master_admin::plan_value(&mut *db, "service_basic_limit").await?,
    };
    let count: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*) FROM businesses WHERE "ownerId"=$1 AND type='SERVICE'
           AND status <> 'REJECTED' AND "deletedAt" IS NULL"#,
    )
    .bind(uid)
    .fetch_one(db)
    .await?;
    if limit > 0 && count >= i64::from(limit) {
        return Err(AppError::Conflict(
            "Your account has reached its service business listing limit. Contact support to add another business.".into(),
        ));
    }
    Ok(())
}

async fn business_coverage(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    body: &Value,
    place: Option<&str>,
    lat: Option<f64>,
    lng: Option<f64>,
) -> AppResult<Option<Uuid>> {
    use crate::geography::{resolve_place, PlaceLookup};

    // A map locality may be absent from the catalogue. Never guess a nearby ID.
    if let (Some(id), Some(lat), Some(lng)) = (place, lat, lng) {
        let lookup = match (&body["pinLocality"], &body["pinState"]) {
            (Value::String(name), Value::String(state)) => PlaceLookup::Locality(name, state),
            (Value::Null, Value::Null) => PlaceLookup::LegacyId(id),
            _ => {
                return Err(AppError::BadRequest(
                    "Confirm the map locality and state".into(),
                ))
            }
        };
        let resolved = resolve_place(&mut **tx, lookup, lat, lng).await?;
        if resolved.as_ref().and_then(|p| p["id"].as_str()) != Some(id) {
            return Err(AppError::BadRequest(
                "The selected city, town or village does not match the map pin".into(),
            ));
        }
    }
    crate::geography::coverage(tx, place, body.get("cityId")).await
}

async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let id = Uuid::new_v4();
    let name = body
        .get("name")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    let biz_type = body
        .get("type")
        .and_then(|v| v.as_str())
        .unwrap_or("SERVICE");
    let location = body
        .get("address")
        .or_else(|| body.get("location"))
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    if name.is_empty()
        || name.chars().count() > 200
        || location.is_empty()
        || location.chars().count() > 1000
    {
        return Err(AppError::BadRequest(
            "A business name and address are required".into(),
        ));
    }
    if !["SERVICE", "HIRING", "RENTAL", "SHOP"].contains(&biz_type) {
        return Err(AppError::BadRequest("Unsupported business type".into()));
    }
    let service_type = body.get("serviceType").and_then(Value::as_str);
    if service_type.is_some_and(|s| !["HALL", "CATERING", "DECORATION", "PHOTOGRAPHY"].contains(&s))
    {
        return Err(AppError::BadRequest("Unsupported service type".into()));
    }
    let (lat, lng) = crate::geography::pin(&body)?;
    let place = crate::geography::place_id(&body)?;
    let event_services = event_services(body.get("eventServices"))?;
    let phone = phone(body.get("phone"))?;
    let hiring_profile = hiring_profile(body.get("hiringProfile"), biz_type)?;
    let mut tx = state.db.begin().await?;
    let city_id = business_coverage(&mut tx, &body, place, lat, lng).await?;
    let document_url = body
        .get("documentUrl")
        .and_then(Value::as_str)
        .filter(|value| !value.is_empty());
    if let Some(url) = document_url {
        crate::uploads::validate_business_document(&mut tx, uid, url).await?;
    }
    if biz_type == "SERVICE" {
        crate::plans::lock_account(&mut tx, uid).await?;
        check_service_capacity(&mut tx, uid).await?;
    }
    let opening_hours = if biz_type == "SHOP" {
        shop_profile::registration(&mut tx, uid, name, phone.as_deref(), &body).await?
    } else {
        None
    };
    let rental_profile = if biz_type == "RENTAL" {
        rental_details::registration(&body, name, phone.as_deref(), document_url)?
    } else {
        json!({})
    };
    sqlx::query(
        r#"INSERT INTO businesses (id, "ownerId", name, type, location, status,
           "serviceType", "cityId", description, "documentUrl",phone,"eventServices","hiringProfile","locationId","pinLat","pinLng",specialty,rental_profile,shop_opening_hours)
           VALUES ($1, $2, $3, $4::businesses_type_enum, $5, 'PENDING',
           $6::businesses_servicetype_enum, $7, $8, $9,$10,$11,$12,$13,$14,$15,$16,$17,$18)"#,
    )
    .bind(id)
    .bind(uid)
    .bind(name)
    .bind(biz_type)
    .bind(location)
    .bind(if biz_type == "SERVICE" {
        service_type
    } else {
        None
    })
    .bind(city_id)
    .bind(body.get("description").and_then(Value::as_str))
    .bind(document_url)
    .bind(phone)
    .bind(json!(if biz_type=="SERVICE" {event_services} else {vec![]}))
    .bind(hiring_profile)
    .bind(place).bind(lat).bind(lng)
    .bind(body.get("specialty").and_then(Value::as_str).map(str::trim).filter(|s| !s.is_empty()))
    .bind(rental_profile)
    .bind(opening_hours)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    business_changed(&state, id, [uid]);
    get_one(State(state), user, Path(id.to_string())).await
}

async fn get_one(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let bid = Uuid::parse_str(&id)?;
    let row = sqlx::query(&format!(
        r#"SELECT {BUSINESS_COLS}, rental_profile FROM businesses WHERE id = $1 AND "deletedAt" IS NULL"#
    ))
    .bind(bid)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found".into()))?;
    let mut result = business_json(&row);
    let owns = row.get::<Uuid, _>("ownerId").to_string() == user.user_id;
    let admin = crate::middleware::auth::require_admin_page(&user, "businesses").is_ok();
    if !owns && !admin {
        if row.get::<String, _>("status") != "VERIFIED" {
            return Err(AppError::NotFound("Business not found".into()));
        }
        if result["type"] == "HIRING" {
            if !result["hiringProfile"]["employerKind"]
                .as_str()
                .is_some_and(employer_kind_enabled)
            {
                return Err(AppError::NotFound("Business not found".into()));
            }
            result.as_object_mut().unwrap().remove("phone");
            crate::hiring::redact_job(&mut result);
        }
        result.as_object_mut().unwrap().remove("pinLat");
        result.as_object_mut().unwrap().remove("pinLng");
        result.as_object_mut().unwrap().remove("documentUrl");
        if let Some(profile) = result
            .get_mut("rentalProfile")
            .and_then(Value::as_object_mut)
        {
            profile.remove("documentType");
        }
        result.as_object_mut().unwrap().remove("operatorIds");
        result.as_object_mut().unwrap().remove("hiringProfile");
    }
    overlay_offline_days(&state.db, std::slice::from_mut(&mut result)).await?;
    Ok(Json(result))
}

async fn update(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let bid = Uuid::parse_str(&id)?;
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let service_resubmission = body["resubmitVerification"] == true;
    if service_resubmission {
        crate::plans::lock_account(&mut tx, uid).await?;
    }
    let owned = sqlx::query(&format!(
        r#"SELECT name, specialty, rental_profile, "documentUrl", type::text AS type, status::text AS status, "hiringProfile",
        location, "pinLat" IS NOT NULL AS pinned,
        "serviceType"::text AS primary_service, {OFFERS_CATERING} AS catering, {OFFERS_HALL} AS hall,
        {OFFERS_DECORATION_OR_MAKEUP} AS decor_or_makeup,
        COALESCE("eventServices" ? 'MAKEUP', false) AS makeup
        FROM businesses b WHERE id = $1 AND "ownerId" = $2 AND "deletedAt" IS NULL FOR UPDATE"#
    ))
    .bind(bid)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found on your account".into()))?;
    let current_status = owned.get::<String, _>("status");
    let biz_type = owned.get::<String, _>("type");
    if biz_type == "RENTAL" {
        rental_details::update(
            &mut tx,
            bid,
            &owned,
            &body,
            &current_status,
            service_resubmission,
        )
        .await?;
    } else if body.get("rentalProfile").is_some() {
        return Err(AppError::BadRequest("Choose a rental business".into()));
    }
    let profile_update = edited_hiring_profile(
        &biz_type,
        &current_status,
        owned.get::<Option<Value>, _>("hiringProfile").as_ref(),
        &body,
    )?;
    let hall = owned.get::<bool, _>("hall");
    if service_resubmission {
        if !(hall
            || biz_type == "RENTAL"
            || (biz_type == "SERVICE" && owned.get::<bool, _>("makeup")))
            || !matches!(current_status.as_str(), "REJECTED" | "NEEDS_CHANGES")
        {
            return Err(AppError::Forbidden(
                "This registration is not awaiting corrections".into(),
            ));
        }
        // Correction is a registration-only operation. In particular, never
        // accept a new service mix, operational settings or a review decision.
        if !body.as_object().is_some_and(|fields| {
            fields.len() > 1
                && fields.iter().all(|(key, value)| match key.as_str() {
                    "resubmitVerification" => true,
                    "name" | "address" | "description" | "specialty" | "phone" => value.is_string(),
                    "rentalProfile" => biz_type == "RENTAL" && value.is_object(),
                    "locationId" | "cityId" | "documentUrl" | "pinLocality" | "pinState" => {
                        value.is_null() || value.is_string()
                    }
                    "pinLat" | "pinLng" => value.is_null() || value.is_number(),
                    _ => false,
                })
        }) {
            return Err(AppError::BadRequest(
                "Submit only corrected registration details".into(),
            ));
        }
        if current_status == "REJECTED" && biz_type == "SERVICE" {
            check_service_capacity(&mut tx, uid).await?;
        }
    } else if hall || owned.get::<bool, _>("makeup") || body.get("eventServices").is_some() {
        require_service_verification(
            &current_status,
            owned.get("catering"),
            hall,
            owned.get("decor_or_makeup"),
        )?;
    }
    // A pinned address and its coordinates must be replaced together. An
    // unchanged address may be echoed by older clients during resubmission.
    let (lat, lng) = crate::geography::pin(&body)?;
    let address = body["address"].as_str().map(str::trim);
    let replace_location = ["locationId", "pinLat", "pinLng"]
        .into_iter()
        .any(|key| body.get(key).is_some());
    let changed_address = address.is_some_and(|a| a != owned.get::<&str, _>("location").trim());
    if (lat.is_some() && address.is_none())
        || (lat.is_none() && (body.get("pinLocality").is_some() || body.get("pinState").is_some()))
        || (owned.get::<bool, _>("pinned")
            && (replace_location || changed_address)
            && lat.is_none())
    {
        return Err(AppError::BadRequest(
            "Confirm the business address and map pin together".into(),
        ));
    }
    if let Some(name) = body.get("name").and_then(|v| v.as_str()) {
        let name = name.trim();
        if name.is_empty() || name.chars().count() > 200 {
            return Err(AppError::BadRequest(
                "A valid business name is required".into(),
            ));
        }
        if owned.get::<String, _>("status") == "VERIFIED" && name != owned.get::<String, _>("name")
        {
            return Err(AppError::BadRequest(
                "Contact support to change a verified business name".into(),
            ));
        }
        sqlx::query(r#"UPDATE businesses SET name = $1 WHERE id = $2"#)
            .bind(name)
            .bind(bid)
            .execute(&mut *tx)
            .await?;
    }
    for (field, column) in [
        ("address", "location"),
        ("description", "description"),
        ("specialty", "specialty"),
    ] {
        if let Some(value) = body.get(field).and_then(Value::as_str) {
            if field == "address"
                && (value.trim().is_empty() || value.trim().chars().count() > 1000)
            {
                return Err(AppError::BadRequest(
                    "A valid business address is required".into(),
                ));
            }
            sqlx::query(&format!(
                "UPDATE businesses SET {column} = $1 WHERE id = $2"
            ))
            .bind(value.trim())
            .bind(bid)
            .execute(&mut *tx)
            .await?;
        }
    }
    if body.get("phone").is_some() {
        sqlx::query("UPDATE businesses SET phone=$1 WHERE id=$2")
            .bind(phone(body.get("phone"))?)
            .bind(bid)
            .execute(&mut *tx)
            .await?;
    }
    if body.get("eventServices").is_some() {
        let services = event_services(body.get("eventServices"))?;
        let current = owned.get::<Option<String>, _>("primary_service");
        let primary = current
            .as_deref()
            .filter(|kind| services.iter().any(|s| s.as_str() == *kind))
            .or_else(|| {
                services
                    .iter()
                    .map(String::as_str)
                    .find(|s| matches!(*s, "HALL" | "CATERING" | "DECORATION" | "PHOTOGRAPHY"))
            });
        sqlx::query(r#"UPDATE businesses SET "eventServices"=$1,"serviceType"=$3::businesses_servicetype_enum WHERE id=$2 AND type='SERVICE'"#)
            .bind(json!(services)).bind(bid).bind(primary).execute(&mut *tx).await?;
    }
    if replace_location || body.get("cityId").is_some() {
        let place = crate::geography::place_id(&body)?;
        let city = business_coverage(&mut tx, &body, place, lat, lng).await?;
        sqlx::query(
            r#"UPDATE businesses SET "cityId"=$1,
          "locationId"=CASE WHEN $2 THEN $3 ELSE "locationId" END,
          "pinLat"=CASE WHEN $2 THEN $4 ELSE "pinLat" END,
          "pinLng"=CASE WHEN $2 THEN $5 ELSE "pinLng" END WHERE id=$6"#,
        )
        .bind(city)
        .bind(replace_location)
        .bind(place)
        .bind(lat)
        .bind(lng)
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    }
    let mut resubmit = false;
    if body.get("documentUrl").is_some() {
        let document_url = body
            .get("documentUrl")
            .and_then(Value::as_str)
            .filter(|value| !value.is_empty());
        let saved: Option<String> =
            sqlx::query_scalar(r#"SELECT "documentUrl" FROM businesses WHERE id=$1"#)
                .bind(bid)
                .fetch_one(&mut *tx)
                .await?;
        if document_url != saved.as_deref() {
            if current_status == "VERIFIED" {
                return Err(AppError::BadRequest(
                    "Contact support to change documents on a verified business".into(),
                ));
            }
            if let Some(url) = document_url {
                crate::uploads::validate_business_document(&mut tx, uid, url).await?;
            }
            sqlx::query(r#"UPDATE businesses SET "documentUrl"=$1 WHERE id=$2"#)
                .bind(document_url)
                .bind(bid)
                .execute(&mut *tx)
                .await?;
            resubmit = true;
        }
    }
    if let Some(cleaned) = profile_update {
        sqlx::query(r#"UPDATE businesses SET "hiringProfile"=$1 WHERE id=$2"#)
            .bind(cleaned)
            .bind(bid)
            .execute(&mut *tx)
            .await?;
        resubmit = true;
    }
    if service_resubmission || (resubmit && current_status == "NEEDS_CHANGES") {
        sqlx::query(
            r#"UPDATE businesses SET status='PENDING'::businesses_status_enum,
               "hiringProfile" = COALESCE("hiringProfile", '{}'::jsonb) - 'reviewNote'
               WHERE id=$1"#,
        )
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    }
    sqlx::query(r#"UPDATE businesses SET "updatedAt" = NOW() WHERE id = $1"#)
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    if biz_type == "RENTAL" {
        crate::cache::versions::bump_in_tx(&mut tx, crate::cache::versions::Domain::PublicListings)
            .await?;
    }
    tx.commit().await?;
    if biz_type == "RENTAL" {
        business_changed(&state, bid, [uid]);
    }
    get_one(State(state), user, Path(id)).await
}

async fn remove(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    let bid = Uuid::parse_str(&id)?;
    let owner = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let draft = sqlx::query(
        r#"SELECT type IN ('SHOP','SERVICE') AS subscribable FROM businesses WHERE id = $1 AND "ownerId" = $2 AND "deletedAt" IS NULL AND status::text != 'VERIFIED' FOR UPDATE"#,
    )
    .bind(bid)
    .bind(owner)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(draft) = draft else {
        return Err(AppError::BadRequest("Only your unverified draft can be deleted; contact support to close a verified business".into()));
    };
    if draft.get::<bool, _>("subscribable")
        && sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS(SELECT FROM shop_subscription_grants WHERE business_id=$1
                           UNION ALL SELECT FROM service_subscription_grants WHERE business_id=$1)",
        )
        .bind(bid)
        .fetch_one(&mut *tx)
        .await?
    {
        return Err(AppError::Conflict(
            "This business has payment history. Contact support to close it.".into(),
        ));
    }
    let mut refresh = operators::recipients(&mut tx, bid).await?;
    refresh.push(owner);
    sqlx::query("DELETE FROM businesses WHERE id=$1")
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    business_changed(&state, bid, refresh);
    Ok(Json(json!({ "message": "Deleted" })))
}

#[derive(Deserialize)]
struct AdminQuery {
    status: Option<String>,
    q: Option<String>,
}

async fn admin_list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<AdminQuery>,
) -> AppResult<Json<Vec<Value>>> {
    crate::middleware::auth::require_admin_page(&user, "businesses")?;
    if q.status
        .as_deref()
        .is_some_and(|s| !["PENDING", "VERIFIED", "REJECTED", "NEEDS_CHANGES"].contains(&s))
    {
        return Err(AppError::BadRequest("Invalid moderation status".into()));
    }
    let search = q.q.as_deref().unwrap_or_default().trim();
    if search.chars().count() > 100 {
        return Err(AppError::BadRequest(
            "Search must be 100 characters or fewer".into(),
        ));
    }
    let rows=sqlx::query(&format!(r#"SELECT {BUSINESS_COLS},
        (SELECT jsonb_build_object('id',u.id,'name',u.name,'phoneNumber',u."phoneNumber") FROM users u WHERE u.id=businesses."ownerId") AS owner
        FROM businesses WHERE "deletedAt" IS NULL AND ($1::text IS NULL OR status::text=$1)
          AND ($2 = '' OR strpos(lower(name), lower($2)) > 0 OR id::text = lower($2))
        ORDER BY "createdAt" DESC, id DESC LIMIT 500"#))
        .bind(q.status).bind(search).fetch_all(&state.db).await?;
    let mut items: Vec<Value> = rows
        .iter()
        .map(|row| {
            let mut value = business_json(row);
            value["owner"] = row.get::<Value, _>("owner");
            value
        })
        .collect();
    overlay_offline_days(&state.db, &mut items).await?;
    Ok(Json(items))
}

fn verification_message(status: &str, kind: &str, service: Option<&str>) -> &'static str {
    match (status, kind, service) {
        ("VERIFIED", "HIRING", _) => "Your business is verified. You can start posting jobs.",
        ("VERIFIED", "RENTAL", _) => {
            "Your rental business is verified. You can manage your inventory."
        }
        ("VERIFIED", "SHOP", _) => "Your shop is verified. You can manage your offers.",
        ("VERIFIED", "SERVICE", Some("CATERING")) => {
            "Your catering business is verified. You can manage packages and availability."
        }
        ("VERIFIED", _, _) => "Your business is verified. You can manage your services.",
        ("NEEDS_CHANGES", _, _) => "Open List My Business to check what needs to change.",
        ("REJECTED", _, _) => {
            "Your business was not verified. Open List My Business for next steps."
        }
        _ => "Your business is under review.",
    }
}

async fn admin_status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let reviewer = verification::reviewer(&user)?;
    let status = body.get("status").and_then(Value::as_str).unwrap_or("");
    if !["PENDING", "VERIFIED", "REJECTED", "NEEDS_CHANGES"].contains(&status) {
        return Err(AppError::BadRequest("Invalid moderation status".into()));
    }
    let review_note = body
        .get("reviewNote")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    if status == "NEEDS_CHANGES" && review_note.is_empty() {
        return Err(AppError::BadRequest("Describe the changes needed".into()));
    }
    let bid = Uuid::parse_str(&id)?;
    let mut tx = state.db.begin().await?;
    let row = sqlx::query(&format!(
        r#"SELECT "ownerId", name, type::text AS type, "serviceType"::text AS service, "hiringProfile",
                  status::text AS status, {OFFERS_HALL} AS hall FROM businesses b WHERE id=$1 AND b."deletedAt" IS NULL FOR UPDATE"#,
    ))
    .bind(bid)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found".into()))?;
    let previous = row.get::<String, _>("status");
    if let Some(staff) = reviewer {
        verification::require_assignment(&mut tx, staff, bid).await?;
        if !matches!(previous.as_str(), "PENDING" | "NEEDS_CHANGES") || status == "PENDING" {
            return Err(AppError::Forbidden(
                "Only open assignments can be reviewed".into(),
            ));
        }
    }
    if status == "VERIFIED" && row.get::<&str, _>("type") == "HIRING" {
        hiring_profile(
            row.get::<Option<Value>, _>("hiringProfile").as_ref(),
            "HIRING",
        )?;
    }
    if status == "REJECTED" && row.get::<bool, _>("hall") && review_note.is_empty() {
        return Err(AppError::BadRequest(
            "Provide a reason for rejecting this hall".into(),
        ));
    }
    let status_changed = previous != status;
    if status_changed {
        sqlx::query(r#"UPDATE businesses SET status=$1::businesses_status_enum,"updatedAt"=NOW() WHERE id=$2"#)
            .bind(status).bind(bid).execute(&mut *tx).await?;
        let notify_body = verification_message(status, row.get("type"), row.get("service"));
        crate::outbox::notify(
            &mut tx,
            bid,
            row.get("ownerId"),
            &format!("Verification update for {}", row.get::<String, _>("name")),
            notify_body,
            json!({"type":"business_status","businessId":bid,"status":status}),
        )
        .await?;
    }
    if status == "NEEDS_CHANGES" || (status == "REJECTED" && !review_note.is_empty()) {
        sqlx::query(
            r#"UPDATE businesses SET "hiringProfile" = COALESCE("hiringProfile", '{}'::jsonb) || jsonb_build_object('reviewNote', $1::text) WHERE id=$2"#,
        )
        .bind(&review_note)
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    } else {
        sqlx::query(
            r#"UPDATE businesses SET "hiringProfile" = COALESCE("hiringProfile", '{}'::jsonb) - 'reviewNote' WHERE id=$1"#,
        )
        .bind(bid)
        .execute(&mut *tx)
        .await?;
    }
    let refresh = if status_changed {
        crate::cache::versions::bump_in_tx(&mut tx, crate::cache::versions::Domain::PublicListings)
            .await?;
        operators::recipients(&mut tx, bid).await?
    } else {
        Vec::new()
    };
    tx.commit().await?;
    business_changed(&state, bid, refresh);
    if reviewer.is_some() {
        return Ok(Json(json!({"id": bid, "status": status})));
    }
    get_one(State(state), user, Path(id)).await
}

async fn add_offline_day(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let date = body.get("date").and_then(Value::as_str).unwrap_or("");
    change_offline_day(&state, &user, &id, date, true).await?;
    get_one(State(state), user, Path(id)).await
}

#[derive(Deserialize)]
struct OfflineDayQuery {
    date: String,
}

async fn remove_offline_day(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Query(query): Query<OfflineDayQuery>,
) -> AppResult<Json<Value>> {
    change_offline_day(&state, &user, &id, &query.date, false).await?;
    get_one(State(state), user, Path(id)).await
}

async fn change_offline_day(
    state: &AppState,
    user: &AuthUser,
    id: &str,
    date: &str,
    add: bool,
) -> AppResult<()> {
    let date_key = date
        .get(..10)
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?;
    let day = chrono::NaiveDate::parse_from_str(date_key, "%Y-%m-%d")
        .map_err(|_| AppError::BadRequest("A valid date is required".into()))?;
    let bid = Uuid::parse_str(id)?;
    let actor = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let access = require_schedule_access(&mut tx, bid, actor, true).await?;
    if access.is_hall {
        service_plans::require_calendar(&mut tx, bid, true).await?;
        set_hall_unavailable_day(&mut tx, bid, actor, day, add).await?;
    } else {
        crate::events::set_vendor_unavailable_day(&mut tx, bid, actor, day, add).await?;
    }
    tx.commit().await?;
    service_plans::notify_calendar(state, bid);
    Ok(())
}

fn ist_day_bounds(
    day: chrono::NaiveDate,
) -> AppResult<(chrono::DateTime<chrono::Utc>, chrono::DateTime<chrono::Utc>)> {
    use chrono::TimeZone;
    let offset = chrono::FixedOffset::east_opt(19800).unwrap();
    let next = day
        .succ_opt()
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?;
    let start = day
        .and_hms_opt(0, 0, 0)
        .unwrap()
        .and_local_timezone(offset)
        .single()
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?
        .with_timezone(&chrono::Utc);
    let end = next
        .and_hms_opt(0, 0, 0)
        .unwrap()
        .and_local_timezone(offset)
        .single()
        .ok_or_else(|| AppError::BadRequest("A valid date is required".into()))?
        .with_timezone(&chrono::Utc);
    Ok((start, end))
}

/// Venue-wide hall block for one IST day. Does not write `offlineDays`.
async fn set_hall_unavailable_day(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    business_id: Uuid,
    actor: Uuid,
    day: chrono::NaiveDate,
    add: bool,
) -> AppResult<()> {
    use crate::halls::audit::{bump_hall_caches, write_audit};
    use crate::halls::availability::{acquire_hall_scope_locks, availability_check, Interval};
    let (start, end) = ist_day_bounds(day)?;
    let interval = Interval::new(start, end)?;
    acquire_hall_scope_locks(&mut **tx, business_id, None).await?;
    if add {
        let covered: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(
                 SELECT 1 FROM hall_calendar_blocks
                 WHERE "businessId"=$1 AND "hallId" IS NULL AND "releasedAt" IS NULL
                   AND "startAt" <= $2 AND "endAt" >= $3
               )"#,
        )
        .bind(business_id)
        .bind(start)
        .bind(end)
        .fetch_one(&mut **tx)
        .await?;
        if covered {
            return Ok(());
        }
        availability_check(&mut **tx, business_id, None, interval, None).await?;
        let id = Uuid::new_v4();
        sqlx::query(
            r#"INSERT INTO hall_calendar_blocks
               (id, "businessId", "hallId", "startAt", "endAt", reason, notes, "createdBy")
               VALUES ($1,$2,NULL,$3,$4,'offline','Unavailable',$5)"#,
        )
        .bind(id)
        .bind(business_id)
        .bind(start)
        .bind(end)
        .bind(actor)
        .execute(&mut **tx)
        .await?;
        write_audit(
            &mut **tx,
            business_id,
            None,
            "block",
            &id.to_string(),
            "create",
            actor,
            json!({"reason": "offline"}),
        )
        .await?;
        bump_hall_caches(tx, business_id, None).await?;
    } else {
        let ids: Vec<Uuid> = sqlx::query_scalar(
            r#"UPDATE hall_calendar_blocks
               SET "releasedAt" = NOW(), "releasedBy" = $4
               WHERE "businessId"=$1 AND "hallId" IS NULL AND "releasedAt" IS NULL
                 AND "startAt"=$2 AND "endAt"=$3
               RETURNING id"#,
        )
        .bind(business_id)
        .bind(start)
        .bind(end)
        .bind(actor)
        .fetch_all(&mut **tx)
        .await?;
        for id in ids {
            write_audit(
                &mut **tx,
                business_id,
                None,
                "block",
                &id.to_string(),
                "release",
                actor,
                json!({}),
            )
            .await?;
        }
        bump_hall_caches(tx, business_id, None).await?;
    }
    Ok(())
}

fn business_json(row: &sqlx::postgres::PgRow) -> Value {
    json!({
        "id": row.get::<Uuid, _>("id").to_string(),
        "ownerId": row.get::<Uuid, _>("ownerId").to_string(),
        "name": row.get::<String, _>("name"),
        "type": row.get::<String, _>("type"),
        "serviceType": row.get::<Option<String>, _>("serviceType"),
        "location": row.get::<String, _>("location"),
        "locationId": row.get::<Option<String>, _>("locationId"),
        "pinLat": row.get::<Option<f64>, _>("pinLat"),
        "pinLng": row.get::<Option<f64>, _>("pinLng"),
        "cityId": row.try_get::<Option<Uuid>, _>("cityId").ok().flatten().map(|u| u.to_string()),
        "description": row.get::<Option<String>, _>("description"),
        "specialty": row.get::<Option<String>, _>("specialty"),
        "rentalProfile": row.try_get::<Value, _>("rental_profile").ok(),
        "phone": row.get::<Option<String>,_>("phone"),
        "eventServices": row.get::<Value,_>("eventServices"),
        "documentUrl": row.get::<Option<String>, _>("documentUrl"),
        "status": row.get::<String, _>("status"),
        "operatorIds": row.try_get::<Option<String>, _>("operatorIds").ok().flatten().unwrap_or_default().split(',').filter(|s| !s.is_empty()).collect::<Vec<_>>(),
        "offlineDays": json!([]),
        "hiringProfile": row.try_get::<Value, _>("hiringProfile").ok().unwrap_or(json!({})),
        "createdAt": crate::common::pg::date_json(row,"createdAt"),
        "updatedAt": crate::common::pg::date_json(row,"updatedAt"),
    })
}

/// `offlineDays` in API responses is the IST days covered by interval rows.
/// The `businesses."offlineDays"` column is not a calendar.
async fn overlay_offline_days<'e>(
    db: impl sqlx::Executor<'e, Database = sqlx::Postgres>,
    items: &mut [Value],
) -> AppResult<()> {
    let ids: Vec<Uuid> = items
        .iter()
        .filter_map(|item| item.get("id").and_then(Value::as_str))
        .filter_map(|id| Uuid::parse_str(id).ok())
        .collect();
    if ids.is_empty() {
        return Ok(());
    }
    let rows = sqlx::query(&format!(
        r#"WITH calendars AS (
             SELECT b.id, {venue_calendar} AS venue FROM businesses b WHERE b.id=ANY($1)
               AND (b.status='VERIFIED' OR NOT ({OFFERS_HALL} OR {OFFERS_DECORATION_OR_MAKEUP}))
           )
           SELECT "businessId", day FROM (
             SELECT e."businessId",
                    to_char((e."startAt" AT TIME ZONE 'Asia/Kolkata')::date, 'YYYY-MM-DD')
                      || 'T00:00:00.000' AS day
             FROM event_vendor_calendar e
             JOIN calendars c ON c.id=e."businessId" AND NOT c.venue
             WHERE e."cancelledAt" IS NULL
               AND e.title = 'Unavailable'
             UNION
             SELECT b."businessId",
                    to_char(d, 'YYYY-MM-DD') || 'T00:00:00.000'
             FROM hall_calendar_blocks b
             JOIN calendars c ON c.id=b."businessId" AND c.venue
             CROSS JOIN LATERAL generate_series(
               (b."startAt" AT TIME ZONE 'Asia/Kolkata')::date,
               ((b."endAt" - INTERVAL '1 millisecond') AT TIME ZONE 'Asia/Kolkata')::date,
               INTERVAL '1 day'
             ) AS d
             WHERE b."releasedAt" IS NULL
               AND b."hallId" IS NULL
           ) days
           ORDER BY "businessId", day"#,
        venue_calendar = venue_calendar_sql(),
    ))
    .bind(&ids)
    .fetch_all(db)
    .await?;
    let mut by_business: std::collections::HashMap<String, Vec<String>> =
        std::collections::HashMap::new();
    for row in rows {
        let id: Uuid = row.get("businessId");
        let day: String = row.get("day");
        let days = by_business.entry(id.to_string()).or_default();
        if !days.contains(&day) {
            days.push(day);
        }
    }
    for item in items.iter_mut() {
        let id = item.get("id").and_then(Value::as_str).unwrap_or("");
        let days = by_business.remove(id).unwrap_or_default();
        if let Some(object) = item.as_object_mut() {
            object.insert("offlineDays".into(), json!(days));
        }
    }
    Ok(())
}

const SHOP_CATEGORIES: &[&str] = &[
    "Hospitals",
    "Jewellery",
    "Textiles",
    "Beauty",
    "Bridal",
    "Electronics",
    "Furniture",
    "Opticals",
    "Fitness",
    "Dental",
    "Medical",
    "Paint",
    "Hardware",
    "Study Abroad",
    "Auto",
    "Tailoring",
    "Labs",
];

fn require_employer_kind(profile: &Value) -> AppResult<&str> {
    profile
        .get("employerKind")
        .and_then(Value::as_str)
        .filter(|kind| employer_kind_enabled(kind))
        .ok_or_else(|| AppError::BadRequest("Only direct employers can register for hiring".into()))
}

fn edited_hiring_profile(
    biz_type: &str,
    status: &str,
    stored: Option<&Value>,
    body: &Value,
) -> AppResult<Option<Value>> {
    let incoming = body.get("hiringProfile");
    if biz_type != "HIRING" {
        if incoming.is_some() {
            return Err(AppError::BadRequest(
                "Hiring profile is only for hiring businesses".into(),
            ));
        }
        return Ok(None);
    }
    // Check the locked record before accepting any edit, including a replacement
    // profile claiming an existing agency is now a direct employer.
    require_employer_kind(stored.unwrap_or(&Value::Null))?;
    if incoming.is_some() {
        if status == "VERIFIED" {
            return Err(AppError::BadRequest(
                "Contact support to change a verified hiring profile".into(),
            ));
        }
        return hiring_profile(incoming, biz_type).map(Some);
    }
    if status == "NEEDS_CHANGES" && body.get("documentUrl").is_some() {
        // A document change can resubmit a registration. After an ownership
        // transfer the new owner must first supply their role and authorisation.
        hiring_profile(stored, biz_type)?;
    }
    Ok(None)
}

fn hiring_profile(value: Option<&Value>, biz_type: &str) -> AppResult<Value> {
    if biz_type == "SHOP" {
        let category = value
            .and_then(|v| v.get("shopCategory"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim();
        if !SHOP_CATEGORIES.contains(&category) {
            return Err(AppError::BadRequest("Choose the shop category".into()));
        }
        return Ok(json!({ "shopCategory": category }));
    }
    if biz_type != "HIRING" {
        return Ok(json!({}));
    }
    let src = value.unwrap_or(&Value::Null);
    let kind = require_employer_kind(src)?;
    let industries: Vec<String> = src
        .get("industries")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty() && s.len() <= 80)
                .map(str::to_owned)
                .collect()
        })
        .unwrap_or_default();
    if industries.is_empty() {
        return Err(AppError::BadRequest("Select at least one industry".into()));
    }
    let role = src
        .get("roleInBusiness")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    if ![
        "Owner",
        "HR",
        "Manager",
        "Recruiter",
        "Authorised Representative",
    ]
    .contains(&role)
    {
        return Err(AppError::BadRequest(
            "Select your role in the business".into(),
        ));
    }
    if src.get("authorised").and_then(Value::as_bool) != Some(true) {
        return Err(AppError::BadRequest(
            "Confirm you are authorised to represent this business".into(),
        ));
    }
    if let Some(reg) = src
        .get("registrationType")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        if ![
            "GST Certificate",
            "Udyam Registration",
            "CIN / Company Registration",
            "Business Licence",
            "Other",
        ]
        .contains(&reg)
        {
            return Err(AppError::BadRequest("Unsupported registration type".into()));
        }
    }
    let mut out = json!({
        "employerKind": kind,
        "industries": industries,
        "roleInBusiness": role,
        "authorised": true,
        "phoneVerified": src.get("phoneVerified").and_then(Value::as_bool).unwrap_or(false),
    });
    if let Some(obj) = out.as_object_mut() {
        for key in [
            "companySize",
            "email",
            "logoUrl",
            "pinLabel",
            "pinSub",
            "registrationType",
            "registrationNumber",
            "otherDocumentType",
            "documentName",
            "workEmail",
        ] {
            if let Some(s) = src
                .get(key)
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                obj.insert(key.to_string(), json!(s));
            }
        }
        if let Some(lat) = src.get("lat").and_then(Value::as_f64) {
            obj.insert("lat".into(), json!(lat));
        }
        if let Some(lng) = src.get("lng").and_then(Value::as_f64) {
            obj.insert("lng".into(), json!(lng));
        }
    }
    Ok(out)
}

fn event_services(value: Option<&Value>) -> AppResult<Vec<String>> {
    let mut services: Vec<String> = match value {
        None => vec![],
        Some(v) => serde_json::from_value(v.clone())
            .map_err(|_| AppError::BadRequest("Invalid event services".into()))?,
    };
    services.sort();
    services.dedup();
    if services
        .iter()
        .any(|s| !crate::events::SERVICES.contains(&s.as_str()))
    {
        return Err(AppError::BadRequest("Unsupported event service".into()));
    }
    Ok(services)
}

fn phone(value: Option<&Value>) -> AppResult<Option<String>> {
    let Some(raw) = value
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    else {
        return Ok(None);
    };
    // Phone keyboards insert `.` `/` `,` `#` `*` and unicode dashes; count
    // digits only so a real 10-digit mobile is not rejected as 400.
    if raw.chars().count() > 40 {
        return Err(AppError::BadRequest(
            "Enter a valid 10-digit business phone number".into(),
        ));
    }
    let mut digits: String = raw.chars().filter(|c| c.is_ascii_digit()).collect();
    if digits.len() == 11 && digits.starts_with('0') {
        digits = digits[1..].to_string();
    }
    if !(10..=15).contains(&digits.len()) {
        return Err(AppError::BadRequest(
            "Enter a valid 10-digit business phone number".into(),
        ));
    }
    Ok(Some(if raw.contains('+') || digits.len() > 10 {
        format!("+{digits}")
    } else {
        digits
    }))
}

#[cfg(test)]
mod phone_tests {
    use super::phone;
    use serde_json::json;

    fn ok(v: &str) -> String {
        phone(Some(&json!(v))).unwrap().unwrap()
    }

    #[test]
    fn accepts_plain_indian_mobile() {
        assert_eq!(ok("9876543210"), "9876543210");
    }

    #[test]
    fn accepts_plus_91_and_spaces() {
        assert_eq!(ok("+91 98765 43210"), "+919876543210");
    }

    #[test]
    fn accepts_keyboard_punctuation() {
        assert_eq!(ok("98765.43210"), "9876543210");
        assert_eq!(ok("tel:+91-9876543210"), "+919876543210");
        assert_eq!(ok("09876543210"), "9876543210");
    }

    #[test]
    fn rejects_too_short() {
        assert!(phone(Some(&json!("98765"))).is_err());
    }
}

#[cfg(test)]
mod hiring_profile_tests {
    use super::{edited_hiring_profile, hiring_profile};
    use serde_json::{json, Value};

    fn profile(kind: &str) -> Value {
        json!({
            "employerKind": kind,
            "industries": ["Retail"],
            "roleInBusiness": "Owner",
            "authorised": true
        })
    }

    #[test]
    fn non_hiring_drops_profile() {
        assert_eq!(
            hiring_profile(Some(&json!({"employerKind": "DIRECT"})), "RENTAL").unwrap(),
            json!({})
        );
    }

    #[test]
    fn hiring_requires_explicit_direct_kind_on_registration_and_edit() {
        let direct = profile("DIRECT");
        assert!(hiring_profile(None, "HIRING").is_err());
        for invalid in [
            Value::Null,
            json!({}),
            json!([]),
            json!("DIRECT"),
            json!({"employerKind": true}),
            profile(""),
            profile("direct"),
            profile(" DIRECT "),
            profile("STAFFING"),
            profile("UNKNOWN"),
        ] {
            assert!(hiring_profile(Some(&invalid), "HIRING").is_err());
            let body = json!({"hiringProfile": invalid});
            assert!(edited_hiring_profile("HIRING", "PENDING", Some(&direct), &body).is_err());
        }
    }

    #[test]
    fn stored_employer_kind_cannot_be_bypassed_on_resubmission() {
        let replacement = json!({"hiringProfile": profile("DIRECT")});
        let document = json!({"documentUrl": "/uploads/proof.pdf"});
        for stored in [None, Some(json!({})), Some(profile("STAFFING"))] {
            for body in [&replacement, &document] {
                assert!(
                    edited_hiring_profile("HIRING", "NEEDS_CHANGES", stored.as_ref(), body)
                        .is_err()
                );
            }
        }
        let transferred = json!({"employerKind": "DIRECT", "industries": ["Retail"]});
        let edit =
            |body| edited_hiring_profile("HIRING", "NEEDS_CHANGES", Some(&transferred), body);
        assert!(edit(&document).is_err());
        assert_eq!(
            edit(&replacement).unwrap().unwrap()["employerKind"],
            "DIRECT"
        );
    }

    #[test]
    fn direct_employers_can_correct_documents_but_verified_profiles_stay_locked() {
        let direct = profile("DIRECT");
        let edit = |status, body| edited_hiring_profile("HIRING", status, Some(&direct), &body);
        assert!(edit(
            "NEEDS_CHANGES",
            json!({"documentUrl": "/uploads/proof.pdf"})
        )
        .is_ok());
        assert!(edit("VERIFIED", json!({"description": "New description"})).is_ok());
        assert!(edit("VERIFIED", json!({"hiringProfile": direct})).is_err());
    }

    #[test]
    fn hiring_requires_role_and_authorisation() {
        assert!(hiring_profile(
            Some(&json!({
                "employerKind": "DIRECT",
                "industries": ["Retail"]
            })),
            "HIRING"
        )
        .is_err());
    }

    #[test]
    fn hiring_accepts_direct_employer() {
        let v = hiring_profile(
            Some(&json!({
                "employerKind": "DIRECT",
                "industries": ["Retail", "Events"],
                "roleInBusiness": "Owner",
                "authorised": true,
                "lat": 8.52,
                "lng": 76.94
            })),
            "HIRING",
        )
        .unwrap();
        assert_eq!(v["employerKind"], "DIRECT");
        assert_eq!(v["industries"], json!(["Retail", "Events"]));
        assert_eq!(v["lat"], 8.52);
    }

    #[test]
    fn hiring_keeps_optional_registration_and_strips_review_note() {
        let v = hiring_profile(
            Some(&json!({
                "employerKind": "DIRECT",
                "industries": ["Retail"],
                "roleInBusiness": "HR",
                "authorised": true,
                "registrationType": "Other",
                "otherDocumentType": "Shop licence",
                "documentName": "licence.pdf",
                "reviewNote": "client should not set this"
            })),
            "HIRING",
        )
        .unwrap();
        assert_eq!(v["otherDocumentType"], "Shop licence");
        assert_eq!(v["documentName"], "licence.pdf");
        assert!(v.get("reviewNote").is_none());
    }
}

#[derive(Deserialize)]
struct ShopCategoryQuery {
    category: Option<String>,
    #[serde(rename = "offerId")]
    offer_id: Option<Uuid>,
}

#[derive(Deserialize)]
struct ShopOfferBody {
    kind: String,
    title: String,
    #[serde(default)]
    code: String,
    claimMode: Option<String>,
    claimLimit: Option<i32>,
    repeatFromId: Option<Uuid>,
    discount: Option<String>,
    category: Option<String>,
    endsAt: Option<String>,
}

#[derive(Deserialize)]
struct ShopEnquiryBody {
    businessId: Option<String>,
    placeName: String,
    category: String,
    package: Option<String>,
    message: String,
}

fn shop_category_ok(category: &str) -> bool {
    SHOP_CATEGORIES.contains(&category)
}

struct OwnedShop {
    id: Uuid,
    category: Option<String>,
}

// Serialize quota checks, entitlement changes and transfers on the same shop row.
async fn owned_shop(db: &mut sqlx::PgConnection, uid: Uuid, id: &str) -> AppResult<OwnedShop> {
    let bid = Uuid::parse_str(id)?;
    let row = sqlx::query(
        r#"SELECT "ownerId", type::text AS type, "hiringProfile"->>'shopCategory' AS category
           FROM businesses WHERE id = $1 AND "deletedAt" IS NULL FOR UPDATE"#,
    )
    .bind(bid)
    .fetch_optional(db)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found".into()))?;
    if row.get::<Uuid, _>("ownerId") != uid {
        return Err(AppError::Forbidden("Not your business".into()));
    }
    if row.get::<String, _>("type") != "SHOP" {
        return Err(AppError::BadRequest("Offers belong on a shop".into()));
    }
    Ok(OwnedShop {
        id: bid,
        category: row.get("category"),
    })
}

async fn shop_directory(
    State(state): State<AppState>,
    Query(q): Query<ShopCategoryQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let category = q.category.unwrap_or_default();
    if !shop_category_ok(&category) {
        return Err(AppError::BadRequest("Unknown shop category".into()));
    }
    let rows = sqlx::query(
        r#"SELECT b.id, b.name, b.location, b.phone, b.description, b.shop_photos, b.shop_opening_hours,
                  COALESCE((
                    SELECT json_agg(json_build_object(
                      'id', o.id, 'title', o.title, 'discount', o.discount, 'kind', o.kind
                    ) ORDER BY o."createdAt" DESC)
                    FROM shop_live_offers(b.id) o WHERE o.kind = 'PACKAGE'
                  )::text, '[]') AS packages
           FROM businesses b
           WHERE b.type = 'SHOP' AND b.status = 'VERIFIED' AND b."deletedAt" IS NULL
             AND b."hiringProfile"->>'shopCategory' = $1
           ORDER BY b.name
           LIMIT 100"#,
    )
    .bind(&category)
    .fetch_all(&state.db)
    .await?;
    let items = rows
        .iter()
        .map(|row| {
            json!({
                "id": row.get::<Uuid, _>("id").to_string(),
                "name": row.get::<String, _>("name"),
                "location": row.get::<String, _>("location"),
                "phone": row.get::<Option<String>, _>("phone"),
                "description": row.get::<Option<String>, _>("description"),
                "category": category,
                "photos": row.get::<Vec<String>, _>("shop_photos"),
                "openingHours": row.get::<Option<String>,_>("shop_opening_hours"),
                "packages": serde_json::from_str::<Value>(
                    row.get::<String, _>("packages").as_str()
                ).unwrap_or(json!([])),
            })
        })
        .collect();
    Ok(Json(items))
}

async fn list_shop_offers(
    State(state): State<AppState>,
    Query(q): Query<ShopCategoryQuery>,
) -> AppResult<Json<Vec<Value>>> {
    let rows = sqlx::query(
        r#"SELECT o.id, o.title, o.code, b.id AS business_id,
                  nullif(concat_ws(' · ', o.discount, nullif(o.terms->>'exclusion_note','')),'') AS discount,
                  o.category, o.kind, o."endsAt", o."claimMode", b.name,
                  LEAST(o."endsAt", CASE WHEN s.status='ACTIVE' THEN s.expires_at END) AS refresh_at
           FROM businesses b CROSS JOIN LATERAL shop_live_offers(b.id) o
           CROSS JOIN LATERAL shop_current_plan(b.id) s
           JOIN shop_subscription_plans p ON p.code=s.plan_code
           WHERE b.type='SHOP' AND b."deletedAt" IS NULL
             AND o.kind IN ('FLASH', 'NORMAL') AND NOT o.paused
             AND b.status::text = 'VERIFIED'
             AND ($1::text IS NULL OR o.category = $1)
             AND ($2::uuid IS NULL OR o.id=$2)
             AND (o."claimMode"='DISPLAY' OR (
                p.redeem AND s.expires_at>=least(o."endsAt", shop_day_start()+interval '24 hours')
                AND (SELECT count(*) FROM shop_offer_claims c WHERE c."offerId"=o.id AND c."cancelledAt" IS NULL)
                   < least(o."claimLimit",p.coupons_per_batch)))
           ORDER BY o."createdAt" DESC
           LIMIT 200"#,
    )
    .bind(q.category.as_deref())
    .bind(q.offer_id)
    .fetch_all(&state.db)
    .await?;
    let items = rows
        .iter()
        .map(|row| {
            json!({
                "id": row.get::<Uuid, _>("id").to_string(),
                "title": row.get::<String, _>("title"),
                "code": (row.get::<String, _>("claimMode") == "DISPLAY").then(|| row.get::<String, _>("code")),
                "claimMode": row.get::<String, _>("claimMode"),
                "discount": row.get::<Option<String>, _>("discount"),
                "category": row.get::<String, _>("category"),
                "kind": row.get::<String, _>("kind"),
                "businessId": row.get::<Uuid, _>("business_id"),
                "businessName": row.get::<String, _>("name"),
                "endsAt": crate::common::pg::date_json(row, "endsAt"),
                "refreshAt": crate::common::pg::date_json(row, "refresh_at"),
            })
        })
        .collect();
    Ok(Json(items))
}

async fn create_shop_offer(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<ShopOfferBody>,
) -> AppResult<Json<Value>> {
    let kind = body.kind.trim().to_uppercase();
    if !["FLASH", "NORMAL", "PACKAGE"].contains(&kind.as_str()) {
        return Err(AppError::BadRequest(
            "Offer kind must be flash, normal, or package".into(),
        ));
    }
    let title = body.title.trim();
    let code = body.code.trim();
    let mode = body.claimMode.as_deref().unwrap_or("DISPLAY");
    let claim_mode = mode == "CLAIM";
    if !matches!(mode, "DISPLAY" | "CLAIM")
        || (claim_mode && kind == "PACKAGE")
        || body
            .claimLimit
            .is_some_and(|limit| !claim_mode || limit < 1)
    {
        return Err(AppError::BadRequest(
            "Choose a valid offer claim mode and limit".into(),
        ));
    }
    if title.is_empty() || title.len() > 120 || (!claim_mode && code.is_empty()) || code.len() > 40
    {
        return Err(AppError::BadRequest("Add a title and a short code".into()));
    }
    let ends_at = match body.endsAt.as_deref() {
        Some(raw) => Some(
            chrono::DateTime::parse_from_rfc3339(raw)
                .map_err(|_| AppError::BadRequest("Offer end time is invalid".into()))?
                .with_timezone(&chrono::Utc),
        ),
        None => None,
    };
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, uid, &id).await?;
    if ends_at.is_some_and(|end| end <= chrono::Utc::now()) {
        return Err(AppError::BadRequest("Choose a future end time".into()));
    }
    let category = body
        .category
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or(shop.category.as_deref())
        .unwrap_or("");
    if !shop_category_ok(category) {
        return Err(AppError::BadRequest("Choose the shop category".into()));
    }
    shop_plans::check_offer(
        &mut tx,
        shop.id,
        claim_mode,
        body.claimLimit,
        body.repeatFromId,
    )
    .await?;
    let offer_id = Uuid::new_v4();
    if !claim_mode {
        shop_flow::check_window(&mut tx, shop.id, offer_id, None, None, ends_at).await?;
    }
    sqlx::query(
        r#"INSERT INTO shop_offers (id, "businessId", kind, title, code, discount, category, "endsAt", "claimMode", "claimLimit", repeated_from,"createdAt",service_date)
           VALUES ($1, $2, $3, $4, $5, $6, $7,
                   CASE WHEN $9='CLAIM' THEN LEAST($8::timestamptz,shop_day_start()+interval '24 hours') ELSE $8 END,
                   $9, $10, $11, statement_timestamp(),CASE WHEN $9='CLAIM' THEN (statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date END)"#,
    )
    .bind(offer_id)
    .bind(shop.id)
    .bind(&kind)
    .bind(title)
    .bind(code)
    .bind(body.discount.as_deref().map(str::trim).filter(|s| !s.is_empty()))
    .bind(category)
    .bind(ends_at)
    .bind(mode)
    .bind(body.claimLimit)
    .bind(body.repeatFromId)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(json!({ "id": offer_id.to_string() })))
}

async fn create_shop_enquiry(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<ShopEnquiryBody>,
) -> AppResult<Json<Value>> {
    let place = body.placeName.trim();
    let message = body.message.trim();
    let category = body.category.trim();
    if place.is_empty() || message.is_empty() || !shop_category_ok(category) {
        return Err(AppError::BadRequest(
            "Add the place, category, and a message".into(),
        ));
    }
    if message.len() > 2000 {
        return Err(AppError::BadRequest("Message is too long".into()));
    }
    let business_id = match body.businessId.as_deref() {
        Some(raw) if !raw.is_empty() => Some(Uuid::parse_str(raw)?),
        _ => None,
    };
    let customer_id = Uuid::parse_str(&user.user_id)?;
    let id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO shop_enquiries
           (id, "businessId", "customerId", "placeName", category, package, message)
           VALUES ($1, $2, $3, $4, $5, $6, $7)"#,
    )
    .bind(id)
    .bind(business_id)
    .bind(customer_id)
    .bind(place)
    .bind(category)
    .bind(
        body.package
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty()),
    )
    .bind(message)
    .execute(&state.db)
    .await?;
    Ok(Json(json!({ "id": id.to_string() })))
}

async fn list_shop_enquiries(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Vec<Value>>> {
    let mut tx = state.db.begin().await?;
    let shop = owned_shop(&mut tx, Uuid::parse_str(&user.user_id)?, &id).await?;
    let rows = sqlx::query(
        r#"SELECT id, "placeName", category, package, message, "createdAt"
           FROM shop_enquiries WHERE "businessId" = $1 ORDER BY "createdAt" DESC LIMIT 100"#,
    )
    .bind(shop.id)
    .fetch_all(&mut *tx)
    .await?;
    tx.commit().await?;
    let items = rows
        .iter()
        .map(|row| {
            json!({
                "id": row.get::<Uuid, _>("id").to_string(),
                "placeName": row.get::<String, _>("placeName"),
                "category": row.get::<String, _>("category"),
                "package": row.get::<Option<String>, _>("package"),
                "message": row.get::<String, _>("message"),
                "createdAt": crate::common::pg::date_json(row, "createdAt"),
            })
        })
        .collect();
    Ok(Json(items))
}
