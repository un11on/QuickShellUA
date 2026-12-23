pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."
import "../.."
import "lyrics/LyricsProviders.js" as LyricsProviders

// ============================================================================
// LyricsService — спільний сервіс тексту пісні для Desktop Lyrics Widget 2.0
// та єдина точка входу Multi-Source Lyrics Engine.
//
// MPRIS-плеєр не створюється тут: використовується наявний MediaService.
// Пошук тексту: локальні джерела (sidecar .lrc/.txt, вбудовані теги через
// ffprobe лише для локального файлу) → кеш → LyricsEngine (LRCLIB →
// Megalobiz → lyrics.ovh). Один запит і один LRU-кеш (до 24 треків) на весь
// застосунок; негативні результати кешуються на обмежений час.
// ============================================================================
QtObject {
    id: root

    readonly property int maxCacheEntries: 24
    property int negativeCacheTtlMs: 15 * 60 * 1000
    property int successCacheTtlMs: 6 * 60 * 60 * 1000
    property bool embeddedTagLookup: true
    property int requestSpacingMs: 200
    property int megalobizSpacingMs: 2000

    // Незалежне вимкнення окремих мережевих провайдерів.
    property bool lrclibEnabled: true
    property bool megalobizEnabled: true
    property bool lyricsOvhEnabled: true

    // --- Активний трек із наявного MediaService (без другого MPRIS-клієнта) ---
    readonly property var player: MediaService.player
    readonly property bool hasPlayer: MediaService.hasPlayer
    readonly property bool playing: MediaService.playing

    property int _trackEpoch: 0

    readonly property string trackTitle: {
        var p = root.player
        root._trackEpoch
        if (!p)
            return ""
        return String(p.trackTitle || "").trim()
    }
    readonly property string trackArtist: {
        var p = root.player
        root._trackEpoch
        if (!p)
            return ""
        var a = String(p.trackArtist || "").trim()
        if (a.length === 0)
            a = String(p.trackAlbumArtist || "").trim()
        return a
    }
    readonly property string trackAlbum: {
        var p = root.player
        root._trackEpoch
        return p ? String(p.trackAlbum || "").trim() : ""
    }
    readonly property string trackArtUrl: {
        var p = root.player
        root._trackEpoch
        if (!p)
            return ""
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
        if (!p || !p.lengthSupported)
            return 0
        var n = Number(p.length)
        return isFinite(n) && n > 0 ? n : 0
    }
    readonly property string trackKey: {
        var p = root.player
        root._trackEpoch
        if (!p)
            return ""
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

    // Позиція/тривалість для синхронізації. position оновлюється через
    // єдиний Timer нижче (лише коли є підписники й трек грає).
    readonly property real position: {
        var p = root.player
        if (!p || !p.positionSupported)
            return 0
        var n = Number(p.position)
        return isFinite(n) && n >= 0 ? n : 0
    }
    readonly property real progress: {
        if (root.trackLength <= 0)
            return 0
        return Math.max(0, Math.min(1, root.position / root.trackLength))
    }

    // --- Публічний стан для споживачів ---
    property string state: "idle" // idle | loading | ready | unavailable | error
    property bool timed: false
    property var lines: []
    property string source: ""
    property string sourceUrl: ""
    property string textType: "" // word | line | plain | ""
    property real matchScore: 0
    property string matchedTitle: ""
    property string matchedArtist: ""
    property string failureReason: ""
    property string lastError: ""
    property string _stateKey: ""

    // --- Спільний кеш і живий запит ---
    property var cache: ({})
    property var cacheOrder: []
    property int subscriberCount: 0
    property var request: null
    property int _generation: 0
    property string _activeKey: ""
    property string _lookupKey: ""
    property string _engineKey: ""
    property int _engineGeneration: -1
    property var _lookupMeta: null
    property string _embeddedKey: ""
    property int _embeddedGeneration: -1
    property string _embeddedPath: ""

    readonly property var providerCooldownUntil: engine
        ? engine.providerCooldownUntil : ({})

    property LyricsEngine engine: LyricsEngine {
        id: engine
        lrclibEnabled: root.lrclibEnabled
        megalobizEnabled: root.megalobizEnabled
        lyricsOvhEnabled: root.lyricsOvhEnabled
        requestSpacingMs: root.requestSpacingMs
        megalobizSpacingMs: root.megalobizSpacingMs
        requestTimeoutMs: 8000
        onResolved: function(result) { root.handleEngineResolved(result) }
        onFailed: function(reason) { root.handleEngineFailed(reason) }
    }

    // --- Один таймер позиції на весь застосунок ---
    readonly property bool _positionPollable: root.subscriberCount > 0
        && MediaService.hasPlayer && MediaService.playing
        && root.player !== null && root.player !== undefined
        && root.player.positionSupported === true

    property Timer trackChangeTimer: Timer {
        id: trackChangeTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.subscriberCount > 0)
                root.handleTrackChange()
            else
                root.resetActiveState()
        }
    }

    property Timer positionTimer: Timer {
        id: positionTimer
        interval: 200
        repeat: true
        running: root._positionPollable
        onTriggered: {
            if (root.player)
                root.player.positionChanged()
        }
    }

    property Connections playerConnections: Connections {
        target: MediaService.player
        ignoreUnknownSignals: true

        function onTrackChanged() {
            root._trackEpoch++
        }
        function onMetadataChanged() {
            root._trackEpoch++
        }
        function onTrackTitleChanged() {
            root._trackEpoch++
        }
        function onTrackArtistChanged() {
            root._trackEpoch++
        }
        function onTrackAlbumChanged() {
            root._trackEpoch++
        }
        function onTrackArtUrlChanged() {
            root._trackEpoch++
        }
        function onPlayingChanged() {
            if (MediaService.player)
                MediaService.player.positionChanged()
        }
        function onPositionSupportedChanged() {
            if (MediaService.player)
                MediaService.player.positionChanged()
        }
    }

    onTrackKeyChanged: trackChangeTimer.restart()
    onEligibleChanged: trackChangeTimer.restart()

    property FileView localLyricsFile: FileView {
        id: localLyricsFile
        path: ""
        blockLoading: true
        printErrors: false
    }

    property Process ffprobeProc: Process {
        id: ffprobeProc
        command: []
        stdout: StdioCollector {
            id: ffprobeOut
            waitForEnd: true
        }
        stderr: StdioCollector {
            id: ffprobeErr
            waitForEnd: true
        }
        onExited: function(exitCode, exitStatus) {
            root.onEmbeddedFinished(exitCode, ffprobeOut.text)
        }
    }

    // ------------------------------------------------------------------
    // Підписка (кількість активних екземплярів віджета)
    // ------------------------------------------------------------------
    function acquire() {
        root.subscriberCount++
        if (root.subscriberCount === 1)
            root.ensureLoaded(false)
    }

    function release() {
        if (root.subscriberCount <= 0)
            return
        root.subscriberCount--
        if (root.subscriberCount === 0) {
            trackChangeTimer.stop()
            root.abortRequest()
            // Звільняємо активні дані, кеш лишається для миттєвого повтору.
            root.resetActiveState()
        }
    }

    function resetActiveState() {
        root.state = "idle"
        root.timed = false
        root.lines = []
        root.source = ""
        root.sourceUrl = ""
        root.textType = ""
        root.matchScore = 0
        root.matchedTitle = ""
        root.matchedArtist = ""
        root.failureReason = ""
        root.lastError = ""
        root._stateKey = ""
        root._activeKey = ""
    }

    function handleTrackChange() {
        trackChangeTimer.stop()
        root.abortRequest()
        root.resetActiveState()
        root.ensureLoaded(false)
    }

    function retry() {
        var key = root.trackKey
        if (key && root.cache[key] !== undefined)
            delete root.cache[key]
        trackChangeTimer.stop()
        root.abortRequest()
        root.resetActiveState()
        root.ensureLoaded(true)
    }

    function abortRequest() {
        root._generation++
        if (root.engine)
            root.engine.abort()
        if (root.ffprobeProc && root.ffprobeProc.running)
            root.ffprobeProc.running = false
        if (root.request) {
            try {
                root.request.abort()
            } catch (e) {}
            root.request = null
        }
        root._engineKey = ""
        root._embeddedKey = ""
        root._lookupKey = ""
        if (root.state === "loading") {
            root.state = "idle"
            root._stateKey = ""
        }
    }

    function cacheGet(key) {
        if (!key)
            return null
        var entry = root.cache[key]
        if (!entry)
            return null
        var expires = Number(entry.expiresAt || 0)
        if (expires > 0 && Date.now() >= expires)
            return null
        return entry
    }

    function cachePut(key, entry) {
        if (!key || !entry)
            return
        var now = Date.now()
        if (entry.fetchedAt === undefined)
            entry.fetchedAt = now
        if (entry.expiresAt === undefined) {
            if (entry.state === "ready" && root.successCacheTtlMs > 0)
                entry.expiresAt = now + root.successCacheTtlMs
            else if (entry.state !== "ready" && root.negativeCacheTtlMs > 0)
                entry.expiresAt = now + root.negativeCacheTtlMs
        }
        var next = ({})
        var existing = root.cache || ({})
        for (var k in existing)
            next[k] = existing[k]
        next[key] = entry
        var order = root.cacheOrder ? root.cacheOrder.slice() : []
        var idx = order.indexOf(key)
        if (idx >= 0)
            order.splice(idx, 1)
        order.push(key)
        while (order.length > root.maxCacheEntries) {
            var old = order.shift()
            delete next[old]
        }
        root.cache = next
        root.cacheOrder = order
    }

    function applyEntry(entry) {
        if (!entry)
            return
        root.state = entry.state
        root.timed = entry.timed === true
        root.lines = entry.lines || []
        root.source = entry.source || ""
        root.sourceUrl = entry.sourceUrl || ""
        root.textType = entry.textType || ""
        root.matchScore = Number(entry.matchScore) || 0
        root.matchedTitle = entry.matchedTitle || ""
        root.matchedArtist = entry.matchedArtist || ""
        root.failureReason = entry.failureReason || ""
        root.lastError = entry.failureReason || ""
        root._stateKey = root._activeKey || root.trackKey
    }

    function makeMeta() {
        return {
            title: root.trackTitle,
            artist: root.trackArtist,
            album: root.trackAlbum,
            duration: root.trackLength
        }
    }

    function ensureLoaded(force) {
        if (root.subscriberCount <= 0)
            return
        if (!root.eligible) {
            root.abortRequest()
            root.resetActiveState()
            return
        }
        var key = root.trackKey
        if (!key)
            return

        // Актуальний стан уже належить цьому треку.
        if (!force && root._stateKey === key
                && (root.state === "loading" || root.state === "ready"))
            return

        trackChangeTimer.stop()
        root.abortRequest()
        root._stateKey = key
        root._activeKey = key
        root._lookupKey = key

        if (force && root.cache[key] !== undefined)
            delete root.cache[key]

        // Локальні джерела мають найвищий пріоритет: точний sidecar у теці
        // файлу або вбудований тег у самому аудіофайлі.
        if (root.tryLocalSidecars(key))
            return

        if (!force) {
            var cached = root.cacheGet(key)
            if (cached) {
                root.applyEntry(cached)
                return
            }
        }

        root.state = "loading"
        root.timed = false
        root.lines = []
        root.source = ""
        root.sourceUrl = ""
        root.textType = ""
        root.matchScore = 0
        root.matchedTitle = ""
        root.matchedArtist = ""
        root.failureReason = ""
        root.lastError = ""

        var meta = root.makeMeta()
        root._lookupMeta = meta
        var generation = root._generation

        var localAudio = root.localAudioFilePath()
        if (root.embeddedTagLookup && localAudio.length > 0) {
            root.startEmbeddedLookup(key, meta, generation, localAudio)
            return
        }
        root.startNetworkLookup(key, meta, generation)
    }

    function localAudioFilePath() {
        var p = root.player
        if (!p)
            return ""
        var meta = p.metadata || ({})
        var url = String(meta["xesam:url"] || "")
        if (url.indexOf("file://") !== 0)
            return ""
        var path = url.substring(7)
        try {
            path = decodeURIComponent(path)
        } catch (e) {}
        if (path.length === 0)
            return ""
        // file://localhost/... іноді з'являється у деяких плеєрах.
        if (path.indexOf("localhost/") === 0)
            path = path.substring(9)
        return path
    }

    function localLyricsPath() {
        var path = root.localAudioFilePath()
        if (path.length === 0)
            return ""
        var slash = path.lastIndexOf("/")
        var dot = path.lastIndexOf(".")
        if (dot > slash)
            path = path.substring(0, dot)
        return path + ".lrc"
    }

    function localSidecarPaths() {
        var file = root.localAudioFilePath()
        if (file.length === 0)
            return []
        var slash = file.lastIndexOf("/")
        if (slash <= 0)
            return []
        var dir = file.substring(0, slash)
        var base = file.substring(slash + 1)
        var dot = base.lastIndexOf(".")
        if (dot > 0)
            base = base.substring(0, dot)
        var out = [dir + "/" + base + ".lrc", dir + "/" + base + ".txt"]
        var artist = String(root.trackArtist || "").replace(/[\/\\]/g, "_").replace(/\.\./g, "").trim()
        var title = String(root.trackTitle || "").replace(/[\/\\]/g, "_").replace(/\.\./g, "").trim()
        if (artist.length > 0 && title.length > 0) {
            var stem = dir + "/" + artist + " - " + title
            out.push(stem + ".lrc")
            out.push(stem + ".txt")
        }
        return out
    }

    function readLocalText(path, key) {
        root.localLyricsFile.path = ""
        root.localLyricsFile.path = path
        var txt = ""
        try {
            txt = root.localLyricsFile.text()
        } catch (e) {
            txt = ""
        }
        if (txt && String(txt).trim().length > 0)
            return String(txt)
        return ""
    }

    function tryLocalSidecars(key) {
        var paths = root.localSidecarPaths()
        for (var i = 0; i < paths.length; ++i) {
            var path = paths[i]
            var epath = path
            try { epath = encodeURI(path) } catch (e) {}
            var txt = root.readLocalText(path, key)
            if (txt.length === 0)
                continue
            var candidate = {
                provider: "local",
                raw: txt,
                format: "auto",
                quality: "auto",
                sourceUrl: "file://" + epath,
                title: root.trackTitle,
                artist: root.trackArtist,
                duration: root.trackLength,
                matchScore: 1,
                candidateTitle: root.trackTitle,
                candidateArtist: root.trackArtist
            }
            if (root.applyCandidate(candidate, key))
                return true
        }
        return false
    }

    function startEmbeddedLookup(key, meta, generation, path) {
        root._embeddedKey = key
        root._embeddedGeneration = generation
        root._embeddedPath = path
        root.ffprobeProc.command = [
            "timeout", "4", "ffprobe", "-v", "quiet",
            "-print_format", "json", "-show_entries", "format_tags", path
        ]
        root.ffprobeProc.running = false
        root.ffprobeProc.running = true
    }

    function onEmbeddedFinished(exitCode, outputText) {
        if (root.subscriberCount <= 0 || root.state !== "loading")
            return
        if (root._embeddedGeneration !== root._generation
                || root._embeddedKey !== root._activeKey)
            return
        var raw = LyricsProviders.parseFfprobeLyricsTags(outputText)
        if (raw && String(raw).trim().length > 0) {
            var candidate = {
                provider: "local",
                raw: String(raw),
                format: "auto",
                quality: "auto",
                sourceUrl: "file://" + root._embeddedPath,
                title: root.trackTitle,
                artist: root.trackArtist,
                duration: root.trackLength,
                matchScore: 1,
                candidateTitle: root.trackTitle,
                candidateArtist: root.trackArtist
            }
            if (root.applyCandidate(candidate, root._embeddedKey))
                return
        }
        var key = root._embeddedKey
        var meta = root._lookupMeta
        // Використовуємо generation, збережений для цього локального пошуку.
        if (root._embeddedGeneration === root._generation) {
            root.startNetworkLookup(key, meta, root._embeddedGeneration)
        }
    }

    property Connections nativeLyricsConn: Connections {
        target: MediaAudioService
        function onLyricsReceived(res) {
            root.handleNativeLyrics(res)
        }
    }

    function handleNativeLyrics(res) {
        if (root.subscriberCount <= 0 || !res)
            return
        var resKey = String(res.key || "")
        if (resKey !== "" && resKey !== root._activeKey && resKey !== root._engineKey)
            return
        var resolvedKey = resKey || root._activeKey || root.trackKey
        if (res.found !== true || !Array.isArray(res.lines) || res.lines.length === 0) {
            root.failState("unavailable", "not_found")
            root.cachePut(resolvedKey, root.makeNegativeEntry("not_found"))
            return
        }
        var isSynced = res.synced === true
        var linesOut = []
        for (var i = 0; i < res.lines.length; ++i) {
            var ln = res.lines[i]
            if (!ln)
                continue
            var ms = Number(ln.timeMs || 0)
            linesOut.push({
                time: isSynced ? (ms / 1000.0) : 0,
                timeMs: ms,
                text: String(ln.text || "")
            })
        }
        if (linesOut.length === 0) {
            root.failState("unavailable", "no_usable_text")
            root.cachePut(resolvedKey, root.makeNegativeEntry("no_usable_text"))
            return
        }
        if (isSynced)
            root.computeEndTimes(linesOut)
        var entry = {
            state: "ready",
            timed: isSynced,
            lines: linesOut,
            source: String(res.source || "media-d"),
            sourceUrl: "",
            textType: isSynced ? "line" : "plain",
            quality: isSynced ? "line" : "plain",
            matchScore: 1,
            matchedTitle: root.trackTitle,
            matchedArtist: root.trackArtist,
            format: isSynced ? "lrc" : "plain"
        }
        root.cachePut(resolvedKey, entry)
        root.applyEntry(entry)
        root._stateKey = resolvedKey
    }

    function startNetworkLookup(key, meta, generation) {
        if (!root.hasTrack) {
            root.failState("unavailable", "not_found")
            root.cachePut(key, root.makeNegativeEntry("not_found"))
            return
        }
        root._engineKey = key
        root._engineGeneration = generation
        if (MediaAudioService.active) {
            var m = meta || root.makeMeta()
            var p = root.player
            var url = (p && p.metadata && p.metadata["xesam:url"]) ? String(p.metadata["xesam:url"]) : ""
            MediaAudioService.fetchLyrics({
                key: key,
                title: m.title || root.trackTitle,
                artist: m.artist || root.trackArtist,
                album: m.album || root.trackAlbum,
                duration: Number(m.duration || root.trackLength || 0),
                url: url
            }, false)
            return
        }
        if (root.engine)
            root.engine.lookup(meta || root.makeMeta())
    }

    function handleEngineResolved(candidate) {
        if (root.subscriberCount <= 0 || !candidate)
            return
        if (root._engineGeneration !== root._generation
                || root._engineKey !== root._activeKey)
            return
        if (!root.applyCandidate(candidate, root._engineKey)) {
            root.failState("unavailable", "no_usable_text")
            root.cachePut(root._engineKey, root.makeNegativeEntry("no_usable_text"))
        }
    }

    function handleEngineFailed(reason) {
        if (root.subscriberCount <= 0)
            return
        if (root._engineGeneration !== root._generation
                || root._engineKey !== root._activeKey)
            return
        var why = String(reason || "provider_error")
        if (why === "not_found") {
            root.failState("unavailable", "not_found")
            root.cachePut(root._engineKey, root.makeNegativeEntry("not_found"))
        } else {
            root.lastError = why
            root.failState("error", why)
        }
    }

    function makeNegativeEntry(reason) {
        return {
            state: "unavailable",
            timed: false,
            lines: [],
            source: "",
            sourceUrl: "",
            textType: "",
            matchScore: 0,
            matchedTitle: "",
            matchedArtist: "",
            failureReason: reason || "not_found",
            fetchedAt: Date.now(),
            expiresAt: root.negativeCacheTtlMs > 0
                    ? Date.now() + root.negativeCacheTtlMs : 0
        }
    }

    function failState(nextState, reason) {
        root.state = nextState
        root.timed = false
        root.lines = []
        root.source = ""
        root.sourceUrl = ""
        root.textType = ""
        root.matchScore = 0
        root.matchedTitle = ""
        root.matchedArtist = ""
        root.failureReason = reason || ""
        root._stateKey = root._activeKey || root.trackKey
    }

    function linesHaveWords(linesList) {
        if (!linesList)
            return false
        for (var i = 0; i < linesList.length; ++i) {
            if (linesList[i] && linesList[i].words && linesList[i].words.length > 0)
                return true
        }
        return false
    }

    function computeWordEndTimes(linesList) {
        if (!linesList)
            return
        for (var i = 0; i < linesList.length; ++i) {
            var line = linesList[i]
            if (!line || !line.words || line.words.length === 0)
                continue
            for (var w = 0; w < line.words.length; ++w) {
                var word = line.words[w]
                if (word.endTime !== undefined)
                    continue
                var nextTime = (w + 1 < line.words.length)
                        ? Number(line.words[w + 1].time)
                        : Number(line.endTime)
                if (isFinite(nextTime) && nextTime > Number(word.time))
                    word.endTime = nextTime
                else
                    word.endTime = Number(word.time) + 1
            }
        }
    }

    function applyCandidate(candidate, key) {
        if (!candidate)
            return false
        var parsed = null
        var pickedFormat = ""
        if (candidate.lyricsfile && String(candidate.lyricsfile).indexOf("lines:") >= 0) {
            parsed = root.parseLyricsfileYaml(candidate.lyricsfile)
            if (parsed && parsed.lines && parsed.lines.length > 0)
                pickedFormat = "lyricsfile"
            else
                parsed = null
        }
        if (!parsed && candidate.syncedLyrics && String(candidate.syncedLyrics).trim().length > 0) {
            parsed = root.parseLyrics(candidate.syncedLyrics)
            pickedFormat = "synced"
        }
        if ((!parsed || !parsed.lines || parsed.lines.length === 0)
                && candidate.raw && String(candidate.raw).trim().length > 0) {
            parsed = root.parseLyrics(candidate.raw)
            pickedFormat = "raw"
        }
        if ((!parsed || !parsed.lines || parsed.lines.length === 0)
                && candidate.plainLyrics && String(candidate.plainLyrics).trim().length > 0) {
            parsed = root.parseLyrics(candidate.plainLyrics)
            pickedFormat = "plain"
        }
        if (!parsed || !parsed.lines || parsed.lines.length === 0) {
            if (candidate.provider === "local")
                return false
            root.failState("unavailable", "no_usable_text")
            return false
        }
        var linesOut = parsed.lines
        root.computeEndTimes(linesOut)
        root.computeWordEndTimes(linesOut)
        var type = "plain"
        if (root.linesHaveWords(linesOut))
            type = "word"
        else if (parsed.timed === true)
            type = "line"
        var resolvedKey = key || root.trackKey
        var entry = {
            state: "ready",
            timed: parsed.timed === true,
            lines: linesOut,
            source: candidate.provider || "",
            sourceUrl: candidate.sourceUrl || "",
            textType: type,
            quality: candidate.quality || type,
            matchScore: Number(candidate.matchScore) || 0,
            matchedTitle: candidate.candidateTitle || candidate.title || "",
            matchedArtist: candidate.candidateArtist || candidate.artist || "",
            format: pickedFormat
        }
        root.cachePut(resolvedKey, entry)
        root.applyEntry(entry)
        root._stateKey = resolvedKey
        return true
    }

    function applyRaw(raw, src) {
        var candidate = {
            provider: src || "",
            raw: raw,
            format: "auto",
            quality: "auto",
            title: root.trackTitle,
            artist: root.trackArtist
        }
        if (!root.applyCandidate(candidate, root.trackKey))
            root.failState("unavailable", "no_usable_text")
    }

    function computeEndTimes(list) {
        for (var i = 0; i < list.length; ++i) {
            var next = (i + 1 < list.length) ? Number(list[i + 1].time) : -1
            if (isFinite(next) && next > Number(list[i].time))
                list[i].endTime = next
            else if (root.trackLength > Number(list[i].time))
                list[i].endTime = root.trackLength
            else
                list[i].endTime = Number(list[i].time) + 6
        }
    }

    // ------------------------------------------------------------------
    // Парсер LRC: звичайні [mm:ss.xx], кілька міток на рядок,
    // покращені по-словесні теги <mm:ss.xx> (якщо джерело їх надає),
    // а також YAML lyricsfile LRCLIB із words[]/start_ms/end_ms.
    // ------------------------------------------------------------------
    function parseTime(minStr, secStr, fracStr) {
        var min = parseInt(minStr, 10)
        var sec = parseInt(secStr, 10)
        var frac = fracStr || ""
        var ms = 0
        if (frac.length === 1)
            ms = parseInt(frac, 10) * 100
        else if (frac.length === 2)
            ms = parseInt(frac, 10) * 10
        else if (frac.length >= 3)
            ms = parseInt(frac.slice(0, 3), 10)
        return min * 60 + sec + ms / 1000
    }

    function parseEnhancedWords(content, lineTime) {
        var wordRe = /<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>/g
        var matches = []
        var m
        while ((m = wordRe.exec(content)) !== null) {
            matches.push({
                start: m.index,
                end: wordRe.lastIndex,
                time: root.parseTime(m[1], m[2], m[3])
            })
        }
        if (matches.length === 0)
            return null

        var words = []
        var joined = ""
        if (matches[0].start > 0) {
            var lead = content.substring(0, matches[0].start)
            if (lead.length > 0) {
                words.push({ time: lineTime, text: lead })
                joined += lead
            }
        }
        for (var i = 0; i < matches.length; ++i) {
            var segStart = matches[i].end
            var segEnd = (i + 1 < matches.length) ? matches[i + 1].start : content.length
            var seg = content.substring(segStart, segEnd)
            if (seg.length > 0) {
                words.push({ time: matches[i].time, text: seg })
                joined += seg
            }
        }
        if (words.length === 0)
            return null
        return { text: joined.trim(), words: words }
    }

    function parseLyrics(raw) {
        var text = String(raw || "")
        var rows = text.split(/\r?\n/)
        var out = []
        var timed = false
        var lineTagRe = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g

        for (var i = 0; i < rows.length; ++i) {
            var line = rows[i]
            var times = []
            var m
            lineTagRe.lastIndex = 0
            while ((m = lineTagRe.exec(line)) !== null)
                times.push(root.parseTime(m[1], m[2], m[3]))

            if (times.length > 0) {
                timed = true
                var content = line.replace(lineTagRe, "").trim()
                var enhanced = root.parseEnhancedWords(content, times[0])
                var lineText = enhanced ? enhanced.text : content
                var words = enhanced ? enhanced.words : null
                for (var j = 0; j < times.length; ++j) {
                    var item = { time: times[j], text: lineText }
                    if (words)
                        item.words = JSON.parse(JSON.stringify(words))
                    out.push(item)
                }
            } else if (line.trim().length > 0) {
                out.push({ time: -1, text: line.trim() })
            }
        }

        if (timed) {
            var synced = []
            for (var k = 0; k < out.length; ++k) {
                if (out[k].time >= 0)
                    synced.push(out[k])
            }
            synced.sort(function(a, b) { return a.time - b.time })
            if (synced.length > 0)
                return { timed: true, lines: synced }
        }
        return { timed: false, lines: out }
    }

    function yamlUnquote(value) {
        var s = String(value === undefined || value === null ? "" : value).trim()
        if (s.length >= 2 && s.charAt(0) === '"' && s.charAt(s.length - 1) === '"') {
            try {
                return JSON.parse(s)
            } catch (e) {
                return s.substring(1, s.length - 1)
                        .replace(/\\"/g, '"')
                        .replace(/\\n/g, "\n")
                        .replace(/\\t/g, "\t")
                        .replace(/\\\\/g, "\\")
            }
        }
        if (s.length >= 2 && s.charAt(0) === "'" && s.charAt(s.length - 1) === "'")
            return s.substring(1, s.length - 1).replace(/''/g, "'")
        return s
    }

    function parseLyricsfileYaml(raw) {
        var text = String(raw || "")
        if (!text || text.indexOf("lines:") < 0)
            return null
        var rows = text.split(/\r?\n/)
        var out = []
        var cur = null
        var curWord = null
        var inLines = false
        var inWords = false
        var lineIndent = 0

        function closeWord() {
            if (curWord && cur && cur.words) {
                if (curWord.start_ms !== null && curWord.start_ms !== undefined
                        && isFinite(Number(curWord.start_ms))
                        && String(curWord.text || "").length > 0) {
                    var w = { time: Number(curWord.start_ms) / 1000, text: String(curWord.text) }
                    if (curWord.end_ms !== null && curWord.end_ms !== undefined
                            && isFinite(Number(curWord.end_ms)))
                        w.endTime = Number(curWord.end_ms) / 1000
                    cur.words.push(w)
                }
            }
            curWord = null
        }

        function closeLine() {
            closeWord()
            if (!cur)
                return
            if (cur.start_ms !== null && cur.start_ms !== undefined
                    && isFinite(Number(cur.start_ms))) {
                var item = {
                    time: Number(cur.start_ms) / 1000,
                    text: String(cur.text || "").trim()
                }
                if (cur.end_ms !== null && cur.end_ms !== undefined
                        && isFinite(Number(cur.end_ms)))
                    item.endTime = Number(cur.end_ms) / 1000
                if (cur.words.length > 0) {
                    item.words = cur.words
                    if (!item.text) {
                        var joined = ""
                        for (var w = 0; w < cur.words.length; ++w)
                            joined += cur.words[w].text
                        item.text = joined.trim()
                    }
                }
                if (item.text.length > 0 || (item.words && item.words.length > 0))
                    out.push(item)
            }
            cur = null
        }

        for (var i = 0; i < rows.length; ++i) {
            var rawLine = rows[i]
            var trimmed = rawLine.trim()
            if (!trimmed || trimmed.charAt(0) === "#")
                continue
            var indent = rawLine.match(/^\s*/)[0].length
            if (!inLines) {
                if (trimmed === "lines:")
                    inLines = true
                continue
            }
            if (inWords) {
                if (trimmed.indexOf("- text:") === 0 && indent > lineIndent) {
                    closeWord()
                    curWord = {
                        text: root.yamlUnquote(trimmed.substring(7)),
                        start_ms: null,
                        end_ms: null
                    }
                    continue
                }
                if (trimmed.indexOf("start_ms:") === 0 && curWord) {
                    curWord.start_ms = Number(trimmed.substring(9).trim())
                    continue
                }
                if (trimmed.indexOf("end_ms:") === 0 && curWord) {
                    curWord.end_ms = Number(trimmed.substring(7).trim())
                    continue
                }
                if (trimmed.indexOf("- ") === 0) {
                    closeWord()
                    inWords = false
                } else if (trimmed.indexOf(":") > 0) {
                    closeWord()
                    inWords = false
                } else {
                    continue
                }
            }
            if (trimmed.indexOf("- text:") === 0) {
                closeLine()
                lineIndent = indent
                cur = {
                    text: root.yamlUnquote(trimmed.substring(7)),
                    start_ms: null,
                    end_ms: null,
                    words: []
                }
                continue
            }
            if (trimmed === "words:") {
                inWords = true
                continue
            }
            if (trimmed.indexOf("start_ms:") === 0 && cur) {
                cur.start_ms = Number(trimmed.substring(9).trim())
                continue
            }
            if (trimmed.indexOf("end_ms:") === 0 && cur) {
                cur.end_ms = Number(trimmed.substring(7).trim())
                continue
            }
        }
        closeLine()
        if (out.length === 0)
            return null
        out.sort(function(a, b) { return a.time - b.time })
        return { timed: true, lines: out }
    }
}
