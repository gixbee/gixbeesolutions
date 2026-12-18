use sqlx::{Postgres, Transaction};
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::state::AppState;

const JOB_CREDIT_PER_ACCEPT_KEY: &str = "job_credit_per_accept";
const JOB_CREDIT_PER_ACCEPT_FALLBACK: i32 = 15;

pub async fn get_credits_per_accept(state: &AppState) -> i32 {
    let raw: Option<String> = sqlx::query_scalar(
        r#"SELECT value FROM master_entries
           WHERE type::text = 'CONFIGURATION' AND label = $1 AND "isActive" = true
           LIMIT 1"#,
    )
    .bind(JOB_CREDIT_PER_ACCEPT_KEY)
    .fetch_optional(&state.db)
    .await
    .ok()
    .flatten();

    match raw {
        Some(s) => {
            let trimmed = s.trim();
            if trimmed.is_empty() {
                return JOB_CREDIT_PER_ACCEPT_FALLBACK;
            }
            trimmed
                .parse::<i32>()
                .ok()
                .filter(|n| *n >= 0)
                .unwrap_or(JOB_CREDIT_PER_ACCEPT_FALLBACK)
        }
        None => JOB_CREDIT_PER_ACCEPT_FALLBACK,
    }
}

/// Deduct pack credits on accept. Returns remaining balance after deduction.
pub async fn consume_credit(
    state: &AppState,
    tx: &mut Transaction<'_, Postgres>,
    user_id: Uuid,
    booking_id: Uuid,
) -> AppResult<i32> {
    let cost = get_credits_per_accept(state).await;
    consume_at_cost(tx, user_id, booking_id, cost).await
}

pub(crate) async fn consume_at_cost(
    tx: &mut Transaction<'_, Postgres>,
    user_id: Uuid,
    booking_id: Uuid,
    cost: i32,
) -> AppResult<i32> {
    if cost == 0 {
        let balance =
            sqlx::query_scalar::<_, i32>(r#"SELECT balance FROM job_credits WHERE "userId" = $1"#)
                .bind(user_id)
                .fetch_optional(&mut **tx)
                .await?
                .unwrap_or(0);
        return Ok(balance);
    }

    let balance = sqlx::query_scalar::<_, i32>(
        r#"SELECT balance FROM job_credits WHERE "userId" = $1 FOR UPDATE"#,
    )
    .bind(user_id)
    .fetch_optional(&mut **tx)
    .await?
    .unwrap_or(0);

    if balance < cost {
        return Err(AppError::BadRequest(
            "No job credits left. Buy a pack to continue.".into(),
        ));
    }

    let new_balance = balance - cost;
    sqlx::query(r#"UPDATE job_credits SET balance = $1 WHERE "userId" = $2"#)
        .bind(new_balance)
        .bind(user_id)
        .execute(&mut **tx)
        .await?;

    sqlx::query(
        r#"INSERT INTO credit_transactions (id, "userId", delta, reason, "bookingId")
           VALUES ($1, $2, $3, 'JOB_ACCEPTED', $4)"#,
    )
    .bind(Uuid::new_v4())
    .bind(user_id)
    .bind(-cost)
    .bind(booking_id)
    .execute(&mut **tx)
    .await?;

    Ok(new_balance)
}

/// Call with the booking locked. A worker can be assigned more than once,
/// so refund only the outstanding debit, including prior admin reversals.
pub async fn refund_credit(
    tx: &mut Transaction<'_, Postgres>,
    user_id: Uuid,
    booking_id: Uuid,
    reason: &str,
) -> AppResult<()> {
    let amount = sqlx::query_scalar::<_, i32>(
        r#"SELECT greatest(-coalesce(sum(delta), 0), 0)::int
           FROM credit_transactions
           WHERE "userId" = $1 AND "bookingId"::text = $2 AND reason <> 'PURCHASE'"#,
    )
    .bind(user_id)
    .bind(booking_id.to_string())
    .fetch_one(&mut **tx)
    .await?;
    if amount == 0 {
        return Ok(());
    }
    sqlx::query(
        r#"UPDATE job_credits SET balance = balance + $1 WHERE "userId" = $2 RETURNING balance"#,
    )
    .bind(amount)
    .bind(user_id)
    .fetch_one(&mut **tx)
    .await?;
    sqlx::query(
        r#"INSERT INTO credit_transactions (id, "userId", delta, reason, "bookingId")
           VALUES ($1, $2, $3, $4::text::credit_transactions_reason_enum, $5)"#,
    )
    .bind(Uuid::new_v4())
    .bind(user_id)
    .bind(amount)
    .bind(reason)
    .bind(booking_id)
    .execute(&mut **tx)
    .await?;
    Ok(())
}
