//! Exercise the admin writes and the same public reads used by both mobile flows.
use super::{api, fixture, json, sign_access, user, AppState, JwtClaims, Router, Uuid, Value};

const BASE: &str = "/hiring/catalogue";

fn staff(state: &AppState, page: &str) -> String {
    sign_access(
        state,
        &JwtClaims {
            sub: "env-admin".into(),
            phoneNumber: None,
            role: Some("ADMIN".into()),
            staffRole: Some("STAFF".into()),
            pages: vec![page.into()],
            username: None,
            displayName: None,
            r#type: None,
            exp: None,
            iat: None,
        },
    )
    .unwrap()
}

struct Catalogue {
    app: Router,
    admin: String,
}

impl Catalogue {
    async fn new() -> Self {
        let (state, app) = fixture().await;
        Self {
            app,
            admin: staff(&state, "master-entries"),
        }
    }

    async fn request(&self, method: &str, path: &str, data: Value, expected: u16) -> Value {
        let token = if path.starts_with("/admin/") {
            self.admin.as_str()
        } else {
            ""
        };
        let (status, body) = api(&self.app, token, method, &format!("{BASE}{path}"), data).await;
        assert_eq!(status, expected, "{method} {path}: {body}");
        body
    }

    async fn get(&self, path: &str) -> Value {
        self.request("GET", path, Value::Null, 200).await
    }

    async fn create(&self, kind: &str, data: Value) -> String {
        let result = self
            .request("POST", &format!("/admin/{kind}"), data, 200)
            .await;
        let id = result["id"].as_str().unwrap();
        assert!(!id.is_empty());
        id.to_owned()
    }

    async fn patch(&self, kind: &str, id: &str, changes: Value) {
        self.request("PATCH", &format!("/admin/{kind}/{id}"), changes, 200)
            .await;
    }

    async fn sector(&self) -> String {
        self.create(
            "sectors",
            json!({"label":format!("Engineering {}", Uuid::new_v4())}),
        )
        .await
    }

    async fn position(&self, sector: &str) -> String {
        self.create(
            "positions",
            json!({
                "label":format!("Technician {}", Uuid::new_v4()), "sectorId":sector
            }),
        )
        .await
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL hiring catalogue"]
async fn work_mode_visibility_tracks_admin_changes_on_cached_public_reads() {
    let c = Catalogue::new().await;
    let sector = c.sector().await;
    let position = c.position(&sector).await;
    let flag = "isWorkModeApplicable";
    let detail = format!("/positions/{position}");
    let search = format!("/positions?sectorId={sector}");
    assert_eq!(c.get(&detail).await[flag], true);
    assert_eq!(c.get(&search).await["items"][0][flag], true);

    c.patch(
        "positions",
        &position,
        json!({"is_work_mode_applicable":false}),
    )
    .await;
    c.patch(
        "positions",
        &position,
        json!({"drivingPreferencesEnabled":true}),
    )
    .await;
    assert_eq!(c.get(&detail).await[flag], false);
    assert_eq!(c.get(&search).await["items"][0][flag], false);
    assert_eq!(c.get(&format!("/admin{detail}")).await[flag], false);
    c.patch("positions", &position, json!({(flag):true})).await;
    let updated = c.get(&detail).await;
    assert_eq!(updated[flag], true);
    assert_eq!(updated["drivingPreferencesEnabled"], true);

    let hidden = c
        .create(
            "positions",
            json!({"label":format!("Custom {}", Uuid::new_v4()), "sectorId":sector, (flag):false}),
        )
        .await;
    assert_eq!(c.get(&format!("/positions/{hidden}")).await[flag], false);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL hiring catalogue"]
async fn driving_preferences_follow_the_admin_setting_on_cached_public_reads() {
    let c = Catalogue::new().await;
    let sector = c.sector().await;
    let position = c.position(&sector).await;
    let detail = format!("/positions/{position}");
    let search = format!("/positions?sectorId={sector}");
    let flag = "drivingPreferencesEnabled";
    assert_eq!(c.get(&detail).await[flag], false);
    assert_eq!(c.get(&search).await["items"][0][flag], false);
    c.request(
        "PATCH",
        &format!("/admin{detail}"),
        json!({"drivingPreferencesEnabled":"true"}),
        400,
    )
    .await;
    for enabled in [true, false] {
        c.patch(
            "positions",
            &position,
            json!({"drivingPreferencesEnabled":enabled}),
        )
        .await;
        c.patch("positions", &position, json!({"subtitle":"Updated"}))
            .await;
        assert_eq!(c.get(&detail).await[flag], enabled);
        assert_eq!(c.get(&search).await["items"][0][flag], enabled);
        assert_eq!(c.get(&format!("/admin{detail}")).await[flag], enabled);
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL hiring catalogue"]
async fn catalogue_refreshes_cached_lists_and_respects_each_sector_mapping() {
    let c = Catalogue::new().await;
    let before = c.get("").await;
    let sector = c.sector().await;
    let second = c.sector().await;
    let snapshot = c.get("").await;
    assert!(snapshot["cacheVersion"].as_i64().unwrap() > before["cacheVersion"].as_i64().unwrap());
    assert!(snapshot["sectors"]
        .as_array()
        .unwrap()
        .iter()
        .any(|s| s["id"] == sector));
    let first_list = format!("/positions?sectorId={sector}");
    let second_list = format!("/positions?sectorId={second}");
    assert_eq!(c.get(&first_list).await["total"], 0);
    let position = c.position(&sector).await;
    let detail = format!("/positions/{position}");
    assert_eq!(c.get(&first_list).await["items"][0]["id"], position);
    assert_eq!(c.get(&second_list).await["total"], 0);
    assert_eq!(c.get(&detail).await["sectors"][0]["id"], sector);

    let label = format!("Supervisor {}", Uuid::new_v4());
    c.patch(
        "positions",
        &position,
        json!({"label": label, "sectorIds":[sector,second]}),
    )
    .await;
    assert_eq!(c.get(&first_list).await["items"][0]["label"], label);
    assert_eq!(c.get(&second_list).await["items"][0]["id"], position);
    c.patch("sectors", &sector, json!({"isActive":false})).await;
    assert_eq!(c.get(&first_list).await["total"], 0);
    let visible = c.get(&detail).await;
    assert_eq!(visible["sectors"].as_array().unwrap().len(), 1);
    assert_eq!(visible["sectors"][0]["id"], second);
    c.patch("sectors", &second, json!({"isActive":false})).await;
    c.request("GET", &detail, Value::Null, 404).await;
    c.patch("sectors", &second, json!({"isActive":true})).await;
    assert_eq!(c.get(&detail).await["id"], position);

    c.patch("positions", &position, json!({"isActive":false}))
        .await;
    assert_eq!(c.get(&second_list).await["total"], 0);
    c.request("GET", &detail, Value::Null, 404).await;
    let admin = c.get(&format!("/admin{second_list}")).await;
    assert_eq!(admin["items"][0]["isActive"], false);
    c.patch("positions", &position, json!({"isActive":true}))
        .await;
    assert_eq!(c.get(&second_list).await["items"][0]["id"], position);
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL hiring catalogue"]
async fn catalogue_distinguishes_per_position_links_from_shared_skill_status() {
    let c = Catalogue::new().await;
    let sector = c.sector().await;
    let first = c.position(&sector).await;
    let second = c.position(&sector).await;
    let a = format!("/positions/{first}");
    let b = format!("/positions/{second}");
    assert_eq!(c.get(&a).await["skills"], json!([]));
    let key = Uuid::new_v4().simple().to_string();
    let skill = c
        .create(
            "skills",
            json!({
                "positionId":first, "label":format!("Assembly {key}"), "tier":"suggested"
            }),
        )
        .await;
    assert_eq!(c.get(&a).await["skills"][0]["id"], skill);
    assert_eq!(c.get(&b).await["skills"], json!([]));
    let search = c.get(&format!("/admin/skills?q={key}&limit=1")).await;
    assert_eq!(search["total"], 1);
    assert_eq!(search["items"][0]["id"], skill);

    let link = |position: &str, active: bool| {
        json!({
            "positionId":position,"skillId":skill,"isActive":active,"tier":"more"
        })
    };
    let path = "/admin/position-skills";
    c.request("POST", path, link(&second, true), 200).await;
    assert_eq!(c.get(&b).await["skills"][0]["tier"], "more");
    assert_eq!(c.get(&a).await["skills"][0]["tier"], "suggested");
    c.request("POST", path, link(&first, false), 200).await;
    assert_eq!(c.get(&a).await["skills"], json!([]));
    assert_eq!(c.get(&b).await["skills"][0]["id"], skill);
    let admin = c.get(&format!("/admin{a}")).await;
    assert_eq!(admin["skills"][0]["linkActive"], false);
    assert_eq!(admin["skills"][0]["skillActive"], true);
    c.patch("skills", &skill, json!({"isActive":false})).await;
    assert_eq!(c.get(&b).await["skills"], json!([]));
    let label = format!("Inspection {key}");
    c.patch("skills", &skill, json!({"isActive":true,"label":label}))
        .await;
    assert_eq!(c.get(&b).await["skills"][0]["label"], label);
    assert_eq!(c.get(&a).await["skills"], json!([]));
    c.request("POST", path, link(&first, true), 200).await;
    let refreshed = c.get(&a).await;
    assert_eq!(refreshed["skills"].as_array().unwrap().len(), 1);
    assert_eq!(refreshed["skills"][0]["id"], skill);
    assert_eq!(refreshed["skills"][0]["tier"], "more");
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL hiring catalogue"]
async fn catalogue_requires_master_access_and_rejects_invalid_or_duplicate_records() {
    let (state, app) = fixture().await;
    let (_, customer) = user(&state).await;
    let path = format!("{BASE}/admin/sectors");
    let label = format!("Healthcare {}", Uuid::new_v4());
    let body = json!({"label":label});
    for (token, expected) in [
        (String::new(), 401),
        (customer, 403),
        (staff(&state, "bookings"), 403),
    ] {
        assert_eq!(
            api(&app, &token, "POST", &path, body.clone()).await.0,
            expected
        );
        assert_eq!(
            api(
                &app,
                &token,
                "GET",
                &format!("{BASE}/admin/snapshot"),
                Value::Null
            )
            .await
            .0,
            expected
        );
    }
    let c = Catalogue {
        app,
        admin: staff(&state, "master-entries"),
    };
    c.request("POST", "/admin/sectors", json!({"label":"  "}), 400)
        .await;
    c.create("sectors", body).await;
    c.request(
        "POST",
        "/admin/sectors",
        json!({"label":format!(" {} ",label.to_uppercase())}),
        409,
    )
    .await;
    let missing = Uuid::new_v4().to_string();
    let key = Uuid::new_v4().simple().to_string();
    for (kind, payload) in [
        ("positions", json!({"label":key, "sectorId":missing})),
        (
            "skills",
            json!({"label":key, "positionId":missing,"tier":"suggested"}),
        ),
    ] {
        let url = format!("{BASE}/admin/{kind}");
        let (status, error) = api(&c.app, &c.admin, "POST", &url, payload).await;
        assert!(matches!(status, 400 | 404), "{kind}: {status} {error}");
        let result = c.get(&format!("/admin/{kind}?q={key}")).await;
        assert_eq!(
            result["total"], 0,
            "invalid mapping left an orphan in {kind}"
        );
    }
}

#[tokio::test]
#[ignore = "Requires the isolated PostgreSQL hiring catalogue"]
async fn concurrent_adds_and_invalid_edits_preserve_the_original_mapping() {
    let c = Catalogue::new().await;
    let sector = c.sector().await;
    let label = format!("Systems operator {}", Uuid::new_v4());
    let path = format!("{BASE}/admin/positions");
    let add = || {
        api(
            &c.app,
            &c.admin,
            "POST",
            &path,
            json!({"label":label,"sectorId":sector}),
        )
    };
    let (first, second) = tokio::join!(add(), add());
    let mut statuses = [first.0, second.0];
    statuses.sort();
    assert_eq!(statuses, [200, 409]);
    let rows = c.get(&format!("/positions?sectorId={sector}")).await;
    assert_eq!(rows["total"], 1);
    let id = rows["items"][0]["id"].as_str().unwrap();
    c.request(
        "PATCH",
        &format!("/admin/positions/{id}"),
        json!({"label":"Changed","sectorIds":[]}),
        400,
    )
    .await;
    for (name, tier) in [("Wiring, Painting", "more"), ("Installation", "unknown")] {
        c.request(
            "POST",
            "/admin/skills",
            json!({"label":name,"positionId":id,"tier":tier}),
            400,
        )
        .await;
    }
    let detail = c.get(&format!("/positions/{id}")).await;
    assert_eq!(detail["label"], label);
    assert_eq!(detail["sectors"][0]["id"], sector);
    assert_eq!(detail["skills"], json!([]));
}
