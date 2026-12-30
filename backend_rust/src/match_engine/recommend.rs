use std::collections::{HashMap, HashSet};
use std::time::Instant;

use rust_decimal::prelude::ToPrimitive;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::hiring::ELIGIBLE_EMPLOYERS;
use crate::state::AppState;

use super::events;
use super::features::{self, PairInput};
use super::hard_filter::{self, Arrangement, GateInput};
use super::reciprocal;
use super::semantic;
use super::skills::{self, SkillNeed};
use super::structured;
use super::weights::MatchingWeights;

// Keep paused profiles visible in the filter list with zero jobs. Never use
// the account-level talent record to decide whether a position is available.
const BOARD_PROFILES: &str = r#"
    SELECT COALESCE(t.id, p.id) AS id, p.id AS preference_id, p."userId",
           (NOT p."matchingPaused"
             AND (NOT p."isPaid" OR p."paidUntil" IS NULL OR p."paidUntil" > NOW())
             AND (NOT p."requiresCareerPlan" OR EXISTS (
                 SELECT FROM platform_plan_grants g WHERE g.user_id = p."userId"
                   AND g.family = 'CAREER' AND g.valid_until > NOW()))) AS available,
           p.skills, p."jobType" AS "preferredRoles", p."expectedSalary",
           COALESCE(NULLIF(btrim(p."seekerDetails"->>'profileName'), ''), p."jobType") AS profile_name,
           p."experienceYears"::text AS experience, h.lat, h.lng,
           p."noticePeriod"::text AS availability,
           hiring_profile_modes(p, t) AS "workModes",
           p."locationId", p."preferredLocation", p."seekerDetails"->'locations' AS places,
           hiring_work_schedules(p."seekerDetails") AS "workSchedules",
           p."employmentType"::text AS "employmentTypes", p."expectedSalaryPeriod",
           p."positionId" AS "positionIds", p."drivingPreferences",
           COALESCE((p."seekerDetails"->>'travelRadiusKm')::float8, 25) AS "travelRadiusKm",
           (SELECT jsonb_agg(jsonb_build_array(place_location.lat, place_location.lng) ORDER BY place.priority)
            FROM jsonb_array_elements(p."seekerDetails"->'locations') WITH ORDINALITY AS place(item, priority)
            JOIN hiring_locations place_location ON place_location.id = place.item->>'id'
            WHERE place_location.lat IS NOT NULL AND place_location.lng IS NOT NULL) AS origins
    FROM job_preferences p
    LEFT JOIN talent_profiles t ON t."userId" = p."userId"
    LEFT JOIN hiring_locations h ON h.id = p."locationId"
    WHERE p."isActive" AND NOT user_access_blocked(p."userId",'find_job')"#;

// Preserve a precise pin when present. Place-only posts use catalogue
// coordinates, including for jobs created before location pins were added.
fn board_jobs(conditions: &str) -> String {
    let types = crate::hiring::specialization_labels_sql("j");
    format!(
        r#"
    SELECT j.id, j.title, j.description, j."requiredSkills", j."jobType", j.experience,
           j.location, j."salaryMin", j."salaryMax", j."isActive", j."employerId", j."businessId",
           j."locationId", COALESCE(pos.is_work_mode_applicable, true) AS "isWorkModeApplicable",
           CASE WHEN pos.is_work_mode_applicable IS FALSE THEN ARRAY[]::text[]
                ELSE hiring_post_modes(j."workModes", j."workMode") END AS "workModes",
           hiring_post_schedules(j."workSchedules", j."workSchedule") AS "workSchedules",
           j."salaryPeriod", j."experienceMin", j.openings, j.status,
           j."createdAt", j."positionId", b.name AS "businessName",
           pos."typeLabel", {types} AS "specializationLabels",
           CASE WHEN pos."drivingPreferencesEnabled" THEN j."drivingPreferences" END AS "drivingPreferences",
           j."qualificationId", j."qualificationRequired", q.label AS "qualificationLabel",
           (b.status::text = 'VERIFIED') AS business_ok,
           CASE WHEN j.lat IS NOT NULL AND j.lng IS NOT NULL THEN j.lat ELSE h.lat END AS lat,
           CASE WHEN j.lat IS NOT NULL AND j.lng IS NOT NULL THEN j.lng ELSE h.lng END AS lng
    FROM job_posts j
    JOIN {ELIGIBLE_EMPLOYERS} b ON b.id = j."businessId" AND b."ownerId" = j."employerId"
    LEFT JOIN hiring_positions pos ON pos.id = j."positionId"
    LEFT JOIN hiring_qualifications q ON q.id = j."qualificationId"
    LEFT JOIN hiring_locations h ON h.id = j."locationId" AND (j.lat IS NULL OR j.lng IS NULL)
    WHERE j."createdAt" > NOW() - INTERVAL '24 hours'
      AND NOT user_access_blocked(j."employerId",'hire_service') {conditions}"#
    )
}

// The feed and detail action must agree, even when the candidate opens an old link.
const UNANSWERED: &str = r#"
    AND NOT hiring_offer_restricted($1,j."businessId")
    AND NOT EXISTS (SELECT FROM job_applications a
                    WHERE a."jobPostId"=j.id AND a."applicantId"=$1 AND a.status<>'WITHDRAWN')
    AND NOT EXISTS (SELECT FROM matching_events e
                    WHERE e."jobPostId"=j.id AND e."candidateId"=$1 AND e."eventType"='JOB_NOT_INTERESTED')"#;

struct Seeker {
    profile_id: Option<Uuid>,
    preference_id: Option<Uuid>,
    position: Option<String>,
    profile_name: Option<String>,
    available: bool,
    skills: Vec<String>,
    roles: Vec<String>,
    employment: Option<String>,
    expected_salary: f32,
    expected_period: String,
    years: f32,
    origins: Vec<(f64, f64)>,
    location_id: Option<String>,
    preferred_location: Option<String>,
    places: Option<Value>,
    radius: f64,
    availability: String,
    work_modes: Vec<String>,
    work_schedules: Vec<String>,
    position_ids: String,
    driving_preferences: Vec<String>,
}

impl Seeker {
    fn arrangement(&self, job: &JobView) -> Option<Arrangement> {
        if !job.work_mode_applicable {
            return Some(Arrangement::Physical);
        }
        // People without a saved profile can still browse. Never substitute
        // the posting's choices for a saved profile with no preferences.
        let accepted = if self.preference_id.is_none() && self.work_modes.is_empty() {
            &job.work_modes
        } else {
            &self.work_modes
        };
        hard_filter::arrangement(&job.work_modes, accepted)
    }

    // For unmapped coordinates use the catalogue IDs, or exact labels for
    // legacy free-text postings. Never override a measured travel distance.
    fn same_place(&self, job: &JobView) -> bool {
        // Legacy remote-only records use "Remote" as a display placeholder.
        // It is never a physical location shared by two profiles.
        if !job.work_mode_applicable
            && job.location_id.is_none()
            && job.location.trim().eq_ignore_ascii_case("remote")
        {
            return false;
        }
        let matches = |id: Option<&str>, label: Option<&str>| {
            if let (Some(expected), Some(actual)) = (id, job.location_id.as_deref()) {
                return !expected.is_empty() && expected == actual;
            }
            !job.location.trim().is_empty()
                && label.is_some_and(|value| value.trim().eq_ignore_ascii_case(job.location.trim()))
        };
        if let Some(places) = self
            .places
            .as_ref()
            .and_then(Value::as_array)
            .filter(|p| !p.is_empty())
        {
            return places
                .iter()
                .any(|item| matches(item["id"].as_str(), item["label"].as_str()));
        }
        matches(
            self.location_id.as_deref(),
            self.preferred_location.as_deref(),
        )
    }

    fn distance(&self, job: &JobView) -> (Option<f64>, usize) {
        let Some((lat, lng)) = job.lat.zip(job.lng) else {
            return (None, 0);
        };
        if self.arrangement(job) == Some(Arrangement::Remote) {
            return (None, 0);
        }
        // Use the closest point for radius and Nearby. Best Match also
        // honours the first ranked area covering this job.
        let mut distance = None::<f64>;
        let mut area = None;
        for (i, &(from_lat, from_lng)) in self.origins.iter().enumerate() {
            let km = super::geo::haversine_km(from_lat, from_lng, lat, lng);
            distance = Some(distance.map_or(km, |prev| prev.min(km)));
            if km <= self.radius {
                area.get_or_insert(i);
            }
        }
        (distance, area.unwrap_or_default())
    }
}

struct JobView {
    id: Uuid,
    employer_id: Uuid,
    business_id: Option<Uuid>,
    title: String,
    description: String,
    skills: Vec<String>,
    category: String,
    employment: String,
    experience_label: String,
    experience_min: f32,
    published_experience_min: Option<f64>,
    type_label: Option<String>,
    specialization_labels: Vec<String>,
    qualification_id: Option<String>,
    qualification_label: Option<String>,
    qualification_required: bool,
    location: String,
    location_id: Option<String>,
    salary_min: Option<f64>,
    salary_max: Option<f64>,
    salary_period: String,
    work_mode_applicable: bool,
    work_modes: Vec<String>,
    work_schedules: Vec<String>,
    lat: Option<f64>,
    lng: Option<f64>,
    business_name: Option<String>,
    business_ok: bool,
    published: bool,
    openings: i32,
    created_at: Option<chrono::DateTime<chrono::Utc>>,
    position_id: Option<String>,
    driving_preferences: Option<Vec<String>>,
}

#[derive(serde::Deserialize, Default, Clone, Copy)]
#[serde(rename_all = "snake_case")]
enum MatchOrder {
    #[default]
    Best,
    Nearby,
    New,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "snake_case")]
enum Experience {
    Fresher,
    OneToThree,
    ThreeToFive,
    FivePlus,
}

impl Experience {
    fn includes(&self, years: f32) -> bool {
        match self {
            Self::Fresher => years < 1.0,
            Self::OneToThree => (1.0..3.0).contains(&years),
            Self::ThreeToFive => (3.0..5.0).contains(&years),
            Self::FivePlus => years >= 5.0,
        }
    }
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatchPage {
    page: Option<u32>,
    limit: Option<u32>,
    profile_id: Option<Uuid>,
    #[serde(default)]
    profiles_only: bool,
    // Older clients would submit these IDs to the board application endpoint.
    #[serde(default)]
    include_offers: bool,
    #[serde(default)]
    saved_only: bool,
    work_schedule: Option<String>,
    work_schedules: Option<String>,
    category: Option<String>,
    #[serde(default)]
    sort: MatchOrder,
    pay_min: Option<f64>,
    pay_max: Option<f64>,
    experience: Option<Experience>,
}

impl MatchPage {
    fn matches_offer(&self, offer: &Value, schedules: &[String], category: Option<&str>) -> bool {
        if !schedules.is_empty()
            && !offer["workSchedules"].as_array().is_some_and(|shifts| {
                shifts
                    .iter()
                    .any(|shift| schedules.iter().any(|s| shift == s.as_str()))
            })
        {
            return false;
        }
        if let Some(text) = category {
            let text = text.to_lowercase();
            if !["title", "jobType"].iter().any(|key| {
                offer[*key]
                    .as_str()
                    .is_some_and(|v| v.to_lowercase().contains(&text))
            }) {
                return false;
            }
        }
        self.pay_min
            .is_none_or(|min| offer["salaryMax"].as_f64().is_some_and(|v| v >= min))
            && self
                .pay_max
                .is_none_or(|max| offer["salaryMin"].as_f64().is_some_and(|v| v <= max))
            && self.experience.as_ref().is_none_or(|band| {
                band.includes(offer["experienceMin"].as_f64().unwrap_or_default() as f32)
            })
    }

    pub(crate) fn schedules(&self) -> AppResult<Vec<String>> {
        let mut value = json!({"workSchedule": self.work_schedule});
        if let Some(codes) = &self.work_schedules {
            value["workSchedules"] = json!(codes.split(',').collect::<Vec<_>>());
        }
        crate::matching::terms::work_schedules(&value)
    }
}

type Ranked = (JobView, Card, usize);

fn profile_filters(seekers: &[Seeker], counts: &[usize]) -> Vec<Value> {
    seekers
        .iter()
        .zip(counts)
        .filter_map(|(s, count)| {
            let id = s.preference_id?;
            Some(json!({"id":id,"name":s.position,"active":s.available,"count":count}))
        })
        .collect()
}

impl MatchOrder {
    fn compare(self, a: &Ranked, b: &Ranked) -> std::cmp::Ordering {
        let score = b.1.score.total_cmp(&a.1.score);
        let newest = b.0.created_at.cmp(&a.0.created_at);
        match self {
            Self::Nearby => {
                a.1.distance_km
                    .unwrap_or(f64::INFINITY)
                    .total_cmp(&b.1.distance_km.unwrap_or(f64::INFINITY))
                    .then(score)
                    .then(newest)
            }
            Self::New => newest.then(score),
            Self::Best => a.1.area.cmp(&b.1.area).then(score).then(newest),
        }
        .then_with(|| a.0.id.cmp(&b.0.id))
    }
}

pub async fn jobs_for_seeker(
    state: &AppState,
    user_id: Uuid,
    query: MatchPage,
) -> AppResult<Value> {
    let page = query.page.unwrap_or(1).max(1);
    let schedules = query.schedules()?;
    let limit = query.limit.unwrap_or(20).clamp(1, 50);
    let category = query
        .category
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    if category.is_some_and(|s| s.len() > 200)
        || [query.pay_min, query.pay_max]
            .into_iter()
            .flatten()
            .any(|v| !v.is_finite() || v < 0.0)
        || query
            .pay_min
            .zip(query.pay_max)
            .is_some_and(|(low, high)| low > high)
    {
        return Err(AppError::BadRequest("Check the job search filters".into()));
    }
    let started = Instant::now();
    let allow_browse = !query.profiles_only && query.profile_id.is_none() && !query.saved_only;
    let seekers = load_seekers(state, user_id, allow_browse).await?;
    let mut counts = vec![0; seekers.len()];
    let mut all_total = 0usize;
    if !seekers.iter().any(|s| s.available) {
        return Ok(
            json!({"items": [], "page": page, "limit": limit, "total": 0,
            "profiles":profile_filters(&seekers, &counts), "allTotal":0}),
        );
    }
    // Resolve bookmarks once for this candidate. The same eligibility, expiry,
    // pagination and exclusion rules apply to every saved listing.
    let bookmarks = sqlx::query_scalar::<_, Option<String>>(
        r#"SELECT "savedJobIds" FROM talent_profiles WHERE "userId"=$1"#,
    )
    .bind(user_id)
    .fetch_optional(&state.db)
    .await?
    .flatten()
    .unwrap_or_default();
    let saved: Vec<Uuid> = bookmarks
        .split(',')
        .filter_map(|s| s.trim().parse().ok())
        .collect();
    let weights = load_weights(state).await;
    let related = load_related(state).await;
    // Keyset batches bound the amount fetched from PostgreSQL. Rank every
    // eligible job, keeping only the prefix needed for this page. Never let a
    // newer, ineligible batch crowd out an older matching job.
    const BATCH: usize = 256;
    let start = ((page - 1) as usize).saturating_mul(limit as usize);
    // Put personal invitations before ranked board posts. Their original
    // profile is authoritative, even if several profiles share a job title.
    let mut offers = Vec::new();
    if query.include_offers {
        for (profile, card) in
            crate::matching::live_offers::cards(state, user_id, None, query.saved_only).await?
        {
            let Some(i) = seekers
                .iter()
                .position(|s| s.available && s.preference_id == Some(profile))
            else {
                continue;
            };
            if !query.matches_offer(&card, &schedules, category) {
                continue;
            }
            counts[i] += 1;
            all_total += 1;
            if query.profile_id.is_none_or(|id| id == profile) {
                offers.push(card);
            }
        }
    }
    let mut total = offers.len();
    let board_start = start.saturating_sub(offers.len());
    let mut items: Vec<_> = offers
        .into_iter()
        .skip(start)
        .take(limit as usize)
        .collect();
    let board_limit = limit as usize - items.len();
    let keep = board_start.saturating_add(board_limit);
    let mut cursor: Option<Uuid> = None;
    let mut before = 0;
    let mut after_hard = 0;
    let mut ranked = Vec::new();
    let compare = |a: &Ranked, b: &Ranked| query.sort.compare(a, b);
    // A profile without a pin cannot be ruled out by the latitude prefilter.
    let latitudes: Vec<_> = if seekers.iter().any(|s| s.origins.is_empty()) {
        Vec::new()
    } else {
        seekers
            .iter()
            .flat_map(|s| s.origins.iter().map(|&(lat, _)| lat))
            .collect()
    };
    let radius = seekers.iter().map(|s| s.radius).fold(0.0, f64::max);
    let jobs_sql = board_jobs(&format!(
        r#"{UNANSWERED}
          AND j."isActive" AND COALESCE(j.status, 'PUBLISHED')='PUBLISHED' AND j."employerId"<>$1
          AND (cardinality($2::text[]) = 0 OR hiring_post_schedules(j."workSchedules",j."workSchedule") && $2)
          AND ($3::text IS NULL OR strpos(lower(j.title),lower($3))>0
                               OR strpos(lower(j."jobType"),lower($3))>0)
          AND ($4::float8 IS NULL OR coalesce(j."salaryMax",j."salaryMin") >= $4)
          AND ($5::float8 IS NULL OR coalesce(j."salaryMin",j."salaryMax") <= $5)
          AND (cardinality($6::float8[]) = 0
               OR (pos.is_work_mode_applicable IS NOT FALSE AND 'REMOTE'=ANY(hiring_post_modes(j."workModes", j."workMode")))
               OR j.lat IS NULL OR j.lng IS NULL OR EXISTS (
                    SELECT 1 FROM unnest($6::float8[]) AS origin(lat)
                    WHERE j.lat BETWEEN origin.lat-$7::float8 AND origin.lat+$7))
          AND ($8::uuid IS NULL OR j.id>$8)
          AND ($10::uuid[] IS NULL OR j.id = ANY($10))
        ORDER BY j.id LIMIT $9"#
    ));
    loop {
        // Coarse latitude check for every origin. Exact distance is checked
        // before ranking and pagination below, including place-only jobs.
        let rows = sqlx::query(&jobs_sql)
            .bind(user_id)
            .bind(&schedules)
            .bind(category)
            .bind(query.pay_min)
            .bind(query.pay_max)
            .bind(&latitudes)
            .bind(radius / 110.0)
            .bind(cursor)
            .bind(BATCH as i64)
            .bind(query.saved_only.then_some(saved.as_slice()))
            .fetch_all(&state.db)
            .await?;
        before += rows.len();
        cursor = rows.last().map(|row| row.get("id"));
        let jobs: Vec<_> = rows
            .iter()
            .map(job_from_row)
            .filter(|job| {
                query
                    .experience
                    .as_ref()
                    .is_none_or(|band| band.includes(job.experience_min))
            })
            .filter_map(|job| {
                // Count every matching filter before pagination but rank each
                // posting just once, using the requested profile when present.
                let mut selected = None;
                let mut matched = false;
                for (i, seeker) in seekers.iter().enumerate() {
                    if eligible(seeker, &job) {
                        counts[i] += 1;
                        matched = true;
                        if query.profile_id.is_none() || seeker.preference_id == query.profile_id {
                            selected.get_or_insert(i);
                        }
                    }
                }
                all_total += usize::from(matched);
                selected.map(|i| (i, job))
            })
            .collect();
        after_hard += jobs.len();
        let mut sims = HashMap::new();
        if weights.semantic > 0.0 {
            for (i, seeker) in seekers.iter().enumerate() {
                let job_ids: Vec<_> = jobs
                    .iter()
                    .filter(|(index, _)| *index == i)
                    .map(|(_, job)| job.id)
                    .collect();
                if !job_ids.is_empty() {
                    sims.extend(job_similarities(state, &job_ids, seeker).await);
                }
            }
        }
        for (i, job) in jobs {
            if let Some(card) = score_pair(
                &seekers[i],
                &job,
                &related,
                &weights,
                sims.get(&job.id).copied(),
            ) {
                total += 1;
                ranked.push((job, card, i));
            }
        }
        if ranked.len() > keep {
            ranked.select_nth_unstable_by(keep, compare);
            ranked.truncate(keep);
        }
        if rows.len() < BATCH {
            break;
        }
    }
    ranked.sort_unstable_by(compare);
    let page_rows: Vec<_> = ranked
        .into_iter()
        .skip(board_start)
        .take(board_limit)
        .collect();
    for (job, card, i) in &page_rows {
        events::record(
            state,
            Some(user_id),
            Some(job.id),
            seekers[*i].profile_id,
            job.business_id,
            "JOB_IMPRESSION",
            Some(card.score),
        )
        .await?;
    }
    tracing::info!(
        before,
        after_hard,
        after_rank = total,
        db_ms = started.elapsed().as_millis() as u64,
        "job recommendation"
    );
    items.extend(page_rows.iter().map(|(job, card, i)| {
        let mut item = job_card(job, card, &seekers[*i]);
        item["isSaved"] = json!(saved.contains(&job.id));
        item
    }));
    Ok(json!({
        "items": items,
        "profiles": profile_filters(&seekers, &counts),
        "allTotal": all_total,
        "page": page,
        "limit": limit,
        "total": total,
    }))
}

pub async fn candidates_for_job(
    state: &AppState,
    employer_id: Uuid,
    job_id: Uuid,
) -> AppResult<Value> {
    let started = Instant::now();
    let job_row = sqlx::query(&board_jobs(r#"AND j.id = $1 AND j."employerId" = $2"#))
        .bind(job_id)
        .bind(employer_id)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(|| AppError::NotFound("Job post not found on your account".into()))?;
    let job = job_from_row(&job_row);
    let weights = load_weights(state).await;
    let related = load_related(state).await;
    // Page through eligible accounts. Truncating to the most recently
    // edited profiles before checking their locations can miss every match.
    const BATCH: i64 = 256;
    let people_sql = format!(
        r#"{BOARD_PROFILES}
          AND p."userId" <> $1
          AND NOT hiring_offer_restricted(p."userId", $5)
          AND ($2::uuid IS NULL OR p.id > $2)
          AND ($3::text IS NULL OR nullif(btrim(p."positionId"), '') IS NULL OR p."positionId" = $3)
        ORDER BY p.id LIMIT $4"#
    );
    let mut cursor: Option<Uuid> = None;
    let mut before = 0;
    let mut ranked = Vec::new();
    loop {
        let rows = sqlx::query(&people_sql)
            .bind(employer_id)
            .bind(cursor)
            .bind(
                job.position_id
                    .as_deref()
                    .map(str::trim)
                    .filter(|v| !v.is_empty()),
            )
            .bind(BATCH)
            .bind(job.business_id)
            .fetch_all(&state.db)
            .await?;
        let done = rows.len() < BATCH as usize;
        before += rows.len();
        cursor = rows.last().map(|row| row.get("preference_id"));
        let people: Vec<_> = rows
            .into_iter()
            .filter_map(|row| {
                let seeker = seeker_from_candidate_row(&row);
                eligible(&seeker, &job).then_some((row, seeker))
            })
            .collect();
        let sims = if weights.semantic > 0.0 {
            let ids: Vec<Uuid> = people.iter().map(|(row, _)| row.get("id")).collect();
            candidate_similarities(state, &ids, &job).await
        } else {
            HashMap::new()
        };
        for (row, seeker) in people {
            let id: Uuid = row.get("id");
            if let Some(card) =
                score_pair(&seeker, &job, &related, &weights, sims.get(&id).copied())
            {
                ranked.push((row, card));
            }
        }
        ranked.sort_by(|a, b| {
            a.1.area
                .cmp(&b.1.area)
                .then_with(|| b.1.score.total_cmp(&a.1.score))
        });
        let mut seen = HashSet::new();
        ranked.retain(|(row, _)| seen.insert(row.get::<Uuid, _>("userId")));
        ranked.truncate(30);
        if done {
            break;
        }
    }
    tracing::info!(
        before,
        after_rank = ranked.len(),
        rank_ms = started.elapsed().as_millis() as u64,
        "candidate recommendation"
    );
    Ok(json!({
        "items": ranked.iter().map(|(row, card)| invitation_target(row.get("userId"), card.score)).collect::<Vec<_>>(),
    }))
}

pub async fn annotate_job(
    state: &AppState,
    user_id: Uuid,
    job_id: Uuid,
) -> AppResult<Option<Value>> {
    let row = sqlx::query(&board_jobs(&format!("{UNANSWERED} AND j.id = $2")))
        .bind(user_id)
        .bind(job_id)
        .fetch_optional(&state.db)
        .await?;
    let Some(row) = row else { return Ok(None) };
    let job = job_from_row(&row);
    if job.employer_id == user_id {
        return Ok(None);
    }
    let seekers = load_seekers(state, user_id, false).await?;
    let matched = seekers.iter().find(|s| eligible(s, &job));
    events::record(
        state,
        Some(user_id),
        Some(job_id),
        matched.and_then(|s| s.profile_id),
        job.business_id,
        "JOB_VIEW",
        None,
    )
    .await?;
    let Some(seeker) = matched else {
        return Ok(Some(
            json!({"matchScore": null, "reasons": [], "warnings": []}),
        ));
    };
    let related = load_related(state).await;
    let weights = load_weights(state).await;
    let sims = job_similarities(state, &[job.id], seeker).await;
    Ok(
        score_pair(seeker, &job, &related, &weights, sims.get(&job.id).copied()).map(|card| {
            json!({
                "matchedProfileId": seeker.preference_id,
                "matchedProfileName": seeker.profile_name,
                "matchedPosition": seeker.position,
                "expiresAt": job.expires_at(),
                "openings": job.openings,
                "matchScore": card.score.round() as i32,
                "reasons": card.reasons,
                "warnings": card.warnings,
                "distanceKm": card.distance_km,
                "distanceExact": card.distance_exact,
            })
        }),
    )
}

struct Card {
    area: usize,
    score: f32,
    reasons: Vec<String>,
    warnings: Vec<String>,
    distance_km: Option<f64>,
    distance_exact: bool,
}

fn score_pair(
    seeker: &Seeker,
    job: &JobView,
    related: &[(String, String)],
    weights: &MatchingWeights,
    similarity: Option<f32>,
) -> Option<Card> {
    let (distance_km, area) = seeker.distance(job);
    let exact = distance_km.is_some();
    let input = PairInput {
        job_category: format!("{} {}", job.title, job.category),
        seeker_roles: seeker.roles.clone(),
        job_skills: job
            .skills
            .iter()
            .cloned()
            .map(|key| SkillNeed {
                key,
                required: true,
            })
            .collect(),
        seeker_skills: seeker
            .skills
            .iter()
            .map(|s| skills::normalize_skill(s))
            .collect(),
        related: related.to_vec(),
        distance_km,
        distance_exact: exact,
        travel_radius_km: seeker.radius,
        remote: seeker.arrangement(job) == Some(Arrangement::Remote),
        job_employment: job.employment.clone(),
        seeker_employment: seeker.employment.clone(),
        job_salary_min: job.salary_min.unwrap_or_default() as f32,
        job_salary_max: job.salary_max.unwrap_or_default() as f32,
        job_salary_period: job.salary_period.clone(),
        expected_salary: seeker.expected_salary,
        expected_period: seeker.expected_period.clone(),
        candidate_years: seeker.years,
        preferred_years: job.experience_min,
        availability: seeker.availability.clone(),
    };
    let mut features = features::build(&input)?;
    let candidate_fit = structured::score(&features, weights);
    let employer_fit = reciprocal::employer_fit(&features);
    let mutual = reciprocal::mutual(candidate_fit, employer_fit);
    let blended = semantic::hybrid(mutual.mutual_fit, similarity, weights);
    features.candidate_fit = candidate_fit;
    features.employer_fit = employer_fit;
    let explained = super::explanation::build(&features);
    Some(Card {
        area,
        score: blended,
        reasons: explained.reasons,
        warnings: explained.warnings,
        distance_km,
        distance_exact: exact,
    })
}

// The same checks apply when an employer acts on an older recommendation
// and when an invitation waits in the outbox past a profile change.
pub(crate) async fn available_for_invite(
    db: &mut sqlx::PgConnection,
    job_id: Uuid,
    user_id: Uuid,
) -> AppResult<bool> {
    Ok(matching_profile(db, job_id, user_id, None).await?.is_some())
}

/// Recheck all pending board invitations with the current profiles in two
/// queries, including geography and arrangement edits made since invitation.
pub(crate) async fn eligible_invites(
    state: &AppState,
    user_id: Uuid,
    jobs: &[Uuid],
) -> AppResult<HashSet<Uuid>> {
    if jobs.is_empty() {
        return Ok(HashSet::new());
    }
    let seekers = load_seekers(state, user_id, false).await?;
    let rows = sqlx::query(&board_jobs(
        r#"AND j.id = ANY($1::uuid[]) AND j."employerId" <> $2
          AND NOT hiring_offer_restricted($2,j."businessId")"#,
    ))
    .bind(jobs)
    .bind(user_id)
    .fetch_all(&state.db)
    .await?;
    Ok(rows
        .iter()
        .map(job_from_row)
        .filter(|job| seekers.iter().any(|seeker| eligible(seeker, job)))
        .map(|job| job.id)
        .collect())
}

/// Recheck the posting and lock the candidate's preferences in the caller's
/// transaction. A stale filter must never silently share a different profile.
pub(crate) async fn matching_profile(
    db: &mut sqlx::PgConnection,
    job_id: Uuid,
    user_id: Uuid,
    requested: Option<Uuid>,
) -> AppResult<Option<Uuid>> {
    let Some(row) = sqlx::query(&board_jobs(
        r#"AND j.id = $1 AND j."employerId" <> $2
          AND NOT hiring_offer_restricted($2,j."businessId")
          AND NOT EXISTS (SELECT FROM matching_events e WHERE e."jobPostId"=j.id
                          AND e."candidateId"=$2 AND e."eventType"='JOB_NOT_INTERESTED')
          FOR SHARE OF j, b"#,
    ))
    .bind(job_id)
    .bind(user_id)
    .fetch_optional(&mut *db)
    .await?
    else {
        return Ok(None);
    };
    let job = job_from_row(&row);
    Ok(saved_profiles(db, user_id, true)
        .await?
        .iter()
        .find(|s| (requested.is_none() || s.preference_id == requested) && eligible(s, &job))
        .and_then(|s| s.preference_id))
}

fn eligible(seeker: &Seeker, job: &JobView) -> bool {
    if !seeker.available {
        return false;
    }
    // Older posts and preferences may lack a catalogue id. Match their
    // position by title rather than treating an unknown id as a wildcard.
    if seeker.preference_id.is_some()
        && (seeker.position_ids.trim().is_empty()
            || job
                .position_id
                .as_deref()
                .is_none_or(|id| id.trim().is_empty()))
        && !seeker
            .position
            .as_deref()
            .is_some_and(|role| role.trim().eq_ignore_ascii_case(job.title.trim()))
    {
        return false;
    }
    let arrangement = seeker.arrangement(job);
    let (distance_km, _) = seeker.distance(job);
    if arrangement == Some(Arrangement::Physical)
        && seeker.preference_id.is_some()
        && distance_km.is_none()
        && !seeker.same_place(job)
    {
        return false;
    }
    hard_filter::admit(&GateInput {
        job_published: job.published,
        business_verified: job.business_ok,
        profile_active: true,
        arrangement,
        job_schedules: &job.work_schedules,
        seeker_schedules: &seeker.work_schedules,
        job_employment: job.employment.clone(),
        seeker_employment: seeker.employment.clone(),
        distance_km,
        travel_radius_km: seeker.radius,
        job_position_id: job.position_id.clone(),
        seeker_position_ids: Some(seeker.position_ids.clone()),
        job_driving_preferences: job.driving_preferences.as_deref(),
        seeker_driving_preferences: &seeker.driving_preferences,
    })
    .is_ok()
}

impl JobView {
    fn expires_at(&self) -> Option<chrono::DateTime<chrono::Utc>> {
        self.created_at.map(|at| at + chrono::Duration::hours(24))
    }
}

fn job_card(job: &JobView, card: &Card, seeker: &Seeker) -> Value {
    json!({
        "id": job.id.to_string(),
        "employerId": job.employer_id.to_string(),
        "businessId": job.business_id.map(|id| id.to_string()),
        "businessName": job.business_name,
        "businessVerified": job.business_ok,
        "title": job.title,
        "description": job.description,
        "requiredSkills": job.skills,
        "jobType": job.category,
        "positionId": job.position_id,
        "typeLabel": job.type_label,
        "specializationLabels": job.specialization_labels,
        "experience": job.experience_label,
        "experienceMin": job.published_experience_min,
        "qualificationId": job.qualification_id,
        "qualificationLabel": job.qualification_label,
        "qualificationRequired": job.qualification_required,
        "location": job.location,
        "salaryMin": job.salary_min,
        "salaryMax": job.salary_max,
        "salaryPeriod": job.salary_period,
        "isWorkModeApplicable": job.work_mode_applicable,
        "workMode": job.work_modes.first(),
        "workModes": job.work_modes,
        "workSchedule": job.work_schedules.first(),
        "workSchedules": job.work_schedules,
        "drivingPreferences": job.driving_preferences.as_deref().unwrap_or_default(),
        "openings": job.openings,
        "isActive": job.published,
        "createdAt": job.created_at.map(|value| value.to_rfc3339()),
        "expiresAt": job.expires_at(),
        "matchedProfileId": seeker.preference_id,
        "matchedProfileName": seeker.profile_name,
        "matchedPosition": seeker.position,
        "matchScore": card.score.round() as i32,
        "reasons": card.reasons,
        "warnings": card.warnings,
        "distanceKm": card.distance_km.filter(|_| card.distance_exact),
        "distanceExact": card.distance_exact,
    })
}

// Matching is internal. Only a candidate's application may release their profile.
fn invitation_target(candidate: Uuid, score: f32) -> Value {
    json!({
        "candidateId": candidate,
        "matchScore": score.round() as i32,
    })
}

async fn saved_profiles(
    db: &mut sqlx::PgConnection,
    user_id: Uuid,
    lock_profiles: bool,
) -> AppResult<Vec<Seeker>> {
    // Serialize the invite and inbox insert with availability changes.
    // Browsing the Jobs tab only needs a snapshot.
    let lock = if lock_profiles { "FOR SHARE OF p" } else { "" };
    let rows = sqlx::query(&format!(
        r#"{BOARD_PROFILES} AND p."userId" = $1 ORDER BY p."createdAt", p.id {lock}"#
    ))
    .bind(user_id)
    .fetch_all(db)
    .await?;
    Ok(rows.iter().map(seeker_from_candidate_row).collect())
}

async fn load_seekers(
    state: &AppState,
    user_id: Uuid,
    allow_browse: bool,
) -> AppResult<Vec<Seeker>> {
    let mut db = state.db.acquire().await?;
    let mut seekers = saved_profiles(&mut db, user_id, false).await?;
    if allow_browse && seekers.is_empty() {
        // New users can still browse the board. Never resurrect a paused,
        // expired or deleted preference from the legacy account projection.
        let row = sqlx::query(
            r#"SELECT t.id, t.skills, t."preferredRoles", t."expectedSalary", t.experience,
                      t.lat, t.lng, t.availability, t."employmentTypes",
                      hiring_work_modes(NULL,t."preferredWorkMode") AS "workModes",
                      NULL::text AS "locationId", NULL::text AS "preferredLocation", NULL::jsonb AS places,
                      ARRAY[]::text[] AS "workSchedules",
                      t."expectedSalaryPeriod", t."positionIds", t."travelRadiusKm",
                      ARRAY[]::text[] AS "drivingPreferences",
                      NULL::jsonb AS origins, NULL::uuid AS preference_id, NULL::text AS profile_name, true AS available
               FROM users u LEFT JOIN talent_profiles t ON t."userId" = u.id
               WHERE u.id = $1 AND NOT EXISTS (SELECT FROM job_preferences p WHERE p."userId" = u.id)"#,
        )
        .bind(user_id)
        .fetch_optional(&mut *db)
        .await?;
        if let Some(row) = row {
            seekers.push(seeker_from_candidate_row(&row));
        }
    }
    Ok(seekers)
}

fn employment_list(row: &sqlx::postgres::PgRow) -> Option<String> {
    let types = crate::common::pg::string_list(row, "employmentTypes");
    if types.is_empty() {
        None
    } else {
        Some(types.join(","))
    }
}

fn seeker_from_candidate_row(row: &sqlx::postgres::PgRow) -> Seeker {
    let preference_id: Option<Uuid> = row.get("preference_id");
    Seeker {
        profile_id: row.get("id"),
        preference_id,
        position: preference_id.map(|_| text_col(row, "preferredRoles")),
        profile_name: row.get("profile_name"),
        available: row.get::<Option<bool>, _>("available").unwrap_or(false),
        skills: crate::common::pg::string_list(row, "skills"),
        roles: crate::common::pg::string_list(row, "preferredRoles"),
        employment: employment_list(row),
        expected_salary: num(row, "expectedSalary"),
        expected_period: row
            .try_get::<String, _>("expectedSalaryPeriod")
            .unwrap_or_else(|_| "MONTHLY".into()),
        years: skills::parse_years(
            row.try_get::<Option<String>, _>("experience")
                .ok()
                .flatten()
                .as_deref()
                .unwrap_or(""),
        ),
        origins: row
            .get::<Option<sqlx::types::Json<Vec<(f64, f64)>>>, _>("origins")
            .map(|locations| locations.0)
            .unwrap_or_else(|| {
                row.get::<Option<f64>, _>("lat")
                    .zip(row.get::<Option<f64>, _>("lng"))
                    .into_iter()
                    .collect()
            }),
        radius: row
            .try_get::<f64, _>("travelRadiusKm")
            .unwrap_or(25.0)
            .max(1.0),
        availability: row
            .try_get::<String, _>("availability")
            .unwrap_or_else(|_| "IMMEDIATE".into()),
        work_modes: row.get("workModes"),
        location_id: row.get("locationId"),
        preferred_location: row.get("preferredLocation"),
        places: row.get("places"),
        work_schedules: row.get("workSchedules"),
        position_ids: row.try_get::<String, _>("positionIds").unwrap_or_default(),
        driving_preferences: row.get("drivingPreferences"),
    }
}

fn job_from_row(row: &sqlx::postgres::PgRow) -> JobView {
    let status = row
        .try_get::<String, _>("status")
        .unwrap_or_else(|_| "PUBLISHED".into());
    let active = row.try_get::<bool, _>("isActive").unwrap_or(true);
    let experience_label = row
        .try_get::<Option<String>, _>("experience")
        .ok()
        .flatten()
        .unwrap_or_default();
    let published_experience_min: Option<f64> = row.get("experienceMin");
    let experience_min = published_experience_min
        .map(|years| years as f32)
        .unwrap_or_else(|| skills::parse_years(&experience_label));
    JobView {
        work_schedules: row.get("workSchedules"),
        id: row.get("id"),
        employer_id: row.get("employerId"),
        business_id: row.try_get::<Option<Uuid>, _>("businessId").ok().flatten(),
        title: row.try_get::<String, _>("title").unwrap_or_default(),
        description: row.try_get::<String, _>("description").unwrap_or_default(),
        skills: crate::common::pg::string_list(row, "requiredSkills"),
        category: row
            .try_get::<Option<String>, _>("jobType")
            .ok()
            .flatten()
            .unwrap_or_default(),
        employment: row
            .try_get::<Option<String>, _>("jobType")
            .ok()
            .flatten()
            .unwrap_or_else(|| "Full Time".into()),
        experience_label,
        experience_min,
        published_experience_min,
        type_label: row.get("typeLabel"),
        specialization_labels: row.get("specializationLabels"),
        qualification_id: row.get("qualificationId"),
        qualification_label: row.get("qualificationLabel"),
        qualification_required: row.get("qualificationRequired"),
        location: row
            .try_get::<Option<String>, _>("location")
            .ok()
            .flatten()
            .unwrap_or_default(),
        salary_min: salary_amount(row, "salaryMin"),
        salary_max: salary_amount(row, "salaryMax"),
        salary_period: row
            .try_get::<String, _>("salaryPeriod")
            .unwrap_or_else(|_| "MONTHLY".into()),
        work_mode_applicable: row.get("isWorkModeApplicable"),
        work_modes: row.get("workModes"),
        location_id: row.get("locationId"),
        lat: row.try_get::<Option<f64>, _>("lat").ok().flatten(),
        lng: row.try_get::<Option<f64>, _>("lng").ok().flatten(),
        business_name: row
            .try_get::<Option<String>, _>("businessName")
            .ok()
            .flatten(),
        business_ok: row.try_get::<bool, _>("business_ok").unwrap_or(false),
        published: active && status == "PUBLISHED",
        openings: row.try_get::<i32, _>("openings").unwrap_or(1),
        created_at: crate::common::pg::timestamp_utc(row, "createdAt"),
        position_id: row
            .try_get::<Option<String>, _>("positionId")
            .ok()
            .flatten(),
        driving_preferences: row.get("drivingPreferences"),
    }
}

fn weight_col(row: &sqlx::postgres::PgRow, column: &str, fallback: f32) -> f32 {
    if let Ok(value) = row.try_get::<f32, _>(column) {
        return value;
    }
    if let Ok(value) = row.try_get::<f64, _>(column) {
        return value as f32;
    }
    fallback
}

fn text_col(row: &sqlx::postgres::PgRow, column: &str) -> String {
    if let Ok(value) = row.try_get::<String, _>(column) {
        return value;
    }
    row.try_get::<Option<String>, _>(column)
        .ok()
        .flatten()
        .unwrap_or_default()
}

// Missing salary bounds are absent, not zero. Preserve currency precision
// for the API and only convert to f32 inside the ranking calculation.
pub(crate) fn salary_amount(row: &sqlx::postgres::PgRow, column: &str) -> Option<f64> {
    row.try_get::<rust_decimal::Decimal, _>(column)
        .ok()
        .and_then(|v| v.to_f64())
        .or_else(|| row.try_get::<f64, _>(column).ok())
        .or_else(|| row.try_get::<i32, _>(column).ok().map(f64::from))
}

fn num(row: &sqlx::postgres::PgRow, column: &str) -> f32 {
    if let Ok(Some(value)) = row.try_get::<Option<f64>, _>(column) {
        return value as f32;
    }
    if let Ok(value) = row.try_get::<f64, _>(column) {
        return value as f32;
    }
    if let Ok(Some(value)) = row.try_get::<Option<i32>, _>(column) {
        return value as f32;
    }
    if let Ok(value) = row.try_get::<i32, _>(column) {
        return value as f32;
    }
    if let Ok(Some(value)) = row.try_get::<Option<rust_decimal::Decimal>, _>(column) {
        return value.to_f64().unwrap_or(0.0) as f32;
    }
    0.0
}

async fn job_similarities(
    state: &AppState,
    job_ids: &[Uuid],
    seeker: &Seeker,
) -> HashMap<Uuid, f32> {
    let vector = super::embeddings::embed_text(&super::embeddings::candidate_text(
        &seeker.roles,
        &seeker.skills,
        &format!("{} years", seeker.years),
    ));
    similarities(
        state,
        r#"SELECT "jobPostId" AS id, 1 - (embedding <=> $1::vector) AS sim
           FROM job_embeddings WHERE "jobPostId" = ANY($2)"#,
        job_ids,
        vector.as_deref(),
    )
    .await
}

async fn candidate_similarities(
    state: &AppState,
    profile_ids: &[Uuid],
    job: &JobView,
) -> HashMap<Uuid, f32> {
    let vector = super::embeddings::embed_text(&super::embeddings::job_text(
        &job.title,
        &job.category,
        &job.description,
        &job.skills,
    ));
    similarities(
        state,
        r#"SELECT "talentProfileId" AS id, 1 - (embedding <=> $1::vector) AS sim
           FROM candidate_embeddings WHERE "talentProfileId" = ANY($2)"#,
        profile_ids,
        vector.as_deref(),
    )
    .await
}

async fn similarities(
    state: &AppState,
    sql: &str,
    ids: &[Uuid],
    vector: Option<&[f32]>,
) -> HashMap<Uuid, f32> {
    let Some(vector) = vector else {
        return HashMap::new();
    };
    if ids.is_empty() {
        return HashMap::new();
    }
    let Ok(rows) = sqlx::query(sql)
        .bind(super::embeddings::to_literal(vector))
        .bind(ids)
        .fetch_all(&state.db)
        .await
    else {
        return HashMap::new();
    };
    rows.into_iter()
        .filter_map(|row| {
            let id = row.try_get::<Uuid, _>("id").ok()?;
            let sim = row
                .try_get::<f64, _>("sim")
                .ok()
                .map(|value| value as f32)
                .or_else(|| row.try_get::<f32, _>("sim").ok())?;
            Some((id, sim))
        })
        .collect()
}

async fn load_related(state: &AppState) -> Vec<(String, String)> {
    let Ok(rows) = sqlx::query(
        r#"SELECT a."normalizedName" AS left_name, b."normalizedName" AS right_name
           FROM skill_related r
           JOIN skills a ON a.id = r."skillId"
           JOIN skills b ON b.id = r."relatedSkillId""#,
    )
    .fetch_all(&state.db)
    .await
    else {
        return vec![];
    };
    rows.into_iter()
        .filter_map(|row| {
            Some((
                row.try_get::<String, _>("left_name").ok()?,
                row.try_get::<String, _>("right_name").ok()?,
            ))
        })
        .collect()
}

async fn load_weights(state: &AppState) -> MatchingWeights {
    if let Ok(Some(cached)) = state.redis.get("matching:config").await {
        if let Ok(value) = serde_json::from_str::<Value>(&cached) {
            return MatchingWeights::from_row(
                value["skill"].as_f64().unwrap_or(30.0) as f32,
                value["category"].as_f64().unwrap_or(25.0) as f32,
                value["distance"].as_f64().unwrap_or(15.0) as f32,
                value["employment"].as_f64().unwrap_or(10.0) as f32,
                value["salary"].as_f64().unwrap_or(10.0) as f32,
                value["experience"].as_f64().unwrap_or(5.0) as f32,
                value["availability"].as_f64().unwrap_or(5.0) as f32,
                value["semantic"].as_f64().unwrap_or(0.0) as f32,
            );
        }
    }
    let weights = match sqlx::query(
        r#"SELECT skill_weight, category_weight, distance_weight, employment_type_weight,
                  salary_weight, experience_weight, availability_weight, semantic_weight
           FROM matching_config WHERE id = 1"#,
    )
    .fetch_optional(&state.db)
    .await
    {
        Ok(Some(row)) => MatchingWeights::from_row(
            weight_col(&row, "skill_weight", 30.0),
            weight_col(&row, "category_weight", 25.0),
            weight_col(&row, "distance_weight", 15.0),
            weight_col(&row, "employment_type_weight", 10.0),
            weight_col(&row, "salary_weight", 10.0),
            weight_col(&row, "experience_weight", 5.0),
            weight_col(&row, "availability_weight", 5.0),
            weight_col(&row, "semantic_weight", 0.0),
        ),
        _ => MatchingWeights::default(),
    };
    let _ = state
        .redis
        .set(
            "matching:config",
            &json!({
                "skill": weights.skill,
                "category": weights.category,
                "distance": weights.distance,
                "employment": weights.employment_type,
                "salary": weights.salary,
                "experience": weights.experience,
                "availability": weights.availability,
                "semantic": weights.semantic,
            })
            .to_string(),
            300,
        )
        .await;
    weights
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn invitation_targets_do_not_expose_profiles() {
        let id = Uuid::new_v4();
        assert_eq!(
            invitation_target(id, 89.9),
            json!({"candidateId":id, "matchScore":90})
        );
    }
}
