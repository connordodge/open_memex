//! The one bearer-token layer over the whole router (D7).
//!
//! The token is read only from `Authorization: Bearer <token>` (the scheme is
//! case-insensitive), never from a query string, a cookie or another header,
//! and is compared with `subtle::ConstantTimeEq`, the only token comparison
//! in the server. There is no Host or Origin check and no CORS.
//!
//! The access token opens every route. The agent token (Spec #197 R61, D12),
//! when the server has one, opens only two route templates:
//! `/vaults/{name}/mcp` (any method) and `/vaults/{name}/api/v1/info` (GET
//! only). The check is on the route template the router matched, so a
//! prefix, a trailing slash, a percent-encoded or a `..` path never reaches
//! an allowed route; a request no route matched (the fallback) is refused
//! too, with 403 `agent_token_not_allowed`. Any other token is 401.

use std::sync::Arc;

use axum::extract::{MatchedPath, Request, State};
use axum::http::header::AUTHORIZATION;
use axum::http::{HeaderMap, Method};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use subtle::ConstantTimeEq;

use super::error::ApiError;

/// A token the layer accepts. No `Debug`, so it can't be logged.
#[derive(Clone)]
pub struct AccessToken(Arc<[u8]>);

impl AccessToken {
    pub fn new(token: &str) -> Self {
        Self(Arc::from(token.as_bytes()))
    }

    /// Whether `presented` is this token, in time independent of where they
    /// differ.
    fn matches(&self, presented: &[u8]) -> bool {
        bool::from(self.0.as_ref().ct_eq(presented))
    }
}

/// The tokens the layer accepts: the access token, and the agent token when
/// the server has one. No `Debug`, so neither can be logged.
#[derive(Clone)]
pub struct Tokens {
    access: AccessToken,
    agent: Option<AccessToken>,
}

impl Tokens {
    /// Accepts `access` everywhere and `agent`, if any, on the agent
    /// allow-list only.
    pub fn new(access: &str, agent: Option<&str>) -> Self {
        Self {
            access: AccessToken::new(access),
            agent: agent.map(AccessToken::new),
        }
    }
}

/// The route template `/vaults/{name}/mcp`, open to the agent token for
/// every method.
const AGENT_MCP: &str = "/vaults/{name}/mcp";

/// The route template `/vaults/{name}/api/v1/info`, open to the agent token
/// for GET.
const AGENT_VAULT_INFO: &str = "/vaults/{name}/api/v1/info";

/// Middleware: runs `next` only for a request carrying the access token, or
/// the agent token on a route the agent token may use. A request with the
/// agent token elsewhere is 403 `agent_token_not_allowed`; anything else is
/// 401 `unauthorized`. Neither reads the request's body.
pub async fn require_token(State(tokens): State<Tokens>, req: Request, next: Next) -> Response {
    let (is_access, is_agent) = match bearer_credentials(req.headers()) {
        // Both comparisons run, whichever token was presented.
        Some(presented) => {
            let is_access = tokens.access.matches(presented);
            let is_agent = tokens
                .agent
                .as_ref()
                .is_some_and(|agent| agent.matches(presented));
            (is_access, is_agent)
        }
        None => (false, false),
    };
    if is_access {
        next.run(req).await
    } else if is_agent {
        if agent_may_use(&req) {
            next.run(req).await
        } else {
            agent_token_not_allowed().into_response()
        }
    } else {
        unauthorized().into_response()
    }
}

/// Whether the agent token may use the route `req` matched: exactly the
/// [`AGENT_MCP`] template, or the [`AGENT_VAULT_INFO`] template with GET
/// (not HEAD). A request no route matched has no [`MatchedPath`].
fn agent_may_use(req: &Request) -> bool {
    let matched = req.extensions().get::<MatchedPath>();
    match matched.map(MatchedPath::as_str) {
        Some(AGENT_MCP) => true,
        Some(AGENT_VAULT_INFO) => req.method() == Method::GET,
        _ => false,
    }
}

/// The credentials of the request's single `Authorization: Bearer` header.
fn bearer_credentials(headers: &HeaderMap) -> Option<&[u8]> {
    let mut values = headers.get_all(AUTHORIZATION).iter();
    let value = values.next()?;
    if values.next().is_some() {
        return None;
    }
    let value = value.as_bytes();
    let space = value.iter().position(|b| *b == b' ')?;
    let (scheme, rest) = value.split_at(space);
    if !scheme.eq_ignore_ascii_case(b"bearer") {
        return None;
    }
    let credentials = rest.trim_ascii();
    (!credentials.is_empty()).then_some(credentials)
}

/// The 401 body. It never echoes what the request presented.
fn unauthorized() -> ApiError {
    ApiError::new(
        "unauthorized",
        "missing or wrong access token; send Authorization: Bearer <token>",
    )
}

/// The 403 body for the agent token off its allow-list (R61). It never
/// echoes what the request presented.
fn agent_token_not_allowed() -> ApiError {
    ApiError::new(
        "agent_token_not_allowed",
        "the agent token is not accepted on this route; send the access token",
    )
}
