//! Exercise admin writes and the same Home feed and events used by the mobile app.
use super::{
    api, fixture, json, sign_access, to_bytes, user, AppState, Body, JwtClaims, Request, Router,
    ServiceExt, Uuid, Value,
};
use base64::{engine::general_purpose::STANDARD, Engine};
use chrono::{Duration, NaiveDate, Utc};

const ADMIN: &str = "/advertisements/admin";
const LOCATIONS: &str = "/advertisements/locations";
const FEED: &str = "/advertisements/feed";

fn staff(state: &AppState, page: &str) -> String {
    sign_access(
        state,
        &JwtClaims {
            sub: "env-admin".into(),
            role: Some("ADMIN".into()),
            staffRole: Some("OPERATOR".into()),
            pages: vec![page.into()],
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

fn png() -> Vec<u8> {
    STANDARD.decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=").unwrap()
}

fn today() -> NaiveDate {
    (Utc::now() + Duration::minutes(330)).date_naive()
}

fn campaign(priority: u16, targets: Value) -> Value {
    json!({
        "title": format!("Campaign {}", Uuid::new_v4()), "description":"Test promotion",
        "redirectUrl":"https://example.org/offer", "startDate":today(), "endDate":today(),
        "priority":priority, "isActive":true, "allStates":targets == json!([]), "targets":targets,
    })
}

async fn save(
    app: &Router,
    token: &str,
    id: Option<&str>,
    data: &Value,
    image: Option<&[u8]>,
    expected: u16,
) -> Value {
    let (method, path) = match id {
        Some(id) => ("PUT", format!("{ADMIN}/{id}")),
        None => ("POST", ADMIN.to_owned()),
    };
    let mut body =
        format!("--test\r\nContent-Disposition: form-data; name=\"data\"\r\n\r\n{data}\r\n")
            .into_bytes();
    if let Some(bytes) = image {
        body.extend_from_slice(b"--test\r\nContent-Disposition: form-data; name=\"file\"; filename=\"poster.png\"\r\nContent-Type: image/png\r\n\r\n");
        body.extend_from_slice(bytes);
        body.extend_from_slice(b"\r\n");
    }
    body.extend_from_slice(b"--test--\r\n");
    let request = Request::builder()
        .method(method)
        .uri(&path)
        .header("authorization", format!("Bearer {token}"))
        .header("content-type", "multipart/form-data; boundary=test")
        .body(Body::from(body))
        .unwrap();
    let response = app.clone().oneshot(request).await.unwrap();
    if let Some(error) = response.extensions().get::<crate::error::ApiFailureLog>() {
        eprintln!("{method} {path}: {error:?}");
    }
    let status = response.status().as_u16();
    let bytes = to_bytes(response.into_body(), 1024 * 1024).await.unwrap();
    assert_eq!(status, expected, "{method} {path}: {bytes:?}");
    serde_json::from_slice(&bytes).unwrap_or_default()
}

async fn create(app: &Router, admin: &str, data: &Value) -> String {
    save(app, admin, None, data, Some(&png()), 200).await["id"]
        .as_str()
        .unwrap()
        .to_owned()
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    let (status, data) = api(app, token, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{path}: {data}");
    data
}

fn find<'a>(rows: &'a Value, id: &str) -> &'a Value {
    rows.as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == id)
        .unwrap_or_else(|| panic!("{id} missing in {rows}"))
}

// Contracts share a database. Assert order and multiplicity only for the IDs this test wrote.
fn shown<'a>(feed: &'a Value, ids: &[&str]) -> Vec<&'a str> {
    feed["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| row["id"].as_str().unwrap())
        .filter(|id| ids.contains(id))
        .collect()
}

// Two districts with one place each, and a service city covering the first place.
struct Region {
    id: String,
    first: String,
    second: String,
    city: Uuid,
}

impl Region {
    async fn seed(state: &AppState) -> Self {
        let id = Uuid::new_v4().simple().to_string();
        let first = format!("a{id}");
        let second = format!("b{id}");
        let city = Uuid::new_v4();
        sqlx::query(
            r#"WITH places AS (
                INSERT INTO hiring_locations (id,kind,name,"parentId","stateId","stateName",
                    "districtId","districtName",lat,lng)
                VALUES ($1,'STATE',$1,NULL,$1,$1,NULL,'',NULL,NULL),
                       ($2,'DISTRICT',$2,$1,$1,$1,$2,$2,NULL,NULL),
                       ($3,'DISTRICT',$3,$1,$1,$1,$3,$3,NULL,NULL),
                       ('p'||$2,'PLACE','p'||$2,$2,$1,$1,$2,$2,10,76),
                       ('p'||$3,'PLACE','p'||$3,$3,$1,$1,$3,$3,11,77)
            )
            INSERT INTO cities (id,name,state,lat,lng,"isActive") VALUES ($4,'p'||$2,$1,10,76,true)"#,
        )
        .bind(&id).bind(&first).bind(&second).bind(city)
        .execute(&state.db).await.unwrap();
        Self {
            id,
            first,
            second,
            city,
        }
    }

    fn target(&self, districts: &[&str]) -> Value {
        json!({"stateId":self.id,"districtIds":districts})
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn admin_permission_and_campaign_validation() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let admin = staff(&state, "advertisements");
    let other = staff(&state, "cities");
    let data = campaign(10, json!([]));
    assert!(crate::auth::admin_portal_pages()
        .iter()
        .any(|page| page == "advertisements"));
    for path in [FEED, ADMIN, LOCATIONS] {
        assert_eq!(api(&app, "", "GET", path, Value::Null).await.0, 401);
    }
    for token in [&customer, &other] {
        for path in [ADMIN, LOCATIONS] {
            assert_eq!(api(&app, token, "GET", path, Value::Null).await.0, 403);
        }
        save(&app, token, None, &data, Some(&png()), 403).await;
    }
    save(&app, &admin, None, &data, None, 400).await;
    save(&app, &admin, None, &data, Some(b"forged png"), 400).await;
    let a = Region::seed(&state).await;
    let b = Region::seed(&state).await;
    for invalid in [
        json!({"title":"  "}),
        json!({"redirectUrl":"javascript:alert(1)"}),
        json!({"startDate":today()+Duration::days(2)}),
        json!({"priority":10000}),
        json!({"allStates":false}),
        json!({"allStates":false,"targets":[a.target(&[&b.first])]}),
        json!({"allStates":false,"targets":[a.target(&["unknown"])]}),
    ] {
        let mut body = data.clone();
        body.as_object_mut()
            .unwrap()
            .extend(invalid.as_object().unwrap().clone());
        save(&app, &admin, None, &body, Some(&png()), 400).await;
    }
    let rows = get(&app, &admin, ADMIN).await;
    assert!(!rows
        .as_array()
        .unwrap()
        .iter()
        .any(|row| row["title"] == data["title"]));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn master_targets_use_selected_then_registered_location_once_per_ad() {
    let (state, app) = fixture().await;
    let (uid, customer) = user(&state).await;
    let admin = staff(&state, "advertisements");
    let a = Region::seed(&state).await;
    let b = Region::seed(&state).await;
    let locations = get(&app, &admin, LOCATIONS).await;
    for area in [&a, &b] {
        let districts = &find(&locations, &area.id)["districts"];
        assert_eq!(districts.as_array().unwrap().len(), 2);
        assert_eq!(find(districts, &area.first)["name"], area.first);
    }
    sqlx::query(
        r#"INSERT INTO addresses ("userId",label,line,"locationId") VALUES ($1,'Home','Home',$2)"#,
    )
    .bind(uid)
    .bind(format!("p{}", a.first))
    .execute(&state.db)
    .await
    .unwrap();
    let global = create(&app, &admin, &campaign(1, json!([]))).await;
    let mut mixed = campaign(
        5,
        json!([a.target(&[]), a.target(&[&a.first]), b.target(&[&b.second])]),
    );
    let broad = create(&app, &admin, &mixed).await;
    let narrow = create(
        &app,
        &admin,
        &campaign(
            10,
            json!([a.target(&[&a.first, &a.first]), b.target(&[&b.first]),]),
        ),
    )
    .await;
    let ids = [narrow.as_str(), broad.as_str(), global.as_str()];
    for (query, expected) in [
        (String::new(), ids.to_vec()),
        (format!("?cityId={}", a.city), ids.to_vec()),
        (
            format!("?locationId=p{}&selected=true", a.second),
            vec![ids[1], ids[2]],
        ),
        (format!("?locationId=p{}", b.first), vec![ids[0], ids[2]]),
        (format!("?locationId=p{}", b.second), vec![ids[1], ids[2]]),
        ("?selected=true".into(), vec![ids[2]]),
    ] {
        let feed = get(&app, &customer, &format!("{FEED}{query}")).await;
        assert_eq!(shown(&feed, &ids), expected, "{query}");
    }
    // An ambiguous city match must not leak either district or silently use Home.
    sqlx::query(r#"INSERT INTO hiring_location_aliases ("locationId", alias) VALUES ($1,$2)"#)
        .bind(format!("p{}", a.second))
        .bind(format!("p{}", a.first))
        .execute(&state.db)
        .await
        .unwrap();
    let feed = get(&app, &customer, &format!("{FEED}?cityId={}", a.city)).await;
    assert_eq!(shown(&feed, &ids), [global.as_str()]);

    mixed["targets"] = json!([b.target(&[&b.first, &b.second])]);
    mixed["title"] = json!("Updated promotion");
    let updated = save(&app, &admin, Some(&broad), &mixed, None, 200).await;
    assert_eq!(updated["id"], broad);
    let rows = get(&app, &admin, ADMIN).await;
    let districts = find(&rows, &broad)["targets"][0]["districtIds"]
        .as_array()
        .unwrap();
    assert_eq!(districts.len(), 2);
    assert!(districts.contains(&json!(b.first)) && districts.contains(&json!(b.second)));
    let feed = get(&app, &customer, FEED).await;
    assert_eq!(shown(&feed, &ids), [ids[0], ids[2]]);
    let feed = get(&app, &customer, &format!("{FEED}?cityId={}", b.city)).await;
    assert_eq!(shown(&feed, &ids), ids);
    assert_eq!(find(&feed["items"], &broad)["title"], mixed["title"]);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn dates_are_inclusive_in_india_and_status_changes_take_effect_immediately() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let admin = staff(&state, "advertisements");
    let other = staff(&state, "workers");
    let data = campaign(1, json!([]));
    let id = create(&app, &admin, &data).await;
    let path = format!("{ADMIN}/{id}/status");
    save(&app, &other, Some(&id), &data, None, 403).await;
    assert_eq!(
        api(&app, &other, "PATCH", &path, json!({"isActive":false}))
            .await
            .0,
        403
    );
    let mut ids = vec![id.as_str()];
    let mut inactive = Vec::new();
    for (offset, status) in [(-1, "expired"), (1, "scheduled")] {
        let mut ad = campaign(20, json!([]));
        let day = json!(today() + Duration::days(offset));
        ad["startDate"] = day.clone();
        ad["endDate"] = day;
        let key = create(&app, &admin, &ad).await;
        assert_eq!(
            find(&get(&app, &admin, ADMIN).await, &key)["status"],
            status
        );
        inactive.push(key);
    }
    ids.extend(inactive.iter().map(String::as_str));
    for (active, status) in [(false, "disabled"), (true, "active")] {
        let (code, result) = api(&app, &admin, "PATCH", &path, json!({"isActive":active})).await;
        assert_eq!(code, 200, "{result}");
        assert_eq!(find(&get(&app, &admin, ADMIN).await, &id)["status"], status);
        let feed = get(&app, &customer, FEED).await;
        assert_eq!(shown(&feed, &ids), &ids[..usize::from(active)]);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn poster_and_view_events_are_bound_to_eligible_impressions() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let (_, other) = user(&state).await;
    let admin = staff(&state, "advertisements");
    let area = Region::seed(&state).await;
    let mut data = campaign(1, json!([area.target(&[&area.first])]));
    let id = create(&app, &admin, &data).await;
    let location = format!("p{}", area.first);
    let feed = get(&app, &customer, &format!("{FEED}?locationId={location}")).await;
    let item = find(&feed["items"], &id);
    assert!(feed["refreshAt"].is_string());
    assert_eq!(item["redirectUrl"], data["redirectUrl"]);
    let expiry = chrono::DateTime::parse_from_rfc3339(item["expiresAt"].as_str().unwrap()).unwrap();
    assert_eq!(expiry.naive_utc(), today().and_hms_opt(18, 30, 0).unwrap());
    let request = Request::get(item["posterUrl"].as_str().unwrap())
        .body(Body::empty())
        .unwrap();
    let response = app.clone().oneshot(request).await.unwrap();
    assert_eq!(response.status(), 200);
    assert_eq!(response.headers()["content-type"], "image/png");
    assert_eq!(
        to_bytes(response.into_body(), 1024).await.unwrap().as_ref(),
        png()
    );
    let path = format!("/advertisements/{id}/events");
    let click = json!({"viewId":item["viewId"], "kind":"click","locationId":location});
    assert_eq!(api(&app, "", "POST", &path, click.clone()).await.0, 401);
    assert_eq!(api(&app, &other, "POST", &path, click.clone()).await.0, 400);
    let mut wrong = click.clone();
    wrong["locationId"] = json!(format!("p{}", area.second));
    assert_eq!(api(&app, &customer, "POST", &path, wrong).await.0, 400);
    let rows = get(&app, &admin, ADMIN).await;
    assert_eq!(find(&rows, &id)["impressions"], 0);
    assert_eq!(find(&rows, &id)["clicks"], 0);
    // A tap can reach the server before its impression. Replays count only once.
    for kind in ["click", "click", "impression", "impression"] {
        let mut event = click.clone();
        event["kind"] = json!(kind);
        let (status, result) = api(&app, &customer, "POST", &path, event).await;
        assert_eq!(status, 200, "{result}");
    }
    let rows = get(&app, &admin, ADMIN).await;
    assert_eq!(find(&rows, &id)["impressions"], 1);
    assert_eq!(find(&rows, &id)["clicks"], 1);
    let second = get(&app, &other, &format!("{FEED}?locationId={location}")).await;
    let impression = json!({"viewId":find(&second["items"],&id)["viewId"],
        "kind":"impression","locationId":location});
    assert_eq!(api(&app, &other, "POST", &path, impression).await.0, 200);
    let rows = get(&app, &admin, ADMIN).await;
    assert_eq!(find(&rows, &id)["impressions"], 2);
    assert_eq!(find(&rows, &id)["clicks"], 1);
    data["redirectUrl"] = Value::Null;
    save(&app, &admin, Some(&id), &data, None, 200).await;
    let feed = get(&app, &customer, &format!("{FEED}?locationId={location}")).await;
    let mut event = click;
    event["viewId"] = find(&feed["items"], &id)["viewId"].clone();
    assert_eq!(api(&app, &customer, "POST", &path, event).await.0, 400);
}
