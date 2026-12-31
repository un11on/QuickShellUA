//! Sway / i3-IPC backend implemented directly over `$SWAYSOCK` (no external IPC crates).
//!
//! Binary framing: `b"i3-ipc"` (6B) + payload length `u32` (native endian) +
//! message type `u32` (native endian) + UTF-8 JSON payload.

use crate::{
    Action, ActiveWindow, Capabilities, CompEvent, CompositorBackend, LayoutState, Monitor,
    MonitorRule, Rect, SharingState, Snapshot, Window, Workspace, WsId,
};
use serde_json::{json, Value as JsonValue};
use std::collections::HashMap;
use std::env;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

const I3_MAGIC: &[u8; 6] = b"i3-ipc";

const MSG_RUN_COMMAND: u32 = 0;
const MSG_GET_WORKSPACES: u32 = 1;
const MSG_SUBSCRIBE: u32 = 2;
const MSG_GET_OUTPUTS: u32 = 3;
const MSG_GET_TREE: u32 = 4;
const MSG_GET_VERSION: u32 = 7;
const MSG_GET_INPUTS: u32 = 100;

const EVENT_WORKSPACE: u32 = 0x8000_0000;
const EVENT_OUTPUT: u32 = 0x8000_0001;
const EVENT_WINDOW: u32 = 0x8000_0003;
const EVENT_INPUT: u32 = 0x8000_0015;

#[derive(Debug, Default)]
pub struct SwayBackend;

impl SwayBackend {
    pub fn new() -> Self {
        Self
    }
}

fn sway_socket_path() -> Option<PathBuf> {
    env::var("SWAYSOCK")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .or_else(|| env::var("I3SOCK").ok().filter(|s| !s.trim().is_empty()))
        .map(PathBuf::from)
}

pub fn encode_frame(msg_type: u32, payload: &[u8]) -> Vec<u8> {
    let mut buf = Vec::with_capacity(14 + payload.len());
    buf.extend_from_slice(I3_MAGIC);
    buf.extend_from_slice(&(payload.len() as u32).to_ne_bytes());
    buf.extend_from_slice(&msg_type.to_ne_bytes());
    buf.extend_from_slice(payload);
    buf
}

pub fn read_frame<R: Read>(reader: &mut R) -> std::io::Result<(u32, Vec<u8>)> {
    let mut header = [0u8; 14];
    reader.read_exact(&mut header)?;
    if &header[0..6] != I3_MAGIC {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidData,
            "invalid i3-ipc magic header",
        ));
    }
    let len = u32::from_ne_bytes([header[6], header[7], header[8], header[9]]) as usize;
    let msg_type = u32::from_ne_bytes([header[10], header[11], header[12], header[13]]);
    // Guard against corrupted frames (> 32 MiB)
    if len > 32 * 1024 * 1024 {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidData,
            format!("i3-ipc payload too large: {len}"),
        ));
    }
    let mut payload = vec![0u8; len];
    if len > 0 {
        reader.read_exact(&mut payload)?;
    }
    Ok((msg_type, payload))
}

fn send_ipc(msg_type: u32, payload: &str) -> Result<JsonValue, String> {
    let sock = sway_socket_path().ok_or_else(|| "SWAYSOCK not set".to_string())?;
    let mut stream = UnixStream::connect(&sock)
        .map_err(|e| format!("failed to connect to {}: {e}", sock.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
    let frame = encode_frame(msg_type, payload.as_bytes());
    stream.write_all(&frame).map_err(|e| e.to_string())?;
    let (_, body) = read_frame(&mut stream).map_err(|e| e.to_string())?;
    serde_json::from_slice::<JsonValue>(&body).map_err(|e| format!("invalid sway JSON: {e}"))
}

fn parse_transform(val: Option<&JsonValue>) -> i32 {
    match val.and_then(|v| v.as_str()).unwrap_or("normal") {
        "90" => 1,
        "180" => 2,
        "270" => 3,
        "flipped" => 4,
        "flipped-90" => 5,
        "flipped-180" => 6,
        "flipped-270" => 7,
        _ => 0,
    }
}

fn parse_rect(val: Option<&JsonValue>) -> Option<Rect> {
    let r = val?.as_object()?;
    let w = r.get("width").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
    let h = r.get("height").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
    if w <= 0 && h <= 0 {
        return None;
    }
    Some(Rect {
        x: r.get("x").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
        y: r.get("y").and_then(|v| v.as_i64()).unwrap_or(0) as i32,
        w,
        h,
    })
}

pub fn normalize_outputs(val: &JsonValue) -> Vec<Monitor> {
    let Some(arr) = val.as_array() else {
        return Vec::new();
    };
    arr.iter()
        .filter(|o| o.get("active").and_then(|v| v.as_bool()).unwrap_or(true))
        .map(|o| {
            let rect = o.get("rect");
            let active_ws = o
                .get("current_workspace")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            Monitor {
                name: o
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string(),
                x: rect
                    .and_then(|r| r.get("x"))
                    .and_then(|v| v.as_i64())
                    .unwrap_or(0) as i32,
                y: rect
                    .and_then(|r| r.get("y"))
                    .and_then(|v| v.as_i64())
                    .unwrap_or(0) as i32,
                width: rect
                    .and_then(|r| r.get("width"))
                    .and_then(|v| v.as_i64())
                    .unwrap_or(0) as i32,
                height: rect
                    .and_then(|r| r.get("height"))
                    .and_then(|v| v.as_i64())
                    .unwrap_or(0) as i32,
                scale: o.get("scale").and_then(|v| v.as_f64()).unwrap_or(1.0),
                transform: parse_transform(o.get("transform")),
                focused: o.get("focused").and_then(|v| v.as_bool()).unwrap_or(false),
                active_workspace: active_ws,
                special_workspace: None,
            }
        })
        .collect()
}

pub fn normalize_workspaces(
    val: &JsonValue,
    win_counts: &HashMap<WsId, u32>,
) -> (Vec<Workspace>, WsId) {
    let Some(arr) = val.as_array() else {
        return (Vec::new(), String::new());
    };
    let mut active_ws = String::new();
    let mut out: Vec<Workspace> = arr
        .iter()
        .enumerate()
        .map(|(pos, w)| {
            let name = w
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let num = w.get("num").and_then(|v| v.as_i64()).unwrap_or(-1);
            let idx = if num >= 0 { num as i32 } else { (pos + 1) as i32 };
            let focused = w.get("focused").and_then(|v| v.as_bool()).unwrap_or(false);
            let special = name == "__i3_scratch";
            if focused {
                active_ws = name.clone();
            }
            let windows = win_counts.get(&name).copied().unwrap_or(0);
            Workspace {
                id: name.clone(),
                idx,
                name,
                monitor: w
                    .get("output")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string(),
                windows,
                active: focused,
                special,
            }
        })
        .collect();
    out.sort_by(|a, b| (a.special, a.idx, &a.name).cmp(&(b.special, b.idx, &b.name)));
    (out, active_ws)
}

#[allow(clippy::too_many_arguments)]
fn walk_tree_node(
    node: &JsonValue,
    cur_output: &str,
    cur_ws: &str,
    in_floating: bool,
    in_scratchpad: bool,
    windows: &mut Vec<Window>,
    active_win: &mut ActiveWindow,
    win_counts: &mut HashMap<WsId, u32>,
) {
    let node_type = node.get("type").and_then(|v| v.as_str()).unwrap_or("");
    let node_name = node.get("name").and_then(|v| v.as_str()).unwrap_or("");

    let mut next_output = cur_output;
    let mut next_ws = cur_ws;
    let mut next_scratch = in_scratchpad;

    if node_type == "output" {
        if node_name == "__i3" {
            next_scratch = true;
        } else if !node_name.is_empty() {
            next_output = node_name;
        }
    } else if node_type == "workspace" {
        if node_name == "__i3_scratch" {
            next_ws = "__i3_scratch";
            next_scratch = true;
        } else if !node_name.is_empty() {
            next_ws = node_name;
        }
    }

    let nodes = node
        .get("nodes")
        .and_then(|v| v.as_array())
        .map(|a| a.as_slice())
        .unwrap_or(&[]);
    let floating_nodes = node
        .get("floating_nodes")
        .and_then(|v| v.as_array())
        .map(|a| a.as_slice())
        .unwrap_or(&[]);

    let is_con = node_type == "con" || node_type == "floating_con";
    let has_window_identity = node.get("pid").and_then(|v| v.as_i64()).is_some()
        || node.get("app_id").and_then(|v| v.as_str()).is_some()
        || node.get("window_properties").and_then(|v| v.as_object()).is_some();

    if is_con && has_window_identity && nodes.is_empty() && floating_nodes.is_empty() {
        let con_id = node
            .get("id")
            .and_then(|v| v.as_i64())
            .map(|n| n.to_string())
            .unwrap_or_default();
        let app_id = node
            .get("app_id")
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
            .or_else(|| {
                node.get("window_properties")
                    .and_then(|wp| wp.get("class"))
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
            })
            .or_else(|| {
                node.get("window_properties")
                    .and_then(|wp| wp.get("instance"))
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
            })
            .unwrap_or("")
            .to_string();
        let title = node_name.to_string();
        let floating = node_type == "floating_con" || in_floating;
        // Sway fullscreen_mode: 0 = none, 1 = output fullscreen, 2 = global fullscreen.
        // Map >= 1 to 2 so `true_fullscreen` behaves consistently across compositors.
        let raw_fs = node
            .get("fullscreen_mode")
            .and_then(|v| v.as_u64())
            .unwrap_or(0);
        let fullscreen: u8 = if raw_fs > 0 { 2 } else { 0 };
        let focused = node.get("focused").and_then(|v| v.as_bool()).unwrap_or(false);
        let rect = parse_rect(node.get("rect"));
        let pid = node
            .get("pid")
            .and_then(|v| v.as_i64())
            .and_then(|p| if p > 0 { Some(p as u32) } else { None });
        let ws_id = next_ws.to_string();

        if !ws_id.is_empty() {
            *win_counts.entry(ws_id.clone()).or_insert(0) += 1;
        }

        if focused {
            *active_win = ActiveWindow {
                id: con_id.clone(),
                app_id: app_id.clone(),
                title: title.clone(),
                workspace: ws_id.clone(),
                fullscreen: fullscreen > 0,
                fullscreen_mode: fullscreen,
            };
        }

        windows.push(Window {
            id: con_id,
            app_id,
            title,
            workspace: ws_id,
            monitor: next_output.to_string(),
            floating,
            fullscreen,
            mapped: true,
            hidden: next_scratch,
            rect,
            pid,
        });
    }

    for child in nodes {
        walk_tree_node(
            child,
            next_output,
            next_ws,
            in_floating,
            next_scratch,
            windows,
            active_win,
            win_counts,
        );
    }
    for child in floating_nodes {
        walk_tree_node(
            child,
            next_output,
            next_ws,
            true,
            next_scratch,
            windows,
            active_win,
            win_counts,
        );
    }
}

pub fn normalize_tree(tree: &JsonValue) -> (Vec<Window>, ActiveWindow, HashMap<WsId, u32>) {
    let mut windows = Vec::new();
    let mut active_win = ActiveWindow::default();
    let mut win_counts = HashMap::new();
    walk_tree_node(
        tree,
        "",
        "",
        false,
        false,
        &mut windows,
        &mut active_win,
        &mut win_counts,
    );
    (windows, active_win, win_counts)
}

pub fn normalize_inputs(val: &JsonValue) -> LayoutState {
    let Some(arr) = val.as_array() else {
        return LayoutState::default();
    };
    let kb = arr
        .iter()
        .filter(|i| i.get("type").and_then(|v| v.as_str()) == Some("keyboard"))
        .find(|i| {
            i.get("xkb_layout_names")
                .and_then(|v| v.as_array())
                .map(|a| !a.is_empty())
                .unwrap_or(false)
        })
        .or_else(|| {
            arr.iter()
                .find(|i| i.get("type").and_then(|v| v.as_str()) == Some("keyboard"))
        });
    let Some(kb) = kb else {
        return LayoutState::default();
    };
    let layout_names: Vec<&str> = kb
        .get("xkb_layout_names")
        .and_then(|v| v.as_array())
        .map(|a| a.iter().filter_map(|v| v.as_str()).collect())
        .unwrap_or_default();
    LayoutState {
        keyboard: kb
            .get("identifier")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string(),
        keymap: kb
            .get("xkb_active_layout_name")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string(),
        layout_string: layout_names.join(","),
        active_index: kb
            .get("xkb_active_layout_index")
            .and_then(|v| v.as_i64())
            .unwrap_or(0),
    }
}

pub fn sway_capabilities() -> Capabilities {
    Capabilities {
        workspaces: true,
        special_workspaces: false,
        window_geometry: true,
        fullscreen_state: true,
        screencast_event: false,
        runtime_keyword: false,
        monitor_apply: true,
        cursor_zoom: false,
        anim_sync: false,
        window_thumbnails: false,
        global_shortcuts: false,
    }
}

pub fn build_snapshot(
    outputs_raw: &JsonValue,
    workspaces_raw: &JsonValue,
    tree_raw: &JsonValue,
    inputs_raw: &JsonValue,
    version: String,
) -> Snapshot {
    let monitors = normalize_outputs(outputs_raw);
    let (windows, active_window, win_counts) = normalize_tree(tree_raw);
    let (workspaces, active_workspace) = normalize_workspaces(workspaces_raw, &win_counts);
    let active_ws = if !active_workspace.is_empty() {
        active_workspace
    } else {
        monitors
            .iter()
            .find(|m| m.focused)
            .map(|m| m.active_workspace.clone())
            .unwrap_or_default()
    };
    let fullscreen = active_window.fullscreen;
    let fullscreen_mode = active_window.fullscreen_mode;
    let true_fullscreen = fullscreen && fullscreen_mode >= 2;
    let layout = normalize_inputs(inputs_raw);

    Snapshot {
        backend: "sway".to_string(),
        version,
        config_mode: "sway".to_string(),
        capabilities: sway_capabilities(),
        monitors,
        workspaces,
        windows,
        active_workspace: active_ws,
        active_window,
        layout,
        fullscreen,
        fullscreen_mode,
        true_fullscreen,
        sharing: SharingState::default(),
        sharing_app: String::new(),
    }
}

fn sway_escape(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"")
}

fn transform_name(t: i32) -> &'static str {
    match t {
        1 => "90",
        2 => "180",
        3 => "270",
        4 => "flipped",
        5 => "flipped-90",
        6 => "flipped-180",
        7 => "flipped-270",
        _ => "normal",
    }
}

fn format_output_cmd(rule: &MonitorRule) -> String {
    let out = sway_escape(&rule.output);
    if rule.disabled {
        return format!("output \"{out}\" disable");
    }
    let mut parts = vec![format!("output \"{out}\" enable")];
    if let Some(ref mode) = rule.mode {
        if !mode.is_empty() && mode != "preferred" {
            parts.push(format!("mode {mode}"));
        }
    }
    if let Some(ref pos) = rule.position {
        if let Some((x, y)) = pos.split_once('x').or_else(|| pos.split_once(' ')) {
            parts.push(format!("pos {} {}", x.trim(), y.trim()));
        }
    }
    if let Some(sc) = rule.scale {
        parts.push(format!("scale {sc}"));
    }
    if let Some(t) = rule.transform {
        parts.push(format!("transform {}", transform_name(t)));
    }
    parts.join(" ")
}

fn run_command(cmd: &str) -> Result<JsonValue, String> {
    let resp = send_ipc(MSG_RUN_COMMAND, cmd)?;
    if let Some(arr) = resp.as_array() {
        for item in arr {
            if item.get("success").and_then(|v| v.as_bool()) == Some(false) {
                let err = item
                    .get("error")
                    .and_then(|v| v.as_str())
                    .unwrap_or("sway command failed");
                return Err(err.to_string());
            }
        }
    }
    Ok(resp)
}

impl CompositorBackend for SwayBackend {
    fn name(&self) -> &'static str {
        "sway"
    }

    fn capabilities(&self) -> Capabilities {
        sway_capabilities()
    }

    fn snapshot(&self) -> Result<Snapshot, String> {
        let outputs = send_ipc(MSG_GET_OUTPUTS, "")?;
        let workspaces = send_ipc(MSG_GET_WORKSPACES, "")?;
        let tree = send_ipc(MSG_GET_TREE, "")?;
        let inputs = send_ipc(MSG_GET_INPUTS, "").unwrap_or(JsonValue::Null);
        let ver_val = send_ipc(MSG_GET_VERSION, "").unwrap_or(JsonValue::Null);
        let version = ver_val
            .get("human_readable")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        Ok(build_snapshot(&outputs, &workspaces, &tree, &inputs, version))
    }

    fn run_events(
        &self,
        stop: Arc<AtomicBool>,
        on_event: Box<dyn Fn(CompEvent) + Send + Sync>,
    ) -> Result<(), String> {
        while !stop.load(Ordering::Relaxed) {
            let Some(sock) = sway_socket_path() else {
                thread::sleep(Duration::from_millis(500));
                continue;
            };
            let Ok(mut stream) = UnixStream::connect(&sock) else {
                thread::sleep(Duration::from_millis(500));
                continue;
            };
            let sub_payload = r#"["workspace","window","output","input"]"#;
            if stream
                .write_all(&encode_frame(MSG_SUBSCRIBE, sub_payload.as_bytes()))
                .is_err()
            {
                thread::sleep(Duration::from_millis(500));
                continue;
            }
            let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
            // Consume subscribe ack
            if read_frame(&mut stream).is_err() {
                thread::sleep(Duration::from_millis(500));
                continue;
            }
            let _ = stream.set_read_timeout(Some(Duration::from_millis(500)));
            while !stop.load(Ordering::Relaxed) {
                match read_frame(&mut stream) {
                    Ok((ev_type, body)) => match ev_type {
                        EVENT_WORKSPACE => on_event(CompEvent::Workspaces),
                        EVENT_OUTPUT => on_event(CompEvent::Monitors),
                        EVENT_INPUT => on_event(CompEvent::Layout),
                        EVENT_WINDOW => {
                            let change = serde_json::from_slice::<JsonValue>(&body)
                                .ok()
                                .and_then(|v| {
                                    v.get("change").and_then(|c| c.as_str()).map(|s| s.to_string())
                                })
                                .unwrap_or_default();
                            match change.as_str() {
                                "focus" | "title" => on_event(CompEvent::ActiveWindow),
                                "fullscreen_mode" => on_event(CompEvent::Fullscreen),
                                _ => on_event(CompEvent::Windows),
                            }
                        }
                        _ => {}
                    },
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
        match act {
            Action::FocusWindow { id } => {
                let con: i64 = id
                    .trim()
                    .parse()
                    .map_err(|_| format!("invalid sway con_id: {id}"))?;
                run_command(&format!("[con_id={con}] focus"))
            }
            Action::CloseWindow { id } => {
                let con: i64 = id
                    .trim()
                    .parse()
                    .map_err(|_| format!("invalid sway con_id: {id}"))?;
                run_command(&format!("[con_id={con}] kill"))
            }
            Action::FocusWorkspace { id } => {
                let esc = sway_escape(&id);
                run_command(&format!("workspace \"{esc}\""))
            }
            Action::MoveWindowToWorkspace { id, ws } => {
                let esc = sway_escape(&ws);
                if id.trim().is_empty() {
                    run_command(&format!("move container to workspace \"{esc}\""))
                } else {
                    let con: i64 = id
                        .trim()
                        .parse()
                        .map_err(|_| format!("invalid sway con_id: {id}"))?;
                    run_command(&format!("[con_id={con}] move container to workspace \"{esc}\""))
                }
            }
            Action::ToggleFullscreen { .. } => run_command("fullscreen toggle"),
            Action::ToggleFloating { id } => match id {
                Some(ref raw) if !raw.trim().is_empty() => {
                    let con: i64 = raw
                        .trim()
                        .parse()
                        .map_err(|_| format!("invalid sway con_id: {raw}"))?;
                    run_command(&format!("[con_id={con}] floating toggle"))
                }
                _ => run_command("floating toggle"),
            },
            Action::NextLayout => run_command("input type:keyboard xkb_switch_layout next"),
            Action::SetLayout { index } => {
                run_command(&format!("input type:keyboard xkb_switch_layout {index}"))
            }
            Action::ApplyMonitors { rules } => {
                let joined = rules
                    .iter()
                    .map(format_output_cmd)
                    .collect::<Vec<_>>()
                    .join("; ");
                if joined.is_empty() {
                    Ok(json!({ "ok": true }))
                } else {
                    run_command(&joined)
                }
            }
            Action::SetCursor { theme, size } => {
                let esc = sway_escape(&theme);
                run_command(&format!("seat seat0 xcursor_theme \"{esc}\" {size}"))
            }
            Action::CursorZoom { .. } => Err("unsupported on sway".to_string()),
            Action::Exec { cmd } => run_command(&format!("exec {cmd}")),
        }
    }

    fn raw(&self, cmd: &str, args: &JsonValue) -> Result<JsonValue, String> {
        match cmd {
            "command" | "run_command" => {
                let c = args
                    .get("command")
                    .or_else(|| args.get("cmd"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("");
                if c.is_empty() {
                    return Err("missing sway command".to_string());
                }
                run_command(c)
            }
            other => Err(format!("unknown sway raw command: {other}")),
        }
    }
}
