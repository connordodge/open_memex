//! WI #204 (R3): path-based backup state and lock (Spec #197 R57, TD3;
//! architecture D7).
//!
//! `state::{read_state_at, destination_state_at, record_created_at,
//! record_unchanged_at, record_failure_at}` read and write a state file
//! anywhere (a hosted vault's `--state-file` under the app's support folder),
//! in exactly the `backup-state.json` format, atomically, with the temp file
//! in that file's own folder. The vault-based functions delegate to them.
//! `lock::try_lock_at(path)` is the non-blocking lock on any file
//! (`<state-file>.lock`); `try_lock(vault)` is it on `<vault>/backup.lock`.
//!
//! The lock tests hold locks in this process (`flock` locks belong to the
//! open file description, so two opens in one process conflict) and once in a
//! re-exec'd child. They run one at a time: a child forked by one test holds
//! copies of every open descriptor until it execs, another test's lock file
//! included. Temp paths are compared canonical (`/private/var/...` on macOS).

use std::collections::BTreeMap;
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdout, Command, Stdio};
use std::sync::{mpsc, Mutex, MutexGuard};
use std::thread;
use std::time::Duration;

use memex_core::backup::lock::{self, BackupLock};
use memex_core::backup::state::{self, read_state, read_state_at, BackupState, DestinationState};
use memex_core::backup::{FORMAT, LOCK_FILE, STATE_FILE};
use memex_core::{MemexError, Result};
use serde_json::Value;
use tempfile::TempDir;

const THIS: &str = "01JCB7Q4M8V2X5N9R3T6W0YZAE";
/// 2026-11-09T09:00:00Z, 2026-11-08T09:00:00Z, 2026-11-09T10:00:00Z.
const NOV09_0900: i64 = 1_794_214_800_000;
const NOV08_0900: i64 = 1_794_128_400_000;
const NOV09_1000: i64 = 1_794_218_400_000;
/// The state file of one hosted vault, under the app's support folder (TD3).
const STATE_REL: &str = "Application Support/backups/srv_1/My Vault.backup-state.json";

/// A canonical temp root (its name has a space) with an app support folder
/// holding the state file's folder, a destination and no vault anywhere.
struct Fx {
    _tmp: TempDir,
    root: PathBuf,
    state_file: PathBuf,
}

impl Fx {
    fn new() -> Self {
        let tmp = tempfile::Builder::new()
            .prefix("memex state at ")
            .tempdir()
            .unwrap();
        let root = fs::canonicalize(tmp.path()).unwrap();
        let state_file = root.join(STATE_REL);
        fs::create_dir_all(state_file.parent().unwrap()).unwrap();
        Fx {
            _tmp: tmp,
            root,
            state_file,
        }
    }

    /// A destination folder `<root>/<rel>` that exists.
    fn dest(&self, rel: &str) -> PathBuf {
        let p = self.root.join(rel);
        fs::create_dir_all(&p).unwrap();
        p
    }

    fn state_dir(&self) -> PathBuf {
        self.state_file.parent().unwrap().to_path_buf()
    }

    fn state_bytes(&self) -> Vec<u8> {
        fs::read(&self.state_file).expect("the state file exists")
    }

    /// The names in the state file's folder, sorted.
    fn state_dir_entries(&self) -> Vec<String> {
        let mut names: Vec<String> = fs::read_dir(self.state_dir())
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    }
}

fn key(p: &Path) -> String {
    p.to_str().unwrap().to_string()
}

fn file_name(stamp: &str) -> String {
    format!("notes-{stamp}-{THIS}.memex.zip")
}

fn empty_state() -> BackupState {
    BackupState {
        format: FORMAT,
        destinations: BTreeMap::new(),
    }
}

/// The on-disk form of `backup-state.json`: pretty JSON plus one newline.
fn on_disk(state: &BackupState) -> Vec<u8> {
    let mut text = serde_json::to_string_pretty(state).unwrap();
    text.push('\n');
    text.into_bytes()
}

/// Runs `f` on another thread; panics if it has not returned within `limit`
/// (a lock that blocks instead of failing at once never returns).
fn returns_within<T: Send + 'static>(limit: Duration, f: impl FnOnce() -> T + Send + 'static) -> T {
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || {
        let _ = tx.send(f());
    });
    rx.recv_timeout(limit)
        .unwrap_or_else(|e| panic!("the call blocked instead of returning ({e})"))
}

// ---------------------------------------------------------------------------
// AC 3: record_*_at against a state file outside any vault
// ---------------------------------------------------------------------------

#[test]
fn record_created_at_writes_the_backup_state_json_shape_to_a_state_file_outside_any_vault() {
    let fx = Fx::new();
    let dest = fx.dest("Google Drive/Open Memex Backups");
    // Run-time values, not literals.
    let at = NOV09_0900 + i64::from(std::hint::black_box(42u8));
    let file_created_at = NOV09_0900 - i64::from(std::hint::black_box(90_000u32));
    let bytes = u64::from(std::hint::black_box(48_213u32));
    let name = file_name("20261109T085830Z");
    let fp = "c".repeat(std::hint::black_box(64));

    state::record_created_at(
        &fx.state_file,
        &dest,
        at,
        file_created_at,
        &name,
        bytes,
        &fp,
    )
    .unwrap();

    let entry = DestinationState {
        last_attempt_at: at,
        last_success_at: Some(at),
        last_result: "created".to_string(),
        last_error: None,
        last_file: Some(name.clone()),
        last_file_created_at: Some(file_created_at),
        last_bytes: Some(bytes),
        last_fingerprint: Some(fp.clone()),
    };
    let mut want = empty_state();
    want.destinations.insert(key(&dest), entry.clone());
    assert_eq!(
        String::from_utf8(fx.state_bytes()).unwrap(),
        String::from_utf8(on_disk(&want)).unwrap(),
        "byte for byte the backup-state.json form"
    );
    // Every 10a key is present, nulls included.
    let raw: Value = serde_json::from_slice(&fx.state_bytes()).unwrap();
    assert_eq!(raw["format"], Value::from(1));
    let keys: Vec<&str> = raw["destinations"][key(&dest)]
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(
        keys,
        [
            "last_attempt_at",
            "last_bytes",
            "last_error",
            "last_file",
            "last_file_created_at",
            "last_fingerprint",
            "last_result",
            "last_success_at",
        ]
    );
    assert!(raw["destinations"][key(&dest)]["last_error"].is_null());

    assert_eq!(read_state_at(&fx.state_file), want);
    assert_eq!(
        state::destination_state_at(&fx.state_file, &dest),
        Some(entry)
    );
}

#[test]
fn record_unchanged_at_keeps_the_file_fields_and_fingerprint_and_clears_the_error() {
    let fx = Fx::new();
    let dest = fx.dest("dest");
    let name = file_name("20261108T090000Z");
    state::record_created_at(
        &fx.state_file,
        &dest,
        NOV08_0900,
        NOV08_0900 - 5_000,
        &name,
        900,
        "ab",
    )
    .unwrap();
    state::record_failure_at(&fx.state_file, &dest, NOV09_0900, "unauthorized", "401").unwrap();
    state::record_unchanged_at(&fx.state_file, &dest, NOV09_1000).unwrap();

    assert_eq!(
        state::destination_state_at(&fx.state_file, &dest),
        Some(DestinationState {
            last_attempt_at: NOV09_1000,
            last_success_at: Some(NOV09_1000),
            last_result: "unchanged".to_string(),
            last_error: None,
            last_file: Some(name),
            last_file_created_at: Some(NOV08_0900 - 5_000),
            last_bytes: Some(900),
            last_fingerprint: Some("ab".to_string()),
        })
    );
}

#[test]
fn record_unchanged_at_with_no_history_leaves_the_file_fields_null() {
    let fx = Fx::new();
    let dest = fx.dest("dest");
    state::record_unchanged_at(&fx.state_file, &dest, NOV09_0900).unwrap();
    assert_eq!(
        state::destination_state_at(&fx.state_file, &dest),
        Some(DestinationState {
            last_attempt_at: NOV09_0900,
            last_success_at: Some(NOV09_0900),
            last_result: "unchanged".to_string(),
            last_error: None,
            last_file: None,
            last_file_created_at: None,
            last_bytes: None,
            last_fingerprint: None,
        })
    );
}

#[test]
fn record_failure_at_stores_the_code_and_message_verbatim_and_keeps_the_rest() {
    let fx = Fx::new();
    let dest = fx.dest("dest");
    let name = file_name("20261108T090000Z");
    state::record_created_at(
        &fx.state_file,
        &dest,
        NOV08_0900,
        NOV08_0900 - 7_000,
        &name,
        321,
        "fp-1",
    )
    .unwrap();
    // A code no MemexError has (R57's CLI codes): stored as given.
    let code = format!("vault_{}", std::hint::black_box("not_found"));
    let message = "vault \"My Vault\" is not on https://nas.local:7878".to_string();
    state::record_failure_at(&fx.state_file, &dest, NOV09_0900, &code, &message).unwrap();

    assert_eq!(
        state::destination_state_at(&fx.state_file, &dest),
        Some(DestinationState {
            last_attempt_at: NOV09_0900,
            last_success_at: Some(NOV08_0900),
            last_result: code,
            last_error: Some(message),
            last_file: Some(name),
            last_file_created_at: Some(NOV08_0900 - 7_000),
            last_bytes: Some(321),
            last_fingerprint: Some("fp-1".to_string()),
        })
    );
}

#[test]
fn record_failure_at_with_no_history_leaves_success_and_file_fields_null() {
    let fx = Fx::new();
    let dest = fx.dest("dest");
    state::record_failure_at(&fx.state_file, &dest, NOV09_0900, "backup_failed", "boom").unwrap();
    let mut want = empty_state();
    want.destinations.insert(
        key(&dest),
        DestinationState {
            last_attempt_at: NOV09_0900,
            last_success_at: None,
            last_result: "backup_failed".to_string(),
            last_error: Some("boom".to_string()),
            last_file: None,
            last_file_created_at: None,
            last_bytes: None,
            last_fingerprint: None,
        },
    );
    assert_eq!(fx.state_bytes(), on_disk(&want));
}

#[test]
fn records_at_one_destination_leave_other_destinations_untouched() {
    let fx = Fx::new();
    let a = fx.dest("a");
    let b = fx.dest("b");
    state::record_created_at(&fx.state_file, &a, NOV08_0900, NOV08_0900, "fa", 1, "aa").unwrap();
    let a_entry = state::destination_state_at(&fx.state_file, &a).expect("a is recorded");
    state::record_failure_at(&fx.state_file, &b, NOV09_0900, "unauthorized", "401").unwrap();
    state::record_unchanged_at(&fx.state_file, &b, NOV09_1000).unwrap();

    let got = read_state_at(&fx.state_file);
    assert_eq!(got.destinations.len(), 2);
    assert_eq!(got.destinations[&key(&a)], a_entry);
    assert_eq!(got.destinations[&key(&b)].last_result, "unchanged");
}

#[test]
fn records_at_key_a_symlinked_and_a_missing_destination_by_destination_key() {
    let fx = Fx::new();
    let real = fx.dest("real dest");
    let link = fx.root.join("link");
    std::os::unix::fs::symlink(&real, &link).unwrap();
    let missing = fx.root.join("not there/Open Memex Backups");

    state::record_created_at(&fx.state_file, &link, NOV08_0900, NOV08_0900, "f", 1, "aa").unwrap();
    state::record_failure_at(
        &fx.state_file,
        &missing,
        NOV09_0900,
        "backup_destination_unavailable",
        "missing",
    )
    .unwrap();

    let keys: Vec<String> = read_state_at(&fx.state_file)
        .destinations
        .into_keys()
        .collect();
    assert_eq!(keys, vec![key(&missing), key(&real)]);
    assert!(state::destination_state_at(&fx.state_file, &real).is_some());
    assert!(state::destination_state_at(&fx.state_file, &link).is_some());
    assert_eq!(
        state::destination_state_at(&fx.state_file, &missing).map(|d| d.last_result),
        Some("backup_destination_unavailable".to_string())
    );
}

/// The temp file goes in the state file's own folder and is renamed over it:
/// nothing is left beside it, and a destination that refuses new files (where
/// a temp file can't go) doesn't matter.
#[test]
fn records_at_leave_only_the_state_file_in_its_folder_and_need_no_write_access_to_the_destination()
{
    let fx = Fx::new();
    let dest = fx.dest("read-only dest");
    fs::set_permissions(&dest, fs::Permissions::from_mode(0o555)).unwrap();
    let results = [
        state::record_created_at(&fx.state_file, &dest, NOV08_0900, NOV08_0900, "f", 1, "aa"),
        state::record_unchanged_at(&fx.state_file, &dest, NOV09_0900),
        state::record_failure_at(&fx.state_file, &dest, NOV09_1000, "backup_failed", "x"),
    ];
    let dest_entries = fs::read_dir(&dest).unwrap().count();
    fs::set_permissions(&dest, fs::Permissions::from_mode(0o755)).unwrap();

    for r in &results {
        assert!(r.is_ok(), "{r:?}");
    }
    assert_eq!(dest_entries, 0, "nothing is written into the destination");
    assert_eq!(
        fx.state_dir_entries(),
        vec!["My Vault.backup-state.json".to_string()],
        "no temp file is left beside the state file"
    );
    assert_eq!(
        state::destination_state_at(&fx.state_file, &dest).map(|d| d.last_result),
        Some("backup_failed".to_string())
    );
}

/// Atomic: a temp file in the state file's folder, then a rename. A folder
/// that refuses new entries makes the write fail and leaves the old file
/// byte-identical (an in-place rewrite of the writable file would succeed).
#[test]
fn record_at_into_a_folder_that_refuses_new_files_fails_and_keeps_the_old_state_file() {
    let fx = Fx::new();
    let dest = fx.dest("dest");
    state::record_created_at(&fx.state_file, &dest, NOV08_0900, NOV08_0900, "f", 1, "aa").unwrap();
    let before = fx.state_bytes();
    assert!(
        !before.is_empty(),
        "control: the first record wrote the file"
    );

    let dir = fx.state_dir();
    fs::set_permissions(&dir, fs::Permissions::from_mode(0o555)).unwrap();
    if fs::write(dir.join("probe"), "x").is_ok() {
        // Running as root: permissions don't apply; nothing to prove here.
        let _ = fs::remove_file(dir.join("probe"));
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).unwrap();
        eprintln!("skipped: directory permissions are not enforced for this user");
        return;
    }
    let results = [
        state::record_failure_at(&fx.state_file, &dest, NOV09_0900, "backup_failed", "x"),
        state::record_unchanged_at(&fx.state_file, &dest, NOV09_0900),
        state::record_created_at(&fx.state_file, &dest, NOV09_1000, NOV09_1000, "g", 2, "bb"),
    ];
    fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).unwrap();

    for r in &results {
        assert!(r.is_err(), "the write must fail: {r:?}");
    }
    assert_eq!(fx.state_bytes(), before, "the old file is untouched");
    assert_eq!(
        fx.state_dir_entries(),
        vec!["My Vault.backup-state.json".to_string()]
    );
}

#[test]
fn read_state_at_of_a_missing_malformed_or_format_2_file_is_empty() {
    let fx = Fx::new();
    let dest = fx.dest("dest");
    assert_eq!(read_state_at(&fx.state_file), empty_state());
    assert!(!fx.state_file.exists(), "reading never creates the file");
    assert_eq!(state::destination_state_at(&fx.state_file, &dest), None);

    for bad in ["", "{", "not json", "[]", "{\"format\":1}"] {
        fs::write(&fx.state_file, bad).unwrap();
        assert_eq!(read_state_at(&fx.state_file), empty_state(), "{bad:?}");
    }

    // A good body under format 2 is no history; the same body under format 1 is.
    let mut good = empty_state();
    good.destinations.insert(
        key(&dest),
        DestinationState {
            last_attempt_at: NOV09_0900,
            last_success_at: Some(NOV09_0900),
            last_result: "created".to_string(),
            last_error: None,
            last_file: Some(file_name("20261109T090000Z")),
            last_file_created_at: Some(NOV09_0900),
            last_bytes: Some(7),
            last_fingerprint: Some("ab".to_string()),
        },
    );
    let mut v: Value = serde_json::to_value(&good).unwrap();
    v["format"] = Value::from(2);
    fs::write(&fx.state_file, serde_json::to_string(&v).unwrap()).unwrap();
    assert_eq!(read_state_at(&fx.state_file), empty_state(), "format 2");
    fs::write(&fx.state_file, on_disk(&good)).unwrap();
    assert_eq!(read_state_at(&fx.state_file), good, "control: format 1");

    // A malformed file is rewritten whole by the next record.
    fs::write(&fx.state_file, "{").unwrap();
    state::record_unchanged_at(&fx.state_file, &dest, NOV09_1000).unwrap();
    assert_eq!(read_state_at(&fx.state_file).destinations.len(), 1);
}

/// The vault-based functions are the `*_at` ones on `<vault>/backup-state.json`.
#[test]
fn vault_based_records_and_records_at_the_vaults_state_file_are_the_same_file() {
    let fx = Fx::new();
    let vault = fx.dest("my notes");
    let vault_file = vault.join(STATE_FILE);
    let dest = fx.dest("dest");
    let name = file_name("20261109T090000Z");

    // Written through the vault, read through the path.
    state::record_created(&vault, &dest, NOV09_0900, &name, 77, "fp").unwrap();
    assert_eq!(read_state_at(&vault_file), read_state(&vault));
    assert_eq!(
        state::destination_state_at(&vault_file, &dest),
        state::destination_state(&vault, &dest)
    );
    assert!(state::destination_state_at(&vault_file, &dest).is_some());

    // The same record through the path writes the same bytes.
    state::record_created_at(
        &fx.state_file,
        &dest,
        NOV09_0900,
        NOV09_0900,
        &name,
        77,
        "fp",
    )
    .unwrap();
    assert_eq!(fx.state_bytes(), fs::read(&vault_file).unwrap());

    // A failure as a MemexError and as its code and message.
    let err = MemexError::BackupFailed("quick_check failed".into());
    state::record_failed(&vault, &dest, NOV09_1000, &err).unwrap();
    state::record_failure_at(
        &fx.state_file,
        &dest,
        NOV09_1000,
        err.code(),
        &err.to_string(),
    )
    .unwrap();
    assert_eq!(fx.state_bytes(), fs::read(&vault_file).unwrap());

    // Written through the path, read through the vault.
    state::record_unchanged_at(&vault_file, &dest, NOV09_1000 + 1).unwrap();
    assert_eq!(
        state::destination_state(&vault, &dest).map(|d| (d.last_result, d.last_attempt_at)),
        Some(("unchanged".to_string(), NOV09_1000 + 1))
    );
}

// ---------------------------------------------------------------------------
// AC 4: try_lock_at
// ---------------------------------------------------------------------------

/// One lock test at a time in this binary (see the module doc).
fn serial() -> MutexGuard<'static, ()> {
    static SERIAL: Mutex<()> = Mutex::new(());
    SERIAL
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// `<state file>.lock`, the CLI's lock for a `--state-file` (R57).
fn lock_path(fx: &Fx) -> PathBuf {
    let mut p = fx.state_file.clone().into_os_string();
    p.push(".lock");
    PathBuf::from(p)
}

/// A lock this test holds with a raw `flock`, independent of `lock.rs`.
fn raw_flock(path: &Path) -> File {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)
        .unwrap();
    let rc = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
    assert_eq!(
        rc,
        0,
        "the test takes the lock: {}",
        io::Error::last_os_error()
    );
    file
}

fn take_at(path: &Path) -> BackupLock {
    lock::try_lock_at(path)
        .unwrap_or_else(|e| panic!("try_lock_at({}) failed: {e:?}", path.display()))
}

/// `try_lock_at(path)` on another thread; it must return at once.
fn try_lock_at_promptly(path: &Path) -> Result<BackupLock> {
    let path = path.to_path_buf();
    returns_within(Duration::from_secs(60), move || lock::try_lock_at(&path))
}

fn assert_in_progress_at(path: &Path, why: &str) {
    match try_lock_at_promptly(path) {
        Ok(_) => panic!("{why}: try_lock_at succeeded on a held lock"),
        Err(e) => assert_eq!(e.code(), "backup_in_progress", "{why}: {e:?}"),
    }
}

#[test]
fn try_lock_at_on_a_held_lock_returns_backup_in_progress_without_blocking() {
    let _serial = serial();
    let fx = Fx::new();
    let path = lock_path(&fx);
    let held = raw_flock(&path);

    let err = match try_lock_at_promptly(&path) {
        Ok(_) => panic!("try_lock_at succeeded on a lock another holder has"),
        Err(e) => e,
    };
    assert_eq!(err.code(), "backup_in_progress", "{err:?}");
    assert!(
        err.to_string().contains(&path.display().to_string()),
        "{err} names the lock file"
    );
    assert_in_progress_at(&path, "a second attempt");
    drop(held);
    drop(take_at(&path));
}

#[test]
fn try_lock_at_held_by_try_lock_at_is_backup_in_progress_until_it_drops() {
    let _serial = serial();
    let fx = Fx::new();
    let path = lock_path(&fx);
    let first = take_at(&path);
    assert_in_progress_at(&path, "while the first is held");
    drop(first);
    let again = take_at(&path);
    assert_in_progress_at(&path, "while the re-taken lock is held");
    drop(again);
}

#[test]
fn try_lock_at_creates_the_named_lock_file_and_never_truncates_or_deletes_it() {
    let _serial = serial();
    let fx = Fx::new();
    let path = lock_path(&fx);
    assert!(!path.exists());
    let held = take_at(&path);
    assert!(path.is_file(), "{} is created", path.display());
    assert!(
        !fx.state_file.exists(),
        "the state file itself is not created"
    );
    drop(held);

    fs::write(&path, b"seeded").unwrap();
    let held = take_at(&path);
    assert_eq!(fs::read(&path).unwrap(), b"seeded", "not truncated");
    drop(held);
    assert_eq!(
        fs::read(&path).unwrap(),
        b"seeded",
        "not deleted or rewritten"
    );
}

/// `try_lock(vault)` delegates: it is `try_lock_at(<vault>/backup.lock)`.
#[test]
fn try_lock_and_try_lock_at_on_the_vaults_backup_lock_are_one_lock() {
    let _serial = serial();
    let fx = Fx::new();
    let vault = fx.dest("my notes");
    let path = vault.join(LOCK_FILE);

    let by_vault = lock::try_lock(&vault).unwrap();
    assert_in_progress_at(&path, "try_lock_at while try_lock holds the vault");
    drop(by_vault);

    let by_path = take_at(&path);
    match lock::try_lock(&vault) {
        Ok(_) => panic!("try_lock succeeded while try_lock_at holds <vault>/backup.lock"),
        Err(e) => assert_eq!(e.code(), "backup_in_progress", "{e:?}"),
    }
    drop(by_path);
    drop(lock::try_lock(&vault).unwrap());
}

#[test]
fn try_lock_at_that_cannot_open_the_lock_file_is_backup_failed_not_in_progress() {
    let _serial = serial();
    let fx = Fx::new();
    let missing = fx.root.join("No Such Folder/x.backup-state.json.lock");
    let err = lock::try_lock_at(&missing).expect_err("no parent folder");
    assert_eq!(err.code(), "backup_failed", "{err:?}");
    assert!(!missing.parent().unwrap().exists(), "never creates folders");

    let folder = fx.dest("a folder.lock");
    let err = lock::try_lock_at(&folder).expect_err("the lock path is a folder");
    assert_eq!(err.code(), "backup_failed", "{err:?}");

    // Control: a lock file in an existing folder is taken.
    drop(take_at(&lock_path(&fx)));
}

#[test]
fn try_lock_at_on_one_file_does_not_block_another() {
    let _serial = serial();
    let fx = Fx::new();
    let a = lock_path(&fx);
    let b = fx.state_dir().join("Other Vault.backup-state.json.lock");
    let held_a = take_at(&a);
    let held_b = take_at(&b);
    assert_in_progress_at(&a, "a stays locked");
    assert_in_progress_at(&b, "b stays locked");
    drop(held_a);
    drop(held_b);
}

// ---- a lock held by another process ---------------------------------------------------------

const CHILD_LOCK_ENV: &str = "MEMEX_204_LOCK_AT_CHILD_PATH";
const CHILD_LOCKED: &str = "MEMEX_204_LOCK_AT_CHILD_LOCKED";

/// Child half of the cross-process test: takes a raw `flock` on
/// `$MEMEX_204_LOCK_AT_CHILD_PATH`, says so on stdout and holds it until
/// stdin closes or it is killed. Run by its parent.
#[test]
#[ignore = "child process of the cross-process try_lock_at test"]
fn lock_204_child_holds_the_lock_file() {
    let Some(path) = std::env::var_os(CHILD_LOCK_ENV) else {
        return;
    };
    let held = raw_flock(Path::new(&path));
    println!("{CHILD_LOCKED}");
    io::stdout().flush().unwrap();
    let mut rest = Vec::new();
    let _ = io::stdin().read_to_end(&mut rest);
    drop(held);
}

/// A child process holding the lock; killed and reaped on drop, so a
/// failing assertion never leaves it running.
struct Holder {
    child: Child,
    _out: BufReader<ChildStdout>,
}

impl Drop for Holder {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn spawn_holder(path: &Path) -> Holder {
    let mut child = Command::new(std::env::current_exe().unwrap())
        .args([
            "--ignored",
            "--exact",
            "lock_204_child_holds_the_lock_file",
            "--nocapture",
            "--test-threads=1",
        ])
        .env(CHILD_LOCK_ENV, path)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()
        .expect("re-exec the test binary");
    let mut out = BufReader::new(child.stdout.take().unwrap());
    let mut locked = false;
    loop {
        let mut line = String::new();
        if out.read_line(&mut line).unwrap() == 0 {
            break;
        }
        // libtest prints `test <name> ... ` before the child's own line.
        if line.trim_end().ends_with(CHILD_LOCKED) {
            locked = true;
            break;
        }
    }
    let holder = Holder { child, _out: out };
    assert!(locked, "child exited without taking the lock");
    holder
}

#[test]
fn try_lock_at_held_by_another_process_is_backup_in_progress_and_free_once_it_is_killed() {
    let _serial = serial();
    let fx = Fx::new();
    let path = lock_path(&fx);
    let holder = spawn_holder(&path);
    assert_in_progress_at(&path, "while another process holds the lock");
    // SIGKILL and reap: the holder runs no cleanup; the kernel frees its lock.
    drop(holder);
    drop(take_at(&path));
}
