//! Recoverable removal of verified makeup listings. The same listing id keeps
//! catalogue, calendar, reviews and operator assignments intact on restore.
use super::*;

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let rows = sqlx::query(&format!(
        r#"SELECT {BUSINESS_COLS}, "deletedAt",
           ceil(extract(epoch FROM ("deletedAt" + interval '30 days' - now())) / 86400)::int AS remaining
           FROM businesses WHERE "ownerId"=$1 AND type='SERVICE' AND "eventServices" ? 'MAKEUP'
             AND status='ARCHIVED' AND "deletedAt" > now() - interval '30 days'
           ORDER BY "deletedAt" DESC"#
    ))
    .bind(Uuid::parse_str(&user.user_id)?)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(
        rows.iter()
            .map(|row| {
                let mut business = business_json(row);
                business["deletedAt"] = crate::common::pg::date_json(row, "deletedAt");
                business["remainingDays"] = json!(row.get::<i32, _>("remaining"));
                business
            })
            .collect(),
    ))
}

pub(super) async fn archive(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    change_status(&state, id, Uuid::parse_str(&user.user_id)?, false).await
}

pub(super) async fn restore(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    change_status(&state, id, Uuid::parse_str(&user.user_id)?, true).await
}

async fn change_status(
    state: &AppState,
    id: Uuid,
    owner: Uuid,
    restore: bool,
) -> AppResult<Json<Value>> {
    let mut tx = state.db.begin().await?;
    crate::plans::lock_account(&mut tx, owner).await?;
    let status: String = sqlx::query_scalar(
        r#"SELECT status::text FROM businesses WHERE id=$1 AND "ownerId"=$2
             AND type='SERVICE' AND "eventServices" ? 'MAKEUP'
             AND ("deletedAt" IS NULL OR "deletedAt" > now() - interval '30 days')
           FOR UPDATE"#,
    )
    .bind(id)
    .bind(owner)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Makeup business not found on your account".into()))?;
    let next = match (status.as_str(), restore) {
        ("ARCHIVED", true) => {
            check_service_capacity(&mut tx, owner).await?;
            "VERIFIED"
        }
        ("VERIFIED", false) => {
            transfer_records::check_bookings(&mut tx, id, owner).await?;
            let busy: bool = sqlx::query_scalar(
                r#"SELECT EXISTS(SELECT FROM business_ownership_transfers
                     WHERE "businessId"=$1 AND status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD')
                       AND "expiresAt">now())
                   OR EXISTS(SELECT FROM event_vendor_calendar WHERE "businessId"=$1
                     AND "cancelledAt" IS NULL AND title<>'Unavailable' AND "endAt">now())
                   OR EXISTS(SELECT FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
                     WHERE q."businessId"=$1 AND q.status='OFFERED' AND q."expiresAt">now()
                       AND p."cancelledAt" IS NULL)"#,
            )
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
            if busy {
                return Err(AppError::Conflict("Resolve pending transfers, bookings or open quotes before deleting this business.".into()));
            }
            "ARCHIVED"
        }
        _ => {
            return Err(AppError::Conflict(
                "Business status changed. Refresh and try again.".into(),
            ))
        }
    };
    sqlx::query(
        r#"UPDATE businesses SET status=$2::businesses_status_enum,
          "deletedAt"=CASE WHEN $3 THEN NULL ELSE now() END, "updatedAt"=now() WHERE id=$1"#,
    )
    .bind(id)
    .bind(next)
    .bind(restore)
    .execute(&mut *tx)
    .await?;
    crate::cache::versions::bump_in_tx(&mut tx, crate::cache::versions::Domain::PublicListings)
        .await?;
    let mut recipients = operators::recipients(&mut tx, id).await?;
    recipients.push(owner);
    tx.commit().await?;
    business_changed(state, id, recipients);
    Ok(Json(json!({"id": id, "status": next})))
}
