//! WI #72 (R0b), AC 15: the `server/` and `errors/` wire-contract rows
//! (D10; lead ruling: this WI owns and runs them). #74's runner sends each
//! row to the in-process server over a fresh copy of the frozen seed vault
//! and compares the normalized response bytes; `MEMEX_BLESS=1` rewrites
//! mismatching rows.
//!
//! The executor speaks raw HTTP/1.1 so a row's headers go out exactly as
//! written (a row may carry its own `Authorization` or `Content-Length`).
//! Without an `Authorization` header a row gets the server's token.

#[path = "support/api_fixtures.rs"]
mod api_fixtures;
#[path = "support/server.rs"]
mod server;

use std::collections::BTreeSet;
use std::path::Path;

use serde_json::Value;

use api_fixtures::{
    api_v1_dir, bless_requested, load_rows, materialize_seed, run_rows, seed_vault_id,
    FixtureRequest, FixtureResponse, SEED_VAULT_NAME,
};
use server::{raw_request, TestServer};

async fn exec(srv: &TestServer, req: &FixtureRequest) -> FixtureResponse {
    let has = |name: &str| req.headers.keys().any(|k| k.eq_ignore_ascii_case(name));
    let mut head = format!(
        "{} {} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n",
        req.method, req.path
    );
    if !has("authorization") {
        head.push_str(&format!("Authorization: {}\r\n", srv.bearer()));
    }
    for (k, v) in &req.headers {
        head.push_str(&format!("{k}: {v}\r\n"));
    }
    let body = req.body.clone().unwrap_or_default();
    if req.body.is_some() && !has("content-length") {
        head.push_str(&format!("Content-Length: {}\r\n", body.len()));
    }
    let reply = raw_request(srv.addr(), &head, &body).await;
    FixtureResponse {
        status: reply.status,
        body: reply.body.into_bytes(),
    }
}

/// The agent token the fixtures use: the R63 `agent_token/` body (WI #205).
/// Every fixture server accepts it, so the `errors/` row that sends it gets
/// the 403 `agent_token_not_allowed`.
fn fixture_agent_token() -> String {
    response_json(&api_v1_dir().join("agent_token"), "agent_token.json")["agent_token"]
        .as_str()
        .expect("agent_token.json holds a string agent_token")
        .to_string()
}

/// Runs every Rust row of `api_v1/<domain>/` against a fresh in-process
/// server over the seed vault, with the fixture agent token.
fn run_domain(domain: &str) {
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("runtime");
    let root = tempfile::tempdir().unwrap();
    materialize_seed(root.path());
    let agent_token = fixture_agent_token();
    let srv = rt.block_on(TestServer::start_with(root, |c| {
        c.with_agent_token(agent_token)
    }));
    let result = run_rows(&api_v1_dir().join(domain), bless_requested(), |req| {
        rt.block_on(exec(&srv, req))
    });
    drop(srv);
    if let Err(e) = result {
        panic!("{e}");
    }
}

fn response_json(dir: &Path, file: &str) -> Value {
    let path = dir.join(file);
    serde_json::from_slice(&std::fs::read(&path).unwrap_or_else(|e| {
        panic!("read {}: {e}", path.display());
    }))
    .unwrap_or_else(|e| panic!("{} is not JSON: {e}", path.display()))
}

/// WI #415 reblessed the vault info fixtures at schema V7, WI #8 (Spec #7)
/// at V8, WI #135 (Spec #123) at V9; every other domain fixture stays
/// byte-identical.
#[test]
fn vault_info_fixtures_carry_schema_version_9() {
    let dir = api_v1_dir().join("server");
    for file in ["vault_info.json", "vault_info_created.json"] {
        assert_eq!(
            response_json(&dir, file)["schema_version"],
            Value::from(9),
            "{file}"
        );
    }
}

#[test]
fn server_fixture_rows_cover_info_and_the_vault_routes_and_match_the_server() {
    let dir = api_v1_dir().join("server");
    let rows = load_rows(&dir).expect("server/index.json parses");
    let seen: BTreeSet<(String, String, u16)> = rows
        .iter()
        .filter(|r| !r.dart_only)
        .map(|r| (r.method.clone(), r.path.clone(), r.status))
        .collect();
    let seed_info = format!("/vaults/{SEED_VAULT_NAME}/api/v1/info");
    for want in [
        ("GET", "/api/v1/info", 200),
        ("GET", "/api/v1/vaults", 200),
        ("POST", "/api/v1/vaults", 201),
        ("GET", seed_info.as_str(), 200),
    ] {
        let want = (want.0.to_string(), want.1.to_string(), want.2);
        assert!(seen.contains(&want), "server/ has a Rust row {want:?}");
    }
    let create = rows
        .iter()
        .find(|r| r.method == "POST" && r.status == 201)
        .unwrap();
    assert_eq!(
        response_json(&dir, &create.response)["vault_id"],
        Value::from("<id:1>"),
        "the minted vault_id is stored normalized"
    );
    let list = rows
        .iter()
        .find(|r| r.path == "/api/v1/vaults" && r.method == "GET")
        .unwrap();
    assert!(
        response_json(&dir, &list.response)["vaults"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v["vault_id"] == seed_vault_id()),
        "the list row holds the frozen seed vault"
    );

    run_domain("server");
}

#[test]
fn errors_fixture_rows_cover_every_vault_server_error_body_and_match_the_server() {
    let dir = api_v1_dir().join("errors");
    let rows = load_rows(&dir).expect("errors/index.json parses");
    let seen: BTreeSet<(u16, String)> = rows
        .iter()
        .filter(|r| !r.dart_only)
        .map(|r| {
            let code = response_json(&dir, &r.response)["error"]["code"]
                .as_str()
                .unwrap_or_else(|| panic!("{} is a C1 body", r.response))
                .to_string();
            (r.status, code)
        })
        .collect();
    for (status, code) in [
        (400, "invalid_vault_name"),
        (400, "invalid_argument"),
        (401, "unauthorized"),
        (404, "vault_not_found"),
        (404, "not_found"),
        (409, "vault_exists"),
        (413, "payload_too_large"),
        // WI #205: the R61 refusal, served with the fixture agent token.
        (403, "agent_token_not_allowed"),
    ] {
        assert!(
            seen.contains(&(status, code.to_string())),
            "errors/ has a Rust row for {status} {code}"
        );
    }

    run_domain("errors");
}

/// WI #364 (Spec #349 TD16, ruling D6): `GET /api/v1/info` lists the hosted
/// features the app gates on; the per-vault info answers no `features`; the
/// `server/info.json` fixture is that body.
#[test]
fn api_info_lists_the_mind_maps_feature_and_the_vault_info_does_not() {
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("runtime");
    let root = tempfile::tempdir().unwrap();
    materialize_seed(root.path());
    let srv = rt.block_on(TestServer::start_in(root));
    let get = |path: &str| {
        let head = format!(
            "GET {path} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nAuthorization: {}\r\n",
            srv.bearer()
        );
        let reply = rt.block_on(raw_request(srv.addr(), &head, &[]));
        assert_eq!(reply.status, 200, "{path}: {}", reply.body);
        reply.json()
    };

    let info = get("/api/v1/info");
    assert_eq!(
        info,
        serde_json::json!({
            "server_version": env!("CARGO_PKG_VERSION"),
            "api_version": 1,
            // WI #367 (ruling D6) appends `canvas_edits`.
            "features": ["mind_maps", "canvas_edits"],
        }),
        "GET /api/v1/info"
    );
    let fixture = response_json(&api_v1_dir().join("server"), "info.json");
    assert_eq!(fixture["features"], info["features"], "info.json matches");
    assert_eq!(fixture["api_version"], info["api_version"], "info.json");

    let vault_info = get(&format!("/vaults/{SEED_VAULT_NAME}/api/v1/info"));
    let keys: BTreeSet<&str> = vault_info
        .as_object()
        .expect("an object")
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(
        keys,
        BTreeSet::from(["name", "schema_version", "vault_id"]),
        "the per-vault info is unchanged: {vault_info}"
    );
    drop(srv);
}

/// WI #367 (Spec #349 R86, ruling D6): `features` is `mind_maps` then
/// `canvas_edits`, in that order, and `server/info.json` is the whole body
/// the server answers (its `server_version` pinned to the crate version).
#[test]
fn api_info_features_are_mind_maps_then_canvas_edits_and_info_json_is_the_body() {
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("runtime");
    let root = tempfile::tempdir().unwrap();
    materialize_seed(root.path());
    let srv = rt.block_on(TestServer::start_in(root));
    let head = format!(
        "GET /api/v1/info HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nAuthorization: {}\r\n",
        srv.bearer()
    );
    let reply = rt.block_on(raw_request(srv.addr(), &head, &[]));
    drop(srv);
    assert_eq!(reply.status, 200, "{}", reply.body);
    let info = reply.json();
    let features: Vec<&str> = info["features"]
        .as_array()
        .unwrap_or_else(|| panic!("features is a list: {info}"))
        .iter()
        .map(|f| f.as_str().expect("a feature is a string"))
        .collect();
    assert_eq!(features, vec!["mind_maps", "canvas_edits"]);
    let fixture = response_json(&api_v1_dir().join("server"), "info.json");
    assert_eq!(
        fixture, info,
        "server/info.json is the GET /api/v1/info body"
    );
    assert_eq!(
        fixture["server_version"],
        env!("CARGO_PKG_VERSION"),
        "info.json is pinned to the crate version"
    );
}

/// WI #205 (Spec #197 R63): the `agent_token/` row is served, and its body
/// is what `GET /api/v1/agent-token` answers with the access token.
#[test]
fn agent_token_fixture_row_is_served_and_matches_the_server() {
    let dir = api_v1_dir().join("agent_token");
    let rows = load_rows(&dir).expect("agent_token/index.json parses");
    let served: Vec<_> = rows
        .iter()
        .filter(|r| !r.dart_only)
        .map(|r| (r.method.as_str(), r.path.as_str(), r.status))
        .collect();
    assert_eq!(
        served,
        vec![("GET", "/api/v1/agent-token", 200)],
        "the R63 row is a Rust row: {rows:?}"
    );

    run_domain("agent_token");
}
