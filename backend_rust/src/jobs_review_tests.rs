use super::*;

#[tokio::test]
#[ignore = "Requires the isolated board, matching and hiring PostgreSQL schema"]
async fn catalogue_links_are_enforced_on_jobs_estimates_and_saved_preferences() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (_, seeker) = user(&state).await;
    sqlx::query(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status)
           VALUES ($1,'Catalogue employer','Kochi','HIRING','VERIFIED')"#,
    )
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    let role = Uuid::new_v4().to_string();
    let other = Uuid::new_v4().to_string();
    for sql in [
        "INSERT INTO hiring_sectors (id,label) VALUES ($1,$1),($2,$2)",
        "INSERT INTO hiring_positions (id,label) VALUES ($1,$1),($2,$2)",
        r#"INSERT INTO hiring_sector_positions ("sectorId","positionId") VALUES ($1,$1),($2,$2)"#,
        "INSERT INTO hiring_skills (id,label) VALUES ($1,$1),($2,$2)",
        r#"INSERT INTO hiring_position_skills ("positionId","skillId") VALUES ($1,$1),($2,$2)"#,
    ] {
        sqlx::query(sql)
            .bind(&role)
            .bind(&other)
            .execute(&state.db)
            .await
            .unwrap();
    }
    let post = json!({
        "title":role,"description":"Test listing","sectorId":role,"positionId":role,
        "skillIds":[role],"requiredSkills":[role,"Custom skill"],"workMode":"REMOTE"
    });
    let jobs = "/hiring/jobs";
    for (key, invalid) in [
        ("sectorId", json!(other)),
        ("positionId", Value::Null),
        ("skillIds", json!([other])),
        ("skillIds", json!([42])),
    ] {
        let mut changed = post.clone();
        changed[key] = invalid;
        let (status, response) = api(&app, &owner, "POST", jobs, changed).await;
        assert_eq!(status, 400, "{key}: {response}");
    }
    let (status, saved) = api(&app, &owner, "POST", jobs, post.clone()).await;
    assert_eq!(status, 200, "{saved}");
    for key in ["sectorId", "positionId", "skillIds", "requiredSkills"] {
        assert_eq!(saved[key], post[key]);
    }
    let prefs = "/hiring/match/preferences";
    let preference = json!({
        "jobType":role,"sectorId":role,"positionId":role,
        "skillIds":[role],"skills":[role],"expectedSalary":20000
    });
    let (status, profile) = api(&app, &seeker, "POST", prefs, preference).await;
    assert_eq!(status, 200, "{profile}");
    let path = format!("{prefs}/{}", profile["id"].as_str().unwrap());
    let estimate =
        format!("/hiring/match/estimate?sectorId={role}&positionId={role}&skillIds={role}");
    assert_eq!(
        api(&app, &owner, "GET", &estimate, Value::Null).await.0,
        200
    );
    sqlx::query(r#"UPDATE hiring_position_skills SET "isActive"=false WHERE "positionId"=$1"#)
        .bind(&role)
        .execute(&state.db)
        .await
        .unwrap();
    // A cached count cannot hide a disabled link. Prior profiles must still be editable.
    assert_eq!(
        api(&app, &owner, "GET", &estimate, Value::Null).await.0,
        400
    );
    assert_eq!(api(&app, &owner, "POST", jobs, post).await.0, 400);
    let (status, updated) = api(
        &app,
        &seeker,
        "PATCH",
        &path,
        json!({"expectedSalary":22000}),
    )
    .await;
    assert_eq!(status, 200, "{updated}");
    assert_eq!(updated["skillIds"], json!([role]));
    let (status, _) = api(&app, &seeker, "PATCH", &path, json!({"skillIds":[other]})).await;
    assert_eq!(status, 400);
    sqlx::query(r#"UPDATE hiring_sectors SET "isActive"=false WHERE id=$1"#)
        .bind(&role)
        .execute(&state.db)
        .await
        .unwrap();
    let by_position = format!("/hiring/match/estimate?positionId={role}");
    assert_eq!(
        api(&app, &owner, "GET", &by_position, Value::Null).await.0,
        400
    );
}

#[tokio::test]
#[ignore = "Requires the isolated board, matching and hiring PostgreSQL schema"]
async fn board_uses_ranked_places_and_radius_before_paging_and_for_candidates() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (uid, seeker) = user(&state).await;
    let role = format!("Board-{owner_id}");
    let first = format!("{uid}-first");
    let second = format!("{uid}-second");
    let outside = format!("{uid}-outside");
    sqlx::query(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status)
        VALUES ($1,'Board','Kochi','HIRING','VERIFIED')"#,
    )
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng) VALUES
        ($1,'PLACE','First','Kerala',10,76), ($2,'PLACE','Second','Kerala',12,76),
        ($3,'PLACE','Outside','Kerala',12.3,76)"#,
    )
    .bind(&first)
    .bind(&second)
    .bind(&outside)
    .execute(&state.db)
    .await
    .unwrap();
    for query in [
        "INSERT INTO hiring_sectors (id,label) VALUES ($1,'Sector')",
        "INSERT INTO hiring_positions (id,label) VALUES ($1,'Position')",
        r#"INSERT INTO hiring_sector_positions ("sectorId","positionId") VALUES ($1,$1)"#,
        "INSERT INTO hiring_languages (id,label) VALUES ($1,'Language')",
    ] {
        sqlx::query(query)
            .bind(&role)
            .execute(&state.db)
            .await
            .unwrap();
    }
    let mut details = json!({"profileName":"Driver","workMode":"ONSITE","travelRadiusKm":5,
        "locations":[{"id":first,"label":"First"},{"id":second,"label":"Second"}]});
    let prefs = "/hiring/match/preferences";
    let (status, saved) = api(&app,&seeker,"POST",prefs,json!({
        "jobType":role,"sectorId":role,"positionId":role,"employmentType":"FT",
        "languageIds":[role],"expectedSalary":850,"expectedSalaryPeriod":"DAILY","seekerDetails":details
    })).await;
    assert_eq!(status, 200, "{saved}");
    let pref_path = format!("{prefs}/{}", saved["id"].as_str().unwrap());
    // Simulate a stale talent projection saved before radius synchronization.
    let affected = sqlx::query(
        r#"UPDATE talent_profiles SET "travelRadiusKm"=25
        WHERE "userId"=$1 AND "travelRadiusKm"=5"#,
    )
    .bind(uid)
    .execute(&state.db)
    .await
    .unwrap()
    .rows_affected();
    assert_eq!(affected, 1);

    let mut jobs = Vec::new();
    for (name, fields) in [
        ("First", json!({"lat":10.03,"lng":76,"salaryMin":850})),
        ("Second", json!({"locationId":second,"salaryMax":1100})),
        ("Outside", json!({"locationId":outside})),
        ("Pin", json!({"locationId":first,"lat":10.12,"lng":76})),
    ] {
        let mut post = json!({"title":format!("{role} {name}"),"description":"Test listing",
            "jobType":"Full Time","positionId":role,"workMode":"ONSITE","workSchedule":"DAY","salaryPeriod":"DAILY"});
        post.as_object_mut()
            .unwrap()
            .extend(fields.as_object().unwrap().clone());
        let (status, created) = api(&app, &owner, "POST", "/hiring/jobs", post).await;
        assert_eq!(status, 200, "{created}");
        jobs.push(created);
    }
    let path = format!("/hiring/jobs/matched?category={role}&workSchedule=DAY&limit=1");
    for (params, index, total) in [
        ("sort=best", 0, 2),
        ("sort=best&page=2", 1, 2),
        ("sort=nearby", 1, 2),
        ("payMin=1000", 1, 1),
    ] {
        let (status, result) = api(
            &app,
            &seeker,
            "GET",
            &format!("{path}&{params}"),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{result}");
        assert_eq!(result["total"], total, "{result}");
        let item = &result["items"][0];
        assert_eq!(item["id"], jobs[index]["id"], "{result}");
        let (min, max) = if index == 0 {
            (Some(850.0), None)
        } else {
            (None, Some(1100.0))
        };
        for row in [item, &jobs[index]] {
            assert_eq!(row["salaryMin"], json!(min), "{row}");
            assert_eq!(row["salaryMax"], json!(max), "{row}");
        }
    }
    let job_path = |i: usize| format!("/hiring/jobs/{}", jobs[i]["id"].as_str().unwrap());
    let (status, detail) = api(&app, &seeker, "GET", &job_path(1), Value::Null).await;
    assert_eq!(status, 200, "{detail}");
    assert_eq!(
        detail["match"]["distanceKm"].as_f64(),
        Some(0.0),
        "{detail}"
    );
    assert!(detail["salaryMin"].is_null());
    assert_eq!(detail["salaryMax"].as_f64(), Some(1100.0));
    for (index, eligible) in [(1, true), (2, false), (3, false)] {
        let (status, matches) = api(
            &app,
            &owner,
            "GET",
            &format!("{}/matches", job_path(index)),
            Value::Null,
        )
        .await;
        assert_eq!(status, 200, "{matches}");
        let candidate = matches["items"]
            .as_array()
            .unwrap()
            .iter()
            .find(|c| c["candidateId"] == json!(uid));
        assert_eq!(candidate.is_some(), eligible, "{matches}");
        if let Some(candidate) = candidate {
            assert_eq!(candidate["expectedSalaryPeriod"], "DAILY");
            assert_eq!(candidate["expectedSalary"].as_f64(), Some(850.0));
        }
    }

    // Smart Hiring uses the same preferences but a separate SQL matcher.
    sqlx::query(r#"UPDATE users SET "jobMatchingDetails"=$2 WHERE id=$1"#)
        .bind(uid)
        .bind(json!({"consentAt":"2026-01-01","integrityAcceptedAt":"2026-01-01","languageIds":[role]}))
        .execute(&state.db).await.unwrap();
    let estimate = |place: &str, salary: i32| {
        format!(
        "/hiring/match/estimate?positionId={role}&salary={salary}&salaryPeriod=DAILY&locationId={place}"
    )
    };
    for (place, expected) in [(&first, 1), (&second, 1), (&outside, 0)] {
        let (status, result) = api(&app, &owner, "GET", &estimate(place, 1100), Value::Null).await;
        assert_eq!(status, 200, "{result}");
        assert_eq!(result["estimated"], expected, "{result}");
    }

    details["travelRadiusKm"] = json!(50);
    let (status, updated) = api(
        &app,
        &seeker,
        "PATCH",
        &pref_path,
        json!({"seekerDetails":details}),
    )
    .await;
    assert_eq!(status, 200, "{updated}");
    let (status, result) = api(&app, &seeker, "GET", &path, Value::Null).await;
    assert_eq!(status, 200, "{result}");
    assert_eq!(result["total"], 4, "{result}");
    // Use a separate cache key to test the expanded radius immediately.
    let (status, result) = api(&app, &owner, "GET", &estimate(&outside, 1101), Value::Null).await;
    assert_eq!(status, 200, "{result}");
    assert_eq!(result["estimated"], 1, "{result}");
    let (status, profile) = api(&app, &seeker, "GET", "/talent/profile", Value::Null).await;
    assert_eq!(status, 200, "{profile}");
    assert_eq!(profile["travelRadiusKm"].as_f64(), Some(50.0), "{profile}");
    assert_eq!(profile["preferredLocations"], json!(["First", "Second"]));
    assert_eq!(profile["expectedSalaryPeriod"], "DAILY");
    sqlx::query(r#"UPDATE job_posts SET "isActive"=false WHERE "employerId"=$1"#)
        .bind(owner_id)
        .execute(&state.db)
        .await
        .unwrap();
}
