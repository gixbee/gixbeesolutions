use super::*;
use std::collections::HashSet;

pub(super) async fn registered_area<'db>(
    db: impl sqlx::PgExecutor<'db>,
    business: Uuid,
) -> AppResult<Value> {
    // Reuse verification's unambiguous legacy city mapping. Never guess the
    // district by splitting a free-text address or selecting the nearest town.
    Ok(sqlx::query_scalar(
        r#"SELECT jsonb_build_object('stateId', p.state_id, 'stateName', p.state_name,
                  'districtId', p.district_id, 'districtName', p.district_name)
           FROM businesses b
           LEFT JOIN verification_city_places city ON b."locationId" IS NULL AND city.city_id=b."cityId"
           LEFT JOIN verification_places p ON p.place_id=coalesce(b."locationId",city.place_id)
           WHERE b.id=$1"#,
    ).bind(business).fetch_one(db).await?)
}

pub(super) fn ensure_registered_area(response: &mut Value, saving: bool) -> AppResult<()> {
    let district = response["registeredArea"]["districtId"].clone();
    if district.is_null() {
        return Ok(());
    }
    let state = response["registeredArea"]["stateId"].clone();
    let catalogue = &mut response["catalogue"];
    match catalogue["serviceAreaIds"].as_array_mut() {
        // A fully selected state is stored as its single ID by the area picker.
        Some(ids) if ids.contains(&district) || ids.contains(&state) => (),
        Some(ids) if saving && !ids.is_empty() => {
            return Err(AppError::BadRequest(
                "Keep the registered district in your service areas".into(),
            ))
        }
        Some(ids) => ids.insert(0, district),
        None => catalogue["serviceAreaIds"] = json!([district]),
    }
    Ok(())
}

fn invalid() -> AppError {
    AppError::BadRequest("Check the makeup service, package details and pricing".into())
}

pub(super) fn validate_settings(catalogue: &Value) -> AppResult<()> {
    for (key, allowed) in [
        ("maxBookingsPerDay", &[1, 2, 3, 4, 5, 6][..]),
        ("maxAdvanceDays", &[90, 180, 270, 365][..]),
        ("minNoticeDays", &[0, 1, 2, 3, 7][..]),
    ] {
        if catalogue
            .get(key)
            .is_some_and(|v| !v.as_i64().is_some_and(|n| allowed.contains(&n)))
        {
            return Err(AppError::BadRequest(
                "Choose a valid booking limit, window and notice period".into(),
            ));
        }
    }
    Ok(())
}

pub(super) fn validate(item: &Value) -> AppResult<()> {
    if item["makeupVersion"] != 1
        || !item["active"].is_boolean()
        || item["addon"] != false
        || !valid_price(item["listPrice"].as_i64())
        || !valid_price(item["price"].as_i64())
        || !matches!(
            item["gstTreatment"].as_str(),
            Some("Included" | "Additional" | "Not Applicable")
        )
    {
        return Err(invalid());
    }
    validate_discount(item, invalid)?;
    let photos = item["photos"].as_array().ok_or_else(invalid)?;
    if item["kind"] == "PACKAGE" {
        if !photos.is_empty() {
            return Err(invalid());
        }
        return package(item);
    }
    if photos.len() != 3
        || photos.iter().any(|p| !valid_photo(p))
        || !matches!(
            item["priceUnit"].as_str(),
            Some(
                "Per Bride"
                    | "Per Event"
                    | "Per Person"
                    | "Per Session"
                    | "Per Hour"
                    | "Custom Quotation"
            )
        )
        || ["setupIncluded", "transport"].iter().any(|key| {
            !matches!(
                item[*key].as_str(),
                Some("Included" | "Extra" | "Not applicable")
            )
        })
    {
        return Err(invalid());
    }
    let id = item["categoryId"].as_str().ok_or_else(invalid)?;
    let audience = if id.starts_with("ind_w_") {
        "women"
    } else {
        "men"
    };
    let name = match id {
        "ind_w_haircut" => "Haircut or trim",
        "ind_w_wash" => "Hair wash and blow-dry",
        "ind_w_spa" | "ind_m_spa" => "Hair spa",
        "ind_w_colour" => "Hair colouring or root touch-up",
        "ind_w_threading" => "Eyebrow or upper-lip threading",
        "ind_w_facial" | "ind_m_facial" => "Facial or cleanup",
        "ind_w_detan" => "Bleach or de-tan (face and neck)",
        "ind_w_wax" => "Waxing (single zone)",
        "ind_w_mani" | "ind_m_mani" => "Manicure or pedicure",
        "ind_w_massage" | "ind_m_massage" => "Head massage (oil champi)",
        "ind_m_haircut" => "Haircut",
        "ind_m_beard" => "Beard trim or shaping",
        "ind_m_shave" => "Clean shave",
        "ind_m_wash" => "Hair wash and styling",
        "ind_m_colour" => "Hair or beard colouring",
        "ind_m_detan" => "De-tan (face and neck)",
        _ => return Err(invalid()),
    };
    if item["audience"] != audience || item["name"] != name || item["category"] != name {
        return Err(invalid());
    }
    Ok(())
}

fn text(v: &Value) -> AppResult<&str> {
    v.as_str()
        .filter(|s| !s.trim().is_empty() && s.chars().count() <= 150)
        .ok_or_else(invalid)
}

fn distinct(values: &Value) -> AppResult<HashSet<&str>> {
    let values = values.as_array().ok_or_else(invalid)?;
    let ids = values.iter().map(text).collect::<AppResult<HashSet<_>>>()?;
    if ids.len() != values.len() {
        return Err(invalid());
    }
    Ok(ids)
}

fn package(item: &Value) -> AppResult<()> {
    let wedding = match item["packageCategory"].as_str() {
        Some("wedding_related") if item["category"] == "Wedding & Related" => true,
        Some("beauty_grooming") if item["category"] == "Beauty & Grooming" => false,
        _ => return Err(invalid()),
    };
    let events = distinct(&item["eventsCovered"])?;
    let female = match item["gender"].as_str() {
        Some("female") => true,
        Some("male") => false,
        _ => return Err(invalid()),
    };
    let allowed_events = if female {
        [
            "bride_wedding",
            "bride_engagement",
            "bride_reception",
            "bride_haldi_mehendi_sangeet",
            "female_family_guest",
        ]
    } else {
        [
            "groom_wedding",
            "groom_engagement",
            "groom_reception",
            "groom_haldi_sangeet",
            "male_family_guest",
        ]
    };
    let mut services = distinct(&item["includedServiceIds"])?;
    let custom = item["customServices"].as_array().ok_or_else(invalid)?;
    let extras = item["extraAddons"].as_array().ok_or_else(invalid)?;
    if text(&item["name"])?.trim().chars().count() < 2
        || !matches!(
            item["level"].as_str(),
            Some("Basic" | "Standard" | "Premium")
        )
        || wedding == events.is_empty()
        || !events.iter().all(|event| allowed_events.contains(event))
        || !distinct(&item["addonFlags"])?
            .iter()
            .all(|id| matches!(*id, "gst_extra" | "home_visit_travel_extra"))
        || item["singleServicesTotal"].as_u64().is_none()
        || (services.is_empty() && custom.is_empty())
    {
        return Err(invalid());
    }
    let mut rows = HashSet::new();
    for row in custom.iter().chain(extras) {
        text(&row["label"])?;
        if !rows.insert(text(&row["id"])?) {
            return Err(invalid());
        }
        match text(&row["categoryId"])? {
            "hair_styling" | "skin_facial" | "hands_feet_massage" | "priced_extras" => {}
            "makeup_draping" if wedding => {}
            "hair_removal" if female => {}
            "beard_shave" if !female => {}
            _ => return Err(invalid()),
        }
    }
    for extra in extras {
        let id = extra["serviceId"].as_str().ok_or_else(invalid)?;
        if !valid_price(extra["price"].as_i64())
            || (!id.is_empty() && !services.insert(text(&extra["serviceId"])?))
        {
            return Err(invalid());
        }
    }
    Ok(())
}
