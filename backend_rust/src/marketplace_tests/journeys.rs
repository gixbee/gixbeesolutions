//! HTTP contracts for the mobile tracker and the staff reporting API.
use super::{
    admin_dispatch::{ok, staff},
    api, fixture, json, user, Router, Uuid, Value,
};

const CONFIG: &str = "/admin/journeys/config";
const RESET: &str = "/admin/journeys/reset";
const ANALYTICS: &str = "/admin/journeys/analytics?days=30";
const LOGS: &str = "/admin/journeys/logs";
const EVENTS: &str = "/journeys/events";
const ANONYMOUS: &str = "/journeys/anonymous";
const CLAIM: &str = "/journeys/claim";

// All journey contracts share a single settings row and aggregate counts.
static SERIAL: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

fn event(module: &str, step: &str) -> Value {
    json!({
        "module":module,"event":step,"journeyId":Uuid::new_v4(),
        "eventId":Uuid::new_v4(),"sessionId":Uuid::new_v4(),
        "platform":"android","device":"phone","failed":false,
    })
}

fn advance(payload: &mut Value, step: &str) {
    payload["eventId"] = json!(Uuid::new_v4());
    payload["event"] = json!(step);
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    ok(app, token, "GET", path, Value::Null).await
}

async fn track(app: &Router, token: &str, payload: &Value) -> Value {
    let result = ok(app, token, "POST", EVENTS, payload.clone()).await;
    assert_eq!(result["accepted"], true, "{payload}: {result}");
    result
}

fn module<'a>(report: &'a Value, key: &str) -> &'a Value {
    report["modules"]
        .as_array()
        .unwrap()
        .iter()
        .find(|item| item["module"] == key)
        .unwrap_or_else(|| panic!("Missing module {key}"))
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL journey schema"]
async fn tracking_settings_require_permission_and_apply_to_ingestion_immediately() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let unrelated = staff(&state, "users").await;
    let (id, visitor) = user(&state).await;
    let defaults = ok(&app, &admin, "POST", RESET, json!({})).await;
    assert_eq!(defaults["enabled"], true);
    assert_eq!(defaults["retentionDays"], 90);
    assert_eq!(defaults["inactivityMinutes"], 30);
    assert_eq!(defaults["modules"].as_array().unwrap().len(), 5);
    let detail = format!("{LOGS}/{}", Uuid::new_v4());
    for (method, path) in [
        ("GET", CONFIG),
        ("PUT", CONFIG),
        ("POST", RESET),
        ("GET", ANALYTICS),
        ("GET", LOGS),
        ("GET", &detail),
    ] {
        for token in [&visitor, &unrelated] {
            let (status, body) = api(&app, token, method, path, defaults.clone()).await;
            assert_eq!(status, 403, "{method} {path}: {body}");
        }
    }
    assert_eq!(api(&app, "", "GET", CONFIG, Value::Null).await.0, 401);
    for (key, invalid) in [
        ("retentionDays", 0),
        ("retentionDays", 366),
        ("inactivityMinutes", 0),
        ("inactivityMinutes", 10081),
    ] {
        let mut config = defaults.clone();
        config[key] = json!(invalid);
        assert_eq!(api(&app, &admin, "PUT", CONFIG, config).await.0, 400);
    }
    assert_eq!(get(&app, &admin, CONFIG).await, defaults);
    let payload = event("instant_help", "entered");
    assert_eq!(api(&app, "", "POST", EVENTS, payload.clone()).await.0, 401);
    assert_eq!(
        api(&app, &admin, "POST", EVENTS, payload.clone()).await.0,
        403
    );
    for (key, invalid) in [
        ("event", "verification_submitted"),
        ("selection", "person@example.com"),
        ("selection", "9876543210"),
        ("sessionId", "00000000-0000-0000-0000-000000000000"),
    ] {
        let mut body = payload.clone();
        body[key] = json!(invalid);
        assert_eq!(api(&app, &visitor, "POST", EVENTS, body).await.0, 400);
    }
    for path in [
        "/enabled",
        "/modules/0/enabled",
        "/modules/0/events/0/enabled",
    ] {
        let mut config = defaults.clone();
        *config.pointer_mut(path).unwrap() = json!(false);
        let module_key = config["modules"][0]["key"].as_str().unwrap();
        let step = config["modules"][0]["events"][0]["key"].as_str().unwrap();
        let disabled = event(module_key, step);
        ok(&app, &admin, "PUT", CONFIG, config.clone()).await;
        assert_eq!(get(&app, &admin, CONFIG).await, config);
        assert_eq!(
            get(&app, "", "/journeys/config").await["enabled"],
            config["enabled"]
        );
        let reply = ok(&app, &visitor, "POST", EVENTS, disabled).await;
        assert_eq!(reply["accepted"], false, "{path}: {reply}");
    }
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM user_journeys WHERE user_id=$1")
        .bind(id)
        .fetch_one(&state.db)
        .await
        .unwrap();
    assert_eq!(rows, 0);
    assert_eq!(ok(&app, &admin, "POST", RESET, json!({})).await, defaults);
    track(&app, &visitor, &payload).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL journey schema"]
async fn five_module_funnels_count_each_journey_once_despite_retries() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let (id, visitor) = user(&state).await;
    let before = get(&app, &admin, ANALYTICS).await;
    let flows = [
        ("business", "verification_submitted"),
        ("instant_help", "skills_completed"),
        ("earn_hourly", "registration_submitted"),
        ("hire_service", "search_completed"),
        ("find_job", "profile_saved"),
    ];
    let session = Uuid::new_v4();
    for (key, terminal) in flows {
        let mut payload = event(key, "entered");
        payload["sessionId"] = json!(session);
        let start = track(&app, &visitor, &payload).await;
        let journey = start["journeyId"].as_str().unwrap();
        // A delivery retry and a fresh callback for the same screen must
        // leave only one visit. Check the saved history, not just the reply.
        ok(&app, &visitor, "POST", EVENTS, payload.clone()).await;
        advance(&mut payload, "entered");
        ok(&app, &visitor, "POST", EVENTS, payload.clone()).await;
        let steps = module(&before, key)["steps"].as_array().unwrap();
        let mut expected = vec!["entered"];
        for step in steps.iter().skip(1) {
            let name = step["event"].as_str().unwrap();
            if name == terminal {
                break;
            }
            advance(&mut payload, name);
            let accepted = track(&app, &visitor, &payload).await;
            assert_eq!(accepted["journeyId"], journey);
            assert_eq!(accepted["status"], "IN_PROGRESS");
            expected.push(name);
        }
        expected.push(terminal);
        advance(&mut payload, terminal);
        let completed = track(&app, &visitor, &payload).await;
        assert_eq!(completed["journeyId"], journey);
        assert_eq!(completed["status"], "COMPLETED");
        ok(&app, &visitor, "POST", EVENTS, payload).await;
        let history = get(&app, &admin, &format!("{LOGS}/{journey}")).await;
        assert_eq!(history["userId"], json!(id));
        assert_eq!(history["module"], key);
        assert_eq!(history["status"], "COMPLETED");
        let events = history["events"].as_array().unwrap();
        let recorded: Vec<_> = events
            .iter()
            .map(|e| e["event"].as_str().unwrap())
            .collect();
        assert_eq!(recorded, expected);
        assert!(events.iter().all(|e| e["sessionId"] == json!(session)
            && e["platform"] == "android"
            && e["device"] == "phone"
            && e["timestamp"].is_string()));
        assert!(!history
            .to_string()
            .contains(&format!("test-{}", id.simple())));
    }
    let after = get(&app, &admin, ANALYTICS).await;
    for (key, terminal) in flows {
        let previous = module(&before, key);
        let current = module(&after, key);
        for metric in ["started", "visits", "completed", "completedUsers"] {
            assert_eq!(
                current[metric].as_i64().unwrap(),
                previous[metric].as_i64().unwrap() + 1,
                "{key} {metric}"
            );
        }
        for (step, prior) in current["steps"]
            .as_array()
            .unwrap()
            .iter()
            .zip(previous["steps"].as_array().unwrap())
        {
            for field in ["reached", "advanced"] {
                assert_eq!(
                    step[field].as_i64().unwrap(),
                    prior[field].as_i64().unwrap() + 1,
                    "{key}: {step}"
                );
            }
            if step["event"] == terminal {
                break;
            }
        }
    }
    assert_eq!(
        after["overall"]["completed"].as_i64().unwrap(),
        before["overall"]["completed"].as_i64().unwrap() + 5
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL journey schema"]
async fn concurrent_retries_do_not_duplicate_or_cross_user_boundaries() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let (uid, owner) = user(&state).await;
    let (_, other) = user(&state).await;
    let mut payload = event("business", "entered");
    let (first, second) = tokio::join!(
        ok(&app, &owner, "POST", EVENTS, payload.clone()),
        ok(&app, &owner, "POST", EVENTS, payload.clone())
    );
    assert_ne!(first["accepted"], second["accepted"]);
    let journey = payload["journeyId"].as_str().unwrap().to_owned();
    advance(&mut payload, "details_started");
    let (code, reply) = api(&app, &other, "POST", EVENTS, payload).await;
    assert_eq!(code, 409, "{reply}");
    let history = get(&app, &admin, &format!("{LOGS}/{journey}")).await;
    assert_eq!(history["userId"], json!(uid));
    assert_eq!(history["events"].as_array().unwrap().len(), 1);
    assert_eq!(history["currentStep"], "entered");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL journey schema"]
async fn anonymous_history_can_only_be_claimed_once_and_continues_across_sessions() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let (uid, visitor) = user(&state).await;
    let (_, other) = user(&state).await;
    let mut payload = event("instant_help", "entered");
    assert_eq!(
        api(&app, "", "POST", ANONYMOUS, payload.clone()).await.0,
        400
    );
    let key = Uuid::new_v4();
    let claim = json!({"anonymousKey":key});
    payload["anonymousKey"] = json!(key);
    let reply = ok(&app, "", "POST", ANONYMOUS, payload).await;
    assert_eq!(reply["accepted"], true);
    let id = reply["journeyId"].as_str().unwrap();
    let path = format!("{LOGS}/{id}");
    let detail = get(&app, &admin, &path).await;
    assert!(detail["userId"].is_null());
    assert!(!detail.to_string().contains(&key.to_string()));
    assert_eq!(api(&app, "", "POST", CLAIM, claim.clone()).await.0, 401);
    for (token, body, expected) in [
        (&other, json!({"anonymousKey":Uuid::new_v4()}), 0),
        (&visitor, claim.clone(), 1),
        (&visitor, claim.clone(), 0),
        (&other, claim, 0),
    ] {
        assert_eq!(
            ok(&app, token, "POST", CLAIM, body).await["claimed"],
            expected
        );
    }
    let step = event("instant_help", "registration_started");
    let resumed = track(&app, &visitor, &step).await;
    assert_eq!(resumed["journeyId"], id);
    let claimed = get(&app, &admin, &path).await;
    assert_eq!(claimed["userId"], json!(uid));
    assert_eq!(claimed["events"].as_array().unwrap().len(), 2);
    assert_eq!(claimed["events"][1]["sessionId"], step["sessionId"]);
    let linked: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM user_journey_events WHERE journey_id=$1 AND user_id=$2",
    )
    .bind(Uuid::parse_str(id).unwrap())
    .bind(uid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(linked, 2);

    // Signing in on another device should merge its anonymous steps with
    // the existing account journey and preserve the original account ID.
    let key = Uuid::new_v4();
    let mut other_device = event("instant_help", "skill_selected");
    other_device["anonymousKey"] = json!(key);
    other_device["selection"] = json!("Plumber");
    let second = ok(&app, "", "POST", ANONYMOUS, other_device).await;
    assert_ne!(second["journeyId"], id);
    let merged = ok(&app, &visitor, "POST", CLAIM, json!({"anonymousKey":key})).await;
    assert_eq!(merged["claimed"], 1);
    let history = get(&app, &admin, &path).await;
    assert_eq!(history["currentStep"], "skill_selected");
    assert_eq!(history["lastCompletedStep"], "skill_selected");
    assert_eq!(history["events"].as_array().unwrap().len(), 3);
    assert_eq!(history["events"][2]["selection"], "Plumber");
    let replaced = format!("{LOGS}/{}", second["journeyId"].as_str().unwrap());
    assert_eq!(
        api(&app, &admin, "GET", &replaced, Value::Null).await.0,
        404
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL journey schema"]
async fn skill_timeline_resolves_each_master_id_without_rewriting_history() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let (_, visitor) = user(&state).await;
    ok(&app, &admin, "POST", RESET, json!({})).await;
    let skills: Vec<Uuid> = sqlx::query_scalar(
        r#"SELECT id FROM master_entries WHERE type='PRO_SUB_SKILL'
           AND category='Plumber' AND label IN ('Drain blockage', 'Leakage')
           AND "isActive" ORDER BY label"#,
    )
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(skills.len(), 2);
    let mut input = event("instant_help", "registration_started");
    input["selection"] = json!("Plumber");
    let opened = track(&app, &visitor, &input).await;
    let id = opened["journeyId"].as_str().unwrap();
    for selection in [
        json!(skills[0]),
        json!(skills[1]),
        json!("OTHER"),
        json!(Uuid::new_v4()),
    ] {
        advance(&mut input, "skill_selected");
        input["selection"] = selection;
        track(&app, &visitor, &input).await;
    }
    let timeline = get(&app, &admin, &format!("{LOGS}/{id}")).await;
    let events = timeline["events"].as_array().unwrap();
    assert_eq!(events.len(), 5);
    assert_eq!(events[0]["selection"], "Plumber");
    assert_eq!(events[1]["selection"], "Plumber · Drain blockage");
    assert_eq!(events[2]["selection"], "Plumber · Leakage");
    assert_eq!(events[3]["selection"], "Other");
    assert_eq!(events[4]["selection"], "Skill unavailable");
    let saved: String = sqlx::query_scalar(
        "SELECT selection FROM user_journey_events WHERE journey_id=$1
         AND event='skill_selected' ORDER BY occurred_at LIMIT 1",
    )
    .bind(Uuid::parse_str(id).unwrap())
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(saved, skills[0].to_string());

    let mut worker = event("earn_hourly", "skill_added");
    worker["selection"] = json!(skills[1]);
    let added = track(&app, &visitor, &worker).await;
    let worker_path = format!("{LOGS}/{}", added["journeyId"].as_str().unwrap());
    let worker_history = get(&app, &admin, &worker_path).await;
    assert_eq!(
        worker_history["events"][0]["selection"],
        "Plumber · Leakage"
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL journey schema"]
async fn inactivity_is_configurable_and_a_failed_attempt_can_recover() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let (_, visitor) = user(&state).await;
    let mut input = event("instant_help", "registration_started");
    let opened = track(&app, &visitor, &input).await;
    let id = opened["journeyId"].as_str().unwrap();
    let detail = format!("{LOGS}/{id}");
    advance(&mut input, "skills_viewed");
    track(&app, &visitor, &input).await;
    advance(&mut input, "skill_selected");
    input["selection"] = json!("Electrician");
    track(&app, &visitor, &input).await;
    sqlx::query("UPDATE user_journeys SET started_at=now()-interval '15 minutes', last_activity_at=now()-interval '10 minutes' WHERE id=$1")
        .bind(Uuid::parse_str(id).unwrap()).execute(&state.db).await.unwrap();
    assert_eq!(get(&app, &admin, &detail).await["status"], "IN_PROGRESS");

    let mut config = get(&app, &admin, CONFIG).await;
    config["inactivityMinutes"] = json!(5);
    ok(&app, &admin, "PUT", CONFIG, config).await;
    let inactive = get(&app, &admin, &detail).await;
    assert_eq!(inactive["status"], "INACTIVE");
    assert_eq!(inactive["currentStep"], "skill_selected");
    assert_eq!(inactive["lastCompletedStep"], "skill_selected");
    assert_eq!(inactive["events"][2]["selection"], "Electrician");
    let page = get(
        &app,
        &admin,
        &format!("{LOGS}?days=30&module=instant_help&status=INACTIVE&page=1&limit=10"),
    )
    .await;
    assert_eq!(page["page"], 1);
    assert_eq!(page["limit"], 10);
    let items = page["items"].as_array().unwrap();
    assert!(items.iter().any(|item| item["id"] == id));
    assert!(items
        .iter()
        .all(|item| item["module"] == "instant_help" && item["status"] == "INACTIVE"));
    let report = get(&app, &admin, ANALYTICS).await;
    assert_eq!(report["thresholdMinutes"], 5);
    let steps = module(&report, "instant_help")["steps"].as_array().unwrap();
    let selected = steps
        .iter()
        .find(|step| step["event"] == "skill_selected")
        .unwrap();
    assert!(selected["inactive"].as_i64().unwrap() >= 1);
    let resumed = track(&app, &visitor, &event("instant_help", "skills_completed")).await;
    assert_eq!(resumed["journeyId"], id);
    assert_eq!(get(&app, &admin, &detail).await["status"], "COMPLETED");
    ok(&app, &admin, "POST", RESET, json!({})).await;

    let mut failed = event("find_job", "qualification_entered");
    track(&app, &visitor, &failed).await;
    advance(&mut failed, "profile_failed");
    failed["failed"] = json!(true);
    let result = track(&app, &visitor, &failed).await;
    assert_eq!(result["status"], "FAILED");
    let path = format!("{LOGS}/{}", result["journeyId"].as_str().unwrap());
    let history = get(&app, &admin, &path).await;
    assert_eq!(history["lastCompletedStep"], "qualification_entered");
    assert_eq!(history["status"], "FAILED");
    let report = get(&app, &admin, ANALYTICS).await;
    let job = module(&report, "find_job");
    assert!(job["failed"].as_i64().unwrap() >= 1);
    assert!(job["steps"]
        .as_array()
        .unwrap()
        .iter()
        .any(|step| step["event"] == "profile_failed" && step["failed"].as_i64().unwrap() >= 1));
    let retry = track(&app, &visitor, &event("find_job", "profile_saved")).await;
    assert_eq!(retry["journeyId"], result["journeyId"]);
    assert_eq!(retry["status"], "COMPLETED");
    let history = get(&app, &admin, &path).await;
    assert_eq!(history["events"][1]["failed"], true);
    assert_eq!(history["events"][2]["failed"], false);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL hiring and journey schemas"]
async fn smart_hiring_finishes_once_and_never_links_another_employers_request() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let (uid, employer) = user(&state).await;
    let (_, other) = user(&state).await;
    let request = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO hiring_requests (id,"employerId","jobType","feeAmount","batchesSent","deadlineAt")
        VALUES ($1,$2,'Electrician',99,1,now()+interval '1 hour')"#)
        .bind(request).bind(uid).execute(&state.db).await.unwrap();
    let path = |response: &Value| format!("{LOGS}/{}", response["journeyId"].as_str().unwrap());
    let mut foreign_request = event("hire_service", "search_started");
    foreign_request["selection"] = json!(request);
    let foreign = track(&app, &other, &foreign_request).await;
    let mut payload = event("hire_service", "request_submitted");
    payload["selection"] = json!(request);
    let owner = track(&app, &employer, &payload).await;
    // The worker can run between the mobile submission and search events.
    // It must never close the first event and create a second journey.
    crate::journeys::resolve_searches(&state.db).await.unwrap();
    let submitted = get(&app, &admin, &path(&owner)).await;
    assert_eq!(submitted["status"], "IN_PROGRESS");
    advance(&mut payload, "search_started");
    let started = track(&app, &employer, &payload).await;
    assert_eq!(started["journeyId"], owner["journeyId"]);
    crate::journeys::resolve_searches(&state.db).await.unwrap();
    crate::journeys::resolve_searches(&state.db).await.unwrap();
    let history = get(&app, &admin, &path(&owner)).await;
    assert_eq!(history["status"], "COMPLETED");
    assert_eq!(history["events"].as_array().unwrap().len(), 3);
    assert_eq!(history["events"][1]["event"], "search_started");
    assert_eq!(history["events"][2]["event"], "search_completed");
    let manual = get(&app, &admin, &path(&foreign)).await;
    assert_eq!(manual["status"], "IN_PROGRESS");
    assert_eq!(manual["events"].as_array().unwrap().len(), 1);
    let mut failed = event("hire_service", "search_failed");
    failed["failed"] = json!(true);
    let result = track(&app, &other, &failed).await;
    assert_eq!(result["journeyId"], foreign["journeyId"]);
    assert_eq!(result["status"], "FAILED");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL journey schema"]
async fn retention_removes_expired_history_but_keeps_recent_activity() {
    let _lock = SERIAL.lock().await;
    let (state, app) = fixture().await;
    let admin = staff(&state, "user-journeys").await;
    let (uid, visitor) = user(&state).await;
    let old = track(&app, &visitor, &event("business", "entered")).await;
    let id = Uuid::parse_str(old["journeyId"].as_str().unwrap()).unwrap();
    let recent = track(&app, &visitor, &event("find_job", "entered")).await;
    sqlx::query("UPDATE user_journeys SET started_at=now()-interval '10 days',last_activity_at=now()-interval '8 days' WHERE id=$1")
        .bind(id).execute(&state.db).await.unwrap();
    sqlx::query(
        "UPDATE user_journey_events SET occurred_at=now()-interval '8 days' WHERE journey_id=$1",
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    let mut config = get(&app, &admin, CONFIG).await;
    config["retentionDays"] = json!(7);
    ok(&app, &admin, "PUT", CONFIG, config).await;
    // The API cutoff applies even between background cleanup runs.
    assert_eq!(
        api(&app, &admin, "GET", &format!("{LOGS}/{id}"), Value::Null)
            .await
            .0,
        404
    );
    crate::journeys::purge(&state.db).await.unwrap();
    ok(&app, &admin, "POST", RESET, json!({})).await;
    let remaining: Vec<Uuid> =
        sqlx::query_scalar("SELECT journey_id FROM user_journey_events WHERE user_id=$1")
            .bind(uid)
            .fetch_all(&state.db)
            .await
            .unwrap();
    assert_eq!(json!(remaining), json!([recent["journeyId"]]));
    assert_eq!(
        api(&app, &admin, "GET", &format!("{LOGS}/{id}"), Value::Null)
            .await
            .0,
        404
    );
}
