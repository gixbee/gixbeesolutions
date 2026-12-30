//! Run under the locked business row, in the transaction that changes ownership.
use super::{AppError, AppResult, Uuid, OFFERS_HALL};
use crate::cache::versions::{bump_in_tx, Domain};
use sqlx::{Postgres, Transaction};

pub(super) async fn handover(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    from: Uuid,
    to: Uuid,
    kind: &str,
) -> AppResult<()> {
    match kind {
        "RENTAL" => rental(tx, business, from, to).await?,
        "HIRING" => hiring(tx, business, from, to).await?,
        "SERVICE" => check_bookings(tx, business, to).await?,
        // A new owner cannot redeem their own outstanding customer coupon.
        "SHOP" => {
            let pending: bool = sqlx::query_scalar(
                r#"SELECT EXISTS(SELECT FROM shop_offer_claims c
                   JOIN shop_offers o ON o.id=c."offerId"
                   WHERE o."businessId"=$1 AND c."customerId"=$2 AND c.coins_charged>0
                     AND c."redeemedAt" IS NULL AND c."cancelledAt" IS NULL
                     AND o."isActive" AND o."createdAt">=shop_day_start()
                     AND (o."endsAt" IS NULL OR o."endsAt">statement_timestamp()))"#,
            )
            .bind(business)
            .bind(to)
            .fetch_one(&mut **tx)
            .await?;
            if pending {
                return Err(AppError::Conflict(
                    "Resolve the recipient’s active coupon before transferring this shop.".into(),
                ));
            }
        }
        _ => return Err(AppError::BadRequest("Unsupported business type".into())),
    }

    // Uploads belong to the uploader. Detach the reference, including any legacy URL.
    // Keep a separate public business number, but never publish the recipient's login.
    let hall: bool = sqlx::query_scalar(&format!(
        r#"UPDATE businesses b SET
           phone = CASE WHEN right(regexp_replace(b.phone, '[^0-9]', '', 'g'), 10)
                           = right(regexp_replace(u."phoneNumber", '[^0-9]', '', 'g'), 10)
                         THEN NULL ELSE b.phone END,
           "documentUrl" = NULL,
           status = CASE WHEN b.type='HIRING' THEN 'NEEDS_CHANGES'::businesses_status_enum
                         WHEN NULLIF(b."documentUrl",'') IS NOT NULL THEN 'PENDING'::businesses_status_enum
                         ELSE b.status END,
           "hiringProfile" = CASE WHEN b.type='HIRING' THEN
              jsonb_strip_nulls(jsonb_build_object(
                 'employerKind', b."hiringProfile"->'employerKind',
                 'industries', b."hiringProfile"->'industries',
                 'companySize', b."hiringProfile"->'companySize',
                 'logoUrl', b."hiringProfile"->'logoUrl',
                 'pinLabel', b."hiringProfile"->'pinLabel',
                 'pinSub', b."hiringProfile"->'pinSub',
                 'reviewNote','Confirm your role and submit your verification details as the new owner.'))
              ELSE b."hiringProfile" END
           FROM users u WHERE b.id=$1 AND b."ownerId"=$2 AND u.id=$2
           RETURNING {OFFERS_HALL}"#,
    ))
    .bind(business)
    .bind(from)
    .fetch_one(&mut **tx)
    .await?;
    if hall {
        crate::halls::audit::bump_hall_caches(tx, business, None).await?;
    }
    bump_in_tx(tx, Domain::PublicListings).await?;
    Ok(())
}

pub(super) async fn check_rental(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    from: Uuid,
) -> AppResult<()> {
    // Reservation creation locks the item. Read obligations in a fresh snapshot
    // after waiting for any concurrent reservation to finish.
    sqlx::query(r#"SELECT id FROM rental_items WHERE "businessId"=$1 ORDER BY id FOR UPDATE"#)
        .bind(business)
        .execute(&mut **tx)
        .await?;
    let (mismatch, booked): (bool, bool) = sqlx::query_as(
        r#"SELECT EXISTS (SELECT 1 FROM rental_items WHERE "businessId"=$1 AND "ownerId"<>$2),
           EXISTS (SELECT 1 FROM rental_items i JOIN rental_reservations r ON r."itemId"=i.id
             WHERE i."businessId"=$1 AND (
               r."priceBreakdown"->>'refundStatus' IN ('REFUND_REQUIRED','REFUND_PENDING')
               OR (r.status NOT IN ('CANCELLED','REJECTED','COMPLETED')
                 AND (r.status NOT IN ('TEMP_HOLD','PAYMENT_PENDING')
                      OR r."holdExpiresAt" IS NULL OR r."holdExpiresAt">NOW()))))
           OR EXISTS (SELECT FROM rental_offline_bookings b JOIN rental_items i ON i.id=b.item_id
              WHERE i."businessId"=$1 AND b.status IN ('CONFIRMED','DISPATCHED'))"#,
    )
    .bind(business)
    .bind(from)
    .fetch_one(&mut **tx)
    .await?;
    if mismatch {
        return Err(AppError::Conflict(
            "Contact support to correct rental inventory ownership.".into(),
        ));
    }
    if booked {
        return Err(AppError::Conflict(
            "Resolve active rental bookings, holds and refunds before continuing.".into(),
        ));
    }
    Ok(())
}

async fn rental(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    from: Uuid,
    to: Uuid,
) -> AppResult<()> {
    check_rental(tx, business, from).await?;
    sqlx::query(
        r#"UPDATE rental_items SET "ownerId"=$3,"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "ownerId"=$2"#,
    )
    .bind(business)
    .bind(from)
    .bind(to)
    .execute(&mut **tx)
    .await?;
    Ok(())
}

async fn hiring(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    from: Uuid,
    to: Uuid,
) -> AppResult<()> {
    // Closed openings stay with their historical employer. Matching settles
    // unused credit to the original employer before it marks a request DELIVERED.
    for lock in [
        r#"SELECT id FROM job_posts WHERE "businessId"=$1 AND "isActive" AND status<>'CLOSED'
           ORDER BY id FOR UPDATE"#,
        r#"SELECT id FROM hiring_requests WHERE "businessId"=$1
           AND status IN ('COLLECTING','GUARANTEE_FAILED','DELIVERED') ORDER BY id FOR UPDATE"#,
    ] {
        sqlx::query(lock).bind(business).execute(&mut **tx).await?;
    }
    let (unsettled, mismatch, applicant): (bool, bool, bool) = sqlx::query_as(
        r#"WITH posts AS (
             SELECT id,"employerId" FROM job_posts
             WHERE "businessId"=$1 AND "isActive" AND status<>'CLOSED'
           ), requests AS (
             SELECT id,"employerId",status FROM hiring_requests
             WHERE "businessId"=$1 AND status IN ('COLLECTING','GUARANTEE_FAILED','DELIVERED')
           )
           SELECT EXISTS (SELECT 1 FROM requests WHERE status<>'DELIVERED')
             OR EXISTS (SELECT 1 FROM payment_orders p WHERE p."userId"=$2
               AND p.purpose='HIRING_MATCH_FEE' AND p.meta->>'businessId'=$1::uuid::text
               AND ((p.status='CREATED' AND p."creditReleasedAt" IS NULL)
                 OR p.status::text IN ('REFUND_REQUIRED','REFUND_PENDING')
                 OR (p.status='CREDITED' AND NOT EXISTS (
                   SELECT 1 FROM hiring_requests WHERE "paymentOrderId"=p.id)))),
             EXISTS (SELECT 1 FROM posts WHERE "employerId"<>$2)
             OR EXISTS (SELECT 1 FROM requests WHERE "employerId"<>$2),
             EXISTS (SELECT 1 FROM posts j JOIN job_applications a ON a."jobPostId"=j.id
               WHERE a."applicantId"=$3 AND a.status IN ('APPLIED','INTERVIEW'))
             OR EXISTS (SELECT 1 FROM requests r JOIN hiring_interests i ON i."requestId"=r.id
               WHERE i."candidateId"=$3 AND i.response='INTERESTED'
                 AND i.decision IN ('PENDING','SHORTLISTED')
                 AND COALESCE(i.progress->>'stage','')<>'WITHDRAWN')"#,
    )
    .bind(business)
    .bind(from)
    .bind(to)
    .fetch_one(&mut **tx)
    .await?;
    if unsettled {
        return Err(AppError::Conflict(
            "Wait for hiring requests, payments and refunds to settle before transferring.".into(),
        ));
    }
    if mismatch {
        return Err(AppError::Conflict(
            "Contact support to correct hiring records before transferring.".into(),
        ));
    }
    if applicant {
        return Err(AppError::Conflict(
            "Resolve the recipient's active job applications before transferring.".into(),
        ));
    }
    // Bind legacy consent to its original recipient before reassigning a
    // delivered request. A subsequent transfer must never replace that ID.
    sqlx::query(
        r#"UPDATE hiring_interests i
           SET progress = coalesce(i.progress, '{}'::jsonb) || jsonb_build_object('sharedWith', $2::uuid)
           FROM hiring_requests r
           WHERE r.id=i."requestId" AND r."businessId"=$1 AND r."employerId"=$2
             AND r.status='DELIVERED' AND i.response='INTERESTED'
             AND i.progress->>'sharedWith' IS NULL"#,
    )
    .bind(business)
    .bind(from)
    .execute(&mut **tx)
    .await?;
    for update in [
        r#"UPDATE job_posts SET "employerId"=$3,"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "employerId"=$2 AND "isActive" AND status<>'CLOSED'"#,
        r#"UPDATE hiring_requests SET "employerId"=$3,"updatedAt"=NOW()
           WHERE "businessId"=$1 AND "employerId"=$2 AND status='DELIVERED'"#,
    ] {
        sqlx::query(update)
            .bind(business)
            .bind(from)
            .bind(to)
            .execute(&mut **tx)
            .await?;
    }
    Ok(())
}

pub(super) async fn check_bookings(
    tx: &mut Transaction<'_, Postgres>,
    business: Uuid,
    recipient: Uuid,
) -> AppResult<()> {
    // Quote actions already lock the business. A completed hall booking can
    // retain a CONFIRMED reservation as part of its historical calendar.
    let (busy, own_quote): (bool, bool) = sqlx::query_as(
        r#"SELECT EXISTS (SELECT 1 FROM event_quotes WHERE "businessId"=$1
             AND (status IN ('CONFIRMED','CANCEL_REQUESTED') OR
               (status='CANCELLED' AND "cancellationRefund">0
                 AND ("customerRefundReceivedAt" IS NULL OR "vendorRefundSentAt" IS NULL))))
           OR EXISTS (SELECT 1 FROM hall_reservations h WHERE h."businessId"=$1
             AND ((h.status='HELD' AND h."expiresAt">NOW())
               OR (h.status='CONFIRMED' AND NOT EXISTS (
                 SELECT 1 FROM event_quotes q WHERE q.id=h."quoteId" AND q.status='COMPLETED')))),
           EXISTS (SELECT 1 FROM event_quotes q JOIN event_plans p ON p.id=q."planId"
             WHERE q."businessId"=$1 AND p."customerId"=$2 AND q.status='OFFERED'
               AND q."expiresAt">statement_timestamp() AND p."cancelledAt" IS NULL
               AND p."startTime">statement_timestamp())"#,
    )
    .bind(business)
    .bind(recipient)
    .fetch_one(&mut **tx)
    .await?;
    if own_quote {
        return Err(AppError::Conflict(
            "Decline the open quote from this business for your event or wait for it to expire before transferring.".into(),
        ));
    }
    if busy {
        return Err(AppError::Conflict(
            "Resolve service bookings, hall holds and cancellation refunds before continuing."
                .into(),
        ));
    }
    Ok(())
}
