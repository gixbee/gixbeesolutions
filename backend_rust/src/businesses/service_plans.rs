//! Per-business subscription checks. Writers take the business row lock before
//! reading usage and hold it through validation and commit, across all categories.
use super::{
    get, json, AppError, AppResult, AppState, AuthUser, Json, Path, Router, Row, State, Uuid, Value,
};
use sqlx::PgConnection;

pub(super) fn routes() -> Router<AppState> {
    Router::new().route("/{id}/service-subscription", get(subscription))
}

async fn subscription(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    let s = sqlx::query(
        r#"SELECT s.*, p.price_paise, b.status='VERIFIED' AS verified, statement_timestamp() AS as_of
           FROM businesses b CROSS JOIN LATERAL service_subscription_state(b.id) s
           JOIN service_subscription_plans p ON p.code=s.plan_code
           WHERE b.id=$1 AND b."ownerId"=$2 AND b.type='SERVICE' AND b."deletedAt" IS NULL"#,
    )
    .bind(id)
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Service business not found on your account".into()))?;
    let plan: &str = s.get("plan_code");
    let catalogue = sqlx::query("SELECT * FROM service_subscription_plans ORDER BY price_paise")
        .fetch_all(&mut *tx)
        .await?;
    let plans: Vec<_> = catalogue
        .iter()
        .map(|p| {
            let code: &str = p.get("code");
            let price: i64 = p.get("price_paise");
            let days: i32 = p.get("validity_days");
            let quote = if s.get::<bool, _>("verified") {
                crate::payments::subscription_quote(
                    code,
                    price,
                    days,
                    plan,
                    s.get("price_paise"),
                    s.get("expires_at"),
                    s.get("as_of"),
                )
            } else {
                None
            };
            json!({
                "code":code,"pricePaise":price,"validityDays":days,
                "packages":p.get::<i32,_>("packages"),"photos":p.get::<i32,_>("photos"),
                "operators":p.get::<i32,_>("operators"),
                "offlineCalendar":p.get::<bool,_>("offline_calendar"),
                "onlineCalendar":p.get::<bool,_>("online_calendar"),
                "action":quote.map(|q|q.0),"amountPaise":quote.map(|q|q.1)
            })
        })
        .collect();
    tx.commit().await?;
    Ok(Json(json!({
        "planCode":plan,"status":s.get::<&str,_>("status"),
        "startsAt":crate::common::pg::date_json(&s,"starts_at"),
        "expiresAt":crate::common::pg::date_json(&s,"expires_at"),
        "lastPlan":s.get::<Option<&str>,_>("last_plan"),
        "grantId":s.get::<Option<Uuid>,_>("grant_id"),
        "usage":{"packages":s.get::<i32,_>("packages"),"photos":s.get::<i32,_>("photos"),
            "activeOperators":s.get::<i64,_>("active_operators"),"pendingOperators":s.get::<i64,_>("pending_operators"),
            "operatorIds":s.get::<Vec<Uuid>,_>("operator_ids")},
        "plans":plans
    })))
}

pub(crate) struct Usage {
    packages: Vec<String>,
    photos: Vec<String>,
    inactive: Vec<String>,
}

pub(crate) async fn usage(db: &mut PgConnection, id: Uuid) -> AppResult<Usage> {
    let (packages, photos, inactive) =
        sqlx::query_as("SELECT package_ids,photo_urls,inactive_ids FROM service_resources($1)")
            .bind(id)
            .fetch_one(db)
            .await?;
    Ok(Usage {
        packages,
        photos,
        inactive,
    })
}

// Expiry must not make existing packages disappear or prevent reducing usage.
// A different package ID or URL is a new addition, even if the count is unchanged.
fn exceeds(previous: &[String], current: &[String], limit: i32) -> bool {
    current.len() > limit as usize
        && (current.len() > previous.len() || current.iter().any(|v| !previous.contains(v)))
}

pub(crate) async fn check_changes(db: &mut PgConnection, id: Uuid, before: Usage) -> AppResult<()> {
    let mut after = usage(db, id).await?;
    let (packages, photos): (i32, i32) = sqlx::query_as(
        "SELECT p.packages,p.photos FROM service_current_plan($1) s
        JOIN service_subscription_plans p ON p.code=s.plan_code",
    )
    .bind(id)
    .fetch_one(db)
    .await?;
    // The cap applies to new package creation too. Existing inactive records
    // and deactivations do not consume a slot, even after a downgrade.
    after.packages.extend(
        after
            .inactive
            .into_iter()
            .filter(|id| !before.inactive.contains(id) && !before.packages.contains(id)),
    );
    if exceeds(&before.packages, &after.packages, packages) {
        return Err(AppError::Conflict(format!("Service plan: {packages} active packages allowed. Deactivate a package or review your plan.")));
    }
    if exceeds(&before.photos, &after.photos, photos) {
        return Err(AppError::Conflict(format!(
            "Service plan: {photos} business photos allowed. Remove a photo or review your plan."
        )));
    }
    Ok(())
}

pub(crate) async fn require_calendar(
    db: &mut PgConnection,
    id: Uuid,
    offline: bool,
) -> AppResult<()> {
    let allowed: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT FROM service_current_plan($1) s
        JOIN service_subscription_plans p ON p.code=s.plan_code JOIN businesses b ON b.id=$1
        WHERE b."deletedAt" IS NULL AND b.status='VERIFIED'
          AND CASE WHEN $2 THEN p.offline_calendar ELSE p.online_calendar END)"#,
    )
    .bind(id)
    .bind(offline)
    .fetch_one(db)
    .await?;
    if !allowed {
        return Err(AppError::Forbidden(
            "Service plan: Calendar management requires Starter or Pro.".into(),
        ));
    }
    Ok(())
}

pub(super) async fn has_seat(db: &mut PgConnection, id: Uuid, user: Uuid) -> AppResult<bool> {
    Ok(
        sqlx::query_scalar(
            "SELECT EXISTS(SELECT FROM service_operator_seats($1) WHERE user_id=$2)",
        )
        .bind(id)
        .bind(user)
        .fetch_one(db)
        .await?,
    )
}

pub(crate) async fn require_seat(db: &mut PgConnection, id: Uuid, user: Uuid) -> AppResult<()> {
    if !has_seat(db, id, user).await? {
        return Err(AppError::Forbidden(
            "Service plan: Operator access is unavailable for this account.".into(),
        ));
    }
    Ok(())
}

pub(crate) async fn check_operator(db: &mut PgConnection, id: Uuid, user: Uuid) -> AppResult<()> {
    let (limit, allowed): (i32, bool) = sqlx::query_as(
        r#"SELECT p.operators, b."ownerId"<>$2 AND (
               SELECT count(*)<p.operators OR COALESCE(bool_or(user_id=$2),false)
               FROM service_operator_seats($1))
           FROM service_current_plan($1) s JOIN service_subscription_plans p ON p.code=s.plan_code
           JOIN businesses b ON b.id=$1 WHERE b."deletedAt" IS NULL"#,
    )
    .bind(id)
    .bind(user)
    .fetch_one(db)
    .await?;
    if !allowed {
        return Err(AppError::Conflict(format!("Service plan: {limit} additional operators allowed. Remove an assignment or review your plan.")));
    }
    Ok(())
}

pub(crate) fn notify_calendar(state: &AppState, id: Uuid) {
    let state = state.clone();
    tokio::spawn(async move {
        let users = sqlx::query_scalar::<_, Uuid>(
            r#"SELECT "ownerId" FROM businesses WHERE id=$1
            UNION SELECT user_id FROM service_operator_seats($1) WHERE seat_status='ACTIVE'"#,
        )
        .bind(id)
        .fetch_all(&state.db)
        .await;
        if let Ok(users) = users {
            super::business_changed(&state, id, users);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::exceeds;
    #[test]
    fn grandfathered_resources_allow_edits_and_removal_but_no_substitutions() {
        let ids = ["a".to_owned(), "b".to_owned(), "c".to_owned()];
        assert!(!exceeds(&ids, &ids, 1));
        assert!(!exceeds(&ids, &ids[1..], 1));
        assert!(exceeds(&ids[..2], &ids[1..], 1));
        assert!(exceeds(&ids[..2], &ids, 2));
        assert!(!exceeds(&ids[..2], &ids, 3));
    }
}
