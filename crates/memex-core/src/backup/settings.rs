//! Backup settings: the destinations and their schedules (Spec #197).
//! Filler: R2.
//!
//! `<vault>/backup-settings.json` holds a vault's saved server destinations
//! (Spec #197 R12-R16, R53; TD1, TD2; architecture D6). The server reads it
//! with [`read_settings`], validates a PUT with [`apply_put`] and stores the
//! result with [`write_settings`]. A backup never includes the file, so a
//! restored copy starts on the default destination (R14).

use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use super::schedule::Schedule;
use crate::Result;

/// The settings file in the vault folder (TD1).
pub const SETTINGS_FILE: &str = "backup-settings.json";
/// The most server destinations a vault may save (R53).
pub const MAX_DESTINATIONS: usize = 8;
/// The id of the destination a never-saved vault backs up to (R14).
pub const DEFAULT_ID: &str = "default";

/// The whole file: `{"format":1,"revision":N,"destinations":[…]}`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupSettings {
    pub format: i64,
    /// 0 while nothing is saved; plus 1 on each successful PUT (R51).
    pub revision: u64,
    pub destinations: Vec<StoredDestination>,
}

/// One saved server destination. `location_path` is the location's path
/// when it was saved, so a destination whose location has gone can still be
/// named (R16).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StoredDestination {
    pub id: String,
    pub location_id: String,
    pub location_path: PathBuf,
    pub schedule: Schedule,
    pub only_when_changed: bool,
    pub keep: u16,
}

/// A backup location the server was started with (`--backup-dir`, R12).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Location {
    /// [`location_id`] of `path`.
    pub id: String,
    pub path: PathBuf,
}

impl Location {
    /// The location at `path`, with its id from [`location_id`].
    pub fn new(_path: &Path) -> Result<Location> {
        Ok(Location {
            id: String::new(),
            path: PathBuf::new(),
        })
    }
}

/// What [`read_settings`] found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SettingsRead {
    /// No settings file: the vault backs up to the default destination (R14).
    NeverSaved,
    /// A valid format-1 file.
    Saved(BackupSettings),
    /// A file that exists but cannot be used; the message names the file.
    /// Fails closed (D6): none of the vault's server destinations run and
    /// nothing falls back to the default.
    Invalid(String),
}

/// Reads `<vault>/backup-settings.json`. Only a missing file is
/// [`SettingsRead::NeverSaved`]; any other problem (unreadable, bad JSON, a
/// `format` other than 1, an unknown schedule, a bad keep or `every_hours`)
/// is [`SettingsRead::Invalid`] and never falls back to the default (D6).
pub fn read_settings(_vault: &Path) -> SettingsRead {
    SettingsRead::NeverSaved
}

/// Writes `settings` atomically: pretty JSON plus a newline into a temp file
/// in the vault folder, synced, then renamed over `backup-settings.json`.
pub fn write_settings(_vault: &Path, _settings: &BackupSettings) -> Result<()> {
    Ok(())
}

/// A location's id: `"loc_"` plus the first 16 lower-case hex characters of
/// the SHA-256 of [`super::state::destination_key`] of `path`, so two
/// spellings of one folder share an id and flag order does not matter (TD2).
pub fn location_id(_path: &Path) -> Result<String> {
    Ok(String::new())
}

/// The destination of a never-saved vault (R14): id `default`, `location`,
/// `every_hours` 24, `only_when_changed`, and `keep`.
pub fn default_destination(_location: &Location, _keep: u16) -> StoredDestination {
    StoredDestination {
        id: String::new(),
        location_id: String::new(),
        location_path: PathBuf::new(),
        schedule: Schedule::Off,
        only_when_changed: false,
        keep: 0,
    }
}

/// One entry of a PUT body (R53). `id` names a current destination (or
/// `default` while never saved); without one the destination is new.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PutEntry {
    pub id: Option<String>,
    /// A location id from the server's locations.
    pub location: String,
    pub schedule: Schedule,
    pub only_when_changed: bool,
    pub keep: u16,
}

/// Why [`apply_put`] refused a PUT. The server maps [`PutError::code`] to
/// its C1 error (D5: a settings-local type, not a `MemexError` variant).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PutError {
    /// `backup_settings_conflict` (409): the revision is not the current one.
    Conflict(String),
    /// `invalid_argument` (400): an unknown id or location, a bad schedule or
    /// keep, a duplicate location, or more than [`MAX_DESTINATIONS`] entries.
    InvalidArgument(String),
    /// `backups_not_configured` (409): no locations and a non-empty list.
    NotConfigured(String),
}

impl PutError {
    /// The C1 error code.
    pub fn code(&self) -> &'static str {
        ""
    }

    /// The human-readable message.
    pub fn message(&self) -> &str {
        ""
    }
}

/// Applies a PUT (R53) to `current` (`None` while never saved, when the
/// current list is the default destination on the first location).
///
/// `revision` must be the current one (0 while never saved), else
/// [`PutError::Conflict`]. An entry with an id keeps that destination's id;
/// one without gets `mint_id()`. Returns the new settings, format 1 and
/// revision + 1, each entry with its location's path. Nothing is written.
pub fn apply_put(
    _current: Option<&BackupSettings>,
    _locations: &[Location],
    _default_keep: u16,
    _revision: u64,
    _entries: Vec<PutEntry>,
    _mint_id: &mut dyn FnMut() -> String,
) -> std::result::Result<BackupSettings, PutError> {
    Ok(BackupSettings {
        format: 0,
        revision: 0,
        destinations: Vec::new(),
    })
}
