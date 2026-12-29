use super::{api, json, ownership_transfer::Case, user, Uuid};

async fn complete(case: &Case, path: &str, expected: u16) {
    let (status, result) = api(&case.app, &case.recipient.token, "POST", path, json!({})).await;
    assert_eq!(status, expected, "{result}");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL business and event schema"]
async fn service_handover_waits_only_for_the_recipients_own_live_offer() {
    let c = Case::for_type("SERVICE").await;
    let (customer, _) = user(&c.state).await;
    let path = c.ready().await;
    let quote: Uuid = sqlx::query_scalar(
        r#"WITH plans AS (
             INSERT INTO event_plans ("customerId","eventType","startTime","endTime","guestCount",location,services)
             SELECT who,'Wedding',NOW()+INTERVAL '3 days',NOW()+INTERVAL '4 days',60,'Kochi','["HALL"]'
             FROM unnest(ARRAY[$1::uuid,$2::uuid]) AS who RETURNING id,"customerId"
           ), quotes AS (
             INSERT INTO event_quotes ("planId","businessId","serviceType",amount,inclusions,
               "cancellationTerms",status,"expiresAt")
             SELECT id,$3,'HALL',1000,'Hall','Full refund','OFFERED',NOW()+INTERVAL '1 day'
             FROM plans RETURNING id,"planId"
           ) SELECT q.id FROM quotes q JOIN plans p ON p.id=q."planId" WHERE p."customerId"=$1"#,
    )
    .bind(c.recipient.id)
    .bind(customer)
    .bind(c.business)
    .fetch_one(&c.state.db)
    .await
    .unwrap();
    complete(&c, &path, 409).await;
    let (status, result) = api(
        &c.app,
        &c.recipient.token,
        "POST",
        &format!("/events/quotes/{quote}/decline"),
        json!({}),
    )
    .await;
    assert_eq!(status, 200, "{result}");
    complete(&c, &path, 200).await;
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL business and shop schema"]
async fn shop_handover_prevents_redeeming_the_new_owners_coupon_only() {
    let c = Case::for_type("SHOP").await;
    super::shop_subscriptions::paid(&c.state, c.business, "STARTER").await;
    let (buyer, customer) = user(&c.state).await;
    super::shop_subscriptions::buy_coins(&c.state, c.recipient.id).await;
    super::shop_subscriptions::buy_coins(&c.state, buyer).await;
    let (staff, cashier) = user(&c.state).await;
    let offer: Uuid = sqlx::query_scalar(
        r#"INSERT INTO shop_offers ("businessId",kind,title,code,category,"claimMode")
           VALUES ($1,'NORMAL','Promotion','CLAIM','Retail','CLAIM') RETURNING id"#,
    )
    .bind(c.business)
    .fetch_one(&c.state.db)
    .await
    .unwrap();
    let token = &c.recipient.token;
    let claim = format!("/businesses/shop-offers/{offer}/claim");
    let (status, own) = api(&c.app, token, "POST", &claim, json!({"acceptCoins":2})).await;
    assert_eq!(status, 200, "{own}");
    assert_eq!(own["status"], "ACTIVE");
    let (status, other) = api(&c.app, &customer, "POST", &claim, json!({"acceptCoins":2})).await;
    assert_eq!(status, 200, "{other}");
    let path = c.ready().await;
    // Ownership must not invalidate an incoming owner's paid coupon without a
    // refund. Resolve it through the original shop owner before retrying.
    complete(&c, &path, 409).await;
    let shop = format!("/businesses/{}", c.business);
    let claims = format!("{shop}/offer-claims");
    let cancel = format!("{claims}/{}/cancel", own["id"].as_str().unwrap());
    let (status, refund) = api(
        &c.app,
        &c.owner.token,
        "POST",
        &cancel,
        json!({"reason":"other"}),
    )
    .await;
    assert_eq!(status, 200, "{refund}");
    assert_eq!(refund["coinsRefunded"], 2);
    complete(&c, &path, 200).await;
    for url in ["/businesses/shop-offer-claims", &claims] {
        let (status, list) = api(&c.app, token, "GET", url, json!(null)).await;
        assert_eq!(status, 200, "{list}");
        assert!(list
            .as_array()
            .unwrap()
            .iter()
            .any(|row| row["id"] == own["id"]
                && row["status"] == "CANCELLED"
                && row["coinsRefunded"] == 2));
    }
    let redeem = format!("{claims}/{}/redeem", own["id"].as_str().unwrap());
    assert_eq!(api(&c.app, token, "POST", &redeem, json!({})).await.0, 409);
    sqlx::query(
        r#"INSERT INTO business_operators ("businessId","userId",role,status)
           VALUES ($1,$2,'CASHIER','ACTIVE')"#,
    )
    .bind(c.business)
    .bind(staff)
    .execute(&c.state.db)
    .await
    .unwrap();
    let redeem = format!("{shop}/operator-redemptions");
    for (coupon, expected) in [(own, 409), (other, 200)] {
        let body = json!({"code":coupon["code"]});
        let (status, result) = api(&c.app, &cashier, "POST", &redeem, body).await;
        assert_eq!(status, expected, "{result}");
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL business and rental schema"]
async fn rental_handover_waits_for_holds_and_refunds_and_moves_only_linked_stock() {
    let c = Case::for_type("RENTAL").await;
    let (renter, _) = user(&c.state).await;
    let db = &c.state.db;
    let item = Uuid::new_v4();
    let personal = Uuid::new_v4();
    sqlx::query(
        r#"INSERT INTO rental_items (id,"ownerId","businessId",name,"hourlyRate")
           VALUES ($1,$3,$4,'Business camera',20),($2,$3,NULL,'Personal camera',30)"#,
    )
    .bind(item)
    .bind(personal)
    .bind(c.owner.id)
    .bind(c.business)
    .execute(db)
    .await
    .unwrap();
    let path = c.ready().await;
    // A booking can arrive after the original owner has verified the transfer.
    let booking: Uuid = sqlx::query_scalar(
        r#"INSERT INTO rental_reservations
           ("itemId","renterId","startTime","endTime","totalPrice",status,"holdExpiresAt")
           VALUES ($1,$2,NOW(),NOW()+INTERVAL '1 day',100,'TEMP_HOLD',NOW()+INTERVAL '5 minutes')
           RETURNING id"#,
    )
    .bind(item)
    .bind(renter)
    .fetch_one(db)
    .await
    .unwrap();
    complete(&c, &path, 409).await;
    sqlx::query(
        r#"UPDATE rental_reservations SET status='CANCELLED',
           "priceBreakdown"='{"refundStatus":"REFUND_REQUIRED"}' WHERE id=$1"#,
    )
    .bind(booking)
    .execute(db)
    .await
    .unwrap();
    complete(&c, &path, 409).await;
    let owners = || async {
        sqlx::query_as::<_, (Uuid, Uuid, Uuid)>(
            r#"SELECT b."ownerId",i."ownerId",p."ownerId"
               FROM businesses b JOIN rental_items i ON i."businessId"=b.id
               CROSS JOIN rental_items p WHERE i.id=$1 AND p.id=$2"#,
        )
        .bind(item)
        .bind(personal)
        .fetch_one(db)
        .await
        .unwrap()
    };
    assert_eq!(owners().await, (c.owner.id, c.owner.id, c.owner.id));
    sqlx::query(
        r#"UPDATE rental_reservations SET "priceBreakdown"='{"refundStatus":"REFUNDED"}' WHERE id=$1"#,
    )
    .bind(booking)
    .execute(db)
    .await
    .unwrap();
    complete(&c, &path, 200).await;
    assert_eq!(owners().await, (c.recipient.id, c.recipient.id, c.owner.id));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL business and hiring schema"]
async fn hiring_handover_preserves_the_payer_and_closed_records_and_requires_verification() {
    let c = Case::for_type("HIRING").await;
    let db = &c.state.db;
    sqlx::query(
        r#"UPDATE businesses SET phone=$2,"documentUrl"='/uploads/old-owner.pdf',
           "hiringProfile"='{"employerKind":"DIRECT","industries":["IT"],"authorised":true,
             "roleInBusiness":"Owner","phoneVerified":true,"workEmail":"old@example.test",
             "registrationNumber":"private","documentName":"old-owner.pdf"}'
           WHERE id=$1"#,
    )
    .bind(c.business)
    .bind(&c.owner.phone)
    .execute(db)
    .await
    .unwrap();
    let path = c.ready().await;
    let order: Uuid = sqlx::query_scalar(
        r#"INSERT INTO payment_orders ("userId",amount,"razorpayOrderId",purpose,meta)
           VALUES ($1,99,$2,'HIRING_MATCH_FEE',jsonb_build_object('businessId',$3::uuid))
           RETURNING id"#,
    )
    .bind(c.owner.id)
    .bind(Uuid::new_v4().to_string())
    .bind(c.business)
    .fetch_one(db)
    .await
    .unwrap();
    complete(&c, &path, 409).await;
    sqlx::query(r#"UPDATE payment_orders SET status='CREDITED' WHERE id=$1"#)
        .bind(order)
        .execute(db)
        .await
        .unwrap();
    sqlx::query(
        r#"INSERT INTO hiring_requests
           ("businessId","employerId","jobType","feeAmount","paymentOrderId","deadlineAt",status)
           VALUES ($1,$2,'Technician',99,$3,NOW()+INTERVAL '1 hour','COLLECTING'),
                  ($1,$2,'Former role',0,NULL,NOW(),'CLOSED')"#,
    )
    .bind(c.business)
    .bind(c.owner.id)
    .bind(order)
    .execute(db)
    .await
    .unwrap();
    complete(&c, &path, 409).await;
    let request: Uuid = sqlx::query_scalar(
        r#"UPDATE hiring_requests SET status='DELIVERED',"noResponseCredit"=33
           WHERE "paymentOrderId"=$1 RETURNING id"#,
    )
    .bind(order)
    .fetch_one(db)
    .await
    .unwrap();
    // Legacy contact consent belongs to the original employer even after a transfer.
    let (candidate, _) = user(&c.state).await;
    sqlx::query(
        r#"INSERT INTO hiring_interests ("requestId","candidateId",response,progress)
           VALUES ($1,$2,'INTERESTED','{"contactShared":true}')"#,
    )
    .bind(request)
    .bind(candidate)
    .execute(db)
    .await
    .unwrap();
    sqlx::query(r#"UPDATE users SET "hiringCreditBalance"=33 WHERE id=$1"#)
        .bind(c.owner.id)
        .execute(db)
        .await
        .unwrap();
    sqlx::query(
        r#"INSERT INTO job_posts ("businessId","employerId",title,description,"isActive",status)
           VALUES ($1,$2,'Open','Current opening',true,'PUBLISHED'),
                  ($1,$2,'Closed','Former opening',false,'CLOSED')"#,
    )
    .bind(c.business)
    .bind(c.owner.id)
    .execute(db)
    .await
    .unwrap();
    complete(&c, &path, 200).await;
    let retained: bool = sqlx::query_scalar(
        r#"SELECT b."ownerId"=$3 AND b.status='NEEDS_CHANGES' AND b.phone IS NULL
             AND b."documentUrl" IS NULL AND b."hiringProfile" ? 'reviewNote'
             AND b."hiringProfile"-'reviewNote'='{"employerKind":"DIRECT","industries":["IT"]}'::jsonb
             AND (SELECT "userId"=$2 FROM payment_orders WHERE id=$4)
             AND (SELECT "hiringCreditBalance"=33 FROM users WHERE id=$2)
             AND (SELECT "hiringCreditBalance"=0 FROM users WHERE id=$3)
             AND (SELECT "employerId"=$3 FROM hiring_requests WHERE "paymentOrderId"=$4)
             AND (SELECT progress->>'sharedWith'=$2::uuid::text FROM hiring_interests
                  WHERE "requestId"=$5 AND "candidateId"=$6)
             AND (SELECT "employerId"=$2 FROM hiring_requests WHERE "businessId"=$1 AND status='CLOSED')
             AND (SELECT "employerId"=$3 FROM job_posts WHERE "businessId"=$1 AND "isActive")
             AND (SELECT "employerId"=$2 FROM job_posts WHERE "businessId"=$1 AND NOT "isActive")
           FROM businesses b WHERE b.id=$1"#,
    )
    .bind(c.business)
    .bind(c.owner.id)
    .bind(c.recipient.id)
    .bind(order)
    .bind(request)
    .bind(candidate)
    .fetch_one(db)
    .await
    .unwrap();
    assert!(retained);
    // Even when the new owner is approved, the old candidate list remains private.
    sqlx::query(r#"UPDATE businesses SET status='VERIFIED' WHERE id=$1"#)
        .bind(c.business)
        .execute(db)
        .await
        .unwrap();
    let (status, detail) = api(
        &c.app,
        &c.recipient.token,
        "GET",
        &format!("/hiring/match/requests/{request}"),
        json!(null),
    )
    .await;
    assert_eq!(status, 200, "{detail}");
    assert_eq!(detail["candidates"], json!([]));
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL business and event schema"]
async fn service_handover_requires_both_parties_to_acknowledge_a_refund() {
    let c = Case::for_type("SERVICE").await;
    let (customer, _) = user(&c.state).await;
    let path = c.ready().await;
    let quote: Uuid = sqlx::query_scalar(
        r#"WITH plan AS (
             INSERT INTO event_plans ("customerId","eventType","startTime","endTime","guestCount",location,services)
             VALUES ($1,'Wedding',NOW(),NOW()+INTERVAL '1 day',60,'Kochi','["HALL"]') RETURNING id
           ) INSERT INTO event_quotes ("planId","businessId","serviceType",amount,inclusions,
             "cancellationTerms",status,"expiresAt")
             SELECT id,$2,'HALL',1000,'Hall','Full refund','CONFIRMED',NOW()+INTERVAL '1 day'
             FROM plan RETURNING id"#,
    )
    .bind(customer)
    .bind(c.business)
    .fetch_one(&c.state.db)
    .await
    .unwrap();
    complete(&c, &path, 409).await;
    sqlx::query(
        r#"UPDATE event_quotes SET status='CANCELLED',"cancellationRefund"=100,
           "vendorRefundSentAt"=NOW() WHERE id=$1"#,
    )
    .bind(quote)
    .execute(&c.state.db)
    .await
    .unwrap();
    complete(&c, &path, 409).await;
    sqlx::query(r#"UPDATE event_quotes SET "customerRefundReceivedAt"=NOW() WHERE id=$1"#)
        .bind(quote)
        .execute(&c.state.db)
        .await
        .unwrap();
    complete(&c, &path, 200).await;
}
