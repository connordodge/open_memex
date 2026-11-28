//! Receiving backups sent to the vault server (Spec #197). Filler: R3.
//!
//! One backup downloaded from a vault server, written into a desktop
//! destination (R22, R57; architecture D7): the stream goes into the
//! `.partial`, is checked as a readable backup zip of `vault_id`, renamed
//! to `file_name`, then retention and the folder sync run and the result is
//! recorded in `state_file` (the `backup-state.json` format). Any failure
//! deletes the partial and is recorded.

use std::fs::File;
use std::io::{self, BufReader, Read};
use std::path::Path;

use zip::ZipArchive;

use super::lock::BackupLock;
use super::run::{self, failed, not_recorded, Partial};
use super::{names, restore, state, BackupOutcome, BackupSeams};
use crate::error::MemexError;
use crate::Result;

/// One received backup, described by the server's response headers.
#[derive(Debug, Clone, Copy)]
pub struct ReceiveRequest<'a> {
    /// The destination folder.
    pub dest: &'a Path,
    pub keep: u16,
    /// Where history is recorded (`--state-file`).
    pub state_file: &'a Path,
    /// The backup's final file name (`Content-Disposition`).
    pub file_name: &'a str,
    /// `X-Memex-Vault-Id`.
    pub vault_id: &'a str,
    /// `X-Memex-Backup-Created-At` (unix ms).
    pub created_at: i64,
    /// `X-Memex-Backup-Fingerprint`.
    pub fp: &'a str,
}

/// Receives the backup `body` into `r.dest` while the caller holds `lock`
/// (the state file's lock).
///
/// The clock is read once; that value is every time recorded, and the
/// file's own time (`last_file_created_at`) is `r.created_at`. A missing
/// destination is `backup_destination_unavailable` and nothing is created;
/// a `file_name` that isn't a backup file name of `r.vault_id`, a
/// `.partial` of that name that already exists (left untouched), a stream
/// that fails or ends early, and a zip that fails the check (restore.rs's
/// validation without its schema gate, then its vault id against
/// `r.vault_id`) are `backup_failed`.
/// Every failure deletes the partial, is recorded in `r.state_file` with the
/// returned error's code and message, and is returned.
pub fn receive_with(
    r: &ReceiveRequest,
    _lock: &BackupLock,
    body: &mut dyn Read,
    seams: &BackupSeams,
) -> Result<BackupOutcome> {
    let now = seams.clock.now_ms();
    receive(r, body, now).inspect_err(|e| {
        if let Err(not_recorded) =
            state::record_failure_at(r.state_file, r.dest, now, e.code(), &e.to_string())
        {
            tracing::warn!(error = %not_recorded, "backup: could not record the failure");
        }
    })
}

fn receive(r: &ReceiveRequest, body: &mut dyn Read, now: i64) -> Result<BackupOutcome> {
    let dest = run::existing_destination(r.dest)?;
    // The name comes from the server: only a backup of this vault id, which
    // has no `/` and can't be a `.partial`, is ever written.
    if names::parse_file_name(r.file_name).is_none_or(|p| p.vault_id != r.vault_id) {
        return Err(MemexError::BackupFailed(format!(
            "the server named the backup {:?}, not a backup file name of vault {}",
            r.file_name, r.vault_id
        )));
    }
    let partial_name = names::partial_name(r.file_name);
    let mut partial = Partial::create_exclusive(dest.join(&partial_name))?;
    run::delete_leftover_partials(&dest, r.vault_id, &partial_name, now)?;

    let bytes = download(&mut partial, body)?;
    check(partial.path(), r.vault_id)?;

    let final_path = dest.join(r.file_name);
    partial.rename_to(&final_path)?;
    run::sync_folder(&dest);
    // The new file is in place: retention never fails the receive.
    let removed = run::retention(&dest, r.vault_id, r.file_name, r.keep);
    state::record_created_at(
        r.state_file,
        r.dest,
        now,
        r.created_at,
        r.file_name,
        bytes,
        r.fp,
    )
    .map_err(not_recorded)?;
    Ok(BackupOutcome::Created {
        vault_id: r.vault_id.to_string(),
        file: final_path,
        bytes,
        fingerprint: r.fp.to_string(),
        removed,
    })
}

/// Writes the whole of `body` into the partial as it is read, synced.
/// Returns the bytes written.
fn download(partial: &mut Partial, body: &mut dyn Read) -> Result<u64> {
    let mut file = partial.take_file();
    let path = partial.path();
    let bytes = io::copy(body, &mut file)
        .map_err(|e| failed(&format!("download into {}", path.display()), e))?;
    file.sync_all()
        .map_err(|e| failed(&format!("sync {}", path.display()), e))?;
    Ok(bytes)
}

/// The downloaded file is a readable backup zip of `vault_id` (R22). A
/// backup of a newer schema than this binary's passes: it is a valid
/// backup that a newer `memex` restores.
fn check(path: &Path, vault_id: &str) -> Result<()> {
    let not_a_backup =
        |e: &dyn std::fmt::Display| failed("the downloaded file is not a valid backup", e);
    let file = File::open(path).map_err(|e| failed(&format!("open {}", path.display()), e))?;
    let mut archive = ZipArchive::new(BufReader::new(file)).map_err(|e| not_a_backup(&e))?;
    let plan = restore::validate_archive(&mut archive).map_err(|e| not_a_backup(&e))?;
    if plan.vault_id != vault_id {
        return Err(MemexError::BackupFailed(format!(
            "the downloaded backup is of vault {}, not {vault_id}",
            plan.vault_id
        )));
    }
    Ok(())
}
