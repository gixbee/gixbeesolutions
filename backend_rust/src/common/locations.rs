//! Active hiring master hierarchy shared by administrator directories.
use serde::Deserialize;
use serde_json::Value;
use sqlx::PgPool;

use super::pagination::checked_pagination;
use crate::error::{AppError, AppResult};

pub(crate) async fn validate_location(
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

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(crate) struct LocationQuery {
    pub state_id: Option<String>,
    district_id: Option<String>,
    #[serde(default)]
    q: String,
    page: Option<i64>,
    limit: Option<i64>,
}

pub(crate) async fn location_page(db: &PgPool, query: LocationQuery) -> AppResult<Value> {
    let default_limit = if query.state_id.is_none() { 100 } else { 50 };
    let (_, limit, offset) = checked_pagination(query.page, query.limit.unwrap_or(default_limit))?;
    let search = query.q.trim();
    if search.chars().count() > 100 {
        return Err(AppError::BadRequest("Location search is too long".into()));
    }
    validate_location(
        db,
        query.state_id.as_deref(),
        query.district_id.as_deref(),
        None,
    )
    .await?;
    let data = sqlx::query_scalar::<_, Value>(
        r#"WITH matches AS (
            SELECT id, name FROM hiring_locations l
            WHERE l."isActive" AND (($1::text IS NULL AND l.kind = 'STATE') OR (l."stateId" = $1 AND
              (($2::text IS NULL AND l.kind = 'DISTRICT')
                OR (l.kind = 'PLACE' AND l."districtId" = $2))))
              AND ($3 = '' OR strpos(lower(name), lower($3)) > 0
                   OR EXISTS (SELECT FROM hiring_location_aliases a
                              WHERE a."locationId" = l.id AND strpos(lower(a.alias), lower($3)) > 0))
        ), page AS (
            SELECT * FROM matches ORDER BY lower(name), id LIMIT $4 OFFSET $5
        )
        SELECT jsonb_build_object('total', (SELECT count(*) FROM matches),
            'items', coalesce(jsonb_agg(p ORDER BY lower(name), id), '[]'::jsonb)) FROM page p"#,
    )
    .bind(query.state_id)
    .bind(query.district_id)
    .bind(search)
    .bind(limit)
    .bind(offset)
    .fetch_one(db)
    .await?;
    Ok(data)
}
