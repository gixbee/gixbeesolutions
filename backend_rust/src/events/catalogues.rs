use super::*;
use sqlx::PgConnection;

mod decoration;
mod makeup;
mod makeup_search;

// Package choices are shared across caterers. They are never independently
// priced items in a vendor's catalogue. Keep published dish IDs stable.
static PACKAGE_DISHES: std::sync::LazyLock<Value> = std::sync::LazyLock::new(|| {
    serde_json::from_str(include_str!("catering_menu.json")).expect("valid catering menu")
});
const MAX_CATALOGUE_BYTES: usize = 300_000;
const MAX_TEXT: usize = 3000;

pub(super) fn routes() -> Router<AppState> {
    Router::new().route("/catalogues", get(discover)).route(
        "/catalogues/{business_id}/{service}",
        get(get_catalogue).put(save_catalogue),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Browse {
    service_type: String,
    city_id: Uuid,
    day: Option<chrono::NaiveDate>,
    vendor_id: Option<Uuid>,
    package_category: Option<String>,
    choice: Option<String>,
    gender: Option<String>,
    events: Option<String>,
    service_ids: Option<String>,
    min_price: Option<i64>,
    max_price: Option<i64>,
    limit: Option<u32>,
    offset: Option<u32>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Save {
    revision: i32,
    catalogue: Value,
}

pub(super) fn validate_service(service: &str) -> AppResult<()> {
    if matches!(
        service,
        "PHOTOGRAPHY" | "CATERING" | "DECORATION" | "MAKEUP"
    ) {
        return Ok(());
    }
    Err(AppError::BadRequest(
        "Choose photography, catering, decoration or makeup".into(),
    ))
}

async fn discover(
    State(state): State<AppState>,
    user: AuthUser,
    Query(query): Query<Browse>,
) -> AppResult<Json<Vec<Value>>> {
    validate_service(&query.service_type)?;
    let minimum = query.min_price.unwrap_or(0);
    if minimum < 0 || query.max_price.is_some_and(|max| max < minimum) {
        return Err(AppError::BadRequest("Check the package budget".into()));
    }
    if query.service_type == "MAKEUP" {
        return makeup_search::discover(&state.db, Uuid::parse_str(&user.user_id)?, query).await;
    }
    let decoration = query.service_type == "DECORATION";
    let day = query.day;
    // Named lookups refresh a vendor's entire menu, independently of the
    // original search budget. Both paths still enforce ownership and dates.
    let search = decoration && query.vendor_id.is_none();
    let vendors = sqlx::query_scalar(concat!(
        include_str!("covered_vendors.sql"),
        r#"
        SELECT jsonb_build_object('businessId', b.id, 'name', b.name,
               'location', b.location, 'catalogue',
               jsonb_set(c.catalogue,'{items}',
                  (SELECT jsonb_agg(item ORDER BY ord)
                   FROM jsonb_array_elements(c.catalogue->'items') WITH ORDINALITY AS t(item,ord)
                   WHERE item->'active' IS DISTINCT FROM 'false'::jsonb)))
           FROM covered c JOIN businesses b ON b.id=c.id
           CROSS JOIN (SELECT $3::date AS day) requested
           WHERE ($1 <> 'DECORATION' OR b."ownerId" <> $4)
           AND ($1 <> 'PHOTOGRAPHY' OR c.catalogue->'listingActive' IS DISTINCT FROM 'false'::jsonb)
           AND ($5::uuid IS NULL OR b.id = $5)
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(c.catalogue->'items') item
                         WHERE item->'active' IS DISTINCT FROM 'false'::jsonb
                            AND ($1 <> 'DECORATION' OR "#,
        include_str!("decoration_matches.sql"),
        r#"))
           AND ($3::date IS NULL OR "#,
        include_str!("vendor_available.sql"),
        r#")
           ORDER BY COALESCE((SELECT MAX(CASE g.tier WHEN 'PRO' THEN 2 ELSE 1 END)
                    FROM platform_plan_grants g WHERE g.user_id=b."ownerId"
                      AND g.family='SERVICE' AND g.valid_until>NOW()),0) DESC,
                    b.name,b.id LIMIT $10 OFFSET $11"#,
    ))
    .bind(query.service_type)
    .bind(query.city_id)
    .bind(day)
    .bind(Uuid::parse_str(&user.user_id)?)
    .bind(query.vendor_id)
    .bind(query.package_category.filter(|_| search))
    .bind(query.choice.filter(|_| search))
    .bind(if search { minimum } else { 0 })
    .bind(query.max_price.filter(|_| search))
    .bind(i64::from(query.limit.unwrap_or(100).clamp(1, 100)))
    .bind(i64::from(query.offset.unwrap_or(0)))
    .fetch_all(&state.db)
    .await?;
    Ok(Json(vendors))
}

async fn get_catalogue(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, service)): Path<(Uuid, String)>,
) -> AppResult<Json<Value>> {
    validate_service(&service)?;
    let (status, catering, hall, decor_or_makeup, mut value): (String, bool, bool, bool, Value) =
        sqlx::query_as(&format!(
            r#"SELECT b.status::text, {OFFERS_CATERING}, {OFFERS_HALL}, {OFFERS_DECORATION_OR_MAKEUP},
               jsonb_build_object('revision', COALESCE(c.revision,0),
                 'catalogue', COALESCE(c.catalogue, '{{"items":[],"photos":[]}}'::jsonb))
           FROM businesses b LEFT JOIN event_service_catalogues c
             ON c."businessId"=b.id AND c."serviceType"=$3
           WHERE b.id=$1 AND b."ownerId"=$2 AND b.type='SERVICE'
             AND (b."serviceType"::text=$3 OR b."eventServices" ? $3)"#,
        ))
        .bind(business)
        .bind(Uuid::parse_str(&user.user_id)?)
        .bind(&service)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(|| AppError::NotFound("Business service not found".into()))?;
    require_service_verification(&status, catering, hall, decor_or_makeup)?;
    if service == "CATERING" {
        value["packageDishes"] = PACKAGE_DISHES.clone();
    } else if service == "MAKEUP" {
        value["registeredArea"] = makeup::registered_area(&state.db, business).await?;
        makeup::ensure_registered_area(&mut value, false)?;
    }
    Ok(Json(value))
}

async fn save_catalogue(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, service)): Path<(Uuid, String)>,
    Json(mut input): Json<Save>,
) -> AppResult<Json<Value>> {
    validate_service(&service)?;
    validate_catalogue(&input.catalogue, &service)?;
    if service == "CATERING" {
        populate_menus(&mut input.catalogue)?;
        if input.catalogue.to_string().len() > MAX_CATALOGUE_BYTES {
            return Err(AppError::BadRequest("Catalogue is too large".into()));
        }
    }
    let mut tx = state.db.begin().await?;
    let (status, catering, hall, decor_or_makeup): (String, bool, bool, bool) =
        sqlx::query_as(&format!(
            r#"SELECT status::text, {OFFERS_CATERING}, {OFFERS_HALL}, {OFFERS_DECORATION_OR_MAKEUP}
           FROM businesses b WHERE id=$1 AND "ownerId"=$2 AND type='SERVICE'
           AND b."deletedAt" IS NULL AND ("serviceType"::text=$3 OR "eventServices" ? $3) FOR UPDATE"#,
        ))
        .bind(business)
        .bind(Uuid::parse_str(&user.user_id)?)
        .bind(&service)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| AppError::NotFound("Business service not found".into()))?;
    require_service_verification(&status, catering, hall, decor_or_makeup)?;
    let (revision, previous): (i32,Value) = sqlx::query_as(
        r#"SELECT revision,catalogue FROM event_service_catalogues WHERE "businessId"=$1 AND "serviceType"=$2"#,
    )
    .bind(business)
    .bind(&service)
    .fetch_optional(&mut *tx)
    .await?
    .unwrap_or((0,Value::Null));
    if revision != input.revision {
        return Err(AppError::Conflict(
            "Catalogue changed. Reload before saving again.".into(),
        ));
    }
    // Defaults are also sent by older clients on a first catalogue save. Only an
    // actual availability policy change needs calendar access.
    let makeup = service == "MAKEUP";
    let policy_changed = [
        ("minNoticeDays", if makeup { 2 } else { 0 }),
        ("maxAdvanceDays", if makeup { 180 } else { 730 }),
        ("maxBookingsPerDay", if makeup { 3 } else { 1 }),
    ]
    .iter()
    .any(|&(field, default)| {
        previous[field].as_i64().unwrap_or(default)
            != input.catalogue[field].as_i64().unwrap_or(default)
    });
    if policy_changed {
        crate::businesses::service_plans::require_calendar(&mut tx, business, false).await?;
    }
    let service_cities: Vec<Uuid> = input.catalogue["serviceCityIds"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|city| {
            serde_json::from_value(city.clone())
                .map_err(|_| AppError::BadRequest("Choose valid service areas".into()))
        })
        .collect::<AppResult<_>>()?;
    let valid_cities: i64 =
        sqlx::query_scalar(r#"SELECT count(*) FROM cities WHERE id=ANY($1) AND "isActive""#)
            .bind(&service_cities)
            .fetch_one(&mut *tx)
            .await?;
    if valid_cities != service_cities.len() as i64 {
        return Err(AppError::BadRequest(
            "Choose active, distinct service areas".into(),
        ));
    }
    let mut value = json!({});
    value["catalogue"] = input.catalogue;
    if service == "MAKEUP" {
        value["registeredArea"] = makeup::registered_area(&mut *tx, business).await?;
        makeup::ensure_registered_area(&mut value, true)?;
    }
    let area_ids = service_area_ids(&value["catalogue"])?;
    if !area_ids.is_empty() {
        let valid_areas: i64 = sqlx::query_scalar(
            r#"SELECT count(*) FROM hiring_locations
               WHERE id = ANY($1) AND "isActive" AND kind IN ('STATE','DISTRICT')"#,
        )
        .bind(&area_ids)
        .fetch_one(&mut *tx)
        .await?;
        if valid_areas != area_ids.len() as i64 {
            return Err(AppError::BadRequest(
                "Choose active states or districts".into(),
            ));
        }
    }
    let before = crate::businesses::service_plans::usage(&mut tx, business).await?;
    let revision: i32 = sqlx::query_scalar(
        r#"INSERT INTO event_service_catalogues ("businessId","serviceType",catalogue)
           VALUES ($1,$2,$3)
           ON CONFLICT ("businessId","serviceType") DO UPDATE
           SET catalogue=EXCLUDED.catalogue, revision=event_service_catalogues.revision+1
           RETURNING revision"#,
    )
    .bind(business)
    .bind(service)
    .bind(&value["catalogue"])
    .fetch_one(&mut *tx)
    .await?;
    crate::businesses::service_plans::check_changes(&mut tx, business, before).await?;
    tx.commit().await?;
    if policy_changed {
        crate::businesses::service_plans::notify_calendar(&state, business);
    }
    value["revision"] = json!(revision);
    Ok(Json(value))
}

fn service_area_ids(catalogue: &Value) -> AppResult<Vec<String>> {
    let Some(areas) = catalogue.get("serviceAreaIds") else {
        return Ok(Vec::new());
    };
    let areas = areas
        .as_array()
        .ok_or_else(|| AppError::BadRequest("Choose active states or districts".into()))?;
    let mut seen = std::collections::HashSet::new();
    let mut ids = Vec::with_capacity(areas.len());
    for area in areas {
        let id = area
            .as_str()
            .map(str::trim)
            .filter(|id| !id.is_empty())
            .ok_or_else(|| AppError::BadRequest("Choose active states or districts".into()))?
            .to_string();
        if !seen.insert(id.clone()) {
            return Err(AppError::BadRequest(
                "Choose active states or districts".into(),
            ));
        }
        ids.push(id);
    }
    Ok(ids)
}

fn validate_catalogue(catalogue: &Value, service: &str) -> AppResult<()> {
    let invalid = || AppError::BadRequest("Check the catalogue fields and pricing".into());
    let items = catalogue["items"].as_array().ok_or_else(invalid)?;
    let photos = catalogue["photos"].as_array().ok_or_else(invalid)?;
    let mut ids = std::collections::HashSet::new();
    // Keep the payload budget in bytes and count display fields in Unicode
    // scalar values, matching Dart String.runes for Indic scripts and emoji.
    if catalogue.to_string().len() > MAX_CATALOGUE_BYTES {
        return Err(AppError::BadRequest("Catalogue is too large".into()));
    }
    if catalogue["about"].as_str().unwrap_or("").chars().count() > MAX_TEXT {
        return Err(AppError::BadRequest(
            "Keep the catalogue introduction to 3000 characters or fewer".into(),
        ));
    }
    if items.len() > 150
        || (service == "PHOTOGRAPHY"
            && catalogue
                .get("listingActive")
                .is_some_and(|v| !v.is_boolean()))
        || photos.len() > 24
        || catalogue
            .get("serviceCityIds")
            .is_some_and(|areas| areas.as_array().is_none_or(|a| a.len() > 30))
        || catalogue.get("serviceAreaIds").is_some_and(|areas| {
            areas.as_array().is_none_or(|list| {
                list.len() > 1000
                    || list.iter().any(|id| {
                        !id.as_str()
                            .is_some_and(|value| !value.trim().is_empty() && value.len() <= 80)
                    })
            })
        })
        || catalogue
            .get("maxBookingsPerDay")
            .is_some_and(|v| v.as_i64().is_none_or(|n| !(1..=50).contains(&n)))
        || catalogue
            .get("maxAdvanceDays")
            .is_some_and(|v| v.as_i64().is_none_or(|n| !(1..=730).contains(&n)))
        || catalogue.get("minNoticeDays").is_some_and(|v| {
            v.as_i64().is_none_or(|n| {
                n < 0 || n > 365 || n > catalogue["maxAdvanceDays"].as_i64().unwrap_or(730)
            })
        })
        || photos.iter().any(|photo| !valid_photo(photo))
    {
        return Err(invalid());
    }
    if service == "MAKEUP" {
        makeup::validate_settings(catalogue)?;
    }
    for item in items {
        let id = item["id"]
            .as_str()
            .and_then(|id| Uuid::parse_str(id).ok())
            .ok_or_else(invalid)?;
        let name = item["name"].as_str().unwrap_or("").trim();
        if name.is_empty() || name.chars().count() > 150 {
            return Err(AppError::BadRequest(
                "Enter a catalogue item or package name of 1–150 characters".into(),
            ));
        }
        if item["description"].as_str().unwrap_or("").chars().count() > MAX_TEXT {
            return Err(AppError::BadRequest(
                "Keep the item or package description to 3000 characters or fewer".into(),
            ));
        }
        if !ids.insert(id)
            || !matches!(item["kind"].as_str(), Some("PACKAGE" | "ITEM"))
            || item.get("active").is_some_and(|value| !value.is_boolean())
            || [
                "includes",
                "policy",
                "category",
                "delivery",
                "paymentStages",
                "diet",
                "serveStyle",
            ]
            .iter()
            .any(|key| item[*key].as_str().unwrap_or("").chars().count() > MAX_TEXT)
        {
            return Err(invalid());
        }
        if service == "MAKEUP" {
            makeup::validate(item)?;
        } else if service == "PHOTOGRAPHY" || service == "DECORATION" {
            if service == "PHOTOGRAPHY" {
                validate_photography_metadata(item)?;
            } else {
                validate_decoration_metadata(item)?;
            }
            if !valid_price(item["price"].as_i64()) {
                return Err(invalid());
            }
        } else {
            validate_catering_discounts(item)?;
            let tiers = item["tiers"].as_array().ok_or_else(invalid)?;
            let mut previous_end = 0;
            if tiers.is_empty() || tiers.len() > 20 {
                return Err(invalid());
            }
            for tier in tiers {
                let min = tier["minGuests"].as_i64().ok_or_else(invalid)?;
                let max = tier["maxGuests"].as_i64().ok_or_else(invalid)?;
                if min <= previous_end
                    || max < min
                    || max > 100000
                    || !valid_price(tier["price"].as_i64())
                {
                    return Err(invalid());
                }
                previous_end = max;
            }
        }
    }
    Ok(())
}

fn valid_photo(photo: &Value) -> bool {
    photo.as_str().is_some_and(|url| {
        url.len() <= 600 && (url.starts_with("/uploads/") || url.starts_with("https://"))
    })
}

fn validate_discount(item: &Value, invalid: fn() -> AppError) -> AppResult<()> {
    match (item.get("listPrice"), item.get("discountPct")) {
        (None, None) => {}
        (Some(list), Some(pct)) => {
            let list = list.as_i64().ok_or_else(invalid)?;
            let pct = pct.as_i64().ok_or_else(invalid)?;
            let offered = item["price"].as_i64().ok_or_else(invalid)?;
            if !valid_price(Some(list))
                || !(0..=90).contains(&pct)
                || offered != (list * (100 - pct) + 50) / 100
            {
                return Err(invalid());
            }
        }
        _ => return Err(invalid()),
    }
    Ok(())
}

/// Decoration uses a fixed event price (never a client-supplied amount).
/// Discounts are recomputed in integer rupees, matching Flutter's preview.
fn validate_decoration_metadata(item: &Value) -> AppResult<()> {
    let invalid = || AppError::BadRequest("Check decoration items, pricing and add-ons".into());
    if item.get("addon").is_some_and(|v| !v.is_boolean())
        || (item["kind"] == "PACKAGE" && item["addon"] == true)
    {
        return Err(invalid());
    }
    validate_discount(item, invalid)?;
    // Earlier listings have no structured fields or version. Keep those
    // editable and require a complete contract for the new wizard format.
    if item.get("decorationVersion").is_some()
        || item.get("components").is_some()
        || item.get("categoryId").is_some()
        || item.get("packageCategory").is_some()
    {
        decoration::validate(item)?;
    }
    Ok(())
}

/// The new Flutter photography wizards store structured metadata inside
/// catalogue JSONB. Validate the structure, not just the base package price.
fn validate_photography_metadata(item: &Value) -> AppResult<()> {
    let invalid = || AppError::BadRequest("Check photography package details".into());
    // Customer-facing amount must equal the published list price minus the
    // owner-entered percentage. The event quote selects the saved 'price',
    // never client-supplied discounts or list prices.
    validate_discount(item, invalid)?;
    for key in [
        "coverageNotes",
        "photographerTeam",
        "videographerTeam",
        "duration",
        "team",
        "extrasNotes",
        "customerRequirements",
        "packageLevel",
        "equipmentNote",
        "qualityNote",
    ] {
        if item
            .get(key)
            .is_some_and(|v| v.as_str().is_none_or(|s| s.len() > 3000))
        {
            return Err(invalid());
        }
    }
    for key in ["functions", "ceremonies", "inclusions", "extras"] {
        if let Some(value) = item.get(key) {
            let items = value.as_array().ok_or_else(invalid)?;
            if items.len() > 20
                || items.iter().any(|v| {
                    v.as_str()
                        .is_none_or(|s| s.trim().is_empty() || s.len() > 150)
                })
            {
                return Err(invalid());
            }
            let distinct = items
                .iter()
                .filter_map(Value::as_str)
                .collect::<std::collections::HashSet<_>>();
            if distinct.len() != items.len() {
                return Err(invalid());
            }
        }
    }
    // Details are optional for legacy catalogues. Enforce a bounded shape
    // for structured per-function coverage and per-deliverable quantities.
    for key in [
        "functionCoverage",
        "deliverableDetails",
        "deliveryTimelines",
    ] {
        if let Some(rows) = item.get(key) {
            let rows = rows.as_object().ok_or_else(invalid)?;
            if rows.len() > 30
                || rows.iter().any(|(name, entry)| {
                    name.trim().is_empty()
                        || name.len() > 150
                        || !entry.is_object()
                        || entry.to_string().len() > 2400
                })
            {
                return Err(invalid());
            }
        }
    }
    for key in ["policyRules", "cancelRules", "rescheduleRules"] {
        if let Some(rules) = item.get(key) {
            let rules = rules.as_array().ok_or_else(invalid)?;
            if rules.len() > 10
                || rules.iter().any(|row| {
                    row["label"]
                        .as_str()
                        .is_none_or(|s| s.trim().is_empty() || s.len() > 150)
                        || row["deductionPercent"]
                            .as_i64()
                            .is_none_or(|p| !(0..=100).contains(&p))
                })
            {
                return Err(invalid());
            }
        }
    }
    if let Some(prices) = item.get("extraPrices") {
        let prices = prices.as_object().ok_or_else(invalid)?;
        let selected = item["extras"].as_array().ok_or_else(invalid)?;
        if prices.len() > 20
            || prices.iter().any(|(key, amount)| {
                key.trim().is_empty()
                    || key.len() > 150
                    || !selected
                        .iter()
                        .any(|name| name.as_str() == Some(key.as_str()))
                    || amount
                        .as_i64()
                        .is_none_or(|v| !(0..=10_000_000).contains(&v))
            })
        {
            return Err(invalid());
        }
    }
    if let Some(qty) = item.get("deliverableDetails") {
        for detail in qty.as_object().ok_or_else(invalid)?.values() {
            if detail
                .get("quantity")
                .is_some_and(|value| value.as_i64().is_none_or(|n| !(1..=100_000).contains(&n)))
            {
                return Err(invalid());
            }
        }
    }
    if let Some(timing) = item.get("deliveryTimelines") {
        for detail in timing.as_object().ok_or_else(invalid)?.values() {
            if detail
                .get("days")
                .is_some_and(|value| value.as_i64().is_none_or(|n| !(0..=730).contains(&n)))
            {
                return Err(invalid());
            }
        }
    }
    if item
        .get("extraHourPrice")
        .is_some_and(|v| v.as_i64().is_none_or(|p| !(0..=10_000_000).contains(&p)))
    {
        return Err(invalid());
    }
    if let Some(stages) = item.get("paymentSplit") {
        if item["kind"] != "PACKAGE" {
            return Err(invalid());
        }
        let stages = stages.as_array().ok_or_else(invalid)?;
        if stages.is_empty() || stages.len() > 6 {
            return Err(invalid());
        }
        let mut total = 0_i64;
        for stage in stages {
            let label = stage["label"].as_str().ok_or_else(invalid)?;
            let pct = stage["percent"].as_i64().ok_or_else(invalid)?;
            if label.trim().is_empty() || label.len() > 150 || !(1..=100).contains(&pct) {
                return Err(invalid());
            }
            total += pct;
        }
        if total != 100 {
            return Err(invalid());
        }
    }
    Ok(())
}

/// Optional catering offers must agree with their published per-guest slabs.
/// Prevent clients from sending a fake discount badge without discounted prices.
fn validate_catering_discounts(item: &Value) -> AppResult<()> {
    let invalid = || AppError::BadRequest("Check catering discount and guest pricing".into());
    let pct = item
        .get("discountPct")
        .map(|v| v.as_i64().ok_or_else(invalid))
        .transpose()?
        .unwrap_or(0);
    if !(0..=90).contains(&pct) {
        return Err(invalid());
    }
    let Some(base) = item.get("baseTiers") else {
        if pct != 0 {
            return Err(invalid());
        }
        return Ok(());
    };
    let base = base.as_array().ok_or_else(invalid)?;
    let displayed = item["tiers"].as_array().ok_or_else(invalid)?;
    if base.is_empty() || base.len() != displayed.len() || base.len() > 20 {
        return Err(invalid());
    }
    if let Some(mode) = item.get("rateMode") {
        match mode.as_str() {
            Some("flat") => {
                if base.len() != 1
                    || base[0]["minGuests"].as_i64() != Some(1)
                    || base[0]["maxGuests"].as_i64() != Some(100000)
                {
                    return Err(invalid());
                }
            }
            Some("tiered") => {}
            _ => return Err(invalid()),
        }
    }
    for (raw, shown) in base.iter().zip(displayed.iter()) {
        let min = raw["minGuests"].as_i64().ok_or_else(invalid)?;
        let max = raw["maxGuests"].as_i64().ok_or_else(invalid)?;
        let price = raw["price"].as_i64().ok_or_else(invalid)?;
        if !valid_price(Some(price))
            || shown["minGuests"].as_i64() != Some(min)
            || shown["maxGuests"].as_i64() != Some(max)
        {
            return Err(invalid());
        }
        let after_discount = ((price * (100 - pct) + 50) / 100).max(1);
        if shown["price"].as_i64() != Some(after_discount) {
            return Err(invalid());
        }
    }
    Ok(())
}

fn populate_menus(catalogue: &mut Value) -> AppResult<()> {
    let items = catalogue["items"].as_array_mut().expect("validated items");
    let dishes: std::collections::HashMap<_, _> = items
        .iter()
        .filter(|item| item["kind"] == "ITEM")
        .chain(PACKAGE_DISHES.as_array().expect("dish list"))
        .filter_map(|item| {
            let name = item["name"].as_str()?.to_owned();
            let diet = item["diet"].as_str().unwrap_or_default().to_lowercase();
            Some((item["id"].as_str()?.to_owned(), (name, diet)))
        })
        .collect();
    for package in items.iter_mut().filter(|item| item["kind"] == "PACKAGE") {
        let Some(ids) = package.get("dishIds") else {
            continue;
        };
        let mut selected = std::collections::HashSet::new();
        let vegetarian = package["diet"] == "veg";
        let menu = ids
            .as_array()
            .ok_or_else(|| AppError::BadRequest("Choose dishes from the menu".into()))?
            .iter()
            .map(|value| {
                value
                    .as_str()
                    .filter(|id| selected.insert(*id))
                    .and_then(|id| dishes.get(id))
                    .filter(|(_, diet)| {
                        !vegetarian || !(diet.contains("non") || diet.contains("meat"))
                    })
                    .map(|(name, _)| name.as_str())
                    .ok_or_else(|| {
                        AppError::BadRequest(
                            "Choose distinct dishes matching the package diet".into(),
                        )
                    })
            })
            .collect::<AppResult<Vec<_>>>()?;
        package["menuItems"] = json!(menu);
        // Older clients display a text summary. Long menus use menuItems only.
        let summary = menu.join(", ");
        package["includes"] = if summary.chars().count() <= MAX_TEXT {
            json!(summary)
        } else {
            Value::Null
        };
    }
    Ok(())
}

fn valid_price(price: Option<i64>) -> bool {
    price.is_some_and(|price| (1..=10_000_000).contains(&price))
}

pub(super) async fn selection(
    tx: &mut PgConnection,
    business: Uuid,
    service: &str,
    guests: i32,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
    requested: &Value,
) -> AppResult<Value> {
    validate_service(service)?;
    let ids = requested["itemIds"]
        .as_array()
        .ok_or_else(|| AppError::BadRequest("Select a package or service".into()))?;
    if ids.is_empty() || ids.len() > 20 || (service == "PHOTOGRAPHY" && ids.len() != 1) {
        return Err(AppError::BadRequest(
            "Select a package or up to 20 individual items".into(),
        ));
    }
    // Recheck availability while the targeted provider row is locked. A day
    // may have filled up between viewing a listing and sending an interest.
    if service == "MAKEUP" {
        check_makeup_availability(tx, business, start, end).await?;
    }
    let catalogue: Value = sqlx::query_scalar(concat!(
        r#"SELECT c.catalogue FROM event_service_catalogues c CROSS JOIN (SELECT $3::date AS day) requested
           WHERE c."businessId"=$1 AND c."serviceType"=$2
             AND ($2 <> 'PHOTOGRAPHY' OR c.catalogue->'listingActive' IS DISTINCT FROM 'false'::jsonb)
             AND ($3::date IS NULL OR "#,
        include_str!("vendor_available.sql"),
        ")",
    ))
    .bind(business)
    .bind(service)
    .bind((service!="MAKEUP").then(|| india_day(start)))
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| {
        if service == "DECORATION" {
            AppError::Conflict("This decorator is unavailable on the selected date".into())
        } else if service != "MAKEUP" {
            AppError::Conflict("This provider is unavailable on the selected date".into())
        } else {
            AppError::NotFound("This catalogue is no longer available".into())
        }
    })?;
    let today = india_day(Utc::now());
    let days = (india_day(start) - today).num_days();
    if days < catalogue["minNoticeDays"].as_i64().unwrap_or(0)
        || days > catalogue["maxAdvanceDays"].as_i64().unwrap_or(730)
    {
        return Err(AppError::Conflict(
            "Choose a date within the provider's booking window".into(),
        ));
    }
    selected_items(&catalogue, service, guests, ids)
}

fn selected_items(
    catalogue: &Value,
    service: &str,
    guests: i32,
    ids: &[Value],
) -> AppResult<Value> {
    let mut seen = std::collections::HashSet::new();
    let mut lines = Vec::new();
    let mut estimate = 0;
    let mut decoration_packages = 0;
    let mut decoration_regular_items = 0;
    let mut makeup_categories = std::collections::HashSet::new();
    for id in ids {
        let item = catalogue["items"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|item| {
                id.is_string() && item["id"] == *id && item["active"].as_bool() != Some(false)
            })
            .ok_or_else(|| AppError::Conflict("A selected item is no longer available".into()))?;
        if !seen.insert(id.as_str()) {
            return Err(AppError::BadRequest(
                "Select distinct catalogue entries".into(),
            ));
        }
        if service == "MAKEUP" {
            if item["kind"] == "PACKAGE" && ids.len() != 1 {
                return Err(AppError::BadRequest(
                    "Choose one makeup package or individual services".into(),
                ));
            }
            if let Some(category) = item["categoryId"].as_str() {
                if !makeup_categories.insert(category) {
                    return Err(AppError::BadRequest(
                        "Choose only one option per individual service".into(),
                    ));
                }
            }
        }
        if service == "DECORATION" {
            if item["kind"] == "PACKAGE" {
                decoration_packages += 1;
            } else if item["addon"] != true {
                decoration_regular_items += 1;
            }
            // One package may be combined only with explicitly marked add-ons.
            if decoration_packages > 1 || (decoration_packages > 0 && decoration_regular_items > 0)
            {
                return Err(AppError::BadRequest(
                    "Choose one decoration package with add-ons, or standalone services".into(),
                ));
            }
        } else if ids.len() > 1 && item["kind"] != "ITEM" {
            return Err(AppError::BadRequest(
                "Select one package or distinct dishes".into(),
            ));
        }
        let price = if service == "CATERING" {
            item["tiers"]
                .as_array()
                .into_iter()
                .flatten()
                .find(|tier| {
                    tier["minGuests"]
                        .as_i64()
                        .is_some_and(|min| min <= i64::from(guests))
                        && tier["maxGuests"]
                            .as_i64()
                            .is_some_and(|max| max >= i64::from(guests))
                })
                .and_then(|tier| tier["price"].as_i64())
        } else {
            item["price"].as_i64()
        }
        .ok_or_else(|| {
            AppError::Conflict("A selected item has no price for this guest count".into())
        })?;
        estimate += if service == "CATERING" {
            price * i64::from(guests)
        } else {
            price
        };
        lines.push(json!({"item": item, "unitPrice": price}));
    }
    if service == "DECORATION" && decoration_packages == 0 && decoration_regular_items != ids.len()
    {
        return Err(AppError::BadRequest(
            "Select a decoration package for add-ons".into(),
        ));
    }
    if estimate > 999_999_999 {
        return Err(AppError::BadRequest(
            "The selected estimate is above the supported quote amount".into(),
        ));
    }
    Ok(json!({"kind": service, "items": lines, "estimate": estimate}))
}

fn india_day(instant: DateTime<Utc>) -> chrono::NaiveDate {
    instant
        .with_timezone(&chrono::FixedOffset::east_opt(19800).unwrap())
        .date_naive()
}

pub(super) async fn check_makeup_availability(
    conn: &mut PgConnection,
    business: Uuid,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> AppResult<()> {
    super::calendar::check_makeup_overlap(conn, business, start, end).await?;
    // Enforce the window, closures and capacity on every day, even for
    // a generic city enquiry without a previously saved catalogue.
    let available: bool = sqlx::query_scalar(concat!(
        r#"WITH c AS (SELECT $1::uuid AS "businessId", 'MAKEUP' AS "serviceType",
                  (SELECT catalogue FROM event_service_catalogues
                   WHERE "businessId"=$1 AND "serviceType"='MAKEUP') AS catalogue)
               SELECT bool_and("#,
        include_str!("vendor_available.sql"),
        r#") FROM c CROSS JOIN (
                 SELECT $2::date + n AS day FROM generate_series(0, $3::date - $2::date) n
               ) requested"#,
    ))
    .bind(business)
    .bind(india_day(start))
    .bind(india_day(end - chrono::Duration::microseconds(1)))
    .fetch_one(conn)
    .await?;
    if available {
        Ok(())
    } else {
        Err(AppError::Conflict(
            "This makeup service is unavailable on an event day".into(),
        ))
    }
}

pub(super) async fn check_daily_limit(
    conn: &mut PgConnection,
    business: Uuid,
    service: &str,
    plan: Uuid,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> AppResult<()> {
    if !matches!(service, "PHOTOGRAPHY" | "CATERING" | "DECORATION") {
        return Ok(());
    }
    let limit: Option<i64> = sqlx::query_scalar::<_, Option<i64>>(
        r#"SELECT COALESCE((catalogue->>'maxBookingsPerDay')::bigint,1) FROM event_service_catalogues
           WHERE "businessId"=$1 AND "serviceType"=$2"#,
    )
    .bind(business)
    .bind(service)
    .fetch_optional(&mut *conn)
    .await?
    .flatten();
    if let Some(limit) = limit.or_else(|| (service == "PHOTOGRAPHY").then_some(1)) {
        let full: bool = sqlx::query_scalar(
            r#"SELECT EXISTS (
                  SELECT 1 FROM generate_series($4::date::timestamp,$5::date::timestamp,interval '1 day') day
                  JOIN (
                    SELECT COALESCE(q."intervalStart",p."startTime") AS starts,
                           COALESCE(q."intervalEnd",p."endTime") AS ends, q.id::text AS booking
                    FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
                    WHERE q."businessId"=$1 AND q."serviceType"=$2 AND q."planId"<>$3
                      AND q.status IN ('CONFIRMED','CANCEL_REQUESTED','COMPLETED') AND p."cancelledAt" IS NULL
                    UNION ALL
                    SELECT "startAt","endAt",COALESCE(details->>'bookingId',id::text)
                    FROM event_active_vendor_calendar
                    WHERE "businessId"=$1 AND "cancelledAt" IS NULL
                  ) occupied ON (occupied.starts AT TIME ZONE 'Asia/Kolkata')<day+interval '1 day'
                    AND (occupied.ends AT TIME ZONE 'Asia/Kolkata')>day
                  GROUP BY day HAVING count(DISTINCT booking) >= $6
                )"#,
        )
        .bind(business).bind(service).bind(plan).bind(india_day(start))
        .bind(india_day(end - chrono::Duration::microseconds(1))).bind(limit)
        .fetch_one(&mut *conn).await?;
        if full {
            return Err(AppError::Conflict(
                "The provider is fully booked on an event day".into(),
            ));
        }
    }
    Ok(())
}

#[cfg(test)]
mod catalogue_metadata_tests {
    use super::*;

    #[test]
    fn decoration_catalogue_supports_packages_and_addons() {
        let catalogue = json!({
            "photos":[],
            "items":[
                {"id":"123e4567-e89b-42d3-a456-426614174000","kind":"PACKAGE",
                 "name":"Wedding stage","price":18000,"listPrice":20000,
                 "discountPct":10,"active":true},
                {"id":"123e4567-e89b-42d3-a456-426614174001","kind":"ITEM",
                 "name":"Extra flower arch","price":2500,"addon":true,"active":true}
            ]
        });
        assert!(validate_service("DECORATION").is_ok());
        assert!(validate_catalogue(&catalogue, "DECORATION").is_ok());
    }

    #[test]
    fn decoration_rejects_fake_prices_and_package_addon_flag() {
        let mut item = json!({"kind":"PACKAGE","price":18000,
            "listPrice":20000,"discountPct":10});
        assert!(validate_decoration_metadata(&item).is_ok());
        item["price"] = json!(18001);
        assert!(validate_decoration_metadata(&item).is_err());
        item["price"] = json!(18000);
        item["addon"] = json!(true);
        assert!(validate_decoration_metadata(&item).is_err());
    }

    #[test]
    fn rejects_malformed_photo_payment_split() {
        let item = json!({
            "kind":"PACKAGE",
            "paymentSplit":[
                {"label":"Advance","percent":40},
                {"label":"Final","percent":40}
            ]
        });
        assert!(validate_photography_metadata(&item).is_err());
    }

    #[test]
    fn accepts_wizard_photo_metadata() {
        let item = json!({
            "kind":"PACKAGE",
            "functions":["Wedding","Reception"],
            "inclusions":["Edited Photos"],
            "paymentSplit":[
                {"label":"Advance","percent":30},
                {"label":"Final","percent":70}
            ]
        });
        assert!(validate_photography_metadata(&item).is_ok());
    }

    #[test]
    fn photo_discount_must_match_customer_price() {
        let mut item = json!({
            "kind":"PACKAGE", "price": 51, "listPrice": 101,
            "discountPct": 50
        });
        assert!(validate_photography_metadata(&item).is_ok());
        item["price"] = json!(50);
        assert!(validate_photography_metadata(&item).is_err());
        item["price"] = json!(51);
        item["discountPct"] = json!(91);
        assert!(validate_photography_metadata(&item).is_err());
        item["discountPct"] = json!(50);
        item["listPrice"] = json!(null);
        assert!(validate_photography_metadata(&item).is_err());
    }

    #[test]
    fn validates_structured_photo_owner_metadata() {
        let item = json!({
            "kind":"PACKAGE",
            "price":90000, "listPrice":100000, "discountPct":10,
            "functionCoverage":{"Wedding":{"duration":"6 hours", "side":"Both"}},
            "deliverableDetails":{"Edited Photos":{"quantity":400,"format":"JPG"}},
            "deliveryTimelines":{"Edited Photos":{"days":15}},
            "policyRules":[{"label":"30+ days","deductionPercent":10}],
            "paymentSplit":[
                {"label":"Booking advance","percent":30},
                {"label":"Event day","percent":40},
                {"label":"Before album printing","percent":20},
                {"label":"Final","percent":10}
            ]
        });
        assert!(validate_photography_metadata(&item).is_ok());
        let mut bad = item.clone();
        bad["deliverableDetails"] = json!([{"quantity":400}]);
        assert!(validate_photography_metadata(&bad).is_err());
    }

    #[test]
    fn rejects_photo_invalid_addons_and_policy_deductions() {
        let mut item = json!({
            "kind":"PACKAGE","price":10000,"listPrice":10000,"discountPct":0,
            "extras":["Drone / Helicam"],
            "extraPrices":{"Drone / Helicam":2000},
            "cancelRules":[{"label":"30 days or more","deductionPercent":10}],
            "rescheduleRules":[{"label":"30 days or more","deductionPercent":0}],
            "deliverableDetails":{"Edited Photos":{"quantity":100}},
            "deliveryTimelines":{"Edited Photos":{"days":15}}
        });
        assert!(validate_photography_metadata(&item).is_ok());
        item["extraPrices"]["Other"] = json!(900);
        assert!(validate_photography_metadata(&item).is_err());
        item["extraPrices"].as_object_mut().unwrap().remove("Other");
        item["cancelRules"][0]["deductionPercent"] = json!(101);
        assert!(validate_photography_metadata(&item).is_err());
        item["cancelRules"][0]["deductionPercent"] = json!(10);
        item["deliverableDetails"]["Edited Photos"]["quantity"] = json!(0);
        assert!(validate_photography_metadata(&item).is_err());
    }

    #[test]
    fn validates_discounted_catering_price() {
        let item = json!({
            "discountPct":10,
            "baseTiers":[{"minGuests":1,"maxGuests":200,"price":200}],
            "tiers":[{"minGuests":1,"maxGuests":200,"price":180}]
        });
        assert!(validate_catering_discounts(&item).is_ok());
    }
    #[test]
    fn catering_rounds_half_up_exactly_like_flutter() {
        let item = json!({
            "kind": "ITEM", "rateMode": "tiered", "discountPct": 50,
            "baseTiers": [{"minGuests":1, "maxGuests":100, "price":101}],
            "tiers": [{"minGuests":1, "maxGuests":100, "price":51}]
        });
        assert!(validate_catering_discounts(&item).is_ok());
        let mut bad = item.clone();
        bad["tiers"][0]["price"] = json!(50);
        assert!(validate_catering_discounts(&bad).is_err());
    }

    #[test]
    fn catering_rejects_fake_flat_rate_and_wrong_offer() {
        let mut item = json!({
            "kind": "PACKAGE", "rateMode": "flat", "discountPct": 10,
            "baseTiers": [{"minGuests":1, "maxGuests":100, "price":500}],
            "tiers": [{"minGuests":1, "maxGuests":100, "price":450}]
        });
        assert!(validate_catering_discounts(&item).is_err());
        item["baseTiers"][0]["maxGuests"] = json!(100000);
        item["tiers"][0]["maxGuests"] = json!(100000);
        assert!(validate_catering_discounts(&item).is_ok());
        item["tiers"][0]["price"] = json!(500);
        assert!(validate_catering_discounts(&item).is_err());
    }

    #[test]
    fn package_menu_resolves_all_groups_without_creating_priced_items() {
        let dishes = PACKAGE_DISHES.as_array().unwrap();
        for number in 1..=9 {
            let category = format!("g{number:02}");
            assert!(dishes
                .iter()
                .any(|d| d["category"] == category && d["diet"] == "veg"));
        }
        let ids: Vec<_> = dishes
            .iter()
            .map(|dish| {
                let id = dish["id"].as_str().unwrap();
                assert_eq!(id.split("::").next(), dish["category"].as_str());
                assert!(matches!(dish["diet"].as_str(), Some("veg" | "non_veg")));
                id
            })
            .collect();
        let mut catalogue = json!({"items": [{"kind": "PACKAGE", "dishIds": ids}]});
        populate_menus(&mut catalogue).unwrap();
        assert_eq!(catalogue["items"].as_array().unwrap().len(), 1);
        assert_eq!(
            catalogue["items"][0]["menuItems"].as_array().unwrap().len(),
            dishes.len()
        );
        assert!(catalogue["items"][0]["includes"].is_null());
    }

    #[test]
    fn package_menu_mixes_custom_and_shared_dishes_and_validates_ids_and_diet() {
        let lime = "g01::juices::fresh-lime-juice";
        let chicken = "g05::non-veg-curries::chicken-curry";
        let mut catalogue = json!({"items": [
            {"kind":"ITEM","id":"custom","name":"House curry","diet":"veg"},
            {"kind":"PACKAGE","dishIds":[lime,"custom",chicken],"diet":"mixed"}
        ]});
        populate_menus(&mut catalogue).unwrap();
        assert_eq!(
            catalogue["items"][1]["menuItems"],
            json!(["Fresh Lime Juice", "House curry", "Chicken Curry"])
        );
        catalogue["items"][1]["diet"] = json!("veg");
        assert!(populate_menus(&mut catalogue).is_err());
        for ids in [json!([lime, lime]), json!(["g01::unknown"])] {
            catalogue["items"][1]["dishIds"] = ids;
            assert!(populate_menus(&mut catalogue).is_err());
        }
    }

    #[test]
    fn catering_name_and_description_limits_count_unicode_characters() {
        let mut catalogue = json!({
            "photos": [],
            "items": [{
                "kind": "PACKAGE", "id": "33333333-3333-4333-8333-333333333333",
                "name": "കേരളത്തിന്റെ പരമ്പരാഗത വിവാഹ സദ്യ വിഭവങ്ങൾ ഉൾപ്പെടുത്തിയ പ്രത്യേക കുടുംബ പാക്കേജ്",
                "description": "ക".repeat(3000),
                "tiers": [{"minGuests":1,"maxGuests":25,"price":500}]
            }]
        });
        assert!(validate_catalogue(&catalogue, "CATERING").is_ok());
        catalogue["items"][0]["name"] = json!("🍲".repeat(150));
        assert!(validate_catalogue(&catalogue, "CATERING").is_ok());
        catalogue["items"][0]["description"] = json!("ക".repeat(3001));
        assert!(validate_catalogue(&catalogue, "CATERING").is_err());
        catalogue["items"][0]["description"] = json!("");
        catalogue["items"][0]["name"] = json!("🍲".repeat(151));
        assert!(validate_catalogue(&catalogue, "CATERING").is_err());
    }

    #[test]
    fn catering_menu_snapshot_updates_when_dish_is_edited() {
        let dish_id = "22222222-2222-4222-8222-222222222222";
        let package_id = "33333333-3333-4333-8333-333333333333";
        let mut catalogue = json!({
            "photos": [],
            "items": [
                {
                    "id": dish_id, "kind": "ITEM",
                    "name": "Welcome Drink", "category": "g01",
                    "diet": "veg", "active": true,
                    "tiers": [{"minGuests":1,"maxGuests":100,"price":100}]
                },
                {
                    "id": package_id, "kind": "PACKAGE",
                    "name": "Wedding Feast", "active": true,
                    "dishIds": [dish_id], "discountPct": 10,
                    "rateMode": "tiered",
                    "baseTiers": [{"minGuests":1,"maxGuests":100,"price":500}],
                    "tiers": [{"minGuests":1,"maxGuests":100,"price":450}]
                }
            ]
        });
        assert!(validate_catalogue(&catalogue, "CATERING").is_ok());
        populate_menus(&mut catalogue).unwrap();
        assert_eq!(catalogue["items"][1]["menuItems"], json!(["Welcome Drink"]));
        catalogue["items"][0]["name"] = json!("Mango Welcome Drink");
        populate_menus(&mut catalogue).unwrap();
        assert_eq!(
            catalogue["items"][1]["menuItems"],
            json!(["Mango Welcome Drink"])
        );
    }
}
