//! Shop editor HTTP contracts, using the same isolated database as the billing tests.
use super::{api, fixture, json, shop_subscriptions::paid, user, Uuid, Value};

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn shop_owner_dashboard_enforces_lifecycle_and_scoped_access() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (staff_id, staff) = user(&state).await;
    let id: Uuid = sqlx::query_scalar(r#"INSERT INTO businesses ("ownerId",name,location,type,status,"hiringProfile")
        VALUES ($1,'Shop','Kochi','SHOP','VERIFIED','{"shopCategory":"Electronics"}') RETURNING id"#)
        .bind(owner_id).fetch_one(&state.db).await.unwrap();
    let root = format!("/businesses/{id}");
    let editor = format!("{root}/shop-offers");
    let list = format!("{root}/offers");
    let mut draft = json!({"title":"Festival sale","status":"DRAFT","scenarioType":"flat_percent",
        "terms":{"reward_value":25,"max_discount_inr":100}});
    let (status, result) = api(&app, &owner, "POST", &editor, draft.clone()).await;
    assert_eq!(status, 200, "{result}");
    let offer_id = result["id"].as_str().unwrap();
    let action = format!("{editor}/{offer_id}");
    let (_, rows) = api(&app, &owner, "GET", &list, Value::Null).await;
    assert_eq!(rows[0]["status"], "DRAFT");
    assert_eq!(rows[0]["isActive"], false);
    draft["id"] = json!(offer_id);
    draft["status"] = json!("LIVE");
    assert_eq!(
        api(&app, &owner, "POST", &editor, draft.clone()).await.0,
        200
    );
    let mut second = draft.clone();
    second.as_object_mut().unwrap().remove("id");
    assert_eq!(
        api(&app, &owner, "POST", &editor, second.clone()).await.0,
        409
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &action, json!({"paused":true}))
            .await
            .0,
        200
    );
    assert_eq!(
        api(&app, &owner, "POST", &editor, second.clone()).await.0,
        200
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &action, json!({"paused":false}))
            .await
            .0,
        409
    );

    paid(&state, id, "STARTER").await;
    assert_eq!(
        api(&app, &owner, "PATCH", &action, json!({"paused":false}))
            .await
            .0,
        200
    );
    let batch = json!({"offerId":offer_id,"claimMode":"CLAIM","claimLimit":10});
    let (status, created) = api(&app, &owner, "POST", &editor, batch.clone()).await;
    assert_eq!(status, 200, "{created}");
    assert_eq!(api(&app, &owner, "POST", &editor, batch).await.0, 409);
    let batch_action = format!("{editor}/{}", created["id"].as_str().unwrap());
    assert_eq!(
        api(&app, &owner, "PATCH", &batch_action, json!({"total":21}))
            .await
            .0,
        400
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &batch_action, json!({"total":14}))
            .await
            .0,
        200
    );
    draft["terms"]["reward_value"] = json!(40);
    assert_eq!(api(&app, &owner, "POST", &editor, draft).await.0, 200);
    let (_, rows) = api(&app, &owner, "GET", &list, Value::Null).await;
    let frozen = rows
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == created["id"])
        .unwrap();
    assert_eq!(frozen["terms"]["reward_value"].as_f64(), Some(25.0));
    assert_eq!(frozen["available"], 14);
    let sub = format!("{root}/subscription");
    assert_eq!(
        api(&app, &owner, "GET", &sub, Value::Null).await.1["usage"]["couponsLeft"],
        14
    );

    let operators = format!("{root}/operators");
    let access = format!("{operators}/{staff_id}/access");
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &operators,
            json!({"userId":staff_id,"role":"CASHIER"})
        )
        .await
        .0,
        200
    );
    assert_eq!(api(&app, &staff, "GET", &list, Value::Null).await.0, 403);
    assert_eq!(
        api(
            &app,
            &staff,
            "PATCH",
            &format!("{root}/operator-invitation"),
            json!({"accept":true})
        )
        .await
        .0,
        200
    );
    assert_eq!(api(&app, &staff, "GET", &list, Value::Null).await.0, 200);
    let pause = json!({"paused":true});
    assert_eq!(
        api(&app, &staff, "PATCH", &batch_action, pause.clone())
            .await
            .0,
        403
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "PATCH",
            &format!("{operators}/{staff_id}"),
            json!({"role":"MANAGER"})
        )
        .await
        .0,
        200
    );
    assert_eq!(
        api(&app, &staff, "PATCH", &batch_action, pause).await.0,
        200
    );
    assert_eq!(
        api(&app, &owner, "GET", &sub, Value::Null).await.1["usage"]["couponsLeft"],
        0
    );
    assert_eq!(
        api(&app, &staff, "PATCH", &access, json!({"enabled":false}))
            .await
            .0,
        403
    );
    assert_eq!(
        api(&app, &owner, "PATCH", &access, json!({"enabled":false}))
            .await
            .0,
        200
    );
    assert_eq!(api(&app, &staff, "GET", &list, Value::Null).await.0, 403);
    assert_eq!(
        api(&app, &owner, "PATCH", &access, json!({"enabled":true}))
            .await
            .0,
        200
    );
    assert_eq!(api(&app, &staff, "GET", &list, Value::Null).await.0, 200);
}
