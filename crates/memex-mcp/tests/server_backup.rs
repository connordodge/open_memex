//! WI #320 (R3): vault-server backups, in process (Spec #315 req 28, 29, 30;
//! architecture D15, D16, D17 and the R3 guard ACs).
//!
//! Every test runs `memex_mcp::server::app()` in this process over a temp
//! vault root, with a fake clock ([`SetClock`]) and the archive hook
//! ([`Hooks`]), and calls `BackupService::run_due_checks()` directly (Spec
//! technical decision 12). Results are read back from the vault's
//! `backup-state.json`, the backup folder and `GET …/backup`.
//!
//! Waiting: every wait is for a hook event or a polled condition, up to
//! [`WAIT`]. The only bounded wait for something *not* to happen is
//! [`GRACE`] (a second backup must not start while the first is held); on a
//! loaded machine it can only miss a bug, never fail a correct server.
//!
//! This file never forks a child process: a fork copies every open `flock`
//! fd until exec, so a just-released backup lock could look held to the next
//! backup in this process. The `memex serve` binary tests (flags, start-up
//! validation, the server log, SIGTERM) are in `serve_backup_args.rs`.

#[path = "support/api_fixtures.rs"]
mod api_fixtures;
#[path = "support/server.rs"]
mod server;

use std::collections::{BTreeSet, HashMap, HashSet};
use std::fs::{self, File};
use std::io;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use memex_core::backup::schedule::{self, Schedule, WallTime};
use memex_core::backup::settings::{
    self, BackupSettings, Location, SettingsRead, StoredDestination,
};
use memex_core::backup::{self as core_backup, state, ArchiveSink, BackupRequest, BackupSource};
use memex_core::{Clock, FixedOffset};
use memex_mcp::server::backup::{
    BackupConfig, BackupService, DestinationStatus, DestinationView, DestinationViews,
    EnqueueError, TimeZone,
};
use memex_mcp::server::{app, spawn_backup_checks, ServerConfig};
use rusqlite::{Connection, OpenFlags};
use serde_json::{json, Value};
use tempfile::TempDir;
use tokio::task::JoinHandle;

use api_fixtures::{
    api_v1_dir, bless_requested, canonical_json, materialize_seed, run_rows, FixtureRequest,
    FixtureResponse, SEED_VAULT_NAME,
};
use server::{
    assert_wrong_method_is_c1_405_at, client, make_vault, raw_request, Reply, TEST_TOKEN, WAIT,
};

/// 2026-11-09T09:00:00Z, the fake clock's start.
const T0: i64 = 1_794_214_800_000;
const SECOND: i64 = 1_000;
const MINUTE: i64 = 60 * SECOND;
const HOUR: i64 = 60 * MINUTE;
const DAY: i64 = 24 * HOUR;

/// How long a held backup is given to let a second one start wrongly.
const GRACE: Duration = Duration::from_secs(1);

/// The keys of `GET …/backup` (D17), exactly.
const D17_KEYS: [&str; 10] = [
    "enabled",
    "keep",
    "in_progress",
    "last_attempt_at",
    "last_success_at",
    "last_result",
    "last_error",
    "last_file",
    "last_file_created_at",
    "last_bytes",
];

const NOT_CONFIGURED: &str =
    "backups are not configured on this vault server; start it with --backup-dir";

// ---------------------------------------------------------------------------
// Clock and hooks
// ---------------------------------------------------------------------------

/// A clock the test sets, in a zone the test sets (UTC unless told), so no
/// test depends on the zone of the machine running it.
struct SetClock {
    ms: AtomicI64,
    /// `(from_ms, utc offset in minutes)`, sorted: the offset of an instant
    /// is that of the last entry at or before it. Empty: UTC.
    zone: Mutex<Vec<(i64, i32)>>,
}

impl SetClock {
    fn at(ms: i64) -> SetClock {
        SetClock {
            ms: AtomicI64::new(ms),
            zone: Mutex::new(Vec::new()),
        }
    }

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

/// Called at every hook entry with the vault folder name and the folder
/// names entered before it.
type Check = Box<dyn Fn(&str, &[String]) + Send + Sync>;

/// The archive hook's state: which backups reached the write step (one
/// entry per backup that writes a file), and which to hold or panic.
#[derive(Default)]
struct Hooks {
    entries: Mutex<Vec<String>>,
    holds: Mutex<HashMap<String, Arc<Gate>>>,
    hold_next: Mutex<Option<Arc<Gate>>>,
    panics: Mutex<HashSet<String>>,
    /// Backups of these folders fail (`backup_failed`) once they are let go.
    fails: Mutex<HashSet<String>>,
    checks: Mutex<Vec<Check>>,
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

    /// The next backup of any vault waits at the write step until the gate
    /// opens.
    fn hold_next(&self) -> Arc<Gate> {
        let gate = Arc::new(Gate::default());
        *self.hold_next.lock().unwrap() = Some(gate.clone());
        gate
    }

    /// The next backup of `folder` panics at the write step.
    fn panic_once(&self, folder: &str) {
        self.panics.lock().unwrap().insert(folder.to_string());
    }

    /// The next backup of `folder` fails at the write step, after any hold.
    fn fail_once(&self, folder: &str) {
        self.fails.lock().unwrap().insert(folder.to_string());
    }

    fn check(&self, check: impl Fn(&str, &[String]) + Send + Sync + 'static) {
        self.checks.lock().unwrap().push(Box::new(check));
    }

    fn entries(&self) -> Vec<String> {
        self.entries.lock().unwrap().clone()
    }

    fn count(&self, folder: &str) -> usize {
        self.entries().iter().filter(|e| *e == folder).count()
    }

    fn release_all(&self) {
        for gate in self.holds.lock().unwrap().values() {
            gate.open();
        }
        if let Some(gate) = self.hold_next.lock().unwrap().as_ref() {
            gate.open();
        }
    }

    /// The hook itself, on the backup's own thread.
    fn enter(&self, vault: &Path, file: File) -> io::Result<Box<dyn ArchiveSink>> {
        let name = vault
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let before = self.entries();
        for check in self.checks.lock().unwrap().iter() {
            check(&name, &before);
        }
        self.entries.lock().unwrap().push(name.clone());
        let panics = self.panics.lock().unwrap().remove(&name);
        if panics {
            panic!("test hook: the backup of {name} panics");
        }
        let held = self.holds.lock().unwrap().get(&name).cloned();
        let next = self.hold_next.lock().unwrap().take();
        if let Some(gate) = held.or(next) {
            gate.wait();
        }
        if self.fails.lock().unwrap().remove(&name) {
            return Err(io::Error::other(format!(
                "test hook: the backup of {name} fails"
            )));
        }
        Ok(Box::new(file))
    }
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

struct Opts {
    /// `with_backups` at all (else: a server without `--backup-dir`).
    backups: bool,
    keep: u16,
    /// Whether the backup dirs exist at start.
    dir_exists: bool,
    /// The `--backup-dir` values, in order, as folder names under the temp
    /// dir (Spec #197 R12).
    dirs: Vec<&'static str>,
    /// The clock's zone ([`SetClock::zone`]).
    zone: Vec<(i64, i32)>,
    /// The server's `TZ` name.
    time_zone_name: Option<&'static str>,
}

impl Default for Opts {
    fn default() -> Self {
        Opts {
            backups: true,
            keep: 30,
            dir_exists: true,
            dirs: vec!["backup dir"],
            zone: Vec::new(),
            time_zone_name: None,
        }
    }
}

/// The vault server from `app()`, served on `127.0.0.1:0`, with its
/// `BackupService`.
struct Env {
    tmp: TempDir,
    /// `<tmp>/vault root`.
    root: PathBuf,
    /// `<tmp>/backup dir`, the (first) `--backup-dir`.
    dir: PathBuf,
    /// Every `--backup-dir`, in order (`dirs[0]` is `dir`).
    dirs: Vec<PathBuf>,
    clock: Arc<SetClock>,
    hooks: Arc<Hooks>,
    service: Arc<BackupService>,
    addr: SocketAddr,
    task: JoinHandle<()>,
}

impl Env {
    /// Backups on (keep 30) into an existing dir, over the vaults `names`.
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
        let dirs: Vec<PathBuf> = opts.dirs.iter().map(|d| tmp.path().join(d)).collect();
        let dir = dirs[0].clone();
        fs::create_dir(&root).unwrap();
        if opts.dir_exists {
            for d in &dirs {
                fs::create_dir(d).unwrap();
            }
        }
        prepare(&root);

        let clock = Arc::new(SetClock::at(T0));
        *clock.zone.lock().unwrap() = opts.zone.clone();
        let hooks = Arc::new(Hooks::default());
        let hook_state = hooks.clone();
        let mut config = ServerConfig::new(root.clone(), TEST_TOKEN)
            .with_clock(clock.clone())
            .with_time_zone_name(opts.time_zone_name.map(str::to_string))
            .with_backup_archive_hook(move |vault: &Path, file: File| {
                hook_state.enter(vault, file)
            });
        if opts.backups {
            config = config.with_backups(BackupConfig {
                dirs: dirs.clone(),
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
            dir,
            dirs,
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

    /// `<backup-dir>/<folder>`.
    fn dest(&self, folder: &str) -> PathBuf {
        self.dir.join(folder)
    }

    fn state(&self, folder: &str) -> Option<state::DestinationState> {
        state::destination_state(&self.vault(folder), &self.dest(folder))
    }

    fn recorded(&self, folder: &str) -> state::DestinationState {
        self.state(folder)
            .unwrap_or_else(|| panic!("{folder}: no backup recorded for {:?}", self.dest(folder)))
    }

    fn zips(&self, folder: &str) -> Vec<String> {
        zips_in(&self.dest(folder))
    }

    fn url(&self, path: &str) -> String {
        format!("http://{}{}", self.addr, path)
    }

    fn bearer(&self) -> String {
        format!("Bearer {TEST_TOKEN}")
    }

    async fn call(&self, method: &str, path: &str, auth: Option<&str>) -> Reply {
        let mut req = client().request(
            reqwest::Method::from_bytes(method.as_bytes()).unwrap(),
            self.url(path),
        );
        if let Some(value) = auth {
            req = req.header("authorization", value);
        }
        let resp = req
            .send()
            .await
            .unwrap_or_else(|e| panic!("{method} {path}: {e}"));
        Reply::read(resp).await
    }

    /// `GET /vaults/<name>/api/v1/backup` with the token.
    async fn get(&self, name: &str) -> Reply {
        let bearer = self.bearer();
        self.call("GET", &backup_path(name), Some(&bearer)).await
    }

    /// `POST /vaults/<name>/api/v1/backup` with the token, which must answer
    /// within [`WAIT`] whatever the backup is doing.
    async fn post(&self, name: &str) -> Reply {
        let bearer = self.bearer();
        tokio::time::timeout(WAIT, self.call("POST", &backup_path(name), Some(&bearer)))
            .await
            .unwrap_or_else(|_| panic!("POST {name}: no answer within {WAIT:?}"))
    }

    /// `run_due_checks()`, which must resolve within [`WAIT`].
    async fn run_due_checks(&self) {
        tokio::time::timeout(WAIT, self.service.run_due_checks())
            .await
            .expect("run_due_checks resolved");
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

    /// Polls `GET …/backup` until `in_progress` is false; returns that body.
    async fn wait_idle(&self, name: &str) -> Value {
        let started = Instant::now();
        loop {
            let r = self.get(name).await;
            assert_eq!(r.status, 200, "GET backup of {name}: {}", r.body);
            let v = r.json();
            if v["in_progress"] == json!(false) {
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

fn backup_path(name: &str) -> String {
    format!("/vaults/{name}/api/v1/backup")
}

/// The `.memex.zip` file names in `dir`, sorted (none when it's missing).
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

/// Every entry name directly in `dir`, sorted.
fn names_in(dir: &Path) -> Vec<String> {
    let mut out: Vec<String> = fs::read_dir(dir)
        .unwrap_or_else(|e| panic!("read {}: {e}", dir.display()))
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    out.sort();
    out
}

/// A backup of `vault` into `dest` finished: its file is in place and its
/// `created` result is recorded.
fn backup_done(vault: &Path, dest: &Path) -> bool {
    !zips_in(dest).is_empty()
        && state::destination_state(vault, dest).is_some_and(|s| s.last_result == "created")
}

async fn wait_until(what: &str, mut done: impl FnMut() -> bool) {
    let started = Instant::now();
    while !done() {
        assert!(started.elapsed() < WAIT, "{what}: not after {WAIT:?}");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

fn assert_d17_keys(v: &Value) {
    let keys: BTreeSet<&str> = v
        .as_object()
        .unwrap_or_else(|| panic!("a JSON object: {v}"))
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(
        keys,
        D17_KEYS.into_iter().collect::<BTreeSet<_>>(),
        "exactly the D17 keys (no fingerprint): {v}"
    );
}

/// A body of a vault never backed up, on a server with backups on.
fn never(keep: u16, in_progress: bool) -> Value {
    json!({
        "enabled": true,
        "keep": keep,
        "in_progress": in_progress,
        "last_attempt_at": null,
        "last_success_at": null,
        "last_result": null,
        "last_error": null,
        "last_file": null,
        "last_file_created_at": null,
        "last_bytes": null,
    })
}

/// Changes a vault's content (a new object file), so its next backup writes.
fn touch(vault: &Path, what: &str) {
    let objects = vault.join("objects");
    fs::create_dir_all(&objects).unwrap();
    fs::write(objects.join(format!("{what}.txt")), what).unwrap();
}

// ---------------------------------------------------------------------------
// AC 1: without --backup-dir
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn without_backup_dir_due_checks_make_no_attempt_get_is_disabled_and_post_is_409_not_configured(
) {
    let env = Env::start_with(
        Opts {
            backups: false,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let state_file = env.vault("notes").join(core_backup::STATE_FILE);

    env.run_due_checks().await;
    assert!(env.hooks.entries().is_empty(), "no backup ran");
    assert!(!state_file.exists(), "nothing recorded");

    let r = env.get("notes").await;
    assert_eq!(r.status, 200, "{}", r.body);
    assert_eq!(
        r.json(),
        json!({
            "enabled": false,
            "keep": null,
            "in_progress": false,
            "last_attempt_at": null,
            "last_success_at": null,
            "last_result": null,
            "last_error": null,
            "last_file": null,
            "last_file_created_at": null,
            "last_bytes": null,
        })
    );

    let r = env.post("notes").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backups_not_configured");
    assert_eq!(r.json()["error"]["message"], NOT_CONFIGURED);

    env.run_due_checks().await;
    assert!(
        env.hooks.entries().is_empty(),
        "neither the POST nor a later check ran a backup"
    );
    assert!(!state_file.exists(), "still nothing recorded");
    assert!(
        names_in(&env.dir).is_empty(),
        "nothing is written into a folder the server was never given"
    );
}

// ---------------------------------------------------------------------------
// AC 2: the due rule through run_due_checks and the fake clock
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn first_due_check_backs_up_each_vault_once_an_immediate_second_makes_none_and_24h_later_each_once_more(
) {
    let env = Env::start(&["alpha", "Beta"]).await;
    let vaults = ["alpha", "Beta"];

    env.run_due_checks().await;
    for v in vaults {
        assert_eq!(env.hooks.count(v), 1, "{v}: exactly one backup");
        let s = env.recorded(v);
        // A second attempt in the same call would have recorded `unchanged`.
        assert_eq!(s.last_result, "created", "{v}: {s:?}");
        assert_eq!(s.last_attempt_at, T0, "{v}");
        assert_eq!(s.last_success_at, Some(T0), "{v}");
        assert_eq!(env.zips(v).len(), 1, "{v}: one file");
    }
    assert_eq!(
        names_in(&env.dir),
        vec!["Beta".to_string(), "alpha".to_string()],
        "one folder per vault, named as the vault folder on disk"
    );

    env.clock.set(T0 + MINUTE);
    env.run_due_checks().await;
    env.clock.set(T0 + DAY - 1);
    env.run_due_checks().await;
    for v in vaults {
        assert_eq!(env.hooks.count(v), 1, "{v}: not due again before 24 h");
        assert_eq!(
            env.recorded(v).last_attempt_at,
            T0,
            "{v}: no attempt before 24 h"
        );
    }

    // Both change, so each backup at +24 h writes a file, and a second
    // attempt in that call would record `unchanged`.
    for v in vaults {
        touch(&env.vault(v), "changed");
    }
    env.clock.set(T0 + DAY);
    env.run_due_checks().await;
    for v in vaults {
        assert_eq!(env.hooks.count(v), 2, "{v}: exactly one more backup");
        let s = env.recorded(v);
        assert_eq!(s.last_result, "created", "{v}: {s:?}");
        assert_eq!(s.last_attempt_at, T0 + DAY, "{v}");
        assert_eq!(s.last_success_at, Some(T0 + DAY), "{v}");
        assert_eq!(env.zips(v).len(), 2, "{v}: two files");
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_unchanged_vault_24h_later_is_checked_with_if_changed_and_writes_no_file() {
    let env = Env::start(&["notes"]).await;
    env.run_due_checks().await;
    let first = env.recorded("notes");
    assert_eq!(first.last_result, "created");

    env.clock.set(T0 + DAY);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(s.last_result, "unchanged", "{s:?}");
    assert_eq!(s.last_attempt_at, T0 + DAY);
    assert_eq!(s.last_success_at, Some(T0 + DAY));
    assert_eq!(
        s.last_file, first.last_file,
        "the last file stays the first"
    );
    assert_eq!(env.hooks.count("notes"), 1, "no second file was written");
    assert_eq!(env.zips("notes").len(), 1);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_clock_that_jumps_back_before_the_last_success_makes_the_vault_due() {
    let env = Env::start(&["notes"]).await;
    env.run_due_checks().await;
    assert_eq!(env.recorded("notes").last_attempt_at, T0);

    // NTP or a manual change puts the clock an hour before the last success.
    env.clock.set(T0 - HOUR);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(s.last_attempt_at, T0 - HOUR, "checked again: {s:?}");
    assert_eq!(s.last_success_at, Some(T0 - HOUR));

    env.clock.set(T0 - HOUR + MINUTE);
    env.run_due_checks().await;
    assert_eq!(
        env.recorded("notes").last_attempt_at,
        T0 - HOUR,
        "a minute after that success, not due"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_failed_check_runs_again_at_the_next_hourly_check() {
    let env = Env::start_with(
        Opts {
            dir_exists: false,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(s.last_result, "backup_destination_unavailable", "{s:?}");
    assert_eq!(s.last_attempt_at, T0);

    env.clock.set(T0 + HOUR);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(s.last_attempt_at, T0 + HOUR, "retried an hour later: {s:?}");
    assert_eq!(s.last_result, "backup_destination_unavailable");

    // Once the folder exists, the next check backs up into
    // `<dir>/<folder>`, which the server creates.
    fs::create_dir(&env.dir).unwrap();
    env.clock.set(T0 + 2 * HOUR);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(s.last_result, "created", "{s:?}");
    assert_eq!(s.last_success_at, Some(T0 + 2 * HOUR));
    assert_eq!(env.zips("notes").len(), 1);
}

// ---------------------------------------------------------------------------
// AC 3: a backup held by a POST
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_post_answers_202_in_progress_before_its_held_backup_finishes_and_a_second_post_is_409() {
    let env = Env::start(&["alpha", "bravo"]).await;
    let gate = env.hooks.hold("alpha");

    let r = env.post("alpha").await;
    assert_eq!(r.status, 202, "{}", r.body);
    let body = r.json();
    assert_d17_keys(&body);
    assert_eq!(body, never(30, true), "the GET body, in_progress true");

    env.wait_entered("alpha", 1).await;
    assert!(env.zips("alpha").is_empty(), "the held backup is not done");

    let r = env.get("alpha").await;
    assert_eq!(r.status, 200, "{}", r.body);
    assert_eq!(r.json()["in_progress"], json!(true));
    let r = env.get("bravo").await;
    assert_eq!(r.json()["in_progress"], json!(false), "only alpha is busy");

    let r = env.post("alpha").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backup_in_progress");

    // The backup never takes the vault's lock: the vault serves meanwhile.
    let bearer = env.bearer();
    let r = env
        .call("GET", "/vaults/alpha/api/v1/notes?limit=10", Some(&bearer))
        .await;
    assert_eq!(r.status, 200, "notes during the backup: {}", r.body);
    let r = env
        .call("GET", "/vaults/alpha/api/v1/info", Some(&bearer))
        .await;
    assert_eq!(r.status, 200, "info during the backup: {}", r.body);

    gate.open();
    let done = env.wait_idle("alpha").await;
    assert_eq!(done["last_result"], "created", "{done}");
    assert_eq!(env.zips("alpha").len(), 1);
    assert_eq!(env.hooks.count("alpha"), 1, "the 409 POST started nothing");

    // Finished, the vault takes a POST again.
    env.clock.set(T0 + SECOND);
    let r = env.post("alpha").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_idle("alpha").await;
    assert_eq!(env.hooks.count("alpha"), 2);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn due_checks_during_a_held_post_skip_that_vault_and_start_the_next_only_after_it_ends() {
    let env = Env::start(&["alpha", "bravo"]).await;
    let gate = env.hooks.hold("alpha");
    let violations = Arc::new(Mutex::new(Vec::<String>::new()));
    let (alpha_vault, alpha_dest) = (env.vault("alpha"), env.dest("alpha"));
    let seen = violations.clone();
    env.hooks.check(move |name, _| {
        if name == "bravo" && !backup_done(&alpha_vault, &alpha_dest) {
            seen.lock()
                .unwrap()
                .push("bravo's backup started before alpha's had finished".into());
        }
    });

    let r = env.post("alpha").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("alpha", 1).await;

    env.clock.set(T0 + MINUTE);
    let service = env.service.clone();
    let mut checks = tokio::spawn(async move { service.run_due_checks().await });
    let early = tokio::time::timeout(GRACE, &mut checks).await;
    assert!(
        early.is_err(),
        "run_due_checks finished while alpha's backup was held: bravo did not wait for the runner"
    );
    assert_eq!(
        env.hooks.count("bravo"),
        0,
        "bravo waits for the one runner"
    );

    gate.open();
    tokio::time::timeout(WAIT, checks)
        .await
        .expect("run_due_checks resolved once alpha's backup ended")
        .expect("run_due_checks did not panic");

    assert!(violations.lock().unwrap().is_empty(), "{violations:?}");
    assert_eq!(env.hooks.entries(), vec!["alpha", "bravo"]);
    let alpha = env.recorded("alpha");
    assert_eq!(
        (alpha.last_result.as_str(), alpha.last_attempt_at),
        ("created", T0),
        "only the POST's backup of alpha ran: {alpha:?}"
    );
    let bravo = env.recorded("bravo");
    assert_eq!(
        (bravo.last_result.as_str(), bravo.last_attempt_at),
        ("created", T0 + MINUTE),
        "{bravo:?}"
    );
    assert_eq!(env.wait_idle("alpha").await["in_progress"], json!(false));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_due_check_skips_a_vault_held_by_a_post_even_when_that_backup_fails_and_leaves_it_due() {
    let env = Env::start(&["alpha", "bravo"]).await;
    let gate = env.hooks.hold("alpha");
    env.hooks.fail_once("alpha");

    let r = env.post("alpha").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("alpha", 1).await;

    env.clock.set(T0 + MINUTE);
    let service = env.service.clone();
    let mut checks = tokio::spawn(async move { service.run_due_checks().await });
    let early = tokio::time::timeout(GRACE, &mut checks).await;
    assert!(early.is_err(), "bravo waits for the one runner");

    gate.open();
    tokio::time::timeout(WAIT, checks)
        .await
        .expect("run_due_checks resolved once alpha's backup ended")
        .expect("run_due_checks did not panic");

    // alpha's POST backup failed, so alpha is still due: a scheduler that
    // queued it behind the POST (rather than skipping it while claimed) would
    // have made a second attempt now.
    assert_eq!(
        env.hooks.entries(),
        vec!["alpha", "bravo"],
        "the check made no attempt on alpha"
    );
    let alpha = env.recorded("alpha");
    assert_eq!(alpha.last_attempt_at, T0, "the POST's attempt: {alpha:?}");
    assert_eq!(alpha.last_success_at, None, "{alpha:?}");
    assert_eq!(alpha.last_result, "backup_failed", "{alpha:?}");
    assert!(env.zips("alpha").is_empty());
    let bravo = env.recorded("bravo");
    assert_eq!(
        (bravo.last_result.as_str(), bravo.last_attempt_at),
        ("created", T0 + MINUTE),
        "{bravo:?}"
    );

    // Not in flight any more, the next check does retry alpha.
    env.clock.set(T0 + HOUR);
    env.run_due_checks().await;
    assert_eq!(env.hooks.count("alpha"), 2, "retried");
    assert_eq!(env.recorded("alpha").last_result, "created");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn due_checks_back_up_one_vault_at_a_time() {
    let env = Env::start(&["alpha", "bravo"]).await;
    let gate = env.hooks.hold_next();
    let violations = Arc::new(Mutex::new(Vec::<String>::new()));
    let (root, dir) = (env.root.clone(), env.dir.clone());
    let seen = violations.clone();
    env.hooks.check(move |name, before| {
        for earlier in before {
            if !backup_done(&root.join(earlier), &dir.join(earlier)) {
                seen.lock().unwrap().push(format!(
                    "{name}'s backup started before {earlier}'s had finished"
                ));
            }
        }
    });

    let service = env.service.clone();
    let mut checks = tokio::spawn(async move { service.run_due_checks().await });
    let hooks = env.hooks.clone();
    wait_until("the first backup reaches the write step", || {
        hooks.entries().len() == 1
    })
    .await;
    let early = tokio::time::timeout(GRACE, &mut checks).await;
    assert!(
        early.is_err(),
        "run_due_checks finished while its first backup was held"
    );
    assert_eq!(
        env.hooks.entries().len(),
        1,
        "the second vault waits while the first is held"
    );

    gate.open();
    tokio::time::timeout(WAIT, checks)
        .await
        .expect("run_due_checks resolved")
        .expect("no panic");
    assert!(violations.lock().unwrap().is_empty(), "{violations:?}");
    let mut entries = env.hooks.entries();
    entries.sort();
    assert_eq!(entries, vec!["alpha", "bravo"], "each vault once");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_in_flight_set_is_keyed_by_the_lowercased_name_and_backups_go_to_the_on_disk_folder_name(
) {
    let env = Env::start(&["Notes"]).await;
    let gate = env.hooks.hold("Notes");

    // The backup is requested in a case other than the folder's: it must
    // still go to `<dir>/Notes` and be recorded there.
    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("Notes", 1).await;
    for other in ["NOTES", "Notes", "nOTES"] {
        let r = env.post(other).await;
        assert_eq!(r.status, 409, "{other}: {}", r.body);
        assert_eq!(r.c1_code(), "backup_in_progress", "{other}");
        assert_eq!(
            env.get(other).await.json()["in_progress"],
            json!(true),
            "{other}"
        );
    }

    gate.open();
    let done = env.wait_idle("notes").await;
    assert_eq!(done["last_result"], "created", "{done}");
    assert_eq!(
        names_in(&env.dir),
        vec!["Notes".to_string()],
        "the vault's folder name as on disk, not the case of the request"
    );
    assert_eq!(env.zips("Notes").len(), 1);
    assert_eq!(
        env.recorded("Notes").last_result,
        "created",
        "recorded for the folder the backups go to"
    );
    assert_eq!(env.hooks.count("Notes"), 1);

    // A scheduled backup claims the same entry as a POST in any case.
    let gate = env.hooks.hold("Notes");
    touch(&env.vault("Notes"), "changed");
    env.clock.set(T0 + DAY);
    let service = env.service.clone();
    let checks = tokio::spawn(async move { service.run_due_checks().await });
    env.wait_entered("Notes", 2).await;
    let r = env.post("nOTES").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backup_in_progress");
    assert_eq!(env.get("notes").await.json()["in_progress"], json!(true));
    gate.open();
    tokio::time::timeout(WAIT, checks)
        .await
        .expect("run_due_checks resolved")
        .expect("no panic");
    assert_eq!(names_in(&env.dir), vec!["Notes".to_string()]);
    assert_eq!(env.zips("Notes").len(), 2);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_post_backup_that_panics_frees_its_vault_and_the_runner() {
    let env = Env::start(&["alpha", "bravo"]).await;
    env.hooks.panic_once("alpha");

    let r = env.post("alpha").await;
    assert_eq!(r.status, 202, "{}", r.body);
    let idle = env.wait_idle("alpha").await;
    assert_eq!(env.hooks.count("alpha"), 1, "the panicking backup ran");
    assert_eq!(idle["last_result"], Value::Null, "nothing recorded: {idle}");

    let r = env.post("alpha").await;
    assert_eq!(r.status, 202, "not 409 after the panic: {}", r.body);
    let done = env.wait_idle("alpha").await;
    assert_eq!(done["last_result"], "created", "{done}");

    env.clock.set(T0 + MINUTE);
    env.run_due_checks().await;
    assert_eq!(env.recorded("bravo").last_result, "created");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_scheduled_backup_that_panics_frees_its_vault_and_the_runner() {
    let env = Env::start(&["alpha", "bravo"]).await;
    env.hooks.panic_once("alpha");

    env.run_due_checks().await;
    assert_eq!(env.hooks.count("alpha"), 1, "the panicking backup ran");
    assert!(env.state("alpha").is_none(), "a panic records nothing");
    assert_eq!(
        env.recorded("bravo").last_result,
        "created",
        "the next vault still ran"
    );
    assert_eq!(env.wait_idle("alpha").await["in_progress"], json!(false));

    env.clock.set(T0 + MINUTE);
    env.run_due_checks().await;
    assert_eq!(
        env.recorded("alpha").last_result,
        "created",
        "alpha retried"
    );
    assert_eq!(env.hooks.count("bravo"), 1, "bravo is not due yet");
}

// ---------------------------------------------------------------------------
// Spec #197 R17 (#207 AC 11): the minute check (`spawn_backup_checks`), on a
// paused clock
// ---------------------------------------------------------------------------

/// Makes every backup of `vault` leave the vault changed and the fake clock a
/// day and an hour on, so the next due check finds it due *and* changed and
/// writes a file: the number of files is then the number of checks.
fn every_backup_leaves_the_vault_due_and_changed(env: &Env, vault: &str) {
    let (path, clock) = (env.vault(vault), env.clock.clone());
    let n = AtomicI64::new(1);
    env.hooks.check(move |_, _| {
        let k = n.fetch_add(1, Ordering::SeqCst);
        touch(&path, &format!("change {k}"));
        clock.set(T0 + k * (DAY + HOUR));
    });
}

/// Waits in real time: the runtime stays busy, so tokio's paused clock never
/// auto-advances while a backup thread runs.
async fn real_wait(what: &str, mut done: impl FnMut() -> bool) {
    let started = Instant::now();
    while !done() {
        assert!(started.elapsed() < WAIT, "{what}: not after {WAIT:?}");
        tokio::task::yield_now().await;
        std::thread::sleep(Duration::from_millis(5));
    }
}

/// Lets the runtime and backup threads run for [`GRACE`] of real time.
async fn real_grace() {
    let started = Instant::now();
    while started.elapsed() < GRACE {
        tokio::task::yield_now().await;
        std::thread::sleep(Duration::from_millis(5));
    }
}

fn secs(n: u64) -> Duration {
    Duration::from_secs(n)
}

#[tokio::test(start_paused = true)]
async fn the_minute_check_runs_at_start_up_then_once_a_minute_and_never_sooner() {
    let env = Env::start(&["alpha"]).await;
    every_backup_leaves_the_vault_due_and_changed(&env, "alpha");
    let checks = spawn_backup_checks(env.service.clone());

    real_wait("the start-up check backs alpha up", || {
        env.hooks.count("alpha") == 1
    })
    .await;
    real_grace().await;
    assert_eq!(
        env.hooks.count("alpha"),
        1,
        "alpha is due and changed again, yet no second check ran at once"
    );

    tokio::time::advance(secs(59)).await;
    real_grace().await;
    assert_eq!(env.hooks.count("alpha"), 1, "no check 59 seconds on");

    tokio::time::advance(secs(1)).await;
    real_wait("the check a minute after start-up", || {
        env.hooks.count("alpha") == 2
    })
    .await;
    real_grace().await;
    assert_eq!(env.hooks.count("alpha"), 2);

    tokio::time::advance(secs(59)).await;
    real_grace().await;
    assert_eq!(env.hooks.count("alpha"), 2, "no check 59 seconds later");
    tokio::time::advance(secs(1)).await;
    real_wait("the check two minutes on: the loop goes on", || {
        env.hooks.count("alpha") == 3
    })
    .await;
    real_wait("three files written", || env.zips("alpha").len() == 3).await;
    checks.abort();
}

#[tokio::test(start_paused = true)]
async fn a_check_that_overran_is_followed_by_one_catch_up_check_and_the_next_a_minute_after_it() {
    let env = Env::start(&["alpha"]).await;
    every_backup_leaves_the_vault_due_and_changed(&env, "alpha");
    let gate = env.hooks.hold("alpha");
    let checks = spawn_backup_checks(env.service.clone());
    real_wait("the start-up check is held", || {
        env.hooks.count("alpha") == 1
    })
    .await;

    // The check overruns by two and a half minutes of ticks.
    tokio::time::advance(secs(150)).await;
    gate.open();
    real_wait("one catch-up check", || env.hooks.count("alpha") == 2).await;
    real_grace().await;
    assert_eq!(
        env.hooks.count("alpha"),
        2,
        "missed ticks are not made up in a burst"
    );

    // The next check is a minute after the catch-up (3 m 30 s), not at the
    // next minute mark (3 m).
    tokio::time::advance(secs(30)).await;
    real_grace().await;
    assert_eq!(env.hooks.count("alpha"), 2, "3 m: the grid is not kept");
    tokio::time::advance(secs(29)).await;
    real_grace().await;
    assert_eq!(env.hooks.count("alpha"), 2, "3 m 29 s");
    tokio::time::advance(secs(1)).await;
    real_wait("the check a minute after the catch-up", || {
        env.hooks.count("alpha") == 3
    })
    .await;
    checks.abort();
}

// ---------------------------------------------------------------------------
// AC 4: a lock held outside the server
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_backup_lock_held_outside_the_server_records_nothing_and_the_next_check_backs_up() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let lock = core_backup::lock::try_lock(&vault).expect("take the vault's backup lock");

    env.run_due_checks().await;
    assert!(
        env.hooks.entries().is_empty(),
        "no backup reached the write step"
    );
    assert!(
        !vault.join(core_backup::STATE_FILE).exists(),
        "backup_in_progress is never recorded"
    );
    assert!(env.zips("notes").is_empty());
    let v = env.wait_idle("notes").await;
    assert_eq!(v["last_result"], Value::Null, "{v}");

    drop(lock);
    env.clock.set(T0 + HOUR);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(s.last_result, "created", "{s:?}");
    assert_eq!(s.last_attempt_at, T0 + HOUR);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_scheduled_vault_is_claimed_while_it_waits_for_the_runner_and_skipped_if_backed_up_meanwhile(
) {
    let env = Env::start(&["alpha", "bravo"]).await;
    let gate = env.hooks.hold("alpha");
    let r = env.post("alpha").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_entered("alpha", 1).await;

    // alpha holds the one runner: bravo is claimed and waits for it.
    env.clock.set(T0 + MINUTE);
    let service = env.service.clone();
    let checks = tokio::spawn(async move { service.run_due_checks().await });
    let started = Instant::now();
    loop {
        let v = env.get("bravo").await.json();
        if v["in_progress"] == json!(true) {
            break;
        }
        assert!(
            started.elapsed() < WAIT,
            "bravo was never claimed while it waited for the runner: {v}"
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let r = env.post("bravo").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backup_in_progress");

    // Something else backs bravo up and changes it while it waits: when the
    // runner frees up, the due check is re-made and finds it not due.
    let dest = env.dest("bravo");
    fs::create_dir(&dest).unwrap();
    let vault = env.vault("bravo");
    let outside_clock = SetClock::at(T0 + MINUTE);
    let plain = |file: File| -> io::Result<Box<dyn ArchiveSink>> { Ok(Box::new(file)) };
    core_backup::backup_with(
        &BackupRequest {
            vault: &vault,
            destination: &dest,
            keep: 30,
            if_changed: false,
            source: BackupSource::Local,
        },
        &core_backup::BackupSeams {
            clock: &outside_clock,
            probe: &memex_core::fs_guard::probe,
            wrap_archive: &plain,
        },
    )
    .expect("a backup of bravo while it waits");
    let outside = env.recorded("bravo");
    touch(&vault, "changed while waiting");

    gate.open();
    tokio::time::timeout(WAIT, checks)
        .await
        .expect("run_due_checks resolved")
        .expect("no panic");
    assert_eq!(env.hooks.count("bravo"), 0, "the scheduler wrote nothing");
    assert_eq!(env.zips("bravo").len(), 1, "only the outside backup");
    assert_eq!(env.recorded("bravo"), outside);
    assert_eq!(env.wait_idle("bravo").await["in_progress"], json!(false));
}

// ---------------------------------------------------------------------------
// AC 5: a missing --backup-dir
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_missing_backup_dir_records_destination_unavailable_for_each_vault_and_the_server_keeps_serving(
) {
    let env = Env::start_with(
        Opts {
            dir_exists: false,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "alpha");
            make_vault(root, "bravo");
        },
    )
    .await;

    env.run_due_checks().await;
    for v in ["alpha", "bravo"] {
        let s = env.recorded(v);
        assert_eq!(
            s.last_result, "backup_destination_unavailable",
            "{v}: {s:?}"
        );
        assert_eq!(s.last_attempt_at, T0, "{v}");
        assert_eq!(s.last_success_at, None, "{v}");
        assert!(
            s.last_error.as_deref().is_some_and(|m| !m.is_empty()),
            "{v}: {s:?}"
        );
        assert_eq!(s.last_file, None, "{v}");
    }
    assert!(
        !env.dir.exists(),
        "the server never creates --backup-dir itself"
    );

    let bearer = env.bearer();
    let r = env.call("GET", "/api/v1/info", Some(&bearer)).await;
    assert_eq!(r.status, 200, "{}", r.body);
    let r = env.get("alpha").await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_d17_keys(&v);
    assert_eq!(v["enabled"], json!(true));
    assert_eq!(v["in_progress"], json!(false));
    assert_eq!(v["last_result"], "backup_destination_unavailable", "{v}");
    assert_eq!(v["last_attempt_at"], json!(T0));
    assert!(
        v["last_error"].as_str().is_some_and(|m| !m.is_empty()),
        "{v}"
    );
    let r = env
        .call("GET", "/vaults/bravo/api/v1/notes?limit=10", Some(&bearer))
        .await;
    assert_eq!(r.status, 200, "{}", r.body);
}

// ---------------------------------------------------------------------------
// The debug log of a backup folder that could not be created
// ---------------------------------------------------------------------------

/// Every `could not create the vault's backup folder` event this process
/// logs: (level, the `path` field).
static FOLDER_LOG: Mutex<Vec<(tracing::Level, String)>> = Mutex::new(Vec::new());

/// Records the folder-creation log. Installed once as the process-wide
/// subscriber, because the backup runs on its own thread.
struct FolderLogLayer;

/// Reads one named field of an event.
struct FieldText {
    name: &'static str,
    text: String,
}

impl tracing::field::Visit for FieldText {
    fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
        if field.name() == self.name {
            self.text = format!("{value:?}");
        }
    }
}

/// Every event this process logs once [`install_folder_log`] ran: (level,
/// every field as ` name=value`).
static EVENT_LOG: Mutex<Vec<(tracing::Level, String)>> = Mutex::new(Vec::new());

/// Reads every field of an event into one line.
struct AllFields(String);

impl tracing::field::Visit for AllFields {
    fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
        self.0.push_str(&format!(" {}={value:?}", field.name()));
    }
}

/// The events at `WARN` or `ERROR` whose fields contain `text`.
fn warnings_naming(text: &str) -> Vec<String> {
    EVENT_LOG
        .lock()
        .unwrap()
        .iter()
        .filter(|(level, line)| {
            (*level == tracing::Level::WARN || *level == tracing::Level::ERROR)
                && line.contains(text)
        })
        .map(|(_, line)| line.clone())
        .collect()
}

impl<S: tracing::Subscriber> tracing_subscriber::Layer<S> for FolderLogLayer {
    fn on_event(&self, event: &tracing::Event<'_>, _: tracing_subscriber::layer::Context<'_, S>) {
        let mut all = AllFields(String::new());
        event.record(&mut all);
        EVENT_LOG
            .lock()
            .unwrap()
            .push((*event.metadata().level(), all.0));
        let mut message = FieldText {
            name: "message",
            text: String::new(),
        };
        event.record(&mut message);
        if !message
            .text
            .contains("could not create the vault's backup folder")
        {
            return;
        }
        let mut path = FieldText {
            name: "path",
            text: String::new(),
        };
        event.record(&mut path);
        FOLDER_LOG
            .lock()
            .unwrap()
            .push((*event.metadata().level(), path.text));
    }
}

fn install_folder_log() {
    use tracing_subscriber::layer::SubscriberExt;
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        let subscriber = tracing_subscriber::registry().with(FolderLogLayer);
        tracing::subscriber::set_global_default(subscriber)
            .expect("no other subscriber in this test binary");
    });
}

/// The folder-creation log events for paths under `dir`.
fn folder_log_under(dir: &Path) -> Vec<(tracing::Level, String)> {
    let dir = dir.display().to_string();
    FOLDER_LOG
        .lock()
        .unwrap()
        .iter()
        .filter(|(_, path)| path.contains(&dir))
        .cloned()
        .collect()
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_backup_folder_that_cannot_be_created_is_logged_at_debug_with_its_path() {
    install_folder_log();
    let env = Env::start_with(
        Opts {
            dir_exists: false,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "alpha");
        },
    )
    .await;

    env.run_due_checks().await;
    assert_eq!(
        env.recorded("alpha").last_result,
        "backup_destination_unavailable"
    );
    let logged = folder_log_under(&env.dir);
    assert_eq!(logged.len(), 1, "one create_dir failure logged: {logged:?}");
    assert_eq!(logged[0].0, tracing::Level::DEBUG);
    assert!(
        logged[0].1.contains("alpha"),
        "the log names the vault's folder: {logged:?}"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_backup_folder_that_already_exists_is_not_logged_as_a_failure() {
    install_folder_log();
    let env = Env::start(&["notes"]).await;

    env.run_due_checks().await;
    assert_eq!(env.recorded("notes").last_result, "created");
    assert!(env.dest("notes").is_dir());
    env.clock.set(T0 + DAY);
    env.run_due_checks().await;
    assert_eq!(
        env.recorded("notes").last_attempt_at,
        T0 + DAY,
        "the second check ran onto the existing folder"
    );
    let post = env.post("notes").await;
    assert_eq!(post.status, 202, "{}", post.body);
    env.wait_idle("notes").await;
    assert_eq!(
        env.hooks.count("notes"),
        2,
        "the first backup and the post wrote, the second check was unchanged"
    );
    let logged = folder_log_under(&env.dir);
    assert!(logged.is_empty(), "AlreadyExists is not logged: {logged:?}");
}

// ---------------------------------------------------------------------------
// AC 7: a never-requested V5 vault
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_scheduler_backs_up_a_never_requested_v5_vault_and_leaves_it_at_schema_version_5() {
    let env = Env::start_with(Opts::default(), |root| v5_vault(root, "old")).await;
    let vault = env.vault("old");
    let manifest_before = fs::read(vault.join("manifest.json")).unwrap();

    env.run_due_checks().await;
    let s = env.recorded("old");
    assert_eq!(s.last_result, "created", "{s:?}");
    assert_eq!(env.zips("old").len(), 1);

    let manifest_after = fs::read(vault.join("manifest.json")).unwrap();
    assert_eq!(
        manifest_after, manifest_before,
        "manifest.json is byte-identical"
    );
    let manifest: Value = serde_json::from_slice(&manifest_after).unwrap();
    assert_eq!(manifest["schema_version"], json!(5));
    let conn =
        Connection::open_with_flags(vault.join("memex.db"), OpenFlags::SQLITE_OPEN_READ_ONLY)
            .unwrap();
    let version: i64 = conn
        .query_row("SELECT MAX(version) FROM schema_version", [], |r| r.get(0))
        .unwrap();
    assert_eq!(version, 5, "memex.db was not migrated");
}

// ---------------------------------------------------------------------------
// AC 8: the wire contract
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn get_answers_exactly_the_d17_keys_from_the_state_recorded_for_its_own_backup_folder() {
    let env = Env::start_with(
        Opts {
            keep: 12,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    // A `memex backup` into another folder is in the vault's state, but is
    // not the server's.
    let elsewhere = env.tmp.path().join("cli backups");
    fs::create_dir(&elsewhere).unwrap();
    let vault = env.vault("notes");
    core_backup::backup(&BackupRequest {
        vault: &vault,
        destination: &elsewhere,
        keep: 3,
        if_changed: false,
        source: BackupSource::Local,
    })
    .expect("a local backup");

    let r = env.get("notes").await;
    assert_eq!(r.status, 200, "{}", r.body);
    assert_d17_keys(&r.json());
    assert_eq!(r.json(), never(12, false));

    env.run_due_checks().await;
    let r = env.get("notes").await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_d17_keys(&v);
    let zips = env.zips("notes");
    assert_eq!(zips.len(), 1, "{zips:?}");
    let bytes = fs::metadata(env.dest("notes").join(&zips[0]))
        .unwrap()
        .len();
    assert_eq!(
        v,
        json!({
            "enabled": true,
            "keep": 12,
            "in_progress": false,
            "last_attempt_at": T0,
            "last_success_at": T0,
            "last_result": "created",
            "last_error": null,
            "last_file": zips[0],
            "last_file_created_at": T0,
            "last_bytes": bytes,
        })
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_post_always_writes_a_new_backup_and_the_server_keeps_backup_keep_of_them() {
    let env = Env::start_with(
        Opts {
            keep: 1,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;

    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "{}", r.body);
    let first = env.wait_idle("notes").await;
    assert_eq!(first["last_result"], "created", "{first}");
    assert_eq!(first["last_attempt_at"], json!(T0));
    let first_zips = env.zips("notes");
    assert_eq!(first_zips.len(), 1);

    // Nothing changed, and the POST still writes (as "Back up now").
    env.clock.set(T0 + SECOND);
    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "{}", r.body);
    let mut expected = first.clone();
    expected["in_progress"] = json!(true);
    assert_eq!(r.json(), expected, "the GET body with in_progress true");

    let second = env.wait_idle("notes").await;
    assert_eq!(second["last_result"], "created", "{second}");
    assert_eq!(second["last_attempt_at"], json!(T0 + SECOND));
    assert_eq!(env.hooks.count("notes"), 2, "two backups wrote");
    let zips = env.zips("notes");
    assert_eq!(zips.len(), 1, "keep 1: {zips:?}");
    assert_ne!(zips, first_zips, "the newer file is the one kept");
    assert_eq!(second["last_file"], json!(zips[0]));
}

#[test]
fn backup_fixture_rows_match_a_server_with_backup_dir() {
    let rt = runtime();
    let env = rt.block_on(Env::start_with(Opts::default(), |root| {
        materialize_seed(root);
    }));
    // The POST's backup is held so the rows see a stable state.
    let gate = env.hooks.hold(SEED_VAULT_NAME);
    let dir = api_v1_dir().join("backup");
    let result = run_rows(&dir, bless_requested(), |req| rt.block_on(exec(&env, req)));
    if let Err(e) = result {
        panic!("{e}");
    }

    // The dart_only 409 row, while that backup is still held.
    rt.block_on(env.wait_entered(SEED_VAULT_NAME, 1));
    let r = rt.block_on(env.post(SEED_VAULT_NAME));
    assert_eq!(r.status, 409, "{}", r.body);
    let expected: Value =
        serde_json::from_slice(&fs::read(dir.join("start_in_progress.json")).unwrap()).unwrap();
    assert_eq!(canonical_json(&r.json()), canonical_json(&expected));

    gate.open();
    let done = rt.block_on(env.wait_idle(SEED_VAULT_NAME));
    assert_eq!(done["last_result"], "created", "{done}");
    drop(env);
}

#[test]
fn backup_off_fixture_rows_match_a_server_without_backup_dir() {
    let rt = runtime();
    let env = rt.block_on(Env::start_with(
        Opts {
            backups: false,
            ..Opts::default()
        },
        |root| {
            materialize_seed(root);
        },
    ));
    let result = run_rows(&api_v1_dir().join("backup_off"), bless_requested(), |req| {
        rt.block_on(exec(&env, req))
    });
    assert!(env.hooks.entries().is_empty(), "no backup ran");
    drop(env);
    if let Err(e) = result {
        panic!("{e}");
    }
}

fn runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("runtime")
}

/// One fixture row against `env`, with the token unless the row sets
/// `Authorization` itself.
async fn exec(env: &Env, req: &FixtureRequest) -> FixtureResponse {
    let has = |name: &str| req.headers.keys().any(|k| k.eq_ignore_ascii_case(name));
    let mut head = format!(
        "{} {} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n",
        req.method, req.path
    );
    if !has("authorization") {
        head.push_str(&format!("Authorization: {}\r\n", env.bearer()));
    }
    for (k, v) in &req.headers {
        head.push_str(&format!("{k}: {v}\r\n"));
    }
    let body = req.body.clone().unwrap_or_default();
    if !has("content-length") {
        head.push_str(&format!("Content-Length: {}\r\n", body.len()));
    }
    let reply = raw_request(env.addr, &head, &body).await;
    FixtureResponse {
        status: reply.status,
        body: reply.body.into_bytes(),
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_backup_route_answers_c1_405_for_every_other_method() {
    let env = Env::start(&["notes"]).await;
    assert_wrong_method_is_c1_405_at(
        env.addr,
        &env.bearer(),
        &[("/vaults/notes/api/v1/backup", &["GET", "POST"])],
    )
    .await;
    assert!(env.hooks.entries().is_empty());
}

// ---------------------------------------------------------------------------
// AC 9: the access token
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn both_backup_routes_answer_401_without_the_access_token() {
    let env = Env::start(&["notes"]).await;
    let path = backup_path("notes");
    for method in ["GET", "POST"] {
        for auth in [
            None,
            Some("Bearer not-the-token"),
            Some("Basic bm90ZXM6eA=="),
        ] {
            let r = env.call(method, &path, auth).await;
            assert_eq!(r.status, 401, "{method} with {auth:?}: {}", r.body);
            assert_eq!(r.c1_code(), "unauthorized", "{method} with {auth:?}");
        }
    }
    assert!(
        env.hooks.entries().is_empty(),
        "an unauthenticated POST starts nothing"
    );
    assert!(!env.vault("notes").join(core_backup::STATE_FILE).exists());

    let r = env.get("notes").await;
    assert_eq!(r.status, 200, "with the token: {}", r.body);
    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "with the token: {}", r.body);
    env.wait_idle("notes").await;
}

// ===========================================================================
// WI #207 (Spec #197 R12-R18, R31, R56; rulings D2, D6, D8, D25): server
// destinations from `backup-settings.json`, the one FIFO runner, and the
// legacy routes. Settings are written with `settings::write_settings`, as
// R6's PUT will; histories are read back from `backup-state.json`; every
// expected next/retry instant is the core's (`schedule::evaluate`).
// ===========================================================================

fn every(hours: u8) -> Schedule {
    Schedule::EveryHours { hours }
}

fn daily(hour: u8, minute: u8) -> Schedule {
    Schedule::Daily {
        at: WallTime::new(hour, minute).expect("a wall time"),
    }
}

/// A saved server destination `id` on the location `location`.
fn on(
    id: &str,
    location: &Path,
    schedule: Schedule,
    only_when_changed: bool,
    keep: u16,
) -> StoredDestination {
    StoredDestination {
        id: id.to_string(),
        location_id: settings::location_id(location).expect("a location id"),
        location_path: location.to_path_buf(),
        schedule,
        only_when_changed,
        keep,
    }
}

/// Saves `destinations` as the vault's server destinations at `revision`.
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

/// The D17 status keys of a recorded history.
fn status_of(s: &state::DestinationState) -> DestinationStatus {
    DestinationStatus {
        last_attempt_at: Some(s.last_attempt_at),
        last_success_at: s.last_success_at,
        last_result: Some(s.last_result.clone()),
        last_error: s.last_error.clone(),
        last_file: s.last_file.clone(),
        last_file_created_at: s.last_file_created_at,
        last_bytes: s.last_bytes,
    }
}

/// The legacy `GET …/backup` body of a destination kept `keep` with
/// `status`.
fn d17(keep: u16, in_progress: bool, status: &DestinationStatus) -> Value {
    json!({
        "enabled": true,
        "keep": keep,
        "in_progress": in_progress,
        "last_attempt_at": status.last_attempt_at,
        "last_success_at": status.last_success_at,
        "last_result": status.last_result,
        "last_error": status.last_error,
        "last_file": status.last_file,
        "last_file_created_at": status.last_file_created_at,
        "last_bytes": status.last_bytes,
    })
}

/// The legacy `GET …/backup` body of a vault with no server destination.
fn disabled() -> Value {
    json!({
        "enabled": false,
        "keep": null,
        "in_progress": false,
        "last_attempt_at": null,
        "last_success_at": null,
        "last_result": null,
        "last_error": null,
        "last_file": null,
        "last_file_created_at": null,
        "last_bytes": null,
    })
}

/// The `.partial` files in `dir` (none when it's missing): a backup into
/// `dir` is between its start and its end.
fn partials(dir: &Path) -> Vec<String> {
    fs::read_dir(dir)
        .map(|entries| {
            entries
                .filter_map(|e| e.ok())
                .map(|e| e.file_name().to_string_lossy().into_owned())
                .filter(|n| n.ends_with(".partial"))
                .collect()
        })
        .unwrap_or_default()
}

/// A plain backup of `vault` into `dest` at `at`, outside the server (what a
/// v0.7.x server or an earlier run left); returns its recorded history.
fn backup_outside(vault: &Path, dest: &Path, at: i64, keep: u16) -> state::DestinationState {
    fs::create_dir_all(dest).unwrap();
    let clock = SetClock::at(at);
    let plain = |file: File| -> io::Result<Box<dyn ArchiveSink>> { Ok(Box::new(file)) };
    core_backup::backup_with(
        &BackupRequest {
            vault,
            destination: dest,
            keep,
            if_changed: false,
            source: BackupSource::Hosted,
        },
        &core_backup::BackupSeams {
            clock: &clock,
            probe: &memex_core::fs_guard::probe,
            wrap_archive: &plain,
        },
    )
    .expect("a backup outside the server");
    state::destination_state(vault, dest).expect("recorded")
}

impl Env {
    /// `<dirs[location]>/<folder>`.
    fn dest_in(&self, location: usize, folder: &str) -> PathBuf {
        self.dirs[location].join(folder)
    }

    async fn views(&self, folder: &str) -> DestinationViews {
        tokio::time::timeout(WAIT, self.service.destination_views(&self.vault(folder)))
            .await
            .expect("destination_views answered")
            .unwrap_or_else(|e| panic!("{folder}: settings are invalid: {e}"))
    }

    async fn view(&self, folder: &str, id: &str) -> DestinationView {
        let views = self.views(folder).await;
        views
            .destinations
            .iter()
            .find(|d| d.destination.id == id)
            .cloned()
            .unwrap_or_else(|| panic!("{folder}: no destination {id:?} in {views:?}"))
    }

    async fn enqueue(&self, folder: &str, id: &str) -> Result<(), EnqueueError> {
        tokio::time::timeout(
            WAIT,
            self.service.enqueue_destination(&self.vault(folder), id),
        )
        .await
        .expect("enqueue_destination answered without waiting for the backup")
    }

    /// Holds the one runner with a `POST …/backup` of the never-saved vault
    /// `folder`, held at its write step; returns the gate that lets it go.
    async fn hold_runner_with(&self, folder: &str) -> Arc<Gate> {
        let before = self.hooks.count(folder);
        let gate = self.hooks.hold(folder);
        let r = self.post(folder).await;
        assert_eq!(r.status, 202, "POST {folder}: {}", r.body);
        self.wait_entered(folder, before + 1).await;
        gate
    }

    /// `run_exclusive(folder, f)` on its own task.
    fn spawn_exclusive<T: Send + 'static>(
        &self,
        folder: &str,
        f: impl FnOnce() -> T + Send + 'static,
    ) -> JoinHandle<Option<T>> {
        let (service, vault) = (self.service.clone(), self.vault(folder));
        tokio::spawn(async move { service.run_exclusive(&vault, f).await })
    }

    /// Polls `GET …/backup` until `in_progress` is true.
    async fn wait_in_progress(&self, name: &str) {
        let started = Instant::now();
        loop {
            let v = self.get(name).await.json();
            if v["in_progress"] == json!(true) {
                return;
            }
            assert!(
                started.elapsed() < WAIT,
                "{name} never in progress after {WAIT:?}: {v}"
            );
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// Polls the views of `folder` until destination `id` is in progress.
    async fn wait_queued(&self, folder: &str, id: &str) {
        let started = Instant::now();
        loop {
            let views = self.views(folder).await;
            if views
                .destinations
                .iter()
                .any(|d| d.destination.id == id && d.in_progress)
            {
                return;
            }
            assert!(
                started.elapsed() < WAIT,
                "{folder}/{id} never queued after {WAIT:?}: {views:?}"
            );
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
}

// ---------------------------------------------------------------------------
// #207 AC 1: the locations, in order, and the default keep
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn locations_are_the_backup_dirs_in_the_order_given_with_their_ids_and_backup_keep_is_the_default_keep(
) {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk b", "disk a"],
            keep: 10,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let expected: Vec<Location> = env
        .dirs
        .iter()
        .map(|d| Location::new(d).expect("a location"))
        .collect();
    assert_eq!(
        env.service.locations(),
        expected.as_slice(),
        "every --backup-dir, in the order given"
    );
    for (location, dir) in env.service.locations().iter().zip(&env.dirs) {
        assert_eq!(location.path, *dir);
        assert_eq!(location.id, settings::location_id(dir).unwrap());
    }
    assert_ne!(expected[0].id, expected[1].id);
    assert_eq!(env.service.default_keep(), 10, "--backup-keep");

    // An unsaved vault backs up to the first location only (R14).
    env.run_due_checks().await;
    assert_eq!(zips_in(&env.dest_in(0, "notes")).len(), 1);
    assert!(
        !env.dest_in(1, "notes").exists(),
        "nothing in the second location"
    );

    let off = Env::start_with(
        Opts {
            backups: false,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    assert!(off.service.locations().is_empty());
    assert_eq!(
        off.service.default_keep(),
        core_backup::KEEP_DEFAULT,
        "without --backup-dir"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn time_zone_is_the_start_up_tz_name_and_the_clocks_offset_at_now() {
    let env = Env::start_with(
        Opts {
            zone: vec![(i64::MIN, -7 * 60), (T0 + DAY, -6 * 60)],
            time_zone_name: Some("America/Denver"),
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    assert_eq!(
        env.service.time_zone(T0),
        TimeZone {
            name: Some("America/Denver".to_string()),
            utc_offset_minutes: -420,
        }
    );
    assert_eq!(
        env.service.time_zone(T0 + DAY),
        TimeZone {
            name: Some("America/Denver".to_string()),
            utc_offset_minutes: -360,
        },
        "the clock's offset at the instant asked"
    );

    let unnamed = Env::start_with(
        Opts {
            zone: vec![(i64::MIN, 330)],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    assert_eq!(
        unnamed.service.time_zone(T0),
        TimeZone {
            name: None,
            utc_offset_minutes: 330,
        },
        "no TZ: no name, still the offset"
    );
}

// ---------------------------------------------------------------------------
// #207 AC 2: a never-saved vault continues its v0.7.x history
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_never_saved_vault_continues_its_v07_state_entry_on_the_default_destination_every_24h_when_changed(
) {
    let env = Env::start_with(
        Opts {
            keep: 10,
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let vault = env.vault("notes");
    let dest = env.dest("notes");
    // What a v0.7.x server left: a hosted backup 23 h ago, recorded under
    // `<dir>/<folder>`.
    let v07 = backup_outside(&vault, &dest, T0 - 23 * HOUR, 10);
    assert_eq!(settings::read_settings(&vault), SettingsRead::NeverSaved);

    env.run_due_checks().await;
    assert_eq!(
        env.recorded("notes"),
        v07,
        "23 h on: not due, the v0.7.x entry untouched"
    );
    assert!(env.hooks.entries().is_empty());

    env.clock.set(T0 + HOUR);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(
        s.last_result, "unchanged",
        "24 h after the v0.7.x success, when changed, against its fingerprint: {s:?}"
    );
    assert_eq!(s.last_attempt_at, T0 + HOUR);
    assert_eq!(s.last_success_at, Some(T0 + HOUR));
    assert_eq!(s.last_file, v07.last_file);
    assert_eq!(s.last_fingerprint, v07.last_fingerprint);
    assert_eq!(env.zips("notes").len(), 1);
    assert_eq!(
        state::read_state(&vault).destinations.len(),
        1,
        "one entry, the v0.7.x key: the history continued, not restarted"
    );

    let views = env.views("notes").await;
    assert!(!views.saved, "{views:?}");
    assert_eq!(views.revision, 0);
    assert_eq!(views.destinations.len(), 1, "{views:?}");
    let d = &views.destinations[0];
    let location = Location::new(&env.dir).unwrap();
    assert_eq!(d.destination, settings::default_destination(&location, 10));
    assert_eq!(d.destination.id, "default");
    assert_eq!(d.destination.schedule, every(24));
    assert!(d.destination.only_when_changed);
    assert_eq!(d.destination.keep, 10, "--backup-keep");
    assert_eq!(d.path, dest);
    assert!(!d.location_missing);
    assert!(!d.in_progress);
    assert_eq!(d.status, status_of(&s));
    let e = schedule::evaluate(&every(24), Some(&s), &*env.clock);
    assert_eq!(e.next_run_at, Some(T0 + HOUR + DAY));
    assert_eq!((d.next_run_at, d.retry_at), (e.next_run_at, e.retry_at));
}

// ---------------------------------------------------------------------------
// #207 AC 3: a saved list, each destination on its own schedule
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn two_saved_destinations_on_two_locations_each_run_when_due_by_their_own_schedule_in_the_servers_zone(
) {
    // UTC-7: T0 (09:00Z) is 02:00 on the server's wall clock.
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            zone: vec![(i64::MIN, -7 * 60)],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let vault = env.vault("notes");
    let (a, b) = (env.dirs[0].clone(), env.dirs[1].clone());
    save(
        &vault,
        1,
        vec![
            on("six", &a, every(6), false, 30),
            on("night", &b, daily(3, 0), false, 30),
        ],
    );
    // 03:00 at UTC-7 is 10:00Z, through the clock's zone.
    assert_eq!(
        schedule::first_slot_after(&daily(3, 0), T0, &*env.clock),
        Some(T0 + HOUR)
    );
    let (da, db) = (a.join("notes"), b.join("notes"));
    let attempt = |d: &Path| state::destination_state(&vault, d).map(|s| s.last_attempt_at);

    env.run_due_checks().await;
    assert_eq!(attempt(&da), Some(T0), "a new destination runs at once");
    assert_eq!(attempt(&db), Some(T0), "a new destination runs at once");
    assert_eq!(env.hooks.count("notes"), 2);

    for (at, why) in [
        (T0 + MINUTE, "a minute on"),
        (T0 + HOUR - MINUTE, "02:59 server time"),
    ] {
        env.clock.set(at);
        env.run_due_checks().await;
        assert_eq!(env.hooks.count("notes"), 2, "{why}: neither is due");
    }

    env.clock.set(T0 + HOUR);
    env.run_due_checks().await;
    assert_eq!(attempt(&db), Some(T0 + HOUR), "03:00 server time: daily");
    assert_eq!(attempt(&da), Some(T0), "6 h are not up");
    assert_eq!(env.hooks.count("notes"), 3);

    env.clock.set(T0 + 6 * HOUR - MINUTE);
    env.run_due_checks().await;
    assert_eq!(env.hooks.count("notes"), 3, "5 h 59 m: neither is due");

    env.clock.set(T0 + 6 * HOUR);
    env.run_due_checks().await;
    assert_eq!(attempt(&da), Some(T0 + 6 * HOUR), "every 6 h");
    assert_eq!(attempt(&db), Some(T0 + HOUR), "the daily one waits a day");
    assert_eq!(env.hooks.count("notes"), 4);

    for d in [&da, &db] {
        let s = state::destination_state(&vault, d).unwrap();
        assert_eq!(s.last_result, "created", "{}: {s:?}", d.display());
        assert_eq!(zips_in(d).len(), 2, "{}", d.display());
    }
    assert_eq!(
        state::read_state(&vault).destinations.len(),
        2,
        "both recorded in the vault's backup-state.json"
    );
}

// ---------------------------------------------------------------------------
// #207 AC 4: a saved empty list, and an invalid file (fail closed)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_saved_empty_list_runs_nothing_and_has_no_destinations() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    save(&vault, 1, vec![]);

    env.run_due_checks().await;
    env.clock.set(T0 + 2 * DAY);
    env.run_due_checks().await;
    assert!(env.hooks.entries().is_empty(), "no backup ran");
    assert!(!vault.join(core_backup::STATE_FILE).exists());
    assert!(!env.dest("notes").exists(), "no backup folder created");

    let views = env.views("notes").await;
    assert!(views.saved, "{views:?}");
    assert_eq!(views.revision, 1);
    assert!(views.destinations.is_empty(), "{views:?}");
    assert_eq!(
        env.service.enqueue_server_destinations(&vault).await,
        Err(EnqueueError::NotConfigured)
    );
    assert_eq!(
        env.enqueue("notes", settings::DEFAULT_ID).await,
        Err(EnqueueError::NotFound),
        "once saved, the default no longer applies"
    );
    assert!(env.hooks.entries().is_empty());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_invalid_settings_file_runs_nothing_fails_closed_and_logs_the_file() {
    install_folder_log();
    let env = Env::start(&["notes", "bravo"]).await;
    let vault = env.vault("notes");
    let file = vault.join(settings::SETTINGS_FILE);
    let bytes = b"{\"format\": 1, \"revision\": ".to_vec();
    fs::write(&file, &bytes).unwrap();
    assert!(matches!(
        settings::read_settings(&vault),
        SettingsRead::Invalid(_)
    ));
    let shown = file.display().to_string();

    env.run_due_checks().await;
    assert_eq!(
        env.hooks.count("notes"),
        0,
        "nothing falls back to the default"
    );
    assert!(env.state("notes").is_none());
    assert_eq!(env.hooks.count("bravo"), 1, "other vaults still run");
    let warned = warnings_naming(&shown);
    assert!(
        !warned.is_empty(),
        "a warning names {shown}; logged: {:?}",
        EVENT_LOG.lock().unwrap().len()
    );

    let views = env.service.destination_views(&vault).await;
    assert!(
        matches!(&views, Err(message) if message.contains(&shown)),
        "{views:?}"
    );
    let queued = env.enqueue("notes", settings::DEFAULT_ID).await;
    assert!(
        matches!(&queued, Err(EnqueueError::InvalidSettings(m)) if m.contains(&shown)),
        "{queued:?}"
    );
    let all = env.service.enqueue_server_destinations(&vault).await;
    assert!(
        matches!(&all, Err(EnqueueError::InvalidSettings(_))),
        "{all:?}"
    );
    env.clock.set(T0 + 2 * DAY);
    env.run_due_checks().await;
    assert_eq!(env.hooks.count("notes"), 0);
    assert_eq!(fs::read(&file).unwrap(), bytes, "the file is left as it is");
}

// ---------------------------------------------------------------------------
// #207 AC 5: a saved destination whose location is gone (R16, D25)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_saved_destination_whose_location_is_gone_never_runs_and_reports_backup_location_missing_with_its_stored_path(
) {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    // A folder that still exists, but the server was not started with it.
    let gone = env.tmp.path().join("old disk");
    let gone_dest = gone.join("notes");
    let before = backup_outside(&vault, &gone_dest, T0 - 2 * DAY, 30);
    let never = env.tmp.path().join("never there");
    save(
        &vault,
        1,
        vec![
            on("old", &gone, every(1), false, 30),
            on("here", &env.dir, every(24), true, 30),
            on("unseen", &never, every(1), false, 30),
        ],
    );

    env.run_due_checks().await;
    env.clock.set(T0 + DAY);
    env.run_due_checks().await;
    assert_eq!(
        state::destination_state(&vault, &gone_dest),
        Some(before.clone()),
        "never ran: its history is unchanged, with no new attempt"
    );
    assert_eq!(zips_in(&gone_dest).len(), 1, "only the earlier file");
    assert!(!never.exists(), "nothing created for a missing location");
    assert_eq!(
        env.recorded("notes").last_attempt_at,
        T0 + DAY,
        "the destination on a location still given runs"
    );

    let old = env.view("notes", "old").await;
    assert!(old.location_missing);
    assert!(!old.in_progress);
    assert_eq!(old.path, gone_dest);
    assert_eq!(old.destination.location_path, gone);
    assert_eq!(
        old.status.last_result.as_deref(),
        Some("backup_location_missing")
    );
    let message = old.status.last_error.clone().unwrap_or_default();
    assert!(
        message.contains(&gone.display().to_string()),
        "names the stored path: {message}"
    );
    assert_eq!(old.status.last_attempt_at, Some(before.last_attempt_at));
    assert_eq!(old.status.last_success_at, before.last_success_at);
    assert_eq!(old.status.last_file, before.last_file);
    assert_eq!(old.status.last_file_created_at, before.last_file_created_at);
    assert_eq!(old.status.last_bytes, before.last_bytes);
    assert_eq!((old.next_run_at, old.retry_at), (None, None));

    let unseen = env.view("notes", "unseen").await;
    assert!(unseen.location_missing);
    assert_eq!(
        unseen.status,
        DestinationStatus {
            last_result: Some("backup_location_missing".to_string()),
            last_error: unseen.status.last_error.clone(),
            ..DestinationStatus::default()
        },
        "no history: only the overlay"
    );
    assert!(unseen
        .status
        .last_error
        .as_deref()
        .is_some_and(|m| m.contains(&never.display().to_string())));
    assert!(!env.view("notes", "here").await.location_missing);

    // The legacy GET describes the first destination: the missing one.
    let v = env.get("notes").await.json();
    assert_d17_keys(&v);
    assert_eq!(v["enabled"], json!(true));
    assert_eq!(v["last_result"], "backup_location_missing", "{v}");
    assert_eq!(v["last_attempt_at"], json!(before.last_attempt_at));
    assert_eq!(v["last_file"], json!(before.last_file));

    assert_eq!(
        env.enqueue("notes", "old").await,
        Err(EnqueueError::LocationMissing(gone.clone()))
    );
    let queued = env
        .service
        .enqueue_server_destinations(&vault)
        .await
        .expect("queued");
    assert_eq!(queued, vec!["here".to_string()], "missing ones are skipped");
    env.wait_idle("notes").await;
    assert_eq!(
        state::destination_state(&vault, &gone_dest),
        Some(before),
        "still never ran"
    );
}

// ---------------------------------------------------------------------------
// #207 AC 6: retry an hour after a failure, or at the next slot if sooner
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_failed_destination_retries_an_hour_after_its_last_attempt_and_not_before() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    save(
        &vault,
        1,
        vec![on("nightly", &env.dir, every(24), true, 30)],
    );
    env.hooks.fail_once("notes");

    env.run_due_checks().await;
    let failed = env.recorded("notes");
    assert_eq!(failed.last_result, "backup_failed", "{failed:?}");
    assert_eq!(failed.last_attempt_at, T0);
    for at in [T0 + MINUTE, T0 + HOUR - MINUTE, T0 + HOUR - 1] {
        env.clock.set(at);
        env.run_due_checks().await;
        assert_eq!(
            env.recorded("notes").last_attempt_at,
            T0,
            "{}: not before last attempt + 1 h",
            at - T0
        );
    }
    assert_eq!(env.hooks.count("notes"), 1);

    let e = schedule::evaluate(&every(24), Some(&failed), &*env.clock);
    assert_eq!(e.retry_at, Some(T0 + HOUR), "the core's retry");
    let view = env.view("notes", "nightly").await;
    assert_eq!(view.status, status_of(&failed));
    assert_eq!(
        (view.next_run_at, view.retry_at),
        (e.next_run_at, e.retry_at)
    );

    env.clock.set(T0 + HOUR);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(
        (s.last_result.as_str(), s.last_attempt_at),
        ("created", T0 + HOUR),
        "{s:?}"
    );
    assert_eq!(env.hooks.count("notes"), 2);
    assert_eq!(env.view("notes", "nightly").await.retry_at, None);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_failed_daily_destination_retries_at_its_next_slot_when_that_is_sooner_than_an_hour() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    // T0 is 09:00Z (the clock is UTC); the slot is 09:30.
    save(
        &vault,
        1,
        vec![on("half", &env.dir, daily(9, 30), false, 30)],
    );
    env.hooks.fail_once("notes");

    env.run_due_checks().await;
    let failed = env.recorded("notes");
    assert_eq!(failed.last_result, "backup_failed", "{failed:?}");
    let e = schedule::evaluate(&daily(9, 30), Some(&failed), &*env.clock);
    assert_eq!(
        e.retry_at,
        Some(T0 + 30 * MINUTE),
        "the core: the slot is sooner than +1 h"
    );

    env.clock.set(T0 + 29 * MINUTE);
    env.run_due_checks().await;
    assert_eq!(env.recorded("notes").last_attempt_at, T0, "09:29: not yet");
    assert_eq!(env.view("notes", "half").await.retry_at, e.retry_at);

    env.clock.set(T0 + 30 * MINUTE);
    env.run_due_checks().await;
    let s = env.recorded("notes");
    assert_eq!(
        (s.last_result.as_str(), s.last_attempt_at),
        ("created", T0 + 30 * MINUTE),
        "{s:?}"
    );
    let view = env.view("notes", "half").await;
    let e = schedule::evaluate(&daily(9, 30), Some(&s), &*env.clock);
    assert_eq!(e.next_run_at, Some(T0 + 30 * MINUTE + DAY));
    assert_eq!((view.next_run_at, view.retry_at), (e.next_run_at, None));
}

// ---------------------------------------------------------------------------
// #207 AC 7: call counts
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn enqueue_destination_twice_makes_one_backup_and_the_second_answers_already_queued() {
    let env = Env::start(&["notes", "bravo"]).await;
    let id = settings::DEFAULT_ID;
    assert_eq!(
        env.enqueue("notes", "no-such-id").await,
        Err(EnqueueError::NotFound)
    );

    // bravo holds the one runner, so notes waits, queued.
    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", id).await, Ok(()));
    assert_eq!(
        env.enqueue("notes", id).await,
        Err(EnqueueError::AlreadyQueued),
        "while queued"
    );
    let queued = env.view("notes", id).await;
    assert!(queued.in_progress, "{queued:?}");
    assert_eq!(
        (queued.next_run_at, queued.retry_at),
        (None, None),
        "no next run while in progress"
    );

    let notes = env.hooks.hold("notes");
    bravo.open();
    env.wait_entered("notes", 1).await;
    assert_eq!(
        env.enqueue("notes", id).await,
        Err(EnqueueError::AlreadyQueued),
        "while running"
    );
    notes.open();
    env.wait_idle("notes").await;
    assert_eq!(env.hooks.count("notes"), 1, "one backup");
    assert_eq!(env.zips("notes").len(), 1);
    assert_eq!(env.recorded("notes").last_result, "created");
    assert!(!env.view("notes", id).await.in_progress);

    // Ended, it queues again, and "back up now" writes though unchanged.
    env.clock.set(T0 + SECOND);
    assert_eq!(env.enqueue("notes", id).await, Ok(()));
    env.wait_idle("notes").await;
    assert_eq!(env.hooks.count("notes"), 2);
    assert_eq!(env.zips("notes").len(), 2);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_tick_while_a_destination_is_queued_does_not_queue_it_again() {
    let env = Env::start(&["notes", "bravo"]).await;
    // notes is due (two days since its last backup) but unchanged: only its
    // "back up now" writes a file, a scheduled run would not.
    backup_outside(&env.vault("notes"), &env.dest("notes"), T0 - 2 * DAY, 30);
    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", settings::DEFAULT_ID).await, Ok(()));

    // The tick finds notes due but queued, and bravo running: it queues
    // neither.
    let service = env.service.clone();
    let tick = tokio::spawn(async move { service.run_due_checks().await });
    let _ = tokio::time::timeout(GRACE, tick).await;

    // Once notes' queued backup has started, both vaults are changed and a
    // day on: a second job of either, had the tick queued one, would now be
    // due and write.
    let notes = env.hooks.hold("notes");
    bravo.open();
    env.wait_entered("notes", 1).await;
    touch(&env.vault("notes"), "changed");
    touch(&env.vault("bravo"), "changed");
    env.clock.set(T0 + 2 * DAY);
    notes.open();
    env.wait_idle("notes").await;
    env.wait_idle("bravo").await;
    tokio::time::sleep(GRACE).await;
    env.wait_idle("notes").await;
    env.wait_idle("bravo").await;
    assert_eq!(env.hooks.count("notes"), 1, "notes was not queued again");
    assert_eq!(env.hooks.count("bravo"), 1, "bravo was not queued again");
    assert_eq!(
        (
            env.recorded("notes").last_result.as_str(),
            env.recorded("notes").last_attempt_at
        ),
        ("created", T0),
        "the one backup was the queued \"back up now\""
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_legacy_post_with_two_server_destinations_makes_exactly_two_backups_one_after_another() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let vault = env.vault("notes");
    let (da, db) = (env.dest_in(0, "notes"), env.dest_in(1, "notes"));
    save(
        &vault,
        1,
        vec![
            on("one", &env.dirs[0], every(24), true, 7),
            on("two", &env.dirs[1], every(24), true, 30),
        ],
    );
    let violations = Arc::new(Mutex::new(Vec::<String>::new()));
    let (seen, dirs) = (violations.clone(), [da.clone(), db.clone()]);
    env.hooks.check(move |_, _| {
        let running: usize = dirs.iter().map(|d| partials(d).len()).sum();
        if running != 1 {
            seen.lock()
                .unwrap()
                .push(format!("{running} backups in progress at a write step"));
        }
    });
    let gate = env.hooks.hold("notes");

    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "{}", r.body);
    assert_d17_keys(&r.json());
    assert_eq!(
        r.json(),
        never(7, true),
        "the first destination's body, in_progress true"
    );
    env.wait_entered("notes", 1).await;
    assert_eq!(partials(&da).len(), 1, "the list's first runs first");
    assert!(partials(&db).is_empty());
    tokio::time::sleep(GRACE).await;
    assert_eq!(env.hooks.count("notes"), 1, "the second waits");

    gate.open();
    env.wait_idle("notes").await;
    tokio::time::sleep(GRACE).await;
    env.wait_idle("notes").await;
    assert_eq!(env.hooks.count("notes"), 2, "exactly two backups");
    for d in [&da, &db] {
        assert_eq!(zips_in(d).len(), 1, "{}", d.display());
        let s = state::destination_state(&vault, d).unwrap();
        assert_eq!(s.last_result, "created", "{}: {s:?}", d.display());
    }
    assert!(violations.lock().unwrap().is_empty(), "{violations:?}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_run_exclusive_caller_dropped_while_queued_never_runs_its_job() {
    let env = Env::start(&["notes", "bravo"]).await;
    let vault = env.vault("notes");
    let ran = Arc::new(AtomicI64::new(0));
    let bravo = env.hold_runner_with("bravo").await;

    let counter = ran.clone();
    let early = tokio::time::timeout(
        GRACE,
        env.service.run_exclusive(&vault, move || {
            counter.fetch_add(1, Ordering::SeqCst);
            7
        }),
    )
    .await;
    assert!(
        early.is_err(),
        "queued behind bravo's backup, not run: {early:?}"
    );
    // The timed-out future is dropped here, while queued.

    bravo.open();
    env.wait_idle("bravo").await;
    env.wait_idle("notes").await;
    tokio::time::sleep(GRACE).await;
    assert_eq!(
        ran.load(Ordering::SeqCst),
        0,
        "dropped while queued: 0 runs"
    );

    let counter = ran.clone();
    let out = tokio::time::timeout(
        WAIT,
        env.service.run_exclusive(&vault, move || {
            counter.fetch_add(1, Ordering::SeqCst);
            7
        }),
    )
    .await
    .expect("run_exclusive resolved");
    assert_eq!(out, Some(7), "a caller that waits gets f's result");
    assert_eq!(ran.load(Ordering::SeqCst), 1, "f ran once");

    // The dropped job left nothing counted against the vault.
    assert_eq!(env.get("notes").await.json()["in_progress"], json!(false));
    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_idle("notes").await;
}

// ---------------------------------------------------------------------------
// #207 AC 8: one runner; a job re-reads its settings when it starts
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn one_backup_runs_at_a_time_across_every_vault_and_destination() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "alpha");
            make_vault(root, "bravo");
        },
    )
    .await;
    for v in ["alpha", "bravo"] {
        save(
            &env.vault(v),
            1,
            vec![
                on("one", &env.dirs[0], every(24), false, 30),
                on("two", &env.dirs[1], every(24), false, 30),
            ],
        );
    }
    let all: Vec<PathBuf> = ["alpha", "bravo"]
        .iter()
        .flat_map(|v| [env.dest_in(0, v), env.dest_in(1, v)])
        .collect();
    let running = {
        let all = all.clone();
        move || -> usize { all.iter().map(|d| partials(d).len()).sum() }
    };
    let violations = Arc::new(Mutex::new(Vec::<String>::new()));
    let (seen, count) = (violations.clone(), running.clone());
    env.hooks.check(move |name, _| {
        let n = count();
        if n != 1 {
            seen.lock()
                .unwrap()
                .push(format!("{name}: {n} backups in progress"));
        }
    });
    let gate = env.hooks.hold_next();

    let service = env.service.clone();
    let tick = tokio::spawn(async move { service.run_due_checks().await });
    let hooks = env.hooks.clone();
    wait_until("the first backup reaches the write step", || {
        hooks.entries().len() == 1
    })
    .await;
    let (seen, count) = (violations.clone(), running.clone());
    let exclusive = env.spawn_exclusive("bravo", move || {
        let n = count();
        if n != 0 {
            seen.lock()
                .unwrap()
                .push(format!("run_exclusive ran with {n} backups in progress"));
        }
        "built"
    });
    tokio::time::sleep(GRACE).await;
    assert_eq!(env.hooks.entries().len(), 1, "every other job waits");
    assert!(!exclusive.is_finished(), "run_exclusive waits too");

    gate.open();
    tokio::time::timeout(WAIT, tick)
        .await
        .expect("run_due_checks resolved")
        .expect("no panic");
    let out = tokio::time::timeout(WAIT, exclusive)
        .await
        .expect("run_exclusive resolved")
        .expect("no panic");
    assert_eq!(out, Some("built"));
    let mut entries = env.hooks.entries();
    entries.sort();
    assert_eq!(
        entries,
        vec!["alpha", "alpha", "bravo", "bravo"],
        "each destination of each vault once"
    );
    for d in &all {
        assert_eq!(zips_in(d).len(), 1, "{}", d.display());
    }
    assert!(violations.lock().unwrap().is_empty(), "{violations:?}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn jobs_run_first_in_first_out_on_the_one_runner_whatever_queued_them() {
    let env = Env::start(&["notes", "alpha", "bravo"]).await;
    let id = settings::DEFAULT_ID;
    let notes = env.hold_runner_with("notes").await;
    // Queued in this order: bravo's "back up now", a run_exclusive job of
    // alpha, then alpha's scheduled backup from the tick.
    assert_eq!(env.enqueue("bravo", id).await, Ok(()));
    let hooks = env.hooks.clone();
    let exclusive = env.spawn_exclusive("alpha", move || {
        hooks.entries.lock().unwrap().push("exclusive".to_string());
    });
    env.wait_in_progress("alpha").await;
    let service = env.service.clone();
    let tick = tokio::spawn(async move { service.run_due_checks().await });
    env.wait_queued("alpha", id).await;

    notes.open();
    tokio::time::timeout(WAIT, tick)
        .await
        .expect("run_due_checks resolved")
        .expect("no panic");
    tokio::time::timeout(WAIT, exclusive)
        .await
        .expect("run_exclusive resolved")
        .expect("no panic");
    for v in ["notes", "alpha", "bravo"] {
        env.wait_idle(v).await;
    }
    assert_eq!(
        env.hooks.entries(),
        vec!["notes", "bravo", "exclusive", "alpha"],
        "first in, first out"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_queued_destination_removed_before_it_starts_is_skipped() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
            make_vault(root, "bravo");
        },
    )
    .await;
    let vault = env.vault("notes");
    let one = on("one", &env.dirs[0], every(24), false, 30);
    let two = on("two", &env.dirs[1], every(24), false, 30);
    save(&vault, 1, vec![one.clone(), two]);
    // bravo is never saved: its default is on the first location.
    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", "two").await, Ok(()));
    assert_eq!(env.enqueue("notes", "one").await, Ok(()));
    save(&vault, 2, vec![one]);

    bravo.open();
    env.wait_idle("bravo").await;
    env.wait_idle("notes").await;
    assert_eq!(env.hooks.count("notes"), 1, "only the kept destination ran");
    assert_eq!(zips_in(&env.dest_in(0, "notes")).len(), 1);
    let removed = env.dest_in(1, "notes");
    assert!(zips_in(&removed).is_empty(), "the removed one was skipped");
    assert_eq!(state::destination_state(&vault, &removed), None);
    let ids: Vec<String> = env
        .views("notes")
        .await
        .destinations
        .iter()
        .map(|d| d.destination.id.clone())
        .collect();
    assert_eq!(ids, vec!["one".to_string()]);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_queued_destination_whose_location_is_gone_or_whose_settings_turn_invalid_before_it_starts_is_skipped(
) {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
            make_vault(root, "other");
            make_vault(root, "bravo");
        },
    )
    .await;
    // notes: the destination is moved to a location the server was not
    // started with while it waits.
    let notes = env.vault("notes");
    save(
        &notes,
        1,
        vec![on("one", &env.dirs[1], every(24), false, 30)],
    );
    // other: the settings file is broken while it waits.
    let other = env.vault("other");
    save(
        &other,
        1,
        vec![on("one", &env.dirs[1], every(24), false, 30)],
    );

    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", "one").await, Ok(()));
    assert_eq!(env.enqueue("other", "one").await, Ok(()));
    let gone = env.tmp.path().join("old disk");
    save(&notes, 2, vec![on("one", &gone, every(24), false, 30)]);
    let file = other.join(settings::SETTINGS_FILE);
    let broken = b"{\"format\": 1, \"revision\": ".to_vec();
    fs::write(&file, &broken).unwrap();

    bravo.open();
    // A job queued after both ends after both (first in first out).
    let fence = tokio::time::timeout(WAIT, env.service.run_exclusive(&env.vault("bravo"), || ()))
        .await
        .expect("the fence ran");
    assert_eq!(fence, Some(()));
    assert_eq!(env.hooks.count("notes"), 0, "its location is gone: skipped");
    assert_eq!(env.hooks.count("other"), 0, "invalid settings: skipped");
    assert!(
        state::read_state(&notes).destinations.is_empty(),
        "no attempt recorded for any destination of notes"
    );
    assert!(
        state::read_state(&other).destinations.is_empty(),
        "none for other"
    );
    assert!(!gone.exists(), "nothing created for a missing location");
    assert!(zips_in(&env.dest_in(1, "other")).is_empty());
    assert_eq!(
        fs::read(&file).unwrap(),
        broken,
        "the file is left as it is"
    );
    assert!(
        !env.service
            .destination_views(&notes)
            .await
            .unwrap()
            .destinations[0]
            .in_progress,
        "the skipped job gave its claim back"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_queued_destination_edited_before_it_starts_runs_with_its_new_keep_and_only_when_changed()
{
    let env = Env::start(&["notes", "other", "bravo"]).await;
    // notes: "back up now" queued with keep 5, edited to keep 1.
    let notes = env.vault("notes");
    save(&notes, 1, vec![on("one", &env.dir, every(24), true, 5)]);
    backup_outside(&notes, &env.dest("notes"), T0 - 2 * HOUR, 5);
    backup_outside(&notes, &env.dest("notes"), T0 - HOUR, 5);
    assert_eq!(env.zips("notes").len(), 2);
    // other: an unchanged vault, due every hour, when changed.
    let other = env.vault("other");
    save(&other, 1, vec![on("hourly", &env.dir, every(1), true, 30)]);
    backup_outside(&other, &env.dest("other"), T0 - 2 * HOUR, 30);

    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", "one").await, Ok(()));
    let service = env.service.clone();
    let tick = tokio::spawn(async move { service.run_due_checks().await });
    env.wait_queued("other", "hourly").await;
    save(&notes, 2, vec![on("one", &env.dir, every(24), true, 1)]);
    save(&other, 2, vec![on("hourly", &env.dir, every(1), false, 30)]);

    bravo.open();
    tokio::time::timeout(WAIT, tick)
        .await
        .expect("run_due_checks resolved")
        .expect("no panic");
    env.wait_idle("notes").await;
    env.wait_idle("other").await;
    assert_eq!(env.hooks.count("notes"), 1);
    assert_eq!(env.zips("notes").len(), 1, "the new keep, 1");
    assert_eq!(env.recorded("notes").last_attempt_at, T0);
    let s = env.recorded("other");
    assert_eq!(
        s.last_result, "created",
        "only_when_changed turned off while queued: writes though unchanged: {s:?}"
    );
    assert_eq!(env.zips("other").len(), 2);
}

// ---------------------------------------------------------------------------
// #207 AC 9: legacy GET …/backup (R56)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_get_answers_exactly_the_d17_keys_of_the_first_server_destination() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
        },
    )
    .await;
    let vault = env.vault("notes");
    // The list's first destination is on the second location.
    let first = backup_outside(&vault, &env.dest_in(1, "notes"), T0 - 2 * HOUR, 7);
    let second = backup_outside(&vault, &env.dest_in(0, "notes"), T0 - HOUR, 3);
    assert_ne!(first, second);
    save(
        &vault,
        1,
        vec![
            on("first", &env.dirs[1], Schedule::Off, true, 7),
            on("second", &env.dirs[0], Schedule::Off, true, 3),
        ],
    );

    let r = env.get("notes").await;
    assert_eq!(r.status, 200, "{}", r.body);
    let v = r.json();
    assert_d17_keys(&v);
    assert_eq!(v, d17(7, false, &status_of(&first)));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_get_is_disabled_with_nulls_when_the_vault_has_no_server_destinations() {
    let env = Env::start(&["notes", "bravo"]).await;
    save(&env.vault("notes"), 1, vec![]);
    let r = env.get("notes").await;
    assert_eq!(r.status, 200, "{}", r.body);
    assert_d17_keys(&r.json());
    assert_eq!(r.json(), disabled());
    assert_eq!(
        env.get("bravo").await.json(),
        never(30, false),
        "a never-saved vault still has its default"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_get_is_in_progress_while_any_job_of_the_vault_is_queued_or_running() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
            make_vault(root, "bravo");
        },
    )
    .await;
    save(
        &env.vault("notes"),
        1,
        vec![
            on("first", &env.dirs[0], Schedule::Off, true, 30),
            on("second", &env.dirs[1], Schedule::Off, true, 30),
        ],
    );
    let in_progress = |v: Value| v["in_progress"].clone();

    // Queued, not running, and not the first destination.
    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", "second").await, Ok(()));
    assert_eq!(
        env.get("notes").await.json(),
        never(30, true),
        "the first destination's keys, in_progress for any job"
    );
    // Running.
    let notes = env.hooks.hold("notes");
    bravo.open();
    env.wait_entered("notes", 1).await;
    assert_eq!(in_progress(env.get("notes").await.json()), json!(true));
    assert_eq!(in_progress(env.get("bravo").await.json()), json!(false));
    notes.open();
    env.wait_idle("notes").await;

    // A run_exclusive job of the vault, running.
    let release = Arc::new(Gate::default());
    let held = release.clone();
    let exclusive = env.spawn_exclusive("notes", move || held.wait());
    env.wait_in_progress("notes").await;
    assert_eq!(in_progress(env.get("bravo").await.json()), json!(false));
    release.open();
    let out = tokio::time::timeout(WAIT, exclusive)
        .await
        .expect("run_exclusive resolved")
        .expect("no panic");
    assert_eq!(out, Some(()));
    env.wait_idle("notes").await;

    // A run_exclusive job of the vault, queued behind another vault's backup.
    env.clock.set(T0 + SECOND);
    let bravo = env.hold_runner_with("bravo").await;
    let exclusive = env.spawn_exclusive("notes", || ());
    env.wait_in_progress("notes").await;
    bravo.open();
    tokio::time::timeout(WAIT, exclusive)
        .await
        .expect("run_exclusive resolved")
        .expect("no panic");
    assert_eq!(
        in_progress(env.wait_idle("notes").await),
        json!(false),
        "no job of notes left"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_destination_view_is_in_progress_only_for_its_own_vault_and_destination() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
            make_vault(root, "bravo");
            make_vault(root, "charlie");
        },
    )
    .await;
    let vault = env.vault("notes");
    let (a, b) = (env.dirs[0].clone(), env.dirs[1].clone());
    save(
        &vault,
        1,
        vec![
            on("first", &a, every(6), false, 30),
            on("second", &b, every(6), false, 30),
        ],
    );
    // Both backed up an hour ago: each is waiting for its next slot.
    let before = [
        backup_outside(&vault, &a.join("notes"), T0 - HOUR, 30),
        backup_outside(&vault, &b.join("notes"), T0 - HOUR, 30),
    ];
    let expected = schedule::evaluate(&every(6), Some(&before[0]), &*env.clock);
    assert_eq!(expected.next_run_at, Some(T0 + 5 * HOUR));

    // bravo's default destination runs, and notes' second is queued behind
    // it. charlie, never saved, has a default destination of the same id.
    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", "second").await, Ok(()));

    let first = env.view("notes", "first").await;
    assert!(
        !first.in_progress,
        "a sibling's job is not this destination's: {first:?}"
    );
    assert_eq!(
        (first.next_run_at, first.retry_at),
        (expected.next_run_at, expected.retry_at),
        "so its next run is still the core's"
    );
    let second = env.view("notes", "second").await;
    assert!(second.in_progress, "{second:?}");
    assert_eq!((second.next_run_at, second.retry_at), (None, None));
    let running = env.view("bravo", settings::DEFAULT_ID).await;
    assert!(running.in_progress, "{running:?}");
    let other = env.view("charlie", settings::DEFAULT_ID).await;
    assert!(
        !other.in_progress,
        "bravo's default is not charlie's, whatever their ids: {other:?}"
    );

    bravo.open();
    env.wait_idle("bravo").await;
    env.wait_idle("notes").await;
    for (folder, id) in [("notes", "first"), ("notes", "second")] {
        assert!(!env.view(folder, id).await.in_progress, "{folder}/{id}");
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn enqueue_server_destinations_queues_only_the_destinations_not_already_queued_or_running() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
            make_vault(root, "bravo");
        },
    )
    .await;
    let vault = env.vault("notes");
    save(
        &vault,
        1,
        vec![
            on("first", &env.dirs[0], Schedule::Off, false, 30),
            on("second", &env.dirs[1], Schedule::Off, false, 30),
        ],
    );
    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", "first").await, Ok(()));

    assert_eq!(
        env.service.enqueue_server_destinations(&vault).await,
        Ok(vec!["second".to_string()]),
        "first is queued already: only second is queued now"
    );
    assert_eq!(
        env.service.enqueue_server_destinations(&vault).await,
        Ok(vec![]),
        "both are queued: nothing more, and it is not an error"
    );

    bravo.open();
    env.wait_idle("notes").await;
    assert_eq!(env.hooks.count("notes"), 2, "one backup of each");
    assert_eq!(zips_in(&env.dest_in(0, "notes")).len(), 1);
    assert_eq!(zips_in(&env.dest_in(1, "notes")).len(), 1);
}

// ---------------------------------------------------------------------------
// #207 AC 10: legacy POST …/backup (R56)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_post_is_409_backups_not_configured_when_the_vault_has_no_server_destinations() {
    let env = Env::start(&["notes"]).await;
    save(&env.vault("notes"), 1, vec![]);
    let r = env.post("notes").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backups_not_configured");
    assert_eq!(
        r.json()["error"]["message"],
        "this vault has no server backup destinations",
        "a server that has --backup-dir must not be told to start it with one"
    );
    env.run_due_checks().await;
    assert!(env.hooks.entries().is_empty(), "nothing ran");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_post_is_409_backup_in_progress_while_any_job_of_the_vault_is_queued_or_running() {
    let env = Env::start_with(
        Opts {
            dirs: vec!["disk a", "disk b"],
            ..Opts::default()
        },
        |root| {
            make_vault(root, "notes");
            make_vault(root, "bravo");
        },
    )
    .await;
    let vault = env.vault("notes");
    save(
        &vault,
        1,
        vec![
            on("one", &env.dirs[0], Schedule::Off, true, 30),
            on("two", &env.dirs[1], Schedule::Off, true, 30),
        ],
    );

    // One destination, not the first, queued.
    let bravo = env.hold_runner_with("bravo").await;
    assert_eq!(env.enqueue("notes", "two").await, Ok(()));
    let r = env.post("notes").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backup_in_progress");
    bravo.open();
    env.wait_idle("notes").await;
    assert_eq!(env.hooks.count("notes"), 1, "the 409 queued nothing");

    // A run_exclusive job of the vault, running.
    let release = Arc::new(Gate::default());
    let held = release.clone();
    let exclusive = env.spawn_exclusive("notes", move || held.wait());
    env.wait_in_progress("notes").await;
    let r = env.post("notes").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backup_in_progress");
    release.open();
    tokio::time::timeout(WAIT, exclusive)
        .await
        .expect("run_exclusive resolved")
        .expect("no panic");
    env.wait_idle("notes").await;

    // Idle, the POST queues both.
    env.clock.set(T0 + SECOND);
    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "{}", r.body);
    env.wait_idle("notes").await;
    assert_eq!(env.hooks.count("notes"), 3);
    assert_eq!(zips_in(&env.dest_in(0, "notes")).len(), 1);
    assert_eq!(zips_in(&env.dest_in(1, "notes")).len(), 2);
}

// ---------------------------------------------------------------------------
// #207 AC 4, 9, 10 (D31): the legacy routes on an invalid settings file, and
// a POST when every location is missing
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_get_answers_an_internal_failure_body_and_post_is_500_internal_naming_the_file_when_the_settings_file_is_invalid(
) {
    let env = Env::start(&["notes", "bravo"]).await;
    let vault = env.vault("notes");
    let file = vault.join(settings::SETTINGS_FILE);
    let bytes = b"{\"format\": 1, \"revision\": ".to_vec();
    fs::write(&file, &bytes).unwrap();
    assert!(matches!(
        settings::read_settings(&vault),
        SettingsRead::Invalid(_)
    ));
    let shown = file.display().to_string();

    // D31a: a v0.7.x app reads a 200 it renders as a failure (a 500 would
    // leave its sheet on "checking backups"), never "backups off" and never
    // the default destination's history. in_progress stays false while
    // another vault's backup runs.
    let bravo = env.hold_runner_with("bravo").await;
    let got = env.get("notes").await;
    assert_eq!(got.status, 200, "GET: {}", got.body);
    let body = got.json();
    assert_d17_keys(&body);
    let message = body["last_error"]
        .as_str()
        .unwrap_or_else(|| panic!("last_error names the file: {}", got.body))
        .to_string();
    assert!(message.contains(&shown), "GET names {shown}: {}", got.body);
    assert_eq!(
        body,
        json!({
            "enabled": true,
            "keep": null,
            "in_progress": false,
            "last_attempt_at": null,
            "last_success_at": null,
            "last_result": "internal",
            "last_error": message,
            "last_file": null,
            "last_file_created_at": null,
            "last_bytes": null,
        }),
        "the D17 keys of an internal failure"
    );

    let posted = env.post("notes").await;
    assert_eq!(posted.status, 500, "POST: {}", posted.body);
    assert_eq!(posted.c1_code(), "internal");
    assert_eq!(
        posted.json()["error"]["message"],
        json!(message),
        "POST names the file with the message the GET shows"
    );

    assert_eq!(env.hooks.count("notes"), 0, "the POST queued nothing");
    assert!(env.state("notes").is_none(), "and recorded nothing");
    assert!(zips_in(&env.dest("notes")).is_empty());
    assert_eq!(fs::read(&file).unwrap(), bytes, "the file is left as it is");
    bravo.open();
    env.wait_idle("bravo").await;
    let bravo_body = env.get("bravo").await.json();
    assert_eq!(bravo_body["enabled"], json!(true));
    assert_eq!(
        bravo_body["last_result"], "created",
        "another vault is unaffected: {bravo_body}"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_post_is_409_backup_location_missing_naming_the_first_stored_path_when_every_location_is_missing(
) {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let first_gone = env.tmp.path().join("old disk");
    let second_gone = env.tmp.path().join("other old disk");
    let first_dest = first_gone.join("notes");
    let before = backup_outside(&vault, &first_dest, T0 - 2 * DAY, 30);
    save(
        &vault,
        1,
        vec![
            on("old", &first_gone, every(1), false, 30),
            on("other", &second_gone, every(1), false, 30),
        ],
    );

    let r = env.post("notes").await;
    assert_eq!(r.status, 409, "{}", r.body);
    assert_eq!(r.c1_code(), "backup_location_missing");
    let message = r.json()["error"]["message"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    assert!(
        message.contains(&first_gone.display().to_string()),
        "names the first destination's stored path: {message}"
    );
    assert!(
        !message.contains(&second_gone.display().to_string()),
        "and only that one: {message}"
    );
    assert!(env.hooks.entries().is_empty(), "queued nothing");
    assert_eq!(
        state::destination_state(&vault, &first_dest),
        Some(before),
        "no new attempt is recorded"
    );
    assert!(
        !second_gone.exists(),
        "nothing created for a missing location"
    );
    let v = env.get("notes").await.json();
    assert_eq!(v["in_progress"], json!(false), "nothing is in progress");
    assert_eq!(v["last_result"], "backup_location_missing", "{v}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn legacy_post_with_some_locations_missing_answers_202_and_runs_only_the_present_ones() {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    let gone = env.tmp.path().join("old disk");
    let gone_dest = gone.join("notes");
    let before = backup_outside(&vault, &gone_dest, T0 - 2 * DAY, 30);
    save(
        &vault,
        1,
        vec![
            on("old", &gone, every(24), false, 12),
            on("here", &env.dir, every(24), false, 30),
        ],
    );

    let gate = env.hooks.hold("notes");
    let r = env.post("notes").await;
    assert_eq!(r.status, 202, "{}", r.body);
    let v = r.json();
    assert_d17_keys(&v);
    assert_eq!(v["enabled"], json!(true));
    assert_eq!(v["keep"], json!(12), "the first destination's keys");
    assert_eq!(v["in_progress"], json!(true), "the present one is queued");
    env.wait_entered("notes", 1).await;
    gate.open();
    env.wait_idle("notes").await;

    assert_eq!(env.hooks.count("notes"), 1, "only the present one ran");
    assert_eq!(zips_in(&env.dest("notes")).len(), 1);
    assert_eq!(
        state::destination_state(&vault, &gone_dest),
        Some(before),
        "the missing one never ran"
    );
    assert_eq!(zips_in(&gone_dest).len(), 1, "only its earlier file");
}

// ---------------------------------------------------------------------------
// The V5 schema, as shipped (copied from memex-core's backup_run.rs, which
// copied it from migration_v6.rs)
// ---------------------------------------------------------------------------

/// `<root>/<name>`: a vault on schema V5 (database and manifest), as a
/// person who installed the V6 `memex` but has not opened it yet has.
fn v5_vault(root: &Path, name: &str) {
    let vault = root.join(name);
    fs::create_dir_all(vault.join("objects")).unwrap();
    let conn = Connection::open(vault.join("memex.db")).unwrap();
    conn.pragma_update(None, "journal_mode", "WAL").unwrap();
    conn.execute_batch(V5_DDL).unwrap();
    conn.execute(
        "INSERT INTO notes (id, title, content_md, frontmatter, version, created_at, updated_at)
         VALUES ('01J9V5000000000000000000N1', 'A V5 note', 'body', '{}', 1, 1, 1)",
        [],
    )
    .unwrap();
    drop(conn);
    let manifest = json!({
        "vault_id": "01JCB7Q4M8V2X5N9R3T6W0Y5V5",
        "schema_version": 5,
        "created_at": 1_700_000_000_000_i64,
    });
    fs::write(
        vault.join("manifest.json"),
        serde_json::to_vec_pretty(&manifest).unwrap(),
    )
    .unwrap();
    fs::write(vault.join("objects").join("a.txt"), "object").unwrap();
}

/// The shipped V5 schema (v1..v5), FTS included, pinned at version 5.
const V5_DDL: &str = "CREATE TABLE schema_version (version INTEGER PRIMARY KEY);

     CREATE TABLE notes (
         id           TEXT PRIMARY KEY,
         title        TEXT NOT NULL,
         content_md   TEXT NOT NULL,
         frontmatter  TEXT NOT NULL DEFAULT '{}',
         version      INTEGER NOT NULL DEFAULT 1,
         created_at   INTEGER NOT NULL,
         updated_at   INTEGER NOT NULL,
         crdt_state   BLOB,
         has_open_questions      INTEGER NOT NULL DEFAULT 0,
         frontmatter_parse_error INTEGER NOT NULL DEFAULT 0
     );
     CREATE INDEX idx_notes_updated_at ON notes(updated_at DESC);
     CREATE UNIQUE INDEX idx_notes_title_unique ON notes(title);

     CREATE TABLE chunks (
         id                  TEXT PRIMARY KEY,
         note_id             TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         ord                 INTEGER NOT NULL,
         content             TEXT NOT NULL,
         token_count         INTEGER NOT NULL,
         embed_model_version TEXT,
         start_byte          INTEGER,
         end_byte            INTEGER
     );
     CREATE INDEX idx_chunks_note ON chunks(note_id, ord);

     CREATE VIRTUAL TABLE chunk_fts USING fts5(
         content,
         chunk_id UNINDEXED,
         note_id UNINDEXED,
         tokenize = 'porter unicode61'
     );

     CREATE TABLE tags (
         note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         tag     TEXT NOT NULL,
         PRIMARY KEY (note_id, tag)
     );
     CREATE INDEX idx_tags_tag ON tags(tag);

     CREATE TABLE pending_index (
         note_id     TEXT PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
         enqueued_at INTEGER NOT NULL
     );

     CREATE TABLE notes_dedup_log (
         note_id      TEXT PRIMARY KEY,
         old_title    TEXT NOT NULL,
         new_title    TEXT NOT NULL,
         migrated_at  INTEGER NOT NULL
     );

     CREATE TABLE links (
         id            TEXT PRIMARY KEY,
         from_note_id  TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         to_note_id    TEXT NULL REFERENCES notes(id) ON DELETE SET NULL,
         link_text     TEXT NOT NULL,
         link_kind     TEXT NOT NULL
                       CHECK (link_kind GLOB '[a-z][a-z0-9-]*' AND length(link_kind) <= 64),
         label         TEXT NULL,
         position      INTEGER NOT NULL,
         source        TEXT NOT NULL
                       CHECK (source IN ('inline_body','inline_section','frontmatter','auto_added')),
         UNIQUE (from_note_id, position)
     );
     CREATE INDEX idx_links_from ON links(from_note_id);
     CREATE INDEX idx_links_to   ON links(to_note_id);
     CREATE INDEX idx_links_kind ON links(link_kind, to_note_id);

     CREATE TABLE canvases (
         id          TEXT PRIMARY KEY,
         title       TEXT NOT NULL,
         created_at  INTEGER NOT NULL,
         updated_at  INTEGER NOT NULL,
         version     INTEGER NOT NULL DEFAULT 1
     );
     CREATE UNIQUE INDEX idx_canvases_title_unique ON canvases(title);
     CREATE INDEX idx_canvases_updated_at ON canvases(updated_at DESC);

     CREATE TABLE canvas_nodes (
         canvas_id   TEXT NOT NULL REFERENCES canvases(id) ON DELETE CASCADE,
         note_id     TEXT NOT NULL REFERENCES notes(id)    ON DELETE CASCADE,
         x           REAL NOT NULL,
         y           REAL NOT NULL,
         z_order     INTEGER NOT NULL DEFAULT 0,
         placed_at   INTEGER NOT NULL,
         PRIMARY KEY (canvas_id, note_id)
     );
     CREATE INDEX idx_canvas_nodes_note ON canvas_nodes(note_id);

     CREATE TABLE blocks (
         note_id          TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         block_id         TEXT NOT NULL,
         ord              INTEGER NOT NULL,
         start_byte       INTEGER NOT NULL,
         end_byte         INTEGER NOT NULL,
         text             TEXT NOT NULL,
         content_hash     TEXT NOT NULL,
         source           TEXT NOT NULL
                          CHECK (source IN ('person','agent','quick-entry')),
         created_version  INTEGER NOT NULL,
         created_at       INTEGER NOT NULL,
         PRIMARY KEY (note_id, block_id)
     );
     CREATE INDEX idx_blocks_note_ord ON blocks(note_id, ord);

     CREATE TABLE day_reviews (
         note_id                   TEXT PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
         content_version           INTEGER NOT NULL DEFAULT 0,
         reviewed_content_version  INTEGER NULL,
         reviewed_at               INTEGER NULL
     );

     CREATE TABLE day_review_blocks (
         note_id       TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         block_id      TEXT NOT NULL,
         content_hash  TEXT NOT NULL,
         text          TEXT NOT NULL,
         PRIMARY KEY (note_id, block_id)
     );

     CREATE TABLE footer_chips (
         daily_note_id  TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         topic_note_id  TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         origin         TEXT NOT NULL CHECK (origin IN ('excerpt','person')),
         created_at     INTEGER NOT NULL,
         PRIMARY KEY (daily_note_id, topic_note_id)
     );
     CREATE INDEX idx_footer_chips_topic ON footer_chips(topic_note_id);

     CREATE TABLE agent_changes (
         id            TEXT PRIMARY KEY,
         note_id       TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         day           TEXT NOT NULL,
         created_at    INTEGER NOT NULL,
         bullets_json  TEXT NOT NULL
     );
     CREATE INDEX idx_agent_changes_note ON agent_changes(note_id, created_at DESC);

     CREATE TABLE smart_folders (
         id          TEXT PRIMARY KEY,
         name        TEXT NOT NULL,
         parent_id   TEXT NULL REFERENCES smart_folders(id),
         pinned      INTEGER NOT NULL DEFAULT 0,
         created_at  INTEGER NOT NULL,
         updated_at  INTEGER NOT NULL
     );
     CREATE UNIQUE INDEX idx_smart_folders_sibling_name
         ON smart_folders(COALESCE(parent_id, ''), name COLLATE NOCASE);

     CREATE TABLE smart_folder_members (
         smart_folder_id  TEXT NOT NULL REFERENCES smart_folders(id) ON DELETE CASCADE,
         note_id          TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
         pinned           INTEGER NOT NULL DEFAULT 0,
         PRIMARY KEY (smart_folder_id, note_id)
     );
     CREATE INDEX idx_smart_folder_members_note ON smart_folder_members(note_id);

     CREATE TABLE vault_settings (
         key    TEXT PRIMARY KEY,
         value  TEXT NOT NULL
     );

     CREATE UNIQUE INDEX idx_notes_daily_title ON notes(title)
         WHERE CASE WHEN json_valid(frontmatter) THEN json_extract(frontmatter, '$.role') END = 'daily';

     INSERT INTO vault_settings(key, value) VALUES ('smart_folder_max_depth', '2');
     INSERT INTO schema_version(version) VALUES (1);
     INSERT INTO schema_version(version) VALUES (2);
     INSERT INTO schema_version(version) VALUES (3);
     INSERT INTO schema_version(version) VALUES (4);
     INSERT INTO schema_version(version) VALUES (5);";
