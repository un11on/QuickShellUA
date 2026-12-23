pragma Singleton
import QtQuick
import Quickshell.Services.Pipewire
import "."

// Keeps default audio nodes tracked even when no audio popup is loaded.
// Uses native `MediaAudioService` (`bin/media-d` via pipewire-pulse socket)
// when active, with automatic fallback to `Quickshell.Services.Pipewire`.
QtObject {
    id: root

    readonly property bool useNative: MediaAudioService.active && MediaAudioService.audioAvailable
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property real sinkVolume: useNative
        ? MediaAudioService.sinkVolume
        : (sink && sink.audio ? sink.audio.volume : 0.0)
    readonly property bool sinkMuted: useNative
        ? MediaAudioService.sinkMuted
        : (sink && sink.audio ? sink.audio.muted : false)
    readonly property real sourceVolume: useNative
        ? MediaAudioService.sourceVolume
        : (source && source.audio ? source.audio.volume : 0.0)
    readonly property bool sourceMuted: useNative
        ? MediaAudioService.sourceMuted
        : (source && source.audio ? source.audio.muted : false)
    property string lastTab: "output"

    property PwObjectTracker tracker: PwObjectTracker { objects: [root.sink, root.source] }

    function setVolume(node, value) {
        var v = Math.max(0, Math.min(1.5, Number(value)))
        if (root.useNative) {
            if (!node || node === root.sink) {
                MediaAudioService.setSinkVolume(v)
                if (v > 0.001 && root.sinkMuted)
                    MediaAudioService.setSinkMute(false)
                return
            }
            if (node === root.source) {
                MediaAudioService.setSourceVolume(v)
                if (v > 0.001 && root.sourceMuted)
                    MediaAudioService.setSourceMute(false)
                return
            }
        }
        if (!node || !node.audio) return
        node.audio.volume = Math.max(0, Math.min(1, v))
        if (v > 0.001 && node.audio.muted) node.audio.muted = false
    }

    function setMuted(node, muted) {
        var m = muted === true
        if (root.useNative) {
            if (!node || node === root.sink) {
                MediaAudioService.setSinkMute(m)
                return
            }
            if (node === root.source) {
                MediaAudioService.setSourceMute(m)
                return
            }
        }
        if (node && node.audio) node.audio.muted = m
    }

    function toggleMute(node) {
        if (root.useNative) {
            if (!node || node === root.sink) {
                MediaAudioService.setSinkMute(undefined)
                return
            }
            if (node === root.source) {
                MediaAudioService.setSourceMute(undefined)
                return
            }
        }
        if (node && node.audio) node.audio.muted = !node.audio.muted
    }

    function setOutputMuted(muted) { return root.setMuted(root.sink, muted) }
    function setInputMuted(muted) { return root.setMuted(root.source, muted) }
    function adjustOutputVolume(delta) {
        if (root.useNative) {
            MediaAudioService.setSinkVolume(Math.max(0, Math.min(1.5, root.sinkVolume + Number(delta))))
            return
        }
        if (!root.sink || !root.sink.audio) return
        root.setVolume(root.sink, root.sinkVolume + Number(delta))
    }
}
