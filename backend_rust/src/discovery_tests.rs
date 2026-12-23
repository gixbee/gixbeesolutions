use super::*;

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with event catalogues"]
async fn decoration_discovery_filters_before_paging_and_excludes_the_owner() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let (owner_id, owner) = user(&state).await;
    let (other_id, _) = user(&state).await;
    let city = Uuid::new_v4();
    sqlx::query(r#"INSERT INTO cities (id,name,state,lat,lng) VALUES ($1,$2,'Kerala',9.4,76.5)"#)
        .bind(city)
        .bind(format!("City-{city}"))
        .execute(&state.db)
        .await
        .unwrap();

    // The only matching package sorts after the old 100-row cut-off.
    let target = Uuid::new_v4();
    sqlx::query(
        r#"WITH vendors AS (
            INSERT INTO businesses (id,"ownerId",name,location,type,"serviceType",status,"cityId")
            SELECT CASE WHEN n=101 THEN $1 ELSE gen_random_uuid() END,
                   CASE WHEN n=101 THEN $2::uuid ELSE $3::uuid END,
                   'Decor '||lpad(n::text,3,'0'),'Here','SERVICE','DECORATION','VERIFIED',$4
            FROM generate_series(1,101) n RETURNING id
        )
        INSERT INTO event_service_catalogues ("businessId","serviceType",catalogue)
        SELECT id,'DECORATION',jsonb_build_object('items',jsonb_build_array(
            jsonb_build_object('id','pkg','kind','PACKAGE','packageCategory','wedding',
                               'community','Christian','price',CASE WHEN id=$1 THEN 9000 ELSE 50000 END),
            '{"id":"different","kind":"PACKAGE","packageCategory":"wedding","community":"Hindu","price":9000}'::jsonb,
            '{"id":"extra","kind":"ITEM","addon":true,"price":9000}'::jsonb,
            '{"id":"draft","kind":"PACKAGE","active":false,"price":9000}'::jsonb))
        FROM vendors"#,
    )
    .bind(target)
    .bind(owner_id)
    .bind(other_id)
    .bind(city)
    .execute(&state.db)
    .await
    .unwrap();

    let day = (chrono::Utc::now() + chrono::Duration::days(10)).date_naive();
    let path = format!("/events/catalogues?serviceType=DECORATION&cityId={city}&day={day}");
    let filtered = "&packageCategory=wedding&choice=Christian&minPrice=9000&maxPrice=9000";
    let named = format!("&vendorId={target}");
    for query in [
        format!("{filtered}&limit=1"),
        "&offset=100".to_owned(),
        format!("{named}&maxPrice=100"),
    ] {
        let url = format!("{path}{query}");
        let (code, rows) = api(&app, &customer, "GET", &url, Value::Null).await;
        assert_eq!(code, 200, "{rows}");
        assert_eq!(rows.as_array().unwrap().len(), 1, "{query}");
        assert_eq!(rows[0]["businessId"], json!(target));
        assert_eq!(rows[0]["catalogue"]["items"].as_array().unwrap().len(), 3);
        let (code, rows) = api(&app, &owner, "GET", &url, Value::Null).await;
        assert_eq!(code, 200);
        assert_eq!(rows, json!([]), "{query}");
    }
    let (_, others) = api(&app, &owner, "GET", &path, Value::Null).await;
    assert_eq!(others.as_array().unwrap().len(), 100);
    assert!(others
        .as_array()
        .unwrap()
        .iter()
        .all(|v| v["businessId"] != json!(target)));

    // Standalone services need no package budget. Legacy packages have no occasion.
    sqlx::query(r#"UPDATE event_service_catalogues SET catalogue=$2 WHERE "businessId"=$1"#)
        .bind(target)
        .bind(json!({"items":[{"id":"service","kind":"ITEM","price":9000}]}))
        .execute(&state.db)
        .await
        .unwrap();
    for (suffix, count) in [("&offset=100", 1), (filtered, 0)] {
        let url = format!("{path}{suffix}");
        let (code, rows) = api(&app, &customer, "GET", &url, Value::Null).await;
        assert_eq!(code, 200);
        assert_eq!(rows.as_array().unwrap().len(), count);
    }
    sqlx::query(r#"UPDATE event_service_catalogues SET catalogue=$2 WHERE "businessId"=$1"#)
        .bind(target)
        .bind(json!({"items":[{"id":"legacy","kind":"PACKAGE","price":9000}]}))
        .execute(&state.db)
        .await
        .unwrap();
    let url = format!("{path}{filtered}");
    let (_, rows) = api(&app, &customer, "GET", &url, Value::Null).await;
    assert_eq!(rows[0]["businessId"], json!(target));
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with the place catalogue and event plans"]
async fn catalogue_and_named_requests_share_district_coverage() {
    let (state, app) = fixture().await;
    let (owner, _) = user(&state).await;
    let (_, customer) = user(&state).await;
    let region = Uuid::new_v4().to_string();
    let district = Uuid::new_v4().to_string();
    let adjacent = Uuid::new_v4().to_string();
    let town = Uuid::new_v4();
    let city = Uuid::new_v4();
    let vendor = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateName","districtId")
        VALUES ($1,'STATE',$1,$1,NULL), ($2,'DISTRICT','Hill district',$1,$2),
               ($3,'DISTRICT','Coast district',$1,$3), ($4,'PLACE','Hill town',$1,$2)"#,
    )
    .bind(&region)
    .bind(&district)
    .bind(&adjacent)
    .bind(town.to_string())
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(r#"INSERT INTO hiring_location_aliases ("locationId",alias) VALUES ($1,$2)"#)
        .bind(town.to_string())
        .bind(format!("Town-{town}"))
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(r#"INSERT INTO cities (id,name,state,lat,lng) VALUES ($1,$2,$3,9.4,76.5)"#)
        .bind(city)
        .bind(format!("Town-{town}"))
        .bind(&region)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(
        r#"INSERT INTO businesses (id,"ownerId",name,location,type,"serviceType",status)
        VALUES ($1,$2,'Kitchen','Elsewhere','SERVICE','CATERING','VERIFIED')"#,
    )
    .bind(vendor)
    .bind(owner)
    .execute(&state.db)
    .await
    .unwrap();
    let start = chrono::Utc::now() + chrono::Duration::days(10);
    let request = json!({"eventType":"Party","location":"Hill town","cityId":city,
        "startTime":start,"endTime":start+chrono::Duration::hours(2),"guestCount":10,
        "services":["CATERING"],"targetBusinessId":vendor,
        "serviceRequest":{"itemIds":["basic"],"expectedEstimate":1000}});
    let path = format!("/events/catalogues?serviceType=CATERING&cityId={city}");
    for (area, expected) in [(&adjacent, false), (&district, true), (&region, true)] {
        let catalog = json!({"serviceAreaIds":[area], "items":[{"id":"basic",
            "tiers":[{"minGuests":1,"maxGuests":100,"price":100}]}]});
        sqlx::query(
            r#"INSERT INTO event_service_catalogues ("businessId","serviceType",catalogue)
            VALUES ($1,'CATERING',$2) ON CONFLICT ("businessId","serviceType")
            DO UPDATE SET catalogue=EXCLUDED.catalogue"#,
        )
        .bind(vendor)
        .bind(catalog)
        .execute(&state.db)
        .await
        .unwrap();
        let (status, results) = api(&app, &customer, "GET", &path, Value::Null).await;
        assert_eq!(status, 200, "{results}");
        assert_eq!(
            results
                .as_array()
                .unwrap()
                .iter()
                .any(|r| r["businessId"] == json!(vendor)),
            expected
        );
        let (status, result) = api(&app, &customer, "POST", "/events", request.clone()).await;
        assert_eq!(status, if expected { 200 } else { 404 }, "{result}");
    }
    sqlx::query(r#"UPDATE cities SET "isActive"=false WHERE id=$1"#)
        .bind(city)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(
        api(&app, &customer, "GET", &path, Value::Null).await.1,
        json!([])
    );
    assert_eq!(
        api(&app, &customer, "POST", "/events", request).await.0,
        400
    );
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with rental inventory"]
async fn rentals_rank_all_pickups_before_paging_and_preserve_city_fallback() {
    let (state, app) = fixture().await;
    let (owner, _) = user(&state).await;
    let city = Uuid::new_v4();
    let store = Uuid::new_v4();
    let other = Uuid::new_v4();
    let far = Uuid::new_v4();
    let hidden = Uuid::new_v4();
    // Keep the coordinate unique across consecutive runs on the same database.
    let lat = 10.0 + (store.as_u128() % 1_000_000) as f64 / 1_000_000.0;
    sqlx::query(r#"INSERT INTO cities (id,name,state,lat,lng) VALUES ($1,$2,'Kerala',$3,76)"#)
        .bind(city)
        .bind(format!("Town-{city}"))
        .bind(lat)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(
        r#"INSERT INTO businesses (id,"ownerId",name,location,type,status,"cityId")
        VALUES ($1,$5,'First','Here','RENTAL','VERIFIED',NULL),
               ($2,$5,'Second','Nearby','RENTAL','VERIFIED',NULL),
               ($3,$5,'Far','Same city','RENTAL','VERIFIED',$6),
               ($4,$5,'Hidden','Here','RENTAL','VERIFIED',NULL)"#,
    )
    .bind(store)
    .bind(other)
    .bind(far)
    .bind(hidden)
    .bind(owner)
    .bind(city)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(r#"INSERT INTO rental_items ("businessId","ownerId",name,"hourlyRate","pickupLat","pickupLng","createdAt")
        VALUES ($1,$5,'Oldest',10,$6::float8,76,now()-interval '2 days'),
               ($1,$5,'New distant pickup',10,$6+1,76,now()),
               ($2,$5,'Nearby',10,$6+0.01,76,now()),
               ($3,$5,'Far',10,$6+1,76,now()),
               ($4,$5,'No pin or city',10,NULL,NULL,now())"#)
        .bind(store).bind(other).bind(far).bind(hidden).bind(owner).bind(lat)
        .execute(&state.db).await.unwrap();
    sqlx::query(r#"INSERT INTO rental_items ("businessId","ownerId",name,"hourlyRate","pickupLat","pickupLng")
        SELECT $1,$2,'New item',10,$3::float8+0.15,76 FROM generate_series(1,401)"#)
        .bind(other).bind(owner).bind(lat).execute(&state.db).await.unwrap();
    // Scope the selected pin to this fixture by removing the synthetic pins
    // afterwards. Also exercise the cached second page.
    for (route, key) in [("/rentals", "businessId"), ("/rentals/stores", "id")] {
        let path = format!("{route}?lat={lat}&lng=76&limit=1");
        for (page, expected) in [(1, store), (2, other)] {
            let (status, rows) =
                api(&app, "", "GET", &format!("{path}&page={page}"), Value::Null).await;
            assert_eq!(status, 200, "{rows}");
            assert_eq!(rows[0][key], json!(expected), "{rows}");
        }
        let path = format!("{route}?cityId={city}");
        let (status, rows) = api(&app, "", "GET", &path, Value::Null).await;
        assert_eq!(status, 200, "{rows}");
        assert_eq!(rows.as_array().unwrap().len(), 1);
        assert_eq!(rows[0][key], json!(far));
    }
    let path = format!("/rentals?businessId={store}&lat={lat}&lng=76&limit=1");
    assert_eq!(
        api(&app, "", "GET", &path, Value::Null).await.1[0]["name"],
        "Oldest"
    );
    let path = format!("/rentals/stores?cityId={city}&lat={lat}&lng=76");
    let (_, rows) = api(&app, "", "GET", &path, Value::Null).await;
    let rows = rows.as_array().unwrap();
    assert!(rows.iter().any(|r| r["id"] == json!(far)));
    assert!(!rows.iter().any(|r| r["id"] == json!(hidden)));
    sqlx::query(r#"DELETE FROM rental_items WHERE "ownerId"=$1"#)
        .bind(owner)
        .execute(&state.db)
        .await
        .unwrap();
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL with board jobs and talent profiles"]
async fn jobs_are_ranked_and_filtered_across_batches_before_paging() {
    let (state, app) = fixture().await;
    let (owner, _) = user(&state).await;
    let (seeker, token) = user(&state).await;
    let category = format!("Tech-{owner}");
    let business = direct_employer(&state, owner).await;
    sqlx::query(r#"INSERT INTO talent_profiles ("userId",lat,lng) VALUES ($1,10,76)"#)
        .bind(seeker)
        .execute(&state.db)
        .await
        .unwrap();
    sqlx::query(
        r#"INSERT INTO job_posts ("businessId","employerId",title,description,"jobType",
            lat,lng,"createdAt","experienceMin","salaryMin","salaryMax")
        SELECT $1,$2,$3::text || ' ' || n,'Board job','Full Time',10+n*0.0001,76,
            now() + n * interval '1 second',CASE WHEN n=0 THEN 5 ELSE 2 END,200,500
        FROM generate_series(0,320) n"#,
    )
    .bind(business)
    .bind(owner)
    .bind(&category)
    .execute(&state.db)
    .await
    .unwrap();
    let path = format!("/hiring/jobs/matched?category={category}&limit=1");
    for (params, n, count) in [
        ("sort=nearby", 0, 321),
        ("sort=nearby&page=2", 1, 321),
        ("sort=new", 320, 321),
        ("sort=new&experience=five_plus&payMin=400", 0, 1),
    ] {
        let (status, results) = api(
            &app,
            &token,
            "GET",
            &format!("{path}&{params}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{results}");
        assert_eq!(results["total"], count, "{results}");
        assert_eq!(
            results["items"][0]["title"],
            format!("{category} {n}"),
            "{results}"
        );
    }
    let (_, results) = api(
        &app,
        &token,
        "GET",
        &format!("{path}&payMin=600"),
        Value::Null,
    )
    .await;
    assert_eq!(results["total"], 0);
    sqlx::query(r#"UPDATE job_posts SET "isActive"=false WHERE "businessId"=$1"#)
        .bind(business)
        .execute(&state.db)
        .await
        .unwrap();
}
