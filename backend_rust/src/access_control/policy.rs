//! Module boundaries for the mobile API. Match path segments (including the
//! HTTP verb for dual-purpose routes), never a client-supplied module or role.
use crate::error::{AppError, AppResult};
use axum::http::Method;
use sqlx::PgPool;
use uuid::Uuid;

const BUSINESS: &str = "business";
const INSTANT: &str = "instant_help";
const EARN: &str = "earn_hourly";
const HIRE: &str = "hire_service";
const FIND: &str = "find_job";

// Shared records are scoped by the authenticated user's side of the record.
// No secondary lookup is necessary unless one of those modules is restricted.
enum Rule<'a> {
    Open,
    Module(&'static str),
    Shared(&'static str, &'static str),
    Participant {
        id: &'a str,
        sql: &'static str,
        yes: &'static str,
        no: Option<&'static str>,
    },
}

fn rule<'a>(method: &Method, segments: &[&'a str]) -> Rule<'a> {
    use Rule::*;
    let read = matches!(*method, Method::GET | Method::HEAD);
    match segments {
        // These are shopper-facing, even though they share the businesses router.
        ["businesses", "shop-directory" | "shop-offers" | "shop-offer-claims" | "shop-enquiries"
        | "shop-coins", ..]
        | ["payments", "shop-coins", "order"] => Open,
        ["businesses", _, "operator-hiring", ..] => Module(HIRE),
        ["admin-user-list", "search"] => Module(BUSINESS), // Hall operator picker
        ["businesses" | "business-verification-uploads", ..] => Module(BUSINESS),
        ["events", "vendor", ..] | ["events", "catalogues", _, _] | ["events", _, "quotes"] => {
            Module(BUSINESS)
        }
        ["events", "quotes", id, ..] => Participant {
            id,
            sql: r#"SELECT p."customerId"<>$2 FROM event_quotes q JOIN event_plans p ON p.id=q."planId" WHERE q.id=$1"#,
            yes: BUSINESS,
            no: None,
        },
        ["events", "catalogues"] => Open,
        ["events", id] => Participant {
            id,
            sql: r#"SELECT "customerId"<>$2 FROM event_plans WHERE id=$1"#,
            yes: BUSINESS,
            no: None,
        },
        ["rentals", "calendar", ..] => Module(BUSINESS),
        ["rentals", "my-items"] | ["rentals", "reservations", "owner"] => Module(BUSINESS),
        ["rentals"] | ["rentals", _] if !read => Module(BUSINESS),
        ["rentals", "reservations", id, "cancel" | "ack", ..] => Participant {
            id,
            sql: r#"SELECT i."ownerId"=$2 FROM rental_reservations r JOIN rental_items i ON i.id=r."itemId" WHERE r.id=$1"#,
            yes: BUSINESS,
            no: None,
        },
        ["rentals", "reservations", _, "confirm" | "reject" | "otp" | "settle" | "start" | "complete"] => {
            Module(BUSINESS)
        }

        ["workers", "me" | "live-toggle", ..]
        | ["billing", "credits", ..]
        | ["payments", "period-fee", ..]
        | ["talent", "pro-registration" | "pro-documents" | "verification", ..] => Module(EARN),
        ["workers" | "favourites", ..]
        | ["payments", "late-cancel-compensation", ..]
        | ["bookings"]
        | ["bookings", "instant" | "me", ..]
        | ["bookings", _, "rating"] => Module(INSTANT),
        ["bookings", "pending"]
        | ["bookings", _, "accept" | "reject" | "arrive" | "arrival" | "complete" | "completion"
        | "rate-customer"] => Module(EARN),
        // The list and common profile handlers filter each role separately.
        ["bookings", "my"] => Shared(INSTANT, EARN),
        ["talent", "profile"] => Shared(EARN, FIND),
        ["bookings", id, ..] => Participant {
            id,
            sql: r#"SELECT "customerId"=$2 FROM bookings WHERE id=$1 AND ("customerId"=$2 OR "operatorId"=$2)"#,
            yes: INSTANT,
            no: Some(EARN),
        },

        // Job taxonomy and geography are shared with registration and search.
        ["hiring", "catalogue" | "locations", ..] | ["hiring", "match", "catalog"] => Open,
        ["hiring", "match", "pricing"] => Shared(HIRE, FIND),
        ["hiring", "match", "preferences" | "account-details" | "offers", ..]
        | ["hiring", "seeker-resumes" | "my-applications", ..]
        | ["hiring", "applications", _, "withdraw"]
        | ["hiring", "jobs", "matched"]
        | ["hiring", "jobs", _, "interest" | "apply" | "not-interested"]
        | ["payments", "extra-job-type", ..]
        | ["uploads", "resume"]
        | ["talent", ..] => Module(FIND),
        ["hiring", "jobs"] if read => Module(FIND),
        ["hiring", "jobs", id] if read => Participant {
            id,
            sql: r#"SELECT "employerId"=$2 FROM job_posts WHERE id=$1"#,
            yes: HIRE,
            no: Some(FIND),
        },
        ["hiring", "match", "interests", id, "progress", ..] => Participant {
            id,
            sql: r#"SELECT r."employerId"=$2 FROM hiring_interests i JOIN hiring_requests r ON r.id=i."requestId"
                    WHERE i.id=$1 AND (r."employerId"=$2 OR i."candidateId"=$2)"#,
            yes: HIRE,
            no: Some(FIND),
        },
        ["hiring", ..] | ["payments", "hiring-match", ..] => Module(HIRE),
        ["plans", "checkout", code] if code.starts_with("career_") => Module(FIND),
        ["plans", "checkout", code] if code.starts_with("hiring_") => Module(HIRE),
        ["plans", "career" | "CAREER", ..] => Module(FIND),
        ["plans", "HIRING"] => Module(HIRE),
        ["plans", ..] | ["payments", "shop-subscription" | "service-subscription", ..] => {
            Module(BUSINESS)
        }
        _ => Open,
    }
}

pub(super) async fn restricted_scope(
    db: &PgPool,
    user_id: Uuid,
    method: &Method,
    path: &str,
    blocked: &[String],
) -> AppResult<Option<&'static str>> {
    let blocked = |scope: &str| blocked.iter().any(|s| s == scope);
    let path = path.trim_end_matches('/');
    if blocked("account") {
        let allowed = matches!(
            (method, path),
            (&Method::GET, "/users/me/access" | "/support/my")
                | (&Method::POST, "/support")
                | (&Method::DELETE, "/auth/fcm-token")
        );
        return Ok((!allowed).then_some("account"));
    }

    // Decode dynamic IDs and plan codes exactly once as Axum's Path does.
    // A decoded slash must never turn a parameter into another route.
    let parts = path
        .trim_start_matches('/')
        .split('/')
        .map(|part| {
            percent_encoding::percent_decode_str(part)
                .decode_utf8()
                .map_err(|_| AppError::BadRequest("Invalid path".into()))
        })
        .collect::<AppResult<Vec<_>>>()?;
    let segments: Vec<&str> = parts.iter().map(|part| part.as_ref()).collect();
    let module = match rule(method, &segments) {
        Rule::Open => None,
        Rule::Module(scope) => Some(scope),
        Rule::Shared(a, b) => blocked(b).then_some(a),
        Rule::Participant { id, sql, yes, no } if blocked(yes) || no.is_some_and(blocked) => {
            match sqlx::query_scalar::<_, bool>(sql)
                .bind(Uuid::parse_str(id)?)
                .bind(user_id)
                .fetch_optional(db)
                .await?
            {
                Some(true) => Some(yes),
                Some(false) => no,
                None => None, // The handler retains its normal missing-record response.
            }
        }
        Rule::Participant { .. } => None,
    };
    Ok(module.filter(|scope| blocked(scope)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn module_boundaries_depend_on_method_and_role() {
        let db = PgPool::connect_lazy("postgres://localhost/gixbee").unwrap();
        let uid = Uuid::new_v4();
        for (method, path, expected) in [
            (Method::GET, "/businesses/my", Some(BUSINESS)),
            (Method::GET, "/admin-user-list/search", Some(BUSINESS)),
            (Method::GET, "/businesses/abc/halls", Some(BUSINESS)),
            (Method::GET, "/businesses/shop-offers", None),
            (
                Method::POST,
                "/payments/shop-subscription/order",
                Some(BUSINESS),
            ),
            (Method::GET, "/businesses/unit/subscription", Some(BUSINESS)),
            (
                Method::POST,
                "/payments/service-subscription/order",
                Some(BUSINESS),
            ),
            (
                Method::GET,
                "/businesses/unit/service-subscription",
                Some(BUSINESS),
            ),
            (Method::POST, "/businesses/shop-offers/offer/claim", None),
            (Method::GET, "/businesses/shop-coins", None),
            (Method::POST, "/payments/shop-coins/order", None),
            (Method::POST, "/events/abc/quotes", Some(BUSINESS)),
            (Method::GET, "/events/catalogues", None),
            (Method::GET, "/workers/nearby", Some(INSTANT)),
            (Method::POST, "/bookings/instant", Some(INSTANT)),
            (Method::PATCH, "/bookings/abc/accept", Some(EARN)),
            (Method::GET, "/workers/me/dashboard", Some(EARN)),
            (Method::POST, "/talent/pro-registration", Some(EARN)),
            (Method::POST, "/talent/pro-documents", Some(EARN)),
            (Method::GET, "/talent/pro-documents/example", Some(EARN)),
            (Method::GET, "/hiring/jobs", Some(FIND)),
            (Method::HEAD, "/hiring/jobs/", Some(FIND)),
            (Method::POST, "/hiring/jobs", Some(HIRE)),
            (Method::PATCH, "/hiring/jobs/abc/schedules", Some(HIRE)),
            (Method::POST, "/hiring/jobs/abc/interest", Some(FIND)),
            (Method::GET, "/hiring/jobs/abc/applications", Some(HIRE)),
            (Method::GET, "/hiring/match/preferences", Some(FIND)),
            (Method::GET, "/hiring/match/requests", Some(HIRE)),
            (Method::POST, "/plans/checkout/%63areer_month", Some(FIND)),
            (Method::POST, "/plans/checkout/hiring_standard", Some(HIRE)),
            (Method::GET, "/hiring/locations/geography", None),
            (Method::GET, "/bookings/my", None),
            (Method::GET, "/talent/profile", None),
            (Method::GET, "/auth/profile", None),
        ] {
            for &scope in &super::super::SCOPES[1..] {
                let denied = restricted_scope(&db, uid, &method, path, &[scope.into()])
                    .await
                    .unwrap();
                assert_eq!(
                    denied,
                    expected.filter(|s| *s == scope),
                    "{method} {path} ({scope})"
                );
            }
        }
    }
}
