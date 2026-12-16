use super::{api, fixture, user, AppState, Router};
use serde_json::{json, Value};
use uuid::Uuid;

async fn rental(state: &AppState, app: &Router, owner: Uuid, token: &str) -> (Uuid, Uuid) {
    let business = sqlx::query_scalar::<_, Uuid>(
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
            "businessId":business, "name":"Test camera", "hourlyRate":100, "dailyRate":1000,
            "quantity":1, "minHoursToRent":2, "pickupAddress":"Kochi", "pickupLat":9.99, "pickupLng":76.28
        }),
    )
    .await;
    assert_eq!(status, 200, "{item}");
    (
        business,
        Uuid::parse_str(item["id"].as_str().unwrap()).unwrap(),
    )
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL marketplace and operator schema"]
async fn delegated_rentals_are_business_scoped_and_cannot_decide_requests() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (other_id, other) = user(&state).await;
    let (staff_id, staff) = user(&state).await;
    let (_, renter) = user(&state).await;
    let (business, item) = rental(&state, &app, owner_id, &owner).await;
    let (elsewhere, foreign_item) = rental(&state, &app, other_id, &other).await;
    let root = format!("/businesses/{business}");
    let stock = format!("{root}/operator-rentals");
    let visibility = format!("{stock}/{item}/availability");
    let hide = json!({"isAvailable":false});
    let (status, invitation) = api(
        &app,
        &owner,
        "POST",
        &format!("{root}/operators"),
        json!({"userId":staff_id,"role":"OPERATOR"}),
    )
    .await;
    assert_eq!(status, 200, "{invitation}");
    assert_eq!(api(&app, &staff, "GET", &stock, Value::Null).await.0, 403);
    let (status, accepted) = api(
        &app,
        &staff,
        "PATCH",
        &format!("{root}/operator-invitation"),
        json!({"accept":true}),
    )
    .await;
    assert_eq!(status, 200, "{accepted}");
    let (status, page) = api(&app, &staff, "GET", &stock, Value::Null).await;
    assert_eq!(status, 200, "{page}");
    assert_eq!(
        page["items"],
        json!([{"id":item,"name":"Test camera","quantity":1,"isAvailable":true}])
    );
    assert_eq!(
        api(
            &app,
            &staff,
            "GET",
            &format!("/businesses/{elsewhere}/operator-rentals"),
            Value::Null
        )
        .await
        .0,
        403
    );
    assert_eq!(
        api(
            &app,
            &staff,
            "PATCH",
            &format!("{stock}/{foreign_item}/availability"),
            hide.clone()
        )
        .await
        .0,
        404
    );
    for visible in [false, true] {
        let (status, changed) = api(
            &app,
            &staff,
            "PATCH",
            &visibility,
            json!({"isAvailable":visible}),
        )
        .await;
        assert_eq!(status, 200, "{changed}");
        let (_, persisted) = api(&app, &staff, "GET", &stock, Value::Null).await;
        assert_eq!(persisted["items"][0]["isAvailable"], visible);
    }
    let start = chrono::Utc::now() + chrono::Duration::days(2);
    let (status, reservation) = api(
        &app, &renter, "POST", &format!("/rentals/{item}/reserve"),
        json!({"startTime":start.to_rfc3339(),"endTime":(start+chrono::Duration::hours(8)).to_rfc3339()}),
    ).await;
    assert_eq!(status, 200, "{reservation}");
    let (status, open) = api(
        &app,
        &staff,
        "GET",
        &format!("{stock}?view=requests"),
        Value::Null,
    )
    .await;
    assert_eq!(status, 200, "{open}");
    assert_eq!(open["items"].as_array().unwrap().len(), 1);
    let request = &open["items"][0];
    assert_eq!(request["name"], "Test camera");
    assert_eq!(request["status"], "PENDING_OWNER_CONFIRMATION");
    for key in [
        "renterId",
        "fulfillmentAddress",
        "totalPrice",
        "paymentStatus",
        "handoverOtp",
        "returnOtp",
    ] {
        assert!(
            request.get(key).is_none(),
            "unexpected operator field {key}"
        );
    }
    // A pending request must remain confirmable by the owner.
    assert_eq!(
        api(&app, &staff, "PATCH", &visibility, hide.clone())
            .await
            .0,
        409
    );
    let decision = format!(
        "/rentals/reservations/{}/confirm",
        reservation["id"].as_str().unwrap()
    );
    assert_eq!(
        api(&app, &staff, "PATCH", &decision, Value::Null).await.0,
        403
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &decision, Value::Null).await.0,
        200
    );
    let revoke = format!("{root}/operators/{staff_id}");
    assert_eq!(
        api(&app, &owner, "DELETE", &revoke, Value::Null).await.0,
        200
    );
    assert_eq!(api(&app, &staff, "GET", &stock, Value::Null).await.0, 403);
    assert_eq!(api(&app, &staff, "PATCH", &visibility, hide).await.0, 403);
}
