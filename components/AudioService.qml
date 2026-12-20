pragma Singleton
import QtQuick
import Quickshell.Services.Pipewire

// Keeps default audio nodes tracked even when no audio popup is loaded.
QtObject {
    id: root

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property real sinkVolume: sink && sink.audio ? sink.audio.volume : 0.0
    readonly property bool sinkMuted: sink && sink.audio ? sink.audio.muted : false
    readonly property real sourceVolume: source && source.audio ? source.audio.volume : 0.0
    readonly property bool sourceMuted: source && source.audio ? source.audio.muted : false
    property string lastTab: "output"

    property PwObjectTracker tracker: PwObjectTracker { objects: [root.sink, root.source] }

    function setVolume(node, value) {
        if (!node || !node.audio) return
        var v = Math.max(0, Math.min(1, Number(value)))
        node.audio.volume = v
        if (v > 0.001 && node.audio.muted) node.audio.muted = false
    }

    function setMuted(node, muted) {
        if (node && node.audio) node.audio.muted = muted === true
    }

    function toggleMute(node) {
        if (node && node.audio) node.audio.muted = !node.audio.muted
    }

    function setOutputMuted(muted) { return root.setMuted(root.sink, muted) }
    function setInputMuted(muted) { return root.setMuted(root.source, muted) }
    function adjustOutputVolume(delta) {
        if (!root.sink || !root.sink.audio) return
        root.setVolume(root.sink, root.sinkVolume + Number(delta))
    }
}
