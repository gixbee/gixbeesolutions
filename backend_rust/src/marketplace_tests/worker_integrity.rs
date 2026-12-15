use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Uuid, Value};
use crate::workers::{find_broadcast_target_ids, record_strike};

fn admin(state: &AppState, page: &str) -> String {
    sign_access(
        state,
        &JwtClaims {
            sub: "env-admin".into(),
            phoneNumber: None,
            role: Some("ADMIN".into()),
            staffRole: Some("STAFF".into()),
            pages: vec![page.into()],
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap()
}

async fn worker(state: &AppState) -> (Uuid, String) {
    let (uid, token) = user(state).await;
    sqlx::query(
        r#"INSERT INTO worker_profiles (id, "userId", skills, "activeSkills", languages,
             "hourlyRate", "lastLat", "lastLng")
           VALUES ($1,$2,'Wiring,Plumbing','Wiring','English',200,9.38,76.57)"#,
    )
    .bind(Uuid::new_v4())
    .bind(uid)
    .execute(&state.db)
    .await
    .unwrap();
    (uid, token)
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn appeals_are_owned_persisted_and_resolved_once() {
    let (state, app) = fixture().await;
    let (uid, pro) = worker(&state).await;
    let (_, stranger) = user(&state).await;
    let reviewer = admin(&state, "disputes");
    let mut last = String::new();
    for _ in 0..3 {
        last = Uuid::new_v4().to_string();
        record_strike(
            &state,
            &uid.to_string(),
            "GPS_FORFEIT",
            &last,
            "No progress",
        )
        .await
        .unwrap();
    }
    record_strike(
        &state,
        &uid.to_string(),
        "GPS_FORFEIT",
        &last,
        "No progress",
    )
    .await
    .unwrap();
    let path = "/workers/me/strikes";
    let (status, history) = api(&app, &pro, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{history}");
    assert_eq!(history["strikeCount"], 3);
    assert_eq!(history["suspended"], true);
    let strikes = history["strikes"].as_array().unwrap();
    assert_eq!(strikes.len(), 3);
    let id = strikes[0]["id"].as_str().unwrap();
    let appeal = format!("{path}/{id}/appeal");
    let resolve = format!("/workers/admin/strikes/{id}/resolve");
    let message = json!({"message":"  Lost GPS  "});
    let decision = json!({"overturn":true,"note":"GPS outage confirmed"});
    assert_eq!(
        api(&app, &stranger, "POST", &appeal, message.clone())
            .await
            .0,
        404
    );
    assert_eq!(
        api(&app, &pro, "POST", &appeal, json!({"message":"  "}))
            .await
            .0,
        400
    );
    assert_eq!(
        api(&app, &reviewer, "PATCH", &resolve, decision.clone())
            .await
            .0,
        409
    );
    for _ in 0..2 {
        assert_eq!(
            api(&app, &pro, "POST", &appeal, message.clone()).await.0,
            200
        );
    }
    assert_eq!(
        api(&app, &pro, "POST", &appeal, json!({"message":"Changed"}))
            .await
            .0,
        409
    );
    let pending = "/workers/admin/strikes?status=APPEALED";
    assert_eq!(api(&app, &pro, "GET", pending, Value::Null).await.0, 403);
    let (status, queue) = api(&app, &reviewer, "GET", pending, Value::Null).await;
    assert_eq!(status, 200, "{queue}");
    let entry = queue
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["id"] == id)
        .unwrap();
    assert_eq!(entry["appealMessage"], "Lost GPS");
    assert!(entry["appealedAt"].is_string());
    assert_eq!(
        api(
            &app,
            &admin(&state, "verifications"),
            "PATCH",
            &resolve,
            decision.clone()
        )
        .await
        .0,
        403
    );
    let (a, b) = tokio::join!(
        api(&app, &reviewer, "PATCH", &resolve, decision.clone()),
        api(&app, &reviewer, "PATCH", &resolve, decision)
    );
    assert_eq!((a.0, b.0), (200, 200), "{a:?} {b:?}");
    assert_eq!(
        api(
            &app,
            &reviewer,
            "PATCH",
            &resolve,
            json!({"overturn":false})
        )
        .await
        .0,
        409
    );
    let (_, history) = api(&app, &pro, "GET", path, Value::Null).await;
    assert_eq!(history["strikeCount"], 2);
    assert_eq!(history["suspended"], false);
    let reviewed = history["strikes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["id"] == id)
        .unwrap();
    assert_eq!(reviewed["resolutionNote"], "GPS outage confirmed");
    assert_eq!(reviewed["status"], "OVERTURNED");
    let profile: (i32, bool) =
        sqlx::query_as(r#"SELECT "strikeCount","isActive" FROM worker_profiles WHERE "userId"=$1"#)
            .bind(uid)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(profile, (2, false));
    let sent: i64 = sqlx::query_scalar(r#"SELECT count(*) FROM outbox_events WHERE "aggregateId"=$1 AND type='marketplace.notify'"#)
        .bind(Uuid::parse_str(id).unwrap()).fetch_one(&state.db).await.unwrap();
    assert_eq!(sent, 1);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn manual_review_dispatch_and_rejection_agree() {
    let (state, app) = fixture().await;
    let (uid, pro) = worker(&state).await;
    let reviewer = admin(&state, "verifications");
    let (requester, customer) = user(&state).await;
    let review = format!("/workers/admin/{uid}/verification");
    let (status, response) = api(
        &app,
        &reviewer,
        "PATCH",
        &review,
        json!({"status":"VERIFIED"}),
    )
    .await;
    assert_eq!(status, 200, "{response}");
    let (_, identity) = api(
        &app,
        &pro,
        "GET",
        "/talent/verification/status",
        Value::Null,
    )
    .await;
    assert_eq!(identity["professionalStatus"], "VERIFIED");
    assert_eq!(identity["verified"], false);
    assert_eq!(identity["available"], false);
    sqlx::query(r#"INSERT INTO job_credits ("userId",balance) VALUES ($1,1)"#)
        .bind(uid)
        .execute(&state.db)
        .await
        .unwrap();
    let id = uid.to_string();
    let live = "/workers/live-toggle";
    let on = json!({"active":true, "lat":9.38, "lng":76.57});
    let (status, result) = api(&app, &pro, "POST", live, on.clone()).await;
    assert_eq!(status, 200, "{result}");
    let account = format!("/admin-user-list/{uid}/status");
    let staff = admin(&state, "users");
    for decision in ["REJECTED", "APPROVED"] {
        let (status, result) =
            api(&app, &staff, "PATCH", &account, json!({"status":decision})).await;
        assert_eq!(status, 200, "{result}");
        let (status, dash) = api(&app, &pro, "GET", "/workers/me/dashboard", Value::Null).await;
        assert_eq!(status, 200, "{dash}");
        assert_eq!(dash["isActive"], false);
        assert_eq!(dash["canAcceptInstantJobs"], decision == "APPROVED");
        let (status, result) = api(&app, &pro, "POST", live, on.clone()).await;
        assert_eq!(
            status,
            if decision == "APPROVED" { 200 } else { 403 },
            "{result}"
        );
    }
    let customer_id = requester.to_string();
    // Skill cache missing, healthy geo index. A disabled trade must not be offered.
    assert_eq!(
        find_broadcast_target_ids(&state, &customer_id, "Wiring", 9.38, 76.57, &[], 1.0)
            .await
            .unwrap(),
        vec![id.clone()]
    );
    assert!(
        find_broadcast_target_ids(&state, &customer_id, "Plumbing", 9.38, 76.57, &[], 1.0)
            .await
            .unwrap()
            .is_empty()
    );
    let (_, details) = api(
        &app,
        &customer,
        "GET",
        &format!("/workers/{id}"),
        Value::Null,
    )
    .await;
    assert_eq!(details["image_url"], "");
    assert_eq!(details["id"], id);
    assert_eq!(details["userId"], id);
    assert!(details.get("lastLat").is_none());
    // Hide the member and retain a distant member. A healthy empty local
    // result must not be expanded again using all active workers.
    let far = Uuid::new_v4().to_string();
    state.redis.geo_rem(&id).await.unwrap();
    state.redis.geo_add(&far, 20.0, 76.57).await.unwrap();
    assert!(
        find_broadcast_target_ids(&state, &customer_id, "Wiring", 9.38, 76.57, &[], 1.0)
            .await
            .unwrap()
            .is_empty()
    );
    state.redis.geo_rem(&far).await.unwrap();
    // Now the index itself is cold. Bounded fallback uses the live heartbeat.
    assert_eq!(
        find_broadcast_target_ids(&state, &customer_id, "Wiring", 9.38, 76.57, &[], 1.0)
            .await
            .unwrap(),
        vec![id.clone()]
    );
    let bid = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO bookings (id,"customerId","operatorId",skill,type,status,amount,"scheduledAt")
        VALUES ($1,$2,$3,'Wiring','INSTANT','REQUESTED',300,now())"#)
        .bind(bid).bind(requester).bind(uid).execute(&state.db).await.unwrap();
    let (status, response) = api(
        &app,
        &reviewer,
        "PATCH",
        &review,
        json!({"status":"REJECTED"}),
    )
    .await;
    assert_eq!(status, 200, "{response}");
    let profile: (bool, bool, String) = sqlx::query_as(
        r#"SELECT w."isActive",u."isVerified",u."approvalStatus"::text
        FROM worker_profiles w JOIN users u ON u.id=w."userId" WHERE u.id=$1"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(profile, (false, false, "REJECTED".into()));
    assert!(state
        .redis
        .get_worker_location(&id)
        .await
        .unwrap()
        .is_none());
    assert!(
        find_broadcast_target_ids(&state, &customer_id, "Wiring", 9.38, 76.57, &[], 1.0)
            .await
            .unwrap()
            .is_empty()
    );
    let (status, response) = api(
        &app,
        &pro,
        "PATCH",
        &format!("/bookings/{bid}/accept"),
        Value::Null,
    )
    .await;
    assert_eq!(status, 403, "{response}");
}
