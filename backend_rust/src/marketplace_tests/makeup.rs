//! HTTP contracts for the shared owner, operator and customer paths.
use super::*;

fn salon_item() -> Value {
    json!({
        "id":Uuid::new_v4(), "kind":"ITEM", "makeupVersion":1, "active":true, "addon":false,
        "categoryId":"ind_w_haircut", "category":"Haircut or trim","name":"Haircut or trim",
        "audience":"women","priceUnit":"Per Session","setupIncluded":"Included","transport":"Extra",
        "listPrice":500,"discountPct":10,"price":450,"gstTreatment":"Included",
        "photos":["/uploads/1.jpg","/uploads/2.jpg","/uploads/3.jpg"]
    })
}

fn draft_package() -> Value {
    json!({
        "id":Uuid::new_v4(), "kind":"PACKAGE", "makeupVersion":1, "active":false, "addon":false,
        "category":"Wedding & Related", "packageCategory":"wedding_related","name":"Bridal",
        "level":"Basic","gender":"female","eventsCovered":["bride_wedding"],
        "includedServiceIds":["mk_classic_bridal"],"customServices":[],
        "extraAddons":[{"id":Uuid::new_v4(),"serviceId":"hr_cut_f","categoryId":"hair_styling","label":"Haircut","price":500}],
        "addonFlags":["gst_extra"],"singleServicesTotal":5500,"includes":"Classic bridal makeup",
        "listPrice":5000,"discountPct":10,"price":4500,"gstTreatment":"Additional","photos":[]
    })
}

async fn ok(app: &Router, token: &str, method: &str, path: &str, body: Value) -> Value {
    let (code, body) = api(app, token, method, path, body).await;
    assert_eq!(code, 200, "{method} {path}: {body}");
    body
}

#[tokio::test]
#[ignore = "Requires a disposable contract database"]
async fn makeup_customer_discovery_interest_same_day_booking_and_review() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (_, customer) = user(&state).await;
    let (_, stranger) = user(&state).await;
    let (id, city): (Uuid, Uuid) = sqlx::query_as(
        r#"WITH c AS (
               INSERT INTO cities (name,state,lat,lng,"isActive") VALUES ($1,'Kerala',10,76,true) RETURNING id)
           INSERT INTO businesses ("ownerId",name,type,location,status,"eventServices","cityId",description,specialty)
           SELECT $2,'Studio','SERVICE','Village','VERIFIED','["MAKEUP"]',id,'Near the church','Bridal' FROM c
           RETURNING id,"cityId""#,
    ).bind(Uuid::new_v4().to_string()).bind(owner_id).fetch_one(&state.db).await.unwrap();
    super::service_subscriptions::paid(&state, id, "STARTER").await;
    let cut = salon_item();
    let mut premium = salon_item();
    premium["listPrice"] = json!(600);
    premium["price"] = json!(540);
    let mut spa = salon_item();
    spa["categoryId"] = json!("ind_w_spa");
    spa["name"] = json!("Hair spa");
    spa["category"] = json!("Hair spa");
    let mut bridal = draft_package();
    bridal["active"] = json!(true);
    bridal["eventsCovered"] = json!(["bride_wedding", "bride_engagement"]);
    let draft = draft_package();
    let catalogue = json!({"revision":0,"catalogue":{
        "items":[premium,cut,spa,bridal,draft],"photos":["/uploads/cover.jpg"],
        "minNoticeDays":0,"maxBookingsPerDay":1}});
    ok(
        &app,
        &owner,
        "PUT",
        &format!("/events/catalogues/{id}/MAKEUP"),
        catalogue,
    )
    .await;

    let day = (chrono::Utc::now() + chrono::Duration::minutes(330)).date_naive();
    let browse = format!("/events/catalogues?serviceType=MAKEUP&cityId={city}&day={day}");
    let individual =
        format!("{browse}&choice=ITEM&gender=female&serviceIds=ind_w_haircut,ind_w_spa");
    let package = format!("{browse}&choice=PACKAGE&packageCategory=wedding_related&gender=female&events=bride_wedding");
    let studios = ok(
        &app,
        &customer,
        "GET",
        &format!("{individual}&minPrice=900&maxPrice=900"),
        Value::Null,
    )
    .await;
    assert_eq!(studios[0]["businessId"], json!(id));
    assert_eq!(studios[0]["description"], "Near the church");
    assert_eq!(studios[0]["reviewCount"], 0);
    assert_eq!(
        studios[0]["catalogue"]["items"],
        json!([premium, cut, spa, bridal])
    );
    for path in [
        format!("{individual}&maxPrice=899"),
        format!("{individual}&minPrice=901"),
        format!("{individual},ind_w_colour"),
        format!("{package},bride_reception"),
        format!("{package}&maxPrice=4499"),
        package.replace("female", "male"),
    ] {
        assert_eq!(
            ok(&app, &customer, "GET", &path, Value::Null).await,
            json!([]),
            "{path}"
        );
    }
    assert_eq!(
        ok(
            &app,
            &customer,
            "GET",
            &format!("{package},bride_engagement&maxPrice=4500"),
            Value::Null
        )
        .await,
        studios
    );
    assert_eq!(
        ok(
            &app,
            &customer,
            "GET",
            &format!("{browse}&vendorId={id}&maxPrice=1"),
            Value::Null
        )
        .await,
        studios
    );
    assert_eq!(
        ok(&app, &owner, "GET", &browse, Value::Null).await,
        json!([])
    );

    let interest = json!({
        "eventType":"Wedding","guestCount":1,"location":"Village","cityId":city,
        "services":["MAKEUP"],"targetBusinessId":id,"clientRequestId":Uuid::new_v4(),
        "serviceRequest":{"day":day,"itemIds":[bridal["id"]],"expectedEstimate":4500,
            "customization":{"requirements":"  Evening look  "}}
    });
    for (key, value, status) in [
        ("day", json!("not-a-date"), 400),
        ("customization", json!({"requirements":" "}), 400),
        (
            "customization",
            json!({"requirements":"A".repeat(401)}),
            400,
        ),
        (
            "customization",
            json!({"requirements":"New","price":1}),
            400,
        ),
        ("itemIds", json!([cut["id"], premium["id"]]), 400),
        ("itemIds", json!([cut["id"], bridal["id"]]), 400),
        ("itemIds", json!([draft["id"]]), 409),
        ("expectedEstimate", json!(1), 409),
    ] {
        let mut invalid = interest.clone();
        invalid["serviceRequest"][key] = value;
        assert_eq!(
            api(&app, &customer, "POST", "/events", invalid).await.0,
            status,
            "{key}"
        );
    }
    let plan = ok(&app, &customer, "POST", "/events", interest.clone()).await;
    assert_eq!(plan["serviceRequest"]["day"], json!(day));
    assert_eq!(plan["serviceRequest"]["estimate"], 4500);
    assert_eq!(
        plan["serviceRequest"]["customization"]["requirements"],
        "Evening look"
    );
    assert_eq!(
        ok(&app, &customer, "POST", "/events", interest).await["id"],
        plan["id"]
    );
    let inbox = format!("/events/vendor/makeup/{id}/requests");
    let pending = ok(&app, &owner, "GET", &inbox, Value::Null).await;
    assert_eq!(pending.as_array().unwrap().len(), 1);
    assert_eq!(pending[0]["serviceRequest"], plan["serviceRequest"]);
    let plan_url = format!("/events/{}", plan["id"].as_str().unwrap());
    let quote = ok(
        &app,
        &owner,
        "POST",
        &format!("{plan_url}/quotes"),
        json!({
            "businessId":id,"serviceType":"MAKEUP","amount":4500,
            "inclusions":"Bridal look","cancellationTerms":"Full refund"
        }),
    )
    .await;
    let quote_url = format!("/events/quotes/{}", quote["id"].as_str().unwrap());
    ok(
        &app,
        &customer,
        "POST",
        &format!("{quote_url}/accept"),
        json!({"updatedAt":quote["updatedAt"]}),
    )
    .await;
    assert_eq!(
        ok(&app, &customer, "GET", &browse, Value::Null).await,
        json!([])
    );
    let review_url = format!("{quote_url}/makeup-review");
    let review = json!({"stars":4,"text":"Great work"});
    assert_eq!(
        api(&app, &customer, "POST", &review_url, review.clone())
            .await
            .0,
        403
    );
    for action in ["payment", "complete"] {
        for token in [&customer, &owner] {
            ok(
                &app,
                token,
                "POST",
                &format!("{quote_url}/{action}"),
                json!({}),
            )
            .await;
        }
    }
    let completed = ok(&app, &customer, "GET", &plan_url, Value::Null).await;
    assert_eq!(completed["quotes"][0]["canReviewMakeup"], true);
    assert_eq!(
        api(&app, &owner, "POST", &review_url, review.clone())
            .await
            .0,
        403
    );
    assert_eq!(
        api(&app, &stranger, "POST", &review_url, review.clone())
            .await
            .0,
        404
    );
    assert_eq!(
        api(&app, &customer, "POST", &review_url, json!({"stars":6}))
            .await
            .0,
        400
    );
    for _ in 0..2 {
        assert_eq!(
            ok(&app, &customer, "POST", &review_url, review.clone()).await,
            review
        );
    }
    assert_eq!(
        api(&app, &customer, "POST", &review_url, json!({"stars":1}))
            .await
            .0,
        409
    );
    let reviewed = ok(&app, &customer, "GET", &plan_url, Value::Null).await;
    assert_eq!(reviewed["quotes"][0]["canReviewMakeup"], false);
    assert_eq!(reviewed["quotes"][0]["makeupReview"], review);
    let mut services = json!({
        "eventType":"Salon","guestCount":1,"location":"Village","cityId":city,
        "services":["MAKEUP"],"targetBusinessId":id,"clientRequestId":Uuid::new_v4(),
        "notes":"Afternoon visit",
        "serviceRequest":{"day":day,"itemIds":[cut["id"],spa["id"]],"expectedEstimate":900}
    });
    assert_eq!(
        api(&app, &customer, "POST", "/events", services.clone())
            .await
            .0,
        409
    );
    let tomorrow = day.succ_opt().unwrap();
    services["serviceRequest"]["day"] = json!(tomorrow);
    let salon = ok(&app, &customer, "POST", "/events", services).await;
    assert_eq!(salon["serviceRequest"]["estimate"], 900);
    assert_eq!(salon["serviceRequest"]["items"][0]["item"], cut);
    assert_eq!(salon["serviceRequest"]["items"][1]["item"], spa);
    let pending = ok(&app, &owner, "GET", &inbox, Value::Null).await;
    assert_eq!(pending[0]["id"], salon["id"]);
    assert_eq!(pending[0]["notes"], "Afternoon visit");
    let next = browse.replace(&day.to_string(), &tomorrow.to_string());
    let public = ok(&app, &stranger, "GET", &next, Value::Null).await;
    assert_eq!(public[0]["reviewCount"], 1);
    assert_eq!(public[0]["rating"].as_f64(), Some(4.0));
    assert_eq!(
        public[0]["reviewList"],
        json!([{"name":"Verified customer","stars":4,"text":"Great work"}])
    );
}

#[tokio::test]
#[ignore = "Requires a disposable contract database"]
async fn makeup_archive_protects_verification_catalogue_and_operator_membership() {
    let (state, app) = fixture().await;
    let (uid, owner) = user(&state).await;
    let (staff_id, staff) = user(&state).await;
    let id: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,type,location,status,"eventServices")
           VALUES ($1,'Studio','SERVICE','Kochi','PENDING','["MAKEUP"]') RETURNING id"#,
    )
    .bind(uid)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let catalogue = format!("/events/catalogues/{id}/MAKEUP");
    let business = format!("/businesses/{id}");
    let archive = format!("{business}/archive");
    let restore = format!("{business}/restore");
    for path in [
        &catalogue,
        &format!("{business}/operators"),
        &format!("/events/vendor/makeup/{id}/requests"),
    ] {
        assert_eq!(
            api(&app, &owner, "GET", path, Value::Null).await.0,
            403,
            "{path}"
        );
    }
    sqlx::query("UPDATE businesses SET status='VERIFIED' WHERE id=$1")
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    super::service_subscriptions::paid(&state, id, "STARTER").await;
    sqlx::query(r#"INSERT INTO business_operators ("businessId","userId",role,status) VALUES ($1,$2,'OPERATOR','ACTIVE')"#)
       .bind(id).bind(staff_id).execute(&state.db).await.unwrap();
    let data = json!({"revision":0,"catalogue":{"items":[draft_package()],"photos":[]}});
    ok(&app, &owner, "PUT", &catalogue, data.clone()).await;
    assert_eq!(api(&app, &owner, "PUT", &catalogue, data).await.0, 409);
    assert_eq!(api(&app, &staff, "POST", &archive, json!({})).await.0, 404);
    assert_eq!(
        ok(&app, &owner, "POST", &archive, json!({})).await["status"],
        "ARCHIVED"
    );
    assert_eq!(
        ok(&app, &owner, "GET", "/businesses/my", Value::Null).await,
        json!([])
    );
    assert_eq!(
        ok(
            &app,
            &staff,
            "GET",
            "/businesses/my-operator-access",
            Value::Null
        )
        .await,
        json!([])
    );
    assert_eq!(
        api(&app, &owner, "DELETE", &business, Value::Null).await.0,
        400
    );
    let deleted = ok(&app, &owner, "GET", "/businesses/deleted", Value::Null).await;
    assert_eq!(deleted[0]["id"], json!(id));
    assert_eq!(deleted[0]["remainingDays"], 30);
    assert_eq!(
        ok(&app, &owner, "POST", &restore, json!({})).await["status"],
        "VERIFIED"
    );
    assert_eq!(
        ok(&app, &owner, "GET", &catalogue, Value::Null).await["revision"],
        1
    );
    assert_eq!(
        ok(
            &app,
            &staff,
            "GET",
            "/businesses/my-operator-access",
            Value::Null
        )
        .await[0]["eventServices"],
        json!(["MAKEUP"])
    );
    ok(&app, &owner, "POST", &archive, json!({})).await;
    sqlx::query(r#"UPDATE businesses SET "deletedAt"=now()-interval '31 days' WHERE id=$1"#)
        .bind(id)
        .execute(&state.db)
        .await
        .unwrap();
    assert_eq!(api(&app, &owner, "POST", &restore, json!({})).await.0, 404);
}

#[tokio::test]
#[ignore = "Requires a disposable contract database"]
async fn makeup_published_services_and_requests_respect_scope_capacity_and_consent() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (staff_id, staff) = user(&state).await;
    let (_, customer) = user(&state).await;
    let area = Uuid::new_v4().simple().to_string();
    let district = format!("d{area}");
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateId","stateName","districtId","districtName") VALUES
           ($1,'STATE',$1,$1,$1,NULL,''),($2,'DISTRICT','East',$1,$1,$2,'East'),
           ('w'||$1,'DISTRICT','West',$1,$1,'w'||$1,'West'),
           ('p'||$1,'PLACE','Village',$1,$1,$2,'East')"#,
    ).bind(&area).bind(&district).execute(&state.db).await.unwrap();
    let (id,city):(Uuid,Uuid)=sqlx::query_as(
        r#"WITH c AS (INSERT INTO cities (name,state,lat,lng,"isActive") VALUES ('Village',$1,10,76,true) RETURNING id)
           INSERT INTO businesses ("ownerId",name,type,location,status,"eventServices","cityId","locationId")
           SELECT $2,'Salon','SERVICE','Village','VERIFIED','["MAKEUP"]',id,'p'||$1 FROM c RETURNING id,"cityId""#,
    ).bind(&area).bind(owner_id).fetch_one(&state.db).await.unwrap();
    super::service_subscriptions::paid(&state, id, "STARTER").await;
    sqlx::query(r#"INSERT INTO business_operators ("businessId","userId",role,status) VALUES ($1,$2,'OPERATOR','ACTIVE')"#)
       .bind(id).bind(staff_id).execute(&state.db).await.unwrap();
    let catalogue = format!("/events/catalogues/{id}/MAKEUP");
    let initial = ok(&app, &owner, "GET", &catalogue, Value::Null).await;
    assert_eq!(initial["registeredArea"]["districtId"], district);
    assert_eq!(initial["catalogue"]["serviceAreaIds"], json!([district]));
    let item = salon_item();
    let draft = draft_package();
    let payload = json!({"revision":0,"catalogue":{"items":[item,draft],"photos":["/uploads/cover.jpg"],"maxBookingsPerDay":1}});
    for (key, value) in [
        ("price", json!(440)),
        ("photos", json!([])),
        ("audience", json!("men")),
    ] {
        let mut malformed = payload.clone();
        malformed["catalogue"]["items"][0][key] = value;
        assert_eq!(
            api(&app, &owner, "PUT", &catalogue, malformed).await.0,
            400,
            "{key}"
        );
    }
    let mut outside = payload.clone();
    outside["catalogue"]["serviceAreaIds"] = json!([format!("w{area}")]);
    assert_eq!(api(&app, &owner, "PUT", &catalogue, outside).await.0, 400);
    assert_eq!(
        api(&app, &staff, "PUT", &catalogue, payload.clone())
            .await
            .0,
        404
    );
    let mut saved = ok(&app, &owner, "PUT", &catalogue, payload).await;
    assert_eq!(saved["catalogue"]["serviceAreaIds"], json!([district]));
    saved["catalogue"]["serviceAreaIds"] = json!([area]);
    let saved = ok(&app, &owner, "PUT", &catalogue, saved).await;
    assert_eq!(saved["catalogue"]["serviceAreaIds"], json!([area]));
    let day = (chrono::Utc::now() + chrono::Duration::days(10)).date_naive();
    let browse =
        format!("/events/catalogues?serviceType=MAKEUP&cityId={city}&day={day}&vendorId={id}");
    let public = ok(&app, &customer, "GET", &browse, Value::Null).await;
    assert_eq!(public[0]["catalogue"]["items"], json!([item]));
    assert_eq!(
        ok(&app, &owner, "GET", &browse, Value::Null).await,
        json!([])
    );
    let calendar = format!("/events/vendor/calendar/{id}/makeup");
    let inbox = format!("/events/vendor/makeup/{id}/requests");
    let plan = json!({
        "eventType":"Wedding","guestCount":1,"location":"Village","cityId":city,
        "startTime":format!("{day}T09:00:00+05:30"),"endTime":format!("{day}T10:00:00+05:30"),
        "services":["MAKEUP"],"targetBusinessId":id,
        "serviceRequest":{"itemIds":[item["id"]],"expectedEstimate":450}
    });
    ok(
        &app,
        &owner,
        "PUT",
        &calendar,
        json!({"date":day,"status":"UNAVAILABLE"}),
    )
    .await;
    assert_eq!(
        ok(&app, &customer, "GET", &browse, Value::Null).await,
        json!([])
    );
    assert_eq!(
        api(&app, &customer, "POST", "/events", plan.clone())
            .await
            .0,
        409
    );
    ok(
        &app,
        &owner,
        "PUT",
        &calendar,
        json!({"date":day,"status":"OPEN"}),
    )
    .await;
    let quote = json!({"businessId":id,"serviceType":"MAKEUP","amount":450,
        "inclusions":"Haircut","cancellationTerms":"Full refund"});
    let request = ok(&app, &customer, "POST", "/events", plan.clone()).await;
    let first = request["id"].as_str().unwrap();
    let open = ok(&app, &staff, "GET", &inbox, Value::Null).await;
    assert_eq!(open[0]["id"], first);
    assert!(open[0].get("customerId").is_none());
    ok(
        &app,
        &staff,
        "POST",
        &format!("{inbox}/{first}/decline"),
        json!({}),
    )
    .await;
    let mine = ok(&app, &customer, "GET", "/events", Value::Null).await;
    assert_eq!(mine[0]["makeupDeclined"], true);
    let detail = ok(
        &app,
        &customer,
        "GET",
        &format!("/events/{first}"),
        Value::Null,
    )
    .await;
    assert_eq!(detail["makeupDeclined"], true);
    assert_eq!(
        ok(&app, &owner, "GET", &inbox, Value::Null).await,
        json!([])
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("/events/{first}/quotes"),
            quote.clone()
        )
        .await
        .0,
        409
    );
    let request = ok(&app, &customer, "POST", "/events", plan).await;
    let path = format!("/events/{}/quotes", request["id"].as_str().unwrap());
    assert_eq!(
        api(&app, &customer, "POST", &path, quote.clone()).await.0,
        404
    );
    let result = ok(&app, &staff, "POST", &path, quote).await;
    assert_eq!(result["status"], "OFFERED");
    let consent = json!({"updatedAt":result["updatedAt"]});
    let accept = format!("/events/quotes/{}/accept", result["id"].as_str().unwrap());
    ok(
        &app,
        &owner,
        "PUT",
        &calendar,
        json!({"date":day,"status":"FULL"}),
    )
    .await;
    assert_eq!(
        api(&app, &customer, "POST", &accept, consent.clone())
            .await
            .0,
        409
    );
    ok(
        &app,
        &owner,
        "PUT",
        &calendar,
        json!({"date":day,"status":"OPEN"}),
    )
    .await;
    ok(&app, &customer, "POST", &accept, consent).await;
    assert_eq!(
        ok(&app, &customer, "GET", &browse, Value::Null).await,
        json!([])
    );
    assert_eq!(
        api(
            &app,
            &owner,
            "POST",
            &format!("/businesses/{id}/archive"),
            json!({})
        )
        .await
        .0,
        409
    );
}
