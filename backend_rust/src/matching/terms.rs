use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::error::{AppError, AppResult};

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct HiringTerms {
    pub internship_pay: Option<String>,
    pub work_schedule: Option<String>,
    pub genders: Vec<String>,
    pub minimum_age: Option<i32>,
    pub maximum_age: Option<i32>,
    pub accommodation: bool,
    pub food: bool,
}

pub(super) fn valid_schedule(schedule: &str) -> bool {
    matches!(schedule, "DAY" | "SHIFT" | "NIGHT")
}

impl HiringTerms {
    pub fn parse(value: &Value, employment: Option<&str>) -> AppResult<Option<Self>> {
        if value.is_null() {
            return Ok(None);
        }
        let terms: Self = serde_json::from_value(value.clone())
            .map_err(|_| AppError::BadRequest("Invalid hiring preferences".into()))?;
        let valid_age = matches!(
            (terms.minimum_age, terms.maximum_age),
            (Some(min), Some(max)) if (18..=65).contains(&min) && (min..=65).contains(&max)
        );
        if !terms.work_schedule.as_deref().is_some_and(valid_schedule)
            || !valid_age
            || terms.genders.is_empty()
            || terms.genders.len() > 4
            || terms.genders.iter().any(|gender| {
                !matches!(gender.as_str(), "MALE" | "FEMALE" | "TRANSGENDER" | "OTHER")
            })
        {
            return Err(AppError::BadRequest(
                "Choose a schedule, a valid age range and at least one gender".into(),
            ));
        }
        let valid_pay = match employment {
            Some("INTERN") => matches!(terms.internship_pay.as_deref(), Some("PAID" | "UNPAID")),
            _ => terms.internship_pay.is_none(),
        };
        if !valid_pay {
            return Err(AppError::BadRequest(
                "Choose paid or unpaid for an internship".into(),
            ));
        }
        Ok(Some(terms))
    }

    pub fn unpaid(&self) -> bool {
        self.internship_pay.as_deref() == Some("UNPAID")
    }
}
