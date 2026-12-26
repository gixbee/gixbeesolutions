//! Earn Hourly directory contracts against the isolated PostgreSQL fixture.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

const LIST: &str = "/admin-user-list/earn-hourly";
const TYPES: &str = "/admin-user-list/earn-hourly/job-types";

pub(super) fn admin(state: &AppState, role: &str, pages: &[&str]) -> String {
    sign_access(
        state,
        &JwtClaims {
            sub: "env-admin".into(),
            role: Some("ADMIN".into()),
            staffRole: Some(role.into()),
            pages: pages.iter().map(|p| p.to_string()).collect(),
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

async fn get(app: &Router, token: &str, path: &str) -> Value {
    let (status, result) = api(app, token, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{path}: {result}");
    result
}

async fn profile(state: &AppState, name: &str, jobs: &[&str]) -> Uuid {
    let (id, _) = user(state).await;
    // Deliberately populate self-reported DOB and ordinary profile skills for
    // everyone. Neither is evidence of an identity check or an hourly service.
    sqlx::query(
        r#"UPDATE users SET name=$2, "dateOfBirth"='1980-01-01', "isVerified"=true, "approvalStatus"='APPROVED' WHERE id=$1"#,
    )
    .bind(id)
    .bind(name)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"WITH profile AS (
               INSERT INTO talent_profiles ("userId",skills) VALUES ($1,'Job seeker') RETURNING id
           )
           INSERT INTO professional_skills ("talentProfileId",name,"hourlyRate")
           SELECT profile.id, job.name, 250 FROM profile CROSS JOIN unnest($2::text[]) job(name)"#,
    )
    .bind(id)
    .bind(jobs)
    .execute(&state.db)
    .await
    .unwrap();
    id
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn directory_and_contact_access_are_separate() {
    let (state, app) = fixture().await;
    let name = format!("Worker{}", Uuid::new_v4().simple());
    let id = profile(&state, &name, &["Driver"]).await;
    let phone = format!("test-{}", id.simple());
    let path = format!("{LIST}?name={name}");
    let (_, customer) = user(&state).await;
    let users_only = admin(&state, "OPERATOR", &["users"]);
    let workers_only = admin(&state, "OPERATOR", &["workers"]);
    let access = format!("{LIST}/{id}/jobs");
    for (token, expected) in [
        ("", 401),
        (customer.as_str(), 403),
        (users_only.as_str(), 403),
    ] {
        let body = json!({"enabled":false, "jobName":"Driver"});
        assert_eq!(api(&app, token, "PATCH", &access, body).await.0, expected);
    }
    for endpoint in [LIST, TYPES] {
        for (token, expected) in [
            ("", 401),
            (customer.as_str(), 403),
            (users_only.as_str(), 403),
        ] {
            assert_eq!(
                api(&app, token, "GET", endpoint, Value::Null).await.0,
                expected
            );
        }
    }
    let limited = get(&app, &workers_only, &path).await;
    assert_eq!(limited["canViewContact"], false);
    assert_eq!(limited["items"][0]["id"], json!(id));
    assert_eq!(limited["items"][0]["profileActive"], true);
    assert_eq!(limited["items"][0]["jobs"][0]["enabled"], true);
    assert!(limited["items"][0]["phoneNumber"].is_null());
    assert!(!limited.to_string().contains(&phone));
    for endpoint in [
        format!("/admin-user-list/{id}"),
        format!("/admin-user-list/search?q={name}"),
    ] {
        let (status, response) = api(&app, &workers_only, "GET", &endpoint, Value::Null).await;
        assert!(matches!(status, 200 | 403), "{response}");
        assert!(!response.to_string().contains(&phone));
    }
    for token in [
        admin(&state, "OPERATOR", &["workers", "users"]),
        admin(&state, "SUPER_ADMIN", &[]),
    ] {
        let result = get(&app, &token, &path).await;
        assert_eq!(result["canViewContact"], true);
        assert_eq!(result["items"][0]["phoneNumber"], phone);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn job_restrictions_follow_the_trade_without_changing_profile_or_review_status() {
    let (state, app) = fixture().await;
    let token = admin(&state, "OPERATOR", &["workers"]);
    let name = format!("JobAccess{}", Uuid::new_v4().simple());
    let uid = profile(&state, &name, &["Driver", "Painter"]).await;
    let path = format!("{LIST}/{uid}/jobs");
    let directory = format!("{LIST}?name={name}&jobType=Painter");
    for (body, expected) in [
        (json!({"enabled":false}), 400),
        (json!({"enabled":false, "jobName":" "}), 400),
        (json!({"enabled":false, "all":true}), 400),
        (
            json!({"enabled":false, "jobName":"Driver", "all":true, "confirm":true}),
            400,
        ),
        (json!({"enabled":false, "jobName":"Unregistered"}), 404),
    ] {
        let (status, result) = api(&app, &token, "PATCH", &path, body).await;
        assert_eq!(status, expected, "{result}");
    }
    // No worker_profiles row is required for a pending application.
    let disable = json!({"enabled":false, "jobName":"  dRiVER "});
    for _ in 0..2 {
        let (status, result) = api(&app, &token, "PATCH", &path, disable.clone()).await;
        assert_eq!(status, 200, "{result}");
        assert_eq!(
            result["jobs"],
            json!([
                {"name":"Driver","enabled":false},{"name":"Painter","enabled":true}
            ])
        );
    }
    // A newly added registration for the same trade must not bypass a restriction.
    sqlx::query(
        r#"WITH old AS (
             DELETE FROM professional_skills WHERE name='Driver'
             AND "talentProfileId"=(SELECT id FROM talent_profiles WHERE "userId"=$1)
             RETURNING "talentProfileId"
           )
           INSERT INTO professional_skills ("talentProfileId",name,"hourlyRate",status)
           SELECT "talentProfileId",'DRIVER',220,'PENDING' FROM old"#,
    )
    .bind(uid)
    .execute(&state.db)
    .await
    .unwrap();
    let listing = get(&app, &token, &directory).await;
    let item = &listing["items"][0];
    assert_eq!(item["profileActive"], true);
    assert_eq!(item["jobs"][0]["status"], "PENDING");
    assert_eq!(item["jobs"][0]["enabled"], false);
    assert_eq!(item["jobs"][1]["enabled"], true);
    assert_eq!(item["hasApprovedJob"], false);
    let disabled = format!("{directory}&workerStatus=disabled");
    assert_eq!(get(&app, &token, &disabled).await["total"], 1);
    sqlx::query(
        "INSERT INTO user_access_restrictions (user_id,scope,reason,restriction_type,admin_id)
         VALUES ($1,'earn_hourly','policy','permanent','contract')",
    )
    .bind(uid)
    .execute(&state.db)
    .await
    .unwrap();
    let enable = json!({"enabled":true, "all":true, "confirm":true});
    let (status, result) = api(&app, &token, "PATCH", &path, enable).await;
    assert_eq!(status, 200, "{result}");
    let blocked = get(&app, &token, &directory).await;
    let item = &blocked["items"][0];
    assert_eq!(item["profileActive"], false);
    assert_eq!(item["jobs"][0]["status"], "PENDING");
    assert_eq!(item["jobs"][0]["enabled"], true);
    assert_eq!(get(&app, &token, &disabled).await["total"], 0);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn worker_status_checks_all_current_jobs_before_counting_and_paging() {
    let (state, app) = fixture().await;
    let token = admin(&state, "OPERATOR", &["workers"]);
    let key = format!("Status{}", Uuid::new_v4().simple());
    let jobs = ["Driver", "Painter"];
    let normal = profile(&state, &format!("{key} Normal"), &jobs).await;
    let partial = profile(&state, &format!("{key} Partial"), &jobs).await;
    let all = profile(&state, &format!("{key} All"), &jobs).await;
    let pending = profile(&state, &format!("{key} Pending"), &jobs).await;
    sqlx::query(
        r#"UPDATE professional_skills SET status='APPROVED'
           WHERE "talentProfileId" IN (
             SELECT id FROM talent_profiles WHERE "userId" IN ($1,$2,$3)
           )"#,
    )
    .bind(normal)
    .bind(partial)
    .bind(all)
    .execute(&state.db)
    .await
    .unwrap();
    // Restrictions persist after removal of a trade, but must not affect
    // status until it is registered again.
    sqlx::query(
        "INSERT INTO worker_job_restrictions (user_id, trade)
         VALUES ($1,'removed'), ($2,'driver'), ($3,'driver'), ($3,'painter')",
    )
    .bind(normal)
    .bind(partial)
    .bind(all)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO aadhaar_verifications (user_id, verified_at, date_of_birth)
         VALUES ($1, now(), (now() AT TIME ZONE 'Asia/Kolkata')::date - interval '31 years')",
    )
    .bind(partial)
    .execute(&state.db)
    .await
    .unwrap();

    let url = format!("{LIST}?name={key}&jobType=painter");
    let unfiltered = get(&app, &token, &url).await;
    assert_eq!(unfiltered["total"], 4);
    assert_eq!(
        get(&app, &token, &format!("{url}&workerStatus=all")).await,
        unfiltered
    );
    let active = get(&app, &token, &format!("{url}&workerStatus=normal")).await;
    assert_eq!(active["total"], 1);
    assert_eq!(active["items"][0]["id"], json!(normal));
    assert_eq!(active["items"][0]["hasApprovedJob"], true);
    let disabled = format!("{url}&workerStatus=disabled");
    let mut seen = Vec::new();
    for page in 1..=2 {
        let result = get(&app, &token, &format!("{disabled}&limit=1&page={page}")).await;
        assert_eq!(result["total"], 2);
        let worker = &result["items"][0];
        assert_eq!(worker["jobs"][0]["enabled"], false);
        assert_eq!(worker["jobs"][1]["enabled"], worker["id"] == json!(partial));
        seen.push(worker["id"].clone());
    }
    assert!(seen.contains(&json!(partial)) && seen.contains(&json!(all)));
    assert!(!seen.contains(&json!(pending)));
    let exact = get(&app, &token, &format!("{disabled}&age=31")).await;
    assert_eq!(exact["total"], 1);
    assert_eq!(exact["items"][0]["id"], json!(partial));
    assert_eq!(
        get(&app, &token, &format!("{disabled}&minAge=32")).await["total"],
        0
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn only_real_reenables_notify_the_affected_worker_once() {
    let (state, app) = fixture().await;
    let staff = admin(&state, "OPERATOR", &["workers"]);
    let (uid, worker) = user(&state).await;
    let (_, other) = user(&state).await;
    sqlx::query(r#"INSERT INTO worker_profiles ("userId",skills,"activeSkills","verificationStatus",languages)
        VALUES ($1,'Driver,Beautician,Electrician,Carpenter','Driver,Electrician,Carpenter','VERIFIED','English')"#)
        .bind(uid).execute(&state.db).await.unwrap();
    let path = format!("{LIST}/{uid}/jobs");
    let one = |name: &str, enabled| json!({"jobName":name,"enabled":enabled});
    let all = json!({"enabled":true,"all":true,"confirm":true});
    let inbox = "/notifications/inbox";
    for command in [all.clone(), one("Beautician", false)] {
        assert_eq!(api(&app, &staff, "PATCH", &path, command).await.0, 200);
    }
    assert_eq!(get(&app, &worker, inbox).await, json!([]));
    // Two requests racing to lift one restriction must only create one event.
    let enable = one("  bEAUTICIAN  ", true);
    let (first, second) = tokio::join!(
        api(&app, &staff, "PATCH", &path, enable.clone()),
        api(&app, &staff, "PATCH", &path, enable),
    );
    assert_eq!((first.0, second.0), (200, 200));
    let notices = get(&app, &worker, inbox).await;
    assert_eq!(notices.as_array().unwrap().len(), 1);
    assert_eq!(notices[0]["type"], "worker_job_access");
    assert!(notices[0]["body"].as_str().unwrap().contains("Beautician"));
    let dashboard = get(&app, &worker, "/workers/me/dashboard").await;
    assert_eq!(dashboard["disabledSkills"], json!([]));
    assert_eq!(
        dashboard["activeSkills"],
        json!(["Driver", "Electrician", "Carpenter"])
    );
    for command in [
        one("Driver", false),
        one("Carpenter", false),
        all.clone(),
        all,
    ] {
        assert_eq!(api(&app, &staff, "PATCH", &path, command).await.0, 200);
    }
    let notices = get(&app, &worker, inbox).await;
    assert_eq!(notices.as_array().unwrap().len(), 2);
    let event: Value = sqlx::query_scalar(
        "SELECT payload FROM outbox_events WHERE type='marketplace.notify' AND id=$1",
    )
    .bind(Uuid::parse_str(notices[0]["id"].as_str().unwrap()).unwrap())
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(event["data"]["jobs"], json!(["Carpenter", "Driver"]));
    assert_eq!(event["data"]["enabled"], "true");
    assert_eq!(event["userId"], json!(uid));
    assert_eq!(get(&app, &other, inbox).await, json!([]));
    let restored = &event["data"]["jobs"];
    for name in ["Driver", "Carpenter"] {
        assert_eq!(
            api(&app, &staff, "PATCH", &path, one(name, false)).await.0,
            200
        );
        let push = crate::outbox::current_job_access_notice(&state, uid, restored)
            .await
            .unwrap();
        if name == "Driver" {
            let (_, message) = push.unwrap();
            assert!(message.contains("Carpenter") && !message.contains("Driver"));
        } else {
            assert!(push.is_none());
        }
    }
    sqlx::query(
        "INSERT INTO user_access_restrictions (user_id,scope,reason,restriction_type,admin_id)
          VALUES ($1,'earn_hourly','policy','permanent','contract')",
    )
    .bind(uid)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(get(&app, &worker, inbox).await, json!([]));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn legacy_worker_with_implicit_all_honours_job_restrictions() {
    let (state, app) = fixture().await;
    let token = admin(&state, "OPERATOR", &["workers"]);
    let (uid, worker) = user(&state).await;
    sqlx::query(r#"UPDATE users SET "approvalStatus"='APPROVED' WHERE id=$1"#)
        .bind(uid)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(
        r#"INSERT INTO worker_profiles ("userId", skills, "activeSkills", "verificationStatus", "isActive", languages)
           VALUES ($1,'LegacyA,LegacyB','','VERIFIED',true,'English')"#,
    ).bind(uid).execute(&state.db).await.unwrap();
    let normal = format!("{LIST}?jobType=LegacyB&workerStatus=normal");
    let result = get(&app, &token, &normal).await;
    assert!(result["items"]
        .as_array()
        .unwrap()
        .iter()
        .any(|row| row["id"] == json!(uid) && row["hasApprovedJob"] == true));
    let path = format!("{LIST}/{uid}/jobs");
    let disable = json!({"enabled":false, "jobName":"LegacyA"});
    let (status, result) = api(&app, &token, "PATCH", &path, disable).await;
    assert_eq!(status, 200, "{result}");
    let dashboard = get(&app, &worker, "/workers/me/dashboard").await;
    assert_eq!(dashboard["isActive"], true);
    assert_eq!(dashboard["activeSkills"], json!(["LegacyB"]));
    assert_eq!(dashboard["disabledSkills"], json!(["LegacyA"]));
    let disable_all = json!({"enabled":false, "all":true, "confirm":true});
    let (status, result) = api(&app, &token, "PATCH", &path, disable_all).await;
    assert_eq!(status, 200, "{result}");
    let dashboard = get(&app, &worker, "/workers/me/dashboard").await;
    assert_eq!(dashboard["isActive"], false);
    assert_eq!(dashboard["activeSkills"], json!([]));
    assert_eq!(dashboard["canAcceptInstantJobs"], false);
    let (status, response) = api(
        &app,
        &worker,
        "POST",
        "/workers/live-toggle",
        json!({"active":true,"lat":9.4,"lng":76.3}),
    )
    .await;
    assert_eq!(status, 400);
    assert!(response
        .to_string()
        .contains("temporarily disabled by Gixbee"));
    let (status, response) = api(
        &app,
        &worker,
        "PATCH",
        "/workers/me/active-skills",
        json!({"skills":["LegacyA"]}),
    )
    .await;
    assert_eq!(status, 400);
    assert!(response
        .to_string()
        .contains("temporarily disabled by Gixbee"));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn directory_counts_distinct_trades_and_paginates_registered_people() {
    let (state, app) = fixture().await;
    let token = admin(&state, "OPERATOR", &["workers"]);
    let key = format!("Group{}", Uuid::new_v4().simple());
    let first = format!("TradeA{key}");
    let second = format!("TradeB{key}");
    let legacy = format!("Legacy{key}");
    let stale = format!("Stale{key}");
    let regular = profile(
        &state,
        &format!("{key} Alpha"),
        &[&first, &first, &second, " "],
    )
    .await;
    let (old, _) = user(&state).await;
    sqlx::query("UPDATE users SET name=$2 WHERE id=$1")
        .bind(old)
        .bind(format!("{key} Beta"))
        .execute(&state.db)
        .await
        .unwrap();
    let empty = profile(&state, &format!("{key} Empty"), &[" "]).await;
    sqlx::query(
        r#"INSERT INTO worker_profiles ("userId",skills)
           VALUES ($1,$2), ($3,$4), ($5,' , , ')"#,
    )
    .bind(regular)
    .bind(&stale)
    .bind(old)
    .bind(format!(" {legacy}, {legacy},, "))
    .bind(empty)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(r#"INSERT INTO bookings ("customerId", skill) VALUES ($1,$2)"#)
        .bind(empty)
        .bind(&first)
        .execute(&state.db)
        .await
        .unwrap();

    let url = format!("{LIST}?name={key}&limit=1");
    let mut seen = Vec::new();
    for page in 1..=3 {
        let data = get(&app, &token, &format!("{url}&page={page}")).await;
        assert_eq!(data["total"], 2, "{data}");
        assert_eq!(data["page"], page);
        assert_eq!(data["limit"], 1);
        let items = data["items"].as_array().unwrap();
        if page == 3 {
            assert!(items.is_empty());
        } else {
            assert_eq!(items.len(), 1);
            seen.push(items[0].clone());
        }
    }
    let modern = seen.iter().find(|p| p["id"] == json!(regular)).unwrap();
    let older = seen.iter().find(|p| p["id"] == json!(old)).unwrap();
    assert_eq!(modern["jobCount"], 2);
    assert_eq!(modern["jobs"].as_array().unwrap().len(), 2);
    assert_eq!(older["jobCount"], 1);
    assert_eq!(older["jobTypes"], json!([legacy]));
    let types = get(&app, &token, TYPES).await;
    let options = types.as_array().unwrap();
    for trade in [&first, &second, &legacy] {
        assert_eq!(
            options
                .iter()
                .filter(|v| v.as_str() == Some(trade.as_str()))
                .count(),
            1
        );
    }
    assert!(!options.contains(&json!(stale)));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn only_verified_birthdays_contribute_age_and_filters_preserve_other_jobs() {
    let (state, app) = fixture().await;
    let token = admin(&state, "OPERATOR", &["workers"]);
    let key = format!("Age{}", Uuid::new_v4().simple());
    let trade = format!("Trade{key}");
    let today = profile(&state, &format!("{key} A"), &[&trade, "Electrician"]).await;
    let tomorrow = profile(&state, &format!("{key} B"), &[&trade]).await;
    let no_dob = profile(&state, &format!("{key} C"), &[&trade]).await;
    let manual = profile(&state, &format!("{key} D"), &[&trade]).await;
    let wrong_trade = profile(&state, &format!("{key} E"), &["Electrician"]).await;
    profile(&state, "Unrelated name", &[&trade]).await;
    sqlx::query(
        r#"INSERT INTO worker_profiles ("userId",skills,"verificationStatus","maskedAadhaar")
           VALUES ($1,$2,'VERIFIED','XXXX-XXXX-1234')"#,
    )
    .bind(manual)
    .bind(&trade)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"UPDATE professional_skills SET status='REJECTED',
                  "subSkillIds"=ARRAY(SELECT id FROM master_entries
                   WHERE type='PRO_SUB_SKILL' AND category='Electrician' AND label='Fan' AND "isActive")
           WHERE name='Electrician' AND "talentProfileId"=(SELECT id FROM talent_profiles WHERE "userId"=$1)"#,
    )
    .bind(today).execute(&state.db).await.unwrap();
    let births = sqlx::query_scalar::<_, Option<String>>(
        r#"WITH birthday AS (SELECT ((now() AT TIME ZONE 'Asia/Kolkata')::date - interval '28 years')::date AS dob)
           INSERT INTO aadhaar_verifications (user_id,verified_at,date_of_birth)
           SELECT person.id, now(), birthday.dob + person.days
           FROM birthday CROSS JOIN (VALUES ($1::uuid,0),($2::uuid,1),($3::uuid,NULL),($4::uuid,0)) person(id,days)
           RETURNING date_of_birth::text"#,
    )
    .bind(today).bind(tomorrow).bind(no_dob).bind(wrong_trade)
    .fetch_all(&state.db).await.unwrap();

    let url = format!("{LIST}?name={}&jobType={trade}", key.to_lowercase());
    let result = get(&app, &token, &url).await;
    assert_eq!(result["total"], 4, "{result}");
    let items = result["items"].as_array().unwrap();
    for (id, age, status) in [
        (today, Some(28), "VERIFIED"),
        (tomorrow, Some(27), "VERIFIED"),
        (no_dob, None, "VERIFIED"),
        (manual, None, "UNVERIFIED"),
    ] {
        let row = items.iter().find(|p| p["id"] == json!(id)).unwrap();
        assert_eq!(row.get("age"), Some(&json!(age)));
        assert_eq!(row["aadhaarStatus"], status);
    }
    let response = result.to_string();
    for private in births
        .iter()
        .flatten()
        .map(String::as_str)
        .chain(["1980-01-01", "XXXX-XXXX-1234"])
    {
        assert!(!response.contains(private));
    }
    let exact = get(&app, &token, &format!("{url}&age=28")).await;
    assert_eq!(exact["total"], 1);
    let selected = &exact["items"][0];
    assert_eq!(selected["id"], json!(today));
    assert_eq!(selected["jobCount"], 2);
    let other = selected["jobs"]
        .as_array()
        .unwrap()
        .iter()
        .find(|job| job["name"] == "Electrician")
        .unwrap();
    assert_eq!(other["subSkillLabels"], json!(["Fan"]));
    assert_eq!(other["hourlyRate"].as_f64(), Some(250.0));
    assert_eq!(other["status"], "REJECTED");
    for (range, total) in [
        ("minAge=27&maxAge=28", 2),
        ("minAge=28", 1),
        ("maxAge=27", 1),
        ("minAge=28&maxAge=28", 1),
        ("minAge=0&maxAge=130", 2),
    ] {
        assert_eq!(
            get(&app, &token, &format!("{url}&{range}")).await["total"],
            total,
            "{range}"
        );
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn invalid_directory_filters_are_rejected() {
    let (state, app) = fixture().await;
    let token = admin(&state, "OPERATOR", &["workers"]);
    for query in [
        "age=131",
        "minAge=-1",
        "maxAge=21.5",
        "minAge=30&maxAge=29",
        "age=20&minAge=15",
        "age=20&maxAge=25",
        "workerStatus=invalid",
        "workerStatus=normal&workerStatus=disabled",
    ] {
        let (code, response) =
            api(&app, &token, "GET", &format!("{LIST}?{query}"), Value::Null).await;
        assert_eq!(code, 400, "{query}: {response}");
    }
}
