use crate::error::{AppError, AppResult};
use sqlx::{PgPool, Postgres, Transaction};
use uuid::Uuid;

const MAX_SKILLS: usize = 6;

/// Shared by worker registration and instant requests. Empty IDs are useful for
/// a category-wide request, but still require a currently available trade.
pub(crate) async fn validate_sub_skills(
    db: &PgPool,
    trade: &str,
    ids: &[Uuid],
) -> AppResult<Vec<String>> {
    if ids.len() > MAX_SKILLS {
        return Err(AppError::BadRequest(
            "Select up to six skills per category".into(),
        ));
    }
    let labels = sqlx::query_scalar::<_, Vec<String>>(
        r#"SELECT ARRAY(
               SELECT s.label::text FROM master_entries s
               WHERE s.type = 'PRO_SUB_SKILL' AND s.category = t.label AND s."isActive"
                 AND s.id = ANY($2) AND lower(trim(s.label)) NOT IN ('', 'other')
               ORDER BY array_position($2, s.id)
           )
           FROM master_entries t
           WHERE t.type = 'PRO_TRADE' AND t.label = $1 AND t."isActive""#,
    )
    .bind(trade)
    .bind(ids)
    .fetch_optional(db)
    .await?
    .ok_or_else(|| AppError::BadRequest("Choose an active service category".into()))?;
    // ANY returns each unique matching master row once, also rejecting repeated IDs.
    if labels.len() != ids.len() {
        return Err(AppError::BadRequest(
            "Choose distinct, active skills belonging to this category".into(),
        ));
    }
    Ok(labels)
}

/// Apply the same rules to the generic Master Entries editor and Service catalogue.
pub(super) async fn validate_mapping(
    tx: &mut Transaction<'_, Postgres>,
    id: Uuid,
    kind: &str,
    label: &str,
    category: Option<&str>,
    active: bool,
    old_label: Option<&str>,
) -> AppResult<()> {
    if !matches!(kind, "PRO_TRADE" | "PRO_SUB_SKILL") {
        return Ok(());
    }
    if label.is_empty() || label.eq_ignore_ascii_case("other") {
        return Err(AppError::BadRequest(
            "Enter a name other than the reserved option Other".into(),
        ));
    }
    if kind == "PRO_TRADE" {
        // Live trade lists are comma-separated. Their exact names are also used
        // as keys in profiles and bookings, so never orphan them by renaming.
        if label.contains(',') {
            return Err(AppError::BadRequest(
                "Category names cannot contain commas".into(),
            ));
        }
        sqlx::query("SELECT pg_advisory_xact_lock(hashtext('gixbee.pro_trade.names'))")
            .execute(&mut **tx)
            .await?;
        let duplicate: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT FROM master_entries WHERE type = 'PRO_TRADE' AND id <> $1
                AND lower(regexp_replace(trim(label), '[[:space:]]+', ' ', 'g')) = lower($2))",
        )
        .bind(id)
        .bind(label.split_whitespace().collect::<Vec<_>>().join(" "))
        .fetch_one(&mut **tx)
        .await?;
        if duplicate {
            return Err(AppError::Conflict("This category already exists".into()));
        }
        if let Some(previous) = old_label.filter(|name| *name != label) {
            let in_use: bool = sqlx::query_scalar(
                r#"SELECT EXISTS (SELECT FROM master_entries WHERE type = 'PRO_SUB_SKILL' AND category = $1)
                       OR EXISTS (SELECT FROM professional_skills WHERE name = $1)
                       OR EXISTS (SELECT FROM worker_profiles WHERE $1 = ANY(string_to_array(skills, ',')))
                       OR EXISTS (SELECT FROM bookings WHERE skill = $1)"#,
            )
            .bind(previous)
            .fetch_one(&mut **tx)
            .await?;
            if in_use {
                return Err(AppError::Conflict(
                    "This category is in use. Deactivate it or create a new category.".into(),
                ));
            }
        }
        return Ok(());
    }

    // Lock the parent before counting, so two editors cannot both claim slot six.
    let parent: Option<bool> = sqlx::query_scalar(
        r#"SELECT "isActive" FROM master_entries WHERE type = 'PRO_TRADE' AND label = $1 FOR UPDATE"#,
    )
    .bind(category)
    .fetch_optional(&mut **tx)
    .await?;
    if parent.is_none() || (active && parent == Some(false)) {
        return Err(AppError::BadRequest(
            "Choose an active service category".into(),
        ));
    }
    let (duplicate, count): (bool, i64) = sqlx::query_as(
        r#"SELECT count(*) FILTER (WHERE lower(regexp_replace(trim(label), '[[:space:]]+', ' ', 'g')) = lower($3)) > 0,
                  count(*) FILTER (WHERE "isActive")
           FROM master_entries WHERE type = 'PRO_SUB_SKILL' AND category = $1 AND id <> $2"#,
    )
    .bind(category)
    .bind(id)
    .bind(label.split_whitespace().collect::<Vec<_>>().join(" "))
    .fetch_one(&mut **tx)
    .await?;
    if duplicate {
        return Err(AppError::Conflict(
            "This skill already exists in the category".into(),
        ));
    }
    if active && count >= MAX_SKILLS as i64 {
        return Err(AppError::Conflict(
            "A category can have at most six active skills".into(),
        ));
    }
    Ok(())
}
