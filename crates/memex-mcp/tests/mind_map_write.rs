//! WI #364 (Spec #349 R15-R18, R51, TD3, TD4; rulings D4, D5, D7): the only
//! write path for a mind map's view state.
//!
//! - `memex update … --mind-map-json '<json>'` and `PATCH /notes/{note_id}`
//!   with `mind_map` store the value under the note's `mind_map` frontmatter
//!   key, keep every other key as stored, and save the body in the same
//!   update: one version bump.
//! - The value is checked strictly (TD3): an object whose keys are a subset
//!   of `layout`, `collapsed`, `sides`; anything else is `invalid_argument`
//!   with a message starting `invalid mind_map: ` and writes nothing.
//! - Only a `role: mind-map` note takes it; any other note is `role_rule`.
//! - A save whose body equals the stored body skips the reindex.
//!
//! Every vault is a temp dir; notes are written through core before the
//! server's first request. Invented note text throughout.

#[path = "support/server.rs"]
mod server;

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

use memex_core::embedder::{Embedder, FakeEmbedder};
use memex_core::notes::{create_note_as, CreateNote};
use memex_core::{indexer, Caller, SystemClock, Vault};
use memex_mcp::cli::error_json;
use memex_mcp::ops::notes::{self as note_ops, UpdateInput};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use tempfile::TempDir;

use server::{client, make_vault, Reply, TestServer};

const VAULT: &str = "trips";
const BASE: &str = "/vaults/trips/api/v1";
/// A valid ULID no test vault holds.
const UNKNOWN: &str = "01J9Z8Y7X6W5V4T3S2R1Q0P9N8";
/// The agent token the agent-token test's server accepts.
const AGENT_TOKEN: &str = "wi364-agent-token-5d1e8c3a9b7f4e2d6c0a8b1f3e5d7c9a";

const MAP_TITLE: &str = "Lisbon Trip";
const MAP_BODY: &str = "- Getting there\n  - Train from Porto\n- Where to stay\n  - Alfama\n\
                        - Eat & drink\n  - Pastéis de nata\n";
const MAP_BODY_EDITED: &str = "- Getting there\n  - Train from Porto\n  - Night bus\n\
                               - Where to stay\n  - Alfama\n- Eat & drink\n  - Pastéis de nata\n";

/// A mind map's stored frontmatter with keys besides `role`, nested ones
/// included, so a merge that drops or rewrites any of them shows.
fn map_frontmatter() -> Value {
    json!({
        "role": "mind-map",
        "color": "teal",
        "sources": ["notebook", {"page": 3, "note": "Café list"}],
    })
}

/// [`map_frontmatter`] with a stored `mind_map` key.
fn map_frontmatter_with_view() -> Value {
    let mut fm = map_frontmatter();
    fm["mind_map"] = json!({"layout": "right", "collapsed": [["Getting there"]]});
    fm
}

/// `fm` with its `mind_map` key set to `view`.
fn with_view(mut fm: Value, view: Value) -> Value {
    fm["mind_map"] = view;
    fm
}

// ---------------------------------------------------------------------------
// Vault helpers
// ---------------------------------------------------------------------------

/// Creates a note through core on the person path and indexes it; its id.
fn make_note(vault: &Path, title: &str, body: &str, fm: Value) -> String {
    let mut v = Vault::open(vault).unwrap_or_else(|e| panic!("open {}: {e}", vault.display()));
    let note = create_note_as(
        &mut v,
        CreateNote {
            title: Some(title.into()),
            content_md: body.into(),
            frontmatter: Some(fm),
        },
        Caller::Person,
    )
    .unwrap_or_else(|e| panic!("create {title}: {e}"));
    indexer::reindex_note(v.connection_mut(), note.id.as_str(), &note.content_md, None).unwrap();
    note.id.to_string()
}

fn db(vault: &Path) -> Connection {
    Connection::open(vault.join("memex.db")).expect("open memex.db")
}

/// `(title, content_md, frontmatter, version)` of a note.
fn note_row(vault: &Path, id: &str) -> (String, String, String, i64) {
    db(vault)
        .query_row(
            "SELECT title, content_md, frontmatter, version FROM notes WHERE id = ?",
            params![id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .optional()
        .unwrap()
        .unwrap_or_else(|| panic!("note {id} exists"))
}

/// The stored frontmatter of a note, parsed.
fn stored_fm(vault: &Path, id: &str) -> Value {
    let raw = note_row(vault, id).2;
    serde_json::from_str(&raw).unwrap_or_else(|e| panic!("frontmatter is JSON ({e}): {raw}"))
}

// ---------------------------------------------------------------------------
// Harness: a server vault and an identical CLI vault
// ---------------------------------------------------------------------------

struct Env {
    srv: TestServer,
    cli_root: TempDir,
}

impl Env {
    async fn start() -> Self {
        Self::start_with(|c| c).await
    }

    async fn start_with(
        edit: impl FnOnce(memex_mcp::server::ServerConfig) -> memex_mcp::server::ServerConfig,
    ) -> Self {
        let root = tempfile::tempdir().unwrap();
        make_vault(root.path(), VAULT);
        let cli_root = tempfile::tempdir().unwrap();
        make_vault(cli_root.path(), VAULT);
        Self {
            srv: TestServer::start_with(root, edit).await,
            cli_root,
        }
    }

    fn server_vault(&self) -> PathBuf {
        std::path::absolute(self.srv.root().join(VAULT)).unwrap()
    }

    fn cli_vault(&self) -> PathBuf {
        std::path::absolute(self.cli_root.path().join(VAULT)).unwrap()
    }

    /// The same note on both copies: `(server id, CLI id)`.
    fn note(&self, title: &str, body: &str, fm: Value) -> (String, String) {
        (
            make_note(&self.server_vault(), title, body, fm.clone()),
            make_note(&self.cli_vault(), title, body, fm),
        )
    }

    /// `PATCH <BASE>/notes/<id>` with the access token.
    async fn patch(&self, id: &str, body: &Value) -> Reply {
        self.patch_as(id, body, &self.srv.bearer()).await
    }

    async fn patch_as(&self, id: &str, body: &Value, authorization: &str) -> Reply {
        let req = client()
            .patch(self.srv.url(&format!("{BASE}/notes/{id}")))
            .header("authorization", authorization)
            .json(body);
        Reply::read(req.send().await.expect("send request")).await
    }

    /// `memex update --vault <cli vault> --note-id <id> …` with `stdin`.
    fn cli_update(&self, id: &str, args: &[&str], stdin: &str) -> Cli {
        let vault = self.cli_vault();
        let mut full: Vec<String> = vec![
            "update".into(),
            "--vault".into(),
            vault.to_string_lossy().into_owned(),
            "--note-id".into(),
            id.into(),
        ];
        full.extend(args.iter().map(|s| s.to_string()));
        run_cli(&full, stdin)
    }
}

/// What a `memex` run printed.
struct Cli {
    ok: bool,
    stdout: String,
    stderr: String,
}

impl Cli {
    fn json(&self) -> Value {
        assert!(self.ok, "memex failed: {}", self.stderr);
        serde_json::from_str(self.stdout.trim())
            .unwrap_or_else(|e| panic!("memex stdout is not JSON ({e}): {}", self.stdout))
    }

    /// The C1 body of a failed run (its last JSON stderr line).
    fn error(&self) -> Value {
        assert!(!self.ok, "memex succeeded: {}", self.stdout);
        let line = self
            .stderr
            .lines()
            .rev()
            .find(|l| l.trim_start().starts_with('{'))
            .unwrap_or_else(|| panic!("no C1 line in stderr: {}", self.stderr));
        serde_json::from_str(line).expect("C1 stderr line is JSON")
    }
}

fn run_cli(args: &[String], stdin: &str) -> Cli {
    let mut child = Command::new(env!("CARGO_BIN_EXE_memex"))
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn memex");
    child
        .stdin
        .as_mut()
        .unwrap()
        .write_all(stdin.as_bytes())
        .unwrap();
    drop(child.stdin.take());
    let out = child.wait_with_output().expect("wait for memex");
    Cli {
        ok: out.status.success(),
        stdout: String::from_utf8(out.stdout).unwrap(),
        stderr: String::from_utf8(out.stderr).unwrap(),
    }
}

fn assert_c1(reply: &Reply, status: u16, code: &str) {
    assert_eq!(reply.status, status, "want {code}; body: {}", reply.body);
    assert_eq!(reply.c1_code(), code, "body: {}", reply.body);
}

/// The keys of a JSON object, sorted.
fn keys(v: &Value) -> Vec<String> {
    let mut k: Vec<String> = v
        .as_object()
        .unwrap_or_else(|| panic!("an object: {v}"))
        .keys()
        .cloned()
        .collect();
    k.sort();
    k
}

fn assert_update_output(out: &Value, id: &str, version: i64) {
    assert_eq!(
        keys(out),
        ["note_id", "updated_at", "version"],
        "the update output is unchanged: {out}"
    );
    assert_eq!(out["note_id"], id, "{out}");
    assert_eq!(out["version"], version, "{out}");
    assert!(out["updated_at"].is_i64(), "{out}");
}

fn assert_invalid_mind_map_message(error: &Value, what: &str) {
    assert_eq!(
        error["error"]["code"], "invalid_argument",
        "{what}: {error}"
    );
    let message = error["error"]["message"].as_str().unwrap_or_default();
    assert!(
        message.starts_with("invalid mind_map: "),
        "{what}: the message starts `invalid mind_map: `: {error}"
    );
}

// ---------------------------------------------------------------------------
// AC 1: CLI, the stored body plus --mind-map-json
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cli_mind_map_json_with_the_stored_body_merges_the_key_and_bumps_the_version_once() {
    let env = Env::start().await;
    let (_, id) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter());
    let before = note_row(&env.cli_vault(), &id);

    let cli = env.cli_update(
        &id,
        &[
            "--expected-version",
            &before.3.to_string(),
            "--mind-map-json",
            r#"{"layout":"right"}"#,
        ],
        MAP_BODY,
    );

    assert_update_output(&cli.json(), &id, before.3 + 1);
    let after = note_row(&env.cli_vault(), &id);
    assert_eq!(after.3, before.3 + 1, "one version bump");
    assert_eq!(after.0, before.0, "title unchanged");
    assert_eq!(after.1, MAP_BODY, "body unchanged");
    assert_eq!(
        stored_fm(&env.cli_vault(), &id),
        with_view(map_frontmatter(), json!({"layout": "right"})),
        "the old frontmatter with only `mind_map` set"
    );
}

/// A new `mind_map` replaces the stored one whole; it is not merged into it.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cli_mind_map_json_replaces_a_stored_mind_map_whole() {
    let env = Env::start().await;
    let (_, id) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view());
    let before = note_row(&env.cli_vault(), &id);

    let view = json!({"sides": {"Where to stay": "left"}});
    let cli = env.cli_update(
        &id,
        &[
            "--expected-version",
            &before.3.to_string(),
            "--mind-map-json",
            &view.to_string(),
        ],
        MAP_BODY,
    );

    assert_update_output(&cli.json(), &id, before.3 + 1);
    assert_eq!(
        stored_fm(&env.cli_vault(), &id),
        with_view(map_frontmatter(), view),
        "the stored `mind_map` is the new value only"
    );
}

// ---------------------------------------------------------------------------
// AC 2: CLI, a changed body and --mind-map-json in one update
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cli_mind_map_json_with_a_changed_body_stores_both_in_one_update() {
    let env = Env::start().await;
    let (_, id) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view());
    let before = note_row(&env.cli_vault(), &id);

    let view = json!({"layout": "balanced", "collapsed": [[], ["Eat & drink", "Pastéis de nata"]]});
    let cli = env.cli_update(
        &id,
        &[
            "--expected-version",
            &before.3.to_string(),
            "--mind-map-json",
            &view.to_string(),
        ],
        MAP_BODY_EDITED,
    );

    assert_update_output(&cli.json(), &id, before.3 + 1);
    let after = note_row(&env.cli_vault(), &id);
    assert_eq!(after.3, before.3 + 1, "exactly one version bump");
    assert_eq!(after.1, MAP_BODY_EDITED, "the new body is stored");
    assert_eq!(
        stored_fm(&env.cli_vault(), &id),
        with_view(map_frontmatter(), view),
        "the merged frontmatter is stored"
    );
}

// ---------------------------------------------------------------------------
// AC 3: PATCH stores what the CLI stores
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn patch_mind_map_stores_what_the_cli_stores_on_an_identical_vault_copy() {
    let env = Env::start().await;
    let (sid, cid) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter());
    let before = note_row(&env.server_vault(), &sid);
    assert_eq!(before, note_row(&env.cli_vault(), &cid), "identical copies");

    let view = json!({"collapsed": [[], ["Getting there"]], "sides": {"Where to stay": "left"}});
    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": before.3, "content_md": MAP_BODY, "mind_map": view}),
        )
        .await;
    assert_eq!(reply.status, 200, "{}", reply.body);
    assert_update_output(&reply.json(), &sid, before.3 + 1);

    let cli = env.cli_update(
        &cid,
        &[
            "--expected-version",
            &before.3.to_string(),
            "--mind-map-json",
            &view.to_string(),
        ],
        MAP_BODY,
    );
    assert_update_output(&cli.json(), &cid, before.3 + 1);

    let server_row = note_row(&env.server_vault(), &sid);
    assert_eq!(
        server_row,
        note_row(&env.cli_vault(), &cid),
        "PATCH stores what memex update stores"
    );
    assert_eq!(
        stored_fm(&env.server_vault(), &sid),
        with_view(map_frontmatter(), view),
        "the stored frontmatter"
    );
}

/// PATCH with a changed body and `mind_map` stores both in one update.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn patch_mind_map_with_a_changed_body_stores_both_with_one_version_bump() {
    let env = Env::start().await;
    let (sid, _) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter());
    let before = note_row(&env.server_vault(), &sid);

    let view = json!({"layout": "right"});
    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": before.3, "content_md": MAP_BODY_EDITED, "mind_map": view}),
        )
        .await;
    assert_eq!(reply.status, 200, "{}", reply.body);
    assert_update_output(&reply.json(), &sid, before.3 + 1);
    let after = note_row(&env.server_vault(), &sid);
    assert_eq!(after.3, before.3 + 1, "exactly one version bump");
    assert_eq!(after.1, MAP_BODY_EDITED);
    assert_eq!(
        stored_fm(&env.server_vault(), &sid),
        with_view(map_frontmatter(), view)
    );
}

// ---------------------------------------------------------------------------
// AC 4: PATCH without mind_map, or with null, keeps it
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn patch_without_mind_map_keeps_it_and_with_null_keeps_it_too() {
    let env = Env::start().await;
    let (sid, _) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view());
    let before = note_row(&env.server_vault(), &sid);

    // A released client's save: no `mind_map` field.
    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": before.3, "content_md": MAP_BODY_EDITED}),
        )
        .await;
    assert_eq!(reply.status, 200, "{}", reply.body);
    let after = note_row(&env.server_vault(), &sid);
    assert_eq!(after.1, MAP_BODY_EDITED, "the body is saved");
    assert_eq!(after.2, before.2, "frontmatter byte-for-byte as stored");

    // `"mind_map": null` is unchanged too.
    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": after.3, "content_md": MAP_BODY, "mind_map": null}),
        )
        .await;
    assert_eq!(reply.status, 200, "{}", reply.body);
    let last = note_row(&env.server_vault(), &sid);
    assert_eq!(last.1, MAP_BODY);
    assert_eq!(last.3, after.3 + 1);
    assert_eq!(last.2, before.2, "frontmatter byte-for-byte as stored");
    assert_eq!(
        stored_fm(&env.server_vault(), &sid),
        map_frontmatter_with_view()
    );
}

// ---------------------------------------------------------------------------
// AC 5: {} is accepted and stored as {}
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_empty_mind_map_object_is_accepted_and_stored_as_an_empty_object() {
    let env = Env::start().await;
    let (sid, cid) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view());
    let before = note_row(&env.server_vault(), &sid);

    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": before.3, "content_md": MAP_BODY, "mind_map": {}}),
        )
        .await;
    assert_eq!(reply.status, 200, "{}", reply.body);
    assert_update_output(&reply.json(), &sid, before.3 + 1);
    assert_eq!(
        stored_fm(&env.server_vault(), &sid),
        with_view(map_frontmatter(), json!({})),
        "PATCH: `mind_map` is stored as {{}}"
    );

    let cli = env.cli_update(
        &cid,
        &[
            "--expected-version",
            &before.3.to_string(),
            "--mind-map-json",
            "{}",
        ],
        MAP_BODY,
    );
    assert_update_output(&cli.json(), &cid, before.3 + 1);
    assert_eq!(
        stored_fm(&env.cli_vault(), &cid),
        with_view(map_frontmatter(), json!({})),
        "CLI: `mind_map` is stored as {{}}"
    );
}

// ---------------------------------------------------------------------------
// AC 6: every invalid value is 400 invalid_argument and writes nothing
// ---------------------------------------------------------------------------

/// The AC 6 values, each refused by the strict reader (TD3).
fn ac6_invalid_values() -> Vec<Value> {
    vec![
        json!({"layout": "left"}),
        json!({"layout": 3}),
        json!({"zoom": 1}),
        json!({"collapsed": ["Getting there"]}),
        json!({"collapsed": [[1]]}),
        json!({"sides": {"Where to stay": "up"}}),
        json!({"sides": []}),
        json!([]),
        json!("balanced"),
    ]
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn each_invalid_mind_map_is_400_invalid_argument_and_writes_nothing() {
    let env = Env::start().await;
    let (sid, cid) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view());
    let before = note_row(&env.server_vault(), &sid);
    let cli_before = note_row(&env.cli_vault(), &cid);

    for value in ac6_invalid_values() {
        // A changed body too, so a write of either part shows.
        let reply = env
            .patch(
                &sid,
                &json!({"expected_version": before.3, "content_md": MAP_BODY_EDITED, "mind_map": value}),
            )
            .await;
        assert_c1(&reply, 400, "invalid_argument");
        assert_invalid_mind_map_message(&reply.json(), &format!("PATCH {value}"));
        assert_eq!(
            note_row(&env.server_vault(), &sid),
            before,
            "PATCH {value} wrote nothing"
        );

        let cli = env.cli_update(
            &cid,
            &[
                "--expected-version",
                &cli_before.3.to_string(),
                "--mind-map-json",
                &value.to_string(),
            ],
            MAP_BODY_EDITED,
        );
        assert_invalid_mind_map_message(&cli.error(), &format!("CLI {value}"));
        assert_eq!(
            note_row(&env.cli_vault(), &cid),
            cli_before,
            "CLI {value} wrote nothing"
        );
    }
}

// ---------------------------------------------------------------------------
// AC 7: --mind-map-json that is not JSON
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cli_mind_map_json_that_is_not_json_is_invalid_argument_and_writes_nothing() {
    let env = Env::start().await;
    let (_, id) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view());
    let before = note_row(&env.cli_vault(), &id);

    for text in ["not json", "{\"layout\":", ""] {
        let cli = env.cli_update(
            &id,
            &[
                "--expected-version",
                &before.3.to_string(),
                "--mind-map-json",
                text,
            ],
            MAP_BODY_EDITED,
        );
        assert_eq!(
            cli.error()["error"]["code"],
            "invalid_argument",
            "{text:?}: {}",
            cli.stderr
        );
        assert_eq!(
            note_row(&env.cli_vault(), &id),
            before,
            "{text:?} wrote nothing"
        );
    }
}

// ---------------------------------------------------------------------------
// AC 8: a note that is not a mind map is role_rule
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_mind_map_sent_to_a_topic_a_role_less_or_a_daily_note_is_role_rule_and_writes_nothing() {
    let env = Env::start().await;
    let notes = [
        (
            "topic",
            env.note(
                "Packing",
                "Light layers.\n",
                json!({"role": "topic", "color": "teal"}),
            ),
        ),
        (
            "role-less",
            env.note("Loose Thoughts", "Trains are calm.\n", json!({})),
        ),
        (
            "daily",
            env.note(
                "2026-11-03",
                "Booked the train.\n",
                json!({"role": "daily"}),
            ),
        ),
    ];

    for (what, (sid, cid)) in &notes {
        let before = note_row(&env.server_vault(), sid);
        let reply = env
            .patch(
                sid,
                &json!({"expected_version": before.3, "content_md": before.1, "mind_map": {"layout": "right"}}),
            )
            .await;
        assert_c1(&reply, 422, "role_rule");
        assert_eq!(
            reply.json()["error"]["message"],
            format!("note {sid} is not a mind map (role: mind-map)"),
            "{what}"
        );
        assert_eq!(
            note_row(&env.server_vault(), sid),
            before,
            "{what}: PATCH wrote nothing"
        );

        let cli_before = note_row(&env.cli_vault(), cid);
        let cli = env.cli_update(
            cid,
            &[
                "--expected-version",
                &cli_before.3.to_string(),
                "--mind-map-json",
                r#"{"layout":"right"}"#,
            ],
            &cli_before.1,
        );
        let error = cli.error();
        assert_eq!(error["error"]["code"], "role_rule", "{what}: {error}");
        assert_eq!(
            error["error"]["message"],
            format!("note {cid} is not a mind map (role: mind-map)"),
            "{what}"
        );
        assert_eq!(
            note_row(&env.cli_vault(), cid),
            cli_before,
            "{what}: CLI wrote nothing"
        );
    }
}

/// The role rule wins over a stale version, and a bad value is refused
/// before the note's role is checked.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn role_rule_comes_before_version_conflict_and_invalid_argument_before_role_rule() {
    let env = Env::start().await;
    let (sid, _) = env.note("Packing", "Light layers.\n", json!({"role": "topic"}));
    let before = note_row(&env.server_vault(), &sid);

    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": before.3 + 4, "content_md": before.1, "mind_map": {"layout": "right"}}),
        )
        .await;
    assert_c1(&reply, 422, "role_rule");

    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": before.3, "content_md": before.1, "mind_map": {"zoom": 1}}),
        )
        .await;
    assert_c1(&reply, 400, "invalid_argument");
    assert_invalid_mind_map_message(&reply.json(), "bad value on a topic note");
    assert_eq!(
        note_row(&env.server_vault(), &sid),
        before,
        "nothing written"
    );
}

// ---------------------------------------------------------------------------
// AC 9: a stale version is version_conflict; an unknown id is not_found
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_stale_version_with_a_valid_mind_map_is_version_conflict_and_an_unknown_id_is_not_found()
{
    let env = Env::start().await;
    let (sid, cid) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter());
    let before = note_row(&env.server_vault(), &sid);
    let cli_before = note_row(&env.cli_vault(), &cid);
    let stale = before.3 + 1;
    let view = json!({"layout": "right"});

    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": stale, "content_md": MAP_BODY, "mind_map": view}),
        )
        .await;
    assert_c1(&reply, 409, "version_conflict");
    assert_eq!(reply.json()["error"]["expected"], stale);
    assert_eq!(reply.json()["error"]["current"], before.3);
    assert_eq!(
        note_row(&env.server_vault(), &sid),
        before,
        "PATCH wrote nothing"
    );

    let cli = env.cli_update(
        &cid,
        &[
            "--expected-version",
            &stale.to_string(),
            "--mind-map-json",
            &view.to_string(),
        ],
        MAP_BODY,
    );
    let error = cli.error();
    assert_eq!(error["error"]["code"], "version_conflict", "{error}");
    assert_eq!(error["error"]["expected"], stale);
    assert_eq!(error["error"]["current"], before.3);
    assert_eq!(
        note_row(&env.cli_vault(), &cid),
        cli_before,
        "CLI wrote nothing"
    );

    // The version was the only problem: the current one stores the value.
    let reply = env
        .patch(
            &sid,
            &json!({"expected_version": before.3, "content_md": MAP_BODY, "mind_map": view}),
        )
        .await;
    assert_eq!(reply.status, 200, "{}", reply.body);
    assert_eq!(
        stored_fm(&env.server_vault(), &sid),
        with_view(map_frontmatter(), view.clone())
    );

    // An unknown note id.
    let reply = env
        .patch(
            UNKNOWN,
            &json!({"expected_version": 1, "content_md": MAP_BODY, "mind_map": view}),
        )
        .await;
    assert_c1(&reply, 404, "not_found");
    let cli = env.cli_update(
        UNKNOWN,
        &[
            "--expected-version",
            "1",
            "--mind-map-json",
            &view.to_string(),
        ],
        MAP_BODY,
    );
    assert_eq!(cli.error()["error"]["code"], "not_found");
}

// ---------------------------------------------------------------------------
// AC 10: an unchanged body skips the reindex (counting embedder)
// ---------------------------------------------------------------------------

/// An embedder that counts its batches and the texts it embeds.
struct CountingEmbedder {
    inner: FakeEmbedder,
    batches: Arc<AtomicUsize>,
    texts: Arc<AtomicUsize>,
}

impl CountingEmbedder {
    fn new() -> Self {
        Self {
            inner: FakeEmbedder::new(8),
            batches: Arc::new(AtomicUsize::new(0)),
            texts: Arc::new(AtomicUsize::new(0)),
        }
    }

    /// `(batches, texts)` so far.
    fn calls(&self) -> (usize, usize) {
        (
            self.batches.load(Ordering::SeqCst),
            self.texts.load(Ordering::SeqCst),
        )
    }
}

impl Embedder for CountingEmbedder {
    fn model_version(&self) -> &str {
        self.inner.model_version()
    }

    fn dimension(&self) -> usize {
        self.inner.dimension()
    }

    fn embed_batch(&self, texts: &[String]) -> memex_core::Result<Vec<Vec<f32>>> {
        self.batches.fetch_add(1, Ordering::SeqCst);
        self.texts.fetch_add(texts.len(), Ordering::SeqCst);
        self.inner.embed_batch(texts)
    }
}

/// A vault on disk for the op-level tests.
struct OpFx {
    _dir: TempDir,
    path: PathBuf,
    vault: Vault,
}

impl OpFx {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vault");
        let vault = Vault::create(&path).unwrap();
        Self {
            _dir: dir,
            path,
            vault,
        }
    }

    /// A note created through core and indexed with `embedder`.
    fn note(&mut self, title: &str, body: &str, fm: Value, embedder: &dyn Embedder) -> String {
        let note = create_note_as(
            &mut self.vault,
            CreateNote {
                title: Some(title.into()),
                content_md: body.into(),
                frontmatter: Some(fm),
            },
            Caller::Person,
        )
        .unwrap();
        indexer::reindex_note(
            self.vault.connection_mut(),
            note.id.as_str(),
            &note.content_md,
            Some(embedder),
        )
        .unwrap();
        note.id.to_string()
    }

    fn row(&self, id: &str) -> (String, String, String, i64) {
        note_row(&self.path, id)
    }

    /// `(id, ord, content, embed_model_version)` of a note's chunk rows.
    fn chunks(&self, id: &str) -> Vec<(String, i64, String, Option<String>)> {
        let conn = db(&self.path);
        let mut stmt = conn
            .prepare(
                "SELECT id, ord, content, embed_model_version FROM chunks
                 WHERE note_id = ? ORDER BY ord",
            )
            .unwrap();
        let rows = stmt
            .query_map(params![id], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))
            })
            .unwrap();
        rows.map(|r| r.unwrap()).collect()
    }

    fn update(
        &mut self,
        id: &str,
        body: &str,
        mind_map: Option<Value>,
        embedder: &dyn Embedder,
    ) -> anyhow::Result<note_ops::UpdateOutput> {
        let version = self.row(id).3;
        note_ops::update(
            &mut self.vault,
            UpdateInput {
                note_id: id.to_string(),
                expected_version: version,
                content_md: body.to_string(),
                mind_map,
                ..Default::default()
            },
            &SystemClock,
            Some(embedder),
        )
    }
}

#[test]
fn an_update_with_the_stored_body_makes_no_embedder_calls_and_keeps_the_chunk_rows() {
    let emb = CountingEmbedder::new();
    let mut f = OpFx::new();
    let map = f.note(MAP_TITLE, MAP_BODY, map_frontmatter(), &emb);
    let topic = f.note(
        "Packing",
        "Light layers for the hills.\n\nA small umbrella.\n",
        json!({"role": "topic"}),
        &emb,
    );
    let map_chunks = f.chunks(&map);
    let topic_chunks = f.chunks(&topic);
    assert!(!map_chunks.is_empty(), "the map is indexed");
    assert!(!topic_chunks.is_empty(), "the topic note is indexed");

    // A fold, side or layout save: the stored body and a `mind_map`.
    let start = emb.calls();
    let version = f.row(&map).3;
    let out = f
        .update(
            &map,
            MAP_BODY,
            Some(json!({"collapsed": [["Getting there"]]})),
            &emb,
        )
        .unwrap();
    assert_eq!(out.version, version + 1, "the save happened");
    assert_eq!(
        stored_fm(&f.path, &map)["mind_map"],
        json!({"collapsed": [["Getting there"]]}),
        "the view state is stored"
    );
    assert_eq!(emb.calls(), start, "a view-state save embeds nothing");
    assert_eq!(f.chunks(&map), map_chunks, "the chunk rows are untouched");

    // The stored body without `mind_map`, on a map and on any other note.
    f.update(&map, MAP_BODY, None, &emb).unwrap();
    assert_eq!(emb.calls(), start, "an unchanged map body embeds nothing");
    assert_eq!(f.chunks(&map), map_chunks, "the map's chunk rows");
    let topic_body = f.row(&topic).1;
    f.update(&topic, &topic_body, None, &emb).unwrap();
    assert_eq!(emb.calls(), start, "an unchanged topic body embeds nothing");
    assert_eq!(f.chunks(&topic), topic_chunks, "the topic's chunk rows");
}

#[test]
fn an_update_that_changes_the_body_reindexes_as_today_with_or_without_mind_map() {
    let emb = CountingEmbedder::new();
    let mut f = OpFx::new();
    let map = f.note(MAP_TITLE, MAP_BODY, map_frontmatter(), &emb);
    let topic = f.note(
        "Packing",
        "Light layers for the hills.\n",
        json!({"role": "topic"}),
        &emb,
    );

    // Today's cost of indexing a body: one batch, one text per chunk.
    let reference = CountingEmbedder::new();
    let mut r = OpFx::new();
    r.note(MAP_TITLE, MAP_BODY_EDITED, map_frontmatter(), &reference);
    let today = reference.calls();
    assert_eq!(today.0, 1, "indexing a body is one batch");

    let old_chunks = f.chunks(&map);
    let start = emb.calls();
    f.update(
        &map,
        MAP_BODY_EDITED,
        Some(json!({"layout": "right"})),
        &emb,
    )
    .unwrap();
    let after = emb.calls();
    assert_eq!(
        (after.0 - start.0, after.1 - start.1),
        today,
        "a body change with `mind_map` embeds as today"
    );
    assert_eq!(
        stored_fm(&f.path, &map)["mind_map"],
        json!({"layout": "right"}),
        "the body and `mind_map` are saved together"
    );
    let new_chunks = f.chunks(&map);
    assert_ne!(new_chunks, old_chunks, "the chunk rows are rebuilt");
    assert!(
        new_chunks.iter().any(|c| c.2.contains("Night bus")),
        "the new text is indexed: {new_chunks:?}"
    );

    let start = emb.calls();
    f.update(&topic, "Light layers and boots.\n", None, &emb)
        .unwrap();
    let after = emb.calls();
    assert_eq!(
        after.0 - start.0,
        1,
        "a body change without `mind_map` embeds"
    );
    assert!(
        f.chunks(&topic).iter().any(|c| c.2.contains("boots")),
        "the topic's new text is indexed"
    );
}

// ---------------------------------------------------------------------------
// AC 11: the agent token cannot PATCH
// ---------------------------------------------------------------------------

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn patch_mind_map_with_the_agent_token_is_403_agent_token_not_allowed_and_writes_nothing() {
    let env = Env::start_with(|c| c.with_agent_token(AGENT_TOKEN)).await;
    let (sid, _) = env.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view());
    let before = note_row(&env.server_vault(), &sid);

    let reply = env
        .patch_as(
            &sid,
            &json!({"expected_version": before.3, "content_md": MAP_BODY_EDITED, "mind_map": {"layout": "balanced"}}),
            &format!("Bearer {AGENT_TOKEN}"),
        )
        .await;
    assert_c1(&reply, 403, "agent_token_not_allowed");
    assert_eq!(
        note_row(&env.server_vault(), &sid),
        before,
        "nothing written"
    );
}

// ---------------------------------------------------------------------------
// AC 14: the shared view-state cases (D4)
// ---------------------------------------------------------------------------

fn view_state_cases() -> Vec<(String, Value, String)> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../app/test/fixtures/mind_map/view_state_cases.json");
    let raw =
        std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
    let file: Value = serde_json::from_str(&raw).expect("view_state_cases.json is JSON");
    assert_eq!(file["format"], 1, "the cases file format");
    file["cases"]
        .as_array()
        .expect("a cases array")
        .iter()
        .map(|c| {
            (
                c["name"].as_str().expect("a case name").to_string(),
                c["input"].clone(),
                c["strict"].as_str().expect("a strict verdict").to_string(),
            )
        })
        .collect()
}

/// Runs `values` through the op on one mind map: `Ok` values must be stored
/// as given with one version bump; refused ones must be `invalid_argument`
/// with the `invalid mind_map: ` message and write nothing.
fn assert_strict(values: &[(String, Value, bool)]) {
    let emb = CountingEmbedder::new();
    let mut f = OpFx::new();
    let id = f.note(MAP_TITLE, MAP_BODY, map_frontmatter_with_view(), &emb);
    for (name, value, ok) in values {
        let before = f.row(&id);
        let result = f.update(&id, MAP_BODY, Some(value.clone()), &emb);
        if *ok {
            let out = result
                .unwrap_or_else(|e| panic!("{name}: {value} is valid, got {}", error_json(&e)));
            assert_eq!(out.version, before.3 + 1, "{name}: one version bump");
            assert_eq!(
                stored_fm(&f.path, &id),
                with_view(map_frontmatter(), value.clone()),
                "{name}: stored as given"
            );
        } else {
            let err = match result {
                Ok(out) => panic!("{name}: {value} must be refused, got {out:?}"),
                Err(e) => error_json(&e),
            };
            assert_invalid_mind_map_message(&err, name);
            assert_eq!(f.row(&id), before, "{name}: nothing written");
        }
    }
}

#[test]
fn every_shared_view_state_case_meets_the_strict_validator() {
    let cases = view_state_cases();
    let ok = cases.iter().filter(|c| c.2 == "ok").count();
    let refused = cases.iter().filter(|c| c.2 == "invalid_argument").count();
    assert_eq!(
        ok + refused,
        cases.len(),
        "every case is ok or invalid_argument"
    );
    assert!(ok > 0 && refused > 0, "the file holds both kinds");
    let values: Vec<(String, Value, bool)> = cases
        .into_iter()
        .map(|(name, input, strict)| (name, input, strict == "ok"))
        .collect();
    assert_strict(&values);
}

/// TD3 beyond the shared cases: every allowed value and shape is accepted,
/// and each wrong type at each level is refused.
#[test]
fn strict_validator_accepts_each_allowed_value_and_refuses_each_wrong_type() {
    let accepted = [
        json!({}),
        json!({"layout": "balanced"}),
        json!({"layout": "right"}),
        json!({"collapsed": []}),
        json!({"collapsed": [[]]}),
        json!({"collapsed": [["Eat & drink", "Pastéis de nata"], ["Getting there"]]}),
        json!({"sides": {}}),
        json!({"sides": {"Where to stay": "left"}}),
        json!({"sides": {"Where to stay": "right", "Eat & drink": "left"}}),
        json!({
            "layout": "balanced",
            "collapsed": [[], ["Getting there"], ["Eat & drink", "Pastéis de nata"]],
            "sides": {"Where to stay": "left"}
        }),
    ];
    let refused = [
        json!({"layout": null}),
        json!({"layout": "Right"}),
        json!({"layout": ["right"]}),
        json!({"collapsed": null}),
        json!({"collapsed": {}}),
        json!({"collapsed": "Getting there"}),
        json!({"collapsed": [["Getting there", null]]}),
        json!({"collapsed": [[["Getting there"]]]}),
        json!({"sides": null}),
        json!({"sides": "left"}),
        json!({"sides": {"Where to stay": null}}),
        json!({"sides": {"Where to stay": "Left"}}),
        json!({"sides": {"Where to stay": ["left"]}}),
        json!({"layout": "right", "Layout": "right"}),
        json!({"mind_map": {}}),
        json!(true),
        json!(3),
    ];
    let mut values: Vec<(String, Value, bool)> = Vec::new();
    values.extend(
        accepted
            .into_iter()
            .map(|v| (format!("accept {v}"), v, true)),
    );
    values.extend(
        refused
            .into_iter()
            .map(|v| (format!("refuse {v}"), v, false)),
    );
    assert_strict(&values);
}
