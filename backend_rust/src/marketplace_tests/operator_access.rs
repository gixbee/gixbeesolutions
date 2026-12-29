use super::*;

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn operator_dashboard_separates_owned_pending_active_and_revoked_businesses() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (staff_id, staff) = user(&state).await;
    let (_, stranger) = user(&state).await;
    let access = "/businesses/my-operator-access";
    let owned = "/businesses/my?includePendingActions=true";
    let hall = Uuid::new_v4();
    let caterer = Uuid::new_v4();
    let shop = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO businesses (id,"ownerId",name,location,type,"serviceType",status)
           VALUES ($1,$2,'Hall QA','Kottayam','SERVICE','HALL','VERIFIED'),
                  ($3,$2,'Catering QA','Kochi','SERVICE','CATERING','VERIFIED')"#,
    )
    .bind(hall)
    .bind(owner_id)
    .bind(caterer)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO business_halls ("businessId","hallNumber",name,"coverImageUrl")
           VALUES ($1,1,'Main Hall','/images/hall.jpg')"#,
    )
    .bind(hall)
    .execute(&state.db)
    .await
    .unwrap();
    for id in [hall, caterer] {
        super::service_subscriptions::paid(&state, id, "STARTER").await;
        let path = format!("/businesses/{id}/operators");
        assert_eq!(
            api(&app, &owner, "POST", &path, json!({"userId":staff_id}))
                .await
                .0,
            200
        );
    }
    // Invitations alone are enough for entry, even when the owner list is empty.
    assert_eq!(
        api(&app, &staff, "GET", owned, Value::Null).await.1,
        json!([])
    );
    let (_, pending) = api(&app, &staff, "GET", access, Value::Null).await;
    assert_eq!(pending.as_array().unwrap().len(), 2);
    for item in pending.as_array().unwrap() {
        assert_eq!(item["status"], "INVITED");
        assert_eq!(item["canViewSchedule"], false);
        assert!(item["location"].is_null() && item["coverImageUrl"].is_null());
    }
    let accept = format!("/businesses/{hall}/operator-invitation");
    assert_eq!(
        api(&app, &stranger, "PATCH", &accept, json!({"accept":true}))
            .await
            .0,
        404
    );
    assert_eq!(
        api(&app, &staff, "PATCH", &accept, json!({"accept":true}))
            .await
            .0,
        200
    );
    sqlx::query(
        r#"INSERT INTO businesses (id,"ownerId",name,location,type,status)
           VALUES ($1,$2,'My shop','Kollam','SHOP','PENDING')"#,
    )
    .bind(shop)
    .bind(staff_id)
    .execute(&state.db)
    .await
    .unwrap();
    let (_, mine) = api(&app, &staff, "GET", owned, Value::Null).await;
    assert_eq!(mine.as_array().unwrap().len(), 1);
    assert_eq!(mine[0]["id"], json!(shop));
    let (_, mixed) = api(&app, &staff, "GET", access, Value::Null).await;
    let grants = mixed.as_array().unwrap();
    assert_eq!(grants.len(), 2);
    let active = grants
        .iter()
        .find(|item| item["businessId"] == json!(hall))
        .unwrap();
    assert_eq!(active["status"], "ACTIVE");
    assert_eq!(active["location"], "Kottayam");
    assert_eq!(active["coverImageUrl"], "/images/hall.jpg");
    assert!(active.get("documentUrl").is_none());
    assert!(grants
        .iter()
        .any(|item| item["businessId"] == json!(caterer) && item["status"] == "INVITED"));
    let (_, manager) = api(&app, &owner, "GET", owned, Value::Null).await;
    assert!(manager
        .as_array()
        .unwrap()
        .iter()
        .any(|item| item["id"] == json!(hall) && item["coverImageUrl"] == "/images/hall.jpg"));
    let decline = format!("/businesses/{caterer}/operator-invitation");
    assert_eq!(
        api(&app, &staff, "PATCH", &decline, json!({"accept":false}))
            .await
            .0,
        200
    );
    assert_eq!(
        api(&app, &staff, "GET", access, Value::Null).await.1,
        json!([active])
    );
    let revoke = format!("/businesses/{hall}/operators/{staff_id}");
    assert_eq!(
        api(&app, &owner, "DELETE", &revoke, Value::Null).await.0,
        200
    );
    assert_eq!(
        api(&app, &staff, "GET", access, Value::Null).await.1,
        json!([])
    );
    assert_eq!(api(&app, &staff, "GET", owned, Value::Null).await.1, mine);
}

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
    shop_subscriptions::paid(&state, shop, "STARTER").await;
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
    super::service_subscriptions::paid(&state, id, "STARTER").await;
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
