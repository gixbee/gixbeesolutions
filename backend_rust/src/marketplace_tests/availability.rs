use super::{api, fixture, json, user, AppState, Router, Uuid, Value};
use crate::matching::{saved_offers, send_batch_for_tests};

const PROFILES: &str = "/hiring/match/preferences";

async fn create_legacy_profile(state: &AppState, app: &Router, token: &str, role: &str) -> Uuid {
    let position = Uuid::new_v4().to_string();
    sqlx::query("INSERT INTO hiring_positions (id,label) VALUES ($1,$2)")
        .bind(&position)
        .bind(role)
        .execute(&state.db)
        .await
        .unwrap();
    let (status, profile) = api(
        app,
        token,
        "POST",
        PROFILES,
        json!({"jobType":role, "positionId":position, "expectedSalary":18000, "preferredLocation":"Kochi"}),
    )
    .await;
    assert_eq!(status, 200, "{profile}");
    let id = Uuid::parse_str(profile["id"].as_str().unwrap()).unwrap();
    // These older profiles keep their work arrangement on the talent account.
    sqlx::query(
        r#"INSERT INTO talent_profiles ("userId","preferredWorkMode")
           SELECT "userId",'ONSITE' FROM job_preferences WHERE id=$1
           ON CONFLICT ("userId") DO UPDATE SET "preferredWorkMode"='ONSITE'"#,
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    id
}

async fn profile_draft(state: &AppState, role: &str) -> Value {
    let id = Uuid::new_v4().to_string();
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label) VALUES ($1,'Services') RETURNING id),
                p AS (INSERT INTO hiring_positions (id,label) VALUES ($1,$2) RETURNING id),
                l AS (INSERT INTO hiring_languages (id,label) VALUES ($1,'English')),
                c AS (INSERT INTO hiring_locations (id,kind,name,"stateName") VALUES ($1,'PLACE','Kochi','Kerala'))
           INSERT INTO hiring_sector_positions ("sectorId","positionId") SELECT s.id,p.id FROM s,p"#,
    )
    .bind(&id)
    .bind(role)
    .execute(&state.db)
    .await
    .unwrap();
    json!({"jobType":role,"sectorId":id,"positionId":id,"employmentType":"FT",
        "languageIds":[id],"expectedSalary":18000,
        "seekerDetails":{"profileName":role,"locations":[{"id":id,"label":"Kochi"}],
            "workModes":["ONSITE"]}})
}

pub(super) async fn create_profile(
    state: &AppState,
    app: &Router,
    token: &str,
    role: &str,
) -> Uuid {
    let draft = profile_draft(state, role).await;
    let profile = super::admin_dispatch::ok(app, token, "POST", PROFILES, draft).await;
    Uuid::parse_str(profile["id"].as_str().unwrap()).unwrap()
}

async fn pause(app: &Router, token: &str, id: Uuid, paused: bool) {
    let (status, profile) = api(
        app,
        token,
        "PATCH",
        &format!("{PROFILES}/{id}"),
        json!({"matchingPaused":paused}),
    )
    .await;
    assert_eq!(status, 200, "{profile}");
    assert_eq!(profile["matchingPaused"], paused);
    assert_eq!(profile["isActive"], true);
}

// Use a fresh request for each check. A previously alerted candidate is already
// excluded from later batches even if the profile is still available.
pub(super) async fn opening(
    state: &AppState,
    company: Uuid,
    seeker: Uuid,
    profile: Uuid,
    expect_match: bool,
) -> Uuid {
    // A later batch keeps the shared scheduler from processing this fixture
    // while another parallel test polls the database.
    let request: Uuid = sqlx::query_scalar(
        r#"INSERT INTO hiring_requests
           ("businessId","employerId","jobType","positionId","salaryMin","salaryMax","deadlineAt","batchesSent")
           SELECT b.id,b."ownerId",p."jobType",p."positionId",15000,22000,NOW()+INTERVAL '24 hours',1
           FROM job_preferences p CROSS JOIN businesses b WHERE b.id=$1 AND p.id=$2 RETURNING id"#,
    )
    .bind(company)
    .bind(profile)
    .fetch_one(&state.db)
    .await
    .unwrap();
    send_batch_for_tests(state, &request.to_string(), 1)
        .await
        .unwrap();
    let matched: Vec<Uuid> = sqlx::query_scalar(
        r#"SELECT "preferenceId" FROM hiring_interests WHERE "requestId"=$1 AND "candidateId"=$2"#,
    )
    .bind(request)
    .bind(seeker)
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(matched, if expect_match { vec![profile] } else { vec![] });
    let (queued, inbox): (i64,i64) = sqlx::query_as(
        r#"SELECT count(*), count(n.event_id) FROM outbox_events e
           LEFT JOIN user_notifications n ON n.event_id=e.id AND n.user_id=$2 AND n.kind='hiring_offer'
           WHERE e."aggregateId"=$1 AND e.type='marketplace.notify'
             AND e.payload->>'userId'=$2::uuid::text AND e.payload->'data'->>'type'='hiring_offer'"#,
    )
    .bind(request).bind(seeker).fetch_one(&state.db).await.unwrap();
    assert_eq!((queued, inbox), if expect_match { (1, 1) } else { (0, 0) });
    request
}

pub(super) async fn ready_seeker(state: &AppState, app: &Router) -> (Uuid, String) {
    let (seeker, owner) = user(state).await;
    let language = Uuid::new_v4().to_string();
    sqlx::query("INSERT INTO hiring_languages (id,label) VALUES ($1,'Test language')")
        .bind(&language)
        .execute(&state.db)
        .await
        .unwrap();
    let (status, details) = api(
        app,
        &owner,
        "PUT",
        "/hiring/match/account-details",
        json!({"dateOfBirth":"1994-01-01","gender":"OTHER","languageIds":[language],
               "consent":true,"integrity":true}),
    )
    .await;
    assert_eq!(status, 200, "{details}");
    assert_eq!(details["ready"], true);
    (seeker, owner)
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn all_seven_work_preferences_survive_save_partial_edit_and_reload() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let mut draft = profile_draft(&state, "Designer").await;
    let places = draft["seekerDetails"]["locations"].clone();
    draft["seekerDetails"]["bio"] = json!("Keep my details");
    draft["seekerDetails"]["workSchedules"] = json!(["DAY", "NIGHT"]);
    let choices = [
        json!(["ONSITE"]),
        json!(["HYBRID"]),
        json!(["REMOTE"]),
        json!(["ONSITE", "HYBRID"]),
        json!(["ONSITE", "REMOTE"]),
        json!(["HYBRID", "REMOTE"]),
        json!(["ONSITE", "HYBRID", "REMOTE"]),
    ];
    for (i, modes) in choices.iter().enumerate() {
        let (seeker, token) = user(&state).await;
        let locations = |modes: &Value| {
            if modes == &json!(["REMOTE"]) {
                json!([])
            } else {
                places.clone()
            }
        };
        draft["seekerDetails"]["workModes"] = modes.clone();
        draft["seekerDetails"]["workMode"] = Value::Null;
        draft["seekerDetails"]["locations"] = locations(modes);
        let saved = ok(&app, &token, "POST", PROFILES, draft.clone()).await;
        let path = format!("{PROFILES}/{}", saved["id"].as_str().unwrap());
        let next = &choices[(i + 1) % choices.len()];
        for (edit, expected) in [(false, modes), (true, next)] {
            let result = if edit {
                let patch = json!({"seekerDetails":{"workModes":expected,
                    "workMode":modes[0],"locations":locations(expected)}});
                ok(&app, &token, "PATCH", &path, patch).await
            } else {
                saved.clone()
            };
            let list = ok(&app, &token, "GET", PROFILES, Value::Null).await;
            for profile in [&result, &list[0]] {
                let details = &profile["seekerDetails"];
                assert_eq!(&details["workModes"], expected);
                assert_eq!(details["workMode"], expected[0]);
                assert_eq!(details["workSchedules"], json!(["DAY", "NIGHT"]));
                assert_eq!(details["bio"], "Keep my details");
                assert_eq!(details["locations"], locations(expected));
            }
            let mut renewal = list[0].clone();
            renewal["expectedSalary"] = json!(18000);
            crate::matching::validate_renewal_profile_catalogue(
                &state,
                &renewal,
                Uuid::parse_str(saved["id"].as_str().unwrap()).unwrap(),
                seeker,
            )
            .await
            .unwrap();
        }
        let invalid = json!({"seekerDetails":{"workModes":[],"workMode":"ONSITE"}});
        assert_eq!(api(&app, &token, "PATCH", &path, invalid).await.0, 400);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn master_controls_profile_validation_on_create_edit_and_renewal() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (seeker, token) = user(&state).await;
    let mut draft = profile_draft(&state, "Technician").await;
    let role = draft["positionId"].as_str().unwrap().to_owned();
    draft["seekerDetails"]
        .as_object_mut()
        .unwrap()
        .remove("workModes");
    draft["seekerDetails"]["workSchedules"] = json!(["NIGHT"]);
    draft["isWorkModeApplicable"] = json!(false);
    assert_eq!(
        api(&app, &token, "POST", PROFILES, draft.clone()).await.0,
        400
    );
    sqlx::query("UPDATE hiring_positions SET is_work_mode_applicable=false WHERE id=$1")
        .bind(&role)
        .execute(&state.db)
        .await
        .unwrap();
    draft["isWorkModeApplicable"] = json!(true);
    let saved = ok(&app, &token, "POST", PROFILES, draft.clone()).await;
    let id = Uuid::parse_str(saved["id"].as_str().unwrap()).unwrap();
    let path = format!("{PROFILES}/{id}");
    let edited = ok(
        &app,
        &token,
        "PATCH",
        &path,
        json!({"seekerDetails":{
        "workMode":"REMOTE", "workModes":["HYBRID","REMOTE"],"bio":"Updated"}}),
    )
    .await;
    let list = ok(&app, &token, "GET", PROFILES, Value::Null).await;
    for row in [&saved, &edited, &list[0]] {
        assert_eq!(row["isWorkModeApplicable"], false);
        assert_eq!(row["seekerDetails"]["workModes"], json!([]));
        assert!(row["seekerDetails"]["workMode"].is_null());
        assert_eq!(row["seekerDetails"]["workSchedules"], json!(["NIGHT"]));
    }
    assert!(
        !crate::matching::validate_renewal_profile_catalogue(&state, &draft, id, seeker)
            .await
            .unwrap()
    );
    assert!(
        !crate::matching::validate_seeker_checkout(&state, &draft, seeker)
            .await
            .unwrap()
            .is_work_mode_applicable
    );

    let mut next = profile_draft(&state, "Engineer").await;
    next["seekerDetails"]["workModes"] = json!([]);
    assert_eq!(api(&app, &token, "PATCH", &path, next.clone()).await.0, 400);
    next["seekerDetails"]["workModes"] = json!(["HYBRID", "ONSITE"]);
    let changed = ok(&app, &token, "PATCH", &path, next).await;
    assert_eq!(changed["isWorkModeApplicable"], true);
    assert_eq!(
        changed["seekerDetails"]["workModes"],
        json!(["HYBRID", "ONSITE"])
    );
    let back = ok(&app, &token, "PATCH", &path, draft).await;
    assert_eq!(back["isWorkModeApplicable"], false);
    assert_eq!(back["seekerDetails"]["workModes"], json!([]));

    // A new requirement on a saved profile must not prevent deletion of
    // another profile when the saved one becomes the primary projection.
    let primary = create_profile(&state, &app, &token, "Painter").await;
    sqlx::query(r#"UPDATE job_preferences SET "createdAt"=NOW()-INTERVAL '8 days' WHERE id=$1"#)
        .bind(primary)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query("UPDATE hiring_positions SET is_work_mode_applicable=true WHERE id=$1")
        .bind(&role)
        .execute(&state.db)
        .await
        .unwrap();
    ok(
        &app,
        &token,
        "DELETE",
        &format!("{PROFILES}/{primary}"),
        Value::Null,
    )
    .await;
    let list = ok(&app, &token, "GET", PROFILES, Value::Null).await;
    assert_eq!(list[0]["isWorkModeApplicable"], true);
    assert_eq!(list[0]["seekerDetails"]["workModes"], json!([]));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn legacy_work_preferences_never_borrow_another_profiles_selection() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (seeker, token) = ready_seeker(&state, &app).await;
    let (owner, _) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let primary = create_profile(&state, &app, &token, "Painter").await;
    let other = create_legacy_profile(&state, &app, &token, "Assistant").await;
    // Even without position metadata, a projected primary is not a choice
    // for another active profile. Pausing it does not change that.
    sqlx::query(
        r#"UPDATE talent_profiles SET "positionIds"='',"preferredRoles"=NULL WHERE "userId"=$1"#,
    )
    .bind(seeker)
    .execute(&state.db)
    .await
    .unwrap();
    pause(&app, &token, primary, true).await;
    let list = ok(&app, &token, "GET", PROFILES, Value::Null).await;
    let legacy = list
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == json!(other))
        .unwrap();
    assert_eq!(legacy["workModes"], json!([]));
    assert!(legacy["workMode"].is_null());
    opening(&state, company, seeker, other, false).await;

    // A real scalar on the individual preference still works.
    pause(&app, &token, primary, false).await;
    sqlx::query(
        r#"UPDATE job_preferences SET "seekerDetails"="seekerDetails"-'workModes' WHERE id=$1"#,
    )
    .bind(primary)
    .execute(&state.db)
    .await
    .unwrap();
    opening(&state, company, seeker, primary, true).await;
    opening(&state, company, seeker, other, false).await;
    sqlx::query(r#"UPDATE job_preferences SET "createdAt"=NOW()-INTERVAL '8 days' WHERE id=$1"#)
        .bind(primary)
        .execute(&state.db)
        .await
        .unwrap();
    ok(
        &app,
        &token,
        "DELETE",
        &format!("{PROFILES}/{primary}"),
        Value::Null,
    )
    .await;
    opening(&state, company, seeker, other, false).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn work_modes_and_schedules_survive_edits_and_match_any_choice() {
    use super::admin_dispatch::ok;
    use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};

    let (state, app) = fixture().await;
    let (seeker, candidate) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    super::direct_employer(&state, owner).await;
    let mut draft = profile_draft(&state, "Designer").await;
    let id = draft["positionId"].as_str().unwrap().to_owned();
    draft["seekerDetails"]["workModes"] = json!(["ONSITE", "HYBRID", "REMOTE"]);
    draft["seekerDetails"]["workSchedules"] = json!(["DAY", "SHIFT", "NIGHT"]);
    let mut details = draft["seekerDetails"].clone();
    let saved = ok(&app, &candidate, "POST", PROFILES, draft).await;
    assert_eq!(saved["seekerDetails"]["workModes"], details["workModes"]);
    assert_eq!(
        saved["seekerDetails"]["workSchedules"],
        details["workSchedules"]
    );
    assert_eq!(saved["seekerDetails"]["workMode"], "ONSITE");
    assert_eq!(saved["seekerDetails"]["workSchedule"], "DAY");
    let path = format!("{PROFILES}/{}", saved["id"].as_str().unwrap());
    details["workModes"] = json!(["HYBRID", "REMOTE"]);
    details["workSchedules"] = json!(["SHIFT", "NIGHT"]);
    let edited = ok(
        &app,
        &candidate,
        "PATCH",
        &path,
        json!({"seekerDetails":details}),
    )
    .await;
    assert_eq!(edited["seekerDetails"]["workMode"], "HYBRID");
    assert_eq!(edited["seekerDetails"]["workSchedule"], "SHIFT");
    let list = ok(&app, &candidate, "GET", PROFILES, Value::Null).await;
    for key in ["workModes", "workSchedules"] {
        assert_eq!(list[0]["seekerDetails"][key], details[key]);
    }

    for (mode, schedule, expected) in [
        ("HYBRID", json!({"workSchedule":"SHIFT"}), 1),
        ("REMOTE", json!({"workSchedules":["DAY","NIGHT"]}), 1),
        ("ONSITE", json!({"workSchedule":"NIGHT"}), 0),
        ("REMOTE", json!({"workSchedules":["DAY"]}), 0),
    ] {
        let mut terms = json!({"minimumAge":18,"maximumAge":65,"genders":["OTHER"]});
        terms
            .as_object_mut()
            .unwrap()
            .extend(schedule.as_object().unwrap().clone());
        let query = format!(
            "/hiring/match/estimate?positionId={id}&locationId={id}&salary=22000&workMode={mode}&hiringTerms={}",
            utf8_percent_encode(&terms.to_string(), NON_ALPHANUMERIC)
        );
        let result = ok(&app, &employer, "GET", &query, Value::Null).await;
        assert_eq!(result["estimated"], expected, "{mode} {schedule}: {result}");
    }

    // Simulate an existing profile saved before the multi-select fields.
    sqlx::query(r#"UPDATE job_preferences SET "seekerDetails" = "seekerDetails" - 'workModes' - 'workSchedules' WHERE "userId"=$1"#)
        .bind(seeker).execute(&state.db).await.unwrap();
    let legacy = ok(&app, &candidate, "GET", PROFILES, Value::Null).await;
    assert_eq!(legacy[0]["seekerDetails"]["workModes"], json!(["HYBRID"]));
    assert_eq!(
        legacy[0]["seekerDetails"]["workSchedules"],
        json!(["SHIFT"])
    );

    // Renewal echoes GET /preferences, even for legacy unrestricted profiles.
    let pid = Uuid::parse_str(saved["id"].as_str().unwrap()).unwrap();
    sqlx::query(
        r#"UPDATE job_preferences SET "isPaid"=true,
        "seekerDetails"="seekerDetails" - 'workSchedule' WHERE id=$1"#,
    )
    .bind(pid)
    .execute(&state.db)
    .await
    .unwrap();
    let list = ok(&app, &candidate, "GET", PROFILES, Value::Null).await;
    let mut renewal = list[0].clone();
    renewal["expectedSalary"] = json!(18000);
    renewal["renewPreferenceId"] = json!(pid);
    assert_eq!(
        renewal["seekerDetails"]["workSchedules"],
        json!(["DAY", "SHIFT", "NIGHT"])
    );
    crate::matching::validate_renewal_profile_catalogue(&state, &renewal, pid, seeker)
        .await
        .unwrap();
    renewal["seekerDetails"]["workSchedules"] = json!([]);
    assert!(
        crate::matching::validate_renewal_profile_catalogue(&state, &renewal, pid, seeker)
            .await
            .is_err()
    );
    assert!(
        crate::matching::validate_seeker_checkout(&state, &renewal, seeker)
            .await
            .is_err()
    );
    assert!(
        crate::matching::validate_renewal_profile_catalogue(&state, &renewal, pid, owner)
            .await
            .is_err()
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_modes_require_overlap_and_only_shared_remote_bypasses_distance() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (seeker, candidate) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let key = seeker.to_string();
    let far = owner.to_string();
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label) VALUES ($1,'Support') RETURNING id),
                p AS (INSERT INTO hiring_positions (id,label) VALUES ($1,'Specialist') RETURNING id),
                q AS (INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Certificate')),
                l AS (INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng)
                      VALUES ($1,'PLACE','Near','Kerala',10,76),($2,'PLACE','Far','Kerala',12,76))
           INSERT INTO hiring_sector_positions ("sectorId","positionId") SELECT s.id,p.id FROM s,p"#,
    )
    .bind(&key).bind(&far).execute(&state.db).await.unwrap();
    let profile = json!({"jobType":"Specialist","positionId":key,"sectorId":key,
        "employmentType":"FT","qualificationId":key,"expectedSalary":18000,
        "seekerDetails":{"accountMatching":true,"profileName":"Specialist","travelRadiusKm":5,
            "locations":[{"id":key,"label":"Near"}],"workModes":["HYBRID","REMOTE"],
            "qualificationMarksBps":7000,"qualificationCourseStatus":"COMPLETED"}});
    let saved = ok(&app, &candidate, "POST", PROFILES, profile).await;
    let pref = format!("{PROFILES}/{}", saved["id"].as_str().unwrap());
    for (modes, place, expected) in [
        ("ONSITE", &key, 0),
        ("ONSITE,HYBRID", &key, 1),
        ("ONSITE,HYBRID", &far, 0),
        ("ONSITE,REMOTE", &far, 1),
    ] {
        let query = format!("/hiring/match/estimate?positionId={key}&salary=22000&locationId={place}&workModes={modes}");
        let result = ok(&app, &employer, "GET", &query, Value::Null).await;
        assert_eq!(result["estimated"], expected, "{modes} {place}: {result}");
    }
    sqlx::query(r#"UPDATE users SET "hiringCreditBalance"=49 WHERE id=$1"#)
        .bind(owner)
        .execute(&state.db)
        .await
        .unwrap();
    let requests = "/hiring/match/requests";
    let offers = "/hiring/match/offers";
    let mut draft = json!({"jobType":"Specialist","sectorId":key,"positionId":key,"businessId":company,
        "salaryMin":15000,"salaryMax":22000,"vacancies":1,"workMode":"REMOTE",
        "workModes":["HYBRID","REMOTE"],"qualificationId":key,"minimumMarksBps":5000});
    assert_eq!(
        api(&app, &employer, "POST", requests, draft.clone())
            .await
            .0,
        400
    );
    draft["locationId"] = json!(far);
    draft["location"] = json!("Far");
    let created = ok(&app, &employer, "POST", requests, draft).await;
    let request = &created["request"];
    let id = request["id"].as_str().unwrap();
    let path = format!("{requests}/{id}");
    assert_eq!(request["workMode"], "HYBRID");
    assert_eq!(request["workModes"], json!(["HYBRID", "REMOTE"]));
    sqlx::query(r#"UPDATE hiring_requests SET "batchesSent"=1 WHERE id=$1"#)
        .bind(Uuid::parse_str(id).unwrap())
        .execute(&state.db)
        .await
        .unwrap();
    send_batch_for_tests(&state, id, 1).await.unwrap();
    let list = ok(&app, &candidate, "GET", offers, Value::Null).await;
    assert_eq!(list[0]["workModes"], request["workModes"]);
    let event = json!({"data":{"requestId":id},"userId":seeker});
    assert!(saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());

    // A master change applies to already-saved matching choices. Hidden
    // remote values must no longer bypass a five-kilometre radius.
    let set_applicable = |enabled| {
        sqlx::query("UPDATE hiring_positions SET is_work_mode_applicable=$1 WHERE id=$2")
            .bind(enabled)
            .bind(&key)
            .execute(&state.db)
    };
    set_applicable(false).await.unwrap();
    assert!(!saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());
    for (location, expected) in [(&far, 0), (&key, 1)] {
        let query =
            format!("/hiring/match/estimate?positionId={key}&salary=22000&locationId={location}");
        let result = ok(&app, &employer, "GET", &query, Value::Null).await;
        assert_eq!(result["estimated"], expected);
    }
    set_applicable(true).await.unwrap();
    assert!(saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());

    // Physical-only overlap cannot use the employer's remote option.
    let local = ok(
        &app,
        &candidate,
        "PATCH",
        &pref,
        json!({"seekerDetails":{"workModes":["HYBRID"]}}),
    )
    .await;
    assert_eq!(local["seekerDetails"]["travelRadiusKm"], 5);
    assert_eq!(
        local["seekerDetails"]["locations"],
        saved["seekerDetails"]["locations"]
    );
    assert!(!saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());
    for choices in [json!(["REMOTE"]), json!(["HYBRID", "REMOTE"])] {
        let remote = ok(
            &app,
            &candidate,
            "PATCH",
            &pref,
            json!({"seekerDetails":{"workModes":choices}}),
        )
        .await;
        assert_eq!(remote["seekerDetails"]["travelRadiusKm"], 5);
        assert!(saved_offers::offer_is_current(&state, &event)
            .await
            .unwrap());
    }
    let edit = json!({"workModes":["HYBRID"]});
    assert_eq!(
        api(&app, &candidate, "PATCH", &path, edit.clone()).await.0,
        404
    );
    ok(&app, &employer, "PATCH", &path, edit).await;
    assert!(!saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());
    assert_eq!(
        ok(&app, &candidate, "GET", offers, Value::Null).await,
        json!([])
    );
    let near = ok(
        &app,
        &employer,
        "PATCH",
        &path,
        json!({"workModes":["HYBRID"],"locationId":key}),
    )
    .await;
    assert_eq!(near["locationId"], key);
    assert_eq!(near["addressText"], "Near");
    assert!(saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());
    ok(
        &app,
        &employer,
        "PATCH",
        &path,
        json!({"workMode":"ONSITE"}),
    )
    .await;
    assert!(!saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());
    set_applicable(false).await.unwrap();
    assert!(saved_offers::offer_is_current(&state, &event)
        .await
        .unwrap());
    let list = ok(&app, &candidate, "GET", offers, Value::Null).await;
    assert_eq!(list[0]["isWorkModeApplicable"], false);
    assert_eq!(list[0]["workModes"], json!([]));
    assert!(list[0]["workMode"].is_null());
    // Fresh batches use the same rule as live offers and estimates.
    let pid = Uuid::parse_str(saved["id"].as_str().unwrap()).unwrap();
    opening(&state, company, seeker, pid, true).await;
    set_applicable(true).await.unwrap();
    opening(&state, company, seeker, pid, false).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn request_schedule_edits_recheck_pending_offers_and_keep_answered_history() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (seeker, candidate) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let key = seeker.to_string();
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label) VALUES ($1,'Support') RETURNING id),
                p AS (INSERT INTO hiring_positions (id,label) VALUES ($1,'Agent') RETURNING id),
                q AS (INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Certificate'))
           INSERT INTO hiring_sector_positions ("sectorId","positionId") SELECT s.id,p.id FROM s,p"#,
    )
    .bind(&key).execute(&state.db).await.unwrap();
    let profile = json!({"jobType":"Agent","positionId":key,"sectorId":key,
        "employmentType":"FT","qualificationId":key,"expectedSalary":18000,
        "seekerDetails":{"accountMatching":true,"profileName":"Agent","locations":[],
            "workMode":"REMOTE","workSchedules":["SHIFT","NIGHT"],
            "qualificationMarksBps":7000,"qualificationCourseStatus":"COMPLETED"}});
    ok(&app, &candidate, "POST", PROFILES, profile).await;
    sqlx::query(r#"UPDATE users SET "hiringCreditBalance"=49 WHERE id=$1"#)
        .bind(owner)
        .execute(&state.db)
        .await
        .unwrap();

    let requests = "/hiring/match/requests";
    let offers = "/hiring/match/offers";
    let create = json!({"jobType":"Agent","sectorId":key,"positionId":key,"businessId":company,
        "salaryMin":15000,"salaryMax":22000,"salaryPeriod":"MONTHLY","vacancies":1,"workMode":"REMOTE",
        "qualificationId":key,"minimumMarksBps":5000,"hiringTerms":{"workSchedules":["DAY"],
            "minimumAge":18,"maximumAge":65,"genders":["OTHER"],"food":true}});
    let created = ok(&app, &employer, "POST", requests, create).await;
    let request = &created["request"];
    assert_eq!(request["hiringTerms"]["workSchedule"], "DAY");
    let id = request["id"].as_str().unwrap();
    let path = format!("{requests}/{id}");
    let update = |schedules: Value| {
        api(
            &app,
            &employer,
            "PATCH",
            &path,
            json!({"workSchedules":schedules}),
        )
    };
    let change = json!({"workSchedules":["DAY","NIGHT"]});
    for body in [
        json!({"workModes":[]}),
        json!({"workModes":["HYBRID"]}),
        json!({"workModes":["REMOTE","ONSITE"],"locationId":"unknown"}),
    ] {
        assert_eq!(api(&app, &employer, "PATCH", &path, body).await.0, 400);
    }
    assert_eq!(
        api(&app, &candidate, "PATCH", &path, change.clone())
            .await
            .0,
        404
    );
    assert_eq!(update(json!([])).await.0, 400);
    assert_eq!(
        api(
            &app,
            &employer,
            "PATCH",
            &path,
            json!({"workSchedules":["NIGHT"],"feeAmount":0})
        )
        .await
        .0,
        400
    );

    // Skip the automatically queued first batch and run the two later batches.
    sqlx::query(r#"UPDATE hiring_requests SET "batchesSent"=1 WHERE id=$1"#)
        .bind(Uuid::parse_str(id).unwrap())
        .execute(&state.db)
        .await
        .unwrap();
    send_batch_for_tests(&state, id, 1).await.unwrap();
    assert_eq!(
        ok(&app, &candidate, "GET", offers, Value::Null).await,
        json!([])
    );
    let edit = ok(&app, &employer, "PATCH", &path, change).await;
    let mut expected = request["hiringTerms"].clone();
    expected["workSchedules"] = json!(["DAY", "NIGHT"]);
    assert_eq!(edit["hiringTerms"], expected);
    assert_eq!(edit["allInvitationsSent"], false);
    for field in ["feeAmount", "creditApplied", "deadlineAt", "salaryMax"] {
        assert_eq!(edit[field], request[field]);
    }
    send_batch_for_tests(&state, id, 2).await.unwrap();
    let list = ok(&app, &candidate, "GET", offers, Value::Null).await;
    assert_eq!(
        list[0]["hiringTerms"]["workSchedules"],
        json!(["DAY", "NIGHT"])
    );
    assert!(list[0]["hiringTerms"].get("genders").is_none());
    let save = format!("{offers}/{id}/saved");
    let reply = format!("{offers}/{id}/respond");
    ok(&app, &candidate, "POST", &save, json!({})).await;
    let reminder: Value = sqlx::query_scalar(
        r#"SELECT payload || jsonb_build_object('eventId',id) FROM outbox_events
           WHERE type='hiring.saved_offer_reminder' AND payload->'data'->>'requestId'=$1"#,
    )
    .bind(id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(saved_offers::reminder_is_current(&state, &reminder)
        .await
        .unwrap());
    let (status, late_edit) = update(json!(["DAY"])).await;
    assert_eq!(status, 200);
    assert_eq!(late_edit["allInvitationsSent"], true);
    assert!(!saved_offers::reminder_is_current(&state, &reminder)
        .await
        .unwrap());
    assert!(!saved_offers::offer_is_current(&state, &reminder)
        .await
        .unwrap());
    assert_eq!(
        ok(&app, &candidate, "GET", offers, Value::Null).await,
        json!([])
    );
    assert_eq!(api(&app, &candidate, "POST", &save, json!({})).await.0, 404);
    assert_eq!(
        api(&app, &candidate, "POST", &reply, json!({"interested":true}))
            .await
            .0,
        404
    );
    assert_eq!(update(json!(["SHIFT"])).await.0, 200);
    ok(&app, &candidate, "POST", &reply, json!({"interested":true})).await;
    assert_eq!(update(json!(["DAY"])).await.0, 200);
    let history = ok(&app, &candidate, "GET", offers, Value::Null).await;
    assert_eq!(history[0]["response"], "INTERESTED");
    ok(
        &app,
        &employer,
        "POST",
        &format!("{path}/close"),
        Value::Null,
    )
    .await;
    assert_eq!(update(json!(["NIGHT"])).await.0, 409);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn legacy_schedule_edit_keeps_unspecified_preferences_unrestricted() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (_, candidate) = ready_seeker(&state, &app).await;
    let profile = create_legacy_profile(&state, &app, &candidate, "Assistant").await;
    let legacy = ok(&app, &candidate, "GET", PROFILES, Value::Null).await;
    assert!(legacy[0]["seekerDetails"].is_null());
    assert_eq!(legacy[0]["workModes"], json!(["ONSITE"]));
    assert_eq!(legacy[0]["workMode"], "ONSITE");
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let id: Uuid = sqlx::query_scalar(
        r#"INSERT INTO hiring_requests
            ("businessId","employerId","jobType","positionId","salaryMax","deadlineAt","batchesSent")
           SELECT $1,$2,"jobType","positionId",22000,NOW()+INTERVAL '24 hours',1
           FROM job_preferences WHERE id=$3 RETURNING id"#,
    )
    .bind(company).bind(owner).bind(profile).fetch_one(&state.db).await.unwrap();
    let path = format!("/hiring/match/requests/{id}");
    let edit = ok(
        &app,
        &employer,
        "PATCH",
        &path,
        json!({"workSchedule":"NIGHT"}),
    )
    .await;
    assert_eq!(edit["hiringTerms"]["workSchedules"], json!(["NIGHT"]));
    send_batch_for_tests(&state, &id.to_string(), 1)
        .await
        .unwrap();
    let list = ok(&app, &candidate, "GET", "/hiring/match/offers", Value::Null).await;
    assert_eq!(list[0]["requestId"], json!(id));
    assert_eq!(list[0]["hiringTerms"]["workSchedule"], "NIGHT");
    sqlx::query(r#"UPDATE hiring_requests SET "deadlineAt"=NOW()-INTERVAL '1 minute' WHERE id=$1"#)
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(
        api(
            &app,
            &employer,
            "PATCH",
            &path,
            json!({"workSchedules":["DAY"]})
        )
        .await
        .0,
        409
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn driving_preferences_survive_edits_and_filter_hiring_requests() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (seeker, candidate) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let sector = Uuid::new_v4().to_string();
    let position = Uuid::new_v4().to_string();
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label) VALUES ($1,'Transport') RETURNING id),
           p AS (INSERT INTO hiring_positions (id,label,"drivingPreferencesEnabled")
                 VALUES ($2,'Courier',true) RETURNING id)
           INSERT INTO hiring_sector_positions ("sectorId","positionId") SELECT s.id,p.id FROM s,p"#,
    )
    .bind(&sector)
    .bind(&position)
    .execute(&state.db)
    .await
    .unwrap();
    let qualification = Uuid::new_v4().to_string();
    sqlx::query("INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Certificate')")
        .bind(&qualification)
        .execute(&state.db)
        .await
        .unwrap();
    let mut profile = json!({"jobType":"Courier","positionId":position,"sectorId":sector,
        "employmentType":"FT","qualificationId":qualification,
        "seekerDetails":{"accountMatching":true,"profileName":"Courier","locations":[],
          "workMode":"REMOTE","qualificationMarksBps":7000,"qualificationCourseStatus":"COMPLETED"},
        "expectedSalary":18000,"drivingPreferences":[]});
    assert_eq!(
        api(&app, &candidate, "POST", PROFILES, profile.clone())
            .await
            .0,
        400
    );
    profile["drivingPreferences"] = json!(["local"]);
    let saved = ok(&app, &candidate, "POST", PROFILES, profile).await;
    assert_eq!(saved["drivingPreferences"], json!(["local"]));
    let path = format!("{PROFILES}/{}", saved["id"].as_str().unwrap());
    let estimate = format!("/hiring/match/estimate?jobType=Courier&sectorId={sector}&positionId={position}&salaryMin=15000&salaryMax=22000&workMode=REMOTE&drivingPreferences=");
    for (choice, expected) in [
        ("local", 1),
        ("long_distance", 0),
        ("local,long_distance", 1),
    ] {
        let query = format!("{estimate}{choice}");
        let result = ok(&app, &employer, "GET", &query, Value::Null).await;
        assert_eq!(result["estimated"], expected, "{choice}: {result}");
    }
    sqlx::query(r#"UPDATE users SET "hiringCreditBalance"=49 WHERE id=$1"#)
        .bind(owner)
        .execute(&state.db)
        .await
        .unwrap();
    let mut request = json!({"jobType":"Courier","sectorId":sector,"positionId":position,
        "businessId":company,"salaryMin":15000,"salaryMax":22000,"vacancies":1,"workMode":"REMOTE",
        "qualificationId":qualification,"minimumMarksBps":5000,"drivingPreferences":["other"]});
    let requests = "/hiring/match/requests";
    assert_eq!(
        api(&app, &employer, "POST", requests, request.clone())
            .await
            .0,
        400
    );
    request["drivingPreferences"] = json!(["long_distance"]);
    let created = ok(&app, &employer, "POST", requests, request).await;
    let id = created["request"]["id"].as_str().unwrap();
    let detail = ok(
        &app,
        &employer,
        "GET",
        &format!("{requests}/{id}"),
        Value::Null,
    )
    .await;
    assert_eq!(detail["drivingPreferences"], json!(["long_distance"]));
    // The first batch is queued automatically. Exercise the two later
    // batches deterministically, before and after editing the same profile.
    sqlx::query(r#"UPDATE hiring_requests SET "batchesSent"=1 WHERE id=$1"#)
        .bind(Uuid::parse_str(id).unwrap())
        .execute(&state.db)
        .await
        .unwrap();
    let matches = || async {
        sqlx::query_scalar::<_, i64>(
            r#"SELECT COUNT(*) FROM hiring_interests WHERE "requestId"=$1 AND "candidateId"=$2"#,
        )
        .bind(Uuid::parse_str(id).unwrap())
        .bind(seeker)
        .fetch_one(&state.db)
        .await
        .unwrap()
    };
    send_batch_for_tests(&state, id, 1).await.unwrap();
    assert_eq!(matches().await, 0);
    let choices = json!(["local", "long_distance"]);
    let edited = ok(
        &app,
        &candidate,
        "PATCH",
        &path,
        json!({"drivingPreferences":choices}),
    )
    .await;
    assert_eq!(edited["drivingPreferences"], choices);
    let list = ok(&app, &candidate, "GET", PROFILES, Value::Null).await;
    assert_eq!(list[0]["drivingPreferences"], choices);
    send_batch_for_tests(&state, id, 2).await.unwrap();
    assert_eq!(matches().await, 1);
}

// The draft estimate sends CSV choices and JSON hiring terms over GET. Keep
// the same inputs for publishing so a count cannot diverge from invitations.
async fn check_driver_estimate(app: &Router, employer: &str, draft: &Value, expected: i64) {
    use super::admin_dispatch::ok;
    let mut url = reqwest::Url::parse("http://localhost/hiring/match/estimate").unwrap();
    for (field, value) in draft.as_object().unwrap() {
        let text = match value {
            Value::String(s) => s.clone(),
            Value::Array(ids) => ids
                .iter()
                .map(|id| id.as_str().unwrap())
                .collect::<Vec<_>>()
                .join(","),
            _ => value.to_string(),
        };
        url.query_pairs_mut().append_pair(field, &text);
    }
    let path = format!("{}?{}", url.path(), url.query().unwrap());
    let result = ok(app, employer, "GET", &path, Value::Null).await;
    assert_eq!(result["estimated"], expected, "{draft}: {result}");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn car_driver_step_four_count_tracks_availability_and_matches_published_recipients() {
    use super::admin_dispatch::ok;
    use chrono::Datelike;
    let (state, app) = fixture().await;
    let (seeker, candidate) = user(&state).await;
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let key = owner.to_string();
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label) VALUES ($1,'Driving')),
           p AS (INSERT INTO hiring_positions (id,label,is_work_mode_applicable,"drivingPreferencesEnabled")
                 VALUES ($1,'Car Driver',false,true), ($1||'-bus','Bus Driver',false,true) RETURNING id),
           types AS (INSERT INTO hiring_specializations (id,"positionId",label,"isActive") VALUES
                     ($1||'-personal',$1,'Personal',true), ($1||'-family',$1,'Family',true),
                     ($1||'-company',$1,'Company',true), ($1||'-old',$1,'Retired',false),
                     ($1||'-school',$1||'-bus','School',true)),
           q AS (INSERT INTO hiring_qualifications (id,label,rank) VALUES ($1,'12th',2),($1||'-min','10th',1),($1||'-higher','Graduate',4)),
           l AS (INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng) VALUES
                 ($1,'PLACE','Pathanamthitta','Kerala',9.26,76.78),
                 ($1||'-near','PLACE','Nearby','Kerala',9.36,76.78),
                 ($1||'-far','PLACE','Outside radius','Kerala',10.26,76.78)),
           lang AS (INSERT INTO hiring_languages (id,label) VALUES ($1,'Malayalam')),
           credit AS (UPDATE users SET "hiringCreditBalance"=49 WHERE id=$2)
           INSERT INTO hiring_sector_positions ("sectorId","positionId") SELECT $1,id FROM p"#,
    )
    .bind(&key).bind(owner).execute(&state.db).await.unwrap();
    let birth = format!(
        "{}-01-01",
        (chrono::Utc::now() + chrono::Duration::minutes(330)).year() - 40
    );
    let details = json!({"dateOfBirth":birth,"gender":"MALE","languageIds":[key],
                         "consent":true,"integrity":true});
    ok(
        &app,
        &candidate,
        "PUT",
        "/hiring/match/account-details",
        details.clone(),
    )
    .await;

    let schedules = json!(["DAY", "SHIFT", "NIGHT"]);
    let mut profile = json!({"jobType":"Car Driver","positionId":key,"sectorId":key,
        "specializationIds":[format!("{key}-family")],
        "employmentType":"FT","qualificationId":key,"locationId":key,
        "expectedSalary":25000,"expectedSalaryPeriod":"MONTHLY","drivingPreferences":["local"],
        "seekerDetails":{"accountMatching":true,"profileName":"Car Driver","workSchedules":schedules,
            "locations":[{"id":key,"label":"Pathanāmthitta, Pattanamtitta, Kerala"}],
            "qualificationMarksBps":7000,"qualificationCourseStatus":"COMPLETED"}});
    let draft = json!({"jobType":"Car Driver","sectorId":key,"positionId":key,
        "employmentType":"FT","salaryMin":20000,"salaryMax":25000,"salaryPeriod":"MONTHLY",
        "locationId":key,"location":"Pathanamthitta, Kerala","drivingPreferences":["local","long_distance"],
        "qualificationRequired":true,"qualificationId":key,"minimumMarksBps":7000,
        "hiringTerms":{"workSchedules":schedules,"minimumAge":30,"maximumAge":50,"genders":["MALE","FEMALE"]}});
    check_driver_estimate(&app, &employer, &draft, 0).await;
    let saved = ok(&app, &candidate, "POST", PROFILES, profile.clone()).await;
    let id = Uuid::parse_str(saved["id"].as_str().unwrap()).unwrap();
    check_driver_estimate(&app, &employer, &draft, 1).await;
    for paused in [true, false] {
        pause(&app, &candidate, id, paused).await;
        check_driver_estimate(&app, &employer, &draft, i64::from(!paused)).await;
    }
    for (field, value) in [
        ("positionId", json!(format!("{key}-bus"))),
        ("locationId", json!(format!("{key}-far"))),
        ("drivingPreferences", json!(["long_distance"])),
        ("salaryMax", json!(24999)),
        ("minimumMarksBps", json!(7001)),
        ("qualificationId", json!(format!("{key}-higher"))),
    ] {
        let mut changed = draft.clone();
        changed[field] = value;
        check_driver_estimate(&app, &employer, &changed, 0).await;
    }
    for (field, value) in [
        ("genders", json!(["FEMALE"])),
        ("minimumAge", json!(41)),
        ("maximumAge", json!(39)),
    ] {
        let mut changed = draft.clone();
        changed["hiringTerms"][field] = value;
        check_driver_estimate(&app, &employer, &changed, 0).await;
    }

    // A legacy account can carry a noncanonical gender and a different
    // profile's radius. Match the validated details and this profile's area.
    sqlx::query(
        r#"WITH u AS (UPDATE users SET gender='Male' WHERE id=$1)
           INSERT INTO talent_profiles ("userId","travelRadiusKm") VALUES ($1,5)
           ON CONFLICT ("userId") DO UPDATE SET "travelRadiusKm"=5"#,
    )
    .bind(seeker)
    .execute(&state.db)
    .await
    .unwrap();
    let mut nearby = draft.clone();
    nearby["locationId"] = json!(format!("{key}-near"));
    check_driver_estimate(&app, &employer, &nearby, 1).await;

    // A bad legacy birth date must exclude only that account.
    let (other, token) = user(&state).await;
    ok(
        &app,
        &token,
        "PUT",
        "/hiring/match/account-details",
        details,
    )
    .await;
    ok(&app, &token, "POST", PROFILES, profile.clone()).await;
    check_driver_estimate(&app, &employer, &draft, 2).await;
    sqlx::query(
        r#"UPDATE users SET "jobMatchingDetails" = "jobMatchingDetails" ||
           '{"dateOfBirth":"1990-02-31"}'::jsonb WHERE id=$1"#,
    )
    .bind(other)
    .execute(&state.db)
    .await
    .unwrap();
    check_driver_estimate(&app, &employer, &draft, 1).await;
    // Before ranked locations, a profile could supply just locationId.
    sqlx::query(
        r#"UPDATE job_preferences SET "seekerDetails" = "seekerDetails" - 'locations' WHERE id=$1"#,
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    check_driver_estimate(&app, &employer, &draft, 1).await;

    let mut request = draft.clone();
    request["qualificationId"] = json!(format!("{key}-min"));
    request["skills"] = json!(["Navigation", "Safe driving"]);
    request["experienceMinYears"] = json!(0);
    request["salaryNegotiable"] = json!(true);
    request["hiringTerms"]["joiningDate"] = json!("2032-02-29");
    // Default typeChips positions accept any combination of active, mapped types.
    // Only the second choice overlaps the candidate's profile.
    let personal = format!("{key}-personal");
    let family = format!("{key}-family");
    let company_type = format!("{key}-company");
    request["specializationIds"] = json!([personal, company_type]);
    check_driver_estimate(&app, &employer, &request, 0).await;
    let types = json!([personal, family, company_type]);
    request["specializationIds"] = types.clone();
    check_driver_estimate(&app, &employer, &request, 1).await;
    // A second matching profile for the same account cannot increase reach.
    profile["jobType"] = json!("Personal driver");
    ok(&app, &candidate, "POST", PROFILES, profile).await;
    check_driver_estimate(&app, &employer, &request, 1).await;
    request["businessId"] = json!(company);
    for invalid in ["old", "school"] {
        let mut rejected = request.clone();
        rejected["specializationIds"] = json!([personal, format!("{key}-{invalid}")]);
        let (status, error) =
            api(&app, &employer, "POST", "/hiring/match/requests", rejected).await;
        assert_eq!(status, 400, "{error}");
    }
    let created = ok(&app, &employer, "POST", "/hiring/match/requests", request).await;
    assert_eq!(created["request"]["specializationIds"], types);
    let request_id = created["request"]["id"].as_str().unwrap();
    let uuid = Uuid::parse_str(request_id).unwrap();
    sqlx::query(r#"UPDATE hiring_requests SET "batchesSent"=1 WHERE id=$1"#)
        .bind(uuid)
        .execute(&state.db)
        .await
        .unwrap();
    send_batch_for_tests(&state, request_id, 1).await.unwrap();
    let recipients: Vec<Uuid> =
        sqlx::query_scalar(r#"SELECT "candidateId" FROM hiring_interests WHERE "requestId"=$1"#)
            .bind(uuid)
            .fetch_all(&state.db)
            .await
            .unwrap();
    assert_eq!(recipients, vec![seeker]);

    // The alert links to the actual request, and to the one preference
    // selected by ranking even if two profiles match the same position.
    let (interest, preference): (Uuid, Uuid) = sqlx::query_as(
        r#"SELECT id, "preferenceId" FROM hiring_interests WHERE "requestId"=$1 AND "candidateId"=$2"#,
    )
    .bind(uuid)
    .bind(seeker)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let inbox = ok(&app, &candidate, "GET", "/notifications/inbox", Value::Null).await;
    let alert = inbox
        .as_array()
        .unwrap()
        .iter()
        .find(|item| item["type"] == "hiring_offer")
        .unwrap();
    assert_eq!(alert["requestId"], request_id);
    let detail = format!("/hiring/match/offers/{request_id}");
    let card = ok(&app, &candidate, "GET", &detail, Value::Null).await;
    assert_eq!(card["id"], json!(interest));
    assert_eq!(card["requestId"], request_id);
    assert_eq!(card["title"], "Car Driver");
    assert_eq!(card["matchedProfileId"], json!(preference));
    assert_eq!(card["positionId"], key);
    assert_eq!(card["isSaved"], false);
    let path = "/hiring/jobs/matched?profilesOnly=true&includeOffers=true";
    let feed = ok(&app, &candidate, "GET", path, Value::Null).await;
    assert_eq!(feed["allTotal"], 1, "{feed}");
    assert_eq!(feed["items"][0]["id"], card["id"]);
    for offer in [&card, &feed["items"][0]] {
        assert_eq!(offer["businessVerified"], true);
        assert_eq!(offer["location"], draft["location"]);
        assert_eq!(offer["qualificationLabel"], "10th");
        assert_eq!(offer["minimumMarksBps"], draft["minimumMarksBps"]);
        assert_eq!(offer["experienceMin"], 0);
        assert_eq!(offer["typeLabel"], "Type");
        assert_eq!(offer["drivingPreferences"], draft["drivingPreferences"]);
        assert_eq!(
            offer["requiredSkills"],
            json!(["Navigation", "Safe driving"])
        );
        assert_eq!(
            offer["specializationLabels"],
            json!(["Personal", "Family", "Company"])
        );
        assert_eq!(offer["workSchedules"], schedules);
        assert_eq!(offer["salaryMin"].as_f64(), Some(20000.0));
        assert_eq!(offer["salaryMax"].as_f64(), Some(25000.0));
        assert_eq!(offer["salaryPeriod"], "MONTHLY");
        assert_eq!(offer["salaryNegotiable"], true);
        assert_eq!(offer["joiningDate"], "2032-02-29");
        assert!(offer["internshipPay"].is_null());
        assert!(offer.get("hiringTerms").is_none());
    }
    assert_eq!(api(&app, &token, "GET", &detail, Value::Null).await.0, 404);
    assert_eq!(ok(&app, &token, "GET", path, Value::Null).await["total"], 0);

    ok(
        &app,
        &candidate,
        "POST",
        &format!("{detail}/saved"),
        json!({}),
    )
    .await;
    let saved = ok(
        &app,
        &candidate,
        "GET",
        &format!("{path}&savedOnly=true"),
        Value::Null,
    )
    .await;
    assert_eq!(saved["items"][0]["id"], card["id"]);
    assert_eq!(saved["items"][0]["isSaved"], true);
    let result = ok(
        &app,
        &candidate,
        "POST",
        &format!("{detail}/respond"),
        json!({"interested":true}),
    )
    .await;
    assert_eq!(result["response"], "INTERESTED");
    let mut next = draft.clone();
    next["businessId"] = json!(company);
    check_driver_estimate(&app, &employer, &next, 0).await;
    assert_eq!(
        ok(&app, &candidate, "GET", path, Value::Null).await["total"],
        0
    );
    assert_eq!(
        api(&app, &candidate, "GET", &detail, Value::Null).await.0,
        404
    );
    let history = ok(&app, &candidate, "GET", "/hiring/match/offers", Value::Null).await;
    assert_eq!(history[0]["requestId"], request_id);
    assert_eq!(history[0]["response"], "INTERESTED");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_request_detail_counts_only_shared_responses_and_sent_messages() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (candidate, token) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let profile = create_profile(&state, &app, &token, "Electrical Engineer").await;
    let request = opening(&state, company, candidate, profile, true).await;
    sqlx::query(
        r#"UPDATE hiring_requests SET "candidatePackage"=5, "targetInterested"=5,
           "feeAmount"=40 WHERE id=$1"#,
    )
    .bind(request)
    .execute(&state.db)
    .await
    .unwrap();
    let path = format!("/hiring/match/requests/{request}");
    let detail = || ok(&app, &employer, "GET", &path, Value::Null);
    let empty = detail().await;
    assert_eq!(empty["candidates"], json!([]));
    assert_eq!(empty["hiringCoinsUsed"], 0.0);
    assert_eq!(empty["hiringCoinsRefundable"], 40.0);
    let response = ok(
        &app,
        &token,
        "POST",
        &format!("/hiring/match/offers/{request}/respond"),
        json!({"interested":true}),
    )
    .await;
    let chat = response["applicationId"].as_str().unwrap();
    let thread = format!("/messages/jobs/{chat}");
    ok(&app, &employer, "GET", &thread, Value::Null).await;
    let live = detail().await;
    assert_eq!(live["interestedCount"], 1);
    assert_eq!(live["hiringCoinsUsed"], 8.0);
    assert_eq!(live["hiringCoinsRefundable"], 32.0);
    assert_eq!(live["candidates"].as_array().unwrap().len(), 1);
    let card = &live["candidates"][0];
    assert_eq!(card["interestId"], chat);
    assert_eq!(card["position"], "Electrical Engineer");
    assert_eq!(card["preferredLocations"], json!(["Kochi"]));
    assert_eq!(card["chatStarted"], false);
    assert_eq!(card["canRequestContact"], true);
    assert!(card["phone"].is_null());
    assert!(card.get("seekerDetails").is_none());
    ok(
        &app,
        &token,
        "POST",
        "/messages",
        json!({"recipientId":owner,"jobChatId":chat,"body":"Hello"}),
    )
    .await;
    assert_eq!(detail().await["candidates"][0]["chatStarted"], true);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn interested_offers_follow_the_same_application_history_as_invites() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (candidate, token) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let profile = create_profile(&state, &app, &token, "Electrical Engineer").await;
    let request = opening(&state, company, candidate, profile, true).await;
    let declined = opening(&state, company, candidate, profile, true).await;
    let invites = "/hiring/match/offers";
    let applications = "/hiring/my-applications";
    let mine = || ok(&app, &token, "GET", applications, Value::Null);
    ok(
        &app,
        &token,
        "POST",
        &format!("{invites}/{declined}/respond"),
        json!({"interested":false}),
    )
    .await;
    // Neither an unanswered invitation nor a declined one is an application.
    assert_eq!(mine().await, json!([]));
    super::offer_restriction::expire(&state, company).await;
    let reply = format!("{invites}/{request}/respond");
    let interested = json!({"interested":true});
    let submitted = ok(&app, &token, "POST", &reply, interested.clone()).await;
    let rows = mine().await;
    assert_eq!(rows.as_array().unwrap().len(), 1, "{rows}");
    let first = &rows[0];
    assert_eq!(submitted["applicationId"], first["id"]);
    assert_eq!(first["jobPost"]["requestId"], json!(request));
    assert_eq!(first["jobPost"]["title"], "Electrical Engineer");
    assert_eq!(first["jobPost"]["businessName"], "Contract Company");
    assert_eq!(first["pipelineStage"], "CHATTING");
    assert_eq!(first["status"], "APPLIED");
    assert_eq!(first["candidateStatus"], "UNDER_REVIEW");
    assert_eq!(first["canChat"], true);
    assert_eq!(first["jobPost"]["employerId"], json!(owner));
    assert_eq!(first["contactRequested"], false);
    let (interest, responded): (Uuid, chrono::DateTime<chrono::Utc>) = sqlx::query_as(
        r#"SELECT id,"respondedAt" FROM hiring_interests WHERE "requestId"=$1 AND "candidateId"=$2"#,
    )
    .bind(request)
    .bind(candidate)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(first["id"], json!(interest));
    let created: chrono::DateTime<chrono::Utc> =
        first["createdAt"].as_str().unwrap().parse().unwrap();
    assert_eq!(created, responded);
    // A retried tap cannot duplicate the application or reset the submission date.
    let _ = api(&app, &token, "POST", &reply, interested).await;
    assert_eq!(mine().await, rows);
    assert_eq!(
        ok(&app, &employer, "GET", applications, Value::Null).await,
        json!([])
    );

    let actions = format!("/hiring/match/interests/{interest}/progress");
    let request_contact = format!("{actions}/request-contact");
    let share = format!("{actions}/share-contact");
    // Interest authorizes chat only. A contact grant needs an outstanding
    // request, the candidate's action and the exact revision they saw.
    let no_request = json!({"revision":first["revision"]});
    assert_eq!(api(&app, &token, "POST", &share, no_request).await.0, 409);
    assert_eq!(
        api(&app, &token, "POST", &request_contact, json!({}))
            .await
            .0,
        403
    );
    ok(&app, &employer, "POST", &request_contact, json!({})).await;
    let requested = mine().await;
    assert_eq!(requested[0]["contactRequested"], true);
    assert_eq!(requested[0]["contactShared"], false);
    assert!(requested[0]["contactSharedAt"].is_null());
    assert_eq!(requested[0]["candidateStatus"], "UNDER_REVIEW");
    let retry = ok(&app, &employer, "POST", &request_contact, json!({})).await;
    assert_eq!(retry["revision"], requested[0]["revision"]);
    let offers = ok(&app, &token, "GET", invites, Value::Null).await;
    let offer = offers
        .as_array()
        .unwrap()
        .iter()
        .find(|o| o["id"] == json!(interest))
        .unwrap();
    assert_eq!(offer["revision"], requested[0]["revision"]);
    assert_eq!(offer["contactRequested"], true);
    let revision = json!({"revision":offer["revision"]});
    assert_eq!(
        api(&app, &employer, "POST", &share, revision.clone())
            .await
            .0,
        403
    );
    assert_eq!(api(&app, &token, "POST", &share, json!({})).await.0, 409);
    let locked = ok(&app, &employer, "GET", &actions, Value::Null).await;
    assert!(locked["candidatePhone"].is_null());
    ok(
        &app,
        &token,
        "POST",
        &format!("{actions}/decline-contact"),
        revision.clone(),
    )
    .await;
    assert_eq!(mine().await[0]["contactRequested"], false);
    assert!(mine().await[0]["contactSharedAt"].is_null());
    let renewed = ok(&app, &employer, "POST", &request_contact, json!({})).await;
    assert_eq!(api(&app, &token, "POST", &share, revision).await.0, 409);
    let decision = format!("/hiring/match/interests/{interest}/decision");
    for _ in 0..2 {
        ok(
            &app,
            &employer,
            "PATCH",
            &decision,
            json!({"decision":"SHORTLISTED"}),
        )
        .await;
    }
    let shortlisted = mine().await;
    assert_eq!(shortlisted[0]["candidateStatus"], "SHORTLISTED");
    assert_eq!(shortlisted[0]["canChat"], true);
    // Status changed while the candidate was deciding whether to share contact.
    let stale = json!({"revision":renewed["revision"]});
    assert_eq!(api(&app, &token, "POST", &share, stale).await.0, 409);
    assert!(mine().await[0]["contactSharedAt"].is_null());
    let consent = json!({"revision":shortlisted[0]["revision"]});
    let confirmed = ok(&app, &token, "POST", &share, consent.clone()).await;
    let grant = &confirmed["contactSharedAt"];
    assert!(grant
        .as_str()
        .unwrap()
        .parse::<chrono::DateTime<chrono::Utc>>()
        .is_ok());
    assert_eq!(api(&app, &token, "POST", &share, consent).await.0, 409);
    let shared = mine().await;
    assert_eq!(shared[0]["contactShared"], true);
    assert_eq!(&shared[0]["contactSharedAt"], grant);
    assert_eq!(shared[0]["revision"], confirmed["revision"]);
    let after = ok(&app, &employer, "GET", &actions, Value::Null).await;
    let grants = after["progress"]["history"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|entry| entry["action"] == "share-contact")
        .collect::<Vec<_>>();
    assert_eq!(grants.len(), 1);
    assert_eq!(&grants[0]["at"], grant);
    assert_eq!(shared[0]["contactRequested"], false);
    assert_eq!(after["contactRequested"], false);
    assert_eq!(after["progress"]["contactRequested"], false);
    assert!(after["candidatePhone"].is_string());
    assert_eq!(
        api(
            &app,
            &token,
            "POST",
            &share,
            json!({"revision":shared[0]["revision"]})
        )
        .await
        .0,
        409
    );
    for _ in 0..2 {
        ok(
            &app,
            &employer,
            "PATCH",
            &decision,
            json!({"decision":"REJECTED"}),
        )
        .await;
    }
    assert_eq!(api(&app, &token, "POST", &share, json!({})).await.0, 409);
    // Delivery records expire before application history. Contact requests
    // and status changes must still open this exact application.
    sqlx::query(
        r#"DELETE FROM outbox_events WHERE "aggregateId"=$1
           AND payload->'data'->>'type' IN ('hiring_progress','hiring_status')"#,
    )
    .bind(request)
    .execute(&state.db)
    .await
    .unwrap();
    let alerts = ok(&app, &token, "GET", "/notifications/inbox", Value::Null).await;
    let contact_alerts = alerts
        .as_array()
        .unwrap()
        .iter()
        .filter(|n| n["type"] == "hiring_progress")
        .collect::<Vec<_>>();
    assert_eq!(contact_alerts.len(), 2);
    for alert in contact_alerts {
        assert_eq!(alert["audience"], "candidate");
        assert_eq!(alert["applicationId"], first["id"]);
    }
    let notices = alerts
        .as_array()
        .unwrap()
        .iter()
        .filter(|n| n["type"] == "hiring_status" && n["applicationId"] == json!(interest))
        .collect::<Vec<_>>();
    assert_eq!(notices.len(), 2);
    assert!(notices
        .iter()
        .any(|n| n["title"].as_str().unwrap().contains("shortlisted")));
    assert!(notices
        .iter()
        .any(|n| n["body"].as_str().unwrap().contains("other opportunities")));
    let history = ok(&app, &token, "GET", invites, Value::Null).await;
    let invite = history
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == json!(interest))
        .unwrap();
    let updated = mine().await;
    assert_eq!(updated.as_array().unwrap().len(), 1);
    assert_eq!(updated[0]["id"], first["id"]);
    assert_eq!(updated[0]["status"], "REJECTED");
    super::offer_restriction::window(&state, candidate, company, "REJECTED").await;
    assert_eq!(updated[0]["candidateStatus"], "REJECTED");
    assert_eq!(updated[0]["canChat"], false);
    assert_eq!(updated[0]["contactRequested"], false);
    assert_eq!(updated[0]["pipelineStage"], "NOT_SELECTED");
    assert_eq!(updated[0]["pipelineStage"], invite["pipelineStage"]);
    assert_eq!(updated[0]["createdAt"], first["createdAt"]);
    assert_eq!(&updated[0]["contactSharedAt"], grant);

    // Accepting an explicit employer invitation uses the same history without
    // creating a board application. The two openings can have identical titles.
    super::offer_restriction::expire(&state, company).await;
    let invited = opening(&state, company, candidate, profile, true).await;
    let invite_id: Uuid = sqlx::query_scalar(
        r#"UPDATE hiring_interests SET progress='{"invited":true,"stage":"INVITED"}'
           WHERE "requestId"=$1 AND "candidateId"=$2 RETURNING id"#,
    )
    .bind(invited)
    .bind(candidate)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(mine().await, updated);
    ok(
        &app,
        &token,
        "POST",
        &format!("/hiring/match/interests/{invite_id}/progress/accept-invite"),
        json!({}),
    )
    .await;
    let both = mine().await;
    super::offer_restriction::window(&state, candidate, company, "INTERESTED").await;
    assert_eq!(both.as_array().unwrap().len(), 2);
    assert_eq!(both[0]["id"], json!(invite_id));
    assert!(both[0]["contactSharedAt"].is_null());
    assert_eq!(both[0]["pipelineStage"], "CHATTING");
    assert_eq!(both[1], updated[0]);
    assert!(both[0].get("progress").is_none());
    assert!(both[0]["jobPostId"].is_null());
    // The two openings have independent threads, even after one was rejected.
    assert_eq!(both[0]["jobChatId"], json!(invite_id));
    assert_eq!(both[1]["jobChatId"], json!(interest));
    let read_only = ok(
        &app,
        &token,
        "GET",
        &format!("/messages/jobs/{interest}"),
        Value::Null,
    )
    .await;
    assert_eq!(read_only["canSend"], false);
    let second = ok(
        &app,
        &employer,
        "GET",
        &format!("/hiring/match/interests/{invite_id}/progress"),
        Value::Null,
    )
    .await;
    assert!(second["candidatePhone"].is_null());
    assert_eq!(second["contactShared"], false);

    // An old application may still be in the tracker or in Invites. Neither
    // side can use it to request or disclose a number past the chat cutoff.
    super::offer_restriction::expire(&state, company).await;
    let expired = opening(&state, company, candidate, profile, true).await;
    let old: Uuid = sqlx::query_scalar(
        r#"UPDATE hiring_interests SET response='INTERESTED',
              "respondedAt"=NOW()-INTERVAL '2161 hours',
              progress='{"stage":"CHATTING","contactRequested":true}'
           WHERE "requestId"=$1 AND "candidateId"=$2 RETURNING id"#,
    )
    .bind(expired)
    .bind(candidate)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let old_path = format!("/hiring/match/interests/{old}/progress");
    let old_view = ok(&app, &token, "GET", &old_path, Value::Null).await;
    assert_eq!(old_view["contactRequested"], false);
    assert!(old_view["jobChatId"].is_null());
    for (actor, action) in [(&employer, "request-contact"), (&token, "share-contact")] {
        let path = format!("{old_path}/{action}");
        let payload = json!({"revision":old_view["revision"]});
        assert_eq!(api(&app, actor, "POST", &path, payload).await.0, 403);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn live_offers_and_board_jobs_share_profile_filters_pagination_and_expiry() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (seeker, token) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = super::direct_employer(&state, owner).await;
    let painter = create_profile(&state, &app, &token, "Painter").await;
    let driver = create_profile(&state, &app, &token, "Car Driver").await;
    let board: Uuid = sqlx::query_scalar(
        r#"INSERT INTO job_posts ("businessId","employerId",title,description,"positionId","jobType","salaryMin","salaryMax",location,"createdAt")
           SELECT $1,$2,"jobType",'Opening',"positionId",'Full Time',15000,22000,"preferredLocation",NOW()-INTERVAL '2 hours'
           FROM job_preferences WHERE id=$3 RETURNING id"#,
    ).bind(company).bind(owner).bind(painter).fetch_one(&state.db).await.unwrap();
    let request = opening(&state, company, seeker, driver, true).await;
    let detail = format!("/hiring/match/offers/{request}");
    let path = "/hiring/jobs/matched?profilesOnly=true&includeOffers=true&sort=new";
    let first = ok(&app, &token, "GET", &format!("{path}&limit=1"), Value::Null).await;
    assert_eq!(first["total"], 2, "{first}");
    assert_eq!(first["items"].as_array().unwrap().len(), 1);
    assert_eq!(first["items"][0]["requestId"], json!(request));
    for id in [driver, painter] {
        let entry = first["profiles"]
            .as_array()
            .unwrap()
            .iter()
            .find(|p| p["id"] == json!(id))
            .unwrap();
        assert_eq!(entry["count"], 1);
    }
    let second = ok(
        &app,
        &token,
        "GET",
        &format!("{path}&limit=1&page=2"),
        Value::Null,
    )
    .await;
    assert_eq!(second["items"][0]["id"], json!(board));
    let filtered = format!("{path}&profileId={driver}");
    let driver_only = ok(&app, &token, "GET", &filtered, Value::Null).await;
    assert_eq!(driver_only["total"], 1);
    assert_eq!(driver_only["allTotal"], 2);
    assert_eq!(driver_only["items"][0]["matchedProfileId"], json!(driver));

    pause(&app, &token, driver, true).await;
    assert_eq!(api(&app, &token, "GET", &detail, Value::Null).await.0, 404);
    let remaining = ok(&app, &token, "GET", path, Value::Null).await;
    assert_eq!(remaining["total"], 1);
    assert_eq!(remaining["items"][0]["id"], json!(board));
    pause(&app, &token, driver, false).await;
    let card = ok(&app, &token, "GET", &detail, Value::Null).await;
    let time =
        |key: &str| chrono::DateTime::parse_from_rfc3339(card[key].as_str().unwrap()).unwrap();
    assert_eq!(
        time("expiresAt") - time("createdAt"),
        chrono::Duration::hours(24)
    );

    // The job's publication time sets the upper bound, even if a later
    // batch just notified the candidate and the scheduler has not run.
    sqlx::query(r#"UPDATE hiring_requests SET "createdAt"=NOW()-INTERVAL '24 hours' WHERE id=$1"#)
        .bind(request)
        .execute(&state.db)
        .await
        .unwrap();
    let ended = opening(&state, company, seeker, driver, true).await;
    sqlx::query(r#"UPDATE hiring_requests SET "deadlineAt"=NOW() WHERE id=$1"#)
        .bind(ended)
        .execute(&state.db)
        .await
        .unwrap();
    let closed = opening(&state, company, seeker, driver, true).await;
    ok(
        &app,
        &employer,
        "POST",
        &format!("/hiring/match/requests/{closed}/close"),
        json!({}),
    )
    .await;
    assert_eq!(
        ok(&app, &token, "GET", &filtered, Value::Null).await["total"],
        0
    );
    for id in [request, ended, closed] {
        let detail = format!("/hiring/match/offers/{id}");
        assert_eq!(api(&app, &token, "GET", &detail, Value::Null).await.0, 404);
        let (status, _) = api(
            &app,
            &token,
            "POST",
            &format!("{detail}/respond"),
            json!({"interested":true}),
        )
        .await;
        assert!((400..500).contains(&status));
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn car_driver_internship_estimate_preserves_course_schedule_and_exact_stipend() {
    use super::admin_dispatch::ok;
    let (state, app) = fixture().await;
    let (_, candidate) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    super::direct_employer(&state, owner).await;
    let mut profile = profile_draft(&state, "Trainee Driver").await;
    let key = profile["positionId"].as_str().unwrap().to_owned();
    sqlx::query(
        r#"INSERT INTO hiring_qualifications (id,label,rank)
       VALUES ($1,'Graduate',4),($1||'-other','Diploma',3)"#,
    )
    .bind(&key)
    .execute(&state.db)
    .await
    .unwrap();
    profile["employmentType"] = json!("INTERN");
    profile["qualificationId"] = json!(key);
    profile["expectedSalary"] = json!(12500.10);
    let details = &mut profile["seekerDetails"];
    details["accountMatching"] = json!(true);
    details["internshipPay"] = json!("PAID");
    details["workSchedules"] = json!(["SHIFT"]);
    details["qualificationMarksBps"] = json!(6900);
    details["qualificationCourseStatus"] = json!("FINAL_YEAR");
    ok(&app, &candidate, "POST", PROFILES, profile).await;
    let mut request = json!({"positionId":key,"locationId":key,"employmentType":"INTERN",
        "salaryMin":12500.10,"salaryMax":12500.10,"salaryPeriod":"MONTHLY",
        "qualificationRequired":true,"qualificationId":key,"minimumMarksBps":6500,
        "qualificationCourseStatus":"FINAL_YEAR","workModes":["ONSITE"],
        "hiringTerms":{"internshipPay":"PAID","workSchedules":["DAY","SHIFT","NIGHT"],
                       "minimumAge":18,"maximumAge":65,"genders":["OTHER"]}});
    check_driver_estimate(&app, &employer, &request, 1).await;
    for (field, value) in [
        ("qualificationId", json!(format!("{key}-other"))),
        ("qualificationCourseStatus", json!("COMPLETED")),
    ] {
        let mut changed = request.clone();
        changed[field] = value;
        check_driver_estimate(&app, &employer, &changed, 0).await;
    }
    request["hiringTerms"]["workSchedules"] = json!(["DAY", "NIGHT"]);
    check_driver_estimate(&app, &employer, &request, 0).await;
    request["hiringTerms"]["workSchedules"] = json!(["SHIFT"]);
    request["salaryMin"] = json!(12500.09);
    request["salaryMax"] = json!(12500.09);
    check_driver_estimate(&app, &employer, &request, 0).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn profile_overview_resolves_saved_labels_for_each_position() {
    let (state, app) = fixture().await;
    let (_, owner) = ready_seeker(&state, &app).await;
    let profile = create_legacy_profile(&state, &app, &owner, "AC Installer").await;
    create_legacy_profile(&state, &app, &owner, "Painter").await;
    let key = Uuid::new_v4().to_string();
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label,icon) VALUES ($2,'HVAC','fan')),
           q AS (INSERT INTO hiring_qualifications (id,label) VALUES ($2,'Diploma')),
           a AS (INSERT INTO hiring_specializations (id,"positionId",label,"isActive")
                 SELECT $2,"positionId",'Installation',false FROM job_preferences WHERE id=$1),
           k AS (INSERT INTO hiring_skills (id,label) VALUES ($2,'Servicing'),($2||'-b','Diagnostics'))
           UPDATE job_preferences SET "sectorId"=$2, "qualificationId"=$2,
              "specializationIds"=$2, "skillIds"=$2||'-b,'||$2 WHERE id=$1"#,
    )
    .bind(profile)
    .bind(key)
    .execute(&state.db)
    .await
    .unwrap();
    let list = super::admin_dispatch::ok(&app, &owner, "GET", PROFILES, Value::Null).await;
    let rows = list.as_array().unwrap();
    assert_eq!(rows.len(), 2);
    let ac = rows
        .iter()
        .find(|p| p["id"] == profile.to_string())
        .unwrap();
    assert_eq!(ac["sectorLabel"], "HVAC");
    assert_eq!(ac["sectorIcon"], "fan");
    assert_eq!(ac["positionLabel"], "AC Installer");
    assert_eq!(ac["qualificationLabel"], "Diploma");
    assert_eq!(ac["specializationLabels"], json!(["Installation"]));
    assert_eq!(ac["skillLabels"], json!(["Diagnostics", "Servicing"]));
    let other = rows.iter().find(|p| p["jobType"] == "Painter").unwrap();
    assert!(other["sectorLabel"].is_null());
    assert_eq!(other["skillLabels"], json!([]));
    assert_eq!(other.get("resumeSizeBytes"), Some(&Value::Null));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn each_position_controls_its_own_matches_and_pending_notifications() {
    let (state, app) = fixture().await;
    let (seeker, owner) = ready_seeker(&state, &app).await;
    let (employer, other) = user(&state).await;
    let company = super::direct_employer(&state, employer).await;
    let painter = create_profile(&state, &app, &owner, "Exterior Painter").await;
    let electrician = create_profile(&state, &app, &owner, "Electrician").await;
    let path = format!("{PROFILES}/{painter}");
    assert_eq!(
        api(&app, &other, "PATCH", &path, json!({"matchingPaused":true}))
            .await
            .0,
        404
    );
    pause(&app, &owner, painter, true).await;
    let (status, edited) = api(
        &app,
        &owner,
        "PATCH",
        &path,
        json!({"expectedSalary":19000}),
    )
    .await;
    assert_eq!(status, 200, "{edited}");
    assert_eq!(edited["matchingPaused"], true);
    // A stale global flag left by an old client must not veto an enabled card.
    sqlx::query(
        r#"INSERT INTO talent_profiles ("userId","profileStatus","jobAlertsEnabled")
           VALUES ($1,'PAUSED',false) ON CONFLICT ("userId")
           DO UPDATE SET "profileStatus"='PAUSED',"jobAlertsEnabled"=false"#,
    )
    .bind(seeker)
    .execute(&state.db)
    .await
    .unwrap();
    opening(&state, company, seeker, painter, false).await;
    let request = opening(&state, company, seeker, electrician, true).await;
    let (status, summary) = api(&app, &owner, "GET", "/talent/profile", Value::Null).await;
    assert_eq!(status, 200, "{summary}");
    assert_eq!(summary["jobAlertsEnabled"], true);
    assert_eq!(summary["profileStatus"], "ACTIVE");

    let (status, result) = api(
        &app,
        &owner,
        "POST",
        &format!("/hiring/match/offers/{request}/saved"),
        json!({}),
    )
    .await;
    assert_eq!(status, 200, "{result}");
    let pending: Value = sqlx::query_scalar(
        r#"SELECT payload || jsonb_build_object('eventId',id) FROM outbox_events
           WHERE "aggregateId"=$1 AND type='marketplace.notify' AND payload->>'userId'=$2"#,
    )
    .bind(request)
    .bind(seeker.to_string())
    .fetch_one(&state.db)
    .await
    .unwrap();
    let reminder: Value = sqlx::query_scalar(
        r#"SELECT payload || jsonb_build_object('eventId',id) FROM outbox_events
           WHERE type='hiring.saved_offer_reminder' AND payload->'data'->>'requestId'=$1"#,
    )
    .bind(request.to_string())
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(saved_offers::offer_is_current(&state, &pending)
        .await
        .unwrap());
    assert!(saved_offers::reminder_is_current(&state, &reminder)
        .await
        .unwrap());

    pause(&app, &owner, electrician, true).await;
    for (method, path, body) in [
        ("PATCH", "/talent/alerts", json!({"enabled":true})),
        ("POST", "/talent/profile", json!({"profileStatus":"ACTIVE"})),
    ] {
        assert_eq!(api(&app, &owner, method, path, body).await.0, 409);
    }
    let (status, summary) = api(&app, &owner, "GET", "/talent/profile", Value::Null).await;
    assert_eq!(status, 200, "{summary}");
    assert_eq!(summary["jobAlertsEnabled"], false);
    assert_eq!(summary["profileStatus"], "PAUSED");
    opening(&state, company, seeker, painter, false).await;
    opening(&state, company, seeker, electrician, false).await;
    pause(&app, &owner, painter, false).await;
    opening(&state, company, seeker, painter, true).await;
    opening(&state, company, seeker, electrician, false).await;
    assert!(!saved_offers::offer_is_current(&state, &pending)
        .await
        .unwrap());
    assert!(!saved_offers::reminder_is_current(&state, &reminder)
        .await
        .unwrap());
    let (status, profiles) = api(&app, &owner, "GET", PROFILES, Value::Null).await;
    assert_eq!(status, 200, "{profiles}");
    let cards = profiles.as_array().unwrap();
    assert_eq!(cards.len(), 2);
    for (id, paused) in [(painter, false), (electrician, true)] {
        assert!(cards
            .iter()
            .any(|p| p["id"] == json!(id) && p["matchingPaused"] == paused));
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn board_matches_and_invites_follow_the_position_not_the_primary_profile() {
    let (state, app) = fixture().await;
    let (seeker, owner) = ready_seeker(&state, &app).await;
    let (employer, recruiter) = user(&state).await;
    let first = create_profile(&state, &app, &owner, "Painter").await;
    let second = create_profile(&state, &app, &owner, "Electrician").await;
    // The old board mirrored only the first profile. A disabled primary
    // must never hide the enabled second position or accept an invitation.
    sqlx::query(
        r#"INSERT INTO talent_profiles ("userId","positionIds","preferredRoles")
           SELECT "userId","positionId","jobType" FROM job_preferences WHERE id=$1
           ON CONFLICT ("userId") DO UPDATE SET "positionIds"=excluded."positionIds",
               "preferredRoles"=excluded."preferredRoles""#,
    )
    .bind(first)
    .execute(&state.db)
    .await
    .unwrap();
    let business = super::direct_employer(&state, employer).await;
    let mut jobs = Vec::new();
    for profile in [first, second] {
        let job: Uuid = sqlx::query_scalar(
            r#"INSERT INTO job_posts ("businessId","employerId",title,description,"positionId","jobType","salaryMin","salaryMax",location)
               SELECT $1,$2,"jobType" || ' ' || $3,'Opening',"positionId",'Full Time',15000,22000,"preferredLocation"
               FROM job_preferences WHERE id=$4 RETURNING id"#,
        ).bind(business).bind(employer).bind(seeker.to_string()).bind(profile)
            .fetch_one(&state.db).await.unwrap();
        jobs.push(job);
    }
    pause(&app, &owner, first, true).await;
    let path = format!("/hiring/jobs/matched?category={seeker}");
    let (status, matches) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(status, 200, "{matches}");
    assert_eq!(matches["total"], 1, "{matches}");
    assert_eq!(matches["items"][0]["id"], json!(jobs[1]));
    for (job, enabled) in [(jobs[0], false), (jobs[1], true)] {
        let path = format!("/hiring/jobs/{job}/matches");
        let (status, candidates) = api(&app, &recruiter, "GET", &path, Value::Null).await;
        assert_eq!(status, 200, "{candidates}");
        let visible = candidates["items"]
            .as_array()
            .unwrap()
            .iter()
            .any(|item| item["candidateId"] == json!(seeker));
        assert_eq!(visible, enabled, "{candidates}");
        let invite = format!("{path}/{seeker}/invite");
        let (status, body) = api(&app, &recruiter, "POST", &invite, json!({})).await;
        assert_eq!(status, if enabled { 200 } else { 409 }, "{body}");
        let notices: i64 = sqlx::query_scalar(
            r#"SELECT count(*) FROM outbox_events WHERE "aggregateId"=$1
               AND payload->>'userId'=$2 AND payload->'data'->>'type'='board_invite'"#,
        )
        .bind(job)
        .bind(seeker.to_string())
        .fetch_one(&state.db)
        .await
        .unwrap();
        assert_eq!(notices, i64::from(enabled));
    }
    // The opaque invitation target cannot be used to start a conversation before consent.
    let (status, body) = api(
        &app,
        &recruiter,
        "POST",
        "/messages",
        json!({"recipientId":seeker,"body":"Interested in joining our team?"}),
    )
    .await;
    assert_eq!(status, 403, "{body}");
    pause(&app, &owner, second, true).await;
    let (status, matches) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(status, 200, "{matches}");
    assert_eq!(matches["total"], 0, "{matches}");
}
