use super::{api, fixture, json, user, AppState, Uuid, Value};

async fn hiring_unit(state: &AppState, owner: Uuid, candidate: Uuid) -> (Uuid, Uuid, Uuid) {
    let business = super::direct_employer(state, owner).await;
    let request: Uuid = sqlx::query_scalar(
        r#"INSERT INTO hiring_requests ("employerId","businessId","jobType","feeAmount","creditApplied","deadlineAt")
           VALUES ($1,$2,'Electrician',99,30,NOW()+INTERVAL '2 hours') RETURNING id"#,
    ).bind(owner).bind(business).fetch_one(&state.db).await.unwrap();
    let interest: Uuid = sqlx::query_scalar(
        r#"INSERT INTO hiring_interests ("requestId","candidateId",response,"respondedAt",progress)
           VALUES ($1,$2,'INTERESTED',NOW(),'{"stage":"CHATTING","contactShared":true}') RETURNING id"#,
    ).bind(request).bind(candidate).fetch_one(&state.db).await.unwrap();
    (business, request, interest)
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL business and hiring schema"]
async fn operator_hiring_is_scoped_redacted_reversible_and_revocable() {
    let (state, app) = fixture().await;
    let (owner_id, owner) = user(&state).await;
    let (other_owner, _) = user(&state).await;
    let (operator_id, operator) = user(&state).await;
    let (candidate, _) = user(&state).await;
    let (business, request, interest) = hiring_unit(&state, owner_id, candidate).await;
    let (other, other_request, other_interest) = hiring_unit(&state, other_owner, candidate).await;
    let board: Uuid = sqlx::query_scalar(
        r#"INSERT INTO job_posts ("businessId","employerId",title,description)
           VALUES ($1,$2,'Technician','Board role') RETURNING id"#,
    )
    .bind(business)
    .bind(owner_id)
    .fetch_one(&state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO job_applications ("jobPostId","applicantId",status,"coverLetter","resumeUrl","sharedWith")
           VALUES ($1,$2,'APPLIED','Private letter','private.pdf',$3)"#,
    )
    .bind(board)
    .bind(candidate)
    .bind(owner_id)
    .execute(&state.db)
    .await
    .unwrap();

    let base = format!("/businesses/{business}");
    let hiring = format!("{base}/operator-hiring");
    let candidates = format!("{hiring}/request/{request}");
    let shortlist = format!("{hiring}/shortlist/{interest}");
    let add = json!({"shortlisted":true,"revision":0});
    let (status, result) = api(
        &app,
        &owner,
        "POST",
        &format!("{base}/operators"),
        json!({"userId":operator_id,"role":"OPERATOR"}),
    )
    .await;
    assert_eq!(status, 200, "{result}");
    assert_eq!(
        api(&app, &operator, "GET", &hiring, Value::Null).await.0,
        403
    );
    let (status, result) = api(
        &app,
        &operator,
        "PATCH",
        &format!("{base}/operator-invitation"),
        json!({"accept":true}),
    )
    .await;
    assert_eq!(status, 200, "{result}");

    let (status, list) = api(&app, &operator, "GET", &hiring, Value::Null).await;
    assert_eq!(status, 200, "{list}");
    assert_eq!(list["items"].as_array().unwrap().len(), 2);
    assert!(list["items"]
        .as_array()
        .unwrap()
        .iter()
        .all(|item| item["count"] == 1 && item.get("fee").is_none()));
    let (status, rows) = api(&app, &operator, "GET", &candidates, Value::Null).await;
    assert_eq!(status, 200, "{rows}");
    let row = &rows["items"][0];
    assert_eq!(row["id"], json!(interest));
    assert_eq!(row["shortlistAction"], true);
    for key in [
        "phone",
        "email",
        "name",
        "candidateId",
        "resumeUrl",
        "progress",
    ] {
        assert!(row.get(key).is_none(), "{rows}");
    }
    let (status, rows) = api(
        &app,
        &operator,
        "GET",
        &format!("{hiring}/board/{board}"),
        Value::Null,
    )
    .await;
    assert_eq!(status, 200, "{rows}");
    assert_eq!(rows["items"][0]["status"], "APPLIED");
    assert!(rows["items"][0].get("shortlistAction").is_none());
    assert!(!rows.to_string().contains("private.pdf"));
    assert!(!rows.to_string().contains("Private letter"));

    // A valid assignment cannot be used with another business or its records.
    let unrelated = format!("/businesses/{other}/operator-hiring");
    assert_eq!(
        api(&app, &operator, "GET", &unrelated, Value::Null).await.0,
        403
    );
    let (_, rows) = api(
        &app,
        &operator,
        "GET",
        &format!("{hiring}/request/{other_request}"),
        Value::Null,
    )
    .await;
    assert_eq!(rows["items"], json!([]));
    assert_eq!(
        api(
            &app,
            &operator,
            "PATCH",
            &format!("{hiring}/shortlist/{other_interest}"),
            add.clone()
        )
        .await
        .0,
        404
    );
    let (status, result) = api(&app, &operator, "PATCH", &shortlist, add.clone()).await;
    assert_eq!(status, 200, "{result}");
    assert_eq!(result["revision"], 1);
    let (_, rows) = api(&app, &operator, "GET", &candidates, Value::Null).await;
    assert_eq!(rows["items"][0]["status"], "SHORTLISTED");
    assert_eq!(rows["items"][0]["shortlistAction"], false);
    assert_eq!(
        api(
            &app,
            &operator,
            "PATCH",
            &shortlist,
            json!({"shortlisted":false,"revision":0})
        )
        .await
        .0,
        409
    );
    let (status, result) = api(
        &app,
        &operator,
        "PATCH",
        &shortlist,
        json!({"shortlisted":false,"revision":1}),
    )
    .await;
    assert_eq!(status, 200, "{result}");
    let (decision, progress, revision): (String, Value, i32) =
        sqlx::query_as("SELECT decision::text,progress,revision FROM hiring_interests WHERE id=$1")
            .bind(interest)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(decision, "PENDING");
    assert_eq!(progress, json!({"stage":"CHATTING","contactShared":true}));
    assert_eq!(revision, 2);
    let alerts = sqlx::query_scalar::<_, String>(
        r#"SELECT payload->'data'->>'candidateStatus' FROM outbox_events
           WHERE "aggregateId"=$1 AND payload->'data'->>'applicationId'=$2
             AND payload->>'userId'=$3 ORDER BY "createdAt""#,
    )
    .bind(request)
    .bind(interest.to_string())
    .bind(candidate.to_string())
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(alerts, ["SHORTLISTED", "UNDER_REVIEW"]);

    let remove = format!("{base}/operators/{operator_id}");
    assert_eq!(
        api(&app, &owner, "DELETE", &remove, Value::Null).await.0,
        200
    );
    assert_eq!(
        api(&app, &operator, "GET", &candidates, Value::Null)
            .await
            .0,
        403
    );
    assert_eq!(
        api(
            &app,
            &operator,
            "PATCH",
            &shortlist,
            json!({"shortlisted":true,"revision":2})
        )
        .await
        .0,
        403
    );
}
