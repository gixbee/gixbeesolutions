//! Read-only Shop and Service subscription reporting for staff with Businesses access.
use axum::{
    extract::{Path, Query, State},
    routing::get,
    Extension, Json, Router,
};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::{
    error::{AppError, AppResult},
    middleware::auth::{require_admin_page, AuthUser},
    state::AppState,
};

#[derive(Clone, Copy)]
enum Report {
    Shop,
    Service,
}

impl Report {
    fn kind(self) -> &'static str {
        match self {
            Self::Shop => "SHOP",
            Self::Service => "SERVICE",
        }
    }
    fn summary(self) -> &'static str {
        match self {
            Self::Shop => SHOP_SUMMARY,
            Self::Service => SERVICE_SUMMARY,
        }
    }
}

pub(super) fn routes() -> Router<AppState> {
    Router::new()
        .route(
            "/admin/shop-subscriptions",
            get(list).layer(Extension(Report::Shop)),
        )
        .route(
            "/admin/shop-subscriptions/{id}",
            get(detail).layer(Extension(Report::Shop)),
        )
        .route(
            "/admin/service-subscriptions",
            get(list).layer(Extension(Report::Service)),
        )
        .route(
            "/admin/service-subscriptions/{id}",
            get(detail).layer(Extension(Report::Service)),
        )
}

const PAGE_SIZE: usize = 25;

#[derive(Deserialize, Default)]
#[serde(rename_all = "lowercase")]
enum Section {
    #[default]
    Payments,
    Coupons,
}

#[derive(Deserialize)]
struct Page {
    #[serde(default)]
    q: String,
    #[serde(default)]
    offset: u32,
    #[serde(default)]
    section: Section,
}

// Use the same effective limits and clock as the owner's subscription view.
const SHOP_SUMMARY: &str = r#"SELECT jsonb_build_object(
    'id', b.id, 'name', b.name, 'location', b.location, 'ownerName', u.name,
    'businessStatus', b.status, 'plan', s.plan_code, 'status', s.status,
    'startsAt', s.starts_at, 'expiresAt', s.expires_at, 'lastPlan', s.last_plan,
    'liveOffers', s.live_offers, 'dailyBatches', s.daily_batches,
    'activeOperators', s.active_operators, 'pendingOperators', s.pending_operators,
    'limits', jsonb_build_object('generalOffers', p.general_offers, 'dailyBatches', p.daily_batches,
        'couponsPerBatch', p.coupons_per_batch, 'operators', p.operators))
    FROM listings b
    JOIN users u ON u.id=b."ownerId"
    CROSS JOIN LATERAL shop_subscription_state(b.id) s
    JOIN shop_subscription_plans p ON p.code=s.plan_code"#;

const SERVICE_SUMMARY: &str = r#"SELECT jsonb_build_object(
    'id', b.id, 'name', b.name, 'location', b.location, 'ownerName', u.name,
    'businessStatus', b.status, 'plan', s.plan_code, 'status', s.status,
    'startsAt', s.starts_at, 'expiresAt', s.expires_at, 'lastPlan', s.last_plan,
    'packages',s.packages,'photos',s.photos,
    'offlineCalendar',b.status='VERIFIED' AND p.offline_calendar,
    'onlineCalendar',b.status='VERIFIED' AND p.online_calendar,
    'activeOperators',s.active_operators,'pendingOperators',s.pending_operators,
    'limits',jsonb_build_object('packages',p.packages,'photos',p.photos,'operators',p.operators))
    FROM listings b JOIN users u ON u.id=b."ownerId"
    CROSS JOIN LATERAL service_subscription_state(b.id) s
    JOIN service_subscription_plans p ON p.code=s.plan_code"#;

async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Extension(report): Extension<Report>,
    Query(page): Query<Page>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "businesses")?;
    let kind = report.kind();
    let summary = report.summary();
    let search = page.q.trim();
    if search.chars().count() > 100 {
        return Err(AppError::BadRequest(
            "Search is limited to 100 characters".into(),
        ));
    }
    // Resolve usage only for this page, not the full directory.
    let mut items: Vec<Value> = sqlx::query_scalar(&format!(
        r#"WITH listings AS MATERIALIZED (
            SELECT id, name, location, "ownerId", status FROM businesses
            WHERE type='{kind}' AND "deletedAt" IS NULL
              AND ($1='' OR strpos(lower(name),lower($1))>0
                 OR strpos(lower(location),lower($1))>0 OR id::text=lower($1))
            ORDER BY lower(name), id LIMIT $2 OFFSET $3
        ) {summary} ORDER BY lower(b.name), b.id"#
    ))
    .bind(search)
    .bind(PAGE_SIZE as i64 + 1)
    .bind(i64::from(page.offset))
    .fetch_all(&state.db)
    .await?;
    let has_more = items.len() > PAGE_SIZE;
    items.truncate(PAGE_SIZE);
    Ok(Json(json!({"items": items, "hasMore": has_more})))
}

// Include unpaid and refunded attempts. Only a grant proves activation.
// Never expose gateway identifiers, checkout metadata or usable coupon codes.
fn payments(report: Report) -> String {
    let (grants, purpose) = match report {
        Report::Shop => ("shop_subscription_grants", "SHOP_SUBSCRIPTION"),
        Report::Service => ("service_subscription_grants", "SERVICE_SUBSCRIPTION"),
    };
    format!(
        r#"WITH history AS (
        SELECT po.id, po."createdAt" AS ordered, po.status, po.amount,
               COALESCE(g.plan_code,po.meta->>'planCode') AS plan,
               COALESCE(g.action,po.meta->>'action') AS action,
               g.created_at AS activated, g.starts_at, g.expires_at
        FROM payment_orders po
        LEFT JOIN {grants} g ON g.payment_order_id=po.id AND g.business_id=$1
        WHERE po.purpose='{purpose}' AND po.meta->>'businessId'=$1::uuid::text
        UNION ALL
        SELECT po.id, po."createdAt", po.status, po.amount, g.plan_code, g.action,
               g.starts_at, g.starts_at, g.expires_at
        FROM {grants} g JOIN payment_orders po ON po.id=g.legacy_order_id
        WHERE g.business_id=$1 AND g.action='LEGACY'
    )
    SELECT jsonb_build_object(
        'reference', right(id::text,8), 'createdAt', ordered, 'plan', plan, 'action', action,
        'status', status, 'amount', amount, 'activatedAt', activated,
        'startsAt', starts_at, 'expiresAt', expires_at)
    FROM history ORDER BY ordered DESC, id DESC LIMIT $2 OFFSET $3"#
    )
}

const COUPONS: &str = r#"SELECT jsonb_build_object(
    'reference', right(c.id::text,8), 'title', o.title, 'claimedAt', c."claimedAt",
    'status', CASE WHEN c."cancelledAt" IS NOT NULL THEN 'CANCELLED'
                   WHEN c."redeemedAt" IS NOT NULL THEN 'REDEEMED' ELSE 'CLAIMED' END,
    'processedAt', COALESCE(c."cancelledAt",c."redeemedAt"), 'processedBy', u.name)
    FROM shop_offers o JOIN shop_offer_claims c ON c."offerId"=o.id
    LEFT JOIN users u ON u.id=COALESCE(c."cancelledBy",c."redeemedBy")
    WHERE o."businessId"=$1
    ORDER BY COALESCE(c."cancelledAt",c."redeemedAt",c."claimedAt") DESC, c.id DESC
    LIMIT $2 OFFSET $3"#;

async fn detail(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<Uuid>,
    Extension(report): Extension<Report>,
    Query(page): Query<Page>,
) -> AppResult<Json<Value>> {
    require_admin_page(&user, "businesses")?;
    let kind = report.kind();
    let summary = report.summary();
    let mut tx = state.db.begin().await?;
    // A captured payment must appear together with its grant in this report.
    sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        .execute(&mut *tx)
        .await?;
    let business: Value = sqlx::query_scalar(&format!(
        r#"WITH listings AS (
            SELECT id, name, location, "ownerId", status FROM businesses
            WHERE id=$1 AND type='{kind}' AND "deletedAt" IS NULL
        ) {summary}"#
    ))
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?
    .ok_or_else(|| AppError::NotFound("Business not found".into()))?;
    let (key, query) = match (report, page.section) {
        (_, Section::Payments) => ("payments", payments(report)),
        (Report::Shop, Section::Coupons) => ("coupons", COUPONS.to_owned()),
        (Report::Service, Section::Coupons) => {
            return Err(AppError::BadRequest(
                "Coupons are only available for shops".into(),
            ))
        }
    };
    let mut records: Vec<Value> = sqlx::query_scalar(&query)
        .bind(id)
        .bind(PAGE_SIZE as i64 + 1)
        .bind(i64::from(page.offset))
        .fetch_all(&mut *tx)
        .await?;
    tx.commit().await?;
    let has_more = records.len() > PAGE_SIZE;
    records.truncate(PAGE_SIZE);
    let field = match report {
        Report::Shop => "shop",
        Report::Service => "business",
    };
    Ok(Json(
        json!({(field):business,(key):records,"hasMore":has_more}),
    ))
}
