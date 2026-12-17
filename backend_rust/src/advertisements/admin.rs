use super::{poster, poster_url};
use crate::{
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};
use axum::{
    extract::{Multipart, Path, State},
    Json,
};
use chrono::{Datelike, NaiveDate};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::PgConnection;
use std::collections::{BTreeMap, BTreeSet};
use uuid::Uuid;

const PAGE: &str = "advertisements";

pub(super) async fn locations(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    require_admin_page(&user, PAGE)?;
    let rows = sqlx::query_scalar(
        r#"
        SELECT jsonb_build_object('id', s.id, 'name', s.name, 'districts',
            coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name) ORDER BY d.name, d.id)
                     FILTER (WHERE d.id IS NOT NULL), '[]'::jsonb))
        FROM hiring_locations s
        LEFT JOIN hiring_locations d ON d."stateId" = s.id AND d.kind = 'DISTRICT' AND d."isActive"
        WHERE s.kind = 'STATE' AND s."isActive"
        GROUP BY s.id ORDER BY s.name, s.id
    "#,
    )
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows))
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    require_admin_page(&user, PAGE)?;
    let rows = sqlx::query_as::<_, (Uuid, Uuid, Value)>(include_str!("admin.sql"))
        .fetch_all(&state.db)
        .await?;
    Ok(Json(
        rows.into_iter()
            .map(|(id, revision, mut data)| {
                data["posterUrl"] = json!(poster_url(id, revision));
                data
            })
            .collect(),
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Target {
    state_id: String,
    district_ids: Vec<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Campaign {
    title: String,
    #[serde(default)]
    description: String,
    redirect_url: Option<String>,
    start_date: NaiveDate,
    end_date: NaiveDate,
    is_active: bool,
    priority: i32,
    all_states: bool,
    targets: Vec<Target>,
}

fn redirect(value: Option<&str>) -> AppResult<Option<String>> {
    let Some(raw) = value.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    let invalid =
        || AppError::BadRequest("Enter a valid HTTP or HTTPS link without credentials".into());
    if raw.len() > 2048 || raw.contains(['\\', '\0']) || raw.contains(char::is_whitespace) {
        return Err(invalid());
    }
    let url = reqwest::Url::parse(raw).map_err(|_| invalid())?;
    if !matches!(url.scheme(), "https" | "http")
        || !url.has_host()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.as_str().len() > 2048
        || !raw
            .to_ascii_lowercase()
            .starts_with(&format!("{}://", url.scheme()))
        || raw.contains(char::is_control)
    {
        return Err(invalid());
    }
    Ok(Some(url.to_string()))
}

impl Campaign {
    fn validate(&mut self) -> AppResult<()> {
        self.title = self.title.trim().to_owned();
        self.description = self.description.trim().to_owned();
        if self.title.is_empty()
            || self.title.chars().count() > 150
            || self.description.chars().count() > 1500
            || self.title.contains('\0')
            || self.description.contains('\0')
        {
            return Err(AppError::BadRequest(
                "Enter a title up to 150 characters and a description up to 1500 characters".into(),
            ));
        }
        if self.start_date.year() < 1
            || self.end_date.year() > 9999
            || self.start_date > self.end_date
        {
            return Err(AppError::BadRequest("Choose a valid date range".into()));
        }
        if !(0..=9999).contains(&self.priority) {
            return Err(AppError::BadRequest(
                "Priority must be between 0 and 9999".into(),
            ));
        }
        self.redirect_url = redirect(self.redirect_url.as_deref())?;
        if self.all_states != self.targets.is_empty() {
            return Err(AppError::BadRequest(
                "Choose all states or at least one specific state".into(),
            ));
        }
        Ok(())
    }
}

// Normalize duplicate entries before a single master-validated insert. An
// explicitly selected whole state subsumes any district rows for that state.
async fn save_targets(db: &mut PgConnection, id: Uuid, targets: &[Target]) -> AppResult<()> {
    if targets.is_empty() {
        return Ok(());
    }
    let mut grouped: BTreeMap<&str, BTreeSet<Option<&str>>> = BTreeMap::new();
    for target in targets {
        let districts = grouped.entry(&target.state_id).or_default();
        if target.district_ids.is_empty() {
            districts.insert(None);
        } else {
            districts.extend(target.district_ids.iter().map(|d| Some(d.as_str())));
        }
    }
    let mut states = Vec::new();
    let mut districts = Vec::new();
    for (state, selected) in grouped {
        for district in selected {
            states.push(state);
            districts.push(district);
            if district.is_none() {
                break;
            }
        }
    }
    let inserted = sqlx::query(r#"
        INSERT INTO advertisement_targets (ad_id, state_id, district_id)
        SELECT $1, s.id, t.district_id FROM unnest($2::varchar[], $3::varchar[]) t(state_id, district_id)
        JOIN hiring_locations s ON s.id=t.state_id AND s.kind='STATE' AND s."isActive"
        LEFT JOIN hiring_locations d ON d.id=t.district_id AND d.kind='DISTRICT'
             AND d."stateId"=s.id AND d."isActive"
        WHERE t.district_id IS NULL OR d.id IS NOT NULL
    "#).bind(id).bind(&states).bind(&districts).execute(db).await?;
    if inserted.rows_affected() != states.len() as u64 {
        return Err(AppError::BadRequest(
            "Choose active states and districts belonging to those states".into(),
        ));
    }
    Ok(())
}

pub(super) async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    form: Multipart,
) -> AppResult<Json<Value>> {
    save(&state, user, None, form).await
}

pub(super) async fn edit(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    form: Multipart,
) -> AppResult<Json<Value>> {
    save(&state, user, Some(id), form).await
}

async fn save(
    state: &AppState,
    user: AuthUser,
    id: Option<Uuid>,
    mut form: Multipart,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, PAGE)?;
    let invalid =
        || AppError::BadRequest("Check the advertisement details, dates and poster".into());
    let mut data: Option<Campaign> = None;
    let mut image = None;
    while let Some(field) = form.next_field().await.map_err(|_| invalid())? {
        match field.name() {
            Some("data") if data.is_none() => {
                let bytes = field.bytes().await.map_err(|_| invalid())?;
                if bytes.len() > 100 * 1024 {
                    return Err(invalid());
                }
                data = Some(serde_json::from_slice(&bytes).map_err(|_| invalid())?);
            }
            Some("file") if image.is_none() => {
                image = Some(field.bytes().await.map_err(|_| invalid())?);
            }
            _ => return Err(invalid()),
        }
    }
    let mut data = data.ok_or_else(invalid)?;
    data.validate()?;
    let mime = match &image {
        Some(bytes) => Some(poster::validate(bytes)?),
        None if id.is_some() => None,
        None => return Err(AppError::BadRequest("Choose a poster image".into())),
    };
    let mut tx = state.db.begin().await?;
    let sql = if id.is_some() {
        "UPDATE advertisements SET title=$1, description=$2, redirect_url=$3, start_date=$4,
         end_date=$5, is_active=$6, priority=$7, all_states=$8, poster=coalesce($9,poster),
         mime=coalesce($10,mime), revision=gen_random_uuid() WHERE id=$11 RETURNING id"
    } else {
        "INSERT INTO advertisements (title,description,redirect_url,start_date,end_date,is_active,
         priority,all_states,poster,mime,id) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING id"
    };
    let saved = sqlx::query_scalar::<_, Uuid>(sql)
        .bind(&data.title)
        .bind(&data.description)
        .bind(&data.redirect_url)
        .bind(data.start_date)
        .bind(data.end_date)
        .bind(data.is_active)
        .bind(data.priority)
        .bind(data.all_states)
        .bind(image.as_deref())
        .bind(mime)
        .bind(id.unwrap_or_else(Uuid::new_v4))
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(not_found)?;
    if id.is_some() {
        sqlx::query("DELETE FROM advertisement_targets WHERE ad_id=$1")
            .bind(saved)
            .execute(&mut *tx)
            .await?;
    }
    save_targets(&mut tx, saved, &data.targets).await?;
    tx.commit().await?;
    Ok(Json(json!({"id": saved})))
}

fn not_found() -> AppError {
    AppError::NotFound("Advertisement not found".into())
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Status {
    is_active: bool,
}

pub(super) async fn status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Json(data): Json<Status>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, PAGE)?;
    sqlx::query(
        "UPDATE advertisements SET is_active=$2,
        revision=CASE WHEN is_active=$2 THEN revision ELSE gen_random_uuid() END
        WHERE id=$1 RETURNING id",
    )
    .bind(id)
    .bind(data.is_active)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(not_found)?;
    Ok(Json(json!({"id": id})))
}

#[cfg(test)]
mod tests {
    use super::redirect;

    #[test]
    fn only_absolute_web_links_are_accepted() {
        assert_eq!(redirect(Some("  ")).unwrap(), None);
        assert_eq!(
            redirect(Some(" HTTPS://Example.COM/test?x=1 "))
                .unwrap()
                .as_deref(),
            Some("https://example.com/test?x=1")
        );
        for link in [
            "//example.com",
            "javascript:alert(1)",
            "tel:100",
            "https:example.com",
            "https://a:b@example.com",
            "https://example.com\nx",
            "file:///test",
        ] {
            assert!(redirect(Some(link)).is_err(), "{link}");
        }
    }
}
