use serde::{Deserialize, Deserializer};
use serde_json::Value;
use sqlx::{postgres::PgArguments, query::QueryScalar, PgPool, Postgres};
use uuid::Uuid;

use crate::common::locations::validate_location;
use crate::error::{AppError, AppResult};

// URL parameters use comma-separated IDs. JSON assignment requests send an array.
fn categories<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Vec<String>, D::Error> {
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum Selection {
        Csv(String),
        List(Vec<String>),
    }

    Ok(match Selection::deserialize(deserializer)? {
        Selection::Csv(raw) => raw.split(',').map(str::to_owned).collect(),
        Selection::List(ids) => ids,
    })
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Filters {
    state_id: Option<String>,
    district_id: Option<String>,
    location_id: Option<String>,
    business_type: Option<String>,
    #[serde(default, deserialize_with = "categories")]
    category_ids: Vec<String>,
    #[serde(default)]
    q: String,
    status: Option<String>,
    team_id: Option<String>,
}

impl Filters {
    pub(super) fn scoped(&self) -> bool {
        self.state_id.is_some() || self.business_type.is_some() || !self.category_ids.is_empty()
    }

    pub(super) async fn query<'a>(
        &'a self,
        db: &PgPool,
        sql: &'static str,
        staff: Option<Uuid>,
    ) -> AppResult<QueryScalar<'a, Postgres, Value, PgArguments>> {
        if self
            .business_type
            .as_deref()
            .is_some_and(|kind| !super::BUSINESS_TYPES.iter().any(|(id, _)| *id == kind))
        {
            return Err(AppError::BadRequest("Invalid business type".into()));
        }
        if !matches!(
            self.status.as_deref(),
            None | Some("PENDING" | "VERIFIED" | "NEEDS_CHANGES" | "REJECTED")
        ) {
            return Err(AppError::BadRequest("Invalid verification status".into()));
        }
        if self.q.chars().count() > 150 || self.category_ids.iter().any(|id| id.trim().is_empty()) {
            return Err(AppError::BadRequest(
                "Invalid search or category selection".into(),
            ));
        }
        let (team, unassigned) = match self.team_id.as_deref() {
            None => (None, false),
            Some("unassigned") => (None, true),
            Some(id) => (Some(Uuid::parse_str(id)?), false),
        };
        validate_location(
            db,
            self.state_id.as_deref(),
            self.district_id.as_deref(),
            self.location_id.as_deref(),
        )
        .await?;
        Ok(sqlx::query_scalar(sql)
            .bind(&self.state_id)
            .bind(&self.district_id)
            .bind(&self.location_id)
            .bind(&self.category_ids)
            .bind(self.q.trim())
            .bind(staff)
            .bind(team)
            .bind(unassigned)
            .bind(&self.status)
            .bind(&self.business_type))
    }
}
