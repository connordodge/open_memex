//! One backup of a local vault (Spec #315 req 1-17a; architecture D9).
//! Filler: R1b.
//!
//! The steps run in D9's fixed order. Steps 1-3 (the network-drive guard,
//! the manifest's vault_id, the lock) are never recorded; from step 4 on,
//! every failure is recorded in `backup-state.json` under the destination's
//! [`state::destination_key`], while the lock is held. The clock is read
//! once, at the start, and that one value stamps the file name, backup.json's
//! `created_at` and every time field recorded.

pub(crate) mod archive;

use std::fs::{self, File, OpenOptions};
use std::io;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::Value;
use ulid::Ulid;

use super::{lock, names, snapshot, state, BackupOutcome, BackupRequest, BackupSeams};
use crate::error::MemexError;
use crate::vault::{MANIFEST_FILENAME, OBJECTS_DIR};
use crate::{fs_guard, Result};

/// See [`super::backup_with`].
pub fn backup_with(r: &BackupRequest, s: &BackupSeams) -> Result<BackupOutcome> {
    let now = s.clock.now_ms();
    // (1) The vault, never the destination, goes through the guard (req 13).
    fs_guard::check_with(r.vault, s.probe)?;
    // (2) A missing or unreadable vault folder is `internal` (req 17).
    let manifest = Manifest::read(r.vault)?;
    let vault_dir = fs::canonicalize(r.vault)?;
    // (3)
    let _lock = lock::try_lock(r.vault)?;

    let run = Run {
        request: r,
        seams: s,
        now,
        manifest: &manifest,
        vault_dir: &vault_dir,
    };
    run.locked().inspect_err(|e| {
        if let Err(not_recorded) = state::record_failed(r.vault, r.destination, now, e) {
            tracing::warn!(error = %not_recorded, "backup: could not record the failure");
        }
    })
}

/// `manifest.json`: its bytes go into the zip as read here.
pub(crate) struct Manifest {
    pub(crate) bytes: Vec<u8>,
    pub(crate) vault_id: String,
}

impl Manifest {
    pub(crate) fn read(vault: &Path) -> Result<Self> {
        let path = vault.join(MANIFEST_FILENAME);
        let bytes = fs::read(&path)?;
        let value: Value = serde_json::from_slice(&bytes).map_err(|e| {
            MemexError::BackupFailed(format!("{} is not JSON: {e}", path.display()))
        })?;
        let vault_id = value
            .get("vault_id")
            .and_then(Value::as_str)
            .filter(|id| Ulid::from_string(id).is_ok())
            .ok_or_else(|| {
                MemexError::BackupFailed(format!(
                    "{}: vault_id {} is not a ULID",
                    path.display(),
                    value.get("vault_id").unwrap_or(&Value::Null)
                ))
            })?
            .to_string();
        Ok(Manifest { bytes, vault_id })
    }
}

/// Steps 4-11, run while the lock is held.
struct Run<'a> {
    request: &'a BackupRequest<'a>,
    seams: &'a BackupSeams<'a>,
    now: i64,
    manifest: &'a Manifest,
    /// The vault folder, canonical.
    vault_dir: &'a Path,
}

impl Run<'_> {
    fn locked(&self) -> Result<BackupOutcome> {
        let r = self.request;
        let vault_id = &self.manifest.vault_id;
        // (4)
        let dest = check_destination(r.destination, self.vault_dir)?;
        let final_name = names::file_name(&label(self.vault_dir), self.now, vault_id);
        let partial_name = names::partial_name(&final_name);
        // (5)
        let mut partial = Partial::create(dest.join(&partial_name))?;
        // (6)
        delete_leftover_partials(&dest, vault_id, &partial_name, self.now)?;
        // (7)
        let snapshot = snapshot::take_snapshot(r.vault)?;
        let objects_dir = r.vault.join(OBJECTS_DIR);
        let objects = archive::list_objects(&objects_dir)?;
        let content = archive::Content {
            snapshot: &snapshot.path,
            manifest: &self.manifest.bytes,
            objects_dir: &objects_dir,
            objects: &objects,
        };

        // (8)
        if r.if_changed {
            let prior = state::destination_state(r.vault, r.destination);
            if let Some(prior) = prior.filter(|p| p.last_fingerprint.is_some()) {
                let fingerprint = content.fingerprint()?;
                if prior.last_fingerprint.as_deref() == Some(fingerprint.as_str()) {
                    partial.delete();
                    state::record_unchanged(r.vault, r.destination, self.now)
                        .map_err(not_recorded)?;
                    return Ok(BackupOutcome::Unchanged {
                        vault_id: vault_id.clone(),
                        fingerprint,
                        last_file: prior.last_file.map(|name| dest.join(name)),
                    });
                }
            }
        }

        // (9)
        let info = archive::Info {
            vault_id,
            schema_version: snapshot.schema_version,
            created_at: self.now,
            source: r.source,
        };
        let (fingerprint, bytes) = write_archive(&mut partial, &content, &info, self.seams)?;
        let final_path = dest.join(&final_name);
        partial.rename_to(&final_path)?;
        sync_folder(&dest);

        // (10) The new file is in place, so nothing from here on may turn
        // this run into a failure that leaves it there (req 5).
        let removed = retention(&dest, vault_id, &final_name, r.keep);
        // (11)
        state::record_created(
            r.vault,
            r.destination,
            self.now,
            &final_name,
            bytes,
            &fingerprint,
        )
        .map_err(not_recorded)?;
        Ok(BackupOutcome::Created {
            vault_id: vault_id.clone(),
            file: final_path,
            bytes,
            fingerprint,
            removed,
        })
    }
}

/// Step 9: writes the zip of `content` into `partial`'s file through the
/// `wrap_archive` seam and syncs it. Returns the zip's fingerprint and size.
pub(crate) fn write_archive(
    partial: &mut Partial,
    content: &archive::Content,
    info: &archive::Info,
    seams: &BackupSeams,
) -> Result<(String, u64)> {
    let file = partial.take_file();
    let sync = file
        .try_clone()
        .map_err(|e| failed(&format!("open {}", partial.path.display()), e))?;
    let sink = (seams.wrap_archive)(file)
        .map_err(|e| failed(&format!("open {}", partial.path.display()), e))?;
    let fingerprint = content.write(sink, info)?;
    sync.sync_all()
        .map_err(|e| failed(&format!("sync {}", partial.path.display()), e))?;
    let bytes = sync
        .metadata()
        .map_err(|e| failed(&format!("stat {}", partial.path.display()), e))?
        .len();
    Ok((fingerprint, bytes))
}

/// A `backup_failed` for an I/O step.
pub(crate) fn failed(what: &str, e: impl std::fmt::Display) -> MemexError {
    MemexError::BackupFailed(format!("{what}: {e}"))
}

/// Writing `backup-state.json` failed after the backup itself succeeded.
pub(crate) fn not_recorded(e: MemexError) -> MemexError {
    failed("record backup-state.json", e)
}

/// The label of the vault folder's name (D10).
pub(crate) fn label(vault_dir: &Path) -> String {
    let name = vault_dir
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    names::label_for(&name)
}

/// Step 4: `destination` is an existing folder outside the vault. Returns
/// its [`state::destination_key`] as a path: every file this run writes,
/// deletes or prints is under it.
fn check_destination(destination: &Path, vault_dir: &Path) -> Result<PathBuf> {
    let dest = existing_destination(destination)?;
    // Component-wise: `<root>/my notes backups` is not inside `<root>/my notes`.
    if dest.starts_with(vault_dir) {
        return Err(MemexError::BackupDestinationInsideVault(format!(
            "{} is inside {}",
            dest.display(),
            vault_dir.display()
        )));
    }
    Ok(dest)
}

/// `destination` is an existing folder (else `backup_destination_unavailable`,
/// with nothing created). Returns its [`state::destination_key`] as a path.
pub(crate) fn existing_destination(destination: &Path) -> Result<PathBuf> {
    let unavailable = |why: &dyn std::fmt::Display| {
        MemexError::BackupDestinationUnavailable(format!("{}: {why}", destination.display()))
    };
    match fs::metadata(destination) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => return Err(unavailable(&"not a folder")),
        Err(e) => return Err(unavailable(&e)),
    }
    Ok(PathBuf::from(
        state::destination_key(destination).map_err(|e| unavailable(&e))?,
    ))
}

/// This run's `.partial` file: deleted on every way out except the rename
/// to the final name (req 5).
pub(crate) struct Partial {
    path: PathBuf,
    file: Option<File>,
    armed: bool,
}

impl Partial {
    /// A new private file (mode 0600) at `path`, which must not exist yet:
    /// an export's spool file. Deleted on every way out except [`Self::keep`].
    pub(crate) fn create_private(path: PathBuf) -> Result<Self> {
        let file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(&path)
            .map_err(|e| failed(&format!("create {}", path.display()), e))?;
        Ok(Partial {
            path,
            file: Some(file),
            armed: true,
        })
    }

    /// The complete file stays where it is; returns its path.
    pub(crate) fn keep(mut self) -> PathBuf {
        self.armed = false;
        std::mem::take(&mut self.path)
    }

    /// Where the file is.
    pub(crate) fn path(&self) -> &Path {
        &self.path
    }

    /// Step 5: create and truncate, so a leftover with this run's own name
    /// (an interrupted backup in the same second) starts empty.
    pub(crate) fn create(path: PathBuf) -> Result<Self> {
        let file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            // Never truncate whatever a symlink with this name points at.
            .custom_flags(libc::O_NOFOLLOW)
            .open(&path)
            .map_err(|e| partial_error(&path, e))?;
        Ok(Partial {
            path,
            file: Some(file),
            armed: true,
        })
    }

    /// A received backup's partial, which must not exist yet. Its name comes
    /// from the server at one-second resolution, so in a shared folder (P1) a
    /// same-named `.partial` may be another writer's file in progress (R11):
    /// it is never truncated or deleted, and this receive is `backup_failed`.
    pub(crate) fn create_exclusive(path: PathBuf) -> Result<Self> {
        let file = OpenOptions::new()
            .write(true)
            .create_new(true)
            // A symlink with this name is "already exists" too.
            .custom_flags(libc::O_NOFOLLOW)
            .open(&path)
            .map_err(|e| match e.kind() {
                io::ErrorKind::AlreadyExists => MemexError::BackupFailed(format!(
                    "{} already exists: another backup may be writing it",
                    path.display()
                )),
                _ => partial_error(&path, e),
            })?;
        Ok(Partial {
            path,
            file: Some(file),
            armed: true,
        })
    }

    /// The open file, handed to the archive writer.
    pub(crate) fn take_file(&mut self) -> File {
        self.file.take().expect("the partial's file is taken once")
    }

    /// Deletes the partial now.
    fn delete(&mut self) {
        self.file = None;
        if self.armed {
            self.armed = false;
            if let Err(e) = fs::remove_file(&self.path) {
                tracing::warn!(path = %self.path.display(), error = %e, "backup: could not delete the partial");
            }
        }
    }

    /// Renames the complete partial to `final_path` (replacing a backup of
    /// the same second, req 4).
    pub(crate) fn rename_to(&mut self, final_path: &Path) -> Result<()> {
        fs::rename(&self.path, final_path).map_err(|e| {
            failed(
                &format!("rename {} to {}", self.path.display(), final_path.display()),
                e,
            )
        })?;
        self.armed = false;
        Ok(())
    }
}

/// A partial that can't be created: a folder that refuses writes is
/// `backup_destination_unavailable`, anything else `backup_failed`.
fn partial_error(path: &Path, e: io::Error) -> MemexError {
    match e.raw_os_error() {
        Some(libc::EACCES | libc::EPERM | libc::EROFS | libc::ENOENT) => {
            MemexError::BackupDestinationUnavailable(format!(
                "cannot write {}: {e}",
                path.display()
            ))
        }
        _ => failed(&format!("create {}", path.display()), e),
    }
}

impl Drop for Partial {
    fn drop(&mut self) {
        self.delete();
    }
}

/// The names in `dest`. A name that isn't UTF-8 is no backup's and is skipped.
fn names_in(dest: &Path) -> Result<Vec<(String, fs::FileType)>> {
    let read = |e: io::Error| failed(&format!("list {}", dest.display()), e);
    let mut out = Vec::new();
    for entry in fs::read_dir(dest).map_err(read)? {
        let entry = entry.map_err(read)?;
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        out.push((name, entry.file_type().map_err(read)?));
    }
    Ok(out)
}

/// How old a leftover `.partial` must be before a run deletes it (Spec #197
/// R11): younger, it may be another writer's backup in progress.
const LEFTOVER_AGE_MS: i64 = 86_400_000;

/// Step 6: deletes leftover `.partial` files of `vault_id` (any label), not
/// this run's own, whose mtime is at or before `now - 24 h` (`now` is the
/// run's clock; an mtime after `now` is never old enough). One that can't be
/// deleted, or whose mtime can't be read, is left for the next run.
pub(crate) fn delete_leftover_partials(
    dest: &Path,
    vault_id: &str,
    own: &str,
    now: i64,
) -> Result<()> {
    let Some(cutoff) = system_time(now.saturating_sub(LEFTOVER_AGE_MS)) else {
        return Ok(());
    };
    for (name, _) in names_in(dest)? {
        if name != own && names::is_partial_for(&name, vault_id) {
            let path = dest.join(&name);
            let old_enough = fs::symlink_metadata(&path)
                .and_then(|meta| meta.modified())
                .is_ok_and(|mtime| mtime <= cutoff);
            if !old_enough {
                continue;
            }
            if let Err(e) = fs::remove_file(&path) {
                tracing::warn!(path = %path.display(), error = %e, "backup: could not delete a leftover partial");
            }
        }
    }
    Ok(())
}

/// The instant `ms` unix milliseconds name (before 1970 too); `None` out of
/// `SystemTime`'s range.
fn system_time(ms: i64) -> Option<SystemTime> {
    let span = Duration::from_millis(ms.unsigned_abs());
    if ms >= 0 {
        UNIX_EPOCH.checked_add(span)
    } else {
        UNIX_EPOCH.checked_sub(span)
    }
}

/// Step 10 (req 11): of the files in `dest` that parse as backups of
/// `vault_id`, keeps the one just written plus the newest `keep - 1` others
/// by file-name timestamp, and deletes the rest. Nothing else is read or
/// touched. Returns the deleted paths. It runs after the rename, so it never
/// fails the run: a file that can't be deleted (or a folder that can't be
/// listed) is logged, left in place and not returned.
pub(crate) fn retention(dest: &Path, vault_id: &str, written: &str, keep: u16) -> Vec<PathBuf> {
    let names = match names_in(dest) {
        Ok(names) => names,
        Err(e) => {
            tracing::warn!(error = %e, "backup: retention skipped");
            return Vec::new();
        }
    };
    let mut others: Vec<(String, String)> = names
        .into_iter()
        .filter(|(name, kind)| kind.is_file() && name != written)
        .filter_map(|(name, _)| {
            names::parse_file_name(&name)
                .filter(|p| p.vault_id == vault_id)
                .map(|p| (p.timestamp, name))
        })
        .collect();
    // Newest first; equal timestamps in a fixed order.
    others.sort_by(|a, b| b.cmp(a));
    let mut removed = Vec::new();
    for (_, name) in others.into_iter().skip(usize::from(keep).saturating_sub(1)) {
        let path = dest.join(&name);
        match fs::remove_file(&path) {
            Ok(()) => removed.push(path),
            // Someone else removed it first.
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => {
                tracing::warn!(path = %path.display(), error = %e, "backup: retention could not delete an old backup");
            }
        }
    }
    removed
}

/// Makes the rename durable. Some network filesystems refuse to sync a
/// folder; the file itself is already synced, so that is not a failure.
pub(crate) fn sync_folder(dest: &Path) {
    if let Err(e) = File::open(dest).and_then(|f| f.sync_all()) {
        tracing::debug!(path = %dest.display(), error = %e, "backup: folder sync skipped");
    }
}
