//! On-demand RPC handlers executed on worker threads by `qsua daemon`.
//!
//! Eliminates `Process {` / shell `fork/exec` wrappers in QML by handling:
//! - `fs` (`writeSecret` 0600 atomic, `removeTemp` for `$XDG_RUNTIME_DIR/qsua-pin-*`)
//! - `http` (`request`, `get`, `sse` streaming with cancellation by `id`)
//! - `search` (`query` in-process <1ms)
//! - `sysmon` (`battery` sysfs extended sensors, `storage`, `discovery`, `smart`)
//! - `ctrl` (`powerProfile.get/set` via `/sys/firmware/acpi/platform_profile`, `systemd` timers)
//! - `notes`, `wall`, `pkg`, `cursor`, `media.lyrics`

use serde_json::{json, Value as JsonValue};
use std::collections::HashMap;
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub type ReplyFn = Arc<dyn Fn(JsonValue) + Send + Sync>;

#[derive(Clone, Default)]
pub struct RpcState {
    sse_cancels: Arc<Mutex<HashMap<String, Arc<AtomicBool>>>>,
    power_timer: Arc<Mutex<Option<PowerTimerState>>>,
}

#[cfg(all(target_os = "linux", target_env = "gnu"))]
pub fn trim_heap() {
    unsafe {
        libc::malloc_trim(0);
    }
}

#[cfg(not(all(target_os = "linux", target_env = "gnu")))]
pub fn trim_heap() {}

fn notify_archive_store() -> &'static crate::notify_archive::NotifyArchiveStore {
    static STORE: std::sync::OnceLock<crate::notify_archive::NotifyArchiveStore> =
        std::sync::OnceLock::new();
    STORE.get_or_init(crate::notify_archive::NotifyArchiveStore::open_default)
}

#[derive(Clone)]
struct PowerTimerState {
    action: String,
    target_epoch_ms: u64,
    cancel: Arc<AtomicBool>,
}

/// Atomically write a secret file with `0600` permissions (no shell `umask`/`chmod`).
pub fn write_secret_atomic(path: &Path, content: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir {}: {e}", parent.display()))?;
    }
    let tmp = path.with_extension(format!("tmp.{}", std::process::id()));
    let mut file = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp)
        .map_err(|e| format!("open tmp {}: {e}", tmp.display()))?;
    file.write_all(content.as_bytes())
        .map_err(|e| format!("write {}: {e}", tmp.display()))?;
    file.sync_all().ok();
    drop(file);
    fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600))
        .map_err(|e| format!("chmod 0600 {}: {e}", tmp.display()))?;
    fs::rename(&tmp, path).map_err(|e| format!("rename {}: {e}", path.display()))?;
    Ok(())
}

fn is_allowed_secret_path(path: &Path) -> bool {
    let active_cfg = crate::paths::config_dir();
    if path.starts_with(&active_cfg) {
        return true;
    }
    let home = env::var("HOME").unwrap_or_default();
    let cfg = env::var("XDG_CONFIG_HOME").unwrap_or_else(|_| format!("{home}/.config"));
    let legacy_allowed = PathBuf::from(&cfg).join("quickshell");
    let xdg_allowed = PathBuf::from(&cfg).join("quickshellua");
    path.starts_with(&legacy_allowed) || path.starts_with(&xdg_allowed)
}

fn is_allowed_temp_pin_path(path: &Path) -> bool {
    let name = path.file_name().and_then(|s| s.to_str()).unwrap_or("");
    if !name.starts_with("qsua-pin-") && !name.starts_with("qsua-shot-") {
        return false;
    }
    let rt = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| {
        let uid = unsafe { libc::getuid() };
        format!("/run/user/{uid}")
    });
    path.starts_with(&rt) || path.starts_with("/tmp")
}

/// Read extended battery telemetry directly from `/sys/class/power_supply/BAT*`.
pub fn read_extended_battery() -> JsonValue {
    let base = Path::new("/sys/class/power_supply");
    let Ok(rd) = fs::read_dir(base) else {
        return json!({ "present": false });
    };
    let mut bat_dir: Option<PathBuf> = None;
    for entry in rd.flatten() {
        let p = entry.path();
        let kind = fs::read_to_string(p.join("type")).unwrap_or_default();
        if kind.trim().eq_ignore_ascii_case("battery") {
            bat_dir = Some(p);
            break;
        }
    }
    let Some(dir) = bat_dir else {
        return json!({ "present": false });
    };

    let read_str = |f: &str| -> String {
        fs::read_to_string(dir.join(f))
            .map(|s| s.trim().to_string())
            .unwrap_or_default()
    };
    let read_i64 = |f: &str| -> Option<i64> { read_str(f).parse::<i64>().ok() };

    let energy_now = read_i64("energy_now").or_else(|| {
        let cn = read_i64("charge_now")?;
        let vn = read_i64("voltage_now")?;
        Some((cn as i128 * vn as i128 / 1_000_000) as i64)
    });
    let energy_full = read_i64("energy_full").or_else(|| {
        let cf = read_i64("charge_full")?;
        let vn = read_i64("voltage_now")?;
        Some((cf as i128 * vn as i128 / 1_000_000) as i64)
    });
    let energy_full_design = read_i64("energy_full_design").or_else(|| {
        let cd = read_i64("charge_full_design")?;
        let vn = read_i64("voltage_now")?;
        Some((cd as i128 * vn as i128 / 1_000_000) as i64)
    });
    let current_ua = read_i64("current_now");
    let voltage_uv = read_i64("voltage_now");
    let power_w = read_i64("power_now")
        .map(|p| (p.abs() as f64) / 1_000_000.0)
        .or_else(|| {
            let cn = current_ua?;
            let vn = voltage_uv?;
            // current_now (µA) * voltage_now (µV) / 1e12 = Watts
            Some(((cn.abs() as f64) * (vn.abs() as f64)) / 1_000_000_000_000.0)
        })
        // Guard against broken ACPI/EC spikes (> 350 W is impossible for a laptop battery)
        .filter(|&w| w.is_finite() && w <= 350.0);
    let voltage_v = voltage_uv
        .map(|v| (v.abs() as f64) / 1_000_000.0)
        .filter(|&v| v.is_finite() && v > 0.0 && v < 100.0);
    let current_a = current_ua
        .map(|c| (c.abs() as f64) / 1_000_000.0)
        .or_else(|| {
            let pw = power_w?;
            let vv = voltage_v?;
            Some(pw / vv)
        })
        .filter(|&a| a.is_finite() && a <= 50.0);
    let temp_c = read_i64("temp").map(|t| t as f64 / 10.0);
    let cycle_count = read_i64("cycle_count").filter(|&c| c >= 0);

    json!({
        "present": true,
        "name": dir.file_name().and_then(|s| s.to_str()).unwrap_or("BAT0"),
        "status": read_str("status"),
        "capacity": read_i64("capacity").unwrap_or(0),
        "cycleCount": cycle_count,
        "tempC": temp_c,
        "manufacturer": read_str("manufacturer"),
        "modelName": read_str("model_name"),
        "technology": read_str("technology"),
        "voltageV": voltage_v,
        "currentA": current_a,
        "powerW": power_w,
        "energyNowWh": energy_now.map(|e| (e as f64) / 1_000_000.0),
        "energyFullWh": energy_full.map(|e| (e as f64) / 1_000_000.0),
        "energyFullDesignWh": energy_full_design.map(|e| (e as f64) / 1_000_000.0),
    })
}

/// ACPI platform_profile fallback when `power-profiles-daemon` is inactive.
pub fn read_platform_profile() -> JsonValue {
    let cur = fs::read_to_string("/sys/firmware/acpi/platform_profile")
        .map(|s| s.trim().to_string())
        .unwrap_or_default();
    let choices: Vec<String> = fs::read_to_string("/sys/firmware/acpi/platform_profile_choices")
        .map(|s| s.split_whitespace().map(String::from).collect())
        .unwrap_or_default();
    let writable = fs::OpenOptions::new()
        .write(true)
        .open("/sys/firmware/acpi/platform_profile")
        .is_ok();
    json!({
        "available": !cur.is_empty(),
        "writable": writable,
        "hasPowerProfiles": !cur.is_empty() && writable,
        "profile": cur,
        "choices": choices,
    })
}

pub fn set_platform_profile(profile: &str) -> Result<String, String> {
    if fs::OpenOptions::new()
        .write(true)
        .open("/sys/firmware/acpi/platform_profile")
        .is_err()
    {
        return Err("platform_profile not writable (power-profiles-daemon unavailable)".to_string());
    }
    let low = profile.trim().to_lowercase();
    let mapped = match low.as_str() {
        "power-saver" | "low-power" => "low-power",
        "balanced" => "balanced",
        "performance" => "performance",
        other => other,
    };
    fs::write("/sys/firmware/acpi/platform_profile", format!("{mapped}\n"))
        .map_err(|e| format!("write platform_profile: {e}"))?;
    Ok(mapped.to_string())
}

fn resolve_self_exe() -> Result<std::path::PathBuf, String> {
    let exe = env::current_exe().map_err(|e| format!("current_exe: {e}"))?;
    // On Linux, replacing bin/qsua in-place (self-update / package upgrade / rebuild)
    // causes /proc/self/exe to end with " (deleted)", making Command::new(exe) fail
    // with ENOENT. Strip the suffix or fall back to argv[0] so the live daemon keeps working.
    if let Some(s) = exe.to_str() {
        if let Some(stripped) = s.strip_suffix(" (deleted)") {
            let p = std::path::PathBuf::from(stripped);
            if p.is_file() {
                return Ok(p);
            }
        }
    }
    if exe.is_file() {
        return Ok(exe);
    }
    if let Some(arg0) = env::args_os().next() {
        let p = std::path::PathBuf::from(arg0);
        if p.is_file() {
            return Ok(p);
        }
    }
    Ok(exe)
}

fn run_self_capture(sub_args: &[String], stdin_data: Option<&str>) -> Result<(i32, String, String), String> {
    let exe = resolve_self_exe()?;
    let mut cmd = Command::new(exe);
    cmd.args(sub_args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if stdin_data.is_some() {
        cmd.stdin(Stdio::piped());
    } else {
        cmd.stdin(Stdio::null());
    }
    let mut child = cmd.spawn().map_err(|e| format!("spawn qsua: {e}"))?;
    if let (Some(data), Some(mut sin)) = (stdin_data, child.stdin.take()) {
        let _ = sin.write_all(data.as_bytes());
    }
    let out = child.wait_with_output().map_err(|e| format!("wait qsua: {e}"))?;
    let code = out.status.code().unwrap_or(1);
    let stdout = String::from_utf8_lossy(&out.stdout).to_string();
    let stderr = String::from_utf8_lossy(&out.stderr).to_string();
    Ok((code, stdout, stderr))
}

fn run_http_request(args: &JsonValue) -> Result<JsonValue, String> {
    let method = args
        .get("method")
        .and_then(|v| v.as_str())
        .unwrap_or("GET")
        .to_uppercase();
    let url = args
        .get("url")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    if url.is_empty() {
        return Err("missing url".to_string());
    }
    let timeout_sec = args.get("timeoutSec").and_then(|v| v.as_u64()).unwrap_or(20);
    let agent = ureq::AgentBuilder::new()
        .timeout(Duration::from_secs(timeout_sec.clamp(1, 120)))
        .build();
    let mut req = agent.request(&method, url);
    if let Some(hdrs) = args.get("headers").and_then(|v| v.as_object()) {
        for (k, v) in hdrs {
            if let Some(vs) = v.as_str() {
                req = req.set(k, vs);
            }
        }
    }
    let body_opt = args.get("body").and_then(|v| v.as_str());
    let resp = match body_opt {
        Some(b) => req.send_string(b),
        None => req.call(),
    };
    let (status, mut reader) = match resp {
        Ok(r) => (r.status(), r.into_reader()),
        Err(ureq::Error::Status(code, r)) => (code, r.into_reader()),
        Err(e) => return Err(format!("http error: {e}")),
    };

    if let Some(out_file) = args.get("outFile").and_then(|v| v.as_str()).filter(|s| !s.is_empty()) {
        let p = Path::new(out_file);
        if let Some(parent) = p.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let mut f = fs::File::create(p).map_err(|e| format!("create {out_file}: {e}"))?;
        let mut buf = [0u8; 16384];
        let mut total = 0u64;
        loop {
            let n = reader.read(&mut buf).map_err(|e| format!("read: {e}"))?;
            if n == 0 {
                break;
            }
            f.write_all(&buf[..n]).map_err(|e| format!("write: {e}"))?;
            total += n as u64;
        }
        return Ok(json!({
            "status": status,
            "outFile": out_file,
            "bytes": total,
        }));
    }

    let mut text = String::new();
    let _ = reader.take(8 * 1024 * 1024).read_to_string(&mut text);
    Ok(json!({
        "status": status,
        "body": text,
    }))
}

fn run_http_sse(
    id: JsonValue,
    args: JsonValue,
    state: RpcState,
    reply: ReplyFn,
) {
    let key = id.to_string();
    let cancel = Arc::new(AtomicBool::new(false));
    if let Ok(mut map) = state.sse_cancels.lock() {
        map.insert(key.clone(), Arc::clone(&cancel));
    }

    let url = args
        .get("url")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    let method = args
        .get("method")
        .and_then(|v| v.as_str())
        .unwrap_or("POST")
        .to_uppercase();
    let timeout_sec = args.get("timeoutSec").and_then(|v| v.as_u64()).unwrap_or(90);

    let agent = ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(15))
        .timeout_read(Duration::from_secs(timeout_sec.clamp(5, 180)))
        .build();
    let mut req = agent.request(&method, &url);
    if let Some(hdrs) = args.get("headers").and_then(|v| v.as_object()) {
        for (k, v) in hdrs {
            if let Some(vs) = v.as_str() {
                req = req.set(k, vs);
            }
        }
    }
    let resp = match args.get("body").and_then(|v| v.as_str()) {
        Some(b) => req.send_string(b),
        None => req.call(),
    };

    match resp {
        Ok(r) => {
            let status = r.status();
            let reader = BufReader::new(r.into_reader());
            for line_res in reader.lines() {
                if cancel.load(Ordering::Relaxed) {
                    break;
                }
                let Ok(line) = line_res else { break };
                reply(json!({
                    "svc": "http",
                    "type": "chunk",
                    "id": id,
                    "status": status,
                    "line": line,
                }));
            }
            reply(json!({
                "svc": "http",
                "type": "done",
                "id": id,
                "ok": true,
                "status": status,
                "cancelled": cancel.load(Ordering::Relaxed),
            }));
        }
        Err(ureq::Error::Status(code, r)) => {
            let mut body = String::new();
            let _ = r.into_reader().take(65536).read_to_string(&mut body);
            reply(json!({
                "svc": "http",
                "type": "done",
                "id": id,
                "ok": false,
                "status": code,
                "error": body,
            }));
        }
        Err(e) => {
            reply(json!({
                "svc": "http",
                "type": "done",
                "id": id,
                "ok": false,
                "error": format!("sse error: {e}"),
            }));
        }
    }

    if let Ok(mut map) = state.sse_cancels.lock() {
        map.remove(&key);
    }
}

/// Dispatch an on-demand RPC request if `svc` is handled by `rpc`.
/// Returns `true` if handled (spawned on worker thread), `false` to fall through to embedded services.
pub fn try_handle(
    svc: &str,
    val: &JsonValue,
    state: &RpcState,
    reply: ReplyFn,
) -> bool {
    let cmd = val
        .get("cmd")
        .and_then(|v| v.as_str())
        .or_else(|| val.get("payload").and_then(|p| p.get("cmd")).and_then(|v| v.as_str()))
        .unwrap_or("");
    let id = val
        .get("id")
        .cloned()
        .or_else(|| val.get("payload").and_then(|p| p.get("id")).cloned())
        .unwrap_or(JsonValue::Null);
    let args = val
        .get("args")
        .cloned()
        .or_else(|| val.get("payload").and_then(|p| p.get("args")).cloned())
        .unwrap_or_else(|| json!({}));

    let is_rpc = match svc {
        "fs" | "http" | "notes" | "search" | "wall" | "pkg" | "cursor" | "shot" | "notify"
        | "memory" | "comp" => true,
        "clip" => matches!(cmd, "page" | "preview"),
        "hypr" => {
            matches!(cmd, "animations.apply")
                || (matches!(
                    cmd,
                    "dispatch"
                        | "hypr.dispatch"
                        | "eval"
                        | "hypr.eval"
                        | "eval_dispatch"
                        | "hypr.eval_dispatch"
                        | "keyword"
                        | "hypr.keyword"
                        | "batch"
                        | "hypr.batch"
                        | "monitors.apply"
                        | "hypr.monitors.apply"
                        | "cursor.set"
                        | "layout.switch"
                ) && compositor::shared_backend().name() != "hyprland")
        }
        "sysmon" => matches!(cmd, "battery" | "storage" | "discovery" | "smart"),
        "ctrl" => matches!(
            cmd,
            "powerProfile.get"
                | "powerProfile.set"
                | "systemd.schedule"
                | "systemd.cancel"
                | "systemd.status"
        ),
        "media" => matches!(
            cmd,
            "lyrics.probe"
                | "lyrics.get"
                | "lyrics.search"
                | "lyrics.select"
                | "lyrics.setOffset"
                | "lyrics.clearBinding"
        ),
        _ => false,
    };
    if !is_rpc {
        return false;
    }

    let svc_owned = svc.to_string();
    let cmd_owned = cmd.to_string();
    let st = state.clone();

    // Fast-path cancel without spawning
    if svc == "http" && cmd == "cancel" {
        let target_id = args
            .get("targetId")
            .cloned()
            .unwrap_or(JsonValue::Null)
            .to_string();
        if let Ok(map) = st.sse_cancels.lock() {
            if let Some(flag) = map.get(&target_id) {
                flag.store(true, Ordering::SeqCst);
            }
        }
        reply(json!({ "svc": "http", "type": "reply", "id": id, "ok": true }));
        return true;
    }

    thread::spawn(move || {
        if svc_owned == "http" && cmd_owned == "sse" {
            run_http_sse(id, args, st, reply);
            return;
        }

        let res: Result<JsonValue, String> = match (svc_owned.as_str(), cmd_owned.as_str()) {
            ("fs", "writeSecret") => {
                let p = args.get("path").and_then(|v| v.as_str()).unwrap_or("");
                let content = args.get("content").and_then(|v| v.as_str()).unwrap_or("");
                let path = Path::new(p);
                if p.is_empty() || !is_allowed_secret_path(path) {
                    Err("path outside allowed quickshell config dir".to_string())
                } else {
                    write_secret_atomic(path, content).map(|_| json!({ "written": true }))
                }
            }
            ("fs", "removeTemp") => {
                let p = args.get("path").and_then(|v| v.as_str()).unwrap_or("");
                let path = Path::new(p);
                if p.is_empty() || !is_allowed_temp_pin_path(path) {
                    Err("path not an allowed qsua temp file".to_string())
                } else {
                    let _ = fs::remove_file(path);
                    Ok(json!({ "removed": true }))
                }
            }
            ("http", "request" | "get") => run_http_request(&args),
            ("search", "query") => {
                let q = args.get("query").and_then(|v| v.as_str()).unwrap_or("");
                let lim = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(24) as usize;
                Ok(search_ctl::eval_query_json(q, lim))
            }
            ("search", "files") => {
                let q = args.get("query").and_then(|v| v.as_str()).unwrap_or("");
                let lim = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(30) as usize;
                let max_c = args
                    .get("maxCandidates")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(500) as usize;
                let budget = args.get("budgetMs").and_then(|v| v.as_u64()).unwrap_or(1200);
                let out = search_ctl::files::search_files(q, None, max_c, budget, lim);
                serde_json::to_value(out).map_err(|e| format!("serialize files: {e}"))
            }
            ("search", "reveal") => {
                let p = args.get("path").and_then(|v| v.as_str()).unwrap_or("");
                search_ctl::files::reveal_file(p).map(|_| json!({ "ok": true }))
            }
            ("search", "open") => {
                let p = args.get("path").and_then(|v| v.as_str()).unwrap_or("");
                search_ctl::files::open_file(p).map(|_| json!({ "ok": true }))
            }
            ("shot", "prelock") => {
                let deadline = args
                    .get("deadlineMs")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(400);
                shot_ctl::capture::capture_prelock(deadline)
                    .and_then(|r| serde_json::to_value(r).map_err(|e| format!("serialize: {e}")))
            }
            ("shot", "prelock_cleanup") => {
                let gen = args.get("gen").and_then(|v| v.as_str());
                let n = shot_ctl::capture::cleanup_prelock(gen);
                Ok(json!({ "removed": n }))
            }
            ("shot", "save_file") => {
                let src = args.get("sourcePath").and_then(|v| v.as_str()).unwrap_or("");
                if src.is_empty() {
                    Err("missing sourcePath".to_string())
                } else {
                    shot_ctl::render::save_existing_png(src)
                        .map(|saved| json!({ "savedPath": saved }))
                }
            }
            ("comp", "snapshot") => {
                let b = compositor::shared_backend();
                b.snapshot()
                    .and_then(|s| serde_json::to_value(s).map_err(|e| format!("serialize: {e}")))
            }
            ("comp", "capabilities") => {
                let b = compositor::shared_backend();
                Ok(json!({
                    "backend": b.name(),
                    "capabilities": b.capabilities(),
                }))
            }
            ("comp", "focused-output" | "focusedOutput") => {
                let b = compositor::shared_backend();
                Ok(json!({ "output": b.focused_output() }))
            }
            ("comp", "action") => {
                let b = compositor::shared_backend();
                serde_json::from_value::<compositor::Action>(args.clone())
                    .map_err(|e| format!("invalid comp.action payload: {e}"))
                    .and_then(|act| b.action(act))
            }
            ("comp", "raw") => {
                let b = compositor::shared_backend();
                let raw_cmd = args
                    .get("cmd")
                    .or_else(|| args.get("rawCmd"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("");
                let raw_args = args.get("args").unwrap_or(&args);
                b.raw(raw_cmd, raw_args)
            }
            ("hypr", "animations.apply") => {
                let b = compositor::shared_backend();
                if b.name() != "hyprland" {
                    Err(format!("unsupported on {}", b.name()))
                } else {
                    hypr_d::anim::apply_hypr_animations(&args)
                }
            }
            ("hypr", _) => {
                let b = compositor::shared_backend();
                Err(format!("unsupported on {}", b.name()))
            }
            ("notify", "archive.append") => notify_archive_store().append(&args),
            ("notify", "archive.page") => {
                let offset = args.get("offset").and_then(|v| v.as_u64()).unwrap_or(0) as usize;
                let limit = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(50) as usize;
                let query = args.get("query").and_then(|v| v.as_str());
                notify_archive_store().page(offset, limit, query)
            }
            ("notify", "archive.remove") => {
                let id = args.get("id").and_then(|v| v.as_u64()).unwrap_or(0);
                notify_archive_store().remove(id)
            }
            ("notify", "archive.clear") => notify_archive_store().clear(),
            ("memory", "status") => {
                let threshold = args
                    .get("thresholdMiB")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(420);
                let snap = crate::perf::collect_perf_snapshot(None, threshold);
                serde_json::to_value(snap).map_err(|e| format!("serialize perf: {e}"))
            }
            ("wall", "page") => {
                let folder = args.get("folder").and_then(|v| v.as_str()).unwrap_or("");
                let query = args.get("query").and_then(|v| v.as_str());
                let offset = args.get("offset").and_then(|v| v.as_u64()).unwrap_or(0) as usize;
                let limit = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(60) as usize;
                let sort = args.get("sort").and_then(|v| v.as_str());
                if folder.is_empty() {
                    Err("missing folder".to_string())
                } else {
                    wall_ctl::page_folder(folder, query, offset, limit, sort)
                }
            }
            ("wall", "stats") => {
                let folder = args.get("folder").and_then(|v| v.as_str()).unwrap_or("");
                if folder.is_empty() {
                    Err("missing folder".to_string())
                } else {
                    wall_ctl::stats_folder(folder)
                }
            }
            ("clip", "page") => {
                let offset = args.get("offset").and_then(|v| v.as_u64()).unwrap_or(0) as usize;
                let limit = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(50) as usize;
                let query = args.get("query").and_then(|v| v.as_str());
                let filter = args.get("filter").and_then(|v| v.as_str());
                let st = clip_d::store::ClipStore::open_default();
                Ok(clip_d::store::page_entries(
                    st.entries(),
                    offset,
                    limit,
                    query,
                    filter,
                ))
            }
            ("clip", "preview") => {
                let id = args.get("id").and_then(|v| v.as_str()).unwrap_or("");
                let max_w = args.get("maxW").and_then(|v| v.as_u64()).unwrap_or(320) as u32;
                let max_h = args.get("maxH").and_then(|v| v.as_u64()).unwrap_or(200) as u32;
                let root = clip_d::store::default_store_dir();
                let st = clip_d::store::ClipStore::open_default();
                match st.entries().iter().find(|e| e.id == id) {
                    Some(entry) => clip_d::store::ensure_preview(&root, entry, max_w, max_h)
                        .map(|path| json!({ "id": id, "preview": path })),
                    None => Err("entry not found".to_string()),
                }
            }
            ("media", "lyrics.get") => {
                let track_key = args.get("trackKey").and_then(|v| v.as_str()).unwrap_or("");
                let player = args.get("player").and_then(|v| v.as_str()).unwrap_or("");
                let artist = args.get("artist").and_then(|v| v.as_str()).unwrap_or("");
                let title = args.get("title").and_then(|v| v.as_str()).unwrap_or("");
                let album = args.get("album").and_then(|v| v.as_str()).unwrap_or("");
                let duration = args.get("duration").and_then(|v| v.as_f64()).unwrap_or(0.0);
                let url = args.get("url").and_then(|v| v.as_str()).unwrap_or("");
                let force = args.get("force").and_then(|v| v.as_bool()).unwrap_or(false);
                Ok(media_d::lyrics::get_lyrics_unified(
                    track_key, player, artist, title, album, duration, url, force,
                ))
            }
            ("media", "lyrics.search") => {
                let query = args.get("query").and_then(|v| v.as_str()).unwrap_or("");
                let duration = args.get("duration").and_then(|v| v.as_f64()).unwrap_or(0.0);
                Ok(media_d::lyrics::search_lyrics_manual(query, duration))
            }
            ("media", "lyrics.select") => {
                let track_key = args.get("trackKey").and_then(|v| v.as_str()).unwrap_or("");
                let cand = args.get("candidate").cloned().unwrap_or(JsonValue::Null);
                media_d::lyrics::select_lyrics_candidate(track_key, &cand)
            }
            ("media", "lyrics.setOffset") => {
                let track_key = args.get("trackKey").and_then(|v| v.as_str()).unwrap_or("");
                let offset_ms = args.get("offsetMs").and_then(|v| v.as_i64()).unwrap_or(0);
                media_d::lyrics::set_lyrics_offset(track_key, offset_ms)
            }
            ("media", "lyrics.clearBinding") => {
                let track_key = args.get("trackKey").and_then(|v| v.as_str()).unwrap_or("");
                media_d::lyrics::clear_lyrics_binding(track_key)
            }
            ("wall", "analyze") => {
                let p = args.get("path").and_then(|v| v.as_str()).unwrap_or("");
                let mw = args
                    .get("monitorW")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(1920) as u32;
                let mh = args
                    .get("monitorH")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(1080) as u32;
                let tb = args
                    .get("topBarPx")
                    .and_then(|v| v.as_u64())
                    .unwrap_or(48) as u32;
                if p.is_empty() {
                    Err("missing path".to_string())
                } else {
                    wall_ctl::analyze::analyze_file(Path::new(p), mw, mh, tb)
                        .and_then(|r| serde_json::to_value(r).map_err(|e| format!("serialize: {e}")))
                }
            }
            ("search", other) => {
                let mut cli = vec!["search".to_string(), other.to_string()];
                if let Some(arr) = args.get("argv").and_then(|v| v.as_array()) {
                    for a in arr {
                        if let Some(s) = a.as_str() {
                            cli.push(s.to_string());
                        }
                    }
                }
                run_self_capture(&cli, None).map(|(code, out, err)| {
                    let parsed = serde_json::from_str::<JsonValue>(out.trim())
                        .unwrap_or(JsonValue::String(out));
                    json!({ "code": code, "data": parsed, "stderr": err })
                })
            }
            ("sysmon", "battery") => Ok(read_extended_battery()),
            ("sysmon", "storage") => {
                run_self_capture(&["sysmon".into(), "--once-storage".into()], None).and_then(
                    |(code, out, err)| {
                        if code == 0 {
                            serde_json::from_str::<JsonValue>(out.trim())
                                .map_err(|e| format!("parse storage: {e}"))
                        } else {
                            Err(err)
                        }
                    },
                )
            }
            ("sysmon", "discovery") => {
                run_self_capture(&["sysmon".into(), "--once-discovery".into()], None).and_then(
                    |(code, out, err)| {
                        if code == 0 {
                            serde_json::from_str::<JsonValue>(out.trim())
                                .map_err(|e| format!("parse discovery: {e}"))
                        } else {
                            Err(err)
                        }
                    },
                )
            }
            ("sysmon", "smart") => {
                let dev = args.get("device").and_then(|v| v.as_str()).unwrap_or("");
                if !dev.starts_with("/dev/") || dev.contains("..") {
                    Err("invalid block device".to_string())
                } else {
                    match Command::new("smartctl")
                        .args(["-H", "-A", "-j", dev])
                        .stdin(Stdio::null())
                        .stdout(Stdio::piped())
                        .stderr(Stdio::piped())
                        .output()
                    {
                        Ok(out) => {
                            let s = String::from_utf8_lossy(&out.stdout);
                            Ok(serde_json::from_str::<JsonValue>(&s)
                                .unwrap_or_else(|_| json!({ "raw": s.to_string() })))
                        }
                        Err(e) => Err(format!("smartctl: {e}")),
                    }
                }
            }
            ("ctrl", "powerProfile.get") => Ok(read_platform_profile()),
            ("ctrl", "powerProfile.set") => {
                let prof = args.get("profile").and_then(|v| v.as_str()).unwrap_or("balanced");
                set_platform_profile(prof).map(|p| json!({ "profile": p }))
            }
            ("ctrl", "systemd.status") => {
                let cur = st.power_timer.lock().ok().and_then(|g| g.clone());
                match cur {
                    Some(t) => {
                        let now_ms = SystemTime::now()
                            .duration_since(UNIX_EPOCH)
                            .map(|d| d.as_millis() as u64)
                            .unwrap_or(0);
                        let rem = t.target_epoch_ms.saturating_sub(now_ms) / 1000;
                        Ok(json!({ "active": true, "action": t.action, "remainingSec": rem }))
                    }
                    None => Ok(json!({ "active": false })),
                }
            }
            ("ctrl", "systemd.cancel") => {
                if let Ok(mut g) = st.power_timer.lock() {
                    if let Some(t) = g.take() {
                        t.cancel.store(true, Ordering::SeqCst);
                    }
                }
                Ok(json!({ "active": false }))
            }
            ("ctrl", "systemd.schedule") => {
                let action = args
                    .get("action")
                    .and_then(|v| v.as_str())
                    .unwrap_or("poweroff")
                    .to_string();
                let delay_sec = args.get("delaySec").and_then(|v| v.as_u64()).unwrap_or(60);
                let cancel = Arc::new(AtomicBool::new(false));
                let now_ms = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map(|d| d.as_millis() as u64)
                    .unwrap_or(0);
                let target_ms = now_ms + delay_sec * 1000;
                if let Ok(mut g) = st.power_timer.lock() {
                    if let Some(old) = g.take() {
                        old.cancel.store(true, Ordering::SeqCst);
                    }
                    *g = Some(PowerTimerState {
                        action: action.clone(),
                        target_epoch_ms: target_ms,
                        cancel: Arc::clone(&cancel),
                    });
                }
                let st_bg = st.clone();
                let act_bg = action.clone();
                thread::spawn(move || {
                    let mut left = delay_sec;
                    while left > 0 && !cancel.load(Ordering::Relaxed) {
                        thread::sleep(Duration::from_secs(1));
                        left = left.saturating_sub(1);
                    }
                    if !cancel.load(Ordering::Relaxed) {
                        let _ = Command::new("systemctl").arg(&act_bg).status();
                    }
                    if let Ok(mut g) = st_bg.power_timer.lock() {
                        if g.as_ref().map(|t| Arc::ptr_eq(&t.cancel, &cancel)).unwrap_or(false) {
                            *g = None;
                        }
                    }
                });
                Ok(json!({ "active": true, "action": action, "delaySec": delay_sec }))
            }
            ("media", "lyrics.probe") => {
                let path = args.get("path").and_then(|v| v.as_str()).unwrap_or("");
                if path.is_empty() {
                    Err("missing path".to_string())
                } else {
                    match Command::new("ffprobe")
                        .args(["-v", "quiet", "-print_format", "json", "-show_format", path])
                        .stdin(Stdio::null())
                        .stdout(Stdio::piped())
                        .stderr(Stdio::null())
                        .output()
                    {
                        Ok(out) => {
                            let s = String::from_utf8_lossy(&out.stdout);
                            Ok(serde_json::from_str::<JsonValue>(&s).unwrap_or_else(|_| json!({})))
                        }
                        Err(e) => Err(format!("ffprobe: {e}")),
                    }
                }
            }
            ("notes" | "wall" | "pkg" | "cursor", _) => {
                let mut cli = vec![svc_owned.clone()];
                if !cmd_owned.is_empty() && cmd_owned != "exec" {
                    cli.push(cmd_owned.clone());
                }
                if let Some(arr) = args.get("argv").and_then(|v| v.as_array()) {
                    for a in arr {
                        if let Some(s) = a.as_str() {
                            cli.push(s.to_string());
                        }
                    }
                }
                let stdin_data = args.get("stdin").and_then(|v| v.as_str());
                run_self_capture(&cli, stdin_data).map(|(code, out, err)| {
                    let parsed = serde_json::from_str::<JsonValue>(out.trim())
                        .unwrap_or(JsonValue::String(out));
                    json!({ "code": code, "data": parsed, "stderr": err })
                })
            }
            _ => Err(format!("unknown rpc {svc_owned}.{cmd_owned}")),
        };

        match res {
            Ok(data) => reply(json!({
                "svc": svc_owned,
                "type": "reply",
                "id": id,
                "ok": true,
                "data": data,
            })),
            Err(err) => reply(json!({
                "svc": svc_owned,
                "type": "reply",
                "id": id,
                "ok": false,
                "error": err,
            })),
        }
        if matches!(svc_owned.as_str(), "wall" | "clip" | "shot" | "pkg") {
            trim_heap();
        }
    });

    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::MetadataExt;

    #[test]
    fn write_secret_creates_0600_file_atomically() {
        let dir = env::temp_dir().join(format!("qsua-rpc-test-{}", std::process::id()));
        let target = dir.join("ai_secrets.json");
        write_secret_atomic(&target, r#"{"key":"secret"}"#).unwrap();
        let meta = fs::metadata(&target).unwrap();
        assert_eq!(meta.mode() & 0o777, 0o600);
        assert_eq!(fs::read_to_string(&target).unwrap(), r#"{"key":"secret"}"#);
        let _ = fs::remove_dir_all(&dir);
    }
}
