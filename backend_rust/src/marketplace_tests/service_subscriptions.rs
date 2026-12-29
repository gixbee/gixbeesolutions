//! Per-business subscription contracts, independent of payment gateway credentials.
use super::{api, earn_hourly::admin, fixture, json, user, AppState, Router, Uuid, Value};

async fn service(state: &AppState, owner: Uuid) -> Uuid {
    sqlx::query_scalar(r#"INSERT INTO businesses ("ownerId",name,location,type,status,"serviceType","eventServices")
        VALUES ($1,'Studio','Kochi','SERVICE','VERIFIED','PHOTOGRAPHY','["PHOTOGRAPHY","DECORATION"]') RETURNING id"#)
        .bind(owner).fetch_one(&state.db).await.unwrap()
}

pub(crate) async fn paid(state: &AppState, service: Uuid, plan: &str) {
    sqlx::query(r#"WITH payment AS (
        INSERT INTO payment_orders ("userId",amount,purpose,status,"razorpayOrderId",meta)
        SELECT b."ownerId",p.price_paise/100,'SERVICE_SUBSCRIPTION','CREDITED',gen_random_uuid()::text,
            jsonb_build_object('businessId',b.id,'planCode',p.code,'action','PURCHASE')
        FROM businesses b CROSS JOIN service_subscription_plans p WHERE b.id=$1 AND p.code=$2
        RETURNING id,amount
    ) INSERT INTO service_subscription_grants (business_id,payment_order_id,plan_code,action,amount_paise,starts_at,expires_at)
      SELECT $1,id,$2,'PURCHASE',(amount*100)::bigint,now(),now()+interval '30 days' FROM payment"#)
      .bind(service).bind(plan).execute(&state.db).await.unwrap();
}

pub(super) async fn expire(state: &AppState, service: Uuid) {
    sqlx::query("UPDATE service_subscription_grants SET starts_at=now()-interval '30 days', expires_at=now() WHERE business_id=$1")
        .bind(service).execute(&state.db).await.unwrap();
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    let (status, data) = api(app, token, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{path} {data}");
    data
}

fn catalogue(n: usize, photos: usize) -> Value {
    let items: Vec<_> = (1..=n)
        .map(|i| {
            json!({
                "kind": "PACKAGE", "id": Uuid::from_u128(i as u128),
                "name": format!("Option {i}"), "price": 500
            })
        })
        .collect();
    let urls: Vec<_> = (1..=photos).map(|i| format!("/uploads/{i}.jpg")).collect();
    json!({"items":items,"photos":urls})
}

async fn save(app: &Router, token: &str, path: &str, revision: i32, data: Value, expected: u16) {
    let (status, body) = api(
        app,
        token,
        "PUT",
        path,
        json!({"catalogue":data,"revision":revision}),
    )
    .await;
    assert_eq!(status, expected, "{path}: {body}");
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn legacy_service_payment_honours_existing_businesses_once() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let first = service(&state, owner_id).await;
    let second = service(&state, owner_id).await;
    paid(&state, first, "STARTER").await;
    let order: Uuid = sqlx::query_scalar(
        r#"INSERT INTO payment_orders ("userId",amount,purpose,status,"razorpayOrderId")
           VALUES ($1,999,'PLATFORM_PLAN','CREDITED',gen_random_uuid()::text) RETURNING id"#,
    )
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let meta = json!({"family":"SERVICE","tier":"STANDARD","planCode":"service_standard","capacity":3,"days":30});
    crate::plans::fulfil(&state, &owner_id.to_string(), order, &meta)
        .await
        .unwrap();
    let later = service(&state, owner_id).await;
    crate::plans::fulfil(&state, &owner_id.to_string(), order, &meta)
        .await
        .unwrap();
    for (id, plan) in [(first, "PRO"), (second, "PRO"), (later, "FREE")] {
        let sub = get(
            &app,
            &owner,
            &format!("/businesses/{id}/service-subscription"),
        )
        .await;
        assert_eq!(sub["planCode"], plan);
    }
    let preserved: bool = sqlx::query_scalar(
        "SELECT expires_at BETWEEN now()+interval '59 days' AND now()+interval '61 days'
         FROM service_current_plan($1)",
    )
    .bind(first)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(preserved);
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn service_limits_are_per_listing_and_preserve_data_after_expiry() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (_, stranger) = user(&state).await;
    let id = service(&state, uid).await;
    let second = service(&state, uid).await;
    let path = format!("/events/catalogues/{id}/PHOTOGRAPHY");
    let subscription = format!("/businesses/{id}/service-subscription");
    assert_eq!(
        api(&app, &stranger, "GET", &subscription, Value::Null)
            .await
            .0,
        404
    );
    let free = get(&app, &owner, &subscription).await;
    assert_eq!(free["planCode"], "FREE");
    assert_eq!(free["plans"].as_array().unwrap().len(), 3);
    assert_eq!(free["plans"][0]["onlineCalendar"], false);
    assert_eq!(free["plans"][1]["pricePaise"], 19900);
    assert_eq!(free["plans"][2]["pricePaise"], 39900);
    assert!(free["plans"][1]["generalOffers"].is_null());
    let mut settings = catalogue(1, 0);
    settings["maxBookingsPerDay"] = json!(3);
    save(&app, &owner, &path, 0, settings, 403).await;
    save(&app, &owner, &path, 0, catalogue(3, 3), 200).await;
    save(&app, &owner, &path, 1, catalogue(4, 3), 409).await;
    let mut extra_draft = catalogue(4, 3);
    extra_draft["items"][3]["active"] = json!(false);
    save(&app, &owner, &path, 1, extra_draft, 409).await;
    save(&app, &owner, &path, 1, catalogue(3, 4), 409).await;
    save(
        &app,
        &owner,
        &format!("/events/catalogues/{id}/DECORATION"),
        0,
        catalogue(1, 0),
        409,
    )
    .await;
    paid(&state, id, "STARTER").await;
    assert_eq!(
        get(
            &app,
            &owner,
            &format!("/businesses/{second}/service-subscription")
        )
        .await["planCode"],
        "FREE"
    );
    save(&app, &owner, &path, 1, catalogue(8, 6), 200).await;
    save(&app, &owner, &path, 2, catalogue(9, 6), 409).await;
    save(&app, &owner, &path, 2, catalogue(8, 7), 409).await;
    paid(&state, id, "PRO").await;
    save(&app, &owner, &path, 2, catalogue(20, 12), 200).await;
    save(&app, &owner, &path, 3, catalogue(21, 12), 409).await;
    save(&app, &owner, &path, 3, catalogue(20, 13), 409).await;
    expire(&state, id).await;
    let expired = get(&app, &owner, &subscription).await;
    assert_eq!(expired["planCode"], "FREE");
    assert_eq!(expired["status"], "EXPIRED");
    assert_eq!(expired["usage"]["packages"], 20);
    assert_eq!(expired["usage"]["photos"], 12);
    let mut over = catalogue(20, 12);
    over["photos"][0] = json!("/uploads/new.jpg");
    save(&app, &owner, &path, 3, over, 409).await;
    let mut changed = catalogue(20, 12);
    changed["items"][0]["id"] = json!(Uuid::new_v4());
    save(&app, &owner, &path, 3, changed, 409).await;
    let mut retained = catalogue(20, 12);
    for item in &mut retained["items"].as_array_mut().unwrap()[2..] {
        item["active"] = json!(false);
    }
    save(&app, &owner, &path, 3, retained.clone(), 200).await;
    retained["items"][2]["active"] = json!(true);
    save(&app, &owner, &path, 4, retained.clone(), 200).await;
    retained["items"][3]["active"] = json!(true);
    save(&app, &owner, &path, 5, retained, 409).await;
    let details = get(&app, &owner, &path).await;
    assert_eq!(details["catalogue"]["items"].as_array().unwrap().len(), 20);
    assert_eq!(details["catalogue"]["photos"].as_array().unwrap().len(), 12);
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn service_operator_seats_and_admin_history_follow_current_entitlements() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let id = service(&state, uid).await;
    let path = format!("/businesses/{id}/operators");
    let (first, staff) = user(&state).await;
    let invite = |user: Uuid| {
        api(
            &app,
            &owner,
            "POST",
            &path,
            json!({"userId":user,"role":"OPERATOR"}),
        )
    };
    assert_eq!(invite(first).await.0, 409);
    paid(&state, id, "STARTER").await;
    assert_eq!(invite(first).await.0, 200);
    assert_eq!(
        api(
            &app,
            &staff,
            "PATCH",
            &format!("/businesses/{id}/operator-invitation"),
            json!({"accept":true})
        )
        .await
        .0,
        200
    );
    let (a, _) = user(&state).await;
    let (b, _) = user(&state).await;
    let (x, y) = tokio::join!(invite(a), invite(b));
    assert!(matches!((x.0, y.0), (200, 409) | (409, 200)));
    let base = "/businesses/admin/service-subscriptions";
    let details = format!("{base}/{id}");
    assert_eq!(api(&app, &owner, "GET", &details, Value::Null).await.0, 403);
    let admin_token = admin(&state, "OPERATOR", &["businesses"]);
    let listing = get(&app, &admin_token, &format!("{base}?q={id}")).await;
    let row = &listing["items"][0];
    assert_eq!(row["plan"], "STARTER");
    assert_eq!(row["activeOperators"], 1);
    assert_eq!(row["pendingOperators"], 1);
    assert_eq!(row["limits"]["packages"], 8);
    assert_eq!(row["offlineCalendar"], true);
    sqlx::query("UPDATE businesses SET status='PENDING' WHERE id=$1")
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    let pending = get(&app, &admin_token, &details).await;
    assert_eq!(pending["business"]["plan"], "STARTER");
    assert_eq!(pending["business"]["onlineCalendar"], false);
    sqlx::query("UPDATE businesses SET status='VERIFIED' WHERE id=$1")
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    paid(&state, id, "PRO").await;
    for _ in 0..3 {
        assert_eq!(invite(user(&state).await.0).await.0, 200);
    }
    assert_eq!(invite(user(&state).await.0).await.0, 409);
    expire(&state, id).await;
    let report = get(&app, &admin_token, &details).await;
    assert_eq!(report["business"]["plan"], "FREE");
    assert_eq!(report["business"]["onlineCalendar"], false);
    assert_eq!(report["business"]["activeOperators"], 0);
    assert_eq!(report["payments"].as_array().unwrap().len(), 2);
    assert!(get(&app, &owner, &path)
        .await
        .as_array()
        .unwrap()
        .iter()
        .all(|o| o["planAllowed"] == false));
    let count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM service_operator_activity WHERE business_id=$1")
            .bind(id)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(count, 6);
    let pricing = admin(&state, "OPERATOR", &["pricing-policies"]);
    for (key, value, status) in [
        ("STARTER.packages", "8", 200),
        ("STARTER.photos", "13", 400),
        ("FREE.operators", "1", 400),
        ("FREE.daily_batches", "1", 400),
    ] {
        assert_eq!(
            api(
                &app,
                &pricing,
                "PATCH",
                &format!("/master-admin/settings/pricing?key=services.{key}"),
                json!({"value":value})
            )
            .await
            .0,
            status
        );
    }
}
