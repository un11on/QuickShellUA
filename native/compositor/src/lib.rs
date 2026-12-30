//! Compositor-agnostic Wayland backend abstraction for QuickShellUA.
//!
//! Normalizes monitors, workspaces, windows, active focus, keyboard layout,
//! fullscreen state, screencast sharing, and semantic actions across Wayland
//! compositors (Hyprland, future Niri/Sway, and a safe `GenericBackend` fallback).

pub mod generic;
pub mod hyprland;

use serde::{Deserialize, Serialize};
use serde_json::Value as JsonValue;
use std::env;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, OnceLock};
use std::thread;
use std::time::Duration;

/// Normalized workspace identifier.
///
/// Stored as `String` (never `i64`) so backends can natively represent:
/// - Hyprland numeric IDs (`"1"`, `"2"`) and special workspaces (`"special:scratchpad"`)
/// - Niri `u64` workspace IDs
/// - Sway named workspaces (`"web"`, `"1:term"`)
pub type WsId = String;

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Monitor {
    pub name: String,
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
    pub scale: f64,
    pub transform: i32,
    pub focused: bool,
    pub active_workspace: WsId,
    pub special_workspace: Option<WsId>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Workspace {
    pub id: WsId,
    pub idx: i32,
    pub name: String,
    pub monitor: String,
    pub windows: u32,
    pub active: bool,
    pub special: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Window {
    pub id: String,
    pub app_id: String,
    pub title: String,
    pub workspace: WsId,
    pub monitor: String,
    pub floating: bool,
    /// `0` = normal, `1` = maximize / tiled-fullscreen, `2` = true fullscreen.
    pub fullscreen: u8,
    pub mapped: bool,
    pub hidden: bool,
    pub rect: Option<Rect>,
    pub pid: Option<u32>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ActiveWindow {
    pub id: String,
    pub app_id: String,
    pub title: String,
    pub workspace: WsId,
    pub fullscreen: bool,
    pub fullscreen_mode: u8,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct LayoutState {
    pub keyboard: String,
    pub keymap: String,
    pub layout_string: String,
    pub active_index: i64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SharingState {
    pub active: bool,
    #[serde(rename = "type")]
    pub kind: String,
    pub name: String,
}

#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Capabilities {
    pub workspaces: bool,
    pub special_workspaces: bool,
    pub window_geometry: bool,
    pub fullscreen_state: bool,
    pub screencast_event: bool,
    pub runtime_keyword: bool,
    pub monitor_apply: bool,
    pub cursor_zoom: bool,
    pub anim_sync: bool,
    pub window_thumbnails: bool,
    pub global_shortcuts: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub backend: String,
    pub version: String,
    pub config_mode: String,
    pub capabilities: Capabilities,
    pub monitors: Vec<Monitor>,
    pub workspaces: Vec<Workspace>,
    pub windows: Vec<Window>,
    pub active_workspace: WsId,
    pub active_window: ActiveWindow,
    pub layout: LayoutState,
    pub fullscreen: bool,
    pub fullscreen_mode: u8,
    pub true_fullscreen: bool,
    pub sharing: SharingState,
    pub sharing_app: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MonitorRule {
    pub output: String,
    #[serde(default)]
    pub mode: Option<String>,
    #[serde(default)]
    pub position: Option<String>,
    #[serde(default)]
    pub scale: Option<f64>,
    #[serde(default)]
    pub transform: Option<i32>,
    #[serde(default)]
    pub disabled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Action {
    FocusWindow {
        id: String,
    },
    CloseWindow {
        id: String,
    },
    FocusWorkspace {
        id: WsId,
    },
    MoveWindowToWorkspace {
        id: String,
        ws: WsId,
    },
    ToggleFullscreen {
        #[serde(default)]
        mode: Option<u8>,
    },
    ToggleFloating {
        #[serde(default)]
        id: Option<String>,
    },
    NextLayout,
    SetLayout {
        index: u32,
    },
    ApplyMonitors {
        rules: Vec<MonitorRule>,
    },
    SetCursor {
        theme: String,
        size: u32,
    },
    CursorZoom {
        factor: f64,
    },
    Exec {
        cmd: String,
    },
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum CompEvent {
    Monitors,
    Workspaces,
    Windows,
    ActiveWindow,
    Fullscreen,
    Layout,
    Sharing { state: SharingState },
}

/// Core trait implemented by each Wayland compositor backend.
pub trait CompositorBackend: Send + Sync {
    fn name(&self) -> &'static str;
    fn capabilities(&self) -> Capabilities;
    fn snapshot(&self) -> Result<Snapshot, String>;
    fn run_events(
        &self,
        stop: Arc<AtomicBool>,
        on_event: Box<dyn Fn(CompEvent) + Send + Sync>,
    ) -> Result<(), String>;
    fn action(&self, act: Action) -> Result<JsonValue, String>;
    fn raw(&self, cmd: &str, args: &JsonValue) -> Result<JsonValue, String>;

    fn focused_output(&self) -> Option<String> {
        let snap = self.snapshot().ok()?;
        snap.monitors
            .iter()
            .find(|m| m.focused)
            .or_else(|| snap.monitors.first())
            .map(|m| m.name.clone())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DetectedKind {
    Hyprland,
    Niri,
    Sway,
    Generic,
}

/// Pure, unit-testable compositor kind selection from environment signals.
pub fn detect_kind_from_env(
    override_val: Option<&str>,
    has_hypr: bool,
    has_niri: bool,
    has_sway: bool,
) -> DetectedKind {
    if let Some(raw) = override_val.map(|s| s.trim()).filter(|s| !s.is_empty()) {
        match raw.to_ascii_lowercase().as_str() {
            "hyprland" | "hypr" => return DetectedKind::Hyprland,
            "niri" => return DetectedKind::Niri,
            "sway" => return DetectedKind::Sway,
            "generic" | "none" => return DetectedKind::Generic,
            _ => {}
        }
    }
    if has_hypr {
        DetectedKind::Hyprland
    } else if has_niri {
        DetectedKind::Niri
    } else if has_sway {
        DetectedKind::Sway
    } else {
        DetectedKind::Generic
    }
}

fn env_non_empty(key: &str) -> bool {
    env::var(key)
        .ok()
        .map(|v| !v.trim().is_empty())
        .unwrap_or(false)
}

fn probe_kind_once() -> DetectedKind {
    let override_val = env::var("QSUA_COMPOSITOR").ok();
    let has_hypr = env_non_empty("HYPRLAND_INSTANCE_SIGNATURE") || hypr_ipc::is_available();
    let has_niri = env_non_empty("NIRI_SOCKET");
    let has_sway = env_non_empty("SWAYSOCK");
    detect_kind_from_env(override_val.as_deref(), has_hypr, has_niri, has_sway)
}

/// One-shot startup autodetection with a short 3x300ms retry if the compositor
/// socket is still coming up under systemd.
pub fn detect_backend() -> Box<dyn CompositorBackend> {
    let mut kind = probe_kind_once();
    if kind == DetectedKind::Generic && !env_non_empty("QSUA_COMPOSITOR") {
        for _ in 0..2 {
            thread::sleep(Duration::from_millis(300));
            kind = probe_kind_once();
            if kind != DetectedKind::Generic {
                break;
            }
        }
    }
    match kind {
        DetectedKind::Hyprland => Box::new(hyprland::HyprlandBackend::new()),
        // Niri and Sway backends are planned for Phase 3; degrade cleanly to GenericBackend for now.
        DetectedKind::Niri | DetectedKind::Sway | DetectedKind::Generic => {
            Box::new(generic::GenericBackend::new())
        }
    }
}

/// Shared process-wide backend instance detected once on first use.
pub fn shared_backend() -> &'static dyn CompositorBackend {
    static BACKEND: OnceLock<Box<dyn CompositorBackend>> = OnceLock::new();
    BACKEND.get_or_init(detect_backend).as_ref()
}
