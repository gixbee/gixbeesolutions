//! End-to-end contracts for staff restrictions on already signed-in users.
use super::{
    admin_dispatch::{ok, staff},
    api, fixture, json, user, AppState, Router, Uuid, Value,
};

const USERS: &str = "/admin/access-control/users";
const AUDIT: &str = "/admin/access-control/audit";
const ACCESS: &str = "/users/me/access";
const PRIVATE_NOTE: &str = "Internal review reference 921";
const ROUTES: [(&str, &str); 5] = [
    ("business", "/businesses/my"),
    ("instant_help", "/bookings/me/late-cancel-compensation"),
    ("earn_hourly", "/workers/me"),
    ("hire_service", "/hiring/match/requests"),
    ("find_job", "/hiring/match/preferences"),
];

fn block(scopes: &[&str]) -> Value {
    json!({"action":"block","scopes":scopes,"reason":"policy","remarks":PRIVATE_NOTE,"type":"permanent"})
}

fn temporary(scopes: &[&str]) -> Value {
    let mut body = block(scopes);
    body["type"] = json!("temporary");
    body["durationMinutes"] = json!(60);
    body
}

fn restore(scopes: &[&str]) -> Value {
    json!({"action":"restore","scopes":scopes})
}

async fn change(app: &Router, admin: &str, id: Uuid, body: Value) {
    let response = ok(app, admin, "POST", &format!("{USERS}/{id}"), body).await;
    assert_eq!(response["ok"], true);
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    ok(app, token, "GET", path, Value::Null).await
}

async fn check_routes(app: &Router, token: &str, blocked: &[&str]) {
    for (module, path) in ROUTES {
        let (status, body) = api(app, token, "GET", path, Value::Null).await;
        let account = blocked.contains(&"account");
        if account || blocked.contains(&module) {
            assert_eq!(status, 403, "{path}: {body}");
            assert_eq!(body["code"], "ACCESS_RESTRICTED", "{path}: {body}");
            assert_eq!(
                body["scope"],
                if account { "account" } else { module },
                "{path}: {body}"
            );
            assert!(!body.to_string().contains(PRIVATE_NOTE));
        } else {
            assert_eq!(status, 200, "{path}: {body}");
        }
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control schema"]
async fn only_authorized_staff_can_read_or_change_restrictions() {
    let (state, app) = fixture().await;
    let (id, account) = user(&state).await;
    let unrelated = staff(&state, "users").await;
    let admin = staff(&state, "access-control").await;
    let detail = format!("{USERS}/{id}");
    for (token, expected) in [
        ("", 401),
        (account.as_str(), 403),
        (unrelated.as_str(), 403),
    ] {
        for (method, path) in [
            ("GET", USERS),
            ("GET", &detail),
            ("POST", &detail),
            ("GET", AUDIT),
        ] {
            let (status, response) = api(&app, token, method, path, block(&["account"])).await;
            assert_eq!(status, expected, "{method} {path}: {response}");
        }
    }
    assert_eq!(api(&app, "", "GET", ACCESS, Value::Null).await.0, 401);
    for body in [
        block(&[]),
        block(&["account", "find_job"]),
        block(&["business", "not_a_module"]),
        block(&["find_job", "find_job"]),
        json!({"action":"block","scopes":["business"],"type":"permanent"}),
        json!({"action":"block","scopes":["business"],"reason":"invalid","type":"permanent"}),
        json!({"action":"block","scopes":["business"],"reason":"policy","type":"temporary"}),
        json!({"action":"block","scopes":["business"],"reason":"policy","type":"temporary","durationMinutes":0}),
        json!({"action":"block","scopes":["business"],"reason":"policy","type":"temporary","durationMinutes":5256001}),
        json!({"action":"block","scopes":["business"],"reason":"policy","type":"permanent","remarks":"x".repeat(1001)}),
    ] {
        let (status, reply) = api(&app, &admin, "POST", &detail, body.clone()).await;
        assert_eq!(status, 400, "{body}: {reply}");
    }
    assert_eq!(get(&app, &admin, &detail).await["restrictions"], json!([]));
    assert_eq!(
        get(&app, &admin, &format!("{AUDIT}?userId={id}")).await["total"],
        0
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control schema"]
async fn suspension_overrides_every_module_and_restore_preserves_independent_blocks() {
    let (state, app) = fixture().await;
    let admin = staff(&state, "access-control").await;
    let (id, token) = user(&state).await;
    let (_, unrelated) = user(&state).await;
    check_routes(&app, &token, &[]).await;
    let scopes = ["business", "find_job"];
    change(&app, &admin, id, block(&scopes)).await;
    check_routes(&app, &token, &scopes).await;
    get(&app, &token, "/hiring/businesses").await;
    let picker = "/admin-user-list/search?q=Contract";
    let (status, denied) = api(&app, &token, "GET", picker, Value::Null).await;
    assert_eq!(status, 403);
    assert_eq!(denied["scope"], "business");
    let access = get(&app, &token, ACCESS).await;
    let visible = access["restrictions"].as_array().unwrap();
    assert_eq!(visible.len(), 2);
    for scope in scopes {
        assert!(
            visible.contains(&json!({"scope":scope,"expiresAt":null})),
            "{access}"
        );
    }
    assert!(!access.to_string().contains(PRIVATE_NOTE));
    let detail = format!("{USERS}/{id}");
    let user_info = get(&app, &admin, &detail).await;
    assert_eq!(user_info["suspended"], false);
    assert_eq!(user_info["restrictions"][0]["remarks"], PRIVATE_NOTE);

    change(&app, &admin, id, block(&["account"])).await;
    check_routes(&app, &token, &["account"]).await;
    check_routes(&app, &unrelated, &[]).await;
    get(&app, &token, "/support/my").await;
    let (status, profile) = api(&app, &token, "GET", "/auth/profile", Value::Null).await;
    assert_eq!(status, 403);
    assert_eq!(profile["scope"], "account");
    assert_eq!(get(&app, &admin, &detail).await["suspended"], true);
    assert!(get(&app, &token, ACCESS).await["restrictions"]
        .as_array()
        .unwrap()
        .iter()
        .any(|row| row["scope"] == "account"));
    change(&app, &admin, id, restore(&["account"])).await;
    check_routes(&app, &token, &scopes).await;
    change(&app, &admin, id, restore(&["business"])).await;
    check_routes(&app, &token, &["find_job"]).await;
    get(&app, &token, picker).await;
    change(&app, &admin, id, restore(&["find_job"])).await;
    check_routes(&app, &token, &[]).await;
    assert_eq!(get(&app, &token, ACCESS).await["restrictions"], json!([]));
    let audit = get(&app, &admin, &format!("{AUDIT}?userId={id}")).await;
    assert_eq!(audit["total"], 6);
    for row in audit["items"].as_array().unwrap() {
        assert!(row["adminId"].is_string() && row["createdAt"].is_string());
        let (prior, next) = if row["action"] == "block" {
            assert_eq!(row["remarks"], PRIVATE_NOTE);
            ("enabled", "blocked")
        } else {
            assert_eq!(row["action"], "restore");
            ("blocked", "enabled")
        };
        assert_eq!(row["previousStatus"], prior);
        assert_eq!(row["newStatus"], next);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control and job board schemas"]
async fn blocking_hiring_hides_published_jobs_and_rejects_stale_applications() {
    let (state, app) = fixture().await;
    let admin = staff(&state, "access-control").await;
    let (employer, _) = user(&state).await;
    let (_, candidate) = user(&state).await;
    let job: Uuid = sqlx::query_scalar(
        r#"WITH company AS (
        INSERT INTO businesses ("ownerId",name,location,type,status)
        VALUES ($1,'Contract Company','Kollam','HIRING','VERIFIED') RETURNING id
    )
    INSERT INTO job_posts ("employerId","businessId",title,description,"jobType",location)
        SELECT $1,id,'Electrician ' || $1::text,'Wiring','Full Time','Kollam' FROM company
        RETURNING id"#,
    )
    .bind(employer)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let list = "/hiring/jobs";
    let matched = format!("{list}/matched?category={employer}");
    let detail = format!("{list}/{job}");
    let includes = |rows: &Value| {
        rows.as_array()
            .unwrap()
            .iter()
            .any(|item| item["id"] == json!(job))
    };
    assert!(includes(&get(&app, &candidate, list).await));
    assert_eq!(get(&app, &candidate, &detail).await["id"], json!(job));
    assert_eq!(get(&app, &candidate, &matched).await["total"], 1);
    change(&app, &admin, employer, block(&["hire_service"])).await;
    assert!(!includes(&get(&app, &candidate, list).await));
    assert_eq!(get(&app, &candidate, &matched).await["total"], 0);
    assert_eq!(
        api(&app, &candidate, "GET", &detail, Value::Null).await.0,
        404
    );
    assert_eq!(
        api(
            &app,
            &candidate,
            "POST",
            &format!("{detail}/interest"),
            json!({})
        )
        .await
        .0,
        404
    );
    change(&app, &admin, employer, restore(&["hire_service"])).await;
    assert!(includes(&get(&app, &candidate, list).await));
    assert_eq!(get(&app, &candidate, &matched).await["total"], 1);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control schema"]
async fn overlapping_blocks_expire_at_read_time_and_are_audited_only_once() {
    let (state, app) = fixture().await;
    let admin = staff(&state, "access-control").await;
    let (id, token) = user(&state).await;
    change(&app, &admin, id, block(&["hire_service"])).await;
    change(
        &app,
        &admin,
        id,
        temporary(&["hire_service", "earn_hourly"]),
    )
    .await;
    check_routes(&app, &token, &["hire_service", "earn_hourly"]).await;
    let access = get(&app, &token, ACCESS).await;
    let current = access["restrictions"].as_array().unwrap();
    assert_eq!(current.len(), 2);
    assert!(current.contains(&json!({"scope":"hire_service","expiresAt":null})));
    assert!(current
        .iter()
        .any(|r| r["scope"] == "earn_hourly" && r["expiresAt"].is_string()));

    // Expirations have passed, but the background job has not yet run.
    sqlx::query(
        "UPDATE user_access_restrictions SET starts_at=now()-interval '2 hours',
        expires_at=CASE WHEN restriction_type='temporary' THEN now()-interval '1 hour' END
        WHERE user_id=$1",
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    check_routes(&app, &token, &["hire_service"]).await;
    assert_eq!(
        get(&app, &token, ACCESS).await["restrictions"],
        json!([{"scope":"hire_service","expiresAt":null}])
    );
    let expired = format!("{AUDIT}?userId={id}&action=expire");
    assert_eq!(get(&app, &admin, &expired).await["total"], 0);
    assert!(crate::access_control::expire_due(&state.db)
        .await
        .unwrap()
        .contains(&id));
    assert!(!crate::access_control::expire_due(&state.db)
        .await
        .unwrap()
        .contains(&id));
    let audit = get(&app, &admin, &expired).await;
    assert_eq!(audit["total"], 2);
    for row in audit["items"].as_array().unwrap() {
        assert_eq!(row["previousStatus"], "blocked");
        assert_eq!(
            row["newStatus"],
            if row["scope"] == "hire_service" {
                "blocked"
            } else {
                "enabled"
            }
        );
        assert_eq!(row["adminId"], "system");
    }
    let report = get(&app, &admin, &format!("{USERS}?userId={id}")).await;
    assert_eq!(report["recentRestores"].as_array().unwrap().len(), 1);
    assert_eq!(report["recentRestores"][0]["scope"], "earn_hourly");

    change(&app, &admin, id, temporary(&["hire_service"])).await;
    change(&app, &admin, id, restore(&["hire_service"])).await;
    check_routes(&app, &token, &[]).await;
    let restored = format!("{AUDIT}?userId={id}&action=restore");
    assert_eq!(get(&app, &admin, &restored).await["total"], 2);
    assert_eq!(
        api(
            &app,
            &admin,
            "POST",
            &format!("{USERS}/{id}"),
            restore(&["hire_service"])
        )
        .await
        .0,
        409
    );
    assert_eq!(get(&app, &admin, &restored).await["total"], 2);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control and bookings schemas"]
async fn customer_and_worker_booking_access_is_separate_even_on_the_same_account() {
    let (state, app) = fixture().await;
    let admin = staff(&state, "access-control").await;
    let (id, token) = user(&state).await;
    let (other, _) = user(&state).await;
    let customer = Uuid::new_v4();
    let worker = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO bookings (id,"customerId","operatorId",type,status,skill) VALUES
        ($1,$3,$4,'INSTANT','COMPLETED','Electrician'),($2,$4,$3,'INSTANT','COMPLETED','Driver')"#,
    )
    .bind(customer)
    .bind(worker)
    .bind(id)
    .bind(other)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(
        get(&app, &token, "/bookings/my")
            .await
            .as_array()
            .unwrap()
            .len(),
        2
    );
    for (scope, hidden, visible) in [
        ("instant_help", customer, worker),
        ("earn_hourly", worker, customer),
    ] {
        change(&app, &admin, id, block(&[scope])).await;
        check_routes(&app, &token, &[scope]).await;
        for path in ["/bookings/my", "/bookings/my?status=COMPLETED"] {
            let result = get(&app, &token, path).await;
            assert_eq!(result.as_array().unwrap().len(), 1, "{path}: {result}");
            assert_eq!(result[0]["id"], json!(visible));
        }
        let activity = get(
            &app,
            &token,
            "/activity/feed?category=services&phase=history",
        )
        .await;
        assert_eq!(activity["items"].as_array().unwrap().len(), 1, "{activity}");
        assert_eq!(activity["items"][0]["id"], json!(visible));
        let (status, denied) = api(
            &app,
            &token,
            "GET",
            &format!("/bookings/{hidden}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 403, "{denied}");
        assert_eq!(denied["scope"], scope);
        get(&app, &token, &format!("/bookings/{visible}")).await;
        change(&app, &admin, id, restore(&[scope])).await;
    }
    // Lifting a staff block must not waive a late-cancellation charge.
    sqlx::query(r#"UPDATE users SET "instantHelpBlocked"=true,"unblockCompensationAmountInr"=50 WHERE id=$1"#)
        .bind(id).execute(&state.db).await.unwrap();
    change(&app, &admin, id, block(&["instant_help"])).await;
    change(&app, &admin, id, restore(&["instant_help"])).await;
    let quote = get(&app, &token, "/bookings/me/late-cancel-compensation").await;
    assert_eq!(quote["blocked"], true);
    assert_eq!(quote["amountInr"], 50);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control, booking and chat schemas"]
async fn booking_chat_is_scoped_by_participant_even_without_a_booking_tag() {
    let (state, app) = fixture().await;
    let admin = staff(&state, "access-control").await;
    let (customer, customer_token) = user(&state).await;
    let (worker, worker_token) = user(&state).await;
    let booking: Uuid = sqlx::query_scalar(
        r#"INSERT INTO bookings ("customerId","operatorId",type,status,skill)
        VALUES ($1,$2,'INSTANT','ACCEPTED','Driver') RETURNING id"#,
    )
    .bind(customer)
    .bind(worker)
    .fetch_one(&state.db)
    .await
    .unwrap();
    for (id, token, peer, scope, other_role) in [
        (
            customer,
            &customer_token,
            worker,
            "instant_help",
            "earn_hourly",
        ),
        (
            worker,
            &worker_token,
            customer,
            "earn_hourly",
            "instant_help",
        ),
    ] {
        change(&app, &admin, id, block(&[other_role])).await;
        let messages = [
            json!({"recipientId":peer,"body":"Availability","bookingId":booking}),
            json!({"recipientId":peer,"body":"Arrival"}),
        ];
        let thread = format!("/messages/thread/{peer}");
        let conversations = "/messages/conversations";
        for msg in &messages {
            ok(&app, token, "POST", "/messages", msg.clone()).await;
        }
        let before = get(&app, token, &thread).await;
        assert!(before.as_array().unwrap().len() >= 2);
        assert_eq!(
            get(&app, token, conversations).await[0]["userId"],
            json!(peer)
        );
        change(&app, &admin, id, block(&[scope])).await;
        for msg in messages {
            let (status, denied) = api(&app, token, "POST", "/messages", msg).await;
            assert_eq!(status, 403, "{denied}");
            assert_eq!(denied["scope"], scope);
        }
        assert_eq!(get(&app, token, conversations).await, json!([]));
        assert_eq!(get(&app, token, &thread).await, json!([]));
        change(&app, &admin, id, restore(&[scope, other_role])).await;
        assert_eq!(get(&app, token, &thread).await, before);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control and notification schemas"]
async fn shared_profiles_and_hiring_notifications_preserve_unrestricted_roles() {
    let (state, app) = fixture().await;
    let admin = staff(&state, "access-control").await;
    let (id, token) = user(&state).await;
    let employer = Uuid::new_v4();
    let candidate = Uuid::new_v4();
    let inbox = "/notifications/inbox";
    let profile = "/talent/profile";
    sqlx::query(
        "INSERT INTO user_notifications (event_id,user_id,created_at,kind,title,body,audience)
        VALUES ($1,$3,now(),'board_application','Employer','Viewed','employer'),
               ($2,$3,now(),'board_application','Candidate','Sent','candidate')",
    )
    .bind(employer)
    .bind(candidate)
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(get(&app, &token, inbox).await.as_array().unwrap().len(), 2);
    change(&app, &admin, id, block(&["find_job"])).await;
    let notices = get(&app, &token, inbox).await;
    assert_eq!(notices.as_array().unwrap().len(), 1);
    assert_eq!(notices[0]["id"], json!(employer));
    let worker = get(&app, &token, profile).await;
    assert!(worker.get("professionalSkills").is_some());
    assert!(worker.get("savedJobIds").is_none());
    let (status, denied) = api(
        &app,
        &token,
        "POST",
        profile,
        json!({"preferredRoles":["Electrician"]}),
    )
    .await;
    assert_eq!(status, 403);
    assert_eq!(denied["scope"], "find_job");
    change(&app, &admin, id, block(&["earn_hourly", "hire_service"])).await;
    assert_eq!(get(&app, &token, inbox).await, json!([]));
    assert_eq!(api(&app, &token, "GET", profile, Value::Null).await.0, 403);
    change(&app, &admin, id, restore(&["find_job"])).await;
    let job_seeker = get(&app, &token, profile).await;
    assert!(job_seeker.get("professionalSkills").is_none());
    assert!(job_seeker.get("certificates").is_none());
    let (status, denied) = api(
        &app,
        &token,
        "POST",
        profile,
        json!({"certificates":["Course"]}),
    )
    .await;
    assert_eq!(status, 403);
    assert_eq!(denied["scope"], "earn_hourly");
    assert!(job_seeker.get("savedJobIds").is_some());
    let notices = get(&app, &token, inbox).await;
    assert_eq!(notices.as_array().unwrap().len(), 1);
    assert_eq!(notices[0]["id"], json!(candidate));
    change(&app, &admin, id, restore(&["earn_hourly", "hire_service"])).await;
    assert_eq!(get(&app, &token, inbox).await.as_array().unwrap().len(), 2);
}

async fn addresses(state: &AppState, id: Uuid) -> String {
    let key = Uuid::new_v4().simple().to_string();
    sqlx::query(
        r#"INSERT INTO hiring_locations
        (id,kind,name,"parentId","stateId","stateName","districtId","districtName",lat,lng)
        VALUES ($1,'STATE',$1,NULL,$1,$1,NULL,'',NULL,NULL),
               ('e'||$1,'DISTRICT','East',$1,$1,$1,'e'||$1,'East',NULL,NULL),
               ('w'||$1,'DISTRICT','West',$1,$1,$1,'w'||$1,'West',NULL,NULL),
               ('a'||$1,'PLACE','Town','e'||$1,$1,$1,'e'||$1,'East',10,76),
               ('b'||$1,'PLACE','Village','w'||$1,$1,$1,'w'||$1,'West',11,77)"#,
    )
    .bind(&key)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO addresses ("userId",label,line,"locationId")
        VALUES ($1,'Home','Street 1','a'||$2), ($1,'Work','Street 2','b'||$2)"#,
    )
    .bind(id)
    .bind(&key)
    .execute(&state.db)
    .await
    .unwrap();
    key
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL access control and location schemas"]
async fn directory_and_audit_combine_filters_without_mixing_addresses_or_blocks() {
    let (state, app) = fixture().await;
    let admin = staff(&state, "access-control").await;
    let (id, _) = user(&state).await;
    let (unlocated, _) = user(&state).await;
    let area = addresses(&state, id).await;
    let name = format!("Family{area}");
    sqlx::query("UPDATE users SET name=$1 WHERE id IN ($2,$3)")
        .bind(&name)
        .bind(id)
        .bind(unlocated)
        .execute(&state.db)
        .await
        .unwrap();
    change(&app, &admin, id, temporary(&["business"])).await;
    change(&app, &admin, id, block(&["hire_service"])).await;
    change(&app, &admin, unlocated, block(&["account"])).await;
    let page1 = get(&app, &admin, &format!("{USERS}?q={name}&limit=1")).await;
    let page2 = get(&app, &admin, &format!("{USERS}?q={name}&limit=1&page=2")).await;
    assert_eq!(page1["total"], 2);
    assert_eq!(page1["items"].as_array().unwrap().len(), 1);
    assert_ne!(page1["items"][0]["id"], page2["items"][0]["id"]);
    assert_eq!(page1["stats"]["active"], 1);
    assert_eq!(page1["stats"]["restricted"], 1);
    assert_eq!(page1["stats"]["suspended"], 1);
    assert_eq!(page1["stats"]["modules"]["business"], 1);
    assert_eq!(page1["recentBlocks"].as_array().unwrap().len(), 3);
    assert_eq!(page1["expiring"][0]["userId"], json!(id));
    let unknown = get(
        &app,
        &admin,
        &format!("{USERS}?q={unlocated}&status=suspended"),
    )
    .await;
    assert_eq!(unknown["total"], 1);
    for field in ["state", "district", "city"] {
        assert_eq!(unknown["items"][0].get(field), Some(&Value::Null));
    }
    let today = (chrono::Utc::now() + chrono::Duration::minutes(330)).date_naive();
    let filters = format!("name={name}&mobile={}&userId={id}&state={area}&district=WEST&city=vill&module=business&reason=policy&type=temporary&from={today}&to={today}&status=active",id.simple());
    let result = get(&app, &admin, &format!("{USERS}?{filters}")).await;
    assert_eq!(result["total"], 1, "{result}");
    assert_eq!(result["items"][0]["id"], json!(id));
    assert_eq!(result["items"][0]["city"], "Village");
    assert_eq!(
        result["items"][0]["restrictions"].as_array().unwrap().len(),
        2
    );
    let audit = get(&app, &admin, &format!("{AUDIT}?{filters}&action=block")).await;
    assert_eq!(audit["total"], 1);
    assert_eq!(audit["items"][0]["scope"], "business");
    for query in [
        filters.replace("WEST", "East"),
        filters.replace("temporary", "permanent"),
    ] {
        for page in [USERS, AUDIT] {
            assert_eq!(
                get(&app, &admin, &format!("{page}?{query}")).await["total"],
                0
            );
        }
    }
    change(&app, &admin, id, restore(&["business"])).await;
    assert_eq!(
        get(&app, &admin, &format!("{USERS}?{filters}")).await["total"],
        0
    );
    let restored = get(&app, &admin, &format!("{AUDIT}?{filters}&action=restore")).await;
    assert_eq!(restored["total"], 1);
    assert_eq!(
        restored["items"][0]["restrictionId"],
        audit["items"][0]["restrictionId"]
    );
}
