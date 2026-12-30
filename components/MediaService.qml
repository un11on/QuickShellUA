pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

// MPRIS player selection + reliable album art resolver (Spotify URL normalization,
// late MPRIS updates, curl cache fallback on Image.Error, iTunes fallback for empty artUrl).
QtObject {
    id: root

    property string pinnedPlayerId: ""

    function playerId(p) {
        if (!p) return ""
        return String(p.dbusName || p.identity || p.desktopEntry || "")
    }

    function playerGlyph(p) {
        if (!p) return "󰝚"
        var tag = (String(p.identity || "") + " " + String(p.desktopEntry || "") + " " + String(p.dbusName || "")).toLowerCase()
        if (tag.indexOf("spotify") >= 0) return "󰓇"
        if (tag.indexOf("zen") >= 0 || tag.indexOf("firefox") >= 0 || tag.indexOf("librewolf") >= 0) return "󰈹"
        if (tag.indexOf("chrom") >= 0 || tag.indexOf("brave") >= 0 || tag.indexOf("vivaldi") >= 0 || tag.indexOf("edge") >= 0) return "󰊯"
        if (tag.indexOf("vlc") >= 0) return "󰕼"
        if (tag.indexOf("mpv") >= 0 || tag.indexOf("celluloid") >= 0) return "󰐹"
        if (tag.indexOf("telegram") >= 0) return "󰔁"
        return "󰝚"
    }

    readonly property var players: {
        var list = Mpris.players.values || []
        var out = []
        for (var i = 0; i < list.length; ++i) {
            var p = list[i]
            if (!p) continue
            var id = root.playerId(p)
            if (!id) continue
            out.push({
                id: id,
                identity: String(p.identity || p.desktopEntry || id),
                icon: root.playerGlyph(p),
                isPlaying: p.isPlaying === true || p.playbackState === MprisPlaybackState.Playing,
                title: String(p.trackTitle || "").trim(),
                playerObj: p
            })
        }
        return out
    }

    readonly property var player: {
        var list = Mpris.players.values || []
        // 1. Honor explicitly pinned player while it is still open
        if (root.pinnedPlayerId !== "") {
            for (var k = 0; k < list.length; ++k) {
                if (list[k] && root.playerId(list[k]) === root.pinnedPlayerId)
                    return list[k]
            }
        }
        // 2. Fallback: first playing, else first paused, else first available
        var paused = null
        var firstAny = null
        for (var i = 0; i < list.length; ++i) {
            var p = list[i]
            if (!p) continue
            if (firstAny === null) firstAny = p
            if (p.isPlaying || p.playbackState === MprisPlaybackState.Playing) return p
            if (p.playbackState === MprisPlaybackState.Paused && paused === null) paused = p
        }
        return paused !== null ? paused : firstAny
    }

    readonly property string activePlayerId: root.player ? root.playerId(root.player) : ""

    function selectPlayer(id) {
        var target = String(id || "").trim()
        root.pinnedPlayerId = target
        root.clearSeekLock()
        if (MediaAudioService.active && target.indexOf("org.mpris.MediaPlayer2.") === 0)
            MediaAudioService.selectPlayer(target)
        return target
    }
    readonly property bool hasPlayer: player !== null && player !== undefined
    readonly property bool playing: hasPlayer
        && (player.isPlaying === true || player.playbackState === MprisPlaybackState.Playing)
    readonly property string mediaType: root.detectMediaType(player)

    // ================= UNIFIED SEEK & OPTIMISTIC LOCK =================
    property real pendingSeekTarget: -1
    property double seekLockUntilMs: 0
    property double _seekLockStartMs: 0

    property Timer _seekLockTimer: Timer {
        interval: 1100
        repeat: false
        onTriggered: root.clearSeekLock()
    }

    function clearSeekLock() {
        _seekLockTimer.stop()
        root.pendingSeekTarget = -1
        root.seekLockUntilMs = 0
        root._seekLockStartMs = 0
    }

    function clampSeekPosition(sec, lengthSec) {
        var v = Number(sec)
        if (!isFinite(v) || v <= 0)
            return 0
        var len = Number(lengthSec)
        if (isFinite(len) && len > 0.5)
            return Math.min(len - 0.5, v)
        return v
    }

    // Pure read-only calculation (never mutates properties inside QML bindings!)
    function effectivePosition(rawPos, lengthSec, isPlaying) {
        var raw = Number(rawPos)
        if (!isFinite(raw) || raw < 0)
            raw = 0
        if (root.pendingSeekTarget >= 0) {
            var now = Date.now()
            if (now >= root.seekLockUntilMs || Math.abs(raw - root.pendingSeekTarget) <= 2.0)
                return raw
            var elapsed = isPlaying ? Math.max(0, (now - root._seekLockStartMs) / 1000.0) : 0
            return root.clampSeekPosition(root.pendingSeekTarget + elapsed, lengthSec)
        }
        return raw
    }

    function seekTo(targetSec, targetPlayer) {
        var p = targetPlayer || root.player
        if (!p || !p.canSeek)
            return
        var len = (p.lengthSupported && isFinite(Number(p.length)) && Number(p.length) > 0)
            ? Number(p.length) : 0
        var target = root.clampSeekPosition(targetSec, len)

        // Optimistic seek lock: prevents slider snap-back while Spotify/MPRIS applies seek
        var now = Date.now()
        root.pendingSeekTarget = target
        root._seekLockStartMs = now
        root.seekLockUntilMs = now + 1100
        _seekLockTimer.restart()

        // Prefer native media-d D-Bus SetPosition + automatic Seek(offset) fallback
        if (MediaAudioService.active && typeof MediaAudioService.seek === "function") {
            MediaAudioService.seek(target)
        } else {
            var cur = (p.positionSupported && isFinite(Number(p.position))) ? Number(p.position) : 0
            try {
                if (typeof p.seek === "function") {
                    p.seek(target - cur)
                } else if (p.positionSupported) {
                    p.position = target
                }
            } catch (e) {}
        }
        try { p.positionChanged() } catch (e) {}
    }

    // ================= RELIABLE ALBUM ART PIPELINE =================
    readonly property string rawArtUrl: hasPlayer && player && player.trackArtUrl
        ? String(player.trackArtUrl).trim() : ""
    readonly property string normalizedArtUrl: root.normalizeArtUrl(root.rawArtUrl)
    readonly property string trackArtKey: {
        if (!root.hasPlayer || !root.player) return ""
        var a = String(root.player.trackArtist || root.player.trackAlbumArtist || "").trim()
        var t = String(root.player.trackTitle || "").trim()
        return a + "|" + t
    }

    property string _cachedLocalArtUrl: ""
    property string _fallbackArtUrl: ""
    property var _fallbackArtCache: ({})
    property var _fallbackArtCacheOrder: []
    readonly property int _fallbackArtCacheLimit: 100
    property int _artRetryStage: 0      // 0=direct, 1=curl-cache, 2=itunes-fallback
    property int _artRequestGen: 0

    function _putFallbackArtCache(key, artUrl) {
        if (!key || !artUrl) return
        if (!(key in root._fallbackArtCache)) {
            root._fallbackArtCacheOrder.push(key)
            while (root._fallbackArtCacheOrder.length > root._fallbackArtCacheLimit) {
                var oldest = root._fallbackArtCacheOrder.shift()
                if (oldest !== undefined)
                    delete root._fallbackArtCache[oldest]
            }
        }
        root._fallbackArtCache[key] = artUrl
    }

    readonly property string resolvedArtUrl: {
        if (root._cachedLocalArtUrl !== "")
            return root._cachedLocalArtUrl
        if (root.normalizedArtUrl !== "")
            return root.normalizedArtUrl
        return root._fallbackArtUrl
    }
    readonly property string artUrl: root.resolvedArtUrl
    readonly property string title: (root.hasPlayer && root.player && root.player.trackTitle)
        ? String(root.player.trackTitle) : ""
    readonly property string artist: (root.hasPlayer && root.player && root.player.trackArtist)
        ? String(root.player.trackArtist) : ""

    function normalizeArtUrl(raw) {
        var u = String(raw || "").trim()
        if (u === "")
            return ""
        // Spotify MPRIS often emits open.spotify.com/image/<hash> which breaks Qt Image
        u = u.replace(/^https?:\/\/open\.spotify\.com\/image\//i, "https://i.scdn.co/image/")
        u = u.replace(/^http:\/\/i\.scdn\.co\/image\//i, "https://i.scdn.co/image/")
        return u
    }

    function _cleanTrackTitle(raw) {
        var s = String(raw || "").trim()
        s = s.replace(/<[^>]*>/g, " ")
        s = s.replace(/[\(\[【][^\)\]】]*(remaster|live|edit|version|feat\.?|ft\.?|リマスター|デジタル)[^\)\]】]*[\)\]】]/gi, " ")
        s = s.replace(/\s*[-–—]\s*(remaster(ed)?|radio edit|live|acoustic).*$/i, "")
        return s.replace(/\s+/g, " ").trim()
    }

    function _resetArtState() {
        root._artRequestGen++
        root._artRetryStage = 0
        root._cachedLocalArtUrl = ""
        root._fallbackArtUrl = ""
        artRetryTimer.stop()
        emptyArtTimer.stop()
        // Check in-memory iTunes fallback cache if MPRIS artUrl is empty
        var k = root.trackArtKey
        if (root.normalizedArtUrl === "" && k !== "" && k !== "|") {
            if (root._fallbackArtCache[k])
                root._fallbackArtUrl = root._fallbackArtCache[k]
            else
                emptyArtTimer.restart()
        }
    }

    onTrackArtKeyChanged: {
        root.clearSeekLock()
        root._resetArtState()
    }
    onNormalizedArtUrlChanged: {
        // Spotify often delivers mpris:artUrl 200-800ms after track metadata
        if (root.normalizedArtUrl !== "") {
            emptyArtTimer.stop()
            root._artRetryStage = 0
            root._cachedLocalArtUrl = ""
        } else if (root.trackArtKey !== "" && root.trackArtKey !== "|") {
            emptyArtTimer.restart()
        }
    }

    function reportArtError(failedUrl) {
        var failed = String(failedUrl || "")
        if (failed === "")
            return
        if (root._artRetryStage === 0 && root.normalizedArtUrl !== ""
                && root.normalizedArtUrl.indexOf("http") === 0) {
            root._artRetryStage = 1
            artRetryTimer.interval = 500
            artRetryTimer.restart()
        } else if (root._artRetryStage < 2) {
            root._artRetryStage = 2
            artRetryTimer.interval = 1500
            artRetryTimer.restart()
        }
    }

    function _downloadArtViaCurl(url) {
        if (!url || url.indexOf("http") !== 0)
            return
        var gen = root._artRequestGen
        var hash = 0
        for (var i = 0; i < url.length; ++i)
            hash = ((hash << 5) - hash + url.charCodeAt(i)) | 0
        var hex = (hash >>> 0).toString(16)
        var dest = Quickshell.cacheDir + "/media-art/" + hex + ".img"
        HttpClient.request({
            method: "GET",
            url: url,
            outFile: dest,
            timeout: 6
        }, function(resp) {
            if (gen !== root._artRequestGen)
                return
            if (resp && resp.ok && dest !== "") {
                root._cachedLocalArtUrl = "file://" + dest + "?v=" + gen
            } else {
                root._artRetryStage = 2
                root._fetchItunesArtFallback()
            }
        })
    }

    function _fetchItunesArtFallback() {
        if (!root.hasPlayer || !root.player)
            return
        var k = root.trackArtKey
        if (k === "" || k === "|")
            return
        if (root._fallbackArtCache[k]) {
            root._fallbackArtUrl = root._fallbackArtCache[k]
            return
        }
        var artist = String(root.player.trackArtist || root.player.trackAlbumArtist || "").trim()
        var title = root._cleanTrackTitle(root.player.trackTitle)
        if (title === "")
            return
        var term = (artist !== "" ? (artist + " " + title) : title)
        var gen = root._artRequestGen
        HttpClient.get("https://itunes.apple.com/search", {
            timeout: 6,
            query: { term: term, entity: "song", limit: "3" }
        }, function(resp) {
            if (gen !== root._artRequestGen || !resp || !resp.ok || !resp.body)
                return
            try {
                var data = JSON.parse(resp.body)
                if (data && Array.isArray(data.results) && data.results.length > 0) {
                    var art = String(data.results[0].artworkUrl100 || "")
                    if (art !== "") {
                        art = art.replace("100x100", "600x600")
                        root._putFallbackArtCache(k, art)
                        root._fallbackArtUrl = art
                    }
                }
            } catch (e) {}
        })
    }

    property Timer emptyArtTimer: Timer {
        id: emptyArtTimer
        interval: 900
        repeat: false
        onTriggered: {
            if (root.normalizedArtUrl === "" && root._cachedLocalArtUrl === "" && root._fallbackArtUrl === "")
                root._fetchItunesArtFallback()
        }
    }

    property Timer artRetryTimer: Timer {
        id: artRetryTimer
        interval: 500
        repeat: false
        onTriggered: {
            if (root._artRetryStage === 1 && root.normalizedArtUrl !== "")
                root._downloadArtViaCurl(root.normalizedArtUrl)
            else if (root._artRetryStage === 2)
                root._fetchItunesArtFallback()
        }
    }

    function detectMediaType(p) {
        if (!p) return "music"
        var meta = p.metadata || ({})
        var url = String(meta["xesam:url"] || "")
        var lurl = url.toLowerCase()
        var mime = String(meta["xesam:mimeType"] || meta["mpris:mimeType"]
                          || meta["xesam:contentType"] || "").toLowerCase()
        if (mime.indexOf("video/") === 0) return "video"
        if (mime.indexOf("audio/") === 0) return "music"
        var videoExt = /\.(mkv|mp4|m4v|webm|avi|mov|mpg|mpeg|m2ts|ts|flv|wmv|ogv|3gp|divx|vob)([?#].*)?$/
        var audioExt = /\.(mp3|flac|ogg|oga|opus|m4a|aac|wav|wma|alac|aiff?|mid|midi|ape|wv)([?#].*)?$/
        if (videoExt.test(lurl)) return "video"
        if (audioExt.test(lurl)) return "music"
        if (/(youtube\.com|youtu\.be|vimeo\.com|twitch\.tv|netflix\.com|hulu\.com|dailymotion\.com|rutube\.ru|kick\.com|odysee\.com|bitchute\.com)/.test(lurl))
            return "video"
        var id = (String(p.identity || "") + " " + String(p.desktopEntry || "")).toLowerCase()
        var videoApps = ["mpv", "celluloid", "haruna", "totem", "dragon", "smplayer",
                         "mplayer", "kodi", "plex", "clapper", "showtime", "parole",
                         "xine", "gst-play", "bomi", "kmplayer"]
        for (var i = 0; i < videoApps.length; ++i)
            if (id.indexOf(videoApps[i]) >= 0) return "video"
        if (id.indexOf("vlc") >= 0) return lurl.length > 0 ? "video" : "music"
        return "music"
    }

    function togglePlayback() {
        if (MediaAudioService.active && MediaAudioService.mediaAvailable && MediaAudioService.activeBus.length > 0) {
            MediaAudioService.playPause()
            return
        }
        if (!root.hasPlayer) return
        if (root.playing) {
            if (root.player.canPause) root.player.pause()
            else if (root.player.canTogglePlaying) root.player.togglePlaying()
        } else {
            if (root.player.canPlay) root.player.play()
            else if (root.player.canTogglePlaying) root.player.togglePlaying()
        }
    }
    function playPause() { root.togglePlayback() }
    function next() {
        if (MediaAudioService.active && MediaAudioService.mediaAvailable && MediaAudioService.activeBus.length > 0) {
            MediaAudioService.next()
            return
        }
        if (root.hasPlayer && root.player.canGoNext) root.player.next()
    }
    function previous() {
        if (MediaAudioService.active && MediaAudioService.mediaAvailable && MediaAudioService.activeBus.length > 0) {
            MediaAudioService.prev()
            return
        }
        if (root.hasPlayer && root.player.canGoPrevious) root.player.previous()
    }
}
