//! The backup download route, nested under `/vaults/{name}/api/v1`
//! (Spec #197 R55; ruling D10). It serves nothing yet.

use axum::Router;

/// The backup download routes, nested under `/vaults/{name}/api/v1`.
pub fn router() -> Router {
    Router::new()
}
