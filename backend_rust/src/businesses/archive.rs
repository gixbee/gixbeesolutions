//! Recoverable removal of verified shop, rental and makeup listings. The same listing id keeps
//! catalogue, calendar, reviews and operator assignments intact on restore.
use super::*;

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let rows = sqlx::query(&format!(
        r#"SELECT {BUSINESS_COLS}, "deletedAt",
           CASE WHEN type='SHOP' THEN (
             SELECT jsonb_build_object(
               'offers',count(DISTINCT o.id), 'coupons',count(c.id),
               'refunds',count(c.id) FILTER (WHERE c.coins_refunded > 0))
             FROM shop_offers o LEFT JOIN shop_offer_claims c ON c."offerId"=o.id
             WHERE o."businessId"=businesses.id
           ) END AS kept,
           ceil(extract(epoch FROM ("deletedAt" + interval '30 days' - now())) / 86400)::int AS remaining
           FROM businesses WHERE "ownerId"=$1
             AND (type IN ('SHOP','RENTAL') OR (type='SERVICE' AND "eventServices" ? 'MAKEUP'))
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
                if let Some(kept) = row.get::<Option<Value>, _>("kept") {
                    business["kept"] = kept;
                }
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
    let (status, kind): (String, String) = sqlx::query_as(
        r#"SELECT status::text, type::text FROM businesses WHERE id=$1 AND "ownerId"=$2
             AND (type IN ('SHOP','RENTAL') OR (type='SERVICE' AND "eventServices" ? 'MAKEUP'))
             AND (("deletedAt" IS NULL AND NOT $3)
                  OR ($3 AND "deletedAt" > now() - interval '30 days'))
           FOR UPDATE"#,
    )
    .bind(id)
    .bind(owner)
    .bind(restore)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| {
        AppError::NotFound("Business is unavailable or its restore period has expired".into())
    })?;
    let next = match (status.as_str(), restore) {
        ("ARCHIVED", true) => {
            if kind == "SERVICE" {
                check_service_capacity(&mut tx, owner).await?;
            }
            "VERIFIED"
        }
        ("VERIFIED", false) if kind == "RENTAL" => {
            transfer_records::check_rental(&mut tx, id, owner).await?;
            let transferring: bool = sqlx::query_scalar(
                r#"SELECT EXISTS(SELECT FROM business_ownership_transfers
                     WHERE "businessId"=$1 AND status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD')
                       AND "expiresAt">now())"#,
            )
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
            if transferring {
                return Err(AppError::Conflict(
                    "Resolve pending ownership transfers before deleting this business.".into(),
                ));
            }
            "ARCHIVED"
        }
        ("VERIFIED", false) if kind == "SHOP" => {
            // The shop lock also serializes customer claims. Never strand a
            // customer who has paid for a coupon that can still be used.
            let busy: bool = sqlx::query_scalar(
                r#"SELECT EXISTS(SELECT FROM business_ownership_transfers
                     WHERE "businessId"=$1 AND status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD')
                       AND "expiresAt">now())
                   OR EXISTS(SELECT FROM shop_offers o JOIN shop_offer_claims c ON c."offerId"=o.id
                     WHERE o."businessId"=$1 AND c."redeemedAt" IS NULL AND c."cancelledAt" IS NULL
                       AND o."claimMode"='CLAIM' AND o."isActive" AND o."createdAt">=shop_day_start()
                       AND (o."endsAt" IS NULL OR o."endsAt">now()))"#,
            )
            .bind(id)
            .fetch_one(&mut *tx)
            .await?;
            if busy {
                return Err(AppError::Conflict(
                    "Resolve pending transfers and active coupon claims before deleting this shop."
                        .into(),
                ));
            }
            "ARCHIVED"
        }
        ("VERIFIED", false) => {
            transfer_records::check_bookings(&mut tx, id, owner).await?;
            let busy: bool = sqlx::query_scalar(
                r#"SELECT EXISTS(SELECT FROM business_ownership_transfers
                     WHERE "businessId"=$1 AND status IN ('PENDING_OTP','PENDING_ACCEPTANCE','HOLD')
                       AND "expiresAt">now())
                   OR EXISTS(SELECT FROM event_active_vendor_calendar WHERE "businessId"=$1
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
