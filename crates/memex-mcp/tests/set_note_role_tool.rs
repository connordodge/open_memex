//! `set_note_role`: an agent makes a role-less note a topic note, and never
//! changes a role a note already has.

use std::sync::Arc;

use memex_core::canvas::SystemClock;
use memex_core::guide;
use memex_core::notes::{self, create_note_as, get_note, CreateNote, NoteId};
use memex_core::{Caller, Vault};
use memex_mcp::state::AppState;
use memex_mcp::tools::Memex;
use rmcp::handler::server::wrapper::Parameters;
use serde::de::DeserializeOwned;
use serde_json::{json, Value};
use tempfile::TempDir;

const NO_SUCH_NOTE: &str = "01J9ZZZZZZZZZZZZZZZZZZZZZZ";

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

async fn person_note(state: &AppState, title: &str, frontmatter: Value) -> String {
    let mut vault = state.vault.lock().await;
    create_note_as(
        &mut vault,
        CreateNote {
            title: Some(title.into()),
            content_md: "Some text I wrote.\n".into(),
            frontmatter: Some(frontmatter),
        },
        Caller::Person,
    )
    .unwrap_or_else(|e| panic!("create {title}: {e}"))
    .id
    .to_string()
}

async fn stored(state: &AppState, id: &str) -> notes::Note {
    let vault = state.vault.lock().await;
    get_note(&vault, &NoteId::parse(id).unwrap()).unwrap()
}

async fn set_role(memex: &Memex, id: &str, role: &str) -> Value {
    parse(
        &memex
            .set_note_role(params(json!({ "note_id": id, "role": role })))
            .await,
    )
}

fn code(v: &Value) -> &str {
    v["error"]["code"]
        .as_str()
        .unwrap_or_else(|| panic!("expected an error object: {v}"))
}

#[tokio::test]
async fn a_role_less_note_becomes_a_topic_note_keeping_its_text_and_other_frontmatter() {
    let (_d, state, memex) = fresh();
    let id = person_note(&state, "Jump Ideas", json!({ "source": "import" })).await;
    let before = stored(&state, &id).await;

    let v = set_role(&memex, &id, "topic").await;

    assert_eq!(v["note_id"], id, "{v}");
    assert_eq!(v["role"], "topic");
    assert_eq!(v["changed"], true);
    let after = stored(&state, &id).await;
    assert_eq!(v["version"], after.version);
    assert_eq!(
        after.version,
        before.version + 1,
        "the write moves the version"
    );
    assert_eq!(after.frontmatter["role"], "topic");
    assert_eq!(after.frontmatter["source"], "import", "other keys stay");
    assert_eq!(after.title, before.title);
    assert_eq!(after.content_md, before.content_md);
}

#[tokio::test]
async fn after_set_note_role_an_agent_can_put_the_note_in_a_smart_folder() {
    let (_d, state, memex) = fresh();
    let id = person_note(&state, "Jump Ideas", json!({})).await;
    let folder = parse(
        &memex
            .create_smart_folder(params(json!({ "name": "Movement" })))
            .await,
    );
    let folder_id = folder["id"].as_str().expect("folder id").to_string();
    let add = || async {
        parse(
            &memex
                .add_to_smart_folder(params(
                    json!({ "topic_note_id": id, "smart_folder_id": folder_id }),
                ))
                .await,
        )
    };

    assert_eq!(code(&add().await), "role_rule", "refused before");
    set_role(&memex, &id, "topic").await;
    let v = add().await;
    assert_eq!(v["added"], true, "accepted after: {v}");
}

#[tokio::test]
async fn a_note_that_is_already_a_topic_note_writes_nothing() {
    let (_d, state, memex) = fresh();
    let id = person_note(&state, "Player Loop", json!({ "role": "topic" })).await;
    let before = stored(&state, &id).await;

    let v = set_role(&memex, &id, "topic").await;

    assert_eq!(v["changed"], false, "{v}");
    assert_eq!(v["version"], before.version);
    assert_eq!(stored(&state, &id).await.version, before.version);
}

#[tokio::test]
async fn a_role_a_note_already_has_never_changes() {
    let (_d, state, memex) = fresh();
    let cases = [
        ("2026-09-05", json!({ "role": "daily" }), "marker_rule"),
        ("Level Map", json!({ "role": "mind-map" }), "role_rule"),
        ("Odd Note", json!({ "role": "something-else" }), "role_rule"),
    ];
    for (title, fm, want) in cases {
        let id = person_note(&state, title, fm.clone()).await;
        let before = stored(&state, &id).await;
        let v = set_role(&memex, &id, "topic").await;
        assert_eq!(code(&v), want, "{title}: {v}");
        let after = stored(&state, &id).await;
        assert_eq!(after.version, before.version, "{title}: nothing written");
        assert_eq!(after.frontmatter, before.frontmatter, "{title}");
    }
}

#[tokio::test]
async fn the_vault_guide_keeps_its_role() {
    let (_d, state, memex) = fresh();
    let id = {
        let mut vault = state.vault.lock().await;
        guide::get_or_create(&mut vault, &SystemClock, None)
            .expect("create the guide")
            .note_id
    };
    let v = set_role(&memex, &id, "topic").await;
    assert_eq!(code(&v), "guide_rule", "{v}");
    assert_eq!(stored(&state, &id).await.frontmatter["role"], "guide");
}

#[tokio::test]
async fn only_the_topic_role_can_be_set() {
    let (_d, state, memex) = fresh();
    let id = person_note(&state, "Loose Note", json!({})).await;
    for role in ["daily", "mind-map", "guide", ""] {
        let v = set_role(&memex, &id, role).await;
        assert_eq!(code(&v), "role_rule", "role {role:?}: {v}");
    }
    assert!(
        stored(&state, &id).await.frontmatter.get("role").is_none(),
        "the note still has no role"
    );
}

#[tokio::test]
async fn a_note_read_only_for_agents_is_refused() {
    let (_d, state, memex) = fresh();
    let id = person_note(&state, "Private Thoughts", json!({})).await;
    {
        let mut vault = state.vault.lock().await;
        notes::set_agent_read_only(&mut vault, &NoteId::parse(&id).unwrap(), true).unwrap();
    }
    let v = set_role(&memex, &id, "topic").await;
    assert_eq!(code(&v), "read_only_rule", "{v}");
    assert!(stored(&state, &id).await.frontmatter.get("role").is_none());
}

#[tokio::test]
async fn unknown_and_malformed_ids_fail() {
    let (_d, _state, memex) = fresh();
    assert_eq!(
        code(&set_role(&memex, NO_SUCH_NOTE, "topic").await),
        "not_found"
    );
    assert_eq!(
        code(&set_role(&memex, "not-a-ulid", "topic").await),
        "invalid_id"
    );
}
