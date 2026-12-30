pub mod anim;

use serde::{Deserialize, Serialize};
use serde_json::{json, Value as JsonValue};
use std::fs;
use std::io::{self, BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Condvar, Mutex};
use std::thread;
use std::time::Duration;

#[derive(Debug, Clone, Default, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct ActiveWindowState {
    address: String,
    class: String,
    title: String,
    workspace_id: i64,
    fullscreen: bool,
    fullscreen_mode: i64,
}

#[derive(Debug, Clone, Default, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct LayoutState {
    keyboard: String,
    keymap: String,
    layout_string: String,
    active_index: i64,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct LedsState {
    caps_lock: bool,
    num_lock: bool,
}

#[derive(Debug, Clone, Default, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SharingState {
    pub active: bool,
    #[serde(rename = "type")]
    pub kind: String,
    pub name: String,
}

#[allow(clippy::large_enum_variant)]
#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
enum OutEvent {
    #[serde(rename_all = "camelCase")]
    Snapshot {
        available: bool,
        monitors: JsonValue,
        workspaces: JsonValue,
        active_workspace: JsonValue,
        active_window: ActiveWindowState,
        layout: LayoutState,
        fullscreen: bool,
        fullscreen_mode: i64,
        leds: LedsState,
        sharing: SharingState,
        /// `"lua"` (Hyprland 0.57+ Lua config) or `"classic"` (hyprland.conf / 0.45–0.56).
        config_mode: String,
        hypr_version: String,
    },
    #[serde(rename_all = "camelCase")]
    Workspaces {
        workspaces: JsonValue,
        active_workspace: JsonValue,
    },
    Activewindow {
        data: ActiveWindowState,
    },
    Layout {
        data: LayoutState,
    },
    Monitors {
        data: JsonValue,
    },
    Fullscreen {
        active: bool,
        mode: i64,
    },
    Leds {
        data: LedsState,
    },
    Sharing {
        data: SharingState,
    },
    Edge {
        event: String,
        data: JsonValue,
    },
    Reply {
        id: JsonValue,
        ok: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        data: Option<JsonValue>,
        #[serde(skip_serializing_if = "Option::is_none")]
        error: Option<String>,
    },
}

#[derive(Debug, Deserialize)]
struct InCommand {
    #[serde(default)]
    id: JsonValue,
    cmd: String,
    #[serde(default)]
    args: JsonValue,
}

#[derive(Clone)]
struct Emitter {
    sink: Arc<dyn Fn(String) + Send + Sync>,
}

impl Emitter {
    fn new() -> Self {
        let out = Arc::new(Mutex::new(io::BufWriter::new(io::stdout())));
        Self {
            sink: Arc::new(move |line: String| {
                if let Ok(mut w) = out.lock() {
                    let _ = w.write_all(line.as_bytes());
                    let _ = w.write_all(b"\n");
                    let _ = w.flush();
                }
            }),
        }
    }

    fn with_sink(sink: Arc<dyn Fn(String) + Send + Sync>) -> Self {
        Self { sink }
    }

    fn emit(&self, ev: &OutEvent) {
        if let Ok(line) = serde_json::to_string(ev) {
            (self.sink)(line);
        }
    }
}

fn hypr_dir() -> Option<std::path::PathBuf> {
    hypr_ipc::hypr_dir()
}

fn hypr_request(cmd: &str) -> Result<String, String> {
    hypr_ipc::request(cmd)
}

fn hypr_json(query: &str) -> JsonValue {
    hypr_ipc::json(query)
}

fn parse_active_window(v: &JsonValue) -> ActiveWindowState {
    if !v.is_object() {
        return ActiveWindowState::default();
    }
    let fs_val = v.get("fullscreen");
    let fullscreen_mode = fs_val
        .and_then(|x| {
            x.as_i64()
                .or_else(|| x.as_bool().map(|b| if b { 2 } else { 0 }))
        })
        .unwrap_or(0);
    let fullscreen = fullscreen_mode > 0;
    ActiveWindowState {
        address: v.get("address").and_then(|x| x.as_str()).unwrap_or("").to_string(),
        class: v.get("class").and_then(|x| x.as_str()).unwrap_or("").to_string(),
        title: v.get("title").and_then(|x| x.as_str()).unwrap_or("").to_string(),
        workspace_id: v
            .get("workspace")
            .and_then(|w| w.get("id"))
            .and_then(|x| x.as_i64())
            .unwrap_or(0),
        fullscreen,
        fullscreen_mode,
    }
}

fn read_active_window() -> ActiveWindowState {
    let v = hypr_json("j/activewindow");
    parse_active_window(&v)
}

fn parse_layout_and_device_leds(devs: &JsonValue) -> (LayoutState, Option<LedsState>) {
    let Some(kbs) = devs.get("keyboards").and_then(|k| k.as_array()) else {
        return (LayoutState::default(), None);
    };
    let main_kb = kbs
        .iter()
        .find(|k| k.get("main").and_then(|m| m.as_bool()) == Some(true))
        .or_else(|| kbs.first());

    let layout = if let Some(kb) = main_kb {
        LayoutState {
            keyboard: kb.get("name").and_then(|x| x.as_str()).unwrap_or("").to_string(),
            keymap: kb.get("active_keymap").and_then(|x| x.as_str()).unwrap_or("").to_string(),
            layout_string: kb.get("layout").and_then(|x| x.as_str()).unwrap_or("").to_string(),
            active_index: kb.get("active_layout_index").and_then(|x| x.as_i64()).unwrap_or(0),
        }
    } else {
        LayoutState::default()
    };

    let mut caps = false;
    let mut num = false;
    for kb in kbs {
        if kb.get("capsLock").and_then(|x| x.as_bool()) == Some(true) {
            caps = true;
        }
        if kb.get("numLock").and_then(|x| x.as_bool()) == Some(true) {
            num = true;
        }
    }
    (
        layout,
        Some(LedsState {
            caps_lock: caps,
            num_lock: num,
        }),
    )
}

fn read_layout_and_device_leds() -> (LayoutState, Option<LedsState>) {
    let devs = hypr_json("j/devices");
    parse_layout_and_device_leds(&devs)
}

fn read_sysfs_led(kind: &str) -> Option<bool> {
    let Ok(rd) = fs::read_dir("/sys/class/leds") else {
        return None;
    };
    let mut found = false;
    let mut on = false;
    for entry in rd.flatten() {
        let name = entry.file_name().to_string_lossy().to_lowercase();
        if !name.contains(kind) {
            continue;
        }
        let bpath = entry.path().join("brightness");
        if let Ok(raw) = fs::read_to_string(&bpath) {
            found = true;
            if raw.trim().parse::<u32>().unwrap_or(0) > 0 {
                on = true;
            }
        }
    }
    found.then_some(on)
}

fn read_leds_with_fallback(dev_leds: Option<LedsState>) -> LedsState {
    let sys_caps = read_sysfs_led("capslock");
    let sys_num = read_sysfs_led("numlock");
    if let (Some(c), Some(n)) = (sys_caps, sys_num) {
        return LedsState {
            caps_lock: c,
            num_lock: n,
        };
    }
    let fb = dev_leds
        .or_else(|| read_layout_and_device_leds().1)
        .unwrap_or(LedsState {
            caps_lock: false,
            num_lock: false,
        });
    LedsState {
        caps_lock: sys_caps.unwrap_or(fb.caps_lock),
        num_lock: sys_num.unwrap_or(fb.num_lock),
    }
}

fn read_leds() -> LedsState {
    read_leds_with_fallback(None)
}

/// Parse Hyprland `screencast` (`state,owner`) or `screencastv2` (`state,owner,name`) event payload.
/// Uses `splitn(3, ',')` so commas inside window titles never panic or truncate `name`.
pub fn parse_screencast_event(ev_name: &str, ev_data: &str) -> SharingState {
    let mut parts = ev_data.splitn(3, ',');
    let state_raw = parts.next().unwrap_or("").trim();
    let owner_raw = parts.next().unwrap_or("").trim();
    let name_raw = parts.next().unwrap_or("").trim();

    let active = state_raw == "1" || state_raw.eq_ignore_ascii_case("true");
    let kind = if !active {
        String::new()
    } else if owner_raw == "0" || owner_raw.eq_ignore_ascii_case("monitor") {
        "monitor".to_string()
    } else if owner_raw == "1" || owner_raw.eq_ignore_ascii_case("window") {
        "window".to_string()
    } else if !owner_raw.is_empty() {
        owner_raw.to_string()
    } else {
        "screen".to_string()
    };

    let name = if active {
        let _ = ev_name;
        name_raw.to_string()
    } else {
        String::new()
    };

    SharingState { active, kind, name }
}

fn build_snapshot(sharing: &SharingState) -> OutEvent {
    let avail = hypr_dir().is_some();
    if !avail {
        return OutEvent::Snapshot {
            available: false,
            monitors: json!([]),
            workspaces: json!([]),
            active_workspace: JsonValue::Null,
            active_window: ActiveWindowState::default(),
            layout: LayoutState::default(),
            fullscreen: false,
            fullscreen_mode: 0,
            leds: read_leds(),
            sharing: sharing.clone(),
            config_mode: hypr_ipc::config_mode().as_str().to_string(),
            hypr_version: hypr_ipc::hypr_version(),
        };
    }

    // Collect full snapshot in one `[[BATCH]]` roundtrip separated by `\n\n\n`
    let (monitors, workspaces, active_workspace, active_win_json, devs) =
        match hypr_ipc::batch_json(&[
            "j/monitors all",
            "j/workspaces",
            "j/activeworkspace",
            "j/activewindow",
            "j/devices",
        ]) {
            Ok(mut vals) if vals.len() == 5 => {
                let d = vals.pop().unwrap_or(JsonValue::Null);
                let aw = vals.pop().unwrap_or(JsonValue::Null);
                let aws = vals.pop().unwrap_or(JsonValue::Null);
                let ws = vals.pop().unwrap_or(JsonValue::Null);
                let mons = vals.pop().unwrap_or(JsonValue::Null);
                (mons, ws, aws, aw, d)
            }
            Ok(_) | Err(_) => (
                hypr_json("j/monitors all"),
                hypr_json("j/workspaces"),
                hypr_json("j/activeworkspace"),
                hypr_json("j/activewindow"),
                hypr_json("j/devices"),
            ),
        };

    let active_window = parse_active_window(&active_win_json);
    let fullscreen = active_window.fullscreen;
    let fullscreen_mode = active_window.fullscreen_mode;
    let (layout, dev_leds) = parse_layout_and_device_leds(&devs);
    let leds = read_leds_with_fallback(dev_leds);

    OutEvent::Snapshot {
        available: true,
        monitors,
        workspaces,
        active_workspace,
        active_window,
        layout,
        fullscreen,
        fullscreen_mode,
        leds,
        sharing: sharing.clone(),
        config_mode: hypr_ipc::config_mode().as_str().to_string(),
        hypr_version: hypr_ipc::hypr_version(),
    }
}

#[derive(Default)]
struct PendingHyprEvents {
    workspaces: bool,
    active_window: bool,
    monitors: bool,
    layout: Option<(String, String)>,
    fullscreen: Option<bool>,
    closed: bool,
}

impl PendingHyprEvents {
    fn has_any(&self) -> bool {
        self.workspaces
            || self.active_window
            || self.monitors
            || self.layout.is_some()
            || self.fullscreen.is_some()
    }
}

fn spawn_socket2_watcher(emitter: Emitter, sharing_state: Arc<Mutex<SharingState>>) {
    const COALESCE_WINDOW: Duration = Duration::from_millis(30);

    thread::spawn(move || loop {
        let Some(dir) = hypr_dir() else {
            thread::sleep(Duration::from_secs(3));
            continue;
        };
        let sock2 = dir.join(".socket2.sock");
        let Ok(stream) = UnixStream::connect(&sock2) else {
            thread::sleep(Duration::from_secs(2));
            continue;
        };

        let pending = Arc::new((Mutex::new(PendingHyprEvents::default()), Condvar::new()));
        let flush_pending = pending.clone();
        let flush_emitter = emitter.clone();

        let flusher = thread::spawn(move || {
            let init_aw = read_active_window();
            let mut last_fs = init_aw.fullscreen;
            let mut last_fs_mode = init_aw.fullscreen_mode;
            loop {
                let (lock, cvar) = &*flush_pending;
                let mut guard = match lock.lock() {
                    Ok(g) => g,
                    Err(_) => break,
                };
                while !guard.has_any() && !guard.closed {
                    guard = match cvar.wait(guard) {
                        Ok(g) => g,
                        Err(_) => return,
                    };
                }
                if guard.closed && !guard.has_any() {
                    break;
                }
                drop(guard);

                // Coalesce bursts of workspace/window/resize events within a 30ms window.
                thread::sleep(COALESCE_WINDOW);

                let batch = {
                    let mut guard = match lock.lock() {
                        Ok(g) => g,
                        Err(_) => break,
                    };
                    let closed = guard.closed;
                    let taken = PendingHyprEvents {
                        workspaces: guard.workspaces,
                        active_window: guard.active_window,
                        monitors: guard.monitors,
                        layout: guard.layout.take(),
                        fullscreen: guard.fullscreen.take(),
                        closed,
                    };
                    guard.workspaces = false;
                    guard.active_window = false;
                    guard.monitors = false;
                    taken
                };

                if batch.workspaces {
                    let (ws, aws) = match hypr_ipc::batch_json(&["j/workspaces", "j/activeworkspace"])
                    {
                        Ok(mut v) if v.len() == 2 => {
                            let a = v.pop().unwrap_or(JsonValue::Null);
                            let w = v.pop().unwrap_or(JsonValue::Null);
                            (w, a)
                        }
                        _ => (hypr_json("j/workspaces"), hypr_json("j/activeworkspace")),
                    };
                    flush_emitter.emit(&OutEvent::Workspaces {
                        workspaces: ws,
                        active_workspace: aws,
                    });
                }

                if batch.active_window || batch.workspaces || batch.fullscreen.is_some() {
                    let aw = read_active_window();
                    if aw.fullscreen != last_fs || aw.fullscreen_mode != last_fs_mode {
                        last_fs = aw.fullscreen;
                        last_fs_mode = aw.fullscreen_mode;
                        flush_emitter.emit(&OutEvent::Fullscreen {
                            active: last_fs,
                            mode: last_fs_mode,
                        });
                    }
                    if batch.active_window {
                        flush_emitter.emit(&OutEvent::Activewindow { data: aw });
                    }
                }

                if let Some((kb_raw, km_raw)) = batch.layout {
                    let (mut layout, _) = read_layout_and_device_leds();
                    if !km_raw.trim().is_empty() {
                        layout.keymap = km_raw.trim().to_string();
                    }
                    if !kb_raw.trim().is_empty() && layout.keyboard.is_empty() {
                        layout.keyboard = kb_raw.trim().to_string();
                    }
                    flush_emitter.emit(&OutEvent::Layout { data: layout });
                }

                if batch.monitors {
                    flush_emitter.emit(&OutEvent::Monitors {
                        data: hypr_json("j/monitors all"),
                    });
                }

                if batch.closed {
                    break;
                }
            }
        });

        let reader = BufReader::new(stream);
        for line_res in reader.lines() {
            let Ok(line) = line_res else { break };
            let Some((ev_name, ev_data)) = line.split_once(">>") else {
                continue;
            };

            // Immediate edge-events (bypass 30ms coalescer!)
            match ev_name {
                "screencast" | "screencastv2" => {
                    let st = parse_screencast_event(ev_name, ev_data);
                    if let Ok(mut g) = sharing_state.lock() {
                        *g = st.clone();
                    }
                    emitter.emit(&OutEvent::Sharing { data: st });
                    continue;
                }
                "bell" | "urgent" | "openlayer" | "closelayer" => {
                    emitter.emit(&OutEvent::Edge {
                        event: ev_name.to_string(),
                        data: json!({ "raw": ev_data.trim() }),
                    });
                    continue;
                }
                "pin" | "minimized" => {
                    let mut sp = ev_data.splitn(2, ',');
                    let addr = sp.next().unwrap_or("").trim();
                    let flag = sp.next().unwrap_or("").trim();
                    emitter.emit(&OutEvent::Edge {
                        event: ev_name.to_string(),
                        data: json!({
                            "address": addr,
                            "active": flag == "1" || flag.eq_ignore_ascii_case("true"),
                        }),
                    });
                    continue;
                }
                _ => {}
            }

            let (lock, cvar) = &*pending;
            let Ok(mut guard) = lock.lock() else { break };
            let mut dirty = true;
            match ev_name {
                "workspace"
                | "workspacev2"
                | "focusedmon"
                | "focusedmonv2"
                | "createworkspace"
                | "createworkspacev2"
                | "destroyworkspace"
                | "destroyworkspacev2"
                | "moveworkspace"
                | "moveworkspacev2"
                | "renameworkspace"
                | "changeworkspaceid"
                | "activespecial"
                | "activespecialv2" => {
                    guard.workspaces = true;
                }
                "activewindow"
                | "activewindowv2"
                | "openwindow"
                | "closewindow"
                | "movewindow"
                | "movewindowv2" => {
                    guard.active_window = true;
                }
                "configreloaded" => {
                    guard.monitors = true;
                    guard.workspaces = true;
                    guard.active_window = true;
                }
                "activelayout" => {
                    let mut sp = ev_data.splitn(2, ',');
                    let kb_raw = sp.next().unwrap_or("");
                    let km_raw = sp.next().unwrap_or("");
                    guard.layout = Some((kb_raw.to_string(), km_raw.to_string()));
                }
                "monitoradded" | "monitorremoved" | "monitoraddedv2" | "monitorremovedv2" => {
                    guard.monitors = true;
                }
                "fullscreen" => {
                    let d = ev_data.trim();
                    let active = d == "1" || d == "2" || d.eq_ignore_ascii_case("true");
                    guard.fullscreen = Some(active);
                }
                _ => {
                    dirty = false;
                }
            }
            if dirty {
                cvar.notify_one();
            }
        }

        let (lock, cvar) = &*pending;
        if let Ok(mut guard) = lock.lock() {
            guard.closed = true;
            cvar.notify_one();
        }
        let _ = flusher.join();
        thread::sleep(Duration::from_secs(1));
    });
}

fn reply_ok(emitter: &Emitter, id: JsonValue, data: Option<JsonValue>) {
    emitter.emit(&OutEvent::Reply {
        id,
        ok: true,
        data,
        error: None,
    });
}

fn reply_err(emitter: &Emitter, id: JsonValue, err: String) {
    emitter.emit(&OutEvent::Reply {
        id,
        ok: false,
        data: None,
        error: Some(err),
    });
}

pub fn run(_args: &[String]) -> i32 {
    let (tx, rx) = mpsc::channel::<String>();
    thread::spawn(move || {
        let stdin = io::stdin();
        for line_res in stdin.lock().lines() {
            let Ok(line) = line_res else { break };
            if tx.send(line).is_err() {
                break;
            }
        }
    });
    let shutdown = Arc::new(AtomicBool::new(false));
    run_core(Emitter::new(), rx, shutdown);
    std::process::exit(0);
}

pub fn run_embedded(
    rx: mpsc::Receiver<String>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) {
    run_core(Emitter::with_sink(emit), rx, shutdown);
}

fn run_core(emitter: Emitter, rx: mpsc::Receiver<String>, shutdown: Arc<AtomicBool>) {
    let sharing_state = Arc::new(Mutex::new(SharingState::default()));

    // 1. Immediate initial snapshot (single `[[BATCH]]` roundtrip)
    let cur_sharing = sharing_state.lock().map(|g| g.clone()).unwrap_or_default();
    emitter.emit(&build_snapshot(&cur_sharing));

    // 2. Blocking .socket2.sock watcher (0% CPU in idle)
    spawn_socket2_watcher(emitter.clone(), Arc::clone(&sharing_state));

    // 3. NDJSON command loop; clean return on channel close or shutdown
    for line in rx {
        if shutdown.load(Ordering::Relaxed) {
            break;
        }
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let cmd: InCommand = match serde_json::from_str(trimmed) {
            Ok(c) => c,
            Err(e) => {
                reply_err(&emitter, JsonValue::Null, format!("invalid json: {e}"));
                continue;
            }
        };

        let args = &cmd.args;
        match cmd.cmd.as_str() {
            "snapshot" => {
                let sh = sharing_state.lock().map(|g| g.clone()).unwrap_or_default();
                emitter.emit(&build_snapshot(&sh));
                reply_ok(&emitter, cmd.id, None);
            }
            "leds.poll" => {
                let leds = read_leds();
                emitter.emit(&OutEvent::Leds { data: leds.clone() });
                reply_ok(&emitter, cmd.id, serde_json::to_value(leds).ok());
            }
            "hypr.query" | "query" => {
                let q = args.get("query").and_then(|v| v.as_str()).unwrap_or("");
                if q.is_empty() {
                    reply_err(&emitter, cmd.id, "missing query".to_string());
                } else {
                    match hypr_request(q) {
                        Ok(raw) => {
                            let parsed = serde_json::from_str::<JsonValue>(&raw)
                                .unwrap_or(JsonValue::String(raw));
                            reply_ok(&emitter, cmd.id, Some(parsed));
                        }
                        Err(e) => reply_err(&emitter, cmd.id, e),
                    }
                }
            }
            "hypr.eval_dispatch" | "eval_dispatch" => {
                let expr = args.get("expr").and_then(|v| v.as_str()).unwrap_or("");
                if expr.is_empty() {
                    reply_err(&emitter, cmd.id, "missing expr".to_string());
                } else {
                    match hypr_ipc::eval_dispatch(expr) {
                        Ok(resp) => {
                            reply_ok(&emitter, cmd.id, Some(JsonValue::String(resp.trim().to_string())))
                        }
                        Err(e) => reply_err(&emitter, cmd.id, e),
                    }
                }
            }
            "hypr.dispatch" | "dispatch" => {
                let raw_cmd = if let Some(c) = args.get("command").and_then(|v| v.as_str()) {
                    c.to_string()
                } else {
                    let disp = args.get("dispatcher").and_then(|v| v.as_str()).unwrap_or("");
                    let arg = args.get("arg").and_then(|v| v.as_str()).unwrap_or("");
                    if arg.is_empty() {
                        format!("dispatch {disp}")
                    } else {
                        format!("dispatch {disp} {arg}")
                    }
                };
                match hypr_request(&raw_cmd) {
                    Ok(resp) => {
                        let trimmed = resp.trim().to_string();
                        if hypr_ipc::is_error_response(&trimmed) {
                            reply_err(&emitter, cmd.id, trimmed);
                        } else {
                            reply_ok(&emitter, cmd.id, Some(JsonValue::String(trimmed)));
                        }
                    }
                    Err(e) => reply_err(&emitter, cmd.id, e),
                }
            }
            "hypr.eval" | "eval" => {
                let code = args.get("code").and_then(|v| v.as_str()).unwrap_or("");
                if code.is_empty() {
                    reply_err(&emitter, cmd.id, "missing code".to_string());
                } else {
                    match hypr_ipc::eval(code) {
                        Ok(resp) => {
                            reply_ok(&emitter, cmd.id, Some(JsonValue::String(resp.trim().to_string())))
                        }
                        Err(e) => reply_err(&emitter, cmd.id, e),
                    }
                }
            }
            "hypr.batch" | "batch" => {
                let cmds: Vec<String> = args
                    .get("commands")
                    .and_then(|v| v.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|v| v.as_str().map(String::from))
                            .collect()
                    })
                    .unwrap_or_default();
                match hypr_ipc::batch(&cmds) {
                    Ok(resp) => {
                        if hypr_ipc::is_error_response(&resp) {
                            reply_err(&emitter, cmd.id, resp.trim().to_string());
                        } else {
                            reply_ok(&emitter, cmd.id, Some(JsonValue::String(resp.trim().to_string())));
                        }
                    }
                    Err(e) => reply_err(&emitter, cmd.id, e),
                }
            }
            "hypr.setcursor" | "setcursor" => {
                let theme = args.get("theme").and_then(|v| v.as_str()).unwrap_or("");
                let size = args.get("size").and_then(|v| v.as_u64()).unwrap_or(24) as u32;
                if theme.is_empty() {
                    reply_err(&emitter, cmd.id, "missing theme".to_string());
                } else {
                    match hypr_ipc::setcursor(theme, size) {
                        Ok(resp) => reply_ok(&emitter, cmd.id, Some(JsonValue::String(resp.trim().to_string()))),
                        Err(e) => reply_err(&emitter, cmd.id, e),
                    }
                }
            }
            "hypr.switchxkblayout" | "switchxkblayout" => {
                let device = args.get("device").and_then(|v| v.as_str()).unwrap_or("current");
                let lcmd = args.get("cmd").and_then(|v| v.as_str()).unwrap_or("next");
                match hypr_ipc::switchxkblayout(device, lcmd) {
                    Ok(resp) => reply_ok(&emitter, cmd.id, Some(JsonValue::String(resp.trim().to_string()))),
                    Err(e) => reply_err(&emitter, cmd.id, e),
                }
            }
            "hypr.monitors.apply" => {
                // Lua mode: one multi-line `eval` with `hl.monitor({...})`;
                // classic mode: `[[BATCH]] keyword monitor ...`.
                let rules: Vec<String> = args
                    .get("rules")
                    .and_then(|v| v.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|v| v.as_str().map(String::from))
                            .collect()
                    })
                    .unwrap_or_default();
                match hypr_ipc::apply_monitors(&rules) {
                    Ok(_) => {
                        emitter.emit(&OutEvent::Monitors {
                            data: hypr_json("j/monitors all"),
                        });
                        reply_ok(&emitter, cmd.id, None);
                    }
                    Err(e) => reply_err(&emitter, cmd.id, e),
                }
            }
            other => reply_err(&emitter, cmd.id, format!("unknown command: {other}")),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_screencast_v1_and_v2_with_commas_in_title() {
        let s1 = parse_screencast_event("screencast", "1,monitor");
        assert!(s1.active);
        assert_eq!(s1.kind, "monitor");

        let s2 = parse_screencast_event("screencastv2", "1,window,Docs, Notes, and Chat — Zen");
        assert!(s2.active);
        assert_eq!(s2.kind, "window");
        assert_eq!(s2.name, "Docs, Notes, and Chat — Zen");

        let s3 = parse_screencast_event("screencastv2", "0,monitor,eDP-1");
        assert!(!s3.active);
        assert_eq!(s3.kind, "");
        assert_eq!(s3.name, "");
    }
}
