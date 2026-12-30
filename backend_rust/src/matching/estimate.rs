use axum::{
    extract::{Query, State},
    http::header,
    response::IntoResponse,
    Json,
};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::{
    error::{AppError, AppResult},
    middleware::auth::AuthUser,
    state::AppState,
};

use super::{engine, profiles, terms, validate_marks_requirement};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct EstimateQuery {
    business_id: Option<Uuid>,
    job_type: Option<String>,
    sector_id: Option<String>,
    position_id: Option<String>,
    driving_preferences: Option<String>,
    specialization_ids: Option<String>,
    skill_ids: Option<String>,
    qualification_id: Option<String>,
    qualification_required: Option<String>,
    minimum_marks_bps: Option<i32>,
    qualification_course_status: Option<String>,
    hiring_terms: Option<String>,
    salary_period: Option<String>,
    location_id: Option<String>,
    salary: Option<String>,
    salary_min: Option<String>,
    salary_max: Option<String>,
    salary_negotiable: Option<String>,
    employment_type: Option<String>,
    location: Option<String>,
    experience_min: Option<i32>,
    skills: Option<String>,
    work_mode: Option<String>,
    work_modes: Option<String>,
    language_ids: Option<String>,
}

fn split_csv(value: Option<&str>) -> Vec<String> {
    value
        .unwrap_or("")
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect()
}

pub(super) async fn estimate(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<EstimateQuery>,
) -> AppResult<impl IntoResponse> {
    let business_id =
        super::resolve_business(&state, &user.user_id, &json!({"businessId": q.business_id}))
            .await?;
    let number = |value: Option<&str>| -> AppResult<f64> {
        let value = value
            .unwrap_or("0")
            .parse::<f64>()
            .map_err(|_| AppError::BadRequest("Invalid salary".into()))?;
        if !value.is_finite() || !(0.0..=99_999_999.0).contains(&value) {
            return Err(AppError::BadRequest("Invalid salary".into()));
        }
        Ok(value)
    };
    let salary = engine::EmployerSalary {
        salary_min: number(q.salary_min.as_deref())?,
        salary_max: number(q.salary_max.as_deref().or(q.salary.as_deref()))?,
        salary_negotiable: matches!(q.salary_negotiable.as_deref(), Some("true" | "1")),
    };
    if salary.salary_min > salary.salary_max {
        return Err(AppError::BadRequest(
            "Salary minimum exceeds maximum".into(),
        ));
    }
    let employment = profiles::employment_type(q.employment_type.as_deref())?;
    validate_marks_requirement(
        q.qualification_id.as_deref(),
        employment.as_deref(),
        q.minimum_marks_bps,
        q.qualification_course_status.as_deref(),
        false,
    )?;
    let terms: Value = q
        .hiring_terms
        .as_deref()
        .map(serde_json::from_str)
        .transpose()
        .map_err(|_| AppError::BadRequest("Invalid hiring preferences".into()))?
        .unwrap_or(Value::Null);
    let hiring_terms = terms::HiringTerms::parse(&terms, employment.as_deref())?;
    let modes = match &q.work_modes {
        Some(csv) => json!({"workModes":csv.split(',').map(str::trim).collect::<Vec<_>>()}),
        None => json!({"workMode":q.work_mode}),
    };
    let settings = super::validate_job_mapping(
        &state,
        &json!({
            "sectorId":q.sector_id,
            "positionId":q.position_id,
            "drivingPreferences":split_csv(q.driving_preferences.as_deref()),
            "specializationIds":q.specialization_ids,
            "skillIds":q.skill_ids,
        }),
    )
    .await?;
    let work_modes = terms::request_modes(&modes, settings.is_work_mode_applicable)?;
    let driving_preferences = settings.driving_preferences;
    let specialization_ids = split_csv(q.specialization_ids.as_deref());
    let skill_ids = if q.skill_ids.as_deref().unwrap_or("").is_empty() {
        split_csv(q.skills.as_deref())
    } else {
        split_csv(q.skill_ids.as_deref())
    };
    let language_ids = split_csv(q.language_ids.as_deref());
    let query = engine::MatchQuery {
        business_id,
        position_id: q
            .position_id
            .as_deref()
            .map(str::trim)
            .filter(|id| !id.is_empty()),
        job_type: q.job_type.as_deref().unwrap_or(""),
        driving_preferences: &driving_preferences,
        specialization_ids: &specialization_ids,
        skill_ids: &skill_ids,
        qualification_id: q.qualification_id.as_deref(),
        qualification_required: q.minimum_marks_bps.is_some()
            || matches!(q.qualification_required.as_deref(), Some("true" | "1")),
        minimum_marks_bps: q.minimum_marks_bps,
        qualification_course_status: q.qualification_course_status.as_deref(),
        hiring_terms: hiring_terms.as_ref(),
        salary_period: q.salary_period.as_deref().unwrap_or("MONTHLY"),
        salary: &salary,
        employment_type: employment.as_deref(),
        location_id: q.location_id.as_deref(),
        location_text: q.location.as_deref(),
        experience_min: q.experience_min.unwrap_or(0),
        work_modes: &work_modes,
        language_ids: &language_ids,
    };
    // Availability, profile details and access can change between identical
    // requests. Always count the same current pool as the invitation engine.
    let count =
        engine::count_matching_preferences(&state, &query, Uuid::parse_str(&user.user_id)?).await?;
    Ok((
        [(header::CACHE_CONTROL, "private, no-store")],
        Json(json!({ "estimated": count })),
    ))
}
