use super::{admin_dispatch::ok, api, direct_employer, fixture, json, user, Value};

fn assert_hidden(row: &Value) {
    assert_eq!(row["isWorkModeApplicable"], false, "{row}");
    assert!(row["workMode"].is_null());
    assert_eq!(row["workModes"], json!([]));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn employer_forms_follow_position_settings_on_create_and_edit() {
    let (state, app) = fixture().await;
    let (owner, token) = user(&state).await;
    let company = direct_employer(&state, owner).await;
    let key = owner.to_string();
    sqlx::query(
        r#"WITH s AS (INSERT INTO hiring_sectors (id,label) VALUES ($1,'Support') RETURNING id),
                p AS (INSERT INTO hiring_positions (id,label,is_work_mode_applicable)
                      VALUES ($1,'Field technician',FALSE) RETURNING id),
                q AS (INSERT INTO hiring_qualifications (id,label) VALUES ($1,'Certificate')),
                l AS (INSERT INTO hiring_locations (id,kind,name,"stateName",lat,lng)
                      VALUES ($1,'PLACE','Near','Kerala',10,76)),
                credit AS (UPDATE users SET "hiringCreditBalance"=49 WHERE id=$2)
           INSERT INTO hiring_sector_positions ("sectorId","positionId") SELECT s.id,p.id FROM s,p"#,
    )
    .bind(&key)
    .bind(owner)
    .execute(&state.db)
    .await
    .unwrap();
    let board = "/hiring/jobs";
    let requests = "/hiring/match/requests";
    let mut post = json!({
        "title":"Field technician", "description":"Service work", "jobType":"Full Time",
        "sectorId":key, "positionId":key, "businessId":company, "isWorkModeApplicable":true
    });
    let mut request = json!({
        "jobType":"Field technician", "sectorId":key, "positionId":key, "businessId":company,
        "salaryMin":15000,"salaryMax":22000, "qualificationId":key, "minimumMarksBps":5000,
        "workMode":"REMOTE", "workModes":["REMOTE"], "isWorkModeApplicable":true
    });
    // Stale remote input cannot waive the location when arrangements are disabled.
    for (path, body) in [(board, &mut post), (requests, &mut request)] {
        assert_eq!(api(&app, &token, "POST", path, body.clone()).await.0, 400);
        body["locationId"] = json!(key);
        body["location"] = json!("Near");
    }
    let mut checkout = request.clone();
    crate::matching::validate_new_request(&state, &mut checkout)
        .await
        .unwrap();
    assert_eq!(checkout["isWorkModeApplicable"], false);
    assert!(checkout.get("workMode").is_none() && checkout.get("workModes").is_none());
    let job = ok(&app, &token, "POST", board, post).await;
    let smart = ok(&app, &token, "POST", requests, request).await;
    let smart = &smart["request"];
    assert_hidden(&job);
    assert_hidden(smart);
    let job_path = format!("{board}/{}", job["id"].as_str().unwrap());
    let request_path = format!("{requests}/{}", smart["id"].as_str().unwrap());
    let board_edit = format!("{job_path}/work-modes");
    let stale = json!({"workModes":["STALE"],"workSchedules":["DAY","NIGHT"]});
    let edit = ok(&app, &token, "PATCH", &request_path, stale.clone()).await;
    assert_hidden(&edit);
    assert_eq!(edit["hiringTerms"]["workSchedules"], stale["workSchedules"]);
    assert_hidden(&ok(&app, &token, "PATCH", &board_edit, stale).await);

    for applicable in [true, false] {
        sqlx::query("UPDATE hiring_positions SET is_work_mode_applicable=$2 WHERE id=$1")
            .bind(&key)
            .bind(applicable)
            .execute(&state.db)
            .await
            .unwrap();
        for (edit, read) in [(&board_edit, &job_path), (&request_path, &request_path)] {
            if applicable {
                let invalid = json!({"workModes":[]});
                assert_eq!(api(&app, &token, "PATCH", edit, invalid).await.0, 400);
                let choices = json!({"workModes":["HYBRID","ONSITE"]});
                let saved = ok(&app, &token, "PATCH", edit, choices.clone()).await;
                assert_eq!(saved["isWorkModeApplicable"], true);
                assert_eq!(saved["workModes"], choices["workModes"]);
            } else {
                assert_hidden(&ok(&app, &token, "GET", read, Value::Null).await);
            }
        }
    }
}
