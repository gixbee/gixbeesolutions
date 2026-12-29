use axum::Json;
use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use sqlx::Row;
use tracing::info;
use uuid::Uuid;

use crate::{
    error::{AppError, AppResult},
    state::AppState,
};

use super::{
    razorpay_configured, razorpay_receipt_prefix, PURPOSE_EXTRA_JOB_TYPE, PURPOSE_HIRING_MATCH,
    PURPOSE_LATE_CANCEL, PURPOSE_PERIOD_FEE, PURPOSE_RENTAL_ADVANCE, PURPOSE_RENTAL_SETTLEMENT,
};

pub(crate) async fn create_razorpay_order(
    state: &AppState,
    user_id: &str,
    purpose: &str,
    rupees: i32,
    mut meta: Option<Value>,
) -> AppResult<Json<Value>> {
    if !razorpay_configured(state) {
        return Err(AppError::BadRequest(
            "Online payment is not available yet — payment gateway is not configured on the server.".into(),
        ));
    }

    let key_id = state.config.razorpay_key_id.as_deref().unwrap_or("");
    let key_secret = state.config.razorpay_key_secret.as_deref().unwrap_or("");
    let receipt_prefix = razorpay_receipt_prefix(purpose);

    let uid = Uuid::parse_str(user_id)?;
    let hiring_basic = if purpose == PURPOSE_HIRING_MATCH {
        Some(crate::master_admin::plan_value(&state.db, "hiring_basic_limit").await?)
    } else {
        None
    };

    // 1) Short transaction: reserve intent / resume existing checkout. No HTTP here.
    let mut tx = state.db.begin().await?;
    let lock_sql = if [
        PURPOSE_HIRING_MATCH,
        PURPOSE_EXTRA_JOB_TYPE,
        crate::plans::PURPOSE,
    ]
    .contains(&purpose)
    {
        "SELECT id FROM users WHERE id=$1 FOR UPDATE"
    } else {
        "SELECT id FROM users WHERE id=$1 FOR NO KEY UPDATE"
    };
    sqlx::query(lock_sql).bind(uid).fetch_one(&mut *tx).await?;
    if matches!(purpose, super::PURPOSE_SHOP | super::PURPOSE_SERVICE) {
        meta =
            Some(super::subscription::prepare(&mut tx, uid, purpose, meta.as_ref(), rupees).await?);
    }
    let hiring = if let Some(basic) = hiring_basic {
        let details = meta
            .as_mut()
            .filter(|value| value.is_object())
            .ok_or_else(|| AppError::BadRequest("Hiring business is required".into()))?;
        let business = crate::matching::lock_hiring_business(&mut tx, uid, details).await?;
        details["businessId"] = json!(business);
        Some((business, basic))
    } else {
        None
    };

    if [
        PURPOSE_HIRING_MATCH,
        PURPOSE_EXTRA_JOB_TYPE,
        crate::plans::PURPOSE,
    ]
    .contains(&purpose)
    {
        let existing = sqlx::query(
            r#"SELECT id, "razorpayOrderId", amount, meta FROM payment_orders WHERE "userId"=$1
            AND purpose::text=$2 AND status='CREATED' AND "creditReleasedAt" IS NULL
            AND (meta-'fee'-'creditApplied'-'durationDays')=($3::jsonb-'fee'-'creditApplied'-'durationDays')
            AND ($2 <> 'PLATFORM_PLAN' OR amount=$4)
            ORDER BY "createdAt" DESC LIMIT 1"#,
        )
        .bind(uid)
        .bind(purpose)
        .bind(&meta)
        .bind(rupees)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some(existing) = existing {
            if let Some(order_id) = existing
                .try_get::<Option<String>, _>("razorpayOrderId")
                .ok()
                .flatten()
            {
                let due = existing.get::<rust_decimal::Decimal, _>("amount");
                let saved: Value = existing.get("meta");
                tx.commit().await?;
                let mut order = json!({
                    "orderId": order_id,
                    "amount": rust_decimal::prelude::ToPrimitive::to_i64(&(due * rust_decimal::Decimal::from(100))),
                    "amountDue": rust_decimal::prelude::ToPrimitive::to_i32(&due),
                    "creditApplied": saved["creditApplied"],
                    "currency": "INR",
                    "keyId": key_id,
                    "paymentOrderId": existing.get::<Uuid, _>("id"),
                    "resumed": true,
                });
                if purpose == PURPOSE_HIRING_MATCH {
                    order["fee"] = saved["fee"].clone();
                }
                return Ok(Json(order));
            }
            // Intent exists without provider id — reuse it below.
            let intent_id: Uuid = existing.get("id");
            let saved: Value = existing.get("meta");
            let due: rust_decimal::Decimal = existing.get("amount");
            let saved_rupees = rust_decimal::prelude::ToPrimitive::to_i32(&due)
                .filter(|amount| *amount > 0 && rust_decimal::Decimal::from(*amount) == due)
                .ok_or_else(|| AppError::Conflict("Invalid saved payment amount".into()))?;
            if let Some((business, basic)) = hiring {
                crate::plans::check_hiring_limit(&mut tx, uid, business, basic).await?;
                let balance: rust_decimal::Decimal = sqlx::query_scalar(
                    r#"SELECT "hiringCreditBalance" FROM users WHERE id=$1 FOR UPDATE"#,
                )
                .bind(uid)
                .fetch_one(&mut *tx)
                .await?;
                let reserved =
                    crate::matching::reserved_hiring_credit(&mut *tx, uid, Some(intent_id)).await?;
                let applied = saved["creditApplied"].as_i64().unwrap_or(0);
                if balance - reserved < rust_decimal::Decimal::from(applied) {
                    return Err(AppError::Conflict(
                        "Hiring credit changed. Refresh the payment quote.".into(),
                    ));
                }
            }
            tx.commit().await?;
            let Json(mut order) = attach_razorpay_order(
                state,
                intent_id,
                user_id,
                purpose,
                saved_rupees,
                key_id,
                key_secret,
                receipt_prefix,
            )
            .await?;
            if purpose == PURPOSE_HIRING_MATCH {
                order["fee"] = saved["fee"].clone();
                order["amountDue"] = json!(saved_rupees);
                order["creditApplied"] = saved["creditApplied"].clone();
            }
            return Ok(Json(order));
        }
    }

    if matches!(
        purpose,
        PURPOSE_PERIOD_FEE
            | PURPOSE_LATE_CANCEL
            | PURPOSE_RENTAL_ADVANCE
            | PURPOSE_RENTAL_SETTLEMENT
            | super::PURPOSE_SHOP
            | super::PURPOSE_SHOP_COINS
            | super::PURPOSE_SERVICE
    ) {
        let existing = sqlx::query(
            r#"SELECT id, "razorpayOrderId" FROM payment_orders
               WHERE "userId"=$1 AND purpose::text=$2 AND amount=$3
                 AND meta IS NOT DISTINCT FROM $4::jsonb AND status='CREATED'
                 AND "createdAt">NOW()-INTERVAL '24 hours'
               ORDER BY "createdAt" DESC LIMIT 1"#,
        )
        .bind(uid)
        .bind(purpose)
        .bind(rupees)
        .bind(&meta)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some(existing) = existing {
            if let Some(order_id) = existing
                .try_get::<Option<String>, _>("razorpayOrderId")
                .ok()
                .flatten()
            {
                tx.commit().await?;
                return Ok(Json(json!({
                    "orderId": order_id,
                    "amount": rupees * 100,
                    "currency": "INR",
                    "keyId": key_id,
                    "paymentOrderId": existing.get::<Uuid, _>("id"),
                    "resumed": true,
                })));
            }
            let intent_id: Uuid = existing.get("id");
            tx.commit().await?;
            return attach_razorpay_order(
                state,
                intent_id,
                user_id,
                purpose,
                rupees,
                key_id,
                key_secret,
                receipt_prefix,
            )
            .await;
        }
    }

    if let Some((business, basic)) = hiring {
        crate::plans::check_hiring_limit(&mut tx, uid, business, basic).await?;
        let balance: rust_decimal::Decimal =
            sqlx::query_scalar(r#"SELECT "hiringCreditBalance" FROM users WHERE id=$1 FOR UPDATE"#)
                .bind(uid)
                .fetch_one(&mut *tx)
                .await?;
        let reserved = crate::matching::reserved_hiring_credit(&mut *tx, uid, None).await?;
        let applied = meta
            .as_ref()
            .and_then(|v| v.get("creditApplied"))
            .and_then(Value::as_i64)
            .unwrap_or(0);
        if balance - reserved < rust_decimal::Decimal::from(applied) {
            return Err(AppError::Conflict(
                "Hiring credit changed. Refresh the payment quote.".into(),
            ));
        }
    }

    let intent_id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO payment_orders (id, "userId", purpose, amount, status, "razorpayOrderId", meta)
           VALUES ($1, $2, $3::payment_orders_purpose_enum, $4, 'CREATED', NULL, $5)"#,
    )
    .bind(intent_id)
    .bind(uid)
    .bind(purpose)
    .bind(rupees)
    .bind(&meta)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;

    attach_razorpay_order(
        state,
        intent_id,
        user_id,
        purpose,
        rupees,
        key_id,
        key_secret,
        receipt_prefix,
    )
    .await
}

async fn attach_razorpay_order(
    state: &AppState,
    intent_id: Uuid,
    user_id: &str,
    purpose: &str,
    rupees: i32,
    key_id: &str,
    key_secret: &str,
    receipt_prefix: &str,
) -> AppResult<Json<Value>> {
    // Recover if a previous attempt already attached a provider order.
    if let Some(existing) = sqlx::query_scalar::<_, String>(
        r#"SELECT "razorpayOrderId" FROM payment_orders
           WHERE id=$1 AND status='CREATED' AND "razorpayOrderId" IS NOT NULL"#,
    )
    .bind(intent_id)
    .fetch_optional(&state.db)
    .await?
    {
        return Ok(Json(json!({
            "orderId": existing,
            "amount": rupees * 100,
            "currency": "INR",
            "keyId": key_id,
            "paymentOrderId": intent_id,
            "resumed": true,
        })));
    }

    let receipt = format!("{}_{}", receipt_prefix, intent_id.simple());
    let auth = STANDARD.encode(format!("{}:{}", key_id, key_secret));
    let res = state
        .http
        .post("https://api.razorpay.com/v1/orders")
        .timeout(std::time::Duration::from_secs(20))
        .header("Authorization", format!("Basic {}", auth))
        .json(&json!({
            "amount": rupees * 100,
            "currency": "INR",
            "receipt": receipt,
            "notes": {
                "gixbeeUserId": user_id,
                "purpose": purpose,
                "gixbeePaymentOrderId": intent_id.to_string(),
            },
        }))
        .send()
        .await;
    let created = match res {
        Ok(response) if response.status().is_success() => response.json::<Value>().await.ok(),
        _ => None,
    };
    let order = match created.filter(|order| order["id"].as_str().is_some()) {
        Some(order) => order,
        None => {
            let response = state
                .http
                .get("https://api.razorpay.com/v1/orders")
                .basic_auth(key_id, Some(key_secret))
                .query(&[("receipt", receipt.as_str())])
                .timeout(std::time::Duration::from_secs(8))
                .send()
                .await
                .and_then(|r| r.error_for_status())
                .map_err(|_| {
                    AppError::ServiceUnavailable(
                        "Checkout recovery is temporarily unavailable".into(),
                    )
                })?;
            let result: Value = response.json().await.map_err(|_| {
                AppError::ServiceUnavailable("Invalid checkout recovery response".into())
            })?;
            result["items"]
                .as_array()
                .and_then(|items| {
                    items.iter().find(|order| {
                        order["receipt"].as_str() == Some(receipt.as_str())
                            && order["amount"].as_i64() == Some(i64::from(rupees) * 100)
                            && order["currency"].as_str() == Some("INR")
                    })
                })
                .cloned()
                .ok_or_else(|| {
                    AppError::ServiceUnavailable(
                        "Could not confirm the checkout yet. Please retry shortly.".into(),
                    )
                })?
        }
    };
    let razorpay_order_id = order
        .get("id")
        .and_then(|v| v.as_str())
        .ok_or_else(|| AppError::Internal("Razorpay order id missing".into()))?
        .to_string();

    // 2) Short transaction: attach provider id (idempotent if webhook/reconcile raced).
    let mut tx = state.db.begin().await?;
    let attached = sqlx::query(
        r#"UPDATE payment_orders
           SET "razorpayOrderId" = $2, "updatedAt" = NOW()
           WHERE id = $1 AND status = 'CREATED'
             AND ("razorpayOrderId" IS NULL OR "razorpayOrderId" = $2)"#,
    )
    .bind(intent_id)
    .bind(&razorpay_order_id)
    .execute(&mut *tx)
    .await?;
    if attached.rows_affected() == 0 {
        let current: Option<String> =
            sqlx::query_scalar(r#"SELECT "razorpayOrderId" FROM payment_orders WHERE id=$1"#)
                .bind(intent_id)
                .fetch_optional(&mut *tx)
                .await?
                .flatten();
        tx.commit().await?;
        if let Some(existing) = current {
            return Ok(Json(json!({
                "orderId": existing,
                "amount": rupees * 100,
                "currency": "INR",
                "keyId": key_id,
                "paymentOrderId": intent_id,
                "resumed": true,
            })));
        }
        return Err(AppError::Conflict(
            "Checkout changed. Refresh and try again.".into(),
        ));
    }
    tx.commit().await?;

    info!(
        "[Razorpay] order {} attached to intent {} — ₹{} {} for {}",
        razorpay_order_id, intent_id, rupees, purpose, user_id
    );

    Ok(Json(json!({
        "orderId": razorpay_order_id,
        "amount": rupees * 100,
        "currency": "INR",
        "keyId": key_id,
        "paymentOrderId": intent_id,
    })))
}
