//! Backup export to a destination (Spec #197). Filler: R2/R3.
//!
//! One backup of a vault into a spool folder, for the vault server's
//! download route (R55, architecture D7): one snapshot, fingerprinted once;
//! `Unchanged` when that fingerprint is the caller's, otherwise that same
//! snapshot zipped into `spool_dir` (mode 0600, source `hosted`). It never
//! takes `backup.lock` and never writes `backup-state.json`.

use std::fs;
use std::path::{Path, PathBuf};

use ulid::Ulid;

use super::run::{self, archive, Manifest, Partial};
use super::{names, snapshot, BackupSeams, BackupSource};
use crate::vault::OBJECTS_DIR;
use crate::{fs_guard, Result};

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
///
/// The clock is read once: that value stamps the file name, `backup.json`'s
/// `created_at` and `Built::created_at`. The spool file has a name of its
/// own (two exports in one second never share one); the caller sends it as
/// `file_name` and deletes it. A failure leaves nothing in `spool_dir`.
pub fn export_with(
    vault: &Path,
    if_changed_from: Option<&str>,
    spool_dir: &Path,
    seams: &BackupSeams,
) -> Result<Export> {
    let now = seams.clock.now_ms();
    // The vault goes through the network-drive guard, as in a backup.
    fs_guard::check_with(vault, seams.probe)?;
    let manifest = Manifest::read(vault)?;
    let vault_dir = fs::canonicalize(vault)?;
    let vault_id = &manifest.vault_id;

    let snapshot = snapshot::take_snapshot(vault)?;
    let objects_dir = vault.join(OBJECTS_DIR);
    let objects = archive::list_objects(&objects_dir)?;
    let content = archive::Content {
        snapshot: &snapshot.path,
        manifest: &manifest.bytes,
        objects_dir: &objects_dir,
        objects: &objects,
    };

    if let Some(previous) = if_changed_from {
        let fp = content.fingerprint()?;
        if fp == previous {
            return Ok(Export::Unchanged {
                vault_id: vault_id.clone(),
                fp,
            });
        }
    }

    let file_name = names::file_name(&run::label(&vault_dir), now, vault_id);
    let mut spool =
        Partial::create_private(spool_dir.join(format!("{file_name}.{}.spool", Ulid::new())))?;
    let info = archive::Info {
        vault_id,
        schema_version: snapshot.schema_version,
        created_at: now,
        source: BackupSource::Hosted,
    };
    let (fp, bytes) = run::write_archive(&mut spool, &content, &info, seams)?;
    Ok(Export::Built {
        path: spool.keep(),
        file_name,
        vault_id: vault_id.clone(),
        fp,
        created_at: now,
        bytes,
    })
}
