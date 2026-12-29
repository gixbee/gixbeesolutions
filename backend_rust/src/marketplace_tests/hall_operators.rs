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

    super::service_subscriptions::paid(&state, venue, "STARTER").await;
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

#[tokio::test]
#[ignore = "Requires the isolated marketplace and hall PostgreSQL schemas"]
async fn hall_direct_routes_recheck_verification_for_existing_halls_and_assignments() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (operator_id, operator) = user(&state).await;
    let (customer_id, customer) = user(&state).await;
    // A secondary hall service must receive the same checks as a primary hall.
    let venue: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,type,location,status,"serviceType","eventServices")
           VALUES ($1,'Event venue','SERVICE','Kochi','VERIFIED','PHOTOGRAPHY','["PHOTOGRAPHY","HALL"]')
           RETURNING id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let id: Uuid = sqlx::query_scalar(
        r#"INSERT INTO business_halls ("businessId","hallNumber",name)
           VALUES ($1,1,'Main') RETURNING id"#,
    )
    .bind(venue)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let (request, plan): (Uuid, Uuid) = sqlx::query_as(
        r#"WITH plan AS (
             INSERT INTO event_plans ("customerId","eventType","startTime","endTime","guestCount",location,services)
             VALUES ($1,'Wedding',NOW()+INTERVAL '3 days',NOW()+INTERVAL '4 days',60,'Kochi','["HALL"]')
             RETURNING id
           ), quote AS (
             INSERT INTO event_quotes ("planId","businessId","serviceType",amount,inclusions,
               "cancellationTerms",status,"expiresAt")
             SELECT id,$2,'HALL',1000,'Main','Full refund','OFFERED',NOW()+INTERVAL '1 day'
             FROM plan
           )
           INSERT INTO hall_enquiries (id,"eventPlanId","businessId",status)
           SELECT gen_random_uuid(),id,$2,'PENDING_OWNER' FROM plan RETURNING id,"eventPlanId""#,
    )
    .bind(customer_id)
    .bind(venue)
    .fetch_one(&state.db)
    .await
    .unwrap();

    super::service_subscriptions::paid(&state, venue, "STARTER").await;
    let base = format!("/businesses/{venue}");
    let hall = format!("{base}/halls/{id}");
    let requests = format!("{base}/hall-enquiries");
    let approve = format!("{requests}/{request}/owner-approve");
    let calendar = format!("{hall}/calendar?from=2030-01-01T00:00:00Z&to=2030-02-01T00:00:00Z");
    let add = json!({"userId":operator_id});
    let interval = json!({"startAt":"2030-01-05T09:00:00Z","endAt":"2030-01-05T14:00:00Z"});
    let members = format!("{hall}/operators");
    let mine = "/businesses/my-operator-access";
    assert_eq!(api(&app, &owner, "POST", &members, add).await.0, 200);
    assert_eq!(
        api(&app, &operator, "GET", &calendar, Value::Null).await.0,
        200
    );
    for status in ["PENDING", "REJECTED", "NEEDS_CHANGES", "VERIFIED"] {
        sqlx::query("UPDATE businesses SET status=$1::businesses_status_enum WHERE id=$2")
            .bind(status)
            .bind(venue)
            .execute(&state.db)
            .await
            .unwrap();
        let feed = "/activity/feed?category=events";
        let (code, activity) = api(&app, &owner, "GET", feed, Value::Null).await;
        assert_eq!(code, 200, "{activity}");
        if status == "VERIFIED" {
            // The vendor's existing quote and hall enquiry return on approval.
            assert_eq!(activity["items"].as_array().unwrap().len(), 2);
            assert_eq!(activity["categoriesAvailable"], json!(["events"]));
            break;
        }
        assert_eq!(activity["items"], json!([]));
        assert_eq!(activity["categoriesAvailable"], json!([]));
        let (code, plans) = api(&app, &customer, "GET", feed, Value::Null).await;
        assert_eq!(code, 200, "{plans}");
        assert_eq!(plans["items"][0]["id"], json!(plan));
        assert_eq!(
            api(&app, &operator, "GET", mine, Value::Null).await,
            (200, json!([]))
        );
        for token in [&owner, &operator] {
            for (method, url, body) in [
                ("GET", format!("{base}/halls"), Value::Null),
                ("GET", hall.clone(), Value::Null),
                ("GET", format!("{hall}/package"), Value::Null),
                ("GET", format!("{hall}/media"), Value::Null),
                ("GET", calendar.clone(), Value::Null),
                ("GET", format!("{hall}/enquiries"), Value::Null),
                ("POST", format!("{hall}/blocks"), interval.clone()),
            ] {
                let (code, result) = api(&app, token, method, &url, body).await;
                assert_eq!(code, 403, "{status} {method} {url}: {result}");
            }
        }
        for (method, url, body) in [
            (
                "PATCH",
                base.clone(),
                json!({"eventServices":["PHOTOGRAPHY"]}),
            ),
            (
                "PATCH",
                format!("{base}/venue"),
                json!({"plannedHallCount":2}),
            ),
            ("POST", format!("{base}/halls"), json!({"name":"Side"})),
            ("PATCH", hall.clone(), json!({"name":"Edited"})),
            ("DELETE", hall.clone(), Value::Null),
            ("PUT", format!("{hall}/package"), json!({})),
            ("GET", members.clone(), Value::Null),
            ("POST", format!("{base}/blocks"), interval.clone()),
            (
                "POST",
                format!("{base}/calendar/offline"),
                json!({"date":"2030-01-15"}),
            ),
            ("GET", requests.clone(), Value::Null),
            ("POST", approve.clone(), Value::Null),
            (
                "POST",
                format!("{requests}/{request}/owner-decline"),
                Value::Null,
            ),
            (
                "POST",
                format!("{requests}/{request}/assign-hall"),
                json!({
                    "hallId":id,"proposedStartAt":interval["startAt"],"proposedEndAt":interval["endAt"]
                }),
            ),
            (
                "GET",
                format!("/events/vendor/inbox?businessId={venue}"),
                Value::Null,
            ),
        ] {
            let (code, result) = api(&app, &owner, method, &url, body).await;
            assert_eq!(code, 403, "{status} {method} {url}: {result}");
        }
        let event = format!("/events/{plan}");
        assert_eq!(
            api(&app, &customer, "GET", &event, Value::Null).await.0,
            200
        );
        assert!(matches!(
            api(&app, &owner, "GET", &event, Value::Null).await.0,
            403 | 404
        ));
    }
    assert_eq!(
        api(&app, &operator, "GET", &calendar, Value::Null).await.0,
        200
    );
    assert_eq!(
        api(&app, &owner, "POST", &approve, Value::Null).await.0,
        200
    );
}
