//! Real HTTP handlers and SQL, using only the disposable contract database.
use super::{api, fixture, json, user, AppState, Router, Uuid, Value};

const TRANSFERS: &str = "/businesses/ownership-transfers";

pub(super) struct Account {
    pub(super) id: Uuid,
    pub(super) token: String,
    pub(super) phone: String,
}

async fn account(state: &AppState) -> Account {
    let (id, token) = user(state).await;
    let phone = format!("9{:09}", id.as_u128() % 1_000_000_000);
    sqlx::query(r#"UPDATE users SET "phoneNumber"=$2,"isVerified"=true WHERE id=$1"#)
        .bind(id)
        .bind(format!("+91{phone}"))
        .execute(&state.db)
        .await
        .unwrap();
    Account { id, token, phone }
}

pub(super) struct Case {
    pub(super) state: AppState,
    pub(super) app: Router,
    pub(super) owner: Account,
    pub(super) recipient: Account,
    pub(super) business: Uuid,
}

impl Case {
    pub(super) async fn for_type(kind: &str) -> Self {
        let (mut state, _) = fixture().await;
        state.config.allow_otp_echo = true;
        let app = crate::routes::api_router().with_state(state.clone());
        let owner = account(&state).await;
        let recipient = account(&state).await;
        let business = sqlx::query_scalar::<_, Uuid>(
            r#"INSERT INTO businesses ("ownerId",name,location,type,"serviceType",status)
               VALUES ($1,'Contract business','Kochi',$2::text::businesses_type_enum,
                  CASE WHEN $2::text='SERVICE' THEN 'HALL'::businesses_servicetype_enum END,
                  'VERIFIED') RETURNING id"#,
        )
        .bind(owner.id)
        .bind(kind)
        .fetch_one(&state.db)
        .await
        .unwrap();
        Self {
            state,
            app,
            owner,
            recipient,
            business,
        }
    }

    pub(super) async fn ready(&self) -> String {
        let (id, otp) = self.start().await;
        self.verify(id, &otp).await;
        self.post(
            &self.recipient,
            &format!("{TRANSFERS}/{id}/accept"),
            json!({}),
        )
        .await;
        self.advance_hold(id).await;
        format!("{TRANSFERS}/{id}/complete")
    }

    async fn advance_hold(&self, id: Uuid) {
        sqlx::query(r#"UPDATE business_ownership_transfers SET "holdUntil"=NOW()-INTERVAL '1 minute' WHERE id=$1"#)
            .bind(id).execute(&self.state.db).await.unwrap();
    }

    async fn post(&self, actor: &Account, path: &str, body: Value) -> Value {
        let (status, result) = api(&self.app, &actor.token, "POST", path, body).await;
        assert_eq!(status, 200, "{path}: {result}");
        result
    }

    async fn reject(&self, actor: &Account, path: &str, body: Value) {
        let (status, _) = api(&self.app, &actor.token, "POST", path, body).await;
        assert!((400..500).contains(&status), "{path}: {status}");
    }

    async fn history(&self, actor: &Account) -> Vec<Value> {
        let path = format!("{TRANSFERS}?businessId={}", self.business);
        let (status, page) = api(&self.app, &actor.token, "GET", &path, Value::Null).await;
        assert_eq!(status, 200, "{page}");
        assert_eq!(page["hasMore"], false);
        let raw = page.to_string();
        for private in [
            "testOtp",
            "otpHash",
            &self.owner.phone,
            &self.recipient.phone,
        ] {
            assert!(
                !raw.contains(private),
                "Sensitive transfer data returned by the list"
            );
        }
        page["items"].as_array().unwrap().clone()
    }

    fn start_url(&self) -> String {
        format!("/businesses/{}/transfer", self.business)
    }

    async fn start(&self) -> (Uuid, String) {
        let row = self
            .post(
                &self.owner,
                &self.start_url(),
                json!({"phone":self.recipient.phone}),
            )
            .await;
        assert_eq!(row["status"], "PENDING_OTP");
        let otp = row["testOtp"].as_str().expect("isolated test OTP");
        assert_eq!(otp.len(), 6);
        assert!(otp.bytes().all(|c| c.is_ascii_digit()));
        (
            Uuid::parse_str(row["id"].as_str().unwrap()).unwrap(),
            otp.to_owned(),
        )
    }

    async fn verify(&self, id: Uuid, otp: &str) {
        let verified = self
            .post(
                &self.owner,
                &format!("{TRANSFERS}/{id}/verify"),
                json!({"otp":otp}),
            )
            .await;
        assert_eq!(verified["status"], "PENDING_ACCEPTANCE");
        let cleared: bool = sqlx::query_scalar(
            r#"SELECT "otpHash" IS NULL FROM business_ownership_transfers WHERE id=$1"#,
        )
        .bind(id)
        .fetch_one(&self.state.db)
        .await
        .unwrap();
        assert!(cleared, "Consumed challenge must be erased");
    }

    async fn current_owner(&self) -> Uuid {
        sqlx::query_scalar(r#"SELECT "ownerId" FROM businesses WHERE id=$1"#)
            .bind(self.business)
            .fetch_one(&self.state.db)
            .await
            .unwrap()
    }

    async fn notification_counts(&self) -> (i64, i64) {
        sqlx::query_as(
            r#"SELECT count(*) FILTER (WHERE user_id=$1), count(*) FILTER (WHERE user_id=$2)
               FROM user_notifications WHERE kind='business_transfer' AND user_id IN ($1,$2)"#,
        )
        .bind(self.owner.id)
        .bind(self.recipient.id)
        .fetch_one(&self.state.db)
        .await
        .unwrap()
    }

    async fn audit(&self) -> Vec<(String, Uuid)> {
        sqlx::query_as(
            r#"SELECT e.action,e."actorId" FROM business_ownership_transfer_events e
               JOIN business_ownership_transfers t ON t.id=e."transferId"
               WHERE t."businessId"=$1 ORDER BY e."createdAt""#,
        )
        .bind(self.business)
        .fetch_all(&self.state.db)
        .await
        .unwrap()
    }
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL transfer schema"]
async fn ownership_transfer_rechecks_recipient_service_capacity_at_completion() {
    let c = Case::for_type("SERVICE").await;
    let complete = c.ready().await;
    // The recipient fills the last slot during the hold. Leave shared plan settings untouched.
    let grant = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO platform_plan_grants (id,user_id,family,tier,plan_code,capacity,valid_until)
           VALUES ($1,$2,'SERVICE','STANDARD','service_standard',1,NOW()+INTERVAL '7 days')"#,
    )
    .bind(grant)
    .bind(c.recipient.id)
    .execute(&c.state.db)
    .await
    .unwrap();
    sqlx::query(
        r#"INSERT INTO businesses ("ownerId",name,location,type,"serviceType",status)
           VALUES ($1,'Recipient venue','Kochi','SERVICE','HALL','VERIFIED')"#,
    )
    .bind(c.recipient.id)
    .execute(&c.state.db)
    .await
    .unwrap();
    let before = c.audit().await;
    c.reject(&c.recipient, &complete, json!({})).await;
    assert_eq!(c.current_owner().await, c.owner.id);
    assert_eq!(c.history(&c.recipient).await[0]["status"], "HOLD");
    assert_eq!(c.audit().await, before);
    assert_eq!(c.notification_counts().await, (1, 1));

    sqlx::query("UPDATE platform_plan_grants SET capacity=2 WHERE id=$1")
        .bind(grant)
        .execute(&c.state.db)
        .await
        .unwrap();
    c.post(&c.recipient, &complete, json!({})).await;
    assert_eq!(c.current_owner().await, c.recipient.id);
    assert_eq!(c.audit().await.len(), before.len() + 1);
    assert_eq!(c.notification_counts().await, (2, 2));
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL transfer schema"]
async fn ownership_transfer_concurrent_completion_records_and_notifies_once() {
    let c = Case::for_type("SHOP").await;
    let (id, otp) = c.start().await;
    let base = format!("{TRANSFERS}/{id}");
    assert_eq!(c.notification_counts().await, (0, 0));
    c.verify(id, &otp).await;
    assert_eq!(c.notification_counts().await, (0, 1));
    c.post(&c.recipient, &format!("{base}/accept"), json!({}))
        .await;
    assert_eq!(c.notification_counts().await, (1, 1));
    c.advance_hold(id).await;

    let url = format!("{base}/complete");
    let (a, b) = tokio::join!(
        api(&c.app, &c.recipient.token, "POST", &url, json!({})),
        api(&c.app, &c.recipient.token, "POST", &url, json!({}))
    );
    let (winner, loser) = if a.0 == 200 { (a, b) } else { (b, a) };
    assert_eq!(winner.0, 200, "{winner:?} {loser:?}");
    assert_eq!(winner.1["status"], "COMPLETED");
    assert!((400..500).contains(&loser.0), "{loser:?}");
    assert_eq!(c.current_owner().await, c.recipient.id);
    assert_eq!(
        c.audit().await,
        vec![
            ("STARTED".to_owned(), c.owner.id),
            ("PENDING_ACCEPTANCE".to_owned(), c.owner.id),
            ("HOLD".to_owned(), c.recipient.id),
            ("COMPLETED".to_owned(), c.recipient.id),
        ]
    );
    assert_eq!(c.notification_counts().await, (2, 2));
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL transfer schema"]
async fn ownership_transfer_enforces_identity_hold_and_one_time_handover() {
    let c = Case::for_type("SERVICE").await;
    let staff = account(&c.state).await;
    let unit = format!("/businesses/{}", c.business);
    let unrelated: Uuid = sqlx::query_scalar(
        r#"INSERT INTO businesses ("ownerId",name,location,type,status)
           VALUES ($1,'Separate shop','Kochi','SHOP','VERIFIED') RETURNING id"#,
    )
    .bind(c.owner.id)
    .fetch_one(&c.state.db)
    .await
    .unwrap();
    super::shop_subscriptions::paid(&c.state, unrelated, "STARTER").await;
    super::service_subscriptions::paid(&c.state, c.business, "STARTER").await;
    sqlx::query(
        r#"INSERT INTO business_operators ("businessId","userId",role,status)
           VALUES ($1,$2,'MANAGER','ACTIVE'),($3,$2,'CASHIER','ACTIVE'),($1,$4,'OPERATOR','INVITED')"#,
    ).bind(c.business).bind(staff.id).bind(unrelated).bind(c.recipient.id).execute(&c.state.db).await.unwrap();
    sqlx::query(
        r#"WITH hall AS (INSERT INTO business_halls ("businessId","hallNumber",name)
                          VALUES ($1,1,'Main hall') RETURNING id)
           INSERT INTO business_hall_operators ("hallId","userId") SELECT id,$2 FROM hall"#,
    )
    .bind(c.business)
    .bind(staff.id)
    .execute(&c.state.db)
    .await
    .unwrap();

    c.reject(&staff, &c.start_url(), json!({"phone":c.recipient.phone}))
        .await;
    c.reject(&c.owner, &c.start_url(), json!({"phone":c.owner.phone}))
        .await;
    let (id, otp) = c.start().await;
    let base = format!("{TRANSFERS}/{id}");
    let verify = format!("{base}/verify");
    let accept = format!("{base}/accept");
    let complete = format!("{base}/complete");
    c.reject(&c.owner, &c.start_url(), json!({"phone":staff.phone}))
        .await;
    assert!(c.history(&c.recipient).await.is_empty());
    c.reject(&c.recipient, &accept, json!({})).await;
    c.reject(&staff, &verify, json!({"otp":otp})).await;
    let wrong = if otp == "111111" { "222222" } else { "111111" };
    c.reject(&c.owner, &verify, json!({"otp":wrong})).await;
    let attempts: i32 =
        sqlx::query_scalar(r#"SELECT "otpAttempts" FROM business_ownership_transfers WHERE id=$1"#)
            .bind(id)
            .fetch_one(&c.state.db)
            .await
            .unwrap();
    assert_eq!(attempts, 1);
    c.verify(id, &otp).await;
    c.reject(&c.owner, &verify, json!({"otp":otp})).await;
    assert!(c.history(&staff).await.is_empty());
    assert_eq!(c.history(&c.recipient).await[0]["direction"], "INCOMING");
    c.reject(&staff, &accept, json!({})).await;
    c.reject(&c.owner, &accept, json!({})).await;
    let accepted = c.post(&c.recipient, &accept, json!({})).await;
    assert_eq!(accepted["status"], "HOLD");
    assert_eq!(accepted["canComplete"], false);
    let seconds: i64 = sqlx::query_scalar(
        r#"SELECT EXTRACT(EPOCH FROM ("holdUntil"-NOW()))::bigint FROM business_ownership_transfers WHERE id=$1"#,
    ).bind(id).fetch_one(&c.state.db).await.unwrap();
    assert!((86340..=86401).contains(&seconds));
    c.reject(&c.recipient, &complete, json!({})).await;
    assert_eq!(c.current_owner().await, c.owner.id);
    c.advance_hold(id).await;
    assert_eq!(c.history(&c.recipient).await[0]["canComplete"], true);
    c.reject(&staff, &complete, json!({})).await;
    c.reject(&c.owner, &complete, json!({})).await;
    assert_eq!(
        c.post(&c.recipient, &complete, json!({})).await["status"],
        "COMPLETED"
    );
    c.reject(&c.recipient, &complete, json!({})).await;
    c.reject(&c.owner, &format!("{base}/cancel"), json!({}))
        .await;
    assert_eq!(c.current_owner().await, c.recipient.id);
    let former = api(
        &c.app,
        &c.owner.token,
        "PATCH",
        &unit,
        json!({"description":"stale owner"}),
    )
    .await
    .0;
    assert!((400..500).contains(&former));
    assert_eq!(
        api(
            &c.app,
            &c.recipient.token,
            "PATCH",
            &unit,
            json!({"description":"new owner"})
        )
        .await
        .0,
        200
    );
    let (status, rows) = api(
        &c.app,
        &staff.token,
        "GET",
        "/businesses/my-operator-access",
        Value::Null,
    )
    .await;
    assert_eq!(status, 200);
    assert_eq!(rows.as_array().unwrap().len(), 1);
    assert_eq!(rows[0]["businessId"], json!(unrelated));
    let remaining: i64 = sqlx::query_scalar(
        r#"SELECT count(*) FROM business_operators WHERE "businessId"=$1 AND status IN ('ACTIVE','INVITED')"#,
    ).bind(c.business).fetch_one(&c.state.db).await.unwrap();
    assert_eq!(remaining, 0);
    assert_eq!(c.history(&c.owner).await[0]["status"], "COMPLETED");
    assert_eq!(c.history(&c.recipient).await[0]["status"], "COMPLETED");
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL transfer schema"]
async fn ownership_transfer_terminal_states_prevent_completion() {
    for terminal in ["DECLINED", "CANCELLED", "EXPIRED"] {
        let c = Case::for_type("SHOP").await;
        let (id, otp) = c.start().await;
        c.verify(id, &otp).await;
        let base = format!("{TRANSFERS}/{id}");
        let accept = format!("{base}/accept");
        match terminal {
            "DECLINED" => {
                c.post(&c.recipient, &format!("{base}/decline"), json!({}))
                    .await;
            }
            "CANCELLED" => {
                c.post(&c.recipient, &accept, json!({})).await;
                c.post(&c.owner, &format!("{base}/cancel"), json!({})).await;
            }
            _ => {
                sqlx::query(r#"UPDATE business_ownership_transfers SET "expiresAt"=NOW()-INTERVAL '1 minute' WHERE id=$1"#)
                    .bind(id).execute(&c.state.db).await.unwrap();
            }
        }
        c.reject(&c.recipient, &accept, json!({})).await;
        c.reject(&c.recipient, &format!("{base}/complete"), json!({}))
            .await;
        assert_eq!(c.current_owner().await, c.owner.id);
        assert_eq!(c.history(&c.owner).await[0]["status"], terminal);
    }
}

#[tokio::test]
#[ignore = "Requires isolated PostgreSQL transfer schema"]
async fn ownership_transfer_otp_limits_and_resend_are_persistent() {
    let c = Case::for_type("SHOP").await;
    let mut unavailable = c.state.clone();
    unavailable.config.allow_otp_echo = false;
    let no_sms = crate::routes::api_router().with_state(unavailable);
    let (status, response) = api(
        &no_sms,
        &c.owner.token,
        "POST",
        &c.start_url(),
        json!({"phone":c.recipient.phone}),
    )
    .await;
    assert_eq!(status, 503);
    assert!(response.get("testOtp").is_none());
    assert!(c.history(&c.owner).await.is_empty());

    let (id, otp) = c.start().await;
    let base = format!("{TRANSFERS}/{id}");
    let verify = format!("{base}/verify");
    let resend = format!("{base}/resend");
    c.reject(&c.recipient, &resend, json!({})).await;
    c.reject(&c.owner, &resend, json!({})).await;
    let wrong = if otp == "111111" { "222222" } else { "111111" };
    for _ in 0..5 {
        c.reject(&c.owner, &verify, json!({"otp":wrong})).await;
    }
    c.reject(&c.owner, &verify, json!({"otp":otp})).await;
    let age_send = || async {
        sqlx::query(r#"UPDATE business_ownership_transfers SET "otpSentAt"=NOW()-INTERVAL '6 minutes' WHERE id=$1"#)
            .bind(id).execute(&c.state.db).await.unwrap();
    };
    age_send().await;
    let second = c.post(&c.owner, &resend, json!({})).await;
    age_send().await;
    sqlx::query(r#"UPDATE business_ownership_transfers SET "otpExpiresAt"=NOW()-INTERVAL '1 minute' WHERE id=$1"#)
        .bind(id).execute(&c.state.db).await.unwrap();
    c.reject(&c.owner, &verify, json!({"otp":second["testOtp"]}))
        .await;
    let third = c.post(&c.owner, &resend, json!({})).await;
    age_send().await;
    c.reject(&c.owner, &resend, json!({})).await;
    c.verify(id, third["testOtp"].as_str().unwrap()).await;
    c.reject(&c.owner, &resend, json!({})).await;
}
