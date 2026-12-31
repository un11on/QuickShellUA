import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

// ============================================================================
// FocusGrabAdapter — compositor-agnostic click-outside dismiss adapter.
//
// • On Hyprland (`CompositorService.backend === "hyprland"`): uses native
//   `HyprlandFocusGrab` (100% identical native focus-grab physics).
// • On other Wayland compositors (`niri` / `sway` / `generic`): spawns a lazy
//   transparent click-catcher `PanelWindow` on `WlrLayer.Top` while popup
//   overlays stay on `WlrLayer.Overlay`, avoiding any z-order conflict between
//   two `WlrLayer.Top` surfaces. Unloaded when `active === false` (0.0% idle).
// ============================================================================
QtObject {
    id: root

    property bool active: false
    property var windows: []
    property var screen: null

    signal cleared()

    readonly property bool _useHyprGrab: CompositorService.backend === "hyprland"

    property HyprlandFocusGrab _hyprGrab: HyprlandFocusGrab {
        active: root.active && root._useHyprGrab
        windows: root.windows
        onCleared: root.cleared()
    }

    property LazyLoader _fallbackCatcherLoader: LazyLoader {
        active: root.active && !root._useHyprGrab
        component: Component {
            PanelWindow {
                visible: true
                color: "transparent"
                screen: root.screen
                    ? root.screen
                    : CompositorService.focusedScreen(Quickshell.screens[0])

                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }

                WlrLayershell.namespace: "quickshell-focus-catcher"
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.exclusionMode: ExclusionMode.Ignore
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onPressed: root.cleared()
                }
            }
        }
    }
}
