pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// Backlight state and actions independent from Dashboard/Palette windows.
// Uses native `CtrlService` (`bin/ctrl-d` via sysfs + inotify + login1 D-Bus)
// when active, with automatic fallback to `brightnessctl` if unavailable.
QtObject {
    id: root

    property string device: ""
    property real value: 0
    property real maxValue: 1
    property real pending: -1
    readonly property bool available: device.length > 0

    function _syncFromCtrl() {
        if (!CtrlService.active)
            return
        if (CtrlService.brightnessAvailable && CtrlService.brightnessDevice.length > 0) {
            root.device = CtrlService.brightnessDevice
            root.maxValue = Math.max(1, CtrlService.brightnessMax)
            if (root.pending < 0)
                root.value = Math.max(0, Math.min(1, CtrlService.brightnessValue))
        } else {
            root.device = ""
        }
    }

    property Connections ctrlConn: Connections {
        target: CtrlService
        function onSnapshotReceived() { root._syncFromCtrl() }
        function onBrightnessUpdated() { root._syncFromCtrl() }
        function onActiveChanged() {
            if (CtrlService.active)
                root._syncFromCtrl()
            else if (!CtrlService.daemonRunning)
                root.findDevice()
        }
    }

    function findDevice() {
        if (CtrlService.active) {
            root._syncFromCtrl()
            return
        }
        if (root.device.length === 0 && !findProc.running)
            findProc.running = true
    }

    function refresh() {
        if (CtrlService.active) {
            root._syncFromCtrl()
            return
        }
        if (root.device.length === 0) { root.findDevice(); return }
        if (!getProc.running && root.pending < 0) getProc.running = true
    }

    function setPending(value) {
        var v = Number(value)
        if (isNaN(v)) return
        root.pending = Math.max(0.01, Math.min(1, v))
    }

    function applyBrightness() {
        if (root.pending < 0 || root.device.length === 0) return
        var pct = Math.max(1, Math.min(100, Math.round(root.pending * 100)))
        var targetVal = Math.max(0.01, Math.min(1, pct / 100))
        root.pending = -1
        if (CtrlService.active) {
            root.value = targetVal
            CtrlService.brightnessSet({ device: root.device, percent: pct })
            return
        }
        setProc.command = ["brightnessctl", "-d", root.device, "set", pct + "%"]
        setProc.running = true
    }

    function setBrightnessPercent(percent) {
        var v = Number(percent)
        if (isNaN(v) || !root.available) return false
        root.pending = Math.max(0.01, Math.min(1, v / 100))
        root.applyBrightness()
        return true
    }

    function adjustBrightness(delta) {
        if (!root.available) return false
        var base = root.pending >= 0 ? root.pending : root.value
        return root.setBrightnessPercent((base + Number(delta)) * 100)
    }

    property Process findProc: Process {
        command: ["sh", "-c",
            "d=\"\"; for x in /sys/class/backlight/*; do readlink -f \"$x\" 2>/dev/null | grep -q eDP && { d=$(basename \"$x\"); break; }; done; [ -n \"$d\" ] || d=$(ls /sys/class/backlight 2>/dev/null | head -n1); printf '%s' \"$d\""]
        stdout: StdioCollector {
            onStreamFinished: {
                var name = text.trim()
                if (name.length > 0) {
                    root.device = name
                    getProc.running = true
                }
            }
        }
    }

    property Process getProc: Process {
        command: ["sh", "-c",
            "d=" + (root.device.length > 0 ? "\"" + root.device.replace(/"/g, "") + "\"" : "\"\"") + "; " +
            "printf '%s %s' \"$(cat /sys/class/backlight/$d/brightness 2>/dev/null)\" \"$(cat /sys/class/backlight/$d/max_brightness 2>/dev/null)\""]
        stdout: StdioCollector {
            onStreamFinished: {
                var p = text.trim().split(/\s+/)
                var cur = parseFloat(p[0]), max = parseFloat(p[1])
                if (!isNaN(max) && max > 0) {
                    root.maxValue = max
                    if (!isNaN(cur)) {
                        root.value = Math.max(0, Math.min(1, cur / max))
                        root.pending = -1
                    }
                }
            }
        }
    }

    property Process setProc: Process {
        onExited: root.getProc.running = true
    }

    property Timer commitTimer: Timer {
        interval: 80
        repeat: true
        running: root.pending >= 0
        onTriggered: root.applyBrightness()
    }

    Component.onCompleted: {
        if (CtrlService.active)
            root._syncFromCtrl()
    }
}
