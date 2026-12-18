use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
    Json,
};
use serde::Serialize;
use serde_json::json;
use thiserror::Error;

/// Attached to failed HTTP responses so api_logging_middleware can persist the
/// real server error without logging every successful request.
#[derive(Clone, Debug)]
pub struct ApiFailureLog {
    pub message: String,
    pub detail: Option<String>,
    /// Overrides the default API/AUTH type when set (e.g. DB for sqlx failures).
    pub log_type: Option<String>,
}

#[derive(Debug, Error)]
pub enum AppError {
    #[error("{0}")]
    BadRequest(String),
    #[error("{0}")]
    Unauthorized(String),
    #[error("{0}")]
    Forbidden(String),
    #[error("Access restricted")]
    AccessRestricted(&'static str),
    #[error("{0}")]
    NotFound(String),
    #[error("{0}")]
    Conflict(String),
    #[error("{0}")]
    TooManyRequests(String),
    #[error("{0}")]
    ServiceUnavailable(String),
    #[error("{0}")]
    Internal(String),
    #[error(transparent)]
    Sqlx(#[from] sqlx::Error),
    #[error(transparent)]
    Anyhow(#[from] anyhow::Error),
}

#[derive(Serialize)]
struct ErrorEnvelope {
    #[serde(skip_serializing_if = "Option::is_none")]
    code: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    scope: Option<&'static str>,
    statusCode: u16,
    error: String,
    message: serde_json::Value,
    path: String,
    timestamp: String,
}

impl AppError {
    fn restricted_scope(&self) -> Option<&'static str> {
        match self {
            Self::AccessRestricted(scope) => Some(*scope),
            _ => None,
        }
    }

    fn status_and_error(&self) -> (StatusCode, String, serde_json::Value) {
        match self {
            AppError::BadRequest(m) => (StatusCode::BAD_REQUEST, "Bad Request".into(), json!(m)),
            AppError::Unauthorized(m) => {
                (StatusCode::UNAUTHORIZED, "Unauthorized".into(), json!(m))
            }
            AppError::Forbidden(m) => (StatusCode::FORBIDDEN, "Forbidden".into(), json!(m)),
            AppError::AccessRestricted(_) => (
                StatusCode::FORBIDDEN,
                "Forbidden".into(),
                json!("Access is restricted. Please contact Gixbee support for help."),
            ),
            AppError::NotFound(m) => (StatusCode::NOT_FOUND, "Not Found".into(), json!(m)),
            AppError::Conflict(m) => (StatusCode::CONFLICT, "Conflict".into(), json!(m)),
            AppError::TooManyRequests(m) => (
                StatusCode::TOO_MANY_REQUESTS,
                "Too Many Requests".into(),
                json!(m),
            ),
            AppError::ServiceUnavailable(m) => (
                StatusCode::SERVICE_UNAVAILABLE,
                "Service Unavailable".into(),
                json!(m),
            ),
            AppError::Internal(m) => (
                StatusCode::INTERNAL_SERVER_ERROR,
                "Internal Server Error".into(),
                json!(m),
            ),
            AppError::Sqlx(e) => map_sqlx_error(e),
            AppError::Anyhow(_) => (
                StatusCode::INTERNAL_SERVER_ERROR,
                "Internal Server Error".into(),
                json!("Internal server error"),
            ),
        }
    }

    /// Admin Logs: 5xx keep sqlx detail; 4xx store the public message so
    /// POST /businesses (etc.) is not a blank WARN row.
    pub fn failure_log(&self) -> Option<ApiFailureLog> {
        let (status, _, message) = self.status_and_error();
        if !status.is_server_error() {
            let text = message
                .as_str()
                .map(str::to_owned)
                .unwrap_or_else(|| message.to_string());
            return Some(ApiFailureLog {
                message: text,
                detail: None,
                log_type: None,
            });
        }
        match self {
            AppError::Sqlx(e) => {
                let mut detail = vec![format!("{e:?}")];
                if let sqlx::Error::Database(db) = e {
                    if let Some(code) = db.code() {
                        detail.insert(0, format!("SQLSTATE {}", code));
                    }
                    detail.push(db.message().to_string());
                }
                Some(ApiFailureLog {
                    message: e.to_string(),
                    detail: Some(detail.join("\n")),
                    log_type: Some("DB".into()),
                })
            }
            AppError::Internal(m) | AppError::ServiceUnavailable(m) => Some(ApiFailureLog {
                message: m.clone(),
                detail: None,
                log_type: None,
            }),
            AppError::Anyhow(e) => Some(ApiFailureLog {
                message: "Internal server error".into(),
                detail: Some(format!("{:#}", e)),
                log_type: None,
            }),
            other => Some(ApiFailureLog {
                message: other.to_string(),
                detail: None,
                log_type: None,
            }),
        }
    }

    fn attach_failure_log(response: &mut Response, err: &Self) {
        if let Some(log) = err.failure_log() {
            response.extensions_mut().insert(log);
        }
    }
}

fn map_sqlx_error(e: &sqlx::Error) -> (StatusCode, String, serde_json::Value) {
    if let sqlx::Error::Database(db) = e {
        match db.code().as_deref() {
            Some("23505") => (
                StatusCode::CONFLICT,
                "Conflict".into(),
                json!("Resource already exists."),
            ),
            Some("23503") => (
                StatusCode::BAD_REQUEST,
                "Bad Request".into(),
                json!("A referenced resource does not exist."),
            ),
            Some("23502") => (
                StatusCode::BAD_REQUEST,
                "Bad Request".into(),
                json!("A required field is missing."),
            ),
            Some("23514") => (
                StatusCode::BAD_REQUEST,
                "Bad Request".into(),
                json!("A value failed a database constraint."),
            ),
            _ => (
                StatusCode::INTERNAL_SERVER_ERROR,
                "Internal Server Error".into(),
                json!("Internal server error"),
            ),
        }
    } else {
        (
            StatusCode::INTERNAL_SERVER_ERROR,
            "Internal Server Error".into(),
            json!("Internal server error"),
        )
    }
}

pub struct ErrorContext {
    pub path: String,
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let (status, error, message) = self.status_and_error();
        if status.is_server_error() {
            tracing::error!("{status}: {self}");
        } else {
            tracing::warn!("{status}: {self}");
        }
        let path = "/".to_string();
        let body = ErrorEnvelope {
            scope: self.restricted_scope(),
            code: self.restricted_scope().map(|_| "ACCESS_RESTRICTED"),
            statusCode: status.as_u16(),
            error,
            message,
            path,
            timestamp: chrono::Utc::now().to_rfc3339(),
        };
        let mut response = (status, Json(body)).into_response();
        Self::attach_failure_log(&mut response, &self);
        response
    }
}

pub fn with_path(err: AppError, path: &str) -> Response {
    let (status, error, message) = err.status_and_error();
    if status.is_server_error() {
        tracing::error!("{path} -> {status}: {err}");
    } else {
        tracing::warn!("{path} -> {status}: {err}");
    }
    let body = ErrorEnvelope {
        scope: err.restricted_scope(),
        code: err.restricted_scope().map(|_| "ACCESS_RESTRICTED"),
        statusCode: status.as_u16(),
        error,
        message,
        path: path.to_string(),
        timestamp: chrono::Utc::now().to_rfc3339(),
    };
    let mut response = (status, Json(body)).into_response();
    AppError::attach_failure_log(&mut response, &err);
    response
}

pub type AppResult<T> = Result<T, AppError>;

impl From<uuid::Error> for AppError {
    fn from(_: uuid::Error) -> Self {
        AppError::BadRequest("Invalid id".into())
    }
}
