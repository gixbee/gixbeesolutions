//! Rental track is the listing specialty. Private uploads always use the
//! business verification endpoint, never the public photo gallery.
use super::*;

fn mobile(value: Option<&str>) -> bool {
    let raw = value.unwrap_or_default();
    let digits = raw.strip_prefix("+91").unwrap_or(raw);
    digits.len() == 10
        && digits.starts_with(['6', '7', '8', '9'])
        && digits.bytes().all(|c| c.is_ascii_digit())
}

pub(super) fn registration(
    body: &Value,
    name: &str,
    phone: Option<&str>,
    document: Option<&str>,
) -> AppResult<Value> {
    // Older builds submit a free-text specialty or omit it. Retain their
    // pending review flow without allowing a typed listing to omit proof.
    if body.get("rentalProfile").is_none()
        && !matches!(
            body["specialty"].as_str().map(str::trim),
            Some("vehicle" | "equipment")
        )
    {
        return Ok(json!({}));
    }
    let kind = body["rentalProfile"]["documentType"]
        .as_str()
        .unwrap_or_default();
    let matches_track = match body["specialty"].as_str() {
        Some("vehicle") => matches!(
            kind,
            "Tourist / Taxi Permit or Rent-a-Cab Licence"
                | "Commercial RC & Insurance"
                | "Owner ID & Office Address Proof"
        ),
        Some("equipment") => matches!(
            kind,
            "GST / Trade Licence" | "Owner ID & Yard Address Proof"
        ),
        _ => false,
    };
    if !matches_track || document.is_none() {
        return Err(AppError::BadRequest(
            "Upload a verification document for the selected rental track".into(),
        ));
    }
    if !mobile(phone)
        || name.chars().count() < 2
        || body["description"]
            .as_str()
            .is_none_or(|s| s.trim().is_empty())
    {
        return Err(AppError::BadRequest(
            "Enter a company name, description and valid Indian mobile number".into(),
        ));
    }
    Ok(json!({"documentType":kind}))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Changes {
    photos: Option<Vec<String>>,
    service_area_ids: Option<Vec<String>>,
    opening_hours: Option<String>,
}

pub(super) async fn update(
    db: &mut sqlx::PgConnection,
    id: Uuid,
    owned: &sqlx::postgres::PgRow,
    body: &Value,
    status: &str,
    resubmit: bool,
) -> AppResult<()> {
    let track = owned.get::<Option<&str>, _>("specialty");
    if body.get("specialty").is_some_and(|value| {
        let next = value.as_str().map(str::trim);
        next != track
            && [next, track]
                .iter()
                .any(|v| matches!(v, Some("vehicle" | "equipment")))
    }) {
        return Err(AppError::BadRequest(
            "The rental track cannot be changed".into(),
        ));
    }
    if body.get("phone").is_some() && !mobile(phone(body.get("phone"))?.as_deref()) {
        return Err(AppError::BadRequest(
            "Enter a valid Indian mobile number".into(),
        ));
    }
    if body
        .get("documentUrl")
        .is_some_and(|value| value.as_str().is_none_or(|v| v.is_empty()))
    {
        return Err(AppError::BadRequest("Upload a replacement document".into()));
    }
    if resubmit && matches!(track, Some("vehicle" | "equipment")) {
        let saved = owned.get::<Option<&str>, _>("documentUrl");
        let proof = registration(
            body,
            body["name"].as_str().unwrap_or_default().trim(),
            phone(body.get("phone"))?.as_deref(),
            body["documentUrl"].as_str().or(saved),
        )?;
        sqlx::query("UPDATE businesses SET rental_profile=rental_profile || $2::jsonb WHERE id=$1")
            .bind(id)
            .bind(proof)
            .execute(db)
            .await?;
        return Ok(());
    }
    let Some(value) = body.get("rentalProfile") else {
        return Ok(());
    };
    if status != "VERIFIED" {
        return Err(AppError::Forbidden(
            "Complete verification to manage your rental business".into(),
        ));
    }
    let fields = serde_json::from_value::<Changes>(value.clone())
        .map_err(|_| AppError::BadRequest("Invalid rental profile fields".into()))?;
    // The caller has locked this listing. Merge only supplied fields so that
    // a gallery upload cannot overwrite service coverage or opening hours.
    let mut profile = owned.get::<Value, _>("rental_profile");
    if let Some(urls) = fields.photos {
        if urls.len() > 20 || !urls.iter().all(|url| shop_plans::public_photo(url)) {
            return Err(AppError::BadRequest(
                "Select up to 20 public gallery photos".into(),
            ));
        }
        profile["photos"] = json!(urls);
    }
    if let Some(areas) = fields.service_area_ids {
        let count:i64=sqlx::query_scalar(r#"SELECT count(*) FROM hiring_locations WHERE id=ANY($1) AND "isActive" AND kind IN ('STATE','DISTRICT')"#)
            .bind(&areas).fetch_one(&mut *db).await?;
        if areas.is_empty() || count != areas.len() as i64 {
            return Err(AppError::BadRequest(
                "Choose active states or districts".into(),
            ));
        }
        profile["serviceAreaIds"] = json!(areas);
    }
    if let Some(hours) = fields.opening_hours {
        if hours.chars().count() > 120 {
            return Err(AppError::BadRequest(
                "Use up to 120 characters for opening hours".into(),
            ));
        }
        profile["openingHours"] = json!(hours.trim());
    }
    sqlx::query("UPDATE businesses SET rental_profile=$2 WHERE id=$1")
        .bind(id)
        .bind(profile)
        .execute(db)
        .await?;
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn track_evidence_and_mobile_are_required() {
        let mut body = json!({"description":"Rentals","specialty":"vehicle","rentalProfile":{"documentType":"Commercial RC & Insurance"}});
        assert!(registration(&body, "ABC", Some("+919876543210"), Some("/private")).is_ok());
        assert!(registration(&body, "ABC", Some("9876543210"), None).is_err());
        assert!(registration(&body, "ABC", Some("1234567890"), Some("/private")).is_err());
        body["specialty"] = json!("equipment");
        assert!(registration(&body, "ABC", Some("9876543210"), Some("/private")).is_err());
    }
}
