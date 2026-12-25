use rust_decimal::prelude::FromPrimitive;
use rust_decimal::Decimal;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::{
    common::pg::JOB_PREFERENCE_COLS,
    error::{AppError, AppResult},
    state::AppState,
};

#[derive(Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Preference {
    pub job_type: String,
    #[serde(default)]
    pub skills: Vec<String>,
    pub preferred_location: Option<String>,
    #[serde(default)]
    pub expected_salary: f64,
    #[serde(default)]
    pub salary_negotiable: bool,
    pub employment_type: Option<String>,
    #[serde(default)]
    pub experience_years: i32,
    pub notice_period: Option<String>,
    #[serde(default)]
    pub expected_salary_period: Option<String>,
    #[serde(default)]
    pub sector_id: Option<String>,
    #[serde(default)]
    pub position_id: Option<String>,
    #[serde(default)]
    pub specialization_ids: Vec<String>,
    #[serde(default)]
    pub skill_ids: Vec<String>,
    #[serde(default)]
    pub qualification_id: Option<String>,
    #[serde(default)]
    pub location_id: Option<String>,
    #[serde(default)]
    pub address_text: Option<String>,
    #[serde(default)]
    pub language_ids: Vec<String>,
    pub seeker_details: Option<SeekerDetails>,
}

#[derive(Clone, Deserialize, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct SeekerDetails {
    #[serde(default)]
    account_matching: bool,
    profile_name: String,
    #[serde(default)]
    bio: String,
    locations: Vec<RankedLocation>,
    #[serde(skip_serializing_if = "Option::is_none")]
    travel_radius_km: Option<u16>,
    #[serde(skip_serializing_if = "Option::is_none")]
    work_mode: Option<String>,
    #[serde(default)]
    work_modes: Vec<String>,
    available_on: Option<chrono::NaiveDate>,
    resume_id: Option<Uuid>,
    resume_name: Option<String>,
    qualification_marks_bps: Option<i32>,
    qualification_course_status: Option<String>,
    work_schedule: Option<String>,
    #[serde(default)]
    work_schedules: Vec<String>,
    #[serde(default)]
    accept_unpaid_internships: bool,
    internship_pay: Option<String>,
}

#[derive(Clone, Deserialize, serde::Serialize)]
struct RankedLocation {
    id: String,
    label: String,
}

const WORK_CHOICES: [(&str, &str); 2] =
    [("workMode", "workModes"), ("workSchedule", "workSchedules")];

// Older clients and stored profiles supply only the single-choice fields.
pub(super) fn expand_work_choices(details: &mut Value, work_mode_applicable: bool) {
    let Some(fields) = details.as_object_mut() else {
        return;
    };
    for (single, multiple) in WORK_CHOICES {
        if single == "workMode" && !work_mode_applicable {
            // Ignore even stale legacy values before deserializing or returning a profile.
            fields.remove(single);
            fields.insert(multiple.into(), json!([]));
            continue;
        }
        if !fields.contains_key(multiple) {
            let mut choice = fields.get(single).filter(|v| !v.is_null()).cloned();
            if single == "workMode" {
                if let Some(Value::String(mode)) = &mut choice {
                    *mode = mode.trim().to_ascii_uppercase();
                }
            }
            fields.insert(multiple.into(), Value::Array(choice.into_iter().collect()));
        }
        // A stale legacy scalar must never override an explicit array, even
        // when returning an older row directly from the database.
        if let Some(choices) = fields.get(multiple).and_then(Value::as_array) {
            if let Some(first) = choices.first() {
                fields.insert(single.into(), first.clone());
            } else {
                fields.remove(single);
            }
        }
    }
}

// Old clients echo just the first choice while editing unrelated details.
fn preserve_work_choices(fields: &mut serde_json::Map<String, Value>, saved: &Value) {
    for (single, multiple) in WORK_CHOICES {
        if !fields.contains_key(multiple)
            && fields
                .get(single)
                .is_none_or(|choice| choice == &saved[single])
            && saved[multiple]
                .as_array()
                .is_some_and(|values| !values.is_empty())
        {
            fields.insert(multiple.into(), saved[multiple].clone());
        }
    }
}

fn valid_choices(choices: &[String], valid: fn(&str) -> bool) -> bool {
    choices
        .iter()
        .enumerate()
        .all(|(i, choice)| valid(choice) && !choices[..i].contains(choice))
}

impl SeekerDetails {
    fn validate(&mut self, notice: &str, work_mode_applicable: bool) -> AppResult<()> {
        if work_mode_applicable
            && (self.work_modes.is_empty()
                || !valid_choices(&self.work_modes, |mode| super::terms::MODES.contains(&mode)))
        {
            return Err(AppError::BadRequest(
                "Choose at least one work preference and select each option only once".into(),
            ));
        }
        if !valid_choices(&self.work_schedules, super::terms::valid_schedule) {
            return Err(AppError::BadRequest(
                "Choose valid, distinct work schedules".into(),
            ));
        }
        // Keep the legacy fields and the primary talent projection in sync.
        self.work_mode = self.work_modes.first().cloned();
        self.work_schedule = self.work_schedules.first().cloned();
        self.profile_name = self.profile_name.trim().to_owned();
        let mut ids = std::collections::HashSet::new();
        if self.profile_name.is_empty()
            || self.profile_name.chars().count() > 100
            || self.bio.chars().count() > 1000
            || self.locations.len() > 5
            || (self.locations.is_empty()
                && (!work_mode_applicable || self.work_modes.iter().any(|mode| mode != "REMOTE")))
            || self.locations.iter().any(|location| {
                location.id.is_empty()
                    || location.id.len() > 120
                    || location.label.trim().is_empty()
                    || location.label.chars().count() > 300
                    || !ids.insert(location.id.as_str())
            })
        {
            return Err(AppError::BadRequest(
                "Provide a profile name and 1–5 distinct work locations".into(),
            ));
        }
        if self
            .travel_radius_km
            .is_some_and(|v| !(1..=100).contains(&v))
        {
            return Err(AppError::BadRequest(
                "Travel distance must be 1 to 100 km".into(),
            ));
        }
        if (notice == "CUSTOM_DATE") != self.available_on.is_some() {
            return Err(AppError::BadRequest("Choose the date you can join".into()));
        }
        if self.resume_id.is_some() != self.resume_name.is_some()
            || self
                .resume_name
                .as_ref()
                .is_some_and(|name| name.is_empty() || name.chars().count() > 255)
        {
            return Err(AppError::BadRequest("Invalid resume attachment".into()));
        }
        Ok(())
    }
}

pub(super) async fn validate_resume(
    conn: &mut sqlx::PgConnection,
    uid: Uuid,
    input: &Preference,
) -> AppResult<()> {
    if let Some(details) = &input.seeker_details {
        if let Some(id) = details.resume_id {
            let name: Option<String> = sqlx::query_scalar(
                r#"SELECT filename FROM seeker_resume_uploads WHERE id=$1 AND "userId"=$2"#,
            )
            .bind(id)
            .bind(uid)
            .fetch_optional(conn)
            .await?;
            if name.is_none() || name != details.resume_name {
                return Err(AppError::BadRequest(
                    "Choose a resume uploaded to your account".into(),
                ));
            }
        }
    }
    Ok(())
}

pub(super) async fn validate_locations(
    conn: &mut sqlx::PgConnection,
    input: &Preference,
    previous: Option<&Value>,
) -> AppResult<()> {
    let Some(details) = &input.seeker_details else {
        return Ok(());
    };
    let ids: Vec<_> = details
        .locations
        .iter()
        .map(|item| item.id.clone())
        .collect();
    let saved: Vec<_> = previous
        .and_then(|details| details["locations"].as_array())
        .into_iter()
        .flatten()
        .filter_map(|location| location["id"].as_str())
        .collect();
    let count: i64 = sqlx::query_scalar(
        r#"SELECT count(*) FROM hiring_locations WHERE id = ANY($1) AND ("isActive" OR id = ANY($2))"#,
    ).bind(&ids).bind(&saved).fetch_one(conn).await?;
    if count != ids.len() as i64 {
        return Err(AppError::BadRequest(
            "Choose active work locations from the catalogue".into(),
        ));
    }
    Ok(())
}

pub(super) fn employment_type(value: Option<&str>) -> AppResult<Option<String>> {
    let Some(value) = value.filter(|v| !v.trim().is_empty()) else {
        return Ok(None);
    };
    let normalized = match value.trim().to_uppercase().as_str() {
        "FT" | "FULL_TIME" | "FULL TIME" | "FULL-TIME" => "FT",
        "PT" | "PART_TIME" | "PART TIME" | "PART-TIME" => "PT",
        "INTERN" | "INTERNSHIP" => "INTERN",
        "CONTRACT" => "CONTRACT",
        "GIG" => "GIG",
        _ => return Err(AppError::BadRequest("Unsupported employment type".into())),
    };
    Ok(Some(normalized.into()))
}

impl Preference {
    pub fn parse(body: &Value, work_mode_applicable: bool) -> AppResult<Self> {
        if body["seekerDetails"]["workSchedules"]
            .as_array()
            .is_some_and(Vec::is_empty)
        {
            return Err(AppError::BadRequest(
                "Choose at least one work schedule".into(),
            ));
        }
        Self::parse_saved(body, work_mode_applicable)
    }

    // A previously saved unrestricted profile must remain editable when
    // the update does not submit the schedule section.
    fn parse_saved(body: &Value, work_mode_applicable: bool) -> AppResult<Self> {
        let mut fields = body.clone();
        if let Some(details) = fields.get_mut("seekerDetails") {
            expand_work_choices(details, work_mode_applicable);
        }
        let mut input: Self = serde_json::from_value(fields)
            .map_err(|_| AppError::BadRequest("Invalid career profile fields".into()))?;
        input.job_type = input.job_type.trim().to_string();
        for field in [&mut input.sector_id, &mut input.position_id] {
            *field = field
                .as_deref()
                .map(str::trim)
                .filter(|id| !id.is_empty())
                .map(str::to_owned);
        }
        for ids in [&mut input.skill_ids, &mut input.specialization_ids] {
            ids.retain_mut(|id| {
                *id = id.trim().to_string();
                !id.is_empty()
            });
        }
        if input.job_type.is_empty()
            || input.job_type.len() > 150
            || !input.expected_salary.is_finite()
            || !(0.0..=99_999_999.0).contains(&input.expected_salary)
            || !(0..=80).contains(&input.experience_years)
        {
            return Err(AppError::BadRequest(
                "Provide a job type, non-negative salary and valid experience".into(),
            ));
        }
        if input.skills.len() > 50
            || input
                .skills
                .iter()
                .any(|s| s.contains(',') || s.len() > 100)
        {
            return Err(AppError::BadRequest(
                "Provide at most 50 individual skills without commas".into(),
            ));
        }
        input.skills = input
            .skills
            .iter()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect();
        input.employment_type = employment_type(input.employment_type.as_deref())?;
        let notice = input
            .notice_period
            .get_or_insert_with(|| "IMMEDIATE".into());
        if ![
            "IMMEDIATE",
            "DAYS_7",
            "DAYS_15",
            "DAYS_30",
            "DAYS_60",
            "DAYS_90",
            "CUSTOM_DATE",
        ]
        .contains(&notice.as_str())
        {
            return Err(AppError::BadRequest("Unsupported notice period".into()));
        }
        let period = input
            .expected_salary_period
            .as_deref()
            .unwrap_or("MONTHLY")
            .trim()
            .to_ascii_uppercase();
        if !["HOURLY", "DAILY", "WEEKLY", "MONTHLY", "PER_JOB"].contains(&period.as_str()) {
            return Err(AppError::BadRequest("Unsupported salary period".into()));
        }
        input.expected_salary_period = Some(period);
        if let Some(details) = input.seeker_details.as_mut() {
            details.validate(notice, work_mode_applicable)?;
            if details.accept_unpaid_internships
                && input.employment_type.as_deref() != Some("INTERN")
            {
                return Err(AppError::BadRequest(
                    "Invalid unpaid internship preference".into(),
                ));
            }
            let marks = details.qualification_marks_bps;
            let status = details.qualification_course_status.as_deref();
            let internship = input.employment_type.as_deref() == Some("INTERN");
            let unpaid = details.internship_pay.as_deref() == Some("UNPAID");
            let qualification = input
                .qualification_id
                .as_deref()
                .filter(|id| !id.trim().is_empty());
            let valid_status = if internship {
                super::valid_intern_course_status(status)
            } else if !details.account_matching {
                // Legacy profiles also allowed PURSUING outside internships.
                matches!(status, Some("PURSUING" | "COMPLETED"))
            } else if qualification == Some("below-class-10") {
                status.is_none()
            } else {
                status == Some("COMPLETED")
            };
            if details.account_matching {
                let valid_marks = match qualification {
                    Some("below-class-10") => marks.is_none(),
                    Some(_) => marks.is_some_and(super::valid_marks),
                    None => false,
                };
                if !valid_status || !valid_marks {
                    return Err(AppError::BadRequest(
                        "Choose a qualification and enter the applicable course status and marks"
                            .into(),
                    ));
                }
            }
            if details.internship_pay.is_some() || (details.account_matching && internship) {
                if !internship
                    || input.expected_salary_period.as_deref() != Some("MONTHLY")
                    || match details.internship_pay.as_deref() {
                        Some("UNPAID") => input.expected_salary != 0.0 || input.salary_negotiable,
                        Some("PAID") => input.expected_salary < 1.0,
                        _ => true,
                    }
                {
                    return Err(AppError::BadRequest(
                        "Choose paid or unpaid and enter a valid monthly stipend".into(),
                    ));
                }
                details.accept_unpaid_internships = unpaid;
            }
            if !details.account_matching
                && (marks.is_some() || status.is_some())
                && (qualification.is_none()
                    || !valid_status
                    || !marks.is_some_and(super::valid_marks))
            {
                return Err(AppError::BadRequest(
                    "Choose a qualification and course status and enter marks from 0 to 100%"
                        .into(),
                ));
            }
            if input.sector_id.as_deref().unwrap_or("").trim().is_empty()
                || input.position_id.as_deref().unwrap_or("").trim().is_empty()
                || input.employment_type.is_none()
                || (!details.account_matching && input.language_ids.is_empty())
                || (!unpaid && input.expected_salary < 0.01)
            {
                return Err(AppError::BadRequest(
                    "Choose a sector, position, employment type, language and expected pay".into(),
                ));
            }
            input.location_id = details.locations.first().map(|p| p.id.clone());
            input.preferred_location = Some(
                details
                    .locations
                    .first()
                    .map(|p| p.label.clone())
                    .unwrap_or_else(|| "Remote".into()),
            );
        }
        Ok(input)
    }

    pub fn salary(&self) -> Decimal {
        Decimal::from_f64(self.expected_salary)
            .unwrap_or_default()
            .round_dp(2)
    }

    pub(super) async fn validate_account(
        &self,
        conn: &mut sqlx::PgConnection,
        uid: Uuid,
    ) -> AppResult<()> {
        if self
            .seeker_details
            .as_ref()
            .is_some_and(|details| details.account_matching)
        {
            super::account_details::require_ready(conn, uid).await?;
        }
        Ok(())
    }
}

pub(super) async fn create(
    state: &AppState,
    user_id: &str,
    body: &Value,
    paid: bool,
    payment_id: Option<Uuid>,
) -> AppResult<Value> {
    if body.get("positionIds").is_some() {
        return Err(AppError::BadRequest(
            "Job preferences use positionId, not positionIds".into(),
        ));
    }
    let (input, driving_preferences) = if payment_id.is_some() {
        // Paid orders carry the selections validated when checkout began.
        let applicable = body["isWorkModeApplicable"].as_bool().unwrap_or(true);
        (
            Preference::parse_saved(body, applicable)?,
            super::id_values(body.get("drivingPreferences")),
        )
    } else {
        let settings = super::validate_profile_catalogue(state, body).await?;
        (
            Preference::parse(body, settings.is_work_mode_applicable)?,
            settings.driving_preferences,
        )
    };
    let uid = Uuid::parse_str(user_id)?;
    let fee = crate::master_admin::plan_value(&state.db, "extra_profile_fee").await?;
    let days = if payment_id.is_some() {
        body["durationDays"]
            .as_i64()
            .filter(|d| (1..=365).contains(d))
            .unwrap_or(30) as i32
    } else {
        crate::master_admin::plan_value(&state.db, "extra_profile_days").await?
    };
    let mut tx = state.db.begin().await?;
    // All profile creation, including captured-payment fulfillment, serializes
    // through the owner so concurrent requests cannot consume the free slots twice.
    sqlx::query("SELECT id FROM users WHERE id = $1 FOR UPDATE")
        .bind(uid)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| AppError::NotFound("Account not found".into()))?;
    input.validate_account(&mut tx, uid).await?;
    if let Some(payment_id) = payment_id {
        let fulfilled: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM career_profile_receipts WHERE "paymentOrderId"=$1)"#,
        )
        .bind(payment_id)
        .fetch_one(&mut *tx)
        .await?;
        if fulfilled {
            return Ok(json!({"fulfilled":true}));
        }
    } else {
        let pending: bool = sqlx::query_scalar(
            r#"SELECT EXISTS(SELECT 1 FROM payment_orders WHERE "userId"=$1 AND status='CREATED'
            AND purpose='EXTRA_JOB_TYPE_FEE' AND LOWER(meta->>'jobType')=LOWER($2))"#,
        )
        .bind(uid)
        .bind(&input.job_type)
        .fetch_one(&mut *tx)
        .await?;
        if pending {
            return Err(AppError::Conflict(
                "This profile has a pending payment. Resume it from Pending payments".into(),
            ));
        }
    }
    let existing = sqlx::query(&format!(r#"SELECT {JOB_PREFERENCE_COLS} FROM job_preferences WHERE "userId" = $1 AND "isActive" = true"#))
        .bind(uid).fetch_all(&mut *tx).await?;
    if let Some(found) = existing.iter().find(|r| {
        r.get::<String, _>("jobType")
            .eq_ignore_ascii_case(&input.job_type)
    }) {
        if paid {
            let id = found.get::<Uuid, _>("id");
            if !found.get::<bool, _>("isPaid") {
                return Err(AppError::Conflict("This profile already has a free entitlement. Contact support about the paid order".into()));
            }
            sqlx::query(r#"UPDATE job_preferences SET "paidUntil"=GREATEST(COALESCE("paidUntil",NOW()),NOW())+make_interval(days => $2),"updatedAt"=NOW() WHERE id=$1"#)
                .bind(id).bind(days).execute(&mut *tx).await?;
            if let Some(payment_id) = payment_id {
                record_receipt(&mut tx, payment_id, id).await?;
            }
            tx.commit().await?;
            return Ok(json!({"id":id,"renewed":true}));
        }
        return Err(AppError::Conflict(
            "You already have a profile for this job type".into(),
        ));
    }
    let free_count = existing
        .iter()
        .filter(|row| !row.get::<bool, _>("isPaid") && !row.get::<bool, _>("requiresCareerPlan"))
        .count();
    let requires_plan = !paid && free_count >= 2;
    if requires_plan
        && crate::plans::capacity(&mut tx, uid, "CAREER")
            .await?
            .is_none()
    {
        return Ok(json!({"needsPayment": true, "fee": fee, "durationDays": days}));
    }
    if payment_id.is_none() {
        validate_locations(&mut tx, &input, None).await?;
    }
    validate_resume(&mut tx, uid, &input).await?;
    let details = input.seeker_details.as_ref().map(sqlx::types::Json);
    let id = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO job_preferences (id, "userId", "jobType", skills, "preferredLocation",
        "expectedSalary", "salaryNegotiable", "employmentType", "experienceYears", "noticePeriod", "expectedSalaryPeriod", "isActive", "isPaid", "paidUntil",
        "sectorId", "positionId", "specializationIds", "skillIds", "qualificationId", "locationId", "addressText", "locationMatchStatus", "languageIds", "seekerDetails", "requiresCareerPlan", "drivingPreferences")
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8::job_preferences_employmenttype_enum,$9,$10::job_preferences_noticeperiod_enum,$11,
        true,$12,CASE WHEN $12 THEN NOW() + make_interval(days => $22) ELSE NULL END,
        $13,$14,$15,$16,$17,$18::text,$19,CASE WHEN $18::text IS NULL THEN 'UNRESOLVED' ELSE 'MAPPED' END,$20,$21,$23,$24)"#)
        .bind(id).bind(uid).bind(&input.job_type).bind(input.skills.join(","))
        .bind(&input.preferred_location).bind(input.salary()).bind(input.salary_negotiable)
        .bind(&input.employment_type).bind(input.experience_years).bind(&input.notice_period)
        .bind(input.expected_salary_period.as_deref().unwrap_or("MONTHLY")).bind(paid)
        .bind(&input.sector_id).bind(&input.position_id).bind(input.specialization_ids.join(","))
        .bind(input.skill_ids.join(",")).bind(&input.qualification_id).bind(&input.location_id)
        .bind(&input.address_text).bind(input.language_ids.join(","))
        .bind(details).bind(days).bind(requires_plan).bind(driving_preferences)
        .execute(&mut *tx).await?;
    if existing.is_empty() {
        sync_primary_profile(&mut tx, uid, &input).await?;
    }
    if let Some(payment_id) = payment_id {
        record_receipt(&mut tx, payment_id, id).await?;
    }
    let row = sqlx::query(&format!(
        "SELECT {JOB_PREFERENCE_COLS} FROM job_preferences WHERE id = $1"
    ))
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    let _ = crate::cache::invalidate_user_scope(&state.redis, user_id).await;
    Ok(super::pref_json(&row))
}

async fn record_receipt(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    payment: Uuid,
    profile: Uuid,
) -> AppResult<()> {
    sqlx::query(
        r#"INSERT INTO career_profile_receipts ("paymentOrderId","preferenceId") VALUES ($1,$2)"#,
    )
    .bind(payment)
    .bind(profile)
    .execute(&mut **tx)
    .await?;
    Ok(())
}

// Keep shared talent details in sync. Availability belongs to each preference.
async fn sync_primary_profile(
    tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
    uid: Uuid,
    input: &Preference,
) -> AppResult<()> {
    let Some(details) = &input.seeker_details else {
        return Ok(());
    };
    sqlx::query(
        r#"INSERT INTO talent_profiles (id,"userId","jobAlertsEnabled","profileStatus")
        VALUES ($1,$2,true,'INCOMPLETE') ON CONFLICT ("userId") DO NOTHING"#,
    )
    .bind(Uuid::new_v4())
    .bind(uid)
    .execute(&mut **tx)
    .await?;
    let locations = details
        .locations
        .iter()
        .map(|l| l.label.replace(',', " ·"))
        .collect::<Vec<_>>()
        .join(",");
    sqlx::query(
        r#"UPDATE talent_profiles t SET
        "preferredRoles"=$2, "positionIds"=$3, skills=$4, "skillIds"=$5,
        "specializationIds"=$6, "qualificationId"=$7, "languageIds"=$8,
        "preferredLocations"=$9, "locationId"=$10::text, "addressText"=$11,
        lat=(SELECT lat FROM hiring_locations WHERE id=$10::text),
        lng=(SELECT lng FROM hiring_locations WHERE id=$10::text),
        "expectedSalary"=$12, "expectedSalaryPeriod"=$13, "employmentTypes"=$14,
        "preferredWorkMode"=$15, experience=$16, availability=$17, "availableOn"=$18,
        "travelRadiusKm"=$19,
        "profileStatus"='ACTIVE',
        "updatedAt"=NOW()
        WHERE t."userId"=$1"#,
    )
    .bind(uid)
    .bind(&input.job_type)
    .bind(&input.position_id)
    .bind(input.skills.join(","))
    .bind(input.skill_ids.join(","))
    .bind(input.specialization_ids.join(","))
    .bind(&input.qualification_id)
    .bind(input.language_ids.join(","))
    .bind(locations)
    .bind(&input.location_id)
    .bind(&input.preferred_location)
    .bind(input.expected_salary.round() as i32)
    .bind(&input.expected_salary_period)
    .bind(&input.employment_type)
    .bind(&details.work_mode)
    .bind(format!("{} years", input.experience_years))
    .bind(&input.notice_period)
    .bind(details.available_on)
    .bind(f64::from(details.travel_radius_km.unwrap_or(25)))
    .execute(&mut **tx)
    .await?;
    Ok(())
}

pub(super) async fn update(
    state: &AppState,
    user_id: &str,
    id: &str,
    body: &Value,
) -> AppResult<Value> {
    if body.get("positionIds").is_some() {
        return Err(AppError::BadRequest(
            "Job preferences use positionId, not positionIds".into(),
        ));
    }
    let pid = Uuid::parse_str(id)?;
    let fields = body
        .as_object()
        .ok_or_else(|| AppError::BadRequest("Expected profile object".into()))?;
    if fields.len() == 1 && fields.contains_key("matchingPaused") {
        let paused = fields["matchingPaused"]
            .as_bool()
            .ok_or_else(|| AppError::BadRequest("Invalid matching switch value".into()))?;
        let uid = Uuid::parse_str(user_id)?;
        let mut conn = state.db.acquire().await?;
        if !paused {
            super::account_details::require_ready(&mut conn, uid).await?;
        }
        let row = sqlx::query(&format!(
            r#"UPDATE job_preferences SET "matchingPaused" = $1, "updatedAt" = NOW()
               WHERE id = $2 AND "userId" = $3 AND "isActive" = true
               RETURNING {JOB_PREFERENCE_COLS}"#
        ))
        .bind(paused)
        .bind(pid)
        .bind(uid)
        .fetch_optional(&mut *conn)
        .await?
        .ok_or_else(|| AppError::NotFound("Career profile not found on your account".into()))?;
        return Ok(super::pref_json(&row));
    }
    let mut tx = state.db.begin().await?;
    let uid = Uuid::parse_str(user_id)?;
    sqlx::query("SELECT id FROM users WHERE id=$1 FOR UPDATE")
        .bind(uid)
        .fetch_one(&mut *tx)
        .await?;
    let row = sqlx::query(&format!(r#"SELECT {JOB_PREFERENCE_COLS},
            EXISTS(SELECT 1 FROM hiring_positions hp
                   WHERE hp.id = p."positionId" AND hp."drivingPreferencesEnabled") AS "drivingEnabled"
        FROM job_preferences p WHERE id = $1 AND "userId" = $2 AND "isActive" FOR UPDATE"#))
        .bind(pid).bind(uid).fetch_optional(&mut *tx).await?
        .ok_or_else(|| AppError::NotFound("Career profile not found on your account".into()))?;
    let mut merged = super::pref_json(&row);
    // Money is serialized as a string for API precision; validation accepts
    // the client's numeric form, so convert the existing value for this merge.
    merged["expectedSalary"] = json!(row
        .get::<Decimal, _>("expectedSalary")
        .to_string()
        .parse::<f64>()
        .unwrap_or(0.0));
    let preserved = merged.clone();
    for (key, value) in fields {
        merged[key] = value.clone();
    }
    if !preserved["seekerDetails"].is_null() && merged["seekerDetails"].is_null() {
        return Err(AppError::BadRequest(
            "Profile details cannot be removed".into(),
        ));
    }
    // The wizard changes roles through the shared position catalogue. A
    // title-only patch must not turn an existing profile into another role.
    let position = super::text_field(&merged, "positionId");
    let position_changed = position != super::text_field(&preserved, "positionId");
    let title = super::text_field(&merged, "jobType");
    if fields.contains_key("positionId") && !position.is_empty() {
        merged["positionId"] = json!(position);
    }
    let (driving_enabled, work_mode_applicable) = if position_changed
        || !title.eq_ignore_ascii_case(&super::text_field(&preserved, "jobType"))
    {
        let mismatch = || AppError::BadRequest("Select a matching job position".into());
        if position.is_empty() {
            return Err(mismatch());
        }
        let (label, enabled, applicable) = sqlx::query_as::<_, (String, bool, bool)>(
            r#"SELECT label, "drivingPreferencesEnabled", is_work_mode_applicable FROM hiring_positions WHERE id=$1 AND "isActive""#,
        )
        .bind(&position)
        .fetch_optional(&mut *tx)
        .await?
        .filter(|(label, ..)| label.trim().eq_ignore_ascii_case(&title))
        .ok_or_else(mismatch)?;
        merged["jobType"] = json!(label);
        (enabled, applicable)
    } else {
        (row.get("drivingEnabled"), row.get("isWorkModeApplicable"))
    };
    if position_changed {
        for key in [
            "skills",
            "skillIds",
            "specializationIds",
            "drivingPreferences",
        ] {
            if !fields.contains_key(key) {
                merged[key] = json!([]);
            }
        }
    }
    let same_qualification = merged["qualificationId"] == preserved["qualificationId"];
    if let Some(details) = merged["seekerDetails"].as_object_mut() {
        preserve_work_choices(details, &preserved["seekerDetails"]);
        // A nested PATCH may change just the work preferences. The wizard
        // sends locations without a radius when clearing its distance limit.
        if let Some(saved) = preserved["seekerDetails"].as_object() {
            let replaces_locations = details.contains_key("locations");
            for (key, value) in saved {
                if WORK_CHOICES
                    .iter()
                    .any(|(one, many)| key == one || key == many)
                    || matches!(
                        key.as_str(),
                        "qualificationMarksBps" | "qualificationCourseStatus"
                    )
                    || (key == "travelRadiusKm" && replaces_locations)
                {
                    continue;
                }
                details.entry(key.as_str()).or_insert_with(|| value.clone());
            }
        }
        let has_marks_update = fields
            .get("seekerDetails")
            .and_then(Value::as_object)
            .is_some_and(|details| {
                details.contains_key("qualificationMarksBps")
                    || details.contains_key("qualificationCourseStatus")
            });
        if !has_marks_update {
            for key in ["qualificationMarksBps", "qualificationCourseStatus"] {
                if same_qualification {
                    details.insert(key.to_owned(), preserved["seekerDetails"][key].clone());
                } else {
                    details.remove(key);
                }
            }
        }
    }
    super::validate_merged_catalogue(state, &merged, &preserved).await?;
    let driving_preferences = super::driving_preferences(driving_enabled, &merged)?;
    let input = if fields.contains_key("seekerDetails") {
        Preference::parse(&merged, work_mode_applicable)?
    } else {
        Preference::parse_saved(&merged, work_mode_applicable)?
    };
    input.validate_account(&mut tx, uid).await?;
    validate_locations(&mut tx, &input, preserved.get("seekerDetails")).await?;
    validate_resume(&mut tx, uid, &input).await?;
    let clash: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT 1 FROM job_preferences WHERE "userId"=$1 AND "isActive"=true AND id<>$2 AND LOWER("jobType")=LOWER($3))"#,
    )
    .bind(uid)
    .bind(pid)
    .bind(&input.job_type)
    .fetch_one(&mut *tx)
    .await?;
    if clash {
        return Err(AppError::Conflict(
            "You already have a profile for this job type".into(),
        ));
    }
    sqlx::query(r#"UPDATE job_preferences SET "jobType"=$1, skills = $2, "preferredLocation" = $3, "expectedSalary" = $4,
        "salaryNegotiable" = $5, "employmentType" = $6::job_preferences_employmenttype_enum,
        "experienceYears" = $7, "noticePeriod" = $8::job_preferences_noticeperiod_enum,
        "expectedSalaryPeriod" = $9, "sectorId"=$10, "positionId"=$11, "specializationIds"=$12,
        "skillIds"=$13, "qualificationId"=$14, "locationId"=$15::text, "addressText"=$16, "languageIds"=$17,
        "locationMatchStatus"=CASE WHEN $15::text IS NULL THEN 'UNRESOLVED' ELSE 'MAPPED' END,
        "seekerDetails"=$19, "drivingPreferences"=$20, "updatedAt" = NOW() WHERE id = $18"#)
        .bind(&input.job_type).bind(input.skills.join(",")).bind(&input.preferred_location).bind(input.salary())
        .bind(input.salary_negotiable).bind(&input.employment_type).bind(input.experience_years)
        .bind(&input.notice_period).bind(input.expected_salary_period.as_deref().unwrap_or("MONTHLY"))
        .bind(&input.sector_id).bind(&input.position_id).bind(input.specialization_ids.join(","))
        .bind(input.skill_ids.join(",")).bind(&input.qualification_id).bind(&input.location_id)
        .bind(&input.address_text).bind(input.language_ids.join(",")).bind(pid)
        .bind(input.seeker_details.as_ref().map(sqlx::types::Json))
        .bind(driving_preferences).execute(&mut *tx).await?;
    let primary: Option<Uuid> = sqlx::query_scalar(
        r#"SELECT id FROM job_preferences WHERE "userId"=$1 AND "isActive" ORDER BY "createdAt", id LIMIT 1"#,
    ).bind(uid).fetch_optional(&mut *tx).await?;
    if primary == Some(pid) {
        sync_primary_profile(&mut tx, uid, &input).await?;
    }
    let row = sqlx::query(&format!(
        "SELECT {JOB_PREFERENCE_COLS} FROM job_preferences WHERE id = $1"
    ))
    .bind(pid)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    let _ = crate::cache::invalidate_user_scope(&state.redis, user_id).await;
    Ok(super::pref_json(&row))
}

pub(super) async fn delete(state: &AppState, user_id: &str, id: &str) -> AppResult<()> {
    let uid = Uuid::parse_str(user_id)?;
    let pid = Uuid::parse_str(id)?;
    let mut tx = state.db.begin().await?;
    sqlx::query("SELECT id FROM users WHERE id=$1 FOR UPDATE")
        .bind(uid)
        .fetch_one(&mut *tx)
        .await?;
    let primary: Option<Uuid> = sqlx::query_scalar(
        r#"SELECT id FROM job_preferences WHERE "userId"=$1 AND "isActive" ORDER BY "createdAt",id LIMIT 1"#,
    ).bind(uid).fetch_optional(&mut *tx).await?;
    let projected: bool = sqlx::query_scalar(r#"UPDATE job_preferences SET "isActive" = false, "updatedAt" = NOW()
        WHERE id = $1 AND "userId" = $2 AND "isActive" = true AND "createdAt" <= timezone('UTC', NOW()) - INTERVAL '7 days'
        RETURNING "seekerDetails" IS NOT NULL"#)
        .bind(pid).bind(uid).fetch_optional(&mut *tx).await?
        .ok_or_else(|| AppError::BadRequest(
            "Only your active profiles older than seven days can be deleted".into(),
        ))?;
    if primary == Some(pid) {
        let next = sqlx::query(&format!(
            r#"SELECT {JOB_PREFERENCE_COLS} FROM job_preferences
               WHERE "userId"=$1 AND "isActive" ORDER BY "createdAt",id LIMIT 1"#
        ))
        .bind(uid)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some(row) = next.filter(|row| row.get::<Option<Value>, _>("seekerDetails").is_some())
        {
            let mut fields = super::pref_json(&row);
            fields["expectedSalary"] = json!(row
                .get::<Decimal, _>("expectedSalary")
                .to_string()
                .parse::<f64>()
                .unwrap_or_default());
            // Project an already saved profile, without enforcing today's form
            // requirements. A policy change on this role must not block deletion
            // of a different profile. pref_json already filtered hidden modes.
            let input: Preference = serde_json::from_value(fields)
                .map_err(|_| AppError::BadRequest("Invalid saved profile fields".into()))?;
            sync_primary_profile(&mut tx, uid, &input).await?;
        } else if projected {
            // A legacy successor has no preference of its own. The deleted
            // profile's projection must not become its account fallback.
            sqlx::query(r#"UPDATE talent_profiles SET "preferredWorkMode"=NULL, "updatedAt"=NOW() WHERE "userId"=$1"#)
                .bind(uid).execute(&mut *tx).await?;
        }
    }
    tx.commit().await?;
    let _ = crate::cache::invalidate_user_scope(&state.redis, user_id).await;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn profile() -> Value {
        json!({
            "jobType":"Cook", "sectorId":"food", "positionId":"cook", "employmentType":"FT",
            "languageIds":["en"], "expectedSalary":18000,
            "seekerDetails":{"profileName":"Cook", "locations":[{"id":"1","label":"Kochi"}],
                "workMode":"REMOTE", "workSchedule":"NIGHT"}
        })
    }

    #[test]
    fn internship_course_status_round_trips_across_qualifications() {
        let mut body = profile();
        body["employmentType"] = json!("INTERN");
        body["seekerDetails"]["internshipPay"] = json!("PAID");
        for (qualification, account_matching) in [
            ("diploma", true),
            ("iti", true),
            ("below-class-10", true),
            ("degree", false),
        ] {
            body["qualificationId"] = json!(qualification);
            body["seekerDetails"]["accountMatching"] = json!(account_matching);
            body["seekerDetails"]["qualificationMarksBps"] =
                json!((qualification != "below-class-10").then_some(7200));
            for status in ["PURSUING", "FINAL_YEAR", "COMPLETED"] {
                body["seekerDetails"]["qualificationCourseStatus"] = json!(status);
                let created = Preference::parse(&body, true).unwrap();
                body["seekerDetails"] = json!(created.seeker_details);
                let edited = Preference::parse_saved(&body, true).unwrap();
                let saved = edited.seeker_details.unwrap().qualification_course_status;
                assert_eq!(saved.as_deref(), Some(status));
            }
            for invalid in [Value::Null, json!("UNKNOWN")] {
                body["seekerDetails"]["qualificationCourseStatus"] = invalid;
                assert!(Preference::parse(&body, true).is_err());
            }
        }
    }

    #[test]
    fn final_year_is_only_for_internships() {
        let mut body = profile();
        body["qualificationId"] = json!("diploma");
        body["seekerDetails"]["qualificationMarksBps"] = json!(7200);
        body["seekerDetails"]["qualificationCourseStatus"] = json!("FINAL_YEAR");
        for account_matching in [true, false] {
            body["seekerDetails"]["accountMatching"] = json!(account_matching);
            assert!(Preference::parse(&body, true).is_err());
        }
    }

    #[test]
    fn older_edits_preserve_lists_unless_a_choice_changes() {
        let saved = json!({"workMode":"HYBRID","workModes":["HYBRID","REMOTE"],
            "workSchedule":"SHIFT","workSchedules":["SHIFT","NIGHT"]});
        for mut edit in [
            json!({"bio":"Update"}),
            json!({"bio":"Update","workMode":"HYBRID","workSchedule":"SHIFT"}),
        ] {
            preserve_work_choices(edit.as_object_mut().unwrap(), &saved);
            for key in ["workModes", "workSchedules"] {
                assert_eq!(edit[key], saved[key]);
            }
        }
        let mut changed = json!({"workMode":"ONSITE","workSchedule":"DAY"});
        preserve_work_choices(changed.as_object_mut().unwrap(), &saved);
        expand_work_choices(&mut changed, true);
        assert_eq!(changed["workModes"], json!(["ONSITE"]));
        assert_eq!(changed["workSchedules"], json!(["DAY"]));
        let mut explicit = json!({"workModes":["REMOTE"], "workSchedules":["DAY","NIGHT"]});
        let expected = explicit.clone();
        preserve_work_choices(explicit.as_object_mut().unwrap(), &saved);
        assert_eq!(explicit, expected);
    }

    #[test]
    fn work_choices_support_legacy_profiles_and_mirror_first_selection() {
        let mut body = profile();
        let parse = |body: &Value| json!(Preference::parse(body, true).unwrap().seeker_details);
        let old = parse(&body);
        assert_eq!(old["workModes"], json!(["REMOTE"]));
        assert_eq!(old["workSchedules"], json!(["NIGHT"]));

        body["seekerDetails"]["workModes"] = json!(["HYBRID", "REMOTE"]);
        body["seekerDetails"]["workSchedules"] = json!(["DAY", "NIGHT"]);
        let edited = parse(&body);
        assert_eq!(edited["workModes"], json!(["HYBRID", "REMOTE"]));
        assert_eq!(edited["workMode"], "HYBRID");
        assert_eq!(edited["workSchedules"], json!(["DAY", "NIGHT"]));
        assert_eq!(edited["workSchedule"], "DAY");

        body["seekerDetails"]["workSchedules"] = json!([]);
        assert!(Preference::parse(&body, true).is_err());
        let legacy = Preference::parse_saved(&body, true)
            .unwrap()
            .seeker_details
            .unwrap();
        assert!(legacy.work_schedules.is_empty());
        assert!(legacy.work_schedule.is_none());
    }

    #[test]
    fn saved_work_preferences_override_stale_scalar_and_support_legacy_spelling() {
        let mut old = json!({"workMode":"  hybrid "});
        expand_work_choices(&mut old, true);
        assert_eq!(old["workModes"], json!(["HYBRID"]));
        assert_eq!(old["workMode"], "HYBRID");

        let mut row = json!({"workMode":"ONSITE","workModes":["REMOTE","HYBRID"]});
        expand_work_choices(&mut row, true);
        assert_eq!(row["workMode"], "REMOTE");
        assert_eq!(row["workModes"], json!(["REMOTE", "HYBRID"]));
        row["workModes"] = json!([]);
        expand_work_choices(&mut row, true);
        assert!(row["workMode"].is_null());
        assert_eq!(row["workModes"], json!([]));
    }

    #[test]
    fn work_choices_reject_empty_modes_and_invalid_or_duplicate_codes() {
        for (key, choices) in [
            ("workModes", json!([])),
            ("workModes", json!(["REMOTE", "OFFICE"])),
            ("workModes", json!(["HYBRID", "HYBRID"])),
            ("workSchedules", json!(["DAY", "UNKNOWN"])),
            ("workSchedules", json!(["DAY", "SHIFT", "DAY"])),
            ("workSchedules", json!("DAY")),
        ] {
            let mut body = profile();
            body["seekerDetails"][key] = choices;
            assert!(Preference::parse(&body, true).is_err(), "{body}");
        }
    }

    #[test]
    fn hidden_mode_ignores_stale_choices_but_requires_a_location_and_valid_schedule() {
        let mut body = profile();
        for value in [json!(["REMOTE"]), json!([]), Value::Null] {
            body["seekerDetails"]["workModes"] = value;
            let details = json!(Preference::parse(&body, false).unwrap().seeker_details);
            assert_eq!(details["workModes"], json!([]));
            assert!(details["workMode"].is_null());
            assert_eq!(details["workSchedules"], json!(["NIGHT"]));
        }
        body["seekerDetails"]["workSchedules"] = json!([]);
        assert!(Preference::parse(&body, false).is_err());
        let mut remote = profile();
        remote["seekerDetails"]["locations"] = json!([]);
        assert!(Preference::parse(&remote, false).is_err());
        assert!(Preference::parse(&remote, true).is_ok());
    }

    #[test]
    fn employment_codes_and_criteria_are_validated() {
        assert_eq!(
            employment_type(Some("FULL_TIME")).unwrap().as_deref(),
            Some("FT")
        );
        assert_eq!(
            employment_type(Some("Internship")).unwrap().as_deref(),
            Some("INTERN")
        );
        assert!(Preference::parse(&json!({"jobType":"Cook", "expectedSalary":-1}), true).is_err());
        assert!(
            Preference::parse(&json!({"jobType":"Cook", "noticePeriod":"TOMORROW"}), true).is_err()
        );
        assert!(Preference::parse(&json!({"jobType":" ", "expectedSalary":500}), true).is_err());
        assert!(Preference::parse(
            &json!({"jobType":"Cook", "skills":["Kerala cuisine"], "expectedSalary":18000}),
            true
        )
        .is_ok());
    }
}

#[cfg(test)]
mod location_tests {
    use super::*;

    #[test]
    fn remote_and_travel_boundaries() {
        let mut details: SeekerDetails = serde_json::from_value(json!({
            "profileName": "Driver", "workModes": ["REMOTE"], "locations": []
        }))
        .unwrap();
        assert!(details.validate("IMMEDIATE", true).is_ok());
        for mode in ["HYBRID", "ONSITE"] {
            details.work_modes = vec![mode.to_owned()];
            assert!(details.validate("IMMEDIATE", true).is_err());
            details.work_modes.insert(0, "REMOTE".into());
            assert!(details.validate("IMMEDIATE", true).is_err());
        }
        details.locations.push(RankedLocation {
            id: "1".into(),
            label: "Kochi".into(),
        });
        for km in [0, 1, 100, 101] {
            details.travel_radius_km = Some(km);
            assert_eq!(
                details.validate("IMMEDIATE", true).is_ok(),
                (1..=100).contains(&km)
            );
        }
    }
}
