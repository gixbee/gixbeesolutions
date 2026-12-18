use std::sync::Arc;
use std::time::{Duration, Instant};

use jsonwebtoken::{encode, Algorithm, EncodingKey, Header};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::sync::Mutex;
use tracing::{error, warn};
use uuid::Uuid;

use crate::config::Config;
use crate::state::AppState;

const FCM_SCOPE: &str = "https://www.googleapis.com/auth/firebase.messaging";

pub(crate) enum PushOutcome {
    Accepted,
    InvalidToken,
    Rejected,
    RetryAfter(u32),
    Expired,
}

#[derive(Clone)]
struct FcmCredentials {
    project_id: String,
    client_email: String,
    private_key: EncodingKey,
}

#[derive(Clone)]
pub struct FcmService {
    credentials: Option<FcmCredentials>,
    http: reqwest::Client,
    token_cache: Arc<Mutex<Option<(String, Instant)>>>,
}

impl FcmService {
    pub fn from_config(config: &Config, http: reqwest::Client) -> Self {
        let credentials = load_credentials(config);
        if credentials.is_none() {
            warn!("Firebase credentials missing — push notifications disabled");
        }
        Self {
            credentials,
            http,
            token_cache: Arc::new(Mutex::new(None)),
        }
    }

    pub fn is_ready(&self) -> bool {
        self.credentials.is_some()
    }

    pub fn diagnostics(&self, config: &Config) -> Value {
        json!({
            "firebaseInitialized": self.is_ready(),
            "credentials": {
                "hasProjectId": config.firebase_project_id.is_some(),
                "hasClientEmail": config.firebase_client_email.is_some(),
                "hasPrivateKey": config.firebase_private_key.is_some(),
                "projectId": config.firebase_project_id.as_deref().unwrap_or("(not set)"),
            }
        })
    }

    pub async fn send_to_user(
        &self,
        state: &AppState,
        user_id: &str,
        title: &str,
        body: &str,
        data: Option<&[(&str, &str)]>,
    ) -> bool {
        let token = match resolve_fcm_token(state, user_id, data.unwrap_or_default()).await {
            Some(t) => t,
            None => {
                warn!("[FCM] No token for user {}", user_id);
                return false;
            }
        };
        let mut fields = data.unwrap_or_default().to_vec();
        fields.push(("recipientId", user_id));
        self.send_to_device(&token, title, body, Some(&fields))
            .await
    }

    pub async fn send_to_users(
        &self,
        state: &AppState,
        user_ids: &[String],
        title: &str,
        body: &str,
        data: Option<&[(&str, &str)]>,
    ) {
        for uid in user_ids {
            self.send_to_user(state, uid, title, body, data).await;
        }
    }

    pub async fn test_push(&self, state: &AppState, user_id: &str) -> Value {
        let mut steps: Vec<String> = Vec::new();
        let token = match resolve_fcm_token(state, user_id, &[]).await {
            Some(t) => {
                steps.push(format!(
                    "token found ({}...)",
                    t.chars().take(20).collect::<String>()
                ));
                t
            }
            None => {
                steps.push("no FCM token — device must call PATCH /auth/fcm-token".into());
                return json!({
                    "success": false,
                    "userId": user_id,
                    "steps": steps,
                    "message": "No FCM token saved for this user",
                });
            }
        };

        if !self.is_ready() {
            steps.push("Firebase not configured".into());
            return json!({
                "success": false,
                "userId": user_id,
                "steps": steps,
                "message": "Firebase credentials missing",
            });
        }

        let ok = self
            .send_to_device(
                &token,
                "FCM Test",
                "If you see this, push notifications are working!",
                Some(&[("type", "test_push")]),
            )
            .await;
        steps.push(if ok {
            "push accepted by Firebase".into()
        } else {
            "push failed".into()
        });
        json!({
            "success": ok,
            "userId": user_id,
            "steps": steps,
            "message": if ok { "Push sent successfully" } else { "Push failed" },
        })
    }

    async fn send_to_device(
        &self,
        fcm_token: &str,
        title: &str,
        body: &str,
        data: Option<&[(&str, &str)]>,
    ) -> bool {
        matches!(
            self.send_tracked_push(fcm_token, title, body, data, None)
                .await,
            PushOutcome::Accepted
        )
    }

    pub(crate) async fn send_tracked_push(
        &self,
        fcm_token: &str,
        title: &str,
        body: &str,
        data: Option<&[(&str, &str)]>,
        expires_at: Option<chrono::DateTime<chrono::Utc>>,
    ) -> PushOutcome {
        let creds = match &self.credentials {
            Some(c) => c,
            None => return PushOutcome::Rejected,
        };
        let access = match self.access_token(creds).await {
            Ok(t) => t,
            Err(e) => {
                error!("[FCM] token fetch failed: {e}");
                return PushOutcome::RetryAfter(5);
            }
        };

        let mut data_map = serde_json::Map::new();
        if let Some(pairs) = data {
            for (k, v) in pairs {
                data_map.insert(k.to_string(), Value::String(v.to_string()));
            }
        }

        let url = format!(
            "https://fcm.googleapis.com/v1/projects/{}/messages:send",
            creds.project_id
        );
        let delivery_id = data_map
            .get("eventId")
            .and_then(Value::as_str)
            .map(str::to_owned);
        let mut payload = json!({
            "message": {
                "token": fcm_token,
                "notification": { "title": title, "body": body },
                "data": data_map,
                "android": {
                    "priority": "HIGH",
                    "notification": {
                        "channel_id": "gixbee_high_importance_v2",
                        "sound": "gixbee_alert",
                        "notification_priority": "PRIORITY_MAX"
                    }
                },
                "apns": {
                    "headers": { "apns-priority": "10" },
                    "payload": {
                        "aps": {
                            "sound": "gixbee_alert.wav",
                            "badge": 1,
                            "content-available": 1
                        }
                    }
                }
            }
        });
        if let Some(id) = delivery_id {
            payload["message"]["android"]["notification"]["tag"] = json!(&id);
            payload["message"]["apns"]["headers"]["apns-collapse-id"] = json!(id);
        }
        if let Some(expires_at) = expires_at {
            let remaining = (expires_at - chrono::Utc::now()).num_seconds();
            if remaining <= 0 {
                return PushOutcome::Expired;
            }
            payload["message"]["android"]["ttl"] = json!(format!("{remaining}s"));
            payload["message"]["apns"]["headers"]["apns-expiration"] =
                json!(expires_at.timestamp().to_string());
        }

        let resp = self
            .http
            .post(&url)
            .bearer_auth(access)
            .json(&payload)
            .timeout(Duration::from_secs(8))
            .send()
            .await;
        match resp {
            Ok(r) if r.status().is_success() => PushOutcome::Accepted,
            Ok(r) => {
                let status = r.status();
                let retry_after = r
                    .headers()
                    .get("retry-after")
                    .and_then(|v| v.to_str().ok())
                    .and_then(|value| {
                        value.parse::<u32>().ok().or_else(|| {
                            chrono::DateTime::parse_from_rfc2822(value)
                                .ok()
                                .map(|date| {
                                    (date.timestamp() - chrono::Utc::now().timestamp())
                                        .clamp(0, 86_400) as u32
                                })
                        })
                    })
                    .unwrap_or(0);
                let body: Value = r.json().await.unwrap_or(Value::Null);
                let unregistered = body
                    .pointer("/error/details")
                    .and_then(Value::as_array)
                    .is_some_and(|details| {
                        details
                            .iter()
                            .any(|detail| detail["errorCode"].as_str() == Some("UNREGISTERED"))
                    });
                error!(%status, "[FCM] send failed");
                if unregistered {
                    PushOutcome::InvalidToken
                } else if status.as_u16() == 429 {
                    PushOutcome::RetryAfter(retry_after.max(60))
                } else if status.is_server_error() || status.as_u16() == 408 {
                    PushOutcome::RetryAfter(retry_after.max(5))
                } else {
                    PushOutcome::Rejected
                }
            }
            Err(e) => {
                error!("[FCM] HTTP error: {e}");
                PushOutcome::RetryAfter(5)
            }
        }
    }

    async fn access_token(&self, creds: &FcmCredentials) -> Result<String, String> {
        {
            let guard = self.token_cache.lock().await;
            if let Some((token, exp)) = guard.as_ref() {
                if Instant::now() < *exp {
                    return Ok(token.clone());
                }
            }
        }

        let now = chrono::Utc::now().timestamp();
        let claims = json!({
            "iss": creds.client_email,
            "scope": FCM_SCOPE,
            "aud": "https://oauth2.googleapis.com/token",
            "iat": now,
            "exp": now + 3600,
        });
        let jwt = encode(&Header::new(Algorithm::RS256), &claims, &creds.private_key)
            .map_err(|e| e.to_string())?;

        let resp = self
            .http
            .post("https://oauth2.googleapis.com/token")
            .form(&[
                ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
                ("assertion", &jwt),
            ])
            .timeout(Duration::from_secs(6))
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !resp.status().is_success() {
            return Err(resp.text().await.unwrap_or_default());
        }
        let body: TokenResponse = resp.json().await.map_err(|e| e.to_string())?;
        let expires = Instant::now() + Duration::from_secs(body.expires_in.saturating_sub(60));
        let mut guard = self.token_cache.lock().await;
        *guard = Some((body.access_token.clone(), expires));
        Ok(body.access_token)
    }
}

#[derive(Deserialize)]
struct TokenResponse {
    access_token: String,
    expires_in: u64,
}

#[derive(Deserialize)]
struct ServiceAccountJson {
    project_id: String,
    client_email: String,
    private_key: String,
}

fn load_credentials(config: &Config) -> Option<FcmCredentials> {
    if let Some(path) = &config.firebase_key_path {
        match std::fs::read_to_string(path) {
            Ok(raw) => match serde_json::from_str::<ServiceAccountJson>(&raw) {
                Ok(sa) => {
                    if let Some(creds) =
                        build_credentials(&sa.project_id, &sa.client_email, &sa.private_key)
                    {
                        return Some(creds);
                    }
                    warn!("Firebase key file at {path} has an unreadable private key");
                }
                Err(e) => warn!("Firebase key file at {path} is not a service account JSON: {e}"),
            },
            Err(e) => warn!("Firebase key file at {path} could not be read: {e}"),
        }
    }
    match (
        config.firebase_project_id.as_deref(),
        config.firebase_client_email.as_deref(),
        config.firebase_private_key.as_deref(),
    ) {
        (Some(project_id), Some(client_email), Some(private_key)) => {
            if let Some(creds) = build_credentials(project_id, client_email, private_key) {
                return Some(creds);
            }
            warn!("FIREBASE_PRIVATE_KEY env var is not a valid PEM key");
        }
        _ => {}
    }
    None
}

fn build_credentials(
    project_id: &str,
    client_email: &str,
    private_key: &str,
) -> Option<FcmCredentials> {
    if project_id.trim().is_empty() || project_id.contains("placeholder") {
        warn!("Firebase project_id is missing or a placeholder");
        return None;
    }
    let pem = private_key.replace("\\n", "\n");
    let key = match EncodingKey::from_rsa_pem(pem.as_bytes()) {
        Ok(k) => k,
        Err(e) => {
            warn!("Firebase private key PEM parse failed: {e}");
            return None;
        }
    };
    Some(FcmCredentials {
        project_id: project_id.to_string(),
        client_email: client_email.to_string(),
        private_key: key,
    })
}

async fn resolve_fcm_token(
    state: &AppState,
    user_id: &str,
    data: &[(&str, &str)],
) -> Option<String> {
    let uid = Uuid::parse_str(user_id).ok()?;
    let field = |key: &str| data.iter().find_map(|(k, v)| (*k == key).then_some(*v));
    let booking = field("bookingId").and_then(|v| Uuid::parse_str(v).ok());
    sqlx::query_scalar::<_, Option<String>>(
        r#"SELECT "fcmToken" FROM users WHERE id = $1
        AND NOT user_access_blocked($1, COALESCE(
          (SELECT CASE WHEN "customerId"=$1 THEN 'instant_help' ELSE 'earn_hourly' END
           FROM bookings WHERE id=$2 AND type='INSTANT'),
          user_notification_scope($3,$4)))"#,
    )
    .bind(uid)
    .bind(booking)
    .bind(field("type"))
    .bind(field("audience"))
    .fetch_optional(&state.db)
    .await
    .ok()
    .flatten()
    .flatten()
}
