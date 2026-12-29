use super::*;

#[tokio::test]
#[ignore = "Requires a disposable contract database"]
async fn makeup_calendar_shares_ist_days_with_operators_and_serializes_daily_capacity() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (staff_id, staff) = user(&state).await;
    let (other_id, other) = user(&state).await;
    let business: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,type,location,status,"eventServices")
           VALUES ($1,'Studio','SERVICE','Kochi','VERIFIED','["MAKEUP"]'::jsonb) RETURNING id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    super::service_subscriptions::paid(&state, business, "STARTER").await;
    sqlx::query(
        r#"INSERT INTO business_operators ("businessId","userId",role,status)
        VALUES ($1,$2,'OPERATOR','ACTIVE'),($1,$3,'OPERATOR','INVITED')"#,
    )
    .bind(business)
    .bind(staff_id)
    .bind(other_id)
    .execute(&state.db)
    .await
    .unwrap();
    let calendar = format!("/events/vendor/calendar/{business}");
    let base = format!("{calendar}/makeup");
    let month = format!("{base}?month=2032-01-01");
    let day = "2032-01-01";
    let (status, _) = api(&app, &other, "GET", &month, json!({})).await;
    assert_eq!(status, 404);
    let mut booking = json!({"date":day,"client":"Anu","operatorId":other_id,"source":"offline"});
    assert_eq!(
        api(&app, &owner, "POST", &base, booking.clone()).await.0,
        400
    );
    booking["operatorId"] = json!(staff_id);
    let (status, body) = api(
        &app,
        &owner,
        "PUT",
        &base,
        json!({"date":day,"status":"UNAVAILABLE","note":"Private event"}),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    let (status, row) = api(&app, &staff, "POST", &base, booking.clone()).await;
    assert_eq!(status, 200, "{row}");
    let id = row["id"].as_str().unwrap();
    let (status, body) = api(&app, &staff, "GET", &month, json!({})).await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["operators"].as_array().unwrap().len(), 2);
    assert_eq!(body["days"][0]["note"], "Private event");
    assert_eq!(body["bookings"][0]["details"]["client"], "Anu");
    let prev = api(
        &app,
        &owner,
        "GET",
        &format!("{base}?month=2031-12-01"),
        json!({}),
    )
    .await
    .1;
    assert_eq!(prev["bookings"], json!([]));
    booking["client"] = json!("Anu Rao");
    booking["startMinute"] = json!(540);
    booking["endMinute"] = json!(720);
    let (status, body) = api(
        &app,
        &owner,
        "PUT",
        &format!("{base}/{id}"),
        booking.clone(),
    )
    .await;
    assert_eq!(status, 200, "{body}");
    let history = api(
        &app,
        &owner,
        "GET",
        &format!("{calendar}/{id}/history"),
        json!({}),
    )
    .await
    .1;
    assert_eq!(history[0]["previous"]["details"]["client"], "Anu");
    assert_eq!(history[0]["current"]["details"]["client"], "Anu Rao");
    for flag in ["FULL", "OPEN"] {
        assert_eq!(
            api(
                &app,
                &owner,
                "PUT",
                &base,
                json!({"date":day,"status":flag})
            )
            .await
            .0,
            200
        );
        assert_eq!(
            api(&app, &staff, "POST", &base, booking.clone()).await.0,
            if flag == "FULL" { 409 } else { 200 }
        );
    }
    let (a, b) = tokio::join!(
        api(&app, &staff, "POST", &base, booking.clone()),
        api(&app, &owner, "POST", &base, booking.clone())
    );
    assert!(matches!((a.0, b.0), (200, 409) | (409, 200)), "{a:?} {b:?}");
    assert_eq!(
        api(
            &app,
            &owner,
            "DELETE",
            &format!("{calendar}/{id}"),
            json!({})
        )
        .await
        .0,
        200
    );
    assert_eq!(api(&app, &owner, "POST", &base, booking).await.0, 200);
}
