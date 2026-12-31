pragma Singleton
import QtQuick
import Quickshell
import ".."
import "../.."

// ============================================================================
// LyricsService — thin QML facade over `qsua daemon` (`media.lyrics.get`).
// All network fetching, LRC parsing, disk caching, and LRU-24 caching live in
// `native/media-d/src/lyrics.rs`. Zero JS caches or background timers in idle.
// ============================================================================
QtObject {
    id: root

    readonly property var player: MediaService.player
    readonly property bool hasPlayer: MediaService.hasPlayer
    readonly property bool playing: MediaService.playing

    property int _trackEpoch: 0

    readonly property string trackTitle: {
        var p = root.player
        root._trackEpoch
        return p ? String(p.trackTitle || "").trim() : ""
    }
    readonly property string trackArtist: {
        var p = root.player
        root._trackEpoch
        if (!p) return ""
        var a = String(p.trackArtist || "").trim()
        return a.length > 0 ? a : String(p.trackAlbumArtist || "").trim()
    }
    readonly property string trackAlbum: {
        var p = root.player
        root._trackEpoch
        return p ? String(p.trackAlbum || "").trim() : ""
    }
    readonly property string trackArtUrl: {
        var p = root.player
        root._trackEpoch
        if (!p) return ""
        var art = String(p.trackArtUrl || "").trim()
        if (art.length === 0) {
            var meta = p.metadata || ({})
            art = String(meta["mpris:artUrl"] || meta["xesam:artUrl"] || "").trim()
        }
        return art
    }
    readonly property real trackLength: {
        var p = root.player
        root._trackEpoch
        if (!p || !p.lengthSupported) return 0
        var n = Number(p.length)
        return isFinite(n) && n > 0 ? n : 0
    }
    readonly property string trackKey: {
        var p = root.player
        root._trackEpoch
        if (!p) return ""
        var meta = p.metadata || ({})
        return [
            String(p.trackArtist || ""),
            String(p.trackTitle || ""),
            String(p.trackAlbum || ""),
            String(meta["mpris:trackid"] || ""),
            String(root.trackLength)
        ].join("|")
    }
    readonly property bool hasTrack: root.hasPlayer
        && (root.trackTitle.length > 0 || root.trackArtist.length > 0)
    readonly property bool eligible: root.hasTrack
        && MediaService.mediaType !== "video"

    readonly property string displayTitle: root.trackTitle.length > 0
        ? root.trackTitle
        : (root.hasPlayer ? I18n.t("mediaplayerpanel.unknown_track") : "")
    readonly property string displayArtist: root.trackArtist

    property real _position: 0
    readonly property real position: root._position
    readonly property real progress: root.trackLength > 0
        ? Math.max(0, Math.min(1, root._position / root.trackLength)) : 0

    // Public state for LyricsWidget
    property string state: "idle" // idle | loading | ready | unavailable | error
    property bool timed: false
    property var lines: []
    property string source: ""
    property string textType: "" // line | plain | ""
    property string failureReason: ""
    property string lastError: ""

    property int subscriberCount: 0
    property int _generation: 0
    property string _activeKey: ""

    function acquire() {
        root.subscriberCount = root.subscriberCount + 1
        if (root.subscriberCount === 1)
            root._refresh(false)
    }

    function release() {
        root.subscriberCount = Math.max(0, root.subscriberCount - 1)
        if (root.subscriberCount === 0) {
            root._generation = root._generation + 1
            root.lines = []
            root.state = "idle"
            root.timed = false
            root._activeKey = ""
        }
    }

    function retry() {
        root._refresh(true)
    }

    function _syncPosition() {
        var p = root.player
        if (!p || !p.positionSupported) {
            root._position = 0
            return
        }
        var n = Number(p.position)
        var raw = (isFinite(n) && n >= 0) ? n : 0
        root._position = MediaService.effectivePosition(raw, root.trackLength, root.playing)
    }

    function _refresh(force) {
        if (root.subscriberCount <= 0)
            return
        if (!root.eligible) {
            root.state = "idle"
            root.timed = false
            root.lines = []
            root.source = ""
            root._activeKey = ""
            return
        }
        var key = root.trackKey
        if (!force && key === root._activeKey && (root.state === "ready" || root.state === "loading"))
            return

        root._activeKey = key
        var gen = ++root._generation
        root.state = "loading"
        root.timed = false
        root.lines = []
        root.source = ""
        root.failureReason = ""
        root.lastError = ""

        var p = root.player
        var meta = p ? (p.metadata || ({})) : ({})
        var url = String(meta["xesam:url"] || "")

        DaemonService.request("media", "lyrics.get", {
            artist: root.trackArtist,
            title: root.trackTitle,
            album: root.trackAlbum,
            duration: root.trackLength,
            url: url,
            force: !!force
        }, function(ok, data) {
            if (gen !== root._generation)
                return
            if (!ok || !data) {
                root.state = "error"
                root.lastError = "rpc_error"
                return
            }
            if (!data.found) {
                root.state = "unavailable"
                root.failureReason = "not_found"
                return
            }
            root.source = String(data.source || "")
            if (data.hasSynced && data.synced && data.synced.length > 0) {
                var out = []
                for (var i = 0; i < data.synced.length; ++i) {
                    var it = data.synced[i]
                    out.push({ time: Number(it.timeMs || 0) / 1000.0, text: String(it.text || "") })
                }
                root.timed = true
                root.textType = "line"
                root.lines = out
                root.state = "ready"
            } else if (data.plain && String(data.plain).trim().length > 0) {
                var rawLines = String(data.plain).split(/\r?\n/)
                var plainOut = []
                for (var j = 0; j < rawLines.length; ++j) {
                    var t = rawLines[j].trim()
                    if (t.length > 0)
                        plainOut.push({ time: -1, text: t })
                }
                root.timed = false
                root.textType = "plain"
                root.lines = plainOut
                root.state = plainOut.length > 0 ? "ready" : "unavailable"
            } else {
                root.state = "unavailable"
            }
        })
    }

    onTrackKeyChanged: {
        root._syncPosition()
        if (root.subscriberCount > 0)
            root._refresh(false)
    }

    property Connections _playerConn: Connections {
        target: root.player
        ignoreUnknownSignals: true
        function onMetadataChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onTrackTitleChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onTrackArtistChanged() { root._trackEpoch = root._trackEpoch + 1 }
    }

    property Connections _daemonConn: Connections {
        target: DaemonService
        function onRunningChanged() {
            if (DaemonService.running && root.subscriberCount > 0 && root.state !== "ready")
                root._refresh(false)
        }
    }

    // Runs ONLY while at least one LyricsWidget is mounted, track is playing, and not fullscreen
    property Timer _posTimer: Timer {
        interval: 250
        repeat: true
        running: root.subscriberCount > 0 && root.playing && root.timed
            && !CompositorService.trueFullscreen && !EffectGovernor.paused
        onTriggered: root._syncPosition()
    }
}
