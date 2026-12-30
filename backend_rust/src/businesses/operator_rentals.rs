//! Staff can manage listing visibility and plan fulfilment. The owner APIs
//! remain the only way to confirm requests, edit terms or settle a rental.
use super::operators::{require_access, Permission};
use super::{AppError, AppResult, AppState, AuthUser};
use axum::{
    extract::{Path, Query, State},
    routing::{get, patch},
    Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

/// Hold the business lock through calendar writes so neither a transfer nor
/// operator revocation can take effect between authorization and the write.
pub(crate) async fn calendar_access(
    conn: &mut sqlx::PgConnection,
    business: Uuid,
    uid: Uuid,
) -> AppResult<Uuid> {
    let owner = sqlx::query_scalar::<_, Uuid>(
        r#"SELECT "ownerId" FROM businesses
           WHERE id=$1 AND type='RENTAL' AND status='VERIFIED' FOR SHARE"#,
    )
    .bind(business)
    .fetch_optional(&mut *conn)
    .await?
    .ok_or_else(|| AppError::Forbidden("A verified rental business is required".into()))?;
    if uid != owner {
        require_access(conn, business, uid, Permission::Rental, false).await?;
    }
    Ok(owner)
}

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route("/{id}/operator-rentals", get(list))
        .route(
            "/{id}/operator-rentals/{item_id}/availability",
            patch(availability),
        )
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "lowercase")]
enum View {
    #[default]
    Items,
    Requests,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Page {
    view: View,
    offset: u32,
}

const PAGE_SIZE: usize = 25;

async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(business): Path<Uuid>,
    Query(page): Query<Page>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    require_access(&mut *tx, business, uid, Permission::Rental, false).await?;

    // Explicit projections keep renter contacts, addresses, payment details
    // and handover/return codes out of the delegated API.
    let sql = match page.view {
        View::Items => {
            r#"SELECT jsonb_build_object('id',i.id,'name',i.name,
                      'quantity',i.quantity,'isAvailable',i."isAvailable")
               FROM rental_items i JOIN businesses b ON b.id=i."businessId"
               WHERE b.id=$1 AND i."ownerId"=b."ownerId"
               ORDER BY i.name,i.id LIMIT $2 OFFSET $3"#
        }
        View::Requests => {
            r#"SELECT jsonb_build_object('name',i.name,'quantity',r.quantity,
                      'startTime',r."startTime" AT TIME ZONE 'UTC',
                      'endTime',r."endTime" AT TIME ZONE 'UTC',
                      'status',r.status,'fulfillment',r.fulfillment)
               FROM rental_reservations r JOIN rental_items i ON i.id=r."itemId"
               JOIN businesses b ON b.id=i."businessId"
               WHERE b.id=$1 AND i."ownerId"=b."ownerId"
                 AND (r.status::text IN ('CONFIRMED','ACTIVE','RETURN_PENDING')
                   OR (r.status::text IN ('PENDING','PENDING_OWNER_CONFIRMATION')
                       AND (r."ownerConfirmationDueAt" IS NULL OR r."ownerConfirmationDueAt">NOW())
                       AND r."endTime" > (NOW() AT TIME ZONE 'UTC')))
               ORDER BY r."startTime",r.id LIMIT $2 OFFSET $3"#
        }
    };
    let mut items: Vec<Value> = sqlx::query_scalar(sql)
        .bind(business)
        .bind((PAGE_SIZE + 1) as i64)
        .bind(i64::from(page.offset))
        .fetch_all(&mut *tx)
        .await?;
    tx.commit().await?;
    let has_more = items.len() > PAGE_SIZE;
    items.truncate(PAGE_SIZE);
    Ok(Json(json!({
        "items": items,
        "hasMore": has_more,
        "previousOffset": page.offset.saturating_sub(PAGE_SIZE as u32)
    })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Availability {
    is_available: bool,
}

async fn availability(
    State(state): State<AppState>,
    user: AuthUser,
    Path((business, item)): Path<(Uuid, Uuid)>,
    Json(change): Json<Availability>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    require_access(&mut *tx, business, uid, Permission::Rental, true).await?;

    // Reserve and owner confirmation both lock the item first. Read holds
    // after obtaining the same lock so a concurrent reservation is visible.
    let (current, ready): (bool, bool) = sqlx::query_as(
        r#"SELECT i."isAvailable", COALESCE(
                   i."pickupLat" BETWEEN -90 AND 90 AND i."pickupLng" BETWEEN -180 AND 180
                   AND (i."pickupLat"<>0 OR i."pickupLng"<>0)
                   AND btrim(i."pickupAddress")<>'' AND i.quantity>0
                   AND (i."availableUntil" IS NULL
                        OR i."availableUntil">=(NOW() AT TIME ZONE 'Asia/Kolkata')::date),false)
           FROM rental_items i JOIN businesses b ON b.id=i."businessId"
           WHERE b.id=$1 AND i.id=$2 AND i."ownerId"=b."ownerId" FOR UPDATE OF i"#,
    )
    .bind(business)
    .bind(item)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Rental item not found".into()))?;
    if current != change.is_available {
        if change.is_available && !ready {
            return Err(AppError::Conflict(
                "Ask the owner to update this listing before making it available".into(),
            ));
        }
        if !change.is_available {
            let pending: bool = sqlx::query_scalar(
                r#"SELECT EXISTS(SELECT 1 FROM rental_reservations WHERE "itemId"=$1 AND (
                       (status::text IN ('TEMP_HOLD','PAYMENT_PENDING')
                        AND ("holdExpiresAt" IS NULL OR "holdExpiresAt">NOW()))
                    OR (status::text IN ('PENDING','PENDING_OWNER_CONFIRMATION')
                        AND ("ownerConfirmationDueAt" IS NULL OR "ownerConfirmationDueAt">NOW())
                        AND "endTime" > (NOW() AT TIME ZONE 'UTC'))))"#,
            )
            .bind(item)
            .fetch_one(&mut *tx)
            .await?;
            if pending {
                return Err(AppError::Conflict(
                    "Wait for pending requests and payment holds to clear before hiding this item"
                        .into(),
                ));
            }
        }
        sqlx::query(
            r#"UPDATE rental_items SET "isAvailable"=$3,"updatedAt"=NOW()
               WHERE "businessId"=$1 AND id=$2"#,
        )
        .bind(business)
        .bind(item)
        .bind(change.is_available)
        .execute(&mut *tx)
        .await?;
        crate::cache::versions::bump_in_tx(&mut tx, crate::cache::versions::Domain::PublicListings)
            .await?;
    }
    tx.commit().await?;
    Ok(Json(json!({"id":item,"isAvailable":change.is_available})))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn operator_input_only_allows_explicit_availability_changes() {
        for value in [true, false] {
            let change: Availability =
                serde_json::from_value(json!({"isAvailable": value})).unwrap();
            assert_eq!(change.is_available, value);
        }
        for invalid in [
            json!({}),
            json!({"isAvailable":"false"}),
            json!({"isAvailable":true,"hourlyRate":1}),
            json!({"isAvailable":false,"businessId":Uuid::new_v4()}),
        ] {
            assert!(serde_json::from_value::<Availability>(invalid).is_err());
        }
    }
}
