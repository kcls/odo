//! SAML default role admin CRUD (odo-auth saml/admin/default-role/*), and
//! the role-delete guard that protects default roles.
//!
//! Requires the `e2e.odo.admin` and `e2e.odo.staff` test users. A default
//! role applies to every SAML sign-in on the install, so these tests keep
//! theirs inactive except for one update round-trip, and use a role with
//! no permissions. The grant itself (sign-in -> role) is covered by the
//! pgTAP suite (tests/db/odo/saml_default_role_tests.sql): completing a
//! SAML sign-in needs an IdP this suite doesn't have.

use integration_tests::*;
use serde_json::json;

fn saml_base(path: &str) -> String {
    format!("{}/api/v1/odo/auth/saml/admin{}", auth_base(), path)
}

fn authz_base(path: &str) -> String {
    format!("{}/api/v1/odo/auth/authz{}", auth_base(), path)
}

fn unique(tag: &str) -> String {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    format!("itest-{tag}-{nanos}")
}

async fn post(
    c: &reqwest::Client,
    token: &str,
    url: String,
    body: serde_json::Value,
) -> reqwest::Response {
    c.post(url)
        .headers(auth_header(token))
        .json(&body)
        .send()
        .await
        .unwrap()
}

#[tokio::test]
async fn unauthenticated_rejected() {
    let c = client();
    let resp = c
        .post(saml_base("/default-role/list"))
        .json(&json!({}))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 401);
}

#[tokio::test]
async fn staff_denied() {
    let c = client();
    let token = staff_token(&c).await;

    let resp = post(&c, &token, saml_base("/default-role/list"), json!({})).await;
    assert_eq!(resp.status(), 403);

    let resp = post(
        &c,
        &token,
        saml_base("/default-role/create"),
        json!({"role": "odo-admin", "is_active": false}),
    )
    .await;
    assert_eq!(resp.status(), 403);
}

#[tokio::test]
async fn default_role_lifecycle() {
    let c = client();
    let token = odo_admin_token(&c).await;
    let role_code = unique("defaultrole");

    let resp = post(
        &c,
        &token,
        authz_base("/role/create"),
        json!({"code": role_code, "label": "Default Role Test"}),
    )
    .await;
    assert_eq!(resp.status(), 200);

    // Create inactive: an active default would reach any SAML sign-in.
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/create"),
        json!({"role": role_code, "is_active": false}),
    )
    .await;
    assert_eq!(resp.status(), 200);
    let row: serde_json::Value = resp.json().await.unwrap();
    let id = row["id"].as_i64().unwrap();
    assert_eq!(row["role"], role_code.as_str());
    assert_eq!(row["role_label"], "Default Role Test");
    assert_eq!(row["is_active"], false);

    // A role is a default role at most once.
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/create"),
        json!({"role": role_code, "is_active": false}),
    )
    .await;
    assert_eq!(resp.status(), 409);
    let err: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(err["code"], "DEFAULT_ROLE_EXISTS");

    // Unknown role -> 404; blank role -> 400.
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/create"),
        json!({"role": "no-such-role", "is_active": false}),
    )
    .await;
    assert_eq!(resp.status(), 404);
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/create"),
        json!({"role": "  ", "is_active": false}),
    )
    .await;
    assert_eq!(resp.status(), 400);

    // Listed, found by its code or its label, and by status.
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/list"),
        json!({"search": role_code}),
    )
    .await;
    assert_eq!(resp.status(), 200);
    let page: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(page["total"], 1);
    assert_eq!(page["rows"][0]["id"], id);

    let resp = post(
        &c,
        &token,
        saml_base("/default-role/list"),
        json!({"search": "default role test", "is_active": false}),
    )
    .await;
    let page: serde_json::Value = resp.json().await.unwrap();
    let ids: Vec<i64> = page["rows"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|r| r["id"].as_i64())
        .collect();
    assert!(ids.contains(&id), "label search finds it: {page}");

    let resp = post(
        &c,
        &token,
        saml_base("/default-role/list"),
        json!({"search": role_code, "is_active": true}),
    )
    .await;
    let page: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(
        page["total"], 0,
        "an inactive default is not listed as active"
    );

    // Activate and deactivate again straight away: the role has no
    // permissions, and the window is a moment.
    for active in [true, false] {
        let resp = post(
            &c,
            &token,
            saml_base("/default-role/update"),
            json!({"id": id, "is_active": active}),
        )
        .await;
        assert_eq!(resp.status(), 200);
        let row: serde_json::Value = resp.json().await.unwrap();
        assert_eq!(row["is_active"], active);
    }

    // The role can't be deleted while it is a default role.
    let resp = post(
        &c,
        &token,
        authz_base("/role/delete"),
        json!({"code": role_code}),
    )
    .await;
    assert_eq!(resp.status(), 409);
    let err: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(err["code"], "ROLE_SAML_DEFAULT");

    // Delete the default role, then again (404), then the role.
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/delete"),
        json!({"id": id}),
    )
    .await;
    assert_eq!(resp.status(), 200);
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/delete"),
        json!({"id": id}),
    )
    .await;
    assert_eq!(resp.status(), 404);
    let resp = post(
        &c,
        &token,
        saml_base("/default-role/update"),
        json!({"id": id, "is_active": true}),
    )
    .await;
    assert_eq!(resp.status(), 404);

    let resp = post(
        &c,
        &token,
        authz_base("/role/delete"),
        json!({"code": role_code}),
    )
    .await;
    assert_eq!(resp.status(), 200);
}
