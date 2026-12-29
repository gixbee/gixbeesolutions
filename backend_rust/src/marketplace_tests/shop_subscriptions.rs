//! Shop HTTP contracts. The separate capture tests exercise the payment gateway boundary.
use super::{api, earn_hourly::admin, fixture, json, user, AppState, Router, Uuid, Value};

async fn shop(state: &AppState, owner: Uuid) -> Uuid {
    sqlx::query_scalar(r#"INSERT INTO businesses ("ownerId",name,location,type,status,"hiringProfile")
        VALUES ($1,'Store','Kochi','SHOP','VERIFIED','{"shopCategory":"Electronics"}') RETURNING id"#)
        .bind(owner).fetch_one(&state.db).await.unwrap()
}

pub(super) async fn paid(state: &AppState, shop: Uuid, plan: &str) {
    sqlx::query(r#"WITH payment AS (
        INSERT INTO payment_orders ("userId",amount,purpose,status,"razorpayOrderId",meta)
        SELECT b."ownerId",p.price_paise/100,'SHOP_SUBSCRIPTION','CREDITED',gen_random_uuid()::text,
            jsonb_build_object('businessId',b.id,'planCode',p.code,'action','PURCHASE')
        FROM businesses b CROSS JOIN shop_subscription_plans p WHERE b.id=$1 AND p.code=$2
        RETURNING id,amount
    ) INSERT INTO shop_subscription_grants (business_id,payment_order_id,plan_code,action,amount_paise,starts_at,expires_at)
      SELECT $1,id,$2,'PURCHASE',(amount*100)::bigint,now(),now()+interval '30 days' FROM payment"#)
      .bind(shop).bind(plan).execute(&state.db).await.unwrap();
}

pub(super) async fn buy_coins(state: &AppState, customer: Uuid) {
    let order = format!("order_{}", Uuid::new_v4().simple());
    sqlx::query(
        r#"INSERT INTO payment_orders ("userId",amount,purpose,status,"razorpayOrderId",meta)
           VALUES ($1,2,'SHOP_COUPON_COINS','CREATED',$2,'{"coins":2}')"#,
    )
    .bind(customer)
    .bind(&order)
    .execute(&state.db)
    .await
    .unwrap();
    let mut payment = json!({
        "order_id":order,"id":format!("pay_{}",Uuid::new_v4().simple()),
        "amount":100,"currency":"INR","status":"captured"
    });
    assert!(
        crate::payments::fulfil_captured_order(state, &order, &payment)
            .await
            .is_err()
    );
    payment["amount"] = json!(200);
    let (a, b) = tokio::join!(
        crate::payments::fulfil_captured_order(state, &order, &payment),
        crate::payments::fulfil_captured_order(state, &order, &payment)
    );
    a.unwrap();
    b.unwrap();
    let credited: i64 = sqlx::query_scalar(
        r#"SELECT sum(l.amount) FROM shop_coupon_coin_ledger l JOIN payment_orders p ON p.id=l.payment_id
           WHERE p.status='CREDITED' AND p."razorpayOrderId"=$1 AND l.user_id=$2"#,
    ).bind(&order).bind(customer).fetch_one(&state.db).await.unwrap();
    assert_eq!(credited, 2);
}

async fn expire(state: &AppState, shop: Uuid) {
    sqlx::query("UPDATE shop_subscription_grants SET starts_at=now()-interval '30 days', expires_at=now() WHERE business_id=$1")
        .bind(shop).execute(&state.db).await.unwrap();
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    let (status, data) = api(app, token, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{path} {data}");
    data
}

fn batch(n: i32) -> Value {
    json!({"claimMode":"CLAIM","claimLimit":n,"kind":"NORMAL","title":"Coupon"})
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_legacy_conversion_does_not_shorten_paid_time_or_follow_the_owner() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let id = shop(&state, owner_id).await;
    paid(&state, id, "STARTER").await;
    let order = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO payment_orders (id,"userId",amount,purpose,status,"razorpayOrderId")
        VALUES ($1,$2,499,'PLATFORM_PLAN','CREDITED',gen_random_uuid()::text)"#,
    )
    .bind(order)
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    let meta = json!({"family":"SHOP","tier":"STANDARD","planCode":"shop_standard","capacity":0,"days":30});
    crate::plans::fulfil(&state, &owner_id.to_string(), order, &meta)
        .await
        .unwrap();
    let later = shop(&state, owner_id).await;
    crate::plans::fulfil(&state, &owner_id.to_string(), order, &meta)
        .await
        .unwrap();
    let expiry: bool =
        sqlx::query_scalar("SELECT expires_at>now()+interval '59 days' FROM shop_current_plan($1)")
            .bind(id)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert!(expiry);
    assert_eq!(
        get(&app, &owner, &format!("/businesses/{id}/subscription")).await["planCode"],
        "PRO"
    );
    assert_eq!(
        get(&app, &owner, &format!("/businesses/{later}/subscription")).await["planCode"],
        "FREE"
    );
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_limits_use_pricing_permissions_and_protect_locked_features() {
    let (state, app) = fixture().await;
    let pricing = admin(&state, "OPERATOR", &["pricing-policies"]);
    let reports = admin(&state, "OPERATOR", &["businesses"]);
    let root = "/master-admin/settings/pricing";
    let key = "shops.STARTER.coupons_per_batch";
    let path = format!("{root}?key={key}");
    let settings = get(&app, &pricing, root).await;
    let row = settings["items"]
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["key"] == key)
        .unwrap();
    assert_eq!(row["value"], "20");
    assert_eq!(
        api(&app, &reports, "PATCH", &path, json!({"value":"25"}))
            .await
            .0,
        403
    );
    assert_eq!(
        api(&app, &pricing, "PATCH", &path, json!({"value":"101"}))
            .await
            .0,
        400
    );
    assert_eq!(
        api(
            &app,
            &pricing,
            "PATCH",
            &format!("{root}?key=shops.FREE.operators"),
            json!({"value":"1"})
        )
        .await
        .0,
        400
    );
    // Exercise the audited write without changing the shared fixture's limits.
    let (status, result) = api(&app, &pricing, "PATCH", &path, json!({"value":"20"})).await;
    assert_eq!(status, 200, "{result}");
    let audited:bool=sqlx::query_scalar(r#"SELECT EXISTS(SELECT FROM master_data_audit
        WHERE section='pricing_policies' AND "entityType"='shop_subscription_plan' AND "entityId"=$1)"#)
        .bind(key).fetch_one(&state.db).await.unwrap();
    assert!(audited);
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_tiers_scope_limits_to_one_shop_and_preserve_listing_on_expiry() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (worker, other) = user(&state).await;
    let id = shop(&state, owner_id).await;
    let second = shop(&state, owner_id).await;
    let root = format!("/businesses/{id}");
    let sub = format!("{root}/subscription");
    let offers = format!("{root}/offers");
    let ops = format!("{root}/operators");
    let free = get(&app, &owner, &sub).await;
    assert_eq!(free["planCode"], "FREE");
    assert!(free["expiresAt"].is_null());
    for (i, (code, price, days)) in [("FREE", 0, 0), ("STARTER", 19900, 30), ("PRO", 39900, 30)]
        .iter()
        .enumerate()
    {
        let p = &free["plans"][i];
        assert_eq!(p["code"], *code);
        assert_eq!(p["pricePaise"], *price);
        assert_eq!(p["validityDays"], *days);
    }
    assert_eq!(api(&app, &other, "GET", &sub, Value::Null).await.0, 403);
    let gallery = format!("{root}/shop-gallery");
    let photos = json!([format!("/uploads/{}.jpg", Uuid::new_v4())]);
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &gallery,
            json!({"photos":["/business-verification-uploads/private"]})
        )
        .await
        .0,
        400
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &gallery, json!({"photos":photos}))
            .await
            .0,
        200
    );
    assert_eq!(
        api(&app, &owner, "POST", &ops, json!({"userId":worker}))
            .await
            .0,
        409
    );
    assert_eq!(api(&app, &owner, "POST", &offers, batch(1)).await.0, 409);
    let offer = json!({"title":"Sale","code":"GIX","kind":"PACKAGE"});
    let (a, b) = tokio::join!(
        api(&app, &owner, "POST", &offers, offer.clone()),
        api(&app, &owner, "POST", &offers, offer.clone())
    );
    let mut statuses = [a.0, b.0];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    paid(&state, id, "STARTER").await;
    let other_shop = get(&app, &owner, &format!("/businesses/{second}/subscription")).await;
    assert_eq!(other_shop["planCode"], "FREE");
    for status in [200, 200, 409] {
        assert_eq!(
            api(&app, &owner, "POST", &offers, offer.clone()).await.0,
            status
        );
    }
    let starter = get(&app, &owner, &sub).await;
    assert_eq!(starter["plans"][1]["action"], "RENEW");
    assert_eq!(starter["plans"][2]["action"], "UPGRADE");
    assert_eq!(starter["usage"]["liveOffers"], 3);
    paid(&state, id, "PRO").await;
    assert_eq!(api(&app, &owner, "POST", &offers, offer).await.0, 200);
    expire(&state, id).await;
    let expired = get(&app, &owner, &sub).await;
    assert_eq!(expired["planCode"], "FREE");
    assert!(expired["grantId"].is_null());
    assert_eq!(expired["status"], "EXPIRED");
    assert_eq!(expired["usage"]["liveOffers"], 1);
    assert_eq!(expired["photos"], photos);
    let listing = get(
        &app,
        &other,
        "/businesses/shop-directory?category=Electronics",
    )
    .await;
    let store = listing
        .as_array()
        .unwrap()
        .iter()
        .find(|s| s["id"] == json!(id))
        .unwrap();
    assert_eq!(store["photos"], photos);
    assert_eq!(store["packages"].as_array().unwrap().len(), 1);
    let all = get(&app, &owner, &offers).await;
    assert_eq!(all.as_array().unwrap().len(), 4);
    assert_eq!(
        all.as_array()
            .unwrap()
            .iter()
            .filter(|v| v["isActive"] == true)
            .count(),
        1
    );
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_coupon_requires_redemption_coverage_for_the_entire_offer() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (buyer_id, buyer) = user(&state).await;
    let id = shop(&state, owner_id).await;
    paid(&state, id, "STARTER").await;
    buy_coins(&state, buyer_id).await;
    let (status, offer) = api(
        &app,
        &owner,
        "POST",
        &format!("/businesses/{id}/offers"),
        batch(1),
    )
    .await;
    assert_eq!(status, 200, "{offer}");
    let batch_id = offer["id"].as_str().unwrap();
    let feed = format!("/businesses/shop-offers?offerId={batch_id}");
    let claim = format!("/businesses/shop-offers/{batch_id}/claim");
    assert_eq!(get(&app, &buyer, &feed).await[0]["id"], batch_id);
    // Simulate a legacy batch whose paid subscription runs out before midnight IST.
    sqlx::query(
        r#"UPDATE shop_offers SET "endsAt"=shop_day_start()+interval '24 hours' WHERE id=$1"#,
    )
    .bind(Uuid::parse_str(batch_id).unwrap())
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        "UPDATE shop_subscription_grants SET starts_at=shop_day_start()-interval '29 days',
        expires_at=shop_day_start()+interval '24 hours'-interval '1 second' WHERE business_id=$1",
    )
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    assert_eq!(get(&app, &buyer, &feed).await, json!([]));
    assert_eq!(
        api(&app, &buyer, "POST", &claim, json!({"acceptCoins":2}))
            .await
            .0,
        409
    );
    assert_eq!(
        get(&app, &buyer, "/businesses/shop-coins").await["balance"],
        2
    );
    assert_eq!(
        get(&app, &buyer, "/businesses/shop-offer-claims").await,
        json!([])
    );
    // Equality at midnight is enough to cover the entire claim.
    sqlx::query("UPDATE shop_subscription_grants SET expires_at=shop_day_start()+interval '24 hours' WHERE business_id=$1")
        .bind(id).execute(&state.db).await.unwrap();
    assert_eq!(
        api(&app, &buyer, "POST", &claim, json!({"acceptCoins":2}))
            .await
            .0,
        200
    );
    assert_eq!(get(&app, &buyer, &feed).await, json!([]));
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_batch_repeats_and_claims_obey_ist_days_and_cancellation_is_final() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (customer_id, customer) = user(&state).await;
    let (buyer_id, buyer) = user(&state).await;
    let id = shop(&state, owner_id).await;
    let root = format!("/businesses/{id}");
    let offers = format!("{root}/offers");
    let sub = format!("{root}/subscription");
    paid(&state, id, "STARTER").await;
    assert_eq!(api(&app, &owner, "POST", &offers, batch(21)).await.0, 400);
    let (a, b) = tokio::join!(
        api(&app, &owner, "POST", &offers, batch(20)),
        api(&app, &owner, "POST", &offers, batch(20))
    );
    let (ok, blocked) = if a.0 == 200 { (a, b) } else { (b, a) };
    assert_eq!(ok.0, 200, "{}", ok.1);
    assert_eq!(blocked.0, 409);
    let yesterday = ok.1["id"].as_str().unwrap();
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{offers}/{yesterday}/end"),
            json!({})
        )
        .await
        .0,
        200
    );
    assert_eq!(api(&app, &owner, "POST", &offers, batch(1)).await.0, 409);
    sqlx::query(
        r#"UPDATE shop_offers SET "createdAt"=shop_day_start()-interval '1 second' WHERE id=$1"#,
    )
    .bind(Uuid::parse_str(yesterday).unwrap())
    .execute(&state.db)
    .await
    .unwrap();
    let today = get(&app, &owner, &sub).await;
    assert_eq!(today["yesterdayBatches"][0]["id"], yesterday);
    let mut repeated = batch(1);
    repeated["repeatFromId"] = json!(Uuid::new_v4());
    assert_eq!(
        api(&app, &owner, "POST", &offers, repeated.clone()).await.0,
        400
    );
    repeated["repeatFromId"] = json!(yesterday);
    let (status, created) = api(&app, &owner, "POST", &offers, repeated).await;
    assert_eq!(status, 200, "{created}");
    let claim = format!(
        "/businesses/shop-offers/{}/claim",
        created["id"].as_str().unwrap()
    );
    let coins = "/businesses/shop-coins";
    let input = json!({"acceptCoins":2});
    assert_eq!(
        api(&app, &customer, "POST", &claim, input.clone()).await.0,
        409
    );
    buy_coins(&state, customer_id).await;
    buy_coins(&state, buyer_id).await;
    assert_eq!(api(&app, &customer, "POST", &claim, json!({})).await.0, 400);
    assert_eq!(get(&app, &customer, coins).await["balance"], 2);
    let ((status, c), (second, prior)) = tokio::join!(
        api(&app, &customer, "POST", &claim, input.clone()),
        api(&app, &customer, "POST", &claim, input.clone()),
    );
    assert_eq!((status, second), (200, 200), "{c} {prior}");
    assert_eq!(c["id"], prior["id"]);
    assert_eq!(c["coinsCharged"], 2);
    assert_eq!(get(&app, &customer, coins).await["balance"], 0);
    assert_eq!(
        api(&app, &buyer, "POST", &claim, input.clone()).await.0,
        409
    );
    assert_eq!(get(&app, &buyer, coins).await["balance"], 2);
    let actions = format!("{root}/offer-claims/{}", c["id"].as_str().unwrap());
    let cancel = format!("{actions}/cancel");
    assert_eq!(api(&app, &owner, "POST", &cancel, json!({})).await.0, 400);
    let reason = json!({"reason":"size_stock_unavailable"});
    let (first, replay) = tokio::join!(
        api(&app, &owner, "POST", &cancel, reason.clone()),
        api(&app, &owner, "POST", &cancel, reason.clone()),
    );
    assert_eq!((first.0, replay.0), (200, 200), "{first:?} {replay:?}");
    assert_eq!(get(&app, &customer, coins).await["balance"], 2);
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{actions}/redeem"),
            json!({})
        )
        .await
        .0,
        409
    );
    // A cancelled coupon releases its slot. Pausing blocks fresh claims only.
    let batch_id = Uuid::parse_str(created["id"].as_str().unwrap()).unwrap();
    sqlx::query("UPDATE shop_offers SET paused=true WHERE id=$1")
        .bind(batch_id)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(
        api(&app, &buyer, "POST", &claim, input.clone()).await.0,
        409
    );
    sqlx::query("UPDATE shop_offers SET paused=false WHERE id=$1")
        .bind(batch_id)
        .execute(&state.db)
        .await
        .unwrap();
    let (code, other) = api(&app, &buyer, "POST", &claim, input).await;
    assert_eq!(code, 200, "{other}");
    sqlx::query("UPDATE shop_offers SET paused=true WHERE id=$1")
        .bind(batch_id)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(
        get(&app, &buyer, "/businesses/shop-offer-claims").await[0]["status"],
        "ACTIVE"
    );
    let (status, replay) = api(&app, &buyer, "POST", &claim, json!({"acceptCoins":2})).await;
    assert_eq!(status, 200, "{replay}");
    assert_eq!(replay["id"], other["id"]);
    assert_eq!(replay["status"], "ACTIVE");
    let redeem = format!(
        "{root}/offer-claims/{}/redeem",
        other["id"].as_str().unwrap()
    );
    assert_eq!(api(&app, &owner, "POST", &redeem, json!({})).await.0, 200);
    assert_eq!(get(&app, &buyer, coins).await["balance"], 0);
    assert_eq!(
        get(&app, &customer, "/businesses/shop-offer-claims").await[0]["status"],
        "CANCELLED"
    );
    let summary = format!("{root}/operator-summary");
    assert_eq!(api(&app, &owner, "GET", &summary, Value::Null).await.0, 403);
    paid(&state, id, "PRO").await;
    assert_eq!(get(&app, &owner, &summary).await[0]["cancelled"], 1);
    assert_eq!(api(&app, &owner, "POST", &offers, batch(101)).await.0, 400);
    for expected in [200, 200, 200, 200, 409] {
        assert_eq!(
            api(&app, &owner, "POST", &offers, batch(100)).await.0,
            expected
        );
    }
    expire(&state, id).await;
    let rows = get(&app, &owner, &format!("{root}/offer-claims")).await;
    assert!(rows
        .as_array()
        .unwrap()
        .iter()
        .any(|row| row["status"] == "CANCELLED"
            && row["coinsRefunded"] == 2
            && row["cancelReason"] == "size_stock_unavailable"));
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{actions}/cancel"),
            json!({})
        )
        .await
        .0,
        403
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("{actions}/redeem"),
            json!({})
        )
        .await
        .0,
        403
    );
    let (_, third) = user(&state).await;
    assert_eq!(
        api(&app, &third, "POST", &claim, json!({"acceptCoins":2}))
            .await
            .0,
        409
    );
    assert!(get(&app, &owner, &sub).await["yesterdayBatches"]
        .as_array()
        .unwrap()
        .is_empty());
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_debit_cannot_overspend_across_shops_or_refund_a_legacy_free_claim() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (customer_id, customer) = user(&state).await;
    let (legacy_id, legacy) = user(&state).await;
    buy_coins(&state, customer_id).await;
    let mut paths = Vec::new();
    for _ in 0..2 {
        let shop = shop(&state, owner_id).await;
        paid(&state, shop, "STARTER").await;
        let (status, offer) = api(
            &app,
            &owner,
            "POST",
            &format!("/businesses/{shop}/offers"),
            batch(2),
        )
        .await;
        assert_eq!(status, 200, "{offer}");
        let id = offer["id"].as_str().unwrap();
        paths.push((
            shop,
            id.to_owned(),
            format!("/businesses/shop-offers/{id}/claim"),
        ));
    }
    let (a, b) = tokio::join!(
        api(
            &app,
            &customer,
            "POST",
            &paths[0].2,
            json!({"acceptCoins":2})
        ),
        api(
            &app,
            &customer,
            "POST",
            &paths[1].2,
            json!({"acceptCoins":2})
        ),
    );
    let mut result = [a.0, b.0];
    result.sort();
    assert_eq!(result, [200, 409]);
    let coins = "/businesses/shop-coins";
    assert_eq!(get(&app, &customer, coins).await["balance"], 0);

    let (shop, offer, _) = &paths[0];
    let claim: Uuid = sqlx::query_scalar(
        r#"INSERT INTO shop_offer_claims ("offerId","customerId",code)
           VALUES($1,$2,gen_random_uuid()::text) RETURNING id"#,
    )
    .bind(Uuid::parse_str(offer).unwrap())
    .bind(legacy_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let cancel = format!("/businesses/{shop}/offer-claims/{claim}/cancel");
    let reason = json!({"reason":"other"});
    assert_ne!(
        api(&app, &customer, "POST", &cancel, reason.clone())
            .await
            .0,
        200
    );
    let (status, result) = api(&app, &owner, "POST", &cancel, reason).await;
    assert_eq!(status, 200, "{result}");
    assert_eq!(result["coinsRefunded"], 0);
    assert_eq!(get(&app, &legacy, coins).await["balance"], 0);
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_invites_reserve_seats_and_reporting_requires_businesses_access() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (cashier_id, cashier) = user(&state).await;
    let id = shop(&state, owner_id).await;
    let root = format!("/businesses/{id}");
    let invite = format!("{root}/operators");
    let accept = format!("{root}/operator-invitation");
    paid(&state, id, "STARTER").await;
    assert_eq!(
        api(&app, &owner, "POST", &invite, json!({"userId":cashier_id}))
            .await
            .0,
        200
    );
    let (extra, _) = user(&state).await;
    assert_eq!(
        api(&app, &owner, "POST", &invite, json!({"userId":extra}))
            .await
            .0,
        409
    );
    assert_eq!(
        api(&app, &cashier, "PATCH", &accept, json!({"accept":true}))
            .await
            .0,
        200
    );
    paid(&state, id, "PRO").await;
    for status in [200, 200, 200, 200, 409] {
        let (staff, _) = user(&state).await;
        assert_eq!(
            api(&app, &owner, "POST", &invite, json!({"userId":staff}))
                .await
                .0,
            status
        );
    }
    let reports = "/businesses/admin/shop-subscriptions";
    let detail = format!("{reports}/{id}");
    let staff = admin(&state, "OPERATOR", &["businesses"]);
    let users = admin(&state, "OPERATOR", &["users"]);
    assert_eq!(api(&app, &users, "GET", &detail, Value::Null).await.0, 403);
    assert_eq!(api(&app, &owner, "GET", reports, Value::Null).await.0, 403);
    let results = get(&app, &staff, &format!("{reports}?q={id}")).await;
    assert_eq!(results["items"][0]["activeOperators"], 1);
    assert_eq!(results["items"][0]["pendingOperators"], 4);
    let data = get(&app, &staff, &detail).await;
    assert_eq!(data["payments"].as_array().unwrap().len(), 2);
    assert_eq!(data["shop"]["plan"], "PRO");
    assert_eq!(
        get(&app, &staff, &format!("{detail}?section=coupons")).await["coupons"],
        json!([])
    );
    expire(&state, id).await;
    assert_eq!(
        get(&app, &cashier, "/businesses/my-operator-access").await,
        json!([])
    );
    assert_eq!(get(&app, &owner, &invite).await[0]["planAllowed"], false);
    assert_eq!(
        api(&app, &cashier, "PATCH", &accept, json!({"accept":true}))
            .await
            .0,
        403
    );
    assert_eq!(
        api(
            &app,
            &cashier,
            "POST",
            &format!("{root}/operator-redemptions"),
            json!({"code":"GX-001122334455"})
        )
        .await
        .0,
        403
    );
}
