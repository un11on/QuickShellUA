pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../.."

// ============================================================================
// CavaService — один спільний CAVA-процес для всіх екземплярів Lyrics Widget.
//
// Запускається лише коли є споживачі (стиль Wave) і музика реально грає.
// На паузі/зупинці та при зникненні останнього споживача процес зупиняється.
// Рівні беруться з raw ASCII-виводу CAVA (без імітації).
// ============================================================================
QtObject {
    id: root

    readonly property int barCount: 32
    readonly property string configPath: Quickshell.shellDir
        + "/components/widgets/services/lyrics-cava.conf"

    property int consumerCount: 0
    property var levels: []
    property bool available: true

    readonly property bool active: root.consumerCount > 0
        && MediaService.hasPlayer && MediaService.playing

    function zeroLevels() {
        var out = []
        for (var i = 0; i < root.barCount; ++i)
            out.push(0)
        return out
    }

    function acquire() {
        root.consumerCount++
        if (root.consumerCount === 1 && root.levels.length === 0)
            root.levels = root.zeroLevels()
    }

    function release() {
        if (root.consumerCount <= 0)
            return
        root.consumerCount--
        if (root.consumerCount === 0) {
            restartTimer.stop()
            root.levels = root.zeroLevels()
        }
    }

    function applyFrame(line) {
        var parts = String(line).split(";")
        var next = []
        for (var i = 0; i < root.barCount; ++i) {
            var raw = Number(parts[i])
            var v = isNaN(raw) ? 0 : Math.max(0, Math.min(100, raw)) / 100
            next.push(Math.min(1, v * 1.8))
        }
        root.levels = next
    }

    onActiveChanged: {
        if (!root.active) {
            restartTimer.stop()
            if (root.levels.length !== root.barCount || root.consumerCount === 0)
                root.levels = root.zeroLevels()
        }
    }

    property Process cavaProc: Process {
        id: cavaProc
        running: root.active && root.available
        command: ["cava", "-p", root.configPath]

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => root.applyFrame(data)
        }

        onExited: function(exitCode, exitStatus) {
            if (exitCode === 127 || exitCode === -1) {
                root.available = false
                root.levels = root.zeroLevels()
            } else if (root.active && root.available) {
                restartTimer.restart()
            }
        }
    }

    property Timer restartTimer: Timer {
        interval: 1500
        repeat: false
        onTriggered: {
            if (root.active && root.available)
                cavaProc.running = true
        }
    }
}
