use super::*;

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn reports_and_resolutions_are_visible_and_cannot_be_overwritten() {
    let (state, app) = fixture().await;
    let (customer, customer_token) = user(&state).await;
    let (worker, worker_token) = user(&state).await;
    let admin = sign_access(
        &state,
        &JwtClaims {
            sub: "env-admin".into(),
            phoneNumber: None,
            role: Some("ADMIN".into()),
            staffRole: Some("STAFF".into()),
            pages: vec!["disputes".into()],
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap();
    let bid = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO bookings (id,"customerId","operatorId",status,skill)
           VALUES ($1,$2,$3,'COMPLETED','Wiring')"#,
    )
    .bind(bid)
    .bind(customer)
    .bind(worker)
    .execute(&state.db)
    .await
    .unwrap();
    let report = format!("/bookings/{bid}/dispute");
    let resolve = format!("/bookings/admin/disputes/{bid}/resolve");
    let open = "/bookings/admin/disputes?open=true";
    let all = "/bookings/admin/disputes?open=false";
    let early = json!({"resolution":"No report yet"});
    assert_eq!(api(&app, &admin, "PATCH", &resolve, early).await.0, 400);

    let (a, b) = tokio::join!(
        api(
            &app,
            &customer_token,
            "POST",
            &report,
            json!({"reason":"Missing work"})
        ),
        api(
            &app,
            &worker_token,
            "POST",
            &report,
            json!({"reason":"Payment issue"})
        )
    );
    let (reason, role, conflict) = match (a.0, b.0) {
        (200, 409) => ("Missing work", "CUSTOMER", b.1),
        (409, 200) => ("Payment issue", "WORKER", a.1),
        _ => panic!("Unexpected report responses: {a:?}, {b:?}"),
    };
    assert!(conflict["message"]
        .as_str()
        .unwrap()
        .contains("under review"));
    let (status, rows) = api(&app, &admin, "GET", open, Value::Null).await;
    assert_eq!(status, 200, "{rows}");
    let id = bid.to_string();
    let row = rows
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["id"] == id)
        .unwrap();
    assert_eq!(row["disputeReason"], reason);
    assert_eq!(row["disputeReporterRole"], role);
    assert!(row["disputedAt"].is_string());
    assert!(row["disputeResolvedAt"].is_null());

    let (a, b) = tokio::join!(
        api(
            &app,
            &admin,
            "PATCH",
            &resolve,
            json!({"resolution":"Decision A"})
        ),
        api(
            &app,
            &admin,
            "PATCH",
            &resolve,
            json!({"resolution":"Decision B"})
        )
    );
    let (decision, result) = match (a.0, b.0) {
        (200, 409) => ("Decision A", a.1),
        (409, 200) => ("Decision B", b.1),
        _ => panic!("Unexpected resolution responses: {a:?}, {b:?}"),
    };
    assert_eq!(result["disputeResolution"], decision);
    assert!(result["disputeResolvedAt"].is_string());
    let (status, rejected) = api(
        &app,
        &customer_token,
        "POST",
        &report,
        json!({"reason":"A later report"}),
    )
    .await;
    assert_eq!(status, 409);
    assert!(rejected["message"]
        .as_str()
        .unwrap()
        .contains("already resolved"));
    let (_, rows) = api(&app, &admin, "GET", open, Value::Null).await;
    assert!(!rows.as_array().unwrap().iter().any(|r| r["id"] == id));
    let (_, rows) = api(&app, &admin, "GET", all, Value::Null).await;
    let saved = rows
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["id"] == id)
        .unwrap();
    assert_eq!(saved["disputeReason"], reason);
    assert_eq!(saved["disputeReporterRole"], role);
    assert_eq!(saved["disputedAt"], row["disputedAt"]);
    assert_eq!(saved["disputeResolution"], decision);
    assert_eq!(saved["disputeResolvedAt"], result["disputeResolvedAt"]);
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn dispute_dates_accept_either_postgres_timestamp_type() {
    let (state, _) = fixture().await;
    let row = sqlx::query(
        r#"SELECT TIMESTAMP '2026-01-04 10:00:00' AS "disputedAt",
                  TIMESTAMPTZ '2026-01-04 15:30:00+05:30' AS "disputeResolvedAt""#,
    )
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(
        crate::common::pg::date_json(&row, "disputedAt"),
        "2026-01-04T10:00:00Z"
    );
    assert_eq!(
        crate::common::pg::date_json(&row, "disputeResolvedAt"),
        "2026-01-04T10:00:00Z"
    );
}
