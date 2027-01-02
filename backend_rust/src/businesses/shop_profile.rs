//! Keep billing details out of public listings and owner-only writes out of operator routes.
use super::*;

pub(super) async fn registration(
    db: &mut sqlx::PgConnection,
    uid: Uuid,
    name: &str,
    phone: Option<&str>,
    body: &Value,
) -> AppResult<Option<String>> {
    let hours = match &body["openingHours"] {
        Value::String(value) => value.trim(),
        Value::Null => "",
        _ => return Err(AppError::BadRequest("Enter valid opening hours".into())),
    };
    if !(3..=80).contains(&name.chars().count()) {
        return Err(AppError::BadRequest(
            "Enter a business name between 3 and 80 characters".into(),
        ));
    }
    if hours.chars().count() > 80 || hours.chars().any(char::is_control) {
        return Err(AppError::BadRequest(
            "Enter opening hours up to 80 characters".into(),
        ));
    }
    let number = phone.unwrap_or_default();
    let digits = number.strip_prefix("+91").unwrap_or(number);
    if digits.len() != 10 || !matches!(digits.as_bytes()[0], b'6'..=b'9') {
        return Err(AppError::BadRequest(
            "Enter a valid 10-digit Indian mobile number".into(),
        ));
    }
    // Serialize simultaneous submissions and match both local and +91 numbers.
    crate::plans::lock_account(db, uid).await?;
    let duplicate: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT FROM businesses WHERE "ownerId"=$1 AND type='SHOP'
           AND "deletedAt" IS NULL AND lower(btrim(name))=lower($2) AND right(phone,10)=$3)"#,
    )
    .bind(uid)
    .bind(name)
    .bind(digits)
    .fetch_one(db)
    .await?;
    if duplicate {
        return Err(AppError::Conflict(
            "A business with this name and phone number is already registered".into(),
        ));
    }
    Ok((!hours.is_empty()).then(|| hours.to_owned()))
}

async fn profile(db: &mut sqlx::PgConnection, shop: Uuid, owner: bool) -> AppResult<Json<Value>> {
    let result = sqlx::query_scalar::<_, Value>(
        r#"SELECT jsonb_build_object(
              'name', name, 'address', location, 'category', "hiringProfile"->>'shopCategory',
              'phone', phone, 'openingHours', shop_opening_hours,
              'gstin', CASE WHEN $2 THEN shop_gstin END,
              'canEdit', $2, 'verified', status='VERIFIED')
           FROM businesses WHERE id=$1 AND type='SHOP' AND "deletedAt" IS NULL"#,
    )
    .bind(shop)
    .bind(owner)
    .fetch_optional(db)
    .await?
    .ok_or_else(|| AppError::NotFound("Shop no longer available".into()))?;
    Ok(Json(result))
}

pub(super) async fn get_profile(
    State(state): State<AppState>,
    user: AuthUser,
    Path(shop): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    let owner = shop_flow::access(&mut tx, shop, Uuid::parse_str(&user.user_id)?).await?;
    let result = profile(&mut tx, shop, owner).await?;
    tx.commit().await?;
    Ok(result)
}

enum Edit {
    Billing(String),
    Contact { phone: String, hours: String },
}

fn edit(body: &Value) -> AppResult<Edit> {
    let fields = body
        .as_object()
        .ok_or_else(|| AppError::BadRequest("Invalid shop details".into()))?;
    if let Some(value) = body["gstin"].as_str().filter(|_| fields.len() == 1) {
        let gstin = value.trim().to_ascii_uppercase();
        if !gstin.is_empty()
            && (gstin.len() != 15 || !gstin.bytes().all(|b| b.is_ascii_alphanumeric()))
        {
            return Err(AppError::BadRequest(
                "GSTIN must contain 15 letters and numbers".into(),
            ));
        }
        return Ok(Edit::Billing(gstin));
    }
    if fields.keys().any(|k| {
        !matches!(
            k.as_str(),
            "phone"
                | "openingHours"
                | "address"
                | "pinLat"
                | "pinLng"
                | "locationId"
                | "pinLocality"
                | "pinState"
        )
    }) {
        return Err(AppError::BadRequest(
            "Submit only contact details or billing details".into(),
        ));
    }
    let hours = body["openingHours"].as_str().unwrap_or_default().trim();
    if hours.is_empty() || hours.chars().count() > 120 || hours.chars().any(char::is_control) {
        return Err(AppError::BadRequest(
            "Enter opening hours up to 120 characters".into(),
        ));
    }
    let number = body["phone"].as_str().unwrap_or_default().trim();
    let digits = number.strip_prefix("+91").unwrap_or(number).trim();
    if digits.len() != 10 || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return Err(AppError::BadRequest(
            "Enter a 10-digit business phone number".into(),
        ));
    }
    Ok(Edit::Contact {
        phone: format!("+91{digits}"),
        hours: hours.to_owned(),
    })
}

pub(super) async fn update(
    State(state): State<AppState>,
    user: AuthUser,
    Path(shop): Path<Uuid>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let owner = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    if !shop_flow::access(&mut tx, shop, owner).await? {
        return Err(AppError::Forbidden(
            "Only the shop owner can edit this profile".into(),
        ));
    }
    match edit(&body)? {
        Edit::Billing(gstin) => {
            sqlx::query(r#"UPDATE businesses SET shop_gstin=NULLIF($1,''),"updatedAt"=now()
                              WHERE id=$2 AND "ownerId"=$3 AND type='SHOP' AND "deletedAt" IS NULL"#)
                .bind(gstin).bind(shop).bind(owner).execute(&mut *tx).await?;
        }
        Edit::Contact { phone, hours } => {
            // Address changes must go through the same pin and place checks as registration.
            if body.get("address").is_some()
                || body.get("pinLat").is_some()
                || body.get("pinLng").is_some()
                || body.get("locationId").is_some()
                || body.get("pinLocality").is_some()
                || body.get("pinState").is_some()
            {
                let (lat, lng) = crate::geography::pin(&body)?;
                let address = body["address"].as_str().unwrap_or_default().trim();
                if lat.is_none()
                    || lng.is_none()
                    || address.is_empty()
                    || address.chars().count() > 1000
                {
                    return Err(AppError::BadRequest(
                        "Confirm the shop address on the map".into(),
                    ));
                }
                let place = crate::geography::place_id(&body)?;
                let city = business_coverage(&mut tx, &body, place, lat, lng).await?;
                sqlx::query(r#"UPDATE businesses SET location=$1,"cityId"=$2,"locationId"=$3,
                    "pinLat"=$4,"pinLng"=$5 WHERE id=$6 AND "ownerId"=$7 AND type='SHOP' AND "deletedAt" IS NULL"#)
                    .bind(address).bind(city).bind(place).bind(lat).bind(lng).bind(shop).bind(owner)
                    .execute(&mut *tx).await?;
            }
            sqlx::query(
                r#"UPDATE businesses SET phone=$1,shop_opening_hours=$2,"updatedAt"=now()
                             WHERE id=$3 AND "ownerId"=$4 AND type='SHOP' AND "deletedAt" IS NULL"#,
            )
            .bind(phone)
            .bind(hours)
            .bind(shop)
            .bind(owner)
            .execute(&mut *tx)
            .await?;
            crate::cache::versions::bump_in_tx(
                &mut tx,
                crate::cache::versions::Domain::PublicListings,
            )
            .await?;
        }
    }
    let result = profile(&mut tx, shop, true).await?;
    let mut recipients = operators::recipients(&mut tx, shop).await?;
    recipients.push(owner);
    tx.commit().await?;
    business_changed(&state, shop, recipients);
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shop_billing_is_clearable_and_separate_from_contact() {
        assert!(
            matches!(edit(&json!({"gstin":" 32abcde1234f1z0 "})), Ok(Edit::Billing(id)) if id == "32ABCDE1234F1Z0")
        );
        assert!(matches!(edit(&json!({"gstin":""})), Ok(Edit::Billing(id)) if id.is_empty()));
        for bad in ["", "32-BCDE1234F1Z0", "ABC123"] {
            assert!(edit(&json!({"gstin":bad,"name":"Rename"})).is_err());
            if !bad.is_empty() {
                assert!(edit(&json!({"gstin":bad})).is_err());
            }
        }
    }

    #[test]
    fn shop_contact_requires_hours_and_an_indian_number() {
        let contact = json!({"openingHours":" 9 am – 6 pm ", "phone":"+91 9876543210"});
        assert!(
            matches!(edit(&contact), Ok(Edit::Contact {phone,hours}) if phone == "+919876543210" && hours == "9 am – 6 pm")
        );
        for (key, bad) in [
            ("phone", "98765"),
            ("openingHours", " "),
            ("phone", "123X456789"),
            ("status", "VERIFIED"),
            ("gstin", ""),
        ] {
            let mut value = contact.clone();
            value[key] = json!(bad);
            assert!(edit(&value).is_err());
        }
    }
}
