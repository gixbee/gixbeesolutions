use super::{
    business_changed, require_service_verification, AppError, AppResult, AppState, AuthUser, Json,
    Path, Row, State, Uuid, LISTING_COVER, OFFERS_CATERING, OFFERS_DECORATION_OR_MAKEUP,
    OFFERS_HALL,
};
use crate::hiring::ELIGIBLE_EMPLOYERS;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{Postgres, Transaction};

/// Capture everyone affected before a transfer, verification change or deletion.
pub(super) async fn recipients(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
) -> AppResult<Vec<Uuid>> {
    Ok(sqlx::query_scalar(
        r#"SELECT "userId" FROM business_operators
           WHERE "businessId"=$1 AND status IN ('INVITED','ACTIVE')
           UNION
           SELECT o."userId" FROM business_hall_operators o
           JOIN business_halls h ON h.id=o."hallId"
           WHERE h."businessId"=$1 AND h."archivedAt" IS NULL"#,
    )
    .bind(business)
    .fetch_all(&mut **tx)
    .await?)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Permission {
    ViewSchedule,
    ManageSchedule,
    Redeem,
    ManageOffers,
    Hiring,
    Rental,
}

/// Both the access list and the handlers use this policy. An unknown or
/// legacy assignment never falls back to a more privileged role.
fn permissions(kind: &str, role: &str) -> &'static [Permission] {
    use Permission::*;
    match (kind, role) {
        ("SERVICE", "OPERATOR" | "MANAGER" | "RECEPTIONIST") => &[ViewSchedule, ManageSchedule],
        ("SERVICE", "TRAINER") => &[ViewSchedule],
        ("SHOP", "CASHIER") => &[Redeem],
        ("SHOP", "MANAGER") => &[Redeem, ManageOffers],
        ("HIRING", "OPERATOR" | "MANAGER") => &[Hiring],
        ("RENTAL", "OPERATOR" | "MANAGER") => &[Rental],
        _ => &[],
    }
}

fn validate_role(kind: &str, role: &str) -> AppResult<()> {
    if permissions(kind, role).is_empty() {
        return Err(AppError::BadRequest(
            "Choose a role available for this business".into(),
        ));
    }
    Ok(())
}

pub(super) async fn require_access(
    conn: &mut sqlx::PgConnection,
    business: Uuid,
    uid: Uuid,
    permission: Permission,
    write: bool,
) -> AppResult<()> {
    // Role changes and revocations lock the business first. Follow that order
    // and re-read membership after the lock, even for an already-open screen.
    let lock = if write { "FOR UPDATE" } else { "FOR SHARE" };
    let source = if permission == Permission::Hiring {
        ELIGIBLE_EMPLOYERS
    } else {
        "businesses"
    };
    let kind = sqlx::query_scalar::<_, String>(&format!(
        "SELECT type::text FROM {source} b WHERE id=$1 AND status='VERIFIED' {lock}"
    ))
    .bind(business)
    .fetch_optional(&mut *conn)
    .await?;
    if let Some(kind) = kind {
        if kind == "SHOP" {
            super::shop_plans::require_seat(conn, business, uid).await?;
        } else if kind == "SERVICE" {
            super::service_plans::require_seat(conn, business, uid).await?;
        }
        let role = active_role(conn, business, uid).await?;
        if permissions(&kind, &role).contains(&permission) {
            return Ok(());
        }
    }
    Err(AppError::Forbidden(
        "This action requires active operator access for this business".into(),
    ))
}

async fn active_role(
    conn: &mut sqlx::PgConnection,
    business: Uuid,
    uid: Uuid,
) -> AppResult<String> {
    Ok(sqlx::query_scalar::<_,String>(
        r#"SELECT role FROM business_operators WHERE "businessId"=$1 AND "userId"=$2 AND status='ACTIVE' AND NOT shop_disabled"#
    ).bind(business).bind(uid).fetch_optional(conn).await?.unwrap_or_default())
}

pub(super) async fn schedule_permissions(
    conn: &mut sqlx::PgConnection,
    business: Uuid,
    uid: Uuid,
) -> AppResult<&'static [Permission]> {
    let role = active_role(conn, business, uid).await?;
    if role.is_empty() || !super::service_plans::has_seat(conn, business, uid).await? {
        return Ok(&[]);
    }
    Ok(permissions("SERVICE", &role))
}

#[derive(Deserialize)]
pub(super) struct Invitation {
    #[serde(rename = "userId")]
    user_id: Option<Uuid>,
    phone: Option<String>,
    role: Option<String>,
}

#[derive(Deserialize)]
pub(super) struct Response {
    accept: bool,
}

#[derive(Deserialize)]
pub(super) struct RoleUpdate {
    role: String,
}

async fn owned_kind(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    owner: Uuid,
) -> AppResult<String> {
    let (kind, status, catering, hall, decor_or_makeup): (String, String, bool, bool, bool) = sqlx::query_as(&format!(
        r#"SELECT b.type::text, status::text, {OFFERS_CATERING}, {OFFERS_HALL}, {OFFERS_DECORATION_OR_MAKEUP}
           FROM businesses b WHERE id=$1 AND "ownerId"=$2 AND b."deletedAt" IS NULL FOR UPDATE"#,
    ))
    .bind(business)
    .bind(owner)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found on your account".into()))?;
    require_service_verification(&status, catering, hall, decor_or_makeup)?;
    Ok(kind)
}

pub(super) async fn change_role(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, operator)): Path<(Uuid, Uuid)>,
    Json(body): Json<RoleUpdate>,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    let kind = owned_kind(&mut tx, business, Uuid::parse_str(&user.user_id)?).await?;
    let role = body.role.trim().to_ascii_uppercase();
    validate_role(&kind, &role)?;
    let status = sqlx::query_scalar::<_, String>(
        r#"UPDATE business_operators SET role=$3,"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "userId"=$2 AND status IN ('INVITED','ACTIVE')
           RETURNING status"#,
    )
    .bind(business)
    .bind(operator)
    .bind(&role)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Operator or invitation no longer available".into()))?;
    // A revoked assignment is missing, not an exhausted subscription. Check
    // the seat before commit so a restricted role change still rolls back.
    if kind == "SHOP" {
        super::shop_plans::require_seat(&mut tx, business, operator).await?;
    } else if kind == "SERVICE" {
        super::service_plans::require_seat(&mut tx, business, operator).await?;
    }
    tx.commit().await?;
    business_changed(&state, business, [operator]);
    Ok(Json(json!({"role": role, "status": status})))
}

async fn lock_owned(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    owner: Uuid,
) -> AppResult<()> {
    let (status, hall, decor_or_makeup): (String, bool, bool) = sqlx::query_as(&format!(
        r#"SELECT b.status::text, {OFFERS_HALL}, {OFFERS_DECORATION_OR_MAKEUP} FROM businesses b
           WHERE id=$1 AND "ownerId"=$2 AND b."deletedAt" IS NULL FOR UPDATE"#,
    ))
    .bind(business)
    .bind(owner)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found on your account".into()))?;
    require_service_verification(&status, false, hall, decor_or_makeup)
}

pub(super) async fn invite(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(body): Json<Invitation>,
) -> AppResult<Json<Value>> {
    let owner = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let kind = owned_kind(&mut tx, business, owner).await?;
    let role = body
        .role
        .as_deref()
        .unwrap_or(if kind == "SHOP" {
            "CASHIER"
        } else {
            "OPERATOR"
        })
        .trim()
        .to_ascii_uppercase();
    validate_role(&kind, &role)?;
    let user_id = match (body.user_id, body.phone.as_deref()) {
        (Some(id), None) => sqlx::query_scalar::<_, Uuid>("SELECT id FROM users WHERE id=$1")
            .bind(id)
            .fetch_optional(&mut *tx)
            .await?
            .ok_or_else(|| AppError::BadRequest("Operator account not found".into()))?,
        (None, Some(phone)) => {
            let compact: String = phone
                .chars()
                .filter(|c| !matches!(*c, ' ' | '-' | '(' | ')'))
                .collect();
            let national = compact
                .strip_prefix("+91")
                .or_else(|| {
                    (compact.len() == 12)
                        .then(|| compact.strip_prefix("91"))
                        .flatten()
                })
                .unwrap_or(&compact);
            if national.len() != 10 || !national.bytes().all(|c| c.is_ascii_digit()) {
                return Err(AppError::BadRequest(
                    "Enter a valid Indian mobile number".into(),
                ));
            }
            let accounts = sqlx::query_scalar::<_, Uuid>(
                r#"SELECT id FROM users WHERE "phoneNumber" IN ($1,$2,$3) LIMIT 2"#,
            )
            .bind(national)
            .bind(format!("+91{national}"))
            .bind(format!("91{national}"))
            .fetch_all(&mut *tx)
            .await?;
            match accounts.as_slice() {
                [id] => *id,
                [] => {
                    return Err(AppError::BadRequest(
                        "Ask this person to register with this number first".into(),
                    ))
                }
                _ => {
                    return Err(AppError::Conflict(
                        "More than one account uses this number. Contact support".into(),
                    ))
                }
            }
        }
        _ => {
            return Err(AppError::BadRequest(
                "Provide a registered mobile number or user ID".into(),
            ))
        }
    };
    if user_id == owner {
        return Err(AppError::BadRequest("You already own this business".into()));
    }
    if kind == "SHOP" {
        super::shop_plans::check_invitation(&mut tx, business).await?;
    } else if kind == "SERVICE" {
        super::service_plans::check_operator(&mut tx, business, user_id).await?;
    }
    let status: String = sqlx::query_scalar(
        r#"INSERT INTO business_operators ("businessId","userId",role,status)
           VALUES ($1,$2,$3,'INVITED')
           ON CONFLICT ("businessId","userId") DO UPDATE
           SET status='INVITED',shop_disabled=false,role=EXCLUDED.role,"updatedAt"=NOW(),assigned_at=NOW()
           WHERE business_operators.status IN ('DECLINED','REMOVED')
           RETURNING status"#,
    )
    .bind(business)
    .bind(user_id)
    .bind(role)
    .fetch_optional(&mut *tx)
    .await?
    .unwrap_or_else(|| "EXISTS".into());
    if status == "EXISTS" {
        return Err(AppError::Conflict(
            "This person already has an invitation or active access".into(),
        ));
    }
    tx.commit().await?;
    business_changed(&state, business, [user_id]);
    Ok(Json(json!({"status": status})))
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Json<Vec<Value>>> {
    let owner = Uuid::parse_str(&user.user_id)?;
    let (status, catering, hall, decor_or_makeup): (String, bool, bool, bool) =
        sqlx::query_as(&format!(
            r#"SELECT status::text, {OFFERS_CATERING}, {OFFERS_HALL}, {OFFERS_DECORATION_OR_MAKEUP}
           FROM businesses b WHERE id=$1 AND "ownerId"=$2"#,
        ))
        .bind(business)
        .bind(owner)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(|| AppError::NotFound("Business not found on your account".into()))?;
    require_service_verification(&status, catering, hall, decor_or_makeup)?;
    let rows = sqlx::query(
        r#"SELECT o."userId",o.role,o.status,o.shop_disabled,u.name,u."phoneNumber",
                  CASE b.type WHEN 'SHOP' THEN EXISTS (SELECT FROM shop_operator_seats($1) s WHERE s.user_id=o."userId")
                      WHEN 'SERVICE' THEN EXISTS (SELECT FROM service_operator_seats($1) s WHERE s.user_id=o."userId")
                      ELSE true END AS allowed
           FROM business_operators o JOIN users u ON u.id=o."userId"
           JOIN businesses b ON b.id=o."businessId"
           WHERE o."businessId"=$1 AND b."ownerId"=$2 AND o.status IN ('ACTIVE','INVITED')
           ORDER BY o."updatedAt" DESC"#,
    )
    .bind(business)
    .bind(owner)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|row| {
                json!({
                    "userId": row.get::<Uuid, _>("userId"),
                    "planAllowed": row.get::<bool,_>("allowed"),
                    "shopDisabled": row.get::<bool,_>("shop_disabled"),
                    "role": row.get::<String, _>("role"),
                    "status": row.get::<String, _>("status"),
                    "name": row.get::<Option<String>, _>("name"),
                    "phoneNumber": row.get::<String, _>("phoneNumber"),
                })
            })
            .collect(),
    ))
}

pub(super) async fn my_access(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let rows = sqlx::query(&format!(
        r#"SELECT o."businessId",o.role,o.status,businesses.name,businesses.type::text AS kind,
                  businesses.status='VERIFIED' AS verified, businesses."eventServices",
                  businesses."hiringProfile"->>'employerKind' AS employer_kind,
                  CASE WHEN o.status='ACTIVE' AND businesses.status='VERIFIED' THEN businesses.location END AS location,
                  CASE WHEN o.status='ACTIVE' AND businesses.status='VERIFIED' THEN {LISTING_COVER} END AS "coverImageUrl"
           FROM business_operators o JOIN businesses ON businesses.id=o."businessId"
           WHERE o."userId"=$1 AND businesses."ownerId"<>$1 AND o.status IN ('ACTIVE','INVITED')
             AND businesses."deletedAt" IS NULL
             AND (businesses.type<>'RENTAL' OR NOT o.shop_disabled)
             AND (businesses.type<>'SERVICE' OR EXISTS (SELECT FROM service_operator_seats(businesses.id) s WHERE s.user_id=$1))
             AND (businesses.type<>'SHOP' OR EXISTS (SELECT FROM shop_operator_seats(businesses.id) s WHERE s.user_id=$1))
           ORDER BY o."updatedAt" DESC, o."businessId""#,
    ))
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    let mut grants: Vec<Value> = rows
        .iter()
        .map(|row| {
            let role: &str = row.get("role");
            let status: &str = row.get("status");
            let kind: &str = row.get("kind");
            let verified: bool = row.get("verified");
            let allowed = if verified && status == "ACTIVE" {
                permissions(kind, role)
            } else {
                &[]
            };
            json!({
                "businessId": row.get::<Uuid, _>("businessId"),
                "role": role, "status": status, "businessType": kind, "verified": verified,
                "businessName": row.get::<String, _>("name"),
                "eventServices": row.get::<Option<Value>, _>("eventServices"),
                "location": row.get::<Option<&str>, _>("location"),
                "coverImageUrl": row.get::<Option<&str>, _>("coverImageUrl"),
                "canRedeem": allowed.contains(&Permission::Redeem),
                "canViewSchedule": allowed.contains(&Permission::ViewSchedule),
                "canManageSchedule": allowed.contains(&Permission::ManageSchedule),
                "canManageHiring": allowed.contains(&Permission::Hiring)
                    && row.get::<Option<&str>,_>("employer_kind").is_some_and(super::employer_kind_enabled),
                "canManageRentals": allowed.contains(&Permission::Rental),
            })
        })
        .collect();
    for mut assignment in crate::halls::operator_assignments(&state.db, uid).await? {
        assignment["role"] = json!("HALL_OPERATOR");
        assignment["status"] = json!("ACTIVE");
        assignment["businessType"] = json!("SERVICE");
        assignment["verified"] = json!(true);
        grants.push(assignment);
    }
    Ok(Json(grants))
}

pub(super) async fn respond(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(body): Json<Response>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let (owner,kind,prior) = sqlx::query_as::<_, (Uuid,String,String)>(&format!(
        r#"SELECT b."ownerId",b.type::text,o.status::text FROM businesses b JOIN business_operators o ON o."businessId"=b.id
           WHERE b.id=$1 AND o."userId"=$2 AND b."ownerId"<>$2
             AND (NOT $3 OR NOT ({OFFERS_HALL} OR {OFFERS_DECORATION_OR_MAKEUP}) OR b.status='VERIFIED') FOR UPDATE OF b,o"#,
    ))
    .bind(business)
    .bind(uid)
    .bind(body.accept)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Invitation not found".into()))?;
    let status = if body.accept { "ACTIVE" } else { "DECLINED" };
    // A revoked invitation is stale, even if the plan also lost its seat.
    if prior != "INVITED" && prior != status {
        return Err(AppError::Conflict(
            "This invitation is no longer pending".into(),
        ));
    }
    if kind == "SHOP" && body.accept {
        super::shop_plans::require_seat(&mut tx, business, uid).await?;
    } else if kind == "SERVICE" && body.accept {
        super::service_plans::require_seat(&mut tx, business, uid).await?;
    }
    sqlx::query(
        r#"UPDATE business_operators SET status=$3,"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "userId"=$2"#,
    )
    .bind(business)
    .bind(uid)
    .bind(status)
    .execute(&mut *tx)
    .await?;
    sync_legacy_ids(&mut tx, business).await?;
    tx.commit().await?;
    business_changed(&state, business, [uid, owner]);
    Ok(Json(json!({"status": status})))
}

pub(super) async fn remove(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, operator)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    lock_owned(&mut tx, business, uid).await?;
    let removed = sqlx::query(
        r#"UPDATE business_operators SET status='REMOVED',"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "userId"=$2 AND status<>'REMOVED'"#,
    )
    .bind(business)
    .bind(operator)
    .execute(&mut *tx)
    .await?;
    sync_legacy_ids(&mut tx, business).await?;
    tx.commit().await?;
    if removed.rows_affected() != 0 {
        business_changed(&state, business, [operator]);
    }
    Ok(Json(json!({"status": "REMOVED"})))
}

pub(super) async fn sync_legacy_ids(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
) -> Result<(), sqlx::Error> {
    sqlx::query(
        r#"UPDATE businesses b SET "operatorIds"=(SELECT string_agg("userId"::text,',' ORDER BY "userId")
           FROM business_operators WHERE "businessId"=b.id AND status='ACTIVE'
             AND NOT shop_disabled) WHERE b.id=$1"#,
    ).bind(business).execute(&mut **tx).await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn operator_permissions_are_specific_to_the_business_and_role() {
        use Permission::*;
        for kind in ["SERVICE", "HIRING", "RENTAL", "SHOP", "UNKNOWN"] {
            for role in [
                "OPERATOR",
                "MANAGER",
                "RECEPTIONIST",
                "TRAINER",
                "CASHIER",
                "ADMIN",
            ] {
                let actual = permissions(kind, role);
                let general = matches!(role, "MANAGER" | "OPERATOR");
                assert_eq!(actual.contains(&Hiring), kind == "HIRING" && general);
                assert_eq!(actual.contains(&Rental), kind == "RENTAL" && general);
                assert_eq!(
                    actual.contains(&Redeem),
                    kind == "SHOP" && matches!(role, "MANAGER" | "CASHIER")
                );
                assert_eq!(
                    actual.contains(&ManageSchedule),
                    kind == "SERVICE" && (general || role == "RECEPTIONIST")
                );
                assert_eq!(
                    actual.contains(&ViewSchedule),
                    kind == "SERVICE" && (general || matches!(role, "RECEPTIONIST" | "TRAINER"))
                );
                assert_eq!(validate_role(kind, role).is_ok(), !actual.is_empty());
            }
        }
    }
}
