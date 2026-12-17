//! Instant Help and Earn Hourly must use the same trade-scoped skill IDs.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

const MASTER: &str = "/master-entries";
const SKILLS: &str = "/talent/skills";
const INSTANT: &str = "/bookings/instant";

async fn ok(app: &Router, token: &str, method: &str, path: &str, body: Value) -> Value {
    let (status, result) = api(app, token, method, path, body).await;
    assert_eq!(status, 200, "{method} {path}: {result}");
    result
}

fn admin(state: &AppState) -> String {
    sign_access(
        state,
        &JwtClaims {
            sub: "env-admin".into(),
            phoneNumber: None,
            role: Some("ADMIN".into()),
            staffRole: Some("STAFF".into()),
            pages: vec!["master-entries".into(), "verifications".into()],
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap()
}

async fn choices(app: &Router, trade: &str) -> Vec<Value> {
    let trade = trade.replace(' ', "%20");
    let path = format!("{MASTER}?type=PRO_SUB_SKILL&category={trade}&isActive=true");
    ok(app, "", "GET", &path, Value::Null)
        .await
        .as_array()
        .unwrap()
        .clone()
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn default_trades_each_offer_six_distinct_described_skills() {
    let (_, app) = fixture().await;
    let trades = ok(
        &app,
        "",
        "GET",
        "/master-entries?type=PRO_TRADE&isActive=true",
        Value::Null,
    )
    .await;
    for name in [
        "Electrician",
        "Plumber",
        "Driver",
        "Cleaner",
        "Cook",
        "Security",
        "Carpenter",
        "Appliance Technician",
        "Beautician",
        "Nurse",
    ] {
        assert!(
            trades
                .as_array()
                .unwrap()
                .iter()
                .any(|t| t["label"] == name),
            "{name}"
        );
        let skills = choices(&app, name).await;
        assert_eq!(skills.len(), 6, "{name}: {skills:?}");
        let mut labels = std::collections::HashSet::new();
        for entry in skills {
            let label = entry["label"].as_str().unwrap().trim().to_lowercase();
            assert_eq!(entry["category"], name);
            assert!(!label.is_empty() && label != "other" && labels.insert(label));
            assert!(!entry["value"].as_str().unwrap().trim().is_empty());
        }
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn master_enforces_six_active_skills_even_under_concurrent_edits() {
    let (state, app) = fixture().await;
    let staff = admin(&state);
    let (_, customer) = user(&state).await;
    let trade = format!("Trade{}", Uuid::new_v4().simple());
    let mapping = |label: &str| json!({"type":"PRO_SUB_SKILL","category":trade,"label":label,"value":"Installation"});
    assert_eq!(
        api(&app, &customer, "POST", MASTER, mapping("Fan")).await.0,
        403
    );
    assert_eq!(
        api(&app, &staff, "POST", MASTER, mapping("Fan")).await.0,
        400
    );
    ok(
        &app,
        &staff,
        "POST",
        MASTER,
        json!({"type":"PRO_TRADE","label":trade}),
    )
    .await;
    assert!(choices(&app, &trade).await.is_empty());
    let fan = ok(&app, &staff, "POST", MASTER, mapping("Fan")).await;
    let path = format!("{MASTER}/{}", fan["id"].as_str().unwrap());
    for invalid in ["  FAN ", "Other"] {
        let response = api(&app, &staff, "POST", MASTER, mapping(invalid)).await;
        assert!(matches!(response.0, 400 | 409), "{response:?}");
    }
    for name in ["Light", "Socket", "Wiring", "Meter"] {
        ok(&app, &staff, "POST", MASTER, mapping(name)).await;
    }
    let (a, b) = tokio::join!(
        api(&app, &staff, "POST", MASTER, mapping("Pump")),
        api(&app, &staff, "POST", MASTER, mapping("Bell"))
    );
    assert!(
        matches!((a.0, b.0), (200, 400 | 409) | (400 | 409, 200)),
        "{a:?} {b:?}"
    );
    let active = choices(&app, &trade).await;
    assert_eq!(active.len(), 6);
    let ids: Vec<Uuid> = active
        .iter()
        .map(|e| Uuid::parse_str(e["id"].as_str().unwrap()).unwrap())
        .collect();
    ok(&app, &customer, "POST", INSTANT, request(&trade, &ids)).await;
    let fan_id = Uuid::parse_str(fan["id"].as_str().unwrap()).unwrap();
    ok(&app, &staff, "PATCH", &path, json!({"label":"Ceiling fan"})).await;
    let renamed = ok(&app, &customer, "POST", INSTANT, request(&trade, &[fan_id])).await;
    assert!(renamed["booking"]["description"]
        .as_str()
        .unwrap()
        .contains("Ceiling fan"));
    ok(&app, &staff, "DELETE", &path, Value::Null).await;
    ok(&app, &staff, "POST", MASTER, mapping("Inverter")).await;
    let response = api(&app, &staff, "PATCH", &path, json!({"isActive":true})).await;
    assert!(matches!(response.0, 400 | 409), "{response:?}");
    let current = choices(&app, &trade).await;
    assert_eq!(current.len(), 6);
    assert!(current.iter().all(|e| e["id"] != fan["id"]));
    assert!(current.iter().any(|e| e["label"] == "Inverter"));
    let stale = json!({"skillName":trade,"rate":200,"subSkillIds":[fan["id"]]});
    assert_eq!(api(&app, &customer, "POST", SKILLS, stale).await.0, 400);
    assert_eq!(
        api(&app, &customer, "POST", INSTANT, request(&trade, &ids))
            .await
            .0,
        400
    );
    let mut seven = ids;
    seven.push(id(&app, &trade, "Inverter").await);
    assert_eq!(
        api(&app, &customer, "POST", INSTANT, request(&trade, &seven))
            .await
            .0,
        400
    );
}

fn request(trade: &str, ids: &[Uuid]) -> Value {
    json!({"clientRequestId":Uuid::new_v4(), "skill":trade, "subSkillIds":ids,
           "serviceLocation":"Test pin", "serviceLat":9.38, "serviceLng":76.57, "amount":200})
}

async fn id(app: &Router, trade: &str, label: &str) -> Uuid {
    let entries = choices(app, trade).await;
    let row = entries
        .iter()
        .find(|entry| entry["label"] == label)
        .unwrap();
    Uuid::parse_str(row["id"].as_str().unwrap()).unwrap()
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn both_flows_reject_foreign_and_duplicate_ids_and_preserve_legacy_edits() {
    let (state, app) = fixture().await;
    let (_, token) = user(&state).await;
    let fan = id(&app, "Electrician", "Fan").await;
    let light = id(&app, "Electrician", "Light").await;
    let leak = id(&app, "Plumber", "Leakage").await;
    let offer = |ids: &[Uuid]| json!({"skillName":"Electrician","rate":200,"subSkillIds":ids});
    let saved = ok(&app, &token, "POST", SKILLS, offer(&[light, fan])).await;
    assert_eq!(saved["subSkillIds"], json!([light, fan]));
    assert_eq!(saved["subSkillLabels"], json!(["Light", "Fan"]));
    for invalid in [[fan, leak], [fan, fan], [light, Uuid::new_v4()]] {
        assert_eq!(
            api(&app, &token, "POST", SKILLS, offer(&invalid)).await.0,
            400
        );
        assert_eq!(
            api(
                &app,
                &token,
                "POST",
                INSTANT,
                request("Electrician", &invalid)
            )
            .await
            .0,
            400
        );
    }
    let legacy = json!({"skillName":"Electrician","rate":250,"bio":"Updated rate"});
    ok(&app, &token, "POST", SKILLS, legacy).await;
    let profile = ok(&app, &token, "GET", "/talent/profile", Value::Null).await;
    let skill = &profile["professionalSkills"][0];
    assert_eq!(skill["id"], saved["id"]);
    assert_eq!(skill["subSkillIds"], saved["subSkillIds"]);
    assert_eq!(skill["subSkillLabels"], saved["subSkillLabels"]);
    let cleared = ok(&app, &token, "POST", SKILLS, offer(&[])).await;
    assert_eq!(cleared["subSkillIds"], json!([]));
    for (ids, issue) in [
        (vec![], None),
        (vec![], Some("  ")),
        (vec![fan], Some("Extra socket")),
    ] {
        let mut invalid = request("Electrician", &ids);
        if let Some(text) = issue {
            invalid["otherIssue"] = json!(text);
        }
        assert_eq!(api(&app, &token, "POST", INSTANT, invalid).await.0, 400);
    }
}

async fn live_pro(state: &AppState, app: &Router, ids: &[Uuid]) -> (Uuid, String) {
    let (uid, token) = user(state).await;
    let profile = json!({"skillName":"Electrician","rate":200,"subSkillIds":ids});
    ok(app, &token, "POST", SKILLS, profile).await;
    sqlx::query(r#"UPDATE users SET "approvalStatus"='APPROVED' WHERE id=$1"#)
        .bind(uid)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(r#"INSERT INTO worker_profiles ("userId", skills, "activeSkills", languages, "hourlyRate", "verificationStatus")
                   VALUES ($1,'Electrician','Electrician','English',200,'VERIFIED')"#)
        .bind(uid).execute(&state.db).await.unwrap();
    sqlx::query(r#"INSERT INTO job_credits ("userId",balance) VALUES ($1,$2)"#)
        .bind(uid)
        .bind(crate::billing::get_credits_per_accept(state).await + 5)
        .execute(&state.db)
        .await
        .unwrap();
    ok(
        app,
        &token,
        "POST",
        "/workers/live-toggle",
        json!({"active":true, "lat":9.38, "lng":76.57}),
    )
    .await;
    (uid, token)
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn assigned_instant_requests_require_a_match_on_creation_and_acceptance() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let fan = id(&app, "Electrician", "Fan").await;
    let light = id(&app, "Electrician", "Light").await;
    let (uid, worker) = live_pro(&state, &app, &[fan]).await;
    let mut body = request("Electrician", &[fan, light]);
    body["type"] = json!("INSTANT");
    body["workerId"] = json!(uid);
    body["description"] = json!("  Upstairs  ");
    let rejected = api(&app, &customer, "POST", "/bookings", body.clone()).await;
    assert_eq!(rejected.0, 403, "{rejected:?}");
    body["subSkillIds"] = json!([fan]);
    let booking = ok(&app, &customer, "POST", "/bookings", body).await;
    assert_eq!(booking["subSkillIds"], json!([fan]));
    assert_eq!(booking["description"], "Fan\nUpstairs");
    let bid = booking["id"].as_str().unwrap();
    let pending = ok(&app, &worker, "GET", "/bookings/pending", Value::Null).await;
    assert_eq!(pending[0]["id"], bid);

    let edit = json!({"skillName":"Electrician","rate":200,"subSkillIds":[light]});
    ok(&app, &worker, "POST", SKILLS, edit).await;
    assert_eq!(
        ok(&app, &worker, "GET", "/bookings/pending", Value::Null).await,
        json!([])
    );
    for path in ["status", "accept"] {
        let url = format!("/bookings/{bid}/{path}");
        let result = api(&app, &worker, "PATCH", &url, json!({"status":"ACCEPTED"})).await;
        assert_eq!(result.0, 403, "{result:?}");
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn preview_broadcast_retry_and_accept_require_every_selected_skill() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let fan = id(&app, "Electrician", "Fan").await;
    let light = id(&app, "Electrician", "Light").await;
    let (uid, original) = live_pro(&state, &app, &[fan, light]).await;
    let (_, partial) = live_pro(&state, &app, &[fan]).await;
    live_pro(&state, &app, &[]).await;
    let path =
        format!("/workers/nearby?lat=9.38&lng=76.57&skill=Electrician&subSkillIds={fan},{light}");
    let nearby = ok(&app, &customer, "GET", &path, Value::Null).await;
    assert_eq!(nearby.as_array().unwrap().len(), 1, "{nearby}");
    assert_eq!(nearby[0]["id"], json!(uid));

    let mut body = request("Electrician", &[light, fan]);
    let response = ok(&app, &customer, "POST", INSTANT, body.clone()).await;
    assert_eq!(response["notified"], 1);
    let booking = &response["booking"];
    assert_eq!(booking["subSkillIds"], body["subSkillIds"]);
    let notes = booking["description"].as_str().unwrap();
    assert!(notes.contains("Fan") && notes.contains("Light"));
    assert_eq!(
        ok(&app, &customer, "POST", INSTANT, body.clone()).await,
        response
    );
    body["subSkillIds"] = json!([light]);
    assert_eq!(api(&app, &customer, "POST", INSTANT, body).await.0, 409);
    assert_eq!(
        ok(&app, &partial, "GET", "/bookings/pending", Value::Null).await,
        json!([])
    );

    let mut other = request("Electrician", &[]);
    other["otherIssue"] = json!("Check the doorbell");
    let wide = ok(&app, &customer, "POST", INSTANT, other).await;
    assert_eq!(wide["notified"], 3);
    assert!(wide["booking"]["description"]
        .as_str()
        .unwrap()
        .contains("Check the doorbell"));

    // A new professional joins during the search. The partial match must
    // still be skipped, and the first recipient must not be notified twice.
    let (replacement, second) = live_pro(&state, &app, &[fan, light]).await;
    let bid = booking["id"].as_str().unwrap();
    assert_eq!(
        crate::bookings::rebroadcast_booking(&state, bid)
            .await
            .unwrap(),
        (true, 1)
    );

    // A profile edit after the offer leaves the original recipient row intact.
    let edit = json!({"skillName":"Electrician","rate":200,"subSkillIds":[fan]});
    ok(&app, &original, "POST", SKILLS, edit).await;
    let accept = format!("/bookings/{bid}/accept");
    assert_eq!(
        api(&app, &original, "PATCH", &accept, Value::Null).await.0,
        403
    );
    let balance: i32 = sqlx::query_scalar(r#"SELECT balance FROM job_credits WHERE "userId"=$1"#)
        .bind(uid)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(
        balance,
        crate::billing::get_credits_per_accept(&state).await + 5
    );

    let staff = admin(&state);
    let profile = ok(&app, &second, "GET", "/talent/profile", Value::Null).await;
    let sid = profile["professionalSkills"][0]["id"].as_str().unwrap();
    let review = format!("/admin-user-list/skill/{sid}/status");
    ok(&app, &staff, "PATCH", &review, json!({"status":"REJECTED"})).await;
    assert_eq!(
        ok(&app, &customer, "GET", &path, Value::Null).await,
        json!([])
    );
    assert_eq!(
        api(&app, &second, "PATCH", &accept, Value::Null).await.0,
        403
    );
    ok(&app, &staff, "PATCH", &review, json!({"status":"APPROVED"})).await;
    let accepted = ok(&app, &second, "PATCH", &accept, Value::Null).await;
    assert_eq!(accepted["booking"]["operator"]["id"], json!(replacement));
    let remaining: i32 = sqlx::query_scalar(r#"SELECT balance FROM job_credits WHERE "userId"=$1"#)
        .bind(replacement)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(remaining, 5);
}
