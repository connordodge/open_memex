//! `GET` and `POST /vaults/{name}/api/v1/backup` (Spec #315 req 28;
//! architecture D17), and the server destinations: `GET` and `PUT
//! …/backup/destinations`, `POST …/backup/destinations/{destination_id}/run`
//! (Spec #197 R51-R54; ruling D9). The server's [`BackupService`] and
//! [`backup_settings`] do the work; these handlers only pass them the served
//! vault's folder.

use std::sync::Arc;

use axum::http::StatusCode;
use axum::routing::{get, post};
use axum::{Extension, Json, Router};
use serde::Deserialize;
use serde_json::Value;

use crate::server::backup::BackupService;
use crate::server::backup_settings::{self, PutLocks, PutRequest};
use crate::server::error::{ApiError, ApiJson, ApiPath};
use crate::server::registry::ServedVault;
use crate::server::request_clock::BaseClock;

/// The backup routes, nested under `/vaults/{name}/api/v1`, with one
/// [`PutLocks`] for this router's vaults.
pub fn router() -> Router {
    Router::new()
        .route("/backup", get(status).post(start))
        .route(
            "/backup/destinations",
            get(destinations).put(put_destinations),
        )
        .route(
            "/backup/destinations/{destination_id}/run",
            post(run_destination),
        )
        .layer(Extension(Arc::new(PutLocks::default())))
}

/// `GET …/backup`: the vault's backup status (D17 keys, exactly).
async fn status(
    Extension(service): Extension<Arc<BackupService>>,
    ServedVault(entry): ServedVault,
) -> Json<Value> {
    Json(service.status(entry.state.vault_path.clone()).await)
}

/// `POST …/backup`: 202 with the GET body and `in_progress` true, without
/// waiting for the backup. 409 `backup_in_progress`,
/// `backups_not_configured` or `backup_location_missing`; 500 `internal`
/// when the backup settings file is invalid (D31).
async fn start(
    Extension(service): Extension<Arc<BackupService>>,
    ServedVault(entry): ServedVault,
) -> Result<(StatusCode, Json<Value>), ApiError> {
    let body = service.start(entry.state.vault_path.clone()).await?;
    Ok((StatusCode::ACCEPTED, Json(body)))
}

/// `GET …/backup/destinations`: the vault's server destinations (R51).
async fn destinations(
    Extension(service): Extension<Arc<BackupService>>,
    Extension(BaseClock(clock)): Extension<BaseClock>,
    ServedVault(entry): ServedVault,
) -> Result<Json<Value>, ApiError> {
    let vault = entry.state.vault_path.clone();
    drop(entry);
    Ok(Json(backup_settings::body(&service, &clock, &vault).await?))
}

/// `PUT …/backup/destinations`: saves the whole list (R53) and answers the
/// new GET body.
async fn put_destinations(
    Extension(service): Extension<Arc<BackupService>>,
    Extension(locks): Extension<Arc<PutLocks>>,
    Extension(BaseClock(clock)): Extension<BaseClock>,
    ServedVault(entry): ServedVault,
    ApiJson(request): ApiJson<PutRequest>,
) -> Result<Json<Value>, ApiError> {
    let vault = entry.state.vault_path.clone();
    drop(entry);
    Ok(Json(
        backup_settings::put(&service, &locks, &clock, &vault, request).await?,
    ))
}

/// The `{destination_id}` of a run route.
#[derive(Deserialize)]
struct RunPath {
    destination_id: String,
}

/// `POST …/backup/destinations/{destination_id}/run`: 202 with the GET
/// body, that destination `in_progress`, without waiting for the backup
/// (R54).
async fn run_destination(
    Extension(service): Extension<Arc<BackupService>>,
    Extension(BaseClock(clock)): Extension<BaseClock>,
    ServedVault(entry): ServedVault,
    ApiPath(RunPath { destination_id }): ApiPath<RunPath>,
) -> Result<(StatusCode, Json<Value>), ApiError> {
    let vault = entry.state.vault_path.clone();
    drop(entry);
    let body = backup_settings::run(&service, &clock, &vault, &destination_id).await?;
    Ok((StatusCode::ACCEPTED, Json(body)))
}
