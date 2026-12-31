use super::{api, fixture, user};
use serde_json::{json, Value};
use uuid::Uuid;

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL marketplace schema"]
async fn rental_registration_profile_access_and_restoration() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (_, other) = user(&state).await;
    let proof = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO business_verification_uploads(id,"ownerId",mime,content) VALUES ($1,$2,'application/pdf',$3)"#)
        .bind(proof).bind(uid).bind(b"%PDF-".as_slice()).execute(&state.db).await.unwrap();
    let mut body = json!({"name":"Camera rentals","type":"RENTAL","address":"Kochi","description":"Cameras and lights",
        "specialty":"equipment","phone":"9876543210","rentalProfile":{"documentType":"GST / Trade Licence"}});
    assert_eq!(
        api(&app, &owner, "POST", "/businesses", body.clone())
            .await
            .0,
        400
    );
    body["documentUrl"] = json!(format!("/business-verification-uploads/{proof}"));
    assert_eq!(
        api(&app, &other, "POST", "/businesses", body.clone())
            .await
            .0,
        400
    );
    let (status, created) = api(&app, &owner, "POST", "/businesses", body).await;
    assert_eq!(status, 200, "{created}");
    let id = Uuid::parse_str(created["id"].as_str().unwrap()).unwrap();
    let path = format!("/businesses/{id}");
    let hours = json!({"rentalProfile":{"openingHours":"9 AM to 5 PM"}});
    assert_eq!(
        api(&app, &owner, "PATCH", &path, hours.clone()).await.0,
        403
    );
    sqlx::query("UPDATE businesses SET status='VERIFIED' WHERE id=$1")
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(
        api(&app, &other, "PATCH", &path, hours.clone()).await.0,
        404
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &path, json!({"specialty":"vehicle"}))
            .await
            .0,
        400
    );
    for invalid in [
        json!({"photos":["/private/proof"]}),
        json!({"serviceAreaIds":["missing"]}),
        json!({"documentType":"fake"}),
    ] {
        assert_eq!(
            api(
                &app,
                &owner,
                "PATCH",
                &path,
                json!({"rentalProfile":invalid})
            )
            .await
            .0,
            400
        );
    }
    assert_eq!(api(&app, &owner, "PATCH", &path, hours).await.0, 200);
    let photo = format!("/uploads/{}.jpg", Uuid::new_v4());
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &path,
            json!({"rentalProfile":{"photos":[photo]}})
        )
        .await
        .0,
        200
    );
    let (_, public) = api(&app, &other, "GET", &path, Value::Null).await;
    assert_eq!(public["rentalProfile"]["photos"][0], photo);
    assert!(public.get("documentUrl").is_none());
    assert!(public["rentalProfile"].get("documentType").is_none());
    // No registered city or pickup pin. Coverage alone should make the
    // listing and its stock discoverable in the selected district.
    let city = Uuid::new_v4();
    let region = format!("region-{city}");
    let district = city.to_string();
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateName","districtId")
           VALUES ($1,'DISTRICT',$1,$2,$1)"#,
    )
    .bind(&district)
    .bind(&region)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(r#"INSERT INTO cities (id,name,state,lat,lng) VALUES ($1,$2,$3,9.4,76.5)"#)
        .bind(city)
        .bind(&district)
        .bind(&region)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(
        r#"INSERT INTO rental_items ("businessId","ownerId",name,"hourlyRate")
           VALUES ($1,$2,'Camera',10)"#,
    )
    .bind(id)
    .bind(uid)
    .execute(&state.db)
    .await
    .unwrap();
    let stores = format!("/rentals/stores?cityId={city}");
    let items = format!("/rentals?cityId={city}");
    assert_eq!(
        api(&app, "", "GET", &stores, Value::Null).await.1,
        json!([])
    );
    assert_eq!(api(&app, "", "GET", &items, Value::Null).await.1, json!([]));
    let areas = json!({"rentalProfile":{"serviceAreaIds":[district]}});
    assert_eq!(api(&app, &owner, "PATCH", &path, areas).await.0, 200);
    let (_, listed) = api(&app, "", "GET", &stores, Value::Null).await;
    assert_eq!(listed[0]["id"], json!(id));
    assert_eq!(listed[0]["openingHours"], "9 AM to 5 PM");
    assert_eq!(listed[0]["photos"][0], photo);
    assert!(listed[0].get("documentType").is_none());
    let (_, stock) = api(&app, "", "GET", &items, Value::Null).await;
    assert_eq!(stock[0]["businessId"], json!(id));
    let catalog = format!("/rentals/catalog?districtId={district}");
    let (status, listed) = api(&app, "", "GET", &catalog, Value::Null).await;
    assert_eq!(status, 200, "{listed}");
    assert_eq!(listed[0]["id"], stock[0]["id"]);
    let store = &listed[0]["store"];
    assert!(store.get("phone").is_none() && listed[0].get("ownerId").is_none());
    assert!(listed[0].get("pickupAddress").is_none());
    assert_eq!(store["serviceAreas"], json!([district]));
    assert_eq!(store["description"], "Cameras and lights");
    assert_eq!(store["photos"][0], photo);
    assert!(store.get("documentType").is_none() && store.get("documentUrl").is_none());
    sqlx::query(
        r#"UPDATE rental_items SET "availableUntil"=(now() AT TIME ZONE 'Asia/Kolkata')::date-1
           WHERE "businessId"=$1"#,
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    let inventory = format!("/rentals?businessId={id}");
    for route in [&stores, &inventory, &catalog] {
        assert_eq!(api(&app, "", "GET", route, Value::Null).await.1, json!([]));
    }
    sqlx::query(r#"UPDATE rental_items SET "availableUntil"=NULL WHERE "businessId"=$1"#)
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    let (operator, staff) = user(&state).await;
    let access = format!("{path}/operators/{operator}/access");
    let inventory = format!("{path}/operator-rentals");
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{path}/operators"),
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
            &format!("{path}/operator-invitation"),
            json!({"accept":true})
        )
        .await
        .0,
        200
    );
    assert_eq!(
        api(&app, &other, "PATCH", &access, json!({"enabled":false}))
            .await
            .0,
        403
    );
    for (enabled, expected) in [(false, 403), (true, 200)] {
        assert_eq!(
            api(&app, &owner, "PATCH", &access, json!({"enabled":enabled}))
                .await
                .0,
            200
        );
        assert_eq!(
            api(&app, &staff, "GET", &inventory, Value::Null).await.0,
            expected
        );
    }
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{path}/archive"),
            Value::Null
        )
        .await
        .0,
        200
    );
    assert_eq!(api(&app, &other, "GET", &path, Value::Null).await.0, 404);
    assert_eq!(
        api(&app, "", "GET", &catalog, Value::Null).await.1,
        json!([])
    );
    assert_eq!(
        api(&app, &staff, "GET", &inventory, Value::Null).await.0,
        403
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{path}/restore"),
            Value::Null
        )
        .await
        .0,
        200
    );
    let (_, restored) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(
        api(&app, &staff, "GET", &inventory, Value::Null).await.0,
        200
    );
    assert_eq!(restored["rentalProfile"]["openingHours"], "9 AM to 5 PM");
    assert_eq!(restored["rentalProfile"]["photos"][0], photo);
    assert_eq!(
        restored["rentalProfile"]["documentType"],
        "GST / Trade Licence"
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL marketplace schema"]
async fn rental_customer_district_discovery_and_self_drive_confirmation() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (_, renter) = user(&state).await;
    let region = Uuid::new_v4().simple().to_string();
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateId","stateName","districtId")
          VALUES ($1,'STATE','Home',$1,'Home',NULL),
                 ('a'||$1,'DISTRICT','East',$1,'Home','a'||$1),
                 ('b'||$1,'DISTRICT','West',$1,'Home','b'||$1),
                 ('p'||$1,'PLACE','Village',$1,'Home','a'||$1)"#,
    )
    .bind(&region)
    .execute(&state.db)
    .await
    .unwrap();
    let biz: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status,"locationId",specialty)
           VALUES ($1,'Local Rentals','Village','RENTAL','VERIFIED','p'||$2,'vehicle') RETURNING id"#,
    )
    .bind(uid)
    .bind(&region)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let terms = json!({"track":"vehicle","rentalMode":"self_drive","blackPlateConfirmed":true,
        "vehicleType":"sedans","seats":4,"variant":"Petrol","rates":{"4h_40km":995.5}});
    sqlx::query(
        r#"INSERT INTO rental_items ("ownerId","businessId",name,"hourlyRate","rentalTerms","isAvailable","availableUntil")
           SELECT $1, $2, 'Car '||n, 100, $3, n <> 3,
                  CASE WHEN n=4 THEN CURRENT_DATE-2 END
           FROM generate_series(1,4) AS n"#,
    )
    .bind(uid)
    .bind(biz)
    .bind(&terms)
    .execute(&state.db)
    .await
    .unwrap();
    let east = format!("/rentals/catalog?districtId=a{region}");
    let west = format!("/rentals/catalog?districtId=b{region}");
    let (status, cars) = api(&app, "", "GET", &east, Value::Null).await;
    assert_eq!(status, 200, "{cars}");
    assert_eq!(cars.as_array().unwrap().len(), 2);
    assert_eq!(cars[0]["rentalTerms"], terms);
    assert_eq!(cars[0]["store"]["itemCount"], 2);
    assert_eq!(api(&app, "", "GET", &west, Value::Null).await.1, json!([]));
    let path = format!("/businesses/{biz}");
    let west_only = json!({"rentalProfile":{"serviceAreaIds":[format!("b{region}")]}});
    assert_eq!(api(&app, &owner, "PATCH", &path, west_only).await.0, 200);
    assert_eq!(api(&app, "", "GET", &east, Value::Null).await.1, json!([]));
    let profile = json!({"rentalProfile":{"serviceAreaIds":[region]}});
    assert_eq!(api(&app, &owner, "PATCH", &path, profile).await.0, 200);
    let page = format!("{west}&page=2&limit=1");
    let (_, second) = api(&app, "", "GET", &page, Value::Null).await;
    assert_eq!(second[0]["id"], cars[1]["id"]);
    assert_eq!(second[0]["store"]["itemCount"], 2);

    let reserve = format!("/rentals/{}/reserve", cars[0]["id"].as_str().unwrap());
    let start = chrono::Utc::now() + chrono::Duration::days(3);
    let mut request = json!({"pricingMode":"4h_40km","tripType":"local",
        "startTime":start,"endTime":start+chrono::Duration::hours(4)});
    assert_eq!(
        api(&app, &renter, "POST", &reserve, request.clone())
            .await
            .0,
        400
    );
    request["licenceConfirmed"] = json!(true);
    request["nightHalt"] = json!(true);
    assert_eq!(
        api(&app, &renter, "POST", &reserve, request.clone())
            .await
            .0,
        400
    );
    request["nightHalt"] = json!(false);
    let (status, saved) = api(&app, &renter, "POST", &reserve, request).await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved["priceBreakdown"]["licenceConfirmed"], true);
    assert_eq!(saved["status"], "PENDING_OWNER_CONFIRMATION");
    assert_eq!(saved["paymentStatus"], "NONE");
    assert_eq!(saved["remainingAmount"], saved["totalPrice"]);
    let confirm = format!(
        "/rentals/reservations/{}/confirm",
        saved["id"].as_str().unwrap()
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &confirm, Value::Null).await.0,
        200
    );
    let mine = "/rentals/reservations/my";
    let (_, history) = api(&app, &renter, "GET", mine, Value::Null).await;
    assert_eq!(history.as_array().unwrap().len(), 1);
    assert_eq!(history[0]["item"]["businessName"], "Local Rentals");
    assert_eq!(history[0]["code"], saved["code"]);
    assert_eq!(history[0]["status"], "CONFIRMED");
    assert_eq!(
        api(
            &app,
            &renter,
            "GET",
            &format!("{mine}?offset=1"),
            Value::Null
        )
        .await
        .1,
        json!([])
    );
    assert_eq!(
        api(&app, &owner, "GET", mine, Value::Null).await.1,
        json!([])
    );

    // A legacy quote recorded ₹199.10 even if online checkout was unavailable.
    // Only a captured order (₹199) may reduce the ₹995.50 bill plus ₹5 late fee.
    let id = Uuid::parse_str(saved["id"].as_str().unwrap()).unwrap();
    let settle = format!("/rentals/reservations/{id}/settle");
    for (payment, expected) in [("NONE", "1000.50"), ("ADVANCE_PAID", "801.50")] {
        sqlx::query(
            r#"UPDATE rental_reservations SET status='ACTIVE', "paymentStatus"=$2,
               "advanceAmount"=199.10 WHERE id=$1"#,
        )
        .bind(id)
        .bind(payment)
        .execute(&state.db)
        .await
        .unwrap();
        let (status, bill) = api(&app, &owner, "POST", &settle, json!({"lateFee":5})).await;
        assert_eq!(status, 200, "{bill}");
        assert_eq!(bill["remainingAmount"], expected);
    }
}
