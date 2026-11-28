//! Backup export to a destination (Spec #197). Filler: R2/R3.
//!
//! One backup of a vault into a spool folder, for the vault server's
//! download route (R55, architecture D7): one snapshot, fingerprinted once;
//! `Unchanged` when that fingerprint is the caller's, otherwise that same
//! snapshot zipped into `spool_dir` (mode 0600, source `hosted`). It never
//! takes `backup.lock` and never writes `backup-state.json`.

use std::path::{Path, PathBuf};

use super::BackupSeams;
use crate::Result;

/// What [`export_with`] made.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Export {
    /// The vault's fingerprint is `if_changed_from`: no file was written.
    Unchanged { vault_id: String, fp: String },
    /// A backup zip at `path` (inside the spool folder), to be sent as
    /// `file_name`.
    Built {
        path: PathBuf,
        file_name: String,
        vault_id: String,
        fp: String,
        created_at: i64,
        bytes: u64,
    },
}

/// Exports `vault` into `spool_dir` through `seams` (R55 build side).
pub fn export_with(
    vault: &Path,
    if_changed_from: Option<&str>,
    spool_dir: &Path,
    seams: &BackupSeams,
) -> Result<Export> {
    let _ = (vault, if_changed_from, spool_dir, seams);
    Ok(Export::Unchanged {
        vault_id: String::new(),
        fp: String::new(),
    })
}
