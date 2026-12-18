use super::{fixture, user, Uuid, Value};
use crate::bookings::{progress, timeout_cancel_booking};

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn replacement_gets_fresh_deadlines_and_never_inherits_gps_checks() {
    let (state, _) = fixture().await;
    let (customer, _) = user(&state).await;
    let (initial, _) = user(&state).await;
    let (replacement, _) = user(&state).await;
    let (bid, original): (Uuid, i64) = sqlx::query_as(
        r#"INSERT INTO bookings ("customerId","operatorId",skill,type,status,"acceptedAt")
           VALUES ($1,$2,'Electrician','INSTANT','ACCEPTED',now()-interval '15 minutes')
           RETURNING id,"dispatchVersion""#,
    )
    .bind(customer)
    .bind(initial)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let id = bid.to_string();
    for strikes in 0..2 {
        progress::add_gps_strike(&state, &id, original, strikes)
            .await
            .unwrap()
            .unwrap();
    }
    let delayed: Value = sqlx::query_scalar(
        r#"SELECT payload FROM outbox_events WHERE "aggregateId"=$1
           AND type='booking.gps_progress' AND payload->>'freeCancel'='true'"#,
    )
    .bind(bid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let previous: Vec<Uuid> = sqlx::query_scalar(
        r#"UPDATE booking_deadlines SET "processedAt"=now() WHERE "bookingId"=$1 RETURNING id"#,
    )
    .bind(bid)
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(previous.len(), 3);

    let current: i64 = sqlx::query_scalar(
        r#"UPDATE bookings SET "operatorId"=$2, "acceptedAt"=now(), "gpsStrikes"=0,
                  "workerNoProgressAt"=NULL WHERE id=$1 RETURNING "dispatchVersion""#,
    )
    .bind(bid)
    .bind(replacement)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(current > original);
    let fresh: Vec<(String, i32)> = sqlx::query_as(
        r#"SELECT d.kind, EXTRACT(epoch FROM (d."dueAt"-(b."acceptedAt" AT TIME ZONE 'UTC')))::int
           FROM booking_deadlines d JOIN bookings b ON b.id=d."bookingId"
           WHERE b.id=$1 AND d.sequence=1 AND d."processedAt" IS NULL
             AND d.id<>ALL($2) ORDER BY d.kind"#,
    )
    .bind(bid)
    .bind(previous)
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(fresh, vec![("GPS".into(), 600), ("REMINDER".into(), 420)]);

    // Old tasks can wake after the new acceptance or finish a GPS read after it.
    assert!(!timeout_cancel_booking(&state, &id).await.unwrap());
    assert!(progress::load_progress_context(&state, &id, original)
        .await
        .unwrap()
        .is_none());
    assert!(progress::add_gps_strike(&state, &id, original, 0)
        .await
        .unwrap()
        .is_none());
    progress::dispatch_gps_progress(&state, &delayed)
        .await
        .unwrap();
    assert!(state
        .redis
        .get(&format!("booking:status:{bid}"))
        .await
        .unwrap()
        .is_none());
    let context = progress::load_progress_context(&state, &id, current)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(context.0, replacement);
    let next = progress::add_gps_strike(&state, &id, current, 0)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(next.strikes, 1);
    assert!(!next.free_cancel_enabled);
}
