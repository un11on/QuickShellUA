use serde_json::Value as JsonValue;
use std::env;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;

/// Locate the active Hyprland runtime directory (`$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE`).
pub fn hypr_dir() -> Option<PathBuf> {
    let sig = env::var("HYPRLAND_INSTANCE_SIGNATURE")
        .ok()
        .filter(|s| !s.trim().is_empty())?;
    let rt = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| {
            let uid = unsafe { libc::getuid() };
            format!("/run/user/{uid}")
        });
    let p = PathBuf::from(rt).join("hypr").join(&sig);
    if p.exists() {
        return Some(p);
    }
    let tmp = PathBuf::from("/tmp/hypr").join(sig);
    tmp.exists().then_some(tmp)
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
    request(query)
        .ok()
        .and_then(|s| serde_json::from_str::<JsonValue>(&s).ok())
        .unwrap_or(JsonValue::Null)
}

/// Execute Lua code via Hyprland 0.57+ `eval <lua_code>` over `.socket.sock`.
pub fn eval(lua_code: &str) -> Result<String, String> {
    request(&format!("eval {lua_code}"))
}

/// Execute a Hyprland dispatcher (`dispatch <dispatcher> [arg]`).
pub fn dispatch(dispatcher: &str, arg: &str) -> Result<String, String> {
    let cmd = if arg.is_empty() {
        format!("dispatch {dispatcher}")
    } else {
        format!("dispatch {dispatcher} {arg}")
    };
    request(&cmd)
}

/// Set a Hyprland keyword (`keyword <key> <value>`).
pub fn keyword(key: &str, value: &str) -> Result<String, String> {
    request(&format!("keyword {key} {value}"))
}

/// Execute multiple Hyprland commands in a single socket roundtrip (`[[BATCH]]cmd1;cmd2`).
pub fn batch(commands: &[String]) -> Result<String, String> {
    if commands.is_empty() {
        return Ok("ok".to_string());
    }
    let joined = commands.join(";");
    request(&format!("[[BATCH]]{joined}"))
}

/// Set cursor theme and size via `setcursor <theme> <size>`.
pub fn setcursor(theme: &str, size: u32) -> Result<String, String> {
    request(&format!("setcursor {theme} {size}"))
}

/// Switch keyboard layout via `switchxkblayout <device> <cmd>`.
pub fn switchxkblayout(device: &str, cmd: &str) -> Result<String, String> {
    request(&format!("switchxkblayout {device} {cmd}"))
}

/// Returns true if Hyprland replied with `ok` (or `ok` per batched line).
pub fn is_ok_response(resp: &str) -> bool {
    let trimmed = resp.trim();
    if trimmed.is_empty() {
        return false;
    }
    trimmed.lines().all(|line| {
        let l = line.trim();
        l == "ok" || l.is_empty()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ok_response_checks() {
        assert!(is_ok_response("ok"));
        assert!(is_ok_response("ok\nok\n"));
        assert!(!is_ok_response(""));
        assert!(!is_ok_response("unknown request"));
        assert!(!is_ok_response("ok\nerror: bad syntax"));
    }
}
