use super::{AppError, AppResult, AppState, AuthUser, Json, Path, Row, State, Uuid};
use chrono::{DateTime, Utc};
use serde_json::{json, Value};

pub(super) async fn save(
    State(state): State<AppState>,
    user: AuthUser,
    Path(request_id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let candidate = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let offer = sqlx::query(
        r#"SELECT hi.id, hi."savedOfferUntil", hr."jobType",
                  (hr.status::text='COLLECTING' AND hr."deadlineAt">NOW()
                    AND hi.response::text='PENDING') AS open,
                  LEAST(NOW()+INTERVAL '24 hours', hr."deadlineAt") AS "saveUntil"
           FROM hiring_interests hi JOIN hiring_requests hr ON hr.id=hi."requestId"
           WHERE hi."requestId"=$1 AND hi."candidateId"=$2
           FOR UPDATE OF hi"#,
    )
    .bind(request_id)
    .bind(candidate)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("This alert was not sent to you".into()))?;
    if !offer.get::<bool, _>("open") {
        return Err(AppError::Conflict(
            "This opening is no longer accepting responses".into(),
        ));
    }
    if let Some(until) = offer
        .get::<Option<DateTime<Utc>>, _>("savedOfferUntil")
        .filter(|until| *until > Utc::now())
    {
        tx.commit().await?;
        return Ok(Json(json!({"savedUntil": until})));
    }
    let until: DateTime<Utc> = offer.get("saveUntil");
    let interest: Uuid = offer.get("id");
    let event_id = Uuid::new_v4();
    sqlx::query(r#"UPDATE hiring_interests SET "savedOfferUntil"=$2, "savedOfferReminderId"=$3 WHERE id=$1"#)
        .bind(interest).bind(until).bind(event_id).execute(&mut *tx).await?;
    let job_type: String = offer.get("jobType");
    sqlx::query(
        r#"INSERT INTO outbox_events (id,type,"aggregateId",payload,"availableAt")
           VALUES ($1,'hiring.saved_offer_reminder',$2,$3,
               $4::timestamptz - LEAST(INTERVAL '1 hour', ($4::timestamptz-NOW())/2))"#,
    )
    .bind(event_id)
    .bind(interest)
    .bind(json!({
        "userId": candidate,
        "interestId": interest,
        "title": "Saved job alert",
        "body": format!("The {job_type} opening is still accepting responses."),
        "data": {"type": "hiring_offer", "requestId": request_id},
    }))
    .bind(until)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(Json(json!({"savedUntil": until})))
}

pub(super) async fn remove(
    State(state): State<AppState>,
    user: AuthUser,
    Path(request_id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let candidate = Uuid::parse_str(&user.user_id)?;
    let cleared = sqlx::query(
        r#"UPDATE hiring_interests SET "savedOfferUntil"=NULL,"savedOfferReminderId"=NULL
           WHERE "requestId"=$1 AND "candidateId"=$2"#,
    )
    .bind(request_id)
    .bind(candidate)
    .execute(&state.db)
    .await?;
    if cleared.rows_affected() == 0 {
        return Err(AppError::NotFound("This alert was not sent to you".into()));
    }
    Ok(Json(json!({"savedUntil": null})))
}

pub(crate) async fn reminder_is_current(state: &AppState, payload: &Value) -> AppResult<bool> {
    let key = |field| {
        payload
            .get(field)
            .and_then(Value::as_str)
            .ok_or_else(|| AppError::BadRequest("Invalid saved alert reminder".into()))
            .and_then(|value| Ok(Uuid::parse_str(value)?))
    };
    Ok(sqlx::query_scalar(
        r#"SELECT EXISTS (
             SELECT 1 FROM hiring_interests hi JOIN hiring_requests hr ON hr.id=hi."requestId"
             WHERE hi.id=$1 AND hi."savedOfferReminderId"=$2 AND hi."candidateId"=$3
               AND hi."savedOfferUntil">NOW() AND hi.response::text='PENDING'
               AND hr.status::text='COLLECTING' AND hr."deadlineAt">NOW()
           )"#,
    )
    .bind(key("interestId")?)
    .bind(key("eventId")?)
    .bind(key("userId")?)
    .fetch_one(&state.db)
    .await?)
}
