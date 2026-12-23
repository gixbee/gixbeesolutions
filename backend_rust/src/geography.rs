//! Geographic identity is independent of the serviceable cities managed by admins.
use crate::error::{AppError, AppResult};
use serde_json::Value;
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

pub fn validate_pin(lat: Option<f64>, lng: Option<f64>) -> AppResult<()> {
    match (lat, lng) {
        (None, None) => Ok(()),
        (Some(a), Some(b))
            if (-90.0..=90.0).contains(&a)
                && (-180.0..=180.0).contains(&b)
                && (a != 0.0 || b != 0.0) =>
        {
            Ok(())
        }
        _ => Err(AppError::BadRequest("Confirm a valid map position".into())),
    }
}

pub fn coordinate(body: &Value, key: &str) -> AppResult<Option<f64>> {
    body.get(key)
        .filter(|v| !v.is_null())
        .map(|v| {
            v.as_f64()
                .ok_or_else(|| AppError::BadRequest("Invalid coordinate".into()))
        })
        .transpose()
}

pub fn pin(body: &Value) -> AppResult<(Option<f64>, Option<f64>)> {
    let lat = coordinate(body, "pinLat")?;
    let lng = coordinate(body, "pinLng")?;
    validate_pin(lat, lng)?;
    Ok((lat, lng))
}

pub fn place_id(body: &Value) -> AppResult<Option<&str>> {
    body.get("locationId")
        .filter(|v| !v.is_null())
        .map(|v| {
            v.as_str()
                .filter(|s| !s.trim().is_empty())
                .ok_or_else(|| AppError::BadRequest("Invalid place".into()))
        })
        .transpose()
}

pub enum PlaceLookup<'a> {
    Locality(&'a str, &'a str),
    LegacyId(&'a str),
}

/// Use the same active-place, ambiguity and distance rules for map previews and saves.
pub async fn resolve_place<'e>(
    db: impl sqlx::Executor<'e, Database = Postgres>,
    lookup: PlaceLookup<'_>,
    lat: f64,
    lng: f64,
) -> AppResult<Option<Value>> {
    validate_pin(Some(lat), Some(lng))?;
    let (name, region, id) = match lookup {
        PlaceLookup::Locality(locality, state) => {
            let name = locality.trim();
            let region = match state.trim() {
                s if s.eq_ignore_ascii_case("keralam") => "Kerala",
                s => s,
            };
            if name.is_empty() || region.is_empty() || name.len() > 300 || region.len() > 200 {
                return Ok(None);
            }
            (Some(name), Some(region), None)
        }
        PlaceLookup::LegacyId(id) => (None, None, Some(id)),
    };
    let mut rows = sqlx::query_scalar::<_, Value>(include_str!("resolve_place.sql"))
        .bind(name)
        .bind(region)
        .bind(lat)
        .bind(lng)
        .bind(id)
        .fetch_all(db)
        .await?;
    Ok(if rows.len() == 1 { rows.pop() } else { None })
}

/// Resolve only a unique two-way mapping. A place can be saved outside coverage.
/// Neither an alias collision nor a repeated town name grants coverage.
pub async fn coverage(
    tx: &mut Transaction<'_, Postgres>,
    place: Option<&str>,
    requested: Option<&Value>,
) -> AppResult<Option<Uuid>> {
    let requested = requested
        .filter(|v| !v.is_null())
        .map(|v| Uuid::parse_str(v.as_str().unwrap_or_default()))
        .transpose()?;
    if let Some(id) = place {
        let city = sqlx::query_scalar::<_, Option<Uuid>>(include_str!("place_coverage.sql"))
            .bind(id)
            .fetch_optional(&mut **tx)
            .await?
            .ok_or_else(|| AppError::BadRequest("Choose an active city or town".into()))?;
        if requested.is_some() && requested != city {
            return Err(AppError::BadRequest(
                "The service city does not match this place".into(),
            ));
        }
        return Ok(city);
    }
    if let Some(city) = requested {
        let active: bool =
            sqlx::query_scalar(r#"SELECT EXISTS(SELECT 1 FROM cities WHERE id=$1 AND "isActive")"#)
                .bind(city)
                .fetch_one(&mut **tx)
                .await?;
        if !active {
            return Err(AppError::BadRequest("Choose an active service city".into()));
        }
    }
    Ok(requested)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn pin_is_atomic() {
        for invalid in [
            json!({"pinLat":10}),
            json!({"pinLng":72}),
            json!({"pinLat":0,"pinLng":0}),
            json!({"pinLat":91,"pinLng":73}),
            json!({"pinLng":"x"}),
        ] {
            assert!(pin(&invalid).is_err());
        }
        assert!(pin(&json!({})).is_ok());
        assert!(pin(&json!({"pinLat":9.38,"pinLng":76.57})).is_ok());
    }
}
