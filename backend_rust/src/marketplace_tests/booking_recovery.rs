use super::*;

// Exercise real quote validation, persistence, capture and polling without
// opening a gateway connection. Only the provider order and capture are fixtures.
async fn subscription_order(
    state: &AppState,
    owner: Uuid,
    purpose: &str,
    selection: Value,
) -> crate::error::AppResult<(String, Value)> {
    let id = Uuid::new_v4();
    let order = format!("order_{id}");
    let amount = selection["amountPaise"].as_i64().unwrap();
    let rupees = (amount / 100) as i32;
    let mut tx = state.db.begin().await?;
    let meta = crate::payments::prepare_subscription_checkout(
        &mut tx,
        owner,
        purpose,
        Some(&selection),
        rupees,
    )
    .await?;
    sqlx::query(
        r#"INSERT INTO payment_orders(id,"userId",amount,purpose,status,"razorpayOrderId",meta)
           VALUES($1,$2,$3,$6::text::payment_orders_purpose_enum,'CREATED',$4,$5)"#,
    )
    .bind(id)
    .bind(owner)
    .bind(rupees)
    .bind(&order)
    .bind(meta)
    .bind(purpose)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    let capture = json!({"id":format!("pay_{id}"),"order_id":order,"status":"captured","amount":amount,"currency":"INR"});
    Ok((order, capture))
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_capture_is_owner_bound_idempotent_and_refunds_stale_orders() {
    subscription_contract("SHOP_SUBSCRIPTION", "shop").await;
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn service_capture_is_scoped_to_service_and_preserves_shop_access() {
    subscription_contract("SERVICE_SUBSCRIPTION", "service").await;

    // Retired account orders are no longer offered for payment. A verified
    // late capture must still honor the paid term and its original capacity.
    let (state, app) = fixture().await;
    let (owner, token) = user(&state).await;
    let service: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,"serviceType",status)
           VALUES ($1,'Legacy service','Kollam','SERVICE','CATERING','VERIFIED') RETURNING id"#,
    )
    .bind(owner)
    .fetch_one(&state.db)
    .await
    .unwrap();
    for (tier, code, capacity) in [
        ("STANDARD", "service_standard", 2),
        ("PRO", "service_pro", 0),
    ] {
        let id = Uuid::new_v4();
        let order = format!("order_{id}");
        sqlx::query(
            r#"INSERT INTO payment_orders(id,"userId",amount,purpose,status,"razorpayOrderId",meta)
                VALUES($1,$2,299,'PLATFORM_PLAN','CREATED',$3,$4)"#,
        )
        .bind(id)
        .bind(owner)
        .bind(&order)
        .bind(json!({"family":"SERVICE","tier":tier,"planCode":code,"capacity":capacity,"days":30}))
        .execute(&state.db)
        .await
        .unwrap();
        let (status, pending) = api(&app, &token, "GET", "/payments/pending", Value::Null).await;
        assert_eq!(status, 200);
        assert_eq!(pending, json!([]));
        let capture = json!({"id":format!("pay_{id}"),"order_id":order,"status":"captured","amount":29900,"currency":"INR"});
        for _ in 0..2 {
            crate::payments::fulfil_captured_order(&state, &order, &capture)
                .await
                .unwrap();
        }
        let imported: (i64, i32) = sqlx::query_as(
            r#"SELECT count(*),p.capacity FROM service_subscription_grants g
               JOIN platform_plan_grants p ON p.payment_order_id=g.legacy_order_id
               WHERE g.business_id=$1 AND g.legacy_order_id=$2 AND g.action='LEGACY'
               GROUP BY p.capacity"#,
        )
        .bind(service)
        .bind(id)
        .fetch_one(&state.db)
        .await
        .unwrap();
        assert_eq!(imported, (1, capacity));
    }
}

async fn subscription_contract(purpose: &'static str, prefix: &'static str) {
    use crate::payments::fulfil_captured_order;
    let (state, app) = fixture().await;
    let (owner, token) = user(&state).await;
    let (other, _) = user(&state).await;
    let (shop, service) = (Uuid::new_v4(), Uuid::new_v4());
    sqlx::query(
        r#"INSERT INTO businesses (id,"ownerId",name,location,type,"serviceType",status)
            VALUES ($1,$3,'Contract Shop','Kollam','SHOP',NULL,'VERIFIED'),
                   ($2,$3,'Contract Service','Kollam','SERVICE','CATERING','VERIFIED')"#,
    )
    .bind(shop)
    .bind(service)
    .bind(owner)
    .execute(&state.db)
    .await
    .unwrap();
    let (business, name, wrong_purpose, untouched_plan) = if prefix == "service" {
        (
            service,
            "Contract Service",
            "SHOP_SUBSCRIPTION",
            "SELECT plan_code FROM shop_current_plan($1)",
        )
    } else {
        (
            shop,
            "Contract Shop",
            "SERVICE_SUBSCRIPTION",
            "SELECT plan_code FROM service_current_plan($1)",
        )
    };
    let checkout = |selection| subscription_order(&state, owner, purpose, selection);
    let starter = json!({"businessId":business,"planCode":"STARTER","amountPaise":19900});
    assert!(subscription_order(&state, other, purpose, starter.clone())
        .await
        .is_err());
    assert!(
        subscription_order(&state, owner, wrong_purpose, starter.clone())
            .await
            .is_err()
    );
    let mut invalid = starter.clone();
    invalid["amountPaise"] = json!(100);
    assert!(checkout(invalid).await.is_err());
    let (order, capture) = checkout(starter.clone()).await.unwrap();
    let (stale, late) =
        checkout(json!({"businessId":business,"planCode":"PRO","amountPaise":39900}))
            .await
            .unwrap();
    let (status, pending) = api(&app, &token, "GET", "/payments/pending", Value::Null).await;
    assert_eq!(status, 200, "{pending}");
    assert_eq!(pending.as_array().unwrap().len(), 2);
    assert_eq!(pending[0]["meta"]["businessName"], name);
    assert_eq!(pending[0]["purpose"], purpose);
    let mut bad = capture.clone();
    bad["status"] = json!("authorized");
    assert!(fulfil_captured_order(&state, &order, &bad).await.is_err());
    bad["status"] = json!("captured");
    bad["amount"] = json!(100);
    assert!(fulfil_captured_order(&state, &order, &bad).await.is_err());
    let plan =
        format!("SELECT grant_id,plan_code,starts_at,expires_at FROM {prefix}_current_plan($1)");
    let current: String =
        sqlx::query_scalar(&format!("SELECT plan_code FROM {prefix}_current_plan($1)"))
            .bind(business)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(current, "FREE");
    sqlx::query(
        r#"INSERT INTO outbox_events (id,type,"aggregateId",payload)
            SELECT id,'payment.captured',id,$2 FROM payment_orders WHERE "razorpayOrderId"=$1"#,
    )
    .bind(&order)
    .bind(json!({"orderId":order,"payment":capture}))
    .execute(&state.db)
    .await
    .unwrap();
    assert!(checkout(starter.clone()).await.is_err());
    assert_eq!(
        api(&app, &token, "GET", "/payments/pending", Value::Null)
            .await
            .1,
        json!([])
    );
    assert_eq!(
        api(
            &app,
            &token,
            "GET",
            &format!("/payments/orders/{order}"),
            Value::Null
        )
        .await
        .1["status"],
        "PROCESSING"
    );
    let (first, replay) = tokio::join!(
        fulfil_captured_order(&state, &order, &capture),
        fulfil_captured_order(&state, &order, &capture)
    );
    first.unwrap();
    replay.unwrap();
    assert_eq!(
        api(
            &app,
            &token,
            "GET",
            &format!("/payments/orders/{stale}"),
            Value::Null
        )
        .await
        .1["status"],
        "EXPIRED"
    );
    assert_eq!(
        api(&app, &token, "GET", "/payments/pending", Value::Null)
            .await
            .1,
        json!([])
    );
    for _ in 0..2 {
        fulfil_captured_order(&state, &stale, &late).await.unwrap();
    }
    let (status, refunds): (String, i64) = sqlx::query_as(
        r#"SELECT status::text,(SELECT count(*) FROM outbox_events WHERE "aggregateId"=p.id AND type='payment.refund_required')
            FROM payment_orders p WHERE "razorpayOrderId"=$1"#,
    ).bind(stale).fetch_one(&state.db).await.unwrap();
    assert_eq!((status.as_str(), refunds), ("REFUND_REQUIRED", 1));
    assert!(checkout(starter.clone()).await.is_err());
    type Term = (
        Uuid,
        String,
        chrono::DateTime<chrono::Utc>,
        chrono::DateTime<chrono::Utc>,
    );
    let (grant, code, start, end): Term = sqlx::query_as(&plan)
        .bind(business)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(code, "STARTER");
    assert_eq!(end - start, chrono::Duration::days(30));
    let mut renewal = starter;
    renewal["grantId"] = json!(grant);
    // Separate paid orders can race (e.g. two devices). Exactly one may
    // consume this quote; the other must be refunded, never extend twice.
    let (second_order, second_capture) = checkout(renewal.clone()).await.unwrap();
    let (order, capture) = checkout(renewal).await.unwrap();
    let (a, b) = tokio::join!(
        fulfil_captured_order(&state, &order, &capture),
        fulfil_captured_order(&state, &second_order, &second_capture)
    );
    a.unwrap();
    b.unwrap();
    let statuses: Vec<String> = sqlx::query_scalar(
        r#"SELECT status::text FROM payment_orders WHERE "razorpayOrderId" IN ($1,$2) ORDER BY status::text"#,
    ).bind(order).bind(second_order).fetch_all(&state.db).await.unwrap();
    assert_eq!(statuses, ["CREDITED", "REFUND_REQUIRED"]);
    let (grant, _, renewed_start, renewed_end): Term = sqlx::query_as(&plan)
        .bind(business)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(renewed_start, start);
    assert_eq!(renewed_end - end, chrono::Duration::days(30));
    let upgrade =
        json!({"businessId":business,"planCode":"PRO","amountPaise":40000,"grantId":grant});
    let (order, capture) = checkout(upgrade).await.unwrap();
    fulfil_captured_order(&state, &order, &capture)
        .await
        .unwrap();
    let (_, code, _, pro_end): Term = sqlx::query_as(&plan)
        .bind(business)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(code, "PRO");
    assert_eq!(pro_end, renewed_end);
    let count: i64 = sqlx::query_scalar(&format!(
        "SELECT count(*) FROM {prefix}_subscription_grants WHERE business_id=$1"
    ))
    .bind(business)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(count, 3);
    let untouched: String = sqlx::query_scalar(untouched_plan)
        .bind(if business == shop { service } else { shop })
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(untouched, "FREE");
}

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
