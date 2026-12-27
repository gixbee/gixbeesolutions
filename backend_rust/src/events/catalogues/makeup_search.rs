//! The customer's filters determine studio eligibility before pagination.
//! A named studio lookup retains the whole active menu for changing selections.
use super::*;
use std::collections::HashSet;

fn invalid() -> AppError {
    AppError::BadRequest("Check the makeup category, audience and selection".into())
}

fn codes(raw: Option<&str>, max: usize) -> AppResult<Vec<&str>> {
    let Some(raw) = raw.filter(|s| !s.is_empty()) else {
        return Ok(Vec::new());
    };
    let mut ids = HashSet::new();
    for code in raw.split(',').map(str::trim) {
        if code.is_empty() || code.len() > 80 || !ids.insert(code) || ids.len() > max {
            return Err(invalid());
        }
    }
    Ok(ids.into_iter().collect())
}

pub(super) async fn discover(
    db: &sqlx::PgPool,
    viewer: Uuid,
    query: Browse,
) -> AppResult<Json<Vec<Value>>> {
    let choice = query
        .choice
        .as_deref()
        .filter(|_| query.vendor_id.is_none());
    let events = codes(query.events.as_deref(), 5)?;
    let services = codes(query.service_ids.as_deref(), 10)?;
    let category = query.package_category.as_deref();
    let gender = query.gender.as_deref();
    if choice.is_some() && (query.day.is_none() || !matches!(gender, Some("female" | "male"))) {
        return Err(invalid());
    }
    let audience = if gender == Some("female") {
        "women"
    } else {
        "men"
    };
    match choice {
        // Compatibility for the existing unfiltered catalogue browser.
        None => {}
        Some("PACKAGE")
            if services.is_empty()
                && matches!(
                    (category, events.is_empty()),
                    (Some("wedding_related"), false) | (Some("beauty_grooming"), true)
                ) => {}
        Some("ITEM") if !services.is_empty() && events.is_empty() => {}
        _ => return Err(invalid()),
    }
    let rows = sqlx::query_scalar(concat!(
        include_str!("../covered_vendors.sql"),
        include_str!("makeup_search.sql"),
        include_str!("../vendor_available.sql"),
        r#")
           ORDER BY COALESCE((SELECT MAX(CASE g.tier WHEN 'PRO' THEN 2 ELSE 1 END)
                    FROM platform_plan_grants g WHERE g.user_id=b."ownerId"
                      AND g.family='SERVICE' AND g.valid_until>NOW()),0) DESC,
                    b.name,b.id LIMIT $14 OFFSET $15"#
    ))
    .bind("MAKEUP")
    .bind(query.city_id)
    .bind(query.day)
    .bind(viewer)
    .bind(query.vendor_id)
    .bind(choice)
    .bind(gender)
    .bind(category)
    .bind(events)
    .bind(services)
    .bind(audience)
    .bind(query.min_price.unwrap_or(0))
    .bind(query.max_price.unwrap_or(i64::MAX))
    .bind(i64::from(query.limit.unwrap_or(100).clamp(1, 100)))
    .bind(i64::from(query.offset.unwrap_or(0)))
    .fetch_all(db)
    .await?;
    Ok(Json(rows))
}
