use super::*;

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn operator_shop_redemption_requires_verified_active_access_and_a_valid_role() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (cashier_id, cashier) = user(&state).await;
    let (customer_id, _) = user(&state).await;
    let shop: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status)
           VALUES ($1,'Shop QA','Kochi','SHOP','PENDING') RETURNING id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let code = format!(
        "GX-{}",
        &Uuid::new_v4().simple().to_string().to_uppercase()[..12]
    );
    sqlx::query(
        r#"WITH offer AS (INSERT INTO shop_offers ("businessId",kind,title,code,category,"claimMode")
               VALUES ($1,'NORMAL','Staff claim','CLAIM','Retail','CLAIM') RETURNING id)
           INSERT INTO shop_offer_claims ("offerId","customerId",code)
           SELECT id,$2,$3 FROM offer"#,
    ).bind(shop).bind(customer_id).bind(&code).execute(&state.db).await.unwrap();
    let root = format!("/businesses/{shop}");
    let invite = format!("{root}/operators");
    let redeem = format!("{root}/operator-redemptions");
    let claim = json!({"code":code});
    let access = "/businesses/my-operator-access";
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &invite,
            json!({"userId":cashier_id,"role":"TRAINER"})
        )
        .await
        .0,
        400
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &invite,
            json!({"userId":cashier_id,"role":"CASHIER"})
        )
        .await
        .0,
        200
    );
    assert_eq!(
        api(
            &app,
            &cashier,
            "PATCH",
            &format!("{root}/operator-invitation"),
            json!({"accept":true})
        )
        .await
        .0,
        200
    );
    assert_eq!(
        api(&app, &cashier, "GET", access, Value::Null).await.1[0]["canRedeem"],
        false
    );
    assert_eq!(
        api(&app, &cashier, "POST", &redeem, claim.clone()).await.0,
        403
    );
    sqlx::query("UPDATE businesses SET status='VERIFIED' WHERE id=$1")
        .bind(shop)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(
        api(&app, &cashier, "GET", access, Value::Null).await.1[0]["canRedeem"],
        true
    );
    assert_eq!(
        api(&app, &cashier, "POST", &redeem, claim.clone()).await.1["offerTitle"],
        "Staff claim"
    );
    assert_eq!(
        api(&app, &cashier, "POST", &redeem, claim.clone()).await.0,
        409
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "DELETE",
            &format!("{invite}/{cashier_id}"),
            Value::Null
        )
        .await
        .0,
        200
    );
    assert_eq!(api(&app, &cashier, "POST", &redeem, claim).await.0, 403);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn operator_invitation_role_changes_downgrade_and_revocation() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (staff_id, staff) = user(&state).await;
    let (_, stranger) = user(&state).await;
    let id: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,"serviceType",status)
           VALUES ($1,'Operator QA','Kochi','SERVICE','PHOTOGRAPHY','VERIFIED') RETURNING id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let root = format!("/businesses/{id}");
    let invite = format!("{root}/operators");
    let update = format!("{invite}/{staff_id}");
    let respond = format!("{root}/operator-invitation");
    let schedule = format!("{root}/operator-schedule");
    let day = (chrono::Utc::now() + chrono::Duration::days(8)).date_naive();
    let block = format!("{root}/calendar/offline");
    let release = format!("{block}?date={day}");
    let access = "/businesses/my-operator-access";
    let role = json!({"userId":staff_id,"role":"OPERATOR"});
    let trainer = json!({"role":"TRAINER"});
    let accept = json!({"accept":true});
    let date = json!({"date":day});
    let invalid = json!({"userId":staff_id,"role":"CASHIER"});
    assert_eq!(api(&app, &owner, "POST", &invite, invalid).await.0, 400);
    assert_eq!(
        api(&app, &stranger, "POST", &invite, role.clone()).await.0,
        404
    );
    assert_eq!(
        api(&app, &owner, "POST", &invite, role.clone()).await.0,
        200
    );
    assert_eq!(
        api(&app, &owner, "POST", &invite, role.clone()).await.0,
        409
    );
    let phone = format!("test-{}", staff_id.simple());
    let (status, invited) = api(&app, &owner, "GET", &invite, Value::Null).await;
    assert_eq!(status, 200);
    assert_eq!(invited[0]["userId"], json!(staff_id));
    assert_eq!(invited[0]["name"], "Contract User");
    assert_eq!(invited[0]["phoneNumber"], phone);
    assert_eq!(invited[0]["status"], "INVITED");
    assert_eq!(
        api(&app, &stranger, "GET", &invite, Value::Null).await.0,
        404
    );
    assert_eq!(
        api(&app, &staff, "GET", &schedule, Value::Null).await.0,
        404
    );
    assert_eq!(
        api(&app, &staff, "PATCH", &respond, json!({"accept":false}))
            .await
            .0,
        200
    );
    assert_eq!(
        api(&app, &staff, "GET", access, Value::Null).await.1,
        json!([])
    );
    assert_eq!(
        api(&app, &owner, "POST", &invite, role.clone()).await.0,
        200
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &update,
            json!({"role":"RECEPTIONIST"})
        )
        .await
        .1["status"],
        "INVITED"
    );
    assert_eq!(
        api(&app, &staff, "PATCH", &respond, accept.clone()).await.0,
        200
    );
    let (_, grants) = api(&app, &staff, "GET", access, Value::Null).await;
    assert!(grants[0].get("phoneNumber").is_none());
    assert_eq!(api(&app, &staff, "GET", &invite, Value::Null).await.0, 404);
    let (_, active) = api(&app, &owner, "GET", &invite, Value::Null).await;
    assert_eq!(active[0]["phoneNumber"], phone);
    assert_eq!(active[0]["status"], "ACTIVE");
    assert_eq!(grants[0]["role"], "RECEPTIONIST");
    assert_eq!(grants[0]["canManageSchedule"], true);
    assert_eq!(grants[0]["canManageHiring"], false);
    assert_eq!(
        api(&app, &staff, "PATCH", &update, trainer.clone()).await.0,
        404
    );
    assert_eq!(api(&app, &staff, "POST", &block, date.clone()).await.0, 200);
    assert_eq!(
        api(&app, &owner, "PATCH", &update, trainer).await.1["status"],
        "ACTIVE"
    );
    let (code, view) = api(&app, &staff, "GET", &schedule, Value::Null).await;
    assert_eq!(code, 200, "{view}");
    assert_eq!(view["canManageSchedule"], false);
    assert_eq!(view["outsideBookings"], false);
    assert_eq!(view["releasableDays"], json!([]));
    assert_eq!(
        api(&app, &staff, "DELETE", &release, Value::Null).await.0,
        404
    );
    assert_eq!(api(&app, &staff, "POST", &block, date).await.0, 404);
    assert_eq!(
        api(&app, &owner, "PATCH", &update, json!({"role":"MANAGER"}))
            .await
            .0,
        200
    );
    assert_eq!(
        api(&app, &staff, "DELETE", &release, Value::Null).await.0,
        200
    );
    assert_eq!(
        api(&app, &owner, "DELETE", &update, Value::Null).await.0,
        200
    );
    assert_eq!(
        api(&app, &owner, "GET", &invite, Value::Null).await.1,
        json!([])
    );
    assert_eq!(
        api(&app, &staff, "GET", &schedule, Value::Null).await.0,
        404
    );
    assert_eq!(
        api(&app, &staff, "PATCH", &respond, accept.clone()).await.0,
        409
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &update, json!({"role":"MANAGER"}))
            .await
            .0,
        404
    );
    assert_eq!(api(&app, &owner, "POST", &invite, role).await.0, 200);
    assert_eq!(
        api(&app, &owner, "DELETE", &update, Value::Null).await.0,
        200
    );
    assert_eq!(api(&app, &staff, "PATCH", &respond, accept).await.0, 409);
    assert_eq!(
        api(&app, &staff, "GET", access, Value::Null).await.1,
        json!([])
    );
}
