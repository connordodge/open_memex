//! WI #204 (R3): `export::export_with`, the build side of the vault server's
//! download route (Spec #197 R55, TD8; architecture D7).
//!
//! One snapshot, fingerprinted once. When the fingerprint is the caller's
//! `if_changed_from` the result is `Unchanged` and nothing is written;
//! otherwise that same snapshot is zipped into the spool folder (mode 0600,
//! `backup.json` source `hosted`) and the result is `Built`. An export never
//! takes `backup.lock` and never writes `backup-state.json`.
//!
//! The vault's current fingerprint comes from a `backup::backup_with` run
//! (main's code) into a separate folder: the fingerprint covers the snapshot,
//! the manifest and `objects/`, not `backup.json`, so a local and a hosted
//! zip of one unchanged vault share it. The zip is checked by restoring it
//! through `backup::restore_with` (restore.rs's own validation). Temp paths
//! are compared canonical (`/private/var/...` on macOS).

use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI64, AtomicUsize, Ordering};

use memex_core::backup::export::{self, Export};
use memex_core::backup::fingerprint::Fingerprinter;
use memex_core::backup::{
    self, names, ArchiveSink, BackupOutcome, BackupRequest, BackupSeams, BackupSource,
    RestoreRequest, LOCK_FILE, STATE_FILE,
};
use memex_core::fs_guard::FsInfo;
use memex_core::notes::{self, CreateNote};
use memex_core::{Clock, Vault};
use serde_json::{json, Value};
use tempfile::TempDir;

/// The vault folder's name and its label (D10: space -> `-`).
const VAULT_FOLDER: &str = "my notes";
const LABEL: &str = "my-notes";
/// 2026-11-10T10:00:00.250Z and 2026-11-10T11:30:00.000Z.
const T1: i64 = 1_794_304_800_250;
const T2: i64 = 1_794_310_200_000;

const OBJECTS: [(&str, &[u8]); 3] = [
    ("a.txt", b"alpha object"),
    ("ab/cdef0123", b"hashed object content"),
    ("sub dir/photo 1.png", b"\x89PNG\r\n\x1a\nnot really a png"),
];

// ---- seams ------------------------------------------------------------------------------------

/// A clock that returns `start`, then `start + step`, ... and counts reads.
struct TestClock {
    next: AtomicI64,
    step: i64,
}

impl TestClock {
    fn stepping(start: i64, step: i64) -> Self {
        TestClock {
            next: AtomicI64::new(start),
            step,
        }
    }
}

impl Clock for TestClock {
    fn now_ms(&self) -> i64 {
        self.next.fetch_add(self.step, Ordering::SeqCst)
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

/// A sink that fails every write once `limit` bytes went through.
struct FailingSink {
    file: File,
    limit: usize,
    done: usize,
}

impl Write for FailingSink {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        if self.done >= self.limit {
            return Err(io::Error::other("test sink: disk full mid-archive"));
        }
        let n = self
            .file
            .write(&buf[..buf.len().min(self.limit - self.done)])?;
        self.done += n;
        Ok(n)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.file.flush()
    }
}

impl Seek for FailingSink {
    fn seek(&mut self, pos: SeekFrom) -> io::Result<u64> {
        self.file.seek(pos)
    }
}

// ---- fixture ----------------------------------------------------------------------------------

/// A canonical temp root (its name has a space) holding the vault `my notes`,
/// the server's spool folder `.memex/tmp` and a backup folder `elsewhere`.
struct Fx {
    _tmp: TempDir,
    root: PathBuf,
    vault: PathBuf,
    spool: PathBuf,
    vault_id: String,
}

impl Fx {
    fn new() -> Self {
        let tmp = tempfile::Builder::new()
            .prefix("memex export ")
            .tempdir()
            .unwrap();
        let root = fs::canonicalize(tmp.path()).unwrap();
        let vault = root.join(VAULT_FOLDER);
        let spool = root.join(".memex/tmp");
        fs::create_dir_all(&spool).unwrap();
        let vault_id = {
            let mut v = Vault::create(&vault).unwrap();
            add_note(&mut v, "Before the export");
            v.vault_id().to_string()
        };
        for (rel, bytes) in OBJECTS {
            let p = vault.join("objects").join(rel);
            fs::create_dir_all(p.parent().unwrap()).unwrap();
            fs::write(&p, bytes).unwrap();
        }
        Fx {
            _tmp: tmp,
            root,
            vault,
            spool,
            vault_id,
        }
    }

    /// One export whose clock reads [`T1`] first, then 1 s more per read.
    fn export(&self, if_changed_from: Option<&str>) -> memex_core::Result<Export> {
        let clock = TestClock::stepping(T1, 1_000);
        let seams = BackupSeams {
            clock: &clock,
            probe: &local_probe,
            wrap_archive: &plain_sink,
        };
        export::export_with(&self.vault, if_changed_from, &self.spool, &seams)
    }

    /// The vault's current fingerprint, by a local backup into `elsewhere`.
    fn current_fingerprint(&self, at_ms: i64) -> String {
        let dest = self.root.join("elsewhere");
        fs::create_dir_all(&dest).unwrap();
        let clock = TestClock::stepping(at_ms, 0);
        let seams = BackupSeams {
            clock: &clock,
            probe: &local_probe,
            wrap_archive: &plain_sink,
        };
        let request = BackupRequest {
            vault: &self.vault,
            destination: &dest,
            keep: 30,
            if_changed: false,
            source: BackupSource::Local,
        };
        match backup::backup_with(&request, &seams).unwrap() {
            BackupOutcome::Created { fingerprint, .. } => fingerprint,
            other => panic!("expected created, got {other:?}"),
        }
    }
}

fn add_note(v: &mut Vault, title: &str) {
    notes::create_note(
        v,
        CreateNote {
            title: Some(title.into()),
            content_md: format!("# {title}\n\nA note."),
            ..Default::default()
        },
    )
    .unwrap();
}

fn names_in(dir: &Path) -> BTreeSet<String> {
    fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect()
}

/// Every file under `dir` by relative path, with its bytes. SQLite's `-wal`
/// and `-shm` (a read-only snapshot may leave them) are left out.
fn files_under(dir: &Path) -> BTreeMap<String, Vec<u8>> {
    fn walk(base: &Path, dir: &Path, out: &mut BTreeMap<String, Vec<u8>>) {
        for entry in fs::read_dir(dir).unwrap() {
            let path = entry.unwrap().path();
            let rel = path
                .strip_prefix(base)
                .unwrap()
                .to_string_lossy()
                .into_owned();
            if rel.ends_with("-wal") || rel.ends_with("-shm") {
                continue;
            }
            if path.is_dir() {
                walk(base, &path, out);
            } else {
                out.insert(rel, fs::read(&path).unwrap());
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(dir, dir, &mut out);
    out
}

struct Built {
    path: PathBuf,
    file_name: String,
    vault_id: String,
    fp: String,
    created_at: i64,
    bytes: u64,
}

fn built(export: Export) -> Built {
    match export {
        Export::Built {
            path,
            file_name,
            vault_id,
            fp,
            created_at,
            bytes,
        } => Built {
            path,
            file_name,
            vault_id,
            fp,
            created_at,
            bytes,
        },
        other => panic!("expected Built, got {other:?}"),
    }
}

/// A zip member by name, and the fingerprint of the zip's own bytes (R1a's
/// `Fingerprinter` in D7's order: snapshot, manifest, each objects/ file).
struct Zip {
    members: Vec<(String, bool, Vec<u8>)>,
}

impl Zip {
    fn read(path: &Path) -> Zip {
        let mut zip = zip::ZipArchive::new(File::open(path).unwrap())
            .unwrap_or_else(|e| panic!("{} is a zip: {e}", path.display()));
        let mut members = Vec::new();
        for i in 0..zip.len() {
            let mut f = zip.by_index(i).unwrap();
            let name = String::from_utf8(f.name_raw().to_vec()).expect("UTF-8 member name");
            let is_dir = f.is_dir();
            let mut bytes = Vec::new();
            if !is_dir {
                f.read_to_end(&mut bytes).unwrap();
            }
            members.push((name, is_dir, bytes));
        }
        Zip { members }
    }

    fn member(&self, name: &str) -> &[u8] {
        &self
            .members
            .iter()
            .find(|(n, ..)| n == name)
            .unwrap_or_else(|| panic!("no member {name}"))
            .2
    }

    fn backup_json(&self) -> Value {
        serde_json::from_slice(self.member("backup.json")).unwrap()
    }

    fn fingerprint(&self) -> String {
        let mut fp = Fingerprinter::new();
        fp.snapshot(&mut self.member("memex.db")).unwrap();
        fp.manifest(self.member("manifest.json"));
        for (name, is_dir, bytes) in &self.members {
            if let Some(rel) = name.strip_prefix("objects/") {
                if !is_dir {
                    fp.object(rel, &mut &bytes[..]).unwrap();
                }
            }
        }
        fp.finish()
    }
}

fn final_of(label: &str, at_ms: i64, vault_id: &str) -> String {
    let stamp = chrono::DateTime::from_timestamp_millis(at_ms)
        .unwrap()
        .format("%Y%m%dT%H%M%SZ");
    format!("{label}-{stamp}-{vault_id}.memex.zip")
}

// ---- AC 5: a Built export ---------------------------------------------------------------------

#[test]
fn export_with_no_if_changed_from_writes_one_0600_zip_into_the_spool_dir_and_returns_built() {
    let fx = Fx::new();
    let vault_before = files_under(&fx.vault);
    let top_before = names_in(&fx.vault);
    assert!(!top_before.contains(STATE_FILE) && !top_before.contains(LOCK_FILE));

    let b = built(fx.export(None).unwrap());

    // One zip, in the spool folder.
    assert_eq!(
        b.path.parent(),
        Some(fx.spool.as_path()),
        "{}",
        b.path.display()
    );
    assert_eq!(
        names_in(&fx.spool),
        BTreeSet::from([b.path.file_name().unwrap().to_string_lossy().into_owned()]),
        "exactly one file in the spool folder"
    );
    let meta = fs::metadata(&b.path).unwrap();
    assert!(meta.is_file());
    assert_eq!(meta.permissions().mode() & 0o777, 0o600, "mode 0600");
    assert_eq!(b.bytes, meta.len(), "bytes is the zip's size");

    // The name a local backup of this vault at the clock's first read has.
    let parsed = names::parse_file_name(&b.file_name)
        .unwrap_or_else(|| panic!("{:?} parses as a backup file name", b.file_name));
    assert_eq!(parsed.vault_id, fx.vault_id);
    assert_eq!(b.file_name, final_of(LABEL, T1, &fx.vault_id));
    assert_eq!(b.vault_id, fx.vault_id);
    assert_eq!(b.created_at, T1, "one clock value stamps the export");

    // A hosted backup, the same instant inside.
    let zip = Zip::read(&b.path);
    let bj = zip.backup_json();
    assert_eq!(bj["source"], json!("hosted"));
    assert_eq!(bj["vault_id"], json!(fx.vault_id));
    assert_eq!(bj["created_at"], json!(T1));
    assert_eq!(
        b.fp,
        zip.fingerprint(),
        "fp is the zip's content fingerprint"
    );

    // The vault is untouched: no backup-state.json, no backup.lock.
    assert_eq!(
        files_under(&fx.vault),
        vault_before,
        "vault files are byte-identical"
    );
    let added: Vec<String> = names_in(&fx.vault)
        .difference(&top_before)
        .filter(|n| !n.ends_with("-wal") && !n.ends_with("-shm"))
        .cloned()
        .collect();
    assert!(
        added.is_empty(),
        "nothing new in the vault folder: {added:?}"
    );
}

#[test]
fn export_with_writes_a_zip_that_restores_as_the_same_vault() {
    let fx = Fx::new();
    let b = built(fx.export(None).unwrap());
    let to = fx.root.join("restored notes");
    let outcome = backup::restore_with(
        &RestoreRequest {
            from: &b.path,
            to: &to,
        },
        &local_probe,
    )
    .unwrap_or_else(|e| panic!("the exported zip restores: {e:?}"));
    assert_eq!(outcome.vault_id, fx.vault_id);
    assert_eq!(outcome.created_at, b.created_at);
    for (rel, bytes) in OBJECTS {
        assert_eq!(
            fs::read(to.join("objects").join(rel)).unwrap(),
            bytes,
            "{rel}"
        );
    }
}

#[test]
fn export_with_leaves_backup_state_json_and_backup_lock_untouched() {
    let fx = Fx::new();
    // A local backup first leaves both files in the vault.
    let fp = fx.current_fingerprint(T1 - 3_600_000);
    let state_before = fs::read(fx.vault.join(STATE_FILE)).unwrap();
    let lock_before = fs::read(fx.vault.join(LOCK_FILE)).unwrap();
    let mtime = |name: &str| {
        fs::metadata(fx.vault.join(name))
            .unwrap()
            .modified()
            .unwrap()
    };
    let (state_mtime, lock_mtime) = (mtime(STATE_FILE), mtime(LOCK_FILE));

    built(fx.export(None).unwrap());
    let unchanged = fx.export(Some(&fp)).unwrap();
    assert!(
        matches!(unchanged, Export::Unchanged { .. }),
        "{unchanged:?}"
    );
    built(fx.export(Some("0000")).unwrap());

    assert_eq!(fs::read(fx.vault.join(STATE_FILE)).unwrap(), state_before);
    assert_eq!(fs::read(fx.vault.join(LOCK_FILE)).unwrap(), lock_before);
    assert_eq!(
        mtime(STATE_FILE),
        state_mtime,
        "backup-state.json is never rewritten"
    );
    assert_eq!(mtime(LOCK_FILE), lock_mtime);
}

/// An export never takes `backup.lock`: one held in this process (a second
/// `flock` open in the same process conflicts) doesn't stop it.
#[test]
fn export_with_succeeds_while_the_vaults_backup_lock_is_held() {
    let fx = Fx::new();
    let held = backup::lock::try_lock(&fx.vault).unwrap();
    let b = built(fx.export(None).unwrap());
    assert!(b.path.is_file());
    let unchanged = fx.export(Some(&b.fp)).unwrap();
    assert_eq!(
        unchanged,
        Export::Unchanged {
            vault_id: fx.vault_id.clone(),
            fp: b.fp.clone()
        }
    );
    drop(held);
}

// ---- AC 6: if_changed_from --------------------------------------------------------------------

#[test]
fn export_with_the_vaults_current_fingerprint_returns_unchanged_and_writes_no_file() {
    let fx = Fx::new();
    let fp = fx.current_fingerprint(T1 - 3_600_000);
    let vault_before = files_under(&fx.vault);

    let got = fx.export(Some(&fp)).unwrap();

    assert_eq!(
        got,
        Export::Unchanged {
            vault_id: fx.vault_id.clone(),
            fp: fp.clone(),
        }
    );
    assert!(
        names_in(&fx.spool).is_empty(),
        "no file in the spool folder"
    );
    assert_eq!(
        files_under(&fx.vault),
        vault_before,
        "the vault is untouched"
    );
}

#[test]
fn export_with_another_fingerprint_returns_built_whose_fp_is_the_zips_content_fingerprint() {
    let fx = Fx::new();
    let current = fx.current_fingerprint(T1 - 3_600_000);
    let other = "f".repeat(64);
    assert_ne!(other, current);

    let b = built(fx.export(Some(&other)).unwrap());

    let zip = Zip::read(&b.path);
    assert_eq!(
        b.fp,
        zip.fingerprint(),
        "fp is the zip's content fingerprint"
    );
    assert_eq!(
        b.fp, current,
        "the vault is unchanged, so is its fingerprint"
    );
    assert_eq!(b.vault_id, fx.vault_id);
    assert_eq!(zip.backup_json()["source"], json!("hosted"));
    assert_eq!(names_in(&fx.spool).len(), 1);
}

#[test]
fn export_with_the_fingerprint_from_before_a_write_returns_built_with_the_new_fingerprint() {
    let fx = Fx::new();
    let old = fx.current_fingerprint(T1 - 3_600_000);
    {
        let mut v = Vault::open(&fx.vault).unwrap();
        add_note(&mut v, "After the first backup");
    }

    let b = built(fx.export(Some(&old)).unwrap());

    assert_ne!(b.fp, old, "a write changes the fingerprint");
    let zip = Zip::read(&b.path);
    assert_eq!(b.fp, zip.fingerprint());
    // The new fingerprint is what the next export compares with.
    let again = fx.export(Some(&b.fp)).unwrap();
    assert_eq!(
        again,
        Export::Unchanged {
            vault_id: fx.vault_id.clone(),
            fp: b.fp.clone()
        }
    );
}

// ---- contracts around the ACs -----------------------------------------------------------------

/// Two downloads of one vault can be built in the same second (two
/// computers); neither spool file may replace or break the other, since one
/// may still be sending while the other is built.
#[test]
fn two_exports_at_the_same_instant_write_two_separate_intact_spool_files() {
    let fx = Fx::new();
    let first = built(fx.export(None).unwrap());
    let first_bytes = fs::read(&first.path).unwrap();
    let second = built(fx.export(None).unwrap());

    assert_eq!(first.file_name, second.file_name, "same instant, same name");
    assert_ne!(first.path, second.path, "separate spool files");
    assert_eq!(names_in(&fx.spool).len(), 2);
    assert_eq!(
        fs::read(&first.path).unwrap(),
        first_bytes,
        "the first is intact"
    );
    assert_eq!(Zip::read(&second.path).fingerprint(), second.fp);
}

#[test]
fn an_export_whose_zip_write_fails_returns_backup_failed_and_leaves_the_spool_dir_empty() {
    let fx = Fx::new();
    let wraps = AtomicUsize::new(0);
    let failing = |file: File| -> io::Result<Box<dyn ArchiveSink>> {
        wraps.fetch_add(1, Ordering::SeqCst);
        Ok(Box::new(FailingSink {
            file,
            limit: 2_048,
            done: 0,
        }))
    };
    let clock = TestClock::stepping(T2, 0);
    let seams = BackupSeams {
        clock: &clock,
        probe: &local_probe,
        wrap_archive: &failing,
    };

    let result = export::export_with(&fx.vault, None, &fx.spool, &seams);

    match &result {
        Err(e) => assert_eq!(e.code(), "backup_failed", "{e:?}"),
        Ok(other) => panic!("expected backup_failed, got {other:?}"),
    }
    assert_eq!(
        wraps.load(Ordering::SeqCst),
        1,
        "the zip went through the seam"
    );
    assert!(
        names_in(&fx.spool).is_empty(),
        "no half-written file is left in the spool folder: {:?}",
        names_in(&fx.spool)
    );
    assert!(
        !fx.vault.join(STATE_FILE).exists(),
        "a failed export is not recorded"
    );
}
