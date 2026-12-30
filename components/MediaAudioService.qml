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
    property string audioBackend: "none" // "pipewire" | "pulseaudio" | "none"
    readonly property bool isPipeWire: root.audioBackend === "pipewire"
    property string defaultSink: ""
    property string defaultSource: ""
    property real sinkVolume: 0.0
    property bool sinkMuted: false
    property real sourceVolume: 0.0
    property bool sourceMuted: false
    property var sinks: []
    property var sources: []
    property var streams: []

    // ---------------- Audio DSP (EQ, Denoise, MicMeter, VoiceCheck) ----------------
    property string eqPreset: "flat"
    property string eqTargetSink: ""
    property bool denoiseEnabled: false
    property string denoiseBackend: "builtin"
    property real micPeak: 0.0
    property real micRms: 0.0
    property bool micMeterActive: false
    property string voiceCheckState: "idle" // "idle" | "recording" | "playing"
    property real voiceCheckProgress: 0.0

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
    signal autoPaused(string reason, int count)

    function _syncAutoPauseFromConfig() {
        if (!root.active)
            return
        root.setAutoPause(
            Config.audioAutoPauseOnHeadphoneDisconnect,
            Config.audioAutoPauseOnLock
        )
    }

    function _syncDspFromConfig() {
        if (!root.active || !root.isPipeWire)
            return
        if (Config.audioEqPreset && Config.audioEqPreset !== "flat")
            root.setEqPreset(Config.audioEqPreset)
        if (Config.audioMicDenoise)
            root.setDenoise(true)
    }

    property Connections _autoPauseConfigConn: Connections {
        target: Config
        function onAudioAutoPauseOnHeadphoneDisconnectChanged() {
            root._syncAutoPauseFromConfig()
        }
        function onAudioAutoPauseOnLockChanged() {
            root._syncAutoPauseFromConfig()
        }
    }

    function _applyAudio(a) {
        if (!a || typeof a !== "object")
            return
        root.audioAvailable = a.available === true
        var b = String(a.backend || "").trim().toLowerCase()
        root.audioBackend = b !== "" ? b : (root.audioAvailable ? "pipewire" : "none")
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
            root._syncAutoPauseFromConfig()
            root._syncDspFromConfig()
            root.snapshotReceived()
        } else if (msg.type === "audio") {
            root._applyAudio(msg.data)
        } else if (msg.type === "media") {
            root._applyMedia(msg.data)
        } else if (msg.type === "dspState") {
            root.eqPreset = String(msg.eqPreset || "flat")
            root.eqTargetSink = String(msg.eqTargetSink || "")
            root.denoiseEnabled = msg.denoiseEnabled === true
            root.denoiseBackend = String(msg.denoiseBackend || "builtin")
        } else if (msg.type === "micLevel") {
            root.micPeak = Math.max(0.0, Math.min(1.0, Number(msg.peak || 0)))
            root.micRms = Math.max(0.0, Math.min(1.0, Number(msg.rms || 0)))
        } else if (msg.type === "voiceCheck") {
            root.voiceCheckState = String(msg.state || "idle")
            root.voiceCheckProgress = Math.max(0.0, Math.min(1.0, Number(msg.progress || 0)))
        } else if (msg.type === "autoPaused") {
            var reason = String(msg.reason || "headphone_disconnect")
            var cnt = Number(msg.count || 0)
            root.autoPaused(reason, cnt)
            if (reason === "headphone_disconnect" && cnt > 0) {
                Quickshell.execDetached([
                    "notify-send", "-a", "QuickShellUA", "-u", "low", "-t", "2600",
                    "-i", "audio-headphones",
                    I18n.t("audio_autopause.toast_title"),
                    I18n.t("audio_autopause.toast_headphone_body")
                ])
            }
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
    function markManualSwitch(windowMs, cb) {
        return root.sendCommand("audio.mark_manual_switch", { windowMs: Number(windowMs || 1500) }, cb)
    }
    function setAutoPause(onDisconnect, onLock, cb) {
        return root.sendCommand("audio.set_auto_pause", {
            onHeadphoneDisconnect: onDisconnect !== false,
            onLock: onLock !== false
        }, cb)
    }
    function pauseAll(reason, cb) {
        return root.sendCommand("media.pause_all", { reason: String(reason || "screen_lock") }, cb)
    }
    function setEqPreset(preset, cb) {
        var p = String(preset || "flat")
        root.eqPreset = p
        if (p === "flat")
            root.eqTargetSink = ""
        return root.sendCommand("audio.eq.set", { preset: p }, cb)
    }
    function setDenoise(enabled, cb) {
        var en = enabled === true
        return root.sendCommand("audio.denoise.set", { enabled: en }, cb)
    }
    function startMicMeter(cb) {
        if (root.micMeterActive)
            return true
        root.micMeterActive = true
        return root.sendCommand("audio.mic_meter", { action: "start" }, cb)
    }
    function stopMicMeter(cb) {
        root.micMeterActive = false
        root.micPeak = 0.0
        root.micRms = 0.0
        if (!root.active)
            return false
        return root.sendCommand("audio.mic_meter", { action: "stop" }, cb)
    }
    function startVoiceCheck(cb) {
        return root.sendCommand("audio.voice_check", { action: "start" }, cb)
    }
    function cancelVoiceCheck(cb) {
        return root.sendCommand("audio.voice_check", { action: "cancel" }, cb)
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
                    fps: wantLowPower ? 20 : 30,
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
