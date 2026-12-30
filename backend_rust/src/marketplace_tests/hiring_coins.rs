//! Real wallet, request, interest and scheduler contracts for packaged hiring.
use super::{
    admin_dispatch::ok, api, availability::ready_seeker, direct_employer, fixture, json, user,
    AppState, Router, Uuid, Value,
};
use crate::matching::poll_for_tests;
use chrono::{DateTime, Duration, Utc};

const REQUESTS: &str = "/hiring/match/requests";

async fn assert_balance(app: &Router, owner: &str, expected: i32) {
    let credit = ok(app, owner, "GET", "/hiring/match/credit", Value::Null).await;
    assert_eq!(credit["availableHiringCoins"], expected, "{credit}");
}

async fn expire(state: &AppState, ids: &[Uuid]) {
    // Advance the request and its responses together, preserving their order.
    sqlx::query(
        r#"WITH due AS (
            UPDATE hiring_requests SET "createdAt"="createdAt"-INTERVAL '25 hours',
                "deadlineAt"="deadlineAt"-INTERVAL '25 hours'
            WHERE id=ANY($1) RETURNING id
        )
        UPDATE hiring_interests SET "respondedAt"="respondedAt"-INTERVAL '25 hours',
            "createdAt"="createdAt"-INTERVAL '25 hours', "updatedAt"="updatedAt"-INTERVAL '25 hours'
        WHERE "requestId" IN (SELECT id FROM due)"#,
    )
    .bind(ids)
    .execute(&state.db)
    .await
    .unwrap();
}

fn card(list: &Value, id: Uuid) -> &Value {
    list.as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == json!(id))
        .expect("missing hiring request")
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_deadline_settles_each_same_position_package_once() {
    let (state, app) = fixture().await;
    let (employer, owner) = user(&state).await;
    let company = direct_employer(&state, employer).await;
    let role = company.to_string();
    let pricing = ok(&app, &owner, "GET", "/hiring/match/pricing", Value::Null).await;
    assert_eq!(pricing["guaranteeHours"], 24);
    assert_eq!(
        pricing["candidatePackages"],
        json!([{"candidates":5,"fee":40},{"candidates":10,"fee":80},{"candidates":15,"fee":120}])
    );
    // Allow all six cases to collect simultaneously on one employer wallet.
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label) VALUES ($1,'Engineering') RETURNING id),
          p AS (INSERT INTO hiring_positions (id,label) VALUES ($1,'Electrical Engineer') RETURNING id),
          q AS (INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Diploma')),
          wallet AS (UPDATE users SET "hiringCreditBalance"=240 WHERE id=$2),
          plan AS (INSERT INTO platform_plan_grants (id,user_id,family,tier,plan_code,capacity,valid_until)
                   VALUES (gen_random_uuid(),$2,'HIRING','STANDARD','hiring_standard',6,NOW()+INTERVAL '30 days'))
        INSERT INTO hiring_sector_positions ("sectorId","positionId") SELECT s.id,p.id FROM s,p"#,
    )
    .bind(&role)
    .bind(employer)
    .execute(&state.db)
    .await
    .unwrap();
    let body = json!({
        "jobType":"Electrical Engineer","businessId":company,"sectorId":role,"positionId":role,
        "workModes":["REMOTE"],"qualificationId":role,"minimumMarksBps":5000,
        "employmentType":"FT","salaryMin":15000,"salaryMax":25000,"salaryPeriod":"MONTHLY",
        "hiringTerms":{"workSchedules":["DAY","SHIFT"],"genders":["OTHER"],"minimumAge":18,"maximumAge":65},
        "candidatePackage":5,"packageTermsAccepted":true,"expectedPackageFee":40
    });
    let mut ids = vec![];
    for n in 0..=5 {
        let created = ok(&app, &owner, "POST", REQUESTS, body.clone()).await;
        let request = &created["request"];
        let id: Uuid = serde_json::from_value(request["id"].clone()).unwrap();
        assert!(!ids.contains(&id));
        ids.push(id);
        let start: DateTime<Utc> = serde_json::from_value(request["createdAt"].clone()).unwrap();
        let deadline: DateTime<Utc> =
            serde_json::from_value(request["deadlineAt"].clone()).unwrap();
        assert_eq!(deadline - start, Duration::hours(24));
        assert_balance(&app, &owner, 240 - (n + 1) * 40).await;
    }

    // Give each request the same eligible candidate pool. Only delivery is simulated.
    let mut candidates = vec![];
    for _ in 0..6 {
        let (id, token) = ready_seeker(&state, &app).await;
        let profile = ok(
            &app,
            &token,
            "POST",
            "/hiring/match/preferences",
            json!({
                "jobType":"Electrical Engineer","positionId":role,"sectorId":role,
                "employmentType":"FT","qualificationId":role,"expectedSalary":20000,
                "seekerDetails":{"accountMatching":true,"profileName":"Electrical Engineer",
                    "locations":[],"workModes":["REMOTE"],"workSchedules":["DAY"],
                    "qualificationMarksBps":5000,"qualificationCourseStatus":"COMPLETED"}
            }),
        )
        .await;
        // The real matcher can still be running. Lock each request before
        // inserting its interest, in the same order as the delivery worker.
        sqlx::query(
            r#"INSERT INTO hiring_interests ("requestId","candidateId","preferenceId","notifiedAt")
               SELECT r.id,$2,$3,NOW() FROM hiring_requests r
               WHERE r.id=ANY($1::uuid[]) ORDER BY r.id FOR KEY SHARE OF r
               ON CONFLICT ("requestId","candidateId") DO NOTHING"#,
        )
        .bind(&ids)
        .bind(id)
        .bind(Uuid::parse_str(profile["id"].as_str().unwrap()).unwrap())
        .execute(&state.db)
        .await
        .unwrap();
        candidates.push(token);
    }
    let respond = |id| format!("/hiring/match/offers/{id}/respond");
    for (n, &id) in ids.iter().enumerate() {
        // Each package reuses the same candidates in a later offer window.
        if n > 1 {
            super::offer_restriction::expire(&state, company).await;
        }
        for candidate in &candidates[..n] {
            ok(
                &app,
                candidate,
                "POST",
                &respond(id),
                json!({"interested":true}),
            )
            .await;
        }
    }
    super::offer_restriction::expire(&state, company).await;
    ok(
        &app,
        &candidates[0],
        "POST",
        &respond(ids[0]),
        json!({"interested":false}),
    )
    .await;
    super::offer_restriction::expire(&state, company).await;
    let reject = async |id: Uuid, candidate: &str| {
        let (status, response) = api(
            &app,
            candidate,
            "POST",
            &respond(id),
            json!({"interested":true}),
        )
        .await;
        assert!(matches!(status, 400 | 409), "{status} {response}");
    };
    reject(ids[3], &candidates[0]).await; // Duplicate.
    reject(ids[5], &candidates[5]).await; // Over capacity.
    let active = ok(&app, &owner, "GET", REQUESTS, Value::Null).await;
    assert_eq!(active.as_array().unwrap().len(), 6);
    for (n, &id) in ids.iter().enumerate() {
        let row = card(&active, id);
        assert_eq!(row["status"], "COLLECTING");
        assert_eq!(row["collectionStatus"], "COLLECTING");
        assert_eq!(row["workModes"], body["workModes"]);
        assert_eq!(
            row["hiringTerms"]["workSchedules"],
            body["hiringTerms"]["workSchedules"]
        );
        assert_eq!(row["interestedCount"], n);
        assert_eq!(row["targetInterested"], 5);
        assert_eq!(row["hiringCoinsReserved"].as_f64(), Some(40.0));
        assert!(row["completedAt"].is_null());
    }
    // No extra responses may slip in between expiration and the scheduler tick.
    expire(&state, &ids[..5]).await;
    reject(ids[3], &candidates[5]).await;
    let (first, second) = tokio::join!(poll_for_tests(&state), poll_for_tests(&state));
    first.unwrap();
    second.unwrap();
    assert_balance(&app, &owner, 120).await;
    let mixed = ok(&app, &owner, "GET", REQUESTS, Value::Null).await;
    assert_eq!(card(&mixed, ids[5])["collectionStatus"], "COLLECTING");
    assert_eq!(card(&mixed, ids[3])["collectionStatus"], "COINS_RETURNED");

    expire(&state, &ids[5..]).await;
    poll_for_tests(&state).await.unwrap();
    poll_for_tests(&state).await.unwrap();
    assert_balance(&app, &owner, 120).await;
    let closed = ok(&app, &owner, "GET", REQUESTS, Value::Null).await;
    assert_eq!(closed.as_array().unwrap().len(), 6);
    for (n, &id) in ids.iter().enumerate() {
        let detail = ok(
            &app,
            &owner,
            "GET",
            &format!("{REQUESTS}/{id}"),
            Value::Null,
        )
        .await;
        for row in [card(&closed, id), &detail] {
            assert_eq!(row["status"], "DELIVERED");
            assert_eq!(row["collectionStatus"], "COINS_RETURNED");
            assert_eq!(row["interestedCount"], n);
            assert_eq!(row["hiringCoinsUsed"].as_f64(), Some((n * 8) as f64));
            assert_eq!(
                row["hiringCoinsReturned"].as_f64(),
                Some((40 - n * 8) as f64)
            );
            assert_eq!(row["completedAt"], row["deadlineAt"]);
            assert!(row["completedAt"].is_string());
        }
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_deadline_history_uses_eligibility_at_cutoff_on_read_and_close() {
    let (state, app) = fixture().await;
    let (employer, owner) = user(&state).await;
    let company = direct_employer(&state, employer).await;
    let mut candidates = vec![];
    for _ in 0..5 {
        candidates.push(user(&state).await.0);
    }
    // One valid response, one pre-cutoff withdrawal, one post-cutoff withdrawal,
    // one response on the exclusive cutoff, and one shared with a previous owner.
    let id = Uuid::new_v4();
    sqlx::query(
        r#"WITH due AS (
            INSERT INTO hiring_requests
                (id,"employerId","businessId","jobType","candidatePackage","targetInterested",
                 "feeAmount","creditApplied","createdAt","deadlineAt")
            VALUES ($1,$2,$3,'Designer',5,5,40,40,NOW()-INTERVAL '25 hours',NOW()-INTERVAL '1 hour')
            RETURNING id, "deadlineAt" AS cutoff
        )
        INSERT INTO hiring_interests ("requestId","candidateId",response,"respondedAt",progress)
        SELECT due.id, candidate, 'INTERESTED',
               CASE WHEN n=4 THEN cutoff ELSE cutoff-INTERVAL '1 hour' END,
               CASE n
                 WHEN 2 THEN jsonb_build_object('stage','WITHDRAWN','withdrawnAt',cutoff-INTERVAL '1 second')
                 WHEN 3 THEN jsonb_build_object('stage','WITHDRAWN','withdrawnAt',cutoff+INTERVAL '1 second')
                 WHEN 5 THEN jsonb_build_object('sharedWith',gen_random_uuid())
                 ELSE '{}'::jsonb
               END
        FROM due CROSS JOIN unnest($4::uuid[]) WITH ORDINALITY AS people(candidate,n)"#,
    )
    .bind(id)
    .bind(employer)
    .bind(company)
    .bind(&candidates)
    .execute(&state.db)
    .await
    .unwrap();
    // Older requests must survive the previous 100-row list cutoff.
    sqlx::query(
        r#"INSERT INTO hiring_requests ("employerId","businessId","jobType","deadlineAt",status)
           SELECT $1,$2,'Designer',NOW(),'CLOSED' FROM generate_series(1,100)"#,
    )
    .bind(employer)
    .bind(company)
    .execute(&state.db)
    .await
    .unwrap();
    let path = format!("{REQUESTS}?businessId={company}");
    let list = ok(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(list.as_array().unwrap().len(), 101);
    let row = card(&list, id);
    assert_eq!(row["interestedCount"], 2);
    assert_eq!(row["hiringCoinsUsed"].as_f64(), Some(16.0));
    assert_eq!(row["hiringCoinsReturned"].as_f64(), Some(24.0));
    assert_balance(&app, &owner, 24).await;

    let close = format!("{REQUESTS}/{id}/close");
    let closed = ok(&app, &owner, "POST", &close, Value::Null).await;
    assert_eq!(closed["interestedCount"], 2);
    assert_eq!(closed["completedAt"], row["completedAt"]);
    assert_eq!(closed["hiringCoinsReturned"], row["hiringCoinsReturned"]);
    assert_eq!(api(&app, &owner, "POST", &close, Value::Null).await.0, 400);
    assert_balance(&app, &owner, 24).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_decisions_preserve_consent_chat_and_settled_coins() {
    let (state, app) = fixture().await;
    let (employer, owner) = user(&state).await;
    let company = direct_employer(&state, employer).await;
    let (first, candidate) = user(&state).await;
    let (second, other) = user(&state).await;
    let (third, _) = user(&state).await;
    let request: Uuid = sqlx::query_scalar(
        r#"INSERT INTO hiring_requests
             ("employerId","businessId","jobType","candidatePackage","targetInterested",
              "feeAmount","creditApplied","deadlineAt")
           VALUES ($1,$2,'Designer',5,5,40,40,NOW()+INTERVAL '24 hours') RETURNING id"#,
    )
    .bind(employer)
    .bind(company)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let interests = [Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4()];
    sqlx::query(
        r#"INSERT INTO hiring_interests (id,"requestId","candidateId",response,"respondedAt")
           SELECT id,$1,person,'INTERESTED',NOW() FROM unnest($2::uuid[],$3::uuid[]) t(id,person)"#,
    )
    .bind(request)
    .bind(&interests[..])
    .bind(&[first, second, third][..])
    .execute(&state.db)
    .await
    .unwrap();
    let decision = |n: usize| format!("/hiring/match/interests/{}/decision", interests[n]);
    let progress = |n: usize| format!("/hiring/match/interests/{}/progress", interests[n]);
    let decide = async |n: usize, code: &str| {
        api(
            &app,
            &owner,
            "PATCH",
            &decision(n),
            json!({"decision":code}),
        )
        .await
        .0
    };
    assert_eq!(decide(0, "SELECTED").await, 400);
    assert_eq!(decide(0, "SHORTLISTED").await, 200);
    assert_eq!(decide(0, "SELECTED").await, 200);
    assert_eq!(decide(0, "SELECTED").await, 200);
    assert_eq!(decide(0, "REJECTED").await, 400);
    assert_eq!(decide(0, "SHORTLISTED").await, 400);
    let chat = ok(&app, &owner, "GET", &progress(0), Value::Null).await;
    assert_eq!(chat["decision"], "SELECTED");
    assert_eq!(chat["pipelineStage"], "SELECTED");
    assert_eq!(chat["canChat"], true);
    assert!(chat["candidatePhone"].is_null());
    let pending = ok(
        &app,
        &owner,
        "POST",
        &format!("{}/request-contact", progress(0)),
        json!({}),
    )
    .await;
    assert_eq!(pending["contactRequested"], true);
    let inbox = ok(&app, &candidate, "GET", "/notifications/inbox", Value::Null).await;
    let notices = inbox.as_array().unwrap();
    assert_eq!(
        notices
            .iter()
            .filter(|n| n["type"] == "hiring_status")
            .count(),
        2
    );
    assert!(notices
        .iter()
        .any(|n| n["title"] == "Contact number requested"
            && n["applicationId"] == json!(interests[0])));

    expire(&state, &[request]).await;
    poll_for_tests(&state).await.unwrap();
    assert_balance(&app, &owner, 16).await;
    // A pending request can still be answered, but selection alone never grants access.
    ok(
        &app,
        &candidate,
        "POST",
        &format!("{}/share-contact", progress(0)),
        json!({"revision":pending["revision"]}),
    )
    .await;
    let shared = ok(&app, &owner, "GET", &progress(0), Value::Null).await;
    assert!(shared["candidatePhone"].is_string());
    assert_eq!(shared["jobChatId"], chat["jobChatId"]);

    // The employer can still manage applicants after settlement. A selected
    // profile no longer accepts new contact requests once collection ends.
    assert_eq!(decide(1, "SHORTLISTED").await, 200);
    assert_eq!(decide(1, "SELECTED").await, 200);
    let contact = format!("{}/request-contact", progress(1));
    assert_eq!(api(&app, &owner, "POST", &contact, json!({})).await.0, 409);
    let history = ok(&app, &other, "GET", "/hiring/my-applications", Value::Null).await;
    assert_eq!(history[0]["pipelineStage"], "SELECTED");
    assert_eq!(history[0]["candidateStatus"], "SHORTLISTED");
    assert_eq!(history[0]["canChat"], true);
    assert_eq!(decide(2, "REJECTED").await, 200);
    assert_eq!(decide(2, "SHORTLISTED").await, 400);
    poll_for_tests(&state).await.unwrap();
    let list = ok(&app, &owner, "GET", REQUESTS, Value::Null).await;
    let row = card(&list, request);
    assert_eq!(row["status"], "DELIVERED");
    assert_eq!(row["interestedCount"], 3);
    assert_eq!(row["hiringCoinsUsed"].as_f64(), Some(24.0));
    assert_eq!(row["hiringCoinsReturned"].as_f64(), Some(16.0));
    assert_balance(&app, &owner, 16).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn hiring_manual_close_settles_unused_package_coins_once() {
    let (state, app) = fixture().await;
    let (employer, owner) = user(&state).await;
    let company = direct_employer(&state, employer).await;
    let (candidate, _) = user(&state).await;
    let id = Uuid::new_v4();
    sqlx::query(
        r#"WITH active AS (
            INSERT INTO hiring_requests
                (id,"employerId","businessId","jobType","candidatePackage","targetInterested",
                 "feeAmount","creditApplied","deadlineAt")
            VALUES ($1,$2,$3,'Designer',10,10,80,80,NOW()+INTERVAL '24 hours') RETURNING id
        )
        INSERT INTO hiring_interests ("requestId","candidateId",response,"respondedAt")
        SELECT id,$4,'INTERESTED',NOW() FROM active"#,
    )
    .bind(id)
    .bind(employer)
    .bind(company)
    .bind(candidate)
    .execute(&state.db)
    .await
    .unwrap();
    let close = format!("{REQUESTS}/{id}/close");
    let (one, two) = tokio::join!(
        api(&app, &owner, "POST", &close, Value::Null),
        api(&app, &owner, "POST", &close, Value::Null)
    );
    let (success, retry) = if one.0 == 200 { (one, two) } else { (two, one) };
    assert_eq!(success.0, 200, "{success:?}");
    assert_eq!(retry.0, 400);
    assert_eq!(success.1["status"], "CLOSED");
    assert_eq!(success.1["collectionStatus"], "COINS_RETURNED");
    assert_eq!(success.1["hiringCoinsUsed"].as_f64(), Some(8.0));
    assert_eq!(success.1["hiringCoinsReturned"].as_f64(), Some(72.0));
    assert_balance(&app, &owner, 72).await;
}
