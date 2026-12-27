use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::error::{AppError, AppResult};

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(default, rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct HiringTerms {
    pub internship_pay: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub joining_date: Option<String>,
    pub work_schedule: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub work_schedules: Vec<String>,
    pub genders: Vec<String>,
    pub minimum_age: Option<i32>,
    pub maximum_age: Option<i32>,
    pub accommodation: bool,
    pub food: bool,
}

pub(super) const SCHEDULES: [&str; 3] = ["DAY", "SHIFT", "NIGHT"];
pub(super) const MODES: [&str; 3] = ["ONSITE", "HYBRID", "REMOTE"];

pub(crate) fn valid_schedule(schedule: &str) -> bool {
    SCHEDULES.contains(&schedule)
}

// A missing field is valid for legacy jobs. An explicit list must contain
// distinct supported codes, and takes precedence over the older scalar.
pub(crate) fn work_schedules(value: &Value) -> AppResult<Vec<String>> {
    work_choices(
        value,
        "workSchedules",
        "workSchedule",
        &SCHEDULES,
        "schedules",
    )
}

pub(crate) fn work_modes(value: &Value, applicable: bool) -> AppResult<Vec<String>> {
    if !applicable {
        return Ok(Vec::new());
    }
    work_choices(value, "workModes", "workMode", &MODES, "arrangements")
}

// Keep the legacy on-site default only for positions that use arrangements.
pub(crate) fn request_modes(value: &Value, applicable: bool) -> AppResult<Vec<String>> {
    let mut modes = work_modes(value, applicable)?;
    if applicable && modes.is_empty() {
        modes.push("ONSITE".to_owned());
    }
    Ok(modes)
}

fn work_choices(
    value: &Value,
    multiple: &str,
    single: &str,
    supported: &[&str],
    label: &str,
) -> AppResult<Vec<String>> {
    let invalid = || AppError::BadRequest(format!("Choose one or more distinct work {label}"));
    let choices = match value.get(multiple) {
        Some(Value::Array(values)) if (1..=supported.len()).contains(&values.len()) => {
            values.as_slice()
        }
        Some(_) => return Err(invalid()),
        None => match value.get(single) {
            Some(value) if !value.is_null() => std::slice::from_ref(value),
            _ => return Ok(Vec::new()),
        },
    };
    let mut selected = Vec::with_capacity(choices.len());
    for choice in choices {
        let code = choice
            .as_str()
            .filter(|code| supported.contains(code))
            .ok_or_else(invalid)?;
        if selected.iter().any(|existing| existing == code) {
            return Err(invalid());
        }
        selected.push(code.to_owned());
    }
    Ok(selected)
}

pub(super) fn for_display(mut terms: Value) -> Value {
    if terms.get("workSchedules").is_none() && terms["workSchedule"].is_string() {
        terms["workSchedules"] = serde_json::json!([terms["workSchedule"]]);
    }
    terms
}

impl HiringTerms {
    pub fn parse(value: &Value, employment: Option<&str>) -> AppResult<Option<Self>> {
        if value.is_null() {
            return Ok(None);
        }
        let mut terms: Self = serde_json::from_value(value.clone())
            .map_err(|_| AppError::BadRequest("Invalid hiring preferences".into()))?;
        if let Some(date) = terms.joining_date.as_deref() {
            let valid_date = date.len() == 10
                && !date.starts_with("0000")
                && chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d")
                    .is_ok_and(|parsed| parsed.to_string() == date);
            if date != "IMMEDIATE" && !valid_date {
                return Err(AppError::BadRequest("Choose a valid joining date".into()));
            }
        }
        terms.work_schedules = work_schedules(value)?;
        terms.work_schedule = terms.work_schedules.first().cloned();
        let valid_age = matches!(
            (terms.minimum_age, terms.maximum_age),
            (Some(min), Some(max)) if (18..=65).contains(&min) && (min..=65).contains(&max)
        );
        if terms.work_schedules.is_empty()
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

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn joining_date_is_optional_and_preserves_only_immediate_or_calendar_dates() {
        let mut body =
            json!({"workSchedule":"DAY","minimumAge":18,"maximumAge":60,"genders":["OTHER"]});
        let parse = |body: &Value| json!(HiringTerms::parse(body, None).unwrap().unwrap());
        assert!(parse(&body).get("joiningDate").is_none());
        body["joiningDate"] = Value::Null;
        assert!(parse(&body).get("joiningDate").is_none());
        for valid in ["IMMEDIATE", "2032-02-29"] {
            body["joiningDate"] = json!(valid);
            assert_eq!(parse(&body)["joiningDate"], valid);
        }
        for invalid in [
            "",
            "NOW",
            "0000-01-01",
            "2031-02-29",
            "2032-2-9",
            "01/02/2032",
        ] {
            body["joiningDate"] = json!(invalid);
            assert!(HiringTerms::parse(&body, None).is_err());
        }
    }

    #[test]
    fn arrangements_use_legacy_scalar_or_onsite_default_and_reject_invalid_lists() {
        assert_eq!(request_modes(&json!({}), true).unwrap(), ["ONSITE"]);
        assert_eq!(
            work_modes(&json!({"workMode":"REMOTE"}), true).unwrap(),
            ["REMOTE"]
        );
        assert_eq!(
            work_modes(
                &json!({"workMode":"ONSITE","workModes":["HYBRID","REMOTE"]}),
                true
            )
            .unwrap(),
            ["HYBRID", "REMOTE"]
        );
        for invalid in [
            json!([]),
            json!(null),
            json!("REMOTE"),
            json!(["REMOTE", "REMOTE"]),
            json!(["OFFICE"]),
        ] {
            assert!(request_modes(&json!({"workModes":invalid}), true).is_err());
        }
    }

    #[test]
    fn inapplicable_modes_ignore_missing_and_stale_arrangements() {
        for payload in [
            json!({}),
            json!({"workModes":[]}),
            json!({"workMode":"REMOTE"}),
            json!({"workModes":["REMOTE","ONSITE"],"workMode":"UNKNOWN"}),
            json!({"workModes":"invalid"}),
        ] {
            assert!(request_modes(&payload, false).unwrap().is_empty());
        }
    }

    #[test]
    fn schedules_accept_legacy_scalar_and_mirror_first_choice() {
        assert!(work_schedules(&json!({})).unwrap().is_empty());
        let mut body =
            json!({"workSchedule":"DAY","minimumAge":18,"maximumAge":60,"genders":["OTHER"]});
        let parse = |body: &Value| HiringTerms::parse(body, None).unwrap().unwrap();
        assert_eq!(parse(&body).work_schedules, ["DAY"]);
        body["workSchedules"] = json!(["SHIFT", "NIGHT"]);
        let parsed = parse(&body);
        assert_eq!(parsed.work_schedule.as_deref(), Some("SHIFT"));
        assert_eq!(parsed.work_schedules, ["SHIFT", "NIGHT"]);
    }

    #[test]
    fn schedules_reject_invalid_or_repeated_selections() {
        for choices in [
            json!([]),
            json!(null),
            json!("DAY"),
            json!(["DAY", "DAY"]),
            json!(["NIGHT", "WEEKEND"]),
            json!([1]),
            json!(["DAY", "NIGHT", "SHIFT", "DAY"]),
        ] {
            assert!(
                work_schedules(&json!({"workSchedule":"DAY", "workSchedules":choices})).is_err()
            );
        }
        assert!(work_schedules(&json!({"workSchedule":"UNKNOWN"})).is_err());
    }
}
