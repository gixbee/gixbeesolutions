use super::*;

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with business specialties, halls and catalogues"]
async fn hall_and_catering_remain_accessible_with_either_primary_service() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (_, customer) = user(&state).await;
    let city = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO cities (id,name,state,lat,lng) VALUES ($1,$2,'Kerala',9.4,76.5)"#)
        .bind(city)
        .bind(format!("Town-{city}"))
        .execute(&state.db)
        .await
        .unwrap();
    let (status, created) = api(
        &app,
        &owner,
        "POST",
        "/businesses",
        json!({"name":"Convention centre","type":"SERVICE","serviceType":"HALL",
            "address":"Town","specialty":"Wedding receptions","cityId":city}),
    )
    .await;
    assert_eq!(status, 200, "{created}");
    assert_eq!(created["specialty"], "Wedding receptions");
    let id = Uuid::parse_str(created["id"].as_str().unwrap()).unwrap();
    let business = format!("/businesses/{id}");
    let hall = Uuid::new_v4();
    let revision = Uuid::new_v4();
    sqlx::query("UPDATE businesses SET status='VERIFIED' WHERE id=$1")
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    super::service_subscriptions::paid(&state, id, "STARTER").await;
    sqlx::query(
        r#"INSERT INTO business_halls (id,"businessId","hallNumber",name)
        VALUES ($1,$2,1,'Auditorium')"#,
    )
    .bind(hall)
    .bind(id)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO business_hall_package_revisions (id,"hallId",revision,package,"createdBy")
        VALUES ($1,$2,1,'{}',$3)"#,
    )
    .bind(revision)
    .bind(hall)
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"UPDATE business_halls SET "packageRevisionId"=$1,"packageSaved"=true WHERE id=$2"#,
    )
    .bind(revision)
    .bind(hall)
    .execute(&state.db)
    .await
    .unwrap();
    let venue_day = (chrono::Utc::now() + chrono::Duration::days(8)).date_naive();
    sqlx::query(
        r#"INSERT INTO hall_calendar_blocks
        (id,"businessId","startAt","endAt",reason,"createdBy")
        VALUES ($1,$2,$3::date::timestamp AT TIME ZONE 'Asia/Kolkata',
            ($3::date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata','offline',$4)"#,
    )
    .bind(Uuid::new_v4())
    .bind(id)
    .bind(venue_day)
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    let (_, venue) = api(&app, &owner, "GET", &business, Value::Null).await;
    assert_eq!(
        venue["offlineDays"],
        json!([format!("{venue_day}T00:00:00.000")])
    );
    for primary in ["HALL", "CATERING"] {
        if primary == "CATERING" {
            // Reproduce the old alphabetical primary after adding catering.
            sqlx::query(r#"UPDATE businesses SET "serviceType"='CATERING' WHERE id=$1"#)
                .bind(id)
                .execute(&state.db)
                .await
                .unwrap();
        }
        let (status, updated) = api(
            &app,
            &owner,
            "PATCH",
            &business,
            json!({"eventServices":["CATERING","DECORATION","HALL","PHOTOGRAPHY"]}),
        )
        .await;
        assert_eq!(status, 200, "{updated}");
        assert_eq!(updated["serviceType"], primary);
        assert_eq!(updated["specialty"], "Wedding receptions");
        assert_eq!(updated["offlineDays"], json!([]));
        let day = (chrono::Utc::now() + chrono::Duration::days(5)).date_naive();
        let calendar = format!("/events/vendor/calendar/{id}/unavailable");
        let (status, blocked) = api(&app, &owner, "POST", &calendar, json!({"date":day})).await;
        assert_eq!(status, 200, "{blocked}");
        let (_, mixed) = api(&app, &owner, "GET", &business, Value::Null).await;
        assert_eq!(mixed["offlineDays"], json!([format!("{day}T00:00:00.000")]));
        let (status, released) = api(
            &app,
            &owner,
            "DELETE",
            &format!("{calendar}?date={day}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{released}");
        for path in [
            format!("{business}/halls"),
            format!("{business}/hall-enquiries"),
            format!("/events/catalogues/{id}/CATERING"),
            format!("/events/catalogues/{id}/PHOTOGRAPHY"),
            format!("/events/catalogues/{id}/DECORATION"),
        ] {
            let (status, body) = api(&app, &owner, "GET", &path, Value::Null).await;
            assert_eq!(status, 200, "{path} {body}");
        }
        let (status, found) = api(
            &app,
            &customer,
            "GET",
            &format!("/halls/discover?cityId={city}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{found}");
        assert_eq!(found[0]["hallId"], json!(hall));
        let (status, detail) = api(
            &app,
            &customer,
            "GET",
            &format!("/halls/{hall}/customer?day=2030-01-01"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{detail}");
        assert_eq!(detail["hallId"], json!(hall));
        let (status, saved) = api(
            &app,
            &customer,
            "PUT",
            &format!("/halls/{hall}/saved"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{saved}");
    }
    let (status, updated) = api(
        &app,
        &owner,
        "PATCH",
        &business,
        json!({"eventServices":["PHOTOGRAPHY"]}),
    )
    .await;
    assert_eq!(status, 200, "{updated}");
    assert_eq!(updated["serviceType"], "PHOTOGRAPHY");
    let (status, saved) = api(&app, &customer, "GET", "/halls/saved", Value::Null).await;
    assert_eq!(status, 200, "{saved}");
    assert_eq!(saved[0]["available"], false);
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with business specialties"]
async fn rental_specialty_round_trips_and_shop_category_is_independent() {
    let (state, app) = fixture().await;
    let (_, owner) = user(&state).await;
    let (status, rental) = api(
        &app,
        &owner,
        "POST",
        "/businesses",
        json!({"name":"Power Rentals","address":"Town","type":"RENTAL","specialty":"Generators"}),
    )
    .await;
    assert_eq!(status, 200, "{rental}");
    assert_eq!(rental["specialty"], "Generators");
    let path = format!("/businesses/{}", rental["id"].as_str().unwrap());
    let (status, updated) = api(
        &app,
        &owner,
        "PATCH",
        &path,
        json!({"specialty":"Generators and lighting"}),
    )
    .await;
    assert_eq!(status, 200, "{updated}");
    assert_eq!(updated["specialty"], "Generators and lighting");
    let (status, shop) = api(
        &app,
        &owner,
        "POST",
        "/businesses",
        json!({"name":"Textile Shop","address":"Town","type":"SHOP","phone":"9876543210",
            "hiringProfile":{"shopCategory":"Textiles"}}),
    )
    .await;
    assert_eq!(status, 200, "{shop}");
    assert_eq!(shop["hiringProfile"]["shopCategory"], "Textiles");
    let (status, dashboard) = api(
        &app,
        &owner,
        "GET",
        "/businesses/my?includePendingActions=true",
        Value::Null,
    )
    .await;
    assert_eq!(status, 200, "{dashboard}");
    assert!(dashboard
        .as_array()
        .unwrap()
        .iter()
        .any(|row| row["id"] == rental["id"] && row["specialty"] == "Generators and lighting"));
}
