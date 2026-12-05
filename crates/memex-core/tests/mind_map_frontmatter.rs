//! WI #364 (Spec #349 TD4, ruling D7): the core behaviour the `mind_map`
//! write path relies on, pinned so a core change cannot break it silently.
//!
//! - A person update with `frontmatter: Some(fm)` stores `fm` whole, with the
//!   body, in one version bump.
//! - The `expected_version` check refuses a stale save and writes nothing,
//!   which makes the op's read-merge-write atomic.
//! - `frontmatter: None` keeps the stored frontmatter as it is.
//!
//! Invented note text only.

use memex_core::notes::{
    create_note_as, get_note, update_note_with_options, CreateNote, NoteId, RenameOptions,
    UpdateNote,
};
use memex_core::{Caller, MemexError, Vault};
use serde_json::{json, Value};

const BODY: &str = "- Getting there\n  - Train from Porto\n- Eat & drink\n  - Pastéis de nata\n";

fn map_frontmatter() -> Value {
    json!({"role": "mind-map", "color": "teal", "sources": ["notebook", {"page": 3}]})
}

fn vault_with_map() -> (tempfile::TempDir, Vault, NoteId) {
    let dir = tempfile::tempdir().unwrap();
    let mut vault = Vault::create(dir.path().join("vault")).unwrap();
    let note = create_note_as(
        &mut vault,
        CreateNote {
            title: Some("Lisbon Trip".into()),
            content_md: BODY.into(),
            frontmatter: Some(map_frontmatter()),
        },
        Caller::Person,
    )
    .unwrap();
    (dir, vault, note.id)
}

#[test]
fn update_with_a_frontmatter_stores_it_whole_with_the_body_in_one_version_bump() {
    let (_dir, mut vault, id) = vault_with_map();
    let before = get_note(&vault, &id).unwrap();

    let mut merged = map_frontmatter();
    merged["mind_map"] = json!({"layout": "right", "collapsed": [[]]});
    let edited = format!("{BODY}- Where to stay\n");
    let after = update_note_with_options(
        &mut vault,
        &id,
        before.version,
        UpdateNote {
            title: None,
            content_md: Some(edited.clone()),
            frontmatter: Some(merged.clone()),
        },
        RenameOptions::default(),
    )
    .unwrap();

    assert_eq!(after.version, before.version + 1, "one version bump");
    let stored = get_note(&vault, &id).unwrap();
    assert_eq!(stored.version, before.version + 1);
    assert_eq!(
        stored.frontmatter, merged,
        "the frontmatter is stored whole"
    );
    assert_eq!(stored.content_md, edited, "the body is stored with it");
    assert_eq!(stored.title, before.title);
}

#[test]
fn a_stale_version_with_a_frontmatter_is_version_conflict_and_writes_nothing() {
    let (_dir, mut vault, id) = vault_with_map();
    let before = get_note(&vault, &id).unwrap();

    let mut merged = map_frontmatter();
    merged["mind_map"] = json!({});
    let err = update_note_with_options(
        &mut vault,
        &id,
        before.version + 1,
        UpdateNote {
            title: None,
            content_md: Some(BODY.into()),
            frontmatter: Some(merged),
        },
        RenameOptions::default(),
    )
    .unwrap_err();

    assert!(
        matches!(
            err,
            MemexError::VersionConflict { expected, current }
                if expected == before.version + 1 && current == before.version
        ),
        "{err:?}"
    );
    let stored = get_note(&vault, &id).unwrap();
    assert_eq!(stored.version, before.version);
    assert_eq!(stored.frontmatter, map_frontmatter(), "nothing written");
}

#[test]
fn update_without_a_frontmatter_keeps_the_stored_one() {
    let (_dir, mut vault, id) = vault_with_map();
    let before = get_note(&vault, &id).unwrap();

    update_note_with_options(
        &mut vault,
        &id,
        before.version,
        UpdateNote {
            title: None,
            content_md: Some(format!("{BODY}- Where to stay\n")),
            frontmatter: None,
        },
        RenameOptions::default(),
    )
    .unwrap();

    assert_eq!(
        get_note(&vault, &id).unwrap().frontmatter,
        map_frontmatter()
    );
}
