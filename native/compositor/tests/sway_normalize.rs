use compositor::sway::{build_snapshot, encode_frame, read_frame, sway_capabilities};
use compositor::Rect;
use serde_json::Value as JsonValue;
use std::io::Cursor;

fn load_fixture(name: &str) -> JsonValue {
    let path = format!("{}/tests/fixtures/sway/{name}", env!("CARGO_MANIFEST_DIR"));
    let raw = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"));
    serde_json::from_str(&raw).unwrap_or_else(|e| panic!("parse {path}: {e}"))
}

#[test]
fn i3_ipc_frame_roundtrip() {
    let payload = br#"["workspace","window"]"#;
    let bytes = encode_frame(2, payload);
    assert_eq!(&bytes[0..6], b"i3-ipc");
    let mut cur = Cursor::new(bytes);
    let (msg_type, decoded) = read_frame(&mut cur).expect("read_frame");
    assert_eq!(msg_type, 2);
    assert_eq!(decoded, payload);
}

#[test]
fn normalizes_sway_snapshot_from_fixtures() {
    let outputs = load_fixture("outputs.json");
    let workspaces = load_fixture("workspaces.json");
    let tree = load_fixture("tree.json");
    let inputs = load_fixture("inputs.json");

    let snap = build_snapshot(
        &outputs,
        &workspaces,
        &tree,
        &inputs,
        "1.10.1".to_string(),
    );

    assert_eq!(snap.backend, "sway");
    assert_eq!(snap.version, "1.10.1");
    assert_eq!(snap.capabilities, sway_capabilities());
    assert!(snap.capabilities.workspaces);
    assert!(snap.capabilities.window_geometry);
    assert!(snap.capabilities.fullscreen_state);
    assert!(snap.capabilities.monitor_apply);
    assert!(!snap.capabilities.cursor_zoom);
    assert!(!snap.capabilities.anim_sync);
    assert!(!snap.capabilities.special_workspaces);

    // Inactive DP-2 filtered out
    assert_eq!(snap.monitors.len(), 2);
    assert_eq!(snap.monitors[0].name, "DP-1");
    assert!(snap.monitors[0].focused);
    assert_eq!(snap.monitors[0].active_workspace, "1:term");
    assert_eq!(snap.monitors[1].name, "HDMI-A-1");
    assert_eq!(snap.monitors[1].transform, 1);
    assert_eq!(snap.monitors[1].active_workspace, "web");

    // Named workspaces + window counts from tree
    assert_eq!(snap.active_workspace, "1:term");
    assert_eq!(snap.workspaces.len(), 2);
    assert_eq!(snap.workspaces[0].id, "1:term");
    assert_eq!(snap.workspaces[0].idx, 1);
    assert!(snap.workspaces[0].active);
    assert_eq!(snap.workspaces[0].windows, 2);
    assert_eq!(snap.workspaces[1].id, "web");
    assert_eq!(snap.workspaces[1].name, "web");
    assert_eq!(snap.workspaces[1].windows, 1);

    // Windows: scratchpad + Wayland kitty + XWayland Steam + Firefox
    assert_eq!(snap.windows.len(), 4);
    let scratch = snap.windows.iter().find(|w| w.id == "99").expect("scratch");
    assert_eq!(scratch.workspace, "__i3_scratch");
    assert!(scratch.hidden);
    assert!(scratch.floating);

    let kitty = snap.windows.iter().find(|w| w.id == "101").expect("kitty");
    assert_eq!(kitty.app_id, "kitty");
    assert_eq!(kitty.monitor, "DP-1");
    assert_eq!(kitty.fullscreen, 2);
    assert!(!kitty.floating);

    let steam = snap.windows.iter().find(|w| w.id == "102").expect("steam");
    // XWayland fallback: app_id == null -> window_properties.class == "steam"
    assert_eq!(steam.app_id, "steam");
    assert!(steam.floating);
    assert_eq!(
        steam.rect,
        Some(Rect {
            x: 120,
            y: 140,
            w: 1024,
            h: 720
        })
    );

    // Active window & fullscreen
    assert_eq!(snap.active_window.id, "101");
    assert_eq!(snap.active_window.app_id, "kitty");
    assert!(snap.fullscreen);
    assert!(snap.true_fullscreen);

    // Keyboard layout from GET_INPUTS
    assert_eq!(snap.layout.keymap, "Ukrainian");
    assert_eq!(snap.layout.layout_string, "English (US),Ukrainian");
    assert_eq!(snap.layout.active_index, 1);
}
