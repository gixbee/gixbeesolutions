use super::{api, fixture, user};
use serde_json::{json, Value};
use uuid::Uuid;

#[tokio::test]
#[ignore = "Requires the isolated marketplace and hall PostgreSQL schemas"]
async fn hall_operators_are_scoped_to_active_assignments_and_revoked_immediately() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (operator_id, operator) = user(&state).await;
    let venue = Uuid::new_v4();
    let other = Uuid::new_v4();
    let first = Uuid::new_v4();
    let second = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO businesses (id, "ownerId", name, type, location, status, "serviceType")
           VALUES ($1, $3, 'Venue', 'SERVICE', 'Kochi', 'VERIFIED', 'HALL'),
                  ($2, $3, 'Other venue', 'SERVICE', 'Kochi', 'VERIFIED', 'HALL')"#,
    )
    .bind(venue)
    .bind(other)
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO business_halls (id, "businessId", "hallNumber", name)
           VALUES ($1, $3, 1, 'Main hall'), ($2, $3, 2, 'Second hall')"#,
    )
    .bind(first)
    .bind(second)
    .bind(venue)
    .execute(&state.db)
    .await
    .unwrap();

    let base = format!("/businesses/{venue}");
    let hall = format!("{base}/halls/{first}");
    let members = format!("{hall}/operators");
    let mine = "/businesses/my-operator-access";
    let (status, body) = api(
        &app,
        &owner,
        "POST",
        &members,
        json!({"userId":operator_id}),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    let (status, body) = api(&app, &operator, "GET", mine, Value::Null).await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body.as_array().unwrap().len(), 1);
    assert_eq!(body[0]["hallId"], json!(first));
    assert_eq!(body[0]["businessId"], json!(venue));
    assert_eq!(body[0]["hallName"], "Main hall");

    let query = "calendar?from=2030-01-01T00:00:00Z&to=2030-02-01T00:00:00Z";
    for path in [query, "enquiries"] {
        for (scope, token, expected) in [
            (hall.clone(), &operator, 200),
            (format!("{base}/halls/{second}"), &operator, 403),
            (format!("/businesses/{other}/halls/{first}"), &owner, 404),
        ] {
            let url = format!("{scope}/{path}");
            let (status, body) = api(&app, token, "GET", &url, Value::Null).await;
            assert_eq!(status, expected, "{url}: {body}");
        }
    }
    for (method, url) in [
        ("DELETE", hall.clone()),
        ("PUT", format!("{hall}/package")),
        ("DELETE", format!("{hall}/media/{}", Uuid::new_v4())),
        ("GET", members.clone()),
        ("GET", format!("{base}/hall-enquiries")),
    ] {
        let (status, body) = api(&app, &operator, method, &url, json!({})).await;
        assert_eq!(status, 403, "{method} {url}: {body}");
    }

    let interval = json!({"startAt":"2030-01-05T09:00:00Z","endAt":"2030-01-05T14:00:00Z"});
    let blocks = format!("{hall}/blocks");
    let (status, block) = api(&app, &operator, "POST", &blocks, interval.clone()).await;
    assert_eq!(status, 200, "{block}");
    let release = format!("{base}/blocks/{}/release", block["id"].as_str().unwrap());
    let (status, body) = api(
        &app,
        &owner,
        "DELETE",
        &format!("{members}/{operator_id}"),
        Value::Null,
    )
    .await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(
        api(&app, &operator, "GET", mine, Value::Null).await,
        (200, json!([]))
    );
    for (method, url, payload) in [
        ("GET", format!("{hall}/{query}"), Value::Null),
        ("GET", format!("{hall}/enquiries"), Value::Null),
        ("POST", blocks, interval),
        ("POST", release.clone(), Value::Null),
    ] {
        let (status, body) = api(&app, &operator, method, &url, payload).await;
        assert_eq!(status, 403, "{method} {url}: {body}");
    }
    assert_eq!(
        api(&app, &owner, "POST", &release, Value::Null).await.0,
        200
    );
}
