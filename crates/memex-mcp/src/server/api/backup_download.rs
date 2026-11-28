//! The backup download route, nested under `/vaults/{name}/api/v1`
//! (Spec #197 R55; ruling D10). [`crate::server::backup_download`] does the
//! work; this handler only passes it the served vault's folder.

use std::sync::Arc;

use axum::response::Response;
use axum::routing::get;
use axum::{Extension, Router};
use serde::Deserialize;

use crate::server::backup::BackupService;
use crate::server::backup_download;
use crate::server::error::{ApiError, ApiQuery};
use crate::server::registry::{Registry, ServedVault};

/// The backup download routes, nested under `/vaults/{name}/api/v1`.
pub fn router() -> Router {
    Router::new().route("/backup/download", get(download))
}

/// The query of `GET …/backup/download`.
#[derive(Deserialize)]
struct DownloadQuery {
    /// [`backup_download::IF_CHANGED_FROM_QUERY`].
    if_changed_from: Option<String>,
}

/// `GET …/backup/download[?if_changed_from=<fp>]`: the vault's backup zip,
/// or 204 when its fingerprint is `if_changed_from`.
async fn download(
    Extension(service): Extension<Arc<BackupService>>,
    Extension(registry): Extension<Arc<Registry>>,
    ServedVault(entry): ServedVault,
    ApiQuery(query): ApiQuery<DownloadQuery>,
) -> Result<Response, ApiError> {
    backup_download::download(
        &service,
        registry.root(),
        entry.state.vault_path.clone(),
        query.if_changed_from,
    )
    .await
}
