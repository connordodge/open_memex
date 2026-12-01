//! WI #255 (Spec #248 Req 51, ruling D11): the content address the Mobile
//! app computes before an upload is memex-core's. Every row of the shared
//! fixture `app/test/fixtures/attachments/content_address.json` (which the
//! app's `attachmentContentHash` test and its FakeVaultServer read too) is
//! checked here against `Sha256::digest`, `store_bytes` and `markdown_for`,
//! so the Dart and Rust rules can't drift.

use std::fs;
use std::path::PathBuf;

use memex_core::attachments;
use memex_core::Vault;
use serde_json::Value;
use sha2::{Digest, Sha256};

/// One fixture row: the stored name, its bytes and what they address.
struct Row {
    name: String,
    bytes: Vec<u8>,
    sha256: String,
    path: String,
    markdown: String,
}

fn text(row: &Value, key: &str) -> String {
    row[key]
        .as_str()
        .unwrap_or_else(|| panic!("row field {key} is a string"))
        .to_string()
}

fn unhex(hex: &str) -> Vec<u8> {
    assert!(hex.len().is_multiple_of(2), "bytes_hex has an even length");
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).expect("bytes_hex is hex"))
        .collect()
}

fn rows() -> Vec<Row> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../app/test/fixtures/attachments/content_address.json");
    let body = fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
    let json: Value = serde_json::from_str(&body).expect("content_address.json is JSON");
    let rows: Vec<Row> = json["rows"]
        .as_array()
        .expect("rows is an array")
        .iter()
        .map(|r| Row {
            name: text(r, "name"),
            bytes: unhex(&text(r, "bytes_hex")),
            sha256: text(r, "sha256"),
            path: text(r, "path"),
            markdown: text(r, "markdown"),
        })
        .collect();
    assert!(rows.len() >= 3, "the fixture has its rows");
    rows
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

#[test]
fn every_fixture_row_hashes_to_its_sha256_with_sha256_digest() {
    for row in rows() {
        let got = hex(&Sha256::digest(&row.bytes));
        assert_eq!(got, row.sha256, "{}", row.name);
        assert_eq!(got.len(), 64, "{}", row.name);
        assert_eq!(got, got.to_ascii_lowercase(), "{}", row.name);
    }
}

#[test]
fn store_bytes_of_every_fixture_row_stores_it_at_the_fixture_path_and_markdown() {
    let tmp = tempfile::Builder::new()
        .prefix("memex content address ")
        .tempdir()
        .unwrap();
    let vault = fs::canonicalize(tmp.path()).unwrap().join("Recipes Vault");
    drop(Vault::create(&vault).unwrap());
    for row in rows() {
        let stored = attachments::store_bytes(&vault, &row.bytes, &row.name).unwrap();
        assert_eq!(stored.path, row.path, "{}", row.name);
        assert_eq!(stored.markdown, row.markdown, "{}", row.name);
        assert_eq!(stored.name, row.name, "{}", row.name);
        assert_eq!(
            fs::read(vault.join(&row.path)).unwrap(),
            row.bytes,
            "{}",
            row.name
        );
    }
}

#[test]
fn markdown_for_every_fixture_row_is_its_markdown() {
    for row in rows() {
        assert_eq!(
            attachments::markdown_for(&row.name, &row.sha256),
            row.markdown,
            "{}",
            row.name
        );
        let h2 = &row.sha256[..2];
        assert_eq!(
            row.path,
            format!("objects/{h2}/{}/{}", row.sha256, row.name),
            "{}",
            row.name
        );
    }
}
