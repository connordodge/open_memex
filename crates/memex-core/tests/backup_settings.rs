//! WI #203 (R2): core server-destination settings, `backup/settings.rs`
//! (Spec #197 R12-R16, R53; TD1, TD2; architecture D5, D6).
//!
//! `read_settings` / `write_settings` work on a plain temp folder standing in
//! for the vault folder. `apply_put` is driven with locations built from
//! literal ids, so its rules are pinned without going through `location_id`.
//! The AC 10 guard backs up and restores a real vault. Every path comes from
//! a temp folder and carries a space.

use std::cell::Cell;
use std::collections::BTreeSet;
use std::fs::{self, File};
use std::os::unix::fs::{symlink, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;
use std::thread;

use memex_core::backup::schedule::{Schedule, WallTime, Weekday, EVERY_HOURS};
use memex_core::backup::settings::{
    apply_put, default_destination, location_id, read_settings, write_settings, BackupSettings,
    Location, PutEntry, PutError, SettingsRead, StoredDestination, DEFAULT_ID, MAX_DESTINATIONS,
    SETTINGS_FILE,
};
use memex_core::backup::{self, state, BackupOutcome, BackupRequest, BackupSource, RestoreRequest};
use memex_core::notes::{self, CreateNote};
use memex_core::Vault;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tempfile::TempDir;

/// The `--backup-keep` passed to `apply_put`: not `KEEP_DEFAULT`, so a rule
/// that reads the wrong keep shows.
const DEFAULT_KEEP: u16 = 17;

// ---- fixtures ---------------------------------------------------------------------------------

/// A temp folder whose name carries a space, canonical (`/private/var/…`).
fn temp() -> (TempDir, PathBuf) {
    let tmp = tempfile::Builder::new()
        .prefix("memex settings ")
        .tempdir()
        .unwrap();
    let root = fs::canonicalize(tmp.path()).unwrap();
    (tmp, root)
}

/// An empty folder standing in for a vault folder.
fn vault_folder() -> (TempDir, PathBuf) {
    let (tmp, root) = temp();
    let vault = root.join("my vault");
    fs::create_dir(&vault).unwrap();
    (tmp, vault)
}

/// `n` backup locations, each an existing folder, with literal ids
/// `loc_00000000000000a0`, `…a1`, …
struct Locs {
    _tmp: TempDir,
    all: Vec<Location>,
}

fn locations(n: usize) -> Locs {
    let (tmp, root) = temp();
    let all = (0..n)
        .map(|i| {
            let path = root.join(format!("backups {i}"));
            fs::create_dir(&path).unwrap();
            Location {
                id: format!("loc_{:016x}", 0xa0 + i),
                path,
            }
        })
        .collect();
    Locs { _tmp: tmp, all }
}

fn daily(hour: u8, minute: u8) -> Schedule {
    Schedule::Daily {
        at: WallTime::new(hour, minute).unwrap(),
    }
}

fn weekly(day: Weekday, hour: u8, minute: u8) -> Schedule {
    Schedule::Weekly {
        day,
        at: WallTime::new(hour, minute).unwrap(),
    }
}

fn every(hours: u8) -> Schedule {
    Schedule::EveryHours { hours }
}

/// A PUT entry; `id` None is a new destination.
fn entry(
    id: Option<&str>,
    location: &str,
    schedule: Schedule,
    only_when_changed: bool,
    keep: u16,
) -> PutEntry {
    PutEntry {
        id: id.map(str::to_string),
        location: location.to_string(),
        schedule,
        only_when_changed,
        keep,
    }
}

/// The stored form of a destination on `loc`.
fn stored(
    id: &str,
    loc: &Location,
    schedule: Schedule,
    only_when_changed: bool,
    keep: u16,
) -> StoredDestination {
    StoredDestination {
        id: id.to_string(),
        location_id: loc.id.clone(),
        location_path: loc.path.clone(),
        schedule,
        only_when_changed,
        keep,
    }
}

fn settings(revision: u64, destinations: Vec<StoredDestination>) -> BackupSettings {
    BackupSettings {
        format: 1,
        revision,
        destinations,
    }
}

/// `apply_put` with a counting `mint_id` that returns `minted-1`,
/// `minted-2`, …; returns the result and the number of ids minted.
fn put(
    current: Option<&BackupSettings>,
    locs: &[Location],
    revision: u64,
    entries: Vec<PutEntry>,
) -> (Result<BackupSettings, PutError>, usize) {
    let minted = Cell::new(0usize);
    let mut mint = || {
        minted.set(minted.get() + 1);
        format!("minted-{}", minted.get())
    };
    let result = apply_put(current, locs, DEFAULT_KEEP, revision, entries, &mut mint);
    (result, minted.get())
}

/// The `invalid_argument` refusal of `result`; returns its message.
fn expect_invalid(result: Result<BackupSettings, PutError>, case: &str) -> String {
    match result {
        Err(e @ PutError::InvalidArgument(_)) => {
            assert_eq!(e.code(), "invalid_argument", "{case}");
            e.message().to_string()
        }
        other => panic!("{case}: expected invalid_argument, got {other:?}"),
    }
}

fn expect_conflict(result: Result<BackupSettings, PutError>, case: &str) {
    match result {
        Err(e @ PutError::Conflict(_)) => {
            assert_eq!(e.code(), "backup_settings_conflict", "{case}");
            assert!(!e.message().is_empty(), "{case}: a conflict has a message");
        }
        other => panic!("{case}: expected backup_settings_conflict, got {other:?}"),
    }
}

fn expect_not_configured(result: Result<BackupSettings, PutError>, case: &str) {
    match result {
        Err(e @ PutError::NotConfigured(_)) => {
            assert_eq!(e.code(), "backups_not_configured", "{case}");
            assert!(!e.message().is_empty(), "{case}: the refusal has a message");
        }
        other => panic!("{case}: expected backups_not_configured, got {other:?}"),
    }
}

fn expect_ok(result: Result<BackupSettings, PutError>, case: &str) -> BackupSettings {
    result.unwrap_or_else(|e| panic!("{case}: expected the PUT to be accepted, got {e:?}"))
}

/// Writes `text` as the vault's settings file, bypassing `write_settings`.
fn put_file(vault: &Path, text: &str) {
    fs::write(vault.join(SETTINGS_FILE), text).unwrap();
}

/// The `Invalid` message of `read`, which must name the settings file.
fn expect_invalid_read(read: SettingsRead, case: &str) {
    match read {
        SettingsRead::Invalid(msg) => assert!(
            msg.contains(SETTINGS_FILE),
            "{case}: the message names {SETTINGS_FILE}: {msg:?}"
        ),
        other => panic!("{case}: expected Invalid, got {other:?}"),
    }
}

/// The folder's entry names, sorted.
fn listing(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

/// A valid destination entry in file form.
fn file_entry(id: &str, location_id: &str, path: &Path, schedule: Value, keep: Value) -> Value {
    json!({
        "id": id,
        "location_id": location_id,
        "location_path": path,
        "schedule": schedule,
        "only_when_changed": true,
        "keep": keep,
    })
}

/// A large settings value (eight destinations, long paths), so a reader
/// racing a non-atomic write has a wide window to see half a file.
fn big_settings(root: &Path, revision: u64) -> BackupSettings {
    let destinations = (0..MAX_DESTINATIONS)
        .map(|i| StoredDestination {
            id: format!("destination {i} {}", "x".repeat(200)),
            location_id: format!("loc_{:016x}", i),
            location_path: root.join(format!("{} {i}", "a long backup location ".repeat(20))),
            schedule: weekly(Weekday::Sat, (i % 24) as u8, 15),
            only_when_changed: i % 2 == 0,
            keep: 1 + i as u16,
        })
        .collect();
    settings(revision, destinations)
}

/// The expected id: `loc_` + the first 16 hex of SHA-256 over the key.
fn expected_location_id(path: &Path) -> String {
    let key = state::destination_key(path).unwrap();
    let digest = Sha256::digest(key.as_bytes());
    let hex: String = digest.iter().map(|b| format!("{b:02x}")).collect();
    format!("loc_{}", &hex[..16])
}

fn assert_location_id_shape(id: &str, case: &str) {
    let hex = id
        .strip_prefix("loc_")
        .unwrap_or_else(|| panic!("{case}: {id:?} starts with loc_"));
    assert_eq!(hex.len(), 16, "{case}: {id:?} has 16 hex characters");
    assert!(
        hex.chars()
            .all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c)),
        "{case}: {id:?} is lower-case hex"
    );
}

// ---- AC 1: read_settings ----------------------------------------------------------------------

#[test]
fn read_settings_is_never_saved_without_a_file_and_saved_for_a_valid_format_1_file() {
    let (_tmp, vault) = vault_folder();
    assert_eq!(read_settings(&vault), SettingsRead::NeverSaved, "no file");

    let one = vault.join("loc one");
    let two = vault.join("loc two");
    let text = serde_json::to_string_pretty(&json!({
        "format": 1,
        "revision": 3,
        "destinations": [
            {
                "id": "default",
                "location_id": "loc_0123456789abcdef",
                "location_path": one,
                "schedule": {"kind": "every_hours", "hours": 24},
                "only_when_changed": true,
                "keep": 30,
            },
            {
                "id": "d 2",
                "location_id": "loc_fedcba9876543210",
                "location_path": two,
                "schedule": {"kind": "weekly", "day": "sun", "at": "03:30"},
                "only_when_changed": false,
                "keep": 365,
            },
            {
                "id": "d 3",
                "location_id": "loc_00000000000000ff",
                "location_path": two,
                "schedule": {"kind": "daily", "at": "23:59"},
                "only_when_changed": true,
                "keep": 1,
            },
            {
                "id": "d 4",
                "location_id": "loc_0000000000000abc",
                "location_path": one,
                "schedule": {"kind": "off"},
                "only_when_changed": false,
                "keep": 7,
            },
        ],
    }))
    .unwrap();
    put_file(&vault, &text);

    let expected = settings(
        3,
        vec![
            StoredDestination {
                id: "default".into(),
                location_id: "loc_0123456789abcdef".into(),
                location_path: one.clone(),
                schedule: every(24),
                only_when_changed: true,
                keep: 30,
            },
            StoredDestination {
                id: "d 2".into(),
                location_id: "loc_fedcba9876543210".into(),
                location_path: two.clone(),
                schedule: weekly(Weekday::Sun, 3, 30),
                only_when_changed: false,
                keep: 365,
            },
            StoredDestination {
                id: "d 3".into(),
                location_id: "loc_00000000000000ff".into(),
                location_path: two,
                schedule: daily(23, 59),
                only_when_changed: true,
                keep: 1,
            },
            StoredDestination {
                id: "d 4".into(),
                location_id: "loc_0000000000000abc".into(),
                location_path: one,
                schedule: Schedule::Off,
                only_when_changed: false,
                keep: 7,
            },
        ],
    );
    assert_eq!(read_settings(&vault), SettingsRead::Saved(expected));
}

#[test]
fn read_settings_is_saved_for_an_empty_saved_list() {
    // R15: an empty saved list is valid and is not "never saved".
    let (_tmp, vault) = vault_folder();
    put_file(&vault, r#"{"format":1,"revision":2,"destinations":[]}"#);
    assert_eq!(
        read_settings(&vault),
        SettingsRead::Saved(settings(2, Vec::new()))
    );
}

#[test]
fn read_settings_is_invalid_naming_the_file_for_bad_json() {
    let (_tmp, vault) = vault_folder();
    for (case, text) in [
        ("truncated", r#"{"format":1,"revision":2,"destinations":["#),
        ("empty file", ""),
        ("not json", "format = 1\n"),
        ("an array", "[]"),
        ("null", "null"),
        ("no revision", r#"{"format":1,"destinations":[]}"#),
        ("no destinations", r#"{"format":1,"revision":0}"#),
        (
            "a negative revision",
            r#"{"format":1,"revision":-1,"destinations":[]}"#,
        ),
    ] {
        put_file(&vault, text);
        expect_invalid_read(read_settings(&vault), case);
    }
}

#[test]
fn read_settings_is_invalid_naming_the_file_for_another_format() {
    let (_tmp, vault) = vault_folder();
    for format in [0, 2, -1] {
        put_file(
            &vault,
            &json!({"format": format, "revision": 1, "destinations": []}).to_string(),
        );
        expect_invalid_read(read_settings(&vault), &format!("format {format}"));
    }
    put_file(&vault, r#"{"revision":1,"destinations":[]}"#);
    expect_invalid_read(read_settings(&vault), "no format");
}

#[test]
fn read_settings_is_invalid_naming_the_file_for_an_unknown_schedule() {
    let (_tmp, vault) = vault_folder();
    let path = vault.join("loc");
    for (case, schedule) in [
        ("unknown kind", json!({"kind": "monthly", "day": 1})),
        ("every_hours 5", json!({"kind": "every_hours", "hours": 5})),
        ("every_hours 0", json!({"kind": "every_hours", "hours": 0})),
        ("daily 24:00", json!({"kind": "daily", "at": "24:00"})),
        ("weekly on no day", json!({"kind": "weekly", "at": "03:00"})),
        ("a schedule string", json!("daily")),
    ] {
        let text = json!({
            "format": 1,
            "revision": 1,
            "destinations": [file_entry("a", "loc_0123456789abcdef", &path, schedule, json!(30))],
        })
        .to_string();
        put_file(&vault, &text);
        expect_invalid_read(read_settings(&vault), case);
    }
}

#[test]
fn read_settings_is_invalid_naming_the_file_for_a_bad_keep() {
    let (_tmp, vault) = vault_folder();
    let path = vault.join("loc");
    for keep in [json!(0), json!(366), json!(-1), json!(70000), json!("30")] {
        let text = json!({
            "format": 1,
            "revision": 1,
            "destinations": [file_entry(
                "a",
                "loc_0123456789abcdef",
                &path,
                json!({"kind": "off"}),
                keep.clone(),
            )],
        })
        .to_string();
        put_file(&vault, &text);
        expect_invalid_read(read_settings(&vault), &format!("keep {keep}"));
    }
}

#[test]
fn read_settings_is_invalid_when_the_file_cannot_be_read() {
    // D6 fail closed: only a missing file is NeverSaved; one that is there
    // but unreadable never falls back to the default.
    let (_tmp, vault) = vault_folder();
    fs::create_dir(vault.join(SETTINGS_FILE)).unwrap();
    expect_invalid_read(read_settings(&vault), "a folder named backup-settings.json");
}

// ---- AC 2: write_settings ---------------------------------------------------------------------

#[test]
fn write_settings_writes_pretty_json_and_a_newline() {
    let (_tmp, vault) = vault_folder();
    let locs = locations(2);
    let value = settings(
        5,
        vec![
            stored("default", &locs.all[0], every(24), true, 30),
            stored("d 2", &locs.all[1], weekly(Weekday::Mon, 4, 5), false, 365),
        ],
    );
    write_settings(&vault, &value).unwrap();

    let text = fs::read_to_string(vault.join(SETTINGS_FILE))
        .expect("write_settings wrote backup-settings.json");
    let mut expected = serde_json::to_string_pretty(&value).unwrap();
    expected.push('\n');
    assert_eq!(text, expected, "pretty JSON plus one newline");

    let json: Value = serde_json::from_str(&text).unwrap();
    assert_eq!(
        json,
        json!({
            "format": 1,
            "revision": 5,
            "destinations": [
                {
                    "id": "default",
                    "location_id": locs.all[0].id,
                    "location_path": locs.all[0].path,
                    "schedule": {"kind": "every_hours", "hours": 24},
                    "only_when_changed": true,
                    "keep": 30,
                },
                {
                    "id": "d 2",
                    "location_id": locs.all[1].id,
                    "location_path": locs.all[1].path,
                    "schedule": {"kind": "weekly", "day": "mon", "at": "04:05"},
                    "only_when_changed": false,
                    "keep": 365,
                },
            ],
        }),
        "the file's keys (TD1)"
    );
    assert_eq!(read_settings(&vault), SettingsRead::Saved(value));
}

#[test]
fn write_settings_leaves_no_temp_file_in_the_vault_folder() {
    let (_tmp, vault) = vault_folder();
    let locs = locations(1);
    for revision in 1..=3 {
        let value = settings(
            revision,
            vec![stored("default", &locs.all[0], every(24), true, 30)],
        );
        write_settings(&vault, &value).unwrap();
        assert_eq!(
            listing(&vault),
            vec![SETTINGS_FILE.to_string()],
            "after write {revision}: only the settings file, no *.tmp"
        );
        assert_eq!(read_settings(&vault), SettingsRead::Saved(value));
    }
}

#[test]
fn write_settings_replaces_the_file_by_a_rename() {
    // A rename gives the file a new inode; writing in place keeps the old one.
    let (_tmp, vault) = vault_folder();
    let locs = locations(1);
    let old = settings(1, vec![stored("a", &locs.all[0], every(6), true, 3)]);
    put_file(&vault, &serde_json::to_string_pretty(&old).unwrap());
    let before = fs::metadata(vault.join(SETTINGS_FILE)).unwrap().ino();

    let new = settings(2, vec![stored("a", &locs.all[0], every(12), false, 4)]);
    write_settings(&vault, &new).unwrap();

    let after = fs::metadata(vault.join(SETTINGS_FILE)).unwrap().ino();
    assert_ne!(after, before, "the file is replaced by a rename");
    assert_eq!(read_settings(&vault), SettingsRead::Saved(new));
}

#[test]
fn write_settings_fails_and_keeps_the_old_file_when_the_vault_folder_is_read_only() {
    // The temp file goes in the vault folder: with the folder read-only (the
    // file itself still writable) the write fails and the old file stays.
    let (_tmp, vault) = vault_folder();
    let locs = locations(1);
    let old = settings(1, vec![stored("a", &locs.all[0], every(6), true, 3)]);
    let old_text = serde_json::to_string_pretty(&old).unwrap() + "\n";
    put_file(&vault, &old_text);
    fs::set_permissions(vault.join(SETTINGS_FILE), fs::Permissions::from_mode(0o644)).unwrap();
    fs::set_permissions(&vault, fs::Permissions::from_mode(0o555)).unwrap();

    let new = settings(2, vec![stored("a", &locs.all[0], every(12), false, 4)]);
    let result = write_settings(&vault, &new);

    fs::set_permissions(&vault, fs::Permissions::from_mode(0o755)).unwrap();
    assert!(result.is_err(), "a read-only vault folder: {result:?}");
    assert_eq!(
        fs::read_to_string(vault.join(SETTINGS_FILE)).unwrap(),
        old_text,
        "the old file is untouched"
    );
    assert_eq!(listing(&vault), vec![SETTINGS_FILE.to_string()]);
}

#[test]
fn write_settings_readers_see_the_old_or_the_new_file_only() {
    // The reader also lists the vault folder: the temp file must show up
    // there (it is created in the vault folder, so the rename stays on one
    // filesystem), and no other stray entry may.
    let (_tmp, vault) = vault_folder();
    let a = big_settings(&vault, 1);
    let b = big_settings(&vault, 2);
    write_settings(&vault, &a).unwrap();

    let done = Arc::new(AtomicBool::new(false));
    let saw_temp = Arc::new(AtomicBool::new(false));
    let reads = Arc::new(AtomicUsize::new(0));
    let reader = {
        let (vault, a, b) = (vault.clone(), a.clone(), b.clone());
        let (done, reads, saw_temp) = (done.clone(), reads.clone(), saw_temp.clone());
        thread::spawn(move || {
            let mut bad = Vec::new();
            while !done.load(Ordering::SeqCst) {
                let read = read_settings(&vault);
                reads.fetch_add(1, Ordering::SeqCst);
                let ok = matches!(&read, SettingsRead::Saved(s) if *s == a || *s == b);
                if !ok && bad.len() < 3 {
                    bad.push(format!("{read:?}"));
                }
                for name in listing(&vault) {
                    if name == SETTINGS_FILE {
                        continue;
                    }
                    if name.starts_with(".backup-settings.") && name.ends_with(".tmp") {
                        saw_temp.store(true, Ordering::SeqCst);
                    } else if bad.len() < 3 {
                        bad.push(format!("stray entry {name:?}"));
                    }
                }
            }
            bad
        })
    };
    // Write until the reader has caught a temp file in the vault folder (a
    // count-bounded retry, not a timing assertion).
    let mut writes = 0;
    while writes < 2000 && (writes < 100 || !saw_temp.load(Ordering::SeqCst)) {
        write_settings(&vault, if writes % 2 == 0 { &b } else { &a }).unwrap();
        writes += 1;
    }
    done.store(true, Ordering::SeqCst);
    let bad = reader.join().unwrap();
    assert!(reads.load(Ordering::SeqCst) > 0, "the reader ran");
    assert!(bad.is_empty(), "a reader saw neither file: {bad:?}");
    assert!(
        saw_temp.load(Ordering::SeqCst),
        "the temp file is created in the vault folder: {writes} writes, never seen there"
    );
    assert_eq!(listing(&vault), vec![SETTINGS_FILE.to_string()]);
}

// ---- AC 3: location_id ------------------------------------------------------------------------

#[test]
fn location_id_is_loc_and_16_lower_hex_of_sha256_of_the_destination_key() {
    let (_tmp, root) = temp();
    for name in ["backups", "Second Disk", "nas backups"] {
        let dir = root.join(name);
        fs::create_dir(&dir).unwrap();
        let id = location_id(&dir).unwrap();
        assert_location_id_shape(&id, name);
        assert_eq!(id, expected_location_id(&dir), "{name}");
    }
}

#[test]
fn location_id_is_the_same_for_two_spellings_of_one_folder() {
    let (_tmp, root) = temp();
    let dir = root.join("backup disk");
    fs::create_dir_all(dir.join("sub dir")).unwrap();
    let link = root.join("link to disk");
    symlink(&dir, &link).unwrap();

    let id = location_id(&dir).unwrap();
    assert_location_id_shape(&id, "the folder");
    assert_eq!(id, expected_location_id(&dir));
    let trailing = PathBuf::from(format!("{}/", dir.display()));
    let dotdot = dir.join("sub dir").join("..");
    for (case, spelling) in [
        ("a symlink", link),
        ("a trailing slash", trailing),
        ("a `..`", dotdot),
    ] {
        assert_eq!(location_id(&spelling).unwrap(), id, "{case}: {spelling:?}");
    }
}

#[test]
fn location_id_differs_for_two_folders() {
    let (_tmp, root) = temp();
    let one = root.join("disk one");
    let two = root.join("disk two");
    let nested = one.join("disk two");
    for dir in [&one, &two, &nested] {
        fs::create_dir_all(dir).unwrap();
    }
    let ids: Vec<String> = [&one, &two, &nested]
        .iter()
        .map(|d| location_id(d).unwrap())
        .collect();
    for id in &ids {
        assert_location_id_shape(id, id);
    }
    assert_eq!(
        ids.iter().collect::<BTreeSet<_>>().len(),
        3,
        "three folders, three ids: {ids:?}"
    );
}

#[test]
fn location_new_keeps_the_path_and_its_location_id() {
    let (_tmp, root) = temp();
    let dir = root.join("backup disk");
    fs::create_dir_all(dir.join("sub dir")).unwrap();
    let loc = Location::new(&dir).unwrap();
    assert_eq!(loc.path, dir);
    assert_eq!(loc.id, expected_location_id(&dir));

    // The path is kept as given, not canonicalised or rewritten to the
    // destination key; the id is still the canonical folder's id (the server
    // stores the path as `location_path` and names it in messages).
    let link = root.join("link to disk");
    symlink(&dir, &link).unwrap();
    let trailing = PathBuf::from(format!("{}/", dir.display()));
    let dotdot = dir.join("sub dir").join("..");
    for (case, spelling) in [
        ("a symlink", link),
        ("a trailing slash", trailing),
        ("a `..`", dotdot),
    ] {
        let loc = Location::new(&spelling).unwrap();
        // `PathBuf` equality ignores a trailing slash: compare the bytes.
        assert_eq!(
            loc.path.as_os_str(),
            spelling.as_os_str(),
            "{case}: the path is kept as given"
        );
        assert_eq!(
            loc.id,
            expected_location_id(&dir),
            "{case}: the id is the canonical folder's"
        );
    }
}

// ---- AC 4: default_destination ----------------------------------------------------------------

#[test]
fn default_destination_is_default_on_the_location_every_24_hours_only_when_changed() {
    let locs = locations(2);
    for (loc, keep) in [
        (&locs.all[0], 30u16),
        (&locs.all[1], 7),
        (&locs.all[1], 365),
    ] {
        assert_eq!(
            default_destination(loc, keep),
            StoredDestination {
                id: DEFAULT_ID.to_string(),
                location_id: loc.id.clone(),
                location_path: loc.path.clone(),
                schedule: every(24),
                only_when_changed: true,
                keep,
            },
            "keep {keep} on {:?}",
            loc.path
        );
    }
    assert_eq!(DEFAULT_ID, "default");
}

#[test]
fn settings_constants_match_the_spec() {
    assert_eq!(SETTINGS_FILE, "backup-settings.json");
    assert_eq!(MAX_DESTINATIONS, 8);
    assert_eq!(DEFAULT_ID, "default");
}

// ---- AC 5: revision ---------------------------------------------------------------------------

#[test]
fn apply_put_with_a_stale_revision_is_a_conflict_and_changes_nothing() {
    let (_tmp, vault) = vault_folder();
    let locs = locations(2);
    let current = settings(4, vec![stored("a", &locs.all[0], daily(3, 0), true, 5)]);
    let text = serde_json::to_string_pretty(&current).unwrap() + "\n";
    put_file(&vault, &text);
    let snapshot = current.clone();

    let entries = || vec![entry(Some("a"), &locs.all[1].id, every(6), false, 9)];
    for revision in [3, 0, 5] {
        let (result, minted) = put(Some(&current), &locs.all, revision, entries());
        expect_conflict(result, &format!("revision {revision} against 4"));
        assert_eq!(minted, 0, "revision {revision}: no id minted");
    }
    // Never saved: the current revision is 0.
    let (result, _) = put(
        None,
        &locs.all,
        1,
        vec![entry(None, &locs.all[0].id, every(6), false, 9)],
    );
    expect_conflict(result, "revision 1 while never saved");

    assert_eq!(current, snapshot, "the current settings are unchanged");
    assert_eq!(
        fs::read_to_string(vault.join(SETTINGS_FILE)).unwrap(),
        text,
        "the file is unchanged"
    );
}

#[test]
fn apply_put_with_the_current_revision_returns_revision_plus_one() {
    let locs = locations(2);
    let entries = || vec![entry(None, &locs.all[1].id, every(6), false, 9)];

    let (result, _) = put(None, &locs.all, 0, entries());
    let saved = expect_ok(result, "never saved, revision 0");
    assert_eq!(saved.format, 1);
    assert_eq!(saved.revision, 1);

    for revision in [1u64, 4, 41] {
        let current = settings(
            revision,
            vec![stored("a", &locs.all[0], daily(3, 0), true, 5)],
        );
        let (result, _) = put(Some(&current), &locs.all, revision, entries());
        let next = expect_ok(result, &format!("revision {revision}"));
        assert_eq!(next.format, 1, "revision {revision}");
        assert_eq!(next.revision, revision + 1, "revision {revision}");
    }
}

#[test]
fn put_error_codes_are_the_c1_codes() {
    for (error, code, message) in [
        (
            PutError::Conflict("stale revision 3".to_string()),
            "backup_settings_conflict",
            "stale revision 3",
        ),
        (
            PutError::InvalidArgument("unknown location loc_x".to_string()),
            "invalid_argument",
            "unknown location loc_x",
        ),
        (
            PutError::NotConfigured("no backup locations".to_string()),
            "backups_not_configured",
            "no backup locations",
        ),
    ] {
        assert_eq!(error.code(), code, "{error:?}");
        assert_eq!(error.message(), message, "{error:?}");
    }
}

// ---- AC 6: ids --------------------------------------------------------------------------------

#[test]
fn apply_put_keeps_current_ids_and_mints_ids_for_new_entries_in_order() {
    let locs = locations(3);
    let [l0, l1, l2] = [&locs.all[0], &locs.all[1], &locs.all[2]];
    let current = settings(
        7,
        vec![
            stored("a", l0, daily(3, 0), true, 5),
            stored("b", l1, every(24), true, 30),
        ],
    );
    let (result, minted) = put(
        Some(&current),
        &locs.all,
        7,
        vec![
            entry(None, &l2.id, every(2), false, 4),
            entry(Some("b"), &l1.id, weekly(Weekday::Fri, 22, 45), false, 12),
            entry(None, &l0.id, Schedule::Off, true, 1),
        ],
    );
    let next = expect_ok(result, "keep b, two new");
    assert_eq!(minted, 2, "one id per entry without an id");
    assert_eq!(
        next,
        settings(
            8,
            vec![
                stored("minted-1", l2, every(2), false, 4),
                stored("b", l1, weekly(Weekday::Fri, 22, 45), false, 12),
                stored("minted-2", l0, Schedule::Off, true, 1),
            ],
        ),
        "the list is replaced in entry order; a is gone, b takes the entry's fields"
    );
}

#[test]
fn apply_put_keeps_default_while_never_saved() {
    let locs = locations(2);
    let [l0, l1] = [&locs.all[0], &locs.all[1]];
    let (result, minted) = put(
        None,
        &locs.all,
        0,
        vec![
            entry(Some(DEFAULT_ID), &l0.id, daily(2, 30), false, 12),
            entry(None, &l1.id, every(8), true, 60),
        ],
    );
    assert_eq!(minted, 1);
    assert_eq!(
        expect_ok(result, "default kept, one new"),
        settings(
            1,
            vec![
                stored("default", l0, daily(2, 30), false, 12),
                stored("minted-1", l1, every(8), true, 60),
            ],
        )
    );

    // Leaving default out of the first save drops it.
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![entry(None, &l1.id, every(8), true, 60)],
    );
    assert_eq!(
        expect_ok(result, "default dropped"),
        settings(1, vec![stored("minted-1", l1, every(8), true, 60)])
    );
}

#[test]
fn apply_put_rejects_an_id_not_in_the_current_list() {
    let locs = locations(2);
    let [l0, l1] = [&locs.all[0], &locs.all[1]];
    let current = settings(2, vec![stored("a", l0, every(24), true, 30)]);

    let (result, _) = put(
        Some(&current),
        &locs.all,
        2,
        vec![entry(Some("zzz 9"), &l1.id, every(24), true, 30)],
    );
    let msg = expect_invalid(result, "an unknown id");
    assert!(msg.contains("zzz 9"), "the message names the id: {msg:?}");

    // `default` is only an id while never saved, or while it is in the list.
    let (result, _) = put(
        Some(&current),
        &locs.all,
        2,
        vec![entry(Some(DEFAULT_ID), &l1.id, every(24), true, 30)],
    );
    expect_invalid(result, "default once saved without it");

    // While never saved, only `default` is a current id.
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![entry(Some("a"), &l0.id, every(24), true, 30)],
    );
    expect_invalid(result, "a non-default id while never saved");

    // A saved list that holds `default` keeps it.
    let with_default = settings(3, vec![stored("default", l0, every(24), true, 30)]);
    let (result, _) = put(
        Some(&with_default),
        &locs.all,
        3,
        vec![entry(Some(DEFAULT_ID), &l0.id, every(12), true, 30)],
    );
    assert_eq!(
        expect_ok(result, "default in the saved list"),
        settings(4, vec![stored("default", l0, every(12), true, 30)])
    );
}

// ---- AC 7: invalid_argument -------------------------------------------------------------------

#[test]
fn apply_put_rejects_an_unknown_location_id() {
    let locs = locations(2);
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![
            entry(None, &locs.all[0].id, every(24), true, 30),
            entry(None, "loc_ffffffffffffffff", every(24), true, 30),
        ],
    );
    let msg = expect_invalid(result, "an unknown location");
    assert!(
        msg.contains("loc_ffffffffffffffff"),
        "the message names the location: {msg:?}"
    );

    // A location path is not a location id (R13: the app never sends a path).
    let path = locs.all[0].path.to_string_lossy().into_owned();
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![entry(None, &path, every(24), true, 30)],
    );
    expect_invalid(result, "a path in place of an id");
}

#[test]
fn apply_put_rejects_keep_0_and_366_and_accepts_1_and_365() {
    let locs = locations(1);
    let id = &locs.all[0].id;
    for keep in [0u16, 366, 1000, u16::MAX] {
        let (result, _) = put(
            None,
            &locs.all,
            0,
            vec![entry(None, id, every(24), true, keep)],
        );
        expect_invalid(result, &format!("keep {keep}"));
    }
    for keep in [1u16, 2, 30, 364, 365] {
        let (result, _) = put(
            None,
            &locs.all,
            0,
            vec![entry(None, id, every(24), true, keep)],
        );
        let next = expect_ok(result, &format!("keep {keep}"));
        assert_eq!(next.destinations[0].keep, keep);
    }
}

#[test]
fn apply_put_rejects_every_hours_outside_every_hours() {
    let locs = locations(1);
    let id = &locs.all[0].id;
    for hours in [0u8, 5, 7, 9, 23, 25, 48, u8::MAX] {
        let (result, _) = put(
            None,
            &locs.all,
            0,
            vec![entry(None, id, every(hours), true, 30)],
        );
        expect_invalid(result, &format!("every_hours {hours}"));
    }
    let mut good: Vec<Schedule> = EVERY_HOURS.iter().map(|&h| every(h)).collect();
    good.extend([
        Schedule::Off,
        daily(0, 0),
        daily(23, 59),
        weekly(Weekday::Mon, 0, 0),
        weekly(Weekday::Sun, 23, 59),
    ]);
    for schedule in good {
        let (result, _) = put(
            None,
            &locs.all,
            0,
            vec![entry(None, id, schedule, true, 30)],
        );
        let next = expect_ok(result, &format!("{schedule:?}"));
        assert_eq!(next.destinations[0].schedule, schedule);
    }
}

#[test]
fn apply_put_rejects_two_entries_on_one_location() {
    let locs = locations(2);
    let [l0, l1] = [&locs.all[0], &locs.all[1]];
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![
            entry(None, &l0.id, every(24), true, 30),
            entry(None, &l1.id, every(24), true, 30),
            entry(None, &l0.id, daily(3, 0), false, 5),
        ],
    );
    expect_invalid(result, "two new entries on one location");

    let current = settings(1, vec![stored("a", l0, every(24), true, 30)]);
    let (result, _) = put(
        Some(&current),
        &locs.all,
        1,
        vec![
            entry(Some("a"), &l0.id, every(24), true, 30),
            entry(None, &l0.id, every(6), true, 30),
        ],
    );
    expect_invalid(result, "a kept entry and a new one on one location");

    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![
            entry(Some(DEFAULT_ID), &l0.id, every(24), true, 30),
            entry(None, &l0.id, every(6), true, 30),
        ],
    );
    expect_invalid(result, "default and a new entry on one location");
}

#[test]
fn apply_put_accepts_8_entries_and_rejects_9() {
    let locs = locations(MAX_DESTINATIONS + 1);
    let entries = |n: usize| -> Vec<PutEntry> {
        locs.all[..n]
            .iter()
            .map(|l| entry(None, &l.id, every(24), true, 30))
            .collect()
    };

    let (result, minted) = put(None, &locs.all, 0, entries(MAX_DESTINATIONS));
    let next = expect_ok(result, "8 entries");
    assert_eq!(minted, 8);
    assert_eq!(next.destinations.len(), 8);
    let ids: Vec<&str> = next.destinations.iter().map(|d| d.id.as_str()).collect();
    assert_eq!(
        ids,
        [
            "minted-1", "minted-2", "minted-3", "minted-4", "minted-5", "minted-6", "minted-7",
            "minted-8"
        ]
    );

    let (result, _) = put(None, &locs.all, 0, entries(MAX_DESTINATIONS + 1));
    expect_invalid(result, "9 entries");
}

// ---- AC 8: no locations, empty list -----------------------------------------------------------

#[test]
fn apply_put_without_locations_rejects_a_non_empty_list_as_backups_not_configured() {
    let gone = locations(1);
    let (result, _) = put(
        None,
        &[],
        0,
        vec![entry(None, "loc_0123456789abcdef", every(24), true, 30)],
    );
    expect_not_configured(result, "never saved, a new entry");

    let (result, _) = put(
        None,
        &[],
        0,
        vec![entry(
            Some(DEFAULT_ID),
            "loc_0123456789abcdef",
            every(24),
            true,
            30,
        )],
    );
    expect_not_configured(result, "never saved, default");

    // Saved while the server had a location; restarted without --backup-dir.
    let current = settings(2, vec![stored("a", &gone.all[0], every(24), true, 30)]);
    let (result, _) = put(
        Some(&current),
        &[],
        2,
        vec![entry(Some("a"), &gone.all[0].id, every(24), true, 30)],
    );
    expect_not_configured(result, "saved, the location gone");
}

#[test]
fn apply_put_accepts_an_empty_list() {
    let (_tmp, vault) = vault_folder();
    let locs = locations(2);

    let (result, minted) = put(None, &locs.all, 0, Vec::new());
    assert_eq!(minted, 0);
    let empty = expect_ok(result, "never saved, with locations");
    assert_eq!(empty, settings(1, Vec::new()));

    let (result, _) = put(None, &[], 0, Vec::new());
    assert_eq!(
        expect_ok(result, "never saved, no locations"),
        settings(1, Vec::new())
    );

    let current = settings(2, vec![stored("a", &locs.all[0], every(24), true, 30)]);
    let (result, _) = put(Some(&current), &locs.all, 2, Vec::new());
    assert_eq!(expect_ok(result, "saved, cleared"), settings(3, Vec::new()));

    // R15: the empty list is saved and stays saved, not "never saved".
    write_settings(&vault, &empty).unwrap();
    assert_eq!(
        read_settings(&vault),
        SettingsRead::Saved(settings(1, Vec::new()))
    );
}

// ---- AC 9: location_path ----------------------------------------------------------------------

#[test]
fn apply_put_stores_each_entrys_location_path() {
    let (_tmp, vault) = vault_folder();
    let locs = locations(3);
    let [l0, l1, l2] = [&locs.all[0], &locs.all[1], &locs.all[2]];
    let current = settings(1, vec![stored("a", l0, every(24), true, 30)]);
    let (result, _) = put(
        Some(&current),
        &locs.all,
        1,
        vec![
            entry(Some("a"), &l0.id, every(24), true, 30),
            entry(None, &l2.id, daily(1, 0), false, 3),
            entry(None, &l1.id, Schedule::Off, true, 2),
        ],
    );
    let next = expect_ok(result, "three locations");
    let paths: Vec<(&str, &Path)> = next
        .destinations
        .iter()
        .map(|d| (d.location_id.as_str(), d.location_path.as_path()))
        .collect();
    assert_eq!(
        paths,
        [
            (l0.id.as_str(), l0.path.as_path()),
            (l2.id.as_str(), l2.path.as_path()),
            (l1.id.as_str(), l1.path.as_path()),
        ]
    );

    // The path is in the file, so it can be named once the location is gone.
    write_settings(&vault, &next).unwrap();
    drop(locs);
    let json: Value =
        serde_json::from_slice(&fs::read(vault.join(SETTINGS_FILE)).unwrap()).unwrap();
    let in_file: Vec<&str> = json["destinations"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| d["location_path"].as_str().unwrap())
        .collect();
    let expected: Vec<String> = next
        .destinations
        .iter()
        .map(|d| d.location_path.to_string_lossy().into_owned())
        .collect();
    assert_eq!(in_file, expected);
    assert_eq!(read_settings(&vault), SettingsRead::Saved(next));
}

#[test]
fn default_destination_through_apply_put_keeps_the_first_location_path() {
    // R14 + R16: keeping `default` while never saved stores its location path.
    let locs = locations(2);
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![entry(
            Some(DEFAULT_ID),
            &locs.all[0].id,
            every(24),
            true,
            DEFAULT_KEEP,
        )],
    );
    let next = expect_ok(result, "default kept as is");
    assert_eq!(
        next.destinations,
        vec![default_destination(&locs.all[0], DEFAULT_KEEP)]
    );
}

// ---- AC 10: backups leave the file out --------------------------------------------------------

#[test]
fn a_backup_of_a_vault_with_backup_settings_json_leaves_it_out_and_a_restore_has_none() {
    let (_tmp, root) = temp();
    let vault = root.join("my vault");
    let dest = root.join("My Drive");
    fs::create_dir(&dest).unwrap();
    {
        let mut v = Vault::create(&vault).unwrap();
        notes::create_note(
            &mut v,
            CreateNote {
                title: Some("A note".into()),
                content_md: "# A note\n\nBody.".into(),
                ..Default::default()
            },
        )
        .unwrap();
    }
    let text = r#"{"format":1,"revision":1,"destinations":[]}"#;
    put_file(&vault, text);

    let outcome = backup::backup(&BackupRequest {
        vault: &vault,
        destination: &dest,
        keep: 30,
        if_changed: false,
        source: BackupSource::Local,
    })
    .unwrap();
    let file = match outcome {
        BackupOutcome::Created { file, .. } => file,
        other => panic!("expected a new backup, got {other:?}"),
    };
    let file = if file.is_absolute() {
        file
    } else {
        dest.join(file)
    };

    let mut zip = zip::ZipArchive::new(File::open(&file).unwrap()).unwrap();
    let names: Vec<String> = (0..zip.len())
        .map(|i| String::from_utf8_lossy(zip.by_index(i).unwrap().name_raw()).into_owned())
        .collect();
    assert!(
        names.iter().any(|n| n == "memex.db"),
        "a real backup: {names:?}"
    );
    assert!(
        !names.iter().any(|n| n.ends_with(SETTINGS_FILE)),
        "the zip leaves out {SETTINGS_FILE}: {names:?}"
    );
    assert_eq!(
        fs::read_to_string(vault.join(SETTINGS_FILE)).unwrap(),
        text,
        "the vault's own file is untouched"
    );

    let restored = root.join("restored vault");
    backup::restore(&RestoreRequest {
        from: &file,
        to: &restored,
    })
    .unwrap();
    assert!(restored.join("memex.db").exists(), "a real restore");
    assert!(
        !restored.join(SETTINGS_FILE).exists(),
        "a restored copy has no {SETTINGS_FILE}, so it starts on the default (R14)"
    );
    assert_eq!(read_settings(&restored), SettingsRead::NeverSaved);
}

// ---- verify round: contracts the implementer's doc comments promise ----------------------------

#[test]
fn apply_put_rejects_a_kept_id_on_another_location() {
    // The doc contract: to move a destination, remove it and add a new one.
    let locs = locations(3);
    let [l0, l1, l2] = [&locs.all[0], &locs.all[1], &locs.all[2]];
    let current = settings(
        2,
        vec![
            stored("a", l0, every(24), true, 30),
            stored("b", l1, every(12), false, 7),
        ],
    );

    // "a" moves to l2 (a location no current entry uses).
    let (result, minted) = put(
        Some(&current),
        &locs.all,
        2,
        vec![entry(Some("a"), &l2.id, every(24), true, 30)],
    );
    expect_invalid(result, "a kept id on a new location");
    assert_eq!(minted, 0);

    // "a" and "b" swap locations.
    let (result, _) = put(
        Some(&current),
        &locs.all,
        2,
        vec![
            entry(Some("a"), &l1.id, every(24), true, 30),
            entry(Some("b"), &l0.id, every(12), false, 7),
        ],
    );
    expect_invalid(result, "ids swapped between locations");

    // While never saved, `default` is on the first location only.
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![entry(Some(DEFAULT_ID), &l1.id, every(24), true, 30)],
    );
    expect_invalid(result, "default on the second location while never saved");
    let (result, _) = put(
        None,
        &locs.all,
        0,
        vec![entry(Some(DEFAULT_ID), &l0.id, every(24), true, 30)],
    );
    let next = expect_ok(result, "default on the first location while never saved");
    assert_eq!(next.destinations[0].location_id, l0.id);
}

#[test]
fn apply_put_rejects_one_id_twice() {
    let locs = locations(2);
    let [l0, l1] = [&locs.all[0], &locs.all[1]];
    let current = settings(1, vec![stored("a", l0, every(24), true, 30)]);

    // The second entry on the same location is also a duplicate location,
    // and on another location it is a kept id on the wrong location; both
    // are refused.
    for (case, second) in [("same location", &l0.id), ("other location", &l1.id)] {
        let (result, minted) = put(
            Some(&current),
            &locs.all,
            1,
            vec![
                entry(Some("a"), &l0.id, every(24), true, 30),
                entry(Some("a"), second, every(24), true, 30),
            ],
        );
        expect_invalid(result, case);
        assert_eq!(minted, 0, "{case}");
    }

    // One id on two entries, each on a location that has a current entry.
    let two = settings(
        1,
        vec![
            stored("a", l0, every(24), true, 30),
            stored("b", l1, every(24), true, 30),
        ],
    );
    let (result, _) = put(
        Some(&two),
        &locs.all,
        1,
        vec![
            entry(Some("a"), &l0.id, every(24), true, 30),
            entry(Some("a"), &l1.id, every(24), true, 30),
        ],
    );
    expect_invalid(result, "one id on two locations");
}

#[test]
fn apply_put_mints_no_id_for_a_refused_put() {
    let locs = locations(MAX_DESTINATIONS + 1);
    let l0 = &locs.all[0].id;
    let l1 = &locs.all[1].id;
    let new0 = || entry(None, l0, every(24), true, 30);

    // A valid new entry first, then one that is refused: nothing is minted.
    for (case, bad) in [
        (
            "unknown location",
            entry(None, "loc_ffffffffffffffff", every(24), true, 30),
        ),
        ("keep 0", entry(None, l1, every(24), true, 0)),
        ("keep 366", entry(None, l1, every(24), true, 366)),
        ("every_hours 5", entry(None, l1, every(5), true, 30)),
        ("duplicate location", entry(None, l0, every(24), true, 30)),
        ("unknown id", entry(Some("nope"), l1, every(24), true, 30)),
    ] {
        let (result, minted) = put(None, &locs.all, 0, vec![new0(), bad]);
        expect_invalid(result, case);
        assert_eq!(minted, 0, "{case}: mint_id is not called");
    }

    // More than MAX_DESTINATIONS entries.
    let nine: Vec<PutEntry> = locs
        .all
        .iter()
        .map(|l| entry(None, &l.id, every(24), true, 30))
        .collect();
    let (result, minted) = put(None, &locs.all, 0, nine);
    expect_invalid(result, "nine entries");
    assert_eq!(minted, 0, "nine entries: mint_id is not called");

    // No locations.
    let (result, minted) = put(None, &[], 0, vec![new0()]);
    expect_not_configured(result, "no locations");
    assert_eq!(minted, 0, "no locations: mint_id is not called");

    // A valid PUT mints once per new entry (so the zeros above are not a
    // closure that never counts).
    let (result, minted) = put(None, &locs.all, 0, vec![new0()]);
    expect_ok(result, "a valid put");
    assert_eq!(minted, 1);
}

#[test]
fn apply_put_checks_in_the_documented_order() {
    let locs = locations(MAX_DESTINATIONS + 1);
    let current = settings(3, vec![stored("a", &locs.all[0], every(24), true, 30)]);

    // A stale revision wins over everything, even an empty list or no
    // locations.
    let (result, _) = put(Some(&current), &locs.all, 2, Vec::new());
    expect_conflict(result, "stale revision with an empty list");
    let (result, _) = put(
        Some(&current),
        &[],
        2,
        vec![entry(None, "loc_0123456789abcdef", every(24), true, 30)],
    );
    expect_conflict(result, "stale revision with no locations");
    let (result, _) = put(
        Some(&current),
        &locs.all,
        2,
        vec![entry(None, &locs.all[1].id, every(24), true, 0)],
    );
    expect_conflict(result, "stale revision with a bad keep");

    // No locations wins over a bad entry and over too many entries.
    let (result, _) = put(
        Some(&current),
        &[],
        3,
        vec![entry(None, "loc_0123456789abcdef", every(24), true, 0)],
    );
    expect_not_configured(result, "no locations with a bad keep");
    let many: Vec<PutEntry> = (0..MAX_DESTINATIONS + 1)
        .map(|_| entry(None, "loc_0123456789abcdef", every(24), true, 30))
        .collect();
    let (result, _) = put(Some(&current), &[], 3, many);
    expect_not_configured(result, "no locations with nine entries");

    // An empty list needs no locations (R15).
    let (result, _) = put(Some(&current), &[], 3, Vec::new());
    assert_eq!(
        expect_ok(result, "empty list, no locations"),
        settings(4, Vec::new())
    );

    // Too many entries is refused as a count, before any entry is read: the
    // message does not name the unknown location every entry carries.
    let nine: Vec<PutEntry> = (0..MAX_DESTINATIONS + 1)
        .map(|_| entry(None, "loc_ffffffffffffffff", every(24), true, 30))
        .collect();
    let (result, _) = put(Some(&current), &locs.all, 3, nine);
    let msg = expect_invalid(result, "nine unknown locations");
    assert!(
        !msg.contains("loc_ffffffffffffffff"),
        "the count is refused first: {msg:?}"
    );
}

#[test]
fn apply_put_revision_saturates_at_u64_max() {
    let locs = locations(1);
    let current = settings(u64::MAX, Vec::new());
    let (result, _) = put(
        Some(&current),
        &locs.all,
        u64::MAX,
        vec![entry(None, &locs.all[0].id, every(24), true, 30)],
    );
    assert_eq!(expect_ok(result, "revision u64::MAX").revision, u64::MAX);
}

// ---- review r1: R16 missing location, dangling symlink -----------------------------------------

#[test]
fn read_settings_is_invalid_for_a_dangling_symlink_settings_file() {
    // The file is there (as a link), only its target is gone: fail closed
    // (D6), never the default.
    let (_tmp, vault) = vault_folder();
    symlink(vault.join("no such target"), vault.join(SETTINGS_FILE)).unwrap();
    expect_invalid_read(read_settings(&vault), "a dangling symlink");
}

/// A saved list whose first destination `a` is on a location the server no
/// longer has (its stored path is `gone`), next to `b` on a present one.
/// Returns (current, the present locations, the missing location's id, gone).
fn r16_fixture(locs: &Locs) -> (BackupSettings, Vec<Location>, String, PathBuf) {
    let missing = &locs.all[0];
    let present = vec![locs.all[1].clone()];
    let gone = locs.all[0].path.join("unmounted second disk");
    let mut a = stored("a", missing, every(24), true, 30);
    a.location_path = gone.clone();
    let b = stored("b", &locs.all[1], every(12), false, 7);
    (settings(5, vec![a, b]), present, missing.id.clone(), gone)
}

#[test]
fn apply_put_keeps_a_destination_whose_location_is_missing_and_edits_the_rest() {
    // R16: a destination on a location the server no longer has stays
    // listed; the app sends the whole list on every edit, so keeping it must
    // not refuse the PUT.
    let locs = locations(2);
    let (current, present, missing_id, gone) = r16_fixture(&locs);
    let (result, minted) = put(
        Some(&current),
        &present,
        5,
        vec![
            entry(Some("a"), &missing_id, daily(3, 30), false, 31),
            entry(Some("b"), &present[0].id, every(6), true, 9),
        ],
    );
    let next = expect_ok(result, "a kept destination on a missing location");
    assert_eq!(minted, 0);
    assert_eq!(next.revision, 6);
    assert_eq!(next.format, 1);
    assert_eq!(
        next.destinations,
        vec![
            // The stored location id and path stay; the rest is the entry's.
            StoredDestination {
                id: "a".to_string(),
                location_id: missing_id.clone(),
                location_path: gone.clone(),
                schedule: daily(3, 30),
                only_when_changed: false,
                keep: 31,
            },
            StoredDestination {
                id: "b".to_string(),
                location_id: present[0].id.clone(),
                location_path: present[0].path.clone(),
                schedule: every(6),
                only_when_changed: true,
                keep: 9,
            },
        ]
    );

    // Removing the other destination keeps the missing one as it was sent.
    let (result, _) = put(
        Some(&current),
        &present,
        5,
        vec![entry(Some("a"), &missing_id, every(24), true, 30)],
    );
    let next = expect_ok(result, "only the missing destination");
    assert_eq!(next.destinations, vec![current.destinations[0].clone()]);

    // The path kept is the stored one even when it is the only entry sent.
    assert_eq!(next.destinations[0].location_path, gone);

    // With no locations at all a non-empty list is still
    // backups_not_configured (R15 rule order: that check comes first).
    let (result, _) = put(
        Some(&current),
        &[],
        5,
        vec![entry(Some("a"), &missing_id, every(24), true, 30)],
    );
    expect_not_configured(result, "no locations, a kept destination");
}

#[test]
fn apply_put_still_refuses_what_a_missing_location_does_not_excuse() {
    let locs = locations(3);
    let (current, present, missing_id, _gone) = r16_fixture(&locs);
    let other_missing = locs.all[2].id.clone();
    let keep_b = entry(Some("b"), &present[0].id, every(12), false, 7);
    let a = |keep: u16, schedule: Schedule| entry(Some("a"), &missing_id, schedule, true, keep);

    // A new entry (no id) on the missing location is an unknown location.
    let (result, minted) = put(
        Some(&current),
        &present,
        5,
        vec![
            entry(None, &missing_id, every(24), true, 30),
            keep_b.clone(),
        ],
    );
    let msg = expect_invalid(result, "a new entry on a missing location");
    assert!(msg.contains(&missing_id), "names the location: {msg:?}");
    assert_eq!(minted, 0);

    // A kept id that names another, also missing, location.
    let (result, _) = put(
        Some(&current),
        &present,
        5,
        vec![
            entry(Some("a"), &other_missing, every(24), true, 30),
            keep_b.clone(),
        ],
    );
    expect_invalid(result, "a kept id on a different missing location");

    // A kept id on a present location it was not stored on.
    let (result, _) = put(
        Some(&current),
        &present,
        5,
        vec![entry(Some("a"), &present[0].id, every(24), true, 30)],
    );
    expect_invalid(result, "a missing destination moved to a present location");

    // The keep and schedule rules still apply to it, on both sides.
    for keep in [0, 366] {
        let (result, _) = put(
            Some(&current),
            &present,
            5,
            vec![a(keep, every(24)), keep_b.clone()],
        );
        expect_invalid(result, &format!("missing destination, keep {keep}"));
    }
    for keep in [1, 365] {
        let (result, _) = put(
            Some(&current),
            &present,
            5,
            vec![a(keep, every(24)), keep_b.clone()],
        );
        expect_ok(result, &format!("missing destination, keep {keep}"));
    }
    let (result, _) = put(
        Some(&current),
        &present,
        5,
        vec![a(30, every(5)), keep_b.clone()],
    );
    expect_invalid(result, "missing destination, every_hours 5");

    // The same id twice on the missing location.
    let (result, _) = put(
        Some(&current),
        &present,
        5,
        vec![a(30, every(24)), a(30, every(24))],
    );
    expect_invalid(result, "a missing destination twice");

    // A stale revision is still a conflict first.
    let (result, _) = put(Some(&current), &present, 4, vec![a(30, every(24))]);
    expect_conflict(result, "stale revision with a missing destination");

    // Two saved destinations stored on one missing location (a hand-edited
    // file) are still two destinations on one location.
    let mut twin = stored("c", &locs.all[0], every(24), true, 30);
    twin.location_path = current.destinations[0].location_path.clone();
    let both = settings(5, vec![current.destinations[0].clone(), twin]);
    let (result, _) = put(
        Some(&both),
        &present,
        5,
        vec![
            entry(Some("a"), &missing_id, every(24), true, 30),
            entry(Some("c"), &missing_id, every(24), true, 30),
        ],
    );
    expect_invalid(result, "two kept destinations on one missing location");
}
