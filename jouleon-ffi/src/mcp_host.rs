//! State of the MCP HTTP server that the desktop app hosts (strategy §8: the agent sees the
//! same project as the user). The server itself, its thread and its runtime live in
//! `jouleon-mcp` ([`jouleon_mcp::spawn_http`]); this module only keeps the one running
//! instance and the app's open project between bridge calls.
//!
//! The web demo (`wasm32`, v2.5.0) has no sockets: there every call reports that the server is
//! only available in the desktop app.

#[cfg(not(target_arch = "wasm32"))]
pub(crate) use native::*;
#[cfg(target_arch = "wasm32")]
pub(crate) use web::*;

#[cfg(not(target_arch = "wasm32"))]
mod native {
    use std::net::{Ipv4Addr, SocketAddr};
    use std::sync::{Mutex, OnceLock, PoisonError};

    use jouleon_mcp::http::HttpServer;
    use jouleon_mcp::{CurrentProject, JouleonServer};

    use crate::api::McpServerInfo;

    /// Default port of the app's MCP server (same as `jouleon mcp --http`).
    pub(crate) const DEFAULT_PORT: u16 = jouleon_mcp::http::DEFAULT_PORT;

    /// The running server and its token, if any.
    static SERVER: Mutex<Option<(HttpServer, String)>> = Mutex::new(None);

    /// The project open in the app, shared with every server started by [`start`].
    fn current() -> &'static CurrentProject {
        static CURRENT: OnceLock<CurrentProject> = OnceLock::new();
        CURRENT.get_or_init(CurrentProject::new)
    }

    fn info((server, token): &(HttpServer, String)) -> McpServerInfo {
        McpServerInfo {
            port: server.local_addr().port(),
            url: server.url(),
            token: token.clone(),
        }
    }

    /// Starts the server on `127.0.0.1:port` (0: a free port) with `token` (`None`: a new
    /// random one); a running server is stopped first.
    pub(crate) fn start(port: u16, token: Option<String>) -> Result<McpServerInfo, String> {
        let token = match token.filter(|t| !t.is_empty()) {
            Some(t) => {
                jouleon_mcp::validate_token(&t)?;
                t
            }
            None => jouleon_mcp::generate_token()
                .map_err(|e| format!("cannot create the MCP token: {e}"))?,
        };
        let mut slot = SERVER.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some((old, _)) = slot.take() {
            old.stop();
        }
        let server = JouleonServer::new().with_current_project(current().clone());
        let addr = SocketAddr::from((Ipv4Addr::LOCALHOST, port));
        let handle = jouleon_mcp::spawn_http_auth(server, addr, Some(token.clone()))
            .map_err(|e| format!("cannot start the MCP server on {addr}: {e}"))?;
        let running = (handle, token);
        let started = info(&running);
        *slot = Some(running);
        Ok(started)
    }

    /// Stops the running server; does nothing if none runs.
    pub(crate) fn stop() {
        let old = SERVER.lock().unwrap_or_else(PoisonError::into_inner).take();
        if let Some((old, _)) = old {
            old.stop();
        }
    }

    /// The running server, if any.
    pub(crate) fn running() -> Option<McpServerInfo> {
        SERVER
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .as_ref()
            .map(info)
    }

    /// Replaces the app's open project (`None`: none open).
    pub(crate) fn set_current_project(json: Option<String>) -> Result<(), String> {
        current().set(json)
    }
}

#[cfg(target_arch = "wasm32")]
mod web {
    use crate::api::McpServerInfo;

    /// Same value as `jouleon_mcp::http::DEFAULT_PORT` (the crate is not linked into the web
    /// build); only shown, never bound.
    pub(crate) const DEFAULT_PORT: u16 = 8765;

    const UNAVAILABLE: &str = "the MCP server is only available in the desktop app";

    pub(crate) fn start(_port: u16, _token: Option<String>) -> Result<McpServerInfo, String> {
        Err(UNAVAILABLE.into())
    }

    pub(crate) fn stop() {}

    pub(crate) fn running() -> Option<McpServerInfo> {
        None
    }

    pub(crate) fn set_current_project(_json: Option<String>) -> Result<(), String> {
        Ok(())
    }
}
