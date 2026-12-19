use super::{api, fixture, json, user, AppState, Router, Uuid, Value};
use crate::matching::{saved_offers, send_batch_for_tests};

const PROFILES: &str = "/hiring/match/preferences";

async fn create_profile(state: &AppState, app: &Router, token: &str, role: &str) -> Uuid {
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
        json!({"jobType":role, "positionId":position, "expectedSalary":18000}),
    )
    .await;
    assert_eq!(status, 200, "{profile}");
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
async fn opening(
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

async fn ready_seeker(state: &AppState, app: &Router) -> (Uuid, String) {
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
            r#"INSERT INTO job_posts ("businessId","employerId",title,description,"positionId","jobType","salaryMin","salaryMax")
               SELECT $1,$2,"jobType" || ' ' || $3,'Opening',"positionId",'Full Time',15000,22000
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
