import QtQuick
import Quickshell
import Quickshell.Hyprland

// ============================================================================
// CompositorShortcuts — non-visual adapter isolating `Quickshell.Hyprland`
// `GlobalShortcut` behind `CompositorService.capabilities.globalShortcuts`.
//
// Uses `QtObject` + `LazyLoader` so it can live directly under `ShellRoot`
// and consumes 0 resources on compositors without global shortcuts support.
// ============================================================================
QtObject {
    id: root

    property string appid: "quickshell"
    property string name: ""
    property string description: ""

    signal pressed()
    signal released()

    property LazyLoader _shortcutLoader: LazyLoader {
        active: CompositorService.hasCapability("globalShortcuts") && root.name !== ""
        component: Component {
            GlobalShortcut {
                appid: root.appid
                name: root.name
                description: root.description
                onPressed: root.pressed()
                onReleased: root.released()
            }
        }
    }
}
