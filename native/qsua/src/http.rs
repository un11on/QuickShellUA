use serde::Deserialize;
use serde_json::json;
use std::collections::HashMap;
use std::error::Error;
use std::fs::{self, File};
use std::io::{self, BufRead, BufReader, Read, Write};
use std::path::Path;
use std::process;
use std::time::Duration;

const DEFAULT_UA: &str = "QuickShellUA/1.6";

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct StdinRequestSpec {
    #[serde(default = "default_get")]
    method: String,
    url: String,
    #[serde(default)]
    headers: HashMap<String, String>,
    #[serde(default)]
    query: HashMap<String, String>,
    #[serde(default)]
    body: Option<String>,
    #[serde(default = "default_timeout")]
    timeout: u64,
    #[serde(default = "default_connect_timeout")]
    connect_timeout: u64,
}

fn default_get() -> String {
    "GET".to_string()
}

fn default_timeout() -> u64 {
    15
}

fn default_connect_timeout() -> u64 {
    15
}

fn build_agent(connect_sec: u64, read_sec: u64) -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(connect_sec.max(1)))
        .timeout_read(Duration::from_secs(read_sec.max(1)))
        .timeout_write(Duration::from_secs(15))
        .user_agent(DEFAULT_UA)
        .build()
}

fn is_timeout_error(err: &ureq::Error) -> bool {
    if let ureq::Error::Transport(t) = err {
        if let Some(io_err) = t.source().and_then(|s| s.downcast_ref::<io::Error>()) {
            return matches!(
                io_err.kind(),
                io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock
            );
        }
        let msg = t.to_string().to_lowercase();
        return msg.contains("timed out") || msg.contains("timeout");
    }
    false
}

fn read_stdin_spec() -> Result<StdinRequestSpec, String> {
    let mut raw = String::new();
    let stdin = io::stdin();
    let mut locked = stdin.lock();
    locked
        .read_line(&mut raw)
        .map_err(|e| format!("failed to read stdin: {e}"))?;
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("empty stdin JSON".to_string());
    }
    serde_json::from_str::<StdinRequestSpec>(trimmed)
        .map_err(|e| format!("invalid stdin JSON: {e}"))
}

fn emit_json(val: &serde_json::Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{val}");
    let _ = out.flush();
}

fn cmd_get(args: &[String]) -> i32 {
    let mut url = String::new();
    let mut headers: Vec<(String, String)> = Vec::new();
    let mut queries: Vec<(String, String)> = Vec::new();
    let mut timeout_sec: u64 = 15;
    let mut output_path: Option<String> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "-H" | "--header" => {
                if let Some(val) = args.get(i + 1) {
                    if let Some((k, v)) = val.split_once(':') {
                        headers.push((k.trim().to_string(), v.trim().to_string()));
                    }
                    i += 2;
                    continue;
                }
            }
            "-q" | "--query" => {
                if let Some(val) = args.get(i + 1) {
                    if let Some((k, v)) = val.split_once('=') {
                        queries.push((k.to_string(), v.to_string()));
                    }
                    i += 2;
                    continue;
                }
            }
            "-t" | "--timeout" => {
                if let Some(val) = args.get(i + 1) {
                    if let Ok(n) = val.parse::<u64>() {
                        timeout_sec = n.max(1);
                    }
                    i += 2;
                    continue;
                }
            }
            "-o" | "--output" => {
                if let Some(val) = args.get(i + 1) {
                    output_path = Some(val.clone());
                    i += 2;
                    continue;
                }
            }
            other if !other.starts_with('-') && url.is_empty() => {
                url = other.to_string();
            }
            _ => {}
        }
        i += 1;
    }

    if url.is_empty() {
        eprintln!("qsua http get: missing URL");
        return 2;
    }

    let agent = build_agent(timeout_sec.min(15), timeout_sec);
    let mut req = agent.get(&url);
    for (k, v) in &headers {
        req = req.set(k, v);
    }
    for (k, v) in &queries {
        req = req.query(k, v);
    }

    match req.call() {
        Ok(resp) => {
            if let Some(dest) = output_path {
                let dest_path = Path::new(&dest);
                if let Some(parent) = dest_path.parent() {
                    if !parent.as_os_str().is_empty() {
                        if let Err(e) = fs::create_dir_all(parent) {
                            eprintln!("qsua http get: mkdir failed: {e}");
                            return 1;
                        }
                    }
                }
                let tmp_path = dest_path.with_extension(format!("tmp.{}", process::id()));
                let mut reader = resp.into_reader();
                let write_res = (|| -> io::Result<()> {
                    let mut f = File::create(&tmp_path)?;
                    io::copy(&mut reader, &mut f)?;
                    f.flush()?;
                    Ok(())
                })();
                if let Err(e) = write_res {
                    let _ = fs::remove_file(&tmp_path);
                    eprintln!("qsua http get: write failed: {e}");
                    return 1;
                }
                if let Err(e) = fs::rename(&tmp_path, dest_path) {
                    let _ = fs::remove_file(&tmp_path);
                    eprintln!("qsua http get: rename failed: {e}");
                    return 1;
                }
                0
            } else {
                let mut reader = resp.into_reader();
                let mut out = io::stdout().lock();
                if let Err(e) = io::copy(&mut reader, &mut out) {
                    eprintln!("qsua http get: stdout write failed: {e}");
                    return 1;
                }
                let _ = out.flush();
                0
            }
        }
        Err(ureq::Error::Status(code, _)) => {
            eprintln!("HTTP {code}");
            22
        }
        Err(e) => {
            let timed_out = is_timeout_error(&e);
            eprintln!("{e}");
            if timed_out { 28 } else { 1 }
        }
    }
}

fn cmd_post(args: &[String]) -> i32 {
    let mut url = String::new();
    let mut headers: Vec<(String, String)> = Vec::new();
    let mut timeout_sec: u64 = 30;
    let mut body: Option<String> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "-H" | "--header" => {
                if let Some(val) = args.get(i + 1) {
                    if let Some((k, v)) = val.split_once(':') {
                        headers.push((k.trim().to_string(), v.trim().to_string()));
                    }
                    i += 2;
                    continue;
                }
            }
            "-t" | "--timeout" => {
                if let Some(val) = args.get(i + 1) {
                    if let Ok(n) = val.parse::<u64>() {
                        timeout_sec = n.max(1);
                    }
                    i += 2;
                    continue;
                }
            }
            "-d" | "--body" => {
                if let Some(val) = args.get(i + 1) {
                    body = Some(val.clone());
                    i += 2;
                    continue;
                }
            }
            other if !other.starts_with('-') && url.is_empty() => {
                url = other.to_string();
            }
            _ => {}
        }
        i += 1;
    }

    if url.is_empty() {
        eprintln!("qsua http post: missing URL");
        return 2;
    }

    let payload = match body {
        Some(b) => b,
        None => {
            let mut buf = String::new();
            let _ = io::stdin().read_to_string(&mut buf);
            buf
        }
    };

    let agent = build_agent(timeout_sec.min(15), timeout_sec);
    let mut req = agent.post(&url);
    for (k, v) in &headers {
        req = req.set(k, v);
    }

    match req.send_string(&payload) {
        Ok(resp) => {
            let mut reader = resp.into_reader();
            let mut out = io::stdout().lock();
            if let Err(e) = io::copy(&mut reader, &mut out) {
                eprintln!("qsua http post: stdout write failed: {e}");
                return 1;
            }
            let _ = out.flush();
            0
        }
        Err(ureq::Error::Status(code, resp)) => {
            let err_body = resp.into_string().unwrap_or_default();
            if !err_body.is_empty() {
                eprintln!("{err_body}");
            } else {
                eprintln!("HTTP {code}");
            }
            22
        }
        Err(e) => {
            let timed_out = is_timeout_error(&e);
            eprintln!("{e}");
            if timed_out { 28 } else { 1 }
        }
    }
}

fn cmd_request() -> i32 {
    let spec = match read_stdin_spec() {
        Ok(s) => s,
        Err(e) => {
            emit_json(&json!({ "ok": false, "status": 0, "body": "", "error": e }));
            return 2;
        }
    };

    let agent = build_agent(spec.connect_timeout, spec.timeout);
    let method = spec.method.to_uppercase();
    let mut req = agent.request(&method, &spec.url);
    for (k, v) in &spec.headers {
        req = req.set(k, v);
    }
    for (k, v) in &spec.query {
        req = req.query(k, v);
    }

    let result = match spec.body {
        Some(b) => req.send_string(&b),
        None => req.call(),
    };

    match result {
        Ok(resp) => {
            let status = resp.status();
            let body = resp.into_string().unwrap_or_default();
            emit_json(&json!({ "ok": true, "status": status, "body": body, "error": "" }));
            0
        }
        Err(ureq::Error::Status(code, resp)) => {
            let body = resp.into_string().unwrap_or_default();
            emit_json(&json!({
                "ok": false,
                "status": code,
                "body": body,
                "error": format!("HTTP {code}")
            }));
            0
        }
        Err(e) => {
            let timed_out = is_timeout_error(&e);
            emit_json(&json!({
                "ok": false,
                "status": 0,
                "timeout": timed_out,
                "body": "",
                "error": e.to_string()
            }));
            0
        }
    }
}

fn cmd_sse() -> i32 {
    let spec = match read_stdin_spec() {
        Ok(s) => s,
        Err(e) => {
            emit_json(&json!({ "type": "error", "status": 0, "message": e }));
            return 2;
        }
    };

    let agent = build_agent(spec.connect_timeout, spec.timeout);
    let method = if spec.method.eq_ignore_ascii_case("GET") {
        "GET"
    } else {
        "POST"
    };
    let mut req = agent.request(method, &spec.url);
    for (k, v) in &spec.headers {
        req = req.set(k, v);
    }
    for (k, v) in &spec.query {
        req = req.query(k, v);
    }

    let result = match spec.body {
        Some(b) => req.send_string(&b),
        None => req.call(),
    };

    match result {
        Ok(resp) => {
            let reader = BufReader::new(resp.into_reader());
            for line_res in reader.lines() {
                match line_res {
                    Ok(line) => {
                        emit_json(&json!({ "type": "line", "line": line }));
                    }
                    Err(e) => {
                        emit_json(&json!({
                            "type": "error",
                            "status": 0,
                            "message": e.to_string()
                        }));
                        return 1;
                    }
                }
            }
            emit_json(&json!({ "type": "done" }));
            0
        }
        Err(ureq::Error::Status(code, resp)) => {
            let body = resp.into_string().unwrap_or_default();
            emit_json(&json!({
                "type": "error",
                "status": code,
                "body": body,
                "message": format!("HTTP {code}")
            }));
            22
        }
        Err(e) => {
            let timed_out = is_timeout_error(&e);
            emit_json(&json!({
                "type": "error",
                "status": 0,
                "timeout": timed_out,
                "message": e.to_string()
            }));
            if timed_out { 28 } else { 1 }
        }
    }
}

pub fn run(args: &[String]) -> i32 {
    if args.is_empty() {
        eprintln!("Usage: qsua http <get|post|request|sse> [options]");
        return 2;
    }
    match args[0].as_str() {
        "get" => cmd_get(&args[1..]),
        "post" => cmd_post(&args[1..]),
        "request" => cmd_request(),
        "sse" => cmd_sse(),
        other => {
            eprintln!("qsua http: unknown subcommand '{other}' (expected get|post|request|sse)");
            2
        }
    }
}
