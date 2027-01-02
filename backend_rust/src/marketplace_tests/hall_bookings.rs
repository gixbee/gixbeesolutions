use super::{api, fixture, user};
use serde_json::{json, Value};
use uuid::Uuid;

#[tokio::test]
#[ignore = "Requires the isolated marketplace and hall PostgreSQL schemas"]
async fn hall_discovery_snapshots_and_reschedule_requests_leave_the_reservation_intact() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (_, customer) = user(&state).await;
    let area = Uuid::new_v4().simple().to_string();
    sqlx::query(
        r#"INSERT INTO hiring_locations
           (id,kind,name,"parentId","stateId","stateName","districtId","districtName",lat,lng)
           VALUES ($1,'STATE',$1,NULL,$1,$1,NULL,'',NULL,NULL),
                  ('d'||$1,'DISTRICT','East',$1,$1,$1,'d'||$1,'East',NULL,NULL),
                  ('w'||$1,'DISTRICT','West',$1,$1,$1,'w'||$1,'West',NULL,NULL),
                  ('p'||$1,'PLACE','Village','d'||$1,$1,$1,'d'||$1,'East',10,76)"#,
    )
    .bind(&area)
    .execute(&state.db)
    .await
    .unwrap();
    let (venue, city): (Uuid, Uuid) = sqlx::query_as(
        r#"WITH c AS (
             INSERT INTO cities (name,state,lat,lng,"isActive") VALUES ('Village',$1,10,76,true) RETURNING id)
           INSERT INTO businesses ("ownerId",name,type,location,status,"serviceType","cityId","locationId")
           SELECT $2,'Venue','SERVICE','Village','VERIFIED','HALL',id,'p'||$1 FROM c RETURNING id,"cityId""#,
    )
    .bind(&area)
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let hall: Uuid = sqlx::query_scalar(
        r#"INSERT INTO business_halls ("businessId","hallNumber",name)
           VALUES ($1,1,'East hall') RETURNING id"#,
    )
    .bind(venue)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let package = json!({
        "capacity":{"seat":150,"dine":75},"facilities":["AC"],"events":["Wedding"],
        "minNoticeDays":1,"bookWindowMonths":6,
        "slotOffers":[{"id":"am","label":"Morning","enabled":true,
            "hallFrom":"09:00","hallTo":"14:00","offerAc":true,"priceAc":9000,
            "acUsage":"partial","acHours":3,"acTiming":"flexible"}],
        "payment":{"advanceType":"fixed","advanceFixed":1200,"fullDueDays":2}
    });
    sqlx::query(
        r#"WITH r AS (
             INSERT INTO business_hall_package_revisions ("hallId",revision,package,"createdBy")
             VALUES ($1,1,$2,$3) RETURNING id)
           UPDATE business_halls SET "packageRevisionId"=r.id,"packageSaved"=true FROM r WHERE business_halls.id=$1"#,
    )
    .bind(hall)
    .bind(package)
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    let day = (chrono::Utc::now() + chrono::Duration::days(14)).date_naive();
    let discover = |prefix| format!("/halls/discover?districtId={prefix}{area}&day={day}");
    let (status, halls) = api(&app, &customer, "GET", &discover("d"), Value::Null).await;
    assert_eq!(status, 200, "{halls}");
    assert_eq!(halls[0]["hallId"], json!(hall));
    assert_eq!(halls[0]["slotOffers"][0]["id"], "am");
    let (status, other) = api(&app, &customer, "GET", &discover("w"), Value::Null).await;
    assert_eq!(status, 200, "{other}");
    assert_eq!(other, json!([]));
    let request = json!({
        "eventType":"Wedding","startTime":format!("{day}T03:30:00Z"),
        "endTime":format!("{day}T08:30:00Z"),"guestCount":100,"location":"Village",
        "services":["HALL"],"targetBusinessId":venue,"cityId":city,"notes":"",
        "clientRequestId":Uuid::new_v4(),
        "serviceRequest":{"hallId":hall,"slotId":"am","withAc":true,"expectedEstimate":9000,
           "venueSnapshot":{"seat":999},"acHours":5}
    });
    let (status, plan) = api(&app, &customer, "POST", "/events", request.clone()).await;
    assert_eq!(status, 200, "{plan}");
    let snapshot = &plan["serviceRequest"];
    assert_eq!(snapshot["venueSnapshot"]["seat"], 150);
    assert_eq!(snapshot["acHours"], 3);
    assert_eq!(snapshot["slotId"], "am");
    let (status, retry) = api(&app, &customer, "POST", "/events", request).await;
    assert_eq!(status, 200, "{retry}");
    assert_eq!(retry["id"], plan["id"]);

    let plan_id: Uuid = serde_json::from_value(plan["id"].clone()).unwrap();
    let quote: Uuid = sqlx::query_scalar(
        r#"INSERT INTO event_quotes ("planId","businessId","serviceType",amount,inclusions,
           "cancellationTerms",status,"expiresAt","hallId","intervalStart","intervalEnd")
           SELECT id,$2,'HALL',9000,'Seats','Terms','CONFIRMED',NOW()+interval '1 day',
                  $3,"startTime","endTime" FROM event_plans WHERE id=$1 RETURNING id"#,
    )
    .bind(plan_id)
    .bind(venue)
    .bind(hall)
    .fetch_one(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO hall_reservations ("businessId","hallId","quoteId","startAt","endAt",status)
           SELECT "businessId","hallId",id,"intervalStart","intervalEnd",'CONFIRMED'
           FROM event_quotes WHERE id=$1"#,
    )
    .bind(quote)
    .execute(&state.db)
    .await
    .unwrap();
    let path = format!("/events/{plan_id}");
    let action = |op| format!("/events/quotes/{quote}/{op}");
    let (_, detail) = api(&app, &customer, "GET", &path, Value::Null).await;
    let rev = |p: &Value| p["quotes"][0]["updatedAt"].clone();
    let requested = day.succ_opt().unwrap();
    let url = action("request-reschedule");
    let data = json!({"updatedAt":rev(&detail),"requestedDate":requested});
    let (status, _) = api(&app, &owner, "POST", &url, data.clone()).await;
    assert_eq!(status, 403);
    let (status, _) = api(
        &app,
        &customer,
        "POST",
        &url,
        json!({"updatedAt":rev(&detail),"requestedDate":day}),
    )
    .await;
    assert_eq!(status, 400);
    let (status, _) = api(
        &app,
        &customer,
        "POST",
        &url,
        json!({"updatedAt":rev(&detail),"requestedDate":"2020-01-01"}),
    )
    .await;
    assert_eq!(status, 409);
    // Another customer has the same slot two days later. A request cannot
    // override the hall's live calendar, even with a valid quote revision.
    sqlx::query(
        r#"INSERT INTO hall_reservations ("businessId","hallId","startAt","endAt",status)
           SELECT $2,$3,"startTime"+interval '48 hours',"endTime"+interval '48 hours','CONFIRMED'
           FROM event_plans WHERE id=$1"#,
    )
    .bind(plan_id)
    .bind(venue)
    .bind(hall)
    .execute(&state.db)
    .await
    .unwrap();
    let (status, _) = api(
        &app,
        &customer,
        "POST",
        &url,
        json!({"updatedAt":rev(&detail),"requestedDate":requested.succ_opt().unwrap()}),
    )
    .await;
    assert_eq!(status, 409);
    let (status, pending) = api(&app, &customer, "POST", &url, data.clone()).await;
    assert_eq!(status, 200, "{pending}");
    let change = &pending["serviceRequest"]["rescheduleRequest"];
    assert_eq!(change["date"], json!(requested));
    assert!(change["requestedAt"].is_string());
    assert_eq!(pending["startTime"], plan["startTime"]);
    assert_eq!(pending["serviceRequest"]["payment"], snapshot["payment"]);
    assert_eq!(pending["quotes"][0]["status"], "CONFIRMED");
    let (_, visible) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(&visible["serviceRequest"]["rescheduleRequest"], change);
    let (status, _) = api(&app, &customer, "POST", &url, data).await;
    assert_eq!(status, 409);
    let cancel =
        |p: &Value| json!({"updatedAt":rev(p),"reason":"Change of plans","refundAmount":100});
    let (status, _) = api(
        &app,
        &customer,
        "POST",
        &action("request-cancel"),
        cancel(&pending),
    )
    .await;
    assert_eq!(status, 409);
    let (status, withdrawn) = api(
        &app,
        &customer,
        "POST",
        &action("withdraw-reschedule"),
        json!({"updatedAt":rev(&pending)}),
    )
    .await;
    assert_eq!(status, 200, "{withdrawn}");
    assert_eq!(&withdrawn["serviceRequest"], snapshot);
    let (status, pending) = api(
        &app,
        &customer,
        "POST",
        &action("request-cancel"),
        cancel(&withdrawn),
    )
    .await;
    assert_eq!(status, 200, "{pending}");
    let (status, withdrawn) = api(
        &app,
        &customer,
        "POST",
        &action("withdraw-cancel"),
        json!({"updatedAt":rev(&pending)}),
    )
    .await;
    assert_eq!(status, 200, "{withdrawn}");
    assert_eq!(withdrawn["quotes"][0]["status"], "CONFIRMED");
    let existing: i64 = sqlx::query_scalar(
        r#"SELECT COUNT(*) FROM hall_reservations r JOIN event_plans p ON p.id=$2
           WHERE r."quoteId"=$1 AND r.status='CONFIRMED'
             AND r."startAt"=p."startTime" AND r."endAt"=p."endTime""#,
    )
    .bind(quote)
    .bind(plan_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert_eq!(existing, 1);
}

#[tokio::test]
#[ignore = "Requires the isolated marketplace and hall PostgreSQL schemas"]
async fn hall_bookings_show_declines_and_direct_advances_only_to_the_customer() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (customer_id, customer) = user(&state).await;
    let venue: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId", name, type, location, status, "serviceType")
           VALUES ($1, 'Venue', 'SERVICE', 'Kochi', 'VERIFIED', 'HALL') RETURNING id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let plan: Uuid = sqlx::query_scalar(
        r#"INSERT INTO event_plans ("customerId","eventType","startTime","endTime",
             "guestCount",location,services,"targetBusinessId","serviceRequest")
           VALUES ($1,'Reception',NOW()+interval '7 days',NOW()+interval '8 days',
                   50,'Kochi','["HALL"]',$2,'{"kind":"HALL","estimate":9000}') RETURNING id"#,
    )
    .bind(customer_id)
    .bind(venue)
    .fetch_one(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO hall_enquiries ("eventPlanId","businessId",status)
           VALUES ($1,$2,'OWNER_DECLINED')"#,
    )
    .bind(plan)
    .bind(venue)
    .execute(&state.db)
    .await
    .unwrap();
    let url = format!("/events/{plan}");
    let (status, detail) = api(&app, &customer, "GET", &url, Value::Null).await;
    assert_eq!(status, 200, "{detail}");
    assert_eq!(detail["hallStatus"], "OWNER_DECLINED");
    assert!(detail["hallQuote"].is_null());
    let inbox = format!("/businesses/{venue}/hall-enquiries");
    let (status, rows) = api(&app, &owner, "GET", &inbox, Value::Null).await;
    assert_eq!(status, 200, "{rows}");
    assert_eq!(rows[0]["serviceRequest"]["estimate"], 9000);
    assert!(rows[0]["customerPhone"].is_null());
    assert!(rows[0]["customerName"].is_null());

    let quote: Uuid = sqlx::query_scalar(
        r#"INSERT INTO event_quotes ("planId","businessId","serviceType",amount,
             inclusions,"cancellationTerms",status,"expiresAt")
           VALUES ($1,$2,'HALL',10000,'Seats','Terms','CONFIRMED',NOW()+interval '1 day')
           RETURNING id"#,
    )
    .bind(plan)
    .bind(venue)
    .fetch_one(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"UPDATE hall_enquiries SET status='CUSTOMER_ACCEPTED',"activeQuoteId"=$2
           WHERE "eventPlanId"=$1"#,
    )
    .bind(plan)
    .bind(quote)
    .execute(&state.db)
    .await
    .unwrap();
    let advance: Uuid = sqlx::query_scalar(
        r#"INSERT INTO event_quote_milestones ("quoteId",kind,"position",label,amount)
           VALUES ($1,'PAYMENT',1,'Advance',2000) RETURNING id"#,
    )
    .bind(quote)
    .fetch_one(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO event_payment_reports
             (id,"quoteId","milestoneId",version,amount,method,reference,"reportedBy")
           VALUES ($1,$2,$3,1,2000,'UPI','private reference',$4)"#,
    )
    .bind(Uuid::new_v4())
    .bind(quote)
    .bind(advance)
    .bind(customer_id)
    .execute(&state.db)
    .await
    .unwrap();
    let (status, list) = api(&app, &customer, "GET", "/events", Value::Null).await;
    assert_eq!(status, 200, "{list}");
    assert_eq!(list[0]["id"], json!(plan));
    assert_eq!(list[0]["hallQuote"]["amount"].as_f64(), Some(10000.0));
    assert_eq!(list[0]["hallAdvance"]["id"], json!(advance));
    assert_eq!(list[0]["hallAdvance"]["reportStatus"], "REPORTED");
    assert!(list[0]["hallAdvance"]["completedAt"].is_null());
    assert!(!list.to_string().contains("private reference"));
    let (status, detail) = api(&app, &customer, "GET", &url, Value::Null).await;
    assert_eq!(status, 200, "{detail}");
    assert_eq!(detail["hallAdvance"], list[0]["hallAdvance"]);
    let (status, vendor) = api(&app, &owner, "GET", &url, Value::Null).await;
    assert_eq!(status, 200, "{vendor}");
    assert!(vendor.get("hallAdvance").is_none());
    assert!(vendor.get("hallStatus").is_none());
    let (status, rows) = api(&app, &owner, "GET", &inbox, Value::Null).await;
    assert_eq!(status, 200, "{rows}");
    assert_eq!(rows[0]["quoteStatus"], "CONFIRMED");
    assert_eq!(rows[0]["advanceAmount"].as_f64(), Some(2000.0));
    assert!(rows[0]["advanceReportedAt"].is_string());
    assert!(rows[0]["advanceConfirmedAt"].is_null());
    assert_eq!(
        rows[0]["customerPhone"],
        vendor["customerContact"]["phoneNumber"]
    );
    assert!(!rows.to_string().contains("private reference"));
}

#[tokio::test]
#[ignore = "Requires the isolated marketplace and hall PostgreSQL schemas"]
async fn owner_offline_booking_reserves_updates_and_releases_one_slot() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (_, customer) = user(&state).await;
    let (venue, hall): (Uuid, Uuid) = sqlx::query_as(
        r#"WITH b AS (
             INSERT INTO businesses ("ownerId",name,type,location,status,"serviceType")
             VALUES ($1,'Venue','SERVICE','Kochi','VERIFIED','HALL') RETURNING id)
           INSERT INTO business_halls ("businessId","hallNumber",name)
           SELECT id,1,'Main hall' FROM b RETURNING "businessId",id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    super::service_subscriptions::paid(&state, venue, "STARTER").await;
    sqlx::query(
        r#"WITH r AS (
             INSERT INTO business_hall_package_revisions ("hallId",revision,package,"createdBy")
             VALUES ($1,1,$2,$3) RETURNING id)
           UPDATE business_halls SET "packageRevisionId"=r.id,"packageSaved"=true FROM r WHERE business_halls.id=$1"#,
    )
    .bind(hall)
    .bind(json!({
        "capacity":{"seat":200,"dine":100},"events":["Wedding"],
        "slotOffers":[{"id":"morning","label":"Morning","enabled":true,
            "hallFrom":"09:00","hallTo":"14:00","offerNoAc":true,"priceNoAc":25000}]
    }))
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    let day = (chrono::Utc::now() + chrono::Duration::days(14)).date_naive();
    let pending = json!({"date":day,"slotId":"morning","name":"Anu","guests":100,"amount":25000,"advance":2000});
    let base = format!("/businesses/{venue}");
    let bookings = format!("{base}/offline-bookings");
    let create = format!("{base}/halls/{hall}/offline-bookings");
    let listing = format!("/halls/{hall}/customer?day={day}");
    let activity = format!("{base}/hall-activity?hallId={hall}");
    for (method, url) in [("GET", &bookings), ("GET", &activity), ("POST", &create)] {
        let (status, _) = api(&app, &customer, method, url, pending.clone()).await;
        assert!(matches!(status, 403 | 404), "{method} {url}: {status}");
    }
    let (status, original) = api(&app, &owner, "POST", &create, pending.clone()).await;
    assert_eq!(status, 200, "{original}");
    assert_eq!(original["status"], "CONFIRMED");
    let id = original["id"].as_str().unwrap();
    let update = format!("{create}/{id}");
    let (status, _) = api(&app, &owner, "POST", &create, pending.clone()).await;
    assert_eq!(status, 409);
    let (status, availability) = api(&app, &customer, "GET", &listing, Value::Null).await;
    assert_eq!(status, 200, "{availability}");
    assert_eq!(availability["slots"][0]["available"], false);
    assert!(!availability.to_string().contains("Anu"));
    let mut changes = pending;
    changes["updatedAt"] = original["updatedAt"].clone();
    changes["advance"] = json!(3500);
    let (status, edited) = api(&app, &owner, "PUT", &update, changes.clone()).await;
    assert_eq!(status, 200, "{edited}");
    assert_eq!(edited["id"], original["id"]);
    assert_eq!(edited["advance"], 3500);
    let (status, _) = api(&app, &owner, "PUT", &update, changes).await;
    assert_eq!(status, 409);
    let (status, rows) = api(&app, &owner, "GET", &bookings, Value::Null).await;
    assert_eq!(status, 200, "{rows}");
    assert_eq!(rows.as_array().unwrap().len(), 1);
    assert_eq!(rows[0]["id"], original["id"]);
    let (status, cancelled) = api(
        &app,
        &owner,
        "POST",
        &format!("{update}/cancel"),
        json!({"updatedAt":edited["updatedAt"],"reason":"Customer cancelled"}),
    )
    .await;
    assert_eq!(status, 200, "{cancelled}");
    assert_eq!(cancelled["status"], "CANCELLED");
    let (_, availability) = api(&app, &customer, "GET", &listing, Value::Null).await;
    assert_eq!(availability["slots"][0]["available"], true);
    let (status, log) = api(&app, &owner, "GET", &activity, Value::Null).await;
    assert_eq!(status, 200, "{log}");
    for action in ["create", "update", "cancel"] {
        assert!(
            log.as_array()
                .unwrap()
                .iter()
                .any(|row| row["entityType"] == "offline_booking"
                    && row["entityId"] == id
                    && row["hallId"] == json!(hall)
                    && row["action"] == action),
            "{log}"
        );
    }
}
