use super::{
    require_catering_verification, AppError, AppResult, AppState, AuthUser, Json, Path, Row, State,
    Uuid, OFFERS_CATERING,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::{Postgres, Transaction};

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

async fn lock_owned(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    owner: Uuid,
) -> AppResult<()> {
    sqlx::query_scalar::<_, Uuid>(
        r#"SELECT id FROM businesses WHERE id=$1 AND "ownerId"=$2 FOR UPDATE"#,
    )
    .bind(business)
    .bind(owner)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found on your account".into()))?;
    Ok(())
}

pub(super) async fn invite(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(body): Json<Invitation>,
) -> AppResult<Json<Value>> {
    let owner = Uuid::parse_str(&user.user_id)?;
    let role = body
        .role
        .as_deref()
        .unwrap_or("OPERATOR")
        .to_ascii_uppercase();
    if !matches!(
        role.as_str(),
        "OPERATOR" | "MANAGER" | "CASHIER" | "RECEPTIONIST" | "TRAINER"
    ) {
        return Err(AppError::BadRequest("Choose a valid operator role".into()));
    }
    let mut tx = state.db.begin().await?;
    let (status, catering): (String, bool) = sqlx::query_as(&format!(
        r#"SELECT status::text, {OFFERS_CATERING}
           FROM businesses b WHERE id=$1 AND "ownerId"=$2 FOR UPDATE"#,
    ))
    .bind(business)
    .bind(owner)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found on your account".into()))?;
    require_catering_verification(&status, catering)?;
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
    let status: String = sqlx::query_scalar(
        r#"INSERT INTO business_operators ("businessId","userId",role,status)
           VALUES ($1,$2,$3,'INVITED')
           ON CONFLICT ("businessId","userId") DO UPDATE
           SET status='INVITED',role=EXCLUDED.role,"updatedAt"=NOW()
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
    Ok(Json(json!({"status": status})))
}

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
) -> AppResult<Json<Vec<Value>>> {
    let owner = Uuid::parse_str(&user.user_id)?;
    let (status, catering): (String, bool) = sqlx::query_as(&format!(
        r#"SELECT status::text, {OFFERS_CATERING}
           FROM businesses b WHERE id=$1 AND "ownerId"=$2"#,
    ))
    .bind(business)
    .bind(owner)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found on your account".into()))?;
    require_catering_verification(&status, catering)?;
    let rows = sqlx::query(
        r#"SELECT o."userId",o.role,o.status,u.name
           FROM business_operators o JOIN users u ON u.id=o."userId"
           WHERE o."businessId"=$1 AND o.status IN ('ACTIVE','INVITED')
           ORDER BY o."updatedAt" DESC"#,
    )
    .bind(business)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|row| {
                json!({
                    "userId": row.get::<Uuid, _>("userId"),
                    "role": row.get::<String, _>("role"),
                    "status": row.get::<String, _>("status"),
                    "name": row.get::<Option<String>, _>("name"),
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
    let rows = sqlx::query(
        r#"SELECT o."businessId",o.role,o.status,b.name,
                  (b.type::text='SHOP' AND b.status::text='VERIFIED' AND o.status='ACTIVE'
                     AND o.role IN ('MANAGER','CASHIER')) AS "canRedeem",
                  (b.type::text='SERVICE' AND b.status::text='VERIFIED' AND o.status='ACTIVE'
                     AND o.role IN ('OPERATOR','MANAGER','RECEPTIONIST')) AS "canManageSchedule"
           FROM business_operators o JOIN businesses b ON b.id=o."businessId"
           WHERE o."userId"=$1 AND o.status IN ('ACTIVE','INVITED')
           ORDER BY o."updatedAt" DESC"#,
    )
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|row| {
                json!({
                    "businessId": row.get::<Uuid, _>("businessId"),
                    "role": row.get::<String, _>("role"),
                    "status": row.get::<String, _>("status"),
                    "businessName": row.get::<String, _>("name"),
                    "canRedeem": row.get::<bool, _>("canRedeem"),
                    "canManageSchedule": row.get::<bool, _>("canManageSchedule"),
                })
            })
            .collect(),
    ))
}

pub(super) async fn respond(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(body): Json<Response>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let exists = sqlx::query_scalar::<_, Uuid>(
        r#"SELECT b.id FROM businesses b JOIN business_operators o ON o."businessId"=b.id
           WHERE b.id=$1 AND o."userId"=$2 FOR UPDATE OF b"#,
    )
    .bind(business)
    .bind(uid)
    .fetch_optional(&mut *tx)
    .await?;
    if exists.is_none() {
        return Err(AppError::NotFound("Invitation not found".into()));
    }
    let status = if body.accept { "ACTIVE" } else { "DECLINED" };
    let changed = sqlx::query(
        r#"UPDATE business_operators SET status=$3,"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "userId"=$2 AND status IN ('INVITED',$3)"#,
    )
    .bind(business)
    .bind(uid)
    .bind(status)
    .execute(&mut *tx)
    .await?;
    if changed.rows_affected() == 0 {
        return Err(AppError::Conflict(
            "This invitation is no longer pending".into(),
        ));
    }
    sync_legacy_ids(&mut tx, business).await?;
    tx.commit().await?;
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
    sqlx::query(
        r#"UPDATE business_operators SET status='REMOVED',"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "userId"=$2 AND status<>'REMOVED'"#,
    )
    .bind(business)
    .bind(operator)
    .execute(&mut *tx)
    .await?;
    sync_legacy_ids(&mut tx, business).await?;
    tx.commit().await?;
    Ok(Json(json!({"status": "REMOVED"})))
}

async fn sync_legacy_ids(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
) -> Result<(), sqlx::Error> {
    sqlx::query(
        r#"UPDATE businesses b SET "operatorIds"=(SELECT string_agg("userId"::text,',' ORDER BY "userId")
           FROM business_operators WHERE "businessId"=b.id AND status='ACTIVE') WHERE b.id=$1"#,
    ).bind(business).execute(&mut **tx).await?;
    Ok(())
}
