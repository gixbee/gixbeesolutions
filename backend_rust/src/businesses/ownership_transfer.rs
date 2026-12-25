//! A transfer is an offer to one registered account. The sender remains the
//! owner until the recipient explicitly completes it after the safety hold.
use super::{
    get, json, post, transfer_otp, transfer_records, AppError, AppResult, AppState, AuthUser,
    Deserialize, Json, Path, Query, Router, State, Uuid, Value,
};
use sqlx::{Postgres, Transaction};

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/ownership-transfers", get(list))
        .route("/{id}/transfer", post(start))
        .route("/ownership-transfers/{transfer_id}/{action}", post(act))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct History {
    business_id: Option<Uuid>,
    #[serde(default)]
    offset: u32,
}

#[derive(Deserialize)]
struct Start {
    phone: String,
}

#[derive(Deserialize, Default)]
struct Input {
    otp: Option<String>,
}

fn participant(user: &AuthUser) -> AppResult<Uuid> {
    if user.role.as_deref() == Some("ADMIN") {
        return Err(AppError::Forbidden(
            "Use a personal account for ownership transfers".into(),
        ));
    }
    Ok(Uuid::parse_str(&user.user_id)?)
}

fn missing() -> AppError {
    AppError::NotFound("Ownership transfer not found".into())
}

async fn audit(
    tx: &mut Transaction<'_, Postgres>,
    id: Uuid,
    actor: Uuid,
    action: &str,
) -> AppResult<()> {
    sqlx::query(
        r#"INSERT INTO business_ownership_transfer_events ("transferId","actorId",action)
        VALUES ($1,$2,$3)"#,
    )
    .bind(id)
    .bind(actor)
    .bind(action)
    .execute(&mut **tx)
    .await?;
    Ok(())
}

// A stale row must not occupy the one-active-transfer slot. Never reveal
// unverified requests to the proposed recipient, even after cancellation.
async fn expire(
    tx: &mut Transaction<'_, Postgres>,
    uid: Uuid,
    business: Option<Uuid>,
) -> AppResult<()> {
    sqlx::query(
        r#"WITH expired AS (
        UPDATE business_ownership_transfers
           SET status='EXPIRED',"otpHash"=NULL,"otpExpiresAt"=NULL,"updatedAt"=statement_timestamp()
         WHERE status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD')
           AND "expiresAt"<=statement_timestamp()
           AND ("fromOwnerId"=$1 OR ("toOwnerId"=$1 AND "verifiedAt" IS NOT NULL))
           AND ($2::uuid IS NULL OR "businessId"=$2)
         RETURNING id)
        INSERT INTO business_ownership_transfer_events ("transferId",action)
        SELECT id,'EXPIRED' FROM expired"#,
    )
    .bind(uid)
    .bind(business)
    .execute(&mut **tx)
    .await?;
    Ok(())
}

const PAGE_SIZE: usize = 20;

async fn visible(
    tx: &mut Transaction<'_, Postgres>,
    uid: Uuid,
    business: Option<Uuid>,
    id: Option<Uuid>,
    offset: u32,
) -> AppResult<Vec<Value>> {
    Ok(sqlx::query_scalar(r#"SELECT jsonb_build_object(
        'id',t.id,'businessId',t."businessId",'businessName',t."businessName",'businessType',t."businessType",
        'direction',CASE WHEN t."fromOwnerId"=$1 THEN 'OUTGOING' ELSE 'INCOMING' END,
        'status',t.status,'createdAt',t."createdAt",'updatedAt',t."updatedAt",
        'expiresAt',t."expiresAt",'holdUntil',t."holdUntil",'counterpartyName',u.name,
        'phoneHint','**** '||right(u."phoneNumber",4),
        'canComplete',t."toOwnerId"=$1 AND t.status='HOLD' AND t."holdUntil"<=statement_timestamp()
            AND t."expiresAt">statement_timestamp(),
        'otpExpiresAt',CASE WHEN t.status='PENDING_OTP' THEN t."otpExpiresAt" END,
        'resendAvailableAt',CASE WHEN t.status='PENDING_OTP' AND t."otpSends"<3
            THEN t."otpSentAt"+INTERVAL '1 minute' END)
       FROM business_ownership_transfers t
       LEFT JOIN users u ON u.id=CASE WHEN t."fromOwnerId"=$1 THEN t."toOwnerId" ELSE t."fromOwnerId" END
       WHERE (t."fromOwnerId"=$1 OR (t."toOwnerId"=$1 AND t."verifiedAt" IS NOT NULL))
         AND ($2::uuid IS NULL OR t."businessId"=$2)
         AND ($3::uuid IS NULL OR t.id=$3)
       ORDER BY (t.status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD')) DESC, t."updatedAt" DESC, t.id
       LIMIT $4 OFFSET $5"#)
       .bind(uid).bind(business).bind(id).bind((PAGE_SIZE+1) as i64).bind(i64::from(offset))
       .fetch_all(&mut **tx).await?)
}

async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(query): Query<History>,
) -> AppResult<Json<Value>> {
    let uid = participant(&user)?;
    let mut tx = state.db.begin().await?;
    expire(&mut tx, uid, query.business_id).await?;
    let mut items = visible(&mut tx, uid, query.business_id, None, query.offset).await?;
    let can_start = if let Some(business) = query.business_id {
        sqlx::query_scalar::<_,bool>(r#"SELECT EXISTS (
            SELECT 1 FROM businesses b WHERE b.id=$1 AND b."ownerId"=$2 AND b.status='VERIFIED'
              AND b.type::text IN ('HIRING','SERVICE','RENTAL','SHOP')
              AND NOT EXISTS(SELECT 1 FROM business_ownership_transfers t
                 WHERE t."businessId"=b.id AND t.status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD')))"#)
            .bind(business).bind(uid).fetch_one(&mut *tx).await?
    } else {
        false
    };
    tx.commit().await?;
    let more = items.len() > PAGE_SIZE;
    items.truncate(PAGE_SIZE);
    Ok(Json(
        json!({"items":items,"hasMore":more,"canStart":can_start}),
    ))
}

async fn respond(
    mut tx: Transaction<'_, Postgres>,
    uid: Uuid,
    id: Uuid,
    _echo: Option<String>,
) -> AppResult<Json<Value>> {
    let item = visible(&mut tx, uid, None, Some(id), 0)
        .await?
        .pop()
        .ok_or_else(missing)?;
    tx.commit().await?;
    #[cfg(test)]
    if let Some(code) = _echo {
        let mut result = item;
        result["testOtp"] = json!(code);
        return Ok(Json(result));
    }
    Ok(Json(item))
}

async fn lock_account(tx: &mut Transaction<'_, Postgres>, uid: Uuid) -> AppResult<String> {
    sqlx::query_scalar(
        r#"SELECT "phoneNumber" FROM users
        WHERE id=$1 AND "isVerified" AND role::text<>'ADMIN' FOR NO KEY UPDATE"#,
    )
    .bind(uid)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(|| AppError::Forbidden("A verified personal account is required".into()))
}

async fn start(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Json(body): Json<Start>,
) -> AppResult<Json<Value>> {
    let from = participant(&user)?;
    let phone = transfer_otp::mobile(&body.phone)?;
    let mut tx = state.db.begin().await?;
    let owner_phone = lock_account(&mut tx, from).await?;
    let (name, kind): (String, String) = sqlx::query_as(
        r#"SELECT name,type::text FROM businesses
        WHERE id=$1 AND "ownerId"=$2 AND status='VERIFIED'
          AND type::text IN ('HIRING','SERVICE','RENTAL','SHOP') FOR UPDATE"#,
    )
    .bind(business)
    .bind(from)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| {
        AppError::Forbidden("Only the owner of a verified business can start a transfer".into())
    })?;
    let recent: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*) FROM business_ownership_transfers
        WHERE "fromOwnerId"=$1 AND "createdAt">statement_timestamp()-INTERVAL '1 hour'"#,
    )
    .bind(from)
    .fetch_one(&mut *tx)
    .await?;
    if recent >= 3 {
        return Err(AppError::TooManyRequests(
            "You can start three transfers per hour. Try again later.".into(),
        ));
    }
    let matches = sqlx::query_scalar::<_, Uuid>(
        r#"SELECT id FROM users
        WHERE "phoneNumber" IN ($1,$2,$3) AND "isVerified" AND role::text<>'ADMIN' LIMIT 2"#,
    )
    .bind(&phone[2..])
    .bind(&phone)
    .bind(format!("+{phone}"))
    .fetch_all(&mut *tx)
    .await?;
    let [to] = matches.as_slice() else {
        return Err(AppError::BadRequest(
            "Enter the mobile number of a registered, verified Gixbee user".into(),
        ));
    };
    let to = *to;
    if to == from || transfer_otp::mobile(&owner_phone)? == phone {
        return Err(AppError::BadRequest(
            "Choose someone other than yourself".into(),
        ));
    }
    expire(&mut tx, from, Some(business)).await?;
    let id: Uuid = sqlx::query_scalar(
        r#"INSERT INTO business_ownership_transfers
        ("businessId","businessName","businessType","fromOwnerId","toOwnerId","expiresAt")
        VALUES ($1,$2,$3,$4,$5,statement_timestamp()+INTERVAL '30 minutes')
        ON CONFLICT DO NOTHING RETURNING id"#,
    )
    .bind(business)
    .bind(name)
    .bind(kind)
    .bind(from)
    .bind(to)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| {
        AppError::Conflict("A transfer is already in progress for this business".into())
    })?;
    let echo = transfer_otp::issue(&state, &mut tx, id, from, to, &owner_phone).await?;
    audit(&mut tx, id, from, "STARTED").await?;
    respond(tx, from, id, echo).await
}

#[derive(sqlx::FromRow)]
#[sqlx(rename_all = "camelCase")]
struct Parties {
    business_id: Uuid,
    business_type: String,
    from_owner_id: Uuid,
    to_owner_id: Uuid,
}

async fn act(
    State(state): State<AppState>,
    user: AuthUser,
    Path((id, action)): Path<(Uuid, String)>,
    body: Option<Json<Input>>,
) -> AppResult<Json<Value>> {
    let uid = participant(&user)?;
    // Participant ids and business type are immutable. Read them first to
    // follow the same account -> business -> dependent row order as creation.
    let parties: Parties = sqlx::query_as(
        r#"SELECT "businessId","businessType","fromOwnerId","toOwnerId"
        FROM business_ownership_transfers WHERE id=$1
        AND ("fromOwnerId"=$2 OR ("toOwnerId"=$2 AND "verifiedAt" IS NOT NULL))"#,
    )
    .bind(id)
    .bind(uid)
    .fetch_optional(&state.db)
    .await?
    .ok_or_else(missing)?;
    let Parties {
        business_id: business,
        business_type: ref kind,
        from_owner_id: from,
        to_owner_id: to,
    } = parties;
    let outgoing = uid == from;
    let action = action.as_str();
    let basic = match (action, kind.as_str()) {
        ("complete", "SERVICE") => {
            crate::master_admin::plan_value(&state.db, "service_basic_limit").await?
        }
        ("complete", "SHOP") => {
            crate::master_admin::plan_value(&state.db, "shop_basic_limit").await?
        }
        ("complete", "RENTAL") => {
            crate::master_admin::plan_value(&state.db, "rental_basic_limit").await?
        }
        _ => 0,
    };
    let mut tx = state.db.begin().await?;
    let phone = lock_account(&mut tx, uid).await?;
    let eligible: Option<bool> = sqlx::query_scalar(
        r#"SELECT "ownerId"=$2 AND status='VERIFIED' AND type::text=$3
        FROM businesses WHERE id=$1 FOR UPDATE"#,
    )
    .bind(business)
    .bind(from)
    .bind(kind)
    .fetch_optional(&mut *tx)
    .await?;
    expire(&mut tx, uid, Some(business)).await?;
    let (status, ready): (String, bool) = sqlx::query_as(
        r#"SELECT status,
        COALESCE("holdUntil"<=statement_timestamp(),FALSE) FROM business_ownership_transfers
        WHERE id=$1 FOR UPDATE"#,
    )
    .bind(id)
    .fetch_one(&mut *tx)
    .await?;
    if status == "EXPIRED" {
        tx.commit().await?;
        return Err(AppError::Conflict(
            "This transfer has expired. Start a new request.".into(),
        ));
    }
    if eligible != Some(true) && !matches!(action, "cancel" | "decline") {
        return Err(AppError::Conflict(
            "This business is no longer eligible for transfer".into(),
        ));
    }

    let mut refresh = Vec::new();
    let next = match (status.as_str(), outgoing, action) {
        ("PENDING_OTP", true, "resend") => {
            let echo = transfer_otp::issue(&state, &mut tx, id, from, to, &phone).await?;
            audit(&mut tx, id, uid, "OTP_RESENT").await?;
            return respond(tx, uid, id, echo).await;
        }
        ("PENDING_OTP", true, "verify") => {
            let code = body.and_then(|Json(input)| input.otp).unwrap_or_default();
            if !transfer_otp::verify(&state, &mut tx, id, from, to, &code).await? {
                audit(&mut tx, id, uid, "OTP_FAILED").await?;
                tx.commit().await?;
                return Err(AppError::BadRequest("Incorrect verification code".into()));
            }
            "PENDING_ACCEPTANCE"
        }
        ("PENDING_ACCEPTANCE", false, "accept") => "HOLD",
        ("PENDING_ACCEPTANCE", false, "decline") => "DECLINED",
        ("PENDING_OTP" | "PENDING_ACCEPTANCE", true, "cancel") | ("HOLD", _, "cancel") => {
            "CANCELLED"
        }
        ("HOLD", false, "complete") => {
            if !ready {
                return Err(AppError::Conflict(
                    "Wait for the 24-hour hold to end before completing the transfer".into(),
                ));
            }
            refresh = super::operators::recipients(&mut tx, business).await?;
            refresh.extend([from, to]);
            complete(&mut tx, &parties, basic).await?;
            "COMPLETED"
        }
        _ => {
            return Err(AppError::Conflict(
                "This action is unavailable. Refresh your transfers.".into(),
            ))
        }
    };
    // Recheck the deadline after waiting for any outstanding work to finish.
    let updated = sqlx::query(r#"UPDATE business_ownership_transfers SET status=$2,
        "otpHash"=NULL,"otpExpiresAt"=NULL,"updatedAt"=statement_timestamp(),
        "verifiedAt"=CASE WHEN $2='PENDING_ACCEPTANCE' THEN statement_timestamp() ELSE "verifiedAt" END,
        "holdUntil"=CASE WHEN $2='HOLD' THEN statement_timestamp()+INTERVAL '24 hours' ELSE "holdUntil" END,
        "expiresAt"=CASE WHEN $2='PENDING_ACCEPTANCE' THEN statement_timestamp()+INTERVAL '24 hours'
                         WHEN $2='HOLD' THEN statement_timestamp()+INTERVAL '7 days' ELSE "expiresAt" END
        WHERE id=$1 AND status=$3 AND "expiresAt">statement_timestamp()"#)
        .bind(id).bind(next).bind(&status).execute(&mut *tx).await?;
    if updated.rows_affected() != 1 {
        return Err(AppError::Conflict("This transfer has expired".into()));
    }
    audit(&mut tx, id, uid, next).await?;
    let message = match next {
        "PENDING_ACCEPTANCE" => "Review a new ownership transfer in Business.",
        "HOLD" => "The recipient accepted. The 24-hour hold has started.",
        "DECLINED" => "The recipient declined the ownership transfer.",
        "CANCELLED" => "The ownership transfer was cancelled.",
        _ => "Business ownership has changed. Review your businesses and team access.",
    };
    if status != "PENDING_OTP" || next == "PENDING_ACCEPTANCE" {
        for target in [from, to] {
            if target != uid || next == "COMPLETED" {
                crate::outbox::notify(&mut tx,id,target,"Business ownership transfer",message,
                    json!({"type":"business_transfer","businessId":business,"transferId":id,"status":next})).await?;
            }
        }
    }
    let result = respond(tx, uid, id, None).await?;
    super::business_changed(&state, business, refresh);
    Ok(result)
}

async fn complete(
    tx: &mut Transaction<'_, Postgres>,
    parties: &Parties,
    basic: i32,
) -> AppResult<()> {
    let Parties {
        business_id: business,
        business_type: ref kind,
        from_owner_id: from,
        to_owner_id: to,
    } = *parties;
    // Services count against the account. Offer and inventory limits apply
    // per business. Live hiring campaigns must settle before handover.
    if kind != "HIRING" {
        let limit = crate::plans::capacity(tx, to, kind).await?.unwrap_or(basic);
        if limit > 0 {
            let (sql, key) = match kind.as_str() {
                "SERVICE" => (
                    r#"SELECT COUNT(*)+1 FROM businesses WHERE "ownerId"=$1
                     AND type='SERVICE' AND status<>'REJECTED' AND "deletedAt" IS NULL"#,
                    to,
                ),
                "RENTAL" => (
                    r#"SELECT COUNT(*) FROM rental_items WHERE "businessId"=$1"#,
                    business,
                ),
                "SHOP" => (
                    r#"SELECT COUNT(*) FROM shop_offers WHERE "businessId"=$1
                   AND "isActive" AND ("endsAt" IS NULL OR "endsAt">NOW())"#,
                    business,
                ),
                _ => return Err(AppError::BadRequest("Unsupported business type".into())),
            };
            let count: i64 = sqlx::query_scalar(sql)
                .bind(key)
                .fetch_one(&mut **tx)
                .await?;
            if count > i64::from(limit) {
                return Err(AppError::Conflict("This business exceeds your current plan limit. Check your plan before completing the transfer.".into()));
            }
        }
    }
    transfer_records::handover(tx, business, from, to, kind).await?;
    // A team selected for the previous owner must not inherit the new owner's documents.
    sqlx::query("DELETE FROM business_verification_assignments WHERE business_id=$1")
        .bind(business)
        .execute(&mut **tx)
        .await?;
    sqlx::query(
        r#"UPDATE business_operators SET status='REMOVED',"updatedAt"=NOW()
        WHERE "businessId"=$1 AND status IN ('ACTIVE','INVITED')"#,
    )
    .bind(business)
    .execute(&mut **tx)
    .await?;
    sqlx::query(
        r#"DELETE FROM business_hall_operators o USING business_halls h
        WHERE o."hallId"=h.id AND h."businessId"=$1"#,
    )
    .bind(business)
    .execute(&mut **tx)
    .await?;
    let changed = sqlx::query(
        r#"UPDATE businesses SET "ownerId"=$2,"operatorIds"=NULL,"updatedAt"=NOW()
        WHERE id=$1 AND "ownerId"=$3"#,
    )
    .bind(business)
    .bind(to)
    .bind(from)
    .execute(&mut **tx)
    .await?;
    if changed.rows_affected() != 1 {
        return Err(AppError::Conflict("Business ownership has changed".into()));
    }
    Ok(())
}
