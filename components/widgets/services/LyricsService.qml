pragma Singleton
import QtQuick
import Quickshell
import ".."
import "../.."

// ============================================================================
// LyricsService — unified compositor-safe lyrics facade over `qsua daemon`.
//
// Guarantees:
//   • Instant reset (`lines = []`, `activeIndex = -1`, `state = "loading"`) on
//     any `trackKey` (`player + artist + title + roundedLength`) change so
//     stale lyrics from a previous track never linger for even 1 frame.
//   • Monotonic `requestId` + `trackKey` response verification (immune to
//     rapid track-skipping races).
//   • O(log N) binary search over `effectivePosMs = interpolatedPosMs + offsetMs`
//     with smooth 90 ms wall-clock anchored interpolation and 0 ms seek snap.
//   • Strictly `0.0%` idle CPU/GPU: interpolation timer runs ONLY when
//     `subscriberCount > 0 && playing && state === "ready"`.
// ============================================================================
QtObject {
    id: root

    readonly property var player: MediaService.player
    readonly property bool hasPlayer: MediaService.hasPlayer
    readonly property bool playing: MediaService.playing

    property int _trackEpoch: 0

    readonly property string playerName: {
        var p = root.player
        root._trackEpoch
        if (!p) return ""
        return String(MediaService.activePlayerId || p.identity || p.desktopEntry || "").trim()
    }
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

    // Normalized `player + artist + title + length` key
    readonly property string trackKey: {
        var p = root.player
        root._trackEpoch
        if (!p) return ""
        var pid = root.playerName.toLowerCase()
        var art = root.trackArtist.toLowerCase()
        var ttl = root.trackTitle.toLowerCase()
        if (art.length === 0 && ttl.length === 0)
            return ""
        var lenSec = root.trackLength > 1 ? String(Math.round(root.trackLength)) : "0"
        return [pid, art, ttl, lenSec].join("|")
    }

    readonly property bool hasTrack: root.hasPlayer
        && (root.trackTitle.length > 0 || root.trackArtist.length > 0)
    readonly property bool eligible: root.hasTrack
        && MediaService.mediaType !== "video"

    readonly property string displayTitle: root.trackTitle.length > 0
        ? root.trackTitle
        : (root.hasPlayer ? I18n.t("mediaplayerpanel.unknown_track") : "")
    readonly property string displayArtist: root.trackArtist

    // ---------------- Position interpolation & timing offset ----------------
    property real interpolatedPosMs: 0
    property int offsetMs: 0
    readonly property real effectivePosMs: root.interpolatedPosMs + root.offsetMs
    readonly property real position: Math.max(0, root.effectivePosMs / 1000.0)
    readonly property real progress: root.trackLength > 0
        ? Math.max(0, Math.min(1, (root.interpolatedPosMs / 1000.0) / root.trackLength)) : 0

    property real _anchorPosMs: 0
    property double _anchorWallMs: 0
    property real _lastRawMprisMs: -1
    property int _tickCounter: 0

    // ---------------- Public lyrics state ----------------
    property string state: "idle" // idle | loading | ready | unavailable | error
    property bool timed: false
    property var lines: []
    property int activeIndex: -1
    property string source: ""
    property string matchedTitle: ""
    property string matchedArtist: ""
    property int score: 0
    property bool manualBinding: false
    property var candidates: []
    property bool manualSearching: false
    property string textType: "" // line | plain | ""
    property string failureReason: ""
    property string lastError: ""

    property int subscriberCount: 0
    property int _requestId: 0
    property int _searchRequestId: 0
    property string _fetchedKey: ""
    property bool _queuedAutoRefresh: false

    // ---------------- O(log N) binary search ----------------
    function findActiveLineIndex(arr, effMs) {
        if (!arr || arr.length === 0)
            return -1
        var target = Number(effMs) + 60
        if (!isFinite(target))
            target = 0
        if (target < Number(arr[0].timeMs))
            return 0
        var lo = 0
        var hi = arr.length - 1
        var ans = 0
        while (lo <= hi) {
            var mid = (lo + hi) >> 1
            var t = Number(arr[mid].timeMs)
            if (isFinite(t) && t <= target) {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    function _recomputeActiveIndex() {
        if (!root.timed || !root.lines || root.lines.length === 0 || root.state !== "ready") {
            root.activeIndex = -1
            return
        }
        root.activeIndex = root.findActiveLineIndex(root.lines, root.interpolatedPosMs + root.offsetMs)
    }

    function _readRawMprisMs() {
        var p = root.player
        if (!p || !p.positionSupported)
            return 0
        var n = Number(p.position)
        var rawSec = (isFinite(n) && n >= 0) ? n : 0
        var effSec = MediaService.effectivePosition(rawSec, root.trackLength, root.playing)
        return Math.max(0, Math.round(effSec * 1000.0))
    }

    function _syncPosition(forceSnap) {
        var p = root.player
        if (!p || !p.positionSupported) {
            root._anchorPosMs = 0
            root._anchorWallMs = Date.now()
            root._lastRawMprisMs = 0
            root.interpolatedPosMs = 0
            root._recomputeActiveIndex()
            return
        }
        var now = Date.now()
        var rawMs = root._readRawMprisMs()
        var mprisMoved = Math.abs(rawMs - root._lastRawMprisMs) > 25

        if (forceSnap || !root.playing || root._lastRawMprisMs < 0 || mprisMoved) {
            root._lastRawMprisMs = rawMs
            root._anchorPosMs = rawMs
            root._anchorWallMs = now
            root.interpolatedPosMs = rawMs
        } else {
            var est = root._anchorPosMs + Math.max(0, now - root._anchorWallMs)
            if (root.trackLength > 0)
                est = Math.min(root.trackLength * 1000.0, est)
            // Guard against large drift if MPRIS hasn't updated for >3s
            if (Math.abs(est - rawMs) > 4500 && rawMs > 0) {
                root._anchorPosMs = rawMs
                root._anchorWallMs = now
                est = rawMs
            }
            root.interpolatedPosMs = est
        }
        root._recomputeActiveIndex()
    }

    // Strict response gate: stale requestId OR changed trackKey is discarded.
    function isCurrentResponse(reqId, key) {
        return reqId === root._requestId && key === root.trackKey
    }

    // ---------------- Subscription reference counting ----------------
    function acquire() {
        root.subscriberCount = root.subscriberCount + 1
        if (root.subscriberCount === 1) {
            root._syncPosition(true)
            if (root.playing)
                root._scheduleAutoRefresh()
        }
    }

    function release() {
        root.subscriberCount = Math.max(0, root.subscriberCount - 1)
        if (root.subscriberCount === 0) {
            root._requestId = root._requestId + 1
            root.manualSearching = false
        }
    }

    function retry() {
        root._refresh(true)
    }

    // ---------------- User actions: offset, candidate select, manual search ----------------
    function formatOffsetLabel() {
        var sec = root.offsetMs / 1000.0
        if (Math.abs(sec) < 0.01)
            return "0.0s"
        var sign = sec > 0 ? "+" : "−"
        return sign + Math.abs(sec).toFixed(1) + "s"
    }

    function setOffset(newOffsetMs) {
        var clamped = Math.max(-60000, Math.min(60000, Math.round(Number(newOffsetMs) || 0)))
        root.offsetMs = clamped
        root._recomputeActiveIndex()
        var key = root.trackKey
        if (key.length > 0 && DaemonService.running) {
            DaemonService.request("media", "lyrics.setOffset", {
                trackKey: key,
                offsetMs: clamped
            }, function() {})
        }
    }

    function adjustOffset(deltaMs) {
        root.setOffset(root.offsetMs + Number(deltaMs || 0))
    }

    function suggestedSearchQuery() {
        var a = root.trackArtist.trim()
        var t = root.trackTitle.trim()
        if (t.indexOf(" - ") >= 0 || t.indexOf(" — ") >= 0 || t.indexOf(" – ") >= 0)
            return t
        if (a.length > 0 && t.length > 0)
            return a + " — " + t
        return t.length > 0 ? t : a
    }

    function _applyPayload(data) {
        root.offsetMs = Number(data.offsetMs || 0)
        root.manualBinding = data.manualBinding === true
        if (Array.isArray(data.candidates))
            root.candidates = data.candidates
        if (!data.found) {
            root.lines = []
            root.activeIndex = -1
            root.timed = false
            root.textType = ""
            root.source = ""
            root.matchedTitle = ""
            root.matchedArtist = ""
            root.score = 0
            root.state = "unavailable"
            root.failureReason = "not_found"
            return
        }
        root.source = String(data.source || "")
        root.matchedTitle = String(data.matchedTitle || "")
        root.matchedArtist = String(data.matchedArtist || "")
        root.score = Number(data.score || 0)

        if (data.hasSynced && Array.isArray(data.synced) && data.synced.length > 0) {
            var out = []
            for (var i = 0; i < data.synced.length; ++i) {
                var it = data.synced[i]
                var ms = Number(it.timeMs || 0)
                out.push({
                    timeMs: ms,
                    time: ms / 1000.0,
                    text: String(it.text || "")
                })
            }
            root.timed = true
            root.textType = "line"
            root.lines = out
            root.state = "ready"
            root._syncPosition(true)
        } else if (data.plain && String(data.plain).trim().length > 0) {
            var rawLines = String(data.plain).split(/\r?\n/)
            var plainOut = []
            for (var j = 0; j < rawLines.length; ++j) {
                var txt = rawLines[j].trim()
                if (txt.length > 0)
                    plainOut.push({ timeMs: -1, time: -1, text: txt })
            }
            root.timed = false
            root.textType = "plain"
            root.lines = plainOut
            root.activeIndex = -1
            root.state = plainOut.length > 0 ? "ready" : "unavailable"
        } else {
            root.lines = []
            root.activeIndex = -1
            root.timed = false
            root.state = "unavailable"
        }
    }

    function selectCandidate(cand) {
        if (!cand || typeof cand !== "object")
            return
        var key = root.trackKey
        if (key.length === 0)
            return

        // Optimistic immediate UI update (0 ms latency)
        var syncedArr = Array.isArray(cand.lines) ? cand.lines : []
        root._applyPayload({
            found: true,
            hasSynced: cand.synced === true && syncedArr.length > 0,
            synced: syncedArr,
            plain: String(cand.plain || ""),
            source: String(cand.source || ""),
            matchedTitle: String(cand.title || ""),
            matchedArtist: String(cand.artist || ""),
            score: Number(cand.score || 99),
            offsetMs: root.offsetMs,
            manualBinding: true,
            candidates: root.candidates
        })

        var reqId = ++root._requestId
        DaemonService.request("media", "lyrics.select", {
            trackKey: key,
            candidate: cand
        }, function(ok, data) {
            if (!root.isCurrentResponse(reqId, key))
                return
            if (ok && data)
                root._applyPayload(data)
        })
    }

    function resetManualBinding() {
        var key = root.trackKey
        if (key.length === 0)
            return
        DaemonService.request("media", "lyrics.clearBinding", {
            trackKey: key
        }, function() {
            if (key === root.trackKey)
                root._refresh(true)
        })
    }

    function manualSearch(queryText, cb) {
        var q = String(queryText || "").trim()
        if (q.length === 0) {
            if (typeof cb === "function") cb(false, [])
            return
        }
        var sId = ++root._searchRequestId
        var keyAtStart = root.trackKey
        root.manualSearching = true
        DaemonService.request("media", "lyrics.search", {
            query: q,
            duration: root.trackLength
        }, function(ok, data) {
            if (sId !== root._searchRequestId)
                return
            root.manualSearching = false
            if (keyAtStart !== root.trackKey)
                return
            var list = (ok && data && Array.isArray(data.candidates)) ? data.candidates : []
            root.candidates = list
            if (typeof cb === "function")
                cb(ok, list)
        })
    }

    // ---------------- Core track-change & fetch pipeline ----------------
    function _clearTrackStateImmediately(nextState) {
        root._requestId = root._requestId + 1
        root._searchRequestId = root._searchRequestId + 1
        root.manualSearching = false
        root.lines = []
        root.activeIndex = -1
        root.candidates = []
        root.offsetMs = 0
        root.manualBinding = false
        root.timed = false
        root.source = ""
        root.matchedTitle = ""
        root.matchedArtist = ""
        root.score = 0
        root.textType = ""
        root.failureReason = ""
        root.lastError = ""
        root.state = nextState
    }

    // Coalesces metadata bursts and waits until all MPRIS properties (including
    // PlaybackStatus) settle, so a paused track transition never starts a fetch.
    function _scheduleAutoRefresh() {
        if (root._queuedAutoRefresh)
            return
        root._queuedAutoRefresh = true
        Qt.callLater(function() {
            root._queuedAutoRefresh = false
            if (!root.playing || root.subscriberCount <= 0 || !root.eligible
                    || root.trackKey.length === 0)
                return
            root._refresh(false)
        })
    }

    function _refresh(force) {
        if (!root.eligible) {
            root._fetchedKey = ""
            root._clearTrackStateImmediately("idle")
            return
        }
        var key = root.trackKey
        if (key.length === 0) {
            root._fetchedKey = ""
            root._clearTrackStateImmediately("idle")
            return
        }
        if (root.subscriberCount <= 0)
            return
        // No automatic network fetch while paused — only explicit user actions
        // (retry / manual search) bypass this gate.
        if (!force && !root.playing)
            return
        if (!force && key === root._fetchedKey
                && (root.state === "ready" || root.state === "loading"
                    || root.state === "unavailable" || root.state === "error"))
            return

        root._fetchedKey = key
        root._clearTrackStateImmediately("loading")
        var reqId = root._requestId

        var p = root.player
        var meta = p ? (p.metadata || ({})) : ({})
        var url = String(meta["xesam:url"] || "")

        DaemonService.request("media", "lyrics.get", {
            trackKey: key,
            player: root.playerName,
            artist: root.trackArtist,
            title: root.trackTitle,
            album: root.trackAlbum,
            duration: root.trackLength,
            url: url,
            force: !!force
        }, function(ok, data) {
            // Strict race gate: discard if either requestId or trackKey moved on
            if (!root.isCurrentResponse(reqId, key))
                return
            if (data && data.cancelled === true)
                return
            if (data && data.trackKey && String(data.trackKey) !== key)
                return
            if (!ok || !data) {
                root.state = "error"
                root.lastError = "rpc_error"
                return
            }
            root._applyPayload(data)
        })
    }

    onTrackKeyChanged: {
        root._fetchedKey = ""
        root._lastRawMprisMs = -1
        root._syncPosition(true)
        if (root.subscriberCount > 0 && root.eligible && root.trackKey.length > 0) {
            // Instant stale-lyrics clear on every track change (lines=[], activeIndex=-1, loading)
            root._clearTrackStateImmediately("loading")
            if (root.playing)
                root._scheduleAutoRefresh()
        } else {
            root._clearTrackStateImmediately("idle")
        }
    }

    onPlayingChanged: {
        root._syncPosition(true)
        if (root.playing && root.subscriberCount > 0 && root.eligible && root.trackKey.length > 0)
            root._scheduleAutoRefresh()
    }

    property Connections _playerConn: Connections {
        target: root.player
        ignoreUnknownSignals: true
        function onTrackChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onMetadataChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onTrackTitleChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onTrackArtistChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onTrackAlbumChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onLengthChanged() { root._trackEpoch = root._trackEpoch + 1 }
        function onPositionChanged() {
            if (root.subscriberCount > 0)
                root._syncPosition(false)
        }
    }

    property Connections _seekConn: Connections {
        target: MediaService
        function onPendingSeekTargetChanged() {
            if (root.subscriberCount > 0)
                root._syncPosition(true)
        }
    }

    property Connections _daemonConn: Connections {
        target: DaemonService
        function onRunningChanged() {
            if (DaemonService.running && root.playing && root.subscriberCount > 0
                    && root.eligible && root.trackKey.length > 0) {
                root._fetchedKey = ""
                root._scheduleAutoRefresh()
            }
        }
    }

    // Runs ONLY while at least one lyrics view is visible AND track is actively playing (0.0% idle CPU)
    property Timer _posTimer: Timer {
        interval: 90
        repeat: true
        running: root.subscriberCount > 0
            && root.playing
            && root.state === "ready"
            && root.timed
            && !CompositorService.trueFullscreen
        onTriggered: {
            root._tickCounter = (root._tickCounter + 1) % 5
            if (root._tickCounter === 0 && root.player) {
                try { root.player.positionChanged() } catch (e) {}
            }
            root._syncPosition(false)
        }
    }
}
