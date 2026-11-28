//! WI #219 (R7; Spec #197 R18, R22, R55, R56; TD8; ruling D10):
//! `GET /vaults/{name}/api/v1/backup/download[?if_changed_from=<fp>]`, in
//! process.
//!
//! Every test runs `memex_mcp::server::app()` in this process over a temp
//! vault root, with a fake clock ([`SetClock`]) and the archive hook
//! ([`Hooks`]), which the download's build goes through as every backup
//! does (ruling D34). The spool folder is `<root>/.memex/tmp/`.
//!
//! "Being sent" is made real with a vault holding [`BIG`] incompressible
//! bytes and a client ([`Raw`]) whose socket has a small receive buffer and
//! which reads the body only when the test says so: the server cannot
//! finish sending until it does. Waits are for a hook event, a legacy GET or
//! a polled condition, up to [`WAIT`]; a FIFO sentinel job
//! ([`BackupService::run_exclusive`]) shows that a queued job has had its
//! turn. The one bounded sleep ([`GRACE`]) can only make a test take the
//! other of two orders it accepts, never fail a correct server.
//!
//! This file never forks a child process (see `server_backup.rs`); the
//! built-binary end-to-end tests are in `cli_backup_remote_e2e.rs`.

#[path = "support/server.rs"]
mod server;

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::future::Future;
use std::io;
use std::net::SocketAddr;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use memex_core::backup::settings::{self, BackupSettings};
use memex_core::backup::{self as core_backup, names, state, ArchiveSink, RestoreRequest};
use memex_core::{Clock, FixedOffset};
use memex_mcp::server::backup::{BackupConfig, BackupService};
use memex_mcp::server::backup_download::{
    clean_spool, CREATED_AT_HEADER, FINGERPRINT_HEADER, IF_CHANGED_FROM_QUERY, VAULT_ID_HEADER,
};
use memex_mcp::server::{app, ServerConfig};
use serde_json::Value;
use tempfile::TempDir;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpSocket, TcpStream};
use tokio::task::JoinHandle;

use server::{client, make_vault, Reply, TEST_TOKEN, WAIT};

/// 2026-11-09T09:00:00Z, the fake clock's start.
const T0: i64 = 1_794_214_800_000;
const HOUR: i64 = 60 * 60 * 1_000;

/// The agent token of servers that have one (R4 refuses it here).
const AGENT_TOKEN: &str = "wi219-agent-token-5b0e7c2d91f4a368";

/// Incompressible bytes in a "big" vault: far more than the socket buffers
/// between the server and a [`Raw`] client, so its download cannot finish
/// until the client reads.
const BIG: usize = 8 * 1024 * 1024;

/// The receive buffer of a [`Raw`] client's socket.
const RAW_RECV_BUFFER: u32 = 8 * 1024;

/// How long the server is given to notice a client that went away, where
/// nothing shows it has; see its one use.
const GRACE: Duration = Duration::from_millis(300);

// ---------------------------------------------------------------------------
// Clock and hooks
// ---------------------------------------------------------------------------

/// A clock the test sets, always in UTC.
struct SetClock {
    ms: AtomicI64,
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

    fn utc_offset_at(&self, _now_ms: i64) -> FixedOffset {
        FixedOffset::east_opt(0).expect("UTC")
    }
}

/// A one-way gate a held build waits on.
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

/// The archive hook's state: which builds reached the write step (one entry
/// per vault folder name each time), the mode of each archive file it was
/// handed, and which builds to hold, fail or panic.
#[derive(Default)]
struct Hooks {
    entries: Mutex<Vec<String>>,
    /// `(folder, permission bits)` of each archive file handed to the hook.
    modes: Mutex<Vec<(String, u32)>>,
    holds: Mutex<HashMap<String, Arc<Gate>>>,
    panics: Mutex<HashSet<String>>,
    fails: Mutex<HashSet<String>>,
}

impl Hooks {
    /// Every build of `folder` waits at the write step until the gate opens.
    fn hold(&self, folder: &str) -> Arc<Gate> {
        let gate = Arc::new(Gate::default());
        self.holds
            .lock()
            .unwrap()
            .insert(folder.to_string(), gate.clone());
        gate
    }

    /// The next build of `folder` panics at the write step.
    fn panic_once(&self, folder: &str) {
        self.panics.lock().unwrap().insert(folder.to_string());
    }

    /// The next build of `folder` fails (`backup_failed`) at the write step.
    fn fail_once(&self, folder: &str) {
        self.fails.lock().unwrap().insert(folder.to_string());
    }

    fn count(&self, folder: &str) -> usize {
        self.entries
            .lock()
            .unwrap()
            .iter()
            .filter(|e| *e == folder)
            .count()
    }

    fn modes(&self, folder: &str) -> Vec<u32> {
        self.modes
            .lock()
            .unwrap()
            .iter()
            .filter(|(f, _)| f == folder)
            .map(|(_, m)| *m)
            .collect()
    }

    fn release_all(&self) {
        for gate in self.holds.lock().unwrap().values() {
            gate.open();
        }
    }

    /// The hook itself, on the build's own thread.
    fn enter(&self, vault: &Path, file: File) -> io::Result<Box<dyn ArchiveSink>> {
        let name = vault
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let mode = file.metadata()?.permissions().mode() & 0o7777;
        self.modes.lock().unwrap().push((name.clone(), mode));
        self.entries.lock().unwrap().push(name.clone());
        if self.panics.lock().unwrap().remove(&name) {
            panic!("test hook: the build of {name} panics");
        }
        let held = self.holds.lock().unwrap().get(&name).cloned();
        if let Some(gate) = held {
            gate.wait();
        }
        if self.fails.lock().unwrap().remove(&name) {
            return Err(io::Error::other(format!(
                "test hook: the build of {name} fails"
            )));
        }
        Ok(Box::new(file))
    }
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

struct Opts {
    /// `--backup-dir <tmp>/backup dir` (keep 30); else none.
    backups: bool,
    agent_token: Option<&'static str>,
}

impl Default for Opts {
    fn default() -> Self {
        Opts {
            backups: true,
            agent_token: None,
        }
    }
}

/// The vault server from `app()` on `127.0.0.1:0`.
struct Env {
    _tmp: TempDir,
    /// `<tmp>/vault root`.
    root: PathBuf,
    /// `<tmp>/backup dir`, the `--backup-dir` (when `Opts::backups`).
    dir: PathBuf,
    clock: Arc<SetClock>,
    hooks: Arc<Hooks>,
    service: Arc<BackupService>,
    addr: SocketAddr,
    task: JoinHandle<()>,
}

impl Env {
    /// Backups on, over the empty vaults `names`.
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
        let dir = tmp.path().join("backup dir");
        fs::create_dir(&root).unwrap();
        fs::create_dir(&dir).unwrap();
        prepare(&root);

        let clock = Arc::new(SetClock {
            ms: AtomicI64::new(T0),
        });
        let hooks = Arc::new(Hooks::default());
        let hook_state = hooks.clone();
        let mut config = ServerConfig::new(root.clone(), TEST_TOKEN)
            .with_clock(clock.clone())
            .with_backup_archive_hook(move |vault: &Path, file: File| {
                hook_state.enter(vault, file)
            });
        if opts.backups {
            config = config.with_backups(BackupConfig {
                dirs: vec![dir.clone()],
                keep: 30,
            });
        }
        if let Some(agent) = opts.agent_token {
            config = config.with_agent_token(agent);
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
            _tmp: tmp,
            root,
            dir,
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

    fn url(&self, path: &str) -> String {
        format!("http://{}{}", self.addr, path)
    }

    /// `<root>/.memex/tmp/`, the spool folder (D10).
    fn spool_dir(&self) -> PathBuf {
        spool_dir_of(&self.root)
    }

    /// Every file in the spool folder, with its permission bits.
    fn spool(&self) -> Vec<(String, u32)> {
        spool_files(&self.root)
    }

    /// `GET …/backup/download[?if_changed_from=<fp>]` of `name` with
    /// `token`, through reqwest.
    async fn download(&self, name: &str, if_changed_from: Option<&str>, token: &str) -> Download {
        let mut url = reqwest::Url::parse(&self.url(&download_path(name))).unwrap();
        if let Some(fp) = if_changed_from {
            url.query_pairs_mut().append_pair(IF_CHANGED_FROM_QUERY, fp);
        }
        let resp = client()
            .get(url)
            .header("authorization", format!("Bearer {token}"))
            .send()
            .await
            .expect("send the download request");
        Download::read(resp).await
    }

    /// `in_progress` of the legacy `GET …/backup` of `name` (R56).
    async fn in_progress(&self, name: &str) -> bool {
        let resp = client()
            .get(self.url(&format!("/vaults/{name}/api/v1/backup")))
            .header("authorization", format!("Bearer {TEST_TOKEN}"))
            .send()
            .await
            .expect("send the legacy GET");
        let reply = Reply::read(resp).await;
        assert_eq!(reply.status, 200, "legacy GET: {}", reply.body);
        reply.json()["in_progress"]
            .as_bool()
            .unwrap_or_else(|| panic!("legacy GET has a bool in_progress: {}", reply.body))
    }

    /// Waits until the hook saw `n` builds of `folder`.
    async fn wait_entered(&self, folder: &str, n: usize) {
        let hooks = self.hooks.clone();
        wait_until(&format!("{n} build(s) of {folder} at the hook"), || {
            hooks.count(folder) >= n
        })
        .await;
    }

    /// Waits until the download sent on `sock` is being built (its build
    /// reached the hook); panics when the server answered first.
    async fn wait_building(&self, sock: &TcpStream, folder: &str) {
        let started = Instant::now();
        while self.hooks.count(folder) < 1 {
            assert!(
                !answered(sock).await,
                "the download of {folder} answered before its build reached the hook"
            );
            assert!(
                started.elapsed() < WAIT,
                "timed out waiting for the build of {folder} at the hook"
            );
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// Waits until the spool folder holds no file.
    async fn wait_spool_empty(&self, what: &str) {
        let root = self.root.clone();
        wait_until(what, || spool_files(&root).is_empty()).await;
    }

    /// A job queued on the one runner after every job queued so far: once
    /// it has run, every one of those has had its turn (FIFO, R18).
    async fn sentinel(&self, folder: &str) {
        let ran =
            tokio::time::timeout(WAIT, self.service.run_exclusive(&self.vault(folder), || ()))
                .await
                .expect("the sentinel job ran within WAIT");
        assert_eq!(ran, Some(()), "the sentinel job completed");
    }
}

impl Drop for Env {
    fn drop(&mut self) {
        self.hooks.release_all();
        self.task.abort();
    }
}

/// A download read to the end with reqwest.
struct Download {
    status: u16,
    headers: reqwest::header::HeaderMap,
    body: Vec<u8>,
}

impl Download {
    async fn read(resp: reqwest::Response) -> Download {
        let status = resp.status().as_u16();
        let headers = resp.headers().clone();
        let body = resp.bytes().await.expect("read the body").to_vec();
        Download {
            status,
            headers,
            body,
        }
    }

    fn header(&self, name: &str) -> Option<&str> {
        self.headers.get(name).and_then(|v| v.to_str().ok())
    }

    fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }

    /// The C1 code of an error answer.
    fn c1_code(&self) -> String {
        let v: Value = serde_json::from_slice(&self.body).unwrap_or_else(|e| {
            panic!(
                "status {} body is not JSON ({e}): {}",
                self.status,
                self.text()
            )
        });
        assert!(v["error"]["message"].is_string(), "C1 body: {v}");
        v["error"]["code"]
            .as_str()
            .unwrap_or_else(|| panic!("status {} body is not C1: {v}", self.status))
            .to_string()
    }
}

fn download_path(name: &str) -> String {
    format!("/vaults/{name}/api/v1/backup/download")
}

fn spool_dir_of(root: &Path) -> PathBuf {
    root.join(".memex").join("tmp")
}

/// Every file in `<root>/.memex/tmp/` with its permission bits; empty when
/// the folder is missing.
fn spool_files(root: &Path) -> Vec<(String, u32)> {
    let Ok(entries) = fs::read_dir(spool_dir_of(root)) else {
        return Vec::new();
    };
    let mut out: Vec<(String, u32)> = entries
        .filter_map(|e| e.ok())
        .filter_map(|e| {
            let meta = fs::symlink_metadata(e.path()).ok()?;
            Some((
                e.file_name().to_string_lossy().into_owned(),
                meta.permissions().mode() & 0o7777,
            ))
        })
        .collect();
    out.sort();
    out
}

async fn wait_until(what: &str, mut done: impl FnMut() -> bool) {
    let started = Instant::now();
    while !done() {
        assert!(started.elapsed() < WAIT, "timed out waiting for {what}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

async fn wait_until_async<F, Fut>(what: &str, mut done: F)
where
    F: FnMut() -> Fut,
    Fut: Future<Output = bool>,
{
    let started = Instant::now();
    while !done().await {
        assert!(started.elapsed() < WAIT, "timed out waiting for {what}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// `vault_id` from the vault's `manifest.json`.
fn vault_id(vault: &Path) -> String {
    let m: Value = serde_json::from_slice(&fs::read(vault.join("manifest.json")).unwrap()).unwrap();
    m["vault_id"].as_str().unwrap().to_string()
}

/// `<vault>/backup-state.json`, or `None` when it doesn't exist.
fn state_bytes(vault: &Path) -> Option<Vec<u8>> {
    fs::read(vault.join(core_backup::STATE_FILE)).ok()
}

/// Adds [`BIG`] incompressible bytes to the vault's `objects/` (a
/// deterministic xorshift stream, so no two runs differ).
fn add_big_object(vault: &Path) {
    let dir = vault.join("objects").join("zz");
    fs::create_dir_all(&dir).unwrap();
    let mut x: u64 = 0x9e37_79b9_7f4a_7c15;
    let mut bytes = Vec::with_capacity(BIG);
    while bytes.len() < BIG {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        bytes.extend_from_slice(&x.to_le_bytes());
    }
    fs::write(dir.join("big-object"), bytes).unwrap();
}

/// Saves an empty server destination list for `vault`, so no scheduled
/// backup of it ever runs (R15).
fn no_server_destinations(vault: &Path) {
    settings::write_settings(
        vault,
        &BackupSettings {
            format: 1,
            revision: 1,
            destinations: Vec::new(),
        },
    )
    .expect("write backup-settings.json");
}

// ---------------------------------------------------------------------------
// A client that reads the body only when told to
// ---------------------------------------------------------------------------

/// A download over a bare socket with a small receive buffer, whose
/// response head has been read; the body is read only by [`Raw::read_some`]
/// and [`Raw::read_rest`].
struct Raw {
    sock: TcpStream,
    status: u16,
    /// Lower-cased names.
    headers: Vec<(String, String)>,
    /// Body bytes read so far.
    body_read: u64,
}

/// Connects with a small receive buffer and sends the download request for
/// `name` with `token`; the response is not read.
async fn raw_request(addr: SocketAddr, name: &str, token: &str) -> TcpStream {
    raw_request_at(addr, &download_path(name), token).await
}

/// Like [`raw_request`], for the request target `target` (a path and an
/// optional query).
async fn raw_request_at(addr: SocketAddr, target: &str, token: &str) -> TcpStream {
    let socket = TcpSocket::new_v4().expect("socket");
    socket
        .set_recv_buffer_size(RAW_RECV_BUFFER)
        .expect("set the receive buffer");
    let mut sock = socket.connect(addr).await.expect("connect");
    let request = format!(
        "GET {target} HTTP/1.1\r\nHost: {addr}\r\nAuthorization: Bearer {token}\r\nConnection: close\r\n\r\n"
    );
    sock.write_all(request.as_bytes()).await.expect("send");
    sock
}

/// Whether any response byte has arrived on `sock` (without consuming it).
async fn answered(sock: &TcpStream) -> bool {
    let mut one = [0u8; 1];
    matches!(
        tokio::time::timeout(Duration::from_millis(1), sock.peek(&mut one)).await,
        Ok(Ok(_))
    )
}

impl Raw {
    /// Reads the response head of `sock`, up to [`WAIT`].
    async fn head(mut sock: TcpStream) -> Raw {
        let mut buf = Vec::new();
        let mut chunk = [0u8; 1];
        let read = async {
            // One byte at a time, so no body byte is taken with the head.
            while !buf.ends_with(b"\r\n\r\n") {
                let n = sock.read(&mut chunk).await.expect("read the head");
                assert!(
                    n > 0,
                    "the connection closed in the head: {:?}",
                    String::from_utf8_lossy(&buf)
                );
                buf.push(chunk[0]);
            }
        };
        tokio::time::timeout(WAIT, read)
            .await
            .expect("the response head within WAIT");
        let text = String::from_utf8(buf).expect("an ASCII head");
        let mut lines = text.split("\r\n");
        let status = lines
            .next()
            .and_then(|l| l.split(' ').nth(1))
            .and_then(|s| s.parse().ok())
            .unwrap_or_else(|| panic!("a status line: {text:?}"));
        let headers = lines
            .filter(|l| !l.is_empty())
            .filter_map(|l| l.split_once(':'))
            .map(|(k, v)| (k.trim().to_ascii_lowercase(), v.trim().to_string()))
            .collect();
        Raw {
            sock,
            status,
            headers,
            body_read: 0,
        }
    }

    fn header(&self, name: &str) -> Option<&str> {
        let name = name.to_ascii_lowercase();
        self.headers
            .iter()
            .find(|(k, _)| *k == name)
            .map(|(_, v)| v.as_str())
    }

    fn content_length(&self) -> u64 {
        self.header("content-length")
            .and_then(|v| v.parse().ok())
            .unwrap_or_else(|| panic!("a Content-Length: {:?}", self.headers))
    }

    /// Reads at least `n` body bytes.
    async fn read_some(&mut self, n: u64) {
        let target = self.body_read + n;
        let mut buf = vec![0u8; 4096];
        while self.body_read < target {
            let got = tokio::time::timeout(WAIT, self.sock.read(&mut buf))
                .await
                .expect("body bytes within WAIT")
                .expect("read the body");
            assert!(got > 0, "the body ended after {} bytes", self.body_read);
            self.body_read += got as u64;
        }
    }

    /// Reads the body to the end of the connection; returns every body byte
    /// count read.
    async fn read_rest(&mut self) -> u64 {
        let mut buf = vec![0u8; 64 * 1024];
        loop {
            let got = tokio::time::timeout(WAIT, self.sock.read(&mut buf))
                .await
                .expect("body bytes within WAIT")
                .expect("read the body");
            if got == 0 {
                return self.body_read;
            }
            self.body_read += got as u64;
        }
    }
}

// ---------------------------------------------------------------------------
// AC 1: 200, every header, a valid backup zip, backup-state.json unchanged
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn download_answers_200_with_every_header_and_a_valid_backup_zip_and_leaves_backup_state_unchanged(
) {
    let env = Env::start(&["notes"]).await;
    let vault = env.vault("notes");
    // A scheduled backup first, so the vault has a backup-state.json.
    env.service.run_due_checks().await;
    assert_eq!(env.hooks.count("notes"), 1, "the scheduled backup ran");
    let before = state_bytes(&vault).expect("the scheduled backup recorded its result");
    let at = T0 + HOUR;
    env.clock.set(at);

    let d = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(d.status, 200, "{}", d.text());
    assert_eq!(d.header("content-type"), Some("application/zip"));
    let length: u64 = d
        .header("content-length")
        .expect("a Content-Length")
        .parse()
        .expect("a number");
    assert_eq!(
        length,
        d.body.len() as u64,
        "Content-Length is the bytes sent"
    );

    let id = vault_id(&vault);
    assert_eq!(d.header(VAULT_ID_HEADER), Some(id.as_str()));
    assert_eq!(
        d.header(CREATED_AT_HEADER),
        Some(at.to_string().as_str()),
        "created at the server clock's now, in unix ms"
    );
    let fp = d.header(FINGERPRINT_HEADER).expect("a fingerprint header");
    assert!(!fp.is_empty());

    let disposition = d
        .header("content-disposition")
        .expect("a Content-Disposition");
    let file_name = disposition
        .strip_prefix("attachment; filename=\"")
        .and_then(|rest| rest.strip_suffix('"'))
        .unwrap_or_else(|| panic!("attachment; filename=\"…\": {disposition}"));
    let parsed = names::parse_file_name(file_name)
        .unwrap_or_else(|| panic!("a backup file name: {file_name}"));
    assert_eq!(parsed.vault_id, id);
    assert_eq!(names::file_name(&parsed.label, at, &id), file_name);

    // The build went through the archive hook (D34).
    assert_eq!(
        env.hooks.count("notes"),
        2,
        "the download's build reached the hook"
    );

    // The body restores as a backup of this vault.
    let scratch = tempfile::tempdir().unwrap();
    let zip = scratch.path().join(file_name);
    fs::write(&zip, &d.body).unwrap();
    let restored = core_backup::restore(&RestoreRequest {
        from: &zip,
        to: &scratch.path().join("restored"),
    })
    .expect("the body is a valid backup zip");
    assert_eq!(
        restored.vault_id, id,
        "backup.json's vault id is X-Memex-Vault-Id"
    );
    assert_eq!(restored.created_at, at);

    assert_eq!(
        state_bytes(&vault),
        Some(before),
        "the download never writes backup-state.json"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn download_needs_no_backup_dir_and_never_creates_backup_state_json() {
    let opts = Opts {
        backups: false,
        ..Opts::default()
    };
    let env = Env::start_with(opts, |root| {
        make_vault(root, "notes");
    })
    .await;
    let d = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(d.status, 200, "{}", d.text());
    assert_eq!(
        d.header(VAULT_ID_HEADER),
        Some(vault_id(&env.vault("notes")).as_str())
    );
    assert!(!d.body.is_empty());
    assert_eq!(
        state_bytes(&env.vault("notes")),
        None,
        "no backup-state.json"
    );
    assert!(
        fs::read_dir(&env.dir).unwrap().next().is_none(),
        "nothing is written to any backup dir"
    );
}

// ---------------------------------------------------------------------------
// AC 2: if_changed_from
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn if_changed_from_the_current_fingerprint_answers_204_with_the_fingerprint_no_body_and_no_spool_file(
) {
    let env = Env::start(&["notes"]).await;
    let first = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(first.status, 200, "{}", first.text());
    let fp = first
        .header(FINGERPRINT_HEADER)
        .expect("a fingerprint")
        .to_string();
    env.wait_spool_empty("the first download's spool file deleted")
        .await;
    let builds = env.hooks.count("notes");

    let d = env.download("notes", Some(&fp), TEST_TOKEN).await;
    assert_eq!(d.status, 204, "{}", d.text());
    assert_eq!(d.header(FINGERPRINT_HEADER), Some(fp.as_str()));
    assert!(d.body.is_empty(), "no body: {}", d.text());
    assert_eq!(
        env.hooks.count("notes"),
        builds,
        "no archive was written for an unchanged vault"
    );
    assert!(env.spool().is_empty(), "no spool file: {:?}", env.spool());
    assert_eq!(
        state_bytes(&env.vault("notes")),
        None,
        "no backup-state.json"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn if_changed_from_a_stale_fingerprint_answers_200_with_a_new_backup() {
    let env = Env::start(&["notes"]).await;
    let d = env
        .download("notes", Some("0000000000000000-not-this-vault"), TEST_TOKEN)
        .await;
    assert_eq!(d.status, 200, "{}", d.text());
    assert!(!d.body.is_empty());
    let fp = d.header(FINGERPRINT_HEADER).expect("a fingerprint");
    assert_ne!(fp, "0000000000000000-not-this-vault");
    assert_eq!(env.hooks.count("notes"), 1, "a new archive was built");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn an_empty_if_changed_from_never_matches_and_answers_200_with_a_new_backup() {
    let env = Env::start(&["notes"]).await;
    let d = env.download("notes", Some(""), TEST_TOKEN).await;
    assert_eq!(d.status, 200, "{}", d.text());
    assert!(!d.body.is_empty(), "a backup is sent");
    assert!(d
        .header(FINGERPRINT_HEADER)
        .is_some_and(|fp| !fp.is_empty()));
    assert_eq!(env.hooks.count("notes"), 1, "a new archive was built");
}

// ---------------------------------------------------------------------------
// AC 3: the runner is released before sending (TD8)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_runner_is_released_before_sending_so_another_vaults_held_scheduled_backup_completes_mid_download(
) {
    let env = Env::start_with(Opts::default(), |root| {
        make_vault(root, "alpha");
        make_vault(root, "bravo");
        let alpha = root.join("alpha");
        add_big_object(&alpha);
        no_server_destinations(&alpha);
    })
    .await;

    // A download of alpha whose client reads nothing past the head.
    let sock = raw_request(env.addr, "alpha", TEST_TOKEN).await;
    let mut raw = Raw::head(sock).await;
    assert_eq!(raw.status, 200, "{:?}", raw.headers);
    let length = raw.content_length();
    assert!(length > BIG as u64, "the zip holds the big object");

    // bravo's scheduled backup, held at the hook, then let go.
    let gate = env.hooks.hold("bravo");
    let service = env.service.clone();
    let checks = tokio::spawn(async move { service.run_due_checks().await });
    env.wait_entered("bravo", 1).await;
    gate.open();
    tokio::time::timeout(WAIT, checks)
        .await
        .expect("bravo's scheduled backup ended within WAIT")
        .unwrap();
    let recorded = state::destination_state(&env.vault("bravo"), &env.dir.join("bravo"))
        .expect("bravo's backup recorded its result");
    assert_eq!(recorded.last_result, "created", "{recorded:?}");
    assert!(
        raw.body_read < length,
        "the download was still being sent while bravo's backup ran"
    );
    // The spool file is deleted only when the body ends or is dropped, so
    // its presence shows the send had not ended (whatever the socket
    // buffers hold).
    assert_eq!(
        env.spool().len(),
        1,
        "alpha's spool file is still there: the send has not ended: {:?}",
        env.spool()
    );

    // The download then completes.
    assert_eq!(
        raw.read_rest().await,
        length,
        "every byte of the zip arrived"
    );
}

// ---------------------------------------------------------------------------
// AC 4: in_progress while built, not while sent (R56)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_download_counts_as_in_progress_while_built_and_not_while_only_sent() {
    let env = Env::start_with(Opts::default(), |root| {
        make_vault(root, "alpha");
        add_big_object(&root.join("alpha"));
    })
    .await;
    assert!(!env.in_progress("alpha").await, "idle before the download");

    let gate = env.hooks.hold("alpha");
    let sock = raw_request(env.addr, "alpha", TEST_TOKEN).await;
    env.wait_building(&sock, "alpha").await;
    assert!(
        env.in_progress("alpha").await,
        "in_progress while the download is being built"
    );

    gate.open();
    let mut raw = Raw::head(sock).await;
    assert_eq!(raw.status, 200, "{:?}", raw.headers);
    let length = raw.content_length();
    assert!(
        !env.in_progress("alpha").await,
        "not in_progress while the download is only being sent"
    );
    assert!(raw.body_read < length, "still being sent");
    assert_eq!(
        env.spool().len(),
        1,
        "the spool file is still there: the send has not ended: {:?}",
        env.spool()
    );
    assert_eq!(raw.read_rest().await, length);
}

// ---------------------------------------------------------------------------
// AC 5: spool cleanup
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_client_that_disconnects_mid_body_leaves_no_spool_file() {
    let env = Env::start_with(Opts::default(), |root| {
        make_vault(root, "alpha");
        add_big_object(&root.join("alpha"));
    })
    .await;
    let sock = raw_request(env.addr, "alpha", TEST_TOKEN).await;
    let mut raw = Raw::head(sock).await;
    assert_eq!(raw.status, 200, "{:?}", raw.headers);
    raw.read_some(16 * 1024).await;
    assert!(raw.body_read < raw.content_length(), "mid-body");
    drop(raw);

    env.wait_spool_empty("the spool file deleted after the client went away")
        .await;
    // The runner is free and the next download completes.
    let d = env.download("alpha", None, TEST_TOKEN).await;
    assert_eq!(d.status, 200, "{}", d.text());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_completed_download_leaves_no_spool_file() {
    let env = Env::start(&["notes"]).await;
    let d = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(d.status, 200, "{}", d.text());
    assert_eq!(env.hooks.count("notes"), 1, "a spool file was built");
    env.wait_spool_empty("the spool file deleted after the download completed")
        .await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_client_that_disconnects_while_its_build_is_held_leaves_no_spool_file() {
    let env = Env::start(&["alpha"]).await;
    let gate = env.hooks.hold("alpha");
    let sock = raw_request(env.addr, "alpha", TEST_TOKEN).await;
    env.wait_building(&sock, "alpha").await;
    assert_eq!(env.spool().len(), 1, "the build is writing its spool file");
    drop(sock);
    // Gives the server a moment to see the client go before the build ends
    // (the order under test). Nothing shows that it has, so this can only
    // make the test take the other order (a send to a closed socket, as in
    // the mid-body test) on a loaded machine; it never fails a correct
    // server.
    tokio::time::sleep(GRACE).await;

    gate.open();
    // The build has ended once a job queued after it has run.
    env.sentinel("alpha").await;
    env.wait_spool_empty("the finished build's spool file deleted, as nobody will read it")
        .await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_failed_build_answers_c1_backup_failed_and_leaves_no_spool_file() {
    let env = Env::start(&["notes"]).await;
    env.hooks.fail_once("notes");
    let d = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(d.status, 500, "{}", d.text());
    assert_eq!(d.c1_code(), "backup_failed");
    assert_eq!(env.hooks.count("notes"), 1, "the build ran");
    assert!(env.spool().is_empty(), "no spool file: {:?}", env.spool());
    assert_eq!(state_bytes(&env.vault("notes")), None, "nothing recorded");
}

#[test]
fn clean_spool_deletes_every_leftover_in_the_spool_folder_and_nothing_else() {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path().join("vault root");
    fs::create_dir(&root).unwrap();
    make_vault(&root, "notes");
    let spool = spool_dir_of(&root);
    fs::create_dir_all(&spool).unwrap();
    fs::write(
        spool.join("notes 2026-11-09 0900 01JC.memex.zip.01JD.spool"),
        b"half a zip",
    )
    .unwrap();
    fs::write(spool.join("another.spool"), b"").unwrap();
    let kept = root.join(".memex").join("keep-me");
    fs::write(&kept, b"not a spool file").unwrap();
    let manifest = fs::read(root.join("notes").join("manifest.json")).unwrap();

    clean_spool(&root);

    assert!(
        spool_files(&root).is_empty(),
        "every leftover deleted: {:?}",
        spool_files(&root)
    );
    assert_eq!(
        fs::read(&kept).unwrap(),
        b"not a spool file",
        "the rest of .memex kept"
    );
    assert_eq!(
        fs::read(root.join("notes").join("manifest.json")).unwrap(),
        manifest,
        "the vault untouched"
    );

    // A root with no spool folder (or no .memex at all) is not an error.
    let bare = tmp.path().join("bare root");
    fs::create_dir(&bare).unwrap();
    clean_spool(&bare);
    clean_spool(&tmp.path().join("missing root"));
}

#[test]
fn clean_spool_unlinks_spool_named_links_without_following_them_and_keeps_folders_and_other_names()
{
    use std::os::unix::fs::symlink;

    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path().join("vault root");
    fs::create_dir(&root).unwrap();
    let spool = spool_dir_of(&root);
    fs::create_dir_all(spool.join("half-built").join("inner")).unwrap();
    fs::write(spool.join("half-built").join("inner").join("part"), b"x").unwrap();
    // A folder whose name looks like a spool file's is still a folder.
    fs::create_dir_all(spool.join("folder.spool")).unwrap();
    fs::write(spool.join("folder.spool").join("part"), b"y").unwrap();
    fs::write(spool.join("other-name.txt"), b"not ours").unwrap();

    // Things outside the spool folder, which links in it point at.
    let outside = tmp.path().join("outside");
    fs::create_dir(&outside).unwrap();
    fs::write(outside.join("precious"), b"keep me").unwrap();
    let outside_file = tmp.path().join("outside-file");
    fs::write(&outside_file, b"keep me too").unwrap();
    symlink(&outside, spool.join("link-to-folder.spool")).unwrap();
    symlink(&outside_file, spool.join("link-to-file.spool")).unwrap();
    // A link with another name is not ours either.
    symlink(&outside_file, spool.join("other-link")).unwrap();

    clean_spool(&root);

    let mut left: Vec<String> = fs::read_dir(&spool)
        .unwrap()
        .filter_map(|e| e.ok())
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .collect();
    left.sort();
    assert_eq!(
        left,
        vec!["folder.spool", "half-built", "other-link", "other-name.txt"],
        "only the *.spool links are gone"
    );
    assert_eq!(
        fs::read(spool.join("half-built").join("inner").join("part")).unwrap(),
        b"x",
        "a sub-folder is kept with its contents"
    );
    assert_eq!(
        fs::read(spool.join("folder.spool").join("part")).unwrap(),
        b"y",
        "a folder named *.spool is kept with its contents"
    );
    assert_eq!(
        fs::read(spool.join("other-name.txt")).unwrap(),
        b"not ours",
        "a file with another name is kept"
    );
    assert_eq!(
        fs::read(outside.join("precious")).unwrap(),
        b"keep me",
        "a link to a folder is removed, not followed"
    );
    assert_eq!(
        fs::read(&outside_file).unwrap(),
        b"keep me too",
        "a link to a file is removed, not followed"
    );
}

#[test]
fn clean_spool_leaves_a_symlinked_spool_folder_and_everything_behind_it_alone() {
    use std::os::unix::fs::symlink;

    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path().join("vault root");
    fs::create_dir_all(root.join(".memex")).unwrap();
    // The operator moved the spool onto another volume: .memex/tmp is a
    // link to a folder that holds data the server never wrote.
    let target = tmp.path().join("scratch volume");
    fs::create_dir(&target).unwrap();
    fs::write(target.join("unrelated.txt"), b"not the server's").unwrap();
    fs::write(target.join("stale.spool"), b"even a spool name").unwrap();
    fs::create_dir(target.join("sub")).unwrap();
    fs::write(target.join("sub").join("deep"), b"deep").unwrap();
    symlink(&target, spool_dir_of(&root)).unwrap();

    clean_spool(&root);

    assert_eq!(
        fs::read(target.join("unrelated.txt")).unwrap(),
        b"not the server's"
    );
    assert_eq!(
        fs::read(target.join("stale.spool")).unwrap(),
        b"even a spool name",
        "nothing behind a linked spool folder is deleted, whatever its name"
    );
    assert_eq!(fs::read(target.join("sub").join("deep")).unwrap(), b"deep");
    assert!(
        fs::symlink_metadata(spool_dir_of(&root))
            .unwrap()
            .file_type()
            .is_symlink(),
        "the link itself is kept"
    );
}

// ---------------------------------------------------------------------------
// AC 6: a client gone while queued makes no build
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_client_that_disconnects_while_its_build_is_queued_makes_no_build() {
    let env = Env::start(&["alpha", "bravo"]).await;
    // bravo's "back up now" holds the one runner.
    let gate = env.hooks.hold("bravo");
    let post = client()
        .post(env.url("/vaults/bravo/api/v1/backup"))
        .header("authorization", format!("Bearer {TEST_TOKEN}"))
        .send()
        .await
        .expect("POST …/backup");
    assert_eq!(post.status().as_u16(), 202);
    env.wait_entered("bravo", 1).await;

    // alpha's download queues behind it.
    let sock = raw_request(env.addr, "alpha", TEST_TOKEN).await;
    let e = &env;
    let s = &sock;
    wait_until_async("alpha's download queued (in_progress)", || async move {
        assert!(
            !answered(s).await,
            "the download answered before it was queued"
        );
        e.in_progress("alpha").await
    })
    .await;

    drop(sock);
    wait_until_async("alpha's queued download withdrawn", || async move {
        !e.in_progress("alpha").await
    })
    .await;
    gate.open();
    env.sentinel("alpha").await;

    assert_eq!(env.hooks.count("alpha"), 0, "0 builds of alpha");
    assert!(env.spool().is_empty(), "no spool file: {:?}", env.spool());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_build_that_panics_answers_500_internal_and_frees_the_runner() {
    let env = Env::start(&["notes"]).await;
    env.hooks.panic_once("notes");
    let d = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(d.status, 500, "{}", d.text());
    assert_eq!(d.c1_code(), "internal");
    assert!(!env.in_progress("notes").await, "the vault is free again");

    let again = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(again.status, 200, "the runner is free: {}", again.text());
    env.wait_spool_empty("no spool file left").await;
}

// ---------------------------------------------------------------------------
// AC 7: the spool file is mode 0600 in <root>/.memex/tmp/
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_spool_file_is_mode_0600_in_root_memex_tmp_while_built_and_while_sent() {
    let env = Env::start_with(Opts::default(), |root| {
        make_vault(root, "alpha");
        add_big_object(&root.join("alpha"));
    })
    .await;
    let gate = env.hooks.hold("alpha");
    let sock = raw_request(env.addr, "alpha", TEST_TOKEN).await;
    env.wait_building(&sock, "alpha").await;

    // Mid-build.
    assert_eq!(
        env.hooks.modes("alpha"),
        vec![0o600],
        "the archive file the build writes"
    );
    let building = env.spool();
    assert_eq!(
        building.len(),
        1,
        "one spool file in {}: {building:?}",
        env.spool_dir().display()
    );
    assert_eq!(building[0].1, 0o600, "{building:?}");
    assert!(
        !building[0].0.contains(TEST_TOKEN),
        "the spool name never carries the token"
    );

    // Mid-send.
    gate.open();
    let mut raw = Raw::head(sock).await;
    assert_eq!(raw.status, 200, "{:?}", raw.headers);
    let sending = env.spool();
    assert_eq!(
        sending.len(),
        1,
        "the spool file is still there: the send has not ended: {sending:?}"
    );
    for (name, mode) in sending {
        assert_eq!(mode, 0o600, "{name} while sent");
    }
    let length = raw.content_length();
    assert_eq!(raw.read_rest().await, length);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_spool_folder_the_build_creates_is_mode_0700() {
    let env = Env::start_with(Opts::default(), |root| {
        make_vault(root, "alpha");
        add_big_object(&root.join("alpha"));
    })
    .await;
    assert!(
        !env.spool_dir().exists(),
        "no spool folder before a download"
    );
    let gate = env.hooks.hold("alpha");
    let sock = raw_request(env.addr, "alpha", TEST_TOKEN).await;
    env.wait_building(&sock, "alpha").await;

    let mode = fs::metadata(env.spool_dir()).unwrap().permissions().mode() & 0o7777;
    assert_eq!(mode, 0o700, "{} while built", env.spool_dir().display());

    gate.open();
    let mut raw = Raw::head(sock).await;
    assert_eq!(raw.status, 200, "{:?}", raw.headers);
    let length = raw.content_length();
    assert_eq!(raw.read_rest().await, length);
    let mode = fs::metadata(env.spool_dir()).unwrap().permissions().mode() & 0o7777;
    assert_eq!(mode, 0o700, "and after the send");
}

// ---------------------------------------------------------------------------
// AC 8: the agent token is refused (R4)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_agent_token_is_refused_403_agent_token_not_allowed_where_the_access_token_downloads() {
    let opts = Opts {
        agent_token: Some(AGENT_TOKEN),
        ..Opts::default()
    };
    let env = Env::start_with(opts, |root| {
        make_vault(root, "notes");
    })
    .await;

    let refused = env.download("notes", None, AGENT_TOKEN).await;
    assert_eq!(refused.status, 403, "{}", refused.text());
    assert_eq!(refused.c1_code(), "agent_token_not_allowed");
    assert!(
        refused.header(VAULT_ID_HEADER).is_none() && refused.header(FINGERPRINT_HEADER).is_none(),
        "no backup header to the agent token"
    );
    assert_eq!(
        env.hooks.count("notes"),
        0,
        "nothing built for the agent token"
    );
    assert!(env.spool().is_empty());

    let ok = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(ok.status, 200, "the access token downloads: {}", ok.text());
    assert_eq!(env.hooks.count("notes"), 1);
}

// ---------------------------------------------------------------------------
// The spool folder must be a real folder
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_download_refuses_a_symlinked_spool_folder_with_500_backup_failed_and_writes_nothing_behind_it(
) {
    use std::os::unix::fs::symlink;

    let env = Env::start_with(Opts::default(), |root| {
        make_vault(root, "notes");
        let target = root.parent().unwrap().join("scratch volume");
        fs::create_dir(&target).unwrap();
        fs::write(target.join("unrelated.txt"), b"not the server's").unwrap();
        fs::create_dir(root.join(".memex")).unwrap();
        symlink(&target, root.join(".memex").join("tmp")).unwrap();
    })
    .await;
    let target = env.root.parent().unwrap().join("scratch volume");

    let d = env.download("notes", None, TEST_TOKEN).await;
    assert_eq!(d.status, 500, "{}", d.text());
    assert_eq!(d.c1_code(), "backup_failed");
    assert_eq!(
        env.hooks.count("notes"),
        0,
        "no archive was written through the link"
    );
    let behind: Vec<String> = fs::read_dir(&target)
        .unwrap()
        .filter_map(|e| e.ok())
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .collect();
    assert_eq!(
        behind,
        vec!["unrelated.txt"],
        "nothing written behind the link"
    );
    assert!(!env.in_progress("notes").await, "the runner is free again");
}

// ---------------------------------------------------------------------------
// R55: the 204 fingerprint check waits for the one runner
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn an_unchanged_check_waits_for_the_one_runner_and_then_answers_204_without_a_build() {
    let env = Env::start(&["alpha", "bravo"]).await;
    let first = env.download("alpha", None, TEST_TOKEN).await;
    assert_eq!(first.status, 200, "{}", first.text());
    let fp = first
        .header(FINGERPRINT_HEADER)
        .expect("a fingerprint")
        .to_string();
    env.wait_spool_empty("the first download's spool file deleted")
        .await;
    let builds = env.hooks.count("alpha");

    // bravo's "back up now" holds the one runner.
    let gate = env.hooks.hold("bravo");
    let post = client()
        .post(env.url("/vaults/bravo/api/v1/backup"))
        .header("authorization", format!("Bearer {TEST_TOKEN}"))
        .send()
        .await
        .expect("POST …/backup");
    assert_eq!(post.status().as_u16(), 202);
    env.wait_entered("bravo", 1).await;

    // alpha's unchanged check queues behind it: no answer until bravo's
    // build ends.
    let target = format!("{}?{IF_CHANGED_FROM_QUERY}={fp}", download_path("alpha"));
    let sock = raw_request_at(env.addr, &target, TEST_TOKEN).await;
    let e = &env;
    let s = &sock;
    wait_until_async(
        "alpha's unchanged check queued (in_progress)",
        || async move {
            assert!(
                !answered(s).await,
                "the unchanged check answered before the runner was free"
            );
            e.in_progress("alpha").await
        },
    )
    .await;
    assert!(
        !answered(&sock).await,
        "still no answer while the runner is held"
    );

    gate.open();
    let raw = Raw::head(sock).await;
    assert_eq!(raw.status, 204, "{:?}", raw.headers);
    assert_eq!(
        raw.header(&FINGERPRINT_HEADER.to_ascii_lowercase()),
        Some(fp.as_str())
    );
    assert_eq!(env.hooks.count("alpha"), builds, "no archive was written");
    assert!(env.spool().is_empty(), "no spool file: {:?}", env.spool());
}
