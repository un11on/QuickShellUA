import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import "."

// ============================================================================
// MediaPlayerPanel — повноцінна панель керування активним MPRIS-плеєром.
//
// Відкривається лише з LEGO-модуля BarMediaPlayer. Це окреме PopupWindow,
// не DashboardMenu і не ControlCenter.
//
// Дані та керування беруться з того самого player, який обрав BarMediaPlayer
// (TopBar.mediaPlayer): жодного другого MPRIS-контролера тут немає. Кнопки, які
// плеєр не підтримує, приховані або вимкнені; фіктивних дій немає.
//
// Lyrics: локальний .lrc поруч із файлом (якщо xesam:url вказує на файл) або
// lrclib.net — тільки після явного натискання користувача, без API-ключів.
// ============================================================================
PopupWindow {
    id: root

    // Активний MPRIS-плеєр (той самий, що й у BarMediaPlayer).
    property var player: null
    // "music" | "video" — публікується з BarMediaPlayer.detectMediaType().
    property string mediaType: "music"

    readonly property bool hasPlayer: player !== null && player !== undefined
    readonly property bool isVideo: mediaType === "video"
    readonly property bool playing: hasPlayer && player
        && (player.isPlaying === true || player.playbackState === MprisPlaybackState.Playing)

    readonly property bool canToggle: hasPlayer && player
        && (player.canTogglePlaying || player.canPlay || player.canPause)

    readonly property string trackTitle: {
        if (!hasPlayer || !player)
            return ""
        var t = String(player.trackTitle || "").trim()
        if (t.length > 0)
            return t
        return isVideo ? I18n.t("mediaplayerpanel.video") : I18n.t("mediaplayerpanel.unknown_track")
    }
    readonly property string trackArtist: {
        if (!hasPlayer || !player || isVideo)
            return ""
        var a = String(player.trackArtist || "").trim()
        if (a.length === 0)
            a = String(player.trackAlbumArtist || "").trim()
        return a
    }
    readonly property string trackAlbum: hasPlayer && player && !isVideo
        ? String(player.trackAlbum || "").trim() : ""
    readonly property string appName: hasPlayer && player
        ? String(player.identity || player.desktopEntry || "").trim() : ""
    readonly property string artUrl: MediaService.resolvedArtUrl
    readonly property string mediaIcon: isVideo ? "󰕧" : "󰝚"

    readonly property real trackLength: hasPlayer && player.lengthSupported
        && player.length > 0 ? Number(player.length) : 0
    readonly property real _rawTrackPosition: hasPlayer && player.positionSupported
        ? Math.max(0, Math.min(root.trackLength > 0 ? root.trackLength : Number(player.position),
                               Number(player.position))) : 0
    readonly property real trackPosition: MediaService.effectivePosition(
        root._rawTrackPosition, root.trackLength, root.playing)
    readonly property bool progressAvailable: hasPlayer && !isVideo
        && player.canSeek && player.positionSupported
        && player.lengthSupported && root.trackLength > 0

    readonly property bool showLoop: hasPlayer && !isVideo
        && player.loopSupported && player.canControl
    readonly property bool showShuffle: hasPlayer && !isVideo
        && player.shuffleSupported && player.canControl

    // Lyrics доступні лише для музики та коли увімкнено у вкладці «Медіаплеєр».
    readonly property bool lyricsAvailable: !root.isVideo
        && Config.mediaPlayerLyricsEnabled

    readonly property string loopIcon: hasPlayer
        && player.loopState === MprisLoopState.Track ? "󰑗" : "󰑖"
    readonly property bool loopActive: hasPlayer
        && player.loopState !== MprisLoopState.None
    readonly property bool shuffleActive: hasPlayer && player.shuffle === true

    // ------------------------------------------------------------------
    // Геометрія popup фіксована (без окремої секції налаштувань).
    // З Config береться лише висота області Lyrics.
    // ------------------------------------------------------------------
    readonly property int cfgLyricsHeight: Math.max(72, Math.min(320,
        Number(Config.mediaPlayerLyricsHeight) || 112))

    // --- Lyrics Presets: оформлення тексту (Config.MediaPlayer) ---
    // Валідація на місці: пошкоджене/відсутнє значення => коректний дефолт.
    function _lyrColor(v, fallback) {
        var s = String(v || "")
        return /^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$/.test(s) ? s : fallback
    }
    function _lyrNum(v, fallback, lo, hi) {
        var n = Number(v)
        return (!isNaN(n) && n >= lo && n <= hi) ? n : fallback
    }
    // Базовий розмір рядка (px)
    readonly property int cfgLyricsFontSize: Math.round(_lyrNum(Config.mediaPlayerLyricsFontSize, 11, 9, 24))
    // Колір звичайного тексту; "" = автоколір із Theme
    readonly property color cfgLyricsText: _lyrColor(Config.mediaPlayerLyricsTextColor, Theme.textSub)
    // Колір активного рядка (Karaoke); "" = accent із Theme
    readonly property color cfgLyricsActive: _lyrColor(Config.mediaPlayerLyricsActiveColor, Theme.accent)
    // Прозорість підложки 0..1 (0 = без підложки)
    readonly property real cfgLyricsBgOpacity: _lyrNum(Config.mediaPlayerLyricsBgOpacity, 0.6, 0, 1)
    readonly property bool cfgLyricsAlignLeft: Config.mediaPlayerLyricsAlign === "left"
    // Міжрядковий інтервал (множник)
    readonly property real cfgLyricsLineSpacing: _lyrNum(Config.mediaPlayerLyricsLineSpacing, 1.25, 1.0, 2.0)
    // Підложка області: скло з-custom прозорістю; 0 => повністю прозоро
    readonly property color cfgLyricsBoxColor: cfgLyricsBgOpacity > 0.01
        ? Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b,
                  cfgLyricsBgOpacity * Theme.glassOpacity)
        : "transparent"

    implicitWidth: DisplayScaleService.clampPopupWidth(screen, 368)
    implicitHeight: DisplayScaleService.clampPopupHeight(screen, contentCol.implicitHeight + 24)
    color: "transparent"
    grabFocus: !Config.screenshotMode
    visible: false

    // ------------------------------------------------------------------
    // Відкриття / закриття
    // ------------------------------------------------------------------
    property double _lastClose: -10000

    function openPanel() {
        if (root.visible)
            return
        // Захист від повторного відкриття тим самим кліком, якщо Wayland
        // встиг закрити grab-popup як "клік ззовні".
        if (Date.now() - root._lastClose < 220)
            return

        var dir = PanelController.popupDirection
        if (dir === "down") { panelTranslate.y = -root.implicitHeight; panelTranslate.x = 0 }
        else if (dir === "up") { panelTranslate.y = root.implicitHeight; panelTranslate.x = 0 }
        else if (dir === "right") { panelTranslate.x = -root.implicitWidth; panelTranslate.y = 0 }
        else { panelTranslate.x = root.implicitWidth; panelTranslate.y = 0 }

        panel.opacity = 0.35
        panel.scale = 0.97
        root.visible = true
        openAnim.restart()
    }

    function closePanel() {
        if (!root.visible)
            return
        openAnim.stop()
        hoverOpenTimer.stop()
        hoverCloseTimer.stop()
        root.lyricsPinned = false
        root.lyricsHovered = false
        root._suppressHoverUntilExit = false
        root.abortLyricsRequest()
        root.visible = false
        panelTranslate.y = -9999
        panelTranslate.x = 0
        panel.opacity = 0
        panel.scale = 0.97
    }

    ParallelAnimation {
        id: openAnim
        NumberAnimation {
            target: panelTranslate; property: "y"
            to: 0
            duration: Theme.animNormal; easing.type: Theme.easingStandard
        }
        NumberAnimation {
            target: panelTranslate; property: "x"
            to: 0
            duration: Theme.animNormal; easing.type: Theme.easingStandard
        }
        NumberAnimation {
            target: panel; property: "opacity"
            to: 1
            duration: Theme.animNormal; easing.type: Theme.easingStandard
        }
        NumberAnimation {
            target: panel; property: "scale"
            to: 1
            duration: Theme.animNormal; easing.type: Theme.easingSpring; easing.overshoot: 1.05
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.visible && Config.mediaPlayerCloseOnEscape
        onActivated: root.closePanel()
    }

    onVisibleChanged: {
        if (!root.visible) {
            root._lastClose = Date.now()
            hoverOpenTimer.stop()
            hoverCloseTimer.stop()
            root.lyricsPinned = false
            root.lyricsHovered = false
            root._suppressHoverUntilExit = false
            root.abortLyricsRequest()
        }
    }

    onPlayerChanged: {
        root.resetLyrics()
        if (!root.hasPlayer && root.visible)
            root.closePanel()
    }

    onMediaTypeChanged: {
        if (root.isVideo) {
            hoverOpenTimer.stop()
            hoverCloseTimer.stop()
            root.lyricsPinned = false
            root.lyricsHovered = false
            root._suppressHoverUntilExit = false
            root.abortLyricsRequest()
        }
    }

    onLyricsAvailableChanged: {
        if (!root.lyricsAvailable) {
            hoverOpenTimer.stop()
            hoverCloseTimer.stop()
            root.lyricsPinned = false
            root.lyricsHovered = false
            root._suppressHoverUntilExit = false
            root.abortLyricsRequest()
        }
    }

    Connections {
        target: root.player
        ignoreUnknownSignals: true

        function onTrackChanged() {
            root.resetLyrics()
            if (root.lyricsOpen && root.lyricsAvailable
                    && Config.mediaPlayerLyricsAutoFetch)
                root.requestLyrics()
        }
        function onPlayingChanged() {
            if (root.player)
                root.player.positionChanged()
        }
        function onPositionSupportedChanged() {
            if (root.player)
                root.player.positionChanged()
        }
    }

    // Позиція оновлюється лише поки панель відкрита (без фонового опитування).
    Timer {
        interval: 250
        repeat: true
        running: root.visible && root.hasPlayer && root.playing
        onTriggered: if (root.player) root.player.positionChanged()
    }

    // ------------------------------------------------------------------
    // Керування
    // ------------------------------------------------------------------
    function togglePlayback() {
        if (!root.hasPlayer)
            return
        // Один клик = одна явная команда (play или pause), а не слепое togglePlaying().
        // togglePlaying() расится: повторный клик до прихода ответа MPRIS посылает
        // вторую команду toggle, которая отменяет первую (toggle×2 = без изменений).
        // Явные play()/pause() идемпотентны — повторный клик до ответа посылает ту же
        // команду и не ломает состояние. Иконка берётся из root.playing (player.isPlaying),
        // что отражает фактическое состояние MPRIS, а не предполагаемое UI.
        if (root.playing) {
            if (root.player.canPause)
                root.player.pause()
            else if (root.player.canTogglePlaying)
                root.player.togglePlaying()
        } else {
            if (root.player.canPlay)
                root.player.play()
            else if (root.player.canTogglePlaying)
                root.player.togglePlaying()
        }
    }

    function seekTo(value) {
        if (!root.hasPlayer || !root.player.canSeek)
            return
        if (root.isVideo && !root.player.canControl)
            return
        MediaService.seekTo(value, root.player)
    }

    function cycleLoop() {
        if (!root.hasPlayer || !root.player.loopSupported || !root.player.canControl)
            return
        if (root.player.loopState === MprisLoopState.None)
            root.player.loopState = MprisLoopState.Playlist
        else if (root.player.loopState === MprisLoopState.Playlist)
            root.player.loopState = MprisLoopState.Track
        else
            root.player.loopState = MprisLoopState.None
    }

    function toggleShuffle() {
        if (!root.hasPlayer || !root.player.shuffleSupported || !root.player.canControl)
            return
        root.player.shuffle = !root.player.shuffle
    }

    function pad2(n) {
        return n < 10 ? "0" + n : String(n)
    }

    function timeText(seconds) {
        var s = Number(seconds)
        if (!isFinite(s) || s < 0)
            return "0:00"
        s = Math.floor(s)
        var h = Math.floor(s / 3600)
        var m = Math.floor((s % 3600) / 60)
        var sec = s % 60
        return (h > 0 ? h + ":" + root.pad2(m) : String(m)) + ":" + root.pad2(sec)
    }

    // Висота шторки тексту (комфортні ~220 px за замовчуванням, поважає налаштування користувача до 320 px)
    readonly property int drawerTargetHeight: Math.max(180, Math.min(320, root.cfgLyricsHeight < 160 ? 220 : root.cfgLyricsHeight))

    // ------------------------------------------------------------------
    // Lyrics: Hover-to-peek + Click-to-pin drawer (єдиний RPC media.lyrics.get)
    // ------------------------------------------------------------------
    property bool lyricsPinned: false
    property bool lyricsHovered: false
    property bool _suppressHoverUntilExit: false
    readonly property bool lyricsExpanded: root.lyricsAvailable && (root.lyricsPinned || root.lyricsHovered)
    readonly property bool lyricsOpen: root.lyricsExpanded
    property string lyricsState: "idle" // idle | loading | ready | unavailable | error
    property bool lyricsTimed: false
    property var lyricsLines: []
    property var lyricsRequest: null

    onLyricsExpandedChanged: {
        if (root.lyricsExpanded) {
            if (root.hasPlayer && root.lyricsState !== "ready" && root.lyricsState !== "loading")
                root.requestLyrics(false)
        } else {
            root.abortLyricsRequest()
        }
    }

    Timer {
        id: hoverOpenTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.visible && root.lyricsAvailable && !root.lyricsPinned
                    && !root._suppressHoverUntilExit && lyricsZoneHover.hovered)
                root.lyricsHovered = true
        }
    }

    Timer {
        id: hoverCloseTimer
        interval: 260
        repeat: false
        onTriggered: {
            if (!root.lyricsPinned && !lyricsZoneHover.hovered)
                root.lyricsHovered = false
        }
    }

    readonly property bool lyricsActionVisible: root.lyricsState === "idle"
        || root.lyricsState === "unavailable" || root.lyricsState === "error"
    readonly property string lyricsMessage: {
        if (root.lyricsState === "loading")
            return I18n.t("mediaplayerpanel.searching_for_lyrics")
        if (root.lyricsState === "unavailable")
            return I18n.t("mediaplayerpanel.lyrics_not_found")
        if (root.lyricsState === "error")
            return I18n.t("mediaplayerpanel.failed_to_load_lyrics")
        return I18n.t("mediaplayerpanel.lyrics_not_loaded_yet")
    }
    readonly property string lyricsActionText:
        root.lyricsState === "idle" ? I18n.t("mediaplayerpanel.find_lyrics") : I18n.t("mediaplayerpanel.try_again")

    readonly property string plainLyricsText: {
        var out = []
        for (var i = 0; i < root.lyricsLines.length; ++i)
            out.push(root.lyricsLines[i].text)
        return out.join("\n")
    }

    readonly property int activeLyricIndex: {
        if (!root.lyricsTimed || root.lyricsLines.length === 0 || !root.hasPlayer)
            return -1
        if (!root.player.positionSupported)
            return -1
        var pos = root.trackPosition
        if (!isFinite(pos))
            pos = 0
        var idx = 0
        for (var i = 0; i < root.lyricsLines.length; ++i) {
            if (root.lyricsLines[i].time <= pos + 0.08)
                idx = i
            else
                break
        }
        return idx
    }

    function lyricWindowLine(offset) {
        if (root.lyricsLines.length === 0)
            return ""
        var base = root.activeLyricIndex
        if (base < 0)
            base = 0
        var i = base + offset
        return (i >= 0 && i < root.lyricsLines.length)
            ? root.lyricsLines[i].text : ""
    }

    function lyricKey() {
        if (!root.hasPlayer)
            return ""
        return [
            String(root.player.trackArtist || ""),
            String(root.player.trackTitle || ""),
            String(root.player.trackAlbum || ""),
            String(root.trackLength)
        ].join("|")
    }

    function localLyricsPath() {
        if (!root.hasPlayer)
            return ""
        var meta = root.player.metadata || ({})
        var url = String(meta["xesam:url"] || "")
        if (url.indexOf("file://") !== 0)
            return ""
        var path = url.substring(7)
        try {
            path = decodeURIComponent(path)
        } catch (e) {}
        if (path.length === 0)
            return ""
        var slash = path.lastIndexOf("/")
        var dot = path.lastIndexOf(".")
        if (dot > slash)
            path = path.substring(0, dot)
        return path + ".lrc"
    }

    property int lyricsRequestId: 0

    Timer {
        id: lyricsWatchdogTimer
        interval: 9000
        repeat: false
        onTriggered: {
            if (root.lyricsState === "loading") {
                root.abortLyricsRequest()
                root.lyricsState = "error"
            }
        }
    }

    function cleanMetaText(raw) {
        var s = String(raw || "").trim()
        if (s === "")
            return ""
        // Strip <...> (e.g. Spotify JP remaster tags like id<2016デジタル・リマスター>)
        s = s.replace(/<[^>]*>/g, " ")
        // Strip bracketed noise like (Remastered 2016), [Live], 【Official】
        s = s.replace(/[\(\[【][^\)\]】]*(remaster|live|edit|version|audio|video|official|explicit|clean|bonus|acoustic|mix|feat\.?|ft\.?|リマスター|デジタル|ベスト)[^\)\]】]*[\)\]】]/gi, " ")
        // Strip trailing "- Remastered ..." or "feat. ..."
        s = s.replace(/\s*[-–—]\s*(remaster(ed)?|radio edit|live|acoustic|bonus track|deluxe).*$/i, "")
        s = s.replace(/\s+(feat\.?|ft\.?)\s+.*$/i, "")
        return s.replace(/\s+/g, " ").trim()
    }

    function _pickBestLrclibCandidate(list, targetDur) {
        if (!Array.isArray(list) || list.length === 0)
            return null
        var best = null
        var bestScore = -1e9
        for (var i = 0; i < list.length; ++i) {
            var item = list[i]
            if (!item) continue
            var hasSynced = String(item.syncedLyrics || "").trim().length > 0
            var hasPlain = String(item.plainLyrics || "").trim().length > 0
            if (!hasSynced && !hasPlain)
                continue
            var score = hasSynced ? 100.0 : 40.0
            var dur = Number(item.duration) || 0
            if (targetDur > 0 && dur > 0) {
                var diff = Math.abs(dur - targetDur)
                if (diff <= 3.0) score += 40.0
                else if (diff <= 8.0) score += 20.0 - diff
                else score -= Math.min(60.0, diff)
            }
            if (score > bestScore) {
                bestScore = score
                best = item
            }
        }
        return best
    }

    function resetLyrics() {
        root.abortLyricsRequest()
        root.lyricsState = "idle"
        root.lyricsTimed = false
        root.lyricsLines = []
    }

    function abortLyricsRequest() {
        root.lyricsRequestId++
        lyricsWatchdogTimer.stop()
        if (root.lyricsRequest) {
            try {
                root.lyricsRequest.abort()
            } catch (e) {}
            root.lyricsRequest = null
        }
        if (root.lyricsState === "loading")
            root.lyricsState = "idle"
    }

    function toggleLyrics() {
        if (!root.lyricsAvailable || !root.hasPlayer)
            return
        hoverOpenTimer.stop()
        hoverCloseTimer.stop()
        if (root.lyricsPinned) {
            root.lyricsPinned = false
            root.lyricsHovered = false
            root._suppressHoverUntilExit = true
            return
        }
        root.lyricsPinned = true
        root.lyricsHovered = false
        root._suppressHoverUntilExit = false
    }

    // Повторний пошук без кешу — для кнопки у вкладці «Медіаплеєр» та
    // кнопки «Спробувати ще» у самій панелі.
    function refreshLyrics() {
        if (!root.hasPlayer || root.isVideo || !Config.mediaPlayerLyricsEnabled)
            return
        root.lyricsState = "idle"
        root.lyricsTimed = false
        root.lyricsLines = []
        root.requestLyrics(true)
    }

    function requestLyrics(forceRefresh) {
        if (!root.hasPlayer)
            return
        root.abortLyricsRequest()
        var reqId = root.lyricsRequestId
        var p = root.player
        var meta = p ? (p.metadata || ({})) : ({})
        var url = String(meta["xesam:url"] || "")

        root.lyricsState = "loading"
        root.lyricsTimed = false
        root.lyricsLines = []
        lyricsWatchdogTimer.restart()

        DaemonService.request("media", "lyrics.get", {
            artist: root.trackArtist,
            title: root.trackTitle,
            album: root.trackAlbum,
            duration: root.trackLength,
            url: url,
            force: !!forceRefresh
        }, function(ok, data) {
            if (reqId !== root.lyricsRequestId)
                return
            lyricsWatchdogTimer.stop()
            if (!ok || !data) {
                root.lyricsState = "error"
                return
            }
            if (!data.found) {
                root.lyricsState = "unavailable"
                return
            }
            if (data.hasSynced && data.synced && data.synced.length > 0) {
                var lines = []
                for (var i = 0; i < data.synced.length; ++i) {
                    var item = data.synced[i]
                    lines.push({ time: Number(item.timeMs || 0) / 1000.0, text: String(item.text || "") })
                }
                root.lyricsTimed = true
                root.lyricsLines = lines
                root.lyricsState = "ready"
            } else if (data.plain && String(data.plain).trim().length > 0) {
                root.applyLyrics(String(data.plain))
            } else {
                root.lyricsState = "unavailable"
            }
        })
    }

    // 4-stage LRCLIB + lyrics.ovh fallback:
    //   stage 0: /api/get (exact artist, title, album, duration)
    //   stage 1: /api/search?track_name=<clean>&artist_name=<artist> (duration-scored, synced priority)
    //   stage 2: /api/search?q=<artist> <cleanTitle> (rescues JP/alt releases)
    //   stage 3: lyrics.ovh fallback
    function fetchNetworkLyrics(key, reqId, stage) {
        if (reqId !== root.lyricsRequestId || root.lyricKey() !== key)
            return
        var artist = root.hasPlayer ? String(root.player.trackArtist || "").trim() : ""
        if (artist.length === 0 && root.hasPlayer)
            artist = String(root.player.trackAlbumArtist || "").trim()
        var rawTitle = root.hasPlayer ? String(root.player.trackTitle || "").trim() : ""
        var cleanTitle = root.cleanMetaText(rawTitle)
        if (cleanTitle === "") cleanTitle = rawTitle
        var cleanAlbum = root.cleanMetaText(root.hasPlayer ? String(root.player.trackAlbum || "") : "")

        if (artist.length === 0 || rawTitle.length === 0) {
            lyricsWatchdogTimer.stop()
            root.lyricsState = "unavailable"
            return
        }

        if (stage >= 3) {
            root.fetchLyricsOvh(key, reqId)
            return
        }

        var url = ""
        if (stage === 0) {
            url = "https://lrclib.net/api/get?artist_name=" + encodeURIComponent(artist)
                + "&track_name=" + encodeURIComponent(rawTitle)
            if (cleanAlbum.length > 0)
                url += "&album_name=" + encodeURIComponent(cleanAlbum)
            if (root.trackLength > 0)
                url += "&duration=" + String(Math.round(root.trackLength))
        } else if (stage === 1) {
            url = "https://lrclib.net/api/search?track_name=" + encodeURIComponent(cleanTitle)
                + "&artist_name=" + encodeURIComponent(artist)
        } else {
            url = "https://lrclib.net/api/search?q=" + encodeURIComponent(artist + " " + cleanTitle)
        }

        var req = HttpClient.get(url, { timeout: 8 }, function(res) {
            if (root.lyricsRequest !== req || reqId !== root.lyricsRequestId)
                return
            root.lyricsRequest = null
            if (root.lyricKey() !== key)
                return

            if (res.ok && res.status === 200) {
                var data = null
                try {
                    data = JSON.parse(res.body)
                } catch (e) {
                    data = null
                }
                if (stage === 0) {
                    var synced0 = data ? String(data.syncedLyrics || "") : ""
                    var plain0 = data ? String(data.plainLyrics || "") : ""
                    if (synced0.length > 0) {
                        lyricsWatchdogTimer.stop()
                        root.applyLyrics(synced0)
                        return
                    }
                    if (plain0.length > 0) {
                        lyricsWatchdogTimer.stop()
                        root.applyLyrics(plain0)
                        return
                    }
                } else {
                    var best = root._pickBestLrclibCandidate(data, root.trackLength)
                    if (best) {
                        var s1 = String(best.syncedLyrics || "")
                        var p1 = String(best.plainLyrics || "")
                        lyricsWatchdogTimer.stop()
                        root.applyLyrics(s1.length > 0 ? s1 : p1)
                        return
                    }
                }
            }
            // Advance to next fallback stage
            root.fetchNetworkLyrics(key, reqId, stage + 1)
        })
        root.lyricsRequest = req
    }

    function fetchLyricsOvh(key, reqId) {
        if (!root.hasPlayer || reqId !== root.lyricsRequestId)
            return
        var artist = String(root.player.trackArtist || "").trim()
        if (artist.length === 0)
            artist = String(root.player.trackAlbumArtist || "").trim()
        var title = root.cleanMetaText(root.player.trackTitle)
        if (title.length === 0)
            title = String(root.player.trackTitle || "").trim()

        if (artist.length === 0 || title.length === 0) {
            lyricsWatchdogTimer.stop()
            root.lyricsState = "unavailable"
            return
        }

        var url = "https://api.lyrics.ovh/v1/"
            + encodeURIComponent(artist) + "/"
            + encodeURIComponent(title)

        var req = HttpClient.get(url, { timeout: 8 }, function(res) {
            if (root.lyricsRequest !== req || reqId !== root.lyricsRequestId)
                return
            root.lyricsRequest = null
            lyricsWatchdogTimer.stop()
            if (root.lyricKey() !== key)
                return

            if (res.ok && res.status === 200) {
                var data = null
                try {
                    data = JSON.parse(res.body)
                } catch (e) {
                    data = null
                }
                var text = data && String(data.lyrics || "")
                if (text.trim().length > 0)
                    root.applyLyrics(text)
                else
                    root.lyricsState = "unavailable"
            } else if (res.status === 404) {
                root.lyricsState = "unavailable"
            } else {
                root.lyricsState = "error"
            }
        })
        root.lyricsRequest = req
    }

    function parseLyrics(raw) {
        var text = String(raw || "")
        var rows = text.split(/\r?\n/)
        var out = []
        var timed = false
        var re = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g

        for (var i = 0; i < rows.length; ++i) {
            var line = rows[i]
            var times = []
            var m
            re.lastIndex = 0
            while ((m = re.exec(line)) !== null) {
                var min = parseInt(m[1], 10)
                var sec = parseInt(m[2], 10)
                var frac = m[3] || ""
                var ms = 0
                if (frac.length === 1)
                    ms = parseInt(frac, 10) * 100
                else if (frac.length === 2)
                    ms = parseInt(frac, 10) * 10
                else if (frac.length >= 3)
                    ms = parseInt(frac.slice(0, 3), 10)
                times.push(min * 60 + sec + ms / 1000)
            }

            if (times.length > 0) {
                timed = true
                var content = line.replace(re, "").trim()
                for (var j = 0; j < times.length; ++j)
                    out.push({ time: times[j], text: content })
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
            return { timed: true, lines: synced }
        }
        return { timed: false, lines: out }
    }

    function applyLyrics(raw) {
        var parsed = root.parseLyrics(raw)
        if (!parsed.lines || parsed.lines.length === 0) {
            root.lyricsState = "unavailable"
            return
        }
        root.lyricsTimed = parsed.timed
        root.lyricsLines = parsed.lines
        root.lyricsState = "ready"
    }

    FileView {
        id: localLyricsFile
        path: ""
        blockLoading: true
        printErrors: false
    }

    // ------------------------------------------------------------------
    // Інтерфейс
    // ------------------------------------------------------------------
    Rectangle {
        id: panel
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            ? "transparent" : Theme.glassPopupSolid
        border.color: Theme.glassBorder
        border.width: 1

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.glassPopupSolid
            radius: Theme.radiusXl
            clip: true
        }

        ThemeEffectOverlay {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, Theme.radiusXl - 1)
            maxParticles: 18
            showSnowmen: false
            visible: root.visible
            suspended: !root.visible || openAnim.running
        }

        MouseArea { anchors.fill: parent; onClicked: {} }

        opacity: 0
        scale: 0.97
        transformOrigin: PanelController.barEdge === "bottom" ? Item.Bottom
            : (PanelController.barEdge === "left" ? Item.Left
                : (PanelController.barEdge === "right" ? Item.Right : Item.Top))
        transform: Translate {
            id: panelTranslate
            y: -9999
        }

        ColumnLayout {
            id: contentCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 9

            // ---------- Шапка ----------
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: 12
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                   (root.playing ? 0.20 : 0.10) * Theme.glassOpacity)
                    border.color: root.playing ? Theme.glassBorderFocus : Theme.glassBorder
                    border.width: 1

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                    Text {
                        anchors.centerIn: parent
                        text: root.mediaIcon
                        color: root.playing ? Theme.accent : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 13

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        text: root.isVideo ? I18n.t("mediaplayerpanel.video_2") : I18n.t("mediaplayerpanel.music")
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 10
                        font.bold: true
                        font.letterSpacing: 1.2
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.appName
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 8
                        elide: Text.ElideRight
                        visible: text.length > 0
                    }
                }

                // MPRIS Cross-Player Switcher (тільки якщо >1 плеєра)
                Row {
                    visible: MediaService.players.length > 1
                    spacing: 4

                    Repeater {
                        model: MediaService.players
                        delegate: Rectangle {
                            id: mpSw
                            required property var modelData
                            readonly property bool selected: MediaService.activePlayerId === modelData.id
                            width: 22
                            height: 22
                            radius: 6
                            color: selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                : (mpSwMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface)
                            border.width: 1
                            border.color: selected ? Theme.accent : Theme.softBorder

                            Text {
                                anchors.centerIn: parent
                                text: mpSw.modelData.icon
                                color: mpSw.selected ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }

                            // 4px індикатор активного відтворення
                            Rectangle {
                                visible: mpSw.modelData.isPlaying
                                width: 4; height: 4; radius: 2
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.margins: 2
                                color: Theme.accentGreen
                            }

                            MouseArea {
                                id: mpSwMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: MediaService.selectPlayer(mpSw.modelData.id)
                            }

                            ToolTip.visible: mpSwMa.containsMouse
                            ToolTip.delay: 350
                            ToolTip.text: mpSw.modelData.title
                                ? (mpSw.modelData.identity + " · " + mpSw.modelData.title)
                                : mpSw.modelData.identity
                        }
                    }
                }

                Rectangle {
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: 12
                    color: closeMa.containsMouse
                        ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b,
                                  0.18 * Theme.glassOpacity) : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeMa.containsMouse ? Theme.accentRed : Theme.textMuted
                        font.pixelSize: 11

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    }

                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.closePanel()
                    }
                }
            }

            // ---------- Обкладинка / прев'ю + основна інформація ----------
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    implicitWidth: 84
                    implicitHeight: 84
                    radius: Theme.radiusMd
                    color: Theme.bgSurface
                    border.color: Theme.glassBorder
                    border.width: 1
                    clip: true

                    Image {
                        id: artImage
                        anchors.fill: parent
                        anchors.margins: 1
                        source: root.artUrl
                        sourceSize.width: 168
                        sourceSize.height: 168
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                        opacity: status === Image.Ready ? 1 : 0
                        onStatusChanged: {
                            if (status === Image.Error && String(source) !== "")
                                MediaService.reportArtError(source)
                        }

                        Behavior on opacity { NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: artImage.status !== Image.Ready
                        text: root.mediaIcon
                        color: root.playing ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 28

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 3

                    Text {
                        Layout.fillWidth: true
                        text: root.trackTitle
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 15
                        font.bold: true
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.trackArtist.length > 0
                        text: root.trackArtist
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.trackAlbum.length > 0
                        text: root.trackAlbum
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.isVideo && root.appName.length > 0
                        text: I18n.t("mediaplayerpanel.player_value", { player: root.appName })
                        color: Theme.textSub
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }
                }
            }

            // ---------- Прогрес + час ----------
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                visible: root.progressAvailable

                SeekBar {
                    id: mainSeekBar
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    external: root.trackPosition
                    total: root.trackLength
                    canSeek: root.hasPlayer && root.player.canSeek && (!root.isVideo || root.player.canControl)
                    onSeeked: value => root.seekTo(value)
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        text: root.timeText(mainSeekBar.displayPosition)
                        color: mainSeekBar.isScrubbing ? Theme.accent : Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: root.timeText(root.trackLength)
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                    }
                }
            }

            // ---------- GPU Аудіо-візуалізатор (активний лише при відкритому попапі й відтворенні) ----------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 32
                visible: Config.mediaPlayerVisualizerEnabled && root.hasPlayer
                radius: Theme.radiusSm
                color: Qt.rgba(0, 0, 0, Theme.isLightTheme ? 0.06 : 0.22)
                border.color: Theme.glassBorder
                border.width: 1
                clip: true

                Loader {
                    anchors.fill: parent
                    anchors.margins: 4
                    active: root.visible
                        && Config.mediaPlayerVisualizerEnabled
                        && root.playing
                        && !EffectGovernor.paused
                    sourceComponent: Component {
                        AudioVisualizer {
                            barCount: 32
                            running: true
                            styleMode: Config.mediaPlayerVisualizerStyle
                            primaryColor: Theme.accent
                            secondaryColor: Theme.accentSecondary
                        }
                    }
                }
            }

            // ---------- Транспорт ----------
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 42
                spacing: 6

                Item { Layout.fillWidth: true }

                IconButton {
                    icon: root.loopIcon
                    active: root.loopActive
                    iconSize: 15
                    visible: root.showLoop
                    onClicked: root.cycleLoop()
                }

                IconButton {
                    icon: "󰒮"
                    iconSize: 17
                    usable: root.hasPlayer && root.player.canGoPrevious
                    onClicked: if (root.hasPlayer && root.player.canGoPrevious) root.player.previous()
                }

                Rectangle {
                    Layout.preferredWidth: 40
                    Layout.preferredHeight: 40
                    radius: 20

                    color: !root.canToggle ? Theme.bgSurface
                        : (playMa.containsMouse ? Theme.accentHover : Theme.accent)
                    opacity: root.canToggle ? 1 : 0.35
                    scale: playMa.pressed && root.canToggle ? 0.9
                        : (playMa.containsMouse && root.canToggle ? 1.06 : 1.0)

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
                    Behavior on scale {
                        NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring; easing.overshoot: 1.1 }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: root.playing ? "󰏤" : "󰐊"
                        color: Theme.textDark
                        font.family: Theme.fontMono
                        font.pixelSize: 19

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    }

                    MouseArea {
                        id: playMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: root.canToggle ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.togglePlayback()
                    }
                }

                IconButton {
                    icon: "󰒭"
                    iconSize: 17
                    usable: root.hasPlayer && root.player.canGoNext
                    onClicked: if (root.hasPlayer && root.player.canGoNext) root.player.next()
                }

                IconButton {
                    icon: "󰒝"
                    active: root.shuffleActive
                    iconSize: 15
                    visible: root.showShuffle
                    onClicked: root.toggleShuffle()
                }

                Item { Layout.fillWidth: true }
            }



            // ---------- Ультра-мінімалістична шторка Lyrics (стрілочка + Hover-to-open / Click-to-pin) ----------
            Item {
                id: lyricsDrawerZone
                Layout.fillWidth: true
                property real drawerHeight: root.lyricsExpanded ? root.drawerTargetHeight : 0
                Behavior on drawerHeight {
                    enabled: Theme.animEnabled
                    NumberAnimation { duration: Theme.animDurFor("popup", 180); easing.type: Theme.easingStandard }
                }
                Layout.preferredHeight: visible
                    ? (lyricsArrowBar.height + (drawerHeight > 0.5 ? (6 + drawerHeight) : 0))
                    : 0
                visible: root.lyricsAvailable

                HoverHandler {
                    id: lyricsZoneHover
                    enabled: root.visible && root.lyricsAvailable
                    onHoveredChanged: {
                        if (hovered) {
                            hoverCloseTimer.stop()
                            if (!root.lyricsPinned && !root.lyricsHovered && !root._suppressHoverUntilExit)
                                hoverOpenTimer.restart()
                        } else {
                            hoverOpenTimer.stop()
                            root._suppressHoverUntilExit = false
                            if (!root.lyricsPinned && root.lyricsHovered)
                                hoverCloseTimer.restart()
                        }
                    }
                }

                // Компактна зона-стрілочка (22 px, прозора без рамки, м'який hover)
                Rectangle {
                    id: lyricsArrowBar
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: 22
                    radius: Theme.radiusSm
                    color: (lyricsMa.containsMouse || lyricsZoneHover.hovered)
                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06)
                        : "transparent"

                    Behavior on color { enabled: Theme.animEnabled; ColorAnimation { duration: Theme.animFast } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: "󰅀"
                            color: root.lyricsPinned
                                ? Theme.accent
                                : (root.lyricsExpanded || lyricsZoneHover.hovered ? Theme.text : Theme.textMuted)
                            font.family: Theme.iconFont
                            font.pixelSize: 14
                            rotation: root.lyricsExpanded ? 180 : 0
                            anchors.verticalCenter: parent.verticalCenter

                            Behavior on rotation {
                                enabled: Theme.animEnabled
                                NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
                            }
                            Behavior on color { enabled: Theme.animEnabled; ColorAnimation { duration: Theme.animFast } }
                        }

                        // Крихітний акцентний індикатор фіксації (5×5 px), коли закріплено кліком
                        Rectangle {
                            visible: root.lyricsPinned
                            width: 5
                            height: 5
                            radius: 2.5
                            color: Theme.accent
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    MouseArea {
                        id: lyricsMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleLyrics()
                    }
                }

                // Висувний контейнер тексту (завжди керується drawerHeight без дедлоку visible/height)
                Rectangle {
                    id: lyricsBox
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: lyricsArrowBar.bottom
                    anchors.topMargin: 6
                    height: lyricsDrawerZone.drawerHeight
                    visible: lyricsDrawerZone.drawerHeight > 0.5 || root.lyricsExpanded
                    opacity: root.drawerTargetHeight > 0
                        ? Math.min(1.0, lyricsDrawerZone.drawerHeight / root.drawerTargetHeight)
                        : 0.0
                    radius: Theme.radiusMd
                    color: root.cfgLyricsBoxColor
                    border.color: root.cfgLyricsBgOpacity > 0.01 ? Theme.glassBorder : "transparent"
                    border.width: 1
                    clip: true

                    Loader {
                        anchors.fill: parent
                        active: root.lyricsExpanded || lyricsDrawerZone.drawerHeight > 1
                        sourceComponent: Component {
                            Item {
                                anchors.fill: parent

                                // Стани без готового тексту (завантаження / не знайдено / помилка)
                                ColumnLayout {
                                    anchors.centerIn: parent
                                    width: parent.width - 24
                                    spacing: 6
                                    visible: root.lyricsState !== "ready"

                                    Text {
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignHCenter
                                        text: root.lyricsMessage
                                        color: root.lyricsState === "error" ? Theme.accentRed : Theme.textSub
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 11
                                        wrapMode: Text.WordWrap
                                    }

                                    Rectangle {
                                        Layout.alignment: Qt.AlignHCenter
                                        implicitWidth: 108
                                        implicitHeight: 26
                                        radius: 8
                                        visible: root.lyricsActionVisible
                                        color: retryMa.containsMouse ? Theme.glassCardHover : Theme.bgSurface
                                        border.color: retryMa.containsMouse ? Theme.glassBorderFocus : Theme.glassBorder
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: root.lyricsActionText
                                            color: retryMa.containsMouse ? Theme.accent : Theme.textSub
                                            font.family: Theme.fontFamily
                                            font.pixelSize: 10
                                            font.weight: Theme.fontWeightBold
                                        }

                                        MouseArea {
                                            id: retryMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.refreshLyrics()
                                        }
                                    }
                                }

                                // Синхронізований LRC: 5 рядків навколо поточної позиції
                                Column {
                                    anchors.centerIn: parent
                                    width: parent.width - 16
                                    visible: root.lyricsState === "ready" && root.lyricsTimed
                                    spacing: Math.max(2, Math.round((root.cfgLyricsLineSpacing - 1.0) * 10))

                                    Repeater {
                                        model: 5

                                        Text {
                                            required property int index
                                            readonly property int slot: index - 2
                                            readonly property bool current: root.activeLyricIndex >= 0 && slot === 0

                                            width: parent.width
                                            height: Math.round(root.cfgLyricsFontSize * 1.8)
                                            text: root.lyricWindowLine(slot)
                                            color: current ? root.cfgLyricsActive : root.cfgLyricsText
                                            font.family: Theme.fontFamily
                                            font.pixelSize: current
                                                ? root.cfgLyricsFontSize
                                                : Math.max(9, root.cfgLyricsFontSize - 1)
                                            font.weight: current ? Theme.fontWeightBold : Theme.fontWeightRegular
                                            horizontalAlignment: root.cfgLyricsAlignLeft
                                                ? Text.AlignLeft : Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                            elide: Text.ElideRight
                                            opacity: text.length > 0
                                                ? (current ? 1 : (Math.abs(slot) === 1 ? 0.75 : 0.48)) : 0

                                            Behavior on color { enabled: Theme.animEnabled; ColorAnimation { duration: Theme.animFast } }
                                        }
                                    }
                                }

                                // Звичайний текст без часових міток (скрол коліщатком не закриває шторку)
                                Flickable {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    visible: root.lyricsState === "ready" && !root.lyricsTimed
                                    contentWidth: width
                                    contentHeight: plainText.implicitHeight
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    flickableDirection: Flickable.VerticalFlick
                                    interactive: contentHeight > height

                                    Text {
                                        id: plainText
                                        width: parent.width
                                        text: root.plainLyricsText
                                        color: root.cfgLyricsText
                                        font.family: Theme.fontFamily
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: root.cfgLyricsFontSize
                                        lineHeight: root.cfgLyricsLineSpacing
                                        horizontalAlignment: root.cfgLyricsAlignLeft
                                            ? Text.AlignLeft : Text.AlignHCenter
                                        wrapMode: Text.WordWrap
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ================= ЛОКАЛЬНІ КОМПОНЕНТИ =================

    // Кругла кнопка з іконкою: hover/press/active — як в Island/IconBtn.
    component IconButton: Rectangle {
        id: ib

        property string icon
        property int iconSize: 15
        property bool active: false
        property bool usable: true

        signal clicked()

        implicitWidth: 28
        implicitHeight: 28
        radius: width / 2

        color: ib.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                      0.16 * Theme.glassOpacity)
            : (ibMa.containsMouse && ib.usable ? Theme.glassCardHover : "transparent")
        border.width: ib.active ? 1 : 0
        border.color: ib.active ? Theme.glassBorderFocus : "transparent"
        opacity: ib.usable ? 1 : 0.32
        scale: ibMa.pressed && ib.usable ? 0.9
            : (ibMa.containsMouse && ib.usable ? 1.06 : 1.0)

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
        Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
        Behavior on scale {
            NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring; easing.overshoot: 1.1 }
        }

        Text {
            anchors.centerIn: parent
            text: ib.icon
            color: ib.active ? Theme.accent : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: ib.iconSize

            Behavior on color { ColorAnimation { duration: Theme.animFast } }
        }

        MouseArea {
            id: ibMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: ib.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (ib.usable) ib.clicked()
        }
    }

    // Надійна полоса перемотки: 0 спаму під час перетягування, 1 seek на release,
    // висока 22 px hit-область, скрол коліщатком (±5 с з debounce 120 мс).
    component SeekBar: Item {
        id: sb

        property real external: 0
        property real total: 1
        property bool canSeek: true
        property bool isScrubbing: false
        property real scrubPosition: 0
        readonly property real displayPosition: sb.isScrubbing
            ? sb.scrubPosition
            : Math.max(0, Math.min(Math.max(1, sb.total), sb.external))
        readonly property real ratio: sb.total > 0
            ? Math.max(0, Math.min(1, sb.displayPosition / sb.total)) : 0

        signal seeked(real value)

        implicitHeight: 22
        height: 22

        property real _wheelTarget: -1
        Timer {
            id: wheelSeekTimer
            interval: 120
            repeat: false
            onTriggered: {
                if (sb._wheelTarget >= 0) {
                    var t = sb._wheelTarget
                    sb._wheelTarget = -1
                    sb.isScrubbing = false
                    sb.seeked(t)
                }
            }
        }

        onVisibleChanged: {
            if (!visible) {
                wheelSeekTimer.stop()
                sb._wheelTarget = -1
                sb.isScrubbing = false
            }
        }

        function _posFromX(mx) {
            var w = Math.max(1, sb.width)
            var frac = Math.max(0, Math.min(1, mx / w))
            var maxTarget = sb.total > 0.5 ? (sb.total - 0.5) : sb.total
            return frac * Math.max(0, maxTarget)
        }

        // Visual track (6 px) centered inside 22 px hit area
        Rectangle {
            id: trackBg
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: sb.isScrubbing || sbMa.containsMouse ? 7 : 5
            radius: height / 2
            color: Theme.bgSurface
            border.color: Theme.glassBorder
            border.width: 1

            Behavior on height {
                enabled: Theme.animEnabled
                NumberAnimation { duration: Theme.animFast }
            }

            Rectangle {
                width: Math.min(parent.width, sb.ratio * parent.width)
                height: parent.height
                radius: height / 2
                color: sb.isScrubbing ? Theme.accentHover : Theme.accent

                Behavior on color { enabled: Theme.animEnabled; ColorAnimation { duration: Theme.animFast } }
            }
        }

        // Handle dot (scales smoothly on hover / drag)
        Rectangle {
            readonly property real handleSize: sb.isScrubbing ? 15 : (sbMa.containsMouse ? 13 : 10)
            width: handleSize
            height: handleSize
            radius: handleSize / 2
            x: Math.max(0, Math.min(sb.width - width, sb.ratio * sb.width - width / 2))
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.accent
            border.color: Theme.accentHover
            border.width: 2

            Behavior on width { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animFast } }
            Behavior on height { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animFast } }
        }

        MouseArea {
            id: sbMa
            anchors.fill: parent
            enabled: sb.canSeek
            hoverEnabled: true
            preventStealing: true
            cursorShape: sb.canSeek ? Qt.PointingHandCursor : Qt.ArrowCursor

            onPressed: function(mouse) {
                wheelSeekTimer.stop()
                sb._wheelTarget = -1
                sb.isScrubbing = true
                sb.scrubPosition = sb._posFromX(mouse.x)
            }
            onPositionChanged: function(mouse) {
                if (sb.isScrubbing)
                    sb.scrubPosition = sb._posFromX(mouse.x)
            }
            onReleased: function(mouse) {
                if (!sb.isScrubbing)
                    return
                var target = sb._posFromX(mouse.x)
                sb.scrubPosition = target
                sb.isScrubbing = false
                sb.seeked(target)
            }
            onCanceled: {
                sb.isScrubbing = false
            }
            onWheel: function(wheel) {
                if (!sb.canSeek || sb.total <= 0)
                    return
                var base = sb._wheelTarget >= 0 ? sb._wheelTarget : sb.displayPosition
                var delta = wheel.angleDelta.y > 0 ? 5.0 : -5.0
                var maxT = sb.total > 0.5 ? (sb.total - 0.5) : sb.total
                sb._wheelTarget = Math.max(0, Math.min(maxT, base + delta))
                sb.scrubPosition = sb._wheelTarget
                sb.isScrubbing = true
                wheelSeekTimer.restart()
                wheel.accepted = true
            }
        }
    }
}
