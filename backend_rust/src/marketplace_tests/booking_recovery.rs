use super::*;

fn staff(state: &AppState, role: &str) -> String {
    sign_access(
        state,
        &JwtClaims {
            sub: "env-admin".to_string(),
            phoneNumber: None,
            role: Some("ADMIN".into()),
            staffRole: Some(role.into()),
            pages: vec!["bookings".into()],
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap()
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn simultaneous_instant_retries_create_one_broadcast_per_customer() {
    let (state, app) = fixture().await;
    let (_, token) = user(&state).await;
    let (_, other) = user(&state).await;
    let path = "/bookings/instant";
    let mut body = json!({"clientRequestId":Uuid::new_v4(), "skill":"Contract service",
        "serviceLocation":"Test pin", "serviceLat":9.6, "serviceLng":76.5, "amount":200});
    let (a, b) = tokio::join!(
        api(&app, &token, "POST", path, body.clone()),
        api(&app, &token, "POST", path, body.clone())
    );
    assert_eq!(a.0, 200, "{a:?}");
    assert_eq!(a, b);
    let id = a.1["booking"]["id"].as_str().unwrap();
    assert!(!a.1["booking"]["updatedAt"].is_null());
    assert_eq!(a, api(&app, &token, "POST", path, body.clone()).await);
    let count: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*) FROM outbox_events WHERE "aggregateId"=$1
        AND type='booking.broadcast_created'"#,
    )
    .bind(Uuid::parse_str(id).unwrap())
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(count, 1);
    assert_eq!(
        api(&app, &other, "GET", &format!("/bookings/{id}"), Value::Null)
            .await
            .0,
        404
    );
    let (code, second) = api(&app, &other, "POST", path, body.clone()).await;
    assert_eq!(code, 200);
    assert_ne!(second["booking"]["id"], id);
    body["amount"] = json!(220);
    assert_eq!(api(&app, &token, "POST", path, body).await.0, 409);
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn booking_monitor_paginates_assignments_and_omits_codes() {
    let (state, app) = fixture().await;
    let (customer, token) = user(&state).await;
    let (worker, _) = user(&state).await;
    let admin = staff(&state, "OPERATOR");
    sqlx::query(r#"INSERT INTO bookings(id, "customerId", "operatorId", skill, status, "disputedAt",
             "createdAt", "arrivalOtp","completionOtp")
        SELECT gen_random_uuid(),$1,$2,'Monitor ' || n,'COMPLETED',now(),
             now()+interval '1 day'+n*interval '1 second','1234','5678' FROM generate_series(1,51) n"#)
        .bind(customer).bind(worker).execute(&state.db).await.unwrap();
    let path = "/bookings/admin/all?status=COMPLETED,ARRIVED&limit=50&page=1";
    assert_eq!(api(&app, &token, "GET", path, Value::Null).await.0, 403);
    let (code, page) = api(&app, &admin, "GET", path, Value::Null).await;
    assert_eq!(code, 200, "{page:?}");
    assert_eq!(page["data"].as_array().unwrap().len(), 50);
    assert_eq!(page["hasMore"], true);
    let row = &page["data"][0];
    assert_eq!(row["operator"]["id"], worker.to_string());
    assert_eq!(row["customer"]["id"], customer.to_string());
    assert!(row.get("arrivalOtp").is_none() && row.get("completionOtp").is_none());
    assert!(row["disputedAt"].is_string());
    let (_, next) = api(
        &app,
        &admin,
        "GET",
        &path.replace("page=1", "page=2"),
        Value::Null,
    )
    .await;
    assert_eq!(next["data"][0]["skill"], "Monitor 1");
    sqlx::query(r#"DELETE FROM bookings WHERE "customerId"=$1"#)
        .bind(customer)
        .execute(&state.db)
        .await
        .unwrap();
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn captured_agency_checkout_queues_one_refund_without_substituting_a_direct_employer() {
    let (state, _) = fixture().await;
    let (owner, _) = user(&state).await;
    direct_employer(&state, owner).await;
    let agency = legacy_agency(&state, owner).await;
    let id = Uuid::new_v4();
    let order = format!("order_{id}");
    sqlx::query(
        r#"INSERT INTO payment_orders(id,"userId",amount,purpose,status,"razorpayOrderId",meta)
           VALUES($1,$2,49,'HIRING_MATCH_FEE','CREATED',$3,$4)"#,
    )
    .bind(id)
    .bind(owner)
    .bind(&order)
    .bind(json!({"businessId":agency,"jobType":"Electrician","salaryMax":20000,"fee":49}))
    .execute(&state.db)
    .await
    .unwrap();
    let capture = json!({"id":format!("pay_{id}"),"order_id":order,"status":"captured",
                         "amount":4900,"currency":"INR"});
    for _ in 0..2 {
        crate::payments::fulfil_captured_order(&state, &order, &capture)
            .await
            .unwrap();
    }
    let (status, refunds, requests): (String, i64, i64) = sqlx::query_as(
        r#"SELECT status::text,
                  (SELECT count(*) FROM outbox_events WHERE "aggregateId"=$1 AND type='payment.refund_required'),
                  (SELECT count(*) FROM hiring_requests WHERE "employerId"=$2)
           FROM payment_orders WHERE id=$1"#,
    )
    .bind(id)
    .bind(owner)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(status, "REFUND_REQUIRED");
    assert_eq!((refunds, requests), (1, 0));
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn checkout_and_recovery_follow_server_state_and_staff_role() {
    let (state, app) = fixture().await;
    let (customer, token) = user(&state).await;
    let admin = staff(&state, "SUPER_ADMIN");
    let operator = staff(&state, "OPERATOR");
    let id = Uuid::new_v4();
    let order = format!("order_{id}");
    let company = super::direct_employer(&state, customer).await;
    sqlx::query(
        r#"INSERT INTO payment_orders(id,"userId",amount,purpose,status,"razorpayOrderId")
        VALUES($1,$2,125,'HIRING_MATCH_FEE','CREATED',$3)"#,
    )
    .bind(id)
    .bind(customer)
    .bind(&order)
    .execute(&state.db)
    .await
    .unwrap();
    let path = format!("/payments/orders/{order}");
    // Even a sole verified employer cannot resume an old unbound payment.
    assert_eq!(
        api(&app, &token, "GET", &path, Value::Null).await.1["status"],
        "EXPIRED"
    );
    sqlx::query(
        r#"UPDATE payment_orders SET meta=jsonb_build_object('businessId',$2::uuid) WHERE id=$1"#,
    )
    .bind(id)
    .bind(company)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(
        api(&app, &token, "GET", &path, Value::Null).await.1["status"],
        "CREATED"
    );
    sqlx::query(r#"UPDATE payment_orders SET "creditReleasedAt"=now() WHERE id=$1"#)
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(
        api(&app, &token, "GET", &path, Value::Null).await.1["status"],
        "EXPIRED"
    );
    sqlx::query(r#"UPDATE payment_orders SET "creditReleasedAt"=NULL WHERE id=$1"#)
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(r#"INSERT INTO outbox_events(id, type, "aggregateId", payload, status, attempts, "lastError")
        VALUES($1, 'payment.captured', $1, '{}', 'failed', 6, 'simulated timeout')"#)
        .bind(id).execute(&state.db).await.unwrap();
    assert_eq!(
        api(&app, &token, "GET", &path, Value::Null).await.1["status"],
        "PROCESSING"
    );
    for queue in ["recovery", "refund-failures"] {
        let url = format!("/payments/admin/{queue}");
        assert_eq!(api(&app, &operator, "GET", &url, Value::Null).await.0, 403);
        assert_eq!(
            api(
                &app,
                &operator,
                "POST",
                &format!("{url}/{id}/retry"),
                Value::Null
            )
            .await
            .0,
            403
        );
    }
    let (code, queue) = api(&app, &admin, "GET", "/payments/admin/recovery", Value::Null).await;
    assert_eq!(code, 200);
    assert!(queue["items"]
        .as_array()
        .unwrap()
        .iter()
        .any(|r| r["id"] == id.to_string()
            && r["deliveryStatus"] == "failed"
            && !r["amount"].is_null()));
    let retry = format!("/payments/admin/recovery/{id}/retry");
    assert_eq!(
        api(&app, &admin, "POST", &retry, Value::Null).await.1["status"],
        "queued"
    );
    let status: String = sqlx::query_scalar("SELECT status FROM outbox_events WHERE id=$1")
        .bind(id)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(status, "pending");
    sqlx::query(
        r#"UPDATE payment_orders SET status='REFUND_PENDING',"razorpayPaymentId"='pay_'||id::text,
        "razorpayRefundId"='rfnd_'||id::text WHERE id=$1"#,
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(api(&app, &admin, "POST", &retry, Value::Null).await.0, 409);
    let (code, queue) = api(
        &app,
        &admin,
        "GET",
        "/payments/admin/refund-failures",
        Value::Null,
    )
    .await;
    assert_eq!(code, 200);
    assert!(queue["items"]
        .as_array()
        .unwrap()
        .iter()
        .any(|r| r["id"] == id.to_string() && r["status"] == "REFUND_PENDING"));
    // The test gateway is disabled. Do not mark a refund as paid or queued.
    assert_eq!(
        api(
            &app,
            &admin,
            "POST",
            &format!("/payments/admin/refund-failures/{id}/retry"),
            Value::Null
        )
        .await
        .0,
        503
    );
}
