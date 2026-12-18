use crate::error::{AppError, AppResult};
use serde::{Deserialize, Serialize};
use sqlx::PgPool;

// Only identifiers and switches are stored. Labels and step semantics are
// authoritative here, independent of submitted labels and display order.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Config {
    pub enabled: bool,
    pub inactivity_minutes: i32,
    pub retention_days: i32,
    pub modules: Vec<Module>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Module {
    pub key: String,
    pub label: String,
    pub enabled: bool,
    pub events: Vec<Event>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Event {
    pub key: String,
    pub label: String,
    pub enabled: bool,
    #[serde(skip)]
    pub kind: Kind,
}

#[derive(Clone, Copy, Default, PartialEq)]
pub(super) enum Kind {
    #[default]
    Touch,
    Milestone,
    Complete,
    Failure,
}

fn module(key: &str, label: &str, events: &[(&str, &str, Kind)]) -> Module {
    Module {
        key: key.into(),
        label: label.into(),
        enabled: true,
        events: events
            .iter()
            .map(|&(key, label, kind)| Event {
                key: key.into(),
                label: label.into(),
                kind,
                enabled: true,
            })
            .collect(),
    }
}

impl Default for Config {
    fn default() -> Self {
        use Kind::*;
        Self {
            enabled: true,
            inactivity_minutes: 30,
            retention_days: 90,
            modules: vec![
                module(
                    "business",
                    "List My Business",
                    &[
                        ("entered", "List My Business clicked", Touch),
                        ("category_selected", "Business category selected", Milestone),
                        ("details_viewed", "Business Details page viewed", Touch),
                        ("details_started", "Business Details form started", Touch),
                        ("details_submitted", "Business Details submitted", Milestone),
                        (
                            "verification_clicked",
                            "Continue to Verification clicked",
                            Touch,
                        ),
                        ("verification_viewed", "Verification page viewed", Touch),
                        ("upload_started", "Document upload started", Touch),
                        ("documents_uploaded", "Documents uploaded", Milestone),
                        ("verification_submitted", "Verification submitted", Complete),
                    ],
                ),
                module(
                    "instant_help",
                    "Instant Help",
                    &[
                        ("entered", "Instant Help clicked", Touch),
                        ("registration_started", "Registration started", Touch),
                        ("skills_viewed", "Skill Selection page viewed", Touch),
                        ("skill_selected", "Skill selected", Milestone),
                        ("skills_completed", "Skill selection completed", Complete),
                    ],
                ),
                module(
                    "earn_hourly",
                    "Earn Hourly",
                    &[
                        ("entered", "Earn Hourly clicked", Touch),
                        (
                            "registration_viewed",
                            "Skill Registration page viewed",
                            Touch,
                        ),
                        ("add_skill_clicked", "Add Skill clicked", Touch),
                        ("skill_added", "Skill successfully added", Milestone),
                        ("details_started", "Additional details form started", Touch),
                        ("registration_submitted", "Registration submitted", Complete),
                    ],
                ),
                module(
                    "hire_service",
                    "Hire Service",
                    &[
                        ("entered", "Hire Service clicked", Touch),
                        (
                            "section_viewed",
                            "Hiring Section Selection page viewed",
                            Touch,
                        ),
                        ("section_selected", "Hiring section selected", Milestone),
                        ("position_viewed", "Position Selection page viewed", Touch),
                        ("position_selected", "Position selected", Milestone),
                        (
                            "qualification_viewed",
                            "Qualification Details page viewed",
                            Touch,
                        ),
                        (
                            "qualification_started",
                            "Qualification details started",
                            Touch,
                        ),
                        (
                            "qualification_submitted",
                            "Qualification details submitted",
                            Milestone,
                        ),
                        (
                            "salary_location_viewed",
                            "Salary and Location page viewed",
                            Touch,
                        ),
                        ("salary_entered", "Salary details entered", Milestone),
                        ("location_entered", "Location entered", Milestone),
                        ("request_submitted", "Hiring request submitted", Milestone),
                        ("search_started", "Candidate search initiated", Touch),
                        ("search_completed", "Candidate search completed", Complete),
                        ("search_failed", "Candidate search failed", Failure),
                    ],
                ),
                module(
                    "find_job",
                    "Find a Job",
                    &[
                        ("entered", "Find a Job clicked", Touch),
                        ("sector_viewed", "Sector and Job Type page viewed", Touch),
                        ("sector_selected", "Sector selected", Milestone),
                        ("job_type_selected", "Job type selected", Milestone),
                        ("position_viewed", "Position Selection page viewed", Touch),
                        ("position_selected", "Position selected", Milestone),
                        ("qualification_viewed", "Qualification page viewed", Touch),
                        (
                            "qualification_entered",
                            "Qualification details entered",
                            Milestone,
                        ),
                        ("location_viewed", "Location page viewed", Touch),
                        ("location_selected", "Location selected", Milestone),
                        ("review_viewed", "Review page viewed", Touch),
                        ("save_clicked", "Profile Save clicked", Touch),
                        ("profile_saved", "Job profile successfully saved", Complete),
                        ("profile_failed", "Job profile creation failed", Failure),
                    ],
                ),
            ],
        }
    }
}

impl Config {
    // A stale or malformed client cannot hide modules, add arbitrary fields
    // or silently undo newly introduced event settings.
    pub fn disabled_keys(&self) -> AppResult<Vec<String>> {
        if !(1..=10080).contains(&self.inactivity_minutes)
            || !(1..=365).contains(&self.retention_days)
            || self.retention_days * 1440 <= self.inactivity_minutes
        {
            return Err(AppError::BadRequest("Choose a retention period longer than the inactivity threshold and within the allowed range".into()));
        }
        let invalid = || {
            AppError::BadRequest(
                "Tracking events changed. Reload the settings and try again".into(),
            )
        };
        let defaults = Self::default();
        if self.modules.len() != defaults.modules.len() {
            return Err(invalid());
        }
        let mut disabled = vec![];
        for m in defaults.modules {
            let submitted = self
                .modules
                .iter()
                .find(|item| item.key == m.key)
                .ok_or_else(invalid)?;
            if submitted.events.len() != m.events.len() {
                return Err(invalid());
            }
            if !submitted.enabled {
                disabled.push(m.key.clone());
            }
            for e in m.events {
                if !submitted
                    .events
                    .iter()
                    .find(|item| item.key == e.key)
                    .ok_or_else(invalid)?
                    .enabled
                {
                    disabled.push(format!("{}.{}", m.key, e.key));
                }
            }
        }
        Ok(disabled)
    }
}

pub(super) fn kind(module: &str, event: &str) -> Option<Kind> {
    static CATALOG: std::sync::OnceLock<Config> = std::sync::OnceLock::new();
    CATALOG
        .get_or_init(Config::default)
        .modules
        .iter()
        .find(|m| m.key == module)?
        .events
        .iter()
        .find(|e| e.key == event)
        .map(|e| e.kind)
}

pub(super) async fn read_config(db: &PgPool) -> AppResult<Config> {
    let (enabled,inactivity_minutes,retention_days,disabled): (bool,i32,i32,Vec<String>) =
        sqlx::query_as("SELECT enabled,inactivity_minutes,retention_days,disabled FROM journey_settings WHERE singleton")
        .fetch_one(db).await?;
    let mut config = Config {
        enabled,
        inactivity_minutes,
        retention_days,
        ..Config::default()
    };
    for module in &mut config.modules {
        module.enabled = !disabled.contains(&module.key);
        for event in &mut module.events {
            event.enabled = !disabled.contains(&format!("{}.{}", module.key, event.key));
        }
    }
    Ok(config)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn catalog_is_complete_and_round_trips() {
        let mut config = Config::default();
        assert_eq!(
            config
                .modules
                .iter()
                .map(|m| m.events.len())
                .collect::<Vec<_>>(),
            [10, 5, 6, 15, 14]
        );
        for m in &config.modules {
            assert_eq!(
                m.events.iter().filter(|e| e.kind == Kind::Complete).count(),
                1
            );
            assert_eq!(m.events[0].key, "entered");
        }
        config.modules[0].events[1].enabled = false;
        config.modules[1].enabled = false;
        let parsed: Config = serde_json::from_value(serde_json::to_value(config).unwrap()).unwrap();
        assert_eq!(
            parsed.disabled_keys().unwrap(),
            ["business.category_selected", "instant_help"]
        );
    }

    #[test]
    fn rejects_partial_duplicate_or_invalid_config() {
        let mut c = Config::default();
        c.inactivity_minutes = 0;
        assert!(c.disabled_keys().is_err());
        c.inactivity_minutes = 1440;
        c.retention_days = 1;
        assert!(c.disabled_keys().is_err());
        c.retention_days = 90;
        c.modules[0].events[1].key = "entered".into();
        assert!(c.disabled_keys().is_err());
        c.modules.remove(2);
        assert!(c.disabled_keys().is_err());
    }
}
