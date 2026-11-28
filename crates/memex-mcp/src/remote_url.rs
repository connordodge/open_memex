//! The `--remote` URL checks, one copy for `memex serve --remote` (the
//! bridge, `<server-url>/vaults/<name>/mcp`) and `memex backup --remote`
//! (`<server-url>/vaults/<name>`) (Spec #197 R57; ruling D11).
//!
//! A URL passes when it is `http` or `https`, has a host, carries no
//! credentials, query or fragment, and its path is exactly the shape's,
//! with a valid vault name. The error names what is wrong and never repeats
//! the URL, so a token pasted into it is never echoed.

use reqwest::Url;

use crate::server::registry::validate_vault_name;

/// A checked `--remote` URL.
#[derive(Debug, Clone)]
pub struct RemoteVault {
    /// The URL as given.
    pub url: Url,
    /// `<scheme>://<host>[:<port>]`, for messages.
    pub origin: String,
    /// The vault name.
    pub vault: String,
}

impl RemoteVault {
    /// `<server-url>/vaults/<name>/<rest>` (`rest` without a leading `/`).
    pub fn endpoint(&self, rest: &str) -> Url {
        let mut url = self.url.clone();
        url.set_path(&format!("/vaults/{}/{rest}", self.vault));
        url
    }
}

/// Checks a `memex serve --remote` URL: `<server-url>/vaults/<name>/mcp`.
pub fn check_mcp(raw: &str) -> Result<RemoteVault, String> {
    check(raw, "/mcp", "expected <server-url>/vaults/<name>/mcp")
}

/// Checks a `memex backup --remote` URL: `<server-url>/vaults/<name>`.
pub fn check_vault(raw: &str) -> Result<RemoteVault, String> {
    check(raw, "", "expected <server-url>/vaults/<name>")
}

/// The checks both shapes share; the path is `/vaults/<name>` then
/// `suffix`, and `shape` ends every message that names the shape.
fn check(raw: &str, suffix: &str, shape: &str) -> Result<RemoteVault, String> {
    let url = Url::parse(raw).map_err(|e| format!("not a URL ({e}); {shape}"))?;
    if !matches!(url.scheme(), "http" | "https") {
        return Err(format!("the URL must be http or https; {shape}"));
    }
    if url.host_str().is_none_or(str::is_empty) {
        return Err(format!("the URL has no host; {shape}"));
    }
    if !url.username().is_empty() || url.password().is_some() {
        return Err("the URL must not carry credentials; set MEMEX_ACCESS_TOKEN instead".into());
    }
    if url.query().is_some() || url.fragment().is_some() {
        return Err(format!(
            "the URL must not have a query or fragment; {shape}"
        ));
    }
    let path_shape = format!("/vaults/<name>{suffix}");
    let vault = url
        .path()
        .strip_prefix("/vaults/")
        .and_then(|rest| rest.strip_suffix(suffix))
        .filter(|name| validate_vault_name(name).is_ok())
        .ok_or_else(|| format!("the path must be exactly {path_shape}; {shape}"))?
        .to_string();
    Ok(RemoteVault {
        origin: url.origin().ascii_serialization(),
        url,
        vault,
    })
}
