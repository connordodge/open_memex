//! WI #205 (R4): the vault server's agent token (Spec #197 R60–R63, R70;
//! TD9, TD10; rulings D12, D23, P3).
//!
//! - AC 1: `MEMEX_AGENT_TOKEN`, else `<root>/.memex/agent-token`, generated
//!   on first start (0600, 256 bits hex, only its path printed) and reused.
//! - AC 2: an empty agent token, or one equal to the access token, is a
//!   start-up error with no file written.
//! - AC 3, 4: the agent token is accepted only on `/vaults/{name}/mcp` (any
//!   method; non-POST is the MCP router's 405) and `GET
//!   /vaults/{name}/api/v1/info`; everything else, the fallback included,
//!   is 403 `agent_token_not_allowed`.
//! - AC 5: one test per refused route.
//! - AC 6: an unknown token stays 401; the access token works everywhere.
//! - AC 7: `GET /api/v1/agent-token` (access token only), `no-store`.
//! - AC 8: neither token reaches `server.log`, stderr or an error body.
//! - AC 9: a v0.7.x `memex serve --remote` bridge given the agent token.
//!
//! In-process servers use [`TestServer::start_with`] and
//! `ServerConfig::with_agent_token`; the token-source tests drive the built
//! `memex` binary with both token variables set on the child only.

#[path = "support/server.rs"]
mod server;
#[path = "support/tool_names.rs"]
mod tool_names;

use std::io::{BufRead, BufReader, Write};
use std::net::SocketAddr;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError};
use std::time::{Duration, Instant};

use memex_mcp::server::token::{
    agent_token_path, resolve, resolve_agent, resolve_both, token_path, AGENT_TOKEN_ENV,
};
use regex::Regex;
use reqwest::Method;
use serde_json::{json, Value};
use tempfile::TempDir;

use server::{
    assert_wrong_method_is_c1_405_at, client, make_vault, raw_request, server_logs, wait_for_logs,
    Finished, Reply, ServeChild, ServeCommand, TestServer, ANY_PORT, TEST_TOKEN, TOKEN_ENV, WAIT,
};
use tool_names::TOOL_COUNT;

/// The agent token every in-process server in this file accepts.
const AGENT: &str = "wi205-agent-token-6b1e9c4f2a7d3e8b5c0f9a1d6e2b7c4a";

/// A token neither server token is.
const WRONG: &str = "wi205-unknown-token-0f1e2d3c4b5a69788796a5b4c3d2e1f0";

/// The vault every in-process server serves.
const VAULT: &str = "x";

/// What an MCP streamable-HTTP client must accept on a POST.
const ACCEPT: &str = "application/json, text/event-stream";

/// How long a `memex serve` start-up failure may take.
const LIMIT: Duration = Duration::from_secs(30);

fn bearer(token: &str) -> String {
    format!("Bearer {token}")
}

// ---------------------------------------------------------------------------
// In-process server
// ---------------------------------------------------------------------------

/// A server accepting [`TEST_TOKEN`] (access) and [`AGENT`] (agent), with
/// the vault [`VAULT`].
async fn agent_server() -> TestServer {
    let root = tempfile::tempdir().expect("temp vault root");
    make_vault(root.path(), VAULT);
    TestServer::start_with(root, |c| c.with_agent_token(AGENT)).await
}

/// `method path` with `Authorization: <authorization>` (if any) and a JSON
/// `body` (if any).
async fn send(
    srv: &TestServer,
    method: Method,
    path: &str,
    authorization: Option<&str>,
    body: Option<&Value>,
) -> Reply {
    let mut req = client().request(method, srv.url(path));
    if let Some(value) = authorization {
        req = req.header("authorization", value);
    }
    if let Some(body) = body {
        req = req.json(body);
    }
    Reply::read(req.send().await.expect("send")).await
}

/// One JSON-RPC POST to `/vaults/<vault>/mcp` with `token`.
async fn mcp_post(srv: &TestServer, vault: &str, token: &str, msg: &Value) -> Reply {
    let resp = client()
        .post(srv.url(&format!("/vaults/{vault}/mcp")))
        .header("content-type", "application/json")
        .header("accept", ACCEPT)
        .header("authorization", bearer(token))
        .body(msg.to_string())
        .send()
        .await
        .expect("send MCP POST");
    Reply::read(resp).await
}

/// `method path` exactly as written (no `..` or `%XX` normalization), over a
/// bare socket, with `Authorization: Bearer <token>`.
async fn raw(srv: &TestServer, method: &str, path: &str, token: &str) -> Reply {
    let head = format!(
        "{method} {path} HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer {token}\r\n\
         Content-Length: 0\r\nConnection: close\r\n"
    );
    raw_request(srv.addr(), &head, b"").await
}

/// No body or header value of `r` holds either server token.
fn assert_no_token_in(r: &Reply, what: &str) {
    for token in [AGENT, TEST_TOKEN] {
        assert!(
            !r.body.contains(token),
            "{what}: the body never holds a token: {}",
            r.body
        );
        for (k, v) in &r.headers {
            assert!(!v.contains(token), "{what}: header {k} never holds a token");
        }
    }
}

/// `r` is R61's refusal: 403, a JSON C1 `agent_token_not_allowed` body, no
/// token in it.
fn assert_refused(r: &Reply, what: &str) {
    assert_eq!(r.status, 403, "{what}: 403, got body {:?}", r.body);
    assert!(
        r.header("content-type")
            .is_some_and(|ct| ct.starts_with("application/json")),
        "{what}: a JSON C1 body, got {:?}",
        r.header("content-type")
    );
    assert_eq!(r.c1_code(), "agent_token_not_allowed", "{what}");
    assert_no_token_in(r, what);
}

fn initialize(id: i64) -> Value {
    json!({
        "jsonrpc": "2.0", "id": id, "method": "initialize",
        "params": {
            "protocolVersion": "2025-03-26",
            "capabilities": {},
            "clientInfo": { "name": "wi205", "version": "0" },
        },
    })
}

fn rpc(id: i64, method: &str, params: Value) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })
}

/// The `result` of a JSON-RPC success response; panics otherwise.
fn result_of(resp: &Value) -> Value {
    assert!(
        resp.get("error").is_none() && resp["result"].is_object(),
        "a JSON-RPC result: {resp}"
    );
    resp["result"].clone()
}

/// A tool's JSON payload (one text content holding JSON).
fn tool_payload(result: &Value) -> Value {
    let text = result["content"][0]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("a text content: {result}"));
    serde_json::from_str(text).unwrap_or_else(|e| panic!("tool text is not JSON ({e}): {text}"))
}

/// Creates a note in [`VAULT`] with the access token; returns its id.
async fn add_note(srv: &TestServer) -> String {
    let r = send(
        srv,
        Method::POST,
        &format!("/vaults/{VAULT}/api/v1/notes"),
        Some(&srv.bearer()),
        Some(&json!({ "title": "Person's note", "content_md": "Written by the person." })),
    )
    .await;
    assert_eq!(
        r.status, 201,
        "add a note with the access token: {}",
        r.body
    );
    r.json()["note_id"].as_str().expect("note_id").to_string()
}

/// The note as `GET /notes/{id}` answers it with the access token.
async fn note(srv: &TestServer, id: &str) -> Value {
    let r = send(
        srv,
        Method::GET,
        &format!("/vaults/{VAULT}/api/v1/notes/{id}"),
        Some(&srv.bearer()),
        None,
    )
    .await;
    assert_eq!(r.status, 200, "read the note: {}", r.body);
    r.json()
}

// ---------------------------------------------------------------------------
// The built binary
// ---------------------------------------------------------------------------

/// `memex serve --root <root> --listen 127.0.0.1:0` with neither token
/// variable inherited.
fn serve(root: &Path) -> ServeCommand {
    ServeCommand::new(&["--root", root.to_str().unwrap(), "--listen", ANY_PORT])
        .env_remove(AGENT_TOKEN_ENV)
}

async fn started(cmd: ServeCommand) -> (ServeChild, SocketAddr) {
    let mut child = cmd.spawn();
    let addr = child.ready().await;
    (child, addr)
}

fn agent_file(root: &Path) -> PathBuf {
    root.join(".memex").join("agent-token")
}

fn write_agent_file(root: &Path, contents: &str) {
    std::fs::create_dir_all(root.join(".memex")).unwrap();
    std::fs::write(agent_file(root), contents).unwrap();
}

fn write_access_file(root: &Path, contents: &str) {
    std::fs::create_dir_all(root.join(".memex")).unwrap();
    std::fs::write(token_path(root), contents).unwrap();
}

fn is_lower_hex_64(token: &str) -> bool {
    token.len() == 64
        && token
            .chars()
            .all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c))
}

/// The token in a generated `<root>/.memex/agent-token`, after checking the
/// file is 0600 and holds 256 bits as 64 lower-case hex characters.
fn read_generated_agent_token(root: &Path) -> String {
    let path = agent_file(root);
    let mode = std::fs::metadata(&path)
        .unwrap_or_else(|e| panic!("the agent token file {} exists: {e}", path.display()))
        .permissions()
        .mode();
    assert_eq!(
        mode & 0o777,
        0o600,
        "agent token file mode 0600, got {mode:o}"
    );
    let token = std::fs::read_to_string(&path).unwrap().trim().to_string();
    assert!(
        is_lower_hex_64(&token),
        "256 random bits as 64 lower-case hex chars, got {} chars",
        token.len()
    );
    token
}

/// Every absolute `<…>/.memex/agent-token` path printed in `stderr`.
fn printed_agent_paths(stderr: &str) -> Vec<String> {
    Regex::new(r"(/[^\s'`]*?/\.memex/agent-token)")
        .unwrap()
        .captures_iter(stderr)
        .map(|c| c[1].to_string())
        .collect()
}

async fn status_at(addr: SocketAddr, method: Method, path: &str, token: &str) -> u16 {
    let r = client()
        .request(method, format!("http://{addr}{path}"))
        .header("authorization", bearer(token))
        .send()
        .await
        .expect("send");
    r.status().as_u16()
}

/// The one C1 line of a `memex serve` run that failed at start-up: its
/// `(code, message)`.
fn startup_error(out: &Finished, what: &str) -> (String, String) {
    assert_eq!(out.code, Some(1), "{what}: exit 1\n{}", out.describe());
    let lines = out.stderr_lines();
    assert_eq!(
        lines.len(),
        1,
        "{what}: exactly one stderr line\n{}",
        out.describe()
    );
    let v: Value = serde_json::from_str(lines[0])
        .unwrap_or_else(|e| panic!("{what}: stderr is C1 JSON ({e})\n{}", out.describe()));
    (
        v["error"]["code"].as_str().unwrap_or_default().to_string(),
        v["error"]["message"]
            .as_str()
            .unwrap_or_default()
            .to_string(),
    )
}

/// The `WARN` lines of the server log once the start-up line is written.
async fn startup_warn_lines(root: &Path) -> Vec<String> {
    let logs = wait_for_logs(root, |l| l.contains("vault server started")).await;
    logs.lines()
        .filter(|l| l.contains(" WARN "))
        .map(str::to_string)
        .collect()
}

/// The sorted entry names in `<root>/.memex/` (empty when it is missing).
fn memex_entries(root: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(root.join(".memex"))
        .map(|entries| {
            entries
                .filter_map(|e| e.ok())
                .map(|e| e.file_name().to_string_lossy().into_owned())
                .collect()
        })
        .unwrap_or_default();
    names.sort();
    names
}

// ---------- AC 1: resolution and generation ----------

#[test]
fn agent_token_path_is_the_agent_token_file_under_root_memex() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join(format!("root-{}", std::process::id()));
    assert_eq!(
        agent_token_path(&root),
        root.join(".memex").join("agent-token")
    );
    assert_ne!(
        agent_token_path(&root),
        token_path(&root),
        "the agent token has its own file"
    );
    assert_eq!(AGENT_TOKEN_ENV, "MEMEX_AGENT_TOKEN");
}

#[test]
fn resolve_agent_generates_a_0600_hex_file_once_and_then_reuses_it() {
    let dir = tempfile::tempdir().unwrap();
    let mut seen = std::collections::BTreeSet::new();
    for i in 0..8 {
        let root = dir.path().join(format!("root-{i}"));
        std::fs::create_dir(&root).unwrap();
        let resolved = resolve_agent(&root, None).expect("generate an agent token");
        assert!(
            is_lower_hex_64(&resolved.token),
            "256 random bits as 64 lower-case hex chars, got {:?} chars",
            resolved.token.len()
        );
        assert_eq!(
            resolved.generated.as_deref(),
            Some(agent_file(&root).as_path()),
            "the generated agent token file is reported"
        );
        let on_disk = std::fs::read_to_string(agent_file(&root)).unwrap();
        assert_eq!(on_disk.trim(), resolved.token, "the file holds the token");
        let mode = std::fs::metadata(agent_file(&root))
            .unwrap()
            .permissions()
            .mode();
        assert_eq!(mode & 0o777, 0o600, "mode 0600, got {mode:o}");
        assert_eq!(
            memex_entries(&root),
            vec!["agent-token".to_string()],
            "only the agent token file is written: no temp file, no access-token"
        );
        assert!(
            seen.insert(resolved.token.clone()),
            "a fresh token per root"
        );

        let again = resolve_agent(&root, None).expect("read the agent token file");
        assert_eq!(again.token, resolved.token, "the file is reused");
        assert!(
            again.generated.is_none(),
            "an existing file is not reported"
        );
        assert_eq!(
            std::fs::read_to_string(agent_file(&root)).unwrap(),
            on_disk,
            "an existing file is never rewritten"
        );
    }
}

#[test]
fn resolve_agent_prefers_the_env_trimmed_and_creates_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let resolved = resolve_agent(dir.path(), Some(" \twi205-env-agent-5a4b\n".into())).unwrap();
    assert_eq!(resolved.token, "wi205-env-agent-5a4b");
    assert!(resolved.generated.is_none());
    assert!(
        !dir.path().join(".memex").exists(),
        "an env agent token creates nothing under the root"
    );

    // The env wins over an existing file, which is left as it was.
    write_agent_file(dir.path(), "wi205-file-agent-3c2d\n");
    let resolved = resolve_agent(dir.path(), Some("wi205-env-agent-9e8f".into())).unwrap();
    assert_eq!(resolved.token, "wi205-env-agent-9e8f");
    assert_eq!(
        std::fs::read_to_string(agent_file(dir.path())).unwrap(),
        "wi205-file-agent-3c2d\n"
    );

    // With no env the file is read, trimmed.
    let resolved = resolve_agent(dir.path(), None).unwrap();
    assert_eq!(resolved.token, "wi205-file-agent-3c2d");
    assert!(resolved.generated.is_none());
}

#[test]
fn resolve_agent_and_resolve_keep_separate_files_and_tokens() {
    let dir = tempfile::tempdir().unwrap();
    let access = resolve(dir.path(), None).expect("generate the access token");
    let agent = resolve_agent(dir.path(), None).expect("generate the agent token");
    assert!(is_lower_hex_64(&agent.token), "{} chars", agent.token.len());
    assert_ne!(agent.token, access.token, "two independent random tokens");
    assert_eq!(
        memex_entries(dir.path()),
        vec!["access-token".to_string(), "agent-token".to_string()]
    );
    assert_eq!(resolve(dir.path(), None).unwrap().token, access.token);
    assert_eq!(resolve_agent(dir.path(), None).unwrap().token, agent.token);
    assert_eq!(
        std::fs::read_to_string(token_path(dir.path()))
            .unwrap()
            .trim(),
        access.token,
        "generating the agent token leaves the access token file alone"
    );
}

#[test]
fn concurrent_agent_token_resolutions_agree_on_one_token() {
    const THREADS: usize = 8;
    for trial in 0..50 {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().to_path_buf();
        let barrier = std::sync::Arc::new(std::sync::Barrier::new(THREADS));
        let handles: Vec<_> = (0..THREADS)
            .map(|_| {
                let root = root.clone();
                let barrier = barrier.clone();
                std::thread::spawn(move || {
                    barrier.wait();
                    resolve_agent(&root, None)
                        .map(|r| (r.token, r.generated.is_some()))
                        .map_err(|e| format!("{e:#}"))
                })
            })
            .collect();
        let results: Vec<_> = handles.into_iter().map(|h| h.join().unwrap()).collect();
        let on_disk = std::fs::read_to_string(agent_file(&root))
            .unwrap_or_else(|e| panic!("trial {trial}: the agent token file exists: {e}"))
            .trim()
            .to_string();
        let mut generated = 0;
        for result in &results {
            let (token, was_generated) = result
                .as_ref()
                .unwrap_or_else(|e| panic!("trial {trial}: every racer gets a token: {e}"));
            assert_eq!(token, &on_disk, "trial {trial}: every racer uses the file");
            generated += usize::from(*was_generated);
        }
        assert_eq!(generated, 1, "trial {trial}: exactly one racer generates");
        assert_eq!(
            memex_entries(&root),
            vec!["agent-token".to_string()],
            "trial {trial}: no temp file is left after a race"
        );
    }
}

#[test]
fn resolve_agent_never_writes_through_a_symlink_at_the_agent_token_path() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("root");
    std::fs::create_dir_all(root.join(".memex")).unwrap();
    let target = dir.path().join("elsewhere").join("stolen-agent-token");
    std::fs::create_dir_all(target.parent().unwrap()).unwrap();
    std::os::unix::fs::symlink(&target, agent_file(&root)).unwrap();

    assert!(
        resolve_agent(&root, None).is_err(),
        "an unreadable pre-existing agent token path is an error"
    );
    assert!(
        !target.exists(),
        "the token is never written through a symlink"
    );
    assert!(
        std::fs::symlink_metadata(agent_file(&root))
            .unwrap()
            .file_type()
            .is_symlink(),
        "the pre-existing path is left as it was"
    );
}

#[tokio::test]
async fn first_start_generates_a_0600_agent_token_file_and_prints_only_its_path() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("root");
    std::fs::create_dir(&root).unwrap();
    make_vault(&root, VAULT);
    let access = "wi205-first-start-access-7c6b5a4d";
    let (child, addr) = started(serve(&root).env(TOKEN_ENV, access)).await;

    let token = read_generated_agent_token(&root);
    assert_ne!(token, access);
    let stderr = child.stderr();
    assert_eq!(
        stderr.matches("agent-token").count(),
        1,
        "the agent token file is named exactly once: {stderr}"
    );
    let printed = printed_agent_paths(&stderr);
    assert_eq!(printed.len(), 1, "one absolute path printed: {stderr}");
    assert!(Path::new(&printed[0]).is_absolute(), "{}", printed[0]);
    assert_eq!(
        Path::new(&printed[0]).canonicalize().unwrap(),
        agent_file(&root).canonicalize().unwrap(),
        "the printed path is the agent token file"
    );
    assert!(
        !stderr.contains(&token),
        "the token is never printed: {stderr}"
    );
    assert!(!child.stdout().contains(&token), "nor on stdout");

    let info = format!("/vaults/{VAULT}/api/v1/info");
    assert_eq!(status_at(addr, Method::GET, &info, &token).await, 200);
    assert_eq!(
        status_at(addr, Method::GET, "/api/v1/vaults", &token).await,
        403
    );
    let logs = wait_for_logs(&root, |l| l.contains("/api/v1/vaults")).await;
    assert!(!logs.contains(&token), "the agent token is never logged");
}

#[tokio::test]
async fn a_second_start_reuses_the_agent_token_file_without_printing_it() {
    let dir = tempfile::tempdir().unwrap();
    make_vault(dir.path(), VAULT);
    let access = "wi205-restart-access-2b3c4d5e";
    let (child, _addr) = started(serve(dir.path()).env(TOKEN_ENV, access)).await;
    let token = read_generated_agent_token(dir.path());
    let bytes = std::fs::read(agent_file(dir.path())).unwrap();
    drop(child);

    let (child, addr) = started(serve(dir.path()).env(TOKEN_ENV, access)).await;
    assert_eq!(
        std::fs::read(agent_file(dir.path())).unwrap(),
        bytes,
        "an existing agent token file is never rewritten"
    );
    let stderr = child.stderr();
    assert!(
        !stderr.contains("agent-token"),
        "an existing file's path is not printed again: {stderr}"
    );
    assert!(!stderr.contains(&token));
    let info = format!("/vaults/{VAULT}/api/v1/info");
    assert_eq!(status_at(addr, Method::GET, &info, &token).await, 200);
}

#[tokio::test]
async fn memex_agent_token_wins_over_the_agent_token_file() {
    let dir = tempfile::tempdir().unwrap();
    make_vault(dir.path(), VAULT);
    write_agent_file(dir.path(), "wi205-file-agent-4c1d2e3f\n");
    let cmd = serve(dir.path())
        .env(TOKEN_ENV, "wi205-env-access-8a7b6c5d")
        .env(AGENT_TOKEN_ENV, "  wi205-env-agent-7a6b5c4d\n");
    let (child, addr) = started(cmd).await;
    let info = format!("/vaults/{VAULT}/api/v1/info");
    assert_eq!(
        status_at(addr, Method::GET, &info, "wi205-env-agent-7a6b5c4d").await,
        200,
        "the env agent token, trimmed, is the agent token"
    );
    assert_eq!(
        status_at(addr, Method::GET, &info, "wi205-file-agent-4c1d2e3f").await,
        401,
        "the file's token is not"
    );
    assert_eq!(
        std::fs::read_to_string(agent_file(dir.path())).unwrap(),
        "wi205-file-agent-4c1d2e3f\n",
        "the file is left as it was"
    );
    drop(child);

    // An env agent token with no file writes none.
    let dir = tempfile::tempdir().unwrap();
    make_vault(dir.path(), VAULT);
    let cmd = serve(dir.path())
        .env(TOKEN_ENV, "wi205-env-access-1f2e3d4c")
        .env(AGENT_TOKEN_ENV, "wi205-env-agent-0e9d8c7b");
    let (child, addr) = started(cmd).await;
    assert_eq!(
        status_at(addr, Method::GET, &info, "wi205-env-agent-0e9d8c7b").await,
        200
    );
    assert!(
        !agent_file(dir.path()).exists(),
        "an env agent token is not written to a file"
    );
    assert!(
        !child.stderr().contains("agent-token"),
        "{}",
        child.stderr()
    );
}

#[tokio::test]
async fn a_group_or_world_readable_agent_token_file_logs_one_warn_with_its_path_and_mode() {
    for (mode, shown) in [(0o644, "0644"), (0o640, "0640"), (0o604, "0604")] {
        let dir = tempfile::tempdir().unwrap();
        make_vault(dir.path(), VAULT);
        let token = format!("wi205-loose-agent-{shown}-7a6b5c4d3e2f");
        write_agent_file(dir.path(), &token);
        let file = agent_file(dir.path());
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(mode)).unwrap();

        let cmd = serve(dir.path()).env(TOKEN_ENV, "wi205-loose-access-9f8e7d6c");
        let (child, addr) = started(cmd).await;
        let info = format!("/vaults/{VAULT}/api/v1/info");
        assert_eq!(
            status_at(addr, Method::GET, &info, &token).await,
            200,
            "{shown}: still serves"
        );
        let warns = startup_warn_lines(dir.path()).await;
        assert_eq!(warns.len(), 1, "{shown}: one WARN line: {warns:?}");
        let canonical = agent_token_path(&std::fs::canonicalize(dir.path()).unwrap());
        assert!(
            warns[0].contains(canonical.to_str().unwrap()),
            "{shown}: names the agent token file {}: {}",
            canonical.display(),
            warns[0]
        );
        assert!(
            warns[0].contains(shown),
            "{shown}: names the mode: {}",
            warns[0]
        );
        assert!(
            warns[0].contains("the agent token file"),
            "{shown}: says it is the agent token file: {}",
            warns[0]
        );
        assert!(
            !server_logs(dir.path()).contains(&token),
            "{shown}: the token is never logged"
        );
        assert!(!child.stderr().contains(&token), "{shown}: nor printed");
        assert_eq!(
            std::fs::metadata(&file).unwrap().permissions().mode() & 0o777,
            mode,
            "{shown}: the file mode is left alone"
        );
    }

    // The env agent token wins, so a loose file beside it is not warned about.
    let dir = tempfile::tempdir().unwrap();
    write_agent_file(dir.path(), "wi205-unused-agent-5e6f7a8b");
    std::fs::set_permissions(
        agent_file(dir.path()),
        std::fs::Permissions::from_mode(0o644),
    )
    .unwrap();
    let cmd = serve(dir.path())
        .env(TOKEN_ENV, "wi205-loose-access-1a2b3c4d")
        .env(AGENT_TOKEN_ENV, "wi205-env-agent-6d5c4b3a");
    let (_child, _addr) = started(cmd).await;
    let warns = startup_warn_lines(dir.path()).await;
    assert!(warns.is_empty(), "env agent token: no WARN: {warns:?}");
}

// ---------- AC 2: start-up errors ----------

#[test]
fn resolve_agent_refuses_an_empty_env_or_file_token_naming_the_agent_token() {
    let dir = tempfile::tempdir().unwrap();
    for blank in ["", "  ", "\n\t "] {
        let err = match resolve_agent(dir.path(), Some(blank.into())) {
            Ok(_) => panic!("{blank:?}: an empty MEMEX_AGENT_TOKEN is an error"),
            Err(e) => format!("{e:#}"),
        };
        assert!(
            err.contains("MEMEX_AGENT_TOKEN") && !err.contains("MEMEX_ACCESS_TOKEN"),
            "{blank:?}: the error names the agent token variable: {err}"
        );
        assert!(
            !dir.path().join(".memex").exists(),
            "{blank:?}: no file is written"
        );
    }
    use std::os::unix::ffi::OsStringExt;
    let not_utf8 = std::ffi::OsString::from_vec(vec![b't', 0xff, b'k']);
    assert!(
        resolve_agent(dir.path(), Some(not_utf8)).is_err(),
        "a non-UTF-8 env agent token is an error"
    );
    assert!(!dir.path().join(".memex").exists());

    write_agent_file(dir.path(), "  \n\t \n");
    let err = match resolve_agent(dir.path(), None) {
        Ok(_) => panic!("a blank agent token file is an error"),
        Err(e) => format!("{e:#}"),
    };
    assert!(
        err.contains("agent-token") && !err.contains("access-token"),
        "the error names the agent token file: {err}"
    );
    assert_eq!(
        std::fs::read_to_string(agent_file(dir.path())).unwrap(),
        "  \n\t \n",
        "a blank agent token file is not overwritten"
    );
}

#[test]
fn an_empty_or_whitespace_agent_token_is_a_startup_error_with_no_file_written() {
    let dir = tempfile::tempdir().unwrap();
    let access = "wi205-empty-case-access-3e4f5a6b";
    // (case, MEMEX_AGENT_TOKEN, agent token file)
    let cases: [(&str, Option<&str>, Option<&str>); 3] = [
        ("MEMEX_AGENT_TOKEN is empty", Some(""), None),
        ("MEMEX_AGENT_TOKEN is whitespace", Some(" \t\n "), None),
        (
            "the agent-token file is whitespace",
            None,
            Some("  \n\t \n"),
        ),
    ];
    for (i, (case, env, file)) in cases.into_iter().enumerate() {
        let root = dir.path().join(format!("root-{i}"));
        std::fs::create_dir(&root).unwrap();
        if let Some(contents) = file {
            write_agent_file(&root, contents);
        }
        let mut cmd = serve(&root).env(TOKEN_ENV, access);
        if let Some(value) = env {
            cmd = cmd.env(AGENT_TOKEN_ENV, value);
        }
        let out = cmd.run_within(LIMIT);
        let (code, message) = startup_error(&out, case);
        assert_eq!(code, "invalid_argument", "{case}: {message}");
        assert!(!out.stderr.contains(access), "{case}: no token printed");
        match file {
            None => assert!(
                !agent_file(&root).exists(),
                "{case}: an empty agent token is not a reason to generate a file"
            ),
            Some(contents) => assert_eq!(
                std::fs::read_to_string(agent_file(&root)).unwrap(),
                contents,
                "{case}: the blank file is not overwritten"
            ),
        }
    }
}

#[test]
fn an_agent_token_equal_to_the_access_token_is_a_startup_error() {
    let dir = tempfile::tempdir().unwrap();
    let same = "wi205-same-token-for-both-5d4c3b2a1f0e";
    // (case, MEMEX_ACCESS_TOKEN, access file, MEMEX_AGENT_TOKEN, agent file)
    type Case<'a> = (
        &'a str,
        Option<&'a str>,
        Option<String>,
        Option<&'a str>,
        Option<String>,
    );
    let cases: [Case; 3] = [
        ("both env vars", Some(same), None, Some(same), None),
        (
            "the agent file equals the env access token once trimmed",
            Some(same),
            None,
            None,
            Some(format!("  {same}\n")),
        ),
        (
            "the env agent token equals the access token file",
            None,
            Some(format!("{same}\n")),
            Some(same),
            None,
        ),
    ];
    for (i, (case, env_access, access_file, env_agent, file_agent)) in cases.into_iter().enumerate()
    {
        let root = dir.path().join(format!("root-{i}"));
        std::fs::create_dir(&root).unwrap();
        if let Some(contents) = &access_file {
            write_access_file(&root, contents);
        }
        if let Some(contents) = &file_agent {
            write_agent_file(&root, contents);
        }
        let mut cmd = serve(&root);
        if let Some(value) = env_access {
            cmd = cmd.env(TOKEN_ENV, value);
        }
        if let Some(value) = env_agent {
            cmd = cmd.env(AGENT_TOKEN_ENV, value);
        }
        let out = cmd.run_within(LIMIT);
        let (code, message) = startup_error(&out, case);
        assert_eq!(code, "invalid_argument", "{case}: {message}");
        assert!(
            !out.stderr.contains(same),
            "{case}: the token is never printed\n{}",
            out.describe()
        );
        match &file_agent {
            None => assert!(!agent_file(&root).exists(), "{case}: no agent file written"),
            Some(contents) => assert_eq!(
                &std::fs::read_to_string(agent_file(&root)).unwrap(),
                contents,
                "{case}: the agent file is left as it was"
            ),
        }
    }
}

/// `resolve_both`'s error text, or a panic naming `case` when it succeeds.
fn resolve_both_err(
    root: &Path,
    access_env: Option<&str>,
    agent_env: Option<&str>,
    case: &str,
) -> String {
    match resolve_both(root, access_env.map(Into::into), agent_env.map(Into::into)) {
        Ok(_) => panic!("{case}: resolve_both must refuse"),
        Err(e) => format!("{e:#}"),
    }
}

#[test]
fn a_refused_agent_token_on_a_fresh_root_leaves_no_access_token_file() {
    // Review r1 #1: the access token is not set, so a start that refused the
    // agent token used to generate `<root>/.memex/access-token` first and
    // exit without ever printing its path.
    let dir = tempfile::tempdir().unwrap();
    // (case, MEMEX_AGENT_TOKEN, agent token file, `.memex` entries after)
    #[allow(clippy::type_complexity)]
    let cases: [(&str, Option<&str>, Option<&str>, &[&str]); 3] = [
        ("MEMEX_AGENT_TOKEN is empty", Some(""), None, &[]),
        ("MEMEX_AGENT_TOKEN is whitespace", Some(" \t\n "), None, &[]),
        (
            "the agent-token file is whitespace",
            None,
            Some("  \n\t \n"),
            &["agent-token"],
        ),
    ];
    for (i, (case, env, file, entries)) in cases.into_iter().enumerate() {
        let root = dir.path().join(format!("root-{i}"));
        std::fs::create_dir(&root).unwrap();
        if let Some(contents) = file {
            write_agent_file(&root, contents);
        }
        let mut cmd = serve(&root);
        if let Some(value) = env {
            cmd = cmd.env(AGENT_TOKEN_ENV, value);
        }
        let out = cmd.run_within(LIMIT);
        let (code, message) = startup_error(&out, case);
        assert_eq!(code, "invalid_argument", "{case}: {message}");
        assert!(
            message.contains("MEMEX_AGENT_TOKEN") || message.contains("agent-token"),
            "{case}: the error names the agent token: {message}"
        );
        assert!(
            !token_path(&root).exists(),
            "{case}: no access-token file is generated by a refused start\n{}",
            out.describe()
        );
        assert_eq!(
            memex_entries(&root),
            entries.iter().map(|s| s.to_string()).collect::<Vec<_>>(),
            "{case}: nothing under .memex/ but what the case put there"
        );
    }
}

#[test]
fn a_refused_access_token_leaves_no_agent_token_file() {
    // The mirror of the case above: a blank access token (env or file) is
    // refused before the agent token file is generated.
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().join("env");
    std::fs::create_dir(&root).unwrap();
    let out = serve(&root).env(TOKEN_ENV, "  ").run_within(LIMIT);
    let (code, message) = startup_error(&out, "blank MEMEX_ACCESS_TOKEN");
    assert_eq!(code, "invalid_argument", "{message}");
    assert!(
        memex_entries(&root).is_empty(),
        "nothing is generated: {:?}",
        memex_entries(&root)
    );

    let root = dir.path().join("file");
    std::fs::create_dir(&root).unwrap();
    write_access_file(&root, "\n \n");
    let out = serve(&root).run_within(LIMIT);
    let (code, message) = startup_error(&out, "blank access-token file");
    assert_eq!(code, "invalid_argument", "{message}");
    assert_eq!(
        memex_entries(&root),
        vec!["access-token".to_string()],
        "no agent-token file next to a refused access token"
    );
}

#[test]
fn resolve_both_generates_both_files_once_and_then_reuses_them() {
    let dir = tempfile::tempdir().unwrap();
    let (access, agent) = resolve_both(dir.path(), None, None).expect("generate both");
    assert!(is_lower_hex_64(&access.token), "{}", access.token.len());
    assert!(is_lower_hex_64(&agent.token), "{}", agent.token.len());
    assert_ne!(access.token, agent.token, "two independent random tokens");
    assert_eq!(
        access.generated.as_deref(),
        Some(token_path(dir.path())).as_deref()
    );
    assert_eq!(
        agent.generated.as_deref(),
        Some(agent_file(dir.path())).as_deref()
    );
    assert_eq!(
        memex_entries(dir.path()),
        vec!["access-token".to_string(), "agent-token".to_string()]
    );
    for path in [token_path(dir.path()), agent_file(dir.path())] {
        let mode = std::fs::metadata(&path).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o600, "{}: mode {mode:o}", path.display());
    }
    assert_eq!(
        std::fs::read_to_string(token_path(dir.path()))
            .unwrap()
            .trim(),
        access.token
    );
    assert_eq!(
        std::fs::read_to_string(agent_file(dir.path()))
            .unwrap()
            .trim(),
        agent.token
    );

    let (access2, agent2) = resolve_both(dir.path(), None, None).expect("reuse both");
    assert_eq!(access2.token, access.token);
    assert_eq!(agent2.token, agent.token);
    assert!(access2.generated.is_none() && agent2.generated.is_none());
}

#[test]
fn resolve_both_prefers_each_env_trimmed_and_generates_only_the_missing_file() {
    let dir = tempfile::tempdir().unwrap();
    let (access, agent) = resolve_both(
        dir.path(),
        Some(" wi205-both-access-1a\n".into()),
        Some("\twi205-both-agent-2b ".into()),
    )
    .unwrap();
    assert_eq!(access.token, "wi205-both-access-1a");
    assert_eq!(agent.token, "wi205-both-agent-2b");
    assert!(access.generated.is_none() && agent.generated.is_none());
    assert!(
        !dir.path().join(".memex").exists(),
        "two env tokens create nothing under the root"
    );

    // Access from the env, agent generated: no access-token file appears.
    let (access, agent) =
        resolve_both(dir.path(), Some("wi205-both-access-1a".into()), None).unwrap();
    assert_eq!(access.token, "wi205-both-access-1a");
    assert!(access.generated.is_none());
    assert!(is_lower_hex_64(&agent.token));
    assert_eq!(memex_entries(dir.path()), vec!["agent-token".to_string()]);

    // Agent from the env, access generated.
    let other = tempfile::tempdir().unwrap();
    let (access, agent) =
        resolve_both(other.path(), None, Some("wi205-both-agent-2b".into())).unwrap();
    assert_eq!(agent.token, "wi205-both-agent-2b");
    assert!(agent.generated.is_none());
    assert!(is_lower_hex_64(&access.token));
    assert_eq!(
        access.generated.as_deref(),
        Some(token_path(other.path())).as_deref()
    );
    assert_eq!(
        memex_entries(other.path()),
        vec!["access-token".to_string()]
    );

    // An env token wins over its file, which is left as it was.
    write_agent_file(other.path(), "wi205-file-agent-3c\n");
    let (_, agent) = resolve_both(other.path(), None, Some("wi205-both-agent-2b".into())).unwrap();
    assert_eq!(agent.token, "wi205-both-agent-2b");
    assert_eq!(
        std::fs::read_to_string(agent_file(other.path())).unwrap(),
        "wi205-file-agent-3c\n"
    );
}

#[test]
fn resolve_both_checks_both_tokens_before_generating_either_file() {
    let dir = tempfile::tempdir().unwrap();
    // (case, access env, agent env, access file, agent file, error names,
    //  `.memex` entries afterwards)
    #[allow(clippy::type_complexity)]
    let cases: [(
        &str,
        Option<&str>,
        Option<&str>,
        Option<&str>,
        Option<&str>,
        &str,
        &[&str],
    ); 7] = [
        (
            "empty agent env, nothing else set",
            None,
            Some(""),
            None,
            None,
            "MEMEX_AGENT_TOKEN",
            &[],
        ),
        (
            "whitespace agent env, nothing else set",
            None,
            Some(" \n"),
            None,
            None,
            "MEMEX_AGENT_TOKEN",
            &[],
        ),
        (
            "blank agent file, no access token anywhere",
            None,
            None,
            None,
            Some(" \n\t"),
            "agent-token",
            &["agent-token"],
        ),
        (
            "empty access env, nothing else set",
            Some(""),
            None,
            None,
            None,
            "MEMEX_ACCESS_TOKEN",
            &[],
        ),
        (
            "blank access file, no agent token anywhere",
            None,
            None,
            Some("  \n"),
            None,
            "access-token",
            &["access-token"],
        ),
        (
            "empty agent env beside an existing access file",
            None,
            Some(""),
            Some("wi205-existing-access-4d\n"),
            None,
            "MEMEX_AGENT_TOKEN",
            &["access-token"],
        ),
        (
            "blank agent file beside an access env",
            Some("wi205-env-access-5e"),
            None,
            None,
            Some("\n"),
            "agent-token",
            &["agent-token"],
        ),
    ];
    for (i, (case, access_env, agent_env, access_file, agent_file_contents, names, entries)) in
        cases.into_iter().enumerate()
    {
        let root = dir.path().join(format!("root-{i}"));
        std::fs::create_dir(&root).unwrap();
        if let Some(contents) = access_file {
            write_access_file(&root, contents);
        }
        if let Some(contents) = agent_file_contents {
            write_agent_file(&root, contents);
        }
        let err = resolve_both_err(&root, access_env, agent_env, case);
        assert!(
            err.contains(names),
            "{case}: the error names {names}: {err}"
        );
        assert_eq!(
            memex_entries(&root),
            entries.iter().map(|s| s.to_string()).collect::<Vec<_>>(),
            "{case}: a refused token generates no file"
        );
        if let Some(contents) = access_file {
            assert_eq!(
                std::fs::read_to_string(token_path(&root)).unwrap(),
                contents
            );
        }
        if let Some(contents) = agent_file_contents {
            assert_eq!(
                std::fs::read_to_string(agent_file(&root)).unwrap(),
                contents
            );
        }
    }
}

#[test]
fn resolve_both_refuses_equal_tokens_from_any_pair_of_sources_and_writes_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let same = "wi205-equal-tokens-6f7a8b9c";
    // (case, access env, agent env, access file, agent file, entries after)
    #[allow(clippy::type_complexity)]
    let cases: [(
        &str,
        Option<&str>,
        Option<&str>,
        Option<String>,
        Option<String>,
        &[&str],
    ); 5] = [
        ("both env", Some(same), Some(same), None, None, &[]),
        (
            "both env, differing only in whitespace",
            Some(&format!("{same}\n")),
            Some(&format!(" {same}")),
            None,
            None,
            &[],
        ),
        (
            "access file and agent env",
            None,
            Some(same),
            Some(format!("{same}\n")),
            None,
            &["access-token"],
        ),
        (
            "access env and agent file",
            Some(same),
            None,
            None,
            Some(format!("{same}\n")),
            &["agent-token"],
        ),
        (
            "both files",
            None,
            None,
            Some(format!("{same}\n")),
            Some(format!("{same}\n")),
            &["access-token", "agent-token"],
        ),
    ];
    for (i, (case, access_env, agent_env, access_file, agent_file_contents, entries)) in
        cases.into_iter().enumerate()
    {
        let root = dir.path().join(format!("root-{i}"));
        std::fs::create_dir(&root).unwrap();
        if let Some(contents) = &access_file {
            write_access_file(&root, contents);
        }
        if let Some(contents) = &agent_file_contents {
            write_agent_file(&root, contents);
        }
        let err = resolve_both_err(&root, access_env, agent_env, case);
        assert!(
            err.contains("MEMEX_AGENT_TOKEN") && err.contains("must differ"),
            "{case}: the error names the agent token sources: {err}"
        );
        assert!(!err.contains(same), "{case}: the error never holds a token");
        assert_eq!(
            memex_entries(&root),
            entries.iter().map(|s| s.to_string()).collect::<Vec<_>>(),
            "{case}: refusing equal tokens writes nothing"
        );
    }

    // Differing tokens from the same source kinds are fine.
    let root = dir.path().join("differ");
    std::fs::create_dir(&root).unwrap();
    let (access, agent) = resolve_both(
        &root,
        Some("wi205-differ-a".into()),
        Some("wi205-differ-b".into()),
    )
    .unwrap();
    assert_eq!(
        (access.token.as_str(), agent.token.as_str()),
        ("wi205-differ-a", "wi205-differ-b")
    );
}

// ---------- AC 3: the allow-list ----------

#[tokio::test]
async fn agent_token_gets_200_on_get_vault_info() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/info");
    let with_agent = send(&srv, Method::GET, &path, Some(&bearer(AGENT)), None).await;
    assert_eq!(with_agent.status, 200, "{}", with_agent.body);
    let with_access = send(&srv, Method::GET, &path, Some(&srv.bearer()), None).await;
    assert_eq!(
        with_agent.json(),
        with_access.json(),
        "the same info body as with the access token"
    );
    assert_no_token_in(&with_agent, "GET vault info with the agent token");
}

#[tokio::test]
async fn agent_token_head_on_vault_info_is_403() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/info");
    let r = send(&srv, Method::HEAD, &path, Some(&bearer(AGENT)), None).await;
    // A HEAD reply has no body to carry the C1 code.
    assert_eq!(r.status, 403, "HEAD is not GET: {:?}", r.headers);
    let r = send(&srv, Method::HEAD, &path, Some(&srv.bearer()), None).await;
    assert_eq!(r.status, 200, "the access token may HEAD it");
}

#[tokio::test]
async fn agent_token_on_server_info_is_403_agent_token_not_allowed() {
    let srv = agent_server().await;
    let r = send(
        &srv,
        Method::GET,
        "/api/v1/info",
        Some(&bearer(AGENT)),
        None,
    )
    .await;
    assert_refused(&r, "GET /api/v1/info with the agent token (P3)");
    let r = send(&srv, Method::GET, "/api/v1/info", Some(&srv.bearer()), None).await;
    assert_eq!(r.status, 200, "the access token keeps it: {}", r.body);
}

#[tokio::test]
async fn agent_token_post_to_vault_mcp_is_handled() {
    let srv = agent_server().await;
    let r = mcp_post(&srv, VAULT, AGENT, &initialize(1)).await;
    assert_eq!(r.status, 200, "initialize with the agent token: {}", r.body);
    let init = result_of(&r.json());
    assert!(init["capabilities"]["tools"].is_object(), "{init}");

    // TD10: the same tools, none of them about a token.
    let list = |token: &'static str| {
        let srv = &srv;
        async move {
            let r = mcp_post(srv, VAULT, token, &rpc(2, "tools/list", json!({}))).await;
            assert_eq!(r.status, 200, "tools/list: {}", r.body);
            let mut names: Vec<String> = result_of(&r.json())["tools"]
                .as_array()
                .expect("tools")
                .iter()
                .map(|t| t["name"].as_str().expect("name").to_string())
                .collect();
            names.sort();
            names
        }
    };
    let agent_tools = list(AGENT).await;
    assert_eq!(agent_tools.len(), TOOL_COUNT, "{agent_tools:?}");
    assert_eq!(agent_tools, list(TEST_TOKEN).await, "TD10: no tool changes");
    assert!(
        !agent_tools.iter().any(|n| n.contains("token")),
        "no MCP tool exposes a token: {agent_tools:?}"
    );

    let r = mcp_post(
        &srv,
        VAULT,
        AGENT,
        &rpc(
            3,
            "tools/call",
            json!({ "name": "create_note",
                    "arguments": { "title": "Agent note", "content_md": "By the agent." } }),
        ),
    )
    .await;
    assert_eq!(r.status, 200, "tools/call: {}", r.body);
    assert_no_token_in(&r, "tools/call with the agent token");
    let created = tool_payload(&result_of(&r.json()));
    let id = created["note_id"].as_str().expect("note_id").to_string();
    assert_eq!(note(&srv, &id).await["title"], "Agent note");
}

#[tokio::test]
async fn agent_token_non_post_methods_on_vault_mcp_get_405_from_the_mcp_router() {
    // D23: "every method" means auth lets it through and the MCP router
    // answers anything but POST with the C1 405.
    let srv = agent_server().await;
    let mcp = format!("/vaults/{VAULT}/mcp");
    assert_wrong_method_is_c1_405_at(srv.addr(), &bearer(AGENT), &[(mcp.as_str(), &["POST"])])
        .await;
}

#[tokio::test]
async fn agent_token_on_a_missing_vault_is_404_vault_not_found() {
    let srv = agent_server().await;
    let r = mcp_post(&srv, "missing", AGENT, &initialize(1)).await;
    assert_eq!(r.status, 404, "POST /vaults/missing/mcp: {}", r.body);
    assert_eq!(r.c1_code(), "vault_not_found");
    assert_no_token_in(&r, "POST /vaults/missing/mcp");
    let r = send(
        &srv,
        Method::GET,
        "/vaults/missing/api/v1/info",
        Some(&bearer(AGENT)),
        None,
    )
    .await;
    assert_eq!(r.status, 404, "GET /vaults/missing/api/v1/info: {}", r.body);
    assert_eq!(r.c1_code(), "vault_not_found");
}

// ---------- AC 4: no prefix, encoding or `..` tricks ----------

#[tokio::test]
async fn agent_token_on_unknown_trailing_slash_encoded_and_dot_dot_paths_is_403() {
    let srv = agent_server().await;
    for (method, path) in [
        // unknown paths (the fallback has no MatchedPath)
        ("GET", "/no/such/path"),
        ("GET", "/"),
        ("GET", "/vaults/x"),
        ("GET", "/vaults/x/api/v1/nope"),
        ("GET", "/vaults/x/mcpx"),
        ("POST", "/vaults/x/mcp/extra"),
        ("GET", "/vaults/x/api/v1/info/extra"),
        ("GET", "/vaults/missing/api/v1/nope"),
        // trailing slashes
        ("POST", "/vaults/x/mcp/"),
        ("GET", "/vaults/x/mcp/"),
        ("GET", "/vaults/x/api/v1/info/"),
        ("GET", "/api/v1/info/"),
        // percent-encoded segments
        ("POST", "/vaults/x/%6Dcp"),
        ("GET", "/vaults/x/%6Dcp"),
        ("GET", "/vaults/x/api/v1/%69nfo"),
        // `..` segments, never normalized into an allowed template
        ("POST", "/vaults/x/mcp/../api/v1/backup"),
        ("GET", "/vaults/x/api/v1/info/../backup"),
        ("GET", "/vaults/x/api/v1/info/.."),
        ("POST", "/vaults/x/mcp/.."),
        ("GET", "/vaults/x/api/v1/../../../api/v1/vaults"),
        ("GET", "/vaults/x/mcp/%2E%2E/api/v1/backup"),
    ] {
        let r = raw(&srv, method, path, AGENT).await;
        assert_refused(&r, &format!("{method} {path} with the agent token"));
    }
}

// ---------- AC 5: one test per refused route ----------

#[tokio::test]
async fn agent_token_is_refused_on_legacy_get_backup() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/backup");
    let r = send(&srv, Method::GET, &path, Some(&bearer(AGENT)), None).await;
    assert_refused(&r, "GET …/backup");
}

#[tokio::test]
async fn agent_token_is_refused_on_legacy_post_backup() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/backup");
    let r = send(&srv, Method::POST, &path, Some(&bearer(AGENT)), None).await;
    assert_refused(&r, "POST …/backup");
}

// Until the destinations routes land (R6) this request reaches the router's
// fallback, which has no `MatchedPath`: the allow-list refuses it. The test
// pins that deny-by-default, so it still holds once the route is registered.
#[tokio::test]
async fn agent_token_is_refused_on_get_backup_destinations() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/backup/destinations");
    let r = send(&srv, Method::GET, &path, Some(&bearer(AGENT)), None).await;
    assert_refused(&r, "GET …/backup/destinations");
}

#[tokio::test]
async fn agent_token_is_refused_on_put_backup_destinations() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/backup/destinations");
    let body = json!({ "destinations": [], "expected_version": 0 });
    let r = send(&srv, Method::PUT, &path, Some(&bearer(AGENT)), Some(&body)).await;
    assert_refused(&r, "PUT …/backup/destinations");
    assert!(
        !srv.root().join(VAULT).join("backup-settings.json").exists(),
        "a refused PUT writes no backup settings"
    );
}

// Same as `agent_token_is_refused_on_get_backup_destinations`: deny-by-default
// before R6 registers the route, the allow-list afterwards.
#[tokio::test]
async fn agent_token_is_refused_on_post_backup_destination_run() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/backup/destinations/default/run");
    let r = send(&srv, Method::POST, &path, Some(&bearer(AGENT)), None).await;
    assert_refused(&r, "POST …/backup/destinations/{id}/run");
}

#[tokio::test]
async fn agent_token_is_refused_on_get_backup_download() {
    let srv = agent_server().await;
    let path = format!("/vaults/{VAULT}/api/v1/backup/download");
    let r = send(&srv, Method::GET, &path, Some(&bearer(AGENT)), None).await;
    assert_refused(&r, "GET …/backup/download");
}

#[tokio::test]
async fn agent_token_is_refused_on_get_vaults() {
    let srv = agent_server().await;
    let r = send(
        &srv,
        Method::GET,
        "/api/v1/vaults",
        Some(&bearer(AGENT)),
        None,
    )
    .await;
    assert_refused(&r, "GET /api/v1/vaults");
}

#[tokio::test]
async fn agent_token_is_refused_on_post_vaults() {
    let srv = agent_server().await;
    let body = json!({ "name": "agent-made" });
    let r = send(
        &srv,
        Method::POST,
        "/api/v1/vaults",
        Some(&bearer(AGENT)),
        Some(&body),
    )
    .await;
    assert_refused(&r, "POST /api/v1/vaults");
    assert!(
        !srv.root().join("agent-made").exists(),
        "a refused create makes no vault"
    );
}

#[tokio::test]
async fn agent_token_is_refused_on_note_patch() {
    let srv = agent_server().await;
    let id = add_note(&srv).await;
    let before = note(&srv, &id).await;
    let body = json!({
        "expected_version": before["version"],
        "content_md": "Changed by the agent.",
    });
    let path = format!("/vaults/{VAULT}/api/v1/notes/{id}");
    let r = send(
        &srv,
        Method::PATCH,
        &path,
        Some(&bearer(AGENT)),
        Some(&body),
    )
    .await;
    assert_refused(&r, "PATCH …/notes/{id}");
    assert_eq!(
        note(&srv, &id).await,
        before,
        "a refused PATCH changes nothing"
    );
}

#[tokio::test]
async fn agent_token_is_refused_on_agent_read_only_put() {
    let srv = agent_server().await;
    let id = add_note(&srv).await;
    let before = note(&srv, &id).await;
    let path = format!("/vaults/{VAULT}/api/v1/notes/{id}/agent-read-only");
    let body = json!({ "agent_read_only": true });
    let r = send(&srv, Method::PUT, &path, Some(&bearer(AGENT)), Some(&body)).await;
    assert_refused(&r, "PUT …/notes/{id}/agent-read-only");
    assert_eq!(
        note(&srv, &id).await,
        before,
        "a refused PUT changes nothing"
    );
}

#[tokio::test]
async fn agent_token_is_refused_on_get_agent_token() {
    let srv = agent_server().await;
    let r = send(
        &srv,
        Method::GET,
        "/api/v1/agent-token",
        Some(&bearer(AGENT)),
        None,
    )
    .await;
    assert_refused(&r, "GET /api/v1/agent-token with the agent token");
}

// ---------- AC 6: unknown tokens and the access token ----------

/// Every route of AC 3 and AC 5, with a body where the route needs one.
fn every_route(note_id: &str) -> Vec<(Method, String, Option<Value>)> {
    let v = |rest: &str| format!("/vaults/{VAULT}{rest}");
    vec![
        (Method::GET, "/api/v1/info".into(), None),
        (Method::GET, v("/api/v1/info"), None),
        (Method::POST, v("/mcp"), Some(initialize(1))),
        (Method::GET, v("/api/v1/backup"), None),
        (Method::POST, v("/api/v1/backup"), None),
        (Method::GET, v("/api/v1/backup/destinations"), None),
        (
            Method::PUT,
            v("/api/v1/backup/destinations"),
            Some(json!({ "destinations": [], "expected_version": 0 })),
        ),
        (
            Method::POST,
            v("/api/v1/backup/destinations/default/run"),
            None,
        ),
        (Method::GET, v("/api/v1/backup/download"), None),
        (Method::GET, "/api/v1/vaults".into(), None),
        (
            Method::POST,
            "/api/v1/vaults".into(),
            Some(json!({ "name": "made-by-the-person" })),
        ),
        (
            Method::PATCH,
            v(&format!("/api/v1/notes/{note_id}")),
            Some(json!({ "expected_version": 1, "content_md": "Edited by the person." })),
        ),
        (
            Method::PUT,
            v(&format!("/api/v1/notes/{note_id}/agent-read-only")),
            Some(json!({ "agent_read_only": true })),
        ),
        (Method::GET, "/api/v1/agent-token".into(), None),
    ]
}

/// MCP POSTs need the streamable-HTTP `Accept` header.
async fn send_route(
    srv: &TestServer,
    method: &Method,
    path: &str,
    authorization: Option<&str>,
    body: &Option<Value>,
) -> Reply {
    let mut req = client().request(method.clone(), srv.url(path));
    if path.ends_with("/mcp") {
        req = req.header("accept", ACCEPT);
    }
    if let Some(value) = authorization {
        req = req.header("authorization", value);
    }
    if let Some(body) = body {
        req = req.json(body);
    }
    Reply::read(req.send().await.expect("send")).await
}

#[tokio::test]
async fn unknown_token_is_401_unauthorized_on_an_allowed_and_a_refused_route_alike() {
    let srv = agent_server().await;
    let note_id = add_note(&srv).await;
    let short = &AGENT[..AGENT.len() - 1];
    let long = format!("{AGENT}x");
    let wrong_credentials: Vec<(&str, Option<String>)> = vec![
        ("no Authorization header", None),
        ("an unknown token", Some(bearer(WRONG))),
        ("a prefix of the agent token", Some(bearer(short))),
        ("the agent token plus one character", Some(bearer(&long))),
        (
            "the agent token with the Basic scheme",
            Some(format!("Basic {AGENT}")),
        ),
        ("the agent token with no scheme", Some(AGENT.to_string())),
    ];
    for (method, path, body) in every_route(&note_id) {
        for (name, authorization) in &wrong_credentials {
            let what = format!("{method} {path} with {name}");
            let r = send_route(&srv, &method, &path, authorization.as_deref(), &body).await;
            assert_eq!(r.status, 401, "{what}: {:?}", r.body);
            assert_eq!(r.c1_code(), "unauthorized", "{what}");
            assert_no_token_in(&r, &what);
        }
    }
    // The same routes tell the agent token apart from an unknown one.
    let info = format!("/vaults/{VAULT}/api/v1/info");
    let r = send(&srv, Method::GET, &info, Some(&bearer(AGENT)), None).await;
    assert_eq!(r.status, 200, "allowed route, agent token: {}", r.body);
    let r = send(
        &srv,
        Method::GET,
        "/api/v1/vaults",
        Some(&bearer(AGENT)),
        None,
    )
    .await;
    assert_refused(&r, "refused route, agent token");
}

#[tokio::test]
async fn access_token_is_never_401_or_403_on_any_route() {
    let srv = agent_server().await;
    let note_id = add_note(&srv).await;
    for (method, path, body) in every_route(&note_id) {
        let what = format!("{method} {path} with the access token");
        let r = send_route(&srv, &method, &path, Some(&srv.bearer()), &body).await;
        assert!(
            r.status != 401 && r.status != 403,
            "{what}: R62, got {} {:?}",
            r.status,
            r.body
        );
    }
    // New routes included: the agent-token route serves the access token.
    let r = send(
        &srv,
        Method::GET,
        "/api/v1/agent-token",
        Some(&srv.bearer()),
        None,
    )
    .await;
    assert_eq!(r.status, 200, "GET /api/v1/agent-token: {}", r.body);
}

/// Not AC-mapped (main already behaves so): a config without
/// `with_agent_token` accepts no second token.
#[tokio::test]
async fn a_server_without_an_agent_token_accepts_only_the_access_token() {
    let root = tempfile::tempdir().unwrap();
    make_vault(root.path(), VAULT);
    let srv = TestServer::start_in(root).await;
    let info = format!("/vaults/{VAULT}/api/v1/info");
    let r = send(&srv, Method::GET, &info, Some(&bearer(AGENT)), None).await;
    assert_eq!(r.status, 401, "{}", r.body);
    assert_eq!(r.c1_code(), "unauthorized");
    let r = send(&srv, Method::GET, &info, Some(&srv.bearer()), None).await;
    assert_eq!(r.status, 200, "{}", r.body);
}

/// Not AC-mapped (contract in the handoff): a server built without an
/// agent token has nothing to serve on `GET /api/v1/agent-token`, so the
/// access token gets the 404 `not_found` an older server gives.
#[tokio::test]
async fn a_server_without_an_agent_token_answers_the_agent_token_route_404_not_found() {
    let root = tempfile::tempdir().unwrap();
    make_vault(root.path(), VAULT);
    let srv = TestServer::start_in(root).await;
    let r = send(
        &srv,
        Method::GET,
        "/api/v1/agent-token",
        Some(&srv.bearer()),
        None,
    )
    .await;
    assert_eq!(r.status, 404, "{}", r.body);
    assert_eq!(r.c1_code(), "not_found");
    assert!(
        !r.body.contains("agent_token\""),
        "no agent_token field: {}",
        r.body
    );
}

/// Not AC-mapped (R60, security): the types that hold a token have no
/// `Debug`, so a `{:?}` can't print one. Autoref probe: the inherent
/// `is_debug` wins only when `T: Debug`.
#[test]
fn the_types_holding_a_token_implement_no_debug() {
    use std::fmt::Debug;
    use std::marker::PhantomData;

    struct Probe<T>(PhantomData<T>);
    trait NotDebug {
        fn is_debug(&self) -> bool {
            false
        }
    }
    impl<T> NotDebug for Probe<T> {}
    impl<T: Debug> Probe<T> {
        fn is_debug(&self) -> bool {
            true
        }
    }

    // The probe itself sees a Debug type as Debug.
    assert!(Probe::<u8>(PhantomData).is_debug(), "the probe works");
    assert!(!Probe::<memex_mcp::server::auth::Tokens>(PhantomData).is_debug());
    assert!(!Probe::<memex_mcp::server::auth::AccessToken>(PhantomData).is_debug());
    assert!(!Probe::<memex_mcp::server::ServerConfig>(PhantomData).is_debug());
    assert!(!Probe::<memex_mcp::server::token::ResolvedToken>(PhantomData).is_debug());
}

// ---------- AC 7: GET /api/v1/agent-token ----------

#[tokio::test]
async fn access_token_gets_the_agent_token_with_cache_control_no_store() {
    let srv = agent_server().await;
    let r = send(
        &srv,
        Method::GET,
        "/api/v1/agent-token",
        Some(&srv.bearer()),
        None,
    )
    .await;
    assert_eq!(r.status, 200, "{}", r.body);
    assert_eq!(r.json(), json!({ "agent_token": AGENT }), "R63 body");
    assert_eq!(
        r.header("cache-control"),
        Some("no-store"),
        "{:?}",
        r.headers
    );
    assert!(
        r.header("content-type")
            .is_some_and(|ct| ct.starts_with("application/json")),
        "{:?}",
        r.header("content-type")
    );
    assert!(
        !r.body.contains(TEST_TOKEN),
        "the reply never carries the access token"
    );
}

#[tokio::test]
async fn agent_token_route_answers_a_wrong_method_with_the_c1_405() {
    let srv = agent_server().await;
    assert_wrong_method_is_c1_405_at(
        srv.addr(),
        &srv.bearer(),
        &[("/api/v1/agent-token", &["GET"])],
    )
    .await;
}

// ---------- AC 8: neither token in logs, stderr or error bodies ----------

#[tokio::test]
async fn no_error_body_holds_either_token() {
    let srv = agent_server().await;
    let note_id = add_note(&srv).await;
    let refused_for_agent = |m: &Method, p: &str| {
        let allowed = (*m == Method::GET && p == format!("/vaults/{VAULT}/api/v1/info"))
            || p == format!("/vaults/{VAULT}/mcp");
        !allowed
    };
    for (method, path, body) in every_route(&note_id) {
        for (name, token) in [("agent", AGENT), ("access", TEST_TOKEN), ("unknown", WRONG)] {
            let what = format!("{method} {path} with the {name} token");
            let r = send_route(&srv, &method, &path, Some(&bearer(token)), &body).await;
            if name == "agent" && refused_for_agent(&method, &path) {
                assert_refused(&r, &what);
            }
            // Only the R63 reply itself carries a token.
            let is_agent_token_reply = path == "/api/v1/agent-token" && r.status == 200;
            if !is_agent_token_reply {
                assert_no_token_in(&r, &what);
            }
        }
    }
}

#[tokio::test]
async fn server_log_and_stderr_never_hold_either_token() {
    let dir = tempfile::tempdir().unwrap();
    make_vault(dir.path(), VAULT);
    let access = "wi205-log-access-token-3a4b5c6d7e8f9a0b";
    let agent = "wi205-log-agent-token-9f8e7d6c5b4a3f2e";
    let cmd = serve(dir.path())
        .env(TOKEN_ENV, access)
        .env(AGENT_TOKEN_ENV, agent);
    let (child, addr) = started(cmd).await;

    let http = client();
    let call = |method: Method, path: &str, token: String, body: Option<Value>| {
        let mut req = http
            .request(method, format!("http://{addr}{path}"))
            .header("authorization", bearer(&token))
            .header("accept", ACCEPT);
        if let Some(body) = body {
            req = req.json(&body);
        }
        async move { Reply::read(req.send().await.expect("send")).await }
    };
    let info = format!("/vaults/{VAULT}/api/v1/info");
    let mcp = format!("/vaults/{VAULT}/mcp");
    let short_agent = agent[..agent.len() - 1].to_string();
    let cases = [
        (Method::GET, info.clone(), agent.to_string(), None, 200),
        (
            Method::POST,
            mcp.clone(),
            agent.to_string(),
            Some(initialize(1)),
            200,
        ),
        (
            Method::GET,
            "/api/v1/vaults".into(),
            agent.to_string(),
            None,
            403,
        ),
        (Method::GET, mcp.clone(), agent.to_string(), None, 405),
        (Method::GET, info.clone(), short_agent, None, 401),
        (
            Method::GET,
            "/api/v1/agent-token".into(),
            access.to_string(),
            None,
            200,
        ),
        (
            Method::GET,
            "/api/v1/vaults".into(),
            access.to_string(),
            None,
            200,
        ),
        (
            Method::GET,
            "/no/such/path".into(),
            agent.to_string(),
            None,
            403,
        ),
    ];
    for (method, path, token, body, want) in cases {
        let what = format!("{method} {path}");
        let r = call(method, &path, token, body).await;
        assert_eq!(r.status, want, "{what}: {}", r.body);
        if path != "/api/v1/agent-token" {
            assert!(
                !r.body.contains(agent) && !r.body.contains(access),
                "{what}: no token in the body: {}",
                r.body
            );
        }
    }

    let logs = wait_for_logs(dir.path(), |l| {
        l.contains("/api/v1/agent-token") && l.contains("/no/such/path")
    })
    .await;
    for (name, token) in [("access", access), ("agent", agent)] {
        assert!(!logs.contains(token), "the {name} token is never logged");
        assert!(
            !child.stderr().contains(token),
            "the {name} token is never printed"
        );
        assert!(!child.stdout().contains(token), "nor on stdout");
    }
    assert!(
        !logs.contains(&agent[..agent.len() - 1]),
        "a presented wrong token is never logged either"
    );
}

// ---------- AC 9: a v0.7.x bridge given the agent token ----------

/// `memex serve --remote <url>` (the stdio bridge), with
/// `MEMEX_ACCESS_TOKEN=<token>` on the child only.
struct Bridge {
    child: Child,
    stdin: Option<ChildStdin>,
    lines: Receiver<String>,
    stdout_all: std::sync::Arc<std::sync::Mutex<String>>,
    stderr_path: PathBuf,
    _scratch: TempDir,
}

impl Bridge {
    fn spawn(url: &str, token: &str) -> Self {
        let scratch = tempfile::tempdir().expect("scratch");
        let stderr_path = scratch.path().join("stderr");
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_memex"));
        cmd.args(["serve", "--remote", url])
            .env_remove(AGENT_TOKEN_ENV)
            .env_remove("RUST_LOG")
            .env(TOKEN_ENV, token)
            .env("TZ", "UTC")
            .current_dir(scratch.path())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::from(
                std::fs::File::create(&stderr_path).expect("stderr file"),
            ));
        for key in [
            "HTTP_PROXY",
            "HTTPS_PROXY",
            "ALL_PROXY",
            "http_proxy",
            "https_proxy",
            "all_proxy",
        ] {
            cmd.env_remove(key);
        }
        let mut child = cmd.spawn().expect("spawn memex serve --remote");
        let stdin = child.stdin.take();
        let stdout = child.stdout.take().expect("stdout");
        let stdout_all = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
        let all = stdout_all.clone();
        let (tx, lines) = mpsc::channel::<String>();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                all.lock().unwrap().push_str(&format!("{line}\n"));
                if tx.send(line).is_err() {
                    break;
                }
            }
        });
        Self {
            child,
            stdin,
            lines,
            stdout_all,
            stderr_path,
            _scratch: scratch,
        }
    }

    fn stderr(&self) -> String {
        std::fs::read_to_string(&self.stderr_path).unwrap_or_default()
    }

    fn stdout(&self) -> String {
        self.stdout_all.lock().unwrap().clone()
    }

    fn send(&mut self, msg: &Value) {
        let stdin = self.stdin.as_mut().expect("stdin open");
        if let Err(e) = writeln!(stdin, "{msg}").and_then(|()| stdin.flush()) {
            let _ = self.child.wait();
            panic!(
                "the bridge is gone ({e}): exit={:?} stderr={}",
                self.child.try_wait().ok().flatten(),
                self.stderr()
            );
        }
    }

    /// The response with `id`; panics if the bridge exits first or [`WAIT`]
    /// passes.
    fn recv(&mut self, id: i64) -> Value {
        let started = Instant::now();
        loop {
            match self.lines.recv_timeout(Duration::from_millis(100)) {
                Ok(line) => {
                    if let Ok(v) = serde_json::from_str::<Value>(&line) {
                        if v["id"] == json!(id) {
                            return v;
                        }
                    }
                }
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => panic!(
                    "the bridge closed stdout before answering {id}: exit={:?} stderr={}",
                    self.child.try_wait().ok().flatten(),
                    self.stderr()
                ),
            }
            if let Some(status) = self.child.try_wait().expect("try_wait") {
                panic!(
                    "the bridge exited ({status}) before answering {id}; stderr={}",
                    self.stderr()
                );
            }
            assert!(
                started.elapsed() < WAIT,
                "no response to {id}; stderr={}",
                self.stderr()
            );
        }
    }

    fn exit_code(&mut self) -> Option<i32> {
        let started = Instant::now();
        loop {
            if let Some(status) = self.child.try_wait().expect("try_wait") {
                return status.code();
            }
            assert!(started.elapsed() < WAIT, "the bridge kept running");
            std::thread::sleep(Duration::from_millis(20));
        }
    }
}

impl Drop for Bridge {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn v0_7_bridge_with_the_agent_token_connects_and_calls_a_tool() {
    let srv = agent_server().await;
    let url = srv.url(&format!("/vaults/{VAULT}/mcp"));
    let mut b = Bridge::spawn(&url, AGENT);

    b.send(&initialize(1));
    let init = result_of(&b.recv(1));
    assert!(init["capabilities"]["tools"].is_object(), "{init}");
    b.send(&json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }));

    b.send(&rpc(2, "tools/list", json!({})));
    let listed = result_of(&b.recv(2));
    assert_eq!(
        listed["tools"].as_array().map(Vec::len),
        Some(TOOL_COUNT),
        "{listed}"
    );

    b.send(&rpc(
        3,
        "tools/call",
        json!({ "name": "create_note",
                "arguments": { "title": "Bridged agent note", "content_md": "Via the bridge." } }),
    ));
    let created = tool_payload(&result_of(&b.recv(3)));
    let id = created["note_id"]
        .as_str()
        .unwrap_or_else(|| panic!("create_note returns a note_id: {created}"))
        .to_string();
    let on_server = note(&srv, &id).await;
    assert_eq!(on_server["title"], "Bridged agent note");
    assert_eq!(on_server["content_md"], "Via the bridge.");

    b.stdin.take();
    assert_eq!(b.exit_code(), Some(0), "stderr={}", b.stderr());
    assert!(
        !b.stderr().contains(AGENT) && !b.stdout().contains(AGENT),
        "the bridge never prints the agent token"
    );
}
