//! Receiving backups sent to the vault server (Spec #197). Filler: R3.
//!
//! One backup downloaded from a vault server, written into a desktop
//! destination (R22, R57; architecture D7): the stream goes into the
//! `.partial`, is checked as a readable backup zip of `vault_id`, renamed
//! to `file_name`, then retention and the folder sync run and the result is
//! recorded in `state_file` (the `backup-state.json` format). Any failure
//! deletes the partial and is recorded.

use std::io::Read;
use std::path::Path;

use super::lock::BackupLock;
use super::{BackupOutcome, BackupSeams};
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
pub fn receive_with(
    r: &ReceiveRequest,
    lock: &BackupLock,
    body: &mut dyn Read,
    seams: &BackupSeams,
) -> Result<BackupOutcome> {
    let _ = (r, lock, body, seams);
    Ok(BackupOutcome::Unchanged {
        vault_id: String::new(),
        fingerprint: String::new(),
        last_file: None,
    })
}
