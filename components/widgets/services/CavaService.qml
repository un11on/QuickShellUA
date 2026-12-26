pragma Singleton
import QtQuick
import "../.."

// ============================================================================
// CavaService — thin wrapper over native Rust spectrum streaming (`media-d`).
// Subscribes via MediaAudioService.acquireViz("cava-service") only when
// consumers exist and media is actively playing.
// ============================================================================
QtObject {
    id: root

    readonly property int barCount: 32
    property int consumerCount: 0
    property bool available: MediaAudioService.active
    property bool _nativeAcquired: false

    readonly property bool active: root.consumerCount > 0
        && MediaService.hasPlayer && MediaService.playing
    readonly property bool nativeStreaming: root.active
        && MediaAudioService.active && !EffectGovernor.fullscreenActive

    readonly property var levels: root.active
        ? MediaAudioService.spectrumBars
        : root.zeroLevels()

    function zeroLevels() {
        var out = []
        for (var i = 0; i < root.barCount; ++i)
            out.push(0)
        return out
    }

    function _syncNative() {
        if (root.nativeStreaming && !root._nativeAcquired) {
            root._nativeAcquired = true
            // Desktop background lyrics wave: cap at lowPower (20 fps) to keep iGPU idle load low
            MediaAudioService.acquireViz("cava-service", true)
        } else if (!root.nativeStreaming && root._nativeAcquired) {
            root._nativeAcquired = false
            MediaAudioService.releaseViz("cava-service")
        }
    }

    onNativeStreamingChanged: _syncNative()

    function acquire() {
        root.consumerCount++
        _syncNative()
    }

    function release() {
        if (root.consumerCount <= 0)
            return
        root.consumerCount--
        _syncNative()
    }

    onActiveChanged: _syncNative()

    Component.onDestruction: {
        root._nativeAcquired = false
        MediaAudioService.releaseViz("cava-service")
    }
}
