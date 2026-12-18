//! A customer request can be fulfilled after the initial broadcast found nobody.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

pub(super) const ROOT: &str = "/bookings/admin/instant";

pub(super) async fn staff(state: &AppState, pages: &str) -> String {
    let uid = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO admin_staff (id,username,"passwordHash","displayName","allowedPages")
           VALUES ($1,$2,'unused','Dispatcher',$3)"#,
    )
    .bind(uid)
    .bind(format!("dispatch-{uid}"))
    .bind(pages)
    .execute(&state.db)
    .await
    .unwrap();
    sign_access(
        state,
        &JwtClaims {
            sub: uid.to_string(),
            role: Some("ADMIN".into()),
            staffRole: None,
            pages: vec![],
            phoneNumber: None,
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap()
}

pub(super) async fn ok(app: &Router, token: &str, method: &str, path: &str, body: Value) -> Value {
    let (code, result) = api(app, token, method, path, body).await;
    assert_eq!(code, 200, "{method} {path}: {result}");
    result
}

pub(super) async fn skills(state: &AppState) -> Vec<Uuid> {
    let ids = sqlx::query_scalar(
        r#"SELECT id FROM master_entries WHERE type='PRO_SUB_SKILL'
           AND category='Electrician' AND "isActive" AND label IN ('Fan','Light') ORDER BY label"#,
    )
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(ids.len(), 2);
    ids
}

pub(super) async fn request(app: &Router, customer: &str, ids: &[Uuid]) -> Uuid {
    let result = ok(
        app,
        customer,
        "POST",
        "/bookings/instant",
        json!({
            "clientRequestId":Uuid::new_v4(), "skill":"Electrician", "subSkillIds":ids,
            "preferredLanguages":["English"], "description":"Upstairs",
            "serviceLocation":"Test pin", "serviceLat":9.38, "serviceLng":76.57, "amount":200
        }),
    )
    .await;
    assert_eq!(result["notified"], 0, "{result}");
    Uuid::parse_str(result["booking"]["id"].as_str().unwrap()).unwrap()
}

pub(super) async fn worker(
    state: &AppState,
    app: &Router,
    name: &str,
    ids: &[Uuid],
    lat: f64,
) -> Uuid {
    worker_session(state, app, name, ids, lat).await.0
}

async fn worker_session(
    state: &AppState,
    app: &Router,
    name: &str,
    ids: &[Uuid],
    lat: f64,
) -> (Uuid, String) {
    let (uid, token) = user(state).await;
    sqlx::query(
        r#"WITH person AS (
               UPDATE users SET name=$2, "approvalStatus"='APPROVED' WHERE id=$1 RETURNING id
           ), profile AS (
               INSERT INTO talent_profiles ("userId","preferredLocations") SELECT id,'Town,Coast' FROM person RETURNING id
           ), trade AS (
               INSERT INTO professional_skills ("talentProfileId",name,"hourlyRate",status,"subSkillIds")
               SELECT id,'Electrician',200,'APPROVED',$3 FROM profile
           ), credits AS (
               INSERT INTO job_credits ("userId",balance) VALUES ($1,$4)
           )
           INSERT INTO worker_profiles ("userId",skills,"activeSkills",languages,"serviceRadiusKm",
                     "hourlyRate","verificationStatus","maskedAadhaar")
           VALUES ($1,'Electrician','Electrician','English',5,200,'VERIFIED','private-id')"#,
    ).bind(uid).bind(name).bind(ids).bind(crate::billing::get_credits_per_accept(state).await + 10)
        .execute(&state.db).await.unwrap();
    ok(
        app,
        &token,
        "POST",
        "/workers/live-toggle",
        json!({"active":true, "lat":lat, "lng":76.57}),
    )
    .await;
    (uid, token)
}

async fn balance(state: &AppState, worker: Uuid) -> i32 {
    sqlx::query_scalar(r#"SELECT balance FROM job_credits WHERE "userId"=$1"#)
        .bind(worker)
        .fetch_one(&state.db)
        .await
        .unwrap()
}

pub(super) fn assignment(detail: &Value, uid: Uuid) -> Value {
    json!({"version":detail["version"], "workerId":uid, "reason":"Worker confirmed availability"})
}

pub(super) fn cancellation(detail: &Value) -> Value {
    json!({"version":detail["version"], "reason":"Customer requested cancellation"})
}

async fn event(state: &AppState, bid: Uuid, kind: &str, subset: Value) {
    let count: i64 = sqlx::query_scalar(
        r#"SELECT count(*) FROM outbox_events WHERE "aggregateId"=$1 AND type=$2 AND payload @> $3"#,
    ).bind(bid).bind(kind).bind(&subset).fetch_one(&state.db).await.unwrap();
    assert_eq!(count, 1, "{kind} {subset}");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn dispatch_reassign_and_cancel_keep_credits_notifications_and_history_consistent() {
    let (state, app) = fixture().await;
    let (customer_id, customer) = user(&state).await;
    let admin = staff(&state, "bookings,workers,users").await;
    let ids = skills(&state).await;
    let bid = request(&app, &customer, &ids).await;
    let path = format!("{ROOT}/{bid}");
    let assign = format!("{path}/assign");
    let cancel = format!("{path}/cancel");
    let (first, original) = worker_session(&state, &app, "Asha", &ids, 9.39).await;
    let (second, replacement) = worker_session(&state, &app, "Manu", &ids, 9.40).await;
    let cost = crate::billing::get_credits_per_accept(&state).await;
    let initial = ok(&app, &admin, "GET", &path, Value::Null).await;
    assert_eq!(initial["status"], "REQUESTED");
    assert_eq!(initial["serviceLocation"], "Test pin");
    assert_eq!(initial["preferredLanguages"], json!(["English"]));
    assert_eq!(initial["subSkills"], json!(["Fan", "Light"]));
    assert!(initial["description"]
        .as_str()
        .unwrap()
        .contains("Upstairs"));
    assert!(initial["scheduledAt"].is_string() && initial["version"].is_number());
    assert_eq!(initial["canAssign"], true);
    assert_eq!(initial["canCancel"], true);
    assert!(!initial.to_string().contains("Otp"));
    let second_page = ok(
        &app,
        &admin,
        "GET",
        &format!("{path}/workers?q=fan&page=2&limit=1"),
        Value::Null,
    )
    .await;
    assert_eq!(second_page["total"], 2);
    assert_eq!(second_page["items"][0]["id"], json!(second));
    assert_eq!(second_page["items"][0]["aadhaarStatus"], "UNVERIFIED");

    let first_body = assignment(&initial, first);
    let result = ok(&app, &admin, "POST", &assign, first_body.clone()).await;
    assert_eq!(result["status"], "ACCEPTED");
    let assigned = ok(&app, &admin, "GET", &path, Value::Null).await;
    assert_eq!(assigned["operatorId"], json!(first));
    assert_eq!(assigned["worker"]["id"], json!(first));
    assert_eq!(assigned["worker"]["name"], "Asha");
    let booking = format!("/bookings/{bid}");
    let status = format!("{booking}/status");
    let previous = ok(&app, &original, "GET", &status, Value::Null).await;
    assert_eq!(previous["operatorId"], json!(first));
    assert_ne!(assigned["version"], initial["version"]);
    assert!(assigned["acceptedAt"].is_string());
    assert_eq!(balance(&state, first).await, 10);
    assert_eq!(api(&app, &admin, "POST", &assign, first_body).await.0, 409);
    assert_eq!(
        api(&app, &admin, "POST", &cancel, cancellation(&initial))
            .await
            .0,
        409
    );
    event(
        &state,
        bid,
        "booking.accepted",
        json!({
            "customerId":customer_id, "workerId":first, "adminAssigned":true,
            "dispatchVersion":assigned["version"]
        }),
    )
    .await;
    event(
        &state,
        bid,
        "marketplace.notify",
        json!({
            "userId":first, "data":{"type":"booking_assigned","bookingId":bid}
        }),
    )
    .await;

    // A credit change after search must not release the original worker or refund them early.
    if cost > 0 {
        sqlx::query(r#"UPDATE job_credits SET balance=0 WHERE "userId"=$1"#)
            .bind(second)
            .execute(&state.db)
            .await
            .unwrap();
        let denied = api(&app, &admin, "POST", &assign, assignment(&assigned, second)).await;
        assert!(matches!(denied.0, 400 | 409), "{denied:?}");
        let unchanged = ok(&app, &admin, "GET", &path, Value::Null).await;
        assert_eq!(unchanged["version"], assigned["version"]);
        assert_eq!(unchanged["operatorId"], json!(first));
        assert_eq!(balance(&state, first).await, 10);
        sqlx::query(r#"UPDATE job_credits SET balance=$2 WHERE "userId"=$1"#)
            .bind(second)
            .bind(cost + 10)
            .execute(&state.db)
            .await
            .unwrap();
    }
    ok(&app, &admin, "POST", &assign, assignment(&assigned, second)).await;
    let changed = ok(&app, &admin, "GET", &path, Value::Null).await;
    assert_eq!(changed["status"], "ACCEPTED");
    assert_eq!(changed["worker"]["id"], json!(second));
    for key in [
        "arrivalOtp",
        "completionOtp",
        "operatorLat",
        "operatorLng",
        "acceptLat",
        "acceptLng",
    ] {
        assert!(changed.get(key).is_none(), "admin detail exposed {key}");
    }
    assert!(!changed.to_string().contains("private-id"));
    // Replay a delayed cache write by the previous acceptance. A refresh must
    // still authorize against the current assignment and return the correct worker.
    state
        .redis
        .cache_booking_status(&bid.to_string(), &previous)
        .await
        .unwrap();
    for endpoint in [&booking, &status] {
        let (code, denied) = api(&app, &original, "GET", endpoint, Value::Null).await;
        assert!(matches!(code, 403 | 404), "{endpoint}: {denied}");
        assert!(denied.get("serviceLocation").is_none() && denied.get("serviceLat").is_none());
        let current = ok(&app, &replacement, "GET", endpoint, Value::Null).await;
        assert_eq!(current["status"], "ACCEPTED");
        assert_eq!(current["operatorId"], json!(second));
        assert!(current["arrivalOtp"].is_null() && current["completionOtp"].is_null());
    }
    let job = ok(&app, &replacement, "GET", &booking, Value::Null).await;
    assert_eq!(job["serviceLocation"], "Test pin");
    let refreshed = ok(&app, &customer, "GET", &status, Value::Null).await;
    assert_eq!(refreshed["operatorId"], json!(second));
    assert_eq!(refreshed["operatorName"], "Manu");
    for (method, suffix, body, expected) in [
        ("PATCH", "cancel", json!({"reason":"Old assignment"}), 403),
        ("PATCH", "arrive", Value::Null, 404),
        (
            "POST",
            "arrival",
            json!({"otp":refreshed["arrivalOtp"].as_str().unwrap()}),
            403,
        ),
    ] {
        let result = api(
            &app,
            &original,
            method,
            &format!("{booking}/{suffix}"),
            body,
        )
        .await;
        assert_eq!(result.0, expected, "{suffix}: {result:?}");
    }
    let intact = ok(&app, &admin, "GET", &path, Value::Null).await;
    assert_eq!(intact["version"], changed["version"]);
    assert_eq!(intact["status"], "ACCEPTED");
    assert_eq!(intact["operatorId"], json!(second));
    assert_eq!(balance(&state, first).await, cost + 10);
    assert_eq!(balance(&state, second).await, 10);
    event(
        &state,
        bid,
        "booking.accepted",
        json!({
            "customerId":customer_id,"workerId":second,"previousWorkerId":first
        }),
    )
    .await;
    for (uid, kind) in [
        (first, "booking_reassigned_away"),
        (second, "booking_assigned"),
    ] {
        event(
            &state,
            bid,
            "marketplace.notify",
            json!({"userId":uid,"data":{"type":kind,"bookingId":bid}}),
        )
        .await;
    }

    let result = ok(&app, &admin, "POST", &cancel, cancellation(&changed)).await;
    assert_eq!(result["status"], "CANCELLED");
    let closed = ok(&app, &admin, "GET", &path, Value::Null).await;
    assert_eq!(closed["status"], "CANCELLED");
    assert_eq!(
        closed["cancellationReason"],
        "Customer requested cancellation"
    );
    assert_eq!(closed["canCancel"], false);
    assert_eq!(closed["canAssign"], false);
    let history = closed["history"].as_array().unwrap();
    for action in ["CREATED", "ASSIGNED", "REASSIGNED", "CANCELLED"] {
        assert_eq!(
            history.iter().filter(|h| h["action"] == action).count(),
            1,
            "{closed}"
        );
    }
    let change = history
        .iter()
        .find(|h| h["action"] == "REASSIGNED")
        .unwrap();
    assert_eq!(change["previousWorkerName"], "Asha");
    assert_eq!(change["workerName"], "Manu");
    assert_eq!(change["reason"], "Worker confirmed availability");
    assert!(change["actor"].is_string() && change["createdAt"].is_string());
    assert_eq!(
        api(&app, &admin, "POST", &cancel, cancellation(&closed))
            .await
            .0,
        409
    );
    assert_eq!(
        api(&app, &admin, "POST", &assign, assignment(&closed, first))
            .await
            .0,
        409
    );
    assert_eq!(balance(&state, second).await, cost + 10);
    event(
        &state,
        bid,
        "booking.cancelled",
        json!({
            "source":"admin","operatorId":second,"customerId":customer_id
        }),
    )
    .await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn candidates_are_scoped_by_skills_location_and_permissions_and_rechecked_on_assignment() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let admin = staff(&state, "bookings,workers").await;
    let monitor = staff(&state, "bookings").await;
    let directory = staff(&state, "workers,users").await;
    let ids = skills(&state).await;
    let bid = request(&app, &customer, &ids).await;
    let path = format!("{ROOT}/{bid}");
    let search = format!("{path}/workers");
    let assign = format!("{path}/assign");
    let near = worker(&state, &app, "Meera", &ids, 9.39).await;
    let partial = worker(&state, &app, "Partial", &ids[..1], 9.38).await;
    let far = worker(&state, &app, "Distant", &ids, 9.49).await;
    sqlx::query("INSERT INTO aadhaar_verifications(user_id,verified_at) VALUES ($1,now())")
        .bind(near)
        .execute(&state.db)
        .await
        .unwrap();
    let detail = ok(&app, &monitor, "GET", &path, Value::Null).await;
    assert_eq!(detail["canAssign"], false);
    assert_eq!(detail["canCancel"], true);
    for (token, status) in [
        ("", 401),
        (customer.as_str(), 403),
        (directory.as_str(), 403),
    ] {
        assert_eq!(api(&app, token, "GET", &path, Value::Null).await.0, status);
        assert_eq!(
            api(
                &app,
                token,
                "POST",
                &format!("{path}/cancel"),
                cancellation(&detail)
            )
            .await
            .0,
            status
        );
    }
    for token in [&customer, &monitor, &directory] {
        assert_eq!(api(&app, token, "GET", &search, Value::Null).await.0, 403);
        assert_eq!(
            api(&app, token, "POST", &assign, assignment(&detail, near))
                .await
                .0,
            403
        );
    }
    let page = ok(&app, &admin, "GET", &search, Value::Null).await;
    assert_eq!(page["total"], 1, "{page}");
    let row = &page["items"][0];
    assert_eq!(row["id"], json!(near));
    assert_eq!(row["aadhaarStatus"], "VERIFIED");
    assert_eq!(row["jobTypes"], json!(["Electrician"]));
    assert_eq!(row["preferredLocations"], json!(["Town", "Coast"]));
    for skill in ["Light", "Fan"] {
        assert!(row["skills"].as_array().unwrap().contains(&json!(skill)));
    }
    assert!(row["distanceKm"].as_f64().unwrap() < 5.0);
    let contact = format!("test-{}", near.simple());
    assert!(!page.to_string().contains(&contact) && !page.to_string().contains("private-id"));
    let full = staff(&state, "bookings,workers,users").await;
    let filtered = ok(
        &app,
        &full,
        "GET",
        &format!("{search}?q=mee&page=1&limit=1"),
        Value::Null,
    )
    .await;
    assert_eq!(filtered["items"][0]["phoneNumber"], contact);
    let other = ok(
        &app,
        &full,
        "GET",
        &format!("{search}?q=missing"),
        Value::Null,
    )
    .await;
    assert_eq!(other["total"], 0);

    // A matching worker moves away between the list request and confirmation.
    state
        .redis
        .update_worker_location(&near.to_string(), 9.49, 76.57)
        .await
        .unwrap();
    for uid in [partial, far, near] {
        let response = api(&app, &admin, "POST", &assign, assignment(&detail, uid)).await;
        assert!(matches!(response.0, 403 | 409 | 400), "{response:?}");
    }
    let stale = ok(&app, &admin, "GET", &path, Value::Null).await;
    assert_eq!(stale["version"], detail["version"]);
    assert_eq!(stale["status"], "REQUESTED");
    let result = ok(
        &app,
        &monitor,
        "POST",
        &format!("{path}/cancel"),
        cancellation(&detail),
    )
    .await;
    assert_eq!(result["status"], "CANCELLED");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn instant_monitor_omits_other_types_and_protects_started_or_paid_work() {
    let (state, app) = fixture().await;
    let (uid, _) = user(&state).await;
    let admin = staff(&state, "bookings,workers").await;
    let custom: Uuid = sqlx::query_scalar(
        r#"INSERT INTO bookings ("customerId",type,status,"createdAt") VALUES
           ($1,'CUSTOM','REQUESTED',now()+interval '1 day') RETURNING id"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let ids: Vec<Uuid> = sqlx::query_scalar(
        r#"INSERT INTO bookings ("customerId",type,status,"isPaid","createdAt") VALUES
           ($1,'INSTANT','ACTIVE',false,now()+interval '1 hour'),
           ($1,'INSTANT','ACCEPTED',true,now()+interval '1 hour')
           RETURNING id"#,
    )
    .bind(uid)
    .fetch_all(&state.db)
    .await
    .unwrap();
    let list = ok(
        &app,
        &admin,
        "GET",
        "/bookings/admin/all?type=INSTANT&status=ACTIVE,ACCEPTED,REQUESTED&limit=100",
        Value::Null,
    )
    .await;
    let rows = list["data"].as_array().unwrap();
    assert!(rows.iter().all(|b| b["type"] == "INSTANT"));
    assert_eq!(
        api(
            &app,
            &admin,
            "GET",
            &format!("{ROOT}/{custom}"),
            Value::Null
        )
        .await
        .0,
        404
    );
    for bid in ids {
        assert!(rows.iter().any(|b| b["id"] == json!(bid)));
        let path = format!("{ROOT}/{bid}");
        let detail = ok(&app, &admin, "GET", &path, Value::Null).await;
        assert_eq!(detail["canAssign"], false);
        assert_eq!(detail["canCancel"], false);
        assert_eq!(
            api(
                &app,
                &admin,
                "POST",
                &format!("{path}/cancel"),
                cancellation(&detail)
            )
            .await
            .0,
            409
        );
        assert_eq!(
            api(
                &app,
                &admin,
                "POST",
                &format!("{path}/assign"),
                assignment(&detail, uid)
            )
            .await
            .0,
            409
        );
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn two_admins_cannot_double_book_a_worker() {
    let (state, app) = fixture().await;
    let first = staff(&state, "bookings,workers").await;
    let second = staff(&state, "bookings,workers").await;
    let (_, a) = user(&state).await;
    let (_, b) = user(&state).await;
    let ids = skills(&state).await;
    let a = format!("{ROOT}/{}", request(&app, &a, &ids).await);
    let b = format!("{ROOT}/{}", request(&app, &b, &ids).await);
    let uid = worker(&state, &app, "Shared", &ids, 9.39).await;
    let order_a = assignment(&ok(&app, &first, "GET", &a, Value::Null).await, uid);
    let order_b = assignment(&ok(&app, &second, "GET", &b, Value::Null).await, uid);
    let path_a = format!("{a}/assign");
    let path_b = format!("{b}/assign");
    let (x, y) = tokio::join!(
        api(&app, &first, "POST", &path_a, order_a),
        api(&app, &second, "POST", &path_b, order_b)
    );
    assert!(matches!((x.0, y.0), (200, 409) | (409, 200)), "{x:?} {y:?}");
    let accepted: i64 = sqlx::query_scalar(
        r#"SELECT count(*) FROM bookings WHERE "operatorId"=$1 AND status='ACCEPTED'"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(accepted, 1);
    assert_eq!(balance(&state, uid).await, 10);
}
