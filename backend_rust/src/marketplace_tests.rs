//! HTTP contracts against the repository SQL scripts in a disposable PostgreSQL database.
//! Run explicitly with GIXBEE_TEST_DATABASE_URL and `cargo test marketplace_tests -- --ignored`.
use crate::{
    config::Config,
    middleware::auth::{sign_access, JwtClaims},
    state::AppState,
};
use axum::{
    body::{to_bytes, Body},
    http::Request,
    Router,
};
use serde_json::{json, Value};
use std::sync::Arc;
use tower::ServiceExt;
use uuid::Uuid;

mod access_control;
mod admin_dispatch;
mod advertisements;
mod availability;
mod booking_recovery;
mod business_verification;
mod catalogue;
mod dispatch_delivery;
mod dispatch_timing;
mod earn_hourly;
mod hall_bookings;
mod hall_operators;
mod hiring_coins;
mod instant_skills;
mod job_chat;
mod job_seekers;
mod jobs_feed;
mod journeys;
mod makeup;
mod makeup_calendar;
mod offer_restriction;
mod offer_settings;
mod operator_access;
mod operator_hiring;
mod operator_rentals;
mod rental_business;
mod rental_calendar;
mod ownership_transfer;
mod service_calendar;
pub(crate) mod service_subscriptions;
mod shop_discovery;
mod shop_owner;
mod shop_subscriptions;
mod transfer_records;
mod work_modes;
mod worker_integrity;

async fn fixture() -> (AppState, Router) {
    // Never load .env or accept a production database URL.
    let url =
        std::env::var("GIXBEE_TEST_DATABASE_URL").expect("Set the isolated contract database URL");
    let parsed = reqwest::Url::parse(&url).unwrap();
    assert!(matches!(parsed.host_str(), Some("127.0.0.1" | "localhost")));
    assert!(parsed.path().starts_with("/gixbee_contract_"));
    let config = Config {
        port: 0,
        node_env: "test".into(),
        is_production: false,
        database_url: url.clone(),
        redis_url: "redis://127.0.0.1:1".into(),
        redis_allow_memory_fallback: true,
        jwt_secret: "isolated-contract-test-secret-not-for-release".into(),
        admin_username: None,
        admin_password: None,
        allow_otp_echo: false,
        msg91_auth_key: None,
        msg91_template_id: None,
        msg91_sender_id: "TEST".into(),
        razorpay_key_id: None,
        razorpay_key_secret: None,
        razorpay_webhook_secret: None,
        firebase_key_path: None,
        firebase_project_id: None,
        firebase_client_email: None,
        firebase_private_key: None,
        aadhaar_client_id: None,
        aadhaar_client_secret: None,
        aadhaar_api_base: "http://127.0.0.1:1".into(),
        log_retention_days: 1,
        uploads_dir: "unused-test-uploads".into(),
        webrtc_stun_urls: String::new(),
        webrtc_turn_urls: None,
        webrtc_turn_username: None,
        webrtc_turn_credential: None,
    };
    let http = reqwest::Client::new();
    let state = AppState {
        cache: crate::cache::CacheConfig::from_env(),
        db: sqlx::postgres::PgPoolOptions::new()
            .max_connections(8)
            .connect(&url)
            .await
            .unwrap(),
        redis: Arc::new(crate::redis::RedisStore::for_tests()),
        cache_redis: Arc::new(crate::redis::RedisStore::for_tests()),
        fcm: Arc::new(crate::notifications::FcmService::from_config(
            &config,
            http.clone(),
        )),
        realtime: Arc::new(crate::realtime::RealtimeHub),
        config,
        http,
    };
    let router = crate::routes::api_router().with_state(state.clone());
    (state, router)
}

async fn user(state: &AppState) -> (Uuid, String) {
    let id = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO users (id, "phoneNumber", name) VALUES ($1,$2,'Contract User')"#)
        .bind(id)
        .bind(format!("test-{}", id.simple()))
        .execute(&state.db)
        .await
        .unwrap();
    let token = sign_access(
        state,
        &JwtClaims {
            sub: id.to_string(),
            phoneNumber: None,
            role: Some("CUSTOMER".into()),
            staffRole: None,
            pages: vec![],
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap();
    (id, token)
}

async fn direct_employer(state: &AppState, owner: Uuid) -> Uuid {
    sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status,"hiringProfile")
           VALUES ($1,'Contract Company','Kollam','HIRING','VERIFIED',
                   '{"employerKind":"DIRECT","industries":["Construction"],"roleInBusiness":"Owner","authorised":true}')
           RETURNING id"#,
    )
    .bind(owner)
    .fetch_one(&state.db)
    .await
    .unwrap()
}

async fn legacy_agency(state: &AppState, owner: Uuid) -> Uuid {
    sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status,"hiringProfile")
           VALUES ($1,'Legacy Agency','Kollam','HIRING','VERIFIED','{"employerKind":"STAFFING"}')
           RETURNING id"#,
    )
    .bind(owner)
    .fetch_one(&state.db)
    .await
    .unwrap()
}

async fn api(app: &Router, token: &str, method: &str, path: &str, body: Value) -> (u16, Value) {
    let mut request = Request::builder()
        .method(method)
        .uri(path)
        .header("content-type", "application/json");
    if !token.is_empty() {
        request = request.header("authorization", format!("Bearer {token}"));
    }
    let response = app
        .clone()
        .oneshot(request.body(Body::from(body.to_string())).unwrap())
        .await
        .unwrap();
    let status = response.status().as_u16();
    if status >= 500 {
        if let Some(error) = response.extensions().get::<crate::error::ApiFailureLog>() {
            eprintln!("{method} {path}: {error:?}");
        }
    }
    let bytes = to_bytes(response.into_body(), 1024 * 1024).await.unwrap();
    let value =
        serde_json::from_slice(&bytes).unwrap_or_else(|_| json!(String::from_utf8_lossy(&bytes)));
    (status, value)
}

#[path = "discovery_tests.rs"]
mod discovery_tests;

#[path = "business_review_tests.rs"]
mod business_review_tests;
#[path = "dispute_review_tests.rs"]
mod dispute_review_tests;
#[path = "jobs_review_tests.rs"]
mod jobs_review_tests;

#[tokio::test]
#[ignore = "Requires the isolated session and notification PostgreSQL schema"]
async fn account_switch_transfers_device_and_isolates_durable_notifications() {
    let (state, app) = fixture().await;
    let (a_id, a) = user(&state).await;
    let (b_id, b) = user(&state).await;
    let device = Uuid::new_v4().to_string();
    let registration = json!({"fcmToken":device});
    let endpoint = "/auth/fcm-token";
    assert_eq!(
        api(&app, &a, "PATCH", endpoint, registration.clone())
            .await
            .0,
        200
    );
    let legacy_key = format!("user:fcm:{a_id}");
    state.redis.set(&legacy_key, &device, 60).await.unwrap();
    let path = format!("/admin-user-list/{b_id}/fcm-token");
    assert_eq!(
        api(&app, &b, "PATCH", &path, json!({"token":device}))
            .await
            .0,
        200
    );
    assert!(state.redis.get(&legacy_key).await.unwrap().is_none());
    assert_eq!(
        api(&app, &a, "DELETE", endpoint, registration.clone())
            .await
            .0,
        200
    );
    let owners = sqlx::query_scalar::<_, Uuid>(r#"SELECT id FROM users WHERE "fcmToken"=$1"#)
        .bind(&device)
        .fetch_all(&state.db)
        .await
        .unwrap();
    assert_eq!(owners, vec![b_id]);
    assert_eq!(api(&app, &b, "DELETE", endpoint, registration).await.0, 200);
    let token: Option<String> = sqlx::query_scalar(r#"SELECT "fcmToken" FROM users WHERE id=$1"#)
        .bind(b_id)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert!(token.is_none());

    let aggregate = Uuid::new_v4();
    let mut tx = state.db.begin().await.unwrap();
    crate::outbox::notify(
        &mut tx,
        aggregate,
        a_id,
        "Job application",
        "New candidate",
        json!({"type":"board_application"}),
    )
    .await
    .unwrap();
    tx.commit().await.unwrap();
    let inbox = "/notifications/inbox";
    let (status, alerts) = api(&app, &a, "GET", inbox, Value::Null).await;
    assert_eq!(status, 200, "{alerts}");
    assert_eq!(alerts[0]["type"], "board_application");
    assert!(alerts[0]["timestamp"].is_string());
    let event: Uuid =
        sqlx::query_scalar(r#"DELETE FROM outbox_events WHERE "aggregateId"=$1 RETURNING id"#)
            .bind(aggregate)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(alerts[0]["id"], json!(event));
    assert_eq!(api(&app, &a, "GET", inbox, Value::Null).await.1, alerts);
    assert_eq!(api(&app, &b, "GET", inbox, Value::Null).await.1, json!([]));
    assert_eq!(api(&app, "", "GET", inbox, Value::Null).await.0, 401);
}

#[tokio::test]
#[ignore = "Requires the isolated board, matching and hiring PostgreSQL schema"]
async fn board_schedules_round_trip_and_filter_before_paging() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (_, seeker) = user(&state).await;
    direct_employer(&state, owner_id).await;
    let base = json!({"title":"Board role","description":"Test listing","jobType":"Full Time",
        "workMode":"REMOTE","requiredSkills":["Wiring"]});
    for code in [None, Some("NIGHT"), Some("DAY"), Some("SHIFT")] {
        let mut post = base.clone();
        if let Some(schedule) = code {
            post["workSchedule"] = json!(schedule);
        }
        let (status, created) = api(&app, &owner, "POST", "/hiring/jobs", post).await;
        assert_eq!(status, 200, "{created}");
        assert_eq!(created["workSchedule"], json!(code));
        assert_eq!(created["workSchedules"], json!(code.as_slice()));
        let path = format!("/hiring/jobs/{}", created["id"].as_str().unwrap());
        let (status, detail) = api(&app, &seeker, "GET", &path, Value::Null).await;
        assert_eq!(status, 200, "{detail}");
        assert_eq!(detail["workSchedule"], json!(code));
        assert_eq!(detail["workSchedules"], json!(code.as_slice()));
    }
    let (status, mine) = api(&app, &owner, "GET", "/hiring/my-jobs", Value::Null).await;
    assert_eq!(status, 200, "{mine}");
    assert_eq!(mine.as_array().unwrap().len(), 4);
    let path = "/hiring/jobs/matched?workSchedule=NIGHT&limit=1&page=1";
    let (status, page) = api(&app, &seeker, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{page}");
    assert_eq!(page["items"][0]["workSchedule"], "NIGHT", "{page}");
    assert_eq!(page["items"].as_array().unwrap().len(), 1);
    let (status, all) = api(&app, &seeker, "GET", "/hiring/jobs/matched", Value::Null).await;
    assert_eq!(status, 200, "{all}");
    assert!(all["total"].as_i64().unwrap() >= page["total"].as_i64().unwrap() + 3);
    let mut invalid = base;
    invalid["workSchedule"] = json!("INVALID");
    assert_eq!(
        api(&app, &owner, "POST", "/hiring/jobs", invalid).await.0,
        400
    );
    let path = "/hiring/jobs/matched?workSchedule=INVALID";
    assert_eq!(api(&app, &seeker, "GET", path, Value::Null).await.0, 400);
    for path in [
        "/hiring/jobs?workSchedules=DAY,INVALID",
        "/hiring/jobs/matched?workSchedules=",
    ] {
        assert_eq!(api(&app, &seeker, "GET", path, Value::Null).await.0, 400);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated board, matching and hiring PostgreSQL schema"]
async fn board_schedule_edits_recheck_both_sides_and_preserve_legacy_posts() {
    use admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (uid, seeker) = user(&state).await;
    direct_employer(&state, owner_id).await;
    let role = format!("Schedule-{owner_id}");
    sqlx::query(
        r#"INSERT INTO job_preferences ("userId","jobType","expectedSalary","seekerDetails")
        VALUES ($1,$2,18000,'{"workMode":"REMOTE","workSchedule":"SHIFT","workSchedules":["SHIFT","NIGHT"]}')"#,
    )
    .bind(uid)
    .bind(&role)
    .execute(&state.db)
    .await
    .unwrap();
    let jobs = "/hiring/jobs";
    let post = json!({"title":role, "description":"Board listing", "jobType":"Full Time",
        "workMode":"REMOTE", "workSchedules":["DAY","NIGHT"]});
    let saved = ok(&app, &owner, "POST", jobs, post.clone()).await;
    let id = saved["id"].as_str().unwrap();
    let path = format!("{jobs}/{id}");
    let schedules = format!("{path}/schedules");
    let matches = format!("{path}/matches");
    let feed = format!("{jobs}/matched?category={role}&profilesOnly=true");
    assert_eq!(saved["workSchedule"], "DAY");
    assert_eq!(saved["workSchedules"], post["workSchedules"]);
    for key in ["workSchedule=NIGHT", "workSchedules=SHIFT,NIGHT"] {
        let result = ok(&app, &seeker, "GET", &format!("{feed}&{key}"), Value::Null).await;
        assert_eq!(result["total"], 1, "{result}");
        assert_eq!(result["items"][0]["workSchedules"], post["workSchedules"]);
    }
    let candidates = ok(&app, &owner, "GET", &matches, Value::Null).await;
    assert_eq!(candidates["items"][0]["candidateId"], json!(uid));
    for invalid in [
        json!([]),
        json!(["INVALID"]),
        json!(["DAY", "DAY"]),
        json!("DAY"),
    ] {
        let mut rejected = post.clone();
        rejected["workSchedules"] = invalid.clone();
        assert_eq!(api(&app, &owner, "POST", jobs, rejected).await.0, 400);
        let patch = json!({"workSchedules": invalid});
        assert_eq!(api(&app, &owner, "PATCH", &schedules, patch).await.0, 400);
    }
    let patch = json!({"workSchedules":["DAY"]});
    assert_eq!(
        api(&app, &seeker, "PATCH", &schedules, patch.clone())
            .await
            .0,
        404
    );
    let updated = ok(&app, &owner, "PATCH", &schedules, patch.clone()).await;
    assert_eq!(updated["workSchedules"], patch["workSchedules"]);
    assert_eq!(updated["createdAt"], saved["createdAt"]);
    assert_eq!(
        ok(&app, &seeker, "GET", &feed, Value::Null).await["total"],
        0
    );
    assert_eq!(
        ok(&app, &owner, "GET", &matches, Value::Null).await["items"],
        json!([])
    );
    sqlx::query(r#"UPDATE job_posts SET "workSchedules"=NULL, "workSchedule"='SHIFT' WHERE id=$1"#)
        .bind(Uuid::parse_str(id).unwrap())
        .execute(&state.db)
        .await
        .unwrap();
    let legacy = ok(&app, &seeker, "GET", &feed, Value::Null).await;
    assert_eq!(legacy["items"][0]["workSchedules"], json!(["SHIFT"]));
    let closed = ok(&app, &owner, "PATCH", &path, Value::Null).await;
    assert_eq!(closed["status"], "CLOSED");
    assert_eq!(api(&app, &owner, "PATCH", &schedules, patch).await.0, 404);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn business_ownership_and_calendar_persist() {
    let (state, app) = fixture().await;
    let (_, owner) = user(&state).await;
    let (stranger_id, stranger) = user(&state).await;
    let (status, business) = api(
        &app,
        &owner,
        "POST",
        "/businesses",
        json!({"name":"Test Rentals","type":"RENTAL","address":"Test City"}),
    )
    .await;
    assert_eq!(status, 200, "{business}");
    let path = format!("/businesses/{}", business["id"].as_str().unwrap());
    assert_eq!(
        api(&app, &stranger, "PATCH", &path, json!({"name":"Stolen"}))
            .await
            .0,
        404
    );
    assert_eq!(
        api(
            &app,
            &stranger,
            "POST",
            &format!("{path}/operators"),
            json!({"userId":stranger_id})
        )
        .await
        .0,
        404
    );
    let day = (chrono::Utc::now() + chrono::Duration::days(5)).date_naive();
    let date = json!({"date":day.to_string()});
    // Only service businesses have a service calendar.
    let (status, error) = api(
        &app,
        &owner,
        "POST",
        &format!("{path}/calendar/offline"),
        date.clone(),
    )
    .await;
    assert_eq!(status, 404, "{error}");
    assert_eq!(
        error["message"],
        "Service schedule not found on your account"
    );
    let (status, catering) = api(
        &app,
        &owner,
        "POST",
        "/businesses",
        json!({"name":"Test Catering","type":"SERVICE","serviceType":"CATERING","address":"Test City"}),
    )
    .await;
    assert_eq!(status, 200, "{catering}");
    assert_eq!(catering["status"], "PENDING");
    let id = Uuid::parse_str(catering["id"].as_str().unwrap()).unwrap();
    service_subscriptions::paid(&state, id, "STARTER").await;
    let catering_path = format!("/businesses/{id}");
    let calendar = format!("{catering_path}/calendar/offline");
    let schedule = format!("{catering_path}/operator-schedule");
    let catalogue = format!("/events/catalogues/{id}/CATERING");
    // Staff authorization reloads permissions from PostgreSQL on each request.
    let staff = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO admin_staff (id, username, "passwordHash", "allowedPages")
        VALUES ($1,$2,'unused','businesses')"#,
    )
    .bind(staff)
    .bind(format!("staff-{staff}"))
    .execute(&state.db)
    .await
    .unwrap();
    let admin = sign_access(
        &state,
        &JwtClaims {
            sub: staff.to_string(),
            phoneNumber: None,
            role: Some("ADMIN".into()),
            staffRole: None,
            pages: vec![],
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap();
    for verification in ["PENDING", "REJECTED", "VERIFIED"] {
        if verification != "PENDING" {
            let (status, reviewed) = api(
                &app,
                &admin,
                "PATCH",
                &format!("/businesses/admin/{id}/status"),
                json!({"status":verification,"reviewNote":"Please replace the certificate."}),
            )
            .await;
            assert_eq!(status, 200, "{reviewed}");
            assert_eq!(reviewed["status"], verification);
            let (status, inbox) =
                api(&app, &owner, "GET", "/notifications/inbox", Value::Null).await;
            assert_eq!(status, 200, "{inbox}");
            assert_eq!(inbox[0]["type"], "business_status");
            let body = inbox[0]["body"].as_str().unwrap();
            assert!(!body.contains("posting jobs"));
            if verification == "REJECTED" {
                assert_eq!(
                    reviewed["hiringProfile"]["reviewNote"],
                    "Please replace the certificate."
                );
            } else {
                assert!(body.contains("packages"));
                assert!(reviewed["hiringProfile"]["reviewNote"].is_null());
            }
        }
        let allowed = verification == "VERIFIED";
        let expected = if allowed { 200 } else { 403 };
        for resource in [&schedule, &catalogue] {
            let (status, body) = api(&app, &owner, "GET", resource, Value::Null).await;
            assert_eq!(status, expected, "{verification} {resource}: {body}");
        }
        let (status, body) = api(
            &app,
            &owner,
            "PUT",
            &catalogue,
            json!({"revision":0,"catalogue":{"items":[],"photos":[]}}),
        )
        .await;
        assert_eq!(status, expected, "{verification}: {body}");
        assert_eq!(
            api(&app, &stranger, "POST", &calendar, date.clone())
                .await
                .0,
            404
        );
        let (status, result) = api(&app, &owner, "POST", &calendar, date.clone()).await;
        assert_eq!(status, expected, "{verification}: {result}");
        let (status, read) = api(&app, &owner, "GET", &catering_path, Value::Null).await;
        assert_eq!(status, 200, "{read}");
        if allowed {
            assert_eq!(
                result["offlineDays"],
                json!([format!("{day}T00:00:00.000")])
            );
            assert_eq!(read["offlineDays"], result["offlineDays"]);
        } else {
            assert_eq!(read["offlineDays"], json!([]));
        }
        let (status, result) = api(
            &app,
            &owner,
            "DELETE",
            &format!("{calendar}?date={day}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, expected, "{verification}: {result}");
        if allowed {
            assert_eq!(result["offlineDays"], json!([]));
        }
    }
    assert_eq!(
        api(&app, &owner, "GET", "/businesses/admin/all", Value::Null)
            .await
            .0,
        403
    );
    let moderation = format!(
        "/businesses/admin/{}/status",
        business["id"].as_str().unwrap()
    );
    let (status, verified) = api(
        &app,
        &admin,
        "PATCH",
        &moderation,
        json!({"status":"VERIFIED"}),
    )
    .await;
    assert_eq!(status, 200, "{verified}");
    assert_eq!(verified["status"], "VERIFIED");
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &path,
            json!({"name":"A different business"})
        )
        .await
        .0,
        400
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn rental_price_and_competing_reservations() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (_, renter) = user(&state).await;
    let (_, renter2) = user(&state).await;
    let business: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status)
        VALUES ($1,'Camera Rentals','Test City','RENTAL','PENDING') RETURNING id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let mut listing = json!({"name":"Test Camera","hourlyRate":100,"dailyRate":1000,"minHoursToRent":2,
        "quantity":1,"pickupAddress":"Test City","pickupLat":9.99,"pickupLng":76.28});
    assert_eq!(
        api(&app, &owner, "POST", "/rentals", listing.clone())
            .await
            .0,
        400
    );
    listing["businessId"] = json!(business);
    assert_eq!(
        api(&app, &owner, "POST", "/rentals", listing.clone())
            .await
            .0,
        403
    );
    sqlx::query("UPDATE businesses SET status='VERIFIED' WHERE id=$1")
        .bind(business)
        .execute(&state.db)
        .await
        .unwrap();
    let (status, item) = api(&app, &owner, "POST", "/rentals", listing).await;
    assert_eq!(status, 200, "{item}");
    let start = chrono::Utc::now() + chrono::Duration::days(2);
    let reserve = format!("/rentals/{}/reserve", item["id"].as_str().unwrap());
    let dates = json!({"startTime":start.to_rfc3339(),"endTime":(start+chrono::Duration::hours(49)).to_rfc3339()});
    // A pending reservation already holds the last unit, before owner approval.
    let (a, b) = tokio::join!(
        api(&app, &renter, "POST", &reserve, dates.clone()),
        api(&app, &renter2, "POST", &reserve, dates)
    );
    let mut statuses = [a.0, b.0];
    statuses.sort();
    assert_eq!(statuses, [200, 409], "{a:?} {b:?}");
    let (booking, winner) = if a.0 == 200 {
        (a.1, &renter)
    } else {
        (b.1, &renter2)
    };
    assert_eq!(
        booking["totalPrice"]
            .as_str()
            .unwrap()
            .parse::<f64>()
            .unwrap(),
        3000.0
    );
    let id = Uuid::parse_str(booking["id"].as_str().unwrap()).unwrap();
    let path = format!("/rentals/reservations/{id}");
    for (actor, action, expected) in [
        (winner, "confirm", 403),
        (&owner, "confirm", 200),
        (&owner, "complete", 409),
        (&owner, "start", 409),
    ] {
        let (status, body) = api(
            &app,
            actor,
            "PATCH",
            &format!("{path}/{action}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, expected, "{action}: {body}");
    }

    // Advance the fixture into its reserved interval without waiting two days.
    sqlx::query(
        r#"UPDATE rental_reservations SET "startTime"=(NOW() AT TIME ZONE 'UTC')-INTERVAL '1 hour',
        "endTime"=(NOW() AT TIME ZONE 'UTC')+INTERVAL '48 hours' WHERE id=$1"#,
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    for (actor, action, expected) in [
        (&owner, "start", "CONFIRMED"),
        (winner, "start", "ACTIVE"),
        (&owner, "complete", "ACTIVE"),
        (winner, "complete", "RETURN_PENDING"),
        (winner, "ack/payment", "RETURN_PENDING"),
        (&owner, "ack/payment", "COMPLETED"),
    ] {
        let (status, body) = api(
            &app,
            actor,
            "PATCH",
            &format!("{path}/{action}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{action}: {body}");
        assert_eq!(body["status"], expected, "{action}: {body}");
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_deadline_returns_full_fee_once_when_nobody_is_interested() {
    let (state, app) = fixture().await;
    let (employer, token) = user(&state).await;
    let company = direct_employer(&state, employer).await;
    let (candidate, _) = user(&state).await;
    let no_response = Uuid::new_v4();
    let has_response = Uuid::new_v4();
    let closed_early = Uuid::new_v4();

    for id in [no_response, has_response, closed_early] {
        sqlx::query(r#"INSERT INTO hiring_requests (id,"employerId","jobType","feeAmount","creditApplied","deadlineAt","businessId")
            VALUES ($1,$2,'Electrician',99,30,NOW()+INTERVAL '24 hours',$3)"#)
            .bind(id)
            .bind(employer)
            .bind(company)
            .execute(&state.db)
            .await
            .unwrap();
    }
    sqlx::query(
        r#"INSERT INTO hiring_interests ("requestId","candidateId",response)
        VALUES ($1,$2,'INTERESTED')"#,
    )
    .bind(has_response)
    .bind(candidate)
    .execute(&state.db)
    .await
    .unwrap();
    // Concurrent scheduler tests must never see a due request before its responses exist.
    sqlx::query(
        r#"UPDATE hiring_requests SET "createdAt"=NOW()-INTERVAL '25 hours',
               "deadlineAt"=NOW()-INTERVAL '1 hour' WHERE id IN ($1,$2)"#,
    )
    .bind(no_response)
    .bind(has_response)
    .execute(&state.db)
    .await
    .unwrap();

    for (id, expected_coins) in [
        (no_response, 99.0),
        (has_response, 0.0),
        (closed_early, 0.0),
    ] {
        let path = format!("/hiring/match/requests/{id}/close");
        let (status, detail) = api(&app, &token, "POST", &path, Value::Null).await;
        assert_eq!(status, 200, "{detail}");
        assert_eq!(detail["hiringCoinsReturned"].as_f64(), Some(expected_coins));
        assert_eq!(api(&app, &token, "POST", &path, Value::Null).await.0, 400);
    }
    let (status, balance) = api(&app, &token, "GET", "/hiring/match/credit", Value::Null).await;
    assert_eq!(status, 200, "{balance}");
    assert_eq!(balance["availableHiringCoins"], 99);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn profile_role_changes_require_a_matching_position_and_reset_old_skills() {
    let (state, app) = fixture().await;
    let (_, owner) = user(&state).await;
    let driver = Uuid::new_v4().to_string();
    sqlx::query("INSERT INTO hiring_positions (id,label) VALUES ($1,'Driver')")
        .bind(&driver)
        .execute(&state.db)
        .await
        .unwrap();
    let (status, profile) = api(
        &app,
        &owner,
        "POST",
        "/hiring/match/preferences",
        json!({"jobType":"Electrician","skills":["Wiring"],"expectedSalary":20000}),
    )
    .await;
    assert_eq!(status, 200, "{profile}");
    let path = format!(
        "/hiring/match/preferences/{}",
        profile["id"].as_str().unwrap()
    );
    for invalid in [
        json!({"jobType":"Driver"}),
        json!({"positionId":driver,"jobType":"Plumber"}),
        json!({"positionId":driver}),
    ] {
        let (status, error) = api(&app, &owner, "PATCH", &path, invalid).await;
        assert_eq!(status, 400, "{error}");
    }
    let (status, saved) = api(
        &app,
        &owner,
        "PATCH",
        &path,
        json!({"expectedSalary":22000}),
    )
    .await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["jobType"], "Electrician");
    assert_eq!(saved["skills"], json!(["Wiring"]));
    let (status, saved) = api(
        &app,
        &owner,
        "PATCH",
        &path,
        json!({"positionId":driver,"jobType":"Driver"}),
    )
    .await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["jobType"], "Driver");
    assert_eq!(saved["positionId"], driver);
    assert_eq!(saved["skills"], json!([]));
    assert_eq!(saved["skillIds"], json!([]));
    assert_eq!(saved["specializationIds"], json!([]));
    let (status, _) = api(&app, &owner, "PATCH", &path, json!({"jobType":"Cook"})).await;
    assert_eq!(status, 400);
    let (status, saved) = api(&app, &owner, "PATCH", &path, json!({"skills":["Driving"]})).await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["jobType"], "Driver");
    assert_eq!(saved["skills"], json!(["Driving"]));
}

fn candidate_by_id(detail: &Value, id: Uuid) -> &Value {
    let id = id.to_string();
    detail["candidates"]
        .as_array()
        .unwrap()
        .iter()
        .find(|candidate| candidate["candidateId"] == id)
        .expect("expected the responding candidate in the employer's shortlist")
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn profiles_and_hiring_require_ownership_and_funding() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (candidate_id, stranger) = availability::ready_seeker(&state, &app).await;
    let (status, profile) = api(&app,&owner,"POST","/hiring/match/preferences",json!({
        "jobType":"Electrician","skills":["Wiring"],"expectedSalary":20000,"preferredLocation":"Test City",
        "employmentType":"FULL_TIME","experienceYears":3,"noticePeriod":"DAYS_30"
    })).await;
    assert_eq!(status, 200, "{profile}");
    assert_eq!(profile["skills"], json!(["Wiring"]));
    assert_eq!(profile["employmentType"], "FT");
    let path = format!(
        "/hiring/match/preferences/{}",
        profile["id"].as_str().unwrap()
    );
    assert_eq!(
        api(&app, &stranger, "PATCH", &path, json!({"expectedSalary":1}))
            .await
            .0,
        404
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &path, json!({"jobType":"Driver"}))
            .await
            .0,
        400
    );
    assert_eq!(api(&app, &owner, "DELETE", &path, Value::Null).await.0, 400);
    let company = direct_employer(&state, owner_id).await;
    let agency = legacy_agency(&state, owner_id).await;
    let qualification = Uuid::new_v4().to_string();
    let sector = Uuid::new_v4().to_string();
    let position = Uuid::new_v4().to_string();
    sqlx::query("INSERT INTO hiring_sectors (id,label) VALUES ($1,'Electrical')")
        .bind(&sector)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query("INSERT INTO hiring_positions (id,label) VALUES ($1,'Electrician')")
        .bind(&position)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(r#"INSERT INTO hiring_sector_positions ("sectorId","positionId") VALUES ($1,$2)"#)
        .bind(&sector)
        .bind(&position)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query("INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Test Diploma')")
        .bind(&qualification)
        .execute(&state.db)
        .await
        .unwrap();
    let criteria = json!({"jobType":"Electrician","salaryMin":10000,"salaryMax":25000,"skills":["Wiring"],"vacancies":1,
        "sectorId":sector,"positionId":position,"workMode":"REMOTE",
        "qualificationId":qualification,"minimumMarksBps":5000});
    // A direct listing on the same account cannot authorise an agency request.
    let mut stale = criteria.clone();
    stale["businessId"] = json!(agency);
    let (status, body) = api(&app, &owner, "POST", "/hiring/match/requests", stale).await;
    assert_eq!(status, 400, "{body}");
    let (status, quote) = api(
        &app,
        &owner,
        "POST",
        "/hiring/match/requests",
        criteria.clone(),
    )
    .await;
    assert_eq!(status, 200, "{quote}");
    assert_eq!(quote["needsPayment"], true);
    let count: i64 =
        sqlx::query_scalar(r#"SELECT COUNT(*) FROM hiring_requests WHERE "employerId"=$1"#)
            .bind(owner_id)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(count, 0);
    sqlx::query(r#"UPDATE users SET "hiringCreditBalance"=49 WHERE id=$1"#)
        .bind(owner_id)
        .execute(&state.db)
        .await
        .unwrap();
    let (status, created) = api(&app, &owner, "POST", "/hiring/match/requests", criteria).await;
    assert_eq!(status, 200, "{created}");
    assert_eq!(created["request"]["businessId"], json!(company));
    let path = format!(
        "/hiring/match/requests/{}",
        created["request"]["id"].as_str().unwrap()
    );
    assert_eq!(api(&app, "", "GET", &path, Value::Null).await.0, 401);
    assert_eq!(api(&app, &stranger, "GET", &path, Value::Null).await.0, 404);
    assert_eq!(api(&app, &owner, "GET", &path, Value::Null).await.0, 200);
    let (status, candidate) = api(
        &app,
        &stranger,
        "POST",
        "/hiring/match/preferences",
        json!({
            "jobType":"Electrician","expectedSalary":19000,"skills":["Wiring"],"employmentType":"FT",
            "positionId":position,"sectorId":sector,"qualificationId":qualification
        }),
    )
    .await;
    assert_eq!(status, 200, "{candidate}");
    let request_id = Uuid::parse_str(created["request"]["id"].as_str().unwrap()).unwrap();
    // Simulate delivery only. Sharing the profile and contact each require a candidate action.
    let interest_id: Uuid = sqlx::query_scalar(
        r#"INSERT INTO hiring_interests ("requestId","candidateId","preferenceId",response)
           VALUES ($1,$2,$3,'PENDING') ON CONFLICT ("requestId","candidateId")
           DO UPDATE SET "preferenceId"=excluded."preferenceId" RETURNING id"#,
    )
    .bind(request_id)
    .bind(candidate_id)
    .bind(Uuid::parse_str(candidate["id"].as_str().unwrap()).unwrap())
    .fetch_one(&state.db)
    .await
    .unwrap();
    let pending = admin_dispatch::ok(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(pending["candidates"], json!([]));
    let progress = format!("/hiring/match/interests/{interest_id}/progress");
    assert_eq!(
        api(&app, &owner, "GET", &progress, Value::Null).await.0,
        404
    );
    // Delivery alone cannot bypass the work preference and minimum marks.
    assert_eq!(
        admin_dispatch::ok(&app, &stranger, "GET", "/hiring/match/offers", Value::Null).await,
        json!([])
    );
    admin_dispatch::ok(
        &app,
        &stranger,
        "PATCH",
        &format!(
            "/hiring/match/preferences/{}",
            candidate["id"].as_str().unwrap()
        ),
        json!({"seekerDetails":{"accountMatching":true,"profileName":"Electrician",
            "locations":[],"workModes":["REMOTE"],"workSchedules":["DAY"],
            "qualificationMarksBps":5000,"qualificationCourseStatus":"COMPLETED"}}),
    )
    .await;
    let offers =
        admin_dispatch::ok(&app, &stranger, "GET", "/hiring/match/offers", Value::Null).await;
    assert_eq!(offers[0]["businessName"], "Contract Company");
    let respond = format!("/hiring/match/offers/{request_id}/respond");
    let accepted = admin_dispatch::ok(
        &app,
        &stranger,
        "POST",
        &respond,
        json!({"interested":true}),
    )
    .await;
    assert_eq!(accepted["response"], "INTERESTED");
    let progress = admin_dispatch::ok(&app, &owner, "GET", &progress, Value::Null).await;
    assert_eq!(progress["progress"]["sharedWith"], json!(owner_id));
    assert!(progress["candidatePhone"].is_null());
    let (_, detail) = api(&app, &owner, "GET", &path, Value::Null).await;
    let responding = candidate_by_id(&detail, candidate_id);
    assert!(responding["phone"].is_null(), "{detail}");
    let interest = responding["interestId"].as_str().unwrap();
    let interest_path = format!("/hiring/match/interests/{interest}/decision");
    assert_eq!(
        api(
            &app,
            &stranger,
            "PATCH",
            &interest_path,
            json!({"decision":"SHORTLISTED"})
        )
        .await
        .0,
        400
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &interest_path,
            json!({"decision":"HIRED"})
        )
        .await
        .0,
        409
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &interest_path,
            json!({"decision":"SHORTLISTED"})
        )
        .await
        .0,
        200
    );
    let (_, detail) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert!(
        candidate_by_id(&detail, candidate_id)["phone"].is_null(),
        "{detail}"
    );
    let share = format!("/hiring/match/interests/{interest}/progress/share-contact");
    let request_contact = format!("/hiring/match/interests/{interest}/progress/request-contact");
    let requested = admin_dispatch::ok(&app, &owner, "POST", &request_contact, json!({})).await;
    let consent = json!({"revision":requested["revision"]});
    let candidate_view = admin_dispatch::ok(&app, &stranger, "POST", &share, consent.clone()).await;
    // Candidate consent cannot implicitly share the employer's number.
    assert_eq!(candidate_view["contactShared"], true);
    assert!(candidate_view["businessPhone"].is_null());
    assert!(candidate_view["candidatePhone"].is_null());
    let (_, detail) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert!(
        candidate_by_id(&detail, candidate_id)["phone"].is_string(),
        "{detail}"
    );
    let block = format!("/messages/jobs/{interest}/block");
    admin_dispatch::ok(&app, &stranger, "POST", &block, json!({"blocked":true})).await;
    let blocked = admin_dispatch::ok(&app, &owner, "GET", &path, Value::Null).await;
    let row = candidate_by_id(&blocked, candidate_id);
    assert!(row["phone"].is_null());
    assert_eq!(row["canChat"], false);
    assert_eq!(row["jobChatId"], interest);
    assert_eq!(
        api(&app, &owner, "POST", &request_contact, json!({}))
            .await
            .0,
        403
    );
    assert_eq!(api(&app, &stranger, "POST", &share, consent).await.0, 403);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_deadline_delivers_shortlist_idempotently() {
    let (state, app) = fixture().await;
    let (employer, _token) = user(&state).await;
    let company = direct_employer(&state, employer).await;
    let request_id = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO hiring_requests (id,"employerId","jobType","feeAmount","creditApplied","deadlineAt","businessId")
        VALUES ($1,$2,'Expired Contract Role',49,49,NOW()-INTERVAL '1 minute',$3)"#)
        .bind(request_id).bind(employer).bind(company).execute(&state.db).await.unwrap();
    let (a, b) = tokio::join!(
        crate::matching::poll_for_tests(&state),
        crate::matching::poll_for_tests(&state)
    );
    a.unwrap();
    b.unwrap();
    let status: String = sqlx::query_scalar("SELECT status::text FROM hiring_requests WHERE id=$1")
        .bind(request_id)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(status, "DELIVERED");
    let events: i64 =
        sqlx::query_scalar(r#"SELECT COUNT(*) FROM outbox_events WHERE "aggregateId"=$1"#)
            .bind(request_id)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(events, 1);
    let _ = app;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema with address_locations.sql"]
async fn address_pin_and_service_coverage() {
    let (state, app) = fixture().await;
    let (_, owner) = user(&state).await;
    let (_, other) = user(&state).await;
    let place = Uuid::new_v4().to_string();
    let name = format!("Town-{place}");
    let city = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng)
        VALUES ($1,'PLACE',$2,'Kerala',9.38,76.57)"#,
    )
    .bind(&place)
    .bind(&name)
    .execute(&state.db)
    .await
    .unwrap();
    let pin = json!({"locality":name,"state":"Keralam","lat":9.38,"lng":76.57});
    let (status, found) = api(&app, &owner, "POST", "/cities/resolve-place", pin).await;
    assert_eq!(status, 200, "{found}");
    assert_eq!(found["id"], place);
    let (status, business) = api(
        &app,
        &owner,
        "POST",
        "/businesses",
        json!({"type":"RENTAL","name":"Rental","address":name,"locationId":place,
            "pinLat":9.38,"pinLng":76.57}),
    )
    .await;
    assert_eq!(status, 200, "{business}");
    assert_eq!(business["locationId"], place);
    assert_eq!(business["pinLat"], 9.38);
    assert!(business["cityId"].is_null());
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM cities WHERE name=$1")
        .bind(&name)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(count, 0);

    sqlx::query(
        r#"INSERT INTO cities (id,name,state,lat,lng,"isActive")
        VALUES ($1,$2,'Kerala',9.38,76.57,true)"#,
    )
    .bind(city)
    .bind(&name)
    .execute(&state.db)
    .await
    .unwrap();
    for invalid in [
        json!({"line":"Invalid","lat":9.38}),
        json!({"line":"Invalid","lat":0,"lng":0}),
        json!({"line":"Invalid","locationId":place,"cityId":Uuid::new_v4()}),
    ] {
        assert_eq!(
            api(&app, &owner, "POST", "/addresses", invalid).await.0,
            400
        );
    }
    let (status, saved) = api(
        &app,
        &owner,
        "POST",
        "/addresses",
        json!({"line":"House 1","locationId":place,"lat":9.38,"lng":76.57}),
    )
    .await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["cityId"], city.to_string());
    assert_eq!(saved["lat"], 9.38);
    let path = format!("/addresses/{}/coords", saved["id"].as_str().unwrap());
    let moved = json!({"lat":9.33,"lng":76.69});
    assert_eq!(
        api(&app, &other, "PATCH", &path, moved.clone()).await.0,
        404
    );
    let (status, updated) = api(&app, &owner, "PATCH", &path, moved).await;
    assert_eq!(status, 200, "{updated}");
    assert!(updated["locationId"].is_null() && updated["cityId"].is_null());
    assert_eq!(updated["lng"], 76.69);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema with address_locations.sql"]
async fn business_pin_and_locality_stay_together() {
    let (state, app) = fixture().await;
    let (_, owner) = user(&state).await;
    let place = Uuid::new_v4().to_string();
    let nearby = format!("near-{place}");
    let alias = format!("alias-{place}");
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng)
           VALUES ($1,'PLACE',$1,'Kerala',9.38,76.57), ($2,'PLACE',$2,'Kerala',9.39,76.57)"#,
    )
    .bind(&place)
    .bind(&nearby)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(r#"INSERT INTO hiring_location_aliases ("locationId",alias) VALUES ($1,$2)"#)
        .bind(&place)
        .bind(&alias)
        .execute(&state.db)
        .await
        .unwrap();
    let valid = json!({"type":"RENTAL","name":"Rental","address":"Map address",
        "locationId":place,"pinLat":9.38,"pinLng":76.57,"pinLocality":alias,"pinState":"Keralam"});
    let mut wrong_town = valid.clone();
    wrong_town["locationId"] = json!(nearby);
    let mut wrong_state = valid.clone();
    wrong_state["pinState"] = json!("Karnataka");
    let far = json!({"type":"RENTAL","name":"Rental","address":"Far away",
        "locationId":place,"pinLat":8.4,"pinLng":76.96});
    for body in [&wrong_town, &wrong_state, &far] {
        let (status, error) = api(&app, &owner, "POST", "/businesses", body.clone()).await;
        assert_eq!(status, 400, "{error}");
    }

    let (status, saved) = api(&app, &owner, "POST", "/businesses", valid).await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["locationId"], place);
    let path = format!("/businesses/{}", saved["id"].as_str().unwrap());
    for body in [
        wrong_town,
        far,
        json!({"address":"Replacement"}),
        json!({"locationId":nearby}),
        json!({"pinLat":8.4,"pinLng":76.96}),
        json!({"address":"Replacement","pinLat":null,"pinLng":null}),
    ] {
        let (status, error) = api(&app, &owner, "PATCH", &path, body).await;
        assert_eq!(status, 400, "{error}");
    }
    let (status, unchanged) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(status, 200, "{unchanged}");
    assert_eq!(unchanged["location"], "Map address");
    assert_eq!(unchanged["locationId"], place);
    assert_eq!(unchanged["pinLat"], 9.38);

    let moved = json!({"address":"New map address","locationId":nearby,
        "pinLat":9.39,"pinLng":76.57,"pinLocality":nearby,"pinState":"Kerala"});
    let (status, updated) = api(&app, &owner, "PATCH", &path, moved).await;
    assert_eq!(status, 200, "{updated}");
    assert_eq!(updated["locationId"], nearby);
    assert_eq!(updated["pinLat"], 9.39);

    let unlisted = json!({"address":"Unlisted village","pinLat":8.4,"pinLng":76.96});
    let (status, updated) = api(&app, &owner, "PATCH", &path, unlisted).await;
    assert_eq!(status, 200, "{updated}");
    assert_eq!(updated["location"], "Unlisted village");
    assert!(updated["locationId"].is_null() && updated["cityId"].is_null());
    assert_eq!(updated["pinLat"], 8.4);
}
