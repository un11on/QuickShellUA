use serde_json::Value as JsonValue;
use std::env;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

pub const BATCH_DELIMITER: &str = "\n\n\n";

fn runtime_hypr_root() -> PathBuf {
    let rt = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| {
            let uid = unsafe { libc::getuid() };
            format!("/run/user/{uid}")
        });
    PathBuf::from(rt).join("hypr")
}

fn find_live_socket_dir(base: &Path) -> Option<PathBuf> {
    let rd = fs::read_dir(base).ok()?;
    let mut best: Option<(SystemTime, PathBuf)> = None;
    for entry in rd.flatten() {
        let dir = entry.path();
        let sock = dir.join(".socket.sock");
        if !sock.exists() {
            continue;
        }
        // Verify socket is actually alive (not stale from a previous session)
        if UnixStream::connect(&sock).is_err() {
            continue;
        }
        let mtime = fs::metadata(&sock)
            .and_then(|m| m.modified())
            .unwrap_or(SystemTime::UNIX_EPOCH);
        if best.as_ref().map(|(t, _)| mtime > *t).unwrap_or(true) {
            best = Some((mtime, dir));
        }
    }
    best.map(|(_, p)| p)
}

/// Locate the active Hyprland runtime directory.
/// Primary: `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE` (and `/tmp/hypr/<sig>`).
/// Fallback when `HYPRLAND_INSTANCE_SIGNATURE` is unset: scan `/run/user/$UID/hypr/*/.socket.sock`
/// and `/tmp/hypr/*/.socket.sock` for the most recent live socket.
pub fn hypr_dir() -> Option<PathBuf> {
    if let Some(sig) = env::var("HYPRLAND_INSTANCE_SIGNATURE")
        .ok()
        .filter(|s| !s.trim().is_empty())
    {
        let p = runtime_hypr_root().join(&sig);
        if p.join(".socket.sock").exists() {
            return Some(p);
        }
        let tmp = PathBuf::from("/tmp/hypr").join(&sig);
        if tmp.join(".socket.sock").exists() {
            return Some(tmp);
        }
    }
    find_live_socket_dir(&runtime_hypr_root())
        .or_else(|| find_live_socket_dir(Path::new("/tmp/hypr")))
}

/// Returns true when the Hyprland command socket `.socket.sock` exists.
pub fn is_available() -> bool {
    hypr_dir()
        .map(|d| d.join(".socket.sock").exists())
        .unwrap_or(false)
}

/// Send a raw command over Hyprland's `.socket.sock` and return the UTF-8 response.
pub fn request(cmd: &str) -> Result<String, String> {
    let dir = hypr_dir().ok_or_else(|| "Hyprland session not found".to_string())?;
    let sock = dir.join(".socket.sock");
    let mut stream = UnixStream::connect(&sock)
        .map_err(|e| format!("failed to connect to {}: {e}", sock.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
    stream
        .write_all(cmd.as_bytes())
        .map_err(|e| e.to_string())?;
    let mut resp = String::new();
    stream
        .read_to_string(&mut resp)
        .map_err(|e| e.to_string())?;
    Ok(resp)
}

/// Send a JSON query (e.g. `j/monitors`, `j/workspaces`, `j/devices`) and parse the response.
pub fn json(query: &str) -> JsonValue {
    match request(query) {
        Ok(s) => match serde_json::from_str::<JsonValue>(&s) {
            Ok(v) => v,
            Err(e) => {
                eprintln!("[hypr-ipc] invalid JSON for `{query}`: {e}");
                JsonValue::Null
            }
        },
        Err(e) => {
            eprintln!("[hypr-ipc] request `{query}` failed: {e}");
            JsonValue::Null
        }
    }
}

/// Execute Lua code via Hyprland 0.57+ `eval <lua_code>` over `.socket.sock`.
pub fn eval(lua_code: &str) -> Result<String, String> {
    let resp = request(&format!("eval {lua_code}"))?;
    if is_error_response(&resp) {
        Err(resp.trim().to_string())
    } else {
        Ok(resp)
    }
}

/// Execute a Hyprland 0.57+ Lua dispatcher expression (`eval return hl.dispatch(<lua_expr>)`),
/// validating the response against Lua / unknown-request errors.
pub fn eval_dispatch(lua_expr: &str) -> Result<String, String> {
    eval(&format!("return hl.dispatch({lua_expr})"))
}

/// Execute a Hyprland dispatcher (`dispatch <dispatcher> [arg]`), validating the response.
pub fn dispatch(dispatcher: &str, arg: &str) -> Result<String, String> {
    let cmd = if arg.is_empty() {
        format!("dispatch {dispatcher}")
    } else {
        format!("dispatch {dispatcher} {arg}")
    };
    let resp = request(&cmd)?;
    if is_error_response(&resp) {
        Err(resp.trim().to_string())
    } else {
        Ok(resp)
    }
}

/// Escape `\` and `;` for Hyprland `[[BATCH]]` command framing.
pub fn escape_batch_cmd(cmd: &str) -> String {
    let mut out = String::with_capacity(cmd.len() + 8);
    for ch in cmd.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            ';' => out.push_str("\\;"),
            _ => out.push(ch),
        }
    }
    out
}

/// Split a `[[BATCH]]` response by Hyprland's `\n\n\n` delimiter.
pub fn batch_split(resp: &str) -> Vec<&str> {
    if resp.is_empty() {
        return Vec::new();
    }
    resp.split(BATCH_DELIMITER)
        .map(|seg| seg.trim())
        .filter(|seg| !seg.is_empty())
        .collect()
}

/// Execute multiple Hyprland commands in a single socket roundtrip (`[[BATCH]]cmd1;cmd2`),
/// properly escaping `\` and `;` inside each command.
pub fn batch(commands: &[String]) -> Result<String, String> {
    if commands.is_empty() {
        return Ok("ok".to_string());
    }
    let joined = commands
        .iter()
        .map(|c| escape_batch_cmd(c))
        .collect::<Vec<_>>()
        .join(";");
    request(&format!("[[BATCH]]{joined}"))
}

/// Execute multiple `j/*` JSON queries in a single `[[BATCH]]` roundtrip and parse each segment.
pub fn batch_json(queries: &[&str]) -> Result<Vec<JsonValue>, String> {
    if queries.is_empty() {
        return Ok(Vec::new());
    }
    let cmds: Vec<String> = queries.iter().map(|q| (*q).to_string()).collect();
    let raw = batch(&cmds)?;
    let segments = batch_split(&raw);
    if segments.len() != queries.len() {
        eprintln!(
            "[hypr-ipc] batch_json segment mismatch: expected {}, got {}",
            queries.len(),
            segments.len()
        );
    }
    let mut out = Vec::with_capacity(queries.len());
    for (idx, q) in queries.iter().enumerate() {
        if let Some(seg) = segments.get(idx) {
            match serde_json::from_str::<JsonValue>(seg) {
                Ok(v) => out.push(v),
                Err(e) => {
                    eprintln!("[hypr-ipc] batch_json parse error for `{q}`: {e}");
                    out.push(JsonValue::Null);
                }
            }
        } else {
            out.push(JsonValue::Null);
        }
    }
    Ok(out)
}

/// Convert a monitor rule string (either raw Lua `hl.monitor(...)` or legacy
/// `NAME,WxH@R,XxY,SCALE[,transform,T]` / `NAME,disable`) into a Hyprland 0.57+ Lua call.
pub fn monitor_rule_to_lua(rule: &str) -> Option<String> {
    let trimmed = rule.trim();
    if trimmed.is_empty() {
        return None;
    }
    if trimmed.starts_with("hl.monitor(") {
        return Some(trimmed.to_string());
    }
    let parts: Vec<&str> = trimmed.split(',').map(|s| s.trim()).collect();
    let name = parts.first().copied().unwrap_or("");
    if name.is_empty() {
        return None;
    }
    let escaped_name = name.replace('\\', "\\\\").replace('"', "\\\"");
    if parts.get(1).copied() == Some("disable") {
        return Some(format!(
            "hl.monitor({{ output = \"{escaped_name}\", disabled = true }})"
        ));
    }

    let mut fields = vec![format!("output = \"{escaped_name}\"")];
    if let Some(mode) = parts.get(1).copied().filter(|s| !s.is_empty()) {
        let em = mode.replace('\\', "\\\\").replace('"', "\\\"");
        fields.push(format!("mode = \"{em}\""));
    }
    if let Some(pos) = parts.get(2).copied().filter(|s| !s.is_empty()) {
        let ep = pos.replace('\\', "\\\\").replace('"', "\\\"");
        fields.push(format!("position = \"{ep}\""));
    }
    if let Some(sc) = parts.get(3).copied().filter(|s| !s.is_empty()) {
        if sc.parse::<f64>().is_ok() {
            fields.push(format!("scale = {sc}"));
        } else {
            let es = sc.replace('\\', "\\\\").replace('"', "\\\"");
            fields.push(format!("scale = \"{es}\""));
        }
    }
    let mut i = 4;
    while i + 1 < parts.len() {
        let k = parts[i];
        let v = parts[i + 1];
        if k == "transform" && v.parse::<i64>().is_ok() {
            fields.push(format!("transform = {v}"));
        }
        i += 2;
    }
    Some(format!("hl.monitor({{ {} }})", fields.join(", ")))
}

/// Apply monitor rules in a single Hyprland 0.57+ multi-line `eval` (`hl.monitor({...})`).
pub fn apply_monitors_lua(rules: &[String]) -> Result<String, String> {
    let lua_lines: Vec<String> = rules
        .iter()
        .filter_map(|r| monitor_rule_to_lua(r))
        .collect();
    if lua_lines.is_empty() {
        return Ok("ok".to_string());
    }
    eval(&lua_lines.join("\n"))
}

/// Set cursor theme and size via `setcursor <theme> <size>`.
pub fn setcursor(theme: &str, size: u32) -> Result<String, String> {
    request(&format!("setcursor {theme} {size}"))
}

/// Switch keyboard layout via `switchxkblayout <device> <cmd>`.
pub fn switchxkblayout(device: &str, cmd: &str) -> Result<String, String> {
    request(&format!("switchxkblayout {device} {cmd}"))
}

fn is_error_segment(seg: &str) -> bool {
    let t = seg.trim();
    if t.is_empty() {
        return false;
    }
    let low = t.to_ascii_lowercase();
    low == "unknown request"
        || low.starts_with("error:")
        || low.starts_with("error ")
        || low.starts_with("lua error")
        || low.starts_with("invalid ")
        || low.contains("syntax error")
        || low.contains("attempt to call")
        || low.contains("attempt to index")
}

/// Returns true if a response (single or batched) contains a Hyprland/Lua error.
pub fn is_error_response(resp: &str) -> bool {
    let trimmed = resp.trim();
    if trimmed.is_empty() {
        return true;
    }
    for seg in batch_split(trimmed) {
        if is_error_segment(seg) {
            return true;
        }
        for line in seg.lines() {
            if is_error_segment(line) {
                return true;
            }
        }
    }
    false
}

/// Returns true if Hyprland replied with `ok` or valid JSON in every `\n\n\n` batch segment.
pub fn is_ok_response(resp: &str) -> bool {
    let trimmed = resp.trim();
    if trimmed.is_empty() || is_error_response(trimmed) {
        return false;
    }
    for seg in batch_split(trimmed) {
        let s = seg.trim();
        if s.is_empty() || s == "ok" {
            continue;
        }
        // Support `j/*` JSON responses inside batch segments without false negatives
        if (s.starts_with('{') && s.ends_with('}')) || (s.starts_with('[') && s.ends_with(']')) {
            if serde_json::from_str::<JsonValue>(s).is_ok() {
                continue;
            }
            return false;
        }
        // Multi-line `ok` segments
        if s.lines().all(|l| {
            let lt = l.trim();
            lt.is_empty() || lt == "ok"
        }) {
            continue;
        }
        return false;
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ok_response_checks() {
        assert!(is_ok_response("ok"));
        assert!(is_ok_response("ok\nok\n"));
        assert!(is_ok_response("ok\n\n\n[{\"id\":1}]\n\n\n{\"class\":\"kitty\"}"));
        assert!(!is_ok_response(""));
        assert!(!is_ok_response("unknown request"));
        assert!(!is_ok_response("ok\nerror: bad syntax"));
        assert!(!is_ok_response("ok\n\n\nerror: 3 [string \"...\"]:1: ')' expected"));
    }

    #[test]
    fn batch_escaping_and_splitting() {
        assert_eq!(escape_batch_cmd("eval a;b\\c"), "eval a\\;b\\\\c");
        let joined = format!("ok{BATCH_DELIMITER}[1,2]{BATCH_DELIMITER}{{\"a\":true}}");
        let segs = batch_split(&joined);
        assert_eq!(segs, vec!["ok", "[1,2]", "{\"a\":true}"]);
    }

    #[test]
    fn converts_monitor_rules_to_lua() {
        assert_eq!(
            monitor_rule_to_lua("eDP-1,2560x1600@240,0x0,1.6,transform,0").as_deref(),
            Some("hl.monitor({ output = \"eDP-1\", mode = \"2560x1600@240\", position = \"0x0\", scale = 1.6, transform = 0 })")
        );
        assert_eq!(
            monitor_rule_to_lua("DP-1,disable").as_deref(),
            Some("hl.monitor({ output = \"DP-1\", disabled = true })")
        );
        assert_eq!(
            monitor_rule_to_lua("hl.monitor({ output = \"eDP-1\" })").as_deref(),
            Some("hl.monitor({ output = \"eDP-1\" })")
        );
    }
}
