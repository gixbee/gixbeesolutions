use super::{
    AppError, AppResult, AppState, AuthUser, Json, Path, Row, State, Uuid, OFFER_OPEN,
    PENDING_PROFILE_MATCH, SAME_EMPLOYER,
};
use chrono::{DateTime, Utc};
use serde_json::{json, Value};

pub(super) async fn save(
    State(state): State<AppState>,
    user: AuthUser,
    Path(request_id): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let candidate = Uuid::parse_str(&user.user_id)?;
    let mut tx = state.db.begin().await?;
    let offer = sqlx::query(&format!(
        r#"SELECT hi.id, hi."savedOfferUntil", hr."jobType",
                  ({OFFER_OPEN}) AS open,
                  LEAST(hr."createdAt"+INTERVAL '24 hours', hr."deadlineAt") AS "saveUntil"
           FROM hiring_interests hi JOIN {} ON hr.id=hi."requestId"
           WHERE hi."requestId"=$1 AND hi."candidateId"=$2
             AND {SAME_EMPLOYER} AND {PENDING_PROFILE_MATCH}
             AND NOT user_access_blocked(hr."employerId",'hire_service')
           FOR UPDATE OF hi"#,
        super::eligible_requests()
    ))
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

#[cfg(test)]
pub(crate) async fn offer_is_current(state: &AppState, payload: &Value) -> AppResult<bool> {
    Ok(delivery_deadline(state, payload, false).await?.is_some())
}

#[cfg(test)]
pub(crate) async fn reminder_is_current(state: &AppState, payload: &Value) -> AppResult<bool> {
    Ok(delivery_deadline(state, payload, true).await?.is_some())
}

// Both initial pushes and reminders can sit in the outbox after a switch
// changed. Only the preference attached to this offer may authorize a send.
pub(crate) async fn delivery_deadline(
    state: &AppState,
    payload: &Value,
    reminder: bool,
) -> AppResult<Option<DateTime<Utc>>> {
    let key = |value: &Value| -> AppResult<Uuid> {
        let raw = value
            .as_str()
            .ok_or_else(|| AppError::BadRequest("Invalid job alert".into()))?;
        Ok(Uuid::parse_str(raw)?)
    };
    Ok(sqlx::query_scalar(&format!(
        r#"SELECT LEAST(hr."deadlineAt", hr."createdAt"+INTERVAL '24 hours',
                        CASE WHEN $3::uuid IS NOT NULL THEN hi."savedOfferUntil" END)
             FROM hiring_interests hi JOIN {} ON hr.id=hi."requestId"
             WHERE hi."requestId"=$1 AND hi."candidateId"=$2
               AND {SAME_EMPLOYER} AND {PENDING_PROFILE_MATCH}
               AND NOT user_access_blocked(hr."employerId",'hire_service')
               AND ($3::uuid IS NULL OR (hi.id=$3 AND hi."savedOfferReminderId"=$4 AND hi."savedOfferUntil">NOW()))
               AND {OFFER_OPEN}"#, super::eligible_requests()
    ))
    .bind(key(&payload["data"]["requestId"])?)
    .bind(key(&payload["userId"])?)
    .bind(reminder.then(|| key(&payload["interestId"])).transpose()?)
    .bind(reminder.then(|| key(&payload["eventId"])).transpose()?)
    .fetch_optional(&state.db)
    .await?)
}
