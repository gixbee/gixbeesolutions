use serde_json::json;
use sqlx::{Postgres, Row, Transaction};
use uuid::Uuid;

use crate::cache::versions::{bump_in_tx, Domain};
use crate::error::{AppError, AppResult};
use crate::master_audit::{insert_in_tx, AuditEvent};

/// Serviceable city for a place picked from the all-India hiring location
/// master. Reuses a same-state city whose name matches the place or one of its
/// aliases (Bangalore for Bengaluru), otherwise adds the place as an active
/// city so customers searching that city can find the business.
pub(crate) async fn city_for_place(
    tx: &mut Transaction<'_, Postgres>,
    location_id: &str,
    actor_user_id: &str,
) -> AppResult<Uuid> {
    let place = sqlx::query(
        r#"SELECT name, "stateName", lat, lng FROM hiring_locations
           WHERE id = $1 AND "isActive" AND kind = 'PLACE'
             AND lat IS NOT NULL AND lng IS NOT NULL"#,
    )
    .bind(location_id)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(|| AppError::BadRequest("Choose the business city or town from the list".into()))?;
    let name: String = place.get("name");
    let state_name: String = place.get("stateName");
    if state_name.trim().is_empty() {
        return Err(AppError::BadRequest(
            "Choose the business city or town from the list".into(),
        ));
    }

    // Two owners adding the first business in a new town must not create it twice.
    sqlx::query("SELECT pg_advisory_xact_lock(hashtext('gixbee:place-city'))")
        .execute(&mut **tx)
        .await?;

    let existing = sqlx::query(
        r#"SELECT id, "isActive" FROM cities
           WHERE lower(btrim(state)) = lower(btrim($2))
             AND (lower(btrim(name)) = lower(btrim($3))
                  OR lower(btrim(name)) IN (
                    SELECT lower(btrim(alias)) FROM hiring_location_aliases
                    WHERE "locationId" = $1))
           ORDER BY "isActive" DESC, "createdAt"
           LIMIT 1"#,
    )
    .bind(location_id)
    .bind(&state_name)
    .bind(&name)
    .fetch_optional(&mut **tx)
    .await?;
    if let Some(row) = existing {
        if !row.get::<bool, _>("isActive") {
            return Err(AppError::BadRequest(format!(
                "Gixbee is not accepting businesses in {name} right now. Contact Gixbee support."
            )));
        }
        return Ok(row.get("id"));
    }

    let id = Uuid::new_v4();
    let lat: f64 = place.get("lat");
    let lng: f64 = place.get("lng");
    sqlx::query(
        r#"INSERT INTO cities (id, name, state, lat, lng, "isActive")
           VALUES ($1, $2, $3, $4, $5, true)"#,
    )
    .bind(id)
    .bind(&name)
    .bind(&state_name)
    .bind(lat)
    .bind(lng)
    .execute(&mut **tx)
    .await?;
    insert_in_tx(
        tx,
        &AuditEvent {
            section: "serviceable_areas",
            entity_type: "city",
            entity_id: id.to_string(),
            action: "create_from_business_place",
            actor_user_id: actor_user_id.to_string(),
            before: None,
            after: Some(json!({
                "name": name, "state": state_name, "lat": lat, "lng": lng,
                "isActive": true, "locationId": location_id,
            })),
        },
    )
    .await?;
    bump_in_tx(tx, Domain::ServiceMaster).await?;
    Ok(id)
}
