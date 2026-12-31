//! Niri IPC backend implemented directly over `$NIRI_SOCKET` (line-delimited JSON,
//! no external `niri-ipc` crate so unknown/new fields never break deserialization).

use crate::{
    Action, ActiveWindow, Capabilities, CompEvent, CompositorBackend, LayoutState, Monitor, Rect,
    SharingState, Snapshot, Window, Workspace, WsId,
};
use serde_json::{json, Value as JsonValue};
use std::collections::HashMap;
use std::env;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

#[derive(Debug, Default)]
pub struct NiriBackend;

impl NiriBackend {
    pub fn new() -> Self {
        Self
    }
}

fn niri_socket_path() -> Option<PathBuf> {
    env::var("NIRI_SOCKET")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
}

fn niri_request(req: &JsonValue) -> Result<JsonValue, String> {
    let sock = niri_socket_path().ok_or_else(|| "NIRI_SOCKET not set".to_string())?;
    let mut stream = UnixStream::connect(&sock)
        .map_err(|e| format!("failed to connect to {}: {e}", sock.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));

    let mut line = serde_json::to_string(req).map_err(|e| e.to_string())?;
    line.push('\n');
    stream
        .write_all(line.as_bytes())
        .map_err(|e| e.to_string())?;
    stream.flush().map_err(|e| e.to_string())?;

    let mut reader = BufReader::new(stream);
    let mut resp_line = String::new();
    reader
        .read_line(&mut resp_line)
        .map_err(|e| e.to_string())?;
    let val: JsonValue = serde_json::from_str(resp_line.trim())
        .map_err(|e| format!("invalid niri JSON reply: {e}"))?;
    if let Some(err) = val.get("Err") {
        return Err(err
            .as_str()
            .map(|s| s.to_string())
            .unwrap_or_else(|| err.to_string()));
    }
    Ok(val.get("Ok").cloned().unwrap_or(val))
}

fn unwrap_variant<'a>(val: &'a JsonValue, key: &str) -> &'a JsonValue {
    val.get("Ok")
        .and_then(|ok| ok.get(key))
        .or_else(|| val.get(key))
        .unwrap_or(val)
}

fn parse_niri_transform(val: Option<&JsonValue>) -> i32 {
    match val.and_then(|v| v.as_str()).unwrap_or("Normal") {
        "_90" | "90" => 1,
        "_180" | "180" => 2,
        "_270" | "270" => 3,
        "Flipped" => 4,
        "Flipped90" => 5,
        "Flipped180" => 6,
        "Flipped270" => 7,
        _ => 0,
    }
}

pub fn normalize_outputs(
    outputs_raw: &JsonValue,
    active_ws_by_output: &HashMap<String, WsId>,
    focused_output: &str,
) -> Vec<Monitor> {
    let inner = unwrap_variant(outputs_raw, "Outputs");
    let Some(map) = inner.as_object() else {
        return Vec::new();
    };
    let mut out: Vec<Monitor> = map
        .iter()
        .map(|(key, o)| {
            let name = o
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or(key.as_str())
                .to_string();
            let logical = o.get("logical");
            let x = logical
                .and_then(|l| l.get("x"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0) as i32;
            let y = logical
                .and_then(|l| l.get("y"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0) as i32;
            let width = logical
                .and_then(|l| l.get("width"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0) as i32;
            let height = logical
                .and_then(|l| l.get("height"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0) as i32;
            let scale = logical
                .and_then(|l| l.get("scale"))
                .and_then(|v| v.as_f64())
                .unwrap_or(1.0);
            let transform = parse_niri_transform(logical.and_then(|l| l.get("transform")));
            let active_workspace = active_ws_by_output
                .get(&name)
                .cloned()
                .unwrap_or_default();
            let focused = !focused_output.is_empty() && name == focused_output;
            Monitor {
                name,
                x,
                y,
                width,
                height,
                scale,
                transform,
                focused,
                active_workspace,
                special_workspace: None,
            }
        })
        .collect();
    out.sort_by(|a, b| (a.x, a.y, &a.name).cmp(&(b.x, b.y, &b.name)));
    out
}

pub fn normalize_workspaces(
    workspaces_raw: &JsonValue,
    win_counts: &HashMap<WsId, u32>,
) -> (Vec<Workspace>, WsId, HashMap<String, WsId>, String) {
    let inner = unwrap_variant(workspaces_raw, "Workspaces");
    let Some(arr) = inner.as_array() else {
        return (Vec::new(), String::new(), HashMap::new(), String::new());
    };
    let mut active_ws = String::new();
    let mut active_by_output: HashMap<String, WsId> = HashMap::new();
    let mut focused_output = String::new();

    let mut out: Vec<Workspace> = arr
        .iter()
        .map(|w| {
            // Stable u64 id (used for FocusWorkspace / MoveWindowToWorkspace)
            let stable_id = w
                .get("id")
                .and_then(|v| v.as_u64())
                .map(|n| n.to_string())
                .unwrap_or_default();
            // Per-monitor display index (1-based on each monitor)
            let idx = w.get("idx").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
            let name = w
                .get("name")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .map(|s| s.to_string())
                .unwrap_or_else(|| idx.to_string());
            let monitor = w
                .get("output")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let is_active = w.get("is_active").and_then(|v| v.as_bool()).unwrap_or(false);
            let is_focused = w
                .get("is_focused")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);

            if is_active && !monitor.is_empty() {
                active_by_output.insert(monitor.clone(), stable_id.clone());
            }
            if is_focused {
                active_ws = stable_id.clone();
                if !monitor.is_empty() {
                    focused_output = monitor.clone();
                }
            }
            let windows = win_counts.get(&stable_id).copied().unwrap_or(0);
            Workspace {
                id: stable_id,
                idx,
                name,
                monitor,
                windows,
                active: is_focused || is_active,
                special: false,
            }
        })
        .collect();
    out.sort_by(|a, b| (&a.monitor, a.idx, &a.id).cmp(&(&b.monitor, b.idx, &b.id)));
    (out, active_ws, active_by_output, focused_output)
}

fn extract_niri_rect(win: &JsonValue) -> Option<Rect> {
    if let Some(r) = win.get("rect").and_then(|v| v.as_object()) {
        return Some(Rect {
            x: r.get("x").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
            y: r.get("y").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
            w: r.get("w")
                .or_else(|| r.get("width"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0) as i32,
            h: r.get("h")
                .or_else(|| r.get("height"))
                .and_then(|v| v.as_i64())
                .unwrap_or(0) as i32,
        });
    }
    let layout = win.get("layout")?.as_object()?;
    let pos = layout.get("tile_pos_in_workspace_view")?.as_array()?;
    let size = layout
        .get("window_size")
        .or_else(|| layout.get("tile_size"))?
        .as_array()?;
    if pos.len() < 2 || size.len() < 2 {
        return None;
    }
    Some(Rect {
        x: pos[0].as_f64().unwrap_or(0.0).round() as i32,
        y: pos[1].as_f64().unwrap_or(0.0).round() as i32,
        w: size[0].as_f64().unwrap_or(0.0).round() as i32,
        h: size[1].as_f64().unwrap_or(0.0).round() as i32,
    })
}

fn extract_niri_fullscreen(win: &JsonValue) -> Option<u8> {
    if let Some(b) = win.get("is_fullscreen").and_then(|v| v.as_bool()) {
        return Some(if b { 2 } else { 0 });
    }
    if let Some(v) = win.get("fullscreen") {
        if let Some(b) = v.as_bool() {
            return Some(if b { 2 } else { 0 });
        }
        if let Some(n) = v.as_u64() {
            return Some(n as u8);
        }
    }
    None
}

pub fn normalize_windows(
    windows_raw: &JsonValue,
    ws_to_monitor: &HashMap<WsId, String>,
) -> (Vec<Window>, HashMap<WsId, u32>, bool, bool) {
    let inner = unwrap_variant(windows_raw, "Windows");
    let Some(arr) = inner.as_array() else {
        return (Vec::new(), HashMap::new(), false, false);
    };
    let mut win_counts: HashMap<WsId, u32> = HashMap::new();
    let mut has_geometry = false;
    let mut has_fullscreen_field = false;

    let windows: Vec<Window> = arr
        .iter()
        .map(|w| {
            let id = w
                .get("id")
                .and_then(|v| v.as_u64())
                .map(|n| n.to_string())
                .unwrap_or_default();
            let app_id = w
                .get("app_id")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let title = w
                .get("title")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let workspace = w
                .get("workspace_id")
                .and_then(|v| v.as_u64())
                .map(|n| n.to_string())
                .unwrap_or_default();
            let monitor = ws_to_monitor
                .get(&workspace)
                .cloned()
                .unwrap_or_default();
            let floating = w
                .get("is_floating")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let rect = extract_niri_rect(w);
            if rect.is_some() {
                has_geometry = true;
            }
            let fs_opt = extract_niri_fullscreen(w);
            if fs_opt.is_some() {
                has_fullscreen_field = true;
            }
            let fullscreen = fs_opt.unwrap_or(0);
            let pid = w
                .get("pid")
                .and_then(|v| v.as_i64())
                .and_then(|p| if p > 0 { Some(p as u32) } else { None });
            if !workspace.is_empty() {
                *win_counts.entry(workspace.clone()).or_insert(0) += 1;
            }
            Window {
                id,
                app_id,
                title,
                workspace,
                monitor,
                floating,
                fullscreen,
                mapped: true,
                hidden: false,
                rect,
                pid,
            }
        })
        .collect();

    (windows, win_counts, has_geometry, has_fullscreen_field)
}

pub fn normalize_focused_window(focused_raw: &JsonValue) -> (ActiveWindow, bool) {
    let inner = unwrap_variant(focused_raw, "FocusedWindow");
    if inner.is_null() || !inner.is_object() {
        return (ActiveWindow::default(), false);
    }
    let fs_opt = extract_niri_fullscreen(inner);
    let fs = fs_opt.unwrap_or(0);
    (
        ActiveWindow {
            id: inner
                .get("id")
                .and_then(|v| v.as_u64())
                .map(|n| n.to_string())
                .unwrap_or_default(),
            app_id: inner
                .get("app_id")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            title: inner
                .get("title")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string(),
            workspace: inner
                .get("workspace_id")
                .and_then(|v| v.as_u64())
                .map(|n| n.to_string())
                .unwrap_or_default(),
            fullscreen: fs > 0,
            fullscreen_mode: fs,
        },
        fs_opt.is_some(),
    )
}

pub fn normalize_keyboard_layouts(kb_raw: &JsonValue) -> LayoutState {
    let inner = unwrap_variant(kb_raw, "KeyboardLayouts");
    let names: Vec<String> = inner
        .get("names")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(|s| s.to_string()))
                .collect()
        })
        .unwrap_or_default();
    let idx = inner
        .get("current_idx")
        .and_then(|v| v.as_i64())
        .unwrap_or(0);
    let keymap = names
        .get(idx.max(0) as usize)
        .cloned()
        .unwrap_or_default();
    LayoutState {
        keyboard: "niri".to_string(),
        keymap,
        layout_string: names.join(","),
        active_index: idx,
    }
}

/// Build dynamic Niri capabilities from actually observed JSON fields.
pub fn niri_capabilities(has_window_geometry: bool, has_fullscreen_state: bool) -> Capabilities {
    Capabilities {
        workspaces: true,
        special_workspaces: false,
        window_geometry: has_window_geometry,
        fullscreen_state: has_fullscreen_state,
        screencast_event: false,
        runtime_keyword: false,
        monitor_apply: false,
        cursor_zoom: false,
        anim_sync: false,
        window_thumbnails: false,
        global_shortcuts: false,
    }
}

pub fn build_snapshot(
    outputs_raw: &JsonValue,
    workspaces_raw: &JsonValue,
    windows_raw: &JsonValue,
    focused_win_raw: &JsonValue,
    kb_raw: &JsonValue,
    version: String,
) -> Snapshot {
    // Pass 1: build ws_id -> monitor map from workspaces_raw
    let ws_inner = unwrap_variant(workspaces_raw, "Workspaces");
    let mut ws_to_mon: HashMap<WsId, String> = HashMap::new();
    if let Some(arr) = ws_inner.as_array() {
        for w in arr {
            if let Some(id) = w.get("id").and_then(|v| v.as_u64()) {
                let mon = w
                    .get("output")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                ws_to_mon.insert(id.to_string(), mon);
            }
        }
    }

    let (windows, win_counts, has_geom, has_fs_win) = normalize_windows(windows_raw, &ws_to_mon);
    let (workspaces, active_workspace, active_by_output, focused_output) =
        normalize_workspaces(workspaces_raw, &win_counts);
    let monitors = normalize_outputs(outputs_raw, &active_by_output, &focused_output);
    let (active_window, has_fs_focus) = normalize_focused_window(focused_win_raw);
    let layout = normalize_keyboard_layouts(kb_raw);
    let capabilities = niri_capabilities(has_geom, has_fs_win || has_fs_focus);
    let fullscreen = active_window.fullscreen;
    let fullscreen_mode = active_window.fullscreen_mode;
    let true_fullscreen = fullscreen && fullscreen_mode >= 2;

    Snapshot {
        backend: "niri".to_string(),
        version,
        config_mode: "kdl".to_string(),
        capabilities,
        monitors,
        workspaces,
        windows,
        active_workspace,
        active_window,
        layout,
        fullscreen,
        fullscreen_mode,
        true_fullscreen,
        sharing: SharingState::default(),
        sharing_app: String::new(),
    }
}

pub fn map_niri_event(val: &JsonValue) -> Option<CompEvent> {
    let obj = val.as_object()?;
    if obj.contains_key("WorkspacesChanged")
        || obj.contains_key("WorkspaceActivated")
        || obj.contains_key("WorkspaceActiveWindowChanged")
    {
        Some(CompEvent::Workspaces)
    } else if obj.contains_key("WindowsChanged")
        || obj.contains_key("WindowOpenedOrChanged")
        || obj.contains_key("WindowClosed")
        || obj.contains_key("WindowLayoutsChanged")
    {
        Some(CompEvent::Windows)
    } else if obj.contains_key("WindowFocusChanged") {
        Some(CompEvent::ActiveWindow)
    } else if obj.contains_key("KeyboardLayoutsChanged")
        || obj.contains_key("KeyboardLayoutSwitched")
    {
        Some(CompEvent::Layout)
    } else {
        None
    }
}

fn ws_reference_json(ws: &str) -> JsonValue {
    if let Ok(id) = ws.trim().parse::<u64>() {
        json!({ "Id": id })
    } else {
        json!({ "Name": ws })
    }
}

impl CompositorBackend for NiriBackend {
    fn name(&self) -> &'static str {
        "niri"
    }

    fn capabilities(&self) -> Capabilities {
        self.snapshot()
            .map(|s| s.capabilities)
            .unwrap_or_else(|_| niri_capabilities(false, false))
    }

    fn snapshot(&self) -> Result<Snapshot, String> {
        let outputs = niri_request(&json!("Outputs"))?;
        let workspaces = niri_request(&json!("Workspaces"))?;
        let windows = niri_request(&json!("Windows"))?;
        let focused = niri_request(&json!("FocusedWindow")).unwrap_or(JsonValue::Null);
        let kb = niri_request(&json!("KeyboardLayouts")).unwrap_or(JsonValue::Null);
        let ver_val = niri_request(&json!("Version")).unwrap_or(JsonValue::Null);
        let version = unwrap_variant(&ver_val, "Version")
            .as_str()
            .unwrap_or("")
            .to_string();
        Ok(build_snapshot(
            &outputs,
            &workspaces,
            &windows,
            &focused,
            &kb,
            version,
        ))
    }

    fn run_events(
        &self,
        stop: Arc<AtomicBool>,
        on_event: Box<dyn Fn(CompEvent) + Send + Sync>,
    ) -> Result<(), String> {
        while !stop.load(Ordering::Relaxed) {
            let Some(sock) = niri_socket_path() else {
                thread::sleep(Duration::from_millis(500));
                continue;
            };
            let Ok(mut stream) = UnixStream::connect(&sock) else {
                thread::sleep(Duration::from_millis(500));
                continue;
            };
            if stream.write_all(b"\"EventStream\"\n").is_err() || stream.flush().is_err() {
                thread::sleep(Duration::from_millis(500));
                continue;
            }
            let _ = stream.set_read_timeout(Some(Duration::from_millis(500)));
            let mut reader = BufReader::new(stream);
            let mut line = String::new();
            while !stop.load(Ordering::Relaxed) {
                line.clear();
                match reader.read_line(&mut line) {
                    Ok(0) => break,
                    Ok(_) => {
                        let trimmed = line.trim();
                        if trimmed.is_empty() {
                            continue;
                        }
                        if let Ok(val) = serde_json::from_str::<JsonValue>(trimmed) {
                            if let Some(ev) = map_niri_event(&val) {
                                on_event(ev);
                            }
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
        let req = match act {
            Action::FocusWindow { id } => {
                let wid: u64 = id
                    .trim()
                    .parse()
                    .map_err(|_| format!("invalid niri window id: {id}"))?;
                json!({ "Action": { "FocusWindow": { "id": wid } } })
            }
            Action::CloseWindow { id } => {
                let wid: u64 = id
                    .trim()
                    .parse()
                    .map_err(|_| format!("invalid niri window id: {id}"))?;
                json!({ "Action": { "CloseWindow": { "id": wid } } })
            }
            Action::FocusWorkspace { id } => {
                json!({ "Action": { "FocusWorkspace": { "reference": ws_reference_json(&id) } } })
            }
            Action::MoveWindowToWorkspace { id, ws } => {
                let window_id: Option<u64> = if id.trim().is_empty() {
                    None
                } else {
                    Some(
                        id.trim()
                            .parse()
                            .map_err(|_| format!("invalid niri window id: {id}"))?,
                    )
                };
                json!({
                    "Action": {
                        "MoveWindowToWorkspace": {
                            "window_id": window_id,
                            "reference": ws_reference_json(&ws),
                            "focus": false
                        }
                    }
                })
            }
            Action::ToggleFullscreen { .. } => {
                json!({ "Action": { "FullscreenWindow": { "id": null } } })
            }
            Action::ToggleFloating { id } => {
                let wid: Option<u64> = match id {
                    Some(ref s) if !s.trim().is_empty() => Some(
                        s.trim()
                            .parse()
                            .map_err(|_| format!("invalid niri window id: {s}"))?,
                    ),
                    _ => None,
                };
                json!({ "Action": { "ToggleWindowFloating": { "id": wid } } })
            }
            Action::NextLayout => {
                json!({ "Action": { "SwitchLayout": { "layout": "Next" } } })
            }
            Action::SetLayout { index } => {
                json!({ "Action": { "SwitchLayout": { "layout": { "Index": index } } } })
            }
            Action::Exec { cmd } => {
                json!({ "Action": { "Spawn": { "command": ["sh", "-c", cmd] } } })
            }
            Action::ApplyMonitors { .. }
            | Action::SetCursor { .. }
            | Action::CursorZoom { .. } => {
                return Err("unsupported on niri".to_string());
            }
        };
        niri_request(&req)
    }

    fn raw(&self, cmd: &str, args: &JsonValue) -> Result<JsonValue, String> {
        match cmd {
            "request" => {
                let payload = args.get("request").unwrap_or(args);
                niri_request(payload)
            }
            "action" => {
                let payload = args.get("action").unwrap_or(args);
                niri_request(&json!({ "Action": payload }))
            }
            other => Err(format!("unknown niri raw command: {other}")),
        }
    }
}
