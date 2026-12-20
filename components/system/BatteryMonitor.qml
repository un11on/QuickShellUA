pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "BatteryParsers.js" as BatteryParsers
import ".."

// Reads real Linux power_supply sysfs data. One-shot detection runs when the
// page asks for it; the 5-second poll timer only runs while a consumer (the
// Battery tab) is active.
QtObject {
    id: root

    property int subscriberCount: 0
    property var _consumers: ({})
    property bool detected: false
    property bool busy: false
    property string errorKey: ""
    property var errorParams: ({})
    readonly property string errorText: root.errorKey.length > 0
        ? I18n.t(root.errorKey, root.errorParams)
        : ""
    property var summary: ({ detected: false, hasBattery: false, batteries: [] })
    readonly property bool hasBattery: summary.hasBattery === true
    readonly property var batteries: summary.batteries || []
    readonly property int batteryCount: summary.batteryCount || 0

    function setConsumer(id, on) {
        var key = String(id || "anonymous")
        var active = root._consumers[key] === true
        if (on === true && !active) {
            var c1 = root._consumers
            c1[key] = true
            root._consumers = c1
            root.subscriberCount++
            if (root.subscriberCount === 1) {
                if (!root.detected) root.ensureDetected()
                root.refresh()
            }
        } else if (on !== true && active) {
            var c2 = root._consumers
            delete c2[key]
            root._consumers = c2
            root.subscriberCount = Math.max(0, root.subscriberCount - 1)
        }
    }

    function setConsumerOn(id, on) { root.setConsumer(id, on) }

    function ensureDetected() {
        if (!root.detected && !root.busy && !snapshotProc.running)
            snapshotProc.running = true
    }

    function refresh() {
        if (!root.busy && !snapshotProc.running)
            snapshotProc.running = true
    }

    function _apply(text) {
        var info = BatteryParsers.analyzeSnapshot(text)
        root.summary = info
        root.detected = true
        root.errorKey = ""
    }

    property Process snapshotProc: Process {
        command: ["sh", "-c",
            "d=/sys/class/power_supply; [ -d \"$d\" ] || exit 0; " +
            "for p in \"$d\"/*; do [ -d \"$p\" ] || continue; " +
            "  printf 'BEGIN\\t%s\\n' \"${p##*/}\"; " +
            "  for f in type scope present online capacity status " +
            "      energy_now energy_full energy_full_design " +
            "      charge_now charge_full charge_full_design " +
            "      power_now current_now voltage_now cycle_count temp " +
            "      manufacturer model_name technology; do " +
            "    if [ -r \"$p/$f\" ]; then " +
            "      v=$(tr '\\n\\r\\t' '   ' < \"$p/$f\" 2>/dev/null); " +
            "      printf '%s\\t%s\\n' \"$f\" \"$v\"; " +
            "    fi; " +
            "  done; " +
            "  printf 'path\\t%s\\n' \"$(readlink -f \"$p/device\" 2>/dev/null || true)\"; " +
            "  printf 'END\\n'; " +
            "done"]
        stdout: StdioCollector { id: snapshotOut; waitForEnd: true }
        onStarted: root.busy = true
        onExited: function(code, status) {
            root.busy = false
            if (code === 0) {
                root._apply(snapshotOut.text)
            } else {
                root.detected = true
                root.errorKey = "system.batterymonitor.failed_to_read_sys_class_power_supply"
                if (!root.hasBattery)
                    root.summary = ({ detected: true, hasBattery: false, batteries: [] })
            }
        }
    }

    property Timer pollTimer: Timer {
        interval: 5000
        repeat: true
        running: root.subscriberCount > 0
        onTriggered: root.refresh()
    }
}
