//! WI #363 (Spec #349 R1, R77, R77b, R78, R80, R81, TD2; rulings D5, D19):
//! the `mind-map` note role on the agent channel (MCP) and the role parser.
//!
//! - `Role::parse("mind-map")` is `Role::MindMap`, exact and case-sensitive;
//!   `Role::MindMap.as_str()` is `"mind-map"`.
//! - MCP `create_note` with `role: "mind-map"` creates the note even with
//!   empty content (frontmatter `source`, `agent_id`, `created_at`, `role`),
//!   tagged `inbox` and `agent-authored`; any other role is `role_rule`
//!   ``role must be `daily`, `topic` or `mind-map`, got `<r>` ``.
//! - The `create_note` `role` description (R80) names the three roles, the
//!   map format, the `mind_map` view-state key and the filing exclusion.
//! - `add_to_smart_folder` on a mind map keeps the agent message;
//!   `add_excerpt`, `remove_excerpt` and `add_footer_topic` on a mind map are
//!   `role_rule` `note <id> is a mind map, not a topic note (role: topic)`.
//! - AC 20: no file under `crates/` keeps the old two-role strings.
//!
//! Params are built with `serde_json::from_value(json!(…))` (D23). Temp
//! vaults only; invented note text.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use memex_core::indexer;
use memex_core::notes::{self, CreateNote};
use memex_core::smart_folders as sf;
use memex_core::{Caller, MemexError, SystemClock, Vault};
use memex_mcp::cli::Role;
use memex_mcp::state::AppState;
use memex_mcp::tools::Memex;
use rmcp::handler::server::wrapper::Parameters;
use rusqlite::params;
use serde::de::DeserializeOwned;
use serde_json::{json, Value};
use tempfile::TempDir;

const DAY: &str = "2026-09-05";
const DAY_BODY: &str = "Booked the ferry.\n\nPacked the tent.\n";

fn fresh() -> (TempDir, Arc<AppState>, Memex) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("vault");
    let vault = Vault::create(&path).unwrap();
    let state = Arc::new(AppState::new(vault, path, None));
    let memex = Memex::new(state.clone());
    (dir, state, memex)
}

fn params<T: DeserializeOwned>(v: Value) -> Parameters<T> {
    Parameters(serde_json::from_value(v).expect("params deserialize"))
}

fn parse(resp: &str) -> Value {
    serde_json::from_str(resp).unwrap_or_else(|e| panic!("tool returned non-JSON ({e}): {resp}"))
}

async fn create(memex: &Memex, args: Value) -> Value {
    parse(&memex.create_note(params(args)).await)
}

/// `(title, content_md, frontmatter)` of a note.
async fn stored(state: &AppState, id: &str) -> (String, String, Value) {
    let vault = state.vault.lock().await;
    vault
        .connection_ref()
        .query_row(
            "SELECT title, content_md, frontmatter FROM notes WHERE id = ?",
            [id],
            |r| {
                let fm: String = r.get(2)?;
                Ok((r.get(0)?, r.get(1)?, serde_json::from_str(&fm).unwrap()))
            },
        )
        .unwrap()
}

async fn tags_of(state: &AppState, id: &str) -> Vec<String> {
    let vault = state.vault.lock().await;
    let conn = vault.connection_ref();
    let mut stmt = conn
        .prepare("SELECT tag FROM tags WHERE note_id = ? ORDER BY tag")
        .unwrap();
    let rows = stmt
        .query_map([id], |r| r.get(0))
        .unwrap()
        .collect::<rusqlite::Result<Vec<String>>>()
        .unwrap();
    rows
}

/// Every note's `(id, content_md, frontmatter, version)`, every chip and
/// every membership: what a refused call must leave untouched.
type Snapshot = (
    Vec<(String, String, String, i64)>,
    Vec<(String, String, String)>,
    Vec<(String, String)>,
);

async fn snapshot(state: &AppState) -> Snapshot {
    let vault = state.vault.lock().await;
    let conn = vault.connection_ref();
    let notes = conn
        .prepare("SELECT id, content_md, frontmatter, version FROM notes ORDER BY id")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap();
    let chips = conn
        .prepare(
            "SELECT daily_note_id, topic_note_id, origin FROM footer_chips
             ORDER BY daily_note_id, topic_note_id",
        )
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap();
    let members = conn
        .prepare(
            "SELECT smart_folder_id, note_id FROM smart_folder_members
             ORDER BY smart_folder_id, note_id",
        )
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap();
    (notes, chips, members)
}

/// A note created on the person path and indexed, as the app would.
async fn person_note(state: &AppState, title: &str, body: &str, fm: Option<Value>) -> String {
    let mut vault = state.vault.lock().await;
    let note = notes::create_note_as(
        &mut vault,
        CreateNote {
            title: Some(title.into()),
            content_md: body.into(),
            frontmatter: fm,
        },
        Caller::Person,
    )
    .unwrap_or_else(|e| panic!("create {title}: {e}"));
    indexer::reindex_note(
        vault.connection_mut(),
        note.id.as_str(),
        &note.content_md,
        None,
    )
    .unwrap();
    note.id.to_string()
}

async fn first_block(state: &AppState, note: &str) -> String {
    let vault = state.vault.lock().await;
    vault
        .connection_ref()
        .query_row(
            "SELECT block_id FROM blocks WHERE note_id = ? ORDER BY ord LIMIT 1",
            params![note],
            |r| r.get(0),
        )
        .unwrap()
}

fn role_rule(message: String) -> Value {
    MemexError::RoleRule(message).to_error_json()
}

// ---------------------------------------------------------------------------
// AC 1: the role parser
// ---------------------------------------------------------------------------

#[test]
fn role_parse_accepts_mind_map_exactly_and_names_it_mind_map() {
    assert_eq!(Role::parse("mind-map"), Some(Role::MindMap));
    assert_eq!(Role::MindMap.as_str(), "mind-map");
    for bad in [
        "Mind-Map",
        "mind_map",
        "mindmap",
        "",
        "MIND-MAP",
        " mind-map",
    ] {
        assert_eq!(Role::parse(bad), None, "{bad:?} is not a role");
    }
    assert_eq!(Role::parse("daily"), Some(Role::Daily));
    assert_eq!(Role::parse("topic"), Some(Role::Topic));
    for role in [Role::Daily, Role::Topic, Role::MindMap] {
        assert_eq!(Role::parse(role.as_str()), Some(role), "round trip");
    }
}

// ---------------------------------------------------------------------------
// AC 7: MCP create_note
// ---------------------------------------------------------------------------

#[tokio::test]
async fn create_note_with_role_mind_map_and_empty_content_creates_the_map() {
    let (_dir, state, memex) = fresh();
    let v = create(
        &memex,
        json!({
            "content_md": "",
            "title": "Trip Ideas",
            "role": "mind-map",
            "agent_id": "planner",
        }),
    )
    .await;
    let id = v["note_id"]
        .as_str()
        .unwrap_or_else(|| panic!("create_note failed: {v}"))
        .to_string();

    let (title, content_md, fm) = stored(&state, &id).await;
    assert_eq!(title, "Trip Ideas");
    assert_eq!(content_md, "", "an empty map stays empty");
    let mut keys: Vec<&str> = fm.as_object().unwrap().keys().map(String::as_str).collect();
    keys.sort_unstable();
    assert_eq!(keys, ["agent_id", "created_at", "role", "source"], "{fm}");
    assert_eq!(fm["source"], "agent");
    assert_eq!(fm["agent_id"], "planner");
    assert!(fm["created_at"].is_i64(), "created_at: {fm}");
    assert_eq!(fm["role"], "mind-map");
    assert_eq!(tags_of(&state, &id).await, ["agent-authored", "inbox"]);
}

#[tokio::test]
async fn create_note_with_role_mind_map_keeps_a_bullet_body() {
    let (_dir, state, memex) = fresh();
    let body = "- Flights\n  - Night ferry\n- Packing\n";
    let v = create(
        &memex,
        json!({ "content_md": body, "title": "Trip Ideas", "role": "mind-map" }),
    )
    .await;
    let id = v["note_id"]
        .as_str()
        .unwrap_or_else(|| panic!("create_note failed: {v}"))
        .to_string();
    let (_, content_md, fm) = stored(&state, &id).await;
    assert_eq!(content_md, body);
    assert_eq!(fm["role"], "mind-map");
    assert_eq!(fm["agent_id"], "unknown", "the default agent id");
}

#[tokio::test]
async fn create_note_with_an_unknown_role_names_the_three_roles() {
    let (_dir, state, memex) = fresh();
    let before = snapshot(&state).await;
    for role in ["mind_map", "Mind-Map", "mindmap", "weekly", "TOPIC", ""] {
        let v = create(
            &memex,
            json!({ "content_md": "", "title": "Trip Ideas", "role": role }),
        )
        .await;
        assert_eq!(
            v,
            role_rule(format!(
                "role must be `daily`, `topic` or `mind-map`, got `{role}`"
            )),
            "role {role:?}"
        );
    }
    assert_eq!(snapshot(&state).await, before, "nothing written");
}

// ---------------------------------------------------------------------------
// AC 8: the create_note role description
// ---------------------------------------------------------------------------

#[test]
fn create_note_role_description_names_the_mind_map_format_and_rules() {
    let (tools, _) = Memex::routers();
    let tool = tools
        .list_all()
        .into_iter()
        .find(|t| t.name == "create_note")
        .expect("create_note is listed");
    let tool = serde_json::to_value(&tool).unwrap();
    let desc = tool["inputSchema"]["properties"]["role"]["description"]
        .as_str()
        .unwrap_or_else(|| panic!("a role description: {tool}"));
    // Line breaks in the doc comment are not part of the contract.
    let flat = desc.split_whitespace().collect::<Vec<_>>().join(" ");
    for phrase in [
        "`daily`",
        "`topic`",
        "`mind-map`",
        "`role_rule`",
        "title is the central node",
        "nested bullet list",
        "`mind_map` frontmatter key",
        "agents must not change it",
        "never filing targets",
    ] {
        assert!(flat.contains(phrase), "{phrase:?} in {flat:?}");
    }
}

// ---------------------------------------------------------------------------
// AC 17: an agent adding a mind map to a Smart Folder
// ---------------------------------------------------------------------------

#[tokio::test]
async fn add_to_smart_folder_with_a_mind_map_keeps_the_agent_message() {
    let (_dir, state, memex) = fresh();
    let folder = {
        let mut vault = state.vault.lock().await;
        sf::create_folder(&mut vault, "Trips", None, Caller::Person, &SystemClock)
            .unwrap()
            .id
    };
    let map = person_note(
        &state,
        "Trip Ideas",
        "- Flights\n",
        Some(json!({ "role": "mind-map" })),
    )
    .await;
    let before = snapshot(&state).await;

    let v = parse(
        &memex
            .add_to_smart_folder(params(json!({
                "topic_note_id": map,
                "smart_folder_id": folder,
            })))
            .await,
    );

    assert_eq!(
        v,
        role_rule(
            "\"Trip Ideas\" is not a topic note; an agent can add only notes with role: topic"
                .into()
        )
    );
    assert_eq!(snapshot(&state).await, before, "nothing written");
}

// ---------------------------------------------------------------------------
// AC 18: filing tools on a mind map
// ---------------------------------------------------------------------------

#[tokio::test]
async fn filing_tools_on_a_mind_map_name_the_mind_map_and_write_nothing() {
    let (_dir, state, memex) = fresh();
    let day = person_note(&state, DAY, DAY_BODY, Some(json!({ "role": "daily" }))).await;
    let block = first_block(&state, &day).await;
    let body = format!("- Trip Ideas\n  - ![[{DAY}#^{block}]]\n");
    let map = person_note(
        &state,
        "Trip Ideas",
        &body,
        Some(json!({ "role": "mind-map" })),
    )
    .await;
    let loose = person_note(&state, "Loose Thought", &body, None).await;
    let before = snapshot(&state).await;

    for (target, want) in [
        (
            &map,
            format!("note {map} is a mind map, not a topic note (role: topic)"),
        ),
        (
            &loose,
            format!("note {loose} is not a topic note (role: topic)"),
        ),
    ] {
        let excerpt = json!({ "topic_note_id": target, "date": DAY, "block_ids": [block] });
        let add = parse(&memex.add_excerpt(params(excerpt.clone())).await);
        assert_eq!(add, role_rule(want.clone()), "add_excerpt");
        let remove = parse(&memex.remove_excerpt(params(excerpt)).await);
        assert_eq!(remove, role_rule(want.clone()), "remove_excerpt");
        let chip = parse(
            &memex
                .add_footer_topic(params(json!({ "note_id": day, "topic_note_id": target })))
                .await,
        );
        assert_eq!(chip, role_rule(want), "add_footer_topic");
    }
    assert_eq!(snapshot(&state).await, before, "nothing written");
}

// ---------------------------------------------------------------------------
// AC 20: the old two-role strings are gone
// ---------------------------------------------------------------------------

fn files_under(dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in std::fs::read_dir(dir).unwrap_or_else(|e| panic!("{}: {e}", dir.display())) {
        let path = entry.unwrap().path();
        let name = path.file_name().unwrap().to_string_lossy().into_owned();
        if path.is_dir() {
            if name != "target" && !name.starts_with('.') {
                files_under(&path, out);
            }
        } else {
            out.push(path);
        }
    }
}

#[test]
fn no_file_under_crates_keeps_the_two_role_strings() {
    let crates = Path::new(env!("CARGO_MANIFEST_DIR")).join("..");
    // Built at run time so this file never matches itself.
    let old = [
        ["role must be `", "daily` or `topic`"].concat(),
        ["(daily", " or topic)"].concat(),
    ];
    let mut files = Vec::new();
    files_under(&crates, &mut files);
    assert!(files.len() > 100, "walked crates/: {} files", files.len());
    let mut hits = Vec::new();
    for file in &files {
        let Ok(bytes) = std::fs::read(file) else {
            continue;
        };
        let text = String::from_utf8_lossy(&bytes);
        for needle in &old {
            if text.contains(needle.as_str()) {
                hits.push(format!("{}: {needle}", file.display()));
            }
        }
    }
    assert!(
        hits.is_empty(),
        "old role strings remain:\n{}",
        hits.join("\n")
    );
}
