pragma Singleton
import QtQuick
import Quickshell

// ============================================================================
// MediaAudioService — клиент встроенного сервиса `media` внутри `bin/qsua daemon`.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
    property bool active: false
    readonly property bool daemonRunning: DaemonService.running
    property int _nextReqId: 1
    property var _callbacks: ({})

    // ---------------- Audio state ----------------
    property bool audioAvailable: false
    property string defaultSink: ""
    property string defaultSource: ""
    property real sinkVolume: 0.0
    property bool sinkMuted: false
    property real sourceVolume: 0.0
    property bool sourceMuted: false
    property var sinks: []
    property var sources: []
    property var streams: []

    // ---------------- Media (MPRIS) state ----------------
    property bool mediaAvailable: false
    property string activeBus: ""
    property var activePlayer: null
    property var players: []

    // ---------------- Latest Lyrics payload ----------------
    property var lastLyrics: null

    // ---------------- Audio Spectrum Visualizer state ----------------
    property var spectrumBars: [
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0
    ]
    property var _vizSubscribers: ({})
    property int _vizNextId: 1
    property bool _vizSubscribed: false
    property bool _vizLowPower: false
    property bool _needsVizResubscribe: true
    property string vizBackend: "none"

    function _zeroSpectrum() {
        return [
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        ]
    }

    function nextVizSubscriberId() {
        return root._vizNextId++
    }

    function vizState() {
        var ids = Object.keys(root._vizSubscribers || ({}))
        return {
            active: root.active,
            daemonRunning: root.daemonRunning,
            subscribed: root._vizSubscribed,
            lowPower: root._vizLowPower,
            backend: root.vizBackend,
            subscriberCount: ids.length,
            subscribers: ids
        }
    }

    signal snapshotReceived()
    signal audioUpdated()
    signal mediaUpdated()
    signal lyricsReceived(var result)
    signal spectrumUpdated()

    function _applyAudio(a) {
        if (!a || typeof a !== "object")
            return
        root.audioAvailable = a.available === true
        root.defaultSink = String(a.defaultSink || "")
        root.defaultSource = String(a.defaultSource || "")
        root.sinkVolume = Number(a.sinkVolume || 0)
        root.sinkMuted = a.sinkMuted === true
        root.sourceVolume = Number(a.sourceVolume || 0)
        root.sourceMuted = a.sourceMuted === true
        root.sinks = Array.isArray(a.sinks) ? a.sinks : []
        root.sources = Array.isArray(a.sources) ? a.sources : []
        root.streams = Array.isArray(a.streams) ? a.streams : []
        root.audioUpdated()
    }

    function _applyMedia(m) {
        if (!m || typeof m !== "object")
            return
        root.mediaAvailable = m.available === true
        root.activeBus = String(m.activeBus || "")
        root.activePlayer = m.active || null
        root.players = Array.isArray(m.players) ? m.players : []
        root.mediaUpdated()
    }

    function _handleMessage(msg) {
        if (!msg || typeof msg !== "object")
            return

        if (msg.type === "snapshot") {
            var wasActive = root.active
            root._applyAudio(msg.audio)
            root._applyMedia(msg.media)
            if (msg.vizBackend)
                root.vizBackend = String(msg.vizBackend)
            root.active = true
            // Resubscribe at most once after daemon start/reconnect, and only if subscribers exist.
            if (!wasActive || root._needsVizResubscribe) {
                root._needsVizResubscribe = false
                root._syncVizSubscription()
            }
            root.snapshotReceived()
        } else if (msg.type === "audio") {
            root._applyAudio(msg.data)
        } else if (msg.type === "media") {
            root._applyMedia(msg.data)
        } else if (msg.type === "spectrum") {
            if (msg.backend)
                root.vizBackend = String(msg.backend)
            if (Array.isArray(msg.bars) && msg.bars.length > 0) {
                root.spectrumBars = msg.bars
                root.spectrumUpdated()
            }
        } else if (msg.type === "lyrics") {
            root.lastLyrics = msg.data || null
            root.lyricsReceived(root.lastLyrics)
        } else if (msg.type === "reply") {
            var key = String(msg.id)
            var cb = root._callbacks[key]
            if (cb) {
                delete root._callbacks[key]
                try {
                    cb(msg.ok === true, String(msg.error || ""))
                } catch (err) {
                    console.warn("MediaAudioService: reply callback error:", err)
                }
            }
        }
    }

    function _failAllPending(reason) {
        var map = root._callbacks
        root._callbacks = ({})
        for (var k in map) {
            if (typeof map[k] === "function") {
                try { map[k](false, reason) } catch (e) {}
            }
        }
    }

    function sendCommand(cmd, args, callback) {
        if (!root.active || !DaemonService.running) {
            if (typeof callback === "function")
                callback(false, "media-d unavailable")
            return false
        }
        var reqId = root._nextReqId++
        if (typeof callback === "function")
            root._callbacks[String(reqId)] = callback
        return DaemonService.send("media", {
            id: reqId,
            cmd: String(cmd || ""),
            args: args && typeof args === "object" ? args : ({})
        })
    }

    // ---------------- Audio commands ----------------
    function setSinkVolume(volume, name, cb) {
        var a = { volume: Number(volume) }
        if (name) a.name = String(name)
        return root.sendCommand("audio.set_sink_volume", a, cb)
    }
    function setSinkMute(muted, name, cb) {
        var a = {}
        if (muted !== undefined && muted !== null) a.muted = muted === true
        if (name) a.name = String(name)
        return root.sendCommand("audio.toggle_sink_mute", a, cb)
    }
    function setSourceVolume(volume, name, cb) {
        var a = { volume: Number(volume) }
        if (name) a.name = String(name)
        return root.sendCommand("audio.set_source_volume", a, cb)
    }
    function setSourceMute(muted, name, cb) {
        var a = {}
        if (muted !== undefined && muted !== null) a.muted = muted === true
        if (name) a.name = String(name)
        return root.sendCommand("audio.toggle_source_mute", a, cb)
    }
    function setDefaultSink(name, cb) {
        return root.sendCommand("audio.set_default_sink", { name: String(name || "") }, cb)
    }
    function setDefaultSource(name, cb) {
        return root.sendCommand("audio.set_default_source", { name: String(name || "") }, cb)
    }
    function setStreamVolume(index, volume, cb) {
        return root.sendCommand("audio.set_stream_volume", { index: Number(index), volume: Number(volume) }, cb)
    }
    function setStreamMute(index, muted, cb) {
        var a = { index: Number(index) }
        if (muted !== undefined && muted !== null) a.muted = muted === true
        return root.sendCommand("audio.toggle_stream_mute", a, cb)
    }
    function moveStream(index, sinkName, cb) {
        return root.sendCommand("audio.move_stream", { index: Number(index), sink: String(sinkName || "") }, cb)
    }

    // ---------------- Media (MPRIS) commands ----------------
    function playPause(busName, cb) {
        var a = busName ? { busName: String(busName) } : ({})
        return root.sendCommand("media.play_pause", a, cb)
    }
    function next(busName, cb) {
        var a = busName ? { busName: String(busName) } : ({})
        return root.sendCommand("media.next", a, cb)
    }
    function prev(busName, cb) {
        var a = busName ? { busName: String(busName) } : ({})
        return root.sendCommand("media.prev", a, cb)
    }
    function seek(positionSec, busName, cb) {
        var a = { position: Number(positionSec) }
        if (busName) a.busName = String(busName)
        return root.sendCommand("media.seek", a, cb)
    }
    function selectPlayer(busName, cb) {
        return root.sendCommand("media.select_player", { busName: String(busName || "") }, cb)
    }

    // ---------------- Lyrics command ----------------
    function fetchLyrics(meta, force, cb) {
        var a = {
            key: String(meta && meta.key ? meta.key : ""),
            title: String(meta && meta.title ? meta.title : ""),
            artist: String(meta && meta.artist ? meta.artist : ""),
            album: String(meta && meta.album ? meta.album : ""),
            duration: Number(meta && meta.duration ? meta.duration : 0),
            url: String(meta && meta.url ? meta.url : ""),
            force: force === true
        }
        return root.sendCommand("media.lyrics", a, cb)
    }

    // ---------------- Audio Spectrum Visualizer commands ----------------
    function _syncVizSubscription() {
        var subs = root._vizSubscribers || ({})
        var ids = Object.keys(subs)
        if (ids.length > 0) {
            var wantLowPower = false
            for (var i = 0; i < ids.length; ++i) {
                if (subs[ids[i]] && subs[ids[i]].lowPower === true) {
                    wantLowPower = true
                    break
                }
            }
            if (root.active && (!root._vizSubscribed || root._vizLowPower !== wantLowPower)) {
                root._vizLowPower = wantLowPower
                root._vizSubscribed = true
                root.sendCommand("viz.subscribe", {
                    bars: 32,
                    fps: wantLowPower ? 30 : 60,
                    low_power: wantLowPower
                })
            }
        } else {
            root._vizLowPower = false
            if (root._vizSubscribed) {
                root._vizSubscribed = false
                if (root.active)
                    root.sendCommand("viz.unsubscribe", {})
            }
            root.spectrumBars = root._zeroSpectrum()
        }
    }

    function acquireViz(subscriberId, lowPower) {
        var id = String(subscriberId || "").trim()
        if (id === "")
            return
        if (!root._vizSubscribers || typeof root._vizSubscribers !== "object")
            root._vizSubscribers = ({})
        root._vizSubscribers[id] = { lowPower: lowPower === true }
        root._syncVizSubscription()
    }

    function releaseViz(subscriberId) {
        var id = String(subscriberId || "").trim()
        if (id === "" || !root._vizSubscribers || !(id in root._vizSubscribers))
            return
        delete root._vizSubscribers[id]
        root._syncVizSubscription()
    }

    function clearVizSubscribers() {
        var hadSub = root._vizSubscribed
        root._vizSubscribers = ({})
        root._vizLowPower = false
        root._vizSubscribed = false
        if (hadSub && root.active)
            root.sendCommand("viz.unsubscribe", {})
        root.spectrumBars = root._zeroSpectrum()
    }

    // Legacy wrappers routed through a single idempotent subscriber key
    function acquireVisualizer(lowPower) {
        root.acquireViz("legacy", lowPower)
    }

    function releaseVisualizer() {
        root.releaseViz("legacy")
    }

    Component.onCompleted: {
        DaemonService.registerService(
            "media",
            function(msg) { root._handleMessage(msg) },
            function(code) {
                root.active = false
                root._vizSubscribed = false
                root._vizLowPower = false
                root._vizSubscribers = ({})
                root._needsVizResubscribe = true
                root.spectrumBars = root._zeroSpectrum()
                root._failAllPending("qsua daemon exited (" + code + ")")
            }
        )
    }
}
