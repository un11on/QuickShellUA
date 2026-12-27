import QtQuick
import QtQuick.Window
import Quickshell

// ============================================================================
// AudioVisualizer — GPU-ускоренный аудио-визуализатор на базе `ShaderEffect`
// (`shaders/audio_visualizer.frag.qsb`) и нативного движка `qsua media`
// (`spectrum.rs`).
//
// Автоматически управляет подпиской `MediaAudioService.acquireViz(id)` /
// `releaseViz(id)` строго по условию:
//   visible && windowVisible && running && !EffectGovernor.fullscreenActive
// ============================================================================
Item {
    id: root

    property bool running: true
    property int barCount: 32
    property string styleMode: Config.mediaPlayerVisualizerStyle
    property string styleOverride: ""
    property color primaryColor: Theme.accent
    property color secondaryColor: Theme.accentSecondary
    property bool lowPower: EffectGovernor.lowPower
    // Optional external bars array (falls back to MediaAudioService.spectrumBars)
    property var externalBars: null

    property string _vizId: ""
    readonly property bool _windowVisible: Window.window ? Window.window.visible : true

    readonly property bool shouldStream: root.visible
        && root._windowVisible
        && root.running
        && !EffectGovernor.fullscreenActive
        && !HyprService.trueFullscreen
        && MediaAudioService.active
        && root.externalBars === null

    property bool _acquired: false

    function _syncSubscription() {
        if (root._vizId === "")
            return
        var want = root.shouldStream
        if (want && !root._acquired) {
            root._acquired = true
            MediaAudioService.acquireViz(root._vizId, root.lowPower)
        } else if (!want && root._acquired) {
            root._acquired = false
            MediaAudioService.releaseViz(root._vizId)
        }
    }

    onShouldStreamChanged: _syncSubscription()
    onLowPowerChanged: {
        if (root._acquired)
            MediaAudioService.acquireViz(root._vizId, root.lowPower)
    }
    Component.onCompleted: {
        if (root._vizId === "")
            root._vizId = "viz-" + MediaAudioService.nextVizSubscriberId()
        _syncSubscription()
    }
    Component.onDestruction: {
        root._acquired = false
        if (root._vizId !== "")
            MediaAudioService.releaseViz(root._vizId)
    }

    readonly property var _bars: {
        var src = root.externalBars !== null ? root.externalBars : MediaAudioService.spectrumBars
        return Array.isArray(src) ? src : []
    }

    function _b(idx) {
        var arr = root._bars
        if (idx >= 0 && idx < arr.length) {
            var v = Number(arr[idx])
            if (isFinite(v))
                return Math.max(0.0, Math.min(1.0, v))
        }
        return 0.0
    }

    readonly property real _styleIndex: {
        var raw = String(root.styleOverride || "").trim()
        var s = (raw.length > 0 ? raw : String(root.styleMode || "bars")).toLowerCase()
        if (s === "mirror") return 1.0
        if (s === "wave") return 2.0
        return 0.0
    }

    ShaderEffect {
        id: gpuViz
        anchors.fill: parent
        visible: status !== ShaderEffect.Error

        property vector2d uSize: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real uStyle: root._styleIndex
        property real uBarCount: Math.max(4, Math.min(32, root.barCount))
        property color uColor1: root.primaryColor
        property color uColor2: root.secondaryColor

        property vector4d uB0: Qt.vector4d(root._b(0),  root._b(1),  root._b(2),  root._b(3))
        property vector4d uB1: Qt.vector4d(root._b(4),  root._b(5),  root._b(6),  root._b(7))
        property vector4d uB2: Qt.vector4d(root._b(8),  root._b(9),  root._b(10), root._b(11))
        property vector4d uB3: Qt.vector4d(root._b(12), root._b(13), root._b(14), root._b(15))
        property vector4d uB4: Qt.vector4d(root._b(16), root._b(17), root._b(18), root._b(19))
        property vector4d uB5: Qt.vector4d(root._b(20), root._b(21), root._b(22), root._b(23))
        property vector4d uB6: Qt.vector4d(root._b(24), root._b(25), root._b(26), root._b(27))
        property vector4d uB7: Qt.vector4d(root._b(28), root._b(29), root._b(30), root._b(31))

        fragmentShader: Qt.resolvedUrl("../shaders/audio_visualizer.frag.qsb")
    }

    // Lightweight fallback if .qsb shader fails to load on a given GPU driver
    Row {
        id: fallbackRow
        anchors.fill: parent
        visible: gpuViz.status === ShaderEffect.Error
        spacing: Math.max(1, Math.floor(width / Math.max(4, root.barCount) * 0.28))

        readonly property int nBars: Math.max(4, Math.min(32, root.barCount))
        readonly property real barW: Math.max(2, (width - spacing * (nBars - 1)) / nBars)

        Repeater {
            model: fallbackRow.visible ? fallbackRow.nBars : 0
            Item {
                width: fallbackRow.barW
                height: fallbackRow.height
                readonly property int bin: Math.floor((index + 0.5) * 32 / fallbackRow.nBars)
                readonly property real amp: root._b(bin)
                Rectangle {
                    width: parent.width
                    height: Math.max(3, Math.round(parent.height * parent.amp))
                    anchors.bottom: root._styleIndex === 1.0 ? undefined : parent.bottom
                    anchors.verticalCenter: root._styleIndex === 1.0 ? parent.verticalCenter : undefined
                    radius: width * 0.5
                    color: root.primaryColor
                }
            }
        }
    }
}
