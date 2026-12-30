//! A single audited update keeps the switch, duration and calendar unit together.
use super::{
    json, master_audit, AppError, AppResult, AppState, AuditEvent, AuthUser, Domain, Json,
    PatchSettingBody, Value,
};

pub(super) const KEY: &str = "same_company_offer_restriction";
const MAX: i32 = 3650;
type Period = (bool, i32, String);

fn item((enabled, value, unit): Period) -> Value {
    json!({
        "key": KEY,
        "label": "Same Company Offer Restriction Period",
        "description": "Pause new offers from the same company across all positions after interest, shortlisting, selection or rejection. Changes apply to future interactions. Existing restrictions keep their expiry dates.",
        "isActive": enabled,
        "value": value.to_string(),
        "unit": unit,
        "min": 1,
        "max": MAX,
        "fallback": 1,
        "readOnly": false,
    })
}

fn validate(body: PatchSettingBody) -> AppResult<Period> {
    let enabled = body
        .isActive
        .ok_or_else(|| AppError::BadRequest("Choose whether to enable the restriction".into()))?;
    let value = body
        .value
        .trim()
        .parse::<i32>()
        .ok()
        .filter(|n| (1..=MAX).contains(n))
        .ok_or_else(|| AppError::BadRequest(format!("Enter a whole number between 1 and {MAX}")))?;
    let unit = body
        .unit
        .filter(|unit| matches!(unit.as_str(), "DAY" | "MONTH" | "YEAR"))
        .ok_or_else(|| AppError::BadRequest("Choose days, months or years".into()))?;
    Ok((enabled, value, unit))
}

pub(super) async fn load(state: &AppState) -> AppResult<Value> {
    let period = sqlx::query_as(
        "SELECT enabled, duration_value, duration_unit FROM hiring_offer_settings WHERE singleton",
    )
    .fetch_one(&state.db)
    .await?;
    Ok(item(period))
}

pub(super) async fn update(
    state: &AppState,
    user: &AuthUser,
    body: PatchSettingBody,
) -> AppResult<Json<Value>> {
    let period = validate(body)?;
    let mut tx = state.db.begin().await?;
    let before = sqlx::query_as(
        "SELECT enabled, duration_value, duration_unit FROM hiring_offer_settings WHERE singleton FOR UPDATE",
    )
    .fetch_one(&mut *tx)
    .await?;
    sqlx::query(
        "UPDATE hiring_offer_settings SET enabled=$1, duration_value=$2, duration_unit=$3 WHERE singleton",
    )
    .bind(period.0)
    .bind(period.1)
    .bind(&period.2)
    .execute(&mut *tx)
    .await?;
    let after = item(period);
    master_audit::commit_with_audit(
        tx,
        AuditEvent {
            section: "operational_settings",
            entity_type: "configuration",
            entity_id: KEY.into(),
            action: "update",
            actor_user_id: user.user_id.clone(),
            before: Some(item(before)),
            after: Some(after.clone()),
        },
        Domain::ServiceMaster,
    )
    .await?;
    Ok(Json(after))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_the_complete_offer_setting_even_when_disabled() {
        let parse = |body| validate(serde_json::from_value(body).unwrap());
        for (enabled, value, unit) in [(true, 15, "DAY"), (false, 1, "MONTH"), (true, MAX, "YEAR")]
        {
            let body = json!({"isActive":enabled, "value":value.to_string(), "unit":unit});
            assert_eq!(parse(body).unwrap(), (enabled, value, unit.into()));
        }
        for value in ["", "-1", "0", "1.5", "1e3", "3651", "2147483648"] {
            assert!(parse(json!({"isActive":false,"value":value,"unit":"DAY"})).is_err());
        }
        assert!(parse(json!({"isActive":true,"value":"1","unit":"WEEK"})).is_err());
        assert!(parse(json!({"isActive":true,"value":"1"})).is_err());
        assert!(parse(json!({"unit":"MONTH","value":"1"})).is_err());
    }
}
