//! Note roles an agent may set: the agent's `set_note_role`.
//!
//! A note's role lives in its frontmatter (`role`). A person sets any role in
//! the app; an agent sets a role only when it creates a note (`create_note`),
//! except that this module lets it make a role-less note a topic note, so it
//! can file excerpts, chips and Smart Folder memberships into a note the
//! person wrote without one. It never changes a role a note already has.

use serde_json::{Map, Value};

use crate::caller::Caller;
use crate::embedder::Embedder;
use crate::error::MemexError;
use crate::indexer;
use crate::notes::{self, Note, NoteId, RenameOptions, UpdateNote};
use crate::vault::Vault;
use crate::Result;

/// The frontmatter `role` value of a topic note. The match is exact.
pub const TOPIC_ROLE: &str = "topic";
const DAILY_ROLE: &str = "daily";
const MIND_MAP_ROLE: &str = "mind-map";

/// The roles `agent_set_role` accepts.
pub const AGENT_SETTABLE_ROLES: [&str; 1] = [TOPIC_ROLE];

/// What `agent_set_role` did: the note as stored after the call and whether
/// it wrote (`false`: the note already had the role).
#[derive(Debug, Clone)]
pub struct RoleWrite {
    pub note: Note,
    pub changed: bool,
}

/// The agent's `set_note_role`: gives the role-less note `id` the role
/// `role`, which must be one of [`AGENT_SETTABLE_ROLES`] (else `RoleRule`).
///
/// A note that already has `role` writes nothing (`changed: false`). Any other
/// role stays: a daily note is `MarkerRule`, the Vault Guide `GuideRule`, a
/// mind map or a note with any other role `RoleRule`. A note read-only for
/// agents is `ReadOnlyRule`; an unknown note `NotFound`. The write goes
/// through `notes::update_note_as` as the agent, so every agent write rule
/// applies and the version moves; the note is then reindexed.
pub fn agent_set_role(
    vault: &mut Vault,
    id: &NoteId,
    role: &str,
    embedder: Option<&dyn Embedder>,
) -> Result<RoleWrite> {
    if !AGENT_SETTABLE_ROLES.contains(&role) {
        return Err(MemexError::RoleRule(format!(
            "an agent can set only role: topic, not role: {role}"
        )));
    }
    let note = notes::get_note(vault, id)?;
    let current = note.frontmatter.get("role").and_then(Value::as_str);
    if current == Some(role) {
        return Ok(RoleWrite {
            note,
            changed: false,
        });
    }
    if notes::is_guide(&note.frontmatter) {
        return Err(MemexError::GuideRule(
            "the Vault Guide's role cannot change".into(),
        ));
    }
    match current {
        None => {}
        Some(DAILY_ROLE) => {
            return Err(MemexError::MarkerRule(format!(
                "\"{}\" is a daily note (role: daily); its role cannot change",
                note.title
            )))
        }
        Some(MIND_MAP_ROLE) => {
            return Err(MemexError::RoleRule(format!(
                "\"{}\" is a mind map (role: mind-map); an agent can set a role only on a note without one",
                note.title
            )))
        }
        Some(other) => {
            return Err(MemexError::RoleRule(format!(
                "\"{}\" already has role: {other}; an agent can set a role only on a note without one",
                note.title
            )))
        }
    }

    let mut frontmatter = match note.frontmatter {
        Value::Object(map) => map,
        _ => Map::new(),
    };
    frontmatter.insert("role".into(), role.into());
    let patch = UpdateNote {
        frontmatter: Some(Value::Object(frontmatter)),
        ..Default::default()
    };
    let updated = notes::update_note_as(
        vault,
        id,
        note.version,
        patch,
        RenameOptions::default(),
        Caller::Agent,
    )?;
    indexer::reindex_note(
        vault.conn_mut(),
        updated.id.as_str(),
        &updated.content_md,
        embedder,
    )?;
    Ok(RoleWrite {
        note: updated,
        changed: true,
    })
}
