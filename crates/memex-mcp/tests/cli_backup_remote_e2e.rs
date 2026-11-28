//! WI #219 (R7; Spec #197 R22, R24, R55, R57; ruling D10): the built
//! `memex backup --remote <server>/vaults/<name> --dest <d> --state-file <s>`
//! (R8) end to end against a real `memex serve`, and against a server
//! without the download route (an older `memex`). Also `memex serve`'s
//! start-up clean of the spool folder `<root>/.memex/tmp/`.
//!
//! Both sides are the built binary: the token reaches each only through
//! `MEMEX_ACCESS_TOKEN` on the child. The "older server" is an axum router
//! in this process whose every path answers the vault server's own 404
//! `not_found` body.

#[path = "support/server.rs"]
mod server;

use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

use axum::Router;
use memex_core::backup::state;
use memex_core::MemexError;
use memex_mcp::server::error::ApiError;
use serde_json::Value;
use tempfile::TempDir;

use server::{make_vault, server_logs, ServeChild, ServeCommand, ANY_PORT, TOKEN_ENV};

/// The access token of the served root, sent by the CLI.
const TOKEN: &str = "wi219-e2e-access-token-3a9d5c07e1b2f846";

/// `<tmp>/vault root` holding the vault `notes`, the desktop destination
/// `<tmp>/My Drive` and the app's state file `<tmp>/app/backup-state.json`.
struct Fx {
    _tmp: TempDir,
    root: PathBuf,
    dest: PathBuf,
    state_file: PathBuf,
}

impl Fx {
    fn new() -> Fx {
        let tmp = tempfile::Builder::new()
            .prefix("memex backup e2e ")
            .tempdir()
            .unwrap();
        let base = fs::canonicalize(tmp.path()).unwrap();
        let root = base.join("vault root");
        fs::create_dir(&root).unwrap();
        make_vault(&root, "notes");
        let dest = base.join("My Drive");
        fs::create_dir(&dest).unwrap();
        let app = base.join("app");
        fs::create_dir(&app).unwrap();
        Fx {
            _tmp: tmp,
            root,
            dest,
            state_file: app.join("backup-state.json"),
        }
    }

    fn vault(&self) -> PathBuf {
        self.root.join("notes")
    }

    fn recorded(&self) -> state::DestinationState {
        state::destination_state_at(&self.state_file, &self.dest)
            .unwrap_or_else(|| panic!("a result recorded in {}", self.state_file.display()))
    }

    fn spool(&self) -> Vec<String> {
        names_in(&self.root.join(".memex").join("tmp"))
    }

    /// `memex serve --root <root> --listen 127.0.0.1:0` with the token.
    async fn serve(&self) -> (ServeChild, String) {
        let mut child =
            ServeCommand::new(&["--root", self.root.to_str().unwrap(), "--listen", ANY_PORT])
                .env(TOKEN_ENV, TOKEN)
                .spawn();
        let addr = child.ready().await;
        (child, format!("http://{addr}/vaults/notes"))
    }

    /// `memex backup --remote <remote> --dest <d> --state-file <s> <extra…>`
    /// with the token in `MEMEX_ACCESS_TOKEN`.
    async fn backup(&self, remote: &str, extra: &[&str]) -> Output {
        let mut args = vec![
            "backup".to_string(),
            "--remote".to_string(),
            remote.to_string(),
            "--dest".to_string(),
            self.dest.to_str().unwrap().to_string(),
            "--state-file".to_string(),
            self.state_file.to_str().unwrap().to_string(),
        ];
        args.extend(extra.iter().map(|s| s.to_string()));
        tokio::task::spawn_blocking(move || {
            Command::new(env!("CARGO_BIN_EXE_memex"))
                .args(&args)
                .env_remove(TOKEN_ENV)
                .env_remove("MEMEX_AGENT_TOKEN")
                .env(TOKEN_ENV, TOKEN)
                .output()
                .expect("spawn memex backup")
        })
        .await
        .unwrap()
    }
}

/// The file names in `dir`; empty when it is missing.
fn names_in(dir: &Path) -> Vec<String> {
    let mut out: Vec<String> = fs::read_dir(dir)
        .map(|entries| {
            entries
                .filter_map(|e| e.ok())
                .map(|e| e.file_name().to_string_lossy().into_owned())
                .collect()
        })
        .unwrap_or_default();
    out.sort();
    out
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
    let stdout = String::from_utf8(out.stdout.clone()).unwrap();
    assert_eq!(
        stdout.matches('\n').count(),
        1,
        "one line: {}",
        describe(out)
    );
    serde_json::from_str(stdout.trim_end()).expect("stdout is JSON")
}

/// The C1 code of a run that failed: exit 1, one C1 line on stderr.
fn failure_code(out: &Output) -> String {
    assert_eq!(out.status.code(), Some(1), "{}", describe(out));
    assert!(
        out.stdout.is_empty(),
        "nothing on stdout: {}",
        describe(out)
    );
    let stderr = String::from_utf8(out.stderr.clone()).unwrap();
    let v: Value = serde_json::from_str(stderr.trim_end()).expect("stderr is C1 JSON");
    v["error"]["code"].as_str().expect("C1 code").to_string()
}

fn vault_id(vault: &Path) -> String {
    let m: Value = serde_json::from_slice(&fs::read(vault.join("manifest.json")).unwrap()).unwrap();
    m["vault_id"].as_str().unwrap().to_string()
}

// ---------------------------------------------------------------------------
// AC 9: created, then unchanged with --if-changed
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn memex_backup_remote_against_memex_serve_writes_the_backup_records_created_then_unchanged_with_if_changed(
) {
    let fx = Fx::new();
    let (mut child, remote) = fx.serve().await;
    let id = vault_id(&fx.vault());

    let out = fx.backup(&remote, &[]).await;
    let line = success_line(&out);
    assert_eq!(line["result"], "created", "{line}");
    assert_eq!(line["vault_id"], Value::from(id.clone()), "{line}");
    let files = names_in(&fx.dest);
    assert_eq!(files.len(), 1, "one backup in --dest: {files:?}");
    assert!(files[0].ends_with(".memex.zip"), "{files:?}");
    assert!(files[0].contains(&id), "{files:?}");
    let recorded = fx.recorded();
    assert_eq!(recorded.last_result, "created", "{recorded:?}");
    assert_eq!(recorded.last_file.as_deref(), Some(files[0].as_str()));
    assert!(recorded.last_fingerprint.is_some(), "{recorded:?}");

    let again = fx.backup(&remote, &["--if-changed"]).await;
    let line = success_line(&again);
    assert_eq!(line["result"], "unchanged", "{line}");
    assert_eq!(line["vault_id"], Value::from(id.clone()), "{line}");
    assert_eq!(
        names_in(&fx.dest),
        files,
        "no new file for an unchanged vault"
    );
    let recorded = fx.recorded();
    assert_eq!(recorded.last_result, "unchanged", "{recorded:?}");
    assert_eq!(recorded.last_file.as_deref(), Some(files[0].as_str()));

    assert!(
        !fx.vault().join("backup-state.json").exists(),
        "the download never writes the vault's backup-state.json"
    );
    assert!(
        fx.spool().is_empty(),
        "no spool file left: {:?}",
        fx.spool()
    );
    let logs = server_logs(&fx.root);
    assert!(!logs.contains(TOKEN), "the token is never logged");
    child.stop();
}

// ---------------------------------------------------------------------------
// AC 10: a server without the route
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn memex_backup_remote_against_a_server_without_the_download_route_exits_1_and_records_server_too_old(
) {
    let fx = Fx::new();
    // An older vault server: every path is its 404 `not_found` fallback.
    let older = Router::new().fallback(|| async {
        ApiError::from(MemexError::NotFound("no route for this path".into()))
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let task = tokio::spawn(async move {
        axum::serve(listener, older).await.expect("serve");
    });

    let out = fx.backup(&format!("http://{addr}/vaults/notes"), &[]).await;
    assert_eq!(failure_code(&out), "server_too_old", "{}", describe(&out));
    let recorded = fx.recorded();
    assert_eq!(recorded.last_result, "server_too_old", "{recorded:?}");
    assert!(names_in(&fx.dest).is_empty(), "nothing written to --dest");
    task.abort();
}

// ---------------------------------------------------------------------------
// AC 5: a spool file left from a crash is deleted at start-up
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn memex_serve_deletes_spool_files_left_from_a_crash_at_start_up_and_keeps_the_rest_of_memex()
{
    let fx = Fx::new();
    let memex = fx.root.join(".memex");
    let spool = memex.join("tmp");
    fs::create_dir_all(&spool).unwrap();
    fs::write(
        spool.join("notes 2026-11-09 0900 01JC.memex.zip.01JD.spool"),
        b"half a zip",
    )
    .unwrap();
    fs::write(spool.join("another.spool"), b"").unwrap();
    fs::write(memex.join("keep-me"), b"not a spool file").unwrap();

    let (mut child, _) = fx.serve().await;
    assert!(
        fx.spool().is_empty(),
        "leftovers deleted before serving: {:?}",
        fx.spool()
    );
    assert_eq!(
        fs::read(memex.join("keep-me")).unwrap(),
        b"not a spool file",
        "the rest of .memex kept"
    );
    assert!(BTreeSet::from_iter(names_in(&fx.root)).contains("notes"));
    child.stop();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn memex_serve_leaves_a_symlinked_spool_folder_and_the_data_behind_it_alone_at_start_up() {
    let fx = Fx::new();
    let scratch = fx.root.parent().unwrap().join("scratch volume");
    fs::create_dir(&scratch).unwrap();
    fs::write(scratch.join("unrelated.txt"), b"not the server's").unwrap();
    fs::write(scratch.join("stale.spool"), b"even a spool name").unwrap();
    fs::create_dir(fx.root.join(".memex")).unwrap();
    std::os::unix::fs::symlink(&scratch, fx.root.join(".memex").join("tmp")).unwrap();

    let (mut child, _) = fx.serve().await;
    assert_eq!(
        fs::read(scratch.join("unrelated.txt")).unwrap(),
        b"not the server's",
        "start-up did not empty the linked folder"
    );
    assert_eq!(
        fs::read(scratch.join("stale.spool")).unwrap(),
        b"even a spool name",
        "not even a spool-named file behind the link"
    );
    child.stop();
}
