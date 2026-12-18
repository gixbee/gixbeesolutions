use anyhow::{Context, Result};
use redis::aio::{ConnectionManager, ConnectionManagerConfig};
use redis::AsyncCommands;
use serde_json::json;
use tokio::sync::Mutex;

const GEO_INDEX: &str = "workers:geo";
const SKILL_INDEX_PREFIX: &str = "skill:index:";
pub(crate) const OPTIONAL_REDIS_TIMEOUT: std::time::Duration =
    std::time::Duration::from_millis(250);

#[derive(Debug, Clone)]
pub struct WorkerLocationSnapshot {
    pub lat: f64,
    pub lng: f64,
    pub timestamp_ms: Option<i64>,
}

pub struct RedisStore {
    /// Cheap to clone; multiplexes commands without a process-wide lock.
    client: std::sync::OnceLock<ConnectionManager>,
    allow_memory_fallback: bool,
    mem_kv: Mutex<std::collections::HashMap<String, (String, Option<std::time::Instant>)>>,
    mem_sets: Mutex<std::collections::HashMap<String, std::collections::HashSet<String>>>,
    mem_zsets: Mutex<std::collections::HashMap<String, std::collections::HashMap<String, f64>>>,
    mem_geo: Mutex<std::collections::HashMap<String, (f64, f64)>>,
}

impl RedisStore {
    #[cfg(test)]
    pub fn for_tests() -> Self {
        Self::empty(true)
    }

    fn empty(allow_memory_fallback: bool) -> Self {
        Self {
            client: std::sync::OnceLock::new(),
            allow_memory_fallback,
            mem_kv: Mutex::new(Default::default()),
            mem_sets: Mutex::new(Default::default()),
            mem_zsets: Mutex::new(Default::default()),
            mem_geo: Mutex::new(Default::default()),
        }
    }

    pub async fn connect(
        url: Option<&str>,
        allow_memory_fallback: bool,
    ) -> Result<std::sync::Arc<Self>> {
        let store = std::sync::Arc::new(Self::empty(allow_memory_fallback));
        let Some(url) = url else { return Ok(store) };
        let client = redis::Client::open(url).context("invalid redis url")?;
        let config = ConnectionManagerConfig::new()
            .set_connection_timeout(std::time::Duration::from_secs(1))
            .set_response_timeout(std::time::Duration::from_secs(2));
        if let Ok(Ok(connection)) = tokio::time::timeout(
            std::time::Duration::from_secs(2),
            ConnectionManager::new_with_config(client.clone(), config.clone()),
        )
        .await
        {
            let _ = store.client.set(connection);
        } else {
            tracing::warn!("Redis unavailable at startup; retrying in background");
            let weak = std::sync::Arc::downgrade(&store);
            tokio::spawn(async move {
                while let Some(store) = weak.upgrade() {
                    if let Ok(Ok(connection)) = tokio::time::timeout(
                        std::time::Duration::from_secs(2),
                        ConnectionManager::new_with_config(client.clone(), config.clone()),
                    )
                    .await
                    {
                        let _ = store.client.set(connection);
                        break;
                    }
                    drop(store);
                    tokio::time::sleep(std::time::Duration::from_secs(5)).await;
                }
            });
        }
        Ok(store)
    }

    fn conn(&self) -> Option<ConnectionManager> {
        self.client.get().cloned()
    }

    fn skill_key(skill: &str) -> String {
        format!("{}{}", SKILL_INDEX_PREFIX, skill.to_lowercase().trim())
    }

    fn haversine_km(lat1: f64, lng1: f64, lat2: f64, lng2: f64) -> f64 {
        let r = 6371.0;
        let d_lat = (lat2 - lat1).to_radians();
        let d_lng = (lng2 - lng1).to_radians();
        let a = (d_lat / 2.0).sin().powi(2)
            + lat1.to_radians().cos() * lat2.to_radians().cos() * (d_lng / 2.0).sin().powi(2);
        let c = 2.0 * a.sqrt().atan2((1.0 - a).sqrt());
        r * c
    }

    pub fn is_ready(&self) -> bool {
        self.client.get().is_some()
    }

    pub async fn ping(&self) -> bool {
        let Some(mut c) = self.conn() else {
            return false;
        };
        redis::cmd("PING")
            .query_async::<String>(&mut c)
            .await
            .map(|r| r == "PONG")
            .unwrap_or(false)
    }

    fn assert_fallback(&self, op: &str) -> Result<()> {
        if self.is_ready() || self.allow_memory_fallback {
            Ok(())
        } else {
            anyhow::bail!("Redis unavailable for {op} (in-memory fallback disabled)")
        }
    }

    pub async fn set(&self, key: &str, value: &str, ttl_secs: u64) -> Result<()> {
        self.assert_fallback("set")?;
        if let Some(mut c) = self.conn() {
            let _: () = c.set_ex(key, value, ttl_secs).await?;
        } else {
            let mut m = self.mem_kv.lock().await;
            m.insert(
                key.to_string(),
                (
                    value.to_string(),
                    Some(std::time::Instant::now() + std::time::Duration::from_secs(ttl_secs)),
                ),
            );
        }
        Ok(())
    }

    pub async fn get(&self, key: &str) -> Result<Option<String>> {
        self.assert_fallback("get")?;
        if let Some(mut c) = self.conn() {
            let v: Option<String> = c.get(key).await?;
            Ok(v)
        } else {
            let mut m = self.mem_kv.lock().await;
            if let Some((val, exp)) = m.get(key) {
                if let Some(e) = exp {
                    if std::time::Instant::now() > *e {
                        m.remove(key);
                        return Ok(None);
                    }
                }
                Ok(Some(val.clone()))
            } else {
                Ok(None)
            }
        }
    }

    pub async fn del(&self, key: &str) -> Result<()> {
        self.assert_fallback("del")?;
        if let Some(mut c) = self.conn() {
            let _: () = c.del(key).await?;
        } else {
            self.mem_kv.lock().await.remove(key);
        }
        Ok(())
    }

    pub async fn hincr(&self, key: &str, field: &str, delta: i64) -> Result<i64> {
        self.assert_fallback("hincr")?;
        if let Some(mut c) = self.conn() {
            let v: i64 = redis::cmd("HINCRBY")
                .arg(key)
                .arg(field)
                .arg(delta)
                .query_async(&mut c)
                .await?;
            Ok(v)
        } else {
            let composite = format!("{key}\x1f{field}");
            let mut m = self.mem_kv.lock().await;
            let cur = m
                .get(&composite)
                .and_then(|(s, _)| s.parse::<i64>().ok())
                .unwrap_or(0);
            let next = cur + delta;
            m.insert(composite, (next.to_string(), None));
            Ok(next)
        }
    }

    pub async fn hset_nx(&self, key: &str, field: &str, value: &str) -> Result<bool> {
        self.assert_fallback("hsetnx")?;
        if let Some(mut c) = self.conn() {
            let created: bool = redis::cmd("HSETNX")
                .arg(key)
                .arg(field)
                .arg(value)
                .query_async(&mut c)
                .await?;
            Ok(created)
        } else {
            let composite = format!("{key}\x1f{field}");
            let mut m = self.mem_kv.lock().await;
            if m.contains_key(&composite) {
                return Ok(false);
            }
            m.insert(composite, (value.to_string(), None));
            Ok(true)
        }
    }

    pub async fn hgetall_u64(&self, key: &str) -> Result<std::collections::HashMap<String, u64>> {
        self.assert_fallback("hgetall")?;
        if let Some(mut c) = self.conn() {
            let map: std::collections::HashMap<String, String> =
                redis::cmd("HGETALL").arg(key).query_async(&mut c).await?;
            Ok(map
                .into_iter()
                .filter_map(|(k, v)| v.parse::<u64>().ok().map(|n| (k, n)))
                .collect())
        } else {
            let prefix = format!("{key}\x1f");
            let m = self.mem_kv.lock().await;
            Ok(m.iter()
                .filter_map(|(k, (v, _))| {
                    k.strip_prefix(&prefix)
                        .and_then(|field| v.parse::<u64>().ok().map(|n| (field.to_string(), n)))
                })
                .collect())
        }
    }

    /// Shared atomic five-minute limits, scoped by action and optional IP.
    pub async fn allow_attempt(
        &self,
        key: &str,
        ip_key: Option<&str>,
        limit: u32,
        ip_limit: u32,
    ) -> Result<bool> {
        let mut client = self
            .conn()
            .context("Redis unavailable for request limits")?;
        let keys: Vec<&str> = std::iter::once(key).chain(ip_key).collect();
        let allowed: i32 = redis::cmd("EVAL")
            .arg(
                r#"
            for i, key in ipairs(KEYS) do
                if tonumber(redis.call('GET', key) or '0') >= tonumber(ARGV[i]) then
                    return 0
                end
            end
            for _, key in ipairs(KEYS) do
                if redis.call('INCR', key) == 1 then redis.call('EXPIRE', key, 300) end
            end
            return 1
        "#,
            )
            .arg(keys.len())
            .arg(keys)
            .arg(limit)
            .arg(ip_limit)
            .query_async(&mut client)
            .await?;
        Ok(allowed == 1)
    }

    pub async fn save_otp(&self, key: &str, otp: &str) -> Result<()> {
        self.set(key, otp, 300).await
    }

    pub async fn consume_otp(&self, key: &str) -> Result<Option<String>> {
        self.assert_fallback("consumeOtp")?;
        if let Some(mut c) = self.conn() {
            let script = redis::Script::new(
                "local v = redis.call('GET', KEYS[1]); if v then redis.call('DEL', KEYS[1]); end; return v",
            );
            let val: Option<String> = script.key(key).invoke_async(&mut c).await?;
            Ok(val)
        } else {
            let mut m = self.mem_kv.lock().await;
            if let Some((val, exp)) = m.remove(key) {
                if let Some(e) = exp {
                    if std::time::Instant::now() > e {
                        return Ok(None);
                    }
                }
                Ok(Some(val))
            } else {
                Ok(None)
            }
        }
    }

    pub async fn sadd(&self, key: &str, member: &str) -> Result<()> {
        self.sadd_with_ttl(key, member, None).await
    }

    pub async fn sadd_with_ttl(
        &self,
        key: &str,
        member: &str,
        ttl_secs: Option<u64>,
    ) -> Result<()> {
        self.assert_fallback("sadd")?;
        if let Some(mut c) = self.conn() {
            let _: () = c.sadd(key, member).await?;
            if let Some(ttl) = ttl_secs {
                let _: () = c.expire(key, ttl as i64).await?;
            }
        } else {
            self.mem_sets
                .lock()
                .await
                .entry(key.to_string())
                .or_default()
                .insert(member.to_string());
        }
        Ok(())
    }

    pub async fn srem(&self, key: &str, member: &str) -> Result<()> {
        self.assert_fallback("srem")?;
        if let Some(mut c) = self.conn() {
            let _: () = c.srem(key, member).await?;
        } else if let Some(set) = self.mem_sets.lock().await.get_mut(key) {
            set.remove(member);
        }
        Ok(())
    }

    pub async fn smembers(&self, key: &str) -> Result<Vec<String>> {
        self.assert_fallback("smembers")?;
        if let Some(mut c) = self.conn() {
            let members: Vec<String> = c.smembers(key).await?;
            Ok(members)
        } else {
            Ok(self
                .mem_sets
                .lock()
                .await
                .get(key)
                .map(|s| s.iter().cloned().collect())
                .unwrap_or_default())
        }
    }

    pub async fn zadd(&self, key: &str, score: f64, member: &str, ttl_secs: u64) -> Result<()> {
        self.assert_fallback("zadd")?;
        if let Some(mut c) = self.conn() {
            let _: () = redis::cmd("ZADD")
                .arg(key)
                .arg(score)
                .arg(member)
                .query_async(&mut c)
                .await?;
            let _: () = c.expire(key, ttl_secs as i64).await?;
        } else {
            let mut m = self.mem_zsets.lock().await;
            m.entry(key.to_string())
                .or_default()
                .insert(member.to_string(), score);
        }
        Ok(())
    }

    pub async fn zrem(&self, key: &str, member: &str) -> Result<()> {
        self.assert_fallback("zrem")?;
        if let Some(mut c) = self.conn() {
            let _: () = c.zrem(key, member).await?;
        } else if let Some(set) = self.mem_zsets.lock().await.get_mut(key) {
            set.remove(member);
        }
        Ok(())
    }

    pub async fn zrange_rev(&self, key: &str) -> Result<Vec<String>> {
        self.assert_fallback("zrange")?;
        if let Some(mut c) = self.conn() {
            let members: Vec<String> = redis::cmd("ZREVRANGE")
                .arg(key)
                .arg(0)
                .arg(-1)
                .query_async(&mut c)
                .await?;
            Ok(members)
        } else {
            let mut members: Vec<(String, f64)> = self
                .mem_zsets
                .lock()
                .await
                .get(key)
                .map(|m| m.iter().map(|(k, v)| (k.clone(), *v)).collect())
                .unwrap_or_default();
            members.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
            Ok(members.into_iter().map(|(k, _)| k).collect())
        }
    }

    pub async fn add_pending_booking(&self, worker_id: &str, booking_id: &str) -> Result<()> {
        let key = format!("worker:pending:{worker_id}");
        self.zadd(
            &key,
            chrono::Utc::now().timestamp_millis() as f64,
            booking_id,
            120,
        )
        .await
    }

    pub async fn remove_pending_booking(&self, worker_id: &str, booking_id: &str) -> Result<()> {
        self.zrem(&format!("worker:pending:{worker_id}"), booking_id)
            .await
    }

    pub async fn get_pending_booking_ids(&self, worker_id: &str) -> Result<Vec<String>> {
        self.zrange_rev(&format!("worker:pending:{worker_id}"))
            .await
    }

    /// Drop every pending broadcast request for a worker. Called when the worker
    /// accepts a job (they're now busy) so leftover broadcasts they were merely
    /// notified about can't re-ring the incoming-job card on the next resume.
    pub async fn clear_pending_bookings(&self, worker_id: &str) -> Result<()> {
        let ids = self
            .get_pending_booking_ids(worker_id)
            .await
            .unwrap_or_default();
        for id in ids {
            let _ = self.remove_pending_booking(worker_id, &id).await;
        }
        Ok(())
    }

    pub async fn get_rejected_workers_for_job(
        &self,
        customer_id: &str,
        skill: &str,
    ) -> Result<Vec<String>> {
        self.smembers(&format!(
            "rejected:{}:{}",
            customer_id,
            skill.to_lowercase()
        ))
        .await
    }

    pub async fn mark_worker_rejected_job(
        &self,
        customer_id: &str,
        skill: &str,
        worker_id: &str,
    ) -> Result<()> {
        self.sadd_with_ttl(
            &format!("rejected:{}:{}", customer_id, skill.to_lowercase()),
            worker_id,
            Some(900),
        )
        .await
    }

    pub async fn cache_booking_status(
        &self,
        booking_id: &str,
        patch: &serde_json::Value,
    ) -> Result<()> {
        let key = format!("booking:status:{booking_id}");
        let existing = self
            .get(&key)
            .await?
            .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
            .unwrap_or(json!({}));
        let mut merged = existing;
        if let Some(obj) = patch.as_object() {
            for (k, v) in obj {
                if v.is_null() {
                    if let Some(m) = merged.as_object_mut() {
                        m.remove(k);
                    }
                } else {
                    merged[k] = v.clone();
                }
            }
        }
        self.set(&key, &merged.to_string(), 24 * 60 * 60).await
    }

    pub async fn update_worker_location(&self, user_id: &str, lat: f64, lng: f64) -> Result<()> {
        let payload = serde_json::json!({
            "lat": lat,
            "lng": lng,
            "timestamp": chrono::Utc::now().to_rfc3339(),
        });
        self.set(
            &format!("worker:location:{user_id}"),
            &payload.to_string(),
            3600,
        )
        .await?;
        self.geo_add(user_id, lat, lng).await
    }

    pub async fn get_worker_location(&self, user_id: &str) -> Result<Option<(f64, f64)>> {
        Ok(self
            .get_worker_location_detail(user_id)
            .await?
            .map(|loc| (loc.lat, loc.lng)))
    }

    pub async fn get_worker_location_detail(
        &self,
        user_id: &str,
    ) -> Result<Option<WorkerLocationSnapshot>> {
        for key in [
            format!("worker:location:{user_id}"),
            format!("worker:loc:{user_id}"),
        ] {
            if let Some(raw) = self.get(&key).await? {
                if let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) {
                    let lat = v.get("lat").and_then(|x| x.as_f64());
                    let lng = v.get("lng").and_then(|x| x.as_f64());
                    if let (Some(lat), Some(lng)) = (lat, lng) {
                        let timestamp_ms = v.get("timestamp").and_then(|ts| {
                            ts.as_str()
                                .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
                                .map(|dt| dt.timestamp_millis())
                                .or_else(|| ts.as_i64())
                        });
                        return Ok(Some(WorkerLocationSnapshot {
                            lat,
                            lng,
                            timestamp_ms,
                        }));
                    }
                }
            }
        }
        Ok(None)
    }

    pub async fn get_worker_status(&self, user_id: &str) -> Result<String> {
        Ok(self
            .get(&format!("worker:status:{user_id}"))
            .await?
            .unwrap_or_else(|| "available".to_string()))
    }

    pub async fn begin_worker_status_update(&self, user_id: &str) -> Result<String> {
        let token = uuid::Uuid::new_v4().to_string();
        self.set(&format!("worker:status-token:{user_id}"), &token, 3600)
            .await?;
        Ok(token)
    }

    pub async fn finish_worker_status_update(
        &self,
        user_id: &str,
        token: &str,
        status: &str,
    ) -> Result<()> {
        let token_key = format!("worker:status-token:{user_id}");
        let status_key = format!("worker:status:{user_id}");
        if let Some(mut connection) = self.conn() {
            redis::cmd("EVAL")
                .arg(
                    r#"
                if redis.call('GET', KEYS[1]) == ARGV[1] then
                    redis.call('SETEX', KEYS[2], 3600, ARGV[2])
                end
            "#,
                )
                .arg(2)
                .arg(&token_key)
                .arg(&status_key)
                .arg(token)
                .arg(status)
                .query_async::<()>(&mut connection)
                .await?;
        } else {
            self.assert_fallback("worker status update")?;
            let mut values = self.mem_kv.lock().await;
            if values
                .get(&token_key)
                .is_some_and(|(current, _)| current.as_str() == token)
            {
                values.insert(
                    status_key,
                    (
                        status.to_owned(),
                        Some(std::time::Instant::now() + std::time::Duration::from_secs(3600)),
                    ),
                );
            }
        }
        Ok(())
    }

    /// Batch status reads for workers with an explicit online state.
    pub async fn mget_worker_statuses(
        &self,
        user_ids: &[String],
    ) -> Result<std::collections::HashMap<String, String>> {
        let mut out = std::collections::HashMap::new();
        if user_ids.is_empty() {
            return Ok(out);
        }
        let keys: Vec<String> = user_ids
            .iter()
            .map(|id| format!("worker:status:{id}"))
            .collect();
        let values = self.mget_strings(&keys).await?;
        for (id, value) in user_ids.iter().zip(values.into_iter()) {
            if let Some(value) = value {
                out.insert(id.clone(), value);
            }
        }
        Ok(out)
    }

    /// Batch location JSON reads for Instant Help matching.
    pub async fn mget_worker_locations(
        &self,
        user_ids: &[String],
    ) -> Result<std::collections::HashMap<String, (f64, f64)>> {
        let mut out = std::collections::HashMap::new();
        if user_ids.is_empty() {
            return Ok(out);
        }
        let keys: Vec<String> = user_ids
            .iter()
            .map(|id| format!("worker:location:{id}"))
            .collect();
        let values = self.mget_strings(&keys).await?;
        let now = chrono::Utc::now().timestamp_millis();
        for (id, value) in user_ids.iter().zip(values.into_iter()) {
            let Some(raw) = value else { continue };
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) {
                if let (Some(lat), Some(lng)) = (
                    v.get("lat").and_then(|x| x.as_f64()),
                    v.get("lng").and_then(|x| x.as_f64()),
                ) {
                    let timestamp = v["timestamp"]
                        .as_str()
                        .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
                        .map(|dt| dt.timestamp_millis())
                        .or_else(|| v["timestamp"].as_i64());
                    if lat.is_finite()
                        && lng.is_finite()
                        && timestamp
                            .is_some_and(|stamp| (now - 120_000..=now + 5_000).contains(&stamp))
                    {
                        out.insert(id.clone(), (lat, lng));
                    }
                }
            }
        }
        Ok(out)
    }

    async fn mget_strings(&self, keys: &[String]) -> Result<Vec<Option<String>>> {
        self.assert_fallback("mget")?;
        if keys.is_empty() {
            return Ok(vec![]);
        }
        if let Some(mut c) = self.conn() {
            let mut cmd = redis::cmd("MGET");
            for key in keys {
                cmd.arg(key);
            }
            let values: Vec<Option<String>> = cmd.query_async(&mut c).await?;
            return Ok(values);
        }
        let mut out = Vec::with_capacity(keys.len());
        for key in keys {
            out.push(self.get(key).await?);
        }
        Ok(out)
    }

    pub async fn geo_add(&self, member: &str, lat: f64, lng: f64) -> Result<()> {
        self.assert_fallback("geoAdd")?;
        if let Some(mut c) = self.conn() {
            let _: () = redis::cmd("GEOADD")
                .arg(GEO_INDEX)
                .arg(lng)
                .arg(lat)
                .arg(member)
                .query_async(&mut c)
                .await?;
        } else {
            self.mem_geo
                .lock()
                .await
                .insert(member.to_string(), (lat, lng));
        }
        Ok(())
    }

    pub async fn geo_rem(&self, member: &str) -> Result<()> {
        self.assert_fallback("geoRem")?;
        if let Some(mut c) = self.conn() {
            let _: () = c.zrem(GEO_INDEX, member).await?;
        } else {
            self.mem_geo.lock().await.remove(member);
        }
        Ok(())
    }

    /// Returns nearby worker user IDs within `radius_km`, or `None` when the geo
    /// index is unavailable (cold Redis, command failure).
    pub async fn search_nearby_worker_ids(
        &self,
        lat: f64,
        lng: f64,
        radius_km: f64,
    ) -> Result<Option<Vec<String>>> {
        self.assert_fallback("geoSearch")?;
        if let Some(mut c) = self.conn() {
            let members: Result<Vec<String>, redis::RedisError> = redis::cmd("GEOSEARCH")
                .arg(GEO_INDEX)
                .arg("FROMLONLAT")
                .arg(lng)
                .arg(lat)
                .arg("BYRADIUS")
                .arg(radius_km)
                .arg("km")
                .query_async(&mut c)
                .await;
            match members {
                // GEOSEARCH returns the same empty array for a missing index
                // and for a healthy region with zero matches.
                Ok(ids) if ids.is_empty() && !c.exists::<_, bool>(GEO_INDEX).await? => Ok(None),
                Ok(ids) => Ok(Some(ids)),
                Err(e) => {
                    tracing::warn!("Redis GEOSEARCH failed: {e}");
                    Ok(None)
                }
            }
        } else if self.allow_memory_fallback {
            let geo = self.mem_geo.lock().await;
            if geo.is_empty() {
                return Ok(None);
            }
            let result: Vec<String> = geo
                .iter()
                .filter(|(_, (wlat, wlng))| Self::haversine_km(lat, lng, *wlat, *wlng) <= radius_km)
                .map(|(id, _)| id.clone())
                .collect();
            Ok(Some(result))
        } else {
            Ok(None)
        }
    }

    pub async fn index_worker_skills(&self, user_id: &str, skills: &[String]) -> Result<()> {
        for skill in skills {
            let key = Self::skill_key(skill);
            self.sadd_with_ttl(&key, user_id, Some(24 * 60 * 60))
                .await?;
        }
        Ok(())
    }

    pub async fn unindex_worker_skills(&self, user_id: &str, skills: &[String]) -> Result<()> {
        for skill in skills {
            self.srem(&Self::skill_key(skill), user_id).await?;
        }
        Ok(())
    }

    pub async fn get_worker_ids_by_skill(&self, skill: &str) -> Result<Vec<String>> {
        self.smembers(&Self::skill_key(skill)).await
    }

    pub async fn clear_worker_live_state(&self, user_id: &str, skills: &[String]) -> Result<()> {
        let _ = self.begin_worker_status_update(user_id).await;
        let _ = self.del(&format!("worker:location:{user_id}")).await;
        let _ = self.del(&format!("worker:loc:{user_id}")).await;
        let _ = self.del(&format!("worker:status:{user_id}")).await;
        let _ = self.del(&format!("worker:snapshot:{user_id}")).await;
        self.unindex_worker_skills(user_id, skills).await?;
        self.geo_rem(user_id).await
    }

    pub async fn acquire_lock(&self, key: &str, ttl_secs: u64) -> Result<bool> {
        self.assert_fallback("acquireLock")?;
        if let Some(mut c) = self.conn() {
            let ok: Option<String> = redis::cmd("SET")
                .arg(key)
                .arg("1")
                .arg("NX")
                .arg("EX")
                .arg(ttl_secs)
                .query_async(&mut c)
                .await?;
            Ok(ok.is_some())
        } else {
            let mut m = self.mem_kv.lock().await;
            if m.contains_key(key) {
                return Ok(false);
            }
            m.insert(
                key.to_string(),
                (
                    "1".to_string(),
                    Some(std::time::Instant::now() + std::time::Duration::from_secs(ttl_secs)),
                ),
            );
            Ok(true)
        }
    }
}
