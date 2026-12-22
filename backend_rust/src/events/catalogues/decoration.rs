use super::{valid_price, AppError, AppResult, Value, MAX_TEXT};

const UNITS: &[&str] = &[
    "Per Event",
    "Per Set",
    "Per Unit",
    "Per Item",
    "Per Hour",
    "Custom Quotation",
];

fn one_of(value: &Value, options: &[&str]) -> bool {
    value.as_str().is_some_and(|v| options.contains(&v))
}

fn required(value: &Value) -> bool {
    value
        .as_str()
        .is_some_and(|s| !s.trim().is_empty() && s.chars().count() <= 150)
}

fn optional(item: &Value, key: &str, limit: usize) -> bool {
    item.get(key)
        .is_none_or(|v| v.as_str().is_some_and(|s| s.chars().count() <= limit))
}

fn valid_component(item: &Value) -> bool {
    required(&item["name"])
        && required(&item["category"])
        && optional(item, "placement", 150)
        && optional(item, "description", MAX_TEXT)
        && one_of(&item["unit"], UNITS)
        && item["quantity"]
            .as_i64()
            .is_some_and(|n| (1..=100_000).contains(&n))
        && match item["extra"].as_bool() {
            Some(true) => valid_price(item["extraPrice"].as_i64()),
            Some(false) => item.get("extraPrice").is_none_or(|p| p.as_i64() == Some(0)),
            None => false,
        }
}

fn valid_package(item: &Value) -> bool {
    let occasion = match item["packageCategory"].as_str() {
        Some("wedding") => {
            one_of(
                &item["community"],
                &["Hindu", "Muslim", "Christian", "Others"],
            ) && (item["community"] != "Others" || required(&item["otherCommunity"]))
        }
        Some("other") => {
            one_of(
                &item["otherFunctionType"],
                &["birthday", "baptism", "housewarming", "corporate", "other"],
            ) && (item["otherFunctionType"] != "other" || required(&item["otherFunctionName"]))
        }
        _ => false,
    };
    occasion
        && one_of(&item["level"], &["Basic", "Standard", "Premium"])
        && optional(item, "otherCommunity", 150)
        && optional(item, "otherFunctionName", 150)
        && item["components"]
            .as_array()
            .is_some_and(|parts| !parts.is_empty() && parts.iter().all(valid_component))
}

fn valid_service(item: &Value) -> bool {
    const CHARGES: &[&str] = &["Included", "Extra", "Not applicable"];
    one_of(
        &item["categoryId"],
        &["w06", "o01", "w01", "w03", "o03", "w04", "w11", "w08"],
    ) && one_of(&item["priceUnit"], UNITS)
        && one_of(&item["setup"], CHARGES)
        && one_of(&item["transport"], CHARGES)
}

pub(super) fn validate(item: &Value) -> AppResult<()> {
    let invalid = || AppError::BadRequest("Check decoration details, photos and pricing".into());
    let photos = item["photos"].as_array().ok_or_else(invalid)?;
    if item["decorationVersion"].as_i64() != Some(1)
        || !item["active"].is_boolean()
        || item["addon"] != false
        || !required(&item["category"])
        || !optional(item, "description", MAX_TEXT)
        || !valid_price(item["listPrice"].as_i64())
        || !one_of(
            &item["gstTreatment"],
            &["Included", "Additional", "Not Applicable"],
        )
        || photos.iter().any(|p| {
            !p.as_str().is_some_and(|url| {
                url.len() <= 600 && (url.starts_with("/uploads/") || url.starts_with("https://"))
            })
        })
    {
        return Err(invalid());
    }
    match item["kind"].as_str() {
        Some("PACKAGE") if photos.len() <= 6 && valid_package(item) => Ok(()),
        Some("ITEM") if photos.len() == 3 && valid_service(item) => Ok(()),
        _ => Err(invalid()),
    }
}

#[cfg(test)]
mod tests {
    use super::super::{selected_items, validate_catalogue};
    use serde_json::{json, Value};

    fn package() -> Value {
        json!({
            "id":"123e4567-e89b-42d3-a456-426614174000", "decorationVersion":1,
            "kind":"PACKAGE", "name":"Rose arch", "category":"Wedding", "active":true,
            "addon":false, "price":9000, "listPrice":10000, "discountPct":10,
            "gstTreatment":"Included", "photos":[], "packageCategory":"wedding",
            "community":"Hindu", "level":"Basic",
            "components":[{"name":"Arch", "category":"Entrance", "quantity":1,
                "unit":"Per Set", "extra":false, "extraPrice":0}]
        })
    }

    fn valid(item: &Value) -> bool {
        validate_catalogue(&json!({"photos":[], "items":[item]}), "DECORATION").is_ok()
    }

    #[test]
    fn decoration_validates_package_occasion_and_component_charges() {
        let mut p = package();
        assert!(valid(&p));
        p["community"] = json!("Others");
        assert!(!valid(&p));
        p["otherCommunity"] = json!("Jain");
        assert!(valid(&p));
        p["packageCategory"] = json!("other");
        p["otherFunctionType"] = json!("other");
        assert!(!valid(&p));
        p["otherFunctionName"] = json!("Anniversary");
        assert!(valid(&p));
        p["components"][0]["extra"] = json!(true);
        assert!(!valid(&p));
        p["components"][0]["extraPrice"] = json!(200);
        assert!(valid(&p));
        p["components"][0]["quantity"] = json!(0);
        assert!(!valid(&p));
        p["components"] = json!([]);
        assert!(!valid(&p));
    }

    #[test]
    fn decoration_validates_standalone_item_photos_even_in_drafts() {
        let mut item = json!({
            "id":"123e4567-e89b-42d3-a456-426614174001", "decorationVersion":1,
            "kind":"ITEM", "name":"Flower stand", "category":"Flowers", "active":false,
            "addon":false, "price":950, "listPrice":1000, "discountPct":5,
            "gstTreatment":"Additional", "categoryId":"w06", "priceUnit":"Per Unit",
            "setup":"Included", "transport":"Extra", "photos":["/uploads/a", "/uploads/b"]
        });
        assert!(!valid(&item));
        item["photos"]
            .as_array_mut()
            .unwrap()
            .push(json!("/uploads/c"));
        assert!(valid(&item));
        item["photos"][0] = json!("file:///device/photo");
        assert!(!valid(&item));
    }

    #[test]
    fn decoration_books_only_available_combinations_at_stored_prices() {
        let catalogue = json!({"items":[
            {"id":"a", "kind":"PACKAGE", "price":9000},
            {"id":"b", "kind":"PACKAGE", "price":8000},
            {"id":"c", "kind":"ITEM", "price":1000, "addon":true},
            {"id":"d", "kind":"ITEM", "price":3200},
            {"id":"e", "kind":"ITEM", "price":1800},
            {"id":"draft", "kind":"ITEM", "price":1200, "active":false}
        ]});
        let select = |ids: &[&str]| {
            let ids: Vec<Value> = ids.iter().map(|id| json!(id)).collect();
            selected_items(&catalogue, "DECORATION", 100, &ids)
        };
        assert_eq!(select(&["a", "c"]).unwrap()["estimate"], 10000);
        assert_eq!(select(&["d", "e"]).unwrap()["estimate"], 5000);
        assert!(select(&["a", "b"]).is_err());
        assert!(select(&["d", "a"]).is_err());
        assert!(select(&["d", "c"]).is_err());
        assert!(select(&["c"]).is_err());
        assert!(select(&["d", "d"]).is_err());
        assert!(select(&["draft"]).is_err());
    }
}
