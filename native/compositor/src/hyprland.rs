//! Hyprland backend implemented over `hypr-ipc`.
//!
//! Supports both Hyprland 0.57+ Lua config (`config_mode == "lua"`) and
//! classic `hyprland.conf` (`config_mode == "classic"`).

use crate::{
    Action, ActiveWindow, Capabilities, CompEvent, CompositorBackend, LayoutState, Monitor,
    MonitorRule, Rect, SharingState, Snapshot, Window, Workspace, WsId,
};
use hypr_ipc::ConfigMode;
use serde_json::{json, Value as JsonValue};
use std::collections::HashMap;
use std::io::{BufRead, BufReader};
use std::os::unix::net::UnixStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

pub struct HyprlandBackend {
    sharing: Mutex<SharingState>,
}

impl Default for HyprlandBackend {
    fn default() -> Self {
        Self::new()
    }
}

impl HyprlandBackend {
    pub fn new() -> Self {
        Self {
            sharing: Mutex::new(SharingState::default()),
        }
    }

    fn current_sharing(&self) -> SharingState {
        self.sharing
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default()
    }
}

fn ws_id_from_obj(ws: Option<&JsonValue>) -> WsId {
    let Some(w) = ws else {
        return String::new();
    };
    let id_num = w.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
    let name = w.get("name").and_then(|v| v.as_str()).unwrap_or("");
    if name.starts_with("special:") {
        name.to_string()
    } else if id_num != 0 {
        id_num.to_string()
    } else if !name.is_empty() {
        name.to_string()
    } else {
        String::new()
    }
}

pub fn normalize_monitors(val: &JsonValue) -> Vec<Monitor> {
    let Some(arr) = val.as_array() else {
        return Vec::new();
    };
    arr.iter()
        .map(|m| {
            let name = m
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let active_ws = ws_id_from_obj(m.get("activeWorkspace"));
            let special_raw = m.get("specialWorkspace");
            let special_id = ws_id_from_obj(special_raw);
            let special_workspace = if special_id.is_empty() || special_id == "0" {
                None
            } else {
                Some(special_id)
            };
            Monitor {
                name,
                x: m.get("x").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
                y: m.get("y").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
                width: m.get("width").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
                height: m.get("height").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
                scale: m.get("scale").and_then(|v| v.as_f64()).unwrap_or(1.0),
                transform: m.get("transform").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
                focused: m.get("focused").and_then(|v| v.as_bool()).unwrap_or(false),
                active_workspace: active_ws,
                special_workspace,
            }
        })
        .collect()
}

pub fn normalize_workspaces(val: &JsonValue, active_ws_id: &str) -> Vec<Workspace> {
    let Some(arr) = val.as_array() else {
        return Vec::new();
    };
    let mut out: Vec<Workspace> = arr
        .iter()
        .map(|w| {
            let num_id = w.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
            let name = w
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let special = num_id < 0 || name.starts_with("special:");
            let id = if name.starts_with("special:") {
                name.clone()
            } else if num_id != 0 {
                num_id.to_string()
            } else {
                name.clone()
            };
            let active = !active_ws_id.is_empty() && (id == active_ws_id || name == active_ws_id);
            Workspace {
                id,
                idx: num_id as i32,
                name,
                monitor: w
                    .get("monitor")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string(),
                windows: w.get("windows").and_then(|v| v.as_u64()).unwrap_or(0) as u32,
                active,
                special,
            }
        })
        .collect();
    out.sort_by_key(|w| (w.special, w.idx));
    out
}

pub fn normalize_windows(val: &JsonValue, monitors: &[Monitor]) -> Vec<Window> {
    let Some(arr) = val.as_array() else {
        return Vec::new();
    };
    let mon_by_idx: HashMap<i64, &str> = monitors
        .iter()
        .enumerate()
        .map(|(i, m)| (i as i64, m.name.as_str()))
        .collect();

    arr.iter()
        .map(|c| {
            let id = c
                .get("address")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let app_id = c
                .get("class")
                .and_then(|v| v.as_str())
                .or_else(|| c.get("initialClass").and_then(|v| v.as_str()))
                .unwrap_or("")
                .to_string();
            let title = c
                .get("title")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let workspace = ws_id_from_obj(c.get("workspace"));
            let monitor = if let Some(s) = c.get("monitor").and_then(|v| v.as_str()) {
                s.to_string()
            } else if let Some(idx) = c.get("monitor").and_then(|v| v.as_i64()) {
                mon_by_idx
                    .get(&idx)
                    .copied()
                    .unwrap_or("")
                    .to_string()
            } else {
                String::new()
            };
            let floating = c.get("floating").and_then(|v| v.as_bool()).unwrap_or(false);
            let fs_num = match c.get("fullscreen") {
                Some(JsonValue::Number(n)) => n.as_u64().unwrap_or(0) as u8,
                Some(JsonValue::Bool(true)) => 2,
                _ => 0,
            };
            let mapped = c.get("mapped").and_then(|v| v.as_bool()).unwrap_or(true);
            let hidden = c.get("hidden").and_then(|v| v.as_bool()).unwrap_or(false);
            let rect = match (
                c.get("at").and_then(|v| v.as_array()),
                c.get("size").and_then(|v| v.as_array()),
            ) {
                (Some(at), Some(sz)) if at.len() >= 2 && sz.len() >= 2 => Some(Rect {
                    x: at[0].as_i64().unwrap_or(0) as i32,
                    y: at[1].as_i64().unwrap_or(0) as i32,
                    w: sz[0].as_i64().unwrap_or(0) as i32,
                    h: sz[1].as_i64().unwrap_or(0) as i32,
                }),
                _ => None,
            };
            let pid = c
                .get("pid")
                .and_then(|v| v.as_i64())
                .and_then(|p| if p > 0 { Some(p as u32) } else { None });
            Window {
                id,
                app_id,
                title,
                workspace,
                monitor,
                floating,
                fullscreen: fs_num,
                mapped,
                hidden,
                rect,
                pid,
            }
        })
        .collect()
}

pub fn normalize_active_window(val: &JsonValue) -> ActiveWindow {
    let address = val
        .get("address")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let app_id = val
        .get("class")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let title = val
        .get("title")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let workspace = ws_id_from_obj(val.get("workspace"));
    let (fullscreen, fullscreen_mode) = match val.get("fullscreen") {
        Some(JsonValue::Number(n)) => {
            let m = n.as_u64().unwrap_or(0) as u8;
            (m > 0, m)
        }
        Some(JsonValue::Bool(b)) => (*b, if *b { 2 } else { 0 }),
        _ => (false, 0),
    };
    ActiveWindow {
        id: address,
        app_id,
        title,
        workspace,
        fullscreen,
        fullscreen_mode,
    }
}

pub fn normalize_layout(devices: &JsonValue) -> LayoutState {
    let Some(kbs) = devices.get("keyboards").and_then(|v| v.as_array()) else {
        return LayoutState::default();
    };
    let kb = kbs
        .iter()
        .find(|k| k.get("main").and_then(|v| v.as_bool()).unwrap_or(false))
        .or_else(|| kbs.first());
    let Some(kb) = kb else {
        return LayoutState::default();
    };
    LayoutState {
        keyboard: kb
            .get("name")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string(),
        keymap: kb
            .get("active_keymap")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string(),
        layout_string: kb
            .get("layout")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string(),
        active_index: kb
            .get("active_layout_index")
            .and_then(|v| v.as_i64())
            .unwrap_or(0),
    }
}

#[allow(clippy::too_many_arguments)]
pub fn build_snapshot(
    monitors_raw: &JsonValue,
    workspaces_raw: &JsonValue,
    clients_raw: &JsonValue,
    active_ws_raw: &JsonValue,
    active_win_raw: &JsonValue,
    devices_raw: &JsonValue,
    version: String,
    config_mode: String,
    sharing: SharingState,
) -> Snapshot {
    let monitors = normalize_monitors(monitors_raw);
    let active_workspace = {
        let from_aw = ws_id_from_obj(Some(active_ws_raw));
        if !from_aw.is_empty() {
            from_aw
        } else {
            monitors
                .iter()
                .find(|m| m.focused)
                .map(|m| m.active_workspace.clone())
                .unwrap_or_default()
        }
    };
    let workspaces = normalize_workspaces(workspaces_raw, &active_workspace);
    let windows = normalize_windows(clients_raw, &monitors);
    let active_window = normalize_active_window(active_win_raw);
    let fullscreen = active_window.fullscreen;
    let fullscreen_mode = active_window.fullscreen_mode;
    let true_fullscreen = fullscreen && fullscreen_mode >= 2;
    let layout = normalize_layout(devices_raw);
    let sharing_app = if sharing.active {
        sharing.name.clone()
    } else {
        String::new()
    };

    Snapshot {
        backend: "hyprland".to_string(),
        version,
        config_mode,
        capabilities: hyprland_capabilities(),
        monitors,
        workspaces,
        windows,
        active_workspace,
        active_window,
        layout,
        fullscreen,
        fullscreen_mode,
        true_fullscreen,
        sharing,
        sharing_app,
    }
}

pub fn hyprland_capabilities() -> Capabilities {
    Capabilities {
        workspaces: true,
        special_workspaces: true,
        window_geometry: true,
        fullscreen_state: true,
        screencast_event: true,
        runtime_keyword: true,
        monitor_apply: true,
        cursor_zoom: true,
        anim_sync: true,
        window_thumbnails: true,
        global_shortcuts: true,
    }
}

fn format_monitor_rule(rule: &MonitorRule) -> String {
    if rule.disabled {
        return format!("{},disable", rule.output);
    }
    let mode = rule.mode.as_deref().unwrap_or("preferred");
    let pos = rule.position.as_deref().unwrap_or("auto");
    let scale = rule
        .scale
        .map(|s| format!("{s}"))
        .unwrap_or_else(|| "1".to_string());
    let mut out = format!("{},{mode},{pos},{scale}", rule.output);
    if let Some(t) = rule.transform {
        out.push_str(&format!(",transform,{t}"));
    }
    out
}

fn parse_screencast(data: &str) -> SharingState {
    let parts: Vec<&str> = data.split(',').collect();
    let active = parts.first().copied().unwrap_or("0").trim() == "1";
    let kind = match parts.get(1).copied().unwrap_or("0").trim() {
        "0" => "monitor",
        "1" => "window",
        _ => "screen",
    }
    .to_string();
    let name = if parts.len() > 2 {
        parts[2..].join(",").trim().to_string()
    } else {
        String::new()
    };
    SharingState { active, kind, name }
}

fn lua_escape(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"")
}

fn run_keyword(key: &str, value: &str) -> Result<String, String> {
    match hypr_ipc::config_mode() {
        ConfigMode::Lua => {
            if key == "monitor" {
                hypr_ipc::apply_monitors_lua(&[value.to_string()])
            } else if let Some((sec, field)) = key.split_once(':') {
                let sec_e = lua_escape(sec);
                let field_e = lua_escape(field);
                let val_lua = if value == "true"
                    || value == "false"
                    || value.parse::<f64>().is_ok()
                {
                    value.to_string()
                } else {
                    format!("\"{}\"", lua_escape(value))
                };
                hypr_ipc::eval(&format!(
                    "hl.config({{ [\"{sec_e}\"] = {{ [\"{field_e}\"] = {val_lua} }} }})"
                ))
            } else {
                hypr_ipc::request(&format!("keyword {key} {value}"))
            }
        }
        ConfigMode::Classic => {
            let resp = hypr_ipc::request(&format!("keyword {key} {value}"))?;
            if hypr_ipc::is_error_response(&resp) {
                Err(resp.trim().to_string())
            } else {
                Ok(resp)
            }
        }
    }
}

impl CompositorBackend for HyprlandBackend {
    fn name(&self) -> &'static str {
        "hyprland"
    }

    fn capabilities(&self) -> Capabilities {
        hyprland_capabilities()
    }

    fn snapshot(&self) -> Result<Snapshot, String> {
        let batch = hypr_ipc::batch_json(&[
            "j/monitors",
            "j/workspaces",
            "j/clients",
            "j/activeworkspace",
            "j/activewindow",
            "j/devices",
        ])?;
        let get = |i: usize| batch.get(i).cloned().unwrap_or(JsonValue::Null);
        let mode = hypr_ipc::config_mode().as_str().to_string();
        let version = hypr_ipc::hypr_version();
        Ok(build_snapshot(
            &get(0),
            &get(1),
            &get(2),
            &get(3),
            &get(4),
            &get(5),
            version,
            mode,
            self.current_sharing(),
        ))
    }

    fn run_events(
        &self,
        stop: Arc<AtomicBool>,
        on_event: Box<dyn Fn(CompEvent) + Send + Sync>,
    ) -> Result<(), String> {
        while !stop.load(Ordering::Relaxed) {
            let Some(dir) = hypr_ipc::hypr_dir() else {
                thread::sleep(Duration::from_millis(500));
                continue;
            };
            let sock = dir.join(".socket2.sock");
            let Ok(stream) = UnixStream::connect(&sock) else {
                thread::sleep(Duration::from_millis(500));
                continue;
            };
            let _ = stream.set_read_timeout(Some(Duration::from_millis(500)));
            let mut reader = BufReader::new(stream);
            let mut line = String::new();
            while !stop.load(Ordering::Relaxed) {
                line.clear();
                match reader.read_line(&mut line) {
                    Ok(0) => break,
                    Ok(_) => {
                        let trimmed = line.trim_end_matches(['\r', '\n']);
                        let Some((ev, data)) = trimmed.split_once(">>") else {
                            continue;
                        };
                        match ev {
                            "monitoradded" | "monitorremoved" | "monitoraddedv2"
                            | "monitorremovedv2" => on_event(CompEvent::Monitors),
                            "workspace" | "workspacev2" | "createworkspace"
                            | "createworkspacev2" | "destroyworkspace" | "destroyworkspacev2"
                            | "moveworkspace" | "moveworkspacev2" | "renameworkspace"
                            | "focusedmon" | "focusedmonv2" | "activespecial"
                            | "activespecialv2" => on_event(CompEvent::Workspaces),
                            "openwindow" | "closewindow" | "movewindow" | "movewindowv2"
                            | "changefloatingmode" | "windowtitle" | "windowtitlev2" => {
                                on_event(CompEvent::Windows)
                            }
                            "activewindow" | "activewindowv2" => on_event(CompEvent::ActiveWindow),
                            "fullscreen" => on_event(CompEvent::Fullscreen),
                            "activelayout" => on_event(CompEvent::Layout),
                            "screencast" => {
                                let st = parse_screencast(data);
                                if let Ok(mut g) = self.sharing.lock() {
                                    *g = st.clone();
                                }
                                on_event(CompEvent::Sharing { state: st });
                            }
                            _ => {}
                        }
                    }
                    Err(e)
                        if e.kind() == std::io::ErrorKind::WouldBlock
                            || e.kind() == std::io::ErrorKind::TimedOut =>
                    {
                        continue;
                    }
                    Err(_) => break,
                }
            }
        }
        Ok(())
    }

    fn action(&self, act: Action) -> Result<JsonValue, String> {
        let resp = match act {
            Action::FocusWindow { id } => {
                let addr = if id.starts_with("address:") {
                    id
                } else if id.starts_with("0x") {
                    format!("address:{id}")
                } else {
                    format!("address:0x{id}")
                };
                hypr_ipc::dispatch("focuswindow", &addr)?
            }
            Action::CloseWindow { id } => {
                let addr = if id.starts_with("address:") {
                    id
                } else if id.starts_with("0x") {
                    format!("address:{id}")
                } else {
                    format!("address:0x{id}")
                };
                hypr_ipc::dispatch("closewindow", &addr)?
            }
            Action::FocusWorkspace { id } => {
                if let Some(special_name) = id.strip_prefix("special:") {
                    hypr_ipc::dispatch("togglespecialworkspace", special_name)?
                } else {
                    hypr_ipc::dispatch("workspace", &id)?
                }
            }
            Action::MoveWindowToWorkspace { id, ws } => {
                if id.is_empty() {
                    hypr_ipc::dispatch("movetoworkspace", &ws)?
                } else {
                    let addr = if id.starts_with("address:") {
                        id
                    } else if id.starts_with("0x") {
                        format!("address:{id}")
                    } else {
                        format!("address:0x{id}")
                    };
                    hypr_ipc::dispatch("movetoworkspace", &format!("{ws},{addr}"))?
                }
            }
            Action::ToggleFullscreen { mode } => {
                let arg = mode.map(|m| m.to_string()).unwrap_or_else(|| "0".to_string());
                hypr_ipc::dispatch("fullscreen", &arg)?
            }
            Action::ToggleFloating { id } => {
                let arg = match id {
                    Some(ref raw) if !raw.is_empty() => {
                        if raw.starts_with("address:") {
                            raw.clone()
                        } else if raw.starts_with("0x") {
                            format!("address:{raw}")
                        } else {
                            format!("address:0x{raw}")
                        }
                    }
                    _ => String::new(),
                };
                hypr_ipc::dispatch("togglefloating", &arg)?
            }
            Action::NextLayout => hypr_ipc::switchxkblayout("all", "next")?,
            Action::SetLayout { index } => {
                hypr_ipc::switchxkblayout("all", &index.to_string())?
            }
            Action::ApplyMonitors { rules } => {
                let formatted: Vec<String> = rules.iter().map(format_monitor_rule).collect();
                hypr_ipc::apply_monitors(&formatted)?
            }
            Action::SetCursor { theme, size } => hypr_ipc::setcursor(&theme, size)?,
            Action::CursorZoom { factor } => {
                run_keyword("cursor:zoom_factor", &format!("{factor:.3}"))?
            }
            Action::Exec { cmd } => hypr_ipc::dispatch("exec", &cmd)?,
        };
        Ok(json!({ "response": resp }))
    }

    fn raw(&self, cmd: &str, args: &JsonValue) -> Result<JsonValue, String> {
        match cmd {
            "dispatch" => {
                let dispatcher = args
                    .get("dispatcher")
                    .and_then(|v| v.as_str())
                    .unwrap_or("");
                let arg = args.get("arg").and_then(|v| v.as_str()).unwrap_or("");
                if dispatcher.is_empty() {
                    return Err("missing dispatcher".to_string());
                }
                let r = hypr_ipc::dispatch(dispatcher, arg)?;
                Ok(json!({ "response": r }))
            }
            "keyword" => {
                let key = args.get("key").and_then(|v| v.as_str()).unwrap_or("");
                let value = args.get("value").and_then(|v| v.as_str()).unwrap_or("");
                if key.is_empty() {
                    return Err("missing key".to_string());
                }
                let r = run_keyword(key, value)?;
                Ok(json!({ "response": r }))
            }
            "eval" => {
                let code = args
                    .get("code")
                    .and_then(|v| v.as_str())
                    .or_else(|| args.get("lua").and_then(|v| v.as_str()))
                    .unwrap_or("");
                if code.is_empty() {
                    return Err("missing lua code".to_string());
                }
                let r = hypr_ipc::eval(code)?;
                Ok(json!({ "response": r }))
            }
            "batch" => {
                let cmds: Vec<String> = args
                    .get("commands")
                    .and_then(|v| v.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|v| v.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                let r = hypr_ipc::batch(&cmds)?;
                Ok(json!({ "response": r }))
            }
            "query" => {
                let q = args.get("query").and_then(|v| v.as_str()).unwrap_or("");
                if q.is_empty() {
                    return Err("missing query".to_string());
                }
                Ok(hypr_ipc::json(q))
            }
            other => Err(format!("unknown hyprland raw command: {other}")),
        }
    }
}
