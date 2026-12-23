pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Backlight state and actions independent from Dashboard/Palette windows.
QtObject {
    id: root

    property string device: ""
    property real value: 0
    property real maxValue: 1
    property real pending: -1
    readonly property bool available: device.length > 0

    function findDevice() {
        if (root.device.length === 0 && !findProc.running)
            findProc.running = true
    }

    function refresh() {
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
        root.pending = -1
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
            "command -v brightnessctl >/dev/null 2>&1 || exit 0; " +
            "d=\"\"; " +
            "for x in /sys/class/backlight/*; do " +
            "  [ -e \"$x\" ] || continue; " +
            "  readlink -f \"$x\" 2>/dev/null | grep -Eq 'eDP|LVDS|DSI' && { d=$(basename \"$x\"); break; }; " +
            "done; " +
            "if [ -z \"$d\" ]; then " +
            "  for x in /sys/class/backlight/*; do " +
            "    [ -e \"$x\" ] || continue; " +
            "    [ \"$(cat \"$x/type\" 2>/dev/null)\" = \"raw\" ] && { d=$(basename \"$x\"); break; }; " +
            "  done; " +
            "fi; " +
            "[ -n \"$d\" ] || d=$(ls /sys/class/backlight 2>/dev/null | head -n1); " +
            "printf '%s' \"$d\""]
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
        interval: 150
        repeat: true
        running: root.pending >= 0
        onTriggered: root.applyBrightness()
    }
}
