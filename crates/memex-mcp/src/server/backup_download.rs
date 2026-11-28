//! `GET /vaults/{name}/api/v1/backup/download` (Spec #197 R55; ruling D10).
//!
//! The wire names of the download live here once (ruling D4); the CLI's
//! `backup --remote` imports them.
//!
//! A download is built on the server's one backup runner
//! ([`BackupService::run_exclusive`]), into a spool file in
//! `<root>/.memex/tmp/` (mode 0600), through the server's clock and archive
//! hook as every backup is (ruling D34). The runner is released once the
//! file is built, before the first body byte is sent (TD8); the body streams
//! from the spool file, which is deleted when the send ends, when the client
//! goes away, or when nobody is left to send it. It never writes
//! `backup-state.json`.

use std::fs::{self, File};
use std::io;
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::task::{Context, Poll};

use axum::body::Body;
use axum::http::{header, StatusCode};
use axum::response::Response;
use memex_core::backup::export::{self, Export};
use memex_core::backup::{ArchiveSink, BackupSeams};
use memex_core::fs_guard;
use tokio::io::{AsyncRead, ReadBuf};
use tokio_util::io::ReaderStream;

use super::backup::{BackupArchiveHook, BackupService};
use super::error::ApiError;
use super::request_clock::SharedClock;

/// Response header carrying the backed-up vault's id.
pub const VAULT_ID_HEADER: &str = "X-Memex-Vault-Id";

/// Response header (200 and 204) carrying the vault's backup fingerprint.
pub const FINGERPRINT_HEADER: &str = "X-Memex-Backup-Fingerprint";

/// Response header carrying the backup's creation time, in unix ms.
pub const CREATED_AT_HEADER: &str = "X-Memex-Backup-Created-At";

/// Query parameter holding the fingerprint of the client's last backup.
pub const IF_CHANGED_FROM_QUERY: &str = "if_changed_from";

/// The spool folder of the vault root `root`: `<root>/.memex/tmp/`.
fn spool_dir(root: &Path) -> PathBuf {
    root.join(".memex").join("tmp")
}

/// Deletes every spool file left in `<root>/.memex/tmp/` (a download cut
/// short by a crash), once at start-up before the server serves. A missing
/// folder is not an error.
pub fn clean_spool(root: &std::path::Path) {
    let dir = spool_dir(root);
    let entries = match fs::read_dir(&dir) {
        Ok(entries) => entries,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return,
        Err(e) => {
            tracing::warn!(path = %dir.display(), error = %e, "backup download: could not read the spool folder");
            return;
        }
    };
    for entry in entries.filter_map(Result::ok) {
        let path = entry.path();
        let removed = match fs::symlink_metadata(&path) {
            Ok(meta) if meta.is_dir() => fs::remove_dir_all(&path),
            Ok(_) => fs::remove_file(&path),
            Err(e) => Err(e),
        };
        match removed {
            Ok(()) => {
                tracing::info!(path = %path.display(), "backup download: deleted a spool file left from an earlier run")
            }
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => {
                tracing::warn!(path = %path.display(), error = %e, "backup download: could not delete a spool file left from an earlier run");
            }
        }
    }
}

/// A built spool file, open for reading. Dropping it deletes the file:
/// after the send, when the client went away mid-body, or on the runner's
/// thread when the request went away before the build ended.
struct Spooled {
    path: PathBuf,
    file: Option<File>,
}

impl Drop for Spooled {
    fn drop(&mut self) {
        drop(self.file.take());
        if let Err(e) = fs::remove_file(&self.path) {
            if e.kind() != io::ErrorKind::NotFound {
                tracing::warn!(path = %self.path.display(), error = %e, "backup download: could not delete the spool file");
            }
        }
    }
}

/// What a download's build made.
enum Built {
    /// The vault's fingerprint is the caller's `if_changed_from`.
    Unchanged { fp: String },
    /// A backup zip in the spool folder.
    Spooled {
        spool: Spooled,
        file_name: String,
        vault_id: String,
        fp: String,
        created_at: i64,
        bytes: u64,
    },
}

/// The body: the spool file read in chunks, deleted once the body is
/// dropped (sent to the end or abandoned).
struct SpoolBody {
    file: tokio::fs::File,
    _spool: Spooled,
}

impl AsyncRead for SpoolBody {
    fn poll_read(
        self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        Pin::new(&mut self.get_mut().file).poll_read(cx, buf)
    }
}

/// Builds a backup of the vault folder `vault` into `spool_dir`, on the
/// runner's thread.
fn build(
    vault: &Path,
    if_changed_from: Option<&str>,
    spool_dir: &Path,
    clock: SharedClock,
    hook: Option<BackupArchiveHook>,
) -> memex_core::Result<Built> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(spool_dir)
        .map_err(|e| {
            memex_core::MemexError::BackupFailed(format!(
                "create the spool folder {}: {e}",
                spool_dir.display()
            ))
        })?;
    let wrap_archive = |file: File| -> io::Result<Box<dyn ArchiveSink>> {
        match hook.as_deref() {
            Some(hook) => hook(vault, file),
            None => Ok(Box::new(file)),
        }
    };
    let seams = BackupSeams {
        clock: &*clock,
        probe: &fs_guard::probe,
        wrap_archive: &wrap_archive,
    };
    match export::export_with(vault, if_changed_from, spool_dir, &seams)? {
        Export::Unchanged { fp, .. } => Ok(Built::Unchanged { fp }),
        Export::Built {
            path,
            file_name,
            vault_id,
            fp,
            created_at,
            bytes,
        } => {
            // From here on the guard owns the file: any return deletes it.
            let mut spool = Spooled { path, file: None };
            spool.file = Some(File::open(&spool.path).map_err(|e| {
                memex_core::MemexError::BackupFailed(format!("open {}: {e}", spool.path.display()))
            })?);
            Ok(Built::Spooled {
                spool,
                file_name,
                vault_id,
                fp,
                created_at,
                bytes,
            })
        }
    }
}

/// Answers a download of the vault folder `vault` of the vault root `root`
/// (R55): 200 with the backup zip streamed from the spool file and every
/// `X-Memex-*` header; 204 with [`FINGERPRINT_HEADER`] when the vault's
/// fingerprint is `if_changed_from`; 500 C1 `backup_failed` when the build
/// failed, `internal` when it didn't complete.
pub(crate) async fn download(
    service: &BackupService,
    root: &Path,
    vault: PathBuf,
    if_changed_from: Option<String>,
) -> Result<Response, ApiError> {
    let spool_dir = spool_dir(root);
    let (clock, hook) = service.export_parts();
    let build_vault = vault.clone();
    let built = service
        .run_exclusive(&vault, move || {
            build(
                &build_vault,
                if_changed_from.as_deref(),
                &spool_dir,
                clock,
                hook,
            )
        })
        .await
        .ok_or_else(|| {
            ApiError::new("internal", "the backup download's build did not complete")
        })??;
    match built {
        Built::Unchanged { fp } => Ok(Response::builder()
            .status(StatusCode::NO_CONTENT)
            .header(FINGERPRINT_HEADER, fp)
            .body(Body::empty())?),
        Built::Spooled {
            mut spool,
            file_name,
            vault_id,
            fp,
            created_at,
            bytes,
        } => {
            let file = spool
                .file
                .take()
                .map(tokio::fs::File::from_std)
                .ok_or_else(|| ApiError::new("internal", "the spool file is not open"))?;
            let body = SpoolBody {
                file,
                _spool: spool,
            };
            Ok(Response::builder()
                .status(StatusCode::OK)
                .header(header::CONTENT_TYPE, "application/zip")
                .header(header::CONTENT_LENGTH, bytes)
                .header(
                    header::CONTENT_DISPOSITION,
                    format!("attachment; filename=\"{file_name}\""),
                )
                .header(VAULT_ID_HEADER, vault_id)
                .header(FINGERPRINT_HEADER, fp)
                .header(CREATED_AT_HEADER, created_at.to_string())
                .body(Body::from_stream(ReaderStream::new(body)))?)
        }
    }
}
