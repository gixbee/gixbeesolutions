//! HTTP contracts for business verification using the existing masters and private uploads.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

const QUEUE: &str = "/businesses/admin/verification";
const OPTIONS: &str = "/businesses/admin/verification/options";
const LOCATIONS: &str = "/businesses/admin/verification/locations";
const TEAMS: &str = "/businesses/admin/verification/teams";
const ASSIGN: &str = "/businesses/admin/verification/assign";

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn decoration_management_requires_verification_for_primary_and_secondary_listings() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (customer_id, customer) = user(&state).await;
    for (primary, services) in [
        ("DECORATION", json!([])),
        ("PHOTOGRAPHY", json!(["PHOTOGRAPHY", "DECORATION"])),
    ] {
        let id: Uuid = sqlx::query_scalar(
            r#"INSERT INTO businesses ("ownerId",name,type,location,status,"serviceType","eventServices")
               VALUES ($1,'Test Decorator','SERVICE','Kochi','PENDING',$2::businesses_servicetype_enum,$3)
               RETURNING id"#,
        )
        .bind(owner_id)
        .bind(primary)
        .bind(services)
        .fetch_one(&state.db)
        .await
        .unwrap();
        let (plan, quote): (Uuid, Uuid) = sqlx::query_as(
            r#"WITH plan AS (
                 INSERT INTO event_plans ("customerId","eventType","startTime","endTime","guestCount",location,services,"targetBusinessId")
                 VALUES ($1,'Wedding',NOW()+INTERVAL '3 days',NOW()+INTERVAL '4 days',60,'Kochi','["DECORATION"]',$2)
                 RETURNING id
               )
               INSERT INTO event_quotes ("planId","businessId","serviceType",amount,inclusions,
                   "cancellationTerms",status,"expiresAt")
               SELECT id,$2,'DECORATION',1000,'Entrance','Full refund','OFFERED',NOW()+INTERVAL '1 day'
               FROM plan RETURNING "planId",id"#,
        )
        .bind(customer_id)
        .bind(id)
        .fetch_one(&state.db)
        .await
        .unwrap();
        super::service_subscriptions::paid(&state, id, "STARTER").await;
        let business = format!("/businesses/{id}");
        let catalogue = format!("/events/catalogues/{id}/DECORATION");
        let calendar = format!("/events/vendor/calendar/{id}");
        let detail = format!("/events/{plan}");
        let day = (chrono::Utc::now() + chrono::Duration::days(7)).date_naive();
        let save = json!({"revision":0,"catalogue":{"items":[],"photos":[]}});
        for status in ["PENDING", "REJECTED", "NEEDS_CHANGES", "VERIFIED"] {
            sqlx::query("UPDATE businesses SET status=$1::businesses_status_enum WHERE id=$2")
                .bind(status)
                .bind(id)
                .execute(&state.db)
                .await
                .unwrap();
            let allowed = status == "VERIFIED";
            // Owners retain access to the application, customers to their event.
            assert_eq!(get(&app, &owner, &business).await["status"], status);
            get(&app, &customer, &detail).await;
            for (method, path, payload) in [
                ("GET", catalogue.clone(), Value::Null),
                ("PUT", catalogue.clone(), save.clone()),
                (
                    "GET",
                    format!("/events/vendor/inbox?businessId={id}"),
                    Value::Null,
                ),
                (
                    "GET",
                    format!("{calendar}/overview?service=DECORATION"),
                    Value::Null,
                ),
                (
                    "POST",
                    format!("{calendar}/unavailable"),
                    json!({"date":day}),
                ),
                (
                    "DELETE",
                    format!("{calendar}/unavailable?date={day}"),
                    Value::Null,
                ),
                ("GET", format!("{business}/operator-schedule"), Value::Null),
                ("GET", format!("{business}/operators"), Value::Null),
            ] {
                let (code, body) = api(&app, &owner, method, &path, payload).await;
                assert_eq!(
                    code,
                    if allowed { 200 } else { 403 },
                    "{primary} {status} {method} {path}: {body}"
                );
            }
            if allowed {
                get(&app, &owner, &detail).await;
            } else {
                assert_eq!(api(&app, &owner, "GET", &detail, Value::Null).await.0, 404);
                let action = format!("/events/quotes/{quote}/request-cancel");
                assert_eq!(api(&app, &owner, "POST", &action, json!({})).await.0, 403);
            }
        }
    }
}

async fn staff(state: &AppState, role: &str, pages: &str) -> (Uuid, String) {
    let id = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO admin_staff (id, username, "passwordHash", "staffRole", "allowedPages")
           VALUES ($1,$2,'unused',$3,$4)"#,
    )
    .bind(id)
    .bind(format!("review-{id}"))
    .bind(role)
    .bind(pages)
    .execute(&state.db)
    .await
    .unwrap();
    // Empty claims force the live staff permissions to be used for every request.
    let token = sign_access(
        state,
        &JwtClaims {
            sub: id.to_string(),
            role: Some("ADMIN".into()),
            staffRole: None,
            pages: vec![],
            phoneNumber: None,
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap();
    (id, token)
}

async fn ok(app: &Router, token: &str, method: &str, path: &str, body: Value) -> Value {
    let (code, result) = api(app, token, method, path, body).await;
    assert_eq!(code, 200, "{method} {path}: {result}");
    result
}

async fn get(app: &Router, token: &str, path: &str) -> Value {
    ok(app, token, "GET", path, Value::Null).await
}

fn find<'a>(rows: &'a Value, id: &str) -> &'a Value {
    rows.as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == id)
        .unwrap_or_else(|| panic!("Missing {id} in {rows}"))
}

// Each test gets two districts, including two places in the first district.
async fn region(state: &AppState) -> String {
    let id = Uuid::new_v4().simple().to_string();
    sqlx::query(
        r#"INSERT INTO hiring_locations
           (id,kind,name,"parentId","stateId","stateName","districtId","districtName",lat,lng)
           VALUES ($1,'STATE',$1,NULL,$1,$1,NULL,'',NULL,NULL),
                  ('d'||$1,'DISTRICT','East',$1,$1,$1,'d'||$1,'East',NULL,NULL),
                  ('w'||$1,'DISTRICT','West',$1,$1,$1,'w'||$1,'West',NULL,NULL),
                  ('a'||$1,'PLACE','Town','d'||$1,$1,$1,'d'||$1,'East',10,76),
                  ('b'||$1,'PLACE','Village','d'||$1,$1,$1,'d'||$1,'East',11,77),
                  ('c'||$1,'PLACE','Town','w'||$1,$1,$1,'w'||$1,'West',12,78)"#,
    )
    .bind(&id)
    .execute(&state.db)
    .await
    .unwrap();
    id
}

async fn registration(
    state: &AppState,
    place: &str,
    name: &str,
    status: &str,
    shop_category: Option<&str>,
) -> String {
    let (owner, _) = user(state).await;
    let (kind, service, events, profile) = match shop_category {
        Some(category) => ("SHOP", None, json!([]), json!({"shopCategory":category})),
        None => (
            "SERVICE",
            Some("CATERING"),
            json!(["CATERING", "PHOTOGRAPHY"]),
            json!({}),
        ),
    };
    sqlx::query_scalar::<_, Uuid>(
        r#"WITH doc AS (
               INSERT INTO business_verification_uploads (id,"ownerId",mime,content)
               VALUES (gen_random_uuid(),$1,'application/pdf','contract-pdf') RETURNING id
           )
           INSERT INTO businesses ("ownerId","locationId",location,name,status,type,
                                    "serviceType","eventServices","hiringProfile","documentUrl")
           SELECT $1,$2,'Street',$3,$4::businesses_status_enum,$5::businesses_type_enum,
                  $6::businesses_servicetype_enum,$7,$8,'/business-verification-uploads/'||doc.id
           FROM doc RETURNING id"#,
    )
    .bind(owner)
    .bind(place)
    .bind(name)
    .bind(status)
    .bind(kind)
    .bind(service)
    .bind(events)
    .bind(profile)
    .fetch_one(&state.db)
    .await
    .unwrap()
    .to_string()
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn location_options_follow_master_parents() {
    let (state, app) = fixture().await;
    let (_, admin) = staff(&state, "OPERATOR", "businesses").await;
    let area = region(&state).await;
    let other = region(&state).await;
    let options = get(&app, &admin, OPTIONS).await;
    assert_eq!(find(&options["states"], &area)["name"], area);
    let districts = format!("{LOCATIONS}?stateId={area}");
    let page = get(&app, &admin, &format!("{districts}&page=2&limit=1")).await;
    assert_eq!(page["total"], 2);
    assert_eq!(
        page["items"],
        json!([{"id":format!("w{area}"),"name":"West"}])
    );
    let towns = get(
        &app,
        &admin,
        &format!("{districts}&districtId=d{area}&q=town"),
    )
    .await;
    assert_eq!(towns["total"], 1);
    assert_eq!(towns["items"][0]["id"], format!("a{area}"));
    for path in [
        format!("{districts}&districtId=d{other}"),
        format!("{QUEUE}?stateId={area}&districtId=d{other}"),
        format!("{QUEUE}?stateId={area}&districtId=d{area}&locationId=c{area}"),
    ] {
        assert_eq!(
            api(&app, &admin, "GET", &path, Value::Null).await.0,
            400,
            "{path}"
        );
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn legacy_service_cities_only_resolve_to_unique_master_places() {
    let (state, app) = fixture().await;
    let (_, admin) = staff(&state, "OPERATOR", "businesses").await;
    let (owner, _) = user(&state).await;
    let area = region(&state).await;
    // "Town" occurs in both districts, so neither should get it by name alone.
    sqlx::query(
        r#"WITH coverage AS (
              INSERT INTO cities (name,state,lat,lng)
              VALUES ('Town',$1,10,76),('Village',$1,11,77) RETURNING id,name
           )
           INSERT INTO businesses ("ownerId",name,type,location,"cityId")
           SELECT $2,name,'RENTAL','Street',id FROM coverage"#,
    )
    .bind(&area)
    .bind(owner)
    .execute(&state.db)
    .await
    .unwrap();
    let path = format!("{QUEUE}?stateId={area}&districtId=");
    let east = get(&app, &admin, &format!("{path}d{area}")).await;
    assert_eq!(east["total"], 1);
    assert_eq!(east["items"][0]["cityName"], "Village");
    assert_eq!(
        get(&app, &admin, &format!("{path}w{area}")).await["total"],
        0
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn verification_catalogue_groups_registration_codes_even_before_first_use() {
    let (state, app) = fixture().await;
    let (_, admin) = staff(&state, "OPERATOR", "businesses").await;
    let options = get(&app, &admin, OPTIONS).await;
    let types = &options["businessTypes"];
    assert_eq!(types.as_array().unwrap().len(), 4);
    let categories = options["categories"].as_array().unwrap();
    for (kind, codes) in [
        ("SERVICE", "HALL,PHOTOGRAPHY,DECORATION,CATERING,MAKEUP"),
        ("HIRING", "HIRING"),
        ("RENTAL", "EQUIPMENT,CARS,TRAVELLERS"),
        (
            "SHOP",
            "JEWELLERY,TEXTILES,ELECTRONICS,FURNITURE,OPTICALS,FITNESS,DENTAL,\
             MEDICAL,PAINT,HARDWARE,STUDY ABROAD,TAILORING,LABS",
        ),
    ] {
        assert!(find(types, kind)["name"].is_string());
        for id in codes.split(',') {
            assert_eq!(
                categories
                    .iter()
                    .filter(|c| c["id"] == id && c["businessType"] == kind)
                    .count(),
                1,
                "{kind}/{id} in {categories:?}"
            );
        }
    }
    for query in ["businessType=UNKNOWN", "categoryIds=CATERING,"] {
        let path = format!("{QUEUE}?{query}");
        assert_eq!(api(&app, &admin, "GET", &path, Value::Null).await.0, 400);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn verification_filters_by_stored_type_and_distinct_registration_not_inventory_count() {
    let (state, app) = fixture().await;
    let (_, admin) = staff(&state, "OPERATOR", "businesses").await;
    let (owner, _) = user(&state).await;
    let area = region(&state).await;
    let town = format!("a{area}");
    // Service arrays, legacy specialty values, registrations without a subtype,
    // and a fleet with two different vehicles in the same category.
    sqlx::query(
        r#"WITH registrations AS (
             INSERT INTO businesses ("ownerId","locationId",location,name,type,specialty,"eventServices","deletedAt")
             SELECT $1,$2,'Street',name,kind::businesses_type_enum,specialty,services::jsonb,
                    CASE WHEN name='Removed' THEN now() END
             FROM (VALUES
               ('Salon','SERVICE',NULL,'["MAKEUP","MAKEUP"]'),
               ('Lab','SHOP','Diagnostics & Labs','[]'),
               ('Employer','HIRING',NULL,'[]'),
               ('Uncategorized','RENTAL',NULL,'[]'),
               ('Tools','RENTAL','equipment','[]'),
               ('Car','RENTAL','car','[]'),
               ('Bus','RENTAL','traveller','[]'),
               ('Unspecified','RENTAL','vehicle','[]'),
               ('Fleet','RENTAL','vehicle','[]'),
               ('Removed','RENTAL','car','[]')
             ) AS data(name,kind,specialty,services)
             RETURNING id,name
           )
           INSERT INTO rental_items ("businessId","ownerId",name,"hourlyRate","rentalTerms")
           SELECT id,$1,model,100,jsonb_build_object('vehicleType',model)
           FROM registrations CROSS JOIN (VALUES ('suvs'),('sedans'),('tempo_travellers')) fleet(model)
           WHERE name='Fleet'"#,
    )
    .bind(owner)
    .bind(&town)
    .execute(&state.db)
    .await
    .unwrap();
    registration(&state, &town, "Study", "VERIFIED", Some("Study Abroad")).await;
    let path = format!("{QUEUE}?stateId={area}");
    let all = get(&app, &admin, &path).await;
    assert_eq!(all["counts"]["ALL"], 10);
    assert_eq!(all["total"], 10);
    for (filter, expected) in [
        (
            "businessType=RENTAL",
            "Bus,Car,Fleet,Tools,Uncategorized,Unspecified",
        ),
        ("businessType=RENTAL&categoryIds=VEHICLE", "Unspecified"),
        ("businessType=RENTAL&categoryIds=EQUIPMENT", "Tools"),
        ("businessType=RENTAL&categoryIds=CARS", "Car,Fleet"),
        ("businessType=RENTAL&categoryIds=TRAVELLERS", "Bus,Fleet"),
        (
            "businessType=RENTAL&categoryIds=CARS,TRAVELLERS",
            "Bus,Car,Fleet",
        ),
        (
            "businessType=SHOP&categoryIds=LABS,STUDY%20ABROAD",
            "Lab,Study",
        ),
        ("businessType=SERVICE&categoryIds=MAKEUP", "Salon"),
        ("businessType=HIRING&categoryIds=HIRING", "Employer"),
        ("businessType=HIRING&categoryIds=LABS", ""),
        ("categoryIds=UNREGISTERED_CATEGORY", ""),
    ] {
        let list = get(&app, &admin, &format!("{path}&{filter}")).await;
        let mut names: Vec<_> = list["items"]
            .as_array()
            .unwrap()
            .iter()
            .map(|row| row["name"].as_str().unwrap())
            .collect();
        names.sort_unstable();
        assert_eq!(names.join(","), expected, "{filter}");
        assert_eq!(list["total"], names.len());
        assert_eq!(list["counts"]["ALL"], names.len());
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn combined_filters_count_each_business_once_across_categories_and_pages() {
    let (state, app) = fixture().await;
    let (_, admin) = staff(&state, "OPERATOR", "businesses").await;
    let area = region(&state).await;
    let town = format!("a{area}");
    let category = format!("optical{area}");
    let label = format!("Optical shops {area}");
    sqlx::query("INSERT INTO master_entries (type,label,value) VALUES ('CATEGORY',$1,$2)")
        .bind(&label)
        .bind(&category)
        .execute(&state.db)
        .await
        .unwrap();
    let options = get(&app, &admin, OPTIONS).await;
    let optical = category.to_ascii_uppercase();
    assert_eq!(find(&options["categories"], &optical)["name"], label);

    let vendor = registration(&state, &town, "Atlas Events", "PENDING", None).await;
    for status in ["NEEDS_CHANGES", "VERIFIED", "REJECTED"] {
        registration(&state, &town, "Atlas Optics", status, Some(&category)).await;
    }
    // Each decoy differs from the selection by one filter.
    registration(&state, &town, "Unrelated", "VERIFIED", None).await;
    registration(&state, &town, "Atlas Books", "REJECTED", Some("Books")).await;
    registration(&state, &format!("b{area}"), "Atlas Events", "PENDING", None).await;
    let scope = format!("{QUEUE}?stateId={area}&districtId=d{area}&locationId={town}&q=atlas");
    let pending = get(&app, &admin, &format!("{scope}&status=PENDING")).await;
    assert_eq!(pending["total"], 1);
    let row = find(&pending["items"], &vendor);
    assert_eq!(row["stateName"], area);
    assert_eq!(row["districtName"], "East");
    assert_eq!(row["cityName"], "Town");
    let services = &row["categories"];
    assert_eq!(services.as_array().unwrap().len(), 2);
    for id in ["CATERING", "PHOTOGRAPHY"] {
        assert!(find(services, id)["name"].is_string());
    }
    let query = format!("{scope}&categoryIds={optical},CATERING,PHOTOGRAPHY");
    let expected = json!({"ALL":4,"PENDING":1,"NEEDS_CHANGES":1,"VERIFIED":1,"REJECTED":1});
    let mut seen = std::collections::HashSet::new();
    for page in [1, 2] {
        let list = get(&app, &admin, &format!("{query}&limit=2&page={page}")).await;
        assert_eq!(list["counts"], expected);
        assert_eq!(list["total"], 4);
        assert_eq!(list["page"], page);
        assert_eq!(list["limit"], 2);
        assert_eq!(list["items"].as_array().unwrap().len(), 2);
        for item in list["items"].as_array().unwrap() {
            assert!(seen.insert(item["id"].as_str().unwrap().to_owned()));
        }
    }
    assert!(seen.contains(&vendor));
    let filtered = get(&app, &admin, &format!("{query}&status=VERIFIED")).await;
    assert_eq!(filtered["counts"], expected);
    assert_eq!(filtered["total"], 1);
    assert_eq!(filtered["items"][0]["status"], "VERIFIED");
    assert_eq!(
        find(&filtered["items"][0]["categories"], &optical)["name"],
        label
    );
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn team_management_requires_super_admin_and_eligible_staff() {
    let (state, app) = fixture().await;
    let (_, admin) = staff(&state, "SUPER_ADMIN", "").await;
    let (manager_id, manager) = staff(&state, "OPERATOR", "businesses").await;
    let (reviewer_id, reviewer) = staff(&state, "OPERATOR", "business-verification").await;
    let (_, other) = staff(&state, "OPERATOR", "users").await;
    let (_, customer) = user(&state).await;
    for path in [QUEUE, OPTIONS, TEAMS] {
        for token in [&customer, &other] {
            assert_eq!(api(&app, token, "GET", path, Value::Null).await.0, 403);
        }
    }
    let name = format!("District team {reviewer_id}");
    let input = json!({"name":name,"isActive":true,"memberIds":[reviewer_id,reviewer_id]});
    for token in [&manager, &reviewer] {
        assert_eq!(api(&app, token, "GET", TEAMS, Value::Null).await.0, 403);
        assert_eq!(api(&app, token, "POST", TEAMS, input.clone()).await.0, 403);
    }
    let created = ok(&app, &admin, "POST", TEAMS, input.clone()).await;
    let team = created["id"].as_str().unwrap();
    assert_eq!(api(&app, &admin, "POST", TEAMS, input.clone()).await.0, 409);
    let mut invalid = input;
    invalid["memberIds"] = json!([manager_id]);
    let path = format!("{TEAMS}/{team}");
    assert_eq!(api(&app, &admin, "PUT", &path, invalid).await.0, 400);
    // Failed membership replacement must roll back without dropping existing access.
    let result = get(&app, &admin, TEAMS).await;
    assert_eq!(
        find(&result["teams"], team)["memberIds"],
        json!([reviewer_id])
    );
    assert!(find(&result["members"], &reviewer_id.to_string())["name"].is_string());
    let options = get(&app, &manager, OPTIONS).await;
    assert_eq!(find(&options["teams"], team)["name"], name);
    sqlx::query(r#"UPDATE admin_staff SET "isActive"=false WHERE id=$1"#)
        .bind(reviewer_id)
        .execute(&state.db)
        .await
        .unwrap();
    let roster = get(&app, &admin, TEAMS).await;
    assert_eq!(
        find(&roster["teams"], team)["memberIds"],
        json!([reviewer_id])
    );
    assert!(!roster["members"]
        .as_array()
        .unwrap()
        .iter()
        .any(|m| m["id"] == reviewer_id.to_string()));
    let options = get(&app, &manager, OPTIONS).await;
    assert_eq!(find(&options["teams"], team)["canAssign"], false);
}

async fn cannot_review(app: &Router, token: &str, id: &str) {
    let doc = format!("/businesses/{id}/verification-document");
    let status = format!("/businesses/admin/{id}/status");
    for (method, path, body) in [
        ("GET", doc, Value::Null),
        ("PATCH", status, json!({"status":"VERIFIED"})),
    ] {
        let (code, result) = api(app, token, method, &path, body).await;
        assert!(matches!(code, 403 | 404), "{path}: {code} {result}");
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn assignment_is_a_filtered_snapshot_and_limits_document_and_review_access() {
    let (state, app) = fixture().await;
    let (_, admin) = staff(&state, "SUPER_ADMIN", "").await;
    let (_, manager) = staff(&state, "OPERATOR", "businesses").await;
    let (member, reviewer) = staff(&state, "OPERATOR", "business-verification").await;
    let mut input = json!({"name":format!("Review {member}"),"memberIds":[member],"isActive":true});
    let created = ok(&app, &admin, "POST", TEAMS, input.clone()).await;
    let team = created["id"].as_str().unwrap();
    let area = region(&state).await;
    let town = format!("a{area}");
    let pending = registration(&state, &town, "Events", "PENDING", None).await;
    let changes = registration(&state, &town, "Events", "NEEDS_CHANGES", None).await;
    registration(&state, &town, "Events", "VERIFIED", None).await;
    registration(&state, &town, "Events", "REJECTED", None).await;
    registration(&state, &town, "Events Books", "PENDING", Some("Books")).await;
    registration(&state, &format!("b{area}"), "Events", "PENDING", None).await;
    let path = format!("{QUEUE}?stateId={area}");
    let list = get(&app, &manager, &path).await;
    assert_eq!(list["canAssign"], true);
    assert_eq!(list["canManageTeams"], false);
    let assignment = json!({"teamId":team,"filters":{
        "stateId":area,"districtId":format!("d{area}"),"locationId":town,
        "businessType":"SERVICE","categoryIds":["CATERING","PHOTOGRAPHY"]
    }});
    let unscoped = json!({"teamId":team,"filters":{}});
    assert_eq!(api(&app, &manager, "POST", ASSIGN, unscoped).await.0, 400);
    assert_eq!(
        api(&app, &reviewer, "POST", ASSIGN, assignment.clone())
            .await
            .0,
        403
    );
    let assigned = ok(&app, &manager, "POST", ASSIGN, assignment).await;
    assert_eq!(assigned["assigned"], 2);
    let late = registration(&state, &town, "Events", "PENDING", None).await;
    let assigned = get(&app, &admin, &format!("{path}&teamId={team}")).await;
    assert_eq!(assigned["canManageTeams"], true);
    assert_eq!(assigned["total"], 2);
    assert_eq!(find(&assigned["items"], &pending)["team"]["id"], team);
    let combined = format!(
        "{path}&districtId=d{area}&locationId={town}&businessType=SERVICE\
         &categoryIds=CATERING,PHOTOGRAPHY&teamId={team}&status=PENDING"
    );
    for search in ["events", &pending] {
        let result = get(&app, &manager, &format!("{combined}&q={search}")).await;
        assert_eq!(result["total"], 1);
        assert_eq!(result["items"][0]["id"], pending);
        assert_eq!(
            result["counts"]["ALL"],
            if search == "events" { 2 } else { 1 }
        );
    }
    let queue = get(&app, &reviewer, &path).await;
    assert_eq!(queue["canAssign"], false);
    assert_eq!(queue["total"], 2);
    let row = find(&queue["items"], &pending);
    assert_eq!(row["documentUrl"], "available");
    assert!(row["owner"].get("phoneNumber").is_none());
    assert!(row["owner"].get("id").is_none());
    assert_eq!(
        queue["counts"],
        json!({"ALL":2,"PENDING":1,"NEEDS_CHANGES":1,"VERIFIED":0,"REJECTED":0})
    );
    assert_eq!(
        api(&app, &reviewer, "GET", "/businesses/admin/all", Value::Null)
            .await
            .0,
        403
    );
    cannot_review(&app, &reviewer, &late).await;
    let doc = format!("/businesses/{pending}/verification-document");
    assert_eq!(get(&app, &reviewer, &doc).await, "contract-pdf");

    let unassign = json!({"teamId":null,"filters":{},"businessIds":[changes]});
    assert_eq!(
        ok(&app, &manager, "POST", ASSIGN, unassign).await["assigned"],
        1
    );
    cannot_review(&app, &reviewer, &changes).await;
    let unassigned = get(
        &app,
        &manager,
        &format!("{path}&teamId=unassigned&status=NEEDS_CHANGES"),
    )
    .await;
    assert_eq!(unassigned["items"][0]["id"], changes);
    let status = format!("/businesses/admin/{pending}/status");
    ok(
        &app,
        &reviewer,
        "PATCH",
        &status,
        json!({"status":"VERIFIED"}),
    )
    .await;
    let updated = get(&app, &manager, &path).await;
    assert_eq!(find(&updated["items"], &pending)["status"], "VERIFIED");

    let explicit = json!({"teamId":team,"filters":{},"businessIds":[late]});
    ok(&app, &manager, "POST", ASSIGN, explicit).await;
    let doc = format!("/businesses/{late}/verification-document");
    assert_eq!(get(&app, &reviewer, &doc).await, "contract-pdf");

    // A type is a valid assignment scope even without a state or any category.
    // Never silently broaden an invalid type to the complete queue.
    let shop = registration(&state, &town, &area, "PENDING", Some("Hardware")).await;
    registration(&state, &town, &area, "PENDING", None).await;
    let mut by_type = json!({"teamId": team, "filters":{"businessType":"UNKNOWN", "q":area}});
    assert_eq!(
        api(&app, &manager, "POST", ASSIGN, by_type.clone()).await.0,
        400
    );
    by_type["filters"]["businessType"] = json!("SHOP");
    assert_eq!(
        ok(&app, &manager, "POST", ASSIGN, by_type).await["assigned"],
        1
    );
    let scoped = get(&app, &reviewer, &format!("{path}&q={area}")).await;
    assert_eq!(scoped["total"], 1);
    assert_eq!(scoped["items"][0]["id"], shop);
    input["isActive"] = json!(false);
    ok(&app, &admin, "PUT", &format!("{TEAMS}/{team}"), input).await;
    cannot_review(&app, &reviewer, &late).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn ownership_transfer_revokes_previous_verification_assignment() {
    let case = super::ownership_transfer::Case::for_type("SERVICE").await;
    let path = case.ready().await;
    sqlx::query(
        "WITH team AS (INSERT INTO verification_teams (name) VALUES (gen_random_uuid()::text) RETURNING id)
         INSERT INTO business_verification_assignments (business_id, team_id, assigned_by)
         SELECT $1, id, 'admin' FROM team",
    )
    .bind(case.business)
    .execute(&case.state.db)
    .await
    .unwrap();
    ok(&case.app, &case.recipient.token, "POST", &path, json!({})).await;
    let assigned: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT FROM business_verification_assignments WHERE business_id=$1)",
    )
    .bind(case.business)
    .fetch_one(&case.state.db)
    .await
    .unwrap();
    assert!(!assigned);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL business and hall schemas"]
async fn hall_management_unlocks_only_after_admin_approval() {
    let (state, app) = fixture().await;
    let (_, owner) = user(&state).await;
    let (_, other) = user(&state).await;
    let (_, admin) = staff(&state, "OPERATOR", "businesses").await;
    let registration = ok(
        &app,
        &owner,
        "POST",
        "/businesses",
        json!({"name":"Town Hall","address":"Kochi","type":"SERVICE","serviceType":"HALL"}),
    )
    .await;
    let id = registration["id"].as_str().unwrap();
    super::service_subscriptions::paid(&state, Uuid::parse_str(id).unwrap(), "STARTER").await;
    let base = format!("/businesses/{id}");
    let review = format!("/businesses/admin/{id}/status");
    let reason = "Correct the registered business name";
    assert_eq!(registration["status"], "PENDING");
    for path in [
        "venue",
        "halls",
        "hall-enquiries",
        "operators",
        "operator-schedule",
    ] {
        let (code, body) = api(&app, &owner, "GET", &format!("{base}/{path}"), Value::Null).await;
        assert_eq!(code, 403, "{path}: {body}");
    }
    let initialized: bool = sqlx::query_scalar(
        r#"SELECT EXISTS (SELECT FROM business_hall_venue WHERE "businessId"=$1)"#,
    )
    .bind(Uuid::parse_str(id).unwrap())
    .fetch_one(&state.db)
    .await
    .unwrap();
    assert!(!initialized);
    assert_eq!(
        api(&app, &owner, "PATCH", &review, json!({"status":"VERIFIED"}))
            .await
            .0,
        403
    );
    assert_eq!(
        api(
            &app,
            &admin,
            "PATCH",
            &review,
            json!({"status":"REJECTED","reviewNote":"  "})
        )
        .await
        .0,
        400
    );

    for (decision, name) in [
        ("REJECTED", "Town Convention Hall"),
        ("NEEDS_CHANGES", "Kochi Convention Hall"),
    ] {
        let correction = json!({"name":name,"resubmitVerification":true});
        assert_eq!(
            api(&app, &owner, "PATCH", &base, correction.clone())
                .await
                .0,
            403
        );
        ok(
            &app,
            &admin,
            "PATCH",
            &review,
            json!({"status":decision,"reviewNote":reason}),
        )
        .await;
        for invalid in [
            json!({"resubmitVerification":true,"name":false}),
            json!({"resubmitVerification":true,"status":"VERIFIED"}),
            json!({"resubmitVerification":true,"eventServices":["PHOTOGRAPHY"]}),
        ] {
            assert_eq!(api(&app, &owner, "PATCH", &base, invalid).await.0, 400);
        }
        let rejected = get(&app, &owner, &base).await;
        assert_eq!(rejected["status"], decision);
        assert_eq!(rejected["hiringProfile"]["reviewNote"], reason);
        assert_eq!(
            api(&app, &other, "PATCH", &base, correction.clone())
                .await
                .0,
            404
        );
        if decision == "REJECTED" {
            // A new registration can use the released slot. Resubmission must
            // neither exceed the plan limit nor partially save the correction.
            let replacement = ok(
                &app,
                &owner,
                "POST",
                "/businesses",
                json!({"name":"Another venue","address":"Kochi","serviceType":"HALL"}),
            )
            .await;
            assert_eq!(
                api(&app, &owner, "PATCH", &base, correction.clone())
                    .await
                    .0,
                409
            );
            assert_eq!(get(&app, &owner, &base).await["name"], registration["name"]);
            let path = format!("/businesses/{}", replacement["id"].as_str().unwrap());
            ok(&app, &owner, "DELETE", &path, Value::Null).await;
        }
        let pending = ok(&app, &owner, "PATCH", &base, correction.clone()).await;
        assert_eq!(pending["name"], correction["name"]);
        assert_eq!(pending["status"], "PENDING");
        assert!(pending["hiringProfile"]["reviewNote"].is_null());
        assert_eq!(
            api(&app, &owner, "GET", &format!("{base}/venue"), Value::Null)
                .await
                .0,
            403
        );
    }
    ok(&app, &admin, "PATCH", &review, json!({"status":"VERIFIED"})).await;
    // The same owner token can initialize a fresh venue immediately.
    let halls = format!("{base}/halls");
    assert_eq!(get(&app, &owner, &halls).await, json!([]));
    get(&app, &owner, &format!("{base}/venue")).await;
    let created = ok(&app, &owner, "POST", &halls, json!({"name":"Main"})).await;
    let calendar = format!(
        "halls/{}/calendar?from=2030-01-01T00:00:00Z&to=2030-02-01T00:00:00Z",
        created["id"].as_str().unwrap()
    );
    for path in ["venue", "halls", &calendar, "hall-enquiries"] {
        let url = format!("{base}/{path}");
        get(&app, &owner, &url).await;
        let (code, body) = api(&app, &other, "GET", &url, Value::Null).await;
        assert_eq!(code, 403, "{url}: {body}");
    }
}
