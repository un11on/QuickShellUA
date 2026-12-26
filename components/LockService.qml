pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

// ============================================================================
// LockService — центральний сервіс екрана блокування QuickShellUA.
//
// Відповідає за:
//   • стан блокування (locked) і вибір основного монітора;
//   • нативний таймер бездіяльності Wayland `IdleMonitor` (ext-idle-notify-v1)
//     із повагою до системних інгібіторів і повноекранного режиму;
//   • автоблокування перед сном / закриттям кришки (`CtrlService.prepareForSleep`);
//   • IPC-інтерфейс `lock` (`quickshell ipc call lock lock` / `status`).
// ============================================================================
QtObject {
    id: root

    property bool locked: false
    property string primaryScreenName: ""
    property var prelockFrames: ({})
    property string prelockGen: ""
    property bool _lockingPending: false
    readonly property string idleBackend: "Wayland IdleMonitor (ext-idle-notify-v1)"

    function _resolveFocusedScreenName() {
        if (Hyprland.focusedMonitor && Hyprland.focusedMonitor.name)
            return String(Hyprland.focusedMonitor.name)
        if (Quickshell.screens && Quickshell.screens.length > 0 && Quickshell.screens[0])
            return String(Quickshell.screens[0].name || "")
        return ""
    }

    function _commitLock() {
        prelockTimeoutTimer.stop()
        root._lockingPending = false
        if (root.locked)
            return
        root.primaryScreenName = root._resolveFocusedScreenName()
        root.locked = true
    }

    function lock() {
        if (root.locked || root._lockingPending)
            return
        root._lockingPending = true
        root.prelockFrames = ({})
        root.prelockGen = ""

        if (DaemonService.running) {
            prelockTimeoutTimer.restart()
            DaemonService.request("shot", "prelock", { deadlineMs: 400 }, function(ok, data, err) {
                if (!root._lockingPending)
                    return
                if (ok && data && Array.isArray(data.frames)) {
                    var map = ({})
                    for (var i = 0; i < data.frames.length; ++i) {
                        var f = data.frames[i]
                        if (f && f.output && f.path)
                            map[String(f.output)] = "file://" + String(f.path)
                    }
                    root.prelockFrames = map
                    root.prelockGen = String(data.gen || "")
                }
                root._commitLock()
            })
        } else {
            root._commitLock()
        }
    }

    function unlock() {
        prelockTimeoutTimer.stop()
        root._lockingPending = false
        var oldGen = root.prelockGen
        root.prelockFrames = ({})
        root.prelockGen = ""
        root.locked = false
        if (DaemonService.running) {
            DaemonService.request("shot", "prelock_cleanup", oldGen ? { gen: oldGen } : ({}))
        }
    }

    property Timer prelockTimeoutTimer: Timer {
        interval: 450
        repeat: false
        onTriggered: {
            if (root._lockingPending) {
                console.warn("LockService: prelock capture timed out (>450ms), locking with wallpaper fallback")
                root._commitLock()
            }
        }
    }

    function lockOrFallback() {
        root.lock()
    }

    // Deferred lock for modal overlays (PowerOverlay / CommandPalette / DashboardMenu):
    // gives the closing PanelWindow ~70ms to release exclusive keyboard focus before
    // WlSessionLock grabs it, and lives in this persistent singleton so Loader unload
    // cannot cancel it.
    function lockDeferred() {
        if (Config.lockScreenEnabled) {
            deferredLockTimer.restart()
        } else {
            root.lockOrFallback()
        }
    }

    property Timer deferredLockTimer: Timer {
        interval: 70
        repeat: false
        onTriggered: root.lock()
    }

    // Native Wayland ext-idle-notify-v1 monitor
    property IdleMonitor idleMonitor: IdleMonitor {
        enabled: Config.lockScreenEnabled && Config.lockScreenTimeoutSec > 0 && !root.locked
        timeout: Math.max(1, Config.lockScreenTimeoutSec)
        respectInhibitors: true

        onIsIdleChanged: {
            if (!isIdle || root.locked || !Config.lockScreenEnabled)
                return
            if (Config.lockScreenInhibitFullscreen && HyprService.fullscreen)
                return
            root.lock()
        }
    }

    // Native Wayland DPMS IdleMonitor (turns off displays via zwlr-output-power-management-v1)
    readonly property int dpmsTimeoutSec: Number((Config.settings && Config.settings.LockScreen && Config.settings.LockScreen.dpmsTimeoutSec) || 0)
    property IdleMonitor dpmsIdleMonitor: IdleMonitor {
        enabled: root.dpmsTimeoutSec > 0
        timeout: Math.max(10, root.dpmsTimeoutSec)
        respectInhibitors: true

        onIsIdleChanged: {
            if (isIdle) {
                if (Config.lockScreenInhibitFullscreen && HyprService.fullscreen)
                    return
                CtrlService.dpmsSet(false)
            } else {
                CtrlService.dpmsSet(true)
            }
        }
    }

    // Auto-lock on systemd-logind PrepareForSleep (suspend / lid close)
    property Connections ctrlConn: Connections {
        target: CtrlService
        function onPrepareForSleep(sleeping) {
            if (sleeping && Config.lockScreenEnabled && Config.lockScreenOnSuspend)
                root.lock()
        }
    }

    // IPC handler for Hyprland keybinds:
    //   bind = SUPER, L, exec, quickshell ipc call lock lock
    property IpcHandler lockIpc: IpcHandler {
        target: "lock"
        function lock(): void {
            root.lockOrFallback()
        }
        function status(): string {
            return JSON.stringify({
                locked: root.locked,
                enabled: Config.lockScreenEnabled,
                timeoutSec: Config.lockScreenTimeoutSec,
                idleBackend: root.idleBackend
            })
        }
    }
}
