use compositor::niri::{build_snapshot, map_niri_event};
use compositor::{CompEvent, Rect};
use serde_json::{json, Value as JsonValue};

fn load_fixture(name: &str) -> JsonValue {
    let path = format!("{}/tests/fixtures/niri/{name}", env!("CARGO_MANIFEST_DIR"));
    let raw = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"));
    serde_json::from_str(&raw).unwrap_or_else(|e| panic!("parse {path}: {e}"))
}

#[test]
fn normalizes_niri_snapshot_from_fixtures() {
    let outputs = load_fixture("outputs.json");
    let workspaces = load_fixture("workspaces.json");
    let windows = load_fixture("windows.json");
    let focused = load_fixture("focused_window.json");
    let kb = load_fixture("keyboard_layouts.json");

    let snap = build_snapshot(
        &outputs,
        &workspaces,
        &windows,
        &focused,
        &kb,
        "25.05".to_string(),
    );

    assert_eq!(snap.backend, "niri");
    assert_eq!(snap.version, "25.05");
    assert_eq!(snap.config_mode, "kdl");

    // Dynamic capabilities detected from present JSON fields
    assert!(snap.capabilities.workspaces);
    assert!(snap.capabilities.window_geometry);
    assert!(snap.capabilities.fullscreen_state);
    assert!(!snap.capabilities.monitor_apply);
    assert!(!snap.capabilities.cursor_zoom);
    assert!(!snap.capabilities.anim_sync);
    assert!(!snap.capabilities.special_workspaces);

    // Monitors
    assert_eq!(snap.monitors.len(), 2);
    assert_eq!(snap.monitors[0].name, "DP-1");
    assert!(snap.monitors[0].focused);
    assert_eq!(snap.monitors[0].active_workspace, "10");
    assert_eq!(snap.monitors[1].name, "HDMI-A-1");
    assert_eq!(snap.monitors[1].transform, 1);
    assert_eq!(snap.monitors[1].active_workspace, "20");

    // Workspaces: stable u64 id separated from per-monitor idx
    assert_eq!(snap.active_workspace, "10");
    assert_eq!(snap.workspaces.len(), 3);
    let ws10 = snap.workspaces.iter().find(|w| w.id == "10").expect("ws 10");
    assert_eq!(ws10.idx, 1);
    assert_eq!(ws10.name, "1");
    assert_eq!(ws10.monitor, "DP-1");
    assert!(ws10.active);
    assert_eq!(ws10.windows, 1);

    let ws11 = snap.workspaces.iter().find(|w| w.id == "11").expect("ws 11");
    assert_eq!(ws11.idx, 2);
    assert_eq!(ws11.name, "code");

    let ws20 = snap.workspaces.iter().find(|w| w.id == "20").expect("ws 20");
    assert_eq!(ws20.idx, 1); // same per-monitor idx as ws10, different stable id!
    assert_eq!(ws20.monitor, "HDMI-A-1");
    assert_eq!(ws20.windows, 1);

    // Windows
    assert_eq!(snap.windows.len(), 2);
    assert_eq!(snap.windows[0].id, "42");
    assert_eq!(snap.windows[0].workspace, "10");
    assert_eq!(snap.windows[0].monitor, "DP-1");
    assert_eq!(snap.windows[0].fullscreen, 2);
    assert_eq!(
        snap.windows[0].rect,
        Some(Rect {
            x: 0,
            y: 0,
            w: 1280,
            h: 1400
        })
    );
    assert_eq!(snap.windows[1].id, "43");
    assert!(snap.windows[1].floating);
    assert_eq!(snap.windows[1].monitor, "HDMI-A-1");

    // Active window & layout
    assert_eq!(snap.active_window.id, "42");
    assert!(snap.fullscreen);
    assert!(snap.true_fullscreen);
    assert_eq!(snap.layout.keymap, "Ukrainian");
    assert_eq!(snap.layout.active_index, 1);
}

#[test]
fn niri_dynamic_capabilities_false_when_optional_fields_absent() {
    let outputs = load_fixture("outputs.json");
    let workspaces = load_fixture("workspaces.json");
    // Minimal older-Niri window JSON without `layout` or `is_fullscreen`
    let windows = json!({
        "Ok": {
            "Windows": [
                {
                    "id": 42,
                    "title": "Terminal",
                    "app_id": "kitty",
                    "workspace_id": 10,
                    "is_focused": true,
                    "is_floating": false
                }
            ]
        }
    });
    let focused = json!({ "Ok": { "FocusedWindow": null } });
    let kb = load_fixture("keyboard_layouts.json");

    let snap = build_snapshot(&outputs, &workspaces, &windows, &focused, &kb, "0.1.10".into());
    assert!(snap.capabilities.workspaces);
    assert!(!snap.capabilities.window_geometry);
    assert!(!snap.capabilities.fullscreen_state);
    assert_eq!(snap.windows[0].rect, None);
}

#[test]
fn maps_niri_event_stream_variants() {
    assert_eq!(
        map_niri_event(&json!({"WorkspacesChanged": {"workspaces": []}})),
        Some(CompEvent::Workspaces)
    );
    assert_eq!(
        map_niri_event(&json!({"WorkspaceActivated": {"id": 10, "focused": true}})),
        Some(CompEvent::Workspaces)
    );
    assert_eq!(
        map_niri_event(&json!({"WindowOpenedOrChanged": {"window": {"id": 1}}})),
        Some(CompEvent::Windows)
    );
    assert_eq!(
        map_niri_event(&json!({"WindowClosed": {"id": 1}})),
        Some(CompEvent::Windows)
    );
    assert_eq!(
        map_niri_event(&json!({"WindowFocusChanged": {"id": 42}})),
        Some(CompEvent::ActiveWindow)
    );
    assert_eq!(
        map_niri_event(&json!({"KeyboardLayoutSwitched": {"idx": 1}})),
        Some(CompEvent::Layout)
    );
    assert_eq!(map_niri_event(&json!({"Ok": "Handled"})), None);
}
