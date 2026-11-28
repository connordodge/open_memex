//! WI #218 (R6): the destinations API, `GET`/`PUT
//! /vaults/{name}/api/v1/backup/destinations` and `POST
//! …/backup/destinations/{id}/run` (Spec #197 R15, R16, R51-R54, R61, R62;
//! rulings D3, D6, D9, D25, D28).
//!
//! Every test runs `memex_mcp::server::app()` in this process over a temp
//! vault root, with a clock the test sets ([`SetClock`]: its own zone, so no
//! test depends on the zone of the machine running it), an injected `TZ`
//! name and the archive hook ([`Hooks`]) to hold a backup mid-run. Settings
//! are read back with `settings::read_settings`; every expected next/retry
//! instant is the core's (`schedule::evaluate`).
//!
//! Waiting: every wait polls a condition up to [`WAIT`]; no test waits for
//! something *not* to happen.
//!
//! The `backup_destinations/` fixture rows (D3): the four rows whose bodies
//! hold no location path or id are served rows run against the server; the
//! rest stay `dart_only` and are pinned here after a test-local substitution
//! of the temp locations, their ids and a minted id by the fixture's values.

#[path = "support/api_fixtures.rs"]
mod api_fixtures;
#[path = "support/server.rs"]
mod server;

use std::collections::{BTreeSet, HashMap};
use std::fs::{self, File};
use std::io;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use memex_core::backup::schedule::{self, Schedule, WallTime, Weekday};
use memex_core::backup::settings::{self, BackupSettings, SettingsRead, StoredDestination};
use memex_core::backup::{self as core_backup, state, ArchiveSink};
use memex_core::{Clock, FixedOffset};
use memex_mcp::server::backup::{location_missing_message, BackupConfig, BackupService};
use memex_mcp::server::{app, ServerConfig};
use serde_json::{json, Value};
use tempfile::TempDir;
use tokio::task::JoinHandle;

use api_fixtures::{
    api_v1_dir, bless_requested, canonical_json, load_rows, materialize_seed, normalize_volatile,
    run_rows, FixtureRequest, FixtureResponse, SEED_VAULT_NAME,
};
use server::{
    assert_wrong_method_is_c1_405_at, client, make_vault, raw_request, Reply, TEST_TOKEN, WAIT,
};

/// 2026-11-09T12:00:00Z: the fixtures' "now" (05:00 in America/Denver).
const NOW: i64 = 1_794_225_600_000;
const SECOND: i64 = 1_000;
const MINUTE: i64 = 60 * SECOND;
const HOUR: i64 = 60 * MINUTE;
const DAY: i64 = 24 * HOUR;

/// America/Denver in November (MST).
const DENVER: i32 = -7 * 60;
const DENVER_NAME: &str = "America/Denver";

/// The R51 keys of the GET body, exactly.
const R51_KEYS: [&str; 6] = [
    "locations",
    "default_keep",
    "time_zone",
    "saved",
    "revision",
    "destinations",
];

/// The R51 keys of one destination, exactly (D17 status keys included).
const R51_DESTINATION_KEYS: [&str; 16] = [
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

/// The D17 status keys of a destination.
const D17_STATUS_KEYS: [&str; 7] = [
    "last_attempt_at",
    "last_success_at",
    "last_result",
    "last_error",
    "last_file",
    "last_file_created_at",
    "last_bytes",
];

/// The frozen fixture's wording (put_not_configured.json), also the legacy
/// POST's.
const NOT_CONFIGURED: &str =
    "backups are not configured on this vault server; start it with --backup-dir";

/// The fixtures' unknown destination id (run_not_found.json).
const UNKNOWN_ID: &str = "01M5F3P2R4T6V8X0Z2B4D6F8H0";

// ---------------------------------------------------------------------------
// Clock and hooks
// ---------------------------------------------------------------------------

/// A clock the test sets, in a zone the test sets.
struct SetClock {
    ms: AtomicI64,
    /// `(from_ms, utc offset in minutes)`, sorted: the offset of an instant
    /// is that of the last entry at or before it. Empty: UTC.
    zone: Mutex<Vec<(i64, i32)>>,
}

impl SetClock {
    fn set(&self, ms: i64) {
        self.ms.store(ms, Ordering::SeqCst);
    }
}

impl Clock for SetClock {
    fn now_ms(&self) -> i64 {
        self.ms.load(Ordering::SeqCst)
    }

    fn utc_offset_at(&self, now_ms: i64) -> FixedOffset {
        let minutes = self
            .zone
            .lock()
            .unwrap()
            .iter()
            .rev()
            .find(|(from, _)| *from <= now_ms)
            .map_or(0, |(_, minutes)| *minutes);
        FixedOffset::east_opt(minutes * 60).expect("an offset within a day")
    }
}

/// A one-way gate a held backup waits on.
#[derive(Default)]
struct Gate {
    open: Mutex<bool>,
    cv: Condvar,
}

impl Gate {
    fn open(&self) {
        *self.open.lock().unwrap() = true;
        self.cv.notify_all();
    }

    fn wait(&self) {
        let mut open = self.open.lock().unwrap();
        while !*open {
            open = self.cv.wait(open).unwrap();
        }
    }
}

/// The archive hook's state: the vault folders whose backups reached the
/// write step, in order; which to hold; and, at each entry, how many
/// `.memex.zip` files each watched folder held.
#[derive(Default)]
struct Hooks {
    entries: Mutex<Vec<String>>,
    holds: Mutex<HashMap<String, Arc<Gate>>>,
    watched: Mutex<Vec<PathBuf>>,
    snapshots: Mutex<Vec<Vec<usize>>>,
}

impl Hooks {
    /// Every backup of `folder` waits at the write step until the gate opens.
    fn hold(&self, folder: &str) -> Arc<Gate> {
        let gate = Arc::new(Gate::default());
        self.holds
            .lock()
            .unwrap()
            .insert(folder.to_string(), gate.clone());
        gate
    }

    /// At each later entry, record the zip count of each of `dirs`.
    fn watch(&self, dirs: &[PathBuf]) {
        *self.watched.lock().unwrap() = dirs.to_vec();
    }

    fn count(&self, folder: &str) -> usize {
        self.entries
            .lock()
            .unwrap()
            .iter()
            .filter(|e| *e == folder)
            .count()
    }

    fn total(&self) -> usize {
        self.entries.lock().unwrap().len()
    }

    fn release_all(&self) {
        for gate in self.holds.lock().unwrap().values() {
            gate.open();
        }
    }

    fn enter(&self, vault: &Path, file: File) -> io::Result<Box<dyn ArchiveSink>> {
        let name = vault
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let snapshot = self
            .watched
            .lock()
            .unwrap()
            .iter()
            .map(|d| zips_in(d).len())
            .collect();
        self.snapshots.lock().unwrap().push(snapshot);
        self.entries.lock().unwrap().push(name.clone());
        let held = self.holds.lock().unwrap().get(&name).cloned();
        if let Some(gate) = held {
            gate.wait();
        }
        Ok(Box::new(file))
    }
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

struct Opts {
    /// The `--backup-dir` values, in order, as folder names under the temp
    /// dir; empty: a server without `--backup-dir`.
    dirs: Vec<&'static str>,
    keep: u16,
    time_zone_name: Option<&'static str>,
    zone: Vec<(i64, i32)>,
}

impl Default for Opts {
    fn default() -> Self {
        Opts {
            dirs: vec!["loc a", "loc b"],
            keep: 30,
            time_zone_name: Some(DENVER_NAME),
            zone: vec![(i64::MIN, DENVER)],
        }
    }
}

struct Env {
    tmp: TempDir,
    root: PathBuf,
    clock: Arc<SetClock>,
    hooks: Arc<Hooks>,
    service: Arc<BackupService>,
    addr: SocketAddr,
    task: JoinHandle<()>,
}

impl Env {
    async fn start(names: &[&str]) -> Env {
        let names: Vec<String> = names.iter().map(|n| n.to_string()).collect();
        Env::start_with(Opts::default(), move |root| {
            for name in &names {
                make_vault(root, name);
            }
        })
        .await
    }

    async fn start_with(opts: Opts, prepare: impl FnOnce(&Path)) -> Env {
        let tmp = tempfile::tempdir().expect("temp dir");
        let root = tmp.path().join("vault root");
        fs::create_dir(&root).unwrap();
        let dirs: Vec<PathBuf> = opts.dirs.iter().map(|d| tmp.path().join(d)).collect();
        for d in &dirs {
            fs::create_dir(d).unwrap();
        }
        prepare(&root);

        let clock = Arc::new(SetClock {
            ms: AtomicI64::new(NOW),
            zone: Mutex::new(opts.zone.clone()),
        });
        let hooks = Arc::new(Hooks::default());
        let hook_state = hooks.clone();
        let mut config = ServerConfig::new(root.clone(), TEST_TOKEN)
            .with_clock(clock.clone())
            .with_time_zone_name(opts.time_zone_name.map(str::to_string))
            .with_backup_archive_hook(move |vault: &Path, file: File| {
                hook_state.enter(vault, file)
            });
        if !dirs.is_empty() {
            config = config.with_backups(BackupConfig {
                dirs,
                keep: opts.keep,
            });
        }
        let (router, service) = app(config);
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind 127.0.0.1:0");
        let addr = listener.local_addr().expect("local addr");
        let task = tokio::spawn(async move {
            axum::serve(listener, router).await.expect("serve");
        });
        Env {
            tmp,
            root,
            clock,
            hooks,
            service,
            addr,
            task,
        }
    }

    fn vault(&self, folder: &str) -> PathBuf {
        self.root.join(folder)
    }

    /// The server's location `i`: `(id, path)` as it reports them.
    fn location(&self, i: usize) -> (String, PathBuf) {
        let l = &self.service.locations()[i];
        (l.id.clone(), l.path.clone())
    }

    fn loc_id(&self, i: usize) -> String {
        self.location(i).0
    }

    /// `<location i>/<folder>`.
    fn dest(&self, i: usize, folder: &str) -> PathBuf {
        self.location(i).1.join(folder)
    }

    fn bearer(&self) -> String {
        format!("Bearer {TEST_TOKEN}")
    }

    async fn call(&self, method: &str, path: &str, body: Option<&Value>) -> Reply {
        call_at(self.addr, method, path, body).await
    }

    async fn get(&self, name: &str) -> Reply {
        self.call("GET", &destinations_path(name), None).await
    }

    /// GET, asserting 200 with the R51 keys; returns the body.
    async fn body(&self, name: &str) -> Value {
        let r = self.get(name).await;
        assert_eq!(r.status, 200, "GET destinations of {name}: {}", r.body);
        let v = r.json();
        assert_keys(&v, &R51_KEYS, "GET body");
        v
    }

    async fn put(&self, name: &str, body: &Value) -> Reply {
        self.call("PUT", &destinations_path(name), Some(body)).await
    }

    async fn run(&self, name: &str, id: &str) -> Reply {
        self.call("POST", &run_path(name, id), None).await
    }

    /// Waits until the hook saw `n` backups of `folder`.
    async fn wait_entered(&self, folder: &str, n: usize) {
        let hooks = self.hooks.clone();
        wait_until(
            &format!("{n} backup(s) of {folder} reach the write step"),
            || hooks.count(folder) >= n,
        )
        .await;
    }

    /// Waits until no destination of `name` is in progress.
    async fn wait_idle(&self, name: &str) -> Value {
        let started = Instant::now();
        loop {
            let v = self.body(name).await;
            let busy = v["destinations"]
                .as_array()
                .unwrap()
                .iter()
                .any(|d| d["in_progress"] == json!(true));
            if !busy {
                return v;
            }
            assert!(
                started.elapsed() < WAIT,
                "{name} still in progress after {WAIT:?}: {v}"
            );
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
}

impl Drop for Env {
    fn drop(&mut self) {
        // Never leave a backup thread blocked on a gate after a failed test.
        self.hooks.release_all();
        self.task.abort();
    }
}

async fn call_at(addr: SocketAddr, method: &str, path: &str, body: Option<&Value>) -> Reply {
    let mut req = client()
        .request(
            reqwest::Method::from_bytes(method.as_bytes()).unwrap(),
            format!("http://{addr}{path}"),
        )
        .header("authorization", format!("Bearer {TEST_TOKEN}"));
    if let Some(body) = body {
        req = req.json(body);
    }
    let resp = tokio::time::timeout(WAIT, req.send())
        .await
        .unwrap_or_else(|_| panic!("{method} {path}: no answer within {WAIT:?}"))
        .unwrap_or_else(|e| panic!("{method} {path}: {e}"));
    Reply::read(resp).await
}

fn destinations_path(name: &str) -> String {
    format!("/vaults/{name}/api/v1/backup/destinations")
}

fn run_path(name: &str, id: &str) -> String {
    format!("/vaults/{name}/api/v1/backup/destinations/{id}/run")
}

async fn wait_until(what: &str, mut done: impl FnMut() -> bool) {
    let started = Instant::now();
    while !done() {
        assert!(started.elapsed() < WAIT, "{what}: not after {WAIT:?}");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

fn assert_keys(v: &Value, keys: &[&str], what: &str) {
    let found: BTreeSet<&str> = v
        .as_object()
        .unwrap_or_else(|| panic!("{what}: a JSON object: {v}"))
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(
        found,
        keys.iter().copied().collect::<BTreeSet<_>>(),
        "{what}: exactly the R51 keys: {v}"
    );
}

/// The destination `id` of a GET body.
fn dest_of<'a>(body: &'a Value, id: &str) -> &'a Value {
    body["destinations"]
        .as_array()
        .unwrap_or_else(|| panic!("destinations is a list: {body}"))
        .iter()
        .find(|d| d["id"] == json!(id))
        .unwrap_or_else(|| panic!("no destination {id:?} in {body}"))
}

fn ids_of(body: &Value) -> Vec<String> {
    body["destinations"]
        .as_array()
        .unwrap_or_else(|| panic!("destinations is a list: {body}"))
        .iter()
        .map(|d| d["id"].as_str().expect("a string id").to_string())
        .collect()
}

fn path_json(p: &Path) -> Value {
    json!(p.display().to_string())
}

/// The `.memex.zip` file names in `dir` (none when it's missing).
fn zips_in(dir: &Path) -> Vec<String> {
    let mut out: Vec<String> = fs::read_dir(dir)
        .map(|entries| {
            entries
                .filter_map(|e| e.ok())
                .map(|e| e.file_name().to_string_lossy().into_owned())
                .filter(|n| n.ends_with(".memex.zip"))
                .collect()
        })
        .unwrap_or_default();
    out.sort();
    out
}

/// The vault folder's settings file and any settings temp file, with their
/// text, sorted: a PUT that writes nothing leaves it as it was. (The vault's
/// own database files change while it is served, so they are left out.)
fn snapshot(dir: &Path) -> Vec<(String, String)> {
    let mut out: Vec<(String, String)> = fs::read_dir(dir)
        .unwrap_or_else(|e| panic!("read {}: {e}", dir.display()))
        .map(|e| e.unwrap())
        .filter(|e| e.file_name().to_string_lossy().contains("backup-settings"))
        .map(|e| {
            let text = String::from_utf8_lossy(&fs::read(e.path()).unwrap()).into_owned();
            (e.file_name().to_string_lossy().into_owned(), text)
        })
        .collect();
    out.sort();
    out
}

fn every(hours: u8) -> Schedule {
    Schedule::EveryHours { hours }
}

fn daily(hour: u8, minute: u8) -> Schedule {
    Schedule::Daily {
        at: WallTime::new(hour, minute).expect("a wall time"),
    }
}

/// A PUT entry (R53).
fn entry(id: Option<&str>, location: &str, schedule: Value, owc: bool, keep: u16) -> Value {
    let mut e = json!({
        "location": location,
        "schedule": schedule,
        "only_when_changed": owc,
        "keep": keep,
    });
    if let Some(id) = id {
        e["id"] = json!(id);
    }
    e
}

fn put_body(revision: u64, entries: Vec<Value>) -> Value {
    json!({ "revision": revision, "destinations": entries })
}

/// A saved server destination `id` on the location `(location_id, path)`.
fn stored(
    id: &str,
    location: &(String, PathBuf),
    schedule: Schedule,
    only_when_changed: bool,
    keep: u16,
) -> StoredDestination {
    StoredDestination {
        id: id.to_string(),
        location_id: location.0.clone(),
        location_path: location.1.clone(),
        schedule,
        only_when_changed,
        keep,
    }
}

/// A location the server was not started with (R16).
fn gone_location(path: &Path) -> (String, PathBuf) {
    (
        settings::location_id(path).expect("a location id"),
        path.to_path_buf(),
    )
}

fn save(vault: &Path, revision: u64, destinations: Vec<StoredDestination>) {
    settings::write_settings(
        vault,
        &BackupSettings {
            format: 1,
            revision,
            destinations,
        },
    )
    .expect("write backup-settings.json");
}

fn saved(vault: &Path) -> BackupSettings {
    match settings::read_settings(vault) {
        SettingsRead::Saved(s) => s,
        other => panic!("{}: not saved: {other:?}", vault.display()),
    }
}

fn state_file(vault: &Path) -> PathBuf {
    vault.join(core_backup::STATE_FILE)
}

/// Records a `created` backup of `vault` into `dest` at `at`.
fn record_created(vault: &Path, dest: &Path, at: i64, file: &str, bytes: u64) {
    state::record_created(vault, dest, at, file, bytes, "fingerprint").expect("record created");
}

fn record_failure(vault: &Path, dest: &Path, at: i64, code: &str, message: &str) {
    state::record_failure_at(&state_file(vault), dest, at, code, message).expect("record failure");
}

fn history(vault: &Path, dest: &Path) -> state::DestinationState {
    state::destination_state(vault, dest)
        .unwrap_or_else(|| panic!("no history for {}", dest.display()))
}

/// The JSON a destination's next/retry are expected to be.
fn evaluated(
    schedule: &Schedule,
    h: Option<&state::DestinationState>,
    env: &Env,
) -> (Value, Value) {
    let e = schedule::evaluate(schedule, h, &*env.clock);
    (json!(e.next_run_at), json!(e.retry_at))
}

fn next_retry(d: &Value) -> (Value, Value) {
    (d["next_run_at"].clone(), d["retry_at"].clone())
}

/// A settings file that cannot be read (D6).
fn write_invalid_settings(vault: &Path) -> Vec<u8> {
    let bytes = b"{\"format\": 1, \"revision\": ".to_vec();
    fs::write(vault.join(settings::SETTINGS_FILE), &bytes).unwrap();
    assert!(matches!(
        settings::read_settings(vault),
        SettingsRead::Invalid(_)
    ));
    bytes
}

fn assert_c1(r: &Reply, status: u16, code: &str, what: &str) {
    assert_eq!(r.status, status, "{what}: {}", r.body);
    assert_eq!(r.c1_code(), code, "{what}: {}", r.body);
}

fn message(r: &Reply) -> String {
    r.json()["error"]["message"]
        .as_str()
        .unwrap_or_default()
        .to_string()
}

// ---------------------------------------------------------------------------
// AC 1: a never-saved vault
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn get_on_a_never_saved_vault_lists_locations_default_keep_time_zone_and_the_default_destination_on_the_first_location(
) {
    let env = Env::start_with(
        Opts {
            keep: 17,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let (a, b) = (env.location(0), env.location(1));
    assert_ne!(a.0, b.0);

    let v = env.body("notes").await;
    assert_eq!(
        v["locations"],
        json!([
            {"id": a.0, "path": a.1.display().to_string()},
            {"id": b.0, "path": b.1.display().to_string()},
        ]),
        "the locations, in the order given: {v}"
    );
    assert_eq!(v["default_keep"], json!(17), "--backup-keep");
    assert_eq!(
        v["time_zone"],
        json!({"name": DENVER_NAME, "utc_offset_minutes": DENVER})
    );
    assert_eq!(v["saved"], json!(false));
    assert_eq!(v["revision"], json!(0));
    let list = v["destinations"].as_array().unwrap();
    assert_eq!(list.len(), 1, "exactly the default destination: {v}");
    let d = &list[0];
    assert_keys(d, &R51_DESTINATION_KEYS, "the default destination");
    assert_eq!(d["id"], json!("default"));
    assert_eq!(d["location"], json!(a.0), "on the first location");
    assert_eq!(d["path"], path_json(&a.1.join("notes")));
    assert_eq!(d["schedule"], json!({"kind": "every_hours", "hours": 24}));
    assert_eq!(d["only_when_changed"], json!(true));
    assert_eq!(d["keep"], json!(17));
    assert_eq!(d["in_progress"], json!(false));
    for key in D17_STATUS_KEYS {
        assert_eq!(d[key], Value::Null, "{key}: never backed up: {d}");
    }
    let (next, retry) = evaluated(&every(24), None, &env);
    assert_ne!(next, Value::Null, "a never-run destination is due");
    assert_eq!(next_retry(d), (next, retry));
    assert!(
        !env.vault("notes").join(settings::SETTINGS_FILE).exists(),
        "a GET writes no settings"
    );
}

// ---------------------------------------------------------------------------
// AC 2: the time zone
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn time_zone_is_the_injected_tz_name_and_the_offset_at_the_injected_clocks_now() {
    let env = Env::start_with(
        Opts {
            zone: vec![(i64::MIN, DENVER), (NOW + HOUR, -6 * 60)],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let v = env.body("notes").await;
    assert_eq!(
        v["time_zone"],
        json!({"name": DENVER_NAME, "utc_offset_minutes": DENVER})
    );

    env.clock.set(NOW + 2 * HOUR);
    let v = env.body("notes").await;
    assert_eq!(
        v["time_zone"],
        json!({"name": DENVER_NAME, "utc_offset_minutes": -360}),
        "the offset at the clock's now, not at start-up"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn time_zone_name_is_null_without_a_tz_name_and_the_offset_is_the_clocks() {
    for dirs in [vec!["loc a"], vec![]] {
        let env = Env::start_with(
            Opts {
                dirs: dirs.clone(),
                time_zone_name: None,
                zone: vec![(i64::MIN, 330)],
                ..Opts::default()
            },
            |root| {
                make_vault(root, "notes");
            },
        )
        .await;
        let v = env.body("notes").await;
        assert_eq!(
            v["time_zone"],
            json!({"name": null, "utc_offset_minutes": 330}),
            "dirs {dirs:?}: {v}"
        );
    }
}

// ---------------------------------------------------------------------------
// AC 3: next_run_at and retry_at
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn next_run_at_and_retry_at_are_the_cores_schedule_evaluation_and_null_for_off() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["loc a", "loc b", "loc c"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let vault = env.vault("notes");
    let (a, b, c) = (env.location(0), env.location(1), env.location(2));
    save(
        &vault,
        1,
        vec![
            stored("nightly", &a, daily(3, 0), true, 30),
            stored("failing", &b, every(6), false, 30),
            stored("paused", &c, Schedule::Off, true, 30),
        ],
    );
    record_created(&vault, &env.dest(0, "notes"), NOW - DAY, "x.memex.zip", 10);
    record_created(
        &vault,
        &env.dest(1, "notes"),
        NOW - 3 * HOUR,
        "y.memex.zip",
        10,
    );
    record_failure(
        &vault,
        &env.dest(1, "notes"),
        NOW - 20 * MINUTE,
        "backup_failed",
        "test: failed",
    );
    record_created(
        &vault,
        &env.dest(2, "notes"),
        NOW - 3 * DAY,
        "z.memex.zip",
        10,
    );
    record_failure(
        &vault,
        &env.dest(2, "notes"),
        NOW - HOUR - MINUTE,
        "backup_failed",
        "test: failed",
    );

    let v = env.body("notes").await;
    assert_eq!(
        ids_of(&v),
        vec!["nightly", "failing", "paused"],
        "list order"
    );

    let h = history(&vault, &env.dest(0, "notes"));
    let expected = evaluated(&daily(3, 0), Some(&h), &env);
    assert_ne!(expected.0, Value::Null);
    assert_eq!(
        next_retry(dest_of(&v, "nightly")),
        expected,
        "daily, in Denver"
    );

    let h = history(&vault, &env.dest(1, "notes"));
    let expected = evaluated(&every(6), Some(&h), &env);
    assert_ne!(expected.0, Value::Null);
    assert_ne!(expected.1, Value::Null, "a pending failure retries");
    assert_eq!(
        next_retry(dest_of(&v, "failing")),
        expected,
        "every_hours 6"
    );
    assert_eq!(
        dest_of(&v, "failing")["last_result"],
        json!("backup_failed")
    );

    assert_eq!(
        next_retry(dest_of(&v, "paused")),
        (Value::Null, Value::Null),
        "off never runs and never retries"
    );

    // A later now moves them as the core says.
    env.clock.set(NOW + 2 * DAY + 7 * HOUR);
    let v = env.body("notes").await;
    let h = history(&vault, &env.dest(0, "notes"));
    assert_eq!(
        next_retry(dest_of(&v, "nightly")),
        evaluated(&daily(3, 0), Some(&h), &env)
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn next_run_at_and_retry_at_are_null_while_the_destination_is_in_progress() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let (a, b) = (env.location(0), env.location(1));
    save(
        &vault,
        1,
        vec![
            stored("first", &a, every(6), false, 30),
            stored("second", &b, every(6), false, 30),
        ],
    );
    let before = env.body("notes").await;
    assert_ne!(dest_of(&before, "first")["next_run_at"], Value::Null);

    let gate = env.hooks.hold("notes");
    let r = env.run("notes", "first").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("notes", 1).await;

    let v = env.body("notes").await;
    let first = dest_of(&v, "first");
    assert_eq!(first["in_progress"], json!(true));
    assert_eq!(next_retry(first), (Value::Null, Value::Null), "{first}");
    let second = dest_of(&v, "second");
    assert_eq!(second["in_progress"], json!(false));
    assert_eq!(
        next_retry(second),
        evaluated(&every(6), None, &env),
        "a sibling's run does not hide this one's next run"
    );

    gate.open();
    env.wait_idle("notes").await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_destination_whose_location_is_missing_has_null_next_and_retry_and_the_location_missing_overlay(
) {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let gone = gone_location(&env.tmp.path().join("old disk"));
    let gone_dest = gone.1.join("notes");
    record_created(&vault, &gone_dest, NOW - 3 * DAY, "old.memex.zip", 99);
    record_failure(
        &vault,
        &gone_dest,
        NOW - 2 * HOUR,
        "backup_failed",
        "test: failed",
    );
    let recorded = history(&vault, &gone_dest);
    save(&vault, 4, vec![stored("old", &gone, every(1), true, 30)]);

    let v = env.body("notes").await;
    let d = dest_of(&v, "old");
    assert_keys(d, &R51_DESTINATION_KEYS, "a missing location's destination");
    assert_eq!(d["location"], json!(gone.0), "the stored location id");
    assert_eq!(d["path"], path_json(&gone_dest), "the stored path");
    assert_eq!(d["last_result"], json!("backup_location_missing"));
    assert_eq!(d["last_error"], json!(location_missing_message(&gone.1)));
    assert_eq!(
        d["last_attempt_at"],
        json!(recorded.last_attempt_at),
        "no new attempt (D25)"
    );
    assert_eq!(d["last_success_at"], json!(recorded.last_success_at));
    assert_eq!(d["last_file"], json!("old.memex.zip"));
    assert_eq!(d["last_bytes"], json!(99));
    assert_eq!(next_retry(d), (Value::Null, Value::Null), "{d}");
    assert_eq!(v["saved"], json!(true));
    assert_eq!(v["revision"], json!(4));
}

/// AC 3 (the D17 keys): every status key is served from its own source
/// field. A `created` backup followed by an `unchanged` run leaves
/// `last_file_created_at` at the file's time while `last_attempt_at` and
/// `last_success_at` move on, so a key mapped from the wrong field differs.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn each_status_key_is_served_from_its_own_field_after_an_unchanged_run() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let dest = env.dest(0, "notes");
    let (file_created_at, unchanged_at) = (NOW - 5 * DAY, NOW - 2 * HOUR);
    state::record_created_at(
        &state_file(&vault),
        &dest,
        NOW - 4 * DAY,
        file_created_at,
        "kept.memex.zip",
        1234,
        "fingerprint",
    )
    .expect("record created");
    state::record_unchanged_at(&state_file(&vault), &dest, unchanged_at).expect("record unchanged");
    save(
        &vault,
        2,
        vec![stored("one", &env.location(0), every(24), true, 30)],
    );
    let recorded = history(&vault, &dest);
    assert_ne!(
        recorded.last_file_created_at, recorded.last_success_at,
        "the seed tells the keys apart"
    );

    let v = env.body("notes").await;
    let d = dest_of(&v, "one");
    assert_eq!(d["last_file_created_at"], json!(file_created_at), "{d}");
    assert_eq!(d["last_success_at"], json!(unchanged_at), "{d}");
    assert_eq!(d["last_attempt_at"], json!(unchanged_at), "{d}");
    assert_eq!(d["last_result"], json!("unchanged"), "{d}");
    assert_eq!(d["last_file"], json!("kept.memex.zip"), "{d}");
    assert_eq!(d["last_bytes"], json!(1234), "{d}");
    assert_eq!(d["last_error"], Value::Null, "{d}");
}

// ---------------------------------------------------------------------------
// AC 4: a successful PUT
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn put_with_the_current_revision_keeps_default_mints_an_id_for_the_new_entry_and_writes_the_file(
) {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let (a, b) = (env.location(0), env.location(1));

    let r = env
        .put(
            "notes",
            &put_body(
                0,
                vec![
                    entry(
                        Some("default"),
                        &a.0,
                        json!({"kind": "daily", "at": "03:00"}),
                        true,
                        30,
                    ),
                    entry(None, &b.0, json!({"kind": "off"}), false, 12),
                ],
            ),
        )
        .await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_keys(&v, &R51_KEYS, "the PUT answers the GET body");
    assert_eq!(v["saved"], json!(true));
    assert_eq!(v["revision"], json!(1));
    let ids = ids_of(&v);
    assert_eq!(ids.len(), 2, "{v}");
    assert_eq!(ids[0], "default", "the kept id");
    let minted = ids[1].clone();
    assert!(!minted.is_empty() && minted != "default", "{minted:?}");
    assert!(
        minted
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-'),
        "a minted id is one URL path segment as it is: {minted:?}"
    );

    let kept = dest_of(&v, "default");
    assert_keys(kept, &R51_DESTINATION_KEYS, "the kept destination");
    assert_eq!(kept["location"], json!(a.0));
    assert_eq!(kept["path"], path_json(&a.1.join("notes")));
    assert_eq!(kept["schedule"], json!({"kind": "daily", "at": "03:00"}));
    assert_eq!(kept["only_when_changed"], json!(true));
    assert_eq!(kept["keep"], json!(30));
    assert_eq!(next_retry(kept), evaluated(&daily(3, 0), None, &env));
    let new = dest_of(&v, &minted);
    assert_keys(new, &R51_DESTINATION_KEYS, "the new destination");
    assert_eq!(new["location"], json!(b.0));
    assert_eq!(new["path"], path_json(&b.1.join("notes")));
    assert_eq!(new["schedule"], json!({"kind": "off"}));
    assert_eq!(new["only_when_changed"], json!(false));
    assert_eq!(new["keep"], json!(12));
    assert_eq!(new["in_progress"], json!(false));
    assert_eq!(next_retry(new), (Value::Null, Value::Null));

    assert_eq!(
        saved(&vault),
        BackupSettings {
            format: 1,
            revision: 1,
            destinations: vec![
                stored("default", &a, daily(3, 0), true, 30),
                stored(&minted, &b, Schedule::Off, false, 12),
            ],
        },
        "the file holds the new list"
    );

    let again = env.body("notes").await;
    assert_eq!(again, v, "a following GET returns the same body");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn each_successful_put_adds_one_to_the_revision_and_minted_ids_are_unique() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["loc a", "loc b", "loc c"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let vault = env.vault("notes");
    let every_6 = json!({"kind": "every_hours", "hours": 6});

    let r = env
        .put(
            "notes",
            &put_body(
                0,
                vec![
                    entry(None, &env.loc_id(0), every_6.clone(), true, 30),
                    entry(None, &env.loc_id(1), every_6.clone(), true, 30),
                ],
            ),
        )
        .await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_eq!(v["revision"], json!(1));
    let first = ids_of(&v);
    assert_eq!(first.len(), 2);
    assert_ne!(first[0], first[1], "two new entries, two ids");
    assert!(first.iter().all(|id| id != "default"), "{first:?}");

    let r = env
        .put(
            "notes",
            &put_body(
                1,
                vec![
                    entry(Some(&first[0]), &env.loc_id(0), every_6.clone(), true, 30),
                    entry(None, &env.loc_id(2), every_6.clone(), true, 30),
                ],
            ),
        )
        .await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_eq!(v["revision"], json!(2));
    let second = ids_of(&v);
    assert_eq!(second[0], first[0], "kept");
    assert!(
        !first.contains(&second[1]),
        "a new id is never one used before: {second:?} vs {first:?}"
    );
    assert_eq!(saved(&vault).revision, 2);

    // An empty list is saved too (R15), and the vault then has none.
    let r = env.put("notes", &put_body(2, vec![])).await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_eq!(v["revision"], json!(3));
    assert_eq!(v["saved"], json!(true));
    assert_eq!(v["destinations"], json!([]));
    assert_eq!(env.body("notes").await, v);
    let s = saved(&vault);
    assert_eq!((s.revision, s.destinations.len()), (3, 0));
}

// ---------------------------------------------------------------------------
// AC 5: a stale revision
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn put_with_a_stale_revision_is_409_backup_settings_conflict_and_writes_nothing() {
    let env = Env::start(&["notes", "fresh"]).await;
    let vault = env.vault("notes");
    let a = env.location(0);
    save(&vault, 2, vec![stored("first", &a, every(6), true, 30)]);
    let before = snapshot(&vault);
    let entries = vec![entry(
        Some("first"),
        &a.0,
        json!({"kind": "every_hours", "hours": 12}),
        true,
        30,
    )];

    for stale in [1u64, 0, 3, 9] {
        let r = env.put("notes", &put_body(stale, entries.clone())).await;
        assert_c1(
            &r,
            409,
            "backup_settings_conflict",
            &format!("revision {stale}"),
        );
        assert_eq!(
            message(&r),
            format!(
                "the backup destinations changed since revision {stale} (now 2); read them again"
            )
        );
        assert_eq!(snapshot(&vault), before, "revision {stale}: 0 writes");
    }
    let v = env.body("notes").await;
    assert_eq!(v["revision"], json!(2), "the revision is unchanged");
    assert_eq!(dest_of(&v, "first")["schedule"]["hours"], json!(6));

    // A never-saved vault is at revision 0.
    let fresh = env.vault("fresh");
    let before = snapshot(&fresh);
    let r = env
        .put(
            "fresh",
            &put_body(
                1,
                vec![entry(
                    Some("default"),
                    &a.0,
                    json!({"kind": "off"}),
                    true,
                    30,
                )],
            ),
        )
        .await;
    assert_c1(
        &r,
        409,
        "backup_settings_conflict",
        "never saved, revision 1",
    );
    assert_eq!(snapshot(&fresh), before, "no settings file is written");
    assert_eq!(env.body("fresh").await["saved"], json!(false));
}

// ---------------------------------------------------------------------------
// AC 6: invalid PUTs
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn put_errors_are_400_invalid_argument_and_write_nothing() {
    let env = Env::start(&["notes", "fresh"]).await;
    let vault = env.vault("notes");
    let (a, b) = (env.location(0).0, env.location(1).0);
    save(
        &vault,
        1,
        vec![stored("first", &env.location(0), every(6), true, 30)],
    );
    let six = || json!({"kind": "every_hours", "hours": 6});
    let gone = gone_location(&env.tmp.path().join("old disk")).0;

    // (case, vault, body). `notes` is saved at revision 1 with `first` on A;
    // `fresh` was never saved (its current list is `default` on A).
    let cases: Vec<(&str, &str, Value)> = vec![
        (
            "an unknown id",
            "notes",
            put_body(1, vec![entry(Some("nope"), &a, six(), true, 30)]),
        ),
        (
            "default once a list is saved",
            "notes",
            put_body(1, vec![entry(Some("default"), &a, six(), true, 30)]),
        ),
        (
            "an unknown location",
            "notes",
            put_body(1, vec![entry(None, &gone, six(), true, 30)]),
        ),
        (
            "keep 0",
            "notes",
            put_body(1, vec![entry(Some("first"), &a, six(), true, 0)]),
        ),
        (
            "keep 366",
            "notes",
            put_body(1, vec![entry(Some("first"), &a, six(), true, 366)]),
        ),
        (
            "every_hours 5",
            "notes",
            put_body(
                1,
                vec![entry(
                    Some("first"),
                    &a,
                    json!({"kind": "every_hours", "hours": 5}),
                    true,
                    30,
                )],
            ),
        ),
        (
            "an unknown schedule kind",
            "notes",
            put_body(
                1,
                vec![entry(
                    Some("first"),
                    &a,
                    json!({"kind": "monthly"}),
                    true,
                    30,
                )],
            ),
        ),
        (
            "a daily time out of range",
            "notes",
            put_body(
                1,
                vec![entry(
                    Some("first"),
                    &a,
                    json!({"kind": "daily", "at": "24:00"}),
                    true,
                    30,
                )],
            ),
        ),
        (
            "a weekly day that is not a day",
            "notes",
            put_body(
                1,
                vec![entry(
                    Some("first"),
                    &a,
                    json!({"kind": "weekly", "day": "funday", "at": "04:30"}),
                    true,
                    30,
                )],
            ),
        ),
        (
            "two entries on one location",
            "notes",
            put_body(
                1,
                vec![
                    entry(Some("first"), &a, six(), true, 30),
                    entry(None, &a, six(), true, 30),
                ],
            ),
        ),
        (
            "9 entries",
            "notes",
            put_body(
                1,
                (0..9)
                    .map(|i| entry(None, if i % 2 == 0 { &a } else { &b }, six(), true, 30))
                    .collect(),
            ),
        ),
        (
            "a kept id on another location (D28)",
            "notes",
            put_body(1, vec![entry(Some("first"), &b, six(), true, 30)]),
        ),
        (
            "one id twice (D28)",
            "notes",
            put_body(
                1,
                vec![
                    entry(Some("first"), &a, six(), true, 30),
                    entry(Some("first"), &b, six(), true, 30),
                ],
            ),
        ),
        (
            "default kept on another location (D28)",
            "fresh",
            put_body(0, vec![entry(Some("default"), &b, six(), true, 30)]),
        ),
        (
            "default twice (D28)",
            "fresh",
            put_body(
                0,
                vec![
                    entry(Some("default"), &a, six(), true, 30),
                    entry(Some("default"), &b, six(), true, 30),
                ],
            ),
        ),
        (
            "no revision",
            "notes",
            json!({"destinations": [entry(Some("first"), &a, six(), true, 30)]}),
        ),
        ("no destinations", "notes", json!({"revision": 1})),
        (
            "an entry without a schedule",
            "notes",
            json!({"revision": 1, "destinations": [
                {"id": "first", "location": a, "only_when_changed": true, "keep": 30}
            ]}),
        ),
    ];
    for (case, name, body) in cases {
        let dir = env.vault(name);
        let before = snapshot(&dir);
        let r = env.put(name, &body).await;
        assert_c1(&r, 400, "invalid_argument", case);
        assert!(!message(&r).is_empty(), "{case}: a message");
        assert_eq!(snapshot(&dir), before, "{case}: 0 writes");
    }

    // A body that is not JSON.
    let before = snapshot(&vault);
    let head = format!(
        "PUT {} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nAuthorization: {}\r\n\
         Content-Type: application/json\r\nContent-Length: 9\r\n",
        destinations_path("notes"),
        env.bearer()
    );
    let r = raw_request(env.addr, &head, b"{\"revisio").await;
    assert_c1(&r, 400, "invalid_argument", "not JSON");
    assert_eq!(snapshot(&vault), before, "not JSON: 0 writes");

    assert_eq!(env.body("notes").await["revision"], json!(1));
    assert_eq!(env.body("fresh").await["saved"], json!(false));
}

/// AC 6 (the messages): a duplicated location is named by the 1-based
/// numbers of its two entries up to the 8-entry cap; past the cap the core's
/// "at most 8" wording wins; a stale revision names the stored revision, 0
/// for a never-saved vault.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn put_refusals_name_the_duplicate_location_the_cap_and_the_stored_revision() {
    let env = Env::start(&["notes", "fresh"]).await;
    let (a, b) = (env.loc_id(0), env.loc_id(1));
    let six = || json!({"kind": "every_hours", "hours": 6});
    let alternating = |n: usize| -> Vec<Value> {
        (0..n)
            .map(|i| entry(None, if i % 2 == 0 { &a } else { &b }, six(), true, 30))
            .collect()
    };

    let r = env
        .put(
            "notes",
            &put_body(
                0,
                vec![
                    entry(None, &a, six(), true, 30),
                    entry(None, &a, six(), true, 30),
                ],
            ),
        )
        .await;
    assert_c1(&r, 400, "invalid_argument", "two entries, one location");
    assert_eq!(
        message(&r),
        format!("backup destinations 1 and 2 use the same location {a}")
    );

    // Eight entries is the cap itself: the duplicate is still named, by the
    // first earlier entry on the same location.
    let r = env.put("notes", &put_body(0, alternating(8))).await;
    assert_c1(&r, 400, "invalid_argument", "8 entries, duplicates");
    assert_eq!(
        message(&r),
        format!("backup destinations 1 and 3 use the same location {a}")
    );

    // Nine is over the cap: the core's count message, not a duplicate.
    let r = env.put("notes", &put_body(0, alternating(9))).await;
    assert_c1(&r, 400, "invalid_argument", "9 entries");
    let m = message(&r);
    assert!(m.contains("at most 8"), "the cap is named: {m}");
    assert!(
        !m.contains("same location"),
        "not the duplicate wording: {m}"
    );

    // A never-saved vault is at revision 0.
    let r = env.put("fresh", &put_body(4, vec![])).await;
    assert_c1(
        &r,
        409,
        "backup_settings_conflict",
        "never saved, revision 4",
    );
    assert_eq!(
        message(&r),
        "the backup destinations changed since revision 4 (now 0); read them again"
    );
}

/// AC 6 (the messages, two faults): the server's duplicate-location wording
/// replaces the core's message only when the duplicate is the core's first
/// refusal. An unknown id, an unknown location or a bad keep that the core
/// meets before the duplicate keeps the core's message.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn put_keeps_the_cores_message_when_another_fault_comes_before_the_duplicate_location() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let (a, b) = (env.loc_id(0), env.loc_id(1));
    let six = || json!({"kind": "every_hours", "hours": 6});
    let gone = gone_location(&env.tmp.path().join("old disk")).0;
    save(
        &vault,
        1,
        vec![stored("first", &env.location(0), every(6), true, 30)],
    );

    // (case, entries, what the message must contain)
    let cases: Vec<(&str, Vec<Value>, String)> = vec![
        (
            "an unknown id, then two entries on B",
            vec![
                entry(Some("nope"), &a, six(), true, 30),
                entry(None, &b, six(), true, 30),
                entry(None, &b, six(), true, 30),
            ],
            "unknown destination id \"nope\"".to_string(),
        ),
        (
            "an unknown location, then two entries on B",
            vec![
                entry(None, &gone, six(), true, 30),
                entry(None, &b, six(), true, 30),
                entry(None, &b, six(), true, 30),
            ],
            "unknown backup location".to_string(),
        ),
        (
            "keep 0 on the duplicate entry itself",
            vec![
                entry(None, &b, six(), true, 30),
                entry(None, &b, six(), true, 0),
            ],
            "keep 0 is not between 1 and".to_string(),
        ),
    ];
    for (case, entries, expected) in cases {
        let before = snapshot(&vault);
        let r = env.put("notes", &put_body(1, entries)).await;
        assert_c1(&r, 400, "invalid_argument", case);
        let m = message(&r);
        assert!(m.contains(&expected), "{case}: the core's message: {m}");
        assert!(
            !m.contains("use the same location"),
            "{case}: not the duplicate wording: {m}"
        );
        assert_eq!(snapshot(&vault), before, "{case}: 0 writes");
    }
}

// ---------------------------------------------------------------------------
// AC 7: no locations
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn put_with_no_locations_and_a_non_empty_list_is_409_backups_not_configured() {
    let env = Env::start_with(
        Opts {
            dirs: vec![],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let vault = env.vault("notes");
    let v = env.body("notes").await;
    assert_eq!(v["locations"], json!([]));
    assert_eq!(v["destinations"], json!([]));

    let before = snapshot(&vault);
    let somewhere = gone_location(&env.tmp.path().join("somewhere")).0;
    let r = env
        .put(
            "notes",
            &put_body(
                0,
                vec![entry(
                    None,
                    &somewhere,
                    json!({"kind": "daily", "at": "03:00"}),
                    true,
                    30,
                )],
            ),
        )
        .await;
    assert_c1(&r, 409, "backups_not_configured", "no --backup-dir");
    assert_eq!(message(&r), NOT_CONFIGURED);
    assert_eq!(snapshot(&vault), before, "0 writes");

    // An empty list is not refused: it saves "no server destinations".
    let r = env.put("notes", &put_body(0, vec![])).await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_eq!(
        (
            v["saved"].clone(),
            v["revision"].clone(),
            v["destinations"].clone()
        ),
        (json!(true), json!(1), json!([]))
    );
}

// ---------------------------------------------------------------------------
// AC 8: concurrent PUTs
// ---------------------------------------------------------------------------

/// `n` PUTs of `body` to `names` (round robin), all sent at once; returns
/// each answer's status and C1 code (or `""`).
async fn put_all_at_once(env: &Env, names: &[&str], body: &Value, n: usize) -> Vec<(u16, String)> {
    let handles: Vec<JoinHandle<(u16, String)>> = (0..n)
        .map(|i| {
            let (addr, body) = (env.addr, body.clone());
            let path = destinations_path(names[i % names.len()]);
            tokio::spawn(async move {
                let r = call_at(addr, "PUT", &path, Some(&body)).await;
                let code = if r.status == 200 {
                    String::new()
                } else {
                    r.c1_code()
                };
                (r.status, code)
            })
        })
        .collect();
    let mut out = Vec::new();
    for h in handles {
        out.push(h.await.expect("no panic"));
    }
    out
}

fn assert_one_winner(answers: &[(u16, String)], what: &str) {
    let won = answers.iter().filter(|(s, _)| *s == 200).count();
    assert_eq!(won, 1, "{what}: exactly one 200: {answers:?}");
    for (status, code) in answers.iter().filter(|(s, _)| *s != 200) {
        assert_eq!(
            (*status, code.as_str()),
            (409, "backup_settings_conflict"),
            "{what}: every other PUT is a conflict: {answers:?}"
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn concurrent_puts_with_the_same_revision_get_exactly_one_200_and_the_rest_409() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let a = env.loc_id(0);
    for revision in 0u64..3 {
        let body = put_body(
            revision,
            vec![entry(
                None,
                &a,
                json!({"kind": "every_hours", "hours": 6}),
                true,
                30,
            )],
        );
        let answers = put_all_at_once(&env, &["notes"], &body, 8).await;
        assert_one_winner(&answers, &format!("revision {revision}"));
        assert_eq!(saved(&vault).revision, revision + 1, "one write");
        assert_eq!(env.body("notes").await["revision"], json!(revision + 1));
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn concurrent_puts_to_one_vault_named_in_any_case_share_its_lock() {
    let env = Env::start(&["Notes", "bravo"]).await;
    let body = put_body(
        0,
        vec![entry(
            Some("default"),
            &env.loc_id(0),
            json!({"kind": "off"}),
            true,
            30,
        )],
    );
    let answers = put_all_at_once(&env, &["notes", "NOTES", "Notes", "nOTES"], &body, 8).await;
    assert_one_winner(&answers, "one vault in four spellings");
    assert_eq!(saved(&env.vault("Notes")).revision, 1);

    // Another vault has its own revision.
    let r = env.put("bravo", &body).await;
    assert_eq!(r.status, 200, "{}", r.body);
    assert_eq!(r.json()["revision"], json!(1));
}

/// AC 8 (the lock outlives the request): a PUT whose request is dropped
/// while its blocking read-check-write is still running (a client that
/// disconnects) keeps its vault locked until that write is done, so a second
/// PUT at the same revision cannot also pass the revision check.
///
/// The settings file is a FIFO, so the first PUT's read blocks until the
/// test lets it go. The runtime has two blocking threads: a second PUT that
/// took the lock too early would use the second one, and could read the
/// file before the first one's write.
#[cfg(unix)]
#[test]
fn a_put_dropped_while_its_write_runs_keeps_its_vault_locked_until_the_write_is_done() {
    use axum::response::IntoResponse;
    use memex_mcp::server::backup_settings::{put, PutLocks, PutRequest};
    use memex_mcp::server::request_clock::SharedClock;
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;

    /// `O_NONBLOCK` of the platforms this runs on.
    #[cfg(target_os = "macos")]
    const O_NONBLOCK: i32 = 0x0004;
    #[cfg(not(target_os = "macos"))]
    const O_NONBLOCK: i32 = 0o4000;
    /// `errno` of a non-blocking write open of a FIFO nobody reads.
    const ENXIO: i32 = 6;

    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .max_blocking_threads(2)
        .enable_all()
        .build()
        .expect("runtime");
    rt.block_on(async {
        let tmp = tempfile::tempdir().expect("temp dir");
        let root = tmp.path().join("vault root");
        let loc = tmp.path().join("loc a");
        fs::create_dir(&root).unwrap();
        fs::create_dir(&loc).unwrap();
        make_vault(&root, "notes");
        let vault = root.join("notes");
        let (_router, service) = app(ServerConfig::new(root.clone(), TEST_TOKEN).with_backups(
            BackupConfig {
                dirs: vec![loc],
                keep: 30,
            },
        ));
        let clock: SharedClock = Arc::new(SetClock {
            ms: AtomicI64::new(NOW),
            zone: Mutex::new(Vec::new()),
        });
        let locks = Arc::new(PutLocks::default());
        let fifo = vault.join(settings::SETTINGS_FILE);
        let made = std::process::Command::new("mkfifo")
            .arg(&fifo)
            .status()
            .expect("mkfifo runs");
        assert!(made.success(), "mkfifo {}", fifo.display());
        // A failing run must not leave a PUT reading the FIFO for ever (the
        // runtime would wait for it): this feeds every reader still waiting.
        struct FeedReaders(PathBuf);
        impl Drop for FeedReaders {
            fn drop(&mut self) {
                use std::os::unix::fs::FileTypeExt;
                for _ in 0..50 {
                    let is_fifo = fs::symlink_metadata(&self.0)
                        .map(|m| m.file_type().is_fifo())
                        .unwrap_or(false);
                    if !is_fifo {
                        return;
                    }
                    match fs::OpenOptions::new()
                        .write(true)
                        .custom_flags(O_NONBLOCK)
                        .open(&self.0)
                    {
                        Ok(mut w) => {
                            let _ = w.write_all(b"x");
                        }
                        Err(_) => return,
                    }
                    std::thread::sleep(Duration::from_millis(20));
                }
            }
        }
        let _feed = FeedReaders(fifo.clone());

        let request = || PutRequest {
            revision: 0,
            destinations: Vec::new(),
        };
        let spawn_put = || {
            let (service, locks, clock, vault) =
                (service.clone(), locks.clone(), clock.clone(), vault.clone());
            tokio::spawn(async move { put(&service, &locks, &clock, &vault, request()).await })
        };

        // The first PUT reads the settings file: its blocking read waits for
        // a writer. A non-blocking write open succeeds once that read is
        // pending, and then holds the read open.
        let first = spawn_put();
        let started = Instant::now();
        let mut writer = loop {
            match fs::OpenOptions::new()
                .write(true)
                .custom_flags(O_NONBLOCK)
                .open(&fifo)
            {
                Ok(w) => break w,
                Err(e) if e.raw_os_error() == Some(ENXIO) => {
                    assert!(
                        started.elapsed() < WAIT,
                        "the first PUT never read the file"
                    );
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
                Err(e) => panic!("open {}: {e}", fifo.display()),
            }
        };
        // The client goes away: the handler future is dropped while the
        // blocking task keeps running.
        first.abort();
        assert!(first.await.unwrap_err().is_cancelled());

        // A second PUT at the same revision. It must wait for the first
        // one's write, so it holds no blocking thread: a probe finds the
        // runtime's second one free. (A PUT that took the released lock
        // would be reading the FIFO on it.)
        let second = spawn_put();
        tokio::task::yield_now().await;
        let probe = tokio::time::timeout(WAIT / 20, tokio::task::spawn_blocking(|| ())).await;
        assert!(
            probe.is_ok(),
            "the second PUT holds a blocking thread while the first one's write is running"
        );

        // Let the first PUT's read finish: the stored list is never saved
        // (revision 0), so its write goes through and renames over the FIFO.
        let never_saved = serde_json::to_vec(&BackupSettings {
            format: 1,
            revision: 0,
            destinations: Vec::new(),
        })
        .unwrap();
        writer.write_all(&never_saved).expect("write the settings");
        drop(writer);

        let answer = tokio::time::timeout(WAIT, second)
            .await
            .expect("the second PUT answers")
            .expect("no panic");
        let refused = answer.expect_err("the second PUT must find revision 1, not 0");
        let response = refused.into_response();
        assert_eq!(response.status(), 409);
        let body = axum::body::to_bytes(response.into_body(), usize::MAX)
            .await
            .unwrap();
        assert!(
            String::from_utf8_lossy(&body).contains("backup_settings_conflict"),
            "a conflict: {}",
            String::from_utf8_lossy(&body)
        );
        assert_eq!(
            saved(&vault).revision,
            1,
            "the first PUT's write landed once"
        );
    });
    rt.shutdown_timeout(Duration::from_secs(5));
}

// ---------------------------------------------------------------------------
// AC 9: running a destination
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn run_answers_202_with_the_get_body_and_that_destination_in_progress() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    save(
        &vault,
        1,
        vec![
            stored("first", &env.location(0), every(6), true, 30),
            stored("second", &env.location(1), every(6), true, 30),
        ],
    );
    let gate = env.hooks.hold("notes");
    let r = env.run("notes", "first").await;
    assert_eq!(r.status, 202, "{}", r.body);
    let v = r.json();
    assert_keys(&v, &R51_KEYS, "the run answers the GET body");
    assert_eq!(v["revision"], json!(1));
    let first = dest_of(&v, "first");
    assert_keys(first, &R51_DESTINATION_KEYS, "first");
    assert_eq!(first["in_progress"], json!(true), "{first}");
    assert_eq!(next_retry(first), (Value::Null, Value::Null));
    assert_eq!(dest_of(&v, "second")["in_progress"], json!(false));

    env.wait_entered("notes", 1).await;
    assert_eq!(env.body("notes").await, v, "the GET body while it runs");

    gate.open();
    let done = env.wait_idle("notes").await;
    assert_eq!(dest_of(&done, "first")["last_result"], json!("created"));
    assert_eq!(zips_in(&env.dest(0, "notes")).len(), 1);
    assert!(zips_in(&env.dest(1, "notes")).is_empty(), "only that one");
}

/// The 202 body names the destination in progress even when its backup
/// ended before the body was read (an empty vault backs up in no time).
///
/// The runtime has one blocking thread, so the test orders the handler's
/// two reads of the settings (the one before it queues the backup, the one
/// that builds the body) with blocking tasks of its own: the backup runs to
/// its end between them. Only the handler's own answer can still say
/// `in_progress`, with no next run and no retry. A backup that wrote its
/// file leaves a next run to hold back, a failed one leaves a retry.
#[test]
fn run_answers_in_progress_even_when_the_backup_ended_before_the_body_was_read() {
    run_whose_backup_ends_before_the_body_is_read(false);
}

#[test]
fn run_answers_in_progress_even_when_the_backup_failed_before_the_body_was_read() {
    run_whose_backup_ends_before_the_body_is_read(true);
}

/// The body of both tests above; the backup fails when `fail`.
fn run_whose_backup_ends_before_the_body_is_read(fail: bool) {
    use memex_mcp::server::backup_settings::run;
    use memex_mcp::server::request_clock::SharedClock;
    use std::future::Future;
    use std::sync::atomic::AtomicUsize;
    use std::sync::mpsc;
    use std::task::{Context, Waker};
    use tokio::sync::oneshot;

    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .max_blocking_threads(1)
        .enable_all()
        .build()
        .expect("runtime");
    rt.block_on(async {
        let tmp = tempfile::tempdir().expect("temp dir");
        let root = tmp.path().join("vault root");
        let loc = tmp.path().join("loc a");
        fs::create_dir(&root).unwrap();
        fs::create_dir(&loc).unwrap();
        make_vault(&root, "notes");
        let vault = root.join("notes");
        let clock = Arc::new(SetClock {
            ms: AtomicI64::new(NOW),
            zone: Mutex::new(Vec::new()),
        });
        let written = Arc::new(AtomicUsize::new(0));
        let hook_count = written.clone();
        let (_router, service) = app(ServerConfig::new(root.clone(), TEST_TOKEN)
            .with_clock(clock.clone())
            .with_backup_archive_hook(move |_: &Path, file: File| {
                hook_count.fetch_add(1, Ordering::SeqCst);
                if fail {
                    return Err(io::Error::other("disk full"));
                }
                Ok(Box::new(file) as Box<dyn ArchiveSink>)
            })
            .with_backups(BackupConfig {
                dirs: vec![loc],
                keep: 30,
            }));
        let location = (
            service.locations()[0].id.clone(),
            service.locations()[0].path.clone(),
        );
        save(
            &vault,
            1,
            vec![stored("first", &location, every(6), true, 30)],
        );
        let shared_clock: SharedClock = clock.clone();

        // A blocking task that holds the one blocking thread until its
        // sender is sent to or dropped (a failing test drops it).
        let hold = || {
            let (release, released) = mpsc::channel::<()>();
            let (started_tx, started) = oneshot::channel::<()>();
            tokio::task::spawn_blocking(move || {
                let _ = started_tx.send(());
                let _ = released.recv();
            });
            (release, started)
        };

        // B1 holds the thread. The handler is polled once, here: it reads
        // the settings (queued behind B1) and waits.
        let (release_first, first_started) = hold();
        first_started.await.expect("the first holder starts");
        let mut handler = {
            let (service, clock, vault) = (service.clone(), shared_clock.clone(), vault.clone());
            Box::pin(async move { run(&service, &clock, &vault, "first").await })
        };
        assert!(
            handler
                .as_mut()
                .poll(&mut Context::from_waker(Waker::noop()))
                .is_pending(),
            "the run waits for its first read"
        );
        // B2 queues right behind that read, so the handler's second read
        // (which builds the body) queues behind B2.
        let (release_second, second_started) = hold();
        let handler = tokio::spawn(handler);
        release_first.send(()).unwrap();
        second_started.await.expect("the second holder starts");

        // The handler queues the backup; let it end, claim and all (the
        // runner is first in first out), while the body is not yet built.
        wait_until("the backup reaches the write step", || {
            written.load(Ordering::SeqCst) == 1
        })
        .await;
        service
            .run_exclusive(&vault, || ())
            .await
            .expect("the runner ran the marker after the backup");
        release_second.send(()).unwrap();

        let body = tokio::time::timeout(WAIT, handler)
            .await
            .expect("the run answers")
            .expect("no panic")
            .unwrap_or_else(|e| panic!("run refused: {e:?}"));
        let first = dest_of(&body, "first");
        assert_eq!(
            first["last_result"],
            json!(if fail { "backup_failed" } else { "created" }),
            "the backup had ended: {first}"
        );
        assert_eq!(first["in_progress"], json!(true), "{first}");
        assert_eq!(next_retry(first), (Value::Null, Value::Null), "{first}");

        // And the same destination, read now, is idle with the next run or
        // the retry that the answer above held back.
        let now = service.destination_views(&vault).await.expect("views");
        let idle = &now.destinations[0];
        assert!(!idle.in_progress);
        if fail {
            assert!(idle.retry_at.is_some(), "a failed backup retries");
        } else {
            assert!(
                idle.next_run_at.is_some(),
                "a created backup has a next run"
            );
        }
    });
    rt.shutdown_timeout(Duration::from_secs(5));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_second_run_of_a_queued_or_running_destination_is_409_and_another_destination_queues_after_it(
) {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    save(
        &vault,
        1,
        vec![
            stored("first", &env.location(0), every(6), true, 30),
            stored("second", &env.location(1), every(6), true, 30),
        ],
    );
    let (dest_a, dest_b) = (env.dest(0, "notes"), env.dest(1, "notes"));
    env.hooks.watch(&[dest_a.clone(), dest_b.clone()]);
    let gate = env.hooks.hold("notes");

    let r = env.run("notes", "first").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("notes", 1).await;

    let r = env.run("notes", "first").await;
    assert_c1(&r, 409, "backup_in_progress", "first, while it runs");
    assert_eq!(
        message(&r),
        "a backup to this destination is already running or queued: first"
    );

    let r = env.run("notes", "second").await;
    assert_eq!(
        r.status, 202,
        "another destination of the vault: {}",
        r.body
    );
    let v = r.json();
    assert_eq!(dest_of(&v, "first")["in_progress"], json!(true));
    assert_eq!(dest_of(&v, "second")["in_progress"], json!(true), "queued");

    let r = env.run("notes", "second").await;
    assert_c1(&r, 409, "backup_in_progress", "second, while it is queued");
    assert_eq!(
        message(&r),
        "a backup to this destination is already running or queued: second"
    );
    assert_eq!(env.hooks.total(), 1, "second waits for the one runner");

    gate.open();
    env.wait_entered("notes", 2).await;
    let done = env.wait_idle("notes").await;
    for id in ["first", "second"] {
        assert_eq!(dest_of(&done, id)["last_result"], json!("created"), "{id}");
    }
    let snapshots = env.hooks.snapshots.lock().unwrap().clone();
    assert_eq!(
        snapshots,
        vec![vec![0, 0], vec![1, 0]],
        "second started only once first had written its file"
    );
    assert_eq!(
        env.hooks.total(),
        2,
        "one backup each: the 409s queued nothing"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn run_always_writes_a_new_backup_even_when_only_when_changed_and_nothing_changed() {
    let env = Env::start(&["notes"]).await;
    let dest = env.dest(0, "notes");
    let r = env.run("notes", "default").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("notes", 1).await;
    env.wait_idle("notes").await;
    assert_eq!(zips_in(&dest).len(), 1);

    env.clock.set(NOW + SECOND);
    let r = env.run("notes", "default").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("notes", 2).await;
    let v = env.wait_idle("notes").await;
    assert_eq!(dest_of(&v, "default")["last_result"], json!("created"));
    assert_eq!(
        zips_in(&dest).len(),
        2,
        "a second file, unchanged vault or not"
    );
}

// ---------------------------------------------------------------------------
// AC 10: run errors
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn run_of_an_unknown_id_is_404_backup_destination_not_found() {
    let env = Env::start(&["notes", "bravo"]).await;
    let r = env.run("notes", UNKNOWN_ID).await;
    assert_c1(&r, 404, "backup_destination_not_found", "an unknown id");
    assert_eq!(
        message(&r),
        format!("no backup destination {UNKNOWN_ID} in vault notes")
    );

    // `default` once the saved list no longer has it.
    save(
        &env.vault("bravo"),
        1,
        vec![stored("first", &env.location(1), every(6), true, 30)],
    );
    let r = env.run("bravo", "default").await;
    assert_c1(
        &r,
        404,
        "backup_destination_not_found",
        "default after a save",
    );
    assert_eq!(message(&r), "no backup destination default in vault bravo");
    assert_eq!(env.hooks.total(), 0, "nothing ran");
    assert!(zips_in(&env.dest(0, "bravo")).is_empty());

    // A server without --backup-dir has no destinations at all.
    let off = Env::start_with(
        Opts {
            dirs: vec![],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let r = off.run("notes", "default").await;
    assert_c1(&r, 404, "backup_destination_not_found", "no --backup-dir");
    assert_eq!(off.hooks.total(), 0);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn run_of_a_destination_whose_location_is_gone_is_409_backup_location_missing() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let gone = gone_location(&env.tmp.path().join("old disk"));
    save(
        &vault,
        1,
        vec![
            stored("old", &gone, every(6), true, 30),
            stored("here", &env.location(0), every(6), true, 30),
        ],
    );
    let r = env.run("notes", "old").await;
    assert_c1(&r, 409, "backup_location_missing", "a missing location");
    assert_eq!(message(&r), location_missing_message(&gone.1));
    assert_eq!(env.hooks.total(), 0, "nothing ran");
    assert!(!gone.1.exists(), "the location is never created");
    assert_eq!(
        dest_of(&env.body("notes").await, "old")["in_progress"],
        json!(false)
    );
}

// ---------------------------------------------------------------------------
// AC 11: an invalid settings file (D6, D28)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_invalid_settings_file_makes_get_500_internal_naming_backup_settings_json() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    write_invalid_settings(&vault);
    let r = env.get("notes").await;
    assert_c1(&r, 500, "internal", "GET with an invalid file");
    let m = message(&r);
    assert!(m.contains(settings::SETTINGS_FILE), "names the file: {m}");
    assert!(!r.body.contains("\"destinations\""), "no list: {}", r.body);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn put_while_the_settings_file_is_invalid_is_500_internal_and_leaves_the_file_untouched() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let bytes = write_invalid_settings(&vault);
    let before = snapshot(&vault);
    let a = env.loc_id(0);
    for body in [
        put_body(
            0,
            vec![entry(Some("default"), &a, json!({"kind": "off"}), true, 30)],
        ),
        put_body(1, vec![]),
        put_body(0, vec![entry(None, &a, json!({"kind": "off"}), true, 30)]),
    ] {
        let r = env.put("notes", &body).await;
        assert_c1(&r, 500, "internal", &format!("PUT {body}"));
        let m = message(&r);
        assert!(m.contains(settings::SETTINGS_FILE), "names the file: {m}");
        assert_eq!(snapshot(&vault), before, "PUT {body}: nothing written");
    }
    assert_eq!(
        fs::read(vault.join(settings::SETTINGS_FILE)).unwrap(),
        bytes
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn run_while_the_settings_file_is_invalid_is_500_internal_and_runs_nothing() {
    let env = Env::start(&["notes"]).await;
    write_invalid_settings(&env.vault("notes"));
    let r = env.run("notes", "default").await;
    assert_c1(&r, 500, "internal", "run with an invalid file");
    assert!(message(&r).contains(settings::SETTINGS_FILE));
    assert_eq!(env.hooks.total(), 0, "nothing falls back to the default");
}

// ---------------------------------------------------------------------------
// Routing and the access token
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_destinations_routes_answer_c1_405_for_every_other_method() {
    let env = Env::start(&["notes"]).await;
    assert_wrong_method_is_c1_405_at(
        env.addr,
        &env.bearer(),
        &[
            (destinations_path("notes").as_str(), &["GET", "PUT"]),
            (run_path("notes", "default").as_str(), &["POST"]),
        ],
    )
    .await;
    assert_eq!(env.hooks.total(), 0);
    assert!(!env.vault("notes").join(settings::SETTINGS_FILE).exists());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_destinations_routes_answer_401_without_the_access_token_and_change_nothing() {
    let env = Env::start(&["notes"]).await;
    let body = put_body(0, vec![]);
    for (method, path) in [
        ("GET", destinations_path("notes")),
        ("PUT", destinations_path("notes")),
        ("POST", run_path("notes", "default")),
    ] {
        for auth in [None, Some("Bearer not-the-token")] {
            let mut req = client().request(
                reqwest::Method::from_bytes(method.as_bytes()).unwrap(),
                format!("http://{}{path}", env.addr),
            );
            if let Some(a) = auth {
                req = req.header("authorization", a);
            }
            if method == "PUT" {
                req = req.json(&body);
            }
            let r = Reply::read(req.send().await.unwrap()).await;
            assert_c1(
                &r,
                401,
                "unauthorized",
                &format!("{method} {path} {auth:?}"),
            );
        }
    }
    assert_eq!(env.hooks.total(), 0);
    assert!(!env.vault("notes").join(settings::SETTINGS_FILE).exists());
    assert_eq!(env.get("notes").await.status, 200, "with the token");
}

// ---------------------------------------------------------------------------
// AC 12: the fixture rows (D3)
// ---------------------------------------------------------------------------

fn runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("runtime")
}

fn domain() -> PathBuf {
    api_v1_dir().join("backup_destinations")
}

fn fixture(file: &str) -> Value {
    let path = domain().join(file);
    serde_json::from_slice(&fs::read(&path).unwrap_or_else(|e| panic!("{file}: {e}")))
        .unwrap_or_else(|e| panic!("{file} is not JSON: {e}"))
}

/// One fixture row against the server at `addr`, with the token.
async fn exec_at(addr: SocketAddr, req: &FixtureRequest) -> FixtureResponse {
    let mut head = format!(
        "{} {} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nAuthorization: Bearer {TEST_TOKEN}\r\n",
        req.method, req.path
    );
    for (k, v) in &req.headers {
        head.push_str(&format!("{k}: {v}\r\n"));
    }
    let body = req.body.clone().unwrap_or_default();
    head.push_str(&format!("Content-Length: {}\r\n", body.len()));
    let reply = raw_request(addr, &head, &body).await;
    FixtureResponse {
        status: reply.status,
        body: reply.body.into_bytes(),
    }
}

/// The served rows: each body holds no location path or id (D3; W0b's
/// `flips_to_served`). No one server state answers all four, so the runner
/// sends the `backups_not_configured` row (the only PUT at revision 0) to a
/// server without `--backup-dir`, and the rest to one whose vault is saved
/// at revision 3 with `default` running.
#[test]
fn served_backup_destinations_fixture_rows_match_the_server() {
    let rows = load_rows(&domain()).expect("backup_destinations/index.json parses");
    let served: BTreeSet<&str> = rows
        .iter()
        .filter(|r| !r.dart_only)
        .map(|r| r.response.as_str())
        .collect();
    assert_eq!(
        served,
        BTreeSet::from([
            "put_conflict.json",
            "put_not_configured.json",
            "run_in_progress.json",
            "run_not_found.json",
        ]),
        "the rows #218 serves (D3)"
    );

    let rt = runtime();
    let on = rt.block_on(Env::start_with(Opts::default(), |root| {
        materialize_seed(root);
    }));
    let off = rt.block_on(Env::start_with(
        Opts {
            dirs: vec![],
            ..Opts::default()
        },
        |root| {
            materialize_seed(root);
        },
    ));
    save(
        &on.vault(SEED_VAULT_NAME),
        3,
        vec![stored("default", &on.location(0), daily(3, 0), true, 30)],
    );
    let gate = on.hooks.hold(SEED_VAULT_NAME);
    let r = rt.block_on(on.run(SEED_VAULT_NAME, "default"));
    assert_eq!(r.status, 202, "default runs while the rows go: {}", r.body);
    rt.block_on(on.wait_entered(SEED_VAULT_NAME, 1));

    let result = run_rows(&domain(), bless_requested(), |req| {
        let revision = req
            .body
            .as_deref()
            .and_then(|b| serde_json::from_slice::<Value>(b).ok())
            .map(|v| v["revision"].clone());
        let addr = if req.method == "PUT" && revision == Some(json!(0)) {
            off.addr
        } else {
            on.addr
        };
        rt.block_on(exec_at(addr, req))
    });
    gate.open();
    rt.block_on(on.wait_idle(SEED_VAULT_NAME));
    assert!(
        !off.vault(SEED_VAULT_NAME)
            .join(settings::SETTINGS_FILE)
            .exists(),
        "the refused PUT wrote nothing"
    );
    drop((on, off));
    if let Err(e) = result {
        panic!("{e}");
    }
}

/// The test-local substitution for the `dart_only` rows: the server's temp
/// locations, their ids and minted ids become the fixture's values.
struct Substitution {
    /// `(actual, fixture)`, replaced inside every string.
    within: Vec<(String, String)>,
    /// `(actual, fixture)`, replacing a whole string.
    whole: Vec<(String, String)>,
}

impl Substitution {
    /// `env`'s two locations as the fixtures' `/vaults/.backups` and
    /// `/backups`.
    fn of(env: &Env) -> Substitution {
        let locations = fixture("get_never_saved.json")["locations"].clone();
        let mut within = Vec::new();
        for i in 0..2 {
            let (id, path) = env.location(i);
            let want = &locations[i];
            within.push((
                path.display().to_string(),
                want["path"].as_str().unwrap().into(),
            ));
            within.push((id, want["id"].as_str().unwrap().into()));
        }
        Substitution {
            within,
            whole: Vec::new(),
        }
    }

    fn apply(&self, v: &Value, to_fixture: bool) -> Value {
        match v {
            Value::String(s) => {
                let mut s = s.clone();
                for (actual, fixture) in &self.whole {
                    let (from, to) = if to_fixture {
                        (actual, fixture)
                    } else {
                        (fixture, actual)
                    };
                    if s == *from {
                        s = to.clone();
                    }
                }
                for (actual, fixture) in &self.within {
                    let (from, to) = if to_fixture {
                        (actual, fixture)
                    } else {
                        (fixture, actual)
                    };
                    s = s.replace(from.as_str(), to);
                }
                Value::String(s)
            }
            Value::Array(a) => Value::Array(a.iter().map(|x| self.apply(x, to_fixture)).collect()),
            Value::Object(m) => Value::Object(
                m.iter()
                    .map(|(k, x)| (k.clone(), self.apply(x, to_fixture)))
                    .collect(),
            ),
            other => other.clone(),
        }
    }

    /// The row's request body with the server's values.
    fn request(&self, file: &str) -> Value {
        self.apply(&fixture(file), false)
    }

    /// Asserts `r` is the row's status and its response, byte for byte after
    /// the substitution and `normalize_volatile`.
    fn assert_row(&self, r: &Reply, status: u16, file: &str) {
        assert_eq!(r.status, status, "{file}: {}", r.body);
        let actual = canonical_json(&normalize_volatile(&self.apply(&r.json(), true)));
        let expected = canonical_json(&normalize_volatile(&fixture(file)));
        assert_eq!(
            actual, expected,
            "{file}: the server's body after substitution"
        );
    }
}

fn assert_dart_only(files: &[&str]) {
    let rows = load_rows(&domain()).expect("index parses");
    for file in files {
        assert!(
            rows.iter().any(|r| r.response == *file && r.dart_only),
            "{file} stays dart_only (D3): its body holds a location path or id"
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn dart_only_never_saved_get_and_put_rows_match_after_substituting_the_locations() {
    assert_dart_only(&["get_never_saved.json", "put_saved.json"]);
    let env = Env::start_with(Opts::default(), |root| {
        materialize_seed(root);
    })
    .await;
    let mut sub = Substitution::of(&env);

    let r = env.get(SEED_VAULT_NAME).await;
    sub.assert_row(&r, 200, "get_never_saved.json");

    let r = env
        .put(SEED_VAULT_NAME, &sub.request("put.request.json"))
        .await;
    assert_eq!(r.status, 200, "{}", r.body);
    let minted = ids_of(&r.json())[1].clone();
    let fixture_id = ids_of(&fixture("put_saved.json"))[1].clone();
    sub.whole.push((minted, fixture_id));
    sub.assert_row(&r, 200, "put_saved.json");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn dart_only_saved_vault_rows_match_after_substituting_the_locations() {
    assert_dart_only(&[
        "get_saved.json",
        "put_invalid.json",
        "run_location_missing.json",
        "run_accepted.json",
    ]);
    let env = Env::start_with(Opts::default(), |root| {
        materialize_seed(root);
    })
    .await;
    let sub = Substitution::of(&env);
    let vault = env.vault(SEED_VAULT_NAME);
    let (a, b) = (env.location(0), env.location(1));

    // get_saved.json's list and histories, on this server's locations.
    let want = fixture("get_saved.json");
    let ids = ids_of(&want);
    let missing = &want["destinations"][2];
    let gone = (
        missing["location"].as_str().unwrap().to_string(),
        PathBuf::from(
            missing["path"]
                .as_str()
                .unwrap()
                .strip_suffix("/seed")
                .unwrap(),
        ),
    );
    save(
        &vault,
        3,
        vec![
            stored(&ids[0], &a, daily(3, 0), true, 30),
            stored(
                &ids[1],
                &b,
                Schedule::Weekly {
                    day: Weekday::Sun,
                    at: WallTime::new(4, 30).unwrap(),
                },
                false,
                12,
            ),
            stored(&ids[2], &gone, every(6), true, 30),
        ],
    );
    let file_of = |d: &Value| {
        (
            d["last_success_at"].as_i64().unwrap(),
            d["last_file"].as_str().unwrap().to_string(),
            d["last_bytes"].as_u64().unwrap(),
        )
    };
    for (i, dest) in [
        (0, a.1.join("seed")),
        (1, b.1.join("seed")),
        (2, gone.1.join("seed")),
    ] {
        let (at, file, bytes) = file_of(&want["destinations"][i]);
        record_created(&vault, &dest, at, &file, bytes);
    }
    let failed = &want["destinations"][1];
    record_failure(
        &vault,
        &b.1.join("seed"),
        failed["last_attempt_at"].as_i64().unwrap(),
        failed["last_result"].as_str().unwrap(),
        sub.apply(&failed["last_error"], false).as_str().unwrap(),
    );

    let r = env.get(SEED_VAULT_NAME).await;
    sub.assert_row(&r, 200, "get_saved.json");

    let r = env
        .put(SEED_VAULT_NAME, &sub.request("put_invalid.request.json"))
        .await;
    sub.assert_row(&r, 400, "put_invalid.json");

    let r = env.run(SEED_VAULT_NAME, &ids[2]).await;
    sub.assert_row(&r, 409, "run_location_missing.json");

    let gate = env.hooks.hold(SEED_VAULT_NAME);
    let r = env.run(SEED_VAULT_NAME, &ids[0]).await;
    sub.assert_row(&r, 202, "run_accepted.json");
    gate.open();
    env.wait_idle(SEED_VAULT_NAME).await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn dart_only_get_no_locations_row_matches_a_server_without_backup_dir() {
    assert_dart_only(&["get_no_locations.json"]);
    let env = Env::start_with(
        Opts {
            dirs: vec![],
            ..Opts::default()
        },
        |root| {
            materialize_seed(root);
        },
    )
    .await;
    let r = env.get(SEED_VAULT_NAME).await;
    assert_eq!(r.status, 200, "{}", r.body);
    assert_eq!(
        canonical_json(&normalize_volatile(&r.json())),
        canonical_json(&normalize_volatile(&fixture("get_no_locations.json")))
    );
}
