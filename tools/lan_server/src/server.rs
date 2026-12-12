use crate::gzip_cache::{self, GzipMaintainer};
use crate::network;
use crate::pages;
use rustls::{ServerConfig, ServerConnection, StreamOwned};
use std::collections::HashMap;
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use time::OffsetDateTime;

pub const SERVER_NAME: &str = "pinyin-game";
const SERVER_HEADER: &str = "PinyinTankServe/2.0";
const TLS_PEEK_TIMEOUT: Duration = Duration::from_secs(10);
const READ_TIMEOUT: Duration = Duration::from_secs(30);
const CLIENT_LOG_LIMIT: usize = 131_072; // 128 KiB
const MAX_HEADER_BYTES: usize = 32 * 1024;

const LOOPBACK_HOSTS: &[&str] = &["127.0.0.1", "localhost", "::1"];
const ALWAYS_DIRECT_PATHS: &[&str] = &[
    "/__ping",
    "/ca.cer",
    "/ca.crt",
    "/setup",
    "/connect",
    "/client-log",
];

// Explicit MIME table, longest suffix first (does not rely on Windows Registry).
const EXT_TYPES: &[(&str, &str)] = &[
    (".worklet.js", "text/javascript; charset=utf-8"),
    (".html", "text/html; charset=utf-8"),
    (".htm", "text/html; charset=utf-8"),
    (".js", "text/javascript; charset=utf-8"),
    (".mjs", "text/javascript; charset=utf-8"),
    (".wasm", "application/wasm"),
    (".pck", "application/octet-stream"),
    (".json", "application/json"),
    (".png", "image/png"),
    (".ogg", "audio/ogg"),
    (".mp3", "audio/mpeg"),
    (".svg", "image/svg+xml"),
    (".ico", "image/x-icon"),
    (".gz", "application/gzip"),
    (".map", "application/json"),
];

pub struct ServerState {
    pub web_dir: PathBuf,
    pub data_dir: PathBuf,
    pub port: u16,
    pub tls_config: Option<Arc<ServerConfig>>,
    pub gzip_maintainer: GzipMaintainer,
    pub access_log: Option<PathBuf>,
    pub log_lock: Mutex<()>,
}

fn guess_mime(path: &Path) -> &'static str {
    let low = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    for (ext, ctype) in EXT_TYPES {
        if low.ends_with(ext) {
            return ctype;
        }
    }
    "application/octet-stream"
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let h1 = (bytes[i + 1] as char).to_digit(16);
            let h2 = (bytes[i + 2] as char).to_digit(16);
            if let (Some(a), Some(b)) = (h1, h2) {
                out.push(((a << 4) | b) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn resolve_safe_web_path(web_dir: &Path, url_path: &str) -> Option<PathBuf> {
    let decoded = percent_decode(url_path);
    if decoded.contains('\0') || decoded.contains('\\') {
        return None;
    }
    let rel = decoded.trim_start_matches('/');
    let mut out = web_dir.to_path_buf();
    for comp in Path::new(rel).components() {
        match comp {
            Component::Normal(seg) => out.push(seg),
            Component::CurDir => {}
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => return None,
        }
    }
    if out.is_dir() {
        out = out.join("index.html");
    }
    if out.is_file() {
        Some(out)
    } else {
        None
    }
}

fn parse_query_param(query: &str, key: &str) -> Option<String> {
    for pair in query.split('&') {
        if let Some((k, v)) = pair.split_once('=') {
            if k == key {
                return Some(percent_decode(v));
            }
        }
    }
    None
}

fn extract_hostname(host_header: &str) -> &str {
    let trimmed = host_header.trim();
    if let Some(rest) = trimmed.strip_prefix('[') {
        if let Some(idx) = rest.find(']') {
            return &rest[..idx];
        }
    }
    match trimmed.rsplit_once(':') {
        Some((h, port_part)) if port_part.chars().all(|c| c.is_ascii_digit()) => h,
        _ => trimmed,
    }
}

fn not_modified(src_mtime: SystemTime, ims_header: Option<&str>) -> bool {
    let Some(ims) = ims_header else {
        return false;
    };
    let Ok(ims_time) = httpdate::parse_http_date(ims.trim()) else {
        return false;
    };
    let src_secs = src_mtime
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let ims_secs = ims_time
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    src_secs <= ims_secs
}

fn timestamp_now() -> String {
    let now = OffsetDateTime::now_utc();
    format!(
        "{:04}-{:02}-{:02} {:02}:{:02}:{:02}Z",
        now.year(),
        u8::from(now.month()),
        now.day(),
        now.hour(),
        now.minute(),
        now.second()
    )
}

fn write_access_log(state: &ServerState, peer: SocketAddr, method: &str, target: &str, status: u16) {
    let Some(log_path) = &state.access_log else {
        return;
    };
    let _guard = state.log_lock.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(parent) = log_path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(log_path) {
        let _ = writeln!(
            f,
            "{} [{}] \"{} {}\" {}",
            peer.ip(),
            timestamp_now(),
            method,
            target,
            status
        );
    }
}

fn write_response_bytes(
    stream: &mut dyn Write,
    status: u16,
    reason: &str,
    extra_headers: &[(&str, String)],
    body: &[u8],
    send_body: bool,
    keep_alive: bool,
) -> io::Result<()> {
    let date = httpdate::fmt_http_date(SystemTime::now());
    let conn = if keep_alive { "keep-alive" } else { "close" };
    let mut head = format!(
        "HTTP/1.1 {status} {reason}\r\nServer: {SERVER_HEADER}\r\nDate: {date}\r\nCache-Control: no-cache\r\nConnection: {conn}\r\nContent-Length: {}\r\n",
        body.len()
    );
    for (k, v) in extra_headers {
        head.push_str(&format!("{k}: {v}\r\n"));
    }
    head.push_str("\r\n");
    stream.write_all(head.as_bytes())?;
    if send_body && !body.is_empty() {
        stream.write_all(body)?;
    }
    stream.flush()
}

fn write_file_response(
    stream: &mut dyn Write,
    src_path: &Path,
    send_path: &Path,
    is_gz: bool,
    ims_header: Option<&str>,
    send_body: bool,
    keep_alive: bool,
) -> io::Result<u16> {
    let src_mtime = gzip_cache::file_mtime(src_path).unwrap_or_else(SystemTime::now);
    let last_mod = httpdate::fmt_http_date(src_mtime);

    if not_modified(src_mtime, ims_header) {
        let mut headers = vec![("Last-Modified", last_mod)];
        if is_gz {
            headers.push(("Vary", "Accept-Encoding".to_string()));
        }
        write_response_bytes(stream, 304, "Not Modified", &headers, &[], false, keep_alive)?;
        return Ok(304);
    }

    let mut file = File::open(send_path)?;
    let len = file.metadata()?.len();
    let date = httpdate::fmt_http_date(SystemTime::now());
    let conn = if keep_alive { "keep-alive" } else { "close" };
    let ctype = guess_mime(src_path);

    let mut head = format!(
        "HTTP/1.1 200 OK\r\nServer: {SERVER_HEADER}\r\nDate: {date}\r\nCache-Control: no-cache\r\nConnection: {conn}\r\nContent-Type: {ctype}\r\nContent-Length: {len}\r\nLast-Modified: {last_mod}\r\n"
    );
    if is_gz {
        head.push_str("Content-Encoding: gzip\r\nVary: Accept-Encoding\r\n");
    }
    head.push_str("\r\n");
    stream.write_all(head.as_bytes())?;

    if send_body {
        let mut buf = [0u8; 64 * 1024];
        loop {
            let n = file.read(&mut buf)?;
            if n == 0 {
                break;
            }
            stream.write_all(&buf[..n])?;
        }
    }
    stream.flush()?;
    Ok(200)
}

fn handle_client_log(
    state: &ServerState,
    peer: SocketAddr,
    body: &[u8],
) {
    if body.is_empty() {
        return;
    }
    let text = String::from_utf8_lossy(body);
    let events: Vec<serde_json::Value> = match serde_json::from_str::<serde_json::Value>(&text) {
        Ok(serde_json::Value::Array(arr)) => arr,
        Ok(obj @ serde_json::Value::Object(_)) => vec![obj],
        _ => vec![serde_json::json!({ "raw": text.chars().take(2000).collect::<String>() })],
    };

    let log_path = state.data_dir.join("client-log.log");
    let _guard = state.log_lock.lock().unwrap_or_else(|e| e.into_inner());
    let _ = fs::create_dir_all(&state.data_dir);
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(&log_path) {
        let ts = timestamp_now();
        for ev in events {
            if ev.is_object() {
                if let Ok(line) = serde_json::to_string(&ev) {
                    let _ = writeln!(f, "{} [{}] {}", peer.ip(), ts, line);
                }
            }
        }
    }
}

fn handle_http_connection<S: Read + Write>(
    stream: S,
    peer: SocketAddr,
    is_tls: bool,
    state: &ServerState,
) {
    let mut reader = BufReader::with_capacity(16 * 1024, stream);

    loop {
        let mut req_line = String::new();
        match reader.read_line(&mut req_line) {
            Ok(0) | Err(_) => return,
            Ok(_) => {}
        }
        let req_line = req_line.trim_end_matches(&['\r', '\n'][..]);
        if req_line.is_empty() {
            continue;
        }

        let mut parts = req_line.split_whitespace();
        let (Some(method), Some(raw_target), Some(version)) =
            (parts.next(), parts.next(), parts.next())
        else {
            let _ = write_response_bytes(
                reader.get_mut(),
                400,
                "Bad Request",
                &[("Content-Type", "text/plain; charset=utf-8".to_string())],
                b"Bad Request",
                true,
                false,
            );
            return;
        };

        let method = method.to_string();
        let raw_target = raw_target.to_string();
        let is_http10 = version.eq_ignore_ascii_case("HTTP/1.0");

        // Parse headers
        let mut headers: HashMap<String, String> = HashMap::new();
        let mut total_hdr_bytes = req_line.len();
        loop {
            let mut line = String::new();
            match reader.read_line(&mut line) {
                Ok(0) | Err(_) => return,
                Ok(n) => {
                    total_hdr_bytes += n;
                    if total_hdr_bytes > MAX_HEADER_BYTES {
                        let _ = write_response_bytes(
                            reader.get_mut(),
                            431,
                            "Request Header Fields Too Large",
                            &[],
                            b"Headers too large",
                            true,
                            false,
                        );
                        return;
                    }
                }
            }
            let trimmed = line.trim_end_matches(&['\r', '\n'][..]);
            if trimmed.is_empty() {
                break;
            }
            if let Some((k, v)) = trimmed.split_once(':') {
                headers.insert(k.trim().to_ascii_lowercase(), v.trim().to_string());
            }
        }

        let conn_hdr = headers
            .get("connection")
            .map(|s| s.to_ascii_lowercase())
            .unwrap_or_default();
        let keep_alive = if is_http10 {
            conn_hdr.contains("keep-alive")
        } else {
            !conn_hdr.contains("close")
        };

        let (path_only, query) = match raw_target.split_once('?') {
            Some((p, q)) => (p, q),
            None => (raw_target.as_str(), ""),
        };

        let is_head = method == "HEAD";

        // POST /client-log
        if method == "POST" {
            let content_len: usize = headers
                .get("content-length")
                .and_then(|v| v.parse::<usize>().ok())
                .unwrap_or(0);
            let to_read = content_len.min(CLIENT_LOG_LIMIT);
            let mut body = vec![0u8; to_read];
            if to_read > 0 && reader.read_exact(&mut body).is_err() {
                return;
            }
            // Drain excess if larger than cap (up to reasonable bound, else close)
            let mut close_after = !keep_alive;
            if content_len > CLIENT_LOG_LIMIT {
                close_after = true;
            }

            if path_only == "/client-log" {
                handle_client_log(state, peer, &body);
                let _ = write_response_bytes(
                    reader.get_mut(),
                    204,
                    "No Content",
                    &[],
                    &[],
                    false,
                    !close_after,
                );
                write_access_log(state, peer, &method, &raw_target, 204);
            } else {
                let _ = write_response_bytes(
                    reader.get_mut(),
                    404,
                    "Not Found",
                    &[("Content-Type", "text/plain; charset=utf-8".to_string())],
                    b"unknown POST target",
                    true,
                    !close_after,
                );
                write_access_log(state, peer, &method, &raw_target, 404);
            }
            if close_after {
                return;
            }
            continue;
        }

        if method != "GET" && method != "HEAD" {
            let _ = write_response_bytes(
                reader.get_mut(),
                405,
                "Method Not Allowed",
                &[("Allow", "GET, HEAD, POST".to_string())],
                b"Method Not Allowed",
                !is_head,
                keep_alive,
            );
            write_access_log(state, peer, &method, &raw_target, 405);
            if !keep_alive {
                return;
            }
            continue;
        }

        // 1) /__ping
        if path_only == "/__ping" {
            let payload = format!(r#"{{"server":"{}","port":{}}}"#, SERVER_NAME, state.port);
            if write_response_bytes(
                reader.get_mut(),
                200,
                "OK",
                &[("Content-Type", "application/json".to_string())],
                payload.as_bytes(),
                !is_head,
                keep_alive,
            )
            .is_err()
            {
                return;
            }
            write_access_log(state, peer, &method, &raw_target, 200);
            if !keep_alive {
                return;
            }
            continue;
        }

        // 2) /ca.cer & /ca.crt
        if path_only == "/ca.cer" || path_only == "/ca.crt" {
            let (filename, download_name) = if path_only == "/ca.cer" {
                ("ca-cert.cer", "pinyin-game-ca.cer")
            } else {
                ("ca-cert.pem", "pinyin-game-ca.crt")
            };
            let cert_path = state.data_dir.join(filename);
            match fs::read(&cert_path) {
                Ok(payload) => {
                    if write_response_bytes(
                        reader.get_mut(),
                        200,
                        "OK",
                        &[
                            ("Content-Type", "application/x-x509-ca-cert".to_string()),
                            (
                                "Content-Disposition",
                                format!(r#"attachment; filename="{download_name}""#),
                            ),
                        ],
                        &payload,
                        !is_head,
                        keep_alive,
                    )
                    .is_err()
                    {
                        return;
                    }
                    write_access_log(state, peer, &method, &raw_target, 200);
                }
                Err(_) => {
                    let _ = write_response_bytes(
                        reader.get_mut(),
                        404,
                        "Not Found",
                        &[("Content-Type", "text/plain; charset=utf-8".to_string())],
                        b"certificate not found",
                        !is_head,
                        keep_alive,
                    );
                    write_access_log(state, peer, &method, &raw_target, 404);
                }
            }
            if !keep_alive {
                return;
            }
            continue;
        }

        // 3) /setup
        if path_only == "/setup" {
            let host = headers
                .get("host")
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| {
                    let info = network::discover_lan_ips();
                    let ip = info
                        .primary
                        .unwrap_or_else(|| "127.0.0.1".to_string());
                    format!("{ip}:{}", state.port)
                });
            let html = pages::render_setup_page(&host, state.tls_config.is_some());
            if write_response_bytes(
                reader.get_mut(),
                200,
                "OK",
                &[("Content-Type", "text/html; charset=utf-8".to_string())],
                html.as_bytes(),
                !is_head,
                keep_alive,
            )
            .is_err()
            {
                return;
            }
            write_access_log(state, peer, &method, &raw_target, 200);
            if !keep_alive {
                return;
            }
            continue;
        }

        // 4) /connect
        if path_only == "/connect" {
            let info = network::discover_lan_ips();
            let mut ordered = Vec::new();
            if let Some(p) = &info.primary {
                ordered.push(p.clone());
            }
            ordered.extend(info.others.clone());
            let selected = parse_query_param(query, "ip");
            let html = pages::render_connect_page(
                &ordered,
                selected.as_deref(),
                state.port,
                state.tls_config.is_some(),
            );
            if write_response_bytes(
                reader.get_mut(),
                200,
                "OK",
                &[("Content-Type", "text/html; charset=utf-8".to_string())],
                html.as_bytes(),
                !is_head,
                keep_alive,
            )
            .is_err()
            {
                return;
            }
            write_access_log(state, peer, &method, &raw_target, 200);
            if !keep_alive {
                return;
            }
            continue;
        }

        // 5) HTTP -> HTTPS 301 redirect for non-loopback hosts when TLS is enabled
        if state.tls_config.is_some() && !is_tls && !ALWAYS_DIRECT_PATHS.contains(&path_only) {
            if let Some(host_hdr) = headers.get("host").filter(|s| !s.trim().is_empty()) {
                let hostname = extract_hostname(host_hdr).to_ascii_lowercase();
                if !LOOPBACK_HOSTS.contains(&hostname.as_str()) {
                    let loc = format!("https://{}{}", host_hdr.trim(), raw_target);
                    if write_response_bytes(
                        reader.get_mut(),
                        301,
                        "Moved Permanently",
                        &[("Location", loc)],
                        &[],
                        false,
                        keep_alive,
                    )
                    .is_err()
                    {
                        return;
                    }
                    write_access_log(state, peer, &method, &raw_target, 301);
                    if !keep_alive {
                        return;
                    }
                    continue;
                }
            }
        }

        // 6) Static web files + gzip negotiation + 304
        let Some(src_path) = resolve_safe_web_path(&state.web_dir, path_only) else {
            let _ = write_response_bytes(
                reader.get_mut(),
                404,
                "Not Found",
                &[("Content-Type", "text/plain; charset=utf-8".to_string())],
                b"File not found",
                !is_head,
                keep_alive,
            );
            write_access_log(state, peer, &method, &raw_target, 404);
            if !keep_alive {
                return;
            }
            continue;
        };

        let accept_enc = headers
            .get("accept-encoding")
            .map(|s| s.to_ascii_lowercase())
            .unwrap_or_default();
        let gz_path = gzip_cache::gz_path_for(&src_path);
        let (send_path, is_gz) = if accept_enc.contains("gzip")
            && gzip_cache::is_gz_fresh(&src_path, &gz_path)
        {
            (gz_path, true)
        } else {
            if gzip_cache::in_gzip_set(&src_path) {
                state.gzip_maintainer.schedule(&src_path);
            }
            (src_path.clone(), false)
        };

        let ims = headers.get("if-modified-since").map(|s| s.as_str());
        match write_file_response(
            reader.get_mut(),
            &src_path,
            &send_path,
            is_gz,
            ims,
            !is_head,
            keep_alive,
        ) {
            Ok(code) => write_access_log(state, peer, &method, &raw_target, code),
            Err(_) => return,
        }

        if !keep_alive {
            return;
        }
    }
}

fn handle_connection(stream: TcpStream, peer: SocketAddr, state: Arc<ServerState>) {
    let _ = stream.set_nodelay(true);
    let mut is_tls = false;

    if let Some(tls_cfg) = &state.tls_config {
        let _ = stream.set_read_timeout(Some(TLS_PEEK_TIMEOUT));
        let mut first = [0u8; 1];
        if let Ok(1) = stream.peek(&mut first) {
            if first[0] == 0x16 {
                is_tls = true;
            }
        }
        let _ = stream.set_read_timeout(Some(READ_TIMEOUT));
        if is_tls {
            match ServerConnection::new(tls_cfg.clone()) {
                Ok(conn) => {
                    let tls_stream = StreamOwned::new(conn, stream);
                    handle_http_connection(tls_stream, peer, true, &state);
                }
                Err(err) => {
                    eprintln!("  [tls] 初始化握手失败 ({peer}): {err}");
                }
            }
            return;
        }
    }

    let _ = stream.set_read_timeout(Some(READ_TIMEOUT));
    handle_http_connection(stream, peer, false, &state);
}

/// Bind TCP listener on `bind:port` (non-blocking so shutdown flag is responsive).
pub fn bind_listener(bind: &str, port: u16) -> io::Result<TcpListener> {
    let listener = TcpListener::bind((bind, port))?;
    listener.set_nonblocking(true)?;
    Ok(listener)
}

/// Serve HTTP + HTTPS on an already-bound listener until `shutdown` becomes true.
pub fn serve_listener(
    listener: TcpListener,
    state: Arc<ServerState>,
    shutdown: Arc<AtomicBool>,
) {
    while !shutdown.load(Ordering::Relaxed) {
        match listener.accept() {
            Ok((stream, peer)) => {
                let _ = stream.set_nonblocking(false);
                let st = state.clone();
                let _ = thread::Builder::new()
                    .name("http-worker".to_string())
                    .spawn(move || handle_connection(stream, peer, st));
            }
            Err(err) if err.kind() == io::ErrorKind::WouldBlock => {
                thread::sleep(Duration::from_millis(50));
            }
            Err(_) => {
                thread::sleep(Duration::from_millis(50));
            }
        }
    }
}

/// Probe `127.0.0.1:<port>/__ping` to check whether our own server is already running.
pub fn probe_own_service(port: u16) -> bool {
    let Ok(mut stream) =
        TcpStream::connect_timeout(&SocketAddr::from(([127, 0, 0, 1], port)), Duration::from_secs(2))
    else {
        return false;
    };
    let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));
    let req = format!(
        "GET /__ping HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"
    );
    if stream.write_all(req.as_bytes()).is_err() {
        return false;
    }
    let mut resp = String::new();
    let _ = stream.read_to_string(&mut resp);
    resp.contains("\"server\"") && resp.contains(SERVER_NAME)
}

pub enum PortStatus {
    Free,
    OwnService,
    OccupiedByOther,
}

pub fn check_port_ahead(port: u16) -> PortStatus {
    match TcpStream::connect_timeout(
        &SocketAddr::from(([127, 0, 0, 1], port)),
        Duration::from_millis(700),
    ) {
        Err(_) => PortStatus::Free,
        Ok(_) => {
            if probe_own_service(port) {
                PortStatus::OwnService
            } else {
                PortStatus::OccupiedByOther
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mime_types_prefer_longest_suffix() {
        assert_eq!(
            guess_mime(Path::new("index.audio.worklet.js")),
            "text/javascript; charset=utf-8"
        );
        assert_eq!(guess_mime(Path::new("index.wasm")), "application/wasm");
        assert_eq!(
            guess_mime(Path::new("index.pck")),
            "application/octet-stream"
        );
        assert_eq!(
            guess_mime(Path::new("index.html")),
            "text/html; charset=utf-8"
        );
    }

    #[test]
    fn rejects_path_traversal_outside_web_dir() {
        let dir = std::env::temp_dir().join(format!("pinyin_web_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("index.html"), b"ok").unwrap();

        assert!(resolve_safe_web_path(&dir, "/").is_some());
        assert!(resolve_safe_web_path(&dir, "/index.html").is_some());
        assert!(resolve_safe_web_path(&dir, "/../secret.txt").is_none());
        assert!(resolve_safe_web_path(&dir, "/%2e%2e/secret.txt").is_none());
        assert!(resolve_safe_web_path(&dir, "/..\\secret.txt").is_none());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn extracts_hostnames_properly() {
        assert_eq!(extract_hostname("192.168.1.3:8787"), "192.168.1.3");
        assert_eq!(extract_hostname("localhost:8787"), "localhost");
        assert_eq!(extract_hostname("[::1]:8787"), "::1");
        assert_eq!(extract_hostname("127.0.0.1"), "127.0.0.1");
    }
}
