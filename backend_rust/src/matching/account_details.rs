use axum::{extract::State, Json};
use chrono::{Datelike, NaiveDate, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::{
    error::{AppError, AppResult},
    middleware::auth::AuthUser,
    state::AppState,
};

const ACCOUNT_SQL: &str = r#"SELECT "dateOfBirth", gender::text AS gender,
    "jobMatchingDetails" FROM users WHERE id=$1"#;

pub(super) async fn require_ready(conn: &mut sqlx::PgConnection, uid: Uuid) -> AppResult<()> {
    let ready: bool = sqlx::query_scalar(
        r#"SELECT COALESCE(jsonb_typeof("jobMatchingDetails"->'consentAt') = 'string'
              AND jsonb_typeof("jobMatchingDetails"->'integrityAcceptedAt') = 'string', false)
           FROM users WHERE id=$1"#,
    )
    .bind(uid)
    .fetch_one(conn)
    .await?;
    if !ready {
        return Err(AppError::BadRequest(
            "Complete your job matching details first".into(),
        ));
    }
    Ok(())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct DetailsInput {
    date_of_birth: Option<NaiveDate>,
    gender: Option<String>,
    language_ids: Vec<String>,
    consent: bool,
    integrity: bool,
    disability_status: Option<String>,
    disability_category: Option<String>,
    disability_percentage: Option<u8>,
}

fn gender_valid(gender: &str) -> bool {
    matches!(gender, "FEMALE" | "MALE" | "TRANSGENDER" | "OTHER")
}

fn adult(birth: NaiveDate) -> bool {
    let today = (Utc::now() + chrono::Duration::minutes(330)).date_naive();
    let age = today.year()
        - birth.year()
        - i32::from((today.month(), today.day()) < (birth.month(), birth.day()));
    birth.year() >= 1900 && age >= 18
}

fn response(row: &sqlx::postgres::PgRow, details: Value) -> AppResult<Json<Value>> {
    let dob: Option<NaiveDate> = row.try_get("dateOfBirth")?;
    let gender: Option<String> = row.try_get("gender")?;
    Ok(Json(json!({
        "dateOfBirth": dob.map(|value| value.to_string())
            .or_else(|| details["dateOfBirth"].as_str().map(str::to_owned)),
        "gender": gender.as_deref().filter(|value| gender_valid(value))
            .or_else(|| details["gender"].as_str()),
        "dateOfBirthFromAccount": dob.is_some(),
        "genderFromAccount": gender.as_deref().is_some_and(gender_valid),
        "languageIds": details["languageIds"].as_array().cloned().unwrap_or_default(),
        "disabilityStatus": details["disabilityStatus"],
        "disabilityCategory": details["disabilityCategory"],
        "disabilityPercentage": details["disabilityPercentage"],
        "ready": details["consentAt"].is_string() && details["integrityAcceptedAt"].is_string(),
    })))
}

pub(super) async fn get(State(state): State<AppState>, user: AuthUser) -> AppResult<Json<Value>> {
    let row = sqlx::query(ACCOUNT_SQL)
        .bind(Uuid::parse_str(&user.user_id)?)
        .fetch_one(&state.db)
        .await?;
    let details = row
        .try_get::<Option<Value>, _>("jobMatchingDetails")?
        .unwrap_or(Value::Null);
    response(&row, details)
}

pub(super) async fn save(
    State(state): State<AppState>,
    user: AuthUser,
    Json(mut input): Json<DetailsInput>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let row = sqlx::query(&format!("{ACCOUNT_SQL} FOR UPDATE"))
        .bind(uid)
        .fetch_one(&mut *tx)
        .await?;
    let previous = row
        .try_get::<Option<Value>, _>("jobMatchingDetails")?
        .unwrap_or(Value::Null);
    let account_birth: Option<NaiveDate> = row.try_get("dateOfBirth")?;
    let account_gender: Option<String> = row.try_get("gender")?;
    let birth = account_birth
        .or(input.date_of_birth)
        .filter(|value| adult(*value))
        .ok_or_else(|| {
            AppError::BadRequest("You must be 18 or older to use job matching".into())
        })?;
    let gender = account_gender
        .as_deref()
        .filter(|value| gender_valid(value))
        .or(input.gender.as_deref())
        .filter(|value| gender_valid(value))
        .ok_or_else(|| AppError::BadRequest("Select the gender shown on your document".into()))?;
    if !input.consent || !input.integrity {
        return Err(AppError::BadRequest(
            "Confirm both job matching statements".into(),
        ));
    }
    input.language_ids.sort_unstable();
    input.language_ids.dedup();
    if !(1..=30).contains(&input.language_ids.len()) {
        return Err(AppError::BadRequest("Choose at least one language".into()));
    }
    let saved_languages: Vec<String> =
        serde_json::from_value(previous["languageIds"].clone()).unwrap_or_default();
    let count: i64 = sqlx::query_scalar(
        r#"SELECT count(*) FROM hiring_languages WHERE id = ANY($1)
           AND ("isActive" OR id = ANY($2))"#,
    )
    .bind(&input.language_ids)
    .bind(&saved_languages)
    .fetch_one(&mut *tx)
    .await?;
    if count != input.language_ids.len() as i64 {
        return Err(AppError::BadRequest(
            "Choose languages from the current catalogue".into(),
        ));
    }
    let (category, percentage) = match input.disability_status.as_deref() {
        Some("yes") => {
            if !matches!(
                input.disability_category.as_deref(),
                Some(
                    "locomotor"
                        | "visual"
                        | "hearing"
                        | "speech"
                        | "intellectual"
                        | "multiple"
                        | "other"
                )
            ) || !input
                .disability_percentage
                .is_some_and(|value| (1..=100).contains(&value))
            {
                return Err(AppError::BadRequest(
                    "Choose a disability category and enter 1–100%".into(),
                ));
            }
            (input.disability_category, input.disability_percentage)
        }
        None | Some("no" | "prefer_not_to_say") => (None, None),
        _ => return Err(AppError::BadRequest("Invalid disability status".into())),
    };
    let now = Utc::now().to_rfc3339();
    let details = json!({
        "dateOfBirth": birth, "gender": gender, "languageIds": input.language_ids,
        "consentAt": previous["consentAt"].as_str().unwrap_or(&now),
        "integrityAcceptedAt": now,
        "disabilityStatus": input.disability_status, "disabilityCategory": category,
        "disabilityPercentage": percentage,
    });
    sqlx::query(r#"UPDATE users SET "jobMatchingDetails"=$2 WHERE id=$1"#)
        .bind(uid)
        .bind(&details)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    response(&row, details)
}
