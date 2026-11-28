//! Backup settings: the destinations and their schedules (Spec #197).
//! Filler: R2.
//!
//! `<vault>/backup-settings.json` holds a vault's saved server destinations
//! (Spec #197 R12-R16, R53; TD1, TD2; architecture D6). The server reads it
//! with [`read_settings`], validates a PUT with [`apply_put`] and stores the
//! result with [`write_settings`]. A backup never includes the file, so a
//! restored copy starts on the default destination (R14).

use std::collections::HashSet;
use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use super::schedule::{Schedule, EVERY_HOURS};
use super::{state, FORMAT, KEEP_MAX};
use crate::error::MemexError;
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
    /// The location at `path` (kept as given), with its id from
    /// [`location_id`].
    pub fn new(path: &Path) -> Result<Location> {
        Ok(Location {
            id: location_id(path)?,
            path: path.to_path_buf(),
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
/// [`SettingsRead::NeverSaved`]; any other problem (unreadable, a dangling
/// symlink, bad JSON, a `format` other than 1, an unknown schedule, a bad
/// keep or `every_hours`) is [`SettingsRead::Invalid`] and never falls back
/// to the default (D6).
/// An `Invalid` read is never passed to [`apply_put`]: the server refuses
/// the PUT and leaves the file as it is.
pub fn read_settings(vault: &Path) -> SettingsRead {
    let path = vault.join(SETTINGS_FILE);
    let bytes = match fs::read(&path) {
        Ok(bytes) => bytes,
        // A dangling symlink is also NotFound, but the file is there: fail
        // closed rather than fall back to the default (D6).
        Err(e) if e.kind() == io::ErrorKind::NotFound && fs::symlink_metadata(&path).is_err() => {
            return SettingsRead::NeverSaved
        }
        Err(e) => return SettingsRead::Invalid(format!("cannot read {}: {e}", path.display())),
    };
    let settings: BackupSettings = match serde_json::from_slice(&bytes) {
        Ok(settings) => settings,
        Err(e) => return SettingsRead::Invalid(format!("{} is not valid: {e}", path.display())),
    };
    if settings.format != FORMAT {
        return SettingsRead::Invalid(format!(
            "{} has format {}, expected {FORMAT}",
            path.display(),
            settings.format
        ));
    }
    for d in &settings.destinations {
        if !keep_ok(d.keep) {
            return SettingsRead::Invalid(format!(
                "{}: destination {:?} has keep {}, expected 1 to {KEEP_MAX}",
                path.display(),
                d.id,
                d.keep
            ));
        }
        if !schedule_ok(&d.schedule) {
            return SettingsRead::Invalid(format!(
                "{}: destination {:?} has an every_hours count outside {EVERY_HOURS:?}",
                path.display(),
                d.id
            ));
        }
    }
    SettingsRead::Saved(settings)
}

/// Writes `settings` atomically: pretty JSON plus a newline into a temp file
/// in the vault folder, synced, then renamed over `backup-settings.json`.
pub fn write_settings(vault: &Path, settings: &BackupSettings) -> Result<()> {
    let mut text = serde_json::to_string_pretty(settings)?;
    text.push('\n');
    let mut temp = tempfile::Builder::new()
        .prefix(".backup-settings.")
        .suffix(".tmp")
        .tempfile_in(vault)?;
    temp.write_all(text.as_bytes())?;
    temp.as_file().sync_all()?;
    temp.persist(vault.join(SETTINGS_FILE))
        .map_err(|e| MemexError::Io(e.error))?;
    Ok(())
}

/// A location's id: `"loc_"` plus the first 16 lower-case hex characters of
/// the SHA-256 of [`super::state::destination_key`] of `path`, so two
/// spellings of one folder share an id and flag order does not matter (TD2).
pub fn location_id(path: &Path) -> Result<String> {
    let key = state::destination_key(path)?;
    let digest = Sha256::digest(key.as_bytes());
    let hex: String = digest[..8].iter().map(|b| format!("{b:02x}")).collect();
    Ok(format!("loc_{hex}"))
}

/// The destination of a never-saved vault (R14): id `default`, `location`,
/// `every_hours` 24, `only_when_changed`, and `keep`.
pub fn default_destination(location: &Location, keep: u16) -> StoredDestination {
    StoredDestination {
        id: DEFAULT_ID.to_string(),
        location_id: location.id.clone(),
        location_path: location.path.clone(),
        schedule: Schedule::EveryHours { hours: 24 },
        only_when_changed: true,
        keep,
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
        match self {
            PutError::Conflict(_) => "backup_settings_conflict",
            PutError::InvalidArgument(_) => "invalid_argument",
            PutError::NotConfigured(_) => "backups_not_configured",
        }
    }

    /// The human-readable message.
    pub fn message(&self) -> &str {
        match self {
            PutError::Conflict(m) | PutError::InvalidArgument(m) | PutError::NotConfigured(m) => m,
        }
    }
}

/// Applies a PUT (R53) to `current` (`None` while never saved, when the
/// current list is the default destination on the first location). The
/// caller never passes a [`SettingsRead::Invalid`] file here (D6).
///
/// `revision` must be the current one (0 while never saved), else
/// [`PutError::Conflict`]. An empty list is accepted (R15). Otherwise no
/// locations is [`PutError::NotConfigured`]; more than [`MAX_DESTINATIONS`]
/// entries, an unknown location, a keep outside 1 to [`KEEP_MAX`], an
/// `every_hours` count outside [`EVERY_HOURS`], two entries on one location,
/// an id not in the current list, an id on another location than its current
/// one, or one id twice is [`PutError::InvalidArgument`]. An entry with an id
/// keeps it; one without gets `mint_id()`, called only once every entry is
/// valid, in entry order. A kept destination whose stored location is no
/// longer among `locations` (R16) is not an unknown location: it stays on
/// that location with its stored path, so the rest of the list can still be
/// edited. A new entry on such a location is still refused. Returns the new
/// settings in entry order, format 1 and revision + 1, each entry with its
/// location's path (the stored path for a missing location). Nothing is
/// written.
pub fn apply_put(
    current: Option<&BackupSettings>,
    locations: &[Location],
    default_keep: u16,
    revision: u64,
    entries: Vec<PutEntry>,
    mint_id: &mut dyn FnMut() -> String,
) -> std::result::Result<BackupSettings, PutError> {
    let current_revision = current.map_or(0, |s| s.revision);
    if revision != current_revision {
        return Err(PutError::Conflict(format!(
            "revision {revision} is not the current revision {current_revision}; \
             reload the backup settings"
        )));
    }
    let next = |destinations| BackupSettings {
        format: FORMAT,
        revision: current_revision.saturating_add(1),
        destinations,
    };
    if entries.is_empty() {
        return Ok(next(Vec::new()));
    }
    let Some(first) = locations.first() else {
        return Err(PutError::NotConfigured(
            "the server has no backup locations (start it with --backup-dir)".to_string(),
        ));
    };
    if entries.len() > MAX_DESTINATIONS {
        return Err(invalid(format!(
            "{} destinations; a vault may have at most {MAX_DESTINATIONS}",
            entries.len()
        )));
    }
    let never_saved;
    let current_list: &[StoredDestination] = match current {
        Some(settings) => &settings.destinations,
        None => {
            never_saved = [default_destination(first, default_keep)];
            &never_saved
        }
    };

    let mut seen_locations = HashSet::new();
    let mut seen_ids = HashSet::new();
    let mut resolved = Vec::with_capacity(entries.len());
    for entry in &entries {
        let kept = match &entry.id {
            Some(id) => Some(
                current_list
                    .iter()
                    .find(|d| d.id == *id)
                    .ok_or_else(|| invalid(format!("unknown destination id {id:?}")))?,
            ),
            None => None,
        };
        let (location_id, location_path) = match locations.iter().find(|l| l.id == entry.location) {
            Some(location) => (location.id.as_str(), location.path.as_path()),
            // A kept destination whose location has gone (R16) stays on
            // its stored location and path; it never runs until the
            // location is back.
            None => match kept {
                Some(kept) if kept.location_id == entry.location => {
                    (kept.location_id.as_str(), kept.location_path.as_path())
                }
                _ => {
                    return Err(invalid(format!(
                        "unknown backup location {:?}",
                        entry.location
                    )))
                }
            },
        };
        if !keep_ok(entry.keep) {
            return Err(invalid(format!(
                "keep {} is not between 1 and {KEEP_MAX}",
                entry.keep
            )));
        }
        if !schedule_ok(&entry.schedule) {
            return Err(invalid(format!(
                "every_hours must be one of {EVERY_HOURS:?}"
            )));
        }
        if !seen_locations.insert(location_id) {
            return Err(invalid(format!(
                "two destinations on backup location {location_id:?}"
            )));
        }
        if let Some(kept) = kept {
            if kept.location_id != location_id {
                return Err(invalid(format!(
                    "destination {:?} is on backup location {:?}; \
                     to move it, remove it and add a new one",
                    kept.id, kept.location_id
                )));
            }
            if !seen_ids.insert(kept.id.as_str()) {
                return Err(invalid(format!(
                    "destination id {:?} appears twice",
                    kept.id
                )));
            }
        }
        resolved.push((location_id, location_path));
    }

    let destinations = entries
        .into_iter()
        .zip(resolved)
        .map(|(entry, (location_id, location_path))| StoredDestination {
            id: entry.id.unwrap_or_else(&mut *mint_id),
            location_id: location_id.to_string(),
            location_path: location_path.to_path_buf(),
            schedule: entry.schedule,
            only_when_changed: entry.only_when_changed,
            keep: entry.keep,
        })
        .collect();
    Ok(next(destinations))
}

fn invalid(message: String) -> PutError {
    PutError::InvalidArgument(message)
}

fn keep_ok(keep: u16) -> bool {
    (1..=KEEP_MAX).contains(&keep)
}

/// The schedule deserializer already rejects a bad `every_hours`; a value
/// built in code is checked here.
fn schedule_ok(schedule: &Schedule) -> bool {
    match schedule {
        Schedule::EveryHours { hours } => EVERY_HOURS.contains(hours),
        Schedule::Off | Schedule::Daily { .. } | Schedule::Weekly { .. } => true,
    }
}
