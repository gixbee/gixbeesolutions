//! Exercise real outbox payloads out of order, with no device or live FCM token.
use super::{
    admin_dispatch::{assignment, cancellation, ok, request, skills, staff, worker, ROOT},
    fixture, json, user, AppState, Uuid, Value,
};
use crate::outbox::{deliver, worker_push_is_current};

async fn event(state: &AppState, id: Uuid, kind: &str, contains: Value) -> Value {
    sqlx::query_scalar(
        r#"SELECT payload FROM outbox_events WHERE "aggregateId"=$1 AND type=$2 AND payload @> $3"#,
    )
    .bind(id)
    .bind(kind)
    .bind(contains)
    .fetch_one(&state.db)
    .await
    .unwrap()
}

async fn cached(state: &AppState, id: Uuid) -> Value {
    let raw = state
        .redis
        .get(&format!("booking:status:{id}"))
        .await
        .unwrap()
        .unwrap();
    serde_json::from_str(&raw).unwrap()
}

async fn push_allowed(state: &AppState, payload: &Value) -> bool {
    worker_push_is_current(state, payload["userId"].as_str().unwrap(), &payload["data"])
        .await
        .unwrap()
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn late_accept_events_cannot_restore_removed_workers_or_cancelled_jobs() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let admin = staff(&state, "bookings,workers").await;
    let ids = skills(&state).await;
    let bid = request(&app, &customer, &ids).await;
    let a = worker(&state, &app, "First", &ids, 9.39).await;
    let b = worker(&state, &app, "Second", &ids, 9.40).await;
    let path = format!("{ROOT}/{bid}");
    let assign = format!("{path}/assign");
    let initial = ok(&app, &admin, "GET", &path, Value::Null).await;
    ok(&app, &admin, "POST", &assign, assignment(&initial, a)).await;
    let accepted = event(&state, bid, "booking.accepted", json!({"workerId":a})).await;
    let original_push = event(
        &state,
        bid,
        "marketplace.notify",
        json!({"userId":a, "data":{"type":"booking_assigned"}}),
    )
    .await;
    assert!(push_allowed(&state, &original_push).await);

    let before = ok(&app, &admin, "GET", &path, Value::Null).await;
    ok(&app, &admin, "POST", &assign, assignment(&before, b)).await;
    let reassigned = event(&state, bid, "booking.accepted", json!({"workerId":b})).await;
    let removed = event(
        &state,
        bid,
        "marketplace.notify",
        json!({"userId":a, "data":{"type":"booking_reassigned_away"}}),
    )
    .await;
    assert!(push_allowed(&state, &removed).await);
    assert!(!push_allowed(&state, &original_push).await);
    let mut wrong_recipient = removed.clone();
    wrong_recipient["userId"] = json!(b);
    assert!(!push_allowed(&state, &wrong_recipient).await);

    deliver(&state, "booking.accepted", &reassigned)
        .await
        .unwrap();
    deliver(&state, "booking.accepted", &accepted)
        .await
        .unwrap();
    let status = cached(&state, bid).await;
    assert_eq!(status["operatorId"], json!(b));
    assert_eq!(status["arrivalOtp"], reassigned["arrivalOtp"]);
    assert_eq!(
        state.redis.get_worker_status(&a.to_string()).await.unwrap(),
        "available"
    );
    assert_eq!(
        state.redis.get_worker_status(&b.to_string()).await.unwrap(),
        "busy"
    );

    let current = ok(&app, &admin, "GET", &path, Value::Null).await;
    ok(
        &app,
        &admin,
        "POST",
        &format!("{path}/cancel"),
        cancellation(&current),
    )
    .await;
    let cancelled = event(&state, bid, "booking.cancelled", json!({"source":"admin"})).await;
    deliver(&state, "booking.cancelled", &cancelled)
        .await
        .unwrap();
    deliver(&state, "booking.accepted", &reassigned)
        .await
        .unwrap();
    let status = cached(&state, bid).await;
    assert_eq!(status["status"], "CANCELLED");
    assert!(status["arrivalOtp"].is_null());
    assert_eq!(
        state.redis.get_worker_status(&b.to_string()).await.unwrap(),
        "available"
    );
}
