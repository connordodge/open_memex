//! WI #200 (W0b, Spec #197; rulings D3, D4, D17, D20): the backup
//! destinations wire contract, frozen before the server and app WIs build
//! against it.
//!
//! - `api_v1/backup_destinations/` holds the R51 (GET), R53 (PUT) and R54
//!   (run) rows; `api_v1/agent_token/` the R63 body;
//!   `errors/agent_token_not_allowed.json` the R61 403 body; `compat/` the
//!   404 `not_found` an older server answers on the three new routes. Every
//!   new row is `dart_only` (D3): the server WIs flip the rows they serve.
//! - The legacy `api_v1/backup/**` and `backup_off/**` files never change a
//!   byte (D3, R56).
//! - `status_for_code` maps the four new C1 codes (D4).
//! - The download route is registered but serves nothing yet (D4, R55).
//! - The download header and query names are `pub const`s, written once (D4).
//! - GLOSSARY.md carries the Spec's terms (D20, R71).
//!
//! The Dart half (`agentTokenStoreId`, D17) is
//! `app/test/state/agent_token_store_id_test.dart`.

#[path = "support/api_fixtures.rs"]
mod api_fixtures;
#[path = "support/server.rs"]
mod server;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};

use axum::http::StatusCode;
use regex::Regex;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use api_fixtures::{api_v1_dir, load_rows, materialize_seed, FixtureRow};
use memex_mcp::server::backup_download::{
    CREATED_AT_HEADER, FINGERPRINT_HEADER, IF_CHANGED_FROM_QUERY, VAULT_ID_HEADER,
};
use memex_mcp::server::error::status_for_code;
use server::{client, Reply, TestServer};

/// The R51/R53/R54 route under the seed vault.
const DESTINATIONS: &str = "/vaults/seed/api/v1/backup/destinations";
/// The R55 route under the seed vault.
const DOWNLOAD: &str = "/vaults/seed/api/v1/backup/download";
/// The R63 route.
const AGENT_TOKEN: &str = "/api/v1/agent-token";
/// A destination id no fixture vault has (the 404 run row).
const UNKNOWN_ID: &str = "01M5F3P2R4T6V8X0Z2B4D6F8H0";
/// The saved destination whose location the server no longer has.
const MISSING_ID: &str = "01M5F3KXA4C6E8G0J2P4N6R8T0";
/// A path under the seed vault that no route serves, and none ever will.
const UNROUTED: &str = "/vaults/seed/api/v1/zz-wi200-no-such-route";
/// What main's not-found handler answers for any unrouted path.
const NOT_FOUND_MESSAGE: &str = "not found: no route for this path";

/// R51's top-level keys.
const BODY_KEYS: [&str; 6] = [
    "locations",
    "default_keep",
    "time_zone",
    "saved",
    "revision",
    "destinations",
];

/// R51's per-destination keys: the entry, `in_progress`, the D17 status keys,
/// `next_run_at` and `retry_at`.
const DESTINATION_KEYS: [&str; 16] = [
    "id",
    "location",
    "path",
    "schedule",
    "only_when_changed",
    "keep",
    "in_progress",
    "last_attempt_at",
    "last_success_at",
    "last_result",
    "last_error",
    "last_file",
    "last_file_created_at",
    "last_bytes",
    "next_run_at",
    "retry_at",
];

/// The time keys of a destination: unix milliseconds or null.
const TIME_KEYS: [&str; 5] = [
    "last_attempt_at",
    "last_success_at",
    "last_file_created_at",
    "next_run_at",
    "retry_at",
];

/// R28's `every_hours` values.
const EVERY_HOURS: [u64; 8] = [1, 2, 3, 4, 6, 8, 12, 24];

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

fn domain(name: &str) -> PathBuf {
    api_v1_dir().join(name)
}

fn rows_of(name: &str) -> Vec<FixtureRow> {
    load_rows(&domain(name)).unwrap_or_else(|e| panic!("{name}/index.json: {e}"))
}

fn read_json(dir: &Path, file: &str) -> Value {
    let path = dir.join(file);
    let text = fs::read_to_string(&path)
        .unwrap_or_else(|e| panic!("fixture {} is missing: {e}", path.display()));
    serde_json::from_str(&text).unwrap_or_else(|e| panic!("{file} is not JSON: {e}"))
}

fn keys(v: &Value) -> BTreeSet<&str> {
    v.as_object()
        .unwrap_or_else(|| panic!("not an object: {v}"))
        .keys()
        .map(String::as_str)
        .collect()
}

fn set(ks: &[&'static str]) -> BTreeSet<&'static str> {
    ks.iter().copied().collect()
}

/// The single row of `rows` with this method, path and response file.
fn row<'a>(rows: &'a [FixtureRow], method: &str, path: &str, response: &str) -> &'a FixtureRow {
    let found: Vec<&FixtureRow> = rows
        .iter()
        .filter(|r| r.method == method && r.path == path && r.response == response)
        .collect();
    assert_eq!(
        found.len(),
        1,
        "exactly one {method} {path} -> {response} row; rows: {rows:#?}"
    );
    found[0]
}

/// `{"error": {"code": <code>, "message": <non-empty>}}` (C1).
fn assert_c1(body: &Value, code: &str, what: &str) {
    assert_eq!(keys(body), set(&["error"]), "{what}: a C1 body: {body}");
    let error = &body["error"];
    assert_eq!(
        keys(error),
        set(&["code", "message"]),
        "{what}: C1 error keys: {body}"
    );
    assert_eq!(error["code"], json!(code), "{what}: {body}");
    let message = error["message"].as_str().unwrap_or_default();
    assert!(!message.trim().is_empty(), "{what}: a message: {body}");
}

/// Unix milliseconds (an integer past 2001-09-09) or null.
fn assert_time(v: &Value, what: &str) {
    if v.is_null() {
        return;
    }
    let ms = v
        .as_u64()
        .unwrap_or_else(|| panic!("{what}: unix ms or null, got {v}"));
    assert!(
        ms >= 1_000_000_000_000,
        "{what}: unix milliseconds, got {ms}"
    );
}

/// One of R52's four shapes, exactly.
fn assert_schedule(s: &Value, what: &str) {
    let hhmm = Regex::new(r"^([01][0-9]|2[0-3]):[0-5][0-9]$").unwrap();
    match s["kind"].as_str() {
        Some("off") => assert_eq!(keys(s), set(&["kind"]), "{what}: {s}"),
        Some("every_hours") => {
            assert_eq!(keys(s), set(&["kind", "hours"]), "{what}: {s}");
            let n = s["hours"].as_u64().unwrap_or(0);
            assert!(EVERY_HOURS.contains(&n), "{what}: hours in R28: {s}");
        }
        Some("daily") => {
            assert_eq!(keys(s), set(&["kind", "at"]), "{what}: {s}");
            assert!(
                hhmm.is_match(s["at"].as_str().unwrap_or("")),
                "{what}: HH:MM: {s}"
            );
        }
        Some("weekly") => {
            assert_eq!(keys(s), set(&["kind", "day", "at"]), "{what}: {s}");
            let day = s["day"].as_str().unwrap_or("");
            assert!(
                ["mon", "tue", "wed", "thu", "fri", "sat", "sun"].contains(&day),
                "{what}: day mon..sun: {s}"
            );
            assert!(
                hhmm.is_match(s["at"].as_str().unwrap_or("")),
                "{what}: HH:MM: {s}"
            );
        }
        _ => panic!("{what}: an R52 schedule kind: {s}"),
    }
}

/// A keep count in 1..=365.
fn assert_keep(v: &Value, what: &str) {
    let keep = v
        .as_u64()
        .unwrap_or_else(|| panic!("{what}: keep is an integer: {v}"));
    assert!((1..=365).contains(&keep), "{what}: keep in 1..=365: {keep}");
}

/// Every R51 rule a GET-shaped body (GET, the PUT success and the run 202)
/// must meet, for a vault named `seed`.
fn assert_get_body(body: &Value, what: &str) {
    assert_eq!(keys(body), set(&BODY_KEYS), "{what}: R51 top-level keys");

    let loc_id = Regex::new(r"^loc_[0-9a-f]{16}$").unwrap();
    let mut locations = BTreeMap::new();
    for loc in body["locations"]
        .as_array()
        .unwrap_or_else(|| panic!("{what}: locations is an array"))
    {
        assert_eq!(keys(loc), set(&["id", "path"]), "{what}: location {loc}");
        let id = loc["id"].as_str().unwrap_or("");
        assert!(loc_id.is_match(id), "{what}: D6 location id: {loc}");
        let path = loc["path"].as_str().unwrap_or("");
        assert!(path.starts_with('/'), "{what}: an absolute path: {loc}");
        assert!(
            locations.insert(id.to_string(), path.to_string()).is_none(),
            "{what}: location ids are unique"
        );
    }

    assert_keep(&body["default_keep"], &format!("{what}: default_keep"));

    let tz = &body["time_zone"];
    assert_eq!(
        keys(tz),
        set(&["name", "utc_offset_minutes"]),
        "{what}: time_zone {tz}"
    );
    assert!(
        tz["name"].is_string() || tz["name"].is_null(),
        "{what}: time_zone.name is a TZ name or null"
    );
    let offset = tz["utc_offset_minutes"]
        .as_i64()
        .unwrap_or_else(|| panic!("{what}: utc_offset_minutes is an integer"));
    assert!((-720..=840).contains(&offset), "{what}: offset {offset}");

    let saved = body["saved"]
        .as_bool()
        .unwrap_or_else(|| panic!("{what}: saved is a bool"));
    let revision = body["revision"]
        .as_u64()
        .unwrap_or_else(|| panic!("{what}: revision is an integer"));
    if !saved {
        assert_eq!(revision, 0, "{what}: revision is 0 while nothing is saved");
    }

    let destinations = body["destinations"]
        .as_array()
        .unwrap_or_else(|| panic!("{what}: destinations is an array"));
    assert!(destinations.len() <= 8, "{what}: at most 8 (R5)");
    let mut ids = BTreeSet::new();
    let mut used = BTreeSet::new();
    for d in destinations {
        let id = d["id"].as_str().unwrap_or("");
        let at = format!("{what}: destination {id}");
        assert_eq!(keys(d), set(&DESTINATION_KEYS), "{at}: R51 keys");
        assert!(!id.is_empty(), "{at}: an id");
        assert!(ids.insert(id.to_string()), "{at}: ids are unique");
        assert_schedule(&d["schedule"], &at);
        assert!(d["only_when_changed"].is_boolean(), "{at}");
        assert_keep(&d["keep"], &at);
        let in_progress = d["in_progress"]
            .as_bool()
            .unwrap_or_else(|| panic!("{at}: in_progress is a bool"));
        for k in TIME_KEYS {
            assert_time(&d[k], &format!("{at}: {k}"));
        }
        for k in ["last_result", "last_error", "last_file"] {
            assert!(d[k].is_string() || d[k].is_null(), "{at}: {k}");
        }
        // D17: `last_result` is the outcome of the attempt made at
        // `last_attempt_at`. A success is that attempt (the two times
        // agree); a failure is a later attempt than the last success, so
        // R31's "failure pending" holds and "failed at <time>" is the
        // failure's own time. D25: `backup_location_missing` is the one
        // exception, a server overlay (R16) that never ran, so it keeps the
        // stored times of the last real attempt; consumers key on the
        // result alone, never on `last_attempt_at`.
        match d["last_result"].as_str() {
            None => assert!(
                d["last_attempt_at"].is_null(),
                "{at}: no result, no attempt"
            ),
            Some("created") => assert_eq!(
                d["last_attempt_at"], d["last_success_at"],
                "{at}: a success is its own last attempt"
            ),
            Some("backup_location_missing") => assert_eq!(
                d["last_attempt_at"], d["last_success_at"],
                "{at}: D25: the overlay never adds an attempt; the stored times stay"
            ),
            Some(failure) => {
                let attempt = d["last_attempt_at"]
                    .as_u64()
                    .unwrap_or_else(|| panic!("{at}: {failure} has a last_attempt_at"));
                assert!(
                    d["last_success_at"].is_null()
                        || attempt > d["last_success_at"].as_u64().unwrap(),
                    "{at}: the failure {failure} is a later attempt than the last success"
                );
            }
        }
        assert!(
            d["last_bytes"].is_u64() || d["last_bytes"].is_null(),
            "{at}: last_bytes"
        );

        let location = d["location"].as_str().unwrap_or("");
        assert!(loc_id.is_match(location), "{at}: a location id");
        assert!(
            used.insert(location.to_string()),
            "{at}: no duplicate location"
        );
        let path = d["path"].as_str().unwrap_or("");
        let missing = !locations.contains_key(location);
        match locations.get(location) {
            Some(loc_path) => assert_eq!(
                path,
                format!("{loc_path}/seed"),
                "{at}: R2 <location>/<vault folder name>"
            ),
            None => {
                assert!(path.ends_with("/seed"), "{at}: the stored path: {path}");
                assert_eq!(
                    d["last_result"],
                    json!("backup_location_missing"),
                    "{at}: R16 reports a missing location"
                );
                let error = d["last_error"].as_str().unwrap_or("");
                let stored = path.trim_end_matches("/seed");
                assert!(
                    error.contains(stored),
                    "{at}: R16 names the stored path: {error}"
                );
            }
        }
        let off = d["schedule"]["kind"] == json!("off");
        if off || in_progress || missing {
            assert!(
                d["next_run_at"].is_null() && d["retry_at"].is_null(),
                "{at}: R51 next_run_at and retry_at are null for off, in progress and a \
                 missing location"
            );
        }
    }
    if !saved && !locations.is_empty() {
        assert_eq!(destinations.len(), 1, "{what}: R14 one default destination");
    }
}

fn find<'a>(body: &'a Value, id: &str) -> &'a Value {
    body["destinations"]
        .as_array()
        .unwrap()
        .iter()
        .find(|d| d["id"] == json!(id))
        .unwrap_or_else(|| panic!("no destination {id} in {body}"))
}

async fn call(srv: &TestServer, method: &str, path: &str) -> Reply {
    let method = reqwest::Method::from_bytes(method.as_bytes()).unwrap();
    let req = client()
        .request(method, srv.url(path))
        .header("authorization", srv.bearer());
    Reply::read(req.send().await.expect("send request")).await
}

fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn read_repo_file(rel: &str) -> String {
    fs::read_to_string(repo_root().join(rel)).unwrap_or_else(|e| panic!("{rel}: {e}"))
}

/// Every `.rs` file under `dir`, recursively.
fn rust_files(dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in fs::read_dir(dir).unwrap() {
        let p = entry.unwrap().path();
        if p.is_dir() {
            rust_files(&p, out);
        } else if p.extension().is_some_and(|e| e == "rs") {
            out.push(p);
        }
    }
}

/// The glossary entry `**term**:`: its lines up to the next blank line.
fn glossary_entry<'a>(glossary: &'a str, term: &str) -> Vec<&'a str> {
    let heading = format!("**{term}**:");
    assert_eq!(
        glossary.lines().filter(|l| *l == heading).count(),
        1,
        "GLOSSARY.md has exactly one {heading} entry"
    );
    glossary
        .lines()
        .skip_while(|l| *l != heading)
        .skip(1)
        .take_while(|l| !l.trim().is_empty())
        .collect()
}

/// The `## ` section of GLOSSARY.md that holds `**term**:`.
fn glossary_section_of(glossary: &str, term: &str) -> String {
    let heading = format!("**{term}**:");
    let mut section = String::new();
    for line in glossary.lines() {
        if line.starts_with("## ") {
            section = line.to_string();
        }
        if line == heading {
            return section;
        }
    }
    panic!("GLOSSARY.md has no {heading} entry");
}

// ---------------------------------------------------------------------------
// AC 1: api_v1/backup_destinations/
// ---------------------------------------------------------------------------

/// The backup_destinations rows whose body holds no location path or id.
/// #218 flips them to served rows once the server answers them, so the
/// contract tests index them without pinning `dart_only`.
fn flips_to_served(response: &str) -> bool {
    [
        "run_not_found.json",
        "run_in_progress.json",
        "put_conflict.json",
        "put_not_configured.json",
    ]
    .contains(&response)
}

/// The exemption in `flips_to_served` is the only thing that lets a row leave
/// `dart_only`, so it is held to its reason: each exempt row exists once, and
/// its body holds no location path and no id other than the one the request
/// itself named. A body that gains either must stay `dart_only` for good, and
/// this test fails until the helper stops exempting it.
#[test]
fn backup_destinations_flip_exemption_covers_only_bodies_without_a_location_path_or_id() {
    let rows = rows_of("backup_destinations");
    let exempt: Vec<&FixtureRow> = rows
        .iter()
        .filter(|r| flips_to_served(&r.response))
        .collect();
    assert_eq!(
        exempt.len(),
        4,
        "run_not_found, run_in_progress, put_conflict, put_not_configured: {exempt:?}"
    );
    let ulid = Regex::new(r"[0-9A-HJKMNP-TV-Z]{26}").unwrap();
    for r in exempt {
        let body = read_json(&domain("backup_destinations"), &r.response);
        let message = body["error"]["message"].as_str().unwrap_or("");
        assert!(
            !message.contains('/') && !message.contains('\\'),
            "{}: no location path in an exempt body: {message}",
            r.response
        );
        for id in ulid.find_iter(message) {
            assert!(
                r.path.contains(id.as_str()),
                "{}: an id in an exempt body must be the one the request named: {message}",
                r.response
            );
        }
    }
}

#[test]
fn backup_destinations_index_names_every_r51_to_r54_row_as_dart_only() {
    let rows = rows_of("backup_destinations");
    let run = |id: &str| format!("{DESTINATIONS}/{id}/run");
    let expected: Vec<(&str, String, Option<&str>, &str, u16)> = vec![
        (
            "GET",
            DESTINATIONS.into(),
            None,
            "get_never_saved.json",
            200,
        ),
        ("GET", DESTINATIONS.into(), None, "get_saved.json", 200),
        (
            "GET",
            DESTINATIONS.into(),
            None,
            "get_no_locations.json",
            200,
        ),
        (
            "PUT",
            DESTINATIONS.into(),
            Some("put.request.json"),
            "put_saved.json",
            200,
        ),
        (
            "PUT",
            DESTINATIONS.into(),
            Some("put_conflict.request.json"),
            "put_conflict.json",
            409,
        ),
        (
            "PUT",
            DESTINATIONS.into(),
            Some("put_invalid.request.json"),
            "put_invalid.json",
            400,
        ),
        (
            "PUT",
            DESTINATIONS.into(),
            Some("put_not_configured.request.json"),
            "put_not_configured.json",
            409,
        ),
        ("POST", run("default"), None, "run_accepted.json", 202),
        ("POST", run(UNKNOWN_ID), None, "run_not_found.json", 404),
        ("POST", run("default"), None, "run_in_progress.json", 409),
        (
            "POST",
            run(MISSING_ID),
            None,
            "run_location_missing.json",
            409,
        ),
    ];
    for (method, path, request, response, status) in expected {
        let r = row(&rows, method, &path, response);
        assert_eq!(r.request.as_deref(), request, "{r:?}");
        assert_eq!(r.status, status, "{r:?}");
        // D3: every new row starts dart_only. The rows whose bodies hold no
        // location path or id are served later (#218 flips them), so only
        // the rows that stay dart_only for good are pinned.
        if !flips_to_served(response) {
            assert!(r.dart_only, "D3: this row stays dart_only: {r:?}");
        }
        if request.is_some() {
            assert_eq!(
                r.headers.get("Content-Type").map(String::as_str),
                Some("application/json"),
                "a JSON body row sends its Content-Type: {r:?}"
            );
        }
    }
}

#[test]
fn backup_destinations_get_never_saved_is_the_r14_default_at_revision_0() {
    let body = read_json(&domain("backup_destinations"), "get_never_saved.json");
    assert_get_body(&body, "get_never_saved.json");
    assert_eq!(body["saved"], json!(false));
    assert_eq!(body["revision"], json!(0));
    let first = &body["locations"][0];
    let d = &body["destinations"][0];
    assert_eq!(d["id"], json!("default"), "R14 id default");
    assert_eq!(d["location"], first["id"], "R14 the first location");
    assert_eq!(
        d["schedule"],
        json!({"kind": "every_hours", "hours": 24}),
        "R14 every 24 hours"
    );
    assert_eq!(d["only_when_changed"], json!(true), "R14 when changed");
    assert_eq!(d["keep"], body["default_keep"], "R14 keep --backup-keep");
    for k in [
        "last_attempt_at",
        "last_success_at",
        "last_result",
        "last_file",
    ] {
        assert!(d[k].is_null(), "never backed up: {k}");
    }
    assert!(d["retry_at"].is_null(), "no failure pending");
}

#[test]
fn backup_destinations_get_saved_has_server_and_missing_location_entries() {
    let body = read_json(&domain("backup_destinations"), "get_saved.json");
    assert_get_body(&body, "get_saved.json");
    assert_eq!(body["saved"], json!(true));
    assert!(
        body["revision"].as_u64().unwrap() >= 1,
        "saved: revision ≥ 1"
    );
    let location_ids: BTreeSet<&str> = body["locations"]
        .as_array()
        .unwrap()
        .iter()
        .map(|l| l["id"].as_str().unwrap())
        .collect();
    let destinations = body["destinations"].as_array().unwrap();
    assert!(
        destinations
            .iter()
            .any(|d| location_ids.contains(d["location"].as_str().unwrap())),
        "a server destination at a current location"
    );
    let missing = find(&body, MISSING_ID);
    assert!(
        !location_ids.contains(missing["location"].as_str().unwrap()),
        "R16: {MISSING_ID}'s location is not among the server's"
    );
    assert_eq!(missing["last_result"], json!("backup_location_missing"));
    assert!(
        destinations
            .iter()
            .any(|d| !d["retry_at"].is_null() && d["last_result"] != json!("created")),
        "a destination with a failure pending carries retry_at"
    );
}

#[test]
fn backup_destinations_get_with_no_locations_lists_no_locations_and_no_destinations() {
    let body = read_json(&domain("backup_destinations"), "get_no_locations.json");
    assert_get_body(&body, "get_no_locations.json");
    assert_eq!(body["locations"], json!([]));
    assert_eq!(
        body["destinations"],
        json!([]),
        "R14: without --backup-dir none"
    );
    assert_eq!(body["saved"], json!(false));
    assert_eq!(body["revision"], json!(0));
}

#[test]
fn backup_destinations_put_request_has_the_r53_keys_and_a_new_entry_without_id() {
    let dir = domain("backup_destinations");
    for file in [
        "put.request.json",
        "put_conflict.request.json",
        "put_invalid.request.json",
        "put_not_configured.request.json",
    ] {
        let req = read_json(&dir, file);
        assert_eq!(keys(&req), set(&["revision", "destinations"]), "{file}");
        assert!(req["revision"].is_u64(), "{file}: revision is an integer");
        for e in req["destinations"].as_array().unwrap() {
            let ks = keys(e);
            let without_id: BTreeSet<&str> = ks.iter().copied().filter(|k| *k != "id").collect();
            assert_eq!(
                without_id,
                set(&["location", "schedule", "only_when_changed", "keep"]),
                "{file}: R53 entry keys: {e}"
            );
            assert_schedule(&e["schedule"], file);
            assert!(e["only_when_changed"].is_boolean(), "{file}: {e}");
            assert!(e["keep"].is_u64(), "{file}: {e}");
        }
    }
    let req = read_json(&dir, "put.request.json");
    let entries = req["destinations"].as_array().unwrap();
    assert!(
        entries.iter().any(|e| e["id"] == json!("default")),
        "R53: an entry keeps `default` by id"
    );
    assert!(
        entries.iter().any(|e| e.get("id").is_none()),
        "R53: an entry without an id is new"
    );
}

#[test]
fn backup_destinations_put_success_answers_the_get_body_one_revision_on() {
    let dir = domain("backup_destinations");
    let req = read_json(&dir, "put.request.json");
    let body = read_json(&dir, "put_saved.json");
    assert_get_body(&body, "put_saved.json");
    assert_eq!(body["saved"], json!(true), "R15: saved from the app");
    assert_eq!(
        body["revision"].as_u64(),
        req["revision"].as_u64().map(|r| r + 1),
        "R51: plus 1 on each successful PUT"
    );
    let sent = req["destinations"].as_array().unwrap();
    let got = body["destinations"].as_array().unwrap();
    assert_eq!(got.len(), sent.len(), "the list is replaced");
    for (e, d) in sent.iter().zip(got) {
        for k in ["location", "schedule", "only_when_changed", "keep"] {
            assert_eq!(d[k], e[k], "the saved entry keeps {k}: {d}");
        }
        match e.get("id") {
            Some(id) => assert_eq!(&d["id"], id, "an entry with id keeps it"),
            None => assert_ne!(d["id"], json!("default"), "the server assigns a new id"),
        }
    }
}

#[test]
fn backup_destinations_put_error_rows_cover_each_r53_code_at_its_status() {
    let dir = domain("backup_destinations");
    let rows = rows_of("backup_destinations");
    for (file, code, status) in [
        (
            "put_conflict.json",
            "backup_settings_conflict",
            StatusCode::CONFLICT,
        ),
        (
            "put_invalid.json",
            "invalid_argument",
            StatusCode::BAD_REQUEST,
        ),
        (
            "put_not_configured.json",
            "backups_not_configured",
            StatusCode::CONFLICT,
        ),
    ] {
        let r = row(&rows, "PUT", DESTINATIONS, file);
        assert_eq!(r.status, status.as_u16(), "{r:?}");
        assert_c1(&read_json(&dir, file), code, file);
        assert_eq!(
            status_for_code(code),
            status,
            "the server answers {code} with the row's status"
        );
    }
    let get = read_json(&dir, "get_saved.json");
    let ok = read_json(&dir, "put.request.json");
    let conflict = read_json(&dir, "put_conflict.request.json");
    assert_ne!(
        conflict["revision"], ok["revision"],
        "the conflict row sends a stale revision"
    );
    let stale = conflict["revision"].as_u64().unwrap();
    let current = get["revision"].as_u64().unwrap();
    assert!(
        stale < current,
        "R53: put_conflict sends revision {stale}, behind the server's {current}"
    );
    let message = read_json(&dir, "put_conflict.json")["error"]["message"]
        .as_str()
        .unwrap_or("")
        .to_string();
    assert!(
        message.contains(&format!("revision {stale}"))
            && message.contains(&format!("now {current}")),
        "the conflict message names both revisions: {message}"
    );

    // put_invalid: the request breaks an R53 rule (a location used twice, an
    // unknown location, or more than 8 entries) at the current revision.
    let invalid = read_json(&dir, "put_invalid.request.json");
    assert_eq!(
        invalid["revision"], get["revision"],
        "put_invalid is not stale: its 400 comes from the entries"
    );
    let entries = invalid["destinations"].as_array().unwrap();
    let known: BTreeSet<&str> = get["locations"]
        .as_array()
        .unwrap()
        .iter()
        .map(|l| l["id"].as_str().unwrap())
        .collect();
    let used: Vec<&str> = entries
        .iter()
        .map(|e| e["location"].as_str().unwrap())
        .collect();
    let distinct: BTreeSet<&str> = used.iter().copied().collect();
    assert!(
        distinct.len() < used.len() || used.iter().any(|l| !known.contains(l)) || entries.len() > 8,
        "put_invalid breaks an R53 rule: {used:?} against {known:?}"
    );

    // put_not_configured: a non-empty list on a vault with no locations, at
    // its (never saved) revision. R53 lets an empty list through.
    let none = read_json(&dir, "get_no_locations.json");
    let unconfigured = read_json(&dir, "put_not_configured.request.json");
    assert_eq!(none["locations"], json!([]), "no --backup-dir");
    assert_eq!(
        unconfigured["revision"], none["revision"],
        "put_not_configured is not stale"
    );
    assert!(
        !unconfigured["destinations"].as_array().unwrap().is_empty(),
        "R53: an empty list succeeds, so the 409 row sends at least one entry"
    );
}

#[test]
fn backup_destinations_run_rows_answer_202_with_the_get_body_and_each_r54_error() {
    let dir = domain("backup_destinations");
    let rows = rows_of("backup_destinations");
    let run = |id: &str| format!("{DESTINATIONS}/{id}/run");

    let accepted = read_json(&dir, "run_accepted.json");
    assert_eq!(
        row(&rows, "POST", &run("default"), "run_accepted.json").status,
        202
    );
    assert_get_body(&accepted, "run_accepted.json");
    let d = find(&accepted, "default");
    assert_eq!(d["in_progress"], json!(true), "R54 queued");
    assert!(d["next_run_at"].is_null() && d["retry_at"].is_null());

    for (path, file, code, status) in [
        (
            run(UNKNOWN_ID),
            "run_not_found.json",
            "backup_destination_not_found",
            StatusCode::NOT_FOUND,
        ),
        (
            run("default"),
            "run_in_progress.json",
            "backup_in_progress",
            StatusCode::CONFLICT,
        ),
        (
            run(MISSING_ID),
            "run_location_missing.json",
            "backup_location_missing",
            StatusCode::CONFLICT,
        ),
    ] {
        let r = row(&rows, "POST", &path, file);
        assert_eq!(r.status, status.as_u16(), "{r:?}");
        assert_c1(&read_json(&dir, file), code, file);
        assert_eq!(
            status_for_code(code),
            status,
            "the server answers {code} with the row's status"
        );
    }
}

// ---------------------------------------------------------------------------
// AC 2: agent_token/, errors/agent_token_not_allowed.json, compat/
// ---------------------------------------------------------------------------

#[test]
fn agent_token_fixture_is_the_r63_body_in_a_dart_only_row() {
    let rows = rows_of("agent_token");
    let r = row(&rows, "GET", AGENT_TOKEN, "agent_token.json");
    // #205 flips this row to served, so `dart_only` is not pinned here.
    assert_eq!(r.status, 200, "{r:?}");
    assert!(r.request.is_none() && r.headers.is_empty(), "{r:?}");
    let body = read_json(&domain("agent_token"), "agent_token.json");
    assert_eq!(keys(&body), set(&["agent_token"]), "R63: {body}");
    let token = body["agent_token"].as_str().unwrap_or("");
    assert!(
        Regex::new(r"^[0-9a-f]{64}$").unwrap().is_match(token),
        "R60: 256 random bits, hex: {token}"
    );
}

#[test]
fn errors_agent_token_not_allowed_is_a_dart_only_403_c1_row() {
    let dir = domain("errors");
    let rows = rows_of("errors");
    let r = row(&rows, "GET", DOWNLOAD, "agent_token_not_allowed.json");
    // #205 flips this row to served, so `dart_only` is not pinned here.
    assert_eq!(r.status, 403, "{r:?}");
    // R62: the access token is accepted everywhere, so the row must send the
    // agent token (the R63 fixture's value) to get this 403.
    let token = read_json(&domain("agent_token"), "agent_token.json")["agent_token"]
        .as_str()
        .unwrap_or("")
        .to_string();
    assert_eq!(
        r.headers.get("Authorization").map(String::as_str),
        Some(format!("Bearer {token}").as_str()),
        "the row sends the agent token, not the access token: {r:?}"
    );
    assert_c1(
        &read_json(&dir, "agent_token_not_allowed.json"),
        "agent_token_not_allowed",
        "agent_token_not_allowed.json",
    );
    assert_eq!(
        status_for_code("agent_token_not_allowed"),
        StatusCode::FORBIDDEN,
        "R61: the server answers agent_token_not_allowed with 403"
    );
}

#[test]
fn compat_rows_answer_404_not_found_on_destinations_download_and_agent_token() {
    let dir = domain("compat");
    let rows = rows_of("compat");
    let reference = fs::read_to_string(dir.join("backup_not_found.json")).unwrap();
    for (path, file) in [
        (DESTINATIONS, "backup_destinations_not_found.json"),
        (DOWNLOAD, "backup_download_not_found.json"),
        (AGENT_TOKEN, "agent_token_not_found.json"),
    ] {
        let r = row(&rows, "GET", path, file);
        assert_eq!(r.status, 404, "{r:?}");
        assert!(r.dart_only, "D3: {r:?}");
        let text = fs::read_to_string(dir.join(file)).unwrap();
        assert_eq!(
            text, reference,
            "{file} is byte-shaped like backup_not_found.json"
        );
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap(),
            json!({"error": {"code": "not_found", "message": NOT_FOUND_MESSAGE}}),
            "{file}"
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn compat_not_found_bodies_for_the_new_routes_equal_what_main_answers_unrouted() {
    let root = tempfile::tempdir().unwrap();
    materialize_seed(root.path());
    let srv = TestServer::start_in(root).await;
    let reply = call(&srv, "GET", UNROUTED).await;
    assert_eq!(reply.status, 404, "{}", reply.body);
    for file in [
        "backup_destinations_not_found.json",
        "backup_download_not_found.json",
        "agent_token_not_found.json",
    ] {
        assert_eq!(
            read_json(&domain("compat"), file),
            reply.json(),
            "{file} is what an older server answers"
        );
    }
}

// ---------------------------------------------------------------------------
// AC 3: the legacy fixtures never change a byte
// ---------------------------------------------------------------------------

/// SHA-256 of every file under `api_v1/backup/` and `api_v1/backup_off/` on
/// main (v0.7.x contract, D3). Any change, added file or removed file fails.
const LEGACY_MANIFEST: [(&str, &str); 10] = [
    (
        "backup/index.json",
        "424c573139b5d01f67cdd61ac068cb1afeeae389a108756e627185665fc174c7",
    ),
    (
        "backup/start_accepted.json",
        "f2634399a3ece6c69b8f39a29d624873baa6ee7cfb40d1a4adc8c931d4698926",
    ),
    (
        "backup/start_in_progress.json",
        "7fd3e56d7233bd29875b75aca3c3b8252abda992168653bc1f58fe2f78c09647",
    ),
    (
        "backup/status_created.json",
        "931692df79f265bfbd636588890019aa33e1f8430c08b1341214e89c3b0ae7fe",
    ),
    (
        "backup/status_failed.json",
        "716e740312dd52d0ba8da3253c72737668aa026c412d873fe58633044eca359f",
    ),
    (
        "backup/status_in_progress.json",
        "f518a0e9989d15f266013d4527afae656f3a8b66c9cdcc32a8d35c1e6823a876",
    ),
    (
        "backup/status_never.json",
        "7986e6c87891ea6aec402319d546d30e62bab316907a98ff0577ba68826f1b18",
    ),
    (
        "backup_off/index.json",
        "86578c58c103d79f6fbc8b6fad9ab92013d7ce35e6aa5213ff0bca937bf2dcd1",
    ),
    (
        "backup_off/start_not_configured.json",
        "638e0d7e36d49f8740a9b6d50ef8cc1b6a8302c45f02e3417e7f9a03607aee86",
    ),
    (
        "backup_off/status_disabled.json",
        "99f8c885543c44e6e28e632eae324a61fe876b24c192834efe9b100a527ef85a",
    ),
];

#[test]
fn legacy_backup_and_backup_off_fixtures_are_byte_identical_to_the_v0_7_contract() {
    let mut found = BTreeMap::new();
    for sub in ["backup", "backup_off"] {
        let mut stack = vec![api_v1_dir().join(sub)];
        while let Some(d) = stack.pop() {
            for entry in fs::read_dir(&d).unwrap() {
                let p = entry.unwrap().path();
                if p.is_dir() {
                    stack.push(p);
                    continue;
                }
                let rel = p
                    .strip_prefix(api_v1_dir())
                    .unwrap()
                    .to_string_lossy()
                    .replace('\\', "/");
                let digest = Sha256::digest(fs::read(&p).unwrap());
                let hex: String = digest.iter().map(|b| format!("{b:02x}")).collect();
                found.insert(rel, hex);
            }
        }
    }
    let expected: BTreeMap<String, String> = LEGACY_MANIFEST
        .iter()
        .map(|(p, h)| (p.to_string(), h.to_string()))
        .collect();
    assert_eq!(
        found, expected,
        "D3: api_v1/backup/** and backup_off/** never change a byte"
    );
}

// ---------------------------------------------------------------------------
// AC 4: status_for_code
// ---------------------------------------------------------------------------

#[test]
fn status_for_code_maps_agent_token_not_allowed_to_403() {
    assert_eq!(
        status_for_code("agent_token_not_allowed"),
        StatusCode::FORBIDDEN
    );
}

#[test]
fn status_for_code_maps_backup_settings_conflict_to_409() {
    assert_eq!(
        status_for_code("backup_settings_conflict"),
        StatusCode::CONFLICT
    );
}

#[test]
fn status_for_code_maps_backup_location_missing_to_409() {
    assert_eq!(
        status_for_code("backup_location_missing"),
        StatusCode::CONFLICT
    );
}

#[test]
fn status_for_code_maps_backup_destination_not_found_to_404() {
    assert_eq!(
        status_for_code("backup_destination_not_found"),
        StatusCode::NOT_FOUND
    );
}

// ---------------------------------------------------------------------------
// AC 5: the download route is registered and serves nothing yet
// ---------------------------------------------------------------------------

#[test]
fn server_registers_backup_download_and_backup_settings_and_merges_the_download_router() {
    let server_mod = read_repo_file("crates/memex-mcp/src/server/mod.rs");
    let mods: Vec<&str> = server_mod
        .lines()
        .filter(|l| l.starts_with("pub mod "))
        .collect();
    for line in ["pub mod backup_download;", "pub mod backup_settings;"] {
        assert_eq!(
            mods.iter().filter(|l| **l == line).count(),
            1,
            "server/mod.rs declares `{line}` once (D4)"
        );
    }
    let mut sorted = mods.clone();
    sorted.sort();
    assert_eq!(mods, sorted, "server/mod.rs keeps its mod block sorted");

    let api_mod = read_repo_file("crates/memex-mcp/src/server/api/mod.rs");
    assert_eq!(
        api_mod
            .lines()
            .filter(|l| *l == "pub mod backup_download;")
            .count(),
        1,
        "api/mod.rs declares `pub mod backup_download;` once (D4)"
    );
    assert_eq!(
        api_mod
            .lines()
            .filter(|l| l.trim() == ".merge(backup_download::router())")
            .count(),
        1,
        "api/mod.rs merges the download router once (D4)"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn backup_download_answers_exactly_as_an_unknown_path_does_today() {
    let root = tempfile::tempdir().unwrap();
    materialize_seed(root.path());
    let srv = TestServer::start_in(root).await;
    for method in ["GET", "POST", "PUT", "DELETE"] {
        let unknown = call(&srv, method, UNROUTED).await;
        assert_eq!(unknown.status, 404, "{method} {UNROUTED}: {}", unknown.body);
        for path in [
            DOWNLOAD.to_string(),
            format!("{DOWNLOAD}?if_changed_from=abc123"),
        ] {
            let reply = call(&srv, method, &path).await;
            assert_eq!(
                (reply.status, reply.json()),
                (unknown.status, unknown.json()),
                "{method} {path} answers as an unrouted path (R55 not served yet)"
            );
        }
    }
}

#[tokio::test]
async fn backup_download_router_alone_serves_no_route() {
    use tower::ServiceExt;
    let app = memex_mcp::server::api::backup_download::router();
    for path in [
        "/backup/download",
        "/backup/download?if_changed_from=abc123",
    ] {
        let response = app
            .clone()
            .oneshot(
                axum::http::Request::get(path)
                    .body(axum::body::Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::NOT_FOUND, "{path}");
    }
}

// ---------------------------------------------------------------------------
// AC 6: download header and query names
// ---------------------------------------------------------------------------

#[test]
fn download_vault_id_header_is_x_memex_vault_id() {
    assert_eq!(VAULT_ID_HEADER, "X-Memex-Vault-Id");
}

#[test]
fn download_fingerprint_header_is_x_memex_backup_fingerprint() {
    assert_eq!(FINGERPRINT_HEADER, "X-Memex-Backup-Fingerprint");
}

#[test]
fn download_created_at_header_is_x_memex_backup_created_at() {
    assert_eq!(CREATED_AT_HEADER, "X-Memex-Backup-Created-At");
}

#[test]
fn download_if_changed_from_query_is_if_changed_from() {
    assert_eq!(IF_CHANGED_FROM_QUERY, "if_changed_from");
}

#[test]
fn download_wire_names_are_written_once_in_server_backup_download_rs() {
    let mut files = Vec::new();
    for entry in fs::read_dir(repo_root().join("crates")).unwrap() {
        let src = entry.unwrap().path().join("src");
        if src.is_dir() {
            rust_files(&src, &mut files);
        }
    }
    for name in [
        "X-Memex-Vault-Id",
        "X-Memex-Backup-Fingerprint",
        "X-Memex-Backup-Created-At",
        "if_changed_from",
    ] {
        let literal = format!("\"{}\"", name.to_lowercase());
        let hits: Vec<String> = files
            .iter()
            .flat_map(|f| {
                let text = fs::read_to_string(f).unwrap().to_lowercase();
                let n = text.matches(&literal).count();
                std::iter::repeat_n(f.display().to_string(), n)
            })
            .collect();
        assert_eq!(
            hits.len(),
            1,
            "{name} is written once as a string literal in crates/*/src: {hits:?}"
        );
        assert!(
            hits[0].ends_with("server/backup_download.rs"),
            "{name} lives in server/backup_download.rs: {hits:?}"
        );
    }
}

// ---------------------------------------------------------------------------
// AC 8: GLOSSARY.md
// ---------------------------------------------------------------------------

#[test]
fn glossary_access_token_is_the_persons_secret_accepted_on_every_route() {
    let glossary = read_repo_file("GLOSSARY.md");
    let entry = glossary_entry(&glossary, "Access token");
    assert_eq!(
        entry.first().copied(),
        Some(
            "The person's secret for a vault server, presented by the app; it is accepted on \
             every route."
        ),
        "R71: the rewritten Access token"
    );
    assert!(
        !glossary.contains("The one shared secret every client presents"),
        "the old Access token definition is gone"
    );
    let avoid = entry
        .iter()
        .find(|l| l.starts_with("_Avoid_"))
        .unwrap_or_else(|| panic!("Access token keeps an _Avoid_ line"));
    assert!(
        avoid.contains("API key"),
        "docs_readme's hosted avoid term: {avoid}"
    );
}

#[test]
fn glossary_defines_agent_token_next_to_access_token() {
    let glossary = read_repo_file("GLOSSARY.md");
    let entry = glossary_entry(&glossary, "Agent token");
    let definition = entry.first().copied().unwrap_or("");
    assert!(definition.contains("MCP"), "R61: {definition}");
    assert!(
        definition.contains("only"),
        "R61 accepted only on…: {definition}"
    );
    assert!(
        definition.contains("its info route") && !definition.contains("info routes"),
        "R61: only a vault's info route, never GET /api/v1/info: {definition}"
    );
    assert_eq!(
        glossary_section_of(&glossary, "Agent token"),
        glossary_section_of(&glossary, "Access token"),
        "Agent token sits in the Access token's section"
    );
}

#[test]
fn glossary_backups_section_defines_each_new_destination_term_once() {
    let glossary = read_repo_file("GLOSSARY.md");
    for (term, phrases) in [
        ("Server destination", vec!["vault server"]),
        ("Desktop destination", vec!["cloud folder"]),
        (
            "Cloud folder",
            vec!["iCloud Drive", "Google Drive", "OneDrive"],
        ),
        ("Backup location", vec!["--backup-dir"]),
        ("Backup schedule", vec!["automatic backups"]),
        (
            "Backup destination",
            vec![
                "server destination",
                "desktop destination",
                "backup schedule",
            ],
        ),
    ] {
        let entry = glossary_entry(&glossary, term);
        let definition: String = entry
            .iter()
            .filter(|l| !l.starts_with("_Avoid_"))
            .copied()
            .collect::<Vec<_>>()
            .join(" ");
        assert!(definition.trim().len() >= 20, "{term} has a definition");
        for phrase in phrases {
            assert!(
                definition.contains(phrase),
                "{term} mentions `{phrase}`: {definition}"
            );
        }
        assert!(
            glossary_section_of(&glossary, term).starts_with("## Backups"),
            "{term} is in the Backups section"
        );
    }
}
