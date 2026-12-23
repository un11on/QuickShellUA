pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// MediaAudioService — единый клиент нативного Rust-демона `bin/media-d`.
//
// Управляет:
//   • Audio (PipeWire-Pulse UNIX-сокет: громкость, mute, default sink/source,
//     микшер приложений и роутинг потоков);
//   • Media (Session D-Bus MPRIS: активный плеер, список плееров, play/pause,
//     next/prev, seek);
//   • Lyrics (многоисточниковый каскад Local → LRCLIB → NetEase → Genius →
//     Lyrics.ovh с дисковым кэшем и отменой устаревших запросов).
//
// Если `bin/media-d` отсутствует или упал, `active === false`, и все сервисы
// (`AudioService`, `AudioControlPopup`, `OsdService`, `MediaService`,
// `LyricsService`) автоматически работают на встроенных fallback'ах.
// ============================================================================
QtObject {
    id: root

    readonly property string binaryPath: Quickshell.shellDir + "/bin/qsua"
    property bool active: false
    property bool daemonRunning: false
    property int _restartAttempts: 0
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
    property int _vizRefCount: 0
    property bool _vizLowPower: false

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

    function _handleLine(line) {
        var text = String(line || "").trim()
        if (text.length === 0 || text.charAt(0) !== "{")
            return
        var msg
        try {
            msg = JSON.parse(text)
        } catch (e) {
            return
        }
        if (!msg || typeof msg !== "object")
            return

        if (msg.type === "snapshot") {
            root._applyAudio(msg.audio)
            root._applyMedia(msg.media)
            root.active = true
            root._restartAttempts = 0
            if (root._vizRefCount > 0) {
                root.sendCommand("viz.subscribe", {
                    bars: 32,
                    fps: root._vizLowPower ? 30 : 60,
                    low_power: root._vizLowPower
                })
            }
            root.snapshotReceived()
        } else if (msg.type === "audio") {
            root._applyAudio(msg.data)
        } else if (msg.type === "media") {
            root._applyMedia(msg.data)
        } else if (msg.type === "spectrum") {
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
        if (!root.active || !daemonProc.running) {
            if (typeof callback === "function")
                callback(false, "media-d unavailable")
            return false
        }
        var reqId = root._nextReqId++
        if (typeof callback === "function")
            root._callbacks[String(reqId)] = callback
        var payload = JSON.stringify({
            id: reqId,
            cmd: String(cmd || ""),
            args: args && typeof args === "object" ? args : ({})
        })
        daemonProc.write(payload + "\n")
        return true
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
    function acquireVisualizer(lowPower) {
        if (lowPower === true)
            root._vizLowPower = true
        root._vizRefCount++
        if (root._vizRefCount === 1 && root.active) {
            root.sendCommand("viz.subscribe", {
                bars: 32,
                fps: root._vizLowPower ? 30 : 60,
                low_power: root._vizLowPower
            })
        }
    }

    function releaseVisualizer() {
        if (root._vizRefCount <= 0)
            return
        root._vizRefCount--
        if (root._vizRefCount === 0) {
            root._vizLowPower = false
            if (root.active)
                root.sendCommand("viz.unsubscribe", {})
        }
    }

    property Process daemonProc: Process {
        stdinEnabled: true
        command: ["sh", "-c", "[ -x \"$1\" ] && exec \"$1\" media || exit 127", "sh", root.binaryPath]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) { root._handleLine(line) }
        }
        onStarted: root.daemonRunning = true
        onExited: function(code) {
            root.daemonRunning = false
            root.active = false
            root._failAllPending("media-d exited (" + code + ")")
            if (code === 127)
                return
            if (root._restartAttempts < 5) {
                root._restartAttempts++
                restartTimer.interval = Math.min(30000, 1000 * Math.pow(2, root._restartAttempts - 1))
                restartTimer.restart()
            }
        }
    }

    property Timer restartTimer: Timer {
        interval: 2000
        repeat: false
        onTriggered: {
            if (!daemonProc.running)
                daemonProc.running = true
        }
    }

    Component.onCompleted: {
        daemonProc.running = true
    }
}
