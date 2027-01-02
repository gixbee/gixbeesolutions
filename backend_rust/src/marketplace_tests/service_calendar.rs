//! Exercise the same business and event endpoints used by owners, operators and customers.
use super::service_subscriptions::{expire, paid};
use super::{api, fixture, json, user, Router, Uuid, Value};
use chrono::{Duration, Utc};

async fn request(
    app: &Router,
    token: &str,
    method: &str,
    path: &str,
    body: Value,
    expected: u16,
) -> Value {
    let (status, result) = api(app, token, method, path, body).await;
    assert_eq!(status, expected, "{method} {path}: {result}");
    result
}

#[tokio::test]
#[ignore = "Requires the isolated service subscription and event PostgreSQL schemas"]
async fn photography_owner_calendar() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (_, customer) = user(&state).await;
    let (business, city): (Uuid, Uuid) = sqlx::query_as(
        r#"WITH city AS (
                INSERT INTO cities (name,state,lat,lng,"isActive") VALUES ($1,'Kerala',10,76,true) RETURNING id)
           INSERT INTO businesses ("ownerId",name,type,location,status,"serviceType","cityId")
           SELECT $2,'Studio','SERVICE','Village','VERIFIED','PHOTOGRAPHY',id FROM city
           RETURNING id,"cityId""#,
    ).bind(Uuid::new_v4().to_string()).bind(uid).fetch_one(&state.db).await.unwrap();
    let package = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO event_service_catalogues ("businessId","serviceType",catalogue)
           VALUES ($1,'PHOTOGRAPHY',$2)"#,
    )
    .bind(business)
    .bind(json!({"maxBookingsPerDay":2,"items":[
        {"id":package,"kind":"PACKAGE","active":true,"name":"Portraits","price":1000}
    ]}))
    .execute(&state.db)
    .await
    .unwrap();

    let day = (Utc::now() + Duration::days(7)).date_naive();
    let start = format!("{day}T07:00:00Z");
    let end = format!("{day}T09:00:00Z");
    let slot = json!({"startAt":start,"endAt":end,"title":"Private shoot"});
    let enquiry = json!({
        "eventType":"Portraits","guestCount":2,"location":"Village","cityId":city,
        "startTime":start,"endTime":end,"services":["PHOTOGRAPHY"],"targetBusinessId":business,
        "serviceRequest":{"itemIds":[package],"expectedEstimate":1000}
    });
    let calendar = format!("/events/vendor/calendar/{business}");
    let path = format!("{calendar}/photography");
    let overview = format!("{calendar}/overview?service=PHOTOGRAPHY&studio=true");
    let second = json!({"title":"Reception","startAt":end,"endAt":format!("{day}T11:00:00Z")});
    let input =
        json!({"title":"Wedding","schedule":[slot,second],"paid":100,"total":1000,"method":"cash"});
    request(&app, &owner, "POST", &path, input.clone(), 403).await;
    paid(&state, business, "STARTER").await;
    request(&app, &customer, "GET", &overview, Value::Null, 404).await;
    let mut invalid = input.clone();
    invalid["schedule"][1] = slot.clone();
    request(&app, &owner, "POST", &path, invalid, 400).await;

    let first = request(&app, &owner, "POST", &path, input.clone(), 200).await;
    assert_eq!(first["details"]["bookingId"], first["id"]);
    let id = first["id"].as_str().unwrap();
    let rows = request(&app, &owner, "GET", &overview, Value::Null, 200).await;
    assert_eq!(rows.as_array().unwrap().len(), 2);
    let other = rows[0]["id"].as_str().unwrap();
    assert_ne!(id, other);
    let changes = format!("{path}/{other}/action");
    let (operator, staff) = user(&state).await;
    sqlx::query(
        r#"INSERT INTO business_operators ("businessId","userId",role,status)
           VALUES ($1,$2,'OPERATOR','ACTIVE')"#,
    )
    .bind(business)
    .bind(operator)
    .execute(&state.db)
    .await
    .unwrap();
    let busy = request(&app, &staff, "GET", &calendar, Value::Null, 200).await;
    assert_eq!(busy[0]["details"], json!({"service":"PHOTOGRAPHY"}));
    assert_eq!(busy[0]["title"], "Reserved");
    assert_eq!(busy[0]["readOnly"], true);
    request(&app, &staff, "GET", &overview, Value::Null, 403).await;
    let row = format!("{calendar}/{other}");
    request(&app, &staff, "DELETE", &row, Value::Null, 403).await;
    request(
        &app,
        &staff,
        "GET",
        &format!("{row}/history"),
        Value::Null,
        404,
    )
    .await;
    let payment =
        json!({"action":"receipt","revision":1,"amount":300,"method":"upi","reference":"u1"});
    let receipt = request(&app, &owner, "POST", &changes, payment.clone(), 200).await;
    assert_eq!(receipt["details"]["paid"], 400);
    request(&app, &owner, "POST", &changes, payment, 409).await;
    request(
        &app,
        &owner,
        "POST",
        &changes,
        json!({"revision":2,"action":"receipt","amount":601}),
        400,
    )
    .await;
    request(
        &app,
        &owner,
        "POST",
        &changes,
        json!({"revision":2,"action":"complete"}),
        409,
    )
    .await;
    let mut edited = input.clone();
    edited["paid"] = json!(400);
    edited["revision"] = json!(2);
    edited["teamLead"] = json!("Lead");
    let result = request(&app, &owner, "PUT", &format!("{path}/{other}"), edited, 200).await;
    assert_eq!(result["id"], id);
    assert_eq!(result["details"]["receipts"].as_array().unwrap().len(), 2);
    let block = format!("{path}/block");
    let dates = json!({"start":day-Duration::days(1),"end":day,"blocked":true,"note":"Away"});
    request(&app, &owner, "POST", &block, dates.clone(), 409).await;
    assert_eq!(
        request(&app, &owner, "GET", &overview, Value::Null, 200)
            .await
            .as_array()
            .unwrap()
            .len(),
        2
    );

    // Both sessions use a single place, leaving room for a parallel booking.
    let plan = request(&app, &customer, "POST", "/events", enquiry.clone(), 200).await;
    let inbox = format!("/events/vendor/inbox?businessId={business}&studio=true");
    let pending = request(&app, &owner, "GET", &inbox, Value::Null, 200).await;
    let plan_id = pending[0]["id"].as_str().unwrap();
    assert!(plan.to_string().contains(plan_id));
    let decline = format!("/events/vendor/photography/{business}/requests/{plan_id}/decline");
    request(&app, &owner, "POST", &decline, Value::Null, 200).await;
    assert_eq!(
        request(&app, &owner, "GET", &inbox, Value::Null, 200).await[0]["photographyDeclined"],
        true
    );
    let hold = json!({"title":"Tentative","schedule":[slot],"bookingState":"hold"});
    let held = request(&app, &owner, "POST", &path, hold.clone(), 200).await;
    assert!(held["details"]["holdUntil"].is_string());
    request(&app, &owner, "POST", &path, input.clone(), 409).await;
    request(&app, &customer, "POST", "/events", enquiry, 409).await;
    sqlx::query(r#"UPDATE event_vendor_calendar SET details=jsonb_set(details,'{holdUntil}',to_jsonb(now()-interval '1 minute'))
        WHERE "businessId"=$1 AND details->>'bookingState'='hold'"#).bind(business).execute(&state.db).await.unwrap();
    let fresh = request(&app, &owner, "POST", &path, hold, 200).await;
    let key = fresh["id"].as_str().unwrap();
    request(
        &app,
        &owner,
        "POST",
        &format!("{path}/{key}/action"),
        json!({"action":"confirm","revision":1}),
        200,
    )
    .await;
    for row in [other, key] {
        request(
            &app,
            &owner,
            "DELETE",
            &format!("{calendar}/{row}"),
            Value::Null,
            200,
        )
        .await;
    }
    let refund = json!({"action":"refund","revision":4,"amount":300,"method":"upi","reference":"r1"});
    let returned = request(&app, &owner, "POST", &changes, refund.clone(), 200).await;
    assert!(returned["cancelledAt"].is_string());
    assert_eq!(returned["details"]["paid"], 400);
    assert_eq!(returned["details"]["refunded"], 300);
    request(&app, &owner, "POST", &changes, refund, 409).await;
    request(
        &app,
        &owner,
        "POST",
        &changes,
        json!({"revision":5,"action":"refund","amount":101}),
        400,
    )
    .await;
    request(&app, &owner, "POST", &block, dates, 200).await;
    request(&app, &owner, "POST", &path, input, 409).await;
    let rows = request(&app, &owner, "GET", &overview, Value::Null, 200).await;
    assert_eq!(
        rows.as_array()
            .unwrap()
            .iter()
            .filter(|r| r["cancelledAt"].is_string())
            .count(),
        4
    );
}

#[tokio::test]
#[ignore = "Requires the isolated service subscription and event PostgreSQL schemas"]
async fn calendar_expiry_locks_edits_but_preserves_history_and_customer_availability() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (operator, staff) = user(&state).await;
    let (_, customer) = user(&state).await;
    let (business, city): (Uuid, Uuid) = sqlx::query_as(
        r#"WITH city AS (
                INSERT INTO cities (name,state,lat,lng,"isActive") VALUES ($1,'Kerala',10,76,true) RETURNING id)
           INSERT INTO businesses ("ownerId",name,type,location,status,"serviceType","cityId")
           SELECT $2,'Studio','SERVICE','Village','VERIFIED','PHOTOGRAPHY',id FROM city
           RETURNING id,"cityId""#,
    ).bind(Uuid::new_v4().to_string()).bind(uid).fetch_one(&state.db).await.unwrap();
    let package = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO event_service_catalogues ("businessId","serviceType",catalogue)
           VALUES ($1,'PHOTOGRAPHY',$2)"#,
    )
    .bind(business)
    .bind(json!({"maxBookingsPerDay":2,"items":[
        {"id":package,"kind":"PACKAGE","active":true,"name":"Portraits","price":1000}
    ]}))
    .execute(&state.db)
    .await
    .unwrap();

    let day = (Utc::now() + Duration::days(7)).date_naive();
    let start = format!("{day}T07:00:00Z");
    let end = format!("{day}T09:00:00Z");
    let slot = json!({"startAt":start,"endAt":end,"title":"Private shoot"});
    let enquiry = json!({
        "eventType":"Portraits","guestCount":2,"location":"Village","cityId":city,
        "startTime":start,"endTime":end,"services":["PHOTOGRAPHY"],"targetBusinessId":business,
        "serviceRequest":{"itemIds":[package],"expectedEstimate":1000}
    });
    let calendar = format!("/events/vendor/calendar/{business}");
    let offline = format!("/businesses/{business}/calendar/offline");
    let schedule = format!("/businesses/{business}/operator-schedule");
    let browse = format!(
        "/events/catalogues?serviceType=PHOTOGRAPHY&cityId={city}&day={day}&vendorId={business}"
    );
    let date = json!({"date":day});
    for path in [&calendar, &schedule] {
        request(&app, &owner, "GET", path, Value::Null, 403).await;
    }
    request(&app, &owner, "POST", &calendar, slot.clone(), 403).await;
    request(&app, &owner, "POST", &offline, date.clone(), 403).await;
    request(
        &app,
        &owner,
        "POST",
        &format!("{calendar}/unavailable"),
        date.clone(),
        403,
    )
    .await;
    assert_eq!(
        request(&app, &customer, "GET", &browse, Value::Null, 200).await[0]["businessId"],
        json!(business)
    );

    paid(&state, business, "STARTER").await;
    sqlx::query(
        r#"INSERT INTO business_operators ("businessId","userId",role,status)
        VALUES ($1,$2,'OPERATOR','ACTIVE')"#,
    )
    .bind(business)
    .bind(operator)
    .execute(&state.db)
    .await
    .unwrap();
    let entry = request(&app, &staff, "POST", &calendar, slot, 200).await;
    let path = format!("{calendar}/{}", entry["id"].as_str().unwrap());
    assert_eq!(
        request(&app, &owner, "GET", &calendar, Value::Null, 200).await[0]["id"],
        entry["id"]
    );
    request(&app, &customer, "POST", "/events", enquiry.clone(), 409).await;
    // A booking that ends at the requested start is not an overlap.
    let mut next = enquiry.clone();
    next["startTime"] = json!(end);
    next["endTime"] = json!(format!("{day}T10:00:00Z"));
    request(&app, &customer, "POST", "/events", next, 200).await;

    expire(&state, business).await;
    request(&app, &owner, "DELETE", &path, Value::Null, 403).await;
    request(&app, &staff, "GET", &schedule, Value::Null, 404).await;
    request(
        &app,
        &owner,
        "GET",
        &format!("{path}/history"),
        Value::Null,
        200,
    )
    .await;
    request(&app, &customer, "POST", "/events", enquiry.clone(), 409).await;

    paid(&state, business, "PRO").await;
    request(&app, &owner, "DELETE", &path, Value::Null, 200).await;
    request(&app, &owner, "POST", &offline, date, 200).await;
    assert_eq!(
        request(&app, &customer, "GET", &browse, Value::Null, 200).await,
        json!([])
    );
    request(&app, &customer, "POST", "/events", enquiry.clone(), 409).await;
    request(
        &app,
        &owner,
        "DELETE",
        &format!("{offline}?date={day}"),
        Value::Null,
        200,
    )
    .await;
    request(&app, &customer, "POST", "/events", enquiry, 200).await;
}

#[tokio::test]
#[ignore = "Requires the isolated service subscription and hall PostgreSQL schemas"]
async fn hall_limits_are_shared_across_a_venue_and_rechecked_after_expiry() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (first, staff) = user(&state).await;
    let (second, _) = user(&state).await;
    let (third, _) = user(&state).await;
    let business: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,type,location,status,"serviceType")
           VALUES ($1,'Venue','SERVICE','Kochi','VERIFIED','HALL') RETURNING id"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let halls: Vec<Uuid> = sqlx::query_scalar(
        r#"WITH added AS (
           INSERT INTO business_halls ("businessId","hallNumber",name,"packageSaved","listingActive","coverImageUrl")
           SELECT $1,i,'Room '||i,true,i<4,CASE WHEN i<4 THEN '/uploads/'||i||'.jpg' END
           FROM generate_series(1,4) i RETURNING id,"hallNumber")
           SELECT id FROM added ORDER BY "hallNumber""#,
    ).bind(business).fetch_all(&state.db).await.unwrap();
    let base = format!("/businesses/{business}/halls");
    let main = format!("{base}/{}", halls[0]);
    let fourth = format!("{base}/{}", halls[3]);
    let assigned = format!("{main}/operators");
    let other = format!("{fourth}/operators");
    let media = format!("{fourth}/media");
    let activate = json!({"listingActive":true});
    let photo = json!({"url":"/uploads/new.jpg"});
    let member = json!({"userId":first});
    let blocks = format!("{main}/blocks");
    let calendar = format!("{main}/calendar?from=2030-01-01T00:00:00Z&to=2030-02-01T00:00:00Z");
    let interval = json!({"startAt":"2030-01-05T09:00:00Z","endAt":"2030-01-05T14:00:00Z"});
    request(&app, &owner, "GET", &calendar, Value::Null, 403).await;
    request(&app, &owner, "POST", &blocks, interval.clone(), 403).await;
    request(&app, &owner, "PATCH", &fourth, activate.clone(), 409).await;
    request(&app, &owner, "POST", &media, photo.clone(), 409).await;
    request(
        &app,
        &owner,
        "PATCH",
        &fourth,
        json!({"coverImageUrl":photo["url"]}),
        409,
    )
    .await;
    request(&app, &owner, "POST", &assigned, member.clone(), 409).await;

    paid(&state, business, "STARTER").await;
    request(&app, &owner, "PATCH", &fourth, activate, 200).await;
    request(&app, &owner, "POST", &media, photo, 200).await;
    request(&app, &owner, "POST", &assigned, member.clone(), 200).await;
    request(&app, &owner, "POST", &other, json!({"userId":second}), 200).await;
    request(&app, &owner, "POST", &other, member, 200).await;
    request(
        &app,
        &owner,
        "POST",
        &assigned,
        json!({"userId":third}),
        409,
    )
    .await;
    request(&app, &staff, "GET", &main, Value::Null, 200).await;
    let block = request(&app, &staff, "POST", &blocks, interval, 200).await;
    let release = format!(
        "/businesses/{business}/blocks/{}/release",
        block["id"].as_str().unwrap()
    );
    assert_eq!(
        request(&app, &owner, "GET", &calendar, Value::Null, 200).await["blocks"][0]["id"],
        block["id"]
    );
    expire(&state, business).await;
    request(&app, &owner, "POST", &release, Value::Null, 403).await;
    for path in [&base, &main, &media] {
        request(&app, &staff, "GET", path, Value::Null, 403).await;
    }
    assert_eq!(
        request(&app, &owner, "GET", &assigned, Value::Null, 200).await[0]["planAllowed"],
        false
    );
    assert_eq!(
        request(&app, &owner, "GET", &fourth, Value::Null, 200).await["listingActive"],
        true
    );
    assert_eq!(
        request(&app, &owner, "GET", &media, Value::Null, 200).await[0]["url"],
        "/uploads/new.jpg"
    );
}
