//! Transfer codes are transaction-scoped and never enter the login OTP store.
use super::{AppError, AppResult, AppState, Uuid};
use hmac::{Hmac, Mac};
use rand::{rngs::OsRng, Rng};
use sha2::Sha256;
use sqlx::{Postgres, Transaction};

const MAX_SENDS: i32 = 3;
const MAX_FAILURES: i32 = 5;

pub(super) fn mobile(phone: &str) -> AppResult<String> {
    let compact: String = phone
        .chars()
        .filter(|c| !matches!(c, ' ' | '-' | '(' | ')'))
        .collect();
    let national = match compact.len() {
        13 => compact.strip_prefix("+91"),
        12 => compact.strip_prefix("91"),
        10 => Some(compact.as_str()),
        _ => None,
    };
    match national {
        Some(number) if number.bytes().all(|c| c.is_ascii_digit()) => Ok(format!("91{number}")),
        _ => Err(AppError::BadRequest(
            "A registered Indian mobile number is required to verify ownership".into(),
        )),
    }
}

fn code_mac(secret: &str, id: Uuid, from: Uuid, to: Uuid, code: &str) -> Hmac<Sha256> {
    let mut mac = Hmac::<Sha256>::new_from_slice(secret.as_bytes())
        .expect("HMAC-SHA256 accepts all key sizes");
    mac.update(b"gixbee.business-ownership-transfer.otp.v1\0");
    mac.update(id.as_bytes());
    mac.update(from.as_bytes());
    mac.update(to.as_bytes());
    mac.update(code.as_bytes());
    mac
}

fn unavailable() -> AppError {
    AppError::ServiceUnavailable(
        "Could not send the ownership verification code. Please try again later.".into(),
    )
}

// Compile the test delivery path out of normal binaries, including debug builds.
#[cfg(test)]
async fn deliver(state: &AppState, _phone: &str, code: String) -> AppResult<Option<String>> {
    let config = &state.config;
    if config.node_env == "test" && !config.is_production && config.allow_otp_echo {
        Ok(Some(code))
    } else {
        Err(unavailable())
    }
}

#[cfg(not(test))]
async fn deliver(state: &AppState, phone: &str, code: String) -> AppResult<Option<String>> {
    use crate::config::is_real_secret;

    let config = &state.config;
    let auth_key = config.msg91_auth_key.as_deref();
    let template = config.msg91_template_id.as_deref();
    if !is_real_secret(auth_key) || !is_real_secret(template) {
        return Err(unavailable());
    }
    crate::auth::send_msg91_otp(
        state,
        phone,
        &code,
        auth_key.ok_or_else(unavailable)?,
        template.ok_or_else(unavailable)?,
    )
    .await?;
    Ok(None)
}

/// The caller supplies the current owner's phone from the locked account.
/// Propagate delivery errors so a failed send rolls back the new challenge.
pub(super) async fn issue(
    state: &AppState,
    tx: &mut Transaction<'_, Postgres>,
    id: Uuid,
    from: Uuid,
    to: Uuid,
    owner_phone: &str,
) -> AppResult<Option<String>> {
    let phone = mobile(owner_phone)?;
    let code = OsRng.gen_range(100_000u32..1_000_000).to_string();
    let digest = code_mac(&state.config.jwt_secret, id, from, to, &code)
        .finalize()
        .into_bytes();
    let changed = sqlx::query(
        r#"UPDATE business_ownership_transfers
           SET "otpHash"=$4, "otpSentAt"=statement_timestamp(),
               "otpExpiresAt"=LEAST("expiresAt",statement_timestamp()+INTERVAL '5 minutes'),
               "otpAttempts"=0, "otpSends"="otpSends"+1, "updatedAt"=statement_timestamp()
           WHERE id=$1 AND "fromOwnerId"=$2 AND "toOwnerId"=$3
             AND status='PENDING_OTP' AND "expiresAt">statement_timestamp()
             AND "otpSends"<$5
             AND ("otpSentAt" IS NULL OR "otpSentAt"<=statement_timestamp()-INTERVAL '1 minute')"#,
    )
    .bind(id)
    .bind(from)
    .bind(to)
    .bind(&digest[..])
    .bind(MAX_SENDS)
    .execute(&mut **tx)
    .await?;
    if changed.rows_affected() == 0 {
        return Err(AppError::TooManyRequests(
            "Wait one minute between codes. Each transfer allows three sends.".into(),
        ));
    }
    deliver(state, &phone, code).await
}

fn expired() -> AppError {
    AppError::BadRequest("Verification code expired. Request another code.".into())
}

/// A mismatch is an ordinary result. The caller must commit that transaction
/// before sending an error response so concurrent guesses share one counter.
pub(super) async fn verify(
    state: &AppState,
    tx: &mut Transaction<'_, Postgres>,
    id: Uuid,
    from: Uuid,
    to: Uuid,
    code: &str,
) -> AppResult<bool> {
    let (digest, attempts): (Option<Vec<u8>>, i32) = sqlx::query_as(
        r#"SELECT "otpHash", "otpAttempts" FROM business_ownership_transfers
           WHERE id=$1 AND "fromOwnerId"=$2 AND "toOwnerId"=$3
             AND status='PENDING_OTP' AND "expiresAt">statement_timestamp()
             AND "otpExpiresAt">statement_timestamp() FOR UPDATE"#,
    )
    .bind(id)
    .bind(from)
    .bind(to)
    .fetch_optional(&mut **tx)
    .await?
    .ok_or_else(expired)?;
    if attempts >= MAX_FAILURES {
        return Err(AppError::TooManyRequests(
            "Too many incorrect attempts. Request a new verification code.".into(),
        ));
    }
    let digest = digest.ok_or_else(expired)?;
    let valid = code.len() == 6
        && code.bytes().all(|c| c.is_ascii_digit())
        && code_mac(&state.config.jwt_secret, id, from, to, code)
            .verify_slice(&digest)
            .is_ok();
    let failures = attempts + i32::from(!valid);
    sqlx::query(
        r#"UPDATE business_ownership_transfers
           SET "otpAttempts"=$2, "otpHash"=CASE WHEN $3 THEN NULL ELSE "otpHash" END,
               "updatedAt"=statement_timestamp()
           WHERE id=$1"#,
    )
    .bind(id)
    .bind(failures)
    .bind(valid || failures >= MAX_FAILURES)
    .execute(&mut **tx)
    .await?;
    Ok(valid)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn transfer_code_is_bound_to_both_accounts_and_the_specific_transfer() {
        let id = Uuid::new_v4();
        let from = Uuid::new_v4();
        let to = Uuid::new_v4();
        let mac = |id, from, to, code| code_mac("test-key", id, from, to, code);
        let tag = mac(id, from, to, "123456").finalize().into_bytes();
        assert!(mac(id, from, to, "123456").verify_slice(&tag).is_ok());
        assert!(mac(id, from, to, "654321").verify_slice(&tag).is_err());
        assert!(mac(id, to, from, "123456").verify_slice(&tag).is_err());
        assert!(mac(id, from, Uuid::new_v4(), "123456")
            .verify_slice(&tag)
            .is_err());
        assert!(mac(Uuid::new_v4(), from, to, "123456")
            .verify_slice(&tag)
            .is_err());
    }

    #[test]
    fn transfer_sms_normalizes_only_supported_phone_formats() {
        for phone in ["9876543210", "919876543210", "+91 (98765) 43210"] {
            assert_eq!(mobile(phone).unwrap(), "919876543210");
        }
        for phone in ["", "123", "+449876543210", "+91987654321x", "98765+43210"] {
            assert!(mobile(phone).is_err());
        }
    }
}
