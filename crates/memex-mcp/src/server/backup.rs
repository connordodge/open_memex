//! Vault-server backups (Spec #315 req 28, 29; Spec #197 R12-R18, R56;
//! architecture D15, D16, D8).
//!
//! `memex serve --root <dir> --backup-dir <dir>…` backs up every served vault
//! to its server destinations: the list saved in
//! `<vault>/backup-settings.json`, or while nothing is saved the default
//! destination `<first --backup-dir>/<vault folder name>/` (R14). A due check
//! runs at start-up and every minute ([`BackupService::run_due_checks`]);
//! `POST …/backup` and [`BackupService::enqueue_destination`] queue "back up
//! now".
//!
//! Concurrency (D8): one in-flight set keyed by (vault, destination id) plus
//! a job count per vault (an entry is held from the moment a job is queued
//! until it has ended), and one first-in-first-out runner shared by the
//! scheduler, the routes and [`BackupService::run_exclusive`], so at most one
//! job runs at a time, in the order queued. Each job runs on its own
//! `std::thread`, which owns its in-flight entry: a panic releases it and the
//! runner, and shutdown never waits for it. A backup re-reads the vault's
//! settings when it starts. The server never opens a vault to back it up,
//! never flocks and never writes `backup-state.json` itself; the core does
//! both.

use std::collections::{HashMap, HashSet, VecDeque};
use std::fs::File;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use memex_core::backup::schedule;
use memex_core::backup::settings::{self, Location, SettingsRead, StoredDestination};
use memex_core::backup::state::{BackupState, DestinationState};
use memex_core::backup::{
    self as core_backup, state, ArchiveSink, BackupOutcome, BackupRequest, BackupSeams,
    BackupSource,
};
use memex_core::{fs_guard, MemexError};
use serde::Serialize;
use serde_json::{json, Value};
use tokio::sync::oneshot;

use super::error::ApiError;
use super::registry::Registry;
use super::request_clock::SharedClock;
use crate::cli::InvalidArgument;

/// Folders in the vault root that are never a backup dir: the server's own
/// state and the import folder.
const RESERVED_DOT_FOLDERS: [&str; 2] = [".memex", ".incoming"];

/// The answer to `POST …/backup` on a server without `--backup-dir`.
const NOT_CONFIGURED: &str =
    "backups are not configured on this vault server; start it with --backup-dir";

/// The answer to `POST …/backup` for a vault whose saved list is empty.
const NO_DESTINATIONS: &str = "this vault has no server backup destinations";

/// The `last_result` of a destination whose location is missing (R16, D25).
const LOCATION_MISSING: &str = "backup_location_missing";

/// `--backup-dir` (repeatable) and `--backup-keep`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BackupConfig {
    /// The backup locations, in the order given; each vault's backup folder
    /// is created in one of them (Spec #197 R12).
    pub dirs: Vec<PathBuf>,
    /// The default keep (1..=365) of a new server destination and of the
    /// default destination (R12, R14).
    pub keep: u16,
}

/// The server's time zone (R51 `time_zone`): the `TZ` name read at
/// start-up, when there is one, and the clock's UTC offset at an instant.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct TimeZone {
    pub name: Option<String>,
    pub utc_offset_minutes: i32,
}

/// A destination's D17 status keys as reported (R51, R56): its recorded
/// history, with the `backup_location_missing` overlay (R16, D25) for a
/// destination whose location the server was not started with.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct DestinationStatus {
    pub last_attempt_at: Option<i64>,
    pub last_success_at: Option<i64>,
    pub last_result: Option<String>,
    pub last_error: Option<String>,
    pub last_file: Option<String>,
    pub last_file_created_at: Option<i64>,
    pub last_bytes: Option<u64>,
}

/// One server destination of a vault, as `GET …/backup/destinations` shows
/// it (R51).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DestinationView {
    /// The stored entry (for a never-saved vault, the default destination).
    pub destination: StoredDestination,
    /// `<location path>/<vault folder name>`.
    pub path: PathBuf,
    /// Its location is not among the server's locations (R16).
    pub location_missing: bool,
    /// This destination is queued or running.
    pub in_progress: bool,
    pub status: DestinationStatus,
    /// From `schedule::evaluate` (D2); `None` for `off`, while in progress
    /// and for a missing location.
    pub next_run_at: Option<i64>,
    pub retry_at: Option<i64>,
}

/// A vault's server destinations (R51).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DestinationViews {
    /// The list was saved from the app (false while the default applies).
    pub saved: bool,
    /// 0 while nothing is saved.
    pub revision: u64,
    pub destinations: Vec<DestinationView>,
}

/// Why a destination's backup was not queued.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EnqueueError {
    /// No server destination of the vault has that id.
    NotFound,
    /// That destination is already queued or running.
    AlreadyQueued,
    /// Its location (the stored path) is not one the server was started
    /// with (R16).
    LocationMissing(PathBuf),
    /// The vault has no server destinations.
    NotConfigured,
    /// The vault's settings file is invalid (D6); the message names it.
    InvalidSettings(String),
}

/// The `last_error` of a destination whose location `location_path` (as
/// stored) is not one the server was started with (R16, D25), and the
/// message of a refused run on it.
pub fn location_missing_message(location_path: &Path) -> String {
    format!(
        "backup location missing: {} is not a --backup-dir of this server",
        location_path.display()
    )
}

/// A test seam around the `.partial` file of one backup: called with the
/// vault folder being backed up and the open file, on the backup's own
/// thread, so a test can hold a backup mid-run.
#[doc(hidden)]
pub type BackupArchiveHook =
    Arc<dyn Fn(&Path, File) -> io::Result<Box<dyn ArchiveSink>> + Send + Sync>;

/// `--backup-dir` checked against the canonical vault root `root` before
/// the server binds (D15). The folder is resolved as the core resolves a
/// destination ([`state::destination_key`]: symlinks followed, a missing
/// tail kept). Inside the root only exactly `<root>/<.name>` is allowed, and
/// never `.memex` or `.incoming`; anything else there is `invalid_argument`.
/// Returns the folder as an absolute path (relative to the working
/// directory). A folder that doesn't exist is accepted: each backup then
/// records `backup_destination_unavailable`.
pub(crate) fn check_dir(dir: &Path, root: &Path) -> anyhow::Result<PathBuf> {
    let shown = dir.display();
    let absolute = std::path::absolute(dir)
        .map_err(|e| InvalidArgument(format!("--backup-dir {shown}: {e}")))?;
    let resolved = PathBuf::from(
        state::destination_key(&absolute)
            .map_err(|e| InvalidArgument(format!("--backup-dir {shown}: {e}")))?,
    );
    if !resolved.starts_with(root) {
        return Ok(absolute);
    }
    let top_level_name = resolved
        .parent()
        .filter(|parent| *parent == root)
        .and_then(|_| resolved.file_name())
        .and_then(|name| name.to_str());
    match top_level_name {
        Some(name)
            if RESERVED_DOT_FOLDERS
                .iter()
                .any(|r| name.eq_ignore_ascii_case(r)) =>
        {
            Err(InvalidArgument(format!(
                "--backup-dir {shown} is the vault root's own {name} folder; use another folder"
            ))
            .into())
        }
        Some(name) if name.starts_with('.') => Ok(absolute),
        _ => Err(InvalidArgument(format!(
            "--backup-dir {shown} is inside the vault root {}; use a folder outside it or a \
             top-level dot folder such as <root>/.backups",
            root.display()
        ))
        .into()),
    }
}

/// Every `--backup-dir`, in the order given, through [`check_dir`]. Two
/// values naming one folder (the same path twice, a symlink to it, another
/// spelling of it) are `invalid_argument` (D8): folders are compared by
/// [`state::destination_key`].
pub(crate) fn check_dirs(dirs: &[PathBuf], root: &Path) -> anyhow::Result<Vec<PathBuf>> {
    let mut checked = Vec::with_capacity(dirs.len());
    let mut keys: Vec<String> = Vec::with_capacity(dirs.len());
    for dir in dirs {
        let absolute = check_dir(dir, root)?;
        let key = state::destination_key(&absolute)
            .map_err(|e| InvalidArgument(format!("--backup-dir {}: {e}", dir.display())))?;
        if let Some(first) = keys.iter().position(|k| *k == key) {
            return Err(InvalidArgument(format!(
                "--backup-dir {} is the same folder as --backup-dir {}; give each backup \
                 location once",
                dir.display(),
                dirs[first].display()
            ))
            .into());
        }
        keys.push(key);
        checked.push(absolute);
    }
    Ok(checked)
}

/// The server's backups: the in-flight set and the one runner shared by the
/// scheduler, the routes and [`BackupService::run_exclusive`].
pub struct BackupService {
    config: Option<BackupConfig>,
    /// `config`'s dirs as locations, in the order given.
    locations: Arc<[Location]>,
    hook: Option<BackupArchiveHook>,
    registry: Arc<Registry>,
    clock: SharedClock,
    /// Every queued or running job.
    jobs: Arc<Mutex<Jobs>>,
    /// The one runner (D8).
    runner: Arc<Runner>,
    /// The `TZ` name read once at start-up (TD7).
    time_zone_name: Option<String>,
}

/// The in-flight set (D8).
#[derive(Default)]
struct Jobs {
    /// (vault key, destination id) of every queued or running backup.
    destinations: HashSet<(String, String)>,
    /// The queued or running jobs of each vault key: backups and
    /// [`BackupService::run_exclusive`] jobs.
    per_vault: HashMap<String, usize>,
}

impl Jobs {
    fn busy(&self, vault: &str) -> bool {
        self.per_vault.get(vault).is_some_and(|n| *n > 0)
    }

    fn queued(&self, vault: &str, id: &str) -> bool {
        self.destinations
            .contains(&(vault.to_string(), id.to_string()))
    }
}

/// A job's entry in [`Jobs`], removed on drop (also while a panicking job's
/// thread unwinds).
struct Claim {
    jobs: Arc<Mutex<Jobs>>,
    vault: String,
    destination: Option<String>,
}

impl Drop for Claim {
    fn drop(&mut self) {
        let mut jobs = lock(&self.jobs);
        if let Some(id) = self.destination.take() {
            jobs.destinations.remove(&(self.vault.clone(), id));
        }
        if let Some(n) = jobs.per_vault.get_mut(&self.vault) {
            *n = n.saturating_sub(1);
            if *n == 0 {
                jobs.per_vault.remove(&self.vault);
            }
        }
    }
}

/// Gives a [`BackupService::run_exclusive`] job's claim back when its caller
/// goes away before the job started; the job then never runs.
struct Withdraw(Arc<Mutex<Option<Claim>>>);

impl Drop for Withdraw {
    fn drop(&mut self) {
        let claim = lock(&self.0).take();
        drop(claim);
    }
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The in-flight key of a vault folder name.
fn key_of(folder: &str) -> String {
    folder.to_ascii_lowercase()
}

/// The folder name of a vault folder path, as on disk.
fn folder_name(vault: &Path) -> String {
    vault
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// One job on the runner: its thread's name and its work.
struct Queued {
    name: String,
    run: Box<dyn FnOnce() + Send>,
}

/// The one runner: a first-in-first-out queue, drained by one pump thread
/// that runs each job on its own thread and waits for it to end before the
/// next starts. The pump thread exists only while there are jobs.
#[derive(Default)]
struct Runner {
    queue: Mutex<Pump>,
}

#[derive(Default)]
struct Pump {
    jobs: VecDeque<Queued>,
    /// A pump thread is draining `jobs`.
    running: bool,
}

impl Runner {
    /// Appends `jobs` to the queue, in order. Returns the jobs it could not
    /// hand to a pump thread (none unless a thread could not be started),
    /// for the caller to drop once it holds no lock.
    #[must_use]
    fn push(self: &Arc<Self>, jobs: Vec<Queued>) -> Vec<Queued> {
        if jobs.is_empty() {
            return Vec::new();
        }
        let mut queue = lock(&self.queue);
        queue.jobs.extend(jobs);
        if queue.running {
            return Vec::new();
        }
        let runner = self.clone();
        match std::thread::Builder::new()
            .name("backup runner".into())
            .spawn(move || runner.pump())
        {
            Ok(_) => {
                queue.running = true;
                Vec::new()
            }
            Err(e) => {
                tracing::error!(error = %e, "backup: could not start the backup runner");
                queue.jobs.drain(..).collect()
            }
        }
    }

    /// Runs the queued jobs one at a time until the queue is empty.
    fn pump(&self) {
        loop {
            let job = {
                let mut queue = lock(&self.queue);
                match queue.jobs.pop_front() {
                    Some(job) => job,
                    None => {
                        queue.running = false;
                        return;
                    }
                }
            };
            let name = job.name.clone();
            match std::thread::Builder::new().name(job.name).spawn(job.run) {
                Ok(thread) => {
                    if thread.join().is_err() {
                        tracing::error!(job = %name, "backup: the backup thread panicked");
                    }
                }
                Err(e) => {
                    tracing::error!(job = %name, error = %e, "backup: could not start the backup thread");
                }
            }
        }
    }
}

/// Why one backup runs.
#[derive(Clone, Copy)]
enum Trigger {
    /// The minute check: only when due, and skipped when unchanged if the
    /// destination says so.
    Scheduled,
    /// `POST …/backup` or "back up now": always writes a new file.
    Requested,
}

/// One server destination of a vault, resolved against the server's
/// locations.
struct Resolved {
    destination: StoredDestination,
    /// The server location it is on; `None` when it is missing (R16).
    location: Option<Location>,
    /// `<location>/<vault folder name>` (the stored location path when it
    /// is missing).
    path: PathBuf,
}

/// A vault's server destinations, in list order.
struct Listed {
    saved: bool,
    revision: u64,
    destinations: Vec<Resolved>,
}

/// The server destinations of the vault folder `vault` named `folder` (R14,
/// D6): the saved list, or for a never-saved vault the default destination on
/// the first of `locations` (none without one). An invalid settings file is
/// `Err` with its message; nothing falls back to the default.
fn list_destinations(
    vault: &Path,
    folder: &str,
    locations: &[Location],
    default_keep: u16,
) -> Result<Listed, String> {
    let (saved, revision, stored) = match settings::read_settings(vault) {
        SettingsRead::NeverSaved => (
            false,
            0,
            locations
                .first()
                .map(|location| settings::default_destination(location, default_keep))
                .into_iter()
                .collect(),
        ),
        SettingsRead::Saved(s) => (true, s.revision, s.destinations),
        SettingsRead::Invalid(message) => return Err(message),
    };
    let destinations = stored
        .into_iter()
        .map(|destination| {
            let location = locations
                .iter()
                .find(|l| l.id == destination.location_id)
                .cloned();
            let path = location
                .as_ref()
                .map_or(&destination.location_path, |l| &l.path)
                .join(folder);
            Resolved {
                destination,
                location,
                path,
            }
        })
        .collect();
    Ok(Listed {
        saved,
        revision,
        destinations,
    })
}

/// The history recorded in `recorded` for the backup folder `path`.
fn history(recorded: &BackupState, path: &Path) -> Option<DestinationState> {
    let key = state::destination_key(path).ok()?;
    recorded.destinations.get(&key).cloned()
}

/// The D17 status keys of `resolved` with history `history`, with the
/// `backup_location_missing` overlay for a missing location (D25): the
/// recorded times are kept and `last_error` names the stored location path.
fn status_of(resolved: &Resolved, history: Option<&DestinationState>) -> DestinationStatus {
    let mut status = history
        .map(|s| DestinationStatus {
            last_attempt_at: Some(s.last_attempt_at),
            last_success_at: s.last_success_at,
            last_result: Some(s.last_result.clone()),
            last_error: s.last_error.clone(),
            last_file: s.last_file.clone(),
            last_file_created_at: s.last_file_created_at,
            last_bytes: s.last_bytes,
        })
        .unwrap_or_default();
    if resolved.location.is_none() {
        status.last_result = Some(LOCATION_MISSING.to_string());
        status.last_error = Some(location_missing_message(
            &resolved.destination.location_path,
        ));
    }
    status
}

/// The legacy `GET …/backup` body (D17) of a destination kept `keep`.
fn d17_body(keep: u16, in_progress: bool, status: &DestinationStatus) -> Value {
    json!({
        "enabled": true,
        "keep": keep,
        "in_progress": in_progress,
        "last_attempt_at": status.last_attempt_at,
        "last_success_at": status.last_success_at,
        "last_result": status.last_result,
        "last_error": status.last_error,
        "last_file": status.last_file,
        "last_file_created_at": status.last_file_created_at,
        "last_bytes": status.last_bytes,
    })
}

/// The legacy `GET …/backup` body of a vault whose settings file is invalid
/// with `message` (D31a): an `internal` failure a v0.7.x app shows as one.
fn invalid_settings_body(message: String) -> Value {
    json!({
        "enabled": true,
        "keep": null,
        "in_progress": false,
        "last_attempt_at": null,
        "last_success_at": null,
        "last_result": "internal",
        "last_error": message,
        "last_file": null,
        "last_file_created_at": null,
        "last_bytes": null,
    })
}

/// The legacy `GET …/backup` body of a vault with no server destination.
fn disabled_body() -> Value {
    json!({
        "enabled": false,
        "keep": null,
        "in_progress": false,
        "last_attempt_at": null,
        "last_success_at": null,
        "last_result": null,
        "last_error": null,
        "last_file": null,
        "last_file_created_at": null,
        "last_bytes": null,
    })
}

/// One backup, as handed to its thread.
struct Job {
    locations: Arc<[Location]>,
    default_keep: u16,
    hook: Option<BackupArchiveHook>,
    clock: SharedClock,
    vault: PathBuf,
    folder: String,
    /// The destination's id.
    id: String,
    trigger: Trigger,
}

impl BackupService {
    /// The service for `config` (`None`: no `--backup-dir`) over the vaults
    /// of `registry`, on the server's base `clock`, in the zone named
    /// `time_zone_name` (`TZ`, when set).
    pub(crate) fn new(
        config: Option<BackupConfig>,
        hook: Option<BackupArchiveHook>,
        registry: Arc<Registry>,
        clock: SharedClock,
        time_zone_name: Option<String>,
    ) -> Self {
        let locations = config
            .iter()
            .flat_map(|c| c.dirs.iter())
            .filter_map(|dir| match Location::new(dir) {
                Ok(location) => Some(location),
                Err(e) => {
                    tracing::error!(path = %dir.display(), error = %e, "backup: not a usable backup location");
                    None
                }
            })
            .collect();
        Self {
            config,
            locations,
            hook,
            registry,
            clock,
            jobs: Arc::new(Mutex::new(Jobs::default())),
            runner: Arc::new(Runner::default()),
            time_zone_name,
        }
    }

    /// The server's base clock and its archive hook, for a backup download's
    /// build (R55, ruling D34): the download is stamped by the clock every
    /// backup reads and writes through the same hook.
    pub(crate) fn export_parts(&self) -> (SharedClock, Option<BackupArchiveHook>) {
        (self.clock.clone(), self.hook.clone())
    }

    /// The server's backup locations (`--backup-dir`), in the order given,
    /// each with its id ([`Location::new`]); empty without `--backup-dir`.
    pub fn locations(&self) -> &[Location] {
        &self.locations
    }

    /// `--backup-keep`: the keep of a new server destination and of the
    /// default destination; [`core_backup::KEEP_DEFAULT`] without
    /// `--backup-dir`.
    pub fn default_keep(&self) -> u16 {
        self.config
            .as_ref()
            .map_or(core_backup::KEEP_DEFAULT, |c| c.keep)
    }

    /// The server's time zone at `now_ms`: the start-up `TZ` name and the
    /// clock's `utc_offset_at(now_ms)` in minutes.
    pub fn time_zone(&self, now_ms: i64) -> TimeZone {
        TimeZone {
            name: self.time_zone_name.clone(),
            utc_offset_minutes: self.clock.utc_offset_at(now_ms).local_minus_utc() / 60,
        }
    }

    /// The server destinations of the vault folder `vault`, in list order:
    /// the saved list, or for a never-saved vault the default destination
    /// on the first location (none without `--backup-dir`). Each view has
    /// its status (R16's overlay for a missing location), whether it is
    /// queued or running, and next/retry from `schedule::evaluate`. An
    /// invalid settings file is `Err` with its message (D6).
    pub async fn destination_views(&self, vault: &Path) -> Result<DestinationViews, String> {
        let key = key_of(&folder_name(vault));
        let (listed, recorded) = self.read(vault).await?;
        let queued: HashSet<String> = lock(&self.jobs)
            .destinations
            .iter()
            .filter(|(v, _)| *v == key)
            .map(|(_, id)| id.clone())
            .collect();
        let destinations = listed
            .destinations
            .into_iter()
            .map(|resolved| {
                let history = history(&recorded, &resolved.path);
                let status = status_of(&resolved, history.as_ref());
                let location_missing = resolved.location.is_none();
                let in_progress = queued.contains(&resolved.destination.id);
                let (next_run_at, retry_at) = if location_missing || in_progress {
                    (None, None)
                } else {
                    let e = schedule::evaluate(
                        &resolved.destination.schedule,
                        history.as_ref(),
                        &*self.clock,
                    );
                    (e.next_run_at, e.retry_at)
                };
                DestinationView {
                    destination: resolved.destination,
                    path: resolved.path,
                    location_missing,
                    in_progress,
                    status,
                    next_run_at,
                    retry_at,
                }
            })
            .collect();
        Ok(DestinationViews {
            saved: listed.saved,
            revision: listed.revision,
            destinations,
        })
    }

    /// Queues a backup ("back up now": always writes a file) of the vault
    /// folder `vault`'s server destination `id` and returns without waiting
    /// for it. `AlreadyQueued` while that destination is queued or running.
    pub async fn enqueue_destination(
        self: &Arc<Self>,
        vault: &Path,
        id: &str,
    ) -> Result<(), EnqueueError> {
        let (listed, _) = self
            .read(vault)
            .await
            .map_err(EnqueueError::InvalidSettings)?;
        let resolved = listed
            .destinations
            .iter()
            .find(|r| r.destination.id == id)
            .ok_or(EnqueueError::NotFound)?;
        if resolved.location.is_none() {
            return Err(EnqueueError::LocationMissing(
                resolved.destination.location_path.clone(),
            ));
        }
        match self.queue_backups(vault, &[id.to_string()], Trigger::Requested, false) {
            Some(queued) if !queued.is_empty() => Ok(()),
            _ => Err(EnqueueError::AlreadyQueued),
        }
    }

    /// Queues a backup ("back up now") of every server destination of the
    /// vault folder `vault`, in list order, skipping one already queued or
    /// running and one whose location is missing; returns the ids queued.
    /// `NotConfigured` when the vault has no server destinations.
    pub async fn enqueue_server_destinations(
        self: &Arc<Self>,
        vault: &Path,
    ) -> Result<Vec<String>, EnqueueError> {
        let (listed, _) = self
            .read(vault)
            .await
            .map_err(EnqueueError::InvalidSettings)?;
        if listed.destinations.is_empty() {
            return Err(EnqueueError::NotConfigured);
        }
        let ids = runnable_ids(&listed);
        let queued = self
            .queue_backups(vault, &ids, Trigger::Requested, false)
            .unwrap_or_default();
        Ok(queued.into_iter().map(|(id, _)| id).collect())
    }

    /// Runs `f` on the one runner, first in first out with every backup,
    /// on its own thread. While queued or running it counts as a job of the
    /// vault folder `vault` (`in_progress`, R56). Returns `f`'s result, or
    /// `None` when `f` did not complete. A caller that drops the returned
    /// future while it is queued never runs `f`.
    pub async fn run_exclusive<T, F>(&self, vault: &Path, f: F) -> Option<T>
    where
        F: FnOnce() -> T + Send + 'static,
        T: Send + 'static,
    {
        let folder = folder_name(vault);
        let key = key_of(&folder);
        let (done, result) = oneshot::channel();
        let slot = Arc::new(Mutex::new(None::<Claim>));
        let leftovers = {
            let mut jobs = lock(&self.jobs);
            *lock(&slot) = Some(self.claim(&mut jobs, &key, None));
            let job_slot = slot.clone();
            let run = move || {
                let Some(claim) = lock(&job_slot).take() else {
                    // The caller went away while this job was queued.
                    return;
                };
                let out = f();
                drop(claim);
                let _ = done.send(out);
            };
            self.runner.push(vec![Queued {
                name: format!("backup job {folder}"),
                run: Box::new(run),
            }])
        };
        drop(leftovers);
        let _withdraw = Withdraw(slot);
        result.await.ok()
    }

    /// Runs the due check of every server destination of every served vault
    /// now (`schedule::evaluate`, from the settings and state files only),
    /// queues each due one not already queued or running, and resolves once
    /// every backup this call queued has ended. A vault with an invalid
    /// settings file runs nothing and is logged. Without `--backup-dir` it
    /// does nothing.
    pub async fn run_due_checks(&self) {
        if self.config.is_none() {
            return;
        }
        let vaults = match self.registry.list().await {
            Ok(vaults) => vaults,
            Err(e) => {
                tracing::warn!(error = ?e, "backup: could not list the served vaults");
                return;
            }
        };
        let mut ended = Vec::new();
        for listed in vaults {
            let vault = self.registry.root().join(&listed.name);
            let due = match self.due_ids(&vault).await {
                Ok(due) => due,
                Err(message) => {
                    tracing::warn!(
                        vault = %listed.name,
                        error = %message,
                        "backup: the vault's backup settings are invalid; none of its server destinations run"
                    );
                    continue;
                }
            };
            let queued = self
                .queue_backups(&vault, &due, Trigger::Scheduled, false)
                .unwrap_or_default();
            for id in due
                .iter()
                .filter(|id| !queued.iter().any(|(q, _)| q == *id))
            {
                tracing::info!(vault = %listed.name, destination = %id, "backup: skipped, this destination is already queued or running");
            }
            ended.extend(queued.into_iter().map(|(_, ended)| ended));
        }
        for ended in ended {
            let _ = ended.await;
        }
    }

    /// `GET …/backup` of the vault folder `vault` (D17, R56): the D17 keys
    /// of its first server destination, `in_progress` while any job of the
    /// vault is queued or running; `enabled` false with nulls when it has
    /// none. When its settings file is invalid, 200 with `enabled` true,
    /// `in_progress` false, `last_result` `internal`, `last_error` the
    /// message naming the file and every other key null, so a v0.7.x app
    /// shows the error (D6, D31a).
    pub(crate) async fn status(&self, vault: PathBuf) -> Value {
        if self.config.is_none() {
            return disabled_body();
        }
        let in_progress = lock(&self.jobs).busy(&key_of(&folder_name(&vault)));
        let (listed, recorded) = match self.read(&vault).await {
            Ok(read) => read,
            Err(message) => {
                tracing::warn!(vault = %folder_name(&vault), error = %message, "backup: the vault's backup settings are invalid");
                return invalid_settings_body(message);
            }
        };
        match listed.destinations.first() {
            Some(first) => {
                let status = status_of(first, history(&recorded, &first.path).as_ref());
                d17_body(first.destination.keep, in_progress, &status)
            }
            None => disabled_body(),
        }
    }

    /// `POST …/backup` of the vault folder `vault` (D17, R56): queues every
    /// server destination of the vault without awaiting them and returns
    /// the GET body with `in_progress` true. 409 `backups_not_configured`
    /// when the vault has none; 409 `backup_in_progress` while any job of
    /// the vault is queued or running; 409 `backup_location_missing` naming
    /// the stored path, queueing nothing, when every one of them has a
    /// missing location (D31); 500 `internal` naming the file when its
    /// settings file is invalid (D6, D31).
    pub(crate) async fn start(self: &Arc<Self>, vault: PathBuf) -> Result<Value, ApiError> {
        if self.config.is_none() {
            return Err(ApiError::new("backups_not_configured", NOT_CONFIGURED));
        }
        let folder = folder_name(&vault);
        if lock(&self.jobs).busy(&key_of(&folder)) {
            return Err(MemexError::BackupInProgress(folder).into());
        }
        let (listed, recorded) = self.read(&vault).await.map_err(|message| {
            tracing::warn!(vault = %folder, error = %message, "backup: the vault's backup settings are invalid");
            ApiError::new("internal", message)
        })?;
        let Some(first) = listed.destinations.first() else {
            return Err(ApiError::new("backups_not_configured", NO_DESTINATIONS));
        };
        let status = status_of(first, history(&recorded, &first.path).as_ref());
        let ids = runnable_ids(&listed);
        if ids.is_empty() {
            return Err(ApiError::new(
                LOCATION_MISSING,
                location_missing_message(&first.destination.location_path),
            ));
        }
        let Some(queued) = self.queue_backups(&vault, &ids, Trigger::Requested, true) else {
            return Err(MemexError::BackupInProgress(folder).into());
        };
        Ok(d17_body(
            first.destination.keep,
            !queued.is_empty(),
            &status,
        ))
    }

    /// The vault's server destinations and its recorded history.
    async fn read(&self, vault: &Path) -> Result<(Listed, BackupState), String> {
        let (vault, locations, keep) = (
            vault.to_path_buf(),
            self.locations.clone(),
            self.default_keep(),
        );
        tokio::task::spawn_blocking(move || {
            let folder = folder_name(&vault);
            let listed = list_destinations(&vault, &folder, &locations, keep)?;
            Ok((listed, state::read_state(&vault)))
        })
        .await
        .unwrap_or_else(|e| Err(format!("could not read the backup settings: {e}")))
    }

    /// The ids of the vault's server destinations due now, in list order.
    async fn due_ids(&self, vault: &Path) -> Result<Vec<String>, String> {
        let (listed, recorded) = self.read(vault).await?;
        Ok(listed
            .destinations
            .iter()
            .filter(|r| r.location.is_some())
            .filter(|r| {
                let history = history(&recorded, &r.path);
                schedule::evaluate(&r.destination.schedule, history.as_ref(), &*self.clock).due
            })
            .map(|r| r.destination.id.clone())
            .collect())
    }

    /// A new entry in `jobs` (locked from `self.jobs`) for a job of the vault
    /// key `vault`, on destination `id` when it is a backup.
    fn claim(&self, jobs: &mut Jobs, vault: &str, id: Option<&str>) -> Claim {
        if let Some(id) = id {
            jobs.destinations
                .insert((vault.to_string(), id.to_string()));
        }
        *jobs.per_vault.entry(vault.to_string()).or_default() += 1;
        Claim {
            jobs: self.jobs.clone(),
            vault: vault.to_string(),
            destination: id.map(str::to_string),
        }
    }

    /// Claims each of the destinations `ids` of the vault folder `vault`
    /// that is not already queued or running and queues its backup, in
    /// order, in one step: nothing else is claimed or queued in between.
    /// With `idle`, queues nothing and answers `None` while any job of the
    /// vault is queued or running. Returns each id queued with a receiver
    /// that resolves once that backup has ended.
    fn queue_backups(
        &self,
        vault: &Path,
        ids: &[String],
        trigger: Trigger,
        idle: bool,
    ) -> Option<Vec<(String, oneshot::Receiver<()>)>> {
        let folder = folder_name(vault);
        let key = key_of(&folder);
        let mut queued = Vec::new();
        let leftovers = {
            let mut jobs = lock(&self.jobs);
            if idle && jobs.busy(&key) {
                return None;
            }
            let mut work = Vec::new();
            for id in ids {
                if jobs.queued(&key, id) {
                    continue;
                }
                let claim = self.claim(&mut jobs, &key, Some(id));
                let job = Job {
                    locations: self.locations.clone(),
                    default_keep: self.default_keep(),
                    hook: self.hook.clone(),
                    clock: self.clock.clone(),
                    vault: vault.to_path_buf(),
                    folder: folder.clone(),
                    id: id.clone(),
                    trigger,
                };
                let (done, ended) = oneshot::channel();
                work.push(Queued {
                    name: format!("backup {folder}"),
                    run: Box::new(move || {
                        job.run();
                        drop(claim);
                        let _ = done.send(());
                    }),
                });
                queued.push((id.clone(), ended));
            }
            self.runner.push(work)
        };
        drop(leftovers);
        Some(queued)
    }
}

/// The ids of `listed`'s destinations whose location is not missing, in
/// list order.
fn runnable_ids(listed: &Listed) -> Vec<String> {
    listed
        .destinations
        .iter()
        .filter(|r| r.location.is_some())
        .map(|r| r.destination.id.clone())
        .collect()
}

impl Job {
    /// One backup, on its own thread: the destination as the vault's
    /// settings now have it (skipped when removed, its location missing or,
    /// for a scheduled run, no longer due), logged and recorded by the core.
    fn run(self) {
        let listed = match list_destinations(
            &self.vault,
            &self.folder,
            &self.locations,
            self.default_keep,
        ) {
            Ok(listed) => listed,
            Err(message) => {
                tracing::warn!(vault = %self.folder, destination = %self.id, error = %message, "backup: skipped, the vault's backup settings are invalid");
                return;
            }
        };
        let Some(resolved) = listed
            .destinations
            .into_iter()
            .find(|r| r.destination.id == self.id)
        else {
            tracing::info!(vault = %self.folder, destination = %self.id, "backup: skipped, the destination was removed while queued");
            return;
        };
        if resolved.location.is_none() {
            tracing::info!(vault = %self.folder, destination = %self.id, "backup: skipped, its location is missing");
            return;
        }
        let (destination, dest) = (resolved.destination, resolved.path);
        if let Trigger::Scheduled = self.trigger {
            // A backup that ended while this one was queued.
            let history = state::destination_state(&self.vault, &dest);
            if !schedule::evaluate(&destination.schedule, history.as_ref(), &*self.clock).due {
                return;
            }
        }
        // The server creates `<dir>/<folder>`, never `<dir>`. When that
        // fails the backup still runs, so the core records why.
        if let Err(e) = std::fs::create_dir(&dest) {
            if e.kind() != io::ErrorKind::AlreadyExists {
                tracing::debug!(path = %dest.display(), error = %e, "backup: could not create the vault's backup folder");
            }
        }
        let vault = self.vault.as_path();
        let hook = self.hook.as_deref();
        let wrap_archive = |file: File| -> io::Result<Box<dyn ArchiveSink>> {
            match hook {
                Some(hook) => hook(vault, file),
                None => Ok(Box::new(file)),
            }
        };
        let seams = BackupSeams {
            clock: &*self.clock,
            probe: &fs_guard::probe,
            wrap_archive: &wrap_archive,
        };
        let request = BackupRequest {
            vault,
            destination: &dest,
            keep: destination.keep,
            if_changed: matches!(self.trigger, Trigger::Scheduled) && destination.only_when_changed,
            source: BackupSource::Hosted,
        };
        match core_backup::backup_with(&request, &seams) {
            Ok(BackupOutcome::Created { file, bytes, .. }) => tracing::info!(
                vault = %self.folder,
                destination = %self.id,
                result = "created",
                file = %file.display(),
                bytes,
                "backup"
            ),
            Ok(BackupOutcome::Unchanged { .. }) => {
                tracing::info!(vault = %self.folder, destination = %self.id, result = "unchanged", "backup")
            }
            Err(e) => tracing::warn!(
                vault = %self.folder,
                destination = %self.id,
                code = e.code(),
                error = %e,
                "backup failed"
            ),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::key_of;

    #[test]
    fn the_in_flight_key_ignores_the_case_of_a_folder_name() {
        assert_eq!(key_of("Notes"), "notes");
        assert_eq!(key_of("Notes"), key_of("nOTES"));
        assert_ne!(key_of("notes"), key_of("notes2"));
    }
}
