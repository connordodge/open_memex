//! `memex backup --vault <path> --dest <dir> [--keep <n>] [--if-changed]`
//! (Spec #315 req 17, 17a; architecture D13), and `memex backup --remote
//! <server-url>/vaults/<name> --dest <dir> [--keep <n>] [--if-changed]
//! --state-file <path>` (Spec #197 R57; ruling D11), run by
//! [`backup_remote`].

use std::path::PathBuf;

use clap::Args;
use memex_core::backup::{self, BackupRequest, BackupSource, KEEP_DEFAULT};

use super::backup_remote::{self, RemoteBackupOptions, Timeouts};
use super::InvalidArgument;

/// `memex backup --vault V --dest D [--keep N] [--if-changed]`, or
/// `--remote R --state-file S` in place of `--vault V`.
#[derive(Args, Debug)]
pub struct BackupArgs {
    /// Vault directory.
    #[arg(long, required_unless_present = "remote")]
    pub vault: Option<PathBuf>,
    /// Back up a hosted vault from its server instead, <server-url>/vaults/<name> (signs in with MEMEX_ACCESS_TOKEN).
    // The URL is checked in `run`, never by clap: a bad one is exit 1
    // `invalid_argument`, and exit 2 means "memex too old" to the app.
    #[arg(long, requires = "state_file")]
    pub remote: Option<String>,
    /// The file a --remote backup records its history in (needs --remote).
    #[arg(long, requires = "remote")]
    pub state_file: Option<PathBuf>,
    /// Destination folder (must already exist).
    #[arg(long)]
    pub dest: PathBuf,
    /// How many backups of this vault the destination keeps (1-365).
    #[arg(long, default_value_t = KEEP_DEFAULT, value_parser = clap::value_parser!(u16).range(1..=365))]
    pub keep: u16,
    /// Skip writing a backup when the vault is unchanged since the last backup to this destination.
    #[arg(long)]
    pub if_changed: bool,
}

/// One backup; prints the req 17 line after every effect is done.
///
/// `--remote` reads the access token from `MEMEX_ACCESS_TOKEN` before
/// anything else, then runs [`backup_remote::run_with`] with the R57
/// timeouts.
pub async fn run(args: BackupArgs) -> anyhow::Result<()> {
    let outcome = match (args.vault, args.remote, args.state_file) {
        (Some(vault), None, None) => backup::backup(&BackupRequest {
            vault: &vault,
            destination: &args.dest,
            keep: args.keep,
            if_changed: args.if_changed,
            source: BackupSource::Local,
        })?,
        (None, Some(remote), Some(state_file)) => {
            let token = super::serve::access_token_from_env()?;
            backup_remote::run_with(
                RemoteBackupOptions {
                    remote,
                    dest: args.dest,
                    keep: args.keep,
                    if_changed: args.if_changed,
                    state_file,
                    token,
                },
                Timeouts::default(),
            )
            .await?
        }
        // clap requires --vault without --remote, and --remote and
        // --state-file together; what is left is --vault with --remote.
        _ => {
            return Err(InvalidArgument(
                "memex backup: pass --vault, or --remote with --state-file, not both".into(),
            )
            .into())
        }
    };
    super::write_json_line(&mut std::io::stdout().lock(), &outcome.to_json())
}
