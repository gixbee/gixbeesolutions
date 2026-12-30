use super::{api, fixture, user, AppState, Router};
use chrono::{Duration, Utc};
use serde_json::{json, Value};
use uuid::Uuid;

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with rental calendar migration"]
async fn package_quote_remains_stable_across_day_blocks_confirmation_and_assignment() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (_, renter) = user(&state).await;
    let (operator, staff) = user(&state).await;
    let (biz, item) = camera(&state, &app, uid, &owner, 1).await;
    let business = format!("/businesses/{biz}");
    let terms =
        json!({"track":"equipment","rates":{"half_day":350,"hourly":125},"overtimeRate":75});
    let (status, updated) = api(
        &app,
        &owner,
        "PATCH",
        &format!("/rentals/{item}"),
        json!({"rentalTerms":terms}),
    )
    .await;
    assert_eq!(status, 200, "{updated}");

    let day = (Utc::now() + Duration::days(4)).date_naive();
    let start = day.and_hms_opt(4, 30, 0).unwrap().and_utc();
    let end = start + Duration::hours(4);
    let reserve = format!("/rentals/{item}/reserve");
    let booking = json!({"startTime":start,"endTime":end,"pricingMode":"half_day"});
    let (status, created) = api(&app, &renter, "POST", &reserve, booking).await;
    assert_eq!(status, 200, "{created}");
    assert!(created["code"].as_str().unwrap().starts_with("RN-"));
    assert_eq!(created["priceBreakdown"]["rentalTerms"], terms);
    assert_eq!(created["priceBreakdown"]["pricingMode"], "half_day");
    assert_eq!(
        created["totalPrice"]
            .to_string()
            .trim_matches('"')
            .parse::<f64>()
            .unwrap(),
        350.0
    );
    let id = created["id"].as_str().unwrap();
    let confirm = format!("/rentals/reservations/{id}/confirm");

    // A new override prevents confirmation without deleting the paid or pending request.
    let change = |flag: &str| json!({"businessId":biz,"itemId":item,"date":day,"state":flag});
    assert_eq!(
        api(&app, &owner, "PATCH", OVERRIDE, change("disabled"))
            .await
            .0,
        200
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &confirm, Value::Null).await.0,
        409
    );
    assert_eq!(
        api(&app, &owner, "PATCH", OVERRIDE, change("open")).await.0,
        200
    );
    let (status, accepted) = api(&app, &owner, "PATCH", &confirm, Value::Null).await;
    assert_eq!(status, 200, "{accepted}");
    assert_eq!(accepted["status"], "CONFIRMED");
    assert_eq!(accepted["code"], created["code"]);
    assert_eq!(accepted["audit"][1]["action"], "CONFIRMED");
    assert_eq!(accepted["audit"][1]["by"], "Owner");

    let subsequent = json!({"startTime":end+Duration::minutes(29),"endTime":end+Duration::hours(3),
        "pricingMode":"hourly"});
    assert_eq!(
        api(&app, &renter, "POST", &reserve, subsequent).await.0,
        409
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{business}/operators"),
            json!({"userId":operator,"role":"OPERATOR"})
        )
        .await
        .0,
        200
    );
    assert_eq!(
        api(
            &app,
            &staff,
            "PATCH",
            &format!("{business}/operator-invitation"),
            json!({"accept":true})
        )
        .await
        .0,
        200
    );
    let assign = format!("/rentals/calendar/assign/{id}");
    let assignment = json!({"businessId":biz,"operatorId":operator});
    assert_eq!(
        api(&app, &staff, "PATCH", &assign, assignment.clone())
            .await
            .0,
        403
    );
    assert_eq!(api(&app, &owner, "PATCH", &assign, assignment).await.0, 200);
    let calendar = format!(
        "/rentals/calendar?businessId={biz}&month={}",
        day.format("%Y-%m")
    );
    let (status, delegated) = api(&app, &staff, "GET", &calendar, Value::Null).await;
    assert_eq!(status, 200, "{delegated}");
    assert_eq!(delegated["bookings"][0]["operatorId"], json!(operator));
    assert_eq!(delegated["bookings"][0]["canManage"], false);
    assert!(delegated["bookings"][0]["clientName"].is_null());
    assert_eq!(
        api(
            &app,
            &owner,
            "DELETE",
            &format!("{business}/operators/{operator}"),
            Value::Null
        )
        .await
        .0,
        200
    );
    assert_eq!(
        api(&app, &staff, "GET", &calendar, Value::Null).await.0,
        403
    );
    let (status, history) = api(
        &app,
        &owner,
        "GET",
        &format!("/rentals/reservations/owner?businessId={biz}"),
        Value::Null,
    )
    .await;
    assert_eq!(status, 200, "{history}");
    assert_eq!(history[0]["code"], created["code"]);
    assert_eq!(history[0]["audit"][2]["action"], "Operator assigned");
    assert_eq!(history[0]["priceBreakdown"]["rentalTerms"], terms);
    let (_, mine) = api(
        &app,
        &renter,
        "GET",
        "/rentals/reservations/my",
        Value::Null,
    )
    .await;
    assert_eq!(mine[0]["code"], created["code"]);
    assert!(mine[0].get("audit").is_none());
    // Cancellation before pickup releases stock, retaining both terms and reason.
    let (status, cancelled) = api(
        &app,
        &owner,
        "PATCH",
        &format!("/rentals/reservations/{id}/cancel"),
        json!({"note":"Unavailable"}),
    )
    .await;
    assert_eq!(status, 200, "{cancelled}");
    assert_eq!(
        cancelled["priceBreakdown"]["cancellationNote"],
        "Unavailable"
    );
    assert_eq!(cancelled["audit"][3]["action"], "CANCELLED");
}

#[tokio::test]
#[ignore = "Requires the isolated rental calendar schema"]
async fn vehicle_dispatch_and_metered_return_keep_agreed_base_price() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (_, renter) = user(&state).await;
    let (_, item) = camera(&state, &app, uid, &owner, 1).await;
    let terms = json!({"track":"vehicle","rentalMode":"with_driver","rates":{"4h_40km":1200},
        "driverBatta":100,"extraHourRate":50,"extraKmRate":10});
    let (status, body) = api(
        &app,
        &owner,
        "PATCH",
        &format!("/rentals/{item}"),
        json!({"rentalTerms":terms}),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    let start = Utc::now() + Duration::days(1);
    let (status,body)=api(&app,&renter,"POST",&format!("/rentals/{item}/reserve"),
        json!({"startTime":start,"endTime":start+Duration::hours(4),"pricingMode":"4h_40km","tripType":"local"})).await;
    assert_eq!(status, 200, "{body}");
    let id = body["id"].as_str().unwrap();
    let base = format!("/rentals/reservations/{id}");
    let (status, confirmed) = api(
        &app,
        &owner,
        "PATCH",
        &format!("{base}/confirm"),
        Value::Null,
    )
    .await;
    assert_eq!(status, 200, "{confirmed}");
    assert!(confirmed.get("handoverOtp").is_none());
    sqlx::query(
        r#"UPDATE rental_reservations SET "startTime"=(now() AT TIME ZONE 'UTC')-interval '1 hour',
        "endTime"=(now() AT TIME ZONE 'UTC')+interval '3 hours' WHERE id=$1"#,
    )
    .bind(Uuid::parse_str(id).unwrap())
    .execute(&state.db)
    .await
    .unwrap();
    let (_, mine) = api(
        &app,
        &renter,
        "GET",
        "/rentals/reservations/my",
        Value::Null,
    )
    .await;
    let otp = format!("{base}/otp");
    let mut pickup =
        json!({"kind":"handover","code":mine[0]["handoverOtp"],"usage":{"meter":1200}});
    assert_eq!(api(&app, &owner, "POST", &otp, pickup.clone()).await.0, 400);
    pickup["usage"]["walkaroundOk"] = json!(true);
    let (status, active) = api(&app, &owner, "POST", &otp, pickup).await;
    assert_eq!(status, 200, "{active}");
    assert_eq!(active["status"], "ACTIVE");
    let mut returned = json!({"kind":"return","code":mine[0]["returnOtp"],
        "usage":{"meter":1100,"extraKm":2,"extraHours":1}});
    assert_eq!(
        api(&app, &owner, "POST", &otp, returned.clone()).await.0,
        400
    );
    returned["usage"]["meter"] = json!(1242);
    let (status, result) = api(&app, &owner, "POST", &otp, returned).await;
    assert_eq!(status, 200, "{result}");
    assert_eq!(result["status"], "RETURN_PENDING");
    assert_eq!(result["totalPrice"], body["totalPrice"]);
    assert_eq!(
        result["priceBreakdown"]["finalEstimate"]
            .to_string()
            .trim_matches('"')
            .parse::<f64>()
            .unwrap(),
        1370.0
    );
}

async fn camera(
    state: &AppState,
    app: &Router,
    owner: Uuid,
    token: &str,
    qty: i32,
) -> (Uuid, Uuid) {
    let biz: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status)
           VALUES ($1,'Camera Rentals','Kochi','RENTAL','VERIFIED') RETURNING id"#,
    )
    .bind(owner)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let (status, item) = api(
        app,
        token,
        "POST",
        "/rentals",
        json!({
            "businessId":biz, "name":"Camera", "hourlyRate":125,"quantity":qty, "minHoursToRent":1,
            "pickupAddress":"Kochi","pickupLat":9.99,"pickupLng":76.28,"bufferMinutes":30
        }),
    )
    .await;
    assert_eq!(status, 200, "{item}");
    (biz, Uuid::parse_str(item["id"].as_str().unwrap()).unwrap())
}

const ADD: &str = "/rentals/calendar/offline";
const OVERRIDE: &str = "/rentals/calendar/override";

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with rental calendar migration"]
async fn online_and_counter_bookings_share_inventory_turnaround_and_ist_dates() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (outsider, renter) = user(&state).await;
    let (biz, item) = camera(&state, &app, uid, &owner, 1).await;
    // 00:15 IST, still the previous day in UTC.
    let day = (Utc::now() + Duration::days(4)).date_naive();
    let start = (day.and_hms_opt(0, 15, 0).unwrap() - Duration::minutes(330)).and_utc();
    let end = start + Duration::hours(2);
    let month = format!(
        "/rentals/calendar?businessId={biz}&month={}",
        day.format("%Y-%m")
    );
    let history = format!("{ADD}?businessId={biz}");
    let item_url = format!("/rentals/{item}");
    let reserve = format!("{item_url}/reserve");
    let slot = |minutes: i64| json!({"startTime":start+Duration::minutes(minutes),"endTime":end+Duration::minutes(minutes)});
    let mut manual = json!({"businessId":biz,"itemId":item,"clientName":"Counter client","phone":"+91 8765432101",
       "startTime":start,"endTime":end,"operatorId":uid,"quantity":1,"notes":"Tripod included"});
    assert_eq!(api(&app, &renter, "GET", &month, Value::Null).await.0, 403);
    assert_eq!(api(&app, &renter, "POST", ADD, manual.clone()).await.0, 403);
    manual["operatorId"] = json!(outsider);
    assert_eq!(api(&app, &owner, "POST", ADD, manual.clone()).await.0, 403);
    manual["operatorId"] = json!(uid);

    for flag in ["full", "disabled", "clear"] {
        let (status, body) = api(
            &app,
            &owner,
            "PATCH",
            OVERRIDE,
            json!({"businessId":biz,"itemId":item,"date":day,"state":flag,"note":"Maintenance"}),
        )
        .await;
        assert_eq!(status, 200, "{body}");
        if flag != "clear" {
            assert_eq!(api(&app, &renter, "POST", &reserve, slot(0)).await.0, 409);
            assert_eq!(api(&app, &owner, "POST", ADD, manual.clone()).await.0, 409);
            let (_, details) = api(&app, &renter, "GET", &item_url, Value::Null).await;
            assert_eq!(details["bookedRanges"][0]["isOverride"], true, "{details}");
            assert!(!details.to_string().contains("Maintenance"));
        }
    }

    let (status, created) = api(&app, &owner, "POST", ADD, manual.clone()).await;
    assert_eq!(status, 200, "{created}");
    assert!(created["code"].as_str().unwrap().starts_with("RN-"));
    let change = format!("{ADD}/{}", created["id"].as_str().unwrap());
    assert_eq!(api(&app, &owner, "POST", ADD, manual).await.0, 409);
    let (_, details) = api(&app, &renter, "GET", &item_url, Value::Null).await;
    assert_eq!(details["bookedRanges"].as_array().unwrap().len(), 1);
    assert_eq!(details["bufferMinutes"], 30);
    assert!(!details.to_string().contains("Counter client"));
    assert_eq!(
        api(&app, &renter, "POST", &reserve, slot(-149)).await.0,
        409
    );
    assert_eq!(api(&app, &renter, "POST", &reserve, slot(149)).await.0, 409);
    let (status, online) = api(&app, &renter, "POST", &reserve, slot(150)).await;
    assert_eq!(status, 200, "{online}");
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            "/rentals/calendar/buffer",
            json!({
                "businessId":biz,"itemId":item,"bufferMinutes":31
            })
        )
        .await
        .0,
        409
    );

    let (status, calendar) = api(&app, &owner, "GET", &month, Value::Null).await;
    assert_eq!(status, 200, "{calendar}");
    assert_eq!(calendar["bookings"].as_array().unwrap().len(), 2);
    assert_eq!(calendar["bookings"][0]["id"], created["id"]);
    assert_eq!(calendar["bookings"][1]["id"], online["id"]);
    let (status, booking) = api(
        &app,
        &owner,
        "PATCH",
        &format!(
            "/rentals/calendar/assign/{}",
            online["id"].as_str().unwrap()
        ),
        json!({"operatorId":uid,"businessId":biz}),
    )
    .await;
    assert_eq!(status, 200, "{booking}");
    for action in ["dispatch", "return"] {
        let (status, body) = api(
            &app,
            &owner,
            "PATCH",
            &change,
            json!({"businessId":biz,"action":action}),
        )
        .await;
        assert_eq!(status, 200, "{body}");
    }
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &change,
            json!({"businessId":biz,"action":"return"})
        )
        .await
        .0,
        409
    );
    let (status, all) = api(&app, &owner, "GET", &history, Value::Null).await;
    assert_eq!(status, 200, "{all}");
    assert_eq!(all[0]["phoneLast4"], "2101");
    assert_eq!(all[0]["price"].as_f64(), Some(250.0));
    assert_eq!(all[0]["status"], "RETURNED");
    assert_eq!(all[0]["audit"].as_array().unwrap().len(), 3);
    assert!(!all.to_string().contains("8765432101"));
    assert_eq!(api(&app, &renter, "POST", &reserve, slot(0)).await.0, 200);
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with rental calendar migration"]
async fn counter_bookings_use_peak_stock_and_serialize_against_online_requests() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (_, renter) = user(&state).await;
    let (biz, item) = camera(&state, &app, uid, &owner, 2).await;
    let reserve = format!("/rentals/{item}/reserve");
    let start = Utc::now() + Duration::days(2);
    let booking = |hour: i64| {
        json!({"itemId":item,"businessId":biz,"operatorId":uid,"clientName":"Test",
        "quantity":1,"startTime":start+Duration::hours(hour),"endTime":start+Duration::hours(hour+1)})
    };
    for hour in [0, 2] {
        let (status, created) = api(&app, &owner, "POST", ADD, booking(hour)).await;
        assert_eq!(status, 200, "{created}");
    }
    // Two disjoint one-unit slots should leave one unit free across both.
    // Only one of the two concurrent writes can claim that final unit.
    let request = json!({"startTime":start,"endTime":start+Duration::hours(3)});
    let mut manual = booking(0);
    manual["endTime"] = request["endTime"].clone();
    let (online, counter) = tokio::join!(
        api(&app, &renter, "POST", &reserve, request),
        api(&app, &owner, "POST", ADD, manual)
    );
    assert!(
        matches!((online.0, counter.0), (200, 409) | (409, 200)),
        "{online:?} {counter:?}"
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &format!("/rentals/{item}"),
            json!({"quantity":1})
        )
        .await
        .0,
        409
    );
}
