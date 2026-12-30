use serde_json::Value as JsonValue;
use std::env;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::Mutex;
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

// ---------------------------------------------------------------------------
// Config mode detection: Hyprland 0.57+ Lua config vs classic `hyprland.conf`
// ---------------------------------------------------------------------------

/// How the running Hyprland session is configured / controlled.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConfigMode {
    /// Hyprland 0.57+ with Lua config: `eval`, `hl.config`, `hl.monitor`, `hl.dispatch`.
    Lua,
    /// Hyprland 0.45–0.56 (or a 0.57+ session on `hyprland.conf`): `keyword`, `dispatch`.
    Classic,
}

impl ConfigMode {
    pub fn as_str(self) -> &'static str {
        match self {
            ConfigMode::Lua => "lua",
            ConfigMode::Classic => "classic",
        }
    }
}

/// Raw probe results used by [`decide_config_mode`] (pure, unit-testable).
#[derive(Debug, Clone, Copy, Default)]
pub struct ModeProbe {
    /// `eval return 1` was accepted (Lua API present).
    pub eval_ok: bool,
    /// `keyword <unknown>` was answered with something other than `unknown request`.
    pub keyword_supported: bool,
    /// Parsed `(major, minor)` from `j/version`.
    pub version: Option<(u32, u32)>,
    pub has_lua_file: bool,
    pub has_conf_file: bool,
}

/// Parse `v0.57.2` / `0.57.2` / `0.45.0-dirty` into `(major, minor)`.
pub fn parse_version_tuple(s: &str) -> Option<(u32, u32)> {
    let t = s.trim().trim_start_matches(['v', 'V']);
    let mut it = t.split(|c: char| !c.is_ascii_digit());
    let major = it.next()?.parse::<u32>().ok()?;
    let minor = it.next()?.parse::<u32>().ok()?;
    Some((major, minor))
}

/// Decide the config mode from probe data. Deterministic and side-effect free.
pub fn decide_config_mode(p: &ModeProbe) -> ConfigMode {
    match (p.eval_ok, p.keyword_supported) {
        // Lua-only session: `eval` works, legacy `keyword` is gone.
        (true, false) => return ConfigMode::Lua,
        // Legacy session: no Lua API, `keyword` works.
        (false, true) => return ConfigMode::Classic,
        // 0.57+ that still accepts both: trust the user's config file.
        (true, true) => {
            return if p.has_conf_file && !p.has_lua_file {
                ConfigMode::Classic
            } else {
                ConfigMode::Lua
            };
        }
        (false, false) => {}
    }
    // Probes inconclusive (socket busy / unavailable): version, then files.
    match p.version {
        Some(v) if v >= (0, 57) => ConfigMode::Lua,
        Some(_) => ConfigMode::Classic,
        None => {
            if p.has_conf_file && !p.has_lua_file {
                ConfigMode::Classic
            } else {
                ConfigMode::Lua
            }
        }
    }
}

/// `$XDG_CONFIG_HOME/hypr` (fallback `$HOME/.config/hypr`).
pub fn hypr_config_dir() -> PathBuf {
    let base = env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())).join(".config")
        });
    base.join("hypr")
}

// 0 = unknown, 1 = lua, 2 = classic
static MODE_CACHE: AtomicU8 = AtomicU8::new(0);
static VERSION_CACHE: Mutex<String> = Mutex::new(String::new());

fn mode_from_u8(v: u8) -> Option<ConfigMode> {
    match v {
        1 => Some(ConfigMode::Lua),
        2 => Some(ConfigMode::Classic),
        _ => None,
    }
}

fn read_version() -> (String, Option<(u32, u32)>) {
    match request("j/version") {
        Ok(raw) => {
            let v: JsonValue = serde_json::from_str(&raw).unwrap_or(JsonValue::Null);
            let text = v
                .get("version")
                .and_then(|x| x.as_str())
                .filter(|s| !s.trim().is_empty())
                .or_else(|| v.get("tag").and_then(|x| x.as_str()))
                .unwrap_or("")
                .trim()
                .trim_start_matches('v')
                .to_string();
            let tuple = parse_version_tuple(&text);
            (text, tuple)
        }
        Err(_) => (String::new(), None),
    }
}

/// Run the one-time probes against the live socket and cache the verdict
/// (only when Hyprland is reachable). No polling: callers use [`config_mode`].
pub fn detect_config_mode() -> ConfigMode {
    let dir = hypr_config_dir();
    let has_lua_file = dir.join("hyprland.lua").is_file();
    let has_conf_file = dir.join("hyprland.conf").is_file();
    let live = is_available();
    let (version_text, version) = if live { read_version() } else { (String::new(), None) };
    let eval_ok = live
        && request("eval return 1")
            .map(|r| !is_error_response(&r))
            .unwrap_or(false);
    let keyword_supported = live
        && request("keyword qsua:mode_probe 1")
            .map(|r| !r.trim().eq_ignore_ascii_case("unknown request"))
            .unwrap_or(false);
    let mode = decide_config_mode(&ModeProbe {
        eval_ok,
        keyword_supported,
        version,
        has_lua_file,
        has_conf_file,
    });
    if live && (eval_ok || keyword_supported || version.is_some()) {
        MODE_CACHE.store(if mode == ConfigMode::Lua { 1 } else { 2 }, Ordering::Relaxed);
        if let Ok(mut g) = VERSION_CACHE.lock() {
            *g = version_text;
        }
    }
    mode
}

/// Cached config mode (detected once on first use, no polling).
pub fn config_mode() -> ConfigMode {
    mode_from_u8(MODE_CACHE.load(Ordering::Relaxed)).unwrap_or_else(detect_config_mode)
}

/// Hyprland version string (`0.57.2`) captured during detection; empty if unknown.
pub fn hypr_version() -> String {
    let _ = config_mode();
    VERSION_CACHE.lock().map(|g| g.clone()).unwrap_or_default()
}

/// Forget the cached verdict (e.g. after a Hyprland restart).
pub fn reset_config_mode_cache() {
    MODE_CACHE.store(0, Ordering::Relaxed);
    if let Ok(mut g) = VERSION_CACHE.lock() {
        g.clear();
    }
}

fn lua_field(src: &str, key: &str) -> Option<String> {
    let bytes = src.as_bytes();
    let mut from = 0usize;
    while let Some(rel) = src[from..].find(key) {
        let at = from + rel;
        let before_ok = at == 0 || !(bytes[at - 1].is_ascii_alphanumeric() || bytes[at - 1] == b'_');
        let rest = src[at + key.len()..].trim_start();
        if before_ok && rest.starts_with('=') {
            let val = rest[1..].trim_start();
            if let Some(q) = val.strip_prefix('"') {
                return q.find('"').map(|e| q[..e].to_string());
            }
            let end = val.find([',', '}']).unwrap_or(val.len());
            let tok = val[..end].trim();
            return if tok.is_empty() { None } else { Some(tok.to_string()) };
        }
        from = at + key.len();
    }
    None
}

/// Convert a monitor rule (`NAME,WxH@R,XxY,S[,transform,T]`, `NAME,disable` or raw
/// `hl.monitor({...})`) into the argument of classic `keyword monitor <arg>`.
pub fn monitor_rule_to_classic(rule: &str) -> Option<String> {
    let trimmed = rule.trim();
    if trimmed.is_empty() {
        return None;
    }
    if !trimmed.starts_with("hl.monitor(") {
        return Some(trimmed.to_string());
    }
    let output = lua_field(trimmed, "output")?;
    if lua_field(trimmed, "disabled").as_deref() == Some("true") {
        return Some(format!("{output},disable"));
    }
    let mode = lua_field(trimmed, "mode").unwrap_or_else(|| "preferred".to_string());
    let pos = lua_field(trimmed, "position").unwrap_or_else(|| "auto".to_string());
    let scale = lua_field(trimmed, "scale").unwrap_or_else(|| "1".to_string());
    let mut out = format!("{output},{mode},{pos},{scale}");
    if let Some(t) = lua_field(trimmed, "transform").filter(|t| t.parse::<i64>().is_ok()) {
        out.push_str(&format!(",transform,{t}"));
    }
    Some(out)
}

/// Build the `keyword monitor ...` batch commands for classic Hyprland.
pub fn classic_monitor_commands(rules: &[String]) -> Vec<String> {
    rules
        .iter()
        .filter_map(|r| monitor_rule_to_classic(r))
        .map(|arg| format!("keyword monitor {arg}"))
        .collect()
}

/// Apply monitor rules through `[[BATCH]] keyword monitor ...` (classic Hyprland).
pub fn apply_monitors_classic(rules: &[String]) -> Result<String, String> {
    let cmds = classic_monitor_commands(rules);
    if cmds.is_empty() {
        return Ok("ok".to_string());
    }
    let resp = batch(&cmds)?;
    if is_error_response(&resp) {
        Err(resp.trim().to_string())
    } else {
        Ok(resp)
    }
}

/// Apply monitor rules using whichever API the running Hyprland supports.
pub fn apply_monitors(rules: &[String]) -> Result<String, String> {
    match config_mode() {
        ConfigMode::Lua => apply_monitors_lua(rules),
        ConfigMode::Classic => apply_monitors_classic(rules),
    }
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

    fn probe(eval_ok: bool, kw: bool, v: Option<(u32, u32)>, lua: bool, conf: bool) -> ModeProbe {
        ModeProbe {
            eval_ok,
            keyword_supported: kw,
            version: v,
            has_lua_file: lua,
            has_conf_file: conf,
        }
    }

    #[test]
    fn parses_hyprland_versions() {
        assert_eq!(parse_version_tuple("v0.57.2"), Some((0, 57)));
        assert_eq!(parse_version_tuple("0.45.0-dirty"), Some((0, 45)));
        assert_eq!(parse_version_tuple(""), None);
        assert_eq!(parse_version_tuple("garbage"), None);
    }

    #[test]
    fn detects_lua_mode_on_modern_lua_only_hyprland() {
        // 0.57.2 Lua-only: eval ok, `keyword` => unknown request.
        assert_eq!(
            decide_config_mode(&probe(true, false, Some((0, 57)), true, false)),
            ConfigMode::Lua
        );
        // Probes failed but version/files say Lua.
        assert_eq!(
            decide_config_mode(&probe(false, false, Some((0, 58)), false, false)),
            ConfigMode::Lua
        );
        assert_eq!(ConfigMode::Lua.as_str(), "lua");
    }

    #[test]
    fn detects_classic_mode_on_legacy_hyprland() {
        // 0.45–0.56: no eval, keyword works.
        assert_eq!(
            decide_config_mode(&probe(false, true, Some((0, 49)), false, true)),
            ConfigMode::Classic
        );
        // Probes inconclusive: version < 0.57 or only hyprland.conf present.
        assert_eq!(
            decide_config_mode(&probe(false, false, Some((0, 54)), false, true)),
            ConfigMode::Classic
        );
        assert_eq!(
            decide_config_mode(&probe(false, false, None, false, true)),
            ConfigMode::Classic
        );
        // 0.57+ running a classic hyprland.conf keeps `keyword`.
        assert_eq!(
            decide_config_mode(&probe(true, true, Some((0, 57)), false, true)),
            ConfigMode::Classic
        );
        // 0.57+ accepting both but with hyprland.lua stays Lua.
        assert_eq!(
            decide_config_mode(&probe(true, true, Some((0, 57)), true, true)),
            ConfigMode::Lua
        );
        assert_eq!(ConfigMode::Classic.as_str(), "classic");
    }

    #[test]
    fn converts_monitor_rules_to_classic_keywords() {
        assert_eq!(
            monitor_rule_to_classic("eDP-1,2560x1600@240,0x0,1.6,transform,1").as_deref(),
            Some("eDP-1,2560x1600@240,0x0,1.6,transform,1")
        );
        assert_eq!(
            monitor_rule_to_classic("hl.monitor({ output = \"DP-1\", disabled = true })").as_deref(),
            Some("DP-1,disable")
        );
        assert_eq!(
            monitor_rule_to_classic(
                "hl.monitor({ output = \"eDP-1\", mode = \"2560x1600@240\", position = \"0x0\", scale = 1.6, transform = 3 })"
            )
            .as_deref(),
            Some("eDP-1,2560x1600@240,0x0,1.6,transform,3")
        );
        let cmds = classic_monitor_commands(&[
            "DP-1,disable".to_string(),
            "HDMI-A-1,preferred,auto,1".to_string(),
            "".to_string(),
        ]);
        assert_eq!(
            cmds,
            vec![
                "keyword monitor DP-1,disable".to_string(),
                "keyword monitor HDMI-A-1,preferred,auto,1".to_string()
            ]
        );
        // The classic batch survives `[[BATCH]]` framing (commas are not separators).
        assert_eq!(escape_batch_cmd(&cmds[1]), cmds[1]);
    }
}
