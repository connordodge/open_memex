//! WI #363 (Spec #349 R1, R77b, R78; ruling D19): `memex add --role
//! mind-map` and `memex folder add` with a mind map, on the real `memex`
//! binary against temp vaults.
//!
//! - `memex add --role mind-map` takes an empty or whitespace-only stdin
//!   (R78) and stores `content_md` as given with frontmatter
//!   `{"role": "mind-map"}`; stdout stays the C2.1 text block.
//! - An empty stdin without the mind-map role keeps `invalid_argument`
//!   `stdin was empty — nothing to add` and writes nothing (#352 separate).
//! - A person adding a mind map to a Smart Folder is `role_rule`
//!   `Mind maps can't go in Smart Folders yet.`; no membership is written.

use std::io::Write;
use std::process::{Command, Output, Stdio};

use memex_core::notes::{self, CreateNote};
use memex_core::smart_folders as sf;
use memex_core::{Caller, MemexError, SystemClock, Vault};
use regex::Regex;
use serde_json::{json, Value};
use tempfile::TempDir;

fn run(args: &[&str], stdin_body: &str) -> Output {
    let mut child = Command::new(env!("CARGO_BIN_EXE_memex"))
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn memex");
    child
        .stdin
        .as_mut()
        .expect("stdin")
        .write_all(stdin_body.as_bytes())
        .expect("write stdin");
    drop(child.stdin.take());
    child.wait_with_output().expect("wait")
}

fn describe(out: &Output) -> String {
    format!(
        "exit={:?}\nstdout={}\nstderr={}",
        out.status.code(),
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    )
}

fn ok_stdout(out: Output) -> String {
    assert!(
        out.status.success(),
        "expected success, got {}",
        describe(&out)
    );
    String::from_utf8(out.stdout).expect("utf8 stdout")
}

/// The C1 failure shape (exit 1, one JSON line on stderr), parsed.
fn error_json(out: &Output) -> Value {
    assert_eq!(out.status.code(), Some(1), "exit 1; {}", describe(out));
    let stderr = String::from_utf8(out.stderr.clone()).expect("utf8 stderr");
    let line = stderr.strip_suffix('\n').unwrap_or(&stderr);
    assert!(
        !line.is_empty() && !line.contains('\n'),
        "stderr is one line; {}",
        describe(out)
    );
    serde_json::from_str(line)
        .unwrap_or_else(|e| panic!("stderr is not JSON ({e}); {}", describe(out)))
}

fn init_vault() -> (TempDir, String) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("vault");
    let path = path.to_str().unwrap().to_string();
    ok_stdout(run(&["init", &path], ""));
    (dir, path)
}

fn parse_added_id(stdout: &str) -> String {
    let re = Regex::new(r"note_id:\s*([0-9A-Z]{26})").unwrap();
    re.captures(stdout)
        .unwrap_or_else(|| panic!("no note_id in add stdout: {stdout}"))[1]
        .to_string()
}

/// `(title, content_md, frontmatter)` of a note.
fn stored(vault: &str, id: &str) -> (String, String, Value) {
    let vault = Vault::open(vault).expect("open vault");
    vault
        .connection_ref()
        .query_row(
            "SELECT title, content_md, frontmatter FROM notes WHERE id = ?",
            [id],
            |r| {
                let fm: String = r.get(2)?;
                Ok((r.get(0)?, r.get(1)?, serde_json::from_str(&fm).unwrap()))
            },
        )
        .unwrap()
}

fn note_count(vault: &str) -> i64 {
    let vault = Vault::open(vault).expect("open vault");
    vault
        .connection_ref()
        .query_row("SELECT COUNT(*) FROM notes", [], |r| r.get(0))
        .unwrap()
}

fn member_count(vault: &str) -> i64 {
    let vault = Vault::open(vault).expect("open vault");
    vault
        .connection_ref()
        .query_row("SELECT COUNT(*) FROM smart_folder_members", [], |r| {
            r.get(0)
        })
        .unwrap()
}

// ---------------------------------------------------------------------------
// AC 2, 3: memex add --role mind-map
// ---------------------------------------------------------------------------

#[test]
fn memex_add_mind_map_with_empty_stdin_stores_an_empty_map() {
    let (_dir, vault) = init_vault();
    let out = ok_stdout(run(
        &[
            "add",
            "--vault",
            &vault,
            "--role",
            "mind-map",
            "--title",
            "Trip Ideas",
        ],
        "",
    ));
    let id = parse_added_id(&out);
    assert_eq!(
        out,
        format!("Created note\n  note_id: {id}\n  title:   Trip Ideas\n"),
        "the C2.1 text block"
    );
    assert_eq!(
        stored(&vault, &id),
        (
            "Trip Ideas".to_string(),
            String::new(),
            json!({ "role": "mind-map" })
        )
    );
}

#[test]
fn memex_add_mind_map_with_whitespace_stdin_is_accepted() {
    let (_dir, vault) = init_vault();
    let out = ok_stdout(run(
        &[
            "add",
            "--vault",
            &vault,
            "--role",
            "mind-map",
            "--title",
            "Blank Map",
        ],
        "  \n\t\n",
    ));
    let (title, content_md, fm) = stored(&vault, &parse_added_id(&out));
    assert_eq!(title, "Blank Map");
    assert_eq!(content_md, "  \n\t\n", "stored as given, not trimmed");
    assert_eq!(fm, json!({ "role": "mind-map" }));
}

#[test]
fn memex_add_mind_map_stores_a_bullet_body_unchanged() {
    let (_dir, vault) = init_vault();
    let out = ok_stdout(run(
        &[
            "add",
            "--vault",
            &vault,
            "--role",
            "mind-map",
            "--title",
            "Trip Ideas",
        ],
        "- Flights\n",
    ));
    assert_eq!(
        stored(&vault, &parse_added_id(&out)),
        (
            "Trip Ideas".to_string(),
            "- Flights\n".to_string(),
            json!({ "role": "mind-map" })
        )
    );
}

// ---------------------------------------------------------------------------
// AC 4: an empty stdin without the mind-map role is still refused
// ---------------------------------------------------------------------------

#[test]
fn memex_add_with_empty_stdin_and_no_or_topic_role_is_still_refused() {
    let (_dir, vault) = init_vault();
    let before = note_count(&vault);
    for (role, body) in [
        (None, ""),
        (Some("topic"), ""),
        (None, " \n"),
        (Some("topic"), "\t\n"),
    ] {
        let mut args = vec!["add", "--vault", vault.as_str(), "--title", "Nothing"];
        if let Some(r) = role {
            args.extend(["--role", r]);
        }
        let err = error_json(&run(&args, body));
        assert_eq!(
            err,
            json!({ "error": {
                "code": "invalid_argument",
                "message": "stdin was empty — nothing to add",
            }}),
            "role {role:?}, stdin {body:?}"
        );
    }
    // The control: the same call with the mind-map role succeeds.
    ok_stdout(run(
        &[
            "add", "--vault", &vault, "--role", "mind-map", "--title", "Nothing",
        ],
        "",
    ));
    assert_eq!(note_count(&vault), before + 1, "only the map was written");
}

// ---------------------------------------------------------------------------
// AC 16: a person adding a mind map to a Smart Folder (CLI)
// ---------------------------------------------------------------------------

#[test]
fn memex_folder_add_with_a_mind_map_is_role_rule_naming_mind_maps() {
    let (_dir, vault) = init_vault();
    let (folder, map) = {
        let mut v = Vault::open(&vault).expect("open vault");
        let folder = sf::create_folder(&mut v, "Trips", None, Caller::Person, &SystemClock)
            .unwrap()
            .id;
        let map = notes::create_note(
            &mut v,
            CreateNote {
                title: Some("Trip Ideas".into()),
                content_md: "- Flights\n".into(),
                frontmatter: Some(json!({ "role": "mind-map" })),
            },
        )
        .unwrap()
        .id
        .to_string();
        (folder, map)
    };

    let err = error_json(&run(
        &[
            "folder",
            "add",
            "--vault",
            &vault,
            "--id",
            &folder,
            "--note-id",
            &map,
        ],
        "",
    ));

    assert_eq!(
        err,
        MemexError::RoleRule("Mind maps can't go in Smart Folders yet.".into()).to_error_json()
    );
    assert_eq!(member_count(&vault), 0, "no membership");
    assert_eq!(
        stored(&vault, &map).2,
        json!({ "role": "mind-map" }),
        "the map keeps its role"
    );
}
