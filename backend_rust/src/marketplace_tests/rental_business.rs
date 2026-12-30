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
