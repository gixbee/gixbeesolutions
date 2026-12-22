//! The admin view includes disabled entries so they can be restored.
//! Public queries and the two mobile flows see only active paths.
use super::{
    commit_hiring_cache_tx, hiring_audit, json, load_hiring_snapshot, load_position_detail,
    load_position_search, text, AppError, AppResult, AppState, AuthUser, Json, PageQuery, Path,
    Query, State, Value,
};
use crate::middleware::auth::require_admin_page;
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

type Tx<'a> = Transaction<'a, Postgres>;

pub(super) fn page(q: &PageQuery) -> AppResult<(String, i64, i64)> {
    let term = q.q.as_deref().unwrap_or_default().trim();
    if term.chars().count() > 80 {
        return Err(AppError::BadRequest("Search query is too long".into()));
    }
    Ok((
        term.into(),
        q.limit.unwrap_or(30).clamp(1, 100),
        q.offset.unwrap_or_default().max(0),
    ))
}

pub(super) async fn admin_snapshot(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "master-entries")?;
    Ok(Json(load_hiring_snapshot(&state, true).await?))
}

pub(super) async fn admin_positions(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<PageQuery>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "master-entries")?;
    let (term, limit, offset) = page(&q)?;
    Ok(Json(
        load_position_search(
            &state,
            q.sector_id.as_deref().unwrap_or_default(),
            &term,
            limit,
            offset,
            true,
        )
        .await?,
    ))
}

pub(super) async fn admin_position(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "master-entries")?;
    Ok(Json(load_position_detail(&state, &id, true).await?))
}

pub(super) async fn admin_skills(
    State(state): State<AppState>,
    user: AuthUser,
    Query(q): Query<PageQuery>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "master-entries")?;
    let (term, limit, offset) = page(&q)?;
    let result: Value = sqlx::query_scalar(
        r#"
        WITH matches AS (
          SELECT id,label,"isActive" FROM hiring_skills
          WHERE $1='' OR label ILIKE '%'||$1||'%'
        ), page AS (
          SELECT * FROM matches ORDER BY label,id LIMIT $2 OFFSET $3
        )
        SELECT jsonb_build_object(
          'items',COALESCE((SELECT jsonb_agg(page ORDER BY label,id) FROM page),'[]'::jsonb),
          'total',(SELECT COUNT(*) FROM matches),'limit',$2::bigint,'offset',$3::bigint)
    "#,
    )
    .bind(term)
    .bind(limit)
    .bind(offset)
    .fetch_one(&state.db)
    .await?;
    Ok(Json(result))
}

// Serialize infrequent admin edits and imports, including duplicate checks
// across multiple sectors. Reads never take this lock.
pub(super) async fn lock_catalogue(tx: &mut Tx<'_>) -> AppResult<()> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtext('gixbee.hiring_catalogue'))")
        .execute(&mut **tx)
        .await?;
    Ok(())
}

async fn write(state: &AppState, user: &AuthUser) -> AppResult<Tx<'static>> {
    require_admin_page(user, "master-entries")?;
    let mut tx = state.db.begin().await?;
    lock_catalogue(&mut tx).await?;
    Ok(tx)
}

async fn save(
    tx: Tx<'_>,
    user: &AuthUser,
    kind: &'static str,
    id: String,
    action: &'static str,
    body: Value,
) -> AppResult<Json<Value>> {
    commit_hiring_cache_tx(
        tx,
        hiring_audit(user, "hiring_catalogue", kind, &id, action, body),
    )
    .await?;
    Ok(Json(json!({"id":id})))
}

fn new_id(body: &Value, kind: &str) -> AppResult<String> {
    // Older clients can supply a stable code. New entries need only a name.
    let id = text(body, "id");
    if id.is_empty() {
        return Ok(format!("{kind}-{}", Uuid::new_v4().simple()));
    }
    if id.len() > 100
        || !id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(AppError::BadRequest("Invalid catalogue code".into()));
    }
    Ok(id)
}

fn label(body: &Value) -> AppResult<String> {
    let value = text(body, "label")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if value.is_empty() || value.chars().count() > 120 {
        return Err(AppError::BadRequest(
            "Enter a name between 1 and 120 characters".into(),
        ));
    }
    Ok(value)
}

fn subtitle(body: &Value) -> AppResult<Option<&str>> {
    let value = body["subtitle"].as_str().map(str::trim);
    if value.is_some_and(|s| s.chars().count() > 500) {
        return Err(AppError::BadRequest(
            "Use a subtitle of 500 characters or fewer".into(),
        ));
    }
    Ok(value)
}

fn active(body: &Value) -> AppResult<Option<bool>> {
    optional_bool(body, "isActive")
}

fn optional_bool(body: &Value, key: &str) -> AppResult<Option<bool>> {
    body.get(key)
        .map(|v| {
            v.as_bool()
                .ok_or_else(|| AppError::BadRequest(format!("{key} must be true or false")))
        })
        .transpose()
}

fn work_mode_applicable(body: &Value) -> AppResult<Option<bool>> {
    let camel = optional_bool(body, "isWorkModeApplicable")?;
    let snake = optional_bool(body, "is_work_mode_applicable")?;
    if matches!((camel, snake), (Some(a), Some(b)) if a != b) {
        return Err(AppError::BadRequest(
            "Conflicting work mode settings".into(),
        ));
    }
    Ok(camel.or(snake))
}

fn patch_label(body: &Value) -> AppResult<Option<String>> {
    body.get("label").map(|_| label(body)).transpose()
}

fn found(count: u64) -> AppResult<()> {
    if count == 0 {
        return Err(AppError::NotFound("Catalogue entry not found".into()));
    }
    Ok(())
}

async fn check_name(
    tx: &mut Tx<'_>,
    kind: &str,
    id: &str,
    name: &str,
    sectors: &[String],
) -> AppResult<()> {
    if kind == "skill" && (name.len() > 100 || name.contains(',')) {
        return Err(AppError::BadRequest(
            "Use a shorter skill name (up to 100 bytes) without commas".into(),
        ));
    }
    if kind == "position" && name.len() > 150 {
        return Err(AppError::BadRequest(
            "Use a shorter position name (up to 150 bytes)".into(),
        ));
    }
    // Position labels are unique within each of their sectors. A shared
    // skill has one name across the entire catalogue.
    let duplicate: bool = match kind {
        "position" => sqlx::query_scalar(r#"SELECT EXISTS(
            SELECT 1 FROM hiring_positions p JOIN hiring_sector_positions sp ON sp."positionId"=p.id
            WHERE sp."sectorId"=ANY($3) AND p.id<>$1 AND lower(trim(p.label))=lower($2))"#)
            .bind(id).bind(name).bind(sectors).fetch_one(&mut **tx).await?,
        "sector" => sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM hiring_sectors WHERE id<>$1 AND lower(trim(label))=lower($2))")
            .bind(id).bind(name).fetch_one(&mut **tx).await?,
        _ => sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM hiring_skills WHERE id<>$1 AND lower(trim(label))=lower($2))")
            .bind(id).bind(name).fetch_one(&mut **tx).await?,
    };
    if duplicate {
        let message = match kind {
            "position" => "A position with this name already exists in the selected sector.",
            "sector" => "A sector with this name already exists.",
            _ => "This skill already exists. Select it from the skill list.",
        };
        return Err(AppError::Conflict(message.into()));
    }
    Ok(())
}

pub(super) async fn create_sector(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let mut tx = write(&state, &user).await?;
    let id = new_id(&body, "sector")?;
    let name = label(&body)?;
    check_name(&mut tx, "sector", &id, &name, &[]).await?;
    sqlx::query(
        "INSERT INTO hiring_sectors (id,label,subtitle,icon,color) VALUES ($1,$2,$3,$4,$5)",
    )
    .bind(&id)
    .bind(name)
    .bind(subtitle(&body)?.unwrap_or_default())
    .bind(text(&body, "icon"))
    .bind(text(&body, "color"))
    .execute(&mut *tx)
    .await?;
    save(tx, &user, "sector", id, "create", body).await
}

pub(super) async fn patch_sector(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let mut tx = write(&state, &user).await?;
    let name = patch_label(&body)?;
    if let Some(ref name) = name {
        check_name(&mut tx, "sector", &id, name, &[]).await?;
    }
    let changed = sqlx::query(r#"UPDATE hiring_sectors SET label=COALESCE($2,label),subtitle=COALESCE($3,subtitle),
        "isActive"=COALESCE($4,"isActive"),icon=COALESCE($5,icon),color=COALESCE($6,color),"updatedAt"=NOW() WHERE id=$1"#)
        .bind(&id).bind(name).bind(subtitle(&body)?).bind(active(&body)?)
        .bind(body["icon"].as_str()).bind(body["color"].as_str()).execute(&mut *tx).await?;
    found(changed.rows_affected())?;
    save(tx, &user, "sector", id, "update", body).await
}

async fn sector_ids(tx: &mut Tx<'_>, body: &Value) -> AppResult<Vec<String>> {
    let mut ids: Vec<String> = match body.get("sectorIds") {
        Some(Value::Array(list)) => list
            .iter()
            .map(|v| v.as_str().unwrap_or("").trim().to_owned())
            .collect(),
        Some(_) => vec![],
        None => vec![text(body, "sectorId")],
    };
    ids.sort();
    ids.dedup();
    if ids.is_empty() || ids[0].is_empty() {
        return Err(AppError::BadRequest("Select at least one sector".into()));
    }
    let count: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM hiring_sectors WHERE id=ANY($1)")
        .bind(&ids)
        .fetch_one(&mut **tx)
        .await?;
    if count != ids.len() as i64 {
        return Err(AppError::BadRequest("Select valid sectors".into()));
    }
    Ok(ids)
}

async fn assign_sectors(tx: &mut Tx<'_>, id: &str, ids: &[String]) -> AppResult<()> {
    sqlx::query(
        r#"DELETE FROM hiring_sector_positions WHERE "positionId"=$1 AND NOT ("sectorId"=ANY($2))"#,
    )
    .bind(id)
    .bind(ids)
    .execute(&mut **tx)
    .await?;
    sqlx::query(
        r#"INSERT INTO hiring_sector_positions ("positionId","sectorId")
        SELECT $1,unnest($2::varchar[]) ON CONFLICT DO NOTHING"#,
    )
    .bind(id)
    .bind(ids)
    .execute(&mut **tx)
    .await?;
    Ok(())
}

pub(super) async fn create_position(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let mut tx = write(&state, &user).await?;
    let id = new_id(&body, "position")?;
    let name = label(&body)?;
    let sectors = sector_ids(&mut tx, &body).await?;
    check_name(&mut tx, "position", &id, &name, &sectors).await?;
    sqlx::query(r#"INSERT INTO hiring_positions (id,label,subtitle,"fieldPattern","typeLabel",shared,"drivingPreferencesEnabled",is_work_mode_applicable)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8)"#)
        .bind(&id).bind(name).bind(subtitle(&body)?.unwrap_or_default()).bind(body["fieldPattern"].as_str().unwrap_or("typeChips"))
        .bind(body["typeLabel"].as_str().unwrap_or("Type")).bind(sectors.len()>1 || body["shared"]==true)
        .bind(optional_bool(&body, "drivingPreferencesEnabled")?.unwrap_or(false))
        .bind(work_mode_applicable(&body)?.unwrap_or(true))
        .execute(&mut *tx).await?;
    assign_sectors(&mut tx, &id, &sectors).await?;
    save(tx, &user, "position", id, "create", body).await
}

pub(super) async fn patch_position(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let mut tx = write(&state, &user).await?;
    let name = patch_label(&body)?;
    let remap = body.get("sectorIds").is_some() || body.get("sectorId").is_some();
    let mut shared = None;
    if remap || name.is_some() {
        let current: String =
            sqlx::query_scalar("SELECT label FROM hiring_positions WHERE id=$1 FOR UPDATE")
                .bind(&id)
                .fetch_optional(&mut *tx)
                .await?
                .ok_or_else(|| AppError::NotFound("Position not found".into()))?;
        let ids: Vec<String> = if remap {
            sector_ids(&mut tx, &body).await?
        } else {
            sqlx::query_scalar(
                r#"SELECT "sectorId" FROM hiring_sector_positions WHERE "positionId"=$1"#,
            )
            .bind(&id)
            .fetch_all(&mut *tx)
            .await?
        };
        check_name(
            &mut tx,
            "position",
            &id,
            name.as_deref().unwrap_or(&current),
            &ids,
        )
        .await?;
        if remap {
            shared = Some(ids.len() > 1);
            assign_sectors(&mut tx, &id, &ids).await?;
        }
    }
    let changed = sqlx::query(r#"UPDATE hiring_positions SET label=COALESCE($2,label),subtitle=COALESCE($3,subtitle),
        "isActive"=COALESCE($4,"isActive"),shared=COALESCE($5,shared),
        "drivingPreferencesEnabled"=COALESCE($6,"drivingPreferencesEnabled"),
        is_work_mode_applicable=COALESCE($7,is_work_mode_applicable),"updatedAt"=NOW() WHERE id=$1"#)
        .bind(&id).bind(name).bind(subtitle(&body)?).bind(active(&body)?)
        .bind(shared).bind(optional_bool(&body, "drivingPreferencesEnabled")?)
        .bind(work_mode_applicable(&body)?)
        .execute(&mut *tx).await?;
    found(changed.rows_affected())?;
    save(tx, &user, "position", id, "update", body).await
}

async fn map_skill(tx: &mut Tx<'_>, body: &Value, id: &str, enabled: bool) -> AppResult<String> {
    let position = text(body, "positionId");
    let tier = match body.get("tier") {
        None => None,
        Some(v) if matches!(v.as_str(), Some("suggested" | "more")) => v.as_str(),
        _ => {
            return Err(AppError::BadRequest(
                "Choose a suggested or additional skill".into(),
            ))
        }
    };
    let changed = if enabled {
        sqlx::query(
            r#"INSERT INTO hiring_position_skills ("positionId","skillId",tier,"isActive")
            SELECT p.id,s.id,COALESCE($3,'suggested'),true FROM hiring_positions p
            JOIN hiring_skills s ON s.id=$2 WHERE p.id=$1
            ON CONFLICT ("positionId","skillId") DO UPDATE
            SET tier=COALESCE($3,hiring_position_skills.tier),"isActive"=true"#,
        )
        .bind(&position)
        .bind(id)
        .bind(tier)
        .execute(&mut **tx)
        .await?
    } else {
        sqlx::query(r#"UPDATE hiring_position_skills SET "isActive"=false WHERE "positionId"=$1 AND "skillId"=$2"#)
            .bind(&position).bind(id).execute(&mut **tx).await?
    };
    if changed.rows_affected() == 0 {
        return Err(AppError::BadRequest(
            "Select a valid position and skill".into(),
        ));
    }
    Ok(position)
}

pub(super) async fn create_skill(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let mut tx = write(&state, &user).await?;
    let id = new_id(&body, "skill")?;
    let name = label(&body)?;
    check_name(&mut tx, "skill", &id, &name, &[]).await?;
    sqlx::query("INSERT INTO hiring_skills (id,label) VALUES ($1,$2)")
        .bind(&id)
        .bind(name)
        .execute(&mut *tx)
        .await?;
    map_skill(&mut tx, &body, &id, true).await?;
    save(tx, &user, "skill", id, "create", body).await
}

pub(super) async fn patch_skill(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<String>,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let mut tx = write(&state, &user).await?;
    let name = patch_label(&body)?;
    if let Some(ref name) = name {
        check_name(&mut tx, "skill", &id, name, &[]).await?;
    }
    let changed = sqlx::query(r#"UPDATE hiring_skills SET label=COALESCE($2,label),"isActive"=COALESCE($3,"isActive") WHERE id=$1"#)
        .bind(&id).bind(name).bind(active(&body)?).execute(&mut *tx).await?;
    found(changed.rows_affected())?;
    save(tx, &user, "skill", id, "update", body).await
}

pub(super) async fn link_skill(
    State(state): State<AppState>,
    user: AuthUser,
    Json(body): Json<Value>,
) -> AppResult<Json<Value>> {
    let mut tx = write(&state, &user).await?;
    let enabled = active(&body)?.unwrap_or(true);
    let position = map_skill(&mut tx, &body, &text(&body, "skillId"), enabled).await?;
    let action = if enabled { "link" } else { "unlink" };
    commit_hiring_cache_tx(
        tx,
        hiring_audit(
            &user,
            "hiring_catalogue",
            "position_skill",
            &position,
            action,
            body,
        ),
    )
    .await?;
    Ok(Json(json!({"linked":enabled})))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn work_mode_accepts_only_unambiguous_boolean_settings() {
        assert_eq!(work_mode_applicable(&json!({})).unwrap(), None);
        for key in ["isWorkModeApplicable", "is_work_mode_applicable"] {
            for value in [false, true] {
                assert_eq!(
                    work_mode_applicable(&json!({(key): value})).unwrap(),
                    Some(value)
                );
            }
            for value in [json!(null), json!(1), json!("false")] {
                assert!(work_mode_applicable(&json!({(key): value})).is_err());
            }
        }
        assert!(work_mode_applicable(&json!({
            "isWorkModeApplicable": true, "is_work_mode_applicable": false
        }))
        .is_err());
    }

    #[test]
    fn driving_preferences_distinguishes_omitted_from_explicit_false() {
        let key = "drivingPreferencesEnabled";
        assert_eq!(optional_bool(&json!({}), key).unwrap(), None);
        for value in [true, false] {
            assert_eq!(
                optional_bool(&json!({(key): value}), key).unwrap(),
                Some(value)
            );
        }
        for value in [json!(null), json!(1), json!("false")] {
            assert!(optional_bool(&json!({(key): value}), key).is_err());
        }
    }
}
