//! The vault server: `memex serve --root <dir> --listen <host:port>`.
//!
//! One axum router serves every route under one bearer-token layer (D7).
//! From the outside in, a request passes the access log, the auth layer and
//! the body limit (8 MiB; the attachment upload caps its own body at 100 MB)
//! before it reaches a route. On a `/vaults/{name}/…` path the vault guard
//! then resolves the vault (or answers 404 `vault_not_found`) before any
//! handler runs.

use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use anyhow::{Context, Result};
use axum::extract::{DefaultBodyLimit, Request};
use axum::http::header::{CONTENT_LENGTH, CONTENT_TYPE};
use axum::http::{HeaderMap, StatusCode};
use axum::middleware::{from_fn, from_fn_with_state, map_response, Next};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::{Extension, Json, RequestExt, Router};
use memex_core::embedder::Embedder;
use memex_core::fs_guard::{self, FsInfo};
use memex_core::{MemexError, SystemClock};
use serde_json::{json, Value};

use crate::attachment_extract_child::ChildExtractor;
use crate::cli::InvalidArgument;

pub mod api;
pub mod auth;
pub mod backup;
pub mod backup_download;
pub mod backup_settings;
pub mod bridge;
pub mod error;
pub mod log;
pub mod mcp;
pub mod presence;
pub mod registry;
pub mod request_clock;
pub mod token;
pub mod vaults;

use backup::{BackupArchiveHook, BackupConfig, BackupService};
use error::ApiError;
use registry::Registry;
use request_clock::{BaseClock, SharedClock};

/// The app API version this server speaks (the app's `kApiVersion`, D17).
pub const API_VERSION: u32 = 1;

/// The largest request body the server reads (req 19): 8 MiB. Only the
/// attachment upload takes more (Spec #123 R40): see [`body_limit`].
pub const BODY_LIMIT: usize = 8 * 1024 * 1024;

/// How often the vault server checks which server destinations are due a
/// backup (Spec #197 R17).
const BACKUP_CHECK_EVERY: std::time::Duration = std::time::Duration::from_secs(60);

/// The environment variable naming the server's time zone (TD7).
const TZ_ENV: &str = "TZ";

/// The server's time zone name from the value of `TZ` (TD7): `None` when it
/// is unset, empty or not UTF-8.
fn time_zone_name(tz: Option<std::ffi::OsString>) -> Option<String> {
    tz.and_then(|value| value.into_string().ok())
        .filter(|name| !name.is_empty())
}

/// What the vault server needs to build its router. The tokens are already
/// resolved and trimmed; `router()` never reads the environment. No `Debug`,
/// so neither token can be printed by accident.
#[derive(Clone)]
pub struct ServerConfig {
    root: PathBuf,
    token: String,
    agent_token: Option<String>,
    with_embeddings: bool,
    embedder: Option<Arc<dyn Embedder>>,
    clock: SharedClock,
    backups: Option<BackupConfig>,
    backup_archive_hook: Option<BackupArchiveHook>,
    time_zone_name: Option<String>,
    extractor: Option<ChildExtractor>,
}

impl ServerConfig {
    /// A config serving the vault root `root`, accepting only `token` (see
    /// [`Self::with_agent_token`]).
    pub fn new(root: impl Into<PathBuf>, token: impl Into<String>) -> Self {
        Self {
            root: root.into(),
            token: token.into(),
            agent_token: None,
            with_embeddings: false,
            embedder: None,
            clock: Arc::new(SystemClock),
            backups: None,
            backup_archive_hook: None,
            time_zone_name: None,
            extractor: None,
        }
    }

    /// Also accepts `agent_token`, on the agent allow-list only (Spec #197
    /// R61), and serves it to the access token on `GET /api/v1/agent-token`
    /// (R63).
    pub fn with_agent_token(mut self, agent_token: impl Into<String>) -> Self {
        self.agent_token = Some(agent_token.into());
        self
    }

    /// The attachment extraction child every served vault uses (default:
    /// the running `memex`). Tests pass the built `memex` or a test child.
    pub fn with_extractor(mut self, extractor: ChildExtractor) -> Self {
        self.extractor = Some(extractor);
        self
    }

    /// The extraction child set with [`Self::with_extractor`], if any.
    pub fn extractor(&self) -> Option<&ChildExtractor> {
        self.extractor.as_ref()
    }

    /// Whether every served vault uses real embeddings (default: no).
    pub fn with_embeddings(mut self, on: bool) -> Self {
        self.with_embeddings = on;
        self
    }

    /// The vault root.
    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Whether served vaults use real embeddings.
    pub fn embeddings_enabled(&self) -> bool {
        self.with_embeddings
    }

    /// The embedder every served vault shares (`run` passes the one it
    /// warmed). Without one, `router()` builds one with
    /// `build_embedder_in(root)` when embeddings are on.
    pub fn with_embedder(mut self, embedder: Arc<dyn Embedder>) -> Self {
        self.embedder = Some(embedder);
        self
    }

    /// The server's base clock, under every request's `RequestClock`
    /// (default: `SystemClock`).
    pub fn with_clock(mut self, clock: SharedClock) -> Self {
        self.clock = clock;
        self
    }

    /// The server's base clock.
    pub fn clock(&self) -> SharedClock {
        self.clock.clone()
    }

    /// Turns on backups of every served vault (`--backup-dir`, D15).
    pub fn with_backups(mut self, backups: BackupConfig) -> Self {
        self.backups = Some(backups);
        self
    }

    /// Wraps each backup's `.partial` file in `hook` (tests hold a backup
    /// mid-run with it).
    #[doc(hidden)]
    pub fn with_backup_archive_hook<F>(mut self, hook: F) -> Self
    where
        F: Fn(&Path, std::fs::File) -> std::io::Result<Box<dyn memex_core::backup::ArchiveSink>>
            + Send
            + Sync
            + 'static,
    {
        self.backup_archive_hook = Some(Arc::new(hook));
        self
    }

    /// The server's time zone name (`TZ`, read once by [`run`]); `None`
    /// when unset (TD7).
    pub fn with_time_zone_name(mut self, name: Option<String>) -> Self {
        self.time_zone_name = name;
        self
    }
}

/// The whole vault server: every route, then the auth layer, the body limit
/// and the access log (D7).
pub fn router(config: ServerConfig) -> Router {
    app(config).0
}

/// [`router`], plus the server's [`BackupService`] (D15).
///
/// The service never starts the hourly schedule itself: [`run`] does, and
/// only with `--backup-dir`.
pub fn app(config: ServerConfig) -> (Router, Arc<BackupService>) {
    let (router, service, _) = app_parts(config);
    (router, service)
}

/// [`app`], plus the [`Registry`] of the vaults it serves.
fn app_parts(config: ServerConfig) -> (Router, Arc<BackupService>, Arc<Registry>) {
    let embedder = match (&config.embedder, config.with_embeddings) {
        (Some(embedder), _) => Some(embedder.clone()),
        (None, true) => Some(crate::state::build_embedder_in(&config.root)),
        (None, false) => None,
    };
    let registry = Arc::new(Registry::with_extractor(
        config.root.clone(),
        embedder,
        config.extractor.clone(),
    ));
    crate::backfill::spawn_server(registry.clone());
    let service = Arc::new(BackupService::new(
        config.backups.clone(),
        config.backup_archive_hook.clone(),
        registry.clone(),
        config.clock(),
        config.time_zone_name.clone(),
    ));
    let router = routes(&config, registry.clone(), service.clone());
    (router, service, registry)
}

fn routes(config: &ServerConfig, registry: Arc<Registry>, service: Arc<BackupService>) -> Router {
    let tokens = auth::Tokens::new(&config.token, config.agent_token.as_deref());
    let agent: Option<Arc<str>> = config.agent_token.as_deref().map(Arc::from);
    Router::new()
        .route("/api/v1/info", get(info))
        .route("/api/v1/vaults", get(vaults::list).post(vaults::create))
        .route(
            "/api/v1/agent-token",
            get(move || agent_token(agent.clone())),
        )
        .route("/vaults/{name}/api/v1/info", get(vaults::info))
        .nest("/vaults/{name}/api/v1", api::router())
        .nest("/vaults/{name}/mcp", mcp::router(config.clock()))
        .fallback(not_found)
        // Every route, nest, merge and fallback goes above this line: axum
        // applies `method_not_allowed_fallback` only to the routes already
        // registered, so it must stay the last call before the layers. The
        // layers below wrap everything above them; they are listed inside
        // out.
        .method_not_allowed_fallback(method_not_allowed)
        .layer(from_fn_with_state(registry.clone(), vaults::vault_guard))
        .layer(Extension(registry))
        .layer(Extension(service))
        .layer(Extension(BaseClock(config.clock())))
        .layer(from_fn(request_clock::caller_utc_offset))
        .layer(DefaultBodyLimit::disable())
        .layer(from_fn(body_limit))
        .layer(DefaultBodyLimit::max(BODY_LIMIT))
        .layer(map_response(c1_payload_too_large))
        .layer(from_fn_with_state(tokens, auth::require_token))
        .layer(from_fn(log::access_log))
}

/// The features `GET /api/v1/info` lists; the app gates on them, as a
/// server built before a release still reports the old version (TD16, D6).
const FEATURES: [&str; 2] = ["mind_maps", "canvas_edits"];

/// `GET /api/v1/info`.
async fn info() -> Json<Value> {
    Json(json!({
        "server_version": env!("CARGO_PKG_VERSION"),
        "api_version": API_VERSION,
        "features": FEATURES,
    }))
}

/// `GET /api/v1/agent-token` (R63): the agent token, never cached. Only the
/// access token reaches it (the agent token is not on its allow-list). A
/// server built without an agent token answers 404 `not_found`, as a server
/// without the route does.
async fn agent_token(agent: Option<Arc<str>>) -> Response {
    match agent {
        Some(token) => (
            [(axum::http::header::CACHE_CONTROL, "no-store")],
            Json(json!({ "agent_token": token.as_ref() })),
        )
            .into_response(),
        None => not_found().await.into_response(),
    }
}

/// Any path no route serves: 404 `not_found`.
async fn not_found() -> ApiError {
    ApiError::from(MemexError::NotFound("no route for this path".into()))
}

/// A known path asked with a method no route there serves: 405
/// `method_not_allowed`.
async fn method_not_allowed() -> ApiError {
    ApiError::new(
        "method_not_allowed",
        "this path does not serve this HTTP method",
    )
}

/// The body limit, picked per request (Spec #123 TD "Server body limit").
///
/// The attachment upload passes through: its handler reads the body itself,
/// up to 100 MB, and answers R15's 413. Every other request gets the 8 MiB
/// limit before routing: 413 by `Content-Length`, and a body that runs past
/// it fails to read (`DefaultBodyLimit::max(BODY_LIMIT)`, the layer just
/// outside, sets the limit `with_limited_body` applies).
async fn body_limit(req: Request, next: Next) -> Response {
    if api::attachments::is_upload(req.method(), req.uri().path()) {
        return next.run(req).await;
    }
    if content_length(req.headers()).is_some_and(|len| len > BODY_LIMIT) {
        return error::payload_too_large().into_response();
    }
    next.run(req.with_limited_body()).await
}

/// The request's `Content-Length`, when it is a number.
pub(crate) fn content_length(headers: &HeaderMap) -> Option<usize> {
    headers.get(CONTENT_LENGTH)?.to_str().ok()?.parse().ok()
}

/// Gives the body limit's own 413 (and any other 413 without a JSON body)
/// the C1 `payload_too_large` body.
async fn c1_payload_too_large(resp: Response) -> Response {
    let is_json = resp
        .headers()
        .get(CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|ct| ct.starts_with("application/json"));
    if resp.status() == StatusCode::PAYLOAD_TOO_LARGE && !is_json {
        error::payload_too_large().into_response()
    } else {
        resp
    }
}

/// How `memex serve --root <dir> --listen <host:port>` was invoked.
pub struct RunOptions {
    pub root: PathBuf,
    pub listen: String,
    pub with_embeddings: bool,
    pub log_level: String,
    /// `--backup-dir` and `--backup-keep`, when given.
    pub backup: Option<BackupConfig>,
}

/// Runs the vault server until SIGINT or SIGTERM. Every startup failure is
/// returned before anything listens or is served.
pub async fn run(opts: RunOptions) -> Result<()> {
    run_with_probe(opts, &fs_guard::probe).await
}

/// [`run`] with the network-drive guard on `--root` asking `probe` instead
/// of `statfs`.
pub async fn run_with_probe(
    opts: RunOptions,
    probe: &(dyn Fn(&Path) -> std::io::Result<FsInfo> + Sync),
) -> Result<()> {
    let filter = log::filter(&opts.log_level)?;
    let root = vault_root(&opts.root, probe)?;
    let backups = match opts.backup {
        Some(b) => Some(BackupConfig {
            dirs: backup::check_dirs(&b.dirs, &root)?,
            keep: b.keep,
        }),
        None => None,
    };
    let time_zone = time_zone_name(std::env::var_os(TZ_ENV));
    let embedder = if opts.with_embeddings {
        Some(warm_embedder(&root).await?)
    } else {
        None
    };
    let listener = tokio::net::TcpListener::bind(&opts.listen)
        .await
        .with_context(|| format!("listen on {}", opts.listen))?;
    let addr = listener
        .local_addr()
        .context("read the listening address")?;
    let env_token = std::env::var_os(token::TOKEN_ENV);
    let from_file = env_token.is_none();
    let env_agent = std::env::var_os(token::AGENT_TOKEN_ENV);
    let agent_from_file = env_agent.is_none();
    // Both tokens are checked before either file is generated, so a refused
    // agent token leaves no new access-token file behind.
    let (resolved, agent) = token::resolve_both(&root, env_token, env_agent)?;
    let _log_guard = log::init(&root, filter)?;
    backup_download::clean_spool(&root);

    if from_file && resolved.generated.is_none() {
        warn_if_readable_by_others(&token::token_path(&root), "access");
    }
    if agent_from_file && agent.generated.is_none() {
        warn_if_readable_by_others(&token::agent_token_path(&root), "agent");
    }

    if let Some(path) = &resolved.generated {
        eprintln!(
            "memex serve: generated a new access token in {}",
            path.display()
        );
    }
    if let Some(path) = &agent.generated {
        eprintln!(
            "memex serve: generated a new agent token in {}",
            path.display()
        );
    }
    tracing::info!(
        root = %root.display(),
        %addr,
        version = env!("CARGO_PKG_VERSION"),
        api_version = API_VERSION,
        with_embeddings = opts.with_embeddings,
        utc_offset = %chrono::Local::now().offset(),
        "vault server started"
    );
    eprintln!("memex serve: vault server listening on http://{addr}");

    let mut config = ServerConfig::new(root, resolved.token)
        .with_agent_token(agent.token)
        .with_embeddings(opts.with_embeddings)
        .with_time_zone_name(time_zone);
    if let Some(embedder) = embedder {
        config = config.with_embedder(embedder);
    }
    let scheduled = backups.is_some();
    if let Some(backups) = backups {
        tracing::info!(
            backup_dirs = ?backups.dirs,
            keep = backups.keep,
            "backups on"
        );
        config = config.with_backups(backups);
    }
    let clock = config.clock();
    let (router, service, registry) = app_parts(config);
    // The hourly presence sweep of every served vault (#390 req 6).
    presence::spawn_presence_sweeps(registry, clock, presence::SWEEP_EVERY);
    if scheduled {
        // The minute due check (R17). The task is dropped at shutdown, and a
        // running backup's thread is never waited for (req 29).
        spawn_backup_checks(service);
    }
    // Peer addresses key plain HTTP agent presence (#390); every reader of
    // `ConnectInfo` treats it as optional.
    axum::serve(
        listener,
        router.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(shutdown_signal())
    .await
    .context("serve")?;
    tracing::info!("vault server stopped");
    Ok(())
}

/// Logs one WARN naming the `which` ("access", "agent") token file at
/// `path` and its mode when its group or others may read it. Never the
/// token.
fn warn_if_readable_by_others(path: &Path, which: &str) {
    if let Some(mode) = token::readable_by_others(path) {
        tracing::warn!(
            path = %path.display(),
            mode = %format!("{mode:04o}"),
            "the {which} token file is readable by group or others; chmod 600 it"
        );
    }
}

/// Starts the due check of every served vault's server destinations: now,
/// and then one [`BACKUP_CHECK_EVERY`] after each check starts, never sooner
/// and never in a burst after a check that overran (D16, req 29). The task
/// ends when the returned handle is aborted or the runtime is dropped.
#[doc(hidden)]
pub fn spawn_backup_checks(service: Arc<BackupService>) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let mut every_minute = tokio::time::interval(BACKUP_CHECK_EVERY);
        every_minute.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
        loop {
            every_minute.tick().await;
            service.run_due_checks().await;
        }
    })
}

/// The embedder every served vault shares, loaded (downloading the model
/// into `<root>/.memex/models` if needed) before the server binds.
async fn warm_embedder(root: &Path) -> Result<Arc<dyn Embedder>> {
    let embedder = crate::state::build_embedder_in(root);
    let warming = embedder.clone();
    tokio::task::spawn_blocking(move || warming.embed_batch(&["warm up".to_string()]))
        .await
        .context("load the embedding model")?
        .context("load the embedding model")?;
    Ok(embedder)
}

/// `--root` as an absolute, canonical path to an existing directory on a
/// local filesystem (req 8, 30).
fn vault_root(root: &Path, probe: &dyn Fn(&Path) -> std::io::Result<FsInfo>) -> Result<PathBuf> {
    let shown = root.display();
    match std::fs::metadata(root) {
        Ok(meta) if meta.is_dir() => {
            let canonical =
                std::fs::canonicalize(root).with_context(|| format!("resolve --root {shown}"))?;
            fs_guard::check_with(&canonical, probe)?;
            Ok(canonical)
        }
        Ok(_) => Err(InvalidArgument(format!("--root {shown} is not a directory")).into()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            Err(InvalidArgument(format!("--root {shown} does not exist")).into())
        }
        Err(e) => Err(e).with_context(|| format!("read --root {shown}")),
    }
}

/// Resolves on SIGINT (Ctrl-C) or SIGTERM. Shared by the HTTP server and
/// the stdio server (`cli::serve`).
pub(crate) async fn shutdown_signal() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    let term = async {
        match tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
            Ok(mut sig) => {
                sig.recv().await;
            }
            Err(_) => std::future::pending::<()>().await,
        }
    };
    tokio::select! {
        () = ctrl_c => {}
        () = term => {}
    }
}

#[cfg(test)]
mod tests {
    use super::{time_zone_name, BACKUP_CHECK_EVERY};
    use std::ffi::OsString;

    #[test]
    fn the_backup_due_check_runs_every_minute() {
        assert_eq!(BACKUP_CHECK_EVERY.as_secs(), 60);
    }

    #[test]
    fn the_time_zone_name_is_tz_when_it_is_set_and_none_when_unset_empty_or_not_utf8() {
        assert_eq!(
            time_zone_name(Some(OsString::from("America/Denver"))),
            Some("America/Denver".to_string())
        );
        assert_eq!(time_zone_name(None), None, "unset");
        assert_eq!(time_zone_name(Some(OsString::new())), None, "empty");
        #[cfg(unix)]
        {
            use std::os::unix::ffi::OsStringExt;
            assert_eq!(
                time_zone_name(Some(OsString::from_vec(vec![0x66, 0xff, 0x6f]))),
                None,
                "not UTF-8"
            );
        }
    }
}
