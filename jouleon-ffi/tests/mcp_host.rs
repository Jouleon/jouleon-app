//! The MCP server hosted by the app, through the same bridge functions the app calls
//! (`mcp_start`, `mcp_set_current_project`, `mcp_stop`), checked with a minimal HTTP/1.1 client
//! on std sockets, as an MCP client such as Claude Code talks to it.
//!
//! One test function: the server is process-wide state of the bridge.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpStream;
use std::time::Duration;

use jouleon_ffi::api::{
    mcp_default_port, mcp_set_current_project, mcp_start, mcp_status, mcp_stop, project_new,
    project_to_json, Topology,
};
use serde_json::{json, Value};

const PROTOCOL: &str = "2025-06-18";

/// Bearer token sent by [`post`] (the one of the running server; empty: no header).
static TOKEN: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());

struct Reply {
    status: u16,
    session: Option<String>,
    message: Option<Value>,
}

/// First JSON-RPC message with an `id` in a JSON or SSE body.
fn message(body: &str) -> Option<Value> {
    if let Ok(v) = serde_json::from_str::<Value>(body.trim()) {
        return Some(v);
    }
    body.lines()
        .filter_map(|l| l.strip_prefix("data:"))
        .filter_map(|d| serde_json::from_str::<Value>(d.trim()).ok())
        .find(|m| m.get("id").is_some())
}

/// POSTs one JSON-RPC message to `/mcp` on a fresh connection.
fn post(port: u16, session: Option<&str>, msg: &Value) -> Reply {
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
    let body = msg.to_string();
    let mut req = format!(
        "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAccept: application/json, \
         text/event-stream\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\
         Connection: close\r\n",
        body.len()
    );
    let token = TOKEN.lock().unwrap().clone();
    if !token.is_empty() {
        req.push_str(&format!("Authorization: Bearer {token}\r\n"));
    }
    if let Some(id) = session {
        req.push_str(&format!(
            "Mcp-Session-Id: {id}\r\nMcp-Protocol-Version: {PROTOCOL}\r\n"
        ));
    }
    req.push_str("\r\n");
    req.push_str(&body);
    s.write_all(req.as_bytes()).unwrap();

    let mut r = BufReader::new(s);
    let mut line = String::new();
    r.read_line(&mut line).unwrap();
    let status: u16 = line.split_whitespace().nth(1).unwrap().parse().unwrap();
    let (mut session, mut chunked, mut length) = (None, false, None);
    loop {
        line.clear();
        r.read_line(&mut line).unwrap();
        let l = line.trim_end();
        if l.is_empty() {
            break;
        }
        let (k, v) = l.split_once(':').unwrap();
        let (k, v) = (k.to_ascii_lowercase(), v.trim().to_string());
        match k.as_str() {
            "mcp-session-id" => session = Some(v),
            "transfer-encoding" => chunked = v.eq_ignore_ascii_case("chunked"),
            "content-length" => length = Some(v.parse::<usize>().unwrap()),
            _ => {}
        }
    }
    let mut text = String::new();
    if chunked {
        // An SSE stream may stay open after the response event: stop at the first message.
        loop {
            line.clear();
            r.read_line(&mut line).unwrap();
            let n = usize::from_str_radix(line.trim(), 16).unwrap();
            if n == 0 {
                break;
            }
            let mut buf = vec![0; n + 2];
            r.read_exact(&mut buf).unwrap();
            text.push_str(std::str::from_utf8(&buf[..n]).unwrap());
            if text.contains("\n\n") && message(&text).is_some() {
                break;
            }
        }
    } else {
        let mut buf = vec![0; length.unwrap_or(0)];
        r.read_exact(&mut buf).unwrap();
        text = String::from_utf8(buf).unwrap();
    }
    Reply {
        status,
        session,
        message: message(&text),
    }
}

/// initialize + notifications/initialized; returns the session id.
fn open_session(port: u16) -> String {
    let init = post(
        port,
        None,
        &json!({ "jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": PROTOCOL, "capabilities": {},
            "clientInfo": { "name": "jouleon-ffi-test", "version": "0" } } }),
    );
    assert_eq!(init.status, 200);
    let id = init.session.expect("no Mcp-Session-Id");
    let n = post(
        port,
        Some(&id),
        &json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }),
    );
    assert_eq!(n.status, 202);
    id
}

fn read(port: u16, session: &str, id: i64, uri: &str) -> Value {
    let r = post(
        port,
        Some(session),
        &json!({ "jsonrpc": "2.0", "id": id, "method": "resources/read",
                 "params": { "uri": uri } }),
    );
    assert_eq!(r.status, 200);
    r.message.expect("no JSON-RPC message")
}

fn text(m: &Value) -> &str {
    m["result"]["contents"][0]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("{m}"))
}

#[test]
fn app_project_is_served_over_http_until_stopped() {
    assert_eq!(mcp_default_port(), 8765);
    assert_eq!(mcp_status(), None, "the server must be off until started");

    // The app passes its stored token; requests without it are refused (#214).
    assert!(mcp_start(0, Some("short".into())).is_err());
    let info = mcp_start(0, Some("stored-token-0123456789".into())).unwrap();
    assert_ne!(info.port, 0);
    assert_eq!(info.url, format!("http://127.0.0.1:{}/mcp", info.port));
    assert_eq!(info.token, "stored-token-0123456789");
    assert_eq!(mcp_status(), Some(info.clone()));
    let init = json!({ "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": { "protocolVersion": PROTOCOL, "capabilities": {},
                    "clientInfo": { "name": "t", "version": "0" } } });
    assert_eq!(post(info.port, None, &init).status, 401);
    *TOKEN.lock().unwrap() = info.token.clone();
    let session = open_session(info.port);

    // No project handed over yet.
    let m = read(info.port, &session, 2, "jouleon://project/current");
    assert_eq!(m["error"]["code"], -32002, "{m}");

    // The project as the app sends it: project_to_json of the editor's DTO.
    let project = project_to_json(project_new(Topology::Buck)).unwrap();
    mcp_set_current_project(Some(project.clone())).unwrap();
    let m = read(info.port, &session, 3, "jouleon://project/current");
    assert_eq!(text(&m), project);

    // Its result is the evaluate_project tool result (no calculation in the bridge).
    let m = read(info.port, &session, 4, "jouleon://project/current/result");
    let result: Value = serde_json::from_str(text(&m)).unwrap();
    let project_value: Value = serde_json::from_str(&project).unwrap();
    let expected =
        jouleon_ai::tools::call("evaluate_project", &json!({ "project": project_value })).unwrap();
    assert_eq!(result, expected);

    // An edit in the app replaces it; invalid JSON is refused and keeps the last project.
    let edited = project_to_json(project_new(Topology::HalfBridge)).unwrap();
    mcp_set_current_project(Some(edited.clone())).unwrap();
    assert!(mcp_set_current_project(Some("{".into())).is_err());
    let m = read(info.port, &session, 5, "jouleon://project/current");
    assert_eq!(text(&m), edited);

    // Closing the project removes it.
    mcp_set_current_project(None).unwrap();
    let m = read(info.port, &session, 6, "jouleon://project/current");
    assert_eq!(m["error"]["code"], -32002, "{m}");

    // Restart on another port keeps the slot; stop closes the port.
    mcp_set_current_project(Some(project.clone())).unwrap();
    // Without a stored token the server creates a new one.
    let again = mcp_start(0, None).unwrap();
    assert_eq!(again.token.len(), 64);
    assert_ne!(again.token, info.token);
    *TOKEN.lock().unwrap() = again.token.clone();
    let session = open_session(again.port);
    let m = read(again.port, &session, 7, "jouleon://project/current");
    assert_eq!(text(&m), project);
    mcp_stop();
    assert_eq!(mcp_status(), None);
    assert!(TcpStream::connect(("127.0.0.1", again.port)).is_err());
    mcp_stop(); // stopping twice is fine
}
