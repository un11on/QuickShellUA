pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// WallpaperPaletteService — native Rust `qsua palette` & `qsua wallpaper-luma`
// bridge for QuickShellUA:
//   1. Extracts 4 harmonious OKLab/OKLCH palettes (calm, vibrant, monochrome,
//      contrast) on demand with per-wallpaper caching, optional Kitty & GTK
//      include-file sync (strictly opt-in, never modifies user's main configs).
//   2. Computes single-pass WCAG relative luminance for 5 edge strips (top,
//      bottom, left, right, dock) once per wallpaper change and drives adaptive
//      auto-contrast for translucent TopBar and AppDock (`opacity < 0.85`).
//
// Zero idle CPU/GPU: no background timers, no polling; strictly event-driven.
// ============================================================================
QtObject {
    id: root

    // ---- 4-harmony preview state ----
    property var harmonies: ({})
    property string previewPath: ""
    property bool extracting: false
    property bool applying: false
    property string lastError: ""
    property var lastSynced: []

    // ---- 5-region wallpaper relative luminance (0.0..1.0) ----
    property bool lumaReady: false
    property string lumaPath: ""
    property real lumaTop: 0.2
    property real lumaBottom: 0.2
    property real lumaLeft: 0.2
    property real lumaRight: 0.2
    property real lumaDock: 0.2

    // ---- Internal caches & startup guard ----
    property var _previewCache: ({})
    property var _lumaCache: ({})
    property bool _bootLumaDone: false
    property string _lastAutoPath: ""

    property string _previewBuf: ""
    property string _previewReqPath: ""
    property string _previewReqKey: ""
    property string _applyBuf: ""
    property string _lumaBuf: ""
    property string _lumaReqPath: ""

    readonly property string qsuaBin: Paths.qsuaBin
    readonly property string activeWallpaperPath: {
        var cur = String(WallpaperService.currentPath || "").trim()
        if (cur.length > 0)
            return cur
        return String(Config.wallpaperCurrentPath || "").trim()
    }

    // ---- Reactive luma for current TopBar edge & AppDock ----
    readonly property real barLuma: {
        var pos = PanelController.panelPosition
        if (pos === "bottom") return root.lumaBottom
        if (pos === "left")   return root.lumaLeft
        if (pos === "right")  return root.lumaRight
        return root.lumaTop
    }
    readonly property real dockLuma: root.lumaDock

    // Auto-contrast engages ONLY when enabled AND panel is translucent (opacity < 0.85).
    // When opacity >= 0.85, the chosen theme is left 100% untouched.
    readonly property bool barAutoContrastActive: Config.panelAutoContrast
        && Theme.glassOpacity < 0.85
        && root.lumaReady
    readonly property bool dockAutoContrastActive: Config.panelAutoContrast
        && Theme.glassOpacity < 0.85
        && root.lumaReady

    readonly property bool barWallpaperLight: root.barLuma > 0.58
    readonly property bool dockWallpaperLight: root.dockLuma > 0.58

    // Switch ink/glass polarity on ultra-translucent panels (< 0.55) to stay >= WCAG AA,
    // or softly reinforce the theme scrim on mid-translucent panels (0.55..0.85).
    readonly property bool barUseLightScrim: root.barAutoContrastActive
        && root.barWallpaperLight
        && (Theme.isLightTheme || Theme.glassOpacity < 0.55)
    readonly property bool barUseDarkScrim: root.barAutoContrastActive
        && !root.barUseLightScrim

    readonly property color barSurfaceColor: {
        if (!root.barAutoContrastActive)
            return Theme.glassBg
        var op = Theme.glassOpacity
        if (root.barUseLightScrim) {
            var la = Math.min(0.84, Math.max(0.56, op + 0.14))
            return Qt.rgba(0.965, 0.972, 0.992, la)
        }
        if (root.barWallpaperLight) {
            // Mid-translucent dark bar on bright wallpaper: softly reinforce dark backing
            var da = Math.min(0.86, Math.max(0.72, op + 0.18))
            return Qt.rgba(Theme.mixBgSurfLight.r, Theme.mixBgSurfLight.g, Theme.mixBgSurfLight.b, da)
        }
        if (Theme.isLightTheme && op < 0.55) {
            // Ultra-translucent light theme on dark wallpaper: switch to smoked dark glass
            var sa = Math.min(0.82, Math.max(0.58, op + 0.14))
            return Qt.rgba(0.075, 0.082, 0.125, sa)
        }
        var na = Math.min(0.84, Math.max(op, 0.44))
        return Qt.rgba(Theme.mixBgSurfLight.r, Theme.mixBgSurfLight.g, Theme.mixBgSurfLight.b, na)
    }

    readonly property color barBorderColor: {
        if (!root.barAutoContrastActive)
            return Theme.glassBorder
        if (root.barUseLightScrim)
            return Qt.rgba(0.08, 0.10, 0.16, 0.22)
        if (root.barWallpaperLight)
            return Qt.rgba(0.06, 0.07, 0.11, 0.36)
        return Qt.rgba(1.0, 1.0, 1.0, 0.18)
    }

    readonly property color barTextColor: {
        if (!root.barAutoContrastActive)
            return Theme.text
        if (root.barUseLightScrim)
            return "#141622"
        if (!root.barWallpaperLight && Theme.isLightTheme && Theme.glassOpacity < 0.55)
            return "#edf1fa"
        return Theme.text
    }

    readonly property color barSubTextColor: {
        if (!root.barAutoContrastActive)
            return Theme.textSub
        if (root.barUseLightScrim)
            return "#383d52"
        if (!root.barWallpaperLight && Theme.isLightTheme && Theme.glassOpacity < 0.55)
            return "#bcc4d9"
        return Theme.textSub
    }

    readonly property color barMutedTextColor: {
        if (!root.barAutoContrastActive)
            return Theme.textMuted
        if (root.barUseLightScrim)
            return "#555c74"
        if (!root.barWallpaperLight && Theme.isLightTheme && Theme.glassOpacity < 0.55)
            return "#949db8"
        return Theme.textMuted
    }

    // ---- Dock adaptive contrast tokens ----
    readonly property bool dockUseLightScrim: root.dockAutoContrastActive
        && root.dockWallpaperLight
        && (Theme.isLightTheme || Theme.glassOpacity < 0.55)

    readonly property color dockSurfaceColor: {
        if (!root.dockAutoContrastActive)
            return Theme.glassPopupSolid
        var op = Theme.glassOpacity
        if (root.dockUseLightScrim) {
            var la = Math.min(0.86, Math.max(0.58, op + 0.16))
            return Qt.rgba(0.965, 0.972, 0.992, la)
        }
        if (root.dockWallpaperLight) {
            var da = Math.min(0.88, Math.max(0.74, op + 0.20))
            return Qt.rgba(Theme.mixBgSurfMid.r, Theme.mixBgSurfMid.g, Theme.mixBgSurfMid.b, da)
        }
        if (Theme.isLightTheme && op < 0.55) {
            var sa = Math.min(0.84, Math.max(0.60, op + 0.16))
            return Qt.rgba(0.075, 0.082, 0.125, sa)
        }
        var na = Math.min(0.85, Math.max(op, 0.46))
        return Qt.rgba(Theme.mixBgSurfMid.r, Theme.mixBgSurfMid.g, Theme.mixBgSurfMid.b, na)
    }

    readonly property color dockBorderColor: {
        if (!root.dockAutoContrastActive)
            return Theme.glassBorder
        if (root.dockUseLightScrim)
            return Qt.rgba(0.08, 0.10, 0.16, 0.22)
        if (root.dockWallpaperLight)
            return Qt.rgba(0.06, 0.07, 0.11, 0.38)
        return Qt.rgba(1.0, 1.0, 1.0, 0.20)
    }

    readonly property color dockTextColor: {
        if (!root.dockAutoContrastActive)
            return Theme.text
        if (root.dockUseLightScrim)
            return "#141622"
        if (!root.dockWallpaperLight && Theme.isLightTheme && Theme.glassOpacity < 0.55)
            return "#edf1fa"
        return Theme.text
    }

    // ---- Extract all 4 harmonies for live UI preview (cached per path + mode) ----
    function extractAndPreview(wallpaperPath, forceRefresh) {
        var wp = String(wallpaperPath || root.activeWallpaperPath || "").trim()
        if (wp.length === 0)
            return false
        var mode = Theme.isLightTheme ? "light" : "dark"
        var key = wp + "|" + mode
        if (!forceRefresh && root._previewCache[key]) {
            root.harmonies = root._previewCache[key]
            root.previewPath = wp
            root.lastError = ""
            return true
        }
        if (previewProc.running)
            return false
        root.extracting = true
        root.lastError = ""
        root._previewBuf = ""
        root._previewReqPath = wp
        root._previewReqKey = key
        previewProc.command = [root.qsuaBin, "palette", wp, "--harmony", "all", "--mode", mode, "--json"]
        previewProc.running = true
        return true
    }

    function _applyTokensToTheme(pal) {
        if (!pal || !pal.ok)
            return
        var bg = String(pal.bg || pal.background || "")
        var surf = String(pal.surface || "")
        var acc = String(pal.accent || "")
        if (bg === "" || surf === "" || acc === "")
            return
        Config.setProp("Theme.background", bg)
        Config.setProp("Theme.surface", surf)
        Config.setProp("Theme.accent", acc)
        Config.setProp("Theme.secondaryAccent", String(pal.accentSoft || pal.secondaryAccent || acc))
        Config.setProp("Theme.text", String(pal.text || "#cdd6f4"))
        Config.setProp("Theme.secondaryText", String(pal.subtext || pal.secondaryText || "#a6adc8"))
        Config.setProp("Theme.border", String(pal.border || "#45475a"))
        if (pal.success) Config.setProp("Theme.success", String(pal.success))
        if (pal.warning) Config.setProp("Theme.warning", String(pal.warning))
        if (pal.error)   Config.setProp("Theme.error", String(pal.error))
        if (String(pal.harmony) === "vibrant" && pal.gradient1 && pal.gradient2) {
            Config.setProp("Theme.gradientColor1", String(pal.gradient1))
            Config.setProp("Theme.gradientColor2", String(pal.gradient2))
        }
        Config.setProp("Theme.activeTheme", "")
    }

    // ---- Apply chosen harmony to QuickShellUA (+ optional Kitty/GTK include files) ----
    function applyHarmony(harmonyName, wallpaperPath) {
        var h = String(harmonyName || Config.paletteHarmony || "calm").trim().toLowerCase()
        if (h !== "calm" && h !== "vibrant" && h !== "monochrome" && h !== "contrast")
            h = "calm"
        Config.setProp("Palette.harmony", h)

        var wp = String(wallpaperPath || root.activeWallpaperPath || "").trim()
        if (wp.length === 0)
            return false

        // Immediate UI responsiveness if cached preview is already available
        if (root.previewPath === wp && root.harmonies && root.harmonies[h]) {
            root._applyTokensToTheme(root.harmonies[h])
        }

        if (applyProc.running)
            return false

        var mode = Theme.isLightTheme ? "light" : "dark"
        var cmd = [root.qsuaBin, "palette", wp, "--harmony", h, "--mode", mode, "--save-cache", "--json"]
        if (Config.paletteSyncKitty)
            cmd.push("--sync-kitty")
        if (Config.paletteSyncGtk)
            cmd.push("--sync-gtk")

        root.applying = true
        root.lastError = ""
        root._applyBuf = ""
        applyProc.command = cmd
        applyProc.running = true
        return true
    }

    // ---- Single-pass 5-region luminance analysis (cached per wallpaper path) ----
    function refreshLuma(wallpaperPath, forceRefresh) {
        var wp = String(wallpaperPath || root.activeWallpaperPath || "").trim()
        if (wp.length === 0)
            return false
        if (!forceRefresh && root._lumaCache[wp]) {
            var c = root._lumaCache[wp]
            root.lumaTop = c.top
            root.lumaBottom = c.bottom
            root.lumaLeft = c.left
            root.lumaRight = c.right
            root.lumaDock = c.dock
            root.lumaPath = wp
            root.lumaReady = true
            return true
        }
        if (lumaProc.running)
            return false
        root._lumaBuf = ""
        root._lumaReqPath = wp
        lumaProc.command = [root.qsuaBin, "wallpaper-luma", wp, "--json"]
        lumaProc.running = true
        return true
    }

    function _handleWallpaperChange(isStartup) {
        var wp = root.activeWallpaperPath
        if (wp.length === 0)
            return
        root.refreshLuma(wp, false)
        if (!isStartup && Config.paletteAutoExtract && wp !== root._lastAutoPath) {
            root._lastAutoPath = wp
            root.applyHarmony(Config.paletteHarmony, wp)
        } else if (isStartup) {
            root._lastAutoPath = wp
        }
    }

    function statusSnapshot() {
        return {
            ok: true,
            wallpaper: root.activeWallpaperPath,
            harmony: Config.paletteHarmony,
            autoExtract: Config.paletteAutoExtract,
            syncKitty: Config.paletteSyncKitty,
            syncGtk: Config.paletteSyncGtk,
            previewLoaded: Object.keys(root.harmonies || {}).length === 4,
            lumaReady: root.lumaReady,
            luma: {
                top: root.lumaTop,
                bottom: root.lumaBottom,
                left: root.lumaLeft,
                right: root.lumaRight,
                dock: root.lumaDock
            },
            panelPosition: PanelController.panelPosition,
            barLuma: root.barLuma,
            dockLuma: root.dockLuma,
            glassOpacity: Theme.glassOpacity,
            autoContrastEnabled: Config.panelAutoContrast,
            barAutoContrastActive: root.barAutoContrastActive,
            dockAutoContrastActive: root.dockAutoContrastActive,
            barWallpaperLight: root.barWallpaperLight,
            dockWallpaperLight: root.dockWallpaperLight
        }
    }

    Component.onCompleted: {
        if (Config._initialLoadComplete && root.activeWallpaperPath.length > 0) {
            root._bootLumaDone = true
            root._handleWallpaperChange(true)
        }
    }

    property Connections _cfgConn: Connections {
        target: Config
        function onInitialLoadCompleted() {
            if (!root._bootLumaDone && root.activeWallpaperPath.length > 0) {
                root._bootLumaDone = true
                root._handleWallpaperChange(true)
            }
        }
    }

    property Connections _wallConn: Connections {
        target: WallpaperService
        function onCurrentPathChanged() {
            var startup = !root._bootLumaDone
            root._bootLumaDone = true
            root._handleWallpaperChange(startup)
        }
    }

    property Process _previewProc: Process {
        id: previewProc
        stdout: SplitParser {
            onRead: function(line) { root._previewBuf += line + "\n" }
        }
        onExited: function(code) {
            root.extracting = false
            var raw = root._previewBuf.trim()
            root._previewBuf = ""
            if (code === 0 && raw.length > 0) {
                try {
                    var parsed = JSON.parse(raw)
                    if (parsed && parsed.ok && parsed.harmonies) {
                        var nextCache = Object.assign({}, root._previewCache)
                        nextCache[root._previewReqKey] = parsed.harmonies
                        root._previewCache = nextCache
                        root.harmonies = parsed.harmonies
                        root.previewPath = root._previewReqPath
                        root.lastError = ""
                        return
                    }
                    if (parsed && parsed.error)
                        root.lastError = String(parsed.error)
                } catch (e) {
                    root.lastError = String(e)
                }
            } else {
                root.lastError = I18n.t("wallPalette.err_extract")
            }
        }
    }

    property Process _applyProc: Process {
        id: applyProc
        stdout: SplitParser {
            onRead: function(line) { root._applyBuf += line + "\n" }
        }
        onExited: function(code) {
            root.applying = false
            var raw = root._applyBuf.trim()
            root._applyBuf = ""
            if (code === 0 && raw.length > 0) {
                try {
                    var pal = JSON.parse(raw)
                    if (pal && pal.ok) {
                        root._applyTokensToTheme(pal)
                        root.lastSynced = Array.isArray(pal.synced) ? pal.synced : []
                        root.lastError = ""
                        return
                    }
                    if (pal && pal.error)
                        root.lastError = String(pal.error)
                } catch (e) {
                    root.lastError = String(e)
                }
            } else {
                root.lastError = I18n.t("wallPalette.err_apply")
            }
        }
    }

    property Process _lumaProc: Process {
        id: lumaProc
        stdout: SplitParser {
            onRead: function(line) { root._lumaBuf += line + "\n" }
        }
        onExited: function(code) {
            var raw = root._lumaBuf.trim()
            root._lumaBuf = ""
            if (code === 0 && raw.length > 0) {
                try {
                    var res = JSON.parse(raw)
                    if (res && res.ok) {
                        var entry = {
                            top: Number(res.top || 0),
                            bottom: Number(res.bottom || 0),
                            left: Number(res.left || 0),
                            right: Number(res.right || 0),
                            dock: Number(res.dock || 0)
                        }
                        var nextCache = Object.assign({}, root._lumaCache)
                        nextCache[root._lumaReqPath] = entry
                        root._lumaCache = nextCache
                        root.lumaTop = entry.top
                        root.lumaBottom = entry.bottom
                        root.lumaLeft = entry.left
                        root.lumaRight = entry.right
                        root.lumaDock = entry.dock
                        root.lumaPath = root._lumaReqPath
                        root.lumaReady = true
                    }
                } catch (e) {
                    console.warn("WallpaperPaletteService: luma JSON parse error:", e)
                }
            }
        }
    }
}
