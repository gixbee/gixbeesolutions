//! Find a Job directory contracts. No listing, hiring request or payment is required.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

const LIST: &str = "/admin-user-list/job-seekers";
const SEARCH: &str = "/admin-user-list/job-seekers/search";
const LOCATIONS: &str = "/admin-user-list/job-seekers/locations";

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn seeker_resume_bytes_and_size_are_private_to_the_uploader() {
    use super::{to_bytes, Body, Request, ServiceExt};

    let (state, app) = fixture().await;
    let (owner, token) = user(&state).await;
    let (other, stranger) = user(&state).await;
    let resume = Uuid::new_v4();
    let content = b"%PDF-1.7\nprivate\xFF";
    sqlx::query(
        r#"INSERT INTO seeker_resume_uploads (id, "userId", filename, content)
           VALUES ($1, $2, 'CV.pdf', $3)"#,
    )
    .bind(resume)
    .bind(owner)
    .bind(content.as_slice())
    .execute(&state.db)
    .await
    .unwrap();
    // Even an old or inconsistent profile reference cannot reveal someone else's file.
    for (id, caller) in [(owner, &token), (other, &stranger)] {
        sqlx::query(
            r#"INSERT INTO job_preferences ("userId","jobType","seekerDetails")
               VALUES ($1,'Designer',$2)"#,
        )
        .bind(id)
        .bind(json!({"resumeId":resume,"resumeName":"CV.pdf"}))
        .execute(&state.db)
        .await
        .unwrap();
        let profiles = get(&app, caller, "/hiring/match/preferences").await;
        assert_eq!(profiles.as_array().unwrap().len(), 1);
        assert_eq!(
            profiles[0]["resumeSizeBytes"],
            json!((id == owner).then_some(content.len()))
        );
    }

    let path = format!("/hiring/seeker-resumes/{resume}");
    assert_eq!(api(&app, "", "GET", &path, Value::Null).await.0, 401);
    assert_eq!(api(&app, &stranger, "GET", &path, Value::Null).await.0, 404);
    let request = Request::get(path)
        .header("authorization", format!("Bearer {token}"))
        .body(Body::empty())
        .unwrap();
    let response = app.oneshot(request).await.unwrap();
    assert_eq!(response.status(), 200);
    assert_eq!(response.headers()["content-type"], "application/pdf");
    assert_eq!(response.headers()["cache-control"], "private, no-store");
    let bytes = to_bytes(response.into_body(), 1024).await.unwrap();
    assert_eq!(bytes.as_ref(), content);
}

async fn reviewer(state: &AppState) -> (Uuid, String) {
    let id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO admin_staff (id, username, "passwordHash", "staffRole", "allowedPages")
           VALUES ($1,$2,'unused','OPERATOR','job-seekers')"#,
    )
    .bind(id)
    .bind(format!("recruiter-{id}"))
    .execute(&state.db)
    .await
    .unwrap();
    let token = sign_access(
        state,
        &JwtClaims {
            sub: id.to_string(),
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
    .unwrap();
    (id, token)
}

async fn person(state: &AppState, name: &str, matching: Value) -> Uuid {
    let (id, _) = user(state).await;
    sqlx::query(r#"UPDATE users SET name=$2, "jobMatchingDetails"=$3 WHERE id=$1"#)
        .bind(id)
        .bind(name)
        .bind(matching)
        .execute(&state.db)
        .await
        .unwrap();
    id
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    let (status, result) = api(app, token, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{path}: {result}");
    result
}

async fn search(app: &Router, token: &str, filters: Value) -> Value {
    let (status, result) = api(app, token, "POST", SEARCH, filters).await;
    assert_eq!(status, 200, "Candidate search: {result}");
    result
}

async fn region(state: &AppState) -> String {
    let key = Uuid::new_v4().simple().to_string();
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"parentId","stateId","stateName","districtId","districtName")
           VALUES ($1,'STATE',$1,NULL,$1,$1,NULL,''),
                  ('w'||$1,'DISTRICT','West',$1,$1,$1,'w'||$1,'West'),
                  ('e'||$1,'DISTRICT','East',$1,$1,$1,'e'||$1,'East'),
                  ('a'||$1,'PLACE','Town','w'||$1,$1,$1,'w'||$1,'West'),
                  ('b'||$1,'PLACE','Coast','w'||$1,$1,$1,'w'||$1,'West'),
                  ('c'||$1,'PLACE','Hill','w'||$1,$1,$1,'w'||$1,'West'),
                  ('d'||$1,'PLACE','Park','w'||$1,$1,$1,'w'||$1,'West'),
                  ('f'||$1,'PLACE','Town','e'||$1,$1,$1,'e'||$1,'East')"#,
    )
    .bind(&key)
    .execute(&state.db)
    .await
    .unwrap();
    key
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn directory_and_contact_permissions_follow_live_staff_grants() {
    let (state, app) = fixture().await;
    let (staff, token) = reviewer(&state).await;
    let (uid, customer) = user(&state).await;
    let name = format!("Candidate{}", uid.simple());
    let phone = format!("test-{}", uid.simple());
    sqlx::query(
        r#"WITH person AS (
              UPDATE users SET name=$2, "jobMatchingDetails"='{"disabilityStatus":"yes","disabilityCategory":"private-category"}'
              WHERE id=$1 RETURNING id
           )
           INSERT INTO job_preferences ("userId","jobType","seekerDetails")
           SELECT id,'Designer','{"locations":[],"workMode":"REMOTE","profileName":"Design","resumeId":"35131820-59aa-4249-a137-3762132c0fac"}'
           FROM person"#,
    )
    .bind(uid)
    .bind(&name)
    .execute(&state.db)
    .await
    .unwrap();
    let detail = format!("{LIST}/{uid}");
    for (pages, allowed) in [("job-seekers", false), ("job-seekers,users", true)] {
        sqlx::query(r#"UPDATE admin_staff SET "allowedPages"=$2 WHERE id=$1"#)
            .bind(staff)
            .bind(pages)
            .execute(&state.db)
            .await
            .unwrap();
        let list = search(&app, &token, json!({"name":name})).await;
        let profile = get(&app, &token, &detail).await;
        for (response, candidate) in [(&list, &list["items"][0]), (&profile, &profile)] {
            assert_eq!(response["canViewContact"], allowed);
            assert_eq!(candidate["id"], json!(uid));
            assert_eq!(
                candidate["phoneNumber"].as_str(),
                allowed.then_some(phone.as_str())
            );
            let raw = response.to_string();
            assert_eq!(raw.contains(&phone), allowed);
            assert!(
                !raw.contains("private-category")
                    && !raw.contains("35131820-59aa-4249-a137-3762132c0fac")
            );
        }
    }
    sqlx::query(r#"UPDATE admin_staff SET "allowedPages"='users,workers' WHERE id=$1"#)
        .bind(staff)
        .execute(&state.db)
        .await
        .unwrap();
    for (method, path, body) in [
        ("POST", SEARCH, json!({})),
        ("GET", detail.as_str(), Value::Null),
        ("GET", LOCATIONS, Value::Null),
    ] {
        for (caller, expected) in [("", 401), (customer.as_str(), 403), (token.as_str(), 403)] {
            assert_eq!(
                api(&app, caller, method, path, body.clone()).await.0,
                expected,
                "{path}"
            );
        }
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn combined_filters_find_the_fifth_choice_and_preserve_every_profile() {
    let (state, app) = fixture().await;
    let (_, token) = reviewer(&state).await;
    let area = region(&state).await;
    let name = format!("Match{area}");
    let uid = person(
        &state,
        &name,
        json!({
            "gender":"MALE", "dateOfBirth":"1980-01-01", "disabilityStatus":"yes"
        }),
    )
    .await;
    let birthday: String = sqlx::query_scalar(
        r#"UPDATE users SET gender='FEMALE',
              "dateOfBirth"=(now() AT TIME ZONE 'Asia/Kolkata')::date - interval '28 years'
           WHERE id=$1 RETURNING "dateOfBirth"::text"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let choices: Vec<_> = [
        ("a", "Town"),
        ("b", "Coast"),
        ("c", "Hill"),
        ("d", "Park"),
        ("f", "Town"),
    ]
    .into_iter()
    .map(|(prefix, label)| json!({"id":format!("{prefix}{area}"),"label":label}))
    .collect();
    let legacy = person(&state, &format!("{name} Legacy"), json!({})).await;
    sqlx::query(
        r#"INSERT INTO job_preferences
              ("userId","jobType",skills,"locationId","seekerDetails","matchingPaused","experienceYears","expectedSalary")
           VALUES ($1,'Editor','Editing','a'||$2,NULL,false,1,20000),
                  ($1,'Designer','Drawing,Painting','a'||$2,$3,true,4,40000),
                  ($4,'Editor','Editing','a'||$2,NULL,false,1,25000)"#,
    )
    .bind(uid)
    .bind(&area)
    .bind(json!({"profileName":"Art", "locations":choices, "workMode":"HYBRID", "travelRadiusKm":12}))
    .bind(legacy)
    .execute(&state.db)
    .await
    .unwrap();

    let mut filters = json!({"name":name.to_lowercase(),"stateId":area});
    assert_eq!(search(&app, &token, filters.clone()).await["total"], 2);
    let mut west = filters.clone();
    west["districtId"] = json!(format!("w{area}"));
    west["locationId"] = json!(format!("a{area}"));
    assert_eq!(search(&app, &token, west).await["total"], 2);
    filters["districtId"] = json!(format!("e{area}"));
    assert_eq!(search(&app, &token, filters.clone()).await["total"], 1);
    filters["locationId"] = json!(format!("f{area}"));
    filters["minAge"] = json!(28);
    filters["maxAge"] = json!(28);
    filters["gender"] = json!("FEMALE");
    filters["disabilityStatus"] = json!("yes");
    let page = search(&app, &token, filters.clone()).await;
    assert_eq!(page["total"], 1, "{page}");
    let row = &page["items"][0];
    assert_eq!(row["id"], json!(uid));
    assert_eq!(row["name"], name);
    assert_eq!(row["age"], 28);
    assert_eq!(row["dateOfBirth"], birthday);
    assert_eq!(row["gender"], "FEMALE");
    assert_eq!(row["disabilityStatus"], "yes");
    assert_eq!(row["profileCount"], 2);
    assert_eq!(row["preferredLocations"].as_array().unwrap().len(), 5);
    assert_eq!(row["preferredLocations"][0], format!("Town, East, {area}"));
    filters["minAge"] = Value::Null;
    filters["maxAge"] = Value::Null;
    for (field, value) in [
        ("gender", json!("MALE")),
        ("disabilityStatus", json!("no")),
        ("maxAge", json!(27)),
        ("minAge", json!(29)),
        ("dateOfBirth", json!("1980-01-01")),
    ] {
        let mut negative = filters.clone();
        negative[field] = value;
        assert_eq!(search(&app, &token, negative).await["total"], 0, "{field}");
    }

    let detail = get(&app, &token, &format!("{LIST}/{uid}")).await;
    let profiles = detail["profiles"].as_array().unwrap();
    assert_eq!(profiles.len(), 2);
    let art = profiles
        .iter()
        .find(|p| p["jobType"] == "Designer")
        .unwrap();
    assert_eq!(art["profileName"], "Art");
    assert_eq!(art["preferredLocations"].as_array().unwrap().len(), 5);
    assert_eq!(art["skills"], json!(["Drawing", "Painting"]));
    assert_eq!(art["workMode"], "HYBRID");
    assert_eq!(art["travelRadiusKm"], 12);
    assert_eq!(art["experienceYears"], 4);
    assert_eq!(art["expectedSalary"].as_f64(), Some(40000.0));
    assert_eq!(art["matchingPaused"], true);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn pages_count_only_people_with_current_profiles_and_keep_unknowns_distinct() {
    let (state, app) = fixture().await;
    let (_, token) = reviewer(&state).await;
    let key = format!("Group{}", Uuid::new_v4().simple());
    let known = person(
        &state,
        &format!("{key}_%Alpha"),
        json!({
            "dateOfBirth":"1991-06-15", "gender":"OTHER", "disabilityStatus":"no"
        }),
    )
    .await;
    let unknown = person(
        &state,
        &format!("{key} BetaAlpha"),
        json!({"disabilityStatus":"prefer_not_to_say"}),
    )
    .await;
    let removed = person(&state, &format!("{key} Removed"), json!({})).await;
    let empty = person(&state, &format!("{key} Empty"), json!({})).await;
    sqlx::query(
        r#"INSERT INTO job_preferences ("userId","jobType","isActive") VALUES
           ($1,'Painter',true), ($1,'Writer',false), ($2,'Driver',true), ($3,'Writer',false)"#,
    )
    .bind(known)
    .bind(unknown)
    .bind(removed)
    .execute(&state.db)
    .await
    .unwrap();
    let literal = search(&app, &token, json!({"name":format!("{key}_%Alpha")})).await;
    assert_eq!(literal["total"], 1);
    assert_eq!(literal["items"][0]["id"], json!(known));
    let mut seen = Vec::new();
    for page in 1..=3 {
        let result = search(&app, &token, json!({"name":key,"limit":1,"page":page})).await;
        assert_eq!(result["total"], 2);
        assert_eq!(result["page"], page);
        assert_eq!(result["limit"], 1);
        let rows = result["items"].as_array().unwrap();
        assert_eq!(rows.len(), usize::from(page <= 2));
        if let Some(row) = rows.first() {
            assert_eq!(row["profileCount"], 1);
            seen.push(row["id"].clone());
        }
    }
    assert!(seen.contains(&json!(known)) && seen.contains(&json!(unknown)));
    for mut filters in [
        json!({"gender":"OTHER"}),
        json!({"dateOfBirth":"1991-06-15"}),
        json!({"disabilityStatus":"no"}),
        json!({"minAge":0}),
    ] {
        filters["name"] = json!(key);
        let page = search(&app, &token, filters).await;
        assert_eq!(page["total"], 1);
        assert_eq!(page["items"][0]["id"], json!(known));
    }
    for uid in [removed, empty] {
        assert_eq!(
            api(&app, &token, "GET", &format!("{LIST}/{uid}"), Value::Null)
                .await
                .0,
            404
        );
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn master_hierarchy_and_filter_validation() {
    let (state, app) = fixture().await;
    let (_, token) = reviewer(&state).await;
    let area = region(&state).await;
    let other = region(&state).await;
    let options = get(&app, &token, LOCATIONS).await;
    assert!(options["items"]
        .as_array()
        .unwrap()
        .iter()
        .any(|s| s["id"] == area));
    let districts = format!("{LOCATIONS}?stateId={area}");
    let page = get(&app, &token, &format!("{districts}&page=2&limit=1")).await;
    assert_eq!(page["total"], 2);
    assert_eq!(page["items"][0]["id"], format!("w{area}"));
    let towns = get(
        &app,
        &token,
        &format!("{districts}&districtId=w{area}&q=town"),
    )
    .await;
    assert_eq!(towns["total"], 1);
    assert_eq!(towns["items"][0]["id"], format!("a{area}"));

    let uid = person(&state, &area, json!({})).await;
    sqlx::query(
        r#"INSERT INTO job_preferences ("userId","jobType","locationId","seekerDetails")
           VALUES ($1,'Teacher',$2,jsonb_build_object('locations',jsonb_build_array(
               jsonb_build_object('id',$2::text,'label','West'))))"#,
    )
    .bind(uid)
    .bind(format!("w{area}"))
    .execute(&state.db)
    .await
    .unwrap();
    let mut scope = json!({"stateId":area,"name":area});
    assert_eq!(search(&app, &token, scope.clone()).await["total"], 1);
    scope["districtId"] = json!(format!("w{area}"));
    assert_eq!(search(&app, &token, scope.clone()).await["total"], 1);
    scope["districtId"] = json!(format!("e{area}"));
    assert_eq!(search(&app, &token, scope).await["total"], 0);

    let path = format!("{districts}&districtId=e{other}");
    assert_eq!(api(&app, &token, "GET", &path, Value::Null).await.0, 400);
    for filters in [
        json!({"districtId":format!("w{area}")}),
        json!({"stateId":area,"districtId":format!("e{other}")}),
        json!({"stateId":area,"districtId":format!("w{area}"),"locationId":format!("f{area}")}),
        json!({"minAge":40,"maxAge":20}),
        json!({"minAge":-1}),
        json!({"gender":"INVALID"}),
        json!({"disabilityStatus":"maybe"}),
        json!({"dateOfBirth":"2000-02-30"}),
        json!({"page":0}),
        json!({"limit":101}),
    ] {
        let (status, result) = api(&app, &token, "POST", SEARCH, filters.clone()).await;
        assert_eq!(status, 400, "{filters}: {result}");
    }
}
