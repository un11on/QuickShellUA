pragma Singleton
import QtQuick
import "."

// ============================================================================
// MagnifierService — керування нативним GPU-зумом Hyprland (cursor:zoom_factor)
// та піксельною лупою для верстки. 0.0% idle CPU/GPU.
// ============================================================================
QtObject {
    id: root

    readonly property var zoomSteps: [1.0, 1.25, 1.5, 2.0, 3.0, 4.0]
    property real zoomFactor: 1.0
    property bool hudVisible: false
    property bool loupeOpen: false
    property bool loupeImageReady: false
    property int loupeImageW: 0
    property int loupeImageH: 0
    property string loupeMonitor: ""

    readonly property bool overlayNeeded: root.hudVisible || root.loupeOpen

    property Timer _hudTimer: Timer {
        interval: 1200
        repeat: false
        onTriggered: root.hudVisible = false
    }

    property Timer _openDelayTimer: Timer {
        interval: 120
        repeat: false
        onTriggered: root.loupeOpen = true
    }

    function _applyZoom(target) {
        if (!CompositorService.hasCapability("cursorZoom"))
            return 1.0
        var clamped = Math.max(1.0, Math.min(4.0, Number(target) || 1.0))
        root.zoomFactor = Math.round(clamped * 100) / 100
        CompositorService.cursorZoom(root.zoomFactor)
        root.hudVisible = true
        _hudTimer.restart()
        return root.zoomFactor
    }

    function zoomIn() {
        for (var i = 0; i < zoomSteps.length; ++i) {
            if (zoomSteps[i] > root.zoomFactor + 0.01)
                return _applyZoom(zoomSteps[i])
        }
        return _applyZoom(zoomSteps[zoomSteps.length - 1])
    }

    function zoomOut() {
        for (var i = zoomSteps.length - 1; i >= 0; --i) {
            if (zoomSteps[i] < root.zoomFactor - 0.01)
                return _applyZoom(zoomSteps[i])
        }
        return _applyZoom(1.0)
    }

    function reset() {
        return _applyZoom(1.0)
    }

    function openLoupe() {
        _openDelayTimer.stop()
        root.loupeOpen = true
    }

    function openLoupeDeferred(delayMs) {
        _openDelayTimer.interval = Math.max(40, Number(delayMs || 120))
        _openDelayTimer.restart()
    }

    function closeLoupe() {
        _openDelayTimer.stop()
        root.loupeOpen = false
        root.loupeImageReady = false
        root.loupeImageW = 0
        root.loupeImageH = 0
        root.loupeMonitor = ""
    }

    function toggleLoupe() {
        if (root.loupeOpen || _openDelayTimer.running) {
            closeLoupe()
            return false
        }
        openLoupe()
        return true
    }
}
