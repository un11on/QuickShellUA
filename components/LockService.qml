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
    readonly property string idleBackend: "Wayland IdleMonitor (ext-idle-notify-v1)"

    function _resolveFocusedScreenName() {
        if (Hyprland.focusedMonitor && Hyprland.focusedMonitor.name)
            return String(Hyprland.focusedMonitor.name)
        if (Quickshell.screens && Quickshell.screens.length > 0 && Quickshell.screens[0])
            return String(Quickshell.screens[0].name || "")
        return ""
    }

    function lock() {
        if (root.locked)
            return
        root.primaryScreenName = root._resolveFocusedScreenName()
        root.locked = true
    }

    function unlock() {
        root.locked = false
    }

    function lockOrFallback() {
        if (Config.lockScreenEnabled) {
            root.lock()
        } else {
            Quickshell.execDetached(["sh", "-c", "command -v hyprlock >/dev/null 2>&1 && hyprlock || loginctl lock-session"])
        }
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
