//! WI #363 (Spec #349 R1, R77, R77a, R77b, R81, TD2, TD8; rulings D5, D19):
//! the `mind-map` note role in core.
//!
//! - `app_reads::notes::{list_notes, all_titles}` rows carry `role`: the
//!   frontmatter `role` when it is a JSON string, else `None` (role-less,
//!   invalid-JSON frontmatter, a number, an array, `null`).
//! - `app_reads::topics::unsorted_notes` leaves out `role: mind-map` notes;
//!   role-less and topic notes in no folder stay listed.
//! - Smart Folders: a person adding a mind map is `RoleRule` with
//!   `Mind maps can't go in Smart Folders yet.`; an agent keeps the
//!   "not a topic note" message. No membership is written either way.
//! - Filing: `add_excerpt`, `remove_excerpt`, `remove_excerpt_block` and the
//!   footer chip (`set_chip`, `agent_set_chip`) targeting a mind map are
//!   `RoleRule` with `note <id> is a mind map, not a topic note (role: topic)`;
//!   every other non-topic note keeps `note <id> is not a topic note (role:
//!   topic)`. Nothing is written.
//!
//! Real SQLite, temp vaults only; invented note text.

use std::cell::Cell;

use memex_core::app_reads::notes::{all_titles, list_notes, list_notes_with_role};
use memex_core::app_reads::topics::unsorted_notes;
use memex_core::excerpts::{add_excerpt, remove_excerpt, remove_excerpt_block};
use memex_core::footer::{self, ChipOrigin};
use memex_core::indexer;
use memex_core::notes::{create_note_as, get_note, CreateNote, NoteId};
use memex_core::smart_folders as sf;
use memex_core::{Caller, Clock, MemexError, Vault};
use rusqlite::params;
use serde_json::{json, Value};
use tempfile::TempDir;

const T0: i64 = 1_760_000_000_000;
const DAY: &str = "2026-09-05";
const DAY_BODY: &str = "Booked the ferry.\n\nPacked the tent.\n";

struct FakeClock(Cell<i64>);

impl Clock for FakeClock {
    fn now_ms(&self) -> i64 {
        self.0.get()
    }
}

fn clock() -> FakeClock {
    FakeClock(Cell::new(T0))
}

fn fresh() -> (TempDir, Vault) {
    let dir = tempfile::tempdir().unwrap();
    let vault = Vault::create(dir.path().join("vault")).unwrap();
    (dir, vault)
}

/// A note row written straight into `notes`: the id, the raw frontmatter
/// text and `updated_at` are exactly as given.
fn raw_note(vault: &Vault, id: &str, title: &str, frontmatter: &str, updated_at: i64) {
    vault
        .connection_ref()
        .execute(
            "INSERT INTO notes (id, title, content_md, frontmatter, version, created_at, updated_at)
             VALUES (?1, ?2, ?3, ?4, 1, ?5, ?5)",
            params![id, title, format!("{title}\n"), frontmatter, updated_at],
        )
        .unwrap_or_else(|e| panic!("insert note {title}: {e}"));
}

/// A note created on the person path and indexed.
fn note(vault: &mut Vault, title: &str, body: &str, fm: Option<Value>) -> NoteId {
    let note = create_note_as(
        vault,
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
    note.id
}

fn mind_map(vault: &mut Vault, title: &str, body: &str) -> NoteId {
    note(vault, title, body, Some(json!({ "role": "mind-map" })))
}

/// The stored block ids of a note, by ord.
fn block_ids(vault: &Vault, id: &NoteId) -> Vec<String> {
    let conn = vault.connection_ref();
    let mut stmt = conn
        .prepare("SELECT block_id FROM blocks WHERE note_id = ? ORDER BY ord")
        .unwrap();
    let rows = stmt
        .query_map(params![id.as_str()], |r| r.get(0))
        .unwrap()
        .collect::<rusqlite::Result<Vec<String>>>()
        .unwrap();
    rows
}

/// Every note's `(id, content_md, frontmatter, version)`, every chip and every
/// membership: what a refused write must leave untouched.
type Snapshot = (
    Vec<(String, String, String, i64)>,
    Vec<(String, String, String)>,
    Vec<(String, String, bool)>,
);

fn snapshot(vault: &Vault) -> Snapshot {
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
            "SELECT smart_folder_id, note_id, pinned FROM smart_folder_members
             ORDER BY smart_folder_id, note_id",
        )
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .unwrap()
        .collect::<rusqlite::Result<_>>()
        .unwrap();
    (notes, chips, members)
}

/// The message of a `RoleRule`, or a panic naming what came back.
fn role_rule_message<T: std::fmt::Debug>(what: &str, got: memex_core::Result<T>) -> String {
    match got {
        Err(MemexError::RoleRule(msg)) => msg,
        other => panic!("{what}: expected RoleRule, got {other:?}"),
    }
}

fn mind_map_message(id: &NoteId) -> String {
    format!("note {id} is a mind map, not a topic note (role: topic)")
}

fn not_topic_message(id: &NoteId) -> String {
    format!("note {id} is not a topic note (role: topic)")
}

// Ids are valid ULIDs; the trailing letters set their sort order.
const N_A: &str = "01M5DQAYZ40000000000000AAA";
const N_B: &str = "01M5DQAYZ40000000000000BBB";
const N_C: &str = "01M5DQAYZ40000000000000CCC";
const N_D: &str = "01M5DQAYZ40000000000000DDD";
const N_E: &str = "01M5DQAYZ40000000000000EEE";
const N_F: &str = "01M5DQAYZ40000000000000FFF";
const N_G: &str = "01M5DQAYZ40000000000000GGG";
const N_H: &str = "01M5DQAYZ40000000000000HHH";
const N_J: &str = "01M5DQAYZ40000000000000JJJ";
const N_K: &str = "01M5DQAYZ40000000000000KKK";

/// One note per frontmatter shape, newest first in this order.
const ROLE_CASES: [(&str, &str, &str, Option<&str>); 10] = [
    (N_A, "2026-10-18", r#"{"role":"daily"}"#, Some("daily")),
    (N_B, "Packing List", r#"{"role":"topic"}"#, Some("topic")),
    (
        N_C,
        "Trip Ideas",
        r#"{"role":"mind-map"}"#,
        Some("mind-map"),
    ),
    (N_D, "Loose Thought", "{}", None),
    (N_E, "Broken Frontmatter", r#"{"role": "topic""#, None),
    (N_F, "Numbered Role", r#"{"role": 7}"#, None),
    (N_G, "Listed Role", r#"{"role": ["topic"]}"#, None),
    (N_H, "Null Role", r#"{"role": null}"#, None),
    (
        N_J,
        "Project Note",
        r#"{"role":"project"}"#,
        Some("project"),
    ),
    (N_K, "Boolean Role", r#"{"role": true}"#, None),
];

fn role_vault() -> (TempDir, Vault) {
    let (dir, vault) = fresh();
    for (i, (id, title, fm, _)) in ROLE_CASES.iter().enumerate() {
        raw_note(&vault, id, title, fm, T0 - i as i64 * 1_000);
    }
    (dir, vault)
}

// ---------------------------------------------------------------------------
// AC 9, 10, 11: `role` on list and titles rows
// ---------------------------------------------------------------------------

#[test]
fn list_notes_rows_carry_the_text_role_or_none() {
    let (_dir, vault) = role_vault();
    let got: Vec<(String, Option<String>)> = list_notes(&vault, 200)
        .expect("list_notes")
        .into_iter()
        .map(|r| (r.id, r.role))
        .collect();
    let want: Vec<(String, Option<String>)> = ROLE_CASES
        .iter()
        .map(|(id, _, _, role)| (id.to_string(), role.map(String::from)))
        .collect();
    assert_eq!(
        got, want,
        "newest first; a JSON string role as is, anything else None"
    );
}

#[test]
fn all_titles_rows_carry_the_text_role_or_none() {
    let (_dir, vault) = role_vault();
    let got: Vec<(String, String, Option<String>)> = all_titles(&vault, 1000)
        .expect("all_titles")
        .into_iter()
        .map(|r| (r.id, r.title, r.role))
        .collect();
    let want: Vec<(String, String, Option<String>)> = ROLE_CASES
        .iter()
        .map(|(id, title, _, role)| (id.to_string(), title.to_string(), role.map(String::from)))
        .collect();
    assert_eq!(got, want);
}

#[test]
fn list_and_titles_keep_the_limit_and_order_with_roles() {
    let (_dir, vault) = role_vault();
    let three: Vec<(String, Option<String>)> = list_notes(&vault, 3)
        .unwrap()
        .into_iter()
        .map(|r| (r.id, r.role))
        .collect();
    assert_eq!(
        three,
        vec![
            (N_A.to_string(), Some("daily".to_string())),
            (N_B.to_string(), Some("topic".to_string())),
            (N_C.to_string(), Some("mind-map".to_string())),
        ]
    );
    let two: Vec<(String, Option<String>)> = all_titles(&vault, 2)
        .unwrap()
        .into_iter()
        .map(|r| (r.id, r.role))
        .collect();
    assert_eq!(
        two,
        vec![
            (N_A.to_string(), Some("daily".to_string())),
            (N_B.to_string(), Some("topic".to_string())),
        ]
    );
}

#[test]
fn list_and_titles_rows_serialize_role_as_a_string_or_null() {
    let (_dir, vault) = role_vault();
    let list = serde_json::to_value(list_notes(&vault, 200).unwrap()).unwrap();
    let titles = serde_json::to_value(all_titles(&vault, 1000).unwrap()).unwrap();
    for (rows, keys) in [
        (
            &list,
            vec!["id", "role", "snippet", "title", "updated_at", "version"],
        ),
        (&titles, vec!["id", "role", "title", "updated_at"]),
    ] {
        for (row, (_, _, _, role)) in rows.as_array().unwrap().iter().zip(ROLE_CASES) {
            let mut got: Vec<&str> = row
                .as_object()
                .unwrap()
                .keys()
                .map(String::as_str)
                .collect();
            got.sort_unstable();
            assert_eq!(got, keys, "row keys: {row}");
            assert_eq!(row["role"], json!(role), "{row}");
        }
    }
}

fn ids_with_role(vault: &Vault, limit: i64, role: Option<&str>) -> Vec<String> {
    list_notes_with_role(vault, limit, role)
        .expect("list_notes_with_role")
        .into_iter()
        .map(|r| r.id)
        .collect()
}

#[test]
fn list_notes_with_role_keeps_only_the_exact_role_and_limits_after_the_filter() {
    let (_dir, vault) = role_vault();
    assert_eq!(ids_with_role(&vault, 200, Some("mind-map")), vec![N_C]);
    // The map is the third newest note: limit 1 still returns it, so the limit
    // applies after the filter.
    assert_eq!(ids_with_role(&vault, 1, Some("mind-map")), vec![N_C]);
    // Broken frontmatter that mentions "topic" does not match.
    assert_eq!(ids_with_role(&vault, 200, Some("topic")), vec![N_B]);
    assert_eq!(ids_with_role(&vault, 200, Some("daily")), vec![N_A]);
    assert_eq!(ids_with_role(&vault, 200, Some("project")), vec![N_J]);
    // Exact and case-sensitive; an unused role lists nothing.
    for role in ["Mind-Map", "mind_map", "mindmap", "nope", ""] {
        assert_eq!(
            ids_with_role(&vault, 200, Some(role)),
            Vec::<String>::new(),
            "role {role:?}"
        );
    }
    // No role: no filter, every row, same as list_notes.
    assert_eq!(ids_with_role(&vault, 200, None).len(), ROLE_CASES.len());
    assert_eq!(ids_with_role(&vault, 2, None), vec![N_A, N_B]);
}

#[test]
fn list_notes_with_role_returns_matching_rows_newest_first_with_their_role() {
    let (_dir, vault) = fresh();
    raw_note(&vault, N_A, "Old Map", r#"{"role":"mind-map"}"#, T0);
    raw_note(&vault, N_B, "Plain", "{}", T0 + 1_000);
    raw_note(&vault, N_C, "New Map", r#"{"role":"mind-map"}"#, T0 + 2_000);
    raw_note(&vault, N_D, "Topic", r#"{"role":"topic"}"#, T0 + 3_000);
    let rows = list_notes_with_role(&vault, 200, Some("mind-map")).unwrap();
    assert_eq!(
        rows.iter().map(|r| r.id.as_str()).collect::<Vec<_>>(),
        vec![N_C, N_A]
    );
    assert!(rows.iter().all(|r| r.role.as_deref() == Some("mind-map")));
    assert_eq!(ids_with_role(&vault, 1, Some("mind-map")), vec![N_C]);
}

// ---------------------------------------------------------------------------
// AC 14: unsorted leaves out mind maps
// ---------------------------------------------------------------------------

#[test]
fn unsorted_leaves_out_mind_maps_and_keeps_role_less_and_topic_notes() {
    let (_dir, vault) = fresh();
    raw_note(&vault, N_A, "Packing List", r#"{"role":"topic"}"#, T0);
    raw_note(&vault, N_B, "Trip Ideas", r#"{"role":"mind-map"}"#, T0);
    raw_note(&vault, N_C, "Loose Thought", "{}", T0);
    raw_note(&vault, N_D, "2026-10-18", r#"{"role":"daily"}"#, T0);
    // Not the exact role string: still unsorted.
    raw_note(&vault, N_E, "Capital Map", r#"{"role":"Mind-Map"}"#, T0);
    raw_note(&vault, N_F, "Underscore Map", r#"{"role":"mind_map"}"#, T0);
    raw_note(&vault, N_G, "Second Map", r#"{"role": "mind-map"}"#, T0);

    let got: Vec<(String, Option<String>)> = unsorted_notes(&vault)
        .expect("unsorted_notes")
        .into_iter()
        .map(|r| (r.note_id, r.role))
        .collect();
    assert_eq!(
        got,
        vec![
            (N_A.to_string(), Some("topic".to_string())),
            (N_C.to_string(), None),
            (N_E.to_string(), Some("Mind-Map".to_string())),
            (N_F.to_string(), Some("mind_map".to_string())),
        ],
        "no mind map, no daily note"
    );
}

#[test]
fn list_folders_unsorted_leaves_out_mind_maps_like_the_unsorted_route() {
    let (_dir, vault) = fresh();
    raw_note(&vault, N_A, "Packing List", r#"{"role":"topic"}"#, T0);
    raw_note(&vault, N_B, "Trip Ideas", r#"{"role":"mind-map"}"#, T0);
    raw_note(&vault, N_C, "Loose Thought", "{}", T0);
    raw_note(&vault, N_D, "2026-10-18", r#"{"role":"daily"}"#, T0);
    raw_note(&vault, N_E, "Capital Map", r#"{"role":"Mind-Map"}"#, T0);
    raw_note(&vault, N_F, "Underscore Map", r#"{"role":"mind_map"}"#, T0);
    raw_note(&vault, N_G, "Guide", r#"{"role":"guide"}"#, T0);

    let from_folders: Vec<String> = sf::list_folders(&vault)
        .expect("list_folders")
        .unsorted
        .into_iter()
        .map(|n| n.note_id)
        .collect();
    assert_eq!(
        from_folders,
        vec![N_E, N_C, N_A, N_F],
        "by title; no mind map, no daily note, no guide"
    );
    let mut from_route: Vec<String> = unsorted_notes(&vault)
        .expect("unsorted_notes")
        .into_iter()
        .map(|r| r.note_id)
        .collect();
    from_route.sort();
    let mut folders_sorted = from_folders.clone();
    folders_sorted.sort();
    assert_eq!(
        folders_sorted, from_route,
        "both Unsorted lists hold the same notes"
    );
}

// ---------------------------------------------------------------------------
// AC 16, 17: Smart Folders refuse mind maps
// ---------------------------------------------------------------------------

#[test]
fn a_person_adding_a_mind_map_to_a_smart_folder_fails_with_the_mind_map_message() {
    let (_dir, mut vault) = fresh();
    let folder = sf::create_folder(&mut vault, "Trips", None, Caller::Person, &clock())
        .unwrap()
        .id;
    let map = mind_map(&mut vault, "Trip Ideas", "- Flights\n");
    let before = snapshot(&vault);

    let msg = role_rule_message(
        "person add",
        sf::add_member(
            &mut vault,
            &folder,
            map.as_str(),
            Some(true),
            Caller::Person,
            None,
        ),
    );
    assert_eq!(msg, "Mind maps can't go in Smart Folders yet.");
    assert_eq!(MemexError::RoleRule(msg).code(), "role_rule", "the C1 code");
    assert_eq!(
        snapshot(&vault),
        before,
        "no membership; the map keeps its role"
    );
    assert_eq!(
        get_note(&vault, &map).unwrap().frontmatter["role"],
        json!("mind-map")
    );
}

#[test]
fn a_person_adding_a_note_with_another_role_keeps_the_not_a_topic_message() {
    let (_dir, mut vault) = fresh();
    let folder = sf::create_folder(&mut vault, "Trips", None, Caller::Person, &clock())
        .unwrap()
        .id;
    for role in ["Mind-Map", "mind_map", "mindmap", "project"] {
        let title = format!("Role {role}");
        let id = note(&mut vault, &title, "Body.\n", Some(json!({ "role": role })));
        let before = snapshot(&vault);
        let msg = role_rule_message(
            role,
            sf::add_member(
                &mut vault,
                &folder,
                id.as_str(),
                Some(true),
                Caller::Person,
                None,
            ),
        );
        assert_eq!(
            msg,
            format!(
                "\"{title}\" is not a topic note; an agent can add only notes with role: topic"
            ),
            "role {role:?} is not a mind map"
        );
        assert_eq!(snapshot(&vault), before, "role {role:?}: nothing written");
    }
}

#[test]
fn an_agent_adding_a_mind_map_to_a_smart_folder_keeps_the_agent_message() {
    let (_dir, mut vault) = fresh();
    let folder = sf::create_folder(&mut vault, "Trips", None, Caller::Agent, &clock())
        .unwrap()
        .id;
    let map = mind_map(&mut vault, "Trip Ideas", "- Flights\n");
    let before = snapshot(&vault);

    let msg = role_rule_message(
        "agent add",
        sf::add_member(&mut vault, &folder, map.as_str(), None, Caller::Agent, None),
    );
    assert_eq!(
        msg,
        "\"Trip Ideas\" is not a topic note; an agent can add only notes with role: topic"
    );
    assert_eq!(snapshot(&vault), before, "nothing written");
}

#[test]
fn a_person_still_adds_a_role_less_note_and_a_topic_note_to_a_smart_folder() {
    let (_dir, mut vault) = fresh();
    let folder = sf::create_folder(&mut vault, "Trips", None, Caller::Person, &clock())
        .unwrap()
        .id;
    let loose = note(&mut vault, "Loose Thought", "Body.\n", None);
    let topic = note(
        &mut vault,
        "Packing List",
        "Tent.\n",
        Some(json!({ "role": "topic" })),
    );
    for id in [&loose, &topic] {
        sf::add_member(
            &mut vault,
            &folder,
            id.as_str(),
            Some(true),
            Caller::Person,
            None,
        )
        .unwrap_or_else(|e| panic!("add {id}: {e}"));
    }
    assert_eq!(
        get_note(&vault, &loose).unwrap().frontmatter["role"],
        json!("topic"),
        "a role-less note becomes a topic"
    );
    assert_eq!(snapshot(&vault).2.len(), 2);
}

// ---------------------------------------------------------------------------
// AC 18: filing refusals name mind maps
// ---------------------------------------------------------------------------

struct FilingWorld {
    _dir: TempDir,
    vault: Vault,
    day: NoteId,
    blocks: Vec<String>,
}

fn filing_world() -> FilingWorld {
    let (dir, mut vault) = fresh();
    let day = note(&mut vault, DAY, DAY_BODY, Some(json!({ "role": "daily" })));
    let blocks = block_ids(&vault, &day);
    assert_eq!(blocks.len(), 2, "precondition: two day blocks");
    FilingWorld {
        _dir: dir,
        vault,
        day,
        blocks,
    }
}

impl FilingWorld {
    /// A note whose body holds a token of the day's first block, so every
    /// filing path reaches its role check.
    fn holder(&mut self, title: &str, fm: Option<Value>) -> NoteId {
        let body = format!("- {title}\n  - ![[{DAY}#^{}]]\n", self.blocks[0]);
        note(&mut self.vault, title, &body, fm)
    }

    /// `(add_excerpt, remove_excerpt, remove_excerpt_block)` messages for
    /// `target`, as `caller`; each must be a `RoleRule` and write nothing.
    fn excerpt_messages(&mut self, target: &NoteId, caller: Caller) -> [String; 3] {
        let ids = vec![self.blocks[0].clone()];
        let before = snapshot(&self.vault);
        let add = role_rule_message(
            "add_excerpt",
            add_excerpt(&mut self.vault, target, DAY, &ids, caller, None),
        );
        assert_eq!(snapshot(&self.vault), before, "add_excerpt wrote nothing");
        let remove = role_rule_message(
            "remove_excerpt",
            remove_excerpt(&mut self.vault, target, DAY, &ids, caller, None),
        );
        assert_eq!(
            snapshot(&self.vault),
            before,
            "remove_excerpt wrote nothing"
        );
        let remove_block = role_rule_message(
            "remove_excerpt_block",
            remove_excerpt_block(&mut self.vault, target, DAY, &ids[0], caller, None),
        );
        assert_eq!(
            snapshot(&self.vault),
            before,
            "remove_excerpt_block wrote nothing"
        );
        [add, remove, remove_block]
    }
}

#[test]
fn excerpt_writes_targeting_a_mind_map_fail_with_the_mind_map_message() {
    let mut w = filing_world();
    let map = w.holder("Trip Ideas", Some(json!({ "role": "mind-map" })));
    for caller in [Caller::Person, Caller::Agent] {
        let want = mind_map_message(&map);
        assert_eq!(
            w.excerpt_messages(&map, caller),
            [want.clone(), want.clone(), want],
            "{caller:?}"
        );
    }
}

#[test]
fn excerpt_writes_targeting_another_non_topic_note_keep_the_not_a_topic_message() {
    let mut w = filing_world();
    let cases = [
        ("Loose Thought", None),
        ("Capital Map", Some(json!({ "role": "Mind-Map" }))),
        ("Underscore Map", Some(json!({ "role": "mind_map" }))),
        ("Project Note", Some(json!({ "role": "project" }))),
    ];
    for (title, fm) in cases {
        let id = w.holder(title, fm);
        let want = not_topic_message(&id);
        assert_eq!(
            w.excerpt_messages(&id, Caller::Person),
            [want.clone(), want.clone(), want],
            "{title}"
        );
    }
}

#[test]
fn footer_chips_naming_a_mind_map_fail_with_the_mind_map_message() {
    let mut w = filing_world();
    let map = w.holder("Trip Ideas", Some(json!({ "role": "mind-map" })));
    let before = snapshot(&w.vault);

    let person = role_rule_message(
        "set_chip",
        footer::set_chip(&mut w.vault, &w.day, &map, ChipOrigin::Person, None),
    );
    assert_eq!(person, mind_map_message(&map));
    let agent = role_rule_message(
        "agent_set_chip",
        footer::agent_set_chip(&mut w.vault, &w.day, &map, None),
    );
    assert_eq!(agent, mind_map_message(&map));
    assert_eq!(snapshot(&w.vault), before, "nothing written");
}

#[test]
fn footer_chips_naming_another_non_topic_note_keep_the_not_a_topic_message() {
    let mut w = filing_world();
    let loose = w.holder("Loose Thought", None);
    let capital = w.holder("Capital Map", Some(json!({ "role": "Mind-Map" })));
    let before = snapshot(&w.vault);
    for id in [&loose, &capital] {
        let msg = role_rule_message(
            "set_chip",
            footer::set_chip(&mut w.vault, &w.day, id, ChipOrigin::Person, None),
        );
        assert_eq!(msg, not_topic_message(id));
    }
    assert_eq!(snapshot(&w.vault), before, "nothing written");
}
