import QtQuick
import ".."
import "../.."

// ============================================================================
// Desktop Lyrics Widget 2.0 — самостійний віджет із шістьма візуальними
// стилями. Дані бере зі спільного LyricsService (MPRIS через MediaService,
// кеш, парсер LRC), аудіовізуалізацію — зі спільного CavaService.
// ============================================================================
Item {
    id: root

    property string instanceId: ""
    property var settings: ({})
    property bool previewMode: false
    signal settingChanged(string key, var value)

    // --- Налаштування (з валідацією та безпечними дефолтами) ---
    readonly property var settingsMap: (root.settings && typeof root.settings === "object")
                                       ? root.settings : ({})
    readonly property var styleIds: ["minimal", "karaoke", "immersive", "classic", "wave", "bigtype"]
    readonly property var alignIds: ["left", "center", "right"]
    readonly property var syncModeIds: ["auto", "synced", "plain"]

    readonly property string styleKey: root.choiceSetting("style", root.styleIds, "minimal")
    readonly property string fontFamily: {
        var f = root.settingsMap.fontFamily
        if (typeof f === "string" && f.trim().length > 0)
            return f.trim()
        return Theme.fontUi
    }
    readonly property real baseFontSize: root.numberSetting("fontSize", 18, 10, 48)
    readonly property color textColor: root.parseColor(root.settingsMap.textColor, Theme.text)
    readonly property color activeColor: root.parseColor(root.settingsMap.activeColor, Theme.accent)
    readonly property real bgOpacity: root.numberSetting("bgOpacity", 0.72, 0, 1)
    readonly property real radiusPx: root.numberSetting("radius", 18, 0, 40)
    readonly property int visibleLines: Math.round(root.numberSetting("visibleLines", 5, 1, 12))
    readonly property string alignMode: root.choiceSetting("align", root.alignIds, "center")
    readonly property bool alignLeft: root.alignMode === "left"
    readonly property int textAlign: root.alignMode === "left"
                                   ? Text.AlignLeft
                                   : (root.alignMode === "right" ? Text.AlignRight : Text.AlignHCenter)
    readonly property real animationSpeed: root.numberSetting("animationSpeed", 1.0, 0.25, 3.0)
    readonly property bool animationsEnabled: Theme.animEnabled && root.animationSpeed > 0
    readonly property bool showCover: root.boolSetting("showCover", true)
    readonly property bool showTitle: root.boolSetting("showTitle", true)
    readonly property bool showArtist: root.boolSetting("showArtist", true)
    readonly property bool autoScroll: root.boolSetting("autoScroll", true)
    readonly property string syncMode: root.choiceSetting("syncMode", root.syncModeIds, "auto")

    // --- Дані треку (спільний LyricsService / MediaService) ---
    readonly property string title: LyricsService.displayTitle
    readonly property string artist: LyricsService.displayArtist
    readonly property string artUrl: LyricsService.trackArtUrl
    readonly property bool hasCover: root.artUrl.length > 0
    readonly property string trackKey: LyricsService.trackKey
    readonly property bool playing: LyricsService.playing
    readonly property real trackLength: LyricsService.trackLength
    readonly property real position: LyricsService.position
    readonly property real trackProgress: LyricsService.progress

    // --- Стан тексту ---
    readonly property string phase: {
        if (!MediaService.hasPlayer)
            return "waiting"
        if (MediaService.mediaType === "video")
            return "video"
        var st = LyricsService.state
        if (st === "ready")
            return "ready"
        if (st === "unavailable")
            return "unavailable"
        if (st === "error")
            return "error"
        if (LyricsService.hasTrack)
            return "loading"
        return "waiting"
    }

    readonly property var lines: LyricsService.lines
    readonly property int lineCount: root.lines && root.lines.length !== undefined
                                     ? root.lines.length : 0
    readonly property bool useSynced: root.lineCount > 0 && LyricsService.timed === true
                                      && root.syncMode !== "plain"
    readonly property string plainText: {
        if (!root.lines || root.lines.length === 0)
            return ""
        var out = []
        for (var i = 0; i < root.lines.length; ++i) {
            var item = root.lines[i]
            if (item && item.text !== undefined)
                out.push(String(item.text))
        }
        return out.join("\n")
    }

    readonly property int activeIndex: {
        if (!root.useSynced || root.lineCount === 0)
            return -1
        return LyricsService.activeIndex
    }

    readonly property int activeWordIndex: {
        if (!root.useSynced || root.activeIndex < 0 || root.activeIndex >= root.lineCount)
            return -1
        var line = root.lines[root.activeIndex]
        var words = line && line.words ? line.words : null
        if (!words || words.length === 0)
            return -1
        var pos = root.position + 0.05
        var idx = -1
        for (var i = 0; i < words.length; ++i) {
            var t = Number(words[i].time)
            if (isFinite(t) && t <= pos)
                idx = i
        }
        return idx
    }

    readonly property bool currentLineHasWords: {
        if (root.activeIndex < 0 || root.activeIndex >= root.lineCount)
            return false
        var line = root.lines[root.activeIndex]
        return !!(line && line.words && line.words.length > 0)
    }

    readonly property string currentLineText: {
        if (root.activeIndex < 0 || root.activeIndex >= root.lineCount)
            return ""
        var line = root.lines[root.activeIndex]
        return line && line.text !== undefined ? String(line.text) : ""
    }
    readonly property string prevLineText: {
        if (root.activeIndex <= 0 || root.activeIndex - 1 >= root.lineCount)
            return ""
        var line = root.lines[root.activeIndex - 1]
        return line && line.text !== undefined ? String(line.text) : ""
    }
    readonly property string nextLineText: {
        if (root.activeIndex < 0 || root.activeIndex + 1 >= root.lineCount)
            return ""
        var line = root.lines[root.activeIndex + 1]
        return line && line.text !== undefined ? String(line.text) : ""
    }

    // --- Допоміжні функції для стилів ---
    function withAlpha(c, a) {
        var col = Qt.color(c)
        var alpha = Number(a)
        if (!isFinite(alpha))
            alpha = 1
        alpha = Math.max(0, Math.min(1, alpha))
        return Qt.rgba(col.r, col.g, col.b, alpha)
    }

    function colorCss(c) {
        var col = Qt.color(c)
        return "rgba(" + Math.round(col.r * 255) + ","
                + Math.round(col.g * 255) + ","
                + Math.round(col.b * 255) + ","
                + Math.round(col.a * 1000) / 1000 + ")"
    }

    function animDuration(ms) {
        if (!root.animationsEnabled)
            return 0
        var base = Number(ms)
        if (!isFinite(base) || base <= 0)
            return 0
        return Math.max(0, Math.min(3000, Math.round(base / root.animationSpeed)))
    }

    function retry() {
        LyricsService.retry()
    }

    function openManualSearch() {
        controlOverlay.openPicker(true)
    }

    function parseColor(value, fallback) {
        if (value === undefined || value === null)
            return fallback
        var s = String(value).trim()
        if (/^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$/.test(s))
            return Qt.color(s)
        return fallback
    }

    function choiceSetting(key, options, fallback) {
        var v = root.settingsMap ? String(root.settingsMap[key] || "") : ""
        return options.indexOf(v) >= 0 ? v : fallback
    }

    function boolSetting(key, fallback) {
        var v = root.settingsMap ? root.settingsMap[key] : undefined
        if (v === true || v === "true")
            return true
        if (v === false || v === "false")
            return false
        return fallback
    }

    function numberSetting(key, fallback, min, max) {
        var raw = root.settingsMap ? root.settingsMap[key] : undefined
        if (raw === undefined || raw === null || raw === "" || typeof raw === "boolean")
            return fallback
        var n = Number(raw)
        if (!isFinite(n))
            return fallback
        return Math.max(min, Math.min(max, n))
    }

    function styleComponentFor(key) {
        switch (key) {
        case "karaoke": return karaokeComponent
        case "immersive": return immersiveComponent
        case "classic": return classicComponent
        case "wave": return waveComponent
        case "bigtype": return bigTypeComponent
        default: return minimalComponent
        }
    }

    // --- Підписка на спільний сервіс лише поки віджет видимий ---
    property bool _acquired: false
    function _syncSubscription() {
        var want = !root.previewMode && root.visible
        if (want && !root._acquired) {
            root._acquired = true
            LyricsService.acquire()
        } else if (!want && root._acquired) {
            root._acquired = false
            LyricsService.release()
        }
    }
    onVisibleChanged: root._syncSubscription()
    Component.onCompleted: root._syncSubscription()
    Component.onDestruction: {
        if (root._acquired) {
            root._acquired = false
            LyricsService.release()
        }
    }

    HoverHandler {
        id: widgetHover
        enabled: !root.previewMode
    }

    Loader {
        id: styleLoader
        anchors.fill: parent
        visible: !controlOverlay.expandedTranscript && !controlOverlay.pickerOpen
        sourceComponent: root.styleComponentFor(root.styleKey)
        onLoaded: if (item)
                      item.host = root
    }

    LyricsControlOverlay {
        id: controlOverlay
        anchors.fill: parent
        visible: !root.previewMode
        parentHovered: widgetHover.hovered
        compactMode: root.width < 340 || root.height < 210
        activeColor: root.activeColor
        textColor: root.textColor
        fontFamily: root.fontFamily
        baseFontSize: Math.round(root.baseFontSize)
    }

    Component { id: minimalComponent; MinimalStyle { } }
    Component { id: karaokeComponent; KaraokeStyle { } }
    Component { id: immersiveComponent; ImmersiveStyle { } }
    Component { id: classicComponent; ClassicScrollStyle { } }
    Component { id: waveComponent; WaveStyle { } }
    Component { id: bigTypeComponent; BigTypeStyle { } }
}
