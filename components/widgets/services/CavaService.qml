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
    property var _fallbackLevels: []
    property bool available: true
    property bool _nativeAcquired: false

    readonly property bool useNative: MediaAudioService.active
    readonly property bool active: root.consumerCount > 0
        && MediaService.hasPlayer && MediaService.playing
    readonly property bool nativeStreaming: root.active && root.useNative && !EffectGovernor.fullscreenActive

    readonly property var levels: root.useNative
        ? (root.active ? MediaAudioService.spectrumBars : root.zeroLevels())
        : root._fallbackLevels

    function zeroLevels() {
        var out = []
        for (var i = 0; i < root.barCount; ++i)
            out.push(0)
        return out
    }

    function _syncNative() {
        if (root.nativeStreaming && !root._nativeAcquired) {
            root._nativeAcquired = true
            MediaAudioService.acquireVisualizer(EffectGovernor.lowPower)
        } else if (!root.nativeStreaming && root._nativeAcquired) {
            root._nativeAcquired = false
            MediaAudioService.releaseVisualizer()
        }
    }

    onNativeStreamingChanged: _syncNative()

    function acquire() {
        root.consumerCount++
        if (root.consumerCount === 1 && root._fallbackLevels.length === 0)
            root._fallbackLevels = root.zeroLevels()
        _syncNative()
    }

    function release() {
        if (root.consumerCount <= 0)
            return
        root.consumerCount--
        if (root.consumerCount === 0) {
            restartTimer.stop()
            root._fallbackLevels = root.zeroLevels()
        }
        _syncNative()
    }

    function applyFrame(line) {
        var parts = String(line).split(";")
        var next = []
        for (var i = 0; i < root.barCount; ++i) {
            var raw = Number(parts[i])
            var v = isNaN(raw) ? 0 : Math.max(0, Math.min(100, raw)) / 100
            next.push(Math.min(1, v * 1.8))
        }
        root._fallbackLevels = next
    }

    onActiveChanged: {
        if (!root.active) {
            restartTimer.stop()
            if (root._fallbackLevels.length !== root.barCount || root.consumerCount === 0)
                root._fallbackLevels = root.zeroLevels()
        }
        _syncNative()
    }

    Component.onDestruction: {
        if (root._nativeAcquired) {
            root._nativeAcquired = false
            MediaAudioService.releaseVisualizer()
        }
    }

    property Process cavaProc: Process {
        id: cavaProc
        running: root.active && root.available && !root.useNative
        command: ["cava", "-p", root.configPath]

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => root.applyFrame(data)
        }

        onExited: function(exitCode, exitStatus) {
            if (exitCode === 127 || exitCode === -1) {
                root.available = false
                root._fallbackLevels = root.zeroLevels()
            } else if (root.active && root.available && !root.useNative) {
                restartTimer.restart()
            }
        }
    }

    property Timer restartTimer: Timer {
        interval: 1500
        repeat: false
        onTriggered: {
            if (root.active && root.available && !root.useNative)
                cavaProc.running = true
        }
    }
}
