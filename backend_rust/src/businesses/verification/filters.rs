use serde::{Deserialize, Deserializer};
use serde_json::Value;
use sqlx::{postgres::PgArguments, query::QueryScalar, PgPool, Postgres};
use uuid::Uuid;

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
    #[serde(default, deserialize_with = "categories")]
    category_ids: Vec<String>,
    #[serde(default)]
    q: String,
    status: Option<String>,
    team_id: Option<String>,
}

impl Filters {
    pub(super) fn scoped(&self) -> bool {
        self.state_id.is_some() || !self.category_ids.is_empty()
    }

    pub(super) async fn query<'a>(
        &'a self,
        db: &PgPool,
        sql: &'static str,
        staff: Option<Uuid>,
    ) -> AppResult<QueryScalar<'a, Postgres, Value, PgArguments>> {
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
            .bind(&self.status))
    }
}

pub(super) fn pagination(page: Option<i64>, limit: i64) -> AppResult<(i64, i64, i64)> {
    let page = page.unwrap_or(1);
    if !(1..=100).contains(&limit) || !(1..=i32::MAX as i64).contains(&page) {
        return Err(AppError::BadRequest("Invalid page or page size".into()));
    }
    Ok((page, limit, (page - 1) * limit))
}

pub(super) async fn validate_location(
    db: &PgPool,
    state: Option<&str>,
    district: Option<&str>,
    location: Option<&str>,
) -> AppResult<()> {
    if state.is_none() && district.is_none() && location.is_none() {
        return Ok(());
    }
    let valid = sqlx::query_scalar::<_, bool>(
        r#"SELECT EXISTS (
             SELECT FROM hiring_locations s
             WHERE s.id = $1 AND s.kind = 'STATE' AND s."isActive"
               AND ($2::text IS NULL OR EXISTS (
                    SELECT FROM hiring_locations d WHERE d.id = $2
                      AND d.kind = 'DISTRICT' AND d."stateId" = s.id AND d."isActive"))
               AND ($3::text IS NULL OR EXISTS (
                    SELECT FROM hiring_locations p WHERE p.id = $3
                      AND p.kind = 'PLACE' AND p."stateId" = s.id AND p."districtId" = $2 AND p."isActive"))
           )"#,
    )
    .bind(state)
    .bind(district)
    .bind(location)
    .fetch_one(db)
    .await?;
    if !valid {
        return Err(AppError::BadRequest(
            "Select a valid state, district and location hierarchy".into(),
        ));
    }
    Ok(())
}
