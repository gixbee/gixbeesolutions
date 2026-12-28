//! Instant Help and Earn Hourly must use the same trade-scoped skill IDs.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

const MASTER: &str = "/master-entries";
const REGISTRATION: &str = "/talent/pro-registration";

fn registration(trade: &str, ids: &[Uuid]) -> Value {
    json!({"fullName":"Test Pro","bio":"Trade specialist","location":"Kochi",
           "identityType":"AADHAAR",
           "professionalSkills":[{"name":trade,"hourlyRate":200,"subSkillIds":ids}]})
}

async fn verified_aadhaar(state: &AppState, uid: Uuid) {
    sqlx::query("INSERT INTO aadhaar_verifications(user_id, verified_at) VALUES ($1,NOW())")
        .bind(uid)
        .execute(&state.db)
        .await
        .unwrap();
}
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
    let (customer_id, customer) = user(&state).await;
    verified_aadhaar(&state, customer_id).await;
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
    let stale = registration(
        &trade,
        &[Uuid::parse_str(fan["id"].as_str().unwrap()).unwrap()],
    );
    assert_eq!(
        api(&app, &customer, "POST", REGISTRATION, stale).await.0,
        400
    );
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
async fn both_flows_reject_foreign_and_duplicate_ids_and_preserve_job_ids() {
    let (state, app) = fixture().await;
    let (uid, token) = user(&state).await;
    verified_aadhaar(&state, uid).await;
    let fan = id(&app, "Electrician", "Fan").await;
    let light = id(&app, "Electrician", "Light").await;
    let leak = id(&app, "Plumber", "Leakage").await;
    let offer = |ids: &[Uuid]| registration("Electrician", ids);
    ok(&app, &token, "POST", REGISTRATION, offer(&[light, fan])).await;
    let saved = &ok(&app, &token, "GET", REGISTRATION, Value::Null).await["professionalSkills"][0];
    assert_eq!(saved["subSkillIds"], json!([light, fan]));
    assert_eq!(saved["subSkillLabels"], json!(["Light", "Fan"]));
    for invalid in [[fan, leak], [fan, fan], [light, Uuid::new_v4()]] {
        assert_eq!(
            api(&app, &token, "POST", REGISTRATION, offer(&invalid))
                .await
                .0,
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
    let mut edit = offer(&[light, fan]);
    edit["professionalSkills"][0]["hourlyRate"] = json!(250);
    ok(&app, &token, "POST", REGISTRATION, edit).await;
    let profile = ok(&app, &token, "GET", "/talent/profile", Value::Null).await;
    let skill = &profile["professionalSkills"][0];
    assert_eq!(skill["id"], saved["id"]);
    assert_eq!(skill["subSkillIds"], saved["subSkillIds"]);
    assert_eq!(skill["subSkillLabels"], saved["subSkillLabels"]);
    assert_eq!(
        api(&app, &token, "POST", REGISTRATION, offer(&[])).await.0,
        400
    );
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
    // Existing professionals predate the application process, including
    // workers with no mapped IDs who still receive trade-wide requests.
    verified_aadhaar(state, uid).await;
    sqlx::query(r#"WITH t AS (INSERT INTO talent_profiles ("userId") VALUES ($1) RETURNING id)
                   INSERT INTO professional_skills ("talentProfileId",name,"hourlyRate",status,"subSkillIds")
                   SELECT id,'Electrician',200,'APPROVED',$2 FROM t"#)
        .bind(uid).bind(ids).execute(&state.db).await.unwrap();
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

    ok(
        &app,
        &worker,
        "POST",
        REGISTRATION,
        registration("Electrician", &[light]),
    )
    .await;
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
    ok(
        &app,
        &original,
        "POST",
        REGISTRATION,
        registration("Electrician", &[fan]),
    )
    .await;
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

async fn upload(app: &Router, token: &str, content: &str) -> (u16, Value) {
    use super::{to_bytes, Body, Request, ServiceExt};
    let request = Request::builder().method("POST").uri("/talent/pro-documents")
      .header("authorization",format!("Bearer {token}"))
      .header("content-type","multipart/form-data; boundary=gixbee")
      .body(Body::from(format!("--gixbee\r\nContent-Disposition: form-data; name=\"file\"; filename=\"proof.pdf\"\r\nContent-Type: application/pdf\r\n\r\n{content}\r\n--gixbee--\r\n"))).unwrap();
    let response = app.clone().oneshot(request).await.unwrap();
    let status = response.status().as_u16();
    let bytes = to_bytes(response.into_body(), 65536).await.unwrap();
    (status, serde_json::from_slice(&bytes).unwrap())
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn pro_registration_about_you_is_optional_and_limited_to_250_characters() {
    let (state, app) = fixture().await;
    let (uid, token) = user(&state).await;
    verified_aadhaar(&state, uid).await;
    let fan = id(&app, "Electrician", "Fan").await;
    let mut form = registration("Electrician", &[fan]);
    form.as_object_mut().unwrap().remove("bio");
    for (field, invalid) in [
        ("bio", json!("é".repeat(251))),
        ("fullName", json!(" ")),
        ("location", json!(" ")),
    ] {
        let mut body = form.clone();
        body[field] = invalid;
        assert_eq!(api(&app, &token, "POST", REGISTRATION, body).await.0, 400);
    }
    let submitted = ok(&app, &token, "POST", REGISTRATION, form.clone()).await;
    assert_eq!(submitted["professionalStatus"], "PENDING");
    assert_eq!(
        ok(&app, &token, "GET", REGISTRATION, Value::Null).await["bio"],
        ""
    );
    form["revision"] = submitted["revision"].clone();
    for bio in [
        json!("é".repeat(250)),
        json!(" \t\n "),
        json!(""),
        Value::Null,
    ] {
        form["bio"] = bio.clone();
        let submitted = ok(&app, &token, "POST", REGISTRATION, form.clone()).await;
        form["revision"] = submitted["revision"].clone();
        let saved = ok(&app, &token, "GET", REGISTRATION, Value::Null).await;
        assert_eq!(saved["bio"], bio.as_str().unwrap_or_default().trim());
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn private_multi_job_application_is_atomic_and_approval_is_revision_bound() {
    let (state, app) = fixture().await;
    let (uid, token) = user(&state).await;
    let (_, stranger) = user(&state).await;
    let staff = admin(&state);
    let fan = id(&app, "Electrician", "Fan").await;
    let leak = id(&app, "Plumber", "Leakage").await;
    let mut application = registration("Electrician", &[fan]);
    let previous = "https://example.org/existing-photo.jpg";
    sqlx::query(r#"UPDATE users SET "profileImageUrl"=$2 WHERE id=$1"#)
        .bind(uid)
        .bind(previous)
        .execute(&state.db)
        .await
        .unwrap();
    application["photoUrl"] = json!(previous);
    assert_eq!(
        api(&app, &token, "POST", REGISTRATION, application.clone())
            .await
            .0,
        400
    );
    assert_eq!(upload(&app, &token, "not a document").await.0, 400);
    let proof = upload(&app, &token, "%PDF-1.4 ID").await.1["id"]
        .as_str()
        .unwrap()
        .to_owned();
    let certificate = upload(&app, &token, "%PDF-1.4 Training").await.1["id"].clone();
    let private = format!("/talent/pro-documents/{proof}");
    assert_eq!(api(&app, &staff, "GET", &private, Value::Null).await.0, 404);
    application["identityType"] = json!("DRIVING_LICENCE");
    application["identityDocumentId"] = json!(proof);
    application["professionalSkills"][0]["documentIds"] = json!([certificate]);
    application["professionalSkills"][0]["hourlyRate"] = json!(100);
    application["professionalSkills"]
        .as_array_mut()
        .unwrap()
        .push(json!({
            "name":"Plumber","hourlyRate":500,"subSkillIds":[leak]
        }));
    assert_eq!(
        api(&app, &stranger, "POST", REGISTRATION, application.clone())
            .await
            .0,
        400
    );
    let result = ok(&app, &token, "POST", REGISTRATION, application.clone()).await;
    assert_eq!(result["professionalStatus"], "PENDING");
    assert_eq!(
        api(&app, &stranger, "GET", &private, Value::Null).await.0,
        404
    );
    assert_eq!(
        ok(&app, &staff, "GET", &private, Value::Null).await,
        "%PDF-1.4 ID"
    );
    let read = format!("{REGISTRATION}/{uid}");
    assert_eq!(api(&app, &stranger, "GET", &read, Value::Null).await.0, 403);
    let pending = ok(&app, &staff, "GET", &read, Value::Null).await;
    assert_eq!(pending["photoUrl"], previous);
    assert_eq!(pending["professionalSkills"].as_array().unwrap().len(), 2);
    assert_eq!(
        pending["professionalSkills"][0]["documentIds"],
        json!([certificate])
    );
    assert_eq!(pending["professionalSkills"][1]["hourlyRate"], 500.);
    for rate in [99, 501] {
        let mut invalid = application.clone();
        invalid["professionalSkills"][1]["hourlyRate"] = json!(rate);
        assert_eq!(
            api(&app, &token, "POST", REGISTRATION, invalid).await.0,
            400
        );
    }
    let mine = ok(&app, &token, "GET", REGISTRATION, Value::Null).await;
    assert_eq!(mine, pending);
    let review = format!("/workers/admin/{uid}/verification");
    let approve = |revision: &Value| json!({"status":"VERIFIED","revision":revision});
    assert_eq!(
        api(&app, &staff, "PATCH", &review, approve(&Value::Null))
            .await
            .0,
        409
    );
    ok(&app, &staff, "PATCH", &review, approve(&result["revision"])).await;
    assert_eq!(
        ok(&app, &token, "GET", REGISTRATION, Value::Null).await["professionalStatus"],
        "VERIFIED"
    );
    application["professionalSkills"]
        .as_array_mut()
        .unwrap()
        .remove(0);
    application["identityType"] = json!("PAN");
    let new_photo = format!("/uploads/{}.png", Uuid::new_v4());
    application["photoUrl"] = json!(new_photo);
    let changed = ok(&app, &token, "POST", REGISTRATION, application).await;
    assert_ne!(changed["revision"], result["revision"]);
    assert_eq!(
        api(&app, &staff, "PATCH", &review, approve(&result["revision"]))
            .await
            .0,
        409
    );
    let updated = ok(&app, &token, "GET", REGISTRATION, Value::Null).await;
    assert_eq!(updated["photoUrl"], new_photo);
    assert_eq!(
        ok(&app, &token, "GET", "/talent/profile", Value::Null).await["photoUrl"],
        previous
    );
    assert_eq!(updated["professionalStatus"], "PENDING");
    assert_eq!(updated["professionalSkills"].as_array().unwrap().len(), 1);
    assert_eq!(updated["professionalSkills"][0]["name"], "Plumber");
    ok(&app,&staff,"PATCH",&review,json!({"status":"REJECTED","revision":changed["revision"],"rejectionReason":"Replace unreadable ID"})).await;
    assert_eq!(
        ok(&app, &token, "GET", REGISTRATION, Value::Null).await["rejectionReason"],
        "Replace unreadable ID"
    );
}

async fn listed_jobs(
    app: &Router,
    staff: &str,
    uid: Uuid,
    filter: &str,
    revision: &Value,
) -> Value {
    let path = format!("/workers/admin/verification-queue?status={filter}");
    let queue = ok(app, staff, "GET", &path, Value::Null).await;
    let entry = queue
        .as_array()
        .unwrap()
        .iter()
        .find(|w| w["userId"] == json!(uid))
        .expect("partial application");
    assert_eq!(entry["skills"].as_array().unwrap().len(), 4);
    assert_eq!(entry["revision"], *revision);
    entry["jobStatuses"].clone()
}

fn job<'a>(items: &'a Value, trade: &str) -> &'a Value {
    items
        .as_array()
        .unwrap()
        .iter()
        .find(|j| j["name"] == trade)
        .unwrap()
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn only_the_owner_can_update_an_approved_rate_without_changing_credentials() {
    let (state, app) = fixture().await;
    let (uid, pro) = user(&state).await;
    let (_, other) = user(&state).await;
    let staff = admin(&state);
    verified_aadhaar(&state, uid).await;
    let fan = id(&app, "Electrician", "Fan").await;
    let mut form = registration("Electrician", &[fan]);
    let proof = upload(&app, &pro, "%PDF-1.4 certificate").await.1["id"].clone();
    form["professionalSkills"][0]["documentIds"] = json!([proof]);
    let submitted = ok(&app, &pro, "POST", REGISTRATION, form.clone()).await;
    let mine = ok(&app, &pro, "GET", REGISTRATION, Value::Null).await;
    let job_id = mine["professionalSkills"][0]["id"].as_str().unwrap();
    let path = format!("{REGISTRATION}/jobs/{job_id}/rate");
    let pending = json!({"hourlyRate":300,"revision":submitted["revision"]});
    assert_eq!(api(&app, &pro, "PATCH", &path, pending).await.0, 409);
    let approved = ok(
        &app,
        &staff,
        "PATCH",
        &format!("/workers/admin/{uid}/verification"),
        json!({"status":"VERIFIED","revision":submitted["revision"]}),
    )
    .await;
    let revision = &approved["revision"];
    let bare = json!({"hourlyRate":179});
    assert_eq!(api(&app, &other, "PATCH", &path, bare.clone()).await.0, 404);
    assert_eq!(api(&app, &pro, "PATCH", &path, bare).await.0, 409);
    for bad in [
        json!({"hourlyRate":99,"revision":revision}),
        json!({"hourlyRate":501,"revision":revision}),
        json!({"hourlyRate":180.5,"revision":revision}),
        json!({"hourlyRate":179,"revision":revision,"subSkillIds":[]}),
        json!({"hourlyRate":179,"revision":revision,"documentIds":[]}),
        json!({"hourlyRate":179,"revision":revision,"status":"APPROVED"}),
    ] {
        assert_eq!(api(&app, &pro, "PATCH", &path, bad).await.0, 400);
    }
    let rate = json!({"hourlyRate":179,"revision":revision});
    let updated = ok(&app, &pro, "PATCH", &path, rate.clone()).await;
    assert_ne!(updated["revision"], *revision);
    assert_eq!(updated["status"], "APPROVED");
    assert_eq!(updated["hourlyRate"].as_f64(), Some(179.0));
    assert_eq!(api(&app, &pro, "PATCH", &path, rate).await.0, 409);
    form["revision"] = revision.clone();
    assert_eq!(
        api(&app, &pro, "POST", REGISTRATION, form.clone()).await.0,
        409
    );
    for (token, route) in [
        (&pro, REGISTRATION.to_string()),
        (&staff, format!("{REGISTRATION}/{uid}")),
    ] {
        let result = ok(&app, token, "GET", &route, Value::Null).await;
        let saved = &result["professionalSkills"][0];
        assert_eq!(saved["id"], job_id);
        assert_eq!(saved["status"], "APPROVED");
        assert_eq!(saved["hourlyRate"].as_f64(), Some(179.0));
        assert_eq!(saved["subSkillIds"], json!([fan]));
        assert_eq!(saved["documentIds"], json!([proof]));
        assert_eq!(result["revision"], updated["revision"]);
    }
    let profile = ok(&app, &pro, "GET", "/talent/profile", Value::Null).await;
    assert_eq!(profile["hourlyRate"].as_f64(), Some(179.0));
    assert_eq!(
        profile["professionalSkills"][0]["hourlyRate"].as_f64(),
        Some(179.0)
    );
    form["revision"] = updated["revision"].clone();
    form["professionalSkills"][0]["subSkillIds"] = json!([id(&app, "Electrician", "Light").await]);
    let changed = ok(&app, &pro, "POST", REGISTRATION, form).await;
    assert_eq!(changed["professionalStatus"], "PENDING");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn legacy_approved_rate_updates_are_visible_while_live_without_registration() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let (uid, pro) = live_pro(&state, &app, &[]).await;
    let mine = ok(&app, &pro, "GET", REGISTRATION, Value::Null).await;
    assert!(mine["revision"].is_null());
    let id = mine["professionalSkills"][0]["id"].as_str().unwrap();
    let path = format!("{REGISTRATION}/jobs/{id}/rate");
    let updated = ok(
        &app,
        &pro,
        "PATCH",
        &path,
        json!({"hourlyRate":500,"revision":null}),
    )
    .await;
    assert!(updated["revision"].is_null());
    let nearby = "/workers/nearby?lat=9.38&lng=76.57&skill=Electrician";
    for path in ["/workers", nearby] {
        let rows = ok(&app, &customer, "GET", path, Value::Null).await;
        let row = rows
            .as_array()
            .unwrap()
            .iter()
            .find(|r| r["id"] == json!(uid))
            .unwrap();
        assert_eq!(row["hourly_rate"].as_f64(), Some(500.0));
        assert_eq!(row["hourlyRates"]["Electrician"].as_f64(), Some(500.0));
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn admin_job_access_is_independent_of_activation_approval_and_dispatch() {
    const DASH: &str = "/workers/me/dashboard";
    const ACTIVE: &str = "/workers/me/active-skills";
    const LIVE: &str = "/workers/live-toggle";
    let (state, app) = fixture().await;
    let (uid, pro) = user(&state).await;
    let (_, customer) = user(&state).await;
    let staff = super::earn_hourly::admin(&state, "OPERATOR", &["workers"]);
    let access = format!("/admin-user-list/earn-hourly/{uid}/jobs");
    let review = format!("/workers/admin/{uid}/verification");
    let fan = id(&app, "Electrician", "Fan").await;
    let leak = id(&app, "Plumber", "Leakage").await;
    verified_aadhaar(&state, uid).await;
    let mut form = registration("Electrician", &[fan]);
    form["professionalSkills"]
        .as_array_mut()
        .unwrap()
        .push(json!({
            "name":"Plumber", "hourlyRate":270, "subSkillIds":[leak]
        }));
    let submitted = ok(&app, &pro, "POST", REGISTRATION, form).await;
    let approved = ok(
        &app,
        &admin(&state),
        "PATCH",
        &review,
        json!({"status":"VERIFIED","revision":submitted["revision"]}),
    )
    .await;
    sqlx::query(r#"INSERT INTO job_credits ("userId",balance) VALUES ($1,99)"#)
        .bind(uid)
        .execute(&state.db)
        .await
        .unwrap();
    ok(
        &app,
        &pro,
        "PATCH",
        "/workers/me/languages",
        json!({"languages":["English"]}),
    )
    .await;
    let selected = json!({"skills":["Electrician","Plumber"]});
    ok(&app, &pro, "PATCH", ACTIVE, selected.clone()).await;
    let live = json!({"active":true,"lat":19.06,"lng":72.88});
    ok(&app, &pro, "POST", LIVE, live.clone()).await;
    let nearby = |trade: &str| format!("/workers/nearby?lat=19.06&lng=72.88&skill={trade}");
    let mine = ok(&app, &pro, "GET", REGISTRATION, Value::Null).await;
    let id = job(&mine["professionalSkills"], "Electrician")["id"]
        .as_str()
        .unwrap();
    let path = format!("{REGISTRATION}/jobs/{id}/rate");
    let updated = ok(
        &app,
        &pro,
        "PATCH",
        &path,
        json!({"hourlyRate":234,"revision":approved["revision"]}),
    )
    .await;
    let dashboard = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(dashboard["isActive"], true);
    assert_eq!(
        job(&dashboard["serviceJobs"], "Electrician")["active"],
        true
    );
    assert_eq!(
        job(&dashboard["serviceJobs"], "Electrician")["hourlyRate"].as_f64(),
        Some(234.0)
    );
    let public = ok(
        &app,
        &customer,
        "GET",
        &format!("/workers/{uid}"),
        Value::Null,
    )
    .await;
    assert_eq!(public["hourlyRate"].as_f64(), Some(252.0));
    assert_eq!(public["hourlyRates"]["Plumber"].as_f64(), Some(270.0));
    assert_eq!(public["hourlyRates"]["Electrician"].as_f64(), Some(234.0));
    let local = ok(&app, &customer, "GET", &nearby("Electrician"), Value::Null).await;
    assert_eq!(local[0]["hourly_rate"].as_f64(), Some(234.0));
    let work = |trade: &str, skill: Uuid| {
        let mut body = request(trade, &[skill]);
        body["serviceLat"] = json!(19.06);
        body["serviceLng"] = json!(72.88);
        body
    };
    let offered = ok(&app, &customer, "POST", INSTANT, work("Electrician", fan)).await;
    assert_eq!(offered["notified"], 1);
    let bid = offered["booking"]["id"].as_str().unwrap();
    let disable = json!({"jobName":"Electrician", "enabled":false});
    ok(&app, &staff, "PATCH", &access, disable).await;
    let dash = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(dash["isActive"], true);
    assert_eq!(dash["activeSkills"], json!(["Plumber"]));
    assert_eq!(dash["disabledSkills"], json!(["Electrician"]));
    let blocked = job(&dash["serviceJobs"], "Electrician");
    assert_eq!(blocked["enabled"], false);
    assert_eq!(blocked["active"], false);
    assert_eq!(blocked["status"], "APPROVED");
    // A restricted service cannot be explicitly selected, and editing an
    // unrelated service must preserve the restricted job's prior choice.
    let remaining = ok(&app, &pro, "PATCH", ACTIVE, json!({"skills":["Plumber"]})).await;
    assert_eq!(remaining["activeSkills"], json!(["Plumber"]));
    assert_eq!(remaining["isActive"], true);
    assert_eq!(
        api(&app, &pro, "PATCH", ACTIVE, selected.clone()).await.0,
        400
    );
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Electrician"), Value::Null).await,
        json!([])
    );
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Plumber"), Value::Null).await[0]["id"],
        json!(uid)
    );
    let detail = ok(
        &app,
        &customer,
        "GET",
        &format!("/workers/{uid}"),
        Value::Null,
    )
    .await;
    assert!(!detail.to_string().contains("Electrician"), "{detail}");
    assert_eq!(
        ok(&app, &pro, "GET", "/bookings/pending", Value::Null).await,
        json!([])
    );
    assert_eq!(
        api(
            &app,
            &pro,
            "PATCH",
            &format!("/bookings/{bid}/accept"),
            Value::Null
        )
        .await
        .0,
        403
    );
    for (trade, skill, notified) in [("Electrician", fan, 0), ("Plumber", leak, 1)] {
        let (_, requester) = user(&state).await;
        let offer = ok(&app, &requester, "POST", INSTANT, work(trade, skill)).await;
        assert_eq!(offer["notified"], notified);
    }

    // Administrative access must never overwrite a worker's own choices.
    let all = |enabled: bool| json!({"enabled":enabled, "all":true, "confirm":true});
    ok(&app, &staff, "PATCH", &access, all(false)).await;
    let offline = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(offline["isActive"], false);
    assert_eq!(offline["activeSkills"], json!([]));
    assert_ne!(api(&app, &pro, "POST", LIVE, live.clone()).await.0, 200);
    ok(&app, &staff, "PATCH", &access, all(true)).await;
    let restored = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(restored["isActive"], false);
    let active = restored["activeSkills"].as_array().unwrap();
    assert_eq!(active.len(), 2);
    assert!(active.contains(&json!("Electrician")) && active.contains(&json!("Plumber")));
    assert_eq!(restored["disabledSkills"], json!([]));
    let registration = ok(&app, &pro, "GET", REGISTRATION, Value::Null).await;
    assert_eq!(registration["revision"], updated["revision"]);
    ok(&app, &pro, "POST", LIVE, live).await;
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Electrician"), Value::Null).await[0]["id"],
        json!(uid)
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn separately_reviewed_jobs_survive_document_requests_and_resubmission_while_live() {
    const DASH: &str = "/workers/me/dashboard";
    const ACTIVE: &str = "/workers/me/active-skills";
    const LIVE: &str = "/workers/live-toggle";
    let (state, app) = fixture().await;
    let (uid, pro) = user(&state).await;
    let (_, customer) = user(&state).await;
    let staff = admin(&state);
    let review = format!("/workers/admin/{uid}/verification");
    verified_aadhaar(&state, uid).await;
    let mut form = registration("Electrician", &[id(&app, "Electrician", "Fan").await]);
    for trade in ["Driver", "Carpenter", "Beautician"] {
        let choices = choices(&app, trade).await;
        form["professionalSkills"]
            .as_array_mut()
            .unwrap()
            .push(json!({
                "name":trade,"hourlyRate":245,"subSkillIds":[choices[0]["id"]]
            }));
    }
    let old_proof = upload(&app, &pro, "%PDF-1.4 old").await.1["id"].clone();
    form["professionalSkills"][3]["documentIds"] = json!([old_proof]);
    let first = ok(&app, &pro, "POST", REGISTRATION, form.clone()).await;
    let mine = ok(&app, &pro, "GET", REGISTRATION, Value::Null).await;
    let list = &mine["professionalSkills"];
    let beautician = &job(list, "Beautician")["id"];
    let driver = &job(list, "Driver")["id"];

    let mut docs =
        json!({"status":"DOCUMENTS_REQUIRED","jobId":beautician,"revision":first["revision"]});
    assert_eq!(
        api(&app, &staff, "PATCH", &review, docs.clone()).await.0,
        400
    );
    docs["reason"] = json!("Upload certificate");
    let initial = ok(&app, &staff, "PATCH", &review, docs.clone()).await;
    docs["revision"] = initial["revision"].clone();
    docs["reason"] = json!("Upload trade certificate");
    assert_eq!(
        api(&app, &staff, "PATCH", &review, docs.clone()).await.0,
        409
    );
    docs["confirmOverride"] = json!(true);
    let requested = ok(&app, &staff, "PATCH", &review, docs).await;
    assert_ne!(initial["revision"], requested["revision"]);
    assert_eq!(requested["verificationStatus"], "PENDING");
    let old_path = format!(
        "/admin-user-list/skill/{}/status",
        beautician.as_str().unwrap()
    );
    assert_eq!(
        api(
            &app,
            &staff,
            "PATCH",
            &old_path,
            json!({"status":"APPROVED"})
        )
        .await
        .0,
        409
    );
    let decision = |id: &Value, rev: &Value| json!({"status":"VERIFIED","jobId":id,"revision":rev});
    let partial = ok(
        &app,
        &staff,
        "PATCH",
        &review,
        decision(driver, &requested["revision"]),
    )
    .await;
    assert_eq!(partial["verificationStatus"], "VERIFIED");
    let queue = listed_jobs(&app, &staff, uid, "PENDING", &partial["revision"]).await;
    assert_eq!(
        queue,
        json!(["DOCUMENTS_REQUIRED", "PENDING", "APPROVED", "PENDING"])
    );
    assert_eq!(
        api(
            &app,
            &staff,
            "PATCH",
            &review,
            decision(&Value::Null, &requested["revision"])
        )
        .await
        .0,
        409
    );
    let reviewed = ok(
        &app,
        &staff,
        "PATCH",
        &review,
        decision(&Value::Null, &partial["revision"]),
    )
    .await;
    for filter in ["DOCUMENTS_REQUIRED", "VERIFIED"] {
        let queue = listed_jobs(&app, &staff, uid, filter, &reviewed["revision"]).await;
        assert_eq!(
            queue,
            json!(["DOCUMENTS_REQUIRED", "APPROVED", "APPROVED", "APPROVED"])
        );
    }
    assert_eq!(
        api(
            &app,
            &staff,
            "PATCH",
            &review,
            json!({"revision":reviewed["revision"],"status":"REJECTED"})
        )
        .await
        .0,
        409
    );
    let dashboard = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(dashboard["activeSkills"], json!([]));
    let cards = &dashboard["serviceJobs"];
    for trade in ["Electrician", "Driver", "Carpenter"] {
        assert_eq!(job(cards, trade)["status"], "APPROVED");
        assert_eq!(job(cards, trade)["active"], false);
    }
    assert_eq!(job(cards, "Beautician")["status"], "DOCUMENTS_REQUIRED");
    assert_eq!(
        job(cards, "Beautician")["reviewNote"],
        "Upload trade certificate"
    );
    sqlx::query(r#"INSERT INTO job_credits ("userId",balance) VALUES ($1,99)"#)
        .bind(uid)
        .execute(&state.db)
        .await
        .unwrap();
    ok(
        &app,
        &pro,
        "PATCH",
        "/workers/me/languages",
        json!({"languages":["English"]}),
    )
    .await;
    let go = json!({"active":true,"lat":9.38,"lng":76.57});
    assert_ne!(api(&app, &pro, "POST", LIVE, go.clone()).await.0, 200);
    let active = json!(["Electrician", "Carpenter", "Driver"]);
    assert_eq!(
        api(
            &app,
            &pro,
            "PATCH",
            ACTIVE,
            json!({"skills":["Driver","Beautician"]})
        )
        .await
        .0,
        400
    );
    ok(&app, &pro, "PATCH", ACTIVE, json!({"skills":active})).await;
    ok(&app, &pro, "POST", LIVE, go).await;
    let nearby = |trade: &str| format!("/workers/nearby?lat=9.38&lng=76.57&skill={trade}");
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Beautician"), Value::Null).await,
        json!([])
    );
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Driver"), Value::Null).await[0]["id"],
        json!(uid)
    );

    // A full-form save still cannot clear the document request or affect approved jobs.
    form["revision"] = reviewed["revision"].clone();
    let mut modified = form.clone();
    modified["professionalSkills"][3]["hourlyRate"] = json!(240);
    assert_eq!(api(&app, &pro, "POST", REGISTRATION, modified).await.0, 400);
    form["professionalSkills"].as_array_mut().unwrap().reverse();
    let updated = ok(&app, &pro, "POST", REGISTRATION, form.clone()).await;
    assert_eq!(updated["professionalStatus"], "VERIFIED");

    let resubmit = format!(
        "{REGISTRATION}/jobs/{}/resubmit",
        beautician.as_str().unwrap()
    );
    let mut body = form["professionalSkills"][0].clone();
    body["revision"] = updated["revision"].clone();
    assert_eq!(
        api(&app, &pro, "POST", &resubmit, body.clone()).await.0,
        400
    );
    let foreign = upload(&app, &customer, "%PDF-1.4 foreign").await.1["id"].clone();
    body["documentIds"] = json!([foreign]);
    assert_eq!(
        api(&app, &pro, "POST", &resubmit, body.clone()).await.0,
        400
    );
    let proof = upload(&app, &pro, "%PDF-1.4 new").await.1["id"].clone();
    body["documentIds"] = json!([proof]);
    body["hourlyRate"] = json!(290);
    assert_ne!(
        api(&app, &customer, "POST", &resubmit, body.clone())
            .await
            .0,
        200
    );
    let next = ok(&app, &pro, "POST", &resubmit, body.clone()).await;
    assert_eq!(next["professionalStatus"], "VERIFIED");
    assert_eq!(api(&app, &pro, "POST", &resubmit, body).await.0, 409);
    let during = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(during["isActive"], true);
    let pending = job(&during["serviceJobs"], "Beautician");
    assert_eq!(pending["status"], "PENDING");
    assert!(pending["reviewNote"].is_null());
    assert_eq!(pending["active"], false);
    assert_eq!(during["activeSkills"].as_array().unwrap().len(), 3);
    let updated_proof = ok(&app, &pro, "GET", REGISTRATION, Value::Null).await;
    let submitted = job(&updated_proof["professionalSkills"], "Beautician");
    assert_eq!(submitted["documentIds"], json!([proof]));
    assert_eq!(submitted["hourlyRate"], 290.);
    listed_jobs(&app, &staff, uid, "PENDING", &next["revision"]).await;
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Beautician"), Value::Null).await,
        json!([])
    );
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Carpenter"), Value::Null).await[0]["id"],
        json!(uid)
    );
    let mut blocked = request("Beautician", &[]);
    blocked["otherIssue"] = json!("A special occasion");
    assert_eq!(
        ok(&app, &customer, "POST", INSTANT, blocked).await["notified"],
        0
    );

    let approved = ok(
        &app,
        &staff,
        "PATCH",
        &review,
        decision(beautician, &next["revision"]),
    )
    .await;
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Beautician"), Value::Null).await,
        json!([])
    );
    ok(
        &app,
        &pro,
        "PATCH",
        ACTIVE,
        json!({"skills":["Carpenter","Driver","Beautician"]}),
    )
    .await;
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Beautician"), Value::Null).await[0]["id"],
        json!(uid)
    );
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Electrician"), Value::Null).await,
        json!([])
    );
    // Editing other selections while Driver is restricted must not opt it out.
    let operator = super::earn_hourly::admin(&state, "OPERATOR", &["workers"]);
    let access = format!("/admin-user-list/earn-hourly/{uid}/jobs");
    let driver_access = |enabled: bool| json!({"enabled":enabled,"jobName":"Driver"});
    ok(&app, &operator, "PATCH", &access, driver_access(false)).await;
    let changed = ok(&app, &pro, "PATCH", ACTIVE, json!({"skills":["Carpenter"]})).await;
    assert_eq!(changed["activeSkills"], json!(["Carpenter"]));
    ok(&app, &operator, "PATCH", &access, driver_access(true)).await;
    let resumed = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(job(&resumed["serviceJobs"], "Driver")["active"], true);
    assert_eq!(job(&resumed["serviceJobs"], "Beautician")["active"], false);
    ok(
        &app,
        &pro,
        "PATCH",
        ACTIVE,
        json!({"skills":["Carpenter","Driver","Beautician"]}),
    )
    .await;
    let reject = json!({"revision":approved["revision"],"jobId":driver,"status":"REJECTED",
        "reason":"Expired licence","confirmOverride":true});
    let rejected = ok(&app, &staff, "PATCH", &review, reject).await;
    assert_eq!(rejected["verificationStatus"], "VERIFIED");
    let after = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(after["isActive"], true);
    assert_eq!(job(&after["serviceJobs"], "Driver")["status"], "REJECTED");
    assert_eq!(job(&after["serviceJobs"], "Driver")["active"], false);
    assert_eq!(job(&after["serviceJobs"], "Carpenter")["active"], true);
    assert_eq!(job(&after["serviceJobs"], "Beautician")["active"], true);
    assert_eq!(
        ok(&app, &customer, "GET", &nearby("Driver"), Value::Null).await,
        json!([])
    );
    // Older clients post the entire form for a price change. The approved
    // service must keep its availability when its proof is unchanged.
    form["revision"] = rejected["revision"].clone();
    form["professionalSkills"][0]["documentIds"] = json!([proof]);
    form["professionalSkills"][0]["hourlyRate"] = json!(310);
    let repriced = ok(&app, &pro, "POST", REGISTRATION, form.clone()).await;
    let updated = ok(&app, &pro, "GET", DASH, Value::Null).await;
    let beautician = job(&updated["serviceJobs"], "Beautician");
    assert_eq!(beautician["status"], "APPROVED");
    assert_eq!(beautician["active"], true);
    assert_eq!(beautician["hourlyRate"].as_f64(), Some(310.0));
    assert_eq!(job(&updated["serviceJobs"], "Carpenter")["active"], true);

    // Removing proof in the same edit as a rate change still pauses just
    // this service. Previously rejected jobs keep their rejection reasons.
    form["revision"] = repriced["revision"].clone();
    form["professionalSkills"][0]["documentIds"] = json!([]);
    form["professionalSkills"][0]["hourlyRate"] = json!(311);
    let edited = ok(&app, &pro, "POST", REGISTRATION, form.clone()).await;
    assert_eq!(api(&app, &pro, "POST", REGISTRATION, form).await.0, 409);
    let after_edit = ok(&app, &pro, "GET", DASH, Value::Null).await;
    assert_eq!(after_edit["isActive"], true);
    assert_eq!(after_edit["activeSkills"], json!(["Carpenter"]));
    assert_eq!(
        job(&after_edit["serviceJobs"], "Driver")["reviewNote"],
        "Expired licence"
    );
    assert_eq!(
        job(&after_edit["serviceJobs"], "Beautician")["status"],
        "PENDING"
    );
    let offline = ok(&app, &pro, "PATCH", ACTIVE, json!({"skills":[]})).await;
    assert_eq!(offline["isActive"], false);
    let all = ok(
        &app,
        &staff,
        "PATCH",
        &review,
        json!({"revision":edited["revision"],"status":"REJECTED","confirmOverride":true}),
    )
    .await;
    assert_eq!(all["verificationStatus"], "REJECTED");
}
