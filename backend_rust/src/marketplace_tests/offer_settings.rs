use super::{api, earn_hourly::admin, fixture, json, Value};

#[tokio::test]
#[ignore = "requires isolated PostgreSQL"]
async fn operational_settings_validate_and_audit_offer_period_changes() {
    let (mut state, _) = fixture().await;
    // Shadow only the singleton so other contract tests keep their own
    // restriction policy even while this test is disabling it.
    state.db = sqlx::postgres::PgPoolOptions::new()
        .max_connections(1)
        .after_connect(|connection, _| {
            Box::pin(async move {
                sqlx::query(
                    "CREATE TEMP TABLE hiring_offer_settings AS TABLE public.hiring_offer_settings",
                )
                .execute(connection)
                .await?;
                Ok(())
            })
        })
        .connect(&state.config.database_url)
        .await
        .unwrap();
    let app = crate::routes::api_router().with_state(state.clone());
    let editor = admin(&state, "OPERATOR", &["operational-settings"]);
    let other = admin(&state, "OPERATOR", &["businesses"]);
    let root = "/master-admin/settings/operational";
    let key = "same_company_offer_restriction";
    let path = format!("{root}?key={key}");
    let setting = |data: &Value| {
        data["items"]
            .as_array()
            .unwrap()
            .iter()
            .find(|s| s["key"] == key)
            .unwrap()
            .clone()
    };
    let (status, data) = api(&app, &editor, "GET", root, Value::Null).await;
    assert_eq!(status, 200, "{data}");
    let before = setting(&data);
    assert_eq!(before["isActive"], true);
    assert_eq!(before["value"], "1");
    assert_eq!(before["unit"], "MONTH");

    let change = json!({"value":"15","unit":"DAY","isActive":false});
    assert_eq!(
        api(&app, &other, "PATCH", &path, change.clone()).await.0,
        403
    );
    for (value, unit) in [("1.5", "DAY"), ("0", "YEAR"), ("6", "WEEK")] {
        let invalid = json!({"value": value, "unit":unit, "isActive":true});
        assert_eq!(api(&app, &editor, "PATCH", &path, invalid).await.0, 400);
    }
    let (status, after) = api(&app, &editor, "PATCH", &path, change).await;
    assert_eq!(status, 200, "{after}");
    assert_eq!(after["isActive"], false);
    assert_eq!(after["value"], "15");
    assert_eq!(after["unit"], "DAY");
    let (_, data) = api(&app, &editor, "GET", root, Value::Null).await;
    assert_eq!(setting(&data), after);
    let audited: bool = sqlx::query_scalar(
        r#"SELECT EXISTS(SELECT FROM master_data_audit WHERE section='operational_settings'
           AND "entityId"=$1 AND "beforeJson"=$2 AND "afterJson"=$3)"#,
    )
    .bind(key)
    .bind(&before)
    .bind(&after)
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(audited);
}
