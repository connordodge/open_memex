//! `memex backup --remote <server-url>/vaults/<name> --dest <folder>
//! [--keep N] [--if-changed] --state-file <path>` (Spec #197 R57; ruling
//! D11): one backup of a hosted vault, downloaded through
//! `GET /vaults/<name>/api/v1/backup/download` (R55) into `--dest`.
//!
//! A run, in order:
//! 1. checks the URL ([`remote_url::check_vault`]): `invalid_argument`;
//! 2. takes `<state-file>.lock`, held until the run ends: a held lock is
//!    `backup_in_progress`, not recorded;
//! 3. checks `--dest` is an existing folder, as a local backup does;
//! 4. with `--if-changed`, sends the fingerprint the state file records for
//!    `--dest` as `if_changed_from`;
//! 5. sends the access token only as `Authorization: Bearer`;
//! 6. on a 200, checks the served file name against the headers and hands
//!    the body to core `receive::receive_with`, which writes the
//!    `.partial`, checks the zip, renames it, keeps `--keep` backups and
//!    records the result (its own failures too); on a 204, records
//!    `unchanged`.
//!
//! The R57 timeouts are [`Timeouts`]: connecting (`server_unreachable`, not
//! recorded), the response headers while the server queues the build, and
//! each gap between body bytes (both `backup_failed`, recorded). Every
//! other failure from step 3 on is recorded under its code in
//! `--state-file`.
//!
//! The server-sent file name is used only when it is a backup file name of
//! the served vault id taken at the served creation time. No message,
//! recorded error or log line names the token.

use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::time::Duration;

use axum::body::Bytes;
use reqwest::header::{HeaderMap, HeaderValue, AUTHORIZATION, CONTENT_DISPOSITION};
use reqwest::{Response, StatusCode};
use serde_json::Value;
use tokio::sync::mpsc;

use memex_core::backup::lock::{self, BackupLock};
use memex_core::backup::receive::{self, ReceiveRequest};
use memex_core::backup::{names, state, BackupOutcome, BackupSeams};
use memex_core::MemexError;

use super::{CodedError, InvalidArgument};
use crate::remote_url::{self, RemoteVault};
use crate::server::backup_download::{
    CREATED_AT_HEADER, FINGERPRINT_HEADER, IF_CHANGED_FROM_QUERY, VAULT_ID_HEADER,
};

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
    /// R57: 10 s to connect, 30 min for the headers, 60 s with no body
    /// bytes.
    fn default() -> Self {
        Self {
            connect: Duration::from_secs(10),
            headers: Duration::from_secs(30 * 60),
            idle: Duration::from_secs(60),
        }
    }
}

/// How many body chunks wait between the download and the file writer.
const CHUNKS_IN_FLIGHT: usize = 16;

/// The most of an error body read for its C1 code.
const ERROR_BODY_MAX: usize = 64 * 1024;

/// One backup of the hosted vault `opts.remote` into `opts.dest`, with the
/// timeouts `timeouts`. Returns the outcome `run` prints.
pub async fn run_with(
    opts: RemoteBackupOptions,
    timeouts: Timeouts,
) -> anyhow::Result<BackupOutcome> {
    let remote = remote_url::check_vault(&opts.remote).map_err(InvalidArgument)?;
    let mut authorization = HeaderValue::try_from(format!("Bearer {}", opts.token))
        .map_err(|_| InvalidArgument("MEMEX_ACCESS_TOKEN is not a valid header value".into()))?;
    authorization.set_sensitive(true);
    let lock = lock::try_lock_at(&lock_path(&opts.state_file))?;
    let run = Run {
        opts,
        remote,
        timeouts,
    };
    let dest = run.destination()?;

    // The fingerprint recorded for --dest, sent and then printed on a 204.
    let since = if run.opts.if_changed {
        state::destination_state_at(&run.opts.state_file, &run.opts.dest)
            .filter(|prior| prior.last_fingerprint.is_some())
    } else {
        None
    };
    let resp = run.request(authorization, since.as_ref()).await?;
    match resp.status() {
        StatusCode::OK => run.receive(resp, lock).await,
        StatusCode::NO_CONTENT => run.unchanged(&resp, since, &dest),
        status => {
            let c1 = error_body(resp, timeouts.idle).await;
            Err(run.record(run.http_failure(status, c1)))
        }
    }
}

/// `<state-file>.lock`.
fn lock_path(state_file: &Path) -> PathBuf {
    let mut path = state_file.as_os_str().to_owned();
    path.push(".lock");
    PathBuf::from(path)
}

/// One run, once the URL is checked and the lock is held.
struct Run {
    opts: RemoteBackupOptions,
    remote: RemoteVault,
    timeouts: Timeouts,
}

/// The headers a 200 must carry, checked.
struct Served {
    file_name: String,
    vault_id: String,
    created_at: i64,
    fp: String,
}

impl Run {
    /// `--dest` is an existing folder (else `backup_destination_unavailable`,
    /// recorded). Returns its state-file key as a path.
    fn destination(&self) -> anyhow::Result<PathBuf> {
        let dest = &self.opts.dest;
        let unavailable = |why: &dyn std::fmt::Display| {
            MemexError::BackupDestinationUnavailable(format!("{}: {why}", dest.display()))
        };
        let checked = match fs::metadata(dest) {
            Ok(meta) if meta.is_dir() => state::destination_key(dest)
                .map(PathBuf::from)
                .map_err(|e| unavailable(&e)),
            Ok(_) => Err(unavailable(&"not a folder")),
            Err(e) => Err(unavailable(&e)),
        };
        checked.map_err(|e| self.record_memex(e))
    }

    /// Sends the download request and waits for its headers.
    async fn request(
        &self,
        authorization: HeaderValue,
        since: Option<&state::DestinationState>,
    ) -> anyhow::Result<Response> {
        let mut url = self.remote.endpoint("api/v1/backup/download");
        if let Some(fp) = since.and_then(|p| p.last_fingerprint.as_deref()) {
            url.query_pairs_mut().append_pair(IF_CHANGED_FROM_QUERY, fp);
        }
        let http = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(self.timeouts.connect)
            .build()?;
        let send = http.get(url).header(AUTHORIZATION, authorization).send();
        match tokio::time::timeout(self.timeouts.headers, send).await {
            Ok(Ok(resp)) => Ok(resp),
            Ok(Err(e)) if e.is_connect() => Err(CodedError::new(
                "server_unreachable",
                format!("can't reach the vault server at {}", self.remote.origin),
            )
            .into()),
            Ok(Err(_)) => Err(self.record(self.backup_failed(format!(
                "the connection to the vault server at {} ended before it answered",
                self.remote.origin
            )))),
            Err(_) => Err(self.record(self.backup_failed(format!(
                "the vault server at {} was busy: it did not start sending the backup within {}",
                self.remote.origin,
                human(self.timeouts.headers)
            )))),
        }
    }

    /// A 200: checks the headers, then streams the body into core
    /// `receive_with` on a blocking thread, which records the result.
    async fn receive(&self, mut resp: Response, lock: BackupLock) -> anyhow::Result<BackupOutcome> {
        let served = self
            .served(resp.headers())
            .map_err(|message| self.record(self.backup_failed(message)))?;
        let (tx, rx) = mpsc::channel(CHUNKS_IN_FLIGHT);
        let (dest, keep, state_file) = (
            self.opts.dest.clone(),
            self.opts.keep,
            self.opts.state_file.clone(),
        );
        let writer = tokio::task::spawn_blocking(move || {
            let request = ReceiveRequest {
                dest: &dest,
                keep,
                state_file: &state_file,
                file_name: &served.file_name,
                vault_id: &served.vault_id,
                created_at: served.created_at,
                fp: &served.fp,
            };
            let mut body = ChannelReader {
                rx,
                chunk: None,
                at: 0,
            };
            // The lock is held until the receive is done.
            let outcome = receive::receive_with(&request, &lock, &mut body, &BackupSeams::system());
            drop(lock);
            outcome
        });
        pump(&mut resp, tx, self.timeouts.idle).await;
        drop(resp);
        Ok(writer.await??)
    }

    /// The 200's file name, vault id, creation time and fingerprint. The
    /// name must be a backup file name of that vault id at that time.
    fn served(&self, headers: &HeaderMap) -> Result<Served, String> {
        let text = |name: &str| {
            headers
                .get(name)
                .and_then(|v| v.to_str().ok())
                .map(str::trim)
                .filter(|v| !v.is_empty())
                .ok_or_else(|| format!("the vault server sent no {name} header"))
        };
        let file_name = disposition_file_name(text(CONTENT_DISPOSITION.as_str())?)
            .ok_or("the vault server's Content-Disposition names no file")?
            .to_string();
        let vault_id = text(VAULT_ID_HEADER)?.to_string();
        let created_at = text(CREATED_AT_HEADER)?
            .parse::<i64>()
            .map_err(|_| format!("the vault server's {CREATED_AT_HEADER} is not a number"))?;
        let fp = text(FINGERPRINT_HEADER)?.to_string();
        let matches = names::parse_file_name(&file_name)
            .filter(|p| p.vault_id == vault_id)
            .filter(|_| chrono::DateTime::from_timestamp_millis(created_at).is_some())
            .is_some_and(|p| names::file_name(&p.label, created_at, &vault_id) == file_name);
        if !matches {
            return Err(format!(
                "the vault server named the backup {file_name:?}, not a backup file name of \
                 vault {vault_id} taken at {created_at}"
            ));
        }
        Ok(Served {
            file_name,
            vault_id,
            created_at,
            fp,
        })
    }

    /// A 204: the vault is unchanged since the backup `since` records.
    fn unchanged(
        &self,
        resp: &Response,
        since: Option<state::DestinationState>,
        dest: &Path,
    ) -> anyhow::Result<BackupOutcome> {
        let unexpected = |why: &str| {
            self.record(self.backup_failed(format!(
                "the vault server answered unchanged (204), but {why}"
            )))
        };
        let Some(prior) = since else {
            return Err(unexpected("this run named no earlier backup"));
        };
        let vault_id = resp
            .headers()
            .get(VAULT_ID_HEADER)
            .and_then(|v| v.to_str().ok())
            .map(str::to_string)
            .or_else(|| {
                prior
                    .last_file
                    .as_deref()
                    .and_then(names::parse_file_name)
                    .map(|p| p.vault_id)
            })
            .ok_or_else(|| unexpected("the last backup's vault id is unknown"))?;
        let fingerprint = prior.last_fingerprint.unwrap_or_default();
        state::record_unchanged_at(&self.opts.state_file, &self.opts.dest, now_ms())?;
        Ok(BackupOutcome::Unchanged {
            vault_id,
            fingerprint,
            last_file: prior.last_file.map(|name| dest.join(name)),
        })
    }

    /// The C1 error for a non-2xx answer (or a 2xx other than 200 and 204)
    /// with the C1 `(code, message)` of its body, if it had one.
    fn http_failure(&self, status: StatusCode, c1: Option<(String, String)>) -> CodedError {
        let origin = &self.remote.origin;
        let vault = &self.remote.vault;
        if status == StatusCode::UNAUTHORIZED {
            return CodedError::new(
                "unauthorized",
                format!(
                    "the vault server at {origin} rejected the access token in MEMEX_ACCESS_TOKEN"
                ),
            );
        }
        match c1 {
            Some((code, _)) if status == StatusCode::NOT_FOUND && code == "not_found" => {
                CodedError::new(
                    "server_too_old",
                    format!(
                        "memex on the vault server at {origin} is too old to send backups; update it"
                    ),
                )
            }
            Some((code, _)) if code == "vault_not_found" => CodedError::new(
                "vault_not_found",
                format!("the vault server at {origin} has no vault named {vault}"),
            ),
            Some((code, message)) if !message.is_empty() => CodedError::new(code, message),
            Some((code, _)) => CodedError::new(
                code,
                format!(
                    "the vault server at {origin} answered HTTP {}",
                    status.as_u16()
                ),
            ),
            None => self.backup_failed(format!(
                "the vault server at {origin} answered HTTP {}",
                status.as_u16()
            )),
        }
    }

    fn backup_failed(&self, message: String) -> CodedError {
        CodedError::new("backup_failed", message)
    }

    /// Records `err` as a failed attempt in the state file; returns it.
    fn record(&self, err: CodedError) -> anyhow::Error {
        self.record_failure(&err.code, &err.message);
        err.into()
    }

    /// [`Run::record`] for a core error.
    fn record_memex(&self, err: MemexError) -> anyhow::Error {
        self.record_failure(err.code(), &err.to_string());
        err.into()
    }

    fn record_failure(&self, code: &str, message: &str) {
        if let Err(not_recorded) = state::record_failure_at(
            &self.opts.state_file,
            &self.opts.dest,
            now_ms(),
            code,
            message,
        ) {
            tracing::warn!(error = %not_recorded, "backup --remote: could not record the failure");
        }
    }
}

/// The time recorded for an attempt: the system clock, read now.
fn now_ms() -> i64 {
    BackupSeams::system().clock.now_ms()
}

/// The `filename` of a `Content-Disposition` value, unquoted.
fn disposition_file_name(value: &str) -> Option<&str> {
    let raw = value.split(';').skip(1).find_map(|param| {
        let (key, v) = param.split_once('=')?;
        key.trim()
            .eq_ignore_ascii_case("filename")
            .then(|| v.trim())
    })?;
    Some(
        raw.strip_prefix('"')
            .and_then(|v| v.strip_suffix('"'))
            .unwrap_or(raw),
    )
}

/// The C1 `(code, message)` of an error answer's body, read with the idle
/// timeout between chunks; `None` when it is not a C1 body.
async fn error_body(mut resp: Response, idle: Duration) -> Option<(String, String)> {
    let mut body = Vec::new();
    while body.len() < ERROR_BODY_MAX {
        match tokio::time::timeout(idle, resp.chunk()).await {
            Ok(Ok(Some(chunk))) => body.extend_from_slice(&chunk),
            Ok(Ok(None)) => break,
            _ => return None,
        }
    }
    let v: Value = serde_json::from_slice(&body).ok()?;
    let code = v["error"]["code"].as_str().filter(|c| !c.is_empty())?;
    let message = v["error"]["message"].as_str().unwrap_or_default();
    Some((code.to_string(), message.to_string()))
}

/// Sends each body chunk of `resp` to the file writer, until the body ends
/// (the channel closes: end of file), it fails or no byte arrives for
/// `idle` (an error, then the channel closes), or the writer stops reading.
async fn pump(resp: &mut Response, tx: mpsc::Sender<io::Result<Bytes>>, idle: Duration) {
    loop {
        let next = match tokio::time::timeout(idle, resp.chunk()).await {
            Ok(Ok(Some(chunk))) => Ok(chunk),
            Ok(Ok(None)) => return,
            Ok(Err(_)) => Err(io::Error::other(
                "the download dropped before the end of the backup",
            )),
            Err(_) => Err(io::Error::new(
                io::ErrorKind::TimedOut,
                format!(
                    "the download stopped: the vault server sent nothing for {}",
                    human(idle)
                ),
            )),
        };
        let failed = next.is_err();
        if tx.send(next).await.is_err() || failed {
            return;
        }
    }
}

/// The body as a blocking `Read`, fed chunk by chunk over a channel. The
/// channel closing is the end of the body; an error in it is the read's.
struct ChannelReader {
    rx: mpsc::Receiver<io::Result<Bytes>>,
    chunk: Option<Bytes>,
    at: usize,
}

impl Read for ChannelReader {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        loop {
            if let Some(chunk) = &self.chunk {
                let rest = &chunk.as_ref()[self.at..];
                if !rest.is_empty() {
                    let n = rest.len().min(buf.len());
                    buf[..n].copy_from_slice(&rest[..n]);
                    self.at += n;
                    return Ok(n);
                }
                self.chunk = None;
            }
            match self.rx.blocking_recv() {
                None => return Ok(0),
                Some(Ok(chunk)) => {
                    self.chunk = Some(chunk);
                    self.at = 0;
                }
                Some(Err(e)) => return Err(e),
            }
        }
    }
}

/// `d` for a message: whole minutes, whole seconds, or milliseconds.
fn human(d: Duration) -> String {
    let secs = d.as_secs();
    if d.subsec_nanos() == 0 && secs >= 60 && secs.is_multiple_of(60) {
        format!("{} min", secs / 60)
    } else if d.subsec_nanos() == 0 && secs > 0 {
        format!("{secs} s")
    } else {
        format!("{} ms", d.as_millis())
    }
}
