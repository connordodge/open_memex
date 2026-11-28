//! `memex backup --remote <server-url>/vaults/<name> --dest <folder>
//! [--keep N] [--if-changed] --state-file <path>` (Spec #197 R57; ruling
//! D11).
//!
//! Skeleton (WI #208 red): the types the tests drive. The behaviour is the
//! implementer's.

use std::path::PathBuf;
use std::time::Duration;

use memex_core::backup::BackupOutcome;

/// What one `backup --remote` run is given.
#[derive(Debug, Clone)]
pub struct RemoteBackupOptions {
    /// The `--remote` value, `<server-url>/vaults/<name>`, unchecked.
    pub remote: String,
    /// `--dest`.
    pub dest: PathBuf,
    /// `--keep`.
    pub keep: u16,
    /// `--if-changed`.
    pub if_changed: bool,
    /// `--state-file`.
    pub state_file: PathBuf,
    /// The access token (from `MEMEX_ACCESS_TOKEN`).
    pub token: String,
}

/// The three R57 timeouts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Timeouts {
    /// To connect to the server.
    pub connect: Duration,
    /// For the response headers, while the server queues the build.
    pub headers: Duration,
    /// With no body bytes.
    pub idle: Duration,
}

impl Default for Timeouts {
    /// Skeleton: the R57 values are the implementer's.
    fn default() -> Self {
        Self {
            connect: Duration::ZERO,
            headers: Duration::ZERO,
            idle: Duration::ZERO,
        }
    }
}

/// One backup of the hosted vault `opts.remote` into `opts.dest`, with the
/// timeouts `timeouts`. Returns the outcome `run` prints.
pub async fn run_with(
    opts: RemoteBackupOptions,
    timeouts: Timeouts,
) -> anyhow::Result<BackupOutcome> {
    let _ = (opts, timeouts);
    Err(anyhow::anyhow!(
        "memex backup --remote: not implemented yet"
    ))
}
