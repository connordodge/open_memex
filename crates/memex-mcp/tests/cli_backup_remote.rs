//! WI #208 (R8; Spec #197 R22-R25, R57, R58; ruling D11): `memex backup
//! --remote <server-url>/vaults/<name> --dest <d> [--keep N] [--if-changed]
//! --state-file <s>`.
//!
//! The server side is a small HTTP/1.1 test server on `127.0.0.1:0` in this
//! process ([`Wire`]). It serves the R55 contract (200 + zip + headers, 204
//! when unchanged, C1 bodies from the frozen W0b fixtures) and can hold its
//! headers, stall or drop the body, so the R57 timeouts run in process with
//! short [`Timeouts`] (`run_with`); nothing here waits on the clock to
//! decide a result. The zip it serves is a real export of a temp vault
//! (`export::export_with`, the same build the vault server's route runs).
//!
//! The built binary is driven for what only `main`/`run` can show: the
//! printed line, exit codes, the token read from `MEMEX_ACCESS_TOKEN` and
//! the URL check inside `run` (exit 1, never clap's 2). R7 owns the
//! end-to-end test against the real route.

use std::collections::BTreeSet;
use std::fs;
use std::future::Future;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use memex_core::backup::export::{self, Export};
use memex_core::backup::{lock, names, state, BackupOutcome, BackupSeams};
use memex_core::notes::{self, CreateNote};
use memex_core::Vault;
use memex_mcp::cli::backup_remote::{run_with, RemoteBackupOptions, Timeouts};
use memex_mcp::cli::error_json;
use memex_mcp::server::backup_download::{
    CREATED_AT_HEADER, FINGERPRINT_HEADER, IF_CHANGED_FROM_QUERY, VAULT_ID_HEADER,
};
use serde_json::{json, Value};
use tempfile::TempDir;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpSocket, TcpStream};
use tokio::sync::Notify;

/// The env var the CLI reads the access token from.
const TOKEN_ENV: &str = "MEMEX_ACCESS_TOKEN";

/// The token every test run sends; it must never land anywhere but the
/// `Authorization` header.
const TOKEN: &str = "wi208-secret-token-7d3f19c2a84b6e05";

/// The hosted vault's name on the test server.
const VAULT_NAME: &str = "notes";

/// The R55 route the CLI must request for [`VAULT_NAME`].
const DOWNLOAD_PATH: &str = "/vaults/notes/api/v1/backup/download";

/// A vault id that is not the served vault's.
const OTHER_VAULT_ID: &str = "01JCB7Q4M8V2X5N9R3T6W0YZAE";

/// The upper bound on any one `run_with` in these tests. It is a hang
/// guard, not part of any assertion: a missing timeout fails here instead
/// of hanging the suite.
const HANG_GUARD: Duration = Duration::from_secs(60);

/// A short R57 timeout for the case under test.
const SHORT: Duration = Duration::from_millis(300);

/// A timeout no case under test comes near.
const ROOMY: Duration = Duration::from_secs(30);

/// The keys of the local `memex backup` created line (req 17).
const CREATED_KEYS: [&str; 6] = [
    "result",
    "vault_id",
    "file",
    "bytes",
    "fingerprint",
    "removed",
];

/// The keys of the local `memex backup` unchanged line (req 17).
const UNCHANGED_KEYS: [&str; 4] = ["result", "vault_id", "fingerprint", "last_file"];

// ---------------------------------------------------------------------------
// Fixture: a served backup zip, a destination and a state file
// ---------------------------------------------------------------------------

/// One backup zip as the vault server would send it.
#[derive(Debug, Clone)]
struct Zip {
    bytes: Vec<u8>,
    file_name: String,
    vault_id: String,
    fp: String,
    created_at: i64,
}

impl Zip {
    fn label(&self) -> String {
        names::parse_file_name(&self.file_name)
            .expect("export names its file by the grammar")
            .label
    }
}

/// A canonical temp root holding the server's vault, the desktop
/// destination `My Drive` and the app's state file folder.
struct Fx {
    _tmp: TempDir,
    root: PathBuf,
    dest: PathBuf,
    state_file: PathBuf,
    zip: Zip,
}

impl Fx {
    fn new() -> Self {
        let tmp = tempfile::Builder::new()
            .prefix("memex backup remote ")
            .tempdir()
            .unwrap();
        let root = fs::canonicalize(tmp.path()).unwrap();
        let server = root.join("server root");
        fs::create_dir(&server).unwrap();
        let vault = server.join("my notes");
        {
            let mut v = Vault::create(&vault).unwrap();
            notes::create_note(
                &mut v,
                CreateNote {
                    title: Some("Hosted note".into()),
                    content_md: "# Hosted note\n\nbacked up through the server".into(),
                    ..Default::default()
                },
            )
            .unwrap();
        }
        let spool = server.join("spool");
        fs::create_dir(&spool).unwrap();
        let zip = match export::export_with(&vault, None, &spool, &BackupSeams::system()).unwrap() {
            Export::Built {
                path,
                file_name,
                vault_id,
                fp,
                created_at,
                bytes,
            } => {
                let data = fs::read(&path).unwrap();
                assert_eq!(data.len() as u64, bytes);
                fs::remove_file(&path).unwrap();
                Zip {
                    bytes: data,
                    file_name,
                    vault_id,
                    fp,
                    created_at,
                }
            }
            other => panic!("a first export builds a zip: {other:?}"),
        };
        let dest = root.join("My Drive");
        fs::create_dir(&dest).unwrap();
        let support = root.join("Application Support").join("backups");
        fs::create_dir_all(&support).unwrap();
        let state_file = support.join("nas-notes.backup-state.json");
        Fx {
            _tmp: tmp,
            root,
            dest,
            state_file,
            zip,
        }
    }

    fn lock_file(&self) -> PathBuf {
        PathBuf::from(format!("{}.lock", self.state_file.display()))
    }

    fn options(&self, remote: String) -> RemoteBackupOptions {
        RemoteBackupOptions {
            remote,
            dest: self.dest.clone(),
            keep: 30,
            if_changed: false,
            state_file: self.state_file.clone(),
            token: TOKEN.to_string(),
        }
    }

    /// Every entry of `My Drive`, dot files included.
    fn dest_listing(&self) -> BTreeSet<String> {
        listing(&self.dest)
    }

    /// The `.partial` files in `My Drive`.
    fn partials(&self) -> Vec<String> {
        self.dest_listing()
            .into_iter()
            .filter(|n| n.ends_with(".partial"))
            .collect()
    }

    /// A seeded older backup of the served vault in `My Drive`.
    fn seed_old_backup(&self) -> PathBuf {
        let name = names::file_name(&self.zip.label(), 1_500_000_000_000, &self.zip.vault_id);
        let path = self.dest.join(name);
        fs::write(&path, b"an older backup").unwrap();
        path
    }

    /// Records an earlier `created` for `My Drive` in the state file and
    /// puts that file in place; returns its name.
    fn seed_history(&self, fp: &str) -> String {
        let name = names::file_name(&self.zip.label(), 1_600_000_000_000, &self.zip.vault_id);
        fs::write(self.dest.join(&name), b"the last backup").unwrap();
        state::record_created_at(
            &self.state_file,
            &self.dest,
            1_600_000_000_500,
            1_600_000_000_000,
            &name,
            15,
            fp,
        )
        .unwrap();
        name
    }

    fn recorded(&self) -> Option<state::DestinationState> {
        state::destination_state_at(&self.state_file, &self.dest)
    }

    fn state_bytes(&self) -> Option<Vec<u8>> {
        fs::read(&self.state_file).ok()
    }
}

fn listing(dir: &Path) -> BTreeSet<String> {
    fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect()
}

/// Every file under `dir`, recursively, as paths.
fn all_files(dir: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            out.extend(all_files(&path));
        } else {
            out.push(path);
        }
    }
    out
}

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as i64
}

fn timeouts(connect: Duration, headers: Duration, idle: Duration) -> Timeouts {
    Timeouts {
        connect,
        headers,
        idle,
    }
}

fn roomy() -> Timeouts {
    timeouts(ROOMY, ROOMY, ROOMY)
}

/// Runs `fut` under [`HANG_GUARD`].
async fn guarded<T>(what: &str, fut: impl Future<Output = T>) -> T {
    tokio::time::timeout(HANG_GUARD, fut)
        .await
        .unwrap_or_else(|_| panic!("{what}: run_with did not return within {HANG_GUARD:?}"))
}

/// The C1 code and message of a failed run.
fn c1(err: &anyhow::Error) -> (String, String) {
    let v = error_json(err);
    (
        v["error"]["code"].as_str().unwrap_or_default().to_string(),
        v["error"]["message"]
            .as_str()
            .unwrap_or_default()
            .to_string(),
    )
}

fn expect_failure(what: &str, result: anyhow::Result<BackupOutcome>) -> (String, String) {
    match result {
        Ok(outcome) => panic!("{what}: expected a failure, got {:?}", outcome.to_json()),
        Err(err) => c1(&err),
    }
}

fn keys(v: &Value) -> BTreeSet<&str> {
    v.as_object()
        .unwrap_or_else(|| panic!("an object: {v}"))
        .keys()
        .map(|k| k.as_str())
        .collect()
}

// ---------------------------------------------------------------------------
// The test server
// ---------------------------------------------------------------------------

/// When the response head is sent.
#[derive(Clone)]
enum Head {
    /// At once.
    Now,
    /// After this long (the server queueing the build).
    After(Duration),
    /// Once the test calls `notify_one` on it.
    Gate(Arc<Notify>),
    /// Never: the connection stays open with nothing sent.
    Never,
    /// The connection closes with nothing sent, after the request is read.
    Close,
}

/// How the body is sent.
#[derive(Clone)]
enum Body {
    /// All of it, then the connection closes.
    Full,
    /// This many bytes, then nothing more on an open connection.
    StallAfter(usize),
    /// This many bytes, then the connection closes short of
    /// `Content-Length`.
    DropAfter(usize),
    /// In pieces of `size` bytes with `gap` between them.
    Trickle { size: usize, gap: Duration },
}

/// What the test server answers every request with.
#[derive(Clone)]
struct Reply {
    head: Head,
    status: u16,
    headers: Vec<(String, String)>,
    body: Vec<u8>,
    plan: Body,
}

impl Reply {
    /// R55's 200: the zip with every header.
    fn zip(z: &Zip) -> Self {
        Reply {
            head: Head::Now,
            status: 200,
            headers: vec![
                ("Content-Type".into(), "application/zip".into()),
                ("Content-Length".into(), z.bytes.len().to_string()),
                (
                    "Content-Disposition".into(),
                    format!("attachment; filename=\"{}\"", z.file_name),
                ),
                (VAULT_ID_HEADER.into(), z.vault_id.clone()),
                (FINGERPRINT_HEADER.into(), z.fp.clone()),
                (CREATED_AT_HEADER.into(), z.created_at.to_string()),
            ],
            body: z.bytes.clone(),
            plan: Body::Full,
        }
    }

    /// R55's 204: unchanged, with only the fingerprint header.
    fn unchanged(fp: &str) -> Self {
        Reply {
            head: Head::Now,
            status: 204,
            headers: vec![(FINGERPRINT_HEADER.into(), fp.into())],
            body: Vec::new(),
            plan: Body::Full,
        }
    }

    /// A C1 error body.
    fn c1(status: u16, body: &Value) -> Self {
        let text = body.to_string().into_bytes();
        Reply {
            head: Head::Now,
            status,
            headers: vec![
                ("Content-Type".into(), "application/json".into()),
                ("Content-Length".into(), text.len().to_string()),
            ],
            body: text,
            plan: Body::Full,
        }
    }

    fn head(mut self, head: Head) -> Self {
        self.head = head;
        self
    }

    fn plan(mut self, plan: Body) -> Self {
        self.plan = plan;
        self
    }

    /// Sets header `name` to `value` (`None` removes it).
    fn header(mut self, name: &str, value: Option<&str>) -> Self {
        self.headers.retain(|(k, _)| !k.eq_ignore_ascii_case(name));
        if let Some(v) = value {
            self.headers.push((name.to_string(), v.to_string()));
        }
        self
    }

    fn with_body(mut self, body: Vec<u8>) -> Self {
        self = self.header("Content-Length", Some(&body.len().to_string()));
        self.body = body;
        self
    }
}

/// One request the test server received.
#[derive(Debug, Clone)]
struct Seen {
    method: String,
    /// The request target: path and query.
    target: String,
    /// Header names lower-cased, in order.
    headers: Vec<(String, String)>,
}

impl Seen {
    fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(k, _)| k == &name.to_ascii_lowercase())
            .map(|(_, v)| v.as_str())
    }

    fn path(&self) -> &str {
        self.target.split('?').next().unwrap_or_default()
    }

    /// The query's `(key, value)` pairs, undecoded.
    fn query(&self) -> Vec<(String, String)> {
        match self.target.split_once('?') {
            None => Vec::new(),
            Some((_, q)) => q
                .split('&')
                .filter(|p| !p.is_empty())
                .map(|p| match p.split_once('=') {
                    Some((k, v)) => (k.to_string(), v.to_string()),
                    None => (p.to_string(), String::new()),
                })
                .collect(),
        }
    }
}

struct WireState {
    reply: Mutex<Reply>,
    seen: Mutex<Vec<Seen>>,
    arrived: Notify,
}

/// The R55 test server on `127.0.0.1:0`.
struct Wire {
    addr: SocketAddr,
    state: Arc<WireState>,
    task: tokio::task::JoinHandle<()>,
}

impl Wire {
    async fn start(reply: Reply) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let state = Arc::new(WireState {
            reply: Mutex::new(reply),
            seen: Mutex::new(Vec::new()),
            arrived: Notify::new(),
        });
        let st = state.clone();
        let task = tokio::spawn(async move {
            while let Ok((sock, _)) = listener.accept().await {
                tokio::spawn(answer(sock, st.clone()));
            }
        });
        Wire { addr, state, task }
    }

    /// `http://127.0.0.1:<port>/vaults/notes`.
    fn remote(&self) -> String {
        format!("http://{}/vaults/{VAULT_NAME}", self.addr)
    }

    fn base(&self) -> String {
        format!("http://{}", self.addr)
    }

    fn seen(&self) -> Vec<Seen> {
        self.state.seen.lock().unwrap().clone()
    }

    /// Waits for the next request to arrive.
    async fn arrived(&self) {
        guarded("waiting for the request", self.state.arrived.notified()).await;
    }
}

impl Drop for Wire {
    fn drop(&mut self) {
        self.task.abort();
    }
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|w| w == needle)
}

async fn answer(mut sock: TcpStream, st: Arc<WireState>) {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 4096];
    loop {
        match sock.read(&mut chunk).await {
            Ok(0) | Err(_) => return,
            Ok(n) => buf.extend_from_slice(&chunk[..n]),
        }
        if let Some(end) = find(&buf, b"\r\n\r\n") {
            buf.truncate(end);
            break;
        }
    }
    let text = String::from_utf8_lossy(&buf).into_owned();
    let mut lines = text.split("\r\n");
    let mut request_line = lines.next().unwrap_or_default().split(' ');
    let seen = Seen {
        method: request_line.next().unwrap_or_default().to_string(),
        target: request_line.next().unwrap_or_default().to_string(),
        headers: lines
            .filter_map(|l| l.split_once(':'))
            .map(|(k, v)| (k.trim().to_ascii_lowercase(), v.trim().to_string()))
            .collect(),
    };
    st.seen.lock().unwrap().push(seen);
    st.arrived.notify_one();
    let reply = st.reply.lock().unwrap().clone();

    match &reply.head {
        Head::Now => {}
        Head::After(d) => tokio::time::sleep(*d).await,
        Head::Gate(gate) => gate.notified().await,
        Head::Never => std::future::pending::<()>().await,
        Head::Close => return,
    }
    let reason = match reply.status {
        200 => "OK",
        204 => "No Content",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        500 => "Internal Server Error",
        _ => "Status",
    };
    let mut head = format!("HTTP/1.1 {} {reason}\r\n", reply.status);
    for (k, v) in &reply.headers {
        head.push_str(&format!("{k}: {v}\r\n"));
    }
    head.push_str("Connection: close\r\n\r\n");
    if sock.write_all(head.as_bytes()).await.is_err() {
        return;
    }
    let body = &reply.body;
    match reply.plan {
        Body::Full => {
            let _ = sock.write_all(body).await;
            let _ = sock.flush().await;
            let _ = sock.shutdown().await;
        }
        Body::StallAfter(n) => {
            let _ = sock.write_all(&body[..n.min(body.len())]).await;
            let _ = sock.flush().await;
            std::future::pending::<()>().await;
        }
        Body::DropAfter(n) => {
            let _ = sock.write_all(&body[..n.min(body.len())]).await;
            let _ = sock.flush().await;
            let _ = sock.shutdown().await;
        }
        Body::Trickle { size, gap } => {
            for piece in body.chunks(size.max(1)) {
                if sock.write_all(piece).await.is_err() {
                    return;
                }
                let _ = sock.flush().await;
                tokio::time::sleep(gap).await;
            }
            let _ = sock.shutdown().await;
        }
    }
}

/// A listening socket whose accept queue is full and never drained: a
/// connect to it gets no answer, so only the connect timeout ends it. The
/// returned streams and listener keep the queue full while they live.
async fn blackhole() -> (
    SocketAddr,
    tokio::net::TcpListener,
    Vec<std::net::TcpStream>,
) {
    let socket = TcpSocket::new_v4().unwrap();
    socket.bind("127.0.0.1:0".parse().unwrap()).unwrap();
    let listener = socket.listen(1).unwrap();
    let addr = listener.local_addr().unwrap();
    let filled = tokio::task::spawn_blocking(move || {
        let mut held = Vec::new();
        for _ in 0..64 {
            match std::net::TcpStream::connect_timeout(&addr, Duration::from_millis(200)) {
                Ok(s) => held.push(s),
                Err(_) => return Some(held),
            }
        }
        None
    })
    .await
    .unwrap()
    .expect("the accept queue fills up within 64 connects");
    (addr, listener, filled)
}

/// A port nothing listens on: a connect is refused.
fn closed_port() -> SocketAddr {
    let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    l.local_addr().unwrap()
}

/// The frozen W0b wire fixture `api_v1/<rel>`.
fn fixture(rel: &str) -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../app/test/fixtures/api_v1")
        .join(rel);
    let text =
        fs::read_to_string(&path).unwrap_or_else(|e| panic!("fixture {}: {e}", path.display()));
    serde_json::from_str(&text).unwrap()
}

// ---------------------------------------------------------------------------
// The built binary
// ---------------------------------------------------------------------------

/// Runs `memex <args>` with `MEMEX_ACCESS_TOKEN` set to `token` (removed
/// when `None`), off the async runtime so the test server keeps serving.
async fn memex(args: Vec<String>, token: Option<&str>) -> Output {
    let token = token.map(str::to_string);
    tokio::task::spawn_blocking(move || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_memex"));
        cmd.args(&args).env_remove(TOKEN_ENV);
        if let Some(t) = token {
            cmd.env(TOKEN_ENV, t);
        }
        cmd.output().expect("spawn memex")
    })
    .await
    .unwrap()
}

fn remote_args(fx: &Fx, remote: &str, extra: &[&str]) -> Vec<String> {
    let mut args = vec![
        "backup".to_string(),
        "--remote".to_string(),
        remote.to_string(),
        "--dest".to_string(),
        fx.dest.to_str().unwrap().to_string(),
        "--state-file".to_string(),
        fx.state_file.to_str().unwrap().to_string(),
    ];
    args.extend(extra.iter().map(|s| s.to_string()));
    args
}

fn describe(out: &Output) -> String {
    format!(
        "exit={:?}\nstdout={}\nstderr={}",
        out.status.code(),
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    )
}

/// The one JSON line on stdout of a run that exited 0.
fn success_line(out: &Output) -> Value {
    assert_eq!(out.status.code(), Some(0), "{}", describe(out));
    assert!(
        out.stderr.is_empty(),
        "nothing on stderr: {}",
        describe(out)
    );
    let stdout = String::from_utf8(out.stdout.clone()).unwrap();
    assert_eq!(
        stdout.matches('\n').count(),
        1,
        "one line: {}",
        describe(out)
    );
    serde_json::from_str(stdout.trim_end()).expect("stdout is JSON")
}

/// The C1 code of a run that failed: exit 1, nothing on stdout, one C1
/// line on stderr.
fn failure_code(out: &Output) -> String {
    assert_eq!(out.status.code(), Some(1), "{}", describe(out));
    assert!(
        out.stdout.is_empty(),
        "nothing on stdout: {}",
        describe(out)
    );
    let stderr = String::from_utf8(out.stderr.clone()).unwrap();
    assert_eq!(
        stderr.matches('\n').count(),
        1,
        "one line: {}",
        describe(out)
    );
    let v: Value = serde_json::from_str(stderr.trim_end()).expect("stderr is C1 JSON");
    assert!(v["error"]["message"].is_string(), "{v}");
    v["error"]["code"].as_str().expect("C1 code").to_string()
}

// ---------------------------------------------------------------------------
// AC 1: 200 + zip -> the file, the created line, `created` recorded
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_writes_the_served_zip_into_dest_returns_the_created_line_and_records_created() {
    let fx = Fx::new();
    let old = fx.seed_old_backup();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let mut opts = fx.options(wire.remote());
    opts.keep = 1;
    let before = now_ms();
    let outcome = guarded("200", run_with(opts, roomy()))
        .await
        .expect("a 200 with a valid zip is a backup");
    let after = now_ms();

    let file = fx.dest.join(&fx.zip.file_name);
    let line = outcome.to_json();
    assert_eq!(keys(&line), BTreeSet::from(CREATED_KEYS), "{line}");
    assert_eq!(
        line,
        json!({
            "result": "created",
            "vault_id": fx.zip.vault_id,
            "file": file.to_str().unwrap(),
            "bytes": fx.zip.bytes.len(),
            "fingerprint": fx.zip.fp,
            "removed": [old.to_str().unwrap()],
        })
    );
    assert_eq!(
        fs::read(&file).expect("the backup is in --dest under the server's name"),
        fx.zip.bytes,
        "the file is the bytes the server sent"
    );
    assert_eq!(
        fx.dest_listing(),
        BTreeSet::from([fx.zip.file_name.clone()]),
        "retention (--keep 1) removed the older backup; no partial is left"
    );

    let recorded = fx.recorded().expect("created is recorded in --state-file");
    assert_eq!(recorded.last_result, "created");
    assert_eq!(recorded.last_error, None);
    assert_eq!(
        recorded.last_file.as_deref(),
        Some(fx.zip.file_name.as_str())
    );
    assert_eq!(recorded.last_bytes, Some(fx.zip.bytes.len() as u64));
    assert_eq!(
        recorded.last_fingerprint.as_deref(),
        Some(fx.zip.fp.as_str())
    );
    assert_eq!(
        recorded.last_file_created_at,
        Some(fx.zip.created_at),
        "the file's time is the server's X-Memex-Backup-Created-At"
    );
    let at = recorded.last_success_at.expect("a success time");
    assert!(
        (before..=after).contains(&at),
        "{before} <= {at} <= {after}"
    );

    let seen = wire.seen();
    assert_eq!(seen.len(), 1, "one request: {seen:?}");
    assert_eq!(seen[0].method, "GET");
    assert_eq!(
        seen[0].target, DOWNLOAD_PATH,
        "no query without --if-changed"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn memex_backup_remote_prints_the_local_created_line_exits_0_and_records_created() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let out = memex(remote_args(&fx, &wire.remote(), &[]), Some(TOKEN)).await;
    let line = success_line(&out);

    let file = fx.dest.join(&fx.zip.file_name);
    assert_eq!(keys(&line), BTreeSet::from(CREATED_KEYS), "{line}");
    assert_eq!(
        line,
        json!({
            "result": "created",
            "vault_id": fx.zip.vault_id,
            "file": file.to_str().unwrap(),
            "bytes": fx.zip.bytes.len(),
            "fingerprint": fx.zip.fp,
            "removed": [],
        })
    );
    assert_eq!(fs::read(&file).unwrap(), fx.zip.bytes);
    let recorded = fx.recorded().expect("recorded");
    assert_eq!(recorded.last_result, "created");
    assert_eq!(
        recorded.last_file.as_deref(),
        Some(fx.zip.file_name.as_str())
    );
    assert_eq!(wire.seen().len(), 1);
}

// ---------------------------------------------------------------------------
// AC 2: --if-changed sends the last fingerprint; 204 -> unchanged
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_if_changed_sends_the_last_fingerprint_and_a_204_returns_unchanged_and_records_it()
{
    let fx = Fx::new();
    let last_fp = fx.zip.fp.clone();
    let last_name = fx.seed_history(&last_fp);
    let listing_before = fx.dest_listing();
    let wire = Wire::start(Reply::unchanged(&last_fp)).await;
    let mut opts = fx.options(wire.remote());
    opts.if_changed = true;
    let before = now_ms();
    let outcome = guarded("204", run_with(opts, roomy()))
        .await
        .expect("a 204 is an unchanged backup");
    let after = now_ms();

    let seen = wire.seen();
    assert_eq!(seen.len(), 1, "{seen:?}");
    assert_eq!(seen[0].path(), DOWNLOAD_PATH);
    assert_eq!(
        seen[0].query(),
        vec![(IF_CHANGED_FROM_QUERY.to_string(), last_fp.clone())],
        "if_changed_from is the fingerprint recorded for --dest"
    );

    let line = outcome.to_json();
    assert_eq!(keys(&line), BTreeSet::from(UNCHANGED_KEYS), "{line}");
    assert_eq!(
        line,
        json!({
            "result": "unchanged",
            "vault_id": fx.zip.vault_id,
            "fingerprint": last_fp,
            "last_file": fx.dest.join(&last_name).to_str().unwrap(),
        })
    );
    assert_eq!(fx.dest_listing(), listing_before, "no file is written");

    let recorded = fx.recorded().unwrap();
    assert_eq!(recorded.last_result, "unchanged");
    assert_eq!(recorded.last_file.as_deref(), Some(last_name.as_str()));
    assert_eq!(recorded.last_fingerprint.as_deref(), Some(last_fp.as_str()));
    let at = recorded.last_success_at.unwrap();
    assert!(
        (before..=after).contains(&at),
        "{before} <= {at} <= {after}"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_if_changed_sends_no_query_when_dest_has_no_history_and_never_without_the_flag() {
    // --if-changed, nothing recorded for --dest: no if_changed_from.
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let mut opts = fx.options(wire.remote());
    opts.if_changed = true;
    let outcome = guarded("no history", run_with(opts, roomy()))
        .await
        .unwrap();
    assert_eq!(outcome.to_json()["result"], json!("created"));
    assert_eq!(wire.seen()[0].target, DOWNLOAD_PATH);

    // History recorded for another folder only: still no query.
    let fx = Fx::new();
    let elsewhere = fx.root.join("Other Folder");
    fs::create_dir(&elsewhere).unwrap();
    state::record_created_at(
        &fx.state_file,
        &elsewhere,
        1_600_000_000_000,
        1_600_000_000_000,
        &fx.zip.file_name,
        1,
        "ffee",
    )
    .unwrap();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let mut opts = fx.options(wire.remote());
    opts.if_changed = true;
    guarded("other folder", run_with(opts, roomy()))
        .await
        .unwrap();
    assert_eq!(wire.seen()[0].target, DOWNLOAD_PATH, "{:?}", wire.seen());

    // History for --dest but no --if-changed: no query.
    let fx = Fx::new();
    fx.seed_history("abcdef");
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let outcome = guarded("no flag", run_with(fx.options(wire.remote()), roomy()))
        .await
        .unwrap();
    assert_eq!(outcome.to_json()["result"], json!("created"));
    assert_eq!(wire.seen()[0].target, DOWNLOAD_PATH, "{:?}", wire.seen());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn memex_backup_remote_if_changed_prints_the_local_unchanged_line_and_records_unchanged() {
    let fx = Fx::new();
    let last_fp = fx.zip.fp.clone();
    let last_name = fx.seed_history(&last_fp);
    let wire = Wire::start(Reply::unchanged(&last_fp)).await;
    let out = memex(
        remote_args(&fx, &wire.remote(), &["--if-changed"]),
        Some(TOKEN),
    )
    .await;
    let line = success_line(&out);
    assert_eq!(
        line,
        json!({
            "result": "unchanged",
            "vault_id": fx.zip.vault_id,
            "fingerprint": last_fp,
            "last_file": fx.dest.join(&last_name).to_str().unwrap(),
        })
    );
    assert_eq!(
        wire.seen()[0].query(),
        vec![(IF_CHANGED_FROM_QUERY.to_string(), last_fp)]
    );
    assert_eq!(fx.recorded().unwrap().last_result, "unchanged");
}

// ---------------------------------------------------------------------------
// AC 3: the token comes from MEMEX_ACCESS_TOKEN and goes only in the header
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn memex_backup_remote_without_a_token_exits_1_access_token_missing_before_any_request() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    for (case, token) in [
        ("unset", None),
        ("empty", Some("")),
        ("blank", Some("  \t ")),
    ] {
        let out = memex(remote_args(&fx, &wire.remote(), &[]), token).await;
        assert_eq!(failure_code(&out), "access_token_missing", "{case}");
    }
    assert!(wire.seen().is_empty(), "no request: {:?}", wire.seen());
    assert!(fx.state_bytes().is_none(), "nothing recorded");
    assert!(fx.dest_listing().is_empty(), "nothing written");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn memex_backup_remote_sends_the_token_only_as_a_bearer_header_and_never_prints_or_records_it(
) {
    let fx = Fx::new();

    // A success, then a 401 (whose message the CLI records).
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let ok = memex(remote_args(&fx, &wire.remote(), &[]), Some(TOKEN)).await;
    assert_eq!(success_line(&ok)["result"], json!("created"));
    let denied = Wire::start(Reply::c1(401, &fixture("errors/unauthorized.json"))).await;
    let failed = memex(remote_args(&fx, &denied.remote(), &[]), Some(TOKEN)).await;
    assert_eq!(failure_code(&failed), "unauthorized");

    for (what, seen) in [("200", wire.seen()), ("401", denied.seen())] {
        assert_eq!(seen.len(), 1, "{what}: {seen:?}");
        let req = &seen[0];
        assert_eq!(
            req.header("authorization"),
            Some(format!("Bearer {TOKEN}").as_str()),
            "{what}: the token goes as Authorization: Bearer"
        );
        assert!(
            !req.target.contains(TOKEN),
            "{what}: not in the URL: {}",
            req.target
        );
        for (k, v) in &req.headers {
            assert!(
                k == "authorization" || !v.contains(TOKEN),
                "{what}: the token is only in Authorization, not {k}"
            );
        }
    }
    for out in [&ok, &failed] {
        let text = format!(
            "{}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
        assert!(!text.contains(TOKEN), "never printed: {text}");
    }
    assert_eq!(fx.recorded().unwrap().last_result, "unauthorized");
    for file in all_files(&fx.root) {
        let bytes = fs::read(&file).unwrap();
        assert!(
            find(&bytes, TOKEN.as_bytes()).is_none(),
            "the token is never written to disk: {}",
            file.display()
        );
    }
}

#[test]
fn memex_backup_help_documents_remote_with_the_token_from_memex_access_token_and_no_token_flag() {
    let out = Command::new(env!("CARGO_BIN_EXE_memex"))
        .args(["backup", "--help"])
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(0));
    let help = String::from_utf8(out.stdout).unwrap();
    for flag in ["--remote", "--state-file"] {
        assert!(help.contains(flag), "{flag}: {help}");
    }
    assert!(
        help.contains("MEMEX_ACCESS_TOKEN"),
        "the help says where the token comes from: {help}"
    );
    assert!(!help.contains("--token"), "no flag takes the token: {help}");
}

// ---------------------------------------------------------------------------
// AC 4: the connect timeout -> server_unreachable, nothing recorded
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_against_a_server_that_never_accepts_is_server_unreachable_and_leaves_the_state_file_untouched(
) {
    let fx = Fx::new();
    fx.seed_history("abcdef");
    let state_before = fx.state_bytes();
    let listing_before = fx.dest_listing();
    let (addr, _listener, _held) = blackhole().await;
    let opts = fx.options(format!("http://{addr}/vaults/{VAULT_NAME}"));
    let (code, message) = expect_failure(
        "never accepts",
        guarded(
            "connect timeout",
            run_with(opts, timeouts(SHORT, ROOMY, ROOMY)),
        )
        .await,
    );
    assert_eq!(code, "server_unreachable", "{message}");
    assert_eq!(fx.state_bytes(), state_before, "not recorded");
    assert_eq!(fx.dest_listing(), listing_before, "nothing written");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_against_a_refused_connection_is_server_unreachable_and_records_nothing() {
    let fx = Fx::new();
    let addr = closed_port();
    let opts = fx.options(format!("http://{addr}/vaults/{VAULT_NAME}"));
    let (code, message) =
        expect_failure("refused", guarded("refused", run_with(opts, roomy())).await);
    assert_eq!(code, "server_unreachable", "{message}");
    assert!(fx.state_bytes().is_none(), "not recorded");
    assert!(fx.dest_listing().is_empty());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn memex_backup_remote_unreachable_server_exits_1_server_unreachable() {
    let fx = Fx::new();
    let remote = format!("http://{}/vaults/{VAULT_NAME}", closed_port());
    let out = memex(remote_args(&fx, &remote, &[]), Some(TOKEN)).await;
    assert_eq!(failure_code(&out), "server_unreachable");
    assert!(fx.state_bytes().is_none(), "not recorded");
}

#[test]
fn timeouts_default_to_the_r57_values() {
    assert_eq!(
        Timeouts::default(),
        timeouts(
            Duration::from_secs(10),
            Duration::from_secs(30 * 60),
            Duration::from_secs(60)
        )
    );
}

// ---------------------------------------------------------------------------
// AC 5: header and idle timeouts, a dropped download, a bad zip
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_no_headers_within_the_header_timeout_is_backup_failed_busy_and_recorded() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip).head(Head::Never)).await;
    let (code, message) = expect_failure(
        "headers never come",
        guarded(
            "header timeout",
            run_with(fx.options(wire.remote()), timeouts(ROOMY, SHORT, ROOMY)),
        )
        .await,
    );
    assert_eq!(code, "backup_failed", "{message}");
    assert!(
        message.to_lowercase().contains("busy"),
        "says the server was busy: {message}"
    );
    let recorded = fx.recorded().expect("a header timeout is recorded");
    assert_eq!(recorded.last_result, "backup_failed");
    assert!(
        recorded
            .last_error
            .as_deref()
            .unwrap_or_default()
            .to_lowercase()
            .contains("busy"),
        "{recorded:?}"
    );
    assert!(fx.dest_listing().is_empty(), "nothing written");
    assert_eq!(wire.seen().len(), 1, "the request was made");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_body_stalled_for_the_idle_timeout_is_backup_failed_stopped_recorded_with_no_partial(
) {
    let fx = Fx::new();
    let half = fx.zip.bytes.len() / 2;
    let wire = Wire::start(Reply::zip(&fx.zip).plan(Body::StallAfter(half))).await;
    let (code, message) = expect_failure(
        "body stalls",
        guarded(
            "idle timeout",
            run_with(fx.options(wire.remote()), timeouts(ROOMY, ROOMY, SHORT)),
        )
        .await,
    );
    assert_eq!(code, "backup_failed", "{message}");
    assert!(
        message.to_lowercase().contains("stopped"),
        "says the download stopped: {message}"
    );
    let recorded = fx.recorded().expect("a stalled download is recorded");
    assert_eq!(recorded.last_result, "backup_failed");
    assert!(
        recorded
            .last_error
            .as_deref()
            .unwrap_or_default()
            .to_lowercase()
            .contains("stopped"),
        "{recorded:?}"
    );
    assert!(
        fx.partials().is_empty(),
        "the .partial is deleted: {:?}",
        fx.dest_listing()
    );
    assert!(fx.dest_listing().is_empty(), "nothing left in --dest");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_dropped_download_is_backup_failed_recorded_with_no_partial() {
    let fx = Fx::new();
    let half = fx.zip.bytes.len() / 2;
    let wire = Wire::start(Reply::zip(&fx.zip).plan(Body::DropAfter(half))).await;
    let (code, message) = expect_failure(
        "connection drops",
        guarded("dropped", run_with(fx.options(wire.remote()), roomy())).await,
    );
    assert_eq!(code, "backup_failed", "{message}");
    assert_eq!(
        fx.recorded().expect("recorded").last_result,
        "backup_failed"
    );
    assert!(
        fx.dest_listing().is_empty(),
        "no partial, no file: {:?}",
        fx.dest_listing()
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_body_that_is_not_a_backup_zip_is_backup_failed_recorded_with_no_partial() {
    let fx = Fx::new();
    let wire =
        Wire::start(Reply::zip(&fx.zip).with_body(b"PK\x03\x04 not really a zip".to_vec())).await;
    let (code, message) = expect_failure(
        "bad zip",
        guarded("bad zip", run_with(fx.options(wire.remote()), roomy())).await,
    );
    assert_eq!(code, "backup_failed", "{message}");
    assert_eq!(
        fx.recorded().expect("recorded").last_result,
        "backup_failed"
    );
    assert!(fx.dest_listing().is_empty(), "{:?}", fx.dest_listing());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_slow_build_within_the_header_timeout_and_a_steady_trickle_are_not_timeouts() {
    // The headers come after longer than the idle timeout: idle starts with
    // the body, not with the request.
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip).head(Head::After(Duration::from_millis(900)))).await;
    let outcome = guarded(
        "slow build",
        run_with(
            fx.options(wire.remote()),
            timeouts(ROOMY, ROOMY, Duration::from_millis(200)),
        ),
    )
    .await
    .expect("a build slower than the idle timeout but within the header timeout succeeds");
    assert_eq!(outcome.to_json()["result"], json!("created"));

    // The body takes longer in total than both the header and the idle
    // timeout, but never pauses for the idle timeout: the idle timeout is
    // per gap, and the header timeout ends with the headers.
    let fx = Fx::new();
    let size = fx.zip.bytes.len().div_ceil(8);
    let wire = Wire::start(Reply::zip(&fx.zip).plan(Body::Trickle {
        size,
        gap: Duration::from_millis(200),
    }))
    .await;
    let second = Duration::from_secs(1);
    let outcome = guarded(
        "trickle",
        run_with(fx.options(wire.remote()), timeouts(ROOMY, second, second)),
    )
    .await
    .expect("a body that keeps coming succeeds");
    assert_eq!(outcome.to_json()["result"], json!("created"));
    assert_eq!(
        fs::read(fx.dest.join(&fx.zip.file_name)).unwrap(),
        fx.zip.bytes
    );
}

// ---------------------------------------------------------------------------
// AC 6: HTTP error codes, recorded
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_maps_401_404_and_other_c1_errors_to_their_codes_and_records_them() {
    let cases: [(&str, u16, Value, &str); 5] = [
        (
            "401",
            401,
            fixture("errors/unauthorized.json"),
            "unauthorized",
        ),
        (
            "404 not_found (older memex)",
            404,
            fixture("compat/backup_download_not_found.json"),
            "server_too_old",
        ),
        (
            "404 vault_not_found",
            404,
            fixture("errors/vault_not_found.json"),
            "vault_not_found",
        ),
        (
            "403 agent_token_not_allowed",
            403,
            fixture("errors/agent_token_not_allowed.json"),
            "agent_token_not_allowed",
        ),
        (
            "500 internal",
            500,
            json!({"error": {"code": "internal", "message": "disk on fire"}}),
            "internal",
        ),
    ];
    for (case, status, body, want) in cases {
        let fx = Fx::new();
        let wire = Wire::start(Reply::c1(status, &body)).await;
        let (code, message) = expect_failure(
            case,
            guarded(case, run_with(fx.options(wire.remote()), roomy())).await,
        );
        assert_eq!(code, want, "{case}: {message}");
        let recorded = fx.recorded().unwrap_or_else(|| panic!("{case}: recorded"));
        assert_eq!(recorded.last_result, want, "{case}");
        assert!(
            recorded
                .last_error
                .as_deref()
                .is_some_and(|m| !m.is_empty()),
            "{case}: the message is recorded: {recorded:?}"
        );
        assert!(fx.dest_listing().is_empty(), "{case}: nothing written");
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn memex_backup_remote_server_too_old_exits_1_and_is_recorded() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::c1(
        404,
        &fixture("compat/backup_download_not_found.json"),
    ))
    .await;
    let out = memex(remote_args(&fx, &wire.remote(), &[]), Some(TOKEN)).await;
    assert_eq!(failure_code(&out), "server_too_old");
    assert_eq!(fx.recorded().unwrap().last_result, "server_too_old");
}

// ---------------------------------------------------------------------------
// AC 7: the server-sent name never becomes a path
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_rejects_a_content_disposition_name_that_is_not_a_backup_name_and_writes_nothing_outside_dest(
) {
    // `{valid}` stands for the served backup's own (valid) file name.
    let cases: [(&str, Option<&str>); 6] = [
        (
            "../x.memex.zip",
            Some("attachment; filename=\"../x.memex.zip\""),
        ),
        ("../<valid>", Some("attachment; filename=\"../{valid}\"")),
        ("sub/<valid>", Some("attachment; filename=\"sub/{valid}\"")),
        (
            "partial of <valid>",
            Some("attachment; filename=\".{valid}.partial\""),
        ),
        ("empty", Some("attachment; filename=\"\"")),
        ("no Content-Disposition", None),
    ];
    for (case, template) in cases {
        let fx = Fx::new();
        let root_before = listing(&fx.root);
        let parent_before = listing(fx.root.parent().unwrap());
        let disposition = template.map(|t| t.replace("{valid}", &fx.zip.file_name));
        let reply = Reply::zip(&fx.zip).header("Content-Disposition", disposition.as_deref());
        let wire = Wire::start(reply).await;
        let (code, message) = expect_failure(
            case,
            guarded(case, run_with(fx.options(wire.remote()), roomy())).await,
        );
        assert_eq!(code, "backup_failed", "{case}: {message}");
        assert_eq!(
            fx.recorded()
                .unwrap_or_else(|| panic!("{case}: recorded"))
                .last_result,
            "backup_failed",
            "{case}"
        );
        assert!(
            fx.dest_listing().is_empty(),
            "{case}: {:?}",
            fx.dest_listing()
        );
        assert_eq!(
            listing(&fx.root),
            root_before,
            "{case}: nothing next to --dest"
        );
        let parent_now = listing(fx.root.parent().unwrap());
        let new: Vec<_> = parent_now.difference(&parent_before).collect();
        assert!(
            !new.iter().any(|n| n.contains("memex.zip")),
            "{case}: nothing written above --dest: {new:?}"
        );
        for file in all_files(&fx.root) {
            let name = file.file_name().unwrap().to_string_lossy().into_owned();
            assert!(
                !name.ends_with(".memex.zip") && !name.ends_with(".partial"),
                "{case}: no backup file anywhere: {}",
                file.display()
            );
        }
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_rejects_a_name_whose_vault_id_or_timestamp_differ_from_the_headers() {
    let fx0 = Fx::new();
    let label = fx0.zip.label();
    let z = fx0.zip.clone();
    let hour_earlier = names::file_name(&label, z.created_at - 3_600_000, &z.vault_id);
    let other_vault = names::file_name(&label, z.created_at, OTHER_VAULT_ID);
    let cases: Vec<(&str, Reply)> = vec![
        (
            "name of another vault id",
            Reply::zip(&z).header(
                "Content-Disposition",
                Some(&format!("attachment; filename=\"{other_vault}\"")),
            ),
        ),
        (
            "name an hour before X-Memex-Backup-Created-At",
            Reply::zip(&z).header(
                "Content-Disposition",
                Some(&format!("attachment; filename=\"{hour_earlier}\"")),
            ),
        ),
        (
            "X-Memex-Vault-Id of another vault",
            Reply::zip(&z).header(VAULT_ID_HEADER, Some(OTHER_VAULT_ID)),
        ),
        (
            "X-Memex-Backup-Created-At a day later",
            Reply::zip(&z).header(
                CREATED_AT_HEADER,
                Some(&(z.created_at + 86_400_000).to_string()),
            ),
        ),
        (
            "no X-Memex-Vault-Id",
            Reply::zip(&z).header(VAULT_ID_HEADER, None),
        ),
        (
            "no X-Memex-Backup-Created-At",
            Reply::zip(&z).header(CREATED_AT_HEADER, None),
        ),
        (
            "X-Memex-Backup-Created-At not a number",
            Reply::zip(&z).header(CREATED_AT_HEADER, Some("yesterday")),
        ),
    ];
    for (case, reply) in cases {
        // Every case serves fx0's zip into a fresh destination.
        let fx = Fx::new();
        let wire = Wire::start(reply).await;
        let (code, message) = expect_failure(
            case,
            guarded(case, run_with(fx.options(wire.remote()), roomy())).await,
        );
        assert_eq!(code, "backup_failed", "{case}: {message}");
        assert_eq!(
            fx.recorded()
                .unwrap_or_else(|| panic!("{case}: recorded"))
                .last_result,
            "backup_failed",
            "{case}"
        );
        assert!(
            fx.dest_listing().is_empty(),
            "{case}: {:?}",
            fx.dest_listing()
        );
    }
}

// ---------------------------------------------------------------------------
// AC 8: <state-file>.lock
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_while_the_state_file_lock_is_held_is_backup_in_progress_records_nothing_and_sends_no_request(
) {
    let fx = Fx::new();
    fx.seed_history("abcdef");
    let state_before = fx.state_bytes();
    let listing_before = fx.dest_listing();
    let _held = lock::try_lock_at(&fx.lock_file()).expect("the test holds <state-file>.lock");
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let (code, message) = expect_failure(
        "lock held",
        guarded("lock held", run_with(fx.options(wire.remote()), roomy())).await,
    );
    assert_eq!(code, "backup_in_progress", "{message}");
    assert!(wire.seen().is_empty(), "no request: {:?}", wire.seen());
    assert_eq!(fx.state_bytes(), state_before, "not recorded");
    assert_eq!(fx.dest_listing(), listing_before);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_holds_the_state_file_lock_while_the_server_builds_and_releases_it_after() {
    let fx = Fx::new();
    let gate = Arc::new(Notify::new());
    let wire = Wire::start(Reply::zip(&fx.zip).head(Head::Gate(gate.clone()))).await;
    let mut run = tokio::spawn(run_with(fx.options(wire.remote()), roomy()));
    tokio::select! {
        () = wire.arrived() => {}
        done = &mut run => panic!(
            "the run ended before the server answered: {:?}",
            done.map(|r| r.map(|o| o.to_json()))
        ),
    }

    let err = lock::try_lock_at(&fx.lock_file())
        .expect_err("the run holds <state-file>.lock while it waits for the server");
    assert_eq!(err.code(), "backup_in_progress", "{err}");

    gate.notify_one();
    let outcome = guarded("gated", run)
        .await
        .unwrap()
        .expect("the backup finishes");
    assert_eq!(outcome.to_json()["result"], json!("created"));
    lock::try_lock_at(&fx.lock_file()).expect("released when the run ends");
}

// ---------------------------------------------------------------------------
// AC 9: a bad --remote is invalid_argument (exit 1)
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_rejects_a_malformed_remote_url_as_invalid_argument_before_any_request() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let base = wire.base();
    let host = wire.addr.to_string();
    let cases = [
        "not a url".to_string(),
        format!("ftp://{host}/vaults/{VAULT_NAME}"),
        format!("http://user:pw@{host}/vaults/{VAULT_NAME}"),
        format!("{base}/vaults/{VAULT_NAME}?token={TOKEN}"),
        format!("{base}/vaults/{VAULT_NAME}#frag"),
        format!("{base}/vaults/{VAULT_NAME}/mcp"),
        format!("{base}/vaults/{VAULT_NAME}/"),
        format!("{base}/vaults/{VAULT_NAME}/api/v1/backup/download"),
        format!("{base}/prefix/vaults/{VAULT_NAME}"),
        format!("{base}/vaults/"),
        format!("{base}/vaults/bad.name"),
        base.clone(),
    ];
    for url in cases {
        let (code, message) = expect_failure(
            &url,
            guarded(&url, run_with(fx.options(url.clone()), roomy())).await,
        );
        assert_eq!(code, "invalid_argument", "{url}: {message}");
        assert!(
            !message.contains(TOKEN),
            "{url}: the message never repeats the token"
        );
    }
    assert!(wire.seen().is_empty(), "no request: {:?}", wire.seen());
    assert!(fx.state_bytes().is_none(), "nothing recorded");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn memex_backup_remote_malformed_url_exits_1_invalid_argument_never_2() {
    let fx = Fx::new();
    for url in [
        "not a url",
        "http://127.0.0.1:9/vaults/notes/mcp",
        "ftp://127.0.0.1/vaults/notes",
    ] {
        let out = memex(remote_args(&fx, url, &[]), Some(TOKEN)).await;
        assert_eq!(
            out.status.code(),
            Some(1),
            "a bad --remote is exit 1, not clap's 2 (the app reads 2 as memex too old): {}",
            describe(&out)
        );
        assert_eq!(failure_code(&out), "invalid_argument", "{url}");
    }
    assert!(fx.state_bytes().is_none());
}

// ---------------------------------------------------------------------------
// AC 11: one URL validator for the bridge and backup --remote
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn backup_remote_and_serve_remote_give_the_same_reason_for_the_same_bad_url() {
    let fx = Fx::new();
    // (backup URL, serve URL, the reason both name)
    let cases = [
        (
            "http://user:pw@127.0.0.1:9/vaults/notes",
            "http://user:pw@127.0.0.1:9/vaults/notes/mcp",
            "must not carry credentials",
        ),
        (
            "ftp://127.0.0.1:9/vaults/notes",
            "ftp://127.0.0.1:9/vaults/notes/mcp",
            "must be http or https",
        ),
        (
            "http://127.0.0.1:9/vaults/notes?x=1",
            "http://127.0.0.1:9/vaults/notes/mcp?x=1",
            "must not have a query or fragment",
        ),
    ];
    for (backup_url, serve_url, reason) in cases {
        let (code, message) = expect_failure(
            backup_url,
            guarded(backup_url, run_with(fx.options(backup_url.into()), roomy())).await,
        );
        assert_eq!(code, "invalid_argument", "{backup_url}");
        assert!(
            message.contains(reason),
            "backup --remote {backup_url}: {message}"
        );
        let serve = memex(
            vec!["serve".into(), "--remote".into(), serve_url.into()],
            Some(TOKEN),
        )
        .await;
        assert!(
            String::from_utf8_lossy(&serve.stderr).contains(reason),
            "serve --remote {serve_url}: {}",
            describe(&serve)
        );
    }
}

#[test]
fn bridge_target_delegates_the_url_checks_to_remote_url() {
    let src = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let remote_url = fs::read_to_string(src.join("remote_url.rs"))
        .expect("crates/memex-mcp/src/remote_url.rs holds the --remote URL checks");
    let lib = fs::read_to_string(src.join("lib.rs")).unwrap();
    assert!(lib.contains("pub mod remote_url;"), "lib.rs registers it");
    let bridge = fs::read_to_string(src.join("server/bridge.rs")).unwrap();
    assert!(
        bridge.contains("remote_url::"),
        "bridge::target calls into remote_url"
    );
    for check in [
        "must be http or https",
        "must not carry credentials",
        "must not have a query or fragment",
    ] {
        assert!(remote_url.contains(check), "remote_url.rs checks {check:?}");
        assert!(
            !bridge.contains(check),
            "bridge.rs no longer has its own copy of {check:?}"
        );
    }
}

// ---------------------------------------------------------------------------
// Verify round: contracts the red-mode map left open
// ---------------------------------------------------------------------------

impl Reply {
    /// A plain (not C1) answer: a proxy's page, say.
    fn raw(status: u16, content_type: &str, body: &str) -> Self {
        Reply {
            head: Head::Now,
            status,
            headers: vec![
                ("Content-Type".into(), content_type.into()),
                ("Content-Length".into(), body.len().to_string()),
            ],
            body: body.as_bytes().to_vec(),
            plan: Body::Full,
        }
    }
}

/// `--dest` that is missing or not a folder is
/// `backup_destination_unavailable`, recorded under its key, with no
/// request made.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_dest_that_is_missing_or_not_a_folder_is_backup_destination_unavailable_recorded_with_no_request(
) {
    for case in ["missing", "a file"] {
        let fx = Fx::new();
        let dest = fx.root.join(format!("no such folder ({case})"));
        if case == "a file" {
            fs::write(&dest, b"not a folder").unwrap();
        }
        let wire = Wire::start(Reply::zip(&fx.zip)).await;
        let mut opts = fx.options(wire.remote());
        opts.dest = dest.clone();
        let (code, message) = expect_failure(case, guarded(case, run_with(opts, roomy())).await);
        assert_eq!(code, "backup_destination_unavailable", "{case}: {message}");
        assert!(wire.seen().is_empty(), "{case}: no request");
        let recorded = state::destination_state_at(&fx.state_file, &dest)
            .unwrap_or_else(|| panic!("{case}: recorded"));
        assert_eq!(recorded.last_result, "backup_destination_unavailable");
        assert!(recorded.last_error.is_some_and(|m| !m.is_empty()), "{case}");
        assert_ne!(
            case == "missing",
            dest.exists(),
            "{case}: --dest is not created"
        );
    }
}

/// A 204 for a run that sent no `if_changed_from` has nothing to be
/// unchanged from: `backup_failed`, recorded.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_204_when_no_fingerprint_was_sent_is_backup_failed_and_recorded() {
    for (case, if_changed) in [
        ("no --if-changed", false),
        ("--if-changed, no history", true),
    ] {
        let fx = Fx::new();
        let wire = Wire::start(Reply::unchanged("abc123")).await;
        let mut opts = fx.options(wire.remote());
        opts.if_changed = if_changed;
        let (code, message) = expect_failure(case, guarded(case, run_with(opts, roomy())).await);
        assert_eq!(code, "backup_failed", "{case}: {message}");
        assert!(message.contains("204"), "{case}: names the 204: {message}");
        assert_eq!(wire.seen().len(), 1, "{case}");
        assert_eq!(
            fx.recorded()
                .unwrap_or_else(|| panic!("{case}: recorded"))
                .last_result,
            "backup_failed",
            "{case}"
        );
        assert!(fx.dest_listing().is_empty(), "{case}: nothing written");
    }
}

/// On a 204 the vault id is the server's header when it sends one, and the
/// printed fingerprint is the one this run sent (the recorded one).
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_204_prints_the_header_vault_id_and_the_recorded_fingerprint() {
    let fx = Fx::new();
    let last_fp = fx.zip.fp.clone();
    let last_name = fx.seed_history(&last_fp);
    let reply =
        Reply::unchanged("a-different-fingerprint").header(VAULT_ID_HEADER, Some(OTHER_VAULT_ID));
    let wire = Wire::start(reply).await;
    let mut opts = fx.options(wire.remote());
    opts.if_changed = true;
    let line = guarded("204", run_with(opts, roomy()))
        .await
        .unwrap()
        .to_json();
    assert_eq!(
        line,
        json!({
            "result": "unchanged",
            "vault_id": OTHER_VAULT_ID,
            "fingerprint": last_fp,
            "last_file": fx.dest.join(&last_name).to_str().unwrap(),
        })
    );
    assert_eq!(
        fx.recorded().unwrap().last_fingerprint.as_deref(),
        Some(last_fp.as_str()),
        "the recorded fingerprint is kept"
    );
}

/// A 204 with no vault id header, whose recorded last file is not a backup
/// name, has no vault id to print: `backup_failed`, recorded.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_204_whose_vault_id_is_unknown_is_backup_failed_and_recorded() {
    let fx = Fx::new();
    state::record_created_at(
        &fx.state_file,
        &fx.dest,
        1_600_000_000_500,
        1_600_000_000_000,
        "weird.zip",
        15,
        "fp1",
    )
    .unwrap();
    let wire = Wire::start(Reply::unchanged("fp1")).await;
    let mut opts = fx.options(wire.remote());
    opts.if_changed = true;
    let (code, message) = expect_failure("204", guarded("204", run_with(opts, roomy())).await);
    assert_eq!(code, "backup_failed", "{message}");
    assert!(message.contains("vault id"), "{message}");
    assert_eq!(wire.seen().len(), 1);
    assert_eq!(fx.recorded().unwrap().last_result, "backup_failed");
}

/// History that records no fingerprint (a failed attempt only) sends no
/// `if_changed_from`, even under `--if-changed`.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_if_changed_sends_no_query_when_the_history_has_no_fingerprint() {
    let fx = Fx::new();
    state::record_failure_at(
        &fx.state_file,
        &fx.dest,
        1_600_000_000_500,
        "backup_failed",
        "an earlier failure",
    )
    .unwrap();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let mut opts = fx.options(wire.remote());
    opts.if_changed = true;
    let outcome = guarded("failure-only history", run_with(opts, roomy()))
        .await
        .unwrap();
    assert_eq!(outcome.to_json()["result"], json!("created"));
    assert_eq!(wire.seen()[0].target, DOWNLOAD_PATH, "{:?}", wire.seen());

    // With no fingerprint sent, a 204 is not "unchanged" (nothing to be
    // unchanged from): it fails, rather than printing an empty fingerprint.
    let fx = Fx::new();
    state::record_failure_at(
        &fx.state_file,
        &fx.dest,
        1_600_000_000_500,
        "backup_failed",
        "an earlier failure",
    )
    .unwrap();
    let reply = Reply::unchanged("abc123").header(VAULT_ID_HEADER, Some(OTHER_VAULT_ID));
    let wire = Wire::start(reply).await;
    let mut opts = fx.options(wire.remote());
    opts.if_changed = true;
    let (code, message) = expect_failure("204", guarded("204", run_with(opts, roomy())).await);
    assert_eq!(code, "backup_failed", "{message}");
    assert_eq!(fx.recorded().unwrap().last_result, "backup_failed");
}

/// Answers that are not 200, 204 or a C1 error body: a proxy's 502, a
/// redirect (never followed), a C1 body with an empty message, an error body
/// over the 64 KiB read cap, and an error body that stalls. All
/// `backup_failed` (or the body's own code), recorded, and none hang.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_other_answers_are_recorded_and_never_followed_or_hung_on() {
    let padded = format!(
        "{{\"error\":{{\"code\":\"internal\",\"message\":\"{}\"}}}}",
        "x".repeat(200 * 1024)
    );
    let redirect = {
        let mut r = Reply::raw(302, "text/plain", "");
        r.headers
            .push(("Location".into(), "/vaults/notes/elsewhere".into()));
        r
    };
    let cases: Vec<(&str, Reply, &str, &str)> = vec![
        (
            "502 from a proxy",
            Reply::raw(502, "text/html", "<html>bad gateway</html>"),
            "backup_failed",
            "502",
        ),
        ("302 redirect", redirect, "backup_failed", "302"),
        (
            "C1 body with an empty message",
            Reply::c1(500, &json!({"error": {"code": "internal", "message": ""}})),
            "internal",
            "500",
        ),
        (
            "error body over the 64 KiB cap",
            Reply::raw(500, "application/json", &padded),
            "backup_failed",
            "500",
        ),
        (
            "error body that stalls",
            Reply::c1(
                500,
                &json!({"error": {"code": "internal", "message": "disk"}}),
            )
            .plan(Body::StallAfter(5)),
            "backup_failed",
            "500",
        ),
    ];
    for (case, reply, want, status) in cases {
        let fx = Fx::new();
        let wire = Wire::start(reply).await;
        let (code, message) = expect_failure(
            case,
            guarded(
                case,
                run_with(fx.options(wire.remote()), timeouts(ROOMY, ROOMY, SHORT)),
            )
            .await,
        );
        assert_eq!(code, want, "{case}: {message}");
        assert!(
            message.contains(status),
            "{case}: names the status: {message}"
        );
        assert_eq!(wire.seen().len(), 1, "{case}: no redirect followed");
        assert_eq!(
            fx.recorded()
                .unwrap_or_else(|| panic!("{case}: recorded"))
                .last_result,
            want,
            "{case}"
        );
        assert!(fx.dest_listing().is_empty(), "{case}: nothing written");
    }
}

/// How an answer's status and C1 body choose the code: the status decides
/// `unauthorized`, and `not_found` is `server_too_old` on a 404 only;
/// another code is kept.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_chooses_the_code_from_the_status_and_the_c1_body_together() {
    let c1_not_found = fixture("compat/backup_download_not_found.json");
    let cases: Vec<(&str, Reply, &str, &[&str])> = vec![
        (
            "401 with a plain body is still unauthorized",
            Reply::raw(401, "text/plain", "no"),
            "unauthorized",
            &["MEMEX_ACCESS_TOKEN"],
        ),
        (
            "not_found on a 403 is not server_too_old",
            Reply::c1(403, &c1_not_found),
            "not_found",
            &[],
        ),
        (
            "another 404 code keeps its code",
            Reply::c1(
                404,
                &json!({"error": {"code": "note_not_found", "message": "no such note"}}),
            ),
            "note_not_found",
            &["no such note"],
        ),
        (
            "404 with a plain body is backup_failed",
            Reply::raw(404, "text/html", "<html>nope</html>"),
            "backup_failed",
            &["404"],
        ),
        (
            "vault_not_found names the vault",
            Reply::c1(404, &fixture("errors/vault_not_found.json")),
            "vault_not_found",
            &[VAULT_NAME],
        ),
        (
            "server_too_old says to update",
            Reply::c1(404, &c1_not_found),
            "server_too_old",
            &["update"],
        ),
    ];
    for (case, reply, want, words) in cases {
        let fx = Fx::new();
        let wire = Wire::start(reply).await;
        let (code, message) = expect_failure(
            case,
            guarded(case, run_with(fx.options(wire.remote()), roomy())).await,
        );
        assert_eq!(code, want, "{case}: {message}");
        for word in words {
            assert!(message.contains(word), "{case}: {word:?} in {message}");
        }
        assert!(!message.contains(TOKEN), "{case}: never the token");
        assert_eq!(fx.recorded().unwrap().last_result, want, "{case}");
    }
}

/// A connection that ends after connecting but before any header is a
/// failed download (`backup_failed`, recorded), not `server_unreachable`.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_connection_closed_before_the_headers_is_backup_failed_and_recorded() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip).head(Head::Close)).await;
    let (code, message) = expect_failure(
        "closed",
        guarded("closed", run_with(fx.options(wire.remote()), roomy())).await,
    );
    assert_eq!(code, "backup_failed", "{message}");
    assert_eq!(wire.seen().len(), 1, "the request was made");
    assert_eq!(fx.recorded().unwrap().last_result, "backup_failed");
    assert!(fx.dest_listing().is_empty());
}

/// An access token that cannot be a header value is `invalid_argument`
/// before any request, and its text is never repeated.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_token_that_is_not_a_header_value_is_invalid_argument_without_echoing_it() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip)).await;
    let mut opts = fx.options(wire.remote());
    opts.token = "line-one\nline-two".into();
    let (code, message) = expect_failure("token", guarded("token", run_with(opts, roomy())).await);
    assert_eq!(code, "invalid_argument", "{message}");
    assert!(message.contains("MEMEX_ACCESS_TOKEN"), "{message}");
    assert!(!message.contains("line-one"), "{message}");
    assert!(wire.seen().is_empty());
    assert!(fx.state_bytes().is_none());
}

/// Content-Disposition forms the served name may arrive in.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_reads_the_served_name_from_unquoted_and_upper_case_filename_params() {
    for (case, template) in [
        ("unquoted", "attachment; filename={name}"),
        ("upper-case key", "attachment; FILENAME=\"{name}\""),
        (
            "more params after",
            "attachment; filename=\"{name}\"; size=1",
        ),
        ("spaces around =", "attachment;  filename = \"{name}\""),
    ] {
        let fx = Fx::new();
        let disposition = template.replace("{name}", &fx.zip.file_name);
        let reply = Reply::zip(&fx.zip).header("Content-Disposition", Some(&disposition));
        let wire = Wire::start(reply).await;
        let outcome = guarded(case, run_with(fx.options(wire.remote()), roomy()))
            .await
            .unwrap_or_else(|e| panic!("{case}: {e:#}"));
        assert_eq!(outcome.to_json()["result"], json!("created"), "{case}");
        assert_eq!(
            fx.dest_listing(),
            BTreeSet::from([fx.zip.file_name.clone()]),
            "{case}"
        );
    }
}

/// A 200 that lacks the fingerprint header, names no `filename` or has an
/// out-of-range creation time fails `backup_failed` (recorded, nothing
/// written, no panic).
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_a_200_missing_its_fingerprint_or_with_an_unreadable_filename_or_time_is_backup_failed(
) {
    let z = Fx::new().zip.clone();
    let cases: Vec<(&str, Reply)> = vec![
        (
            "no fingerprint",
            Reply::zip(&z).header(FINGERPRINT_HEADER, None),
        ),
        (
            "blank fingerprint",
            Reply::zip(&z).header(FINGERPRINT_HEADER, Some("  ")),
        ),
        (
            "filename* only",
            Reply::zip(&z).header(
                "Content-Disposition",
                Some("attachment; filename*=UTF-8''x.memex.zip"),
            ),
        ),
        (
            "creation time out of range",
            Reply::zip(&z).header(CREATED_AT_HEADER, Some(&i64::MAX.to_string())),
        ),
        (
            "negative creation time",
            Reply::zip(&z).header(CREATED_AT_HEADER, Some("-1")),
        ),
    ];
    for (case, reply) in cases {
        let fx = Fx::new();
        let wire = Wire::start(reply).await;
        let (code, message) = expect_failure(
            case,
            guarded(case, run_with(fx.options(wire.remote()), roomy())).await,
        );
        assert_eq!(code, "backup_failed", "{case}: {message}");
        assert_eq!(
            fx.recorded()
                .unwrap_or_else(|| panic!("{case}: recorded"))
                .last_result,
            "backup_failed",
            "{case}"
        );
        assert!(fx.dest_listing().is_empty(), "{case}");
    }
}

/// The timeout in the message is as configured: whole seconds, or
/// milliseconds when it is not a whole number of seconds.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn run_with_names_the_header_and_idle_timeouts_in_whole_seconds_or_milliseconds() {
    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip).head(Head::Never)).await;
    let (_, headers) = expect_failure(
        "headers",
        guarded(
            "headers",
            run_with(
                fx.options(wire.remote()),
                timeouts(ROOMY, Duration::from_secs(1), ROOMY),
            ),
        )
        .await,
    );
    assert!(headers.contains("within 1 s"), "{headers}");

    let fx = Fx::new();
    let wire = Wire::start(Reply::zip(&fx.zip).plan(Body::StallAfter(100))).await;
    let (_, idle) = expect_failure(
        "idle",
        guarded(
            "idle",
            run_with(
                fx.options(wire.remote()),
                timeouts(ROOMY, ROOMY, Duration::from_millis(1500)),
            ),
        )
        .await,
    );
    assert!(idle.contains("for 1500 ms"), "{idle}");
}

/// The one `--remote` URL check, both shapes (R57; D11).
#[test]
fn remote_url_accepts_exactly_the_vault_shapes_and_never_echoes_the_url() {
    use memex_mcp::remote_url::{check_mcp, check_vault};

    let long = "a".repeat(64);
    let ok = check_vault("http://127.0.0.1:7878/vaults/my_notes-2").unwrap();
    assert_eq!(ok.vault, "my_notes-2");
    assert_eq!(ok.origin, "http://127.0.0.1:7878");
    assert_eq!(
        ok.endpoint("api/v1/backup/download").as_str(),
        "http://127.0.0.1:7878/vaults/my_notes-2/api/v1/backup/download"
    );
    let secure = check_vault("https://nas.example/vaults/notes").unwrap();
    assert_eq!(secure.origin, "https://nas.example");
    assert_eq!(
        secure.endpoint("api/v1/info").as_str(),
        "https://nas.example/vaults/notes/api/v1/info"
    );
    assert_eq!(
        check_vault(&format!("http://h/vaults/{long}"))
            .unwrap()
            .vault,
        long
    );
    let mcp = check_mcp("http://127.0.0.1:7878/vaults/notes/mcp").unwrap();
    assert_eq!(mcp.vault, "notes");
    assert_eq!(mcp.url.path(), "/vaults/notes/mcp");
    assert_eq!(
        mcp.endpoint("api/v1/info").as_str(),
        "http://127.0.0.1:7878/vaults/notes/api/v1/info"
    );

    for bad in [
        "",
        "nas/vaults/notes",
        "file:///vaults/notes",
        "ftp://h/vaults/notes",
        "http://h/vaults/notes/mcp",
        "http://h/vaults/",
        "http://h/vaults",
        "http://h/vaults/notes/",
        "http://h/prefix/vaults/notes",
        "http://h/vaults/a/b",
        "http://h/vaults/no%20way",
        "http://h/vaults/not.ok",
        "http://u:secret-pw@h/vaults/notes",
        "http://secret-user@h/vaults/notes",
        "http://h/vaults/notes#frag",
        "http://h/vaults/notes?x=secret-q",
        "http://h/",
        &format!("http://h/vaults/{}", "a".repeat(65)),
    ] {
        let err = check_vault(bad).expect_err(bad);
        assert!(!err.is_empty(), "{bad}");
        assert!(
            !err.contains("secret"),
            "{bad}: never echoes the URL: {err}"
        );
    }
    for bad in [
        "http://h/vaults/notes",
        "http://h/vaults/notes/mcp/",
        "http://h/vaults//mcp",
        "http://h/vaults/notes/api",
        "http://u:secret-pw@h/vaults/notes/mcp",
    ] {
        let err = check_mcp(bad).expect_err(bad);
        assert!(!err.contains("secret"), "{bad}: {err}");
    }
    // The shape named in a message is the shape checked.
    assert!(check_vault("http://h/x")
        .unwrap_err()
        .contains("/vaults/<name>"));
    assert!(check_mcp("http://h/x")
        .unwrap_err()
        .contains("/vaults/<name>/mcp"));
}
