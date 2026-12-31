use super::{
    admin_dispatch::{ok, staff},
    api, fixture, json, user, AppState, Router, Uuid, Value,
};

async fn business(state: &AppState) -> (Uuid, String) {
    let (owner, token) = user(state).await;
    let id = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId", name, location, type, status, phone, description, "hiringProfile")
           VALUES ($1,'GreenBuild','Kollam, Kerala','HIRING','VERIFIED','9988776655','Electrical services',
                   '{"employerKind":"DIRECT","logoUrl":"/uploads/test.png","industry":"Construction","phone":"8877665544"}')
           RETURNING id"#,
    )
    .bind(owner)
    .fetch_one(&state.db)
    .await
    .unwrap();
    (id, token)
}

pub(super) async fn profile(state: &AppState, seeker: Uuid, role: &str, skill: &str) -> Uuid {
    sqlx::query_scalar(
        r#"WITH new_role AS (
               INSERT INTO hiring_positions (id, label) VALUES ($1,$2) RETURNING id, label
           )
           INSERT INTO job_preferences ("userId","jobType","positionId",skills,"expectedSalary","experienceYears","preferredLocation","seekerDetails")
           SELECT $3,label,id,$4,18000,3,'Kollam','{"workMode":"ONSITE"}' FROM new_role RETURNING id"#,
    )
    .bind(Uuid::new_v4().to_string())
    .bind(role)
    .bind(seeker)
    .bind(skill)
    .fetch_one(&state.db)
    .await
    .unwrap()
}

pub(super) async fn same_role(state: &AppState, seeker: Uuid, existing: Uuid) -> Uuid {
    sqlx::query_scalar(
        r#"INSERT INTO job_preferences ("userId","jobType","positionId",skills,"expectedSalary","preferredLocation","seekerDetails")
           SELECT $1,"jobType","positionId",skills,"expectedSalary","preferredLocation","seekerDetails"
           FROM job_preferences WHERE id=$2 RETURNING id"#,
    )
    .bind(seeker)
    .bind(existing)
    .fetch_one(&state.db)
    .await
    .unwrap()
}

pub(super) async fn post(state: &AppState, business: Uuid, profile: Uuid, age_hours: i32) -> Uuid {
    // Include the unique business ID in the title to scope searches to this fixture.
    sqlx::query_scalar(
        r#"INSERT INTO job_posts ("businessId","employerId",title,description,"positionId","jobType",
                                  "salaryMin","salaryMax",location,openings,"createdAt")
           SELECT b.id,b."ownerId",p."jobType" || ' ' || b.id::text,'Opening',p."positionId",
                  'Full Time',15000,22000,'Kollam',10,NOW()-make_interval(hours => $3)
           FROM businesses b CROSS JOIN job_preferences p WHERE b.id=$1 AND p.id=$2 RETURNING id"#,
    )
    .bind(business)
    .bind(profile)
    .bind(age_hours)
    .fetch_one(&state.db)
    .await
    .unwrap()
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    let (status, response) = api(app, token, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{path}: {response}");
    response
}

async fn reject_interest(app: &Router, token: &str, job: Uuid, profile: Uuid) {
    let path = format!("/hiring/jobs/{job}/interest");
    let (status, body) = api(app, token, "POST", &path, json!({"profileId":profile})).await;
    assert!((400..500).contains(&status), "{status} {body}");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn candidate_work_preferences_apply_per_profile_to_board_and_invites() {
    let (state, app) = fixture().await;
    let (company, employer) = business(&state).await;
    let (seeker, token) = user(&state).await;
    let role = company.to_string();
    for query in [
        "INSERT INTO hiring_sectors (id,label) VALUES ($1,'Services')",
        "INSERT INTO hiring_positions (id,label) VALUES ($1,'Technician')",
        r#"INSERT INTO hiring_sector_positions ("sectorId","positionId") VALUES ($1,$1)"#,
        "INSERT INTO hiring_languages (id,label) VALUES ($1,'Language')",
        "INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Diploma')",
        r#"INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng)
           VALUES ($1,'PLACE','Kollam','Kerala',9,76)"#,
    ] {
        sqlx::query(query)
            .bind(&role)
            .execute(&state.db)
            .await
            .unwrap();
    }
    let prefs = "/hiring/match/preferences";
    let locations = json!([{"id":role,"label":"Kollam"}]);
    let saved = ok(&app, &token, "POST", prefs, json!({
        "jobType":"Technician", "sectorId":role, "positionId":role, "languageIds":[role],
        "expectedSalary":18000, "employmentType":"FT", "qualificationId":role,
        "seekerDetails":{"profileName":"Technician","workMode":"ONSITE","locations":locations,
            "qualificationMarksBps":7600,"qualificationCourseStatus":"COMPLETED","workSchedules":["DAY","NIGHT"]}
    })).await;
    let profile_id = saved["id"].as_str().unwrap();
    let edit = format!("{prefs}/{profile_id}");
    let jobs = "/hiring/jobs";
    let feed = format!("{jobs}/matched?category={company}&profilesOnly=true");
    let mut ids = Vec::new();
    for modes in [
        json!(["ONSITE"]),
        json!(["HYBRID"]),
        json!(["REMOTE"]),
        json!(["HYBRID", "REMOTE"]),
    ] {
        let posting = ok(&app, &employer, "POST", jobs, json!({
            "businessId":company, "title":format!("Technician {company}"), "description":"Repairs",
            "positionId":role, "workModes":modes, "locationId":role, "location":"Kollam",
            "qualificationRequired":true, "qualificationId":role, "workSchedules":["NIGHT"]
        })).await;
        ids.push(posting["id"].as_str().unwrap().to_owned());
    }
    // A second profile never chose an arrangement. It must never inherit the
    // first role's scalar from the account projection, even for the same city.
    let second = profile(&state, seeker, "Other position", "Repairs").await;
    sqlx::query(r#"UPDATE job_preferences SET "seekerDetails"=NULL WHERE id=$1"#)
        .bind(second)
        .execute(&state.db)
        .await
        .unwrap();
    let other = post(&state, company, second, 1).await;
    let first = get(&app, &token, &feed).await;
    assert_eq!(first["total"], 1, "{first}");
    assert_eq!(first["items"][0]["id"], ids[0]);
    reject_interest(&app, &token, other, second).await;
    let invite = format!("{jobs}/{}/matches/{seeker}/invite", ids[0]);
    ok(&app, &employer, "POST", &invite, json!({})).await;
    let offers = "/hiring/match/offers";
    assert_eq!(get(&app, &token, offers).await[0]["jobId"], ids[0]);

    for (modes, expected) in [
        (json!(["HYBRID"]), vec![1, 3]),
        (json!(["REMOTE"]), vec![2, 3]),
        (json!(["HYBRID", "REMOTE"]), vec![1, 2, 3]),
        (json!(["ONSITE", "HYBRID", "REMOTE"]), vec![0, 1, 2, 3]),
    ] {
        let places = if modes == json!(["REMOTE"]) {
            json!([])
        } else {
            locations.clone()
        };
        let updated = ok(
            &app,
            &token,
            "PATCH",
            &edit,
            json!({
                "seekerDetails":{"profileName":"Technician","locations":places,"workModes":modes}
            }),
        )
        .await;
        let details = &updated["seekerDetails"];
        assert_eq!(details["workModes"], modes);
        assert_eq!(details["workMode"], modes[0]);
        assert_eq!(details["qualificationMarksBps"], 7600);
        assert_eq!(details["workSchedules"], json!(["DAY", "NIGHT"]));
        let results = get(&app, &token, &feed).await;
        assert_eq!(results["total"], expected.len(), "{modes} {results}");
        for i in expected {
            assert!(results["items"]
                .as_array()
                .unwrap()
                .iter()
                .any(|job| job["id"] == ids[i]
                    && job["matchedProfileId"] == profile_id
                    && job["qualificationLabel"] == "Diploma"));
        }
        let response = get(&app, &token, offers).await;
        if modes.as_array().unwrap().contains(&json!("ONSITE")) {
            assert_eq!(response[0]["jobId"], ids[0]);
        } else {
            assert_eq!(response, json!([]));
            assert_eq!(
                api(&app, &employer, "POST", &invite, json!({})).await.0,
                409
            );
        }
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn board_work_modes_edit_rechecks_location_overlap_and_legacy_preferences() {
    let (state, app) = fixture().await;
    let (company, employer) = business(&state).await;
    let (seeker, token) = user(&state).await;
    let preference = profile(&state, seeker, "Field engineer", "Repairs").await;
    let position: String =
        sqlx::query_scalar(r#"SELECT "positionId" FROM job_preferences WHERE id=$1"#)
            .bind(preference)
            .fetch_one(&state.db)
            .await
            .unwrap();
    let near = format!("{seeker}-local");
    let far = format!("{seeker}-far");
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng)
           VALUES ($1,'PLACE','Local','Kerala',10,76), ($2,'PLACE','Far','Kerala',12,76)"#,
    )
    .bind(&near)
    .bind(&far)
    .execute(&state.db)
    .await
    .unwrap();
    let set_modes = |modes: Value| {
        let mut details = json!({"locations":[{"id":near, "label":"Local"}],"travelRadiusKm":5});
        if !modes.is_null() {
            details["workModes"] = modes;
        }
        sqlx::query(r#"UPDATE job_preferences SET "seekerDetails"=$2 WHERE id=$1"#)
            .bind(preference)
            .bind(details)
            .execute(&state.db)
    };
    let jobs = "/hiring/jobs";
    let mut post = json!({"businessId":company, "title":format!("Field engineer {company}"),
        "description":"Field work","positionId":position,"jobType":"Full Time",
        "workModes":["ONSITE","REMOTE"], "location":"Far", "locationId":far,
        "addressText":"Far office","workSchedules":["NIGHT","SHIFT"]});
    for invalid in [
        json!([]),
        json!(["ONSITE", "ONSITE"]),
        json!(["OFFICE"]),
        json!("REMOTE"),
    ] {
        let mut bad = post.clone();
        bad["workModes"] = invalid;
        assert_eq!(api(&app, &employer, "POST", jobs, bad).await.0, 400);
    }
    let saved = ok(&app, &employer, "POST", jobs, post.clone()).await;
    assert_eq!(saved["workModes"], post["workModes"]);
    assert_eq!(saved["workMode"], "ONSITE");
    assert_eq!(saved["locationId"], far);
    assert_eq!(saved["addressText"], "Far office");
    let job = Uuid::parse_str(saved["id"].as_str().unwrap()).unwrap();
    let feed = format!("{jobs}/matched?category={company}&profilesOnly=true");
    let search = format!("{jobs}/{job}/matches");
    let edit = format!("{jobs}/{job}/work-modes");
    // Remote on the posting alone must not waive the seeker's radius.
    for (modes, matches) in [
        (json!(["ONSITE"]), false),
        (json!(["HYBRID"]), false),
        (json!(["HYBRID", "REMOTE"]), true),
        (json!(["REMOTE", "ONSITE"]), true),
        (Value::Null, false),
    ] {
        set_modes(modes.clone()).await.unwrap();
        let result = get(&app, &token, &feed).await;
        assert_eq!(result["total"], usize::from(matches), "{modes} {result}");
        let candidates = get(&app, &employer, &search).await;
        assert_eq!(
            candidates["items"].as_array().unwrap().len(),
            usize::from(matches)
        );
        if matches {
            assert_eq!(result["items"][0]["workModes"], post["workModes"]);
        } else {
            reject_interest(&app, &token, job, preference).await;
        }
    }
    let set_applicable = |enabled| {
        sqlx::query("UPDATE hiring_positions SET is_work_mode_applicable=$1 WHERE id=$2")
            .bind(enabled)
            .bind(&position)
            .execute(&state.db)
    };
    set_modes(json!(["REMOTE"])).await.unwrap();
    set_applicable(false).await.unwrap();
    // Stale remote selections cannot override physical distance.
    assert_eq!(get(&app, &token, &feed).await["total"], 0);
    assert_eq!(get(&app, &employer, &search).await["items"], json!([]));
    reject_interest(&app, &token, job, preference).await;
    set_applicable(true).await.unwrap();
    let remote = json!({"workModes":["REMOTE"]});
    assert_eq!(
        api(&app, &token, "PATCH", &edit, remote.clone()).await.0,
        404
    );
    for invalid in [
        json!({}),
        json!({"workModes":[]}),
        json!({"workModes":["INVALID"]}),
    ] {
        assert_eq!(api(&app, &employer, "PATCH", &edit, invalid).await.0, 400);
    }
    let changed = ok(&app, &employer, "PATCH", &edit, remote).await;
    assert_eq!(changed["workMode"], "REMOTE");
    assert_eq!(changed["location"], "Remote");
    assert!(changed["locationId"].is_null());
    assert!(changed["addressText"].is_null());
    assert_eq!(changed["createdAt"], saved["createdAt"]);
    assert_eq!(changed["workSchedules"], post["workSchedules"]);
    let mut physical = json!({"workModes":["ONSITE","HYBRID"]});
    assert_eq!(
        api(&app, &employer, "PATCH", &edit, physical.clone())
            .await
            .0,
        400
    );
    physical["locationId"] = json!(near);
    physical["location"] = json!("Local");
    let changed = ok(&app, &employer, "PATCH", &edit, physical.clone()).await;
    assert_eq!(changed["locationId"], near);
    set_modes(json!(["HYBRID", "REMOTE"])).await.unwrap();
    assert_eq!(get(&app, &token, &feed).await["total"], 1);
    // Legacy postings with no array still require their original scalar.
    sqlx::query(r#"UPDATE job_posts SET "workModes"=NULL WHERE id=$1"#)
        .bind(job)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(get(&app, &token, &feed).await["total"], 0);
    set_applicable(false).await.unwrap();
    for modes in [json!(["HYBRID", "REMOTE"]), Value::Null] {
        set_modes(modes).await.unwrap();
        let result = get(&app, &token, &feed).await;
        assert_eq!(result["total"], 1);
        assert_eq!(result["items"][0]["isWorkModeApplicable"], false);
        assert_eq!(result["items"][0]["workModes"], json!([]));
        assert!(result["items"][0]["workMode"].is_null());
        assert_eq!(
            get(&app, &employer, &search).await["items"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
    }
    set_applicable(true).await.unwrap();
    assert_eq!(get(&app, &token, &feed).await["total"], 0);
    set_modes(json!(["ONSITE"])).await.unwrap();
    let legacy = get(&app, &token, &feed).await;
    assert_eq!(legacy["items"][0]["workModes"], json!(["ONSITE"]));
    ok(
        &app,
        &employer,
        "PATCH",
        &format!("{jobs}/{job}"),
        Value::Null,
    )
    .await;
    assert_eq!(api(&app, &employer, "PATCH", &edit, physical).await.0, 404);
    post["locationId"] = Value::Null;
    post["location"] = json!("Remote");
    assert_eq!(api(&app, &employer, "POST", jobs, post).await.0, 400);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn driving_preferences_filter_jobs_and_interest_only_when_configured() {
    let (state, app) = fixture().await;
    let (company, employer) = business(&state).await;
    let (seeker, token) = user(&state).await;
    let profile = profile(&state, seeker, "Field technician", "Repairs").await;
    let position: String = sqlx::query_scalar(
        r#"UPDATE job_preferences SET "drivingPreferences"=ARRAY['local'] WHERE id=$1 RETURNING "positionId""#,
    )
    .bind(profile)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let toggle = |enabled| {
        sqlx::query(r#"UPDATE hiring_positions SET "drivingPreferencesEnabled"=$1 WHERE id=$2"#)
            .bind(enabled)
            .bind(&position)
            .execute(&state.db)
    };
    toggle(true).await.unwrap();
    let mut role = json!({"businessId":company, "title":format!("Field technician {company}"),
        "description":"On-site repairs", "jobType":"Full Time", "positionId":position,
        "location":"Kollam", "salaryMin":15000, "salaryMax":22000, "openings":1});
    let jobs = "/hiring/jobs";
    assert_eq!(
        api(&app, &employer, "POST", jobs, role.clone()).await.0,
        400
    );
    role["drivingPreferences"] = json!(["long_distance"]);
    let published = ok(&app, &employer, "POST", jobs, role.clone()).await;
    let job = Uuid::parse_str(published["id"].as_str().unwrap()).unwrap();
    let detail = get(&app, &employer, &format!("{jobs}/{job}")).await;
    assert_eq!(detail["drivingPreferences"], json!(["long_distance"]));
    let matched = format!("{jobs}/matched?category={company}");
    assert_eq!(get(&app, &token, &matched).await["total"], 0);
    reject_interest(&app, &token, job, profile).await;
    role["drivingPreferences"] = json!(["local", "long_distance"]);
    ok(&app, &employer, "POST", jobs, role).await;
    assert_eq!(get(&app, &token, &matched).await["total"], 1);
    toggle(false).await.unwrap();
    assert_eq!(get(&app, &token, &matched).await["total"], 2);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn direct_employer_registration_and_publication_require_approval_and_ownership() {
    let (state, app) = fixture().await;
    let (_, owner) = user(&state).await;
    let (_, other) = business(&state).await;
    let admin = staff(&state, "businesses").await;
    let mut registration = json!({"type":"HIRING","name":"GreenBuild","address":"Kollam"});
    let path = "/businesses";
    let post = |body| api(&app, &owner, "POST", path, body);
    assert_eq!(post(registration.clone()).await.0, 400);
    registration["hiringProfile"] = json!({
        "industries":["Construction"], "roleInBusiness":"Owner", "authorised":true
    });
    assert_eq!(post(registration.clone()).await.0, 400);
    for kind in [
        json!("STAFFING"),
        json!("UNKNOWN"),
        json!(true),
        Value::Null,
    ] {
        registration["hiringProfile"]["employerKind"] = kind;
        let (status, body) = post(registration.clone()).await;
        assert_eq!(status, 400, "{body}");
    }
    registration["hiringProfile"]["employerKind"] = json!("DIRECT");
    let company = ok(&app, &owner, "POST", path, registration.clone()).await;
    let id = company["id"].as_str().unwrap();
    assert_eq!(company["status"], "PENDING");
    assert_eq!(company["hiringProfile"]["employerKind"], "DIRECT");
    registration["hiringProfile"]["employerKind"] = json!("STAFFING");
    let (status, body) = api(&app, &owner, "PATCH", &format!("{path}/{id}"), registration).await;
    assert_eq!(status, 400, "{body}");
    let jobs = "/hiring/jobs";
    let mut role = json!({
        "businessId":id, "businessName":"Third party", "title":"Electrician",
        "description":"Install lighting", "jobType":"Full Time","workMode":"ONSITE",
        "location":"Kollam", "salaryMin":18000, "salaryMax":22000, "openings":4
    });
    assert_eq!(get(&app, &owner, "/hiring/businesses").await, json!([]));
    assert_eq!(api(&app, &owner, "POST", jobs, role.clone()).await.0, 400);
    ok(
        &app,
        &admin,
        "PATCH",
        &format!("{path}/admin/{id}/status"),
        json!({"status":"VERIFIED"}),
    )
    .await;
    let eligible = get(&app, &owner, "/hiring/businesses").await;
    assert_eq!(eligible[0]["id"], id);
    assert_eq!(
        eligible[0]["hiringProfile"],
        json!({"employerKind":"DIRECT"})
    );
    assert_eq!(api(&app, &other, "POST", jobs, role.clone()).await.0, 400);
    let public = get(&app, &other, &format!("{path}/{id}")).await;
    assert!(public.get("phone").is_none());
    assert!(public.get("hiringProfile").is_none());
    role["qualificationRequired"] = json!(true);
    assert_eq!(api(&app, &owner, "POST", jobs, role.clone()).await.0, 400);
    let diploma = Uuid::new_v4().to_string();
    role["qualificationId"] = json!(diploma);
    assert_eq!(api(&app, &owner, "POST", jobs, role.clone()).await.0, 400);
    sqlx::query("INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Diploma')")
        .bind(&diploma)
        .execute(&state.db)
        .await
        .unwrap();
    let published = ok(&app, &owner, "POST", jobs, role).await;
    let job = get(
        &app,
        &other,
        &format!("{jobs}/{}", published["id"].as_str().unwrap()),
    )
    .await;
    assert_eq!(job["businessName"], "GreenBuild");
    assert_eq!(job["businessVerified"], true);
    assert_eq!(job["qualificationLabel"], "Diploma");
    assert_eq!(job["qualificationRequired"], true);
    assert_eq!(job["title"], "Electrician");
    assert_eq!(job["location"], "Kollam");
    assert_eq!(job["salaryMin"].as_f64(), Some(18000.0));
    assert_eq!(job["salaryMax"].as_f64(), Some(22000.0));
    assert_eq!(job["openings"], 4);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn legacy_agency_jobs_are_inaccessible_even_to_stale_clients() {
    let (state, app) = fixture().await;
    let (seeker, token) = user(&state).await;
    let (company, employer) = business(&state).await;
    let id = profile(&state, seeker, "Electrician", "Wiring").await;
    let job = post(&state, company, id, 1).await;
    let detail = format!("/hiring/jobs/{job}");
    let matched = format!("/hiring/jobs/matched?category={company}");
    assert_eq!(get(&app, &token, &matched).await["total"], 1);
    // Leave the legacy job published. Only its business eligibility has changed.
    for profile in [json!({"employerKind":"STAFFING"}), json!({})] {
        sqlx::query(r#"UPDATE businesses SET "hiringProfile"=$2 WHERE id=$1"#)
            .bind(company)
            .bind(profile)
            .execute(&state.db)
            .await
            .unwrap();
        assert_eq!(get(&app, &employer, "/hiring/businesses").await, json!([]));
        let board = get(&app, &token, "/hiring/jobs").await;
        assert!(board
            .as_array()
            .unwrap()
            .iter()
            .all(|row| row["id"] != json!(job)));
        let replacement = json!({"hiringProfile":{"employerKind":"DIRECT",
            "industries":["Construction"],"roleInBusiness":"Owner","authorised":true}});
        let path = format!("/businesses/{company}");
        assert_eq!(
            api(&app, &employer, "PATCH", &path, replacement).await.0,
            400
        );
        let listing = json!({"businessId":company, "employerKind":"DIRECT",
            "title":"Electrician", "description":"Test listing","workMode":"REMOTE"});
        assert_eq!(
            api(&app, &employer, "POST", "/hiring/jobs", listing)
                .await
                .0,
            400
        );
        assert_eq!(get(&app, &token, &matched).await["total"], 0);
        assert_eq!(api(&app, &token, "GET", &detail, Value::Null).await.0, 404);
        reject_interest(&app, &token, job, id).await;
        for action in ["applications", "matches"] {
            let path = format!("{detail}/{action}");
            let (code, body) = api(&app, &employer, "GET", &path, Value::Null).await;
            assert!(matches!(code, 403 | 404), "{code}: {body}");
        }
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn feed_filters_and_counts_enabled_profiles_before_paging_and_expires_at_24_hours() {
    let (state, app) = fixture().await;
    let (seeker, token) = user(&state).await;
    let (company, _) = business(&state).await;
    let electrician = profile(&state, seeker, "Electrician", "Wiring").await;
    let painter = profile(&state, seeker, "Exterior Painter", "Painting").await;
    let current = post(&state, company, electrician, 23).await;
    let expired = post(&state, company, electrician, 24).await;
    let other = post(&state, company, painter, 1).await;
    sqlx::query(r#"UPDATE job_posts SET "experienceMin"=2.5 WHERE id=$1"#)
        .bind(current)
        .execute(&state.db)
        .await
        .unwrap();
    let path = format!("/hiring/jobs/matched?profilesOnly=true&category={company}");

    let (_, newcomer) = user(&state).await;
    let empty = get(&app, &newcomer, &path).await;
    assert_eq!(empty["profiles"], json!([]));
    assert_eq!(empty["items"], json!([]));

    let saved_path = format!("{path}&savedOnly=true");
    assert_eq!(get(&app, &token, &saved_path).await["total"], 0);
    let (status, body) = api(
        &app,
        &token,
        "POST",
        "/talent/saved-jobs/toggle",
        json!({"jobId":current}),
    )
    .await;
    assert!((200..300).contains(&status), "{status} {body}");
    let saved = get(&app, &token, &saved_path).await;
    assert_eq!(saved["allTotal"], 1);
    assert_eq!(saved["items"][0]["id"], json!(current));
    assert_eq!(saved["items"][0]["isSaved"], true);

    let all = get(&app, &token, &format!("{path}&limit=1")).await;
    assert_eq!(all["total"], 2, "{all}");
    assert_eq!(all["items"].as_array().unwrap().len(), 1);
    let profiles = all["profiles"].as_array().unwrap();
    assert_eq!(profiles.len(), 2);
    for (id, role) in [(electrician, "Electrician"), (painter, "Exterior Painter")] {
        let entry = profiles.iter().find(|p| p["id"] == json!(id)).unwrap();
        assert_eq!(entry["name"], role);
        assert_eq!(entry["count"], 1);
        assert_eq!(entry["active"], true);
    }
    let one = get(&app, &token, &format!("{path}&profileId={electrician}")).await;
    assert_eq!(one["total"], 1, "{one}");
    assert_eq!(one["allTotal"], 2);
    let card = &one["items"][0];
    assert_eq!(card["id"], json!(current));
    assert_eq!(card["matchedProfileId"], json!(electrician));
    assert_eq!(card["matchedProfileName"], "Electrician");
    assert_eq!(card["matchedPosition"], "Electrician");
    assert_eq!(card["openings"], 10);
    let detail = get(&app, &token, &format!("/hiring/jobs/{current}")).await;
    for view in [card, &detail] {
        assert_eq!(view["experienceMin"], 2.5);
        assert_eq!(view["businessVerified"], true);
        assert_eq!(view["typeLabel"], "Type");
        assert_eq!(view["specializationLabels"], json!([]));
        assert_eq!(view["location"], "Kollam");
        assert!(view["joiningDate"].is_null());
    }
    assert!(get(&app, &token, &format!("/hiring/jobs/{other}")).await["experienceMin"].is_null());
    let time =
        |key: &str| chrono::DateTime::parse_from_rfc3339(card[key].as_str().unwrap()).unwrap();
    assert_eq!(
        time("expiresAt") - time("createdAt"),
        chrono::Duration::hours(24)
    );
    assert!(!one.to_string().contains("9988776655"));
    reject_interest(&app, &token, expired, electrician).await;

    sqlx::query(r#"UPDATE job_preferences SET "matchingPaused"=true WHERE id=$1"#)
        .bind(electrician)
        .execute(&state.db)
        .await
        .unwrap();
    let remaining = get(&app, &token, &path).await;
    assert_eq!(remaining["total"], 1);
    assert_eq!(remaining["items"][0]["id"], json!(other));
    let paused = remaining["profiles"]
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["id"] == json!(electrician))
        .unwrap();
    assert_eq!(paused["active"], false);
    assert_eq!(paused["count"], 0);
    reject_interest(&app, &token, current, electrician).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn optional_feedback_dismisses_only_for_the_signed_in_candidate() {
    let (state, app) = fixture().await;
    let (seeker, token) = user(&state).await;
    let (other, other_token) = user(&state).await;
    let (company, _) = business(&state).await;
    let id = profile(&state, seeker, "Electrician", "Wiring").await;
    same_role(&state, other, id).await;
    let reasons = [
        "UNCLEAR",
        "INCORRECT",
        "DUPLICATE",
        "SUSPICIOUS",
        "FOUND_WORK",
        "OTHER",
    ];
    for reason in std::iter::once(None).chain(reasons.map(Some)) {
        let job = post(&state, company, id, 1).await;
        let path = format!("/hiring/jobs/{job}/not-interested");
        let payload = reason.map_or_else(|| json!({}), |r| json!({"reason":r}));
        let (status, body) = api(&app, &token, "POST", &path, payload).await;
        assert_eq!(status, 200, "{body}");
        // Keep each dismissal test independent, including the final feed check.
        super::offer_restriction::window(&state, seeker, company, "REJECTED").await;
        super::offer_restriction::expire(&state, company).await;
        if let Some(reason) = reason {
            let recorded: String = sqlx::query_scalar(
                r#"SELECT reason FROM matching_feedback WHERE "userId"=$1 AND "jobPostId"=$2"#,
            )
            .bind(seeker)
            .bind(job)
            .fetch_one(&state.db)
            .await
            .unwrap();
            assert_eq!(recorded, reason);
        }
    }
    let path = format!("/hiring/jobs/matched?category={company}");
    assert_eq!(get(&app, &token, &path).await["total"], 0);
    assert_eq!(
        get(&app, &other_token, &path).await["total"],
        reasons.len() + 1
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn board_invitation_tracks_one_application_alongside_older_live_interest() {
    let (state, app) = fixture().await;
    let (seeker, token) = user(&state).await;
    let (company, employer) = business(&state).await;
    let preference = profile(&state, seeker, "Electrician", "Wiring").await;
    let job = post(&state, company, preference, 1).await;
    let applications = "/hiring/my-applications";
    let invite = format!("/hiring/jobs/{job}/matches/{seeker}/invite");
    ok(&app, &employer, "POST", &invite, json!({})).await;
    assert_eq!(get(&app, &token, applications).await, json!([]));
    assert!(get(&app, &token, "/hiring/match/offers").await[0]["jobChatId"].is_null());
    let path = format!("/hiring/jobs/{job}/interest");
    let body = json!({"profileId":preference});
    let applied = ok(&app, &token, "POST", &path, body.clone()).await;
    let id = applied["id"].as_str().unwrap();
    let update = format!("/hiring/applications/{id}/status");
    let pending = get(&app, &token, applications).await;
    assert_eq!(pending[0]["candidateStatus"], "UNDER_REVIEW");
    assert_eq!(pending[0]["canChat"], true);
    assert_eq!(pending[0]["jobChatId"], id);
    assert_eq!(applied["jobChatId"], id);
    let thread = format!("/messages/jobs/{id}");
    let chat = get(&app, &token, &thread).await;
    assert_eq!(chat["employerName"], "GreenBuild");
    assert_eq!(chat["verifiedEmployer"], true);
    assert_eq!(chat["candidateId"], json!(seeker));
    assert_eq!(chat["messages"], json!([]));
    let exact_window: bool = sqlx::query_scalar(
        r#"SELECT c.accepted_at=a."createdAt" AND c.delete_at-c.accepted_at=INTERVAL '2160 hours'
           FROM job_chats c JOIN job_applications a ON c.id=a.id
           WHERE c.id=$1 AND c.source='APPLICATION'"#,
    )
    .bind(Uuid::parse_str(id).unwrap())
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(exact_window);
    assert_eq!(pending[0]["contactShared"], false);
    for _ in 0..2 {
        ok(
            &app,
            &employer,
            "PATCH",
            &update,
            json!({"status":"INTERVIEW"}),
        )
        .await;
    }
    sqlx::query(
        r#"DELETE FROM outbox_events WHERE "aggregateId"=$1
           AND payload->'data'->>'type'='board_application'"#,
    )
    .bind(job)
    .execute(&state.db)
    .await
    .unwrap();
    let employer_alerts = get(&app, &employer, "/notifications/inbox").await;
    let received = employer_alerts
        .as_array()
        .unwrap()
        .iter()
        .find(|n| n["type"] == "board_application")
        .unwrap();
    assert_eq!(received["audience"], "employer");
    assert!(received.get("applicationId").is_none());
    let alerts = get(&app, &token, "/notifications/inbox").await;
    assert_eq!(
        alerts
            .as_array()
            .unwrap()
            .iter()
            .filter(|n| n["audience"] == "candidate" && n["applicationId"] == id)
            .count(),
        1
    );
    let retry = ok(&app, &token, "POST", &path, body).await;
    assert_eq!(retry["id"], id);
    assert_eq!(retry["jobChatId"], id);
    let employer_chat = get(&app, &employer, &thread).await;
    assert_eq!(employer_chat["acceptedAt"], chat["acceptedAt"]);
    assert_eq!(employer_chat["deleteAt"], chat["deleteAt"]);
    let mine = get(&app, &token, applications).await;
    let invites = get(&app, &token, "/hiring/match/offers").await;
    assert_eq!(mine.as_array().unwrap().len(), 1);
    assert_eq!(invites.as_array().unwrap().len(), 1);
    assert_eq!(mine[0]["id"], id);
    assert_eq!(mine[0]["status"], "INTERVIEW");
    super::offer_restriction::window(&state, seeker, company, "SHORTLISTED").await;
    assert_eq!(mine[0]["candidateStatus"], "SHORTLISTED");
    assert_eq!(mine[0]["canChat"], true);
    assert_eq!(invites[0]["applicationId"], id);
    assert_eq!(invites[0]["jobChatId"], id);
    assert_eq!(invites[0]["applicationStatus"], mine[0]["status"]);
    assert_eq!(invites[0]["response"], "INTERESTED");
    assert_eq!(invites[0]["open"], false);

    // A prior response remains in history after the listing closes. Pagination
    // and expiry use submission dates across both sources, not last updates.
    let old: Uuid = sqlx::query_scalar(
        r#"WITH req AS (
               INSERT INTO hiring_requests ("businessId","employerId","jobType","createdAt","deadlineAt")
               SELECT id,"ownerId",'Electrician',NOW()-INTERVAL '6 days',NOW()-INTERVAL '5 days'
               FROM businesses WHERE id=$1 RETURNING id
           )
           INSERT INTO hiring_interests ("requestId","candidateId","preferenceId",response,"respondedAt")
           SELECT id,$2,$3,'INTERESTED',NOW()-INTERVAL '5 days' FROM req RETURNING id"#,
    )
    .bind(company)
    .bind(seeker)
    .bind(preference)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let first = get(&app, &token, &format!("{applications}?limit=1")).await;
    let next = get(&app, &token, &format!("{applications}?limit=1&page=2")).await;
    assert_eq!(first, mine);
    assert_eq!(next.as_array().unwrap().len(), 1);
    assert_eq!(next[0]["id"], json!(old));
    assert_eq!(next[0]["jobChatId"], json!(old));
    assert_ne!(next[0]["jobChatId"], mine[0]["jobChatId"]);
    sqlx::query(
        r#"UPDATE hiring_interests SET "respondedAt"=NOW()-INTERVAL '3 months 2 days' WHERE id=$1"#,
    )
    .bind(old)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(get(&app, &token, applications).await, mine);
    ok(
        &app,
        &employer,
        "PATCH",
        &update,
        json!({"status":"SELECTED"}),
    )
    .await;
    let selected = get(&app, &token, applications).await;
    super::offer_restriction::window(&state, seeker, company, "SELECTED").await;
    assert_eq!(selected[0]["candidateStatus"], "SHORTLISTED");
    assert_eq!(get(&app, &token, "/notifications/inbox").await, alerts);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn interest_shares_only_the_matching_profile_and_requires_job_specific_contact_consent() {
    let (state, app) = fixture().await;
    let (seeker, token) = user(&state).await;
    let (stranger, outsider) = user(&state).await;
    let (company, employer) = business(&state).await;
    let id = profile(&state, seeker, "Electrician", "Wiring").await;
    let painter = profile(&state, seeker, "Exterior Painter", "Painting").await;
    let foreign = same_role(&state, stranger, id).await;
    let private = post(&state, company, id, 2).await;
    let shared = post(&state, company, id, 1).await;
    for invalid in [painter, foreign] {
        reject_interest(&app, &token, private, invalid).await;
    }
    for (job, payload) in [
        (private, json!({"profileId":id})),
        (shared, json!({"profileId":id,"shareContact":true})),
    ] {
        if job == shared {
            super::offer_restriction::expire(&state, company).await;
        }
        let path = format!("/hiring/jobs/{job}/interest");
        let (status, body) = api(&app, &token, "POST", &path, payload).await;
        assert!((200..300).contains(&status), "{status} {body}");
    }
    let phone = format!("test-{}", seeker.simple());
    for job in [private, shared] {
        let path = format!("/hiring/jobs/{job}/applications");
        assert!(matches!(
            api(&app, &outsider, "GET", &path, Value::Null).await.0,
            403 | 404
        ));
        let rows = get(&app, &employer, &path).await;
        assert_eq!(rows.as_array().unwrap().len(), 1);
        let entry = &rows[0];
        assert_eq!(entry["jobChatId"], entry["id"]);
        assert_eq!(entry["canChat"], true);
        assert_eq!(entry["sharedProfile"]["id"], json!(id));
        assert_eq!(entry["sharedProfile"]["name"], "Electrician");
        assert_eq!(entry["sharedProfile"]["position"], "Electrician");
        assert_eq!(entry["sharedProfile"]["skills"], json!(["Wiring"]));
        assert_eq!(entry["contactShared"], job == shared);
        if job == shared {
            assert_eq!(entry["applicant"]["phoneNumber"], phone);
        } else {
            assert!(entry["applicant"]["phoneNumber"].is_null());
            assert!(!rows.to_string().contains(&phone));
        }
    }
    let mine = get(&app, &token, "/hiring/my-applications").await;
    assert_eq!(mine.as_array().unwrap().len(), 2);
    assert!(!mine.to_string().contains("9988776655"));
    assert!(!mine.to_string().contains("8877665544"));
    let shared_at: chrono::DateTime<chrono::Utc> = mine[0]["contactSharedAt"]
        .as_str()
        .unwrap()
        .parse()
        .unwrap();
    assert_eq!(json!(shared_at), mine[0]["createdAt"]);
    assert_eq!(mine[1]["jobPostId"], json!(private));
    assert!(mine[1]["contactSharedAt"].is_null());
    let job = &mine[0]["jobPost"];
    assert_eq!(job["id"], json!(shared));
    assert_eq!(job["businessName"], "GreenBuild");
    assert_eq!(job["businessLocation"], "Kollam, Kerala");
    assert_eq!(job["businessDescription"], "Electrical services");
    assert_eq!(job["businessLogoUrl"], "/uploads/test.png");
    assert_eq!(job["businessCategory"], "Construction");
    assert_eq!(job["openings"], 10);
    assert_eq!(job["matchedPosition"], "Electrician");
    let path = format!("/hiring/jobs/matched?category={company}");
    assert_eq!(get(&app, &token, &path).await["total"], 0);

    // Seed historical submissions with their real acceptance times. Updating
    // createdAt on a live application cannot move its separate chat deadline.
    let (historical, _) = user(&state).await;
    sqlx::query(
        r#"INSERT INTO job_applications ("jobPostId","applicantId","sharedWith","createdAt","updatedAt")
           SELECT id,$1,"employerId",NOW()-INTERVAL '3 months'
              + CASE WHEN id=$2 THEN INTERVAL '-3 days' ELSE INTERVAL '3 days' END,NOW()
           FROM job_posts WHERE id IN ($2,$3)"#,
    )
    .bind(historical)
    .bind(private)
    .bind(shared)
    .execute(&state.db)
    .await
    .unwrap();
    crate::hiring::cleanup_applications(&state).await.unwrap();
    let retained: Vec<Uuid> =
        sqlx::query_scalar(r#"SELECT "jobPostId" FROM job_applications WHERE "applicantId"=$1"#)
            .bind(historical)
            .fetch_all(&state.db)
            .await
            .unwrap();
    assert_eq!(retained, vec![shared]);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn consent_and_profile_belong_to_one_submission_and_one_employer() {
    let (state, app) = fixture().await;
    let (seeker, token) = user(&state).await;
    let (company, employer) = business(&state).await;
    let id = profile(&state, seeker, "Electrician", "Wiring").await;
    let job = post(&state, company, id, 1).await;
    let interest = format!("/hiring/jobs/{job}/interest");
    let applications = format!("/hiring/jobs/{job}/applications");
    let phone = format!("test-{}", seeker.simple());
    let submit = |share: bool| {
        api(
            &app,
            &token,
            "POST",
            &interest,
            json!({"profileId":id,"shareContact":share}),
        )
    };

    // Only a fresh submission after withdrawal may change consent or the shared snapshot.
    let mut previous_chat: Option<String> = None;
    for (share, original, edited) in [(false, "Wiring", "Lighting"), (true, "Lighting", "Meter")] {
        let (status, submitted) = submit(share).await;
        assert_eq!(status, 200, "{submitted}");
        let application = submitted["id"].as_str().unwrap();
        let chat = format!("/messages/jobs/{application}");
        if let Some(old) = previous_chat.as_deref() {
            assert_ne!(old, chat);
            assert_eq!(api(&app, &token, "GET", old, Value::Null).await.0, 404);
        }
        assert_eq!(get(&app, &token, &chat).await["canSend"], true);
        sqlx::query("UPDATE job_preferences SET skills=$2 WHERE id=$1")
            .bind(id)
            .bind(edited)
            .execute(&state.db)
            .await
            .unwrap();
        let (status, retry) = submit(!share).await;
        assert_eq!(status, 200, "{retry}");
        assert_eq!(retry["id"], application);
        let rows = get(&app, &employer, &applications).await;
        assert_eq!(rows.as_array().unwrap().len(), 1);
        assert_eq!(rows[0]["sharedProfile"]["skills"], json!([original]));
        assert_eq!(rows[0]["contactShared"], share);
        assert_eq!(
            rows[0]["applicant"]["phoneNumber"].as_str(),
            share.then_some(phone.as_str())
        );

        let withdraw = format!("/hiring/applications/{application}/withdraw");
        let (status, body) = api(&app, &token, "POST", &withdraw, json!({})).await;
        assert_eq!(status, 200, "{body}");
        assert_eq!(
            get(&app, &token, "/hiring/my-applications").await,
            json!([])
        );
        let rows = get(&app, &employer, &applications).await;
        assert_eq!(rows[0]["status"], "WITHDRAWN");
        assert!(rows[0]["jobChatId"].is_null());
        assert_eq!(api(&app, &employer, "GET", &chat, Value::Null).await.0, 404);
        previous_chat = Some(chat);
        super::offer_restriction::expire(&state, company).await;
        assert_eq!(rows[0]["contactShared"], false);
        assert!(rows[0]["sharedProfile"].is_null());
        assert!(!rows.to_string().contains(&phone));
    }

    let (status, body) = submit(true).await;
    assert_eq!(status, 200, "{body}");
    let rows = get(&app, &employer, &applications).await;
    assert_eq!(rows[0]["sharedProfile"]["skills"], json!(["Meter"]));
    assert_eq!(rows[0]["applicant"]["phoneNumber"], phone);
    let (next_id, next) = user(&state).await;
    sqlx::query(
        r#"WITH transferred AS (
               UPDATE businesses SET "ownerId"=$2 WHERE id=$1 RETURNING id,"ownerId"
           )
           UPDATE job_posts j SET "employerId"=t."ownerId"
           FROM transferred t WHERE j."businessId"=t.id"#,
    )
    .bind(company)
    .bind(next_id)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(get(&app, &next, &applications).await, json!([]));
    let thread = format!("/messages/jobs/{}", rows[0]["id"].as_str().unwrap());
    for actor in [&token, &employer, &next] {
        assert_eq!(api(&app, actor, "GET", &thread, Value::Null).await.0, 404);
    }
    // Never infer the recipient of an old application from the current owner.
    sqlx::query(r#"UPDATE job_applications SET "sharedWith"=NULL WHERE "jobPostId"=$1"#)
        .bind(job)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(get(&app, &next, &applications).await, json!([]));
    assert_eq!(
        api(&app, &employer, "GET", &applications, Value::Null)
            .await
            .0,
        404
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn postings_validate_openings_and_retention_clamps_at_month_end() {
    let (state, app) = fixture().await;
    let (company, employer) = business(&state).await;
    for openings in [json!(0), json!(-1), json!(3.5), json!(10)] {
        let (code, data) = api(
            &app, &employer, "POST", "/hiring/jobs",
            json!({"businessId":company,"title":"Electrician","description":"Test listing",
                   "jobType":"Full Time","workMode":"REMOTE","requiredSkills":["Wiring"],"openings":openings}),
        ).await;
        if openings == 10 {
            assert_eq!(code, 200, "{data}");
            assert_eq!(data["openings"], 10);
        } else {
            assert_eq!(code, 400, "{data}");
        }
    }
    let expiry: bool = sqlx::query_scalar(
        r#"SELECT job_application_expiry('2025-11-30 12:30:00Z') = '2026-02-28 12:30:00Z'::timestamptz
              AND job_application_expiry('2023-11-30 11:15:00Z') = '2024-02-29 11:15:00Z'::timestamptz"#,
    ).fetch_one(&state.db).await.unwrap();
    assert!(expiry);
}
