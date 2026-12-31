//! A company window follows the account across profiles, board jobs and live offers.
use super::{
    admin_dispatch::ok,
    api,
    availability::{create_profile, opening, ready_seeker},
    direct_employer, fixture,
    jobs_feed::{post, profile, same_role},
    json, user, AppState, Uuid, Value,
};
use crate::matching::saved_offers;

const FEED: &str = "/hiring/jobs/matched?profilesOnly=true&includeOffers=true";
const OFFERS: &str = "/hiring/match/offers";
const HISTORY: &str = "/hiring/my-applications";

// Simulate a later offer period only for this fixture's company. Other parallel
// tests keep the default policy and all application and chat timestamps intact.
pub(super) async fn expire(state: &AppState, company: Uuid) {
    sqlx::query(
        "UPDATE hiring_offer_restrictions SET interacted_at=now()-interval '2 months',
          expires_at=now()-interval '1 month' WHERE company_id=$1 AND expires_at>now()",
    )
    .bind(company)
    .execute(&state.db)
    .await
    .unwrap();
}

pub(super) async fn window(
    state: &AppState,
    candidate: Uuid,
    company: Uuid,
    action: &str,
) -> Value {
    let row: Value = sqlx::query_scalar(
        "SELECT to_jsonb(r) FROM hiring_offer_restrictions r
         WHERE candidate_id=$1 AND company_id=$2 AND hiring_offer_restricted($1,$2)",
    )
    .bind(candidate)
    .bind(company)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(row["action"], action);
    assert_eq!(row["duration_unit"], "MONTH");
    assert_eq!(row["duration_value"], 1);
    row
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn board_interest_hides_other_positions_and_pending_alerts_only_for_this_pair() {
    let (state, app) = fixture().await;
    let (candidate, token) = ready_seeker(&state, &app).await;
    let (second, second_token) = user(&state).await;
    let (owner, employer) = user(&state).await;
    let company = direct_employer(&state, owner).await;
    // direct_employer gives both businesses the same display name.
    let other_company = direct_employer(&state, user(&state).await.0).await;
    // Legacy jobs without a position ID can match by title across fixtures.
    let driver = create_profile(&state, &app, &token, &format!("Driver {candidate}")).await;
    let role = profile(
        &state,
        candidate,
        &format!("Electrician {candidate}"),
        "Wiring",
    )
    .await;
    same_role(&state, second, role).await;
    let applied = post(&state, company, role, 1).await;
    let pending = post(&state, company, role, 1).await;
    let other = post(&state, other_company, role, 1).await;
    let invite = format!("/hiring/jobs/{pending}/matches/{candidate}/invite");
    ok(&app, &employer, "POST", &invite, json!({})).await;
    let live = opening(&state, company, candidate, driver, true).await;
    let detail = format!("{OFFERS}/{live}");
    ok(&app, &token, "POST", &format!("{detail}/saved"), json!({})).await;
    let reminder: Value = sqlx::query_scalar(
        r#"SELECT payload || jsonb_build_object('eventId',id) FROM outbox_events
            WHERE type='hiring.saved_offer_reminder' AND payload->'data'->>'requestId'=$1"#,
    )
    .bind(live.to_string())
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(saved_offers::reminder_is_current(&state, &reminder)
        .await
        .unwrap());
    let get = async |path: &str| ok(&app, &token, "GET", path, Value::Null).await;
    let all = get(FEED).await;
    assert_eq!(all["total"], 4, "{all}");
    assert_eq!(get(OFFERS).await.as_array().unwrap().len(), 2);
    let initial_inbox = get("/notifications/inbox").await;
    let notices = initial_inbox.as_array().unwrap();
    assert!(notices
        .iter()
        .any(|n| n["type"] == "board_invite" && n["jobId"] == json!(pending)));
    assert!(notices.iter().any(|n| n["requestId"] == json!(live)));
    let path = format!("/hiring/jobs/{applied}/interest");
    let submitted = ok(&app, &token, "POST", &path, json!({"profileId":role})).await;
    let original = window(&state, candidate, company, "INTERESTED").await;
    let history = get(HISTORY).await;
    assert_eq!(history[0]["id"], submitted["id"]);
    let timestamp =
        |value: &Value| chrono::DateTime::parse_from_rfc3339(value.as_str().unwrap()).unwrap();
    assert_eq!(
        timestamp(&history[0]["createdAt"]),
        timestamp(&original["interacted_at"])
    );
    let feed = get(FEED).await;
    assert_eq!(feed["total"], 1, "{feed}");
    assert_eq!(feed["items"][0]["id"], json!(other));
    assert_eq!(get(&format!("{FEED}&savedOnly=true")).await["total"], 0);
    assert_eq!(get(OFFERS).await, json!([]));
    assert_eq!(
        ok(&app, &second_token, "GET", FEED, Value::Null).await["total"],
        3
    );
    let inbox = get("/notifications/inbox").await;
    assert!(
        inbox
            .as_array()
            .unwrap()
            .iter()
            .all(|n| n["requestId"] != json!(live) && n["type"] != "board_invite"),
        "{inbox}"
    );
    assert!(!saved_offers::reminder_is_current(&state, &reminder)
        .await
        .unwrap());
    // An older card can still be open on a disconnected second device.
    let bookmark = "/talent/saved-jobs/toggle";
    let (status, _) = api(&app, &token, "POST", bookmark, json!({"jobId":pending})).await;
    assert_eq!(status, 404);
    let saved = ok(&app, &token, "POST", bookmark, json!({"jobId":other})).await;
    assert_eq!(saved["savedJobIds"], json!([other]));
    let saved_feed = get(&format!("{FEED}&savedOnly=true")).await;
    assert_eq!(saved_feed["total"], 1);
    assert_eq!(saved_feed["items"][0]["id"], json!(other));
    opening(&state, company, candidate, driver, false).await;
    for (method, url, body) in [
        ("GET", detail.clone(), Value::Null),
        ("POST", format!("{detail}/saved"), json!({})),
        ("GET", format!("/hiring/jobs/{pending}"), Value::Null),
        (
            "POST",
            format!("{detail}/respond"),
            json!({"interested":true}),
        ),
        (
            "POST",
            format!("/hiring/jobs/{pending}/interest"),
            json!({"profileId":role}),
        ),
    ] {
        let (status, value) = api(&app, &token, method, &url, body).await;
        assert!(
            (400..500).contains(&status),
            "{method} {url}: {status} {value}"
        );
    }
    assert_eq!(get(HISTORY).await, history);
    assert_eq!(
        window(&state, candidate, company, "INTERESTED").await,
        original
    );
    expire(&state, company).await;
    opening(&state, company, candidate, driver, true).await;
    assert_eq!(get(HISTORY).await, history);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn concurrent_submissions_to_one_company_can_create_only_one_application() {
    let (state, app) = fixture().await;
    let (candidate, token) = ready_seeker(&state, &app).await;
    let company = direct_employer(&state, user(&state).await.0).await;
    let driver = create_profile(&state, &app, &token, "Car Driver").await;
    let role = profile(&state, candidate, "Painter", "Painting").await;
    let job = post(&state, company, role, 1).await;
    let live = opening(&state, company, candidate, driver, true).await;
    let board_path = format!("/hiring/jobs/{job}/interest");
    let live_path = format!("{OFFERS}/{live}/respond");
    let (board, offer) = tokio::join!(
        api(&app, &token, "POST", &board_path, json!({"profileId":role})),
        api(&app, &token, "POST", &live_path, json!({"interested":true}))
    );
    assert!(
        matches!((board.0, offer.0), (200, 400..=499) | (400..=499, 200)),
        "board={board:?} live={offer:?}"
    );
    let history = ok(&app, &token, "GET", HISTORY, Value::Null).await;
    assert_eq!(history.as_array().unwrap().len(), 1);
    window(&state, candidate, company, "INTERESTED").await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn live_decisions_refresh_a_window_once_and_keep_the_application() {
    let (state, app) = fixture().await;
    let (candidate, token) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = direct_employer(&state, owner).await;
    let profile = create_profile(&state, &app, &token, "Engineer").await;
    for accepted in [false, true] {
        let job = opening(&state, company, candidate, profile, true).await;
        let response = ok(
            &app,
            &token,
            "POST",
            &format!("{OFFERS}/{job}/respond"),
            json!({"interested":accepted}),
        )
        .await;
        if !accepted {
            window(&state, candidate, company, "REJECTED").await;
            opening(&state, company, candidate, profile, false).await;
            expire(&state, company).await;
            continue;
        }
        let id = response["applicationId"].as_str().unwrap();
        let path = format!("/hiring/match/interests/{id}/decision");
        window(&state, candidate, company, "INTERESTED").await;
        for action in ["SHORTLISTED", "SELECTED"] {
            expire(&state, company).await;
            let payload = json!({"decision":action});
            ok(&app, &employer, "PATCH", &path, payload.clone()).await;
            let first = window(&state, candidate, company, action).await;
            ok(&app, &employer, "PATCH", &path, payload).await;
            assert_eq!(first, window(&state, candidate, company, action).await);
            let history = ok(&app, &token, "GET", HISTORY, Value::Null).await;
            assert_eq!(history.as_array().unwrap().len(), 1);
            assert_eq!(history[0]["id"], id);
        }
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn offer_settings_snapshot_calendar_units_and_disabling_are_transactional() {
    let (state, _) = fixture().await;
    let candidate = user(&state).await.0;
    let other = user(&state).await.0;
    let company = direct_employer(&state, user(&state).await.0).await;
    // Change the singleton only inside a rollback so concurrent HTTP tests
    // always observe the committed default. Use local month and leap-day edges.
    let mut tx = state.db.begin().await.unwrap();
    for (unit, value, start, end) in [
        (
            "DAY",
            15,
            "2032-01-05 00:05+05:30",
            "2032-01-20 00:05+05:30",
        ),
        (
            "MONTH",
            1,
            "2032-01-31 00:05+05:30",
            "2032-02-29 00:05+05:30",
        ),
        (
            "YEAR",
            1,
            "2032-02-29 00:05+05:30",
            "2033-02-28 00:05+05:30",
        ),
    ] {
        sqlx::query("UPDATE hiring_offer_settings SET duration_unit=$1,duration_value=$2")
            .bind(unit)
            .bind(value)
            .execute(&mut *tx)
            .await
            .unwrap();
        sqlx::query(
            "SELECT record_hiring_offer_restriction($1,$2,'INTERESTED',$3::text::timestamptz)",
        )
        .bind(candidate)
        .bind(company)
        .bind(start)
        .execute(&mut *tx)
        .await
        .unwrap();
        let exact: bool = sqlx::query_scalar(
            "SELECT expires_at=$3::text::timestamptz AND duration_value=$4 AND duration_unit=$5
               FROM hiring_offer_restrictions WHERE candidate_id=$1 AND company_id=$2",
        )
        .bind(candidate)
        .bind(company)
        .bind(end)
        .bind(value)
        .bind(unit)
        .fetch_one(&mut *tx)
        .await
        .unwrap();
        assert!(exact, "{unit} {value}");
    }
    sqlx::query("UPDATE hiring_offer_settings SET duration_unit='DAY',duration_value=1")
        .execute(&mut *tx)
        .await
        .unwrap();
    sqlx::query(
        "SELECT record_hiring_offer_restriction($1,$2,'SHORTLISTED','2032-03-01 00:05+05:30')",
    )
    .bind(candidate)
    .bind(company)
    .execute(&mut *tx)
    .await
    .unwrap();
    sqlx::query("UPDATE hiring_offer_settings SET enabled=false")
        .execute(&mut *tx)
        .await
        .unwrap();
    for person in [candidate, other] {
        sqlx::query(
            "SELECT record_hiring_offer_restriction($1,$2,'REJECTED','2034-01-01 00:00+05:30')",
        )
        .bind(person)
        .bind(company)
        .execute(&mut *tx)
        .await
        .unwrap();
    }
    let preserved: bool = sqlx::query_scalar(
        "SELECT expires_at='2033-02-28 00:05+05:30'::timestamptz AND action='INTERESTED'
         AND hiring_offer_restricted($1,$2) AND NOT hiring_offer_restricted($3,$2)
         FROM hiring_offer_restrictions WHERE candidate_id=$1 AND company_id=$2",
    )
    .bind(candidate)
    .bind(company)
    .bind(other)
    .fetch_one(&mut *tx)
    .await
    .unwrap();
    assert!(preserved);
    tx.rollback().await.unwrap();
}
