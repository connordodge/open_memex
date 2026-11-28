//! WI #204 (R3): `receive::receive_with`, the write side of
//! `memex backup --remote` (Spec #197 R22, R57, TD3; architecture D7).
//!
//! The body is written to the `.partial`, checked as a readable backup zip
//! whose `backup.json` vault id is the request's (restore.rs's `validate`),
//! renamed to the request's file name, then retention (keep, per vault id)
//! and the folder sync run and `created` is recorded in the state file. Any
//! failure deletes the partial, is recorded (`backup_failed` for a bad
//! stream or zip) and is returned.
//!
//! Every stream is a real backup zip made by `backup::backup_with` (main's
//! code) from a fixture vault, cut short or broken where a case needs it.
//! The state file lives under an app support folder, outside any vault.
//! The caller's lock is `lock::try_lock` on the state file's folder: the
//! request only needs a held `BackupLock`. Temp paths are compared canonical
//! (`/private/var/...` on macOS).

use std::collections::BTreeSet;
use std::fs::{self, File};
use std::io::{self, Cursor, Read, Write};
use std::path::{Path, PathBuf};

use memex_core::backup::lock::{self, BackupLock};
use memex_core::backup::receive::{self, ReceiveRequest};
use memex_core::backup::state::{self, DestinationState};
use memex_core::backup::{
    self, ArchiveSink, BackupOutcome, BackupRequest, BackupSeams, BackupSource,
};
use memex_core::fs_guard::FsInfo;
use memex_core::notes::{self, CreateNote};
use memex_core::schema::APP_SCHEMA_VERSION;
use memex_core::{Clock, Vault};
use serde_json::{json, Value};
use tempfile::TempDir;
use zip::write::SimpleFileOptions;
use zip::{CompressionMethod, ZipArchive, ZipWriter};

/// The fixture vault ids (as in `file_names.json`).
const THIS: &str = "01JCB7Q4M8V2X5N9R3T6W0YZAE";
const OTHER: &str = "01JCB7Q4M8V2X5N9R3T6W0YZAF";
const LABEL: &str = "my-notes";
/// 2026-11-10T10:00:00.250Z: the server built the backup then.
const T1: i64 = 1_794_304_800_250;
/// 2026-11-10T11:30:00.000Z: the receiving computer's clock.
const T2: i64 = 1_794_310_200_000;
/// 2026-11-11T08:00:00.999Z.
const T3: i64 = 1_794_384_000_999;
const DAY_MS: i64 = 86_400_000;
/// 2100-01-01T00:00:00Z: far after any real file time.
const FAR: i64 = 4_102_444_800_000;

// ---- seams ------------------------------------------------------------------------------------

struct FixedClock(i64);

impl Clock for FixedClock {
    fn now_ms(&self) -> i64 {
        self.0
    }
}

fn local_probe(_: &Path) -> io::Result<FsInfo> {
    Ok(FsInfo::MacOs {
        fstypename: "apfs".into(),
        local: true,
    })
}

fn plain_sink(file: File) -> io::Result<Box<dyn ArchiveSink>> {
    Ok(Box::new(file))
}

/// A body that gives `bytes` in small reads, then fails with a dropped
/// connection when `drop_after` is set, and looks at the destination on
/// every read.
struct Body {
    bytes: Vec<u8>,
    at: usize,
    drop_after: Option<usize>,
    dest: PathBuf,
    final_name: String,
    reads: usize,
    saw_partial: bool,
    saw_final: bool,
}

impl Body {
    fn new(bytes: Vec<u8>, dest: &Path, final_name: &str) -> Self {
        Body {
            bytes,
            at: 0,
            drop_after: None,
            dest: dest.to_path_buf(),
            final_name: final_name.to_string(),
            reads: 0,
            saw_partial: false,
            saw_final: false,
        }
    }
}

impl Read for Body {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.reads += 1;
        if self.dest.join(partial_of(&self.final_name)).exists() {
            self.saw_partial = true;
        }
        if self.dest.join(&self.final_name).exists() {
            self.saw_final = true;
        }
        let end = self.drop_after.unwrap_or(self.bytes.len());
        if self.at >= end {
            if self.drop_after.is_some() {
                return Err(io::Error::new(
                    io::ErrorKind::ConnectionReset,
                    "test body: connection reset by peer",
                ));
            }
            return Ok(0);
        }
        let n = buf.len().min(4_096).min(end - self.at);
        buf[..n].copy_from_slice(&self.bytes[self.at..self.at + n]);
        self.at += n;
        Ok(n)
    }
}

// ---- names ------------------------------------------------------------------------------------

fn final_of(label: &str, at_ms: i64, vault_id: &str) -> String {
    let stamp = chrono::DateTime::from_timestamp_millis(at_ms)
        .unwrap()
        .format("%Y%m%dT%H%M%SZ");
    format!("{label}-{stamp}-{vault_id}.memex.zip")
}

fn partial_of(final_name: &str) -> String {
    format!(".{final_name}.partial")
}

// ---- fixture ----------------------------------------------------------------------------------

/// A backup zip as the server sends it, and its response headers.
struct Sent {
    bytes: Vec<u8>,
    file_name: String,
    vault_id: String,
    created_at: i64,
    fp: String,
}

/// A canonical temp root (its name has a space) with the destination
/// `Google Drive/Open Memex Backups`, an app support folder holding the
/// state file, and a source vault per vault id that the "server" backs up.
struct Fx {
    _tmp: TempDir,
    root: PathBuf,
    dest: PathBuf,
    state_file: PathBuf,
}

impl Fx {
    fn new() -> Self {
        let tmp = tempfile::Builder::new()
            .prefix("memex receive ")
            .tempdir()
            .unwrap();
        let root = fs::canonicalize(tmp.path()).unwrap();
        let dest = root.join("Google Drive/Open Memex Backups");
        fs::create_dir_all(&dest).unwrap();
        let state_file = root.join("Application Support/backups/srv_1/My Vault.backup-state.json");
        fs::create_dir_all(state_file.parent().unwrap()).unwrap();
        Fx {
            _tmp: tmp,
            root,
            dest,
            state_file,
        }
    }

    /// A backup of a fresh vault `my notes` with vault id `vault_id`, built
    /// at `at_ms` by `backup::backup_with` (source `hosted`).
    fn sent(&self, vault_id: &str, at_ms: i64) -> Sent {
        let server = self.root.join(format!("server {vault_id} {at_ms}"));
        let vault = server.join("my notes");
        let out = server.join("out");
        fs::create_dir_all(&out).unwrap();
        {
            let mut v = Vault::create(&vault).unwrap();
            notes::create_note(
                &mut v,
                CreateNote {
                    title: Some("On the server".into()),
                    content_md: "# On the server\n\nA hosted note.".into(),
                    ..Default::default()
                },
            )
            .unwrap();
        }
        fs::create_dir_all(vault.join("objects/ab")).unwrap();
        fs::write(vault.join("objects/ab/cdef0123"), b"hashed object content").unwrap();
        let manifest_path = vault.join("manifest.json");
        let mut manifest: Value =
            serde_json::from_slice(&fs::read(&manifest_path).unwrap()).unwrap();
        manifest["vault_id"] = json!(vault_id);
        fs::write(
            &manifest_path,
            serde_json::to_vec_pretty(&manifest).unwrap(),
        )
        .unwrap();

        let clock = FixedClock(at_ms);
        let seams = BackupSeams {
            clock: &clock,
            probe: &local_probe,
            wrap_archive: &plain_sink,
        };
        let request = BackupRequest {
            vault: &vault,
            destination: &out,
            keep: 30,
            if_changed: false,
            source: BackupSource::Hosted,
        };
        match backup::backup_with(&request, &seams).unwrap() {
            BackupOutcome::Created {
                file, fingerprint, ..
            } => Sent {
                bytes: fs::read(&file).unwrap(),
                file_name: file.file_name().unwrap().to_string_lossy().into_owned(),
                vault_id: vault_id.to_string(),
                created_at: at_ms,
                fp: fingerprint,
            },
            other => panic!("expected created, got {other:?}"),
        }
    }

    fn request<'a>(&'a self, sent: &'a Sent, keep: u16) -> ReceiveRequest<'a> {
        ReceiveRequest {
            dest: &self.dest,
            keep,
            state_file: &self.state_file,
            file_name: &sent.file_name,
            vault_id: &sent.vault_id,
            created_at: sent.created_at,
            fp: &sent.fp,
        }
    }

    /// The caller's lock (any held `BackupLock`).
    fn lock(&self) -> BackupLock {
        lock::try_lock(self.state_file.parent().unwrap()).unwrap()
    }

    /// One receive of `body` for `r` at `now`.
    fn receive(
        &self,
        r: &ReceiveRequest,
        body: &mut dyn Read,
        now: i64,
    ) -> memex_core::Result<BackupOutcome> {
        let held = self.lock();
        let clock = FixedClock(now);
        let seams = BackupSeams {
            clock: &clock,
            probe: &local_probe,
            wrap_archive: &plain_sink,
        };
        receive::receive_with(r, &held, body, &seams)
    }

    fn state(&self) -> Option<DestinationState> {
        state::destination_state_at(&self.state_file, &self.dest)
    }

    /// Seeds `name` in the destination with content naming it.
    fn seed(&self, name: &str) -> PathBuf {
        let p = self.dest.join(name);
        fs::write(&p, format!("seeded {name}")).unwrap();
        p
    }
}

fn names(dir: &Path) -> BTreeSet<String> {
    fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect()
}

/// The `.memex.zip` files of `vault_id` in `dir`, by name.
fn backups_of(dir: &Path, vault_id: &str) -> BTreeSet<String> {
    names(dir)
        .into_iter()
        .filter(|n| n.ends_with(&format!("-{vault_id}.memex.zip")) && !n.starts_with('.'))
        .collect()
}

fn partials(dir: &Path) -> BTreeSet<String> {
    names(dir)
        .into_iter()
        .filter(|n| n.ends_with(".partial"))
        .collect()
}

// ---- AC 7: a valid stream ---------------------------------------------------------------------

#[test]
fn receive_with_a_valid_stream_writes_the_final_file_applies_keep_and_records_created() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let oldest = fx.seed(&final_of(LABEL, T1 - 3 * DAY_MS, THIS));
    let older = fx.seed(&final_of(LABEL, T1 - 2 * DAY_MS, THIS));
    let old = fx.seed(&final_of("notes", T1 - DAY_MS, THIS));
    let theirs = fx.seed(&final_of(LABEL, T1 - 10 * DAY_MS, OTHER));
    let unrelated = fx.seed("notes.txt");

    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);
    let outcome = fx.receive(&fx.request(&sent, 3), &mut body, T2).unwrap();

    let final_path = fx.dest.join(&sent.file_name);
    assert_eq!(
        outcome,
        BackupOutcome::Created {
            vault_id: THIS.to_string(),
            file: final_path.clone(),
            bytes: sent.bytes.len() as u64,
            fingerprint: sent.fp.clone(),
            removed: vec![oldest.clone()],
        }
    );
    assert_eq!(
        fs::read(&final_path).unwrap(),
        sent.bytes,
        "the stream, byte for byte"
    );
    // keep 3 of this vault id: the new file and the two newest others.
    assert_eq!(
        backups_of(&fx.dest, THIS),
        BTreeSet::from([
            sent.file_name.clone(),
            final_of(LABEL, T1 - 2 * DAY_MS, THIS),
            final_of("notes", T1 - DAY_MS, THIS),
        ])
    );
    assert!(
        !oldest.exists(),
        "the oldest of this vault id beyond keep is deleted"
    );
    for p in [&older, &old, &theirs, &unrelated] {
        assert!(p.exists(), "{} is kept", p.display());
    }
    assert!(partials(&fx.dest).is_empty(), "no .partial is left");

    // `created`, at the receiving clock; the file's own time is the server's.
    assert_eq!(
        fx.state(),
        Some(DestinationState {
            last_attempt_at: T2,
            last_success_at: Some(T2),
            last_result: "created".to_string(),
            last_error: None,
            last_file: Some(sent.file_name.clone()),
            last_file_created_at: Some(T1),
            last_bytes: Some(sent.bytes.len() as u64),
            last_fingerprint: Some(sent.fp.clone()),
        })
    );
    let raw: Value = serde_json::from_slice(&fs::read(&fx.state_file).unwrap()).unwrap();
    assert_eq!(raw["format"], json!(1));
    assert_eq!(
        raw["destinations"].as_object().unwrap().len(),
        1,
        "one entry, keyed by the destination"
    );
}

#[test]
fn receive_with_keep_1_leaves_only_the_received_backup_of_that_vault_id() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let a = fx.seed(&final_of(LABEL, T1 - DAY_MS, THIS));
    let b = fx.seed(&final_of(LABEL, T1 - 2 * DAY_MS, THIS));
    let theirs = fx.seed(&final_of(LABEL, T1 - DAY_MS, OTHER));

    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);
    let outcome = fx.receive(&fx.request(&sent, 1), &mut body, T2).unwrap();

    match outcome {
        BackupOutcome::Created { removed, .. } => {
            assert_eq!(
                removed.into_iter().collect::<BTreeSet<_>>(),
                BTreeSet::from([a, b])
            );
        }
        other => panic!("expected created, got {other:?}"),
    }
    assert_eq!(
        backups_of(&fx.dest, THIS),
        BTreeSet::from([sent.file_name.clone()])
    );
    assert!(
        theirs.exists(),
        "another vault id's backup is never counted or touched"
    );
}

/// R57: `.partial` then rename, after the check (R22).
#[test]
fn receive_streams_into_the_partial_and_the_final_name_appears_only_after_the_whole_stream() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);

    fx.receive(&fx.request(&sent, 30), &mut body, T2).unwrap();

    assert!(body.reads > 1, "the stream is read in pieces");
    assert!(
        body.saw_partial,
        "the stream is written into .<name>.partial"
    );
    assert!(
        !body.saw_final,
        "the final name never appears while reading"
    );
    assert!(fx.dest.join(&sent.file_name).is_file());
    assert!(partials(&fx.dest).is_empty());
}

// ---- AC 8: a bad stream -----------------------------------------------------------------------

/// One failing receive into a destination holding an older backup of THIS
/// (keep 1, so a retention that ran would delete it): nothing in the
/// destination changes, the failure is recorded as `backup_failed` and the
/// same error is returned.
fn assert_bad_stream_fails(fx: &Fx, sent: &Sent, body: &mut dyn Read) {
    let older = fx.seed(&final_of(LABEL, T1 - DAY_MS, THIS));
    let before = names(&fx.dest);

    let r = fx.request(sent, 1);
    let result = fx.receive(&r, body, T2);

    let err = match result {
        Err(e) => e,
        Ok(other) => panic!("expected backup_failed, got {other:?}"),
    };
    assert_eq!(err.code(), "backup_failed", "{err:?}");
    assert_eq!(
        names(&fx.dest),
        before,
        "no final file, no .partial, nothing removed"
    );
    assert!(!fx.dest.join(&sent.file_name).exists(), "no final file");
    assert!(partials(&fx.dest).is_empty(), "no .partial");
    assert_eq!(
        fs::read(&older).unwrap(),
        format!("seeded {}", final_of(LABEL, T1 - DAY_MS, THIS)).into_bytes()
    );
    assert_eq!(
        fx.state(),
        Some(DestinationState {
            last_attempt_at: T2,
            last_success_at: None,
            last_result: "backup_failed".to_string(),
            last_error: Some(err.to_string()),
            last_file: None,
            last_file_created_at: None,
            last_bytes: None,
            last_fingerprint: None,
        }),
        "the failure is recorded with the returned error's code and message"
    );
}

#[test]
fn receive_with_a_truncated_stream_leaves_no_file_records_backup_failed_and_returns_it() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let half = sent.bytes[..sent.bytes.len() / 2].to_vec();
    let mut body = Body::new(half, &fx.dest, &sent.file_name);
    assert_bad_stream_fails(&fx, &sent, &mut body);
}

#[test]
fn receive_with_a_stream_cut_one_byte_short_leaves_no_file_records_backup_failed_and_returns_it() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let short = sent.bytes[..sent.bytes.len() - 1].to_vec();
    let mut body = Body::new(short, &fx.dest, &sent.file_name);
    assert_bad_stream_fails(&fx, &sent, &mut body);
}

#[test]
fn receive_with_a_stream_that_drops_mid_way_leaves_no_file_records_backup_failed_and_returns_it() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);
    body.drop_after = Some(sent.bytes.len() / 2);
    assert_bad_stream_fails(&fx, &sent, &mut body);
}

#[test]
fn receive_with_a_non_zip_stream_leaves_no_file_records_backup_failed_and_returns_it() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let html = b"<html><body>502 Bad Gateway</body></html>\n".repeat(200);
    let mut body = Body::new(html, &fx.dest, &sent.file_name);
    assert_bad_stream_fails(&fx, &sent, &mut body);
}

#[test]
fn receive_with_an_empty_stream_leaves_no_file_records_backup_failed_and_returns_it() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let mut body = Body::new(Vec::new(), &fx.dest, &sent.file_name);
    assert_bad_stream_fails(&fx, &sent, &mut body);
}

#[test]
fn receive_with_a_zip_of_another_vault_id_leaves_no_file_records_backup_failed_and_returns_it() {
    let fx = Fx::new();
    // A whole, valid backup, but of OTHER; the headers say THIS.
    let theirs = fx.sent(OTHER, T1);
    let sent = Sent {
        bytes: theirs.bytes,
        file_name: final_of(LABEL, T1, THIS),
        vault_id: THIS.to_string(),
        created_at: T1,
        fp: theirs.fp,
    };
    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);
    assert_bad_stream_fails(&fx, &sent, &mut body);
}

#[test]
fn a_failed_receive_after_a_success_keeps_the_success_fields_and_the_received_file() {
    let fx = Fx::new();
    let first = fx.sent(THIS, T1);
    let mut body = Body::new(first.bytes.clone(), &fx.dest, &first.file_name);
    fx.receive(&fx.request(&first, 30), &mut body, T2).unwrap();

    let second = fx.sent(THIS, T2);
    let mut cut = Body::new(
        second.bytes[..second.bytes.len() / 3].to_vec(),
        &fx.dest,
        &second.file_name,
    );
    let err = fx
        .receive(&fx.request(&second, 1), &mut cut, T3)
        .expect_err("a truncated stream fails");
    assert_eq!(err.code(), "backup_failed");

    assert_eq!(
        fx.state(),
        Some(DestinationState {
            last_attempt_at: T3,
            last_success_at: Some(T2),
            last_result: "backup_failed".to_string(),
            last_error: Some(err.to_string()),
            last_file: Some(first.file_name.clone()),
            last_file_created_at: Some(T1),
            last_bytes: Some(first.bytes.len() as u64),
            last_fingerprint: Some(first.fp.clone()),
        })
    );
    assert_eq!(
        fs::read(fx.dest.join(&first.file_name)).unwrap(),
        first.bytes,
        "keep 1 never ran: the earlier received file stays"
    );
    assert_eq!(
        backups_of(&fx.dest, THIS),
        BTreeSet::from([first.file_name.clone()])
    );
    assert!(partials(&fx.dest).is_empty());
}

// ---- contracts around the ACs -----------------------------------------------------------------

/// The file name comes from the server's response. Only a backup file name of
/// the request's vault id is written, so a name can never leave the
/// destination or masquerade as another vault's backup.
#[test]
fn receive_with_a_file_name_that_is_not_a_backup_name_of_the_vault_writes_nothing_and_fails() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let good = sent.file_name.clone();
    let parent_before = names(fx.dest.parent().unwrap());
    for bad in [
        format!("../{good}"),
        format!("sub/{good}"),
        final_of(LABEL, T1, OTHER),
        "notes.zip".to_string(),
        partial_of(&good),
    ] {
        let r = ReceiveRequest {
            file_name: &bad,
            ..fx.request(&sent, 30)
        };
        let mut body = Body::new(sent.bytes.clone(), &fx.dest, &good);
        let err = match fx.receive(&r, &mut body, T2) {
            Err(e) => e,
            Ok(other) => panic!("{bad:?}: expected backup_failed, got {other:?}"),
        };
        assert_eq!(err.code(), "backup_failed", "{bad:?}: {err:?}");
        assert!(
            names(&fx.dest).is_empty(),
            "{bad:?}: nothing in the destination"
        );
        assert_eq!(
            names(fx.dest.parent().unwrap()),
            parent_before,
            "{bad:?}: nothing beside the destination"
        );
        assert_eq!(
            fx.state().map(|s| s.last_result),
            Some("backup_failed".to_string()),
            "{bad:?}: recorded"
        );
    }
}

/// R57 keeps today's backup codes: a destination that isn't there is
/// `backup_destination_unavailable`, recorded under its destination key.
#[test]
fn receive_into_a_missing_destination_fails_unavailable_records_it_and_creates_nothing() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let missing = fx.root.join("Unplugged Disk/Open Memex Backups");
    let r = ReceiveRequest {
        dest: &missing,
        ..fx.request(&sent, 30)
    };
    let mut body = Body::new(sent.bytes.clone(), &missing, &sent.file_name);

    let err = fx.receive(&r, &mut body, T2).expect_err("no destination");

    assert_eq!(err.code(), "backup_destination_unavailable", "{err:?}");
    assert!(
        !fx.root.join("Unplugged Disk").exists(),
        "no folder is created"
    );
    let s = state::destination_state_at(&fx.state_file, &missing)
        .expect("the failure is recorded under the destination key");
    assert_eq!(s.last_result, "backup_destination_unavailable");
    assert_eq!(s.last_attempt_at, T2);
    assert_eq!(s.last_error, Some(err.to_string()));
}

/// The new API's shapes, as R8 (#208) calls them.
#[test]
fn receive_api_has_its_d7_shape() {
    type Receive = fn(
        &ReceiveRequest,
        &BackupLock,
        &mut dyn Read,
        &BackupSeams,
    ) -> memex_core::Result<BackupOutcome>;
    let _: Receive = receive::receive_with;
    fn fields<'a>(
        r: ReceiveRequest<'a>,
    ) -> (&'a Path, u16, &'a Path, &'a str, &'a str, i64, &'a str) {
        (
            r.dest,
            r.keep,
            r.state_file,
            r.file_name,
            r.vault_id,
            r.created_at,
            r.fp,
        )
    }
    let _ = fields;
}

// ---- R11 (P1): a receive cleans only old leftovers of its own vault id ------------------------

/// Sets `path`'s modification time to `at_ms` (unix ms).
fn set_mtime(path: &Path, at_ms: i64) {
    let at = std::time::UNIX_EPOCH + std::time::Duration::from_millis(at_ms as u64);
    fs::OpenOptions::new()
        .write(true)
        .open(path)
        .unwrap()
        .set_modified(at)
        .unwrap();
}

#[test]
fn receive_with_deletes_this_vaults_leftover_partials_older_than_24_hours_by_the_clock_and_keeps_the_rest(
) {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let old = fx.seed(&partial_of(&final_of(LABEL, T1 - 3 * DAY_MS, THIS)));
    set_mtime(&old, T2 - DAY_MS - 1_000);
    let at_boundary = fx.seed(&partial_of(&final_of("notes", T1 - 4 * DAY_MS, THIS)));
    set_mtime(&at_boundary, T2 - DAY_MS);
    let young = fx.seed(&partial_of(&final_of(LABEL, T1 - 5 * DAY_MS, THIS)));
    set_mtime(&young, T2 - DAY_MS + 60_000);
    let ahead = fx.seed(&partial_of(&final_of(LABEL, T1 - 6 * DAY_MS, THIS)));
    set_mtime(&ahead, T2 + 3_600_000);
    let theirs = fx.seed(&partial_of(&final_of(LABEL, T1 - 3 * DAY_MS, OTHER)));
    set_mtime(&theirs, T2 - 30 * DAY_MS);

    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);
    fx.receive(&fx.request(&sent, 30), &mut body, T2).unwrap();

    assert!(!old.exists(), "older than 24 h by the clock: deleted");
    assert!(!at_boundary.exists(), "exactly 24 h old: deleted");
    assert_eq!(
        partials(&fx.dest),
        BTreeSet::from([
            partial_of(&final_of(LABEL, T1 - 5 * DAY_MS, THIS)),
            partial_of(&final_of(LABEL, T1 - 6 * DAY_MS, THIS)),
            partial_of(&final_of(LABEL, T1 - 3 * DAY_MS, OTHER)),
        ]),
        "23 h 59 m, after the clock, and another vault id's are kept"
    );
}

// ---- r1 #3: the run's own partial is never one of its own leftovers --------------------------

/// The receive's own `.partial` has the real file time as its mtime. With the
/// injected clock far ahead (a share whose clock lags the runner's, or a
/// runner clock that jumped forward) it is "older than 24 h", and deleting it
/// would fail the receive at the rename.
#[test]
fn receive_never_deletes_its_own_partial_even_when_the_clock_is_far_ahead_of_its_mtime() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    // A genuine old leftover proves the cleanup ran with this clock.
    let old = fx.seed(&partial_of(&final_of(LABEL, T1 - 3 * DAY_MS, THIS)));
    set_mtime(&old, T1);

    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);
    let outcome = fx.receive(&fx.request(&sent, 30), &mut body, FAR).unwrap();

    match outcome {
        BackupOutcome::Created { file, bytes, .. } => {
            assert_eq!(file, fx.dest.join(&sent.file_name));
            assert_eq!(fs::read(&file).unwrap(), sent.bytes);
            assert_eq!(bytes, sent.bytes.len() as u64);
        }
        other => panic!("expected created, got {other:?}"),
    }
    assert!(!old.exists(), "the old leftover was cleaned by this clock");
    assert!(partials(&fx.dest).is_empty(), "no .partial remains");
    assert_eq!(fx.state().unwrap().last_result, "created");
}

// ---- r1 #1: a same-named .partial is another writer's, never truncated ------------------------

/// The server names a backup at one-second resolution, so two computers
/// receiving into one shared folder (P1) can name the same `.partial`. The
/// second never opens it for writing: it fails `backup_failed`, records that,
/// and leaves the other writer's file (bytes and mtime) and the folder as they
/// were. `existing_mtime` is the leftover's age against the clock `T2`.
fn assert_existing_partial_is_left_alone(existing_mtime: i64) {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let older = fx.seed(&final_of(LABEL, T1 - DAY_MS, THIS));
    let theirs = fx.dest.join(partial_of(&sent.file_name));
    fs::write(&theirs, b"another writer is streaming into this").unwrap();
    set_mtime(&theirs, existing_mtime);
    let before = names(&fx.dest);

    let mut body = Body::new(sent.bytes.clone(), &fx.dest, &sent.file_name);
    let err = fx
        .receive(&fx.request(&sent, 1), &mut body, T2)
        .expect_err("the name is taken");

    assert_eq!(err.code(), "backup_failed", "{err:?}");
    assert_eq!(
        fs::read(&theirs).unwrap(),
        b"another writer is streaming into this",
        "the other writer's bytes are untouched"
    );
    let mtime = fs::metadata(&theirs).unwrap().modified().unwrap();
    assert_eq!(
        mtime,
        std::time::UNIX_EPOCH + std::time::Duration::from_millis(existing_mtime as u64),
        "the other writer's mtime is untouched"
    );
    assert_eq!(names(&fx.dest), before, "nothing created, nothing deleted");
    assert!(!fx.dest.join(&sent.file_name).exists(), "no final file");
    assert!(older.exists(), "keep 1 did not run: the older backup stays");
    assert_eq!(
        body.reads, 0,
        "the stream is never read once the name is taken"
    );
    assert_eq!(
        fx.state(),
        Some(DestinationState {
            last_attempt_at: T2,
            last_success_at: None,
            last_result: "backup_failed".to_string(),
            last_error: Some(err.to_string()),
            last_file: None,
            last_file_created_at: None,
            last_bytes: None,
            last_fingerprint: None,
        }),
        "the failure is recorded with the returned error's code and message"
    );
}

#[test]
fn receive_with_a_young_partial_of_the_same_name_fails_and_leaves_it_untouched() {
    assert_existing_partial_is_left_alone(T2 - 60_000);
}

/// Older than 24 h is a leftover cleanup's business, not the open's: even a
/// stale same-named partial is not truncated by a receive that finds it.
#[test]
fn receive_with_a_stale_partial_of_the_same_name_fails_and_leaves_it_untouched() {
    assert_existing_partial_is_left_alone(T2 - 3 * DAY_MS);
}

#[test]
fn receive_with_a_symlink_named_like_its_partial_fails_and_never_writes_through_it() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let target = fx.root.join("elsewhere.txt");
    fs::write(&target, b"not a backup").unwrap();
    let missing = fx.root.join("not there yet.txt");
    let live_name = sent.file_name.clone();
    let dangling_name = final_of(LABEL, T1 + 1_000, THIS);
    std::os::unix::fs::symlink(&target, fx.dest.join(partial_of(&live_name))).unwrap();
    std::os::unix::fs::symlink(&missing, fx.dest.join(partial_of(&dangling_name))).unwrap();

    for (case, file_name) in [("live", &live_name), ("dangling", &dangling_name)] {
        let link = fx.dest.join(partial_of(file_name));
        let r = ReceiveRequest {
            file_name,
            ..fx.request(&sent, 30)
        };
        let mut body = Body::new(sent.bytes.clone(), &fx.dest, file_name);
        let err = fx
            .receive(&r, &mut body, T2)
            .expect_err("the name is taken by a symlink");
        assert_eq!(err.code(), "backup_failed", "{case}: {err:?}");
        assert!(
            fs::symlink_metadata(&link)
                .unwrap()
                .file_type()
                .is_symlink(),
            "{case}: the symlink is still there"
        );
        assert!(!fx.dest.join(file_name).exists(), "{case}: no final file");
        assert_eq!(
            fx.state().map(|s| s.last_result),
            Some("backup_failed".to_string()),
            "{case}: recorded"
        );
    }
    assert_eq!(fs::read(&target).unwrap(), b"not a backup", "target intact");
    assert!(!missing.exists(), "nothing was created through the link");
}

// ---- r1 #2: a backup of a newer schema is a valid download ------------------------------------

/// `bytes`' zip with `backup.json`'s and/or the manifest's `schema_version`
/// replaced; every other member is copied byte for byte, in order.
fn with_schema(bytes: &[u8], backup_json: Option<i64>, manifest: Option<i64>) -> Vec<u8> {
    let mut archive = ZipArchive::new(Cursor::new(bytes)).unwrap();
    let mut out = ZipWriter::new(Cursor::new(Vec::new()));
    let (mut changed_backup_json, mut changed_manifest) = (false, false);
    for i in 0..archive.len() {
        let mut member = archive.by_index(i).unwrap();
        let name = member.name().unwrap().to_string();
        let version = match name.as_str() {
            "backup.json" => backup_json,
            "manifest.json" => manifest,
            _ => None,
        };
        let Some(version) = version else {
            out.raw_copy_file(member).unwrap();
            continue;
        };
        let mut json: Value = serde_json::from_reader(&mut member).unwrap();
        json["schema_version"] = json!(version);
        let opts = SimpleFileOptions::default()
            .compression_method(CompressionMethod::Deflated)
            .unix_permissions(0o644);
        out.start_file(name.as_str(), opts).unwrap();
        out.write_all(&serde_json::to_vec_pretty(&json).unwrap())
            .unwrap();
        if name == "backup.json" {
            changed_backup_json = true;
        } else {
            changed_manifest = true;
        }
    }
    assert_eq!(
        (changed_backup_json, changed_manifest),
        (backup_json.is_some(), manifest.is_some()),
        "fixture: both members are in the zip"
    );
    out.finish().unwrap().into_inner()
}

/// R22's check is "a readable zip whose `backup.json` vault id matches": a
/// server upgraded ahead of this app sends a newer-schema backup, which is
/// valid (a newer `memex` restores it). It is received, not refused.
#[test]
fn receive_of_a_backup_with_a_newer_schema_is_created_not_refused() {
    let newer = APP_SCHEMA_VERSION + 1;
    for (case, backup_json, manifest) in [
        ("backup.json newer", Some(newer), None),
        ("manifest newer", None, Some(newer)),
        ("both newer", Some(newer), Some(newer)),
    ] {
        let fx = Fx::new();
        let sent = fx.sent(THIS, T1);
        let bytes = with_schema(&sent.bytes, backup_json, manifest);
        assert_ne!(bytes, sent.bytes, "{case}: fixture changed the zip");

        let mut body = Body::new(bytes.clone(), &fx.dest, &sent.file_name);
        let outcome = fx
            .receive(&fx.request(&sent, 30), &mut body, T2)
            .unwrap_or_else(|e| panic!("{case}: refused: {e}"));

        match outcome {
            BackupOutcome::Created { file, bytes: n, .. } => {
                assert_eq!(file, fx.dest.join(&sent.file_name), "{case}");
                assert_eq!(n, bytes.len() as u64, "{case}");
                assert_eq!(fs::read(&file).unwrap(), bytes, "{case}");
            }
            other => panic!("{case}: expected created, got {other:?}"),
        }
        assert!(partials(&fx.dest).is_empty(), "{case}: no .partial");
        assert_eq!(fx.state().unwrap().last_result, "created", "{case}");
    }
}

/// The relaxed check is only the schema gate: a newer-schema zip of another
/// vault id is still refused.
#[test]
fn receive_of_a_newer_schema_backup_of_another_vault_id_is_still_refused() {
    let fx = Fx::new();
    let theirs = fx.sent(OTHER, T1);
    let bytes = with_schema(
        &theirs.bytes,
        Some(APP_SCHEMA_VERSION + 1),
        Some(APP_SCHEMA_VERSION + 1),
    );
    let ours = fx.sent(THIS, T1);

    let mut body = Body::new(bytes, &fx.dest, &ours.file_name);
    let err = fx
        .receive(&fx.request(&ours, 30), &mut body, T2)
        .expect_err("another vault id");

    assert_eq!(err.code(), "backup_failed", "{err:?}");
    assert!(names(&fx.dest).is_empty(), "nothing written");
}

// ---- r1 nit: restore's structural validation, not just a backup.json read, gates the rename ----

/// A zip that opens and whose `backup.json` names the request's vault id, but
/// has no `manifest.json`: restore.rs's check refuses it, so nothing is renamed.
#[test]
fn receive_of_a_zip_with_the_right_vault_id_but_no_manifest_is_refused_and_leaves_no_file() {
    let fx = Fx::new();
    let sent = fx.sent(THIS, T1);
    let mut archive = ZipArchive::new(Cursor::new(&sent.bytes[..])).unwrap();
    let mut out = ZipWriter::new(Cursor::new(Vec::new()));
    for i in 0..archive.len() {
        let member = archive.by_index(i).unwrap();
        if member.name().unwrap() != "manifest.json" {
            out.raw_copy_file(member).unwrap();
        }
    }
    let bytes = out.finish().unwrap().into_inner();
    assert!(bytes.len() < sent.bytes.len(), "fixture: a member is gone");

    let mut body = Body::new(bytes, &fx.dest, &sent.file_name);
    assert_bad_stream_fails(&fx, &sent, &mut body);
}
