use super::{AppError, AppResult, AppState, AuthUser, Json, Path, State, Uuid, OFFERS_HALL};
use serde_json::{json, Value};

const LISTABLE: &str = r#"h."listingActive" AND h."packageSaved" AND h."archivedAt" IS NULL
    AND b.status='VERIFIED'
    AND EXISTS(SELECT 1 FROM business_hall_package_revisions pr WHERE pr.id=h."packageRevisionId")"#;

pub(super) async fn list(
    State(state): State<AppState>,
    user: AuthUser,
) -> AppResult<Json<Vec<Value>>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let halls = sqlx::query_scalar(&format!(
        r#"SELECT jsonb_build_object('hallId',h.id,'available',visibility.listed)
               || CASE WHEN visibility.listed THEN jsonb_build_object(
                 'hallName',h.name,'businessName',b.name,'location',b.location,
                 'cityId',b."cityId",'coverImageUrl',h."coverImageUrl"
               ) ELSE '{{}}'::jsonb END AS data
               FROM saved_halls s JOIN business_halls h ON h.id=s."hallId"
               JOIN businesses b ON b.id=h."businessId"
               CROSS JOIN LATERAL (SELECT COALESCE(({OFFERS_HALL} AND {LISTABLE}),false) AS listed) visibility
               WHERE s."userId"=$1 ORDER BY s."savedAt" DESC,h.id"#,
    ))
    .bind(uid)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(halls))
}

pub(super) async fn save(
    State(state): State<AppState>,
    user: AuthUser,
    Path(hall): Path<Uuid>,
) -> AppResult<Json<Value>> {
    let uid = Uuid::parse_str(&user.user_id)?;
    let listed: bool = sqlx::query_scalar(&format!(
        r#"WITH visible AS (
               SELECT h.id FROM business_halls h JOIN businesses b ON b.id=h."businessId"
               WHERE h.id=$2 AND {OFFERS_HALL} AND ({LISTABLE})
           ), saved AS (
               INSERT INTO saved_halls ("userId","hallId") SELECT $1,id FROM visible
               ON CONFLICT ("userId","hallId") DO NOTHING
           )
           SELECT EXISTS(SELECT 1 FROM visible)"#,
    ))
    .bind(uid)
    .bind(hall)
    .fetch_one(&state.db)
    .await?;
    if !listed {
        return Err(AppError::NotFound("Hall is no longer listed".into()));
    }
    Ok(Json(json!({"saved": true})))
}

pub(super) async fn remove(
    State(state): State<AppState>,
    user: AuthUser,
    Path(hall): Path<Uuid>,
) -> AppResult<Json<Value>> {
    sqlx::query(r#"DELETE FROM saved_halls WHERE "userId"=$1 AND "hallId"=$2"#)
        .bind(Uuid::parse_str(&user.user_id)?)
        .bind(hall)
        .execute(&state.db)
        .await?;
    Ok(Json(json!({"saved": false})))
}
