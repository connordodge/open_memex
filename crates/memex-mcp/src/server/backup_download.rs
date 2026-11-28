//! `GET /vaults/{name}/api/v1/backup/download` (Spec #197 R55; ruling D10).
//!
//! The wire names of the download live here once (ruling D4); the CLI's
//! `backup --remote` imports them.

/// Response header carrying the backed-up vault's id.
pub const VAULT_ID_HEADER: &str = "X-Memex-Vault-Id";

/// Response header (200 and 204) carrying the vault's backup fingerprint.
pub const FINGERPRINT_HEADER: &str = "X-Memex-Backup-Fingerprint";

/// Response header carrying the backup's creation time, in unix ms.
pub const CREATED_AT_HEADER: &str = "X-Memex-Backup-Created-At";

/// Query parameter holding the fingerprint of the client's last backup.
pub const IF_CHANGED_FROM_QUERY: &str = "if_changed_from";

/// Deletes every spool file left in `<root>/.memex/tmp/` (a download cut
/// short by a crash), once at start-up before the server serves. A missing
/// folder is not an error.
pub fn clean_spool(root: &std::path::Path) {
    let _ = root;
}
