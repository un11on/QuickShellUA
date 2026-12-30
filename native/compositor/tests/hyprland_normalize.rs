use compositor::generic::GenericBackend;
use compositor::hyprland::{build_snapshot, hyprland_capabilities};
use compositor::{
    detect_kind_from_env, Action, CompositorBackend, DetectedKind, Rect, SharingState,
};
use serde_json::{json, Value as JsonValue};

fn load_fixture(name: &str) -> JsonValue {
    let path = format!(
        "{}/tests/fixtures/hyprland/{name}",
        env!("CARGO_MANIFEST_DIR")
    );
    let raw = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"));
    serde_json::from_str(&raw).unwrap_or_else(|e| panic!("parse {path}: {e}"))
}

#[test]
fn normalizes_hyprland_snapshot_from_fixtures() {
    let monitors = load_fixture("monitors.json");
    let workspaces = load_fixture("workspaces.json");
    let clients = load_fixture("clients.json");
    let active_ws = load_fixture("activeworkspace.json");
    let active_win = load_fixture("activewindow.json");
    let devices = load_fixture("devices.json");

    let snap = build_snapshot(
        &monitors,
        &workspaces,
        &clients,
        &active_ws,
        &active_win,
        &devices,
        "0.57.2".to_string(),
        "lua".to_string(),
        SharingState {
            active: true,
            kind: "monitor".to_string(),
            name: "OBS Studio".to_string(),
        },
    );

    assert_eq!(snap.backend, "hyprland");
    assert_eq!(snap.version, "0.57.2");
    assert_eq!(snap.config_mode, "lua");
    assert_eq!(snap.capabilities, hyprland_capabilities());
    assert_eq!(snap.active_workspace, "1");

    // Monitors
    assert_eq!(snap.monitors.len(), 2);
    assert_eq!(snap.monitors[0].name, "DP-1");
    assert!(snap.monitors[0].focused);
    assert_eq!(snap.monitors[0].active_workspace, "1");
    assert_eq!(snap.monitors[0].special_workspace, None);
    assert_eq!(snap.monitors[1].name, "HDMI-A-1");
    assert_eq!(snap.monitors[1].transform, 1);
    assert_eq!(
        snap.monitors[1].special_workspace.as_deref(),
        Some("special:scratchpad")
    );

    // Workspaces sorted: regular by idx, then special
    assert_eq!(snap.workspaces.len(), 3);
    assert_eq!(snap.workspaces[0].id, "1");
    assert_eq!(snap.workspaces[0].idx, 1);
    assert!(snap.workspaces[0].active);
    assert!(!snap.workspaces[0].special);
    assert_eq!(snap.workspaces[1].id, "2");
    assert!(!snap.workspaces[1].active);
    assert_eq!(snap.workspaces[2].id, "special:scratchpad");
    assert_eq!(snap.workspaces[2].idx, -98);
    assert!(snap.workspaces[2].special);

    // Windows
    assert_eq!(snap.windows.len(), 3);
    assert_eq!(snap.windows[0].app_id, "firefox");
    assert_eq!(snap.windows[0].workspace, "1");
    assert_eq!(snap.windows[0].monitor, "DP-1");
    assert!(!snap.windows[0].floating);
    assert_eq!(snap.windows[0].fullscreen, 0);
    assert_eq!(
        snap.windows[0].rect,
        Some(Rect {
            x: 12,
            y: 52,
            w: 1260,
            h: 1376
        })
    );
    assert_eq!(snap.windows[0].pid, Some(4210));

    assert_eq!(snap.windows[1].fullscreen, 2);
    assert!(snap.windows[1].floating);
    assert_eq!(snap.windows[2].workspace, "special:scratchpad");
    assert_eq!(snap.windows[2].monitor, "HDMI-A-1");
    assert!(snap.windows[2].hidden);

    // Active window & fullscreen flags
    assert_eq!(snap.active_window.id, "0x55a1b2c3d4f0");
    assert_eq!(snap.active_window.app_id, "kitty");
    assert_eq!(snap.active_window.workspace, "1");
    assert!(snap.fullscreen);
    assert_eq!(snap.fullscreen_mode, 2);
    assert!(snap.true_fullscreen);

    // Keyboard layout selects main keyboard
    assert_eq!(snap.layout.keyboard, "keychron-k2");
    assert_eq!(snap.layout.keymap, "Ukrainian");
    assert_eq!(snap.layout.layout_string, "us,ua");
    assert_eq!(snap.layout.active_index, 1);

    // Sharing
    assert!(snap.sharing.active);
    assert_eq!(snap.sharing_app, "OBS Studio");
}

#[test]
fn detects_compositor_kind_with_override_priority() {
    assert_eq!(
        detect_kind_from_env(Some("generic"), true, true, true),
        DetectedKind::Generic
    );
    assert_eq!(
        detect_kind_from_env(Some("niri"), true, false, false),
        DetectedKind::Niri
    );
    assert_eq!(
        detect_kind_from_env(Some("sway"), false, false, false),
        DetectedKind::Sway
    );
    assert_eq!(
        detect_kind_from_env(None, true, true, true),
        DetectedKind::Hyprland
    );
    assert_eq!(
        detect_kind_from_env(None, false, true, true),
        DetectedKind::Niri
    );
    assert_eq!(
        detect_kind_from_env(None, false, false, true),
        DetectedKind::Sway
    );
    assert_eq!(
        detect_kind_from_env(None, false, false, false),
        DetectedKind::Generic
    );
}

#[test]
fn generic_backend_degrades_cleanly() {
    let b = GenericBackend::new();
    assert_eq!(b.name(), "generic");
    assert!(!b.capabilities().workspaces);
    assert!(!b.capabilities().runtime_keyword);
    let snap = b.snapshot().expect("generic snapshot");
    assert_eq!(snap.backend, "generic");
    assert!(snap.monitors.is_empty());
    assert!(snap.workspaces.is_empty());
    assert!(snap.windows.is_empty());
    assert_eq!(b.focused_output(), None);
    let act_err = b.action(Action::NextLayout).unwrap_err();
    assert!(act_err.contains("unsupported on generic"));
    let raw_err = b.raw("dispatch", &json!({})).unwrap_err();
    assert!(raw_err.contains("unsupported on generic"));
}
