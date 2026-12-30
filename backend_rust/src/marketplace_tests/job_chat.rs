use super::{
    admin_dispatch::ok,
    api,
    availability::{create_profile, opening, ready_seeker},
    direct_employer,
    earn_hourly::admin,
    fixture, json, user, Uuid, Value,
};
use chrono::{DateTime, Duration, Utc};

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn job_messages_are_scoped_to_acceptance_and_blocks_are_mutual() {
    let (state, app) = fixture().await;
    let (candidate, token) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let (outsider_id, outsider) = user(&state).await;
    let company = direct_employer(&state, owner).await;
    let profile = create_profile(&state, &app, &token, "Electrical Engineer").await;
    sqlx::query(
        r#"UPDATE users SET name='Test Candidate 0000000000',
           "profileImageUrl"='/uploads/profile/avatar.png' WHERE id=$1"#,
    )
    .bind(candidate)
    .execute(&state.db)
    .await
    .unwrap();
    let mut chats = Vec::new();
    for _ in 0..2 {
        let job = opening(&state, company, candidate, profile, true).await;
        let chat: Uuid = sqlx::query_scalar(
            r#"SELECT id FROM hiring_interests
            WHERE "requestId"=$1 AND "candidateId"=$2"#,
        )
        .bind(job)
        .bind(candidate)
        .fetch_one(&state.db)
        .await
        .unwrap();
        let path = format!("/messages/jobs/{chat}");
        assert_eq!(api(&app, &token, "GET", &path, Value::Null).await.0, 404);
        ok(
            &app,
            &token,
            "POST",
            &format!("/hiring/match/offers/{job}/respond"),
            json!({"interested":true}),
        )
        .await;
        chats.push(chat);
        if chats.len() == 1 {
            super::offer_restriction::expire(&state, company).await;
        }
    }
    let chat = chats[0];
    let path = format!("/messages/jobs/{chat}");
    let other_path = format!("/messages/jobs/{}", chats[1]);
    let start: DateTime<Utc> =
        sqlx::query_scalar(r#"SELECT "respondedAt" FROM hiring_interests WHERE id=$1"#)
            .bind(chat)
            .fetch_one(&state.db)
            .await
            .unwrap();
    let view = ok(&app, &token, "GET", &path, Value::Null).await;
    assert_eq!(view["employerName"], "Contract Company");
    assert!(view["candidatePhotoUrl"].is_null());
    assert_eq!(view["verifiedEmployer"], true);
    assert_eq!(view["position"], "Electrical Engineer");
    assert_eq!(
        view["acceptedAt"]
            .as_str()
            .unwrap()
            .parse::<DateTime<Utc>>()
            .unwrap(),
        start
    );
    assert_eq!(
        view["deleteAt"]
            .as_str()
            .unwrap()
            .parse::<DateTime<Utc>>()
            .unwrap(),
        start + Duration::hours(2160)
    );
    assert_eq!(api(&app, &outsider, "GET", &path, Value::Null).await.0, 404);
    let delivery = format!("{path}/delivered");
    // A message associated with the wrong acceptance window cannot appear
    // in the thread or inbox and must not acquire a read receipt.
    let stale: Uuid = sqlx::query_scalar(
        r#"INSERT INTO messages ("senderId","recipientId","jobChatId",body,"createdAt")
        SELECT employer_id,candidate_id,id,'Before acceptance',accepted_at - interval '1 second'
        FROM job_chats WHERE id=$1 RETURNING id"#,
    )
    .bind(chat)
    .fetch_one(&state.db)
    .await
    .unwrap();
    let too_early = json!({"messageId":stale});
    assert_eq!(api(&app, &token, "POST", &delivery, too_early).await.0, 404);
    assert_eq!(
        ok(&app, &token, "GET", &path, Value::Null).await["messages"],
        json!([])
    );
    assert_eq!(
        ok(&app, &token, "GET", "/messages/conversations", Value::Null).await,
        json!([])
    );
    assert!(
        !sqlx::query_scalar::<_, bool>(r#"SELECT "isRead" FROM messages WHERE id=$1"#)
            .bind(stale)
            .fetch_one(&state.db)
            .await
            .unwrap()
    );
    let send = |dest: Uuid, id: Uuid| json!({"recipientId":dest,"jobChatId":id,"body":"Hello"});
    assert_eq!(
        api(&app, &token, "POST", "/messages", send(outsider_id, chat))
            .await
            .0,
        404
    );
    assert_eq!(
        api(
            &app,
            &token,
            "POST",
            "/messages",
            json!({"recipientId":owner,"body":"Unscoped"})
        )
        .await
        .0,
        403
    );
    let mut contact = send(owner, chat);
    contact["body"] = json!("Call me at 00000 00000");
    assert_eq!(
        api(&app, &token, "POST", "/messages", contact.clone())
            .await
            .0,
        400
    );
    contact["sharePhoneConfirmed"] = json!(true);
    ok(&app, &token, "POST", "/messages", contact).await;
    let sent = ok(&app, &employer, "POST", "/messages", send(candidate, chat)).await;
    assert_eq!(sent["isDelivered"], false);
    assert_eq!(sent["isRead"], false);
    let ack = json!({"messageId":sent["id"]});
    for denied in [&employer, &outsider] {
        assert_eq!(
            api(&app, denied, "POST", &delivery, ack.clone()).await.0,
            404
        );
    }
    let wrong_job = format!("{other_path}/delivered");
    assert_eq!(
        api(&app, &token, "POST", &wrong_job, ack.clone()).await.0,
        404
    );
    for changed in [true, false] {
        let receipt = ok(&app, &token, "POST", &delivery, ack.clone()).await;
        assert_eq!(receipt["updated"], changed);
    }
    let peer_view = ok(&app, &employer, "GET", &path, Value::Null).await;
    assert_eq!(
        peer_view["candidateName"],
        "Test Candidate [contact hidden]"
    );
    assert_eq!(
        peer_view["candidatePhotoUrl"],
        "/uploads/profile/avatar.png"
    );
    assert!(peer_view.get("candidatePhone").is_none());
    assert_eq!(view["acceptedAt"], peer_view["acceptedAt"]);
    assert_eq!(peer_view["messages"].as_array().unwrap().len(), 2);
    assert_eq!(peer_view["messages"][0]["isRead"], true);
    assert_eq!(peer_view["messages"][0]["isDelivered"], true);
    assert_eq!(peer_view["messages"][1]["isDelivered"], true);
    assert_eq!(peer_view["messages"][1]["isRead"], false);
    assert_eq!(view["deleteAt"], peer_view["deleteAt"]);
    assert_eq!(
        ok(&app, &token, "GET", &other_path, Value::Null).await["messages"],
        json!([])
    );
    assert_eq!(
        ok(
            &app,
            &token,
            "GET",
            &format!("/messages/thread/{owner}"),
            Value::Null
        )
        .await,
        json!([])
    );
    let inbox = ok(&app, &token, "GET", "/messages/conversations", Value::Null).await;
    assert_eq!(inbox[0]["jobChatId"], json!(chat));
    assert_eq!(inbox[0]["unread"], 1);
    assert!(inbox[0]["phoneNumber"].is_null());
    let opened = ok(&app, &token, "GET", &path, Value::Null).await;
    assert_eq!(opened["messages"][1]["isRead"], true);
    let late = ok(&app, &token, "POST", &delivery, ack.clone()).await;
    assert_eq!(late["updated"], false);
    let reopened = ok(&app, &employer, "GET", &path, Value::Null).await;
    assert_eq!(opened["messages"], reopened["messages"]);
    assert_eq!(reopened["deleteAt"], view["deleteAt"]);

    let block = format!("{path}/block");
    assert_eq!(
        api(&app, &outsider, "POST", &block, json!({"blocked":true}))
            .await
            .0,
        404
    );
    ok(&app, &token, "POST", &block, json!({"blocked":true})).await;
    assert_eq!(api(&app, &token, "POST", &delivery, ack).await.0, 404);
    let unchanged = ok(&app, &employer, "POST", &block, json!({"blocked":false})).await;
    assert_eq!(unchanged["blocked"], true);
    for (sender, recipient) in [(&token, owner), (&employer, candidate)] {
        for id in &chats {
            assert_eq!(
                api(&app, sender, "POST", "/messages", send(recipient, *id))
                    .await
                    .0,
                403
            );
        }
    }
    let report = format!("{path}/report");
    let data = json!({"reason":"SPAM","details":"Repeated unwanted messages"});
    assert_eq!(
        api(&app, &outsider, "POST", &report, data.clone()).await.0,
        404
    );
    for _ in 0..2 {
        ok(&app, &token, "POST", &report, data.clone()).await;
    }
    let reports: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM job_chat_reports WHERE chat_id=$1
        AND reporter_id=$2 AND reported_id=$3",
    )
    .bind(chat)
    .bind(candidate)
    .bind(owner)
    .fetch_all(&state.db)
    .await
    .unwrap();
    assert_eq!(reports.len(), 1);
    let queue = "/messages/admin/chat-reports";
    let staff = admin(&state, "STAFF", &["chat-reports"]);
    let other = admin(&state, "STAFF", &["users"]);
    for actor in [&staff, &other] {
        assert_eq!(api(&app, actor, "GET", &path, Value::Null).await.0, 403);
        assert_eq!(api(&app, actor, "POST", &report, data.clone()).await.0, 403);
    }
    assert_eq!(api(&app, &other, "GET", queue, Value::Null).await.0, 403);
    assert_eq!(api(&app, &token, "GET", queue, Value::Null).await.0, 403);
    let report_path = format!("{queue}/{}", reports[0]);
    let review = json!({"action":"MESSAGES","offset":0});
    let history = ok(&app, &staff, "POST", &report_path, review.clone()).await;
    assert_eq!(history["items"].as_array().unwrap().len(), 2);
    let privileged = admin(&state, "SUPER_ADMIN", &[]);
    let hold = json!({
        "action":"PRESERVE","reason":"Contract test","reference":"Test order",
        "until":Utc::now()+Duration::days(180)
    });
    assert_eq!(
        api(&app, &staff, "POST", &report_path, hold.clone())
            .await
            .0,
        403
    );
    ok(&app, &privileged, "POST", &report_path, hold).await;
    let detail = ok(
        &app,
        &privileged,
        "POST",
        &report_path,
        json!({"action":"VIEW"}),
    )
    .await;
    assert!(detail["hold"]["id"].is_string());
    assert_eq!(detail["deleteAt"], view["deleteAt"]);
    // The same trigger handles direct deletions and user FK cascades. Normal
    // readers never see an archived body even while preservation is active.
    sqlx::query(r#"DELETE FROM messages WHERE "jobChatId"=$1 AND "senderId"=$2"#)
        .bind(chat)
        .bind(candidate)
        .execute(&state.db)
        .await
        .unwrap();
    let retained: i64 =
        sqlx::query_scalar("SELECT count(*) FROM job_chat_preserved_messages WHERE chat_id=$1")
            .bind(chat)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(retained, 1);
    assert_eq!(
        ok(&app, &token, "GET", &path, Value::Null).await["messages"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    let release = json!({"action":"RELEASE","id":detail["hold"]["id"],"reason":"Order ended"});
    ok(&app, &privileged, "POST", &report_path, release).await;
    ok(
        &app,
        &staff,
        "POST",
        &report_path,
        json!({"action":"RESOLVED","note":"Reviewed"}),
    )
    .await;
    assert_eq!(api(&app, &staff, "POST", &report_path, review).await.0, 403);
    ok(&app, &token, "POST", &block, json!({"blocked":false})).await;
    ok(
        &app,
        &employer,
        "POST",
        "/messages",
        send(candidate, chats[1]),
    )
    .await;
    assert_eq!(
        ok(&app, &token, "GET", "/messages/conversations", Value::Null)
            .await
            .as_array()
            .unwrap()
            .len(),
        2
    );

    // An unrelated hiring relationship does not grant access to an
    // untagged booking chat when the booking module is restricted.
    sqlx::query(
        r#"INSERT INTO bookings ("customerId","operatorId",type,status,skill)
           VALUES ($1,$2,'INSTANT','ACCEPTED','Driver')"#,
    )
    .bind(candidate)
    .bind(owner)
    .execute(&state.db)
    .await
    .unwrap();
    let denied: Option<String> =
        sqlx::query_scalar("SELECT user_chat_restriction($1,$2,NULL,ARRAY['instant_help'])")
            .bind(candidate)
            .bind(owner)
            .fetch_one(&state.db)
            .await
            .unwrap();
    assert_eq!(denied.as_deref(), Some("instant_help"));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL contract schema"]
async fn expired_chats_are_inaccessible_before_sweep_and_holds_never_reopen_them() {
    let (state, app) = fixture().await;
    assert!(sqlx::query_scalar::<_,bool>(
        "SELECT job_chat_statutory_until('2027-05-12 23:59:59+05:30')='-infinity'::timestamptz
             AND job_chat_statutory_until('2027-05-13 00:00:00+05:30')='2028-05-13 00:00:00+05:30'::timestamptz"
    ).fetch_one(&state.db).await.unwrap());
    let (candidate, token) = ready_seeker(&state, &app).await;
    let (owner, employer) = user(&state).await;
    let company = direct_employer(&state, owner).await;
    let profile = create_profile(&state, &app, &token, "Electrical Engineer").await;
    let staff = admin(&state, "SUPER_ADMIN", &[]);
    for held in [false, true] {
        let job = opening(&state, company, candidate, profile, true).await;
        let chat:Uuid=sqlx::query_scalar(r#"UPDATE hiring_interests SET response='INTERESTED',
            "respondedAt"=now()-INTERVAL '2161 hours' WHERE "requestId"=$1 AND "candidateId"=$2 RETURNING id"#)
            .bind(job).bind(candidate).fetch_one(&state.db).await.unwrap();
        // Time fixtures use a pre-commencement message to test both kinds of
        // expiry independently of the date on which the suite runs.
        sqlx::query(r#"INSERT INTO messages ("senderId","recipientId","jobChatId",body,"createdAt")
            VALUES ($1,$2,$3,'Expired',LEAST(now()-INTERVAL '2 hours',TIMESTAMPTZ '2026-12-01 00:00:00Z'))"#)
            .bind(owner).bind(candidate).bind(chat).execute(&state.db).await.unwrap();
        let report: Uuid = sqlx::query_scalar(
            "INSERT INTO job_chat_reports
            (chat_id,reporter_id,reported_id,reason) VALUES ($1,$2,$3,'FRAUD') RETURNING id",
        )
        .bind(chat)
        .bind(candidate)
        .bind(owner)
        .fetch_one(&state.db)
        .await
        .unwrap();
        if held {
            sqlx::query(
                "INSERT INTO job_chat_preservations
                (report_id,authority_reference,reason,authorized_by,ends_at)
                VALUES ($1,'test order','preserve','test',now()+interval '2 days')",
            )
            .bind(report)
            .execute(&state.db)
            .await
            .unwrap();
        }
        let path = format!("/messages/jobs/{chat}");
        for actor in [&token, &employer] {
            assert_eq!(api(&app, actor, "GET", &path, Value::Null).await.0, 404);
            assert_eq!(
                ok(&app, actor, "GET", "/messages/conversations", Value::Null).await,
                json!([])
            );
        }
        assert_eq!(
            api(
                &app,
                &token,
                "POST",
                "/messages",
                json!({"recipientId":owner,"body":"Late","jobChatId":chat})
            )
            .await
            .0,
            403
        );
        let endpoint = format!("/messages/admin/chat-reports/{report}");
        assert_eq!(
            api(
                &app,
                &staff,
                "POST",
                &endpoint,
                json!({"action":"MESSAGES","offset":0})
            )
            .await
            .0,
            403
        );
        crate::messages::cleanup_job_chats(&state).await.unwrap();
        let counts: (i64, i64) = sqlx::query_as(
            r#"SELECT
            (SELECT count(*) FROM messages WHERE "jobChatId"=$1),
            (SELECT count(*) FROM job_chat_preserved_messages WHERE chat_id=$1)"#,
        )
        .bind(chat)
        .fetch_one(&state.db)
        .await
        .unwrap();
        assert_eq!(counts, (0, i64::from(held)));
        // A pair-wide block outlives the chat. Neither the peer nor an admin
        // can inspect or remove it on the blocker's behalf.
        sqlx::query("INSERT INTO job_chat_blocks(blocker_id,blocked_id) VALUES ($1,$2)")
            .bind(candidate)
            .bind(owner)
            .execute(&state.db)
            .await
            .unwrap();
        let blocks = "/messages/blocks";
        let remove = format!("{blocks}/{owner}");
        assert_eq!(api(&app, &staff, "GET", blocks, Value::Null).await.0, 403);
        assert_eq!(
            api(&app, &staff, "DELETE", &remove, Value::Null).await.0,
            403
        );
        assert_eq!(
            ok(&app, &employer, "GET", blocks, Value::Null).await,
            json!([])
        );
        ok(
            &app,
            &employer,
            "DELETE",
            &format!("{blocks}/{candidate}"),
            Value::Null,
        )
        .await;
        let mine = ok(&app, &token, "GET", blocks, Value::Null).await;
        assert_eq!(mine.as_array().unwrap().len(), 1);
        assert_eq!(mine[0].as_object().unwrap().len(), 3);
        assert_eq!(mine[0]["userId"], json!(owner));
        assert_eq!(mine[0]["name"], "Contract Company");
        assert!(mine[0]["blockedAt"].is_string());
        for _ in 0..2 {
            ok(&app, &token, "DELETE", &remove, Value::Null).await;
        }
        assert_eq!(
            ok(&app, &token, "GET", blocks, Value::Null).await,
            json!([])
        );
        assert_eq!(api(&app, &token, "GET", &path, Value::Null).await.0, 404);
        if held {
            sqlx::query(
                "UPDATE job_chat_preservations SET released_at=now(),released_by='test',
                release_reason='Order ended' WHERE report_id=$1",
            )
            .bind(report)
            .execute(&state.db)
            .await
            .unwrap();
            crate::messages::cleanup_job_chats(&state).await.unwrap();
            assert!(!sqlx::query_scalar::<_, bool>(
                "SELECT EXISTS(SELECT FROM job_chat_preserved_messages WHERE chat_id=$1)"
            )
            .bind(chat)
            .fetch_one(&state.db)
            .await
            .unwrap());
        }
    }
}
