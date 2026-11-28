//! Server destination settings for `GET` and `PUT
//! /vaults/{name}/api/v1/backup/destinations` and `POST
//! …/backup/destinations/{destination_id}/run` (Spec #197 R51, R53, R54;
//! rulings D6, D9, D25, D28).
//!
//! The GET body is built from [`BackupService::destination_views`]. A PUT
//! runs under its vault's lock ([`PutLocks`]): read the settings file, check
//! it with the core's `apply_put` (the revision first), write it, and answer
//! the new GET body, so two PUTs at one revision never both win (R53). A run
//! queues one destination with [`BackupService::enqueue_destination`] and
//! answers the GET body built after it was queued.

use std::collections::HashMap;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};

use memex_core::backup::settings::{self, PutEntry, PutError, SettingsRead, MAX_DESTINATIONS};
use serde::Deserialize;
use serde_json::{json, Value};

use super::backup::{location_missing_message, BackupService, EnqueueError};
use super::error::ApiError;
use super::request_clock::SharedClock;

/// The answer to a PUT of a non-empty list on a server without
/// `--backup-dir` (the legacy `POST …/backup` wording).
const NOT_CONFIGURED: &str =
    "backups are not configured on this vault server; start it with --backup-dir";

/// A `PUT …/backup/destinations` body (R53).
#[derive(Debug, Deserialize)]
pub struct PutRequest {
    /// The revision the app read; it must be the current one.
    pub revision: u64,
    /// The whole new list, in order.
    pub destinations: Vec<PutEntry>,
}

/// One lock per served vault for its PUTs, keyed by the vault folder name
/// lower-cased, so a vault named in any case shares one lock.
#[derive(Default)]
pub struct PutLocks {
    locks: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
}

impl PutLocks {
    /// The lock of the vault folder `vault`.
    fn of(&self, vault: &Path) -> Arc<tokio::sync::Mutex<()>> {
        let mut locks = self.locks.lock().unwrap_or_else(PoisonError::into_inner);
        locks
            .entry(folder_name(vault).to_ascii_lowercase())
            .or_default()
            .clone()
    }
}

/// The GET body of the vault folder `vault` (R51), at the clock's now. An
/// invalid settings file is 500 `internal` with its message, which names
/// the file (D6).
pub async fn body(
    service: &BackupService,
    clock: &SharedClock,
    vault: &Path,
) -> Result<Value, ApiError> {
    let views = service.destination_views(vault).await.map_err(internal)?;
    let locations: Vec<Value> = service
        .locations()
        .iter()
        .map(|l| json!({ "id": l.id, "path": l.path.display().to_string() }))
        .collect();
    let destinations = views
        .destinations
        .iter()
        .map(|view| {
            let d = &view.destination;
            let s = &view.status;
            json!({
                "id": d.id,
                "location": d.location_id,
                "path": view.path.display().to_string(),
                "schedule": d.schedule,
                "only_when_changed": d.only_when_changed,
                "keep": d.keep,
                "in_progress": view.in_progress,
                "last_attempt_at": s.last_attempt_at,
                "last_success_at": s.last_success_at,
                "last_result": s.last_result,
                "last_error": s.last_error,
                "last_file": s.last_file,
                "last_file_created_at": s.last_file_created_at,
                "last_bytes": s.last_bytes,
                "next_run_at": view.next_run_at,
                "retry_at": view.retry_at,
            })
        })
        .collect::<Vec<_>>();
    Ok(json!({
        "locations": locations,
        "default_keep": service.default_keep(),
        "time_zone": service.time_zone(clock.now_ms()),
        "saved": views.saved,
        "revision": views.revision,
        "destinations": destinations,
    }))
}

/// Saves the vault folder `vault`'s server destinations (R53) under its
/// lock and answers the new GET body. A stale revision is 409
/// `backup_settings_conflict` whatever the entries are; a non-empty list on
/// a server without locations is 409 `backups_not_configured`; any other
/// refusal of the core's `apply_put` is 400 `invalid_argument`. An invalid
/// settings file is 500 `internal` naming it and is left as it is, never
/// passed to `apply_put` (D28). A refused PUT writes nothing.
pub async fn put(
    service: &BackupService,
    locks: &PutLocks,
    clock: &SharedClock,
    vault: &Path,
    request: PutRequest,
) -> Result<Value, ApiError> {
    let lock = locks.of(vault);
    let _held = lock.lock().await;
    let locations = service.locations().to_vec();
    let default_keep = service.default_keep();
    let dir = vault.to_path_buf();
    tokio::task::spawn_blocking(move || save(&dir, &locations, default_keep, request))
        .await
        .map_err(|e| internal(format!("could not save the backup settings: {e}")))??;
    body(service, clock, vault).await
}

/// The PUT's read, check and write, on a blocking thread.
fn save(
    vault: &Path,
    locations: &[settings::Location],
    default_keep: u16,
    request: PutRequest,
) -> Result<(), ApiError> {
    let current = match settings::read_settings(vault) {
        SettingsRead::NeverSaved => None,
        SettingsRead::Saved(s) => Some(s),
        SettingsRead::Invalid(message) => return Err(internal(message)),
    };
    let current_revision = current.as_ref().map_or(0, |s| s.revision);
    let PutRequest {
        revision,
        destinations: entries,
    } = request;
    let same_location = same_location(&entries);
    let count = entries.len();
    let next = settings::apply_put(
        current.as_ref(),
        locations,
        default_keep,
        revision,
        entries,
        &mut mint_id,
    )
    .map_err(|e| match e {
        PutError::Conflict(_) => ApiError::new(
            "backup_settings_conflict",
            format!(
                "the backup destinations changed since revision {revision} \
                 (now {current_revision}); read them again"
            ),
        ),
        PutError::NotConfigured(_) => ApiError::new("backups_not_configured", NOT_CONFIGURED),
        PutError::InvalidArgument(message) => ApiError::new(
            "invalid_argument",
            match same_location {
                Some(m) if count <= MAX_DESTINATIONS => m,
                _ => message,
            },
        ),
    })?;
    settings::write_settings(vault, &next)?;
    Ok(())
}

/// `backup destinations {i} and {j} use the same location {id}` (1-based
/// entry numbers) for the first entry whose location an earlier entry
/// already uses.
fn same_location(entries: &[PutEntry]) -> Option<String> {
    entries.iter().enumerate().find_map(|(j, later)| {
        entries[..j]
            .iter()
            .position(|earlier| earlier.location == later.location)
            .map(|i| {
                format!(
                    "backup destinations {} and {} use the same location {}",
                    i + 1,
                    j + 1,
                    later.location
                )
            })
    })
}

/// A new destination id: a ULID, opaque and one URL path segment.
fn mint_id() -> String {
    ulid::Ulid::new().to_string()
}

/// Queues a backup of the vault folder `vault`'s server destination `id`
/// (R54: it always writes a file) and answers the GET body built after it
/// was queued. 404 `backup_destination_not_found` for an id the vault has
/// no destination with; 409 `backup_in_progress` while that destination is
/// queued or running; 409 `backup_location_missing` naming its stored
/// location; 500 `internal` naming the file when the settings file is
/// invalid (D6).
pub async fn run(
    service: &Arc<BackupService>,
    clock: &SharedClock,
    vault: &Path,
    id: &str,
) -> Result<Value, ApiError> {
    service
        .enqueue_destination(vault, id)
        .await
        .map_err(|e| match e {
            EnqueueError::NotFound => ApiError::new(
                "backup_destination_not_found",
                format!("no backup destination {id} in vault {}", folder_name(vault)),
            ),
            EnqueueError::AlreadyQueued => ApiError::new(
                "backup_in_progress",
                format!("a backup to this destination is already running or queued: {id}"),
            ),
            EnqueueError::LocationMissing(path) => {
                ApiError::new("backup_location_missing", location_missing_message(&path))
            }
            EnqueueError::NotConfigured => ApiError::new("backups_not_configured", NOT_CONFIGURED),
            EnqueueError::InvalidSettings(message) => internal(message),
        })?;
    body(service, clock, vault).await
}

fn internal(message: String) -> ApiError {
    ApiError::new("internal", message)
}

/// The folder name of a vault folder path, as on disk.
fn folder_name(vault: &Path) -> String {
    vault
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}
