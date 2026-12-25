pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

// MPRIS player selection + reliable album art resolver (Spotify URL normalization,
// late MPRIS updates, curl cache fallback on Image.Error, iTunes fallback for empty artUrl).
QtObject {
    id: root

    readonly property var player: {
        var list = Mpris.players.values
        var paused = null
        for (var i = 0; i < list.length; ++i) {
            var p = list[i]
            if (!p) continue
            if (p.isPlaying || p.playbackState === MprisPlaybackState.Playing) return p
            if (p.playbackState === MprisPlaybackState.Paused && paused === null) paused = p
        }
        return paused
    }
    readonly property bool hasPlayer: player !== null && player !== undefined
    readonly property bool playing: hasPlayer
        && (player.isPlaying === true || player.playbackState === MprisPlaybackState.Playing)
    readonly property string mediaType: root.detectMediaType(player)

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
        if (artCurlProc.running)
            artCurlProc.running = false
        if (itunesCurlProc.running)
            itunesCurlProc.running = false
        // Check in-memory iTunes fallback cache if MPRIS artUrl is empty
        var k = root.trackArtKey
        if (root.normalizedArtUrl === "" && k !== "" && k !== "|") {
            if (root._fallbackArtCache[k])
                root._fallbackArtUrl = root._fallbackArtCache[k]
            else
                emptyArtTimer.restart()
        }
    }

    onTrackArtKeyChanged: root._resetArtState()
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
        if (!url || url.indexOf("http") !== 0 || artCurlProc.running)
            return
        var gen = root._artRequestGen
        var hash = 0
        for (var i = 0; i < url.length; ++i)
            hash = ((hash << 5) - hash + url.charCodeAt(i)) | 0
        var hex = (hash >>> 0).toString(16)
        var dest = Quickshell.cacheDir + "/media-art/" + hex + ".img"
        artCurlProc.reqGen = gen
        artCurlProc.destPath = dest
        artCurlProc.command = [
            "curl", "--create-dirs", "-fsSL", "--max-time", "6",
            "-A", "QuickShellUA/1.6",
            "-o", dest,
            "--", url
        ]
        artCurlProc.running = true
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
        if (itunesCurlProc.running)
            itunesCurlProc.running = false
        itunesCurlProc.reqGen = root._artRequestGen
        itunesCurlProc.cacheKey = k
        itunesCurlProc.outBuf = ""
        itunesCurlProc.command = [
            "curl", "-fsSLG", "--max-time", "6",
            "-A", "QuickShellUA/1.6",
            "--data-urlencode", "term=" + term,
            "--data-urlencode", "entity=song",
            "--data-urlencode", "limit=3",
            "https://itunes.apple.com/search"
        ]
        itunesCurlProc.running = true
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

    property Process artCurlProc: Process {
        id: artCurlProc
        property int reqGen: 0
        property string destPath: ""
        onExited: function(code, status) {
            if (artCurlProc.reqGen !== root._artRequestGen)
                return
            if (code === 0 && artCurlProc.destPath !== "") {
                root._cachedLocalArtUrl = "file://" + artCurlProc.destPath + "?v=" + root._artRequestGen
            } else {
                root._artRetryStage = 2
                root._fetchItunesArtFallback()
            }
        }
    }

    property Process itunesCurlProc: Process {
        id: itunesCurlProc
        property int reqGen: 0
        property string cacheKey: ""
        property string outBuf: ""
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) {
                itunesCurlProc.outBuf += String(line || "")
            }
        }
        onExited: function(code, status) {
            var body = itunesCurlProc.outBuf
            itunesCurlProc.outBuf = ""
            if (itunesCurlProc.reqGen !== root._artRequestGen || code !== 0 || body === "")
                return
            try {
                var data = JSON.parse(body)
                if (data && Array.isArray(data.results) && data.results.length > 0) {
                    var art = String(data.results[0].artworkUrl100 || "")
                    if (art !== "") {
                        art = art.replace("100x100", "600x600")
                        root._putFallbackArtCache(itunesCurlProc.cacheKey, art)
                        root._fallbackArtUrl = art
                    }
                }
            } catch (e) {}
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
