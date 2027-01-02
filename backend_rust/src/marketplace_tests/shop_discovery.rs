//! Customer browsing, shop inventory and two-coin claim contracts.
use super::{
    api, fixture, json,
    shop_subscriptions::{buy_coins, paid},
    user, AppState, Router, Uuid, Value,
};

const FEED: &str = "/businesses/shop-discovery";

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_registration_preserves_hours_and_prevents_duplicate_submissions() {
    let (state, app) = fixture().await;
    let (owner, token) = user(&state).await;
    let (district, _, _) = region(&state).await;
    let mut body = json!({
        "type":"SHOP","name":"Green Care","address":"Main road","locationId":format!("p{district}"),
        "phone":"+91 98765 43210","openingHours":"  9 AM – 5 PM  ",
        "hiringProfile":{"shopCategory":"Hospitals"}
    });
    let mut invalid = body.clone();
    invalid["phone"] = Value::Null;
    assert_eq!(
        api(&app, &token, "POST", "/businesses", invalid.clone())
            .await
            .0,
        400
    );
    invalid["phone"] = body["phone"].clone();
    invalid["openingHours"] = json!("x".repeat(81));
    assert_eq!(
        api(&app, &token, "POST", "/businesses", invalid).await.0,
        400
    );
    let mut same = body.clone();
    same["phone"] = json!("9876543210");
    same["name"] = json!("green care");
    let (a, b) = tokio::join!(
        api(&app, &token, "POST", "/businesses", body.clone()),
        api(&app, &token, "POST", "/businesses", same)
    );
    assert!(matches!((a.0, b.0), (200, 409) | (409, 200)), "{a:?} {b:?}");
    let saved: Vec<(String, String)> = sqlx::query_as(
        r#"SELECT status::text,shop_opening_hours FROM businesses WHERE "ownerId"=$1"#,
    )
    .bind(owner)
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(saved, vec![("PENDING".into(), "9 AM – 5 PM".into())]);
    body["name"] = json!("Green Care South");
    body["openingHours"] = Value::Null;
    assert_eq!(api(&app, &token, "POST", "/businesses", body).await.0, 200);
    let pending = get(&app, &token, &format!("{FEED}?districtId={district}")).await;
    assert_eq!(pending["shops"], json!([]));
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    let (status, data) = api(app, token, "GET", path, Value::Null).await;
    assert_eq!(status, 200, "{path} {data}");
    data
}

async fn create_shop(state: &AppState, owner: Uuid, place: &str) -> Uuid {
    sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status,"hiringProfile",
                "locationId",phone,shop_opening_hours,shop_gstin,shop_photos)
            VALUES ($1,'Shop','Kochi','SHOP','VERIFIED','{"shopCategory":"Electronics"}',
                $2,'+919876543210','10 AM to 7 PM','private',ARRAY['cover.jpg']) RETURNING id"#,
    )
    .bind(owner)
    .bind(place)
    .fetch_one(&state.db)
    .await
    .unwrap()
}

async fn region(state: &AppState) -> (String, String, Uuid) {
    let state_id = Uuid::new_v4().simple().to_string();
    let a = format!("a{state_id}");
    let b = format!("b{state_id}");
    let city = Uuid::new_v4();
    sqlx::query(
        r#"WITH places AS (
            INSERT INTO hiring_locations (id,kind,name,"parentId","stateId","stateName",
                "districtId","districtName",lat,lng)
            VALUES ($1,'STATE',$1,NULL,$1,$1,NULL,'',NULL,NULL),
                   ($2,'DISTRICT',$2,$1,$1,$1,$2,$2,NULL,NULL),
                   ($3,'DISTRICT',$3,$1,$1,$1,$3,$3,NULL,NULL),
                   ('p'||$2,'PLACE','p'||$2,$2,$1,$1,$2,$2,10,76),
                   ('p'||$3,'PLACE','p'||$3,$3,$1,$1,$3,$3,11,77)
        )
        INSERT INTO cities (id,name,state,lat,lng,"isActive") VALUES ($4,'p'||$2,$1,10,76,true)"#,
    )
    .bind(&state_id)
    .bind(&a)
    .bind(&b)
    .bind(city)
    .execute(&state.db)
    .await
    .unwrap();
    (a, b, city)
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_discovery_scopes_verified_listings_to_the_selected_district() {
    let (state, app) = fixture().await;
    let (uid, token) = user(&state).await;
    let (owner, _) = user(&state).await;
    let (a, b, city) = region(&state).await;
    let first = create_shop(&state, owner, &format!("p{a}")).await;
    let second = create_shop(&state, owner, &format!("p{b}")).await;
    let pending = create_shop(&state, owner, &format!("p{a}")).await;
    sqlx::query("UPDATE businesses SET status='PENDING' WHERE id=$1")
        .bind(pending)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(r#"UPDATE businesses SET "locationId"=NULL,"cityId"=$1 WHERE id=$2"#)
        .bind(city)
        .bind(first)
        .execute(&state.db)
        .await
        .unwrap();

    let initial = get(&app, &token, FEED).await;
    assert!(initial["districtId"].is_null());
    assert_eq!(initial["shops"], json!([]));
    assert!(initial["districts"]
        .as_array()
        .unwrap()
        .iter()
        .any(|d| d["id"] == a));
    sqlx::query(
        r#"INSERT INTO addresses ("userId",label,line,"locationId") VALUES ($1,'Home','Home',$2)"#,
    )
    .bind(uid)
    .bind(format!("p{a}"))
    .execute(&state.db)
    .await
    .unwrap();

    for suffix in [
        String::new(),
        format!("?cityId={city}"),
        format!("?locationId=p{a}"),
        format!("?locationId=p{a}&hasPin=true"),
    ] {
        let local = get(&app, &token, &format!("{FEED}{suffix}")).await;
        assert_eq!(local["districtId"], a);
        assert_eq!(local["shops"].as_array().unwrap().len(), 1);
        let shop = &local["shops"][0];
        assert_eq!(shop["id"], first.to_string());
        assert_eq!(shop["offers"], json!([]));
        assert_eq!(shop["photos"], json!(["cover.jpg"]));
        assert_eq!(shop["isOwner"], false);
        assert!(!shop.to_string().contains("private"));
    }
    for suffix in [
        format!("?businessId={second}"),
        format!("?locationId=unknown&cityId={city}"),
        "?districtId=missing".into(),
        "?hasPin=true".into(),
    ] {
        let empty = get(&app, &token, &format!("{FEED}{suffix}")).await;
        assert_eq!(empty["shops"], json!([]));
    }
    let other = get(&app, &token, &format!("{FEED}?districtId={b}")).await;
    assert_eq!(other["shops"][0]["id"], second.to_string());
}

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_discovery_matches_inventory_and_one_daily_claim_across_batches() {
    let (state, app) = fixture().await;
    let (uid, customer) = user(&state).await;
    let (owner, seller) = user(&state).await;
    let (district, _, _) = region(&state).await;
    let shop = create_shop(&state, owner, &format!("p{district}")).await;
    paid(&state, shop, "PRO").await;
    buy_coins(&state, uid).await;
    buy_coins(&state, uid).await;
    let url = format!("{FEED}?districtId={district}&businessId={shop}");
    let editor = format!("/businesses/{shop}/shop-offers");
    let (status, walk) = api(
        &app,
        &seller,
        "POST",
        &editor,
        json!({
            "title":"Festival sale","status":"LIVE","scenarioType":"flat_percent",
            "terms":{"reward_value":25,"exclusion_note":"No gift cards"}
        }),
    )
    .await;
    assert_eq!(status, 200, "{walk}");
    let batch = json!({"offerId":walk["id"],"claimMode":"CLAIM","claimLimit":1});
    let mut paths = Vec::new();
    for _ in 0..2 {
        let (status, created) = api(&app, &seller, "POST", &editor, batch.clone()).await;
        assert_eq!(status, 200, "{created}");
        paths.push(format!(
            "/businesses/shop-offers/{}/claim",
            created["id"].as_str().unwrap()
        ));
    }
    let initial = get(&app, &customer, &url).await;
    let dashboard = format!("/businesses/{shop}/subscription");
    let usage = get(&app, &seller, &dashboard).await;
    assert_eq!(usage["usage"]["walkIns"], 0);
    assert_eq!(usage["usage"]["liveOffers"], 1);
    assert_eq!(usage["usage"]["couponsLeft"], 2);
    let offers = initial["shops"][0]["offers"].as_array().unwrap();
    assert_eq!(offers.len(), 2);
    for offer in offers {
        assert_eq!(offer["claimMode"], "CLAIM");
        assert_eq!(offer["available"], 1);
        assert_eq!(offer["sourceOfferId"], walk["id"]);
        assert_eq!(offer["serviceDate"], initial["serviceDate"]);
        assert!(offer["code"].is_null());
    }
    let body = json!({"acceptCoins":2});
    let (left, right) = tokio::join!(
        api(&app, &customer, "POST", &paths[0], body.clone()),
        api(&app, &customer, "POST", &paths[1], body.clone())
    );
    let (winning, blocked, other) = if left.0 == 200 {
        (left, right, &paths[1])
    } else {
        (right, left, &paths[0])
    };
    assert_eq!(winning.0, 200, "{winning:?}");
    assert_eq!(blocked.0, 409, "{blocked:?}");
    let claim = winning.1;
    assert_eq!(claim["businessId"], shop.to_string());
    assert_eq!(claim["openingHours"], "10 AM to 7 PM");
    assert_eq!(claim["exclusionNote"], "No gift cards");
    assert_eq!(
        get(&app, &customer, "/businesses/shop-coins").await["balance"],
        2
    );
    let sold = get(&app, &customer, &url).await;
    let sold_batch = sold["shops"][0]["offers"]
        .as_array()
        .unwrap()
        .iter()
        .find(|o| o["id"] == claim["offerId"])
        .unwrap();
    assert_eq!(sold_batch["available"], 0);
    assert_eq!(sold_batch["total"], 1);
    let cancel = format!(
        "/businesses/{shop}/offer-claims/{}/cancel",
        claim["id"].as_str().unwrap()
    );
    assert_eq!(
        api(&app, &seller, "POST", &cancel, json!({"reason":"other"}))
            .await
            .0,
        200
    );
    assert_eq!(
        get(&app, &customer, "/businesses/shop-coins").await["balance"],
        4
    );
    let (status, fresh) = api(&app, &customer, "POST", other, body.clone()).await;
    assert_eq!(status, 200, "{fresh}");
    let redeem = format!(
        "/businesses/{shop}/offer-claims/{}/redeem",
        fresh["id"].as_str().unwrap()
    );
    assert_eq!(api(&app, &seller, "POST", &redeem, json!({})).await.0, 200);
    let usage = get(&app, &seller, &dashboard).await;
    assert_eq!(usage["usage"]["pendingClaims"], 0);
    assert_eq!(usage["usage"]["redeemedToday"], 1);
    let history = get(&app, &customer, "/businesses/shop-offer-claims").await;
    assert_eq!(history[0]["status"], "REDEEMED");
    assert_eq!(history[0]["resolvedAt"], history[0]["redeemedAt"]);
    assert_eq!(history[1]["status"], "CANCELLED");
    assert_eq!(history[1]["coinsRefunded"], 2);
    let (_, third) = api(&app, &seller, "POST", &editor, batch).await;
    let path = format!(
        "/businesses/shop-offers/{}/claim",
        third["id"].as_str().unwrap()
    );
    assert_eq!(api(&app, &customer, "POST", &path, body).await.0, 409);
    sqlx::query(
        r#"UPDATE shop_offers SET paused=true WHERE "businessId"=$1 AND "claimMode"='CLAIM'"#,
    )
    .bind(shop)
    .execute(&state.db)
    .await
    .unwrap();
    let paused = get(&app, &customer, &url).await;
    assert_eq!(get(&app, &seller, &dashboard).await["usage"]["walkIns"], 1);
    let rows = paused["shops"][0]["offers"].as_array().unwrap();
    assert_eq!(rows.iter().filter(|o| o["paused"] == true).count(), 3);
    assert!(rows.iter().any(|o| o["id"] == walk["id"]));
    sqlx::query(r#"UPDATE shop_offers SET "endsAt"=statement_timestamp()-interval '1 second' WHERE "businessId"=$1"#)
        .bind(shop).execute(&state.db).await.unwrap();
    assert_eq!(
        get(&app, &customer, &url).await["shops"][0]["offers"],
        json!([])
    );
    let listings = get(&app, &seller, &format!("/businesses/{shop}/offers")).await;
    for row in listings.as_array().unwrap() {
        assert_eq!(row["canRenew"], row["id"] == walk["id"]);
    }
}
