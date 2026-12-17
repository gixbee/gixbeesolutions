//! Earn Hourly directory contracts against the isolated PostgreSQL fixture.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

const LIST: &str = "/admin-user-list/earn-hourly";
const TYPES: &str = "/admin-user-list/earn-hourly/job-types";

fn admin(state: &AppState, role: &str, pages: &[&str]) -> String {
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
        r#"UPDATE users SET name=$2, "dateOfBirth"='1980-01-01', "isVerified"=true WHERE id=$1"#,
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
async fn invalid_age_filters_are_rejected() {
    let (state, app) = fixture().await;
    let token = admin(&state, "OPERATOR", &["workers"]);
    for query in [
        "age=131",
        "minAge=-1",
        "maxAge=21.5",
        "minAge=30&maxAge=29",
        "age=20&minAge=15",
        "age=20&maxAge=25",
    ] {
        let (code, response) =
            api(&app, &token, "GET", &format!("{LIST}?{query}"), Value::Null).await;
        assert_eq!(code, 400, "{query}: {response}");
    }
}
