//! The vault server's access token (req 4, 5; D7) and agent token (Spec
//! #197 R60).
//!
//! `MEMEX_ACCESS_TOKEN` wins over `<root>/.memex/access-token`, and
//! `MEMEX_AGENT_TOKEN` over `<root>/.memex/agent-token`. Both are trimmed,
//! and an empty token is a startup error. With neither, 256 random bits are
//! written, hex-encoded, to a new `0600` token file. A token is never read
//! from argv and never printed.

use std::ffi::OsString;
use std::fs::OpenOptions;
use std::io::{ErrorKind, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result};

use crate::cli::InvalidArgument;

/// The env var that supplies the token.
pub const TOKEN_ENV: &str = "MEMEX_ACCESS_TOKEN";

/// Random bytes in a generated token (256 bits).
const TOKEN_BYTES: usize = 32;

/// `<root>/.memex/access-token`.
pub fn token_path(root: &Path) -> PathBuf {
    root.join(".memex").join(ACCESS.file)
}

/// The env var that supplies the agent token (Spec #197 R60).
pub const AGENT_TOKEN_ENV: &str = "MEMEX_AGENT_TOKEN";

/// `<root>/.memex/agent-token`.
pub fn agent_token_path(root: &Path) -> PathBuf {
    root.join(".memex").join(AGENT.file)
}

/// Resolves the agent token for vault root `root` from `env` (the value of
/// [`AGENT_TOKEN_ENV`], if set) or `<root>/.memex/agent-token`, generating
/// the file when neither exists, with the same rules as [`resolve`].
pub fn resolve_agent(root: &Path, env: Option<OsString>) -> Result<ResolvedToken> {
    resolve_kind(&AGENT, &agent_token_path(root), env)
}

/// Which token is resolved: the names its errors and files use.
struct Kind {
    /// The env var that supplies it.
    env: &'static str,
    /// Its file name under `<root>/.memex/`.
    file: &'static str,
    /// What errors call it.
    name: &'static str,
}

const ACCESS: Kind = Kind {
    env: TOKEN_ENV,
    file: "access-token",
    name: "access token",
};

const AGENT: Kind = Kind {
    env: AGENT_TOKEN_ENV,
    file: "agent-token",
    name: "agent token",
};

/// The token the server accepts. No `Debug`, so it can't be printed by
/// accident.
pub struct ResolvedToken {
    /// The trimmed, non-empty token.
    pub token: String,
    /// The token file, when this call generated it (its path is printed once).
    pub generated: Option<PathBuf>,
}

/// Resolves the token for vault root `root` from `env` (the value of
/// [`TOKEN_ENV`], if set) or the token file, generating the file when neither
/// exists. An empty or whitespace-only token from either source is an error
/// and never leads to a generated file; an existing file is never rewritten.
pub fn resolve(root: &Path, env: Option<OsString>) -> Result<ResolvedToken> {
    resolve_kind(&ACCESS, &token_path(root), env)
}

/// The access token and the agent token for vault root `root`, from
/// `access_env` and `agent_env` (the values of [`TOKEN_ENV`] and
/// [`AGENT_TOKEN_ENV`], if set) or their files, with the rules of
/// [`resolve`] and [`resolve_agent`]. Both are looked up and checked before
/// either file is generated, so a refused token leaves no new file behind.
/// An agent token equal to the access token is an error.
pub fn resolve_both(
    root: &Path,
    access_env: Option<OsString>,
    agent_env: Option<OsString>,
) -> Result<(ResolvedToken, ResolvedToken)> {
    let access_path = token_path(root);
    let agent_path = agent_token_path(root);
    let access = lookup(&ACCESS, &access_path, access_env)?;
    let agent = lookup(&AGENT, &agent_path, agent_env)?;
    if let (Some(access), Some(agent)) = (&access, &agent) {
        refuse_equal(root, access, agent)?;
    }
    let access = found_or_generate(&ACCESS, &access_path, access)?;
    let agent = found_or_generate(&AGENT, &agent_path, agent)?;
    // A generated token is random, but a racing start may have written either
    // file between the lookup and the generation.
    refuse_equal(root, &access.token, &agent.token)?;
    Ok((access, agent))
}

/// Errors when `agent` equals `access`, naming the agent token's sources,
/// never the token.
fn refuse_equal(root: &Path, access: &str, agent: &str) -> Result<()> {
    if bool::from(subtle::ConstantTimeEq::ct_eq(
        agent.as_bytes(),
        access.as_bytes(),
    )) {
        return Err(InvalidArgument(format!(
            "the agent token ({} or {}) must differ from the access token",
            AGENT_TOKEN_ENV,
            agent_token_path(root).display()
        ))
        .into());
    }
    Ok(())
}

/// [`resolve`] for the token `kind`, kept in the file `path`.
fn resolve_kind(kind: &Kind, path: &Path, env: Option<OsString>) -> Result<ResolvedToken> {
    let found = lookup(kind, path, env)?;
    found_or_generate(kind, path, found)
}

/// The token [`lookup`] found, or a newly generated file at `path` when it
/// found none.
fn found_or_generate(kind: &Kind, path: &Path, found: Option<String>) -> Result<ResolvedToken> {
    match found {
        Some(token) => Ok(ResolvedToken {
            token,
            generated: None,
        }),
        None => generate(kind, path),
    }
}

/// The trimmed token `kind` from `env` or the file `path`, or `None` when
/// `env` is unset and there is no file. An empty or whitespace-only token
/// from either source is an error. Never writes.
fn lookup(kind: &Kind, path: &Path, env: Option<OsString>) -> Result<Option<String>> {
    let env_name = kind.env;
    if let Some(value) = env {
        let value = value
            .into_string()
            .map_err(|_| InvalidArgument(format!("{env_name} is not valid UTF-8")))?;
        let token = value.trim();
        if token.is_empty() {
            return Err(InvalidArgument(format!("{env_name} is set but empty")).into());
        }
        return Ok(Some(token.to_string()));
    }

    match std::fs::read_to_string(path) {
        Ok(contents) => from_file(kind, path, &contents).map(|t| Some(t.token)),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e).with_context(|| format!("read {} file {}", kind.name, path.display())),
    }
}

fn from_file(kind: &Kind, path: &Path, contents: &str) -> Result<ResolvedToken> {
    let token = contents.trim();
    if token.is_empty() {
        return Err(InvalidArgument(format!(
            "{} file {} is empty; put a token in it or delete it to generate one",
            kind.name,
            path.display()
        ))
        .into());
    }
    Ok(ResolvedToken {
        token: token.to_string(),
        generated: None,
    })
}

/// The permission bits of the token file at `path` when its group or others
/// may read it, else `None` (also when it can't be read).
pub fn readable_by_others(path: &Path) -> Option<u32> {
    use std::os::unix::fs::PermissionsExt;
    let mode = std::fs::metadata(path).ok()?.permissions().mode() & 0o777;
    (mode & 0o044 != 0).then_some(mode)
}

/// Writes a fresh token to `path` with mode `0600`. The token is written and
/// synced to a unique temp file beside `path`, then hard-linked to `path`,
/// which creates `path` only if it is absent, so `path` never exists
/// half-written. If another process created `path` first (or anything, even
/// a dangling symlink, is already there), that file's token is used instead.
/// A temp file this call created is always removed.
fn generate(kind: &Kind, path: &Path) -> Result<ResolvedToken> {
    let name = kind.name;
    let dir = path
        .parent()
        .with_context(|| format!("the {name} path has no parent directory"))?;
    std::fs::create_dir_all(dir).with_context(|| format!("create {}", dir.display()))?;
    let token = random_hex(TOKEN_BYTES)?;
    let tmp = dir.join(format!(".{}.{}.tmp", kind.file, random_hex(8)?));
    if let Err(e) = write_new(&tmp, &token) {
        // `AlreadyExists` here means `tmp` is someone else's: leave it.
        if e.kind() != ErrorKind::AlreadyExists {
            let _ = std::fs::remove_file(&tmp);
        }
        return Err(e).with_context(|| format!("write {name} file {}", tmp.display()));
    }
    let linked = std::fs::hard_link(&tmp, path);
    let _ = std::fs::remove_file(&tmp);
    match linked {
        Ok(()) => Ok(ResolvedToken {
            token,
            generated: Some(path.to_path_buf()),
        }),
        Err(e) if e.kind() == ErrorKind::AlreadyExists => {
            let contents = std::fs::read_to_string(path)
                .with_context(|| format!("read {name} file {}", path.display()))?;
            from_file(kind, path, &contents)
        }
        Err(e) => Err(e).with_context(|| format!("create {name} file {}", path.display())),
    }
}

/// Creates `tmp` (which must not exist) with mode `0600` and writes
/// `token` and a newline to it, synced to disk.
fn write_new(tmp: &Path, token: &str) -> std::io::Result<()> {
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(tmp)?;
    file.write_all(format!("{token}\n").as_bytes())?;
    file.sync_all()
}

/// `len` bytes from the OS random source, lower-case hex.
fn random_hex(len: usize) -> Result<String> {
    let mut bytes = vec![0u8; len];
    getrandom::fill(&mut bytes).map_err(|e| anyhow::anyhow!("read the OS random source: {e}"))?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}
