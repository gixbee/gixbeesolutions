//! Pricing policies edit the same Shop and Service catalogues used by the entitlement checks.
use super::{
    json, master_audit, AppError, AppResult, AppState, AuditEvent, AuthUser, Domain, Json,
    PatchSettingBody, Row, Value,
};

const TIERS: [&str; 3] = ["FREE", "STARTER", "PRO"];
const SHOP_FIELDS: [(&str, &str, &str); 4] = [
    ("general_offers", "Live general offers", "offers"),
    ("daily_batches", "Daily coupon batches", "batches/day"),
    ("coupons_per_batch", "Coupons per batch", "coupons"),
    ("operators", "Additional operator accounts", "operators"),
];

const SERVICE_FIELDS: [(&str, &str, &str); 3] = [
    ("packages", "Active service packages", "packages"),
    ("photos", "Business photos", "photos"),
    ("operators", "Additional operator accounts", "operators"),
];
const CATALOGUES: [(&str, &str, &str, &[(&str, &str, &str)]); 2] = [
    ("shops", "Shops", "shop_subscription_plans", &SHOP_FIELDS),
    (
        "services",
        "Service businesses",
        "service_subscription_plans",
        &SERVICE_FIELDS,
    ),
];

fn maximum(field: &str) -> i32 {
    match field {
        "packages" => 150,
        "photos" => 24,
        _ => 1000,
    }
}

// Locked features and the unlimited Pro offer allowance have no numeric editor.
fn editable(tier: &str, field: &str) -> bool {
    match tier {
        "FREE" => matches!(field, "general_offers" | "packages" | "photos"),
        "STARTER" => true,
        "PRO" => field != "general_offers",
        _ => false,
    }
}

pub(super) async fn list(state: &AppState) -> AppResult<Vec<Value>> {
    let mut items = Vec::new();
    for (prefix, category, table, fields) in CATALOGUES {
        let rows = sqlx::query(&format!("SELECT * FROM {table} ORDER BY price_paise"))
            .fetch_all(&state.db)
            .await?;
        for row in rows {
            let code: &str = row.get("code");
            for &(field, label, unit) in fields {
                if !editable(code, field) {
                    continue;
                }
                let Some(value) = row.get::<Option<i32>, _>(field) else {
                    continue;
                };
                items.push(json!({
                "key":format!("{prefix}.{code}.{field}"),"label":format!("{category} · {code} · {label}"),
                "unit":unit,"description":"Applies immediately to all businesses on this package.",
                "min":1,"max":maximum(field),"value":value.to_string(),"fallback":value,
                "isActive":true,"readOnly":false
            }));
            }
        }
    }
    Ok(items)
}

pub(super) async fn update(
    state: &AppState,
    user: &AuthUser,
    key: &str,
    body: PatchSettingBody,
) -> AppResult<Json<Value>> {
    let invalid = || AppError::BadRequest("Unknown or locked package limit".into());
    let (prefix, rest) = key.split_once('.').ok_or_else(invalid)?;
    let (code, requested) = rest.split_once('.').ok_or_else(invalid)?;
    // Both SQL identifiers must come from trusted constants.
    let (_, _, table, fields) = CATALOGUES
        .into_iter()
        .find(|item| item.0 == prefix)
        .ok_or_else(invalid)?;
    let &(column, _, _) = fields
        .iter()
        .find(|item| item.0 == requested)
        .ok_or_else(invalid)?;
    let max = maximum(column);
    if !editable(code, column) || body.isActive == Some(false) {
        return Err(invalid());
    }
    let value = body
        .value
        .trim()
        .parse::<i32>()
        .ok()
        .filter(|v| (1..=max).contains(v))
        .ok_or_else(|| AppError::BadRequest(format!("Enter a whole number between 1 and {max}")))?;
    let mut tx = state.db.begin().await?;
    let rows = sqlx::query(&format!("SELECT * FROM {table} ORDER BY code FOR UPDATE"))
        .fetch_all(&mut *tx)
        .await?;
    let mut prev = 0;
    let mut before = None;
    for tier in TIERS {
        let row = rows
            .iter()
            .find(|r| r.get::<&str, _>("code") == tier)
            .ok_or_else(invalid)?;
        let old = row.get::<Option<i32>, _>(column);
        let next = if code == tier {
            before = old;
            value
        } else {
            old.unwrap_or(i32::MAX)
        };
        if next < prev {
            return Err(AppError::BadRequest(
                "A higher package must offer at least as much as the lower package.".into(),
            ));
        }
        prev = next;
    }
    let previous = before.ok_or_else(invalid)?;
    sqlx::query(&format!("UPDATE {table} SET {column}=$1 WHERE code=$2"))
        .bind(value)
        .bind(code)
        .execute(&mut *tx)
        .await?;
    master_audit::commit_with_audit(
        tx,
        AuditEvent {
            section: "pricing_policies",
            entity_type: if prefix == "shops" {
                "shop_subscription_plan"
            } else {
                "service_subscription_plan"
            },
            entity_id: key.to_owned(),
            action: "update",
            actor_user_id: user.user_id.clone(),
            before: Some(json!({"value":previous})),
            after: Some(json!({"value":value})),
        },
        Domain::ServiceMaster,
    )
    .await?;
    Ok(Json(
        json!({"key":key,"value":value.to_string(),"isActive":true}),
    ))
}
