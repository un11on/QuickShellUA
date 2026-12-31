//! CLI subcommand `qsua comp <focused-output|snapshot|capabilities>` and
//! compositor-agnostic embedded daemon service (`run_embedded_service`).

use compositor::{CompEvent, CompositorBackend, Snapshot};
use serde_json::{json, Value as JsonValue};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc};
use std::thread;

fn snapshot_to_qml_monitors(snap: &Snapshot) -> JsonValue {
    let arr: Vec<JsonValue> = snap
        .monitors
        .iter()
        .enumerate()
        .map(|(idx, m)| {
            json!({
                "id": idx,
                "name": m.name,
                "x": m.x,
                "y": m.y,
                "width": m.width,
                "height": m.height,
                "scale": m.scale,
                "transform": m.transform,
                "focused": m.focused,
                "activeWorkspace": {
                    "id": m.active_workspace.parse::<i64>().unwrap_or(0),
                    "name": m.active_workspace,
                },
                "specialWorkspace": match &m.special_workspace {
                    Some(sw) => json!({ "id": -1, "name": sw }),
                    None => json!({ "id": 0, "name": "" }),
                },
            })
        })
        .collect();
    JsonValue::Array(arr)
}

fn snapshot_to_qml_workspaces(snap: &Snapshot) -> JsonValue {
    let arr: Vec<JsonValue> = snap
        .workspaces
        .iter()
        .map(|w| {
            json!({
                "id": w.idx,
                "wsId": w.id,
                "name": w.name,
                "monitor": w.monitor,
                "windows": w.windows,
                "active": w.active,
                "special": w.special,
            })
        })
        .collect();
    JsonValue::Array(arr)
}

fn snapshot_to_qml_clients(snap: &Snapshot) -> JsonValue {
    let arr: Vec<JsonValue> = snap
        .windows
        .iter()
        .map(|w| {
            let (at, size) = match &w.rect {
                Some(r) => (json!([r.x, r.y]), json!([r.w, r.h])),
                None => (json!([0, 0]), json!([0, 0])),
            };
            let ws_idx = snap
                .workspaces
                .iter()
                .find(|ws| ws.id == w.workspace)
                .map(|ws| ws.idx)
                .unwrap_or_else(|| w.workspace.parse::<i32>().unwrap_or(0));
            json!({
                "address": w.id,
                "class": w.app_id,
                "title": w.title,
                "workspace": {
                    "id": ws_idx,
                    "name": w.workspace,
                },
                "monitor": w.monitor,
                "floating": w.floating,
                "fullscreen": w.fullscreen,
                "mapped": w.mapped,
                "hidden": w.hidden,
                "at": at,
                "size": size,
                "pid": w.pid.unwrap_or(0),
            })
        })
        .collect();
    JsonValue::Array(arr)
}

fn snapshot_to_qml_active_ws(snap: &Snapshot) -> JsonValue {
    if let Some(ws) = snap
        .workspaces
        .iter()
        .find(|w| w.id == snap.active_workspace || w.active)
    {
        json!({
            "id": ws.idx,
            "wsId": ws.id,
            "name": ws.name,
            "monitor": ws.monitor,
        })
    } else {
        JsonValue::Null
    }
}

fn snapshot_to_qml_active_window(snap: &Snapshot) -> JsonValue {
    let ws_idx = snap
        .workspaces
        .iter()
        .find(|ws| ws.id == snap.active_window.workspace)
        .map(|ws| ws.idx)
        .unwrap_or(0);
    json!({
        "address": snap.active_window.id,
        "class": snap.active_window.app_id,
        "title": snap.active_window.title,
        "workspaceId": ws_idx,
        "fullscreen": snap.active_window.fullscreen,
        "fullscreenMode": snap.active_window.fullscreen_mode,
    })
}

fn emit_json(emit: &Arc<dyn Fn(String) + Send + Sync>, val: &JsonValue) {
    if let Ok(line) = serde_json::to_string(val) {
        emit(line);
    }
}

fn emit_full_snapshot(backend: &dyn CompositorBackend, emit: &Arc<dyn Fn(String) + Send + Sync>) {
    let snap = backend.snapshot().unwrap_or_else(|_| Snapshot {
        backend: backend.name().to_string(),
        config_mode: "none".to_string(),
        capabilities: backend.capabilities(),
        ..Snapshot::default()
    });
    let payload = json!({
        "type": "snapshot",
        "available": backend.name() != "generic",
        "backend": snap.backend,
        "configMode": snap.config_mode,
        "hyprVersion": snap.version,
        "capabilities": snap.capabilities,
        "monitors": snapshot_to_qml_monitors(&snap),
        "workspaces": snapshot_to_qml_workspaces(&snap),
        "clients": snapshot_to_qml_clients(&snap),
        "activeWorkspace": snapshot_to_qml_active_ws(&snap),
        "activeWindow": snapshot_to_qml_active_window(&snap),
        "layout": snap.layout,
        "fullscreen": snap.fullscreen,
        "fullscreenMode": snap.fullscreen_mode,
        "leds": { "capsLock": false, "numLock": false },
        "sharing": snap.sharing,
    });
    emit_json(emit, &payload);
}

/// Embedded daemon service runner for the compositor stream (`"hypr"` slot).
///
/// - On Hyprland: runs `hypr_d::run_embedded` directly (zero-regression native path).
/// - On Sway / Niri / Generic: emits normalized snapshots and drives a blocking
///   `CompositorBackend::run_events()` background thread with 0.0% idle CPU.
pub fn run_embedded_service(
    rx: mpsc::Receiver<String>,
    emit: Arc<dyn Fn(String) + Send + Sync>,
    shutdown: Arc<AtomicBool>,
) {
    let backend = compositor::shared_backend();
    if backend.name() == "hyprland" {
        hypr_d::run_embedded(rx, emit, shutdown);
        return;
    }

    // 1. Initial normalized snapshot
    emit_full_snapshot(backend, &emit);

    // 2. Blocking event stream thread (SUBSCRIBE on Sway, EventStream on Niri, idle wait on Generic)
    let ev_stop = Arc::new(AtomicBool::new(false));
    let ev_stop_thread = Arc::clone(&ev_stop);
    let shutdown_thread = Arc::clone(&shutdown);
    let emit_ev = Arc::clone(&emit);

    let ev_handle = thread::Builder::new()
        .name(format!("qsua-comp-{}", backend.name()))
        .spawn(move || {
            // Mirror daemon shutdown into ev_stop via a combined check inside callback
            let _ = backend.run_events(
                Arc::clone(&ev_stop_thread),
                Box::new(move |ev: CompEvent| {
                    if shutdown_thread.load(Ordering::Relaxed)
                        || ev_stop_thread.load(Ordering::Relaxed)
                    {
                        return;
                    }
                    let Ok(snap) = backend.snapshot() else {
                        return;
                    };
                    match ev {
                        CompEvent::Monitors => {
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "monitors",
                                    "data": snapshot_to_qml_monitors(&snap),
                                }),
                            );
                        }
                        CompEvent::Workspaces => {
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "workspaces",
                                    "workspaces": snapshot_to_qml_workspaces(&snap),
                                    "activeWorkspace": snapshot_to_qml_active_ws(&snap),
                                }),
                            );
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "clients",
                                    "data": snapshot_to_qml_clients(&snap),
                                }),
                            );
                        }
                        CompEvent::Windows => {
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "clients",
                                    "data": snapshot_to_qml_clients(&snap),
                                }),
                            );
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "activewindow",
                                    "data": snapshot_to_qml_active_window(&snap),
                                }),
                            );
                        }
                        CompEvent::ActiveWindow => {
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "activewindow",
                                    "data": snapshot_to_qml_active_window(&snap),
                                }),
                            );
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "fullscreen",
                                    "active": snap.fullscreen,
                                    "mode": snap.fullscreen_mode,
                                }),
                            );
                        }
                        CompEvent::Fullscreen => {
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "fullscreen",
                                    "active": snap.fullscreen,
                                    "mode": snap.fullscreen_mode,
                                }),
                            );
                        }
                        CompEvent::Layout => {
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "layout",
                                    "data": snap.layout,
                                }),
                            );
                        }
                        CompEvent::Sharing { state } => {
                            emit_json(
                                &emit_ev,
                                &json!({
                                    "type": "sharing",
                                    "data": state,
                                }),
                            );
                        }
                    }
                }),
            );
        });

    // 3. Command loop on rx (handles client reconnect snapshots & graceful shutdown)
    for line in rx {
        if shutdown.load(Ordering::Relaxed) {
            break;
        }
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let Ok(val) = serde_json::from_str::<JsonValue>(trimmed) else {
            continue;
        };
        let id = val.get("id").cloned().unwrap_or(JsonValue::Null);
        let cmd = val.get("cmd").and_then(|v| v.as_str()).unwrap_or("");
        match cmd {
            "snapshot" => emit_full_snapshot(backend, &emit),
            "clients.refresh" => {
                if let Ok(snap) = backend.snapshot() {
                    emit_json(
                        &emit,
                        &json!({
                            "type": "clients",
                            "data": snapshot_to_qml_clients(&snap),
                        }),
                    );
                }
            }
            "leds.poll" => {
                emit_json(
                    &emit,
                    &json!({
                        "type": "leds",
                        "data": { "capsLock": false, "numLock": false },
                    }),
                );
            }
            _ => {
                emit_json(
                    &emit,
                    &json!({
                        "type": "reply",
                        "id": id,
                        "ok": false,
                        "error": format!("unsupported on {}", backend.name()),
                    }),
                );
            }
        }
    }

    ev_stop.store(true, Ordering::Relaxed);
    if let Ok(h) = ev_handle {
        let _ = h.join();
    }
}

pub fn run(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("");
    match sub {
        "focused-output" => {
            let backend = compositor::shared_backend();
            if let Some(out) = backend.focused_output() {
                if !out.is_empty() {
                    println!("{out}");
                    return 0;
                }
            }
            1
        }
        "snapshot" => {
            let backend = compositor::shared_backend();
            match backend.snapshot() {
                Ok(snap) => match serde_json::to_string(&snap) {
                    Ok(s) => {
                        println!("{s}");
                        0
                    }
                    Err(e) => {
                        eprintln!("qsua comp snapshot: serialize error: {e}");
                        1
                    }
                },
                Err(e) => {
                    eprintln!("qsua comp snapshot: {e}");
                    1
                }
            }
        }
        "capabilities" => {
            let backend = compositor::shared_backend();
            let payload = json!({
                "backend": backend.name(),
                "capabilities": backend.capabilities(),
            });
            println!("{payload}");
            0
        }
        "-h" | "--help" | "help" | "" => {
            println!("Usage: qsua comp <focused-output|snapshot|capabilities>");
            0
        }
        other => {
            eprintln!("qsua comp: unknown subcommand '{other}'");
            2
        }
    }
}
