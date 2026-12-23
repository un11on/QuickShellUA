import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import "."

PanelWindow {
    id: picker

    // ================= PUBLIC STATE (контракт зі shell.qml / IPC) =================
    property bool shown: false
    property bool closing: false
    property string selectedPath: ""
    property string searchText: ""
    property var filtered: []

    signal settingsRequested()

    // ================= CAROUSEL STATE =================
    readonly property int slotHalf: 3
    readonly property int slotCount: 7

    property int selectedIndex: -1
    property real carouselPos: 0.0
    property int slideTarget: -1
    property int windowCenter: 0
    property var slotIndices: [-1, -1, -1, -1, -1, -1, -1]

    property bool _ready: false
    property bool _jumping: false
    property bool dragCandidate: false
    property bool dragActive: false
    property real dragStartX: 0.0
    property real dragStartPos: 0.0
    property double suppressClicksUntil: 0
    property real wheelAccum: 0.0
    property double lastWheelTime: 0

    // Фізична геометрія моніторів (для точного прев'ю режиму center 1:1).
    property var monitorGeometry: ({})
    property int monitorGeometryRevision: 0

    // ================= THEME TOKENS =================
    // Усі кольори — похідні від Theme (Config/Colorif), без фіксованої палітри.
    readonly property color uiBg: Theme.cfgBg
    readonly property color uiSurface: Theme.cfgSurface
    readonly property color uiAccent: Theme.accent
    readonly property color uiAccent2: Theme.accentSecondary
    readonly property color uiText: Theme.text
    readonly property color uiTextSub: Theme.textSub
    readonly property color uiTextMuted: Theme.textMuted
    readonly property color uiSuccess: Theme.cfgSuccess
    readonly property color uiError: Theme.cfgError
    readonly property color uiWarning: Theme.cfgWarning

    readonly property bool opened: picker.shown && !picker.closing
    readonly property int openCloseDur: Math.max(1, Theme.animDurFor("window", 280))
    readonly property int slideBaseDur: Theme.animDurFor("element", 360)

    readonly property var modeValues: ["fill", "fit", "stretch", "center"]
    readonly property var modeLabels: [
        I18n.t("settings.wallpaperpage.mode_fill"),
        I18n.t("settings.wallpaperpage.mode_fit"),
        I18n.t("settings.wallpaperpage.mode_stretch"),
        I18n.t("settings.wallpaperpage.mode_center")
    ]

    readonly property string activeModeKey: {
        var m = String(Config.wallpaperFillMode || "fill").toLowerCase()
        return picker.modeValues.indexOf(m) >= 0 ? m : "fill"
    }
    readonly property string modeLabel: {
        var idx = picker.modeValues.indexOf(picker.activeModeKey)
        return idx >= 0 ? picker.modeLabels[idx] : I18n.t("settings.wallpaperpage.mode_fill")
    }
    readonly property int modeIndexValue: Math.max(0, picker.modeValues.indexOf(picker.activeModeKey))

    readonly property var monitorOptionsModel: {
        var _lang = I18n.language
        var rev = WallpaperService.monitorRevision
        return WallpaperService.monitorOptions()
    }
    readonly property int monitorIndexValue: {
        var rev = WallpaperService.monitorRevision
        return WallpaperService.monitorIndex(Config.wallpaperMonitor)
    }

    // Актуальний монітор для передпросмотру: явно вибраний у налаштуваннях,
    // а для "Усі монітори" — сфокусований / основний / перший доступний.
    readonly property var previewMonitor: {
        var rev = picker.monitorGeometryRevision
        var names = WallpaperService.monitorNames || []
        var geo = picker.monitorGeometry || ({})
        var target = String(Config.wallpaperMonitor || "All")
        var primary = String(Config.monitorsPrimary || "")
        var chosen = ""
        if (target !== "All" && target !== "") {
            chosen = target
        } else {
            var keys = Object.keys(geo)
            for (var i = 0; i < keys.length; ++i) {
                if (geo[keys[i]] && geo[keys[i]].focused) {
                    chosen = keys[i]
                    break
                }
            }
            if (chosen === "" && primary !== "" && geo[primary])
                chosen = primary
            if (chosen === "" && primary !== "" && names.indexOf(primary) >= 0)
                chosen = primary
            if (chosen === "" && names.length > 0)
                chosen = names[0]
            if (chosen === "" && keys.length > 0)
                chosen = keys[0]
        }
        var g = (chosen !== "" && geo[chosen]) ? geo[chosen] : null
        if (g && g.width > 0 && g.height > 0) {
            return {
                name: chosen,
                width: g.width,
                height: g.height,
                focused: g.focused === true,
                physical: true
            }
        }
        var scr = picker.screenFor(chosen)
        if (!scr && names.length > 0)
            scr = picker.screenFor(names[0])
        if (scr && scr.width > 0 && scr.height > 0) {
            return {
                name: scr.name || chosen,
                width: scr.width,
                height: scr.height,
                focused: false,
                physical: false
            }
        }
        return { name: chosen, width: 1920, height: 1080, focused: false, physical: false }
    }
    readonly property real previewAspect: picker.previewMonitor.height > 0
            ? picker.previewMonitor.width / picker.previewMonitor.height
            : 1.6
    readonly property string previewMonitorLabel: {
        var rev = WallpaperService.monitorRevision
        var target = String(Config.wallpaperMonitor || "All")
        var names = WallpaperService.allMonitors()
        if (target !== "All" && target !== "")
            return target
        if (names.length > 1)
            return I18n.t("wallpaperpicker.all_monitors_count", { count: names.length })
        if (names.length === 1)
            return names[0]
        return I18n.t("wallpaperpicker.monitor")
    }

    readonly property var selectedEntry: {
        if (picker.selectedIndex < 0 || picker.selectedIndex >= picker.filtered.length)
            return null
        return picker.filtered[picker.selectedIndex]
    }

    // ================= WINDOW =================
    visible: picker.shown
    color: "transparent"

    screen: PanelController.panelScreen
            ? PanelController.panelScreen
            : (Quickshell.screens.find(s => s.name === (Hyprland.focusedMonitor
                ? Hyprland.focusedMonitor.name : ""))
               || Quickshell.screens[0])

    readonly property int _screenW: picker.screen && picker.screen.width > 0 ? picker.screen.width : 1440
    readonly property int _screenH: picker.screen && picker.screen.height > 0 ? picker.screen.height : 900

    // Компактне центроване вікно без розтягування на весь екран (ніякого
    // повноекранного блюру чи затемнення навколо).
    implicitWidth: Math.max(760, Math.min(1040, Math.round(_screenW * 0.74), _screenW - 48))
    implicitHeight: Math.max(480, Math.min(610, Math.round(_screenH * 0.63), _screenH - 48))

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-wallpaper"
    WlrLayershell.keyboardFocus: picker.shown
            ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    HyprlandFocusGrab {
        id: focusGrab
        windows: [picker]
        active: picker.shown && !picker.closing && !Config.screenshotMode
        onCleared: {
            if (picker.shown && !picker.closing && !Config.screenshotMode)
                picker.close()
        }
    }

    // ================= LIFECYCLE =================
    function open() {
        if (picker.shown && !picker.closing)
            return
        closeTimer.stop()
        picker.closing = false
        picker.shown = true
        if (!WallpaperService.applying)
            WallpaperService.clearApplyMessages()
        picker.refreshMonitorGeometry()
        WallpaperService.refreshCurrent()
        WallpaperService.ensureScanned()
        picker.searchText = String(picker.searchText || "")
        picker.updateFiltered()
        picker._ready = true
        Qt.callLater(function() {
            if (picker.shown && !picker.closing)
                picker.grabKeyboardFocus()
        })
        focusTimer.restart()
    }

    function close() {
        if (!picker.shown || picker.closing)
            return
        picker.closing = true
        closeTimer.restart()
    }

    function toggle() {
        if (picker.shown && !picker.closing)
            picker.close()
        else
            picker.open()
    }

    function grabKeyboardFocus() {
        if (!picker.shown || picker.closing)
            return
        if (typeof searchField !== "undefined" && searchField && searchField.editing)
            return
        keyScope.forceActiveFocus()
    }

    onShownChanged: {
        if (!picker.shown) {
            picker._ready = false
            picker.dragCandidate = false
            picker.dragActive = false
            closeTimer.stop()
            focusTimer.stop()
            slideAnim.stop()
            jumpPulse.stop()
            picker._jumping = true
            picker.slotIndices = [-1, -1, -1, -1, -1, -1, -1]
            picker._jumping = false
            if (monitorProc.running)
                monitorProc.running = false
        }
    }

    onCarouselPosChanged: {
        if (picker._ready && !picker._jumping)
            picker.ensureWindow(picker.carouselPos)
    }

    Component.onCompleted: {
        picker.updateFiltered()
    }

    Connections {
        target: WallpaperService
        function onImagesChanged() { picker.updateFiltered() }
        function onScanFinished() { picker.updateFiltered() }
    }

    Connections {
        target: Quickshell
        function onScreensChanged() {
            if (picker.shown)
                picker.refreshMonitorGeometry()
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: picker.shown
        onActivated: picker.close()
    }

    Timer {
        id: closeTimer
        interval: picker.openCloseDur
        repeat: false
        onTriggered: {
            picker.shown = false
            picker.closing = false
        }
    }

    Timer {
        id: focusTimer
        interval: 40
        repeat: false
        onTriggered: picker.grabKeyboardFocus()
    }

    // ================= SELECTION / FILTERING =================
    function indexOfPath(list, path) {
        if (!list || path === "")
            return -1
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].path === path)
                return i
        }
        return -1
    }

    function setSearch(text) {
        var value = String(text || "")
        if (picker.searchText === value)
            return
        picker.searchText = value
        picker.updateFiltered()
    }

    function updateFiltered() {
        var needle = String(picker.searchText || "").trim().toLowerCase()
        var source = WallpaperService.images || []
        var out = []
        for (var i = 0; i < source.length; ++i) {
            var item = source[i]
            if (!item)
                continue
            if (needle === ""
                    || String(item.name || "").toLowerCase().indexOf(needle) >= 0)
                out.push(item)
        }
        picker.filtered = out
        picker.reconcileSelection()
    }

    function reconcileSelection() {
        var list = picker.filtered
        if (!list || list.length === 0) {
            picker.clearSelection()
            return
        }
        var idx = -1
        if (picker.selectedPath !== "")
            idx = picker.indexOfPath(list, picker.selectedPath)
        if (idx < 0 && WallpaperService.lastPreviewPath !== "")
            idx = picker.indexOfPath(list, WallpaperService.lastPreviewPath)
        if (idx < 0 && WallpaperService.currentPath !== "")
            idx = picker.indexOfPath(list, WallpaperService.currentPath)
        if (idx < 0)
            idx = 0
        picker.commitInstant(idx)
    }

    function setSelectedIndex(index) {
        var list = picker.filtered
        if (index < 0 || index >= list.length) {
            picker.clearSelection()
            return
        }
        var entry = list[index]
        var changed = picker.selectedIndex !== index
                || picker.selectedPath !== entry.path
        picker.selectedIndex = index
        picker.selectedPath = entry.path
        WallpaperService.lastPreviewPath = entry.path
        if (changed && picker.opened)
            infoAnim.restart()
    }

    function commitInstant(index) {
        var list = picker.filtered
        if (index < 0 || index >= list.length) {
            picker.clearSelection()
            return
        }
        picker.setSelectedIndex(index)
        picker.jumpInstant(index)
    }

    function clearSelection() {
        picker._jumping = true
        slideAnim.stop()
        picker.slideTarget = -1
        picker.windowCenter = 0
        picker.carouselPos = 0
        picker.slotIndices = [-1, -1, -1, -1, -1, -1, -1]
        picker._jumping = false
        picker.selectedIndex = -1
        picker.selectedPath = ""
    }

    // ================= SLIDING WINDOW OF CARDS =================
    function jumpInstant(index) {
        var list = picker.filtered
        if (!list || index < 0 || index >= list.length) {
            picker._jumping = true
            slideAnim.stop()
            picker.slideTarget = -1
            picker.windowCenter = 0
            picker.carouselPos = 0
            picker.slotIndices = [-1, -1, -1, -1, -1, -1, -1]
            picker._jumping = false
            return
        }
        picker._jumping = true
        slideAnim.stop()
        picker.slideTarget = index
        picker.windowCenter = index
        picker.carouselPos = index
        var arr = []
        for (var k = -picker.slotHalf; k <= picker.slotHalf; ++k) {
            var j = index + k
            arr.push(j >= 0 && j < list.length ? j : -1)
        }
        picker.slotIndices = arr
        picker._jumping = false
    }

    function ensureWindow(pos) {
        var n = picker.filtered.length
        if (n <= 0)
            return
        var guard = 0
        while (guard < 10) {
            guard++
            if (pos > picker.windowCenter + 0.5) {
                var leaving = picker.windowCenter - picker.slotHalf
                var entering = picker.windowCenter + picker.slotHalf + 1
                picker.shiftSlot(leaving, (entering >= 0 && entering < n) ? entering : -1)
                picker.windowCenter += 1
            } else if (pos < picker.windowCenter - 0.5) {
                var leaving2 = picker.windowCenter + picker.slotHalf
                var entering2 = picker.windowCenter - picker.slotHalf - 1
                picker.shiftSlot(leaving2, (entering2 >= 0 && entering2 < n) ? entering2 : -1)
                picker.windowCenter -= 1
            } else {
                break
            }
        }
    }

    function shiftSlot(leavingIndex, enteringIndex) {
        var arr = picker.slotIndices.slice()
        var at = -1
        for (var i = 0; i < arr.length; ++i) {
            if (arr[i] === leavingIndex) {
                at = i
                break
            }
        }
        if (at < 0) {
            for (var j = 0; j < arr.length; ++j) {
                if (arr[j] === -1) {
                    at = j
                    break
                }
            }
        }
        if (at < 0) {
            at = 0
            for (var k = 1; k < arr.length; ++k) {
                if (Math.abs(arr[k] - picker.windowCenter)
                        > Math.abs(arr[at] - picker.windowCenter))
                    at = k
            }
        }
        arr[at] = enteringIndex
        picker.slotIndices = arr
    }

    // ================= CAROUSEL NAVIGATION =================
    function goTo(index, fastSnap) {
        var n = picker.filtered.length
        if (n === 0)
            return
        index = Math.max(0, Math.min(n - 1, Math.round(index)))
        var dist = Math.abs(index - picker.carouselPos)
        if (index === picker.selectedIndex && dist < 0.01)
            return
        picker.setSelectedIndex(index)
        if (dist < 0.01) {
            picker.jumpInstant(index)
            return
        }
        var canAnimate = Theme.animEnabled && picker.slideBaseDur > 1 && dist <= 2.3
        if (!canAnimate) {
            picker.jumpInstant(index)
            picker.triggerJumpPulse()
            return
        }
        var base = fastSnap === true ? 230 : (360 + Math.round(dist * 45))
        var dur = Theme.animDurFor("element", base)
        if (dur <= 0) {
            picker.jumpInstant(index)
            picker.triggerJumpPulse()
            return
        }
        picker.slideTarget = index
        slideAnim.stop()
        slideAnim.from = picker.carouselPos
        slideAnim.to = index
        slideAnim.duration = dur
        slideAnim.start()
    }

    function step(delta) {
        var n = picker.filtered.length
        if (n <= 1 || delta === 0 || picker.dragActive)
            return
        var base = slideAnim.running ? picker.slideTarget : picker.selectedIndex
        if (base < 0)
            base = 0
        var target = Math.max(0, Math.min(n - 1, base + Math.round(delta)))
        if (target === base && Math.abs(picker.carouselPos - target) < 0.01)
            return
        picker.goTo(target, false)
    }

    function jumpTo(index) {
        var n = picker.filtered.length
        if (n === 0 || picker.dragActive)
            return
        index = Math.max(0, Math.min(n - 1, Math.round(index)))
        if (index === picker.selectedIndex
                && Math.abs(picker.carouselPos - index) < 0.01)
            return
        picker.setSelectedIndex(index)
        picker.jumpInstant(index)
        picker.triggerJumpPulse()
    }

    function triggerJumpPulse() {
        if (!picker.opened)
            return
        if (!Theme.animEnabled) {
            cardsLayer.opacity = 1
            return
        }
        jumpPulse.stop()
        cardsLayer.opacity = 0.25
        jumpPulse.restart()
    }

    function activateCard(index) {
        if (Date.now() < picker.suppressClicksUntil || picker.dragActive)
            return
        if (index < 0 || index >= picker.filtered.length)
            return
        picker.goTo(index, false)
    }

    function applySelected() {
        if (!picker.opened || WallpaperService.applying || WallpaperService.loading)
            return
        if (picker.filtered.length === 0 || picker.selectedPath === "")
            return
        WallpaperService.applyWallpaper(picker.selectedPath,
                                        Config.wallpaperMonitor,
                                        Config.wallpaperFillMode)
    }

    // ================= POINTER (drag / wheel) =================
    function rubberPos(p) {
        var n = picker.filtered.length
        if (n <= 1)
            return 0
        var max = n - 1
        if (p < 0)
            return -Math.min(0.32, -p * 0.28)
        if (p > max)
            return max + Math.min(0.32, (p - max) * 0.28)
        return p
    }

    function pointerPressed(x) {
        picker.dragCandidate = false
        if (WallpaperService.loading || picker.filtered.length <= 1)
            return
        picker.dragCandidate = true
        picker.dragActive = false
        picker.dragStartX = x
        picker.dragStartPos = picker.carouselPos
        picker.wheelAccum = 0
    }

    function pointerMoved(x) {
        if (!picker.dragCandidate)
            return
        var dx = x - picker.dragStartX
        if (!picker.dragActive) {
            if (Math.abs(dx) < 8)
                return
            if (picker.filtered.length <= 1)
                return
            picker.dragActive = true
            slideAnim.stop()
            jumpPulse.stop()
            cardsLayer.opacity = 1
        }
        var raw = picker.dragStartPos - dx / Math.max(100, stage.stepPx)
        picker.carouselPos = picker.rubberPos(raw)
    }

    function pointerReleased() {
        var wasCandidate = picker.dragCandidate
        picker.dragCandidate = false
        if (!wasCandidate || !picker.dragActive)
            return
        picker.dragActive = false
        picker.suppressClicksUntil = Date.now() + 260
        var n = picker.filtered.length
        if (n === 0)
            return
        var target = Math.max(0, Math.min(n - 1, Math.round(picker.carouselPos)))
        picker.goTo(target, true)
    }

    function pointerCanceled() {
        var wasActive = picker.dragActive
        picker.dragCandidate = false
        picker.dragActive = false
        if (wasActive) {
            var n = picker.filtered.length
            if (n > 0)
                picker.goTo(Math.max(0, Math.min(n - 1, Math.round(picker.carouselPos))), true)
        }
    }

    function handleWheel(angleY, pixelY) {
        if (picker.dragActive || WallpaperService.loading || picker.filtered.length <= 1)
            return
        var now = Date.now()
        if (now - picker.lastWheelTime > 240)
            picker.wheelAccum = 0
        picker.lastWheelTime = now
        var delta = angleY !== 0 ? angleY : pixelY * 2.5
        if (delta === 0)
            return
        picker.wheelAccum += delta
        if (Math.abs(picker.wheelAccum) >= 70) {
            var dir = picker.wheelAccum > 0 ? -1 : 1
            picker.wheelAccum = 0
            picker.step(dir)
        }
    }

    // ================= METADATA / LABELS =================
    function gcd(a, b) {
        a = Math.abs(Math.round(a))
        b = Math.abs(Math.round(b))
        while (b > 0) {
            var t = b
            b = a % b
            a = t
        }
        return a > 0 ? a : 1
    }

    function entryFormat(entry) {
        if (!entry)
            return "—"
        var fmt = String(entry.format || "").trim().toUpperCase()
        if (fmt === "JPEG")
            return "JPG"
        if (fmt !== "")
            return fmt
        var name = String(entry.name || "")
        var dot = name.lastIndexOf(".")
        return dot >= 0 ? name.substring(dot + 1).toUpperCase() : "IMG"
    }

    function entryResolution(entry) {
        if (!entry)
            return "—"
        var w = Number(entry.width || 0)
        var h = Number(entry.height || 0)
        if (w > 0 && h > 0)
            return Math.round(w) + " × " + Math.round(h)
        return "—"
    }

    function entryAspect(entry) {
        if (!entry)
            return "—"
        var w = Number(entry.width || 0)
        var h = Number(entry.height || 0)
        if (w <= 0 || h <= 0)
            return "—"
        var r = w / h
        var standards = [
            [16, 9], [16, 10], [4, 3], [3, 2], [21, 9], [32, 9], [5, 4], [1, 1]
        ]
        for (var i = 0; i < standards.length; ++i) {
            var sr = standards[i][0] / standards[i][1]
            var tol = (standards[i][0] === 21 && standards[i][1] === 9) ? 0.045 : 0.015
            if (Math.abs(r - sr) <= tol)
                return standards[i][0] + ":" + standards[i][1]
        }
        var g = picker.gcd(w, h)
        var sw = Math.round(w / g)
        var sh = Math.round(h / g)
        if (sw <= 64 && sh <= 64)
            return sw + ":" + sh
        return r.toFixed(2) + ":1"
    }

    function entrySize(entry) {
        if (!entry)
            return "—"
        var b = Number(entry.sizeBytes || 0)
        if (b > 0) {
            if (b >= 1073741824)
                return (b / 1073741824).toFixed(2) + " GB"
            if (b >= 1048576)
                return (b / 1048576).toFixed(2) + " MB"
            if (b >= 1024)
                return Math.round(b / 1024) + " KB"
            return Math.round(b) + " B"
        }
        return "—"
    }

    function statusLine() {
        if (WallpaperService.applyError !== "")
            return "󰅚  " + WallpaperService.applyError
        if (WallpaperService.applyStatus !== "")
            return (WallpaperService.applying ? "󰔟  " : "󰄬  ") + WallpaperService.applyStatus
        return ""
    }

    function statusTone() {
        if (WallpaperService.applyError !== "")
            return Theme.cfgError
        if (WallpaperService.applying)
            return Theme.accent
        return Theme.cfgSuccess
    }

    // ================= FOLDER / EMPTY STATES =================
    function homeDir() {
        return String(Quickshell.env("HOME") || "")
    }

    function folderFullPath() {
        return String(WallpaperService.resolvedFolder || WallpaperService.folder || "").trim()
    }

    function folderDisplay() {
        var f = picker.folderFullPath()
        if (f === "")
            return I18n.t("wallpaperpicker.not_selected")
        var home = picker.homeDir()
        if (home !== "" && f === home)
            return "~"
        if (home !== "" && f.indexOf(home + "/") === 0)
            return "~" + f.substring(home.length)
        return f
    }

    function collectionBadge() {
        if (WallpaperService.loading)
            return "…"
        if (picker.searchText.trim() !== "" && WallpaperService.totalCount > 0)
            return picker.filtered.length + "/" + WallpaperService.totalCount
        if (WallpaperService.totalCount > 0)
            return String(WallpaperService.totalCount)
        return "0"
    }

    function hasSearchFilter() {
        return String(picker.searchText || "").trim() !== ""
    }

    function searchHidesAll() {
        return picker.hasSearchFilter() && WallpaperService.totalCount > 0
                && picker.filtered.length === 0
    }

    function trimmedFolder() {
        return String(WallpaperService.folder || "").trim()
    }

    function emptyGlyph() {
        if (picker.searchHidesAll())
            return "󰸉"
        if (WallpaperService.error !== "")
            return WallpaperService.errorIsWarning ? "󰋼" : "󰅚"
        return "󰸉"
    }

    function _folderUnavailableError() {
        var key = String(WallpaperService.errorKey || "")
        return key === "wallpaperservice.folder_does_not_exist"
            || key === "wallpaperservice.folder_unavailable"
            || key === "wallpaperservice.path_is_not_a_folder"
            || key === "wallpaperservice.no_permission_to_read_folder"
    }

    function emptyTitle() {
        if (picker.searchHidesAll())
            return I18n.t("wallpaperpicker.nothing_found")
        if (picker.trimmedFolder() === "")
            return I18n.t("wallpaperpicker.no_wallpaper_folder_selected")
        var err = String(WallpaperService.error || "")
        if (err !== "") {
            if (WallpaperService.errorIsWarning)
                return I18n.t("wallpaperpicker.no_images_in_this_folder")
            if (picker._folderUnavailableError())
                return I18n.t("wallpaperpicker.folder_unavailable")
            return I18n.t("wallpaperpicker.collection_unavailable")
        }
        return I18n.t("wallpaperpicker.no_images_to_show")
    }

    function emptyDetail() {
        if (picker.searchHidesAll())
            return I18n.t("wallpaperpicker.no_results_for_query",
                          { query: picker.searchText.trim() })
        if (picker.trimmedFolder() === "")
            return I18n.t("wallpaperpicker.choose_a_wallpaper_folder_in_wallpaper_setti")
        var err = String(WallpaperService.error || "")
        if (err !== "") {
            if (WallpaperService.errorIsWarning)
                return I18n.t("wallpaperpicker.empty_warning_detail", { error: err })
            return I18n.t("wallpaperpicker.empty_error_detail", { error: err })
        }
        return I18n.t("wallpaperpicker.refresh_the_collection_or_change_the_folder")
    }

    function emptyCanRefresh() {
        return picker.trimmedFolder() !== "" && !WallpaperService.loading
    }

    function emptyCanOpenSettings() {
        return !picker.searchHidesAll()
    }

    function infoTitleText() {
        if (picker.selectedEntry !== null)
            return picker.selectedEntry.name
        if (WallpaperService.loading)
            return I18n.t("wallpaperpicker.scanning_collection")
        if (picker.searchHidesAll())
            return I18n.t("wallpaperpicker.nothing_found")
        if (picker.trimmedFolder() === "")
            return I18n.t("wallpaperpicker.no_wallpaper_folder_selected")
        if (WallpaperService.error !== "" && !WallpaperService.errorIsWarning)
            return I18n.t("wallpaperpicker.collection_unavailable")
        if (WallpaperService.error !== "")
            return I18n.t("wallpaperpicker.no_images_in_this_folder")
        return I18n.t("wallpaperpicker.no_images")
    }

    function emptySettingsLabel() {
        return picker.trimmedFolder() === ""
                ? I18n.t("wallpaperpicker.choose_folder_in_settings")
                : I18n.t("wallpaperpicker.open_settings")
    }

    function debugState() {
        return {
            opened: picker.opened,
            shown: picker.shown,
            closing: picker.closing,
            selectedPath: picker.selectedPath,
            selectedIndex: picker.selectedIndex,
            carouselPos: Math.round(picker.carouselPos * 1000) / 1000,
            windowCenter: picker.windowCenter,
            slots: picker.slotIndices,
            filteredCount: picker.filtered.length,
            totalCount: WallpaperService.totalCount,
            loading: WallpaperService.loading,
            error: WallpaperService.error,
            errorIsWarning: WallpaperService.errorIsWarning,
            hasScanned: WallpaperService.hasScanned,
            resolvedFolder: WallpaperService.resolvedFolder,
            search: picker.searchText,
            monitor: Config.wallpaperMonitor,
            mode: Config.wallpaperFillMode,
            previewMonitor: picker.previewMonitor,
            previewAspect: picker.previewAspect,
            applying: WallpaperService.applying,
            applyStatus: WallpaperService.applyStatus,
            applyError: WallpaperService.applyError,
            currentPath: WallpaperService.currentPath,
            lastPreviewPath: WallpaperService.lastPreviewPath
        }
    }

    // ================= MONITOR GEOMETRY PROCESS =================
    function screenFor(name) {
        var screens = Quickshell.screens || []
        if (name && name !== "") {
            for (var i = 0; i < screens.length; ++i) {
                if (screens[i] && screens[i].name === name)
                    return screens[i]
            }
        }
        var focused = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
        for (var j = 0; j < screens.length; ++j) {
            if (screens[j] && screens[j].name === focused)
                return screens[j]
        }
        return screens.length > 0 ? screens[0] : null
    }

    function refreshMonitorGeometry() {
        if (monitorProc.running)
            return
        monitorProc.running = true
    }

    Process {
        id: monitorProc
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector { id: monitorOut; waitForEnd: true }
        stderr: StdioCollector { id: monitorErr; waitForEnd: true }
        onExited: function(code, status) {
            if (code !== 0)
                return
            try {
                var arr = JSON.parse(String(monitorOut.text || "[]"))
                var map = {}
                for (var i = 0; i < arr.length; ++i) {
                    var m = arr[i]
                    if (!m || !m.name)
                        continue
                    map[m.name] = {
                        width: Number(m.width) || 0,
                        height: Number(m.height) || 0,
                        focused: m.focused === true
                    }
                }
                picker.monitorGeometry = map
                picker.monitorGeometryRevision++
            } catch (e) {
                // Некоректний вивід hyprctl — залишаємо логічний fallback.
            }
        }
    }

    // ================= ANIMATIONS =================
    NumberAnimation {
        id: slideAnim
        target: picker
        property: "carouselPos"
        duration: Math.max(1, picker.slideBaseDur)
        easing.type: Theme.animEnabled ? Easing.OutCubic : Easing.Linear
        onFinished: {
            if (picker.slideTarget >= 0
                    && Math.abs(picker.carouselPos - picker.slideTarget) > 0.0001)
                picker.carouselPos = picker.slideTarget
        }
    }

    NumberAnimation {
        id: jumpPulse
        target: cardsLayer
        property: "opacity"
        from: 0.25
        to: 1.0
        duration: Math.max(1, Theme.animDurFor("element", 260))
        easing.type: Theme.easingStandard
    }

    SequentialAnimation {
        id: infoAnim
        NumberAnimation {
            target: infoContent
            property: "opacity"
            to: 0.25
            duration: Math.max(1, Theme.animDurFor("hover", 80))
            easing.type: Easing.OutQuad
        }
        NumberAnimation {
            target: infoContent
            property: "opacity"
            to: 1.0
            duration: Math.max(1, Theme.animDurFor("element", 240))
            easing.type: Easing.OutCubic
        }
    }

    // ================= ROOT FOCUS + KEYBOARD =================
    FocusScope {
        id: keyScope
        anchors.fill: parent
        focus: true

        Keys.onPressed: function(event) {
            if (searchField.editing)
                return
            var n = picker.filtered.length
            if (event.key === Qt.Key_Left) {
                picker.step(-1)
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_Right) {
                picker.step(1)
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_Home) {
                picker.jumpTo(0)
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_End) {
                picker.jumpTo(n - 1)
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_PageUp) {
                picker.step(-10)
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_PageDown) {
                picker.step(10)
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                picker.applySelected()
                event.accepted = true
                return
            }
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
                searchField.focusText("")
                event.accepted = true
                return
            }
            var txt = event.text ? String(event.text) : ""
            if (txt === "/") {
                searchField.focusText("")
                event.accepted = true
                return
            }
            if (txt.length === 1 && txt.charCodeAt(0) >= 32
                    && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                searchField.focusText(txt)
                event.accepted = true
            }
        }

        // ================= PANEL =================
        Rectangle {
            id: panel

            anchors.fill: parent
            radius: 20
            color: "transparent"
            clip: true
            opacity: picker.opened ? 1 : 0
            scale: picker.opened ? 1 : 0.965
            border.width: 1
            border.color: picker.opened ? Theme.glassBorderHover : Theme.glassBorder

            Behavior on opacity {
                NumberAnimation {
                    duration: picker.openCloseDur
                    easing.type: Theme.easingStandard
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: picker.openCloseDur
                    easing.type: Theme.easingStandard
                }
            }
            Behavior on border.color {
                ColorAnimation { duration: picker.openCloseDur }
            }

            // Тло панелі з похідних кольорів Theme.
            Rectangle {
                anchors.fill: parent
                radius: panel.radius
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop {
                        position: 0.0
                        color: Theme.mixColor(Theme.cfgBg, "#000000", 0.18)
                    }
                    GradientStop {
                        position: 0.55
                        color: Theme.mixColor(Theme.cfgBg, Theme.cfgSurface, 0.55)
                    }
                    GradientStop {
                        position: 1.0
                        color: Theme.mixColor(Theme.cfgBg, Theme.accent, 0.06)
                    }
                }
            }

            // Дешеві акцентні градієнтні плями (без blur/shader).
            Rectangle {
                x: -Math.max(120, panel.width * 0.1)
                y: -Math.max(130, panel.height * 0.14)
                width: Math.max(420, panel.width * 0.46)
                height: Math.max(340, panel.height * 0.56)
                radius: width
                rotation: -18
                color: "transparent"
                opacity: picker.opened ? 1 : 0
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.07)
                    }
                    GradientStop {
                        position: 1.0
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.0)
                    }
                }
                Behavior on opacity {
                    NumberAnimation { duration: picker.openCloseDur; easing.type: Theme.easingStandard }
                }
            }
            Rectangle {
                x: panel.width - width * 0.62
                y: panel.height - height * 0.58
                width: Math.max(420, panel.width * 0.44)
                height: Math.max(320, panel.height * 0.52)
                radius: width
                rotation: 24
                color: "transparent"
                opacity: picker.opened ? 1 : 0
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g,
                                       Theme.accentSecondary.b, 0.055)
                    }
                    GradientStop {
                        position: 1.0
                        color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g,
                                       Theme.accentSecondary.b, 0.0)
                    }
                }
                Behavior on opacity {
                    NumberAnimation { duration: picker.openCloseDur; easing.type: Theme.easingStandard }
                }
            }

            // Верхня акцентна лінія.
            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                opacity: picker.opened ? 1 : 0
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.0) }
                    GradientStop { position: 0.22; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45) }
                    GradientStop { position: 0.5; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.85) }
                    GradientStop { position: 0.78; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45) }
                    GradientStop { position: 1.0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.0) }
                }
                Behavior on opacity {
                    NumberAnimation { duration: picker.openCloseDur; easing.type: Theme.easingStandard }
                }
            }

            // Поглинач кліків по тлу панелі: клік поза інтерактивними елементами
            // не повинен «провалюватись» на фоновий MouseArea закриття.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                onClicked: {}
                onWheel: function(wheel) {
                    picker.handleWheel(wheel.angleDelta.y, wheel.pixelDelta.y)
                    wheel.accepted = true
                }
            }

            // ================= CONTENT =================
            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 18
                anchors.rightMargin: 18
                anchors.topMargin: 12
                anchors.bottomMargin: 10
                spacing: 6

                // ---------- TOP BAR ----------
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36

                    RowLayout {
                        anchors.fill: parent
                        spacing: 8

                        RowLayout {
                            spacing: 8

                            Rectangle {
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                radius: 9
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.13)
                                border.width: 1
                                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.38)

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰸉"
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 15
                                }
                            }

                            Text {
                                text: I18n.t("wallpaperpicker.wallpaper_studio")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 14
                                font.bold: true
                                font.letterSpacing: 0.6
                                Layout.alignment: Qt.AlignVCenter
                            }
                        }

                        // Чип поточної папки з налаштувань (лише перегляд/перехід до налаштувань).
                        Rectangle {
                            id: folderChip
                            Layout.preferredWidth: Math.min(240, Math.max(130, panel.width * 0.22))
                            Layout.preferredHeight: 30
                            Layout.leftMargin: 2
                            radius: 10
                            color: Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.35)
                            border.width: 1
                            border.color: folderMouse.containsMouse ? Theme.glassBorderHover : Theme.softBorder

                            Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 9
                                anchors.rightMargin: 8
                                spacing: 6

                                Text {
                                    text: "󰉋"
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: picker.folderDisplay()
                                    color: Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 9
                                    elide: Text.ElideMiddle
                                    maximumLineCount: 1
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Rectangle {
                                    implicitWidth: countLabel.implicitWidth + 10
                                    implicitHeight: 18
                                    radius: 9
                                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                                    border.width: 1
                                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.25)

                                    Text {
                                        id: countLabel
                                        anchors.centerIn: parent
                                        text: picker.collectionBadge()
                                        color: Theme.accent
                                        font.family: Theme.fontMono
                                        font.pixelSize: 8
                                        font.bold: true
                                    }
                                }
                            }

                            MouseArea {
                                id: folderMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    picker.close()
                                    picker.settingsRequested()
                                }
                            }

                            ToolTip.visible: folderMouse.containsMouse
                            ToolTip.delay: 500
                            ToolTip.text: I18n.t("wallpaperpicker.folder_tooltip", {
                                path: picker.folderFullPath() !== ""
                                    ? picker.folderFullPath()
                                    : I18n.t("wallpaperpicker.not_selected")
                            })
                        }

                        Item { Layout.fillWidth: true }

                        StudioSearchField {
                            id: searchField
                            Layout.preferredWidth: Math.min(190, Math.max(125, panel.width * 0.18))
                            Layout.preferredHeight: 30
                            onTextEdited: function(value) { picker.setSearch(value) }
                            onFocusReturnRequested: keyScope.forceActiveFocus()
                            onCloseRequested: picker.close()
                        }

                        StudioIconButton {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            glyph: "󰒓"
                            tip: I18n.t("wallpaperpicker.wallpaper_settings")
                            onClicked: {
                                picker.close()
                                picker.settingsRequested()
                            }
                        }

                        StudioIconButton {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            glyph: "✕"
                            tip: I18n.t("wallpaperpicker.close_esc")
                            danger: true
                            onClicked: picker.close()
                        }
                    }
                }

                // ---------- CAROUSEL STAGE ----------
                Item {
                    id: stage
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 160

                    readonly property real cardW: Math.max(200, Math.min(
                            width * 0.44,
                            height * 0.86 * picker.previewAspect,
                            520))
                    readonly property real cardH: cardW / Math.max(0.2, picker.previewAspect)
                    readonly property real stepPx: Math.max(92, cardW * 0.56)
                    readonly property real centerX: width * 0.5
                    readonly property real centerY: height * 0.5

                    function distFor(o) {
                        var a = Math.abs(o)
                        var s = o < 0 ? -1 : 1
                        var step1 = cardW * 0.56
                        var step2 = cardW * 0.44
                        var d = a <= 1 ? a * step1 : step1 + (a - 1) * step2
                        return s * d
                    }
                    function scaleFor(o) {
                        return Math.pow(0.735, Math.min(3.2, Math.abs(o)))
                    }
                    function dropFor(o) {
                        var a = Math.min(3.0, Math.abs(o))
                        return a * a * 4.0
                    }
                    function angleFor(o) {
                        var c = Math.max(-2.6, Math.min(2.6, o))
                        return c * 15.0
                    }
                    function opacityFor(o) {
                        var a = Math.abs(o)
                        if (a >= 3.0)
                            return 0
                        var base = Math.max(0, 1 - a * 0.14)
                        var t = Math.max(0, Math.min(1, (3.0 - a) / 0.85))
                        var edge = t * t * (3 - 2 * t)
                        return base * edge
                    }

                    // Фон сцени: порожній простір навколо карток (drag / wheel).
                    MouseArea {
                        id: stagePointer
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton
                        onPressed: function(mouse) { picker.pointerPressed(mouse.x) }
                        onPositionChanged: function(mouse) {
                            if (pressed)
                                picker.pointerMoved(mouse.x)
                        }
                        onReleased: function(mouse) { picker.pointerReleased() }
                        onCanceled: picker.pointerCanceled()
                        onWheel: function(wheel) {
                            picker.handleWheel(wheel.angleDelta.y, wheel.pixelDelta.y)
                            wheel.accepted = true
                        }
                    }

                    // Вікно з 7 слотів: лише вони існують одночасно (ліниве завантаження).
                    Item {
                        id: cardsLayer
                        anchors.fill: parent
                        z: 10

                        Repeater {
                            model: picker.slotCount

                            delegate: WallpaperCarouselCard {
                                id: cardDelegate

                                readonly property int slotId: index
                                readonly property int entryIndex: {
                                    var slots = picker.slotIndices
                                    if (!slots || slotId < 0 || slotId >= slots.length)
                                        return -1
                                    return slots[slotId]
                                }
                                readonly property var entry: {
                                    var idx = cardDelegate.entryIndex
                                    if (idx < 0 || idx >= picker.filtered.length)
                                        return null
                                    return picker.filtered[idx]
                                }
                                readonly property real offset: cardDelegate.entry !== null
                                        ? (cardDelegate.entryIndex - picker.carouselPos)
                                        : 99.0

                                width: stage.cardW
                                height: stage.cardH
                                visible: cardDelegate.entry !== null
                                        && cardDelegate.opacity > 0.001
                                x: stage.centerX - width * 0.5 + stage.distFor(cardDelegate.offset)
                                y: stage.centerY - height * 0.5 + stage.dropFor(cardDelegate.offset)
                                z: 100 - Math.abs(cardDelegate.offset)
                                scale: stage.scaleFor(cardDelegate.offset)
                                opacity: cardDelegate.entry !== null
                                        ? stage.opacityFor(cardDelegate.offset)
                                        : 0

                                path: cardDelegate.entry !== null ? cardDelegate.entry.path : ""
                                thumbPath: cardDelegate.entry !== null ? String(cardDelegate.entry.thumb || "") : ""
                                name: cardDelegate.entry !== null ? cardDelegate.entry.name : ""
                                valid: cardDelegate.entry !== null
                                itemIndex: cardDelegate.entryIndex
                                isCenterCard: Math.abs(cardDelegate.offset) < 0.5
                                centerness: Math.max(0, 1 - Math.abs(cardDelegate.offset))
                                isCurrent: cardDelegate.entry !== null
                                        && WallpaperService.currentPath === cardDelegate.entry.path
                                fillMode: picker.activeModeKey
                                imageWidth: cardDelegate.entry !== null
                                        ? Number(cardDelegate.entry.width || 0) : 0
                                imageHeight: cardDelegate.entry !== null
                                        ? Number(cardDelegate.entry.height || 0) : 0
                                monitorPixelWidth: picker.previewMonitor
                                        ? Number(picker.previewMonitor.width || 0) : 0
                                monitorPixelHeight: picker.previewMonitor
                                        ? Number(picker.previewMonitor.height || 0) : 0
                                monitorLabel: picker.previewMonitorLabel
                                modeLabel: picker.modeLabel

                                transform: Rotation {
                                    origin.x: cardDelegate.width * 0.5
                                    origin.y: cardDelegate.height * 0.5
                                    axis { x: 0; y: 1; z: 0 }
                                    angle: stage.angleFor(cardDelegate.offset)
                                }

                                onActivated: picker.activateCard(cardDelegate.entryIndex)
                                onPressedAt: function(x, y) { picker.pointerPressed(x) }
                                onMovedAt: function(x, y) { picker.pointerMoved(x) }
                                onReleasedAt: function(x, y) { picker.pointerReleased() }
                                onCanceled: picker.pointerCanceled()
                                onWheeled: function(angleY, pixelY) {
                                    picker.handleWheel(angleY, pixelY)
                                }
                            }
                        }
                    }

                    // Навігаційні стрілки.
                    Rectangle {
                        id: prevButton
                        z: 60
                        anchors.left: parent.left
                        anchors.leftMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        visible: picker.filtered.length > 1 && !WallpaperService.loading
                        width: 34
                        height: 34
                        radius: 17
                        color: prevMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b, 0.55)
                        border.width: 1
                        border.color: prevMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)
                                : Theme.softBorder
                        opacity: enabled ? 1 : 0.28

                        Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on opacity { NumberAnimation { duration: Math.max(1, Theme.animFast) } }

                        Text {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -2
                            text: "‹"
                            color: prevMa.containsMouse ? Theme.accent : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 24
                            font.bold: true
                        }

                        MouseArea {
                            id: prevMa
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: picker.selectedIndex > 0
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: picker.step(-1)
                        }
                    }

                    Rectangle {
                        id: nextButton
                        z: 60
                        anchors.right: parent.right
                        anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        visible: picker.filtered.length > 1 && !WallpaperService.loading
                        width: 34
                        height: 34
                        radius: 17
                        color: nextMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b, 0.55)
                        border.width: 1
                        border.color: nextMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)
                                : Theme.softBorder
                        opacity: enabled ? 1 : 0.28

                        Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on opacity { NumberAnimation { duration: Math.max(1, Theme.animFast) } }

                        Text {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -2
                            text: "›"
                            color: nextMa.containsMouse ? Theme.accent : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 24
                            font.bold: true
                        }

                        MouseArea {
                            id: nextMa
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: picker.selectedIndex >= 0
                                    && picker.selectedIndex < picker.filtered.length - 1
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: picker.step(1)
                        }
                    }

                    // ---------- LOADING / EMPTY OVERLAY ----------
                    Item {
                        id: stateOverlay
                        anchors.fill: parent
                        z: 100
                        visible: WallpaperService.loading || picker.filtered.length === 0

                        Rectangle {
                            anchors.fill: parent
                            color: Qt.rgba(Theme.cfgBg.r, Theme.cfgBg.g, Theme.cfgBg.b,
                                           WallpaperService.loading ? 0.72 : 0.0)
                            Behavior on color {
                                ColorAnimation { duration: Math.max(1, Theme.animFast) }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            onWheel: function(wheel) { wheel.accepted = true }
                        }

                        Column {
                            anchors.centerIn: parent
                            spacing: 12
                            visible: WallpaperService.loading

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "󰔟"
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 30

                                RotationAnimator on rotation {
                                    from: 0
                                    to: 360
                                    duration: 1000
                                    loops: Animation.Infinite
                                    running: WallpaperService.loading
                                }
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: I18n.t("wallpaperpicker.scanning_collection")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 14
                                font.bold: true
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(520, Math.max(160, stage.width - 90))
                                horizontalAlignment: Text.AlignHCenter
                                text: picker.folderFullPath()
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                elide: Text.ElideMiddle
                            }
                        }

                        Column {
                            anchors.centerIn: parent
                            spacing: 12
                            width: Math.min(560, Math.max(240, stage.width - 70))
                            visible: !WallpaperService.loading && picker.filtered.length === 0

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 64
                                height: 64
                                radius: 20
                                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10)
                                border.width: 1
                                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)

                                Text {
                                    anchors.centerIn: parent
                                    text: picker.emptyGlyph()
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: 27
                                }
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: picker.emptyTitle()
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 18
                                font.bold: true
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(480, parent.width)
                                horizontalAlignment: Text.AlignHCenter
                                text: picker.emptyDetail()
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                lineHeight: 1.35
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            }
                            Text {
                                visible: picker.folderFullPath() !== ""
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(480, parent.width)
                                horizontalAlignment: Text.AlignHCenter
                                text: picker.folderFullPath()
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                elide: Text.ElideMiddle
                            }
                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                spacing: 10

                                StudioButton {
                                    visible: picker.searchHidesAll()
                                    label: I18n.t("wallpaperpicker.clear_search")
                                    glyph: "✕"
                                    primary: true
                                    onClicked: {
                                        searchField.clearText()
                                        keyScope.forceActiveFocus()
                                    }
                                }
                                StudioButton {
                                    visible: picker.emptyCanRefresh()
                                    label: I18n.t("wallpaperpicker.refresh")
                                    glyph: "󰑐"
                                    primary: false
                                    onClicked: WallpaperService.refresh()
                                }
                                StudioButton {
                                    visible: picker.folderFullPath() === "" && !picker.searchHidesAll()
                                    label: I18n.t("settings.wallpaperpage.choose_folder")
                                    glyph: "󰉋"
                                    primary: true
                                    onClicked: WallpaperService.pickFolder()
                                }
                                StudioButton {
                                    label: picker.emptySettingsLabel()
                                    glyph: "󰒓"
                                    primary: picker.emptyCanOpenSettings() && picker.folderFullPath() !== ""
                                    onClicked: {
                                        picker.close()
                                        picker.settingsRequested()
                                    }
                                }
                            }
                        }
                    }
                }

                // ---------- INFO PANEL ----------
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 40

                    Column {
                        id: infoContent
                        anchors.centerIn: parent
                        width: Math.min(panel.width * 0.80, parent.width)
                        spacing: 3

                        Item {
                            width: parent.width
                            height: 20

                            Text {
                                id: infoName
                                anchors.fill: parent
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: picker.infoTitleText()
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 15
                                font.bold: true
                                elide: Text.ElideMiddle
                                maximumLineCount: 1
                            }

                            MouseArea {
                                id: nameHover
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: picker.selectedEntry !== null
                            }

                            ToolTip.visible: nameHover.containsMouse
                                          && picker.selectedEntry !== null
                            ToolTip.delay: 600
                            ToolTip.text: picker.selectedEntry
                                          ? picker.selectedEntry.name : ""
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            visible: picker.selectedEntry !== null
                            text: {
                                if (!picker.selectedEntry)
                                    return ""
                                var parts = []
                                var res = picker.entryResolution(picker.selectedEntry)
                                if (res && res !== "—")
                                    parts.push(res.replace(/\s*×\s*/g, "×"))
                                var sz = picker.entrySize(picker.selectedEntry)
                                if (sz && sz !== "—")
                                    parts.push(sz)
                                parts.push((picker.selectedIndex + 1) + " / " + picker.filtered.length)
                                if (WallpaperService.currentPath === picker.selectedEntry.path)
                                    parts.push(I18n.t("wallpapercarouselcard.current"))
                                return parts.join(" · ")
                            }
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            elide: Text.ElideMiddle
                            maximumLineCount: 1
                        }
                    }
                }

                // ---------- COLLECTION POSITION RAIL ----------
                WallpaperPositionRail {
                    id: rail
                    Layout.fillWidth: true
                    Layout.preferredHeight: 24
                    opacity: picker.filtered.length > 1 && !WallpaperService.loading ? 1 : 0
                    enabled: picker.filtered.length > 1 && !WallpaperService.loading
                    count: picker.filtered.length
                    currentIndex: Math.max(0, picker.selectedIndex)
                    accentColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.95)
                    accentSecondary: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g,
                                             Theme.accentSecondary.b, 0.55)
                    trackColor: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.13)
                    textColor: Theme.text
                    bubbleColor: Theme.mixColor(Theme.cfgBg, Theme.cfgSurface, 0.55)
                    borderColor: Theme.glassBorder
                    fontFamily: Theme.fontMono
                    Behavior on opacity { NumberAnimation { duration: Math.max(1, Theme.animFast) } }
                    onScrubbed: function(targetIndex) { picker.jumpTo(targetIndex) }
                }

                // ---------- CONTROLS ----------
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    spacing: 10

                    RowLayout {
                        spacing: 6

                        Text {
                            text: I18n.t("wallpaperpicker.monitor_2")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                        }
                        StudioCombo {
                            id: monitorCombo
                            Layout.preferredWidth: Math.min(150, Math.max(110, panel.width * 0.14))
                            Layout.preferredHeight: 32
                            model: picker.monitorOptionsModel
                            currentIndex: picker.monitorIndexValue
                            onActivated: function(index) {
                                WallpaperService.setMonitor(WallpaperService.monitorValueAt(index))
                            }
                        }
                    }

                    RowLayout {
                        spacing: 6

                        Text {
                            text: I18n.t("wallpaperpicker.mode")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                        }
                        StudioCombo {
                            id: modeCombo
                            Layout.preferredWidth: Math.min(118, Math.max(92, panel.width * 0.10))
                            Layout.preferredHeight: 32
                            model: picker.modeLabels
                            currentIndex: picker.modeIndexValue
                            onActivated: function(index) {
                                WallpaperService.setFillMode(picker.modeValues[index])
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        id: paletteBtn
                        readonly property bool busy: WallpaperService.extractingPalette
                        readonly property bool ready: picker.opened
                                && picker.selectedPath !== ""
                                && picker.filtered.length > 0
                                && !WallpaperService.loading
                                && !busy

                        Layout.preferredWidth: paletteRow.implicitWidth + 22
                        Layout.preferredHeight: 34
                        radius: 10
                        color: paletteMouse.containsMouse && ready
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.55)
                        border.width: 1
                        border.color: paletteMouse.containsMouse && ready
                                ? Theme.accent
                                : Theme.softBorder
                        opacity: ready || busy ? 1.0 : 0.45
                        scale: paletteMouse.pressed && ready ? 0.97 : 1.0

                        Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on scale { NumberAnimation { duration: Math.max(1, Theme.animFast); easing.type: Theme.easingStandard } }

                        Row {
                            id: paletteRow
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰏘"
                                color: paletteBtn.ready ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.t("wallpaperpicker.colors_from_wallpaper")
                                color: paletteBtn.ready ? Theme.text : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }
                        }

                        MouseArea {
                            id: paletteMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: paletteBtn.ready
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: WallpaperService.applyColorsFromWallpaper(picker.selectedPath)
                        }
                    }

                    Rectangle {
                        id: applyBtn
                        readonly property bool busy: WallpaperService.applying
                        readonly property bool ready: picker.opened
                                && picker.selectedPath !== ""
                                && picker.filtered.length > 0
                                && !WallpaperService.loading
                                && !busy

                        Layout.preferredWidth: applyRow.implicitWidth + 28
                        Layout.preferredHeight: 34
                        radius: 10
                        color: busy
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                : ready
                                  ? (applyMouse.containsMouse ? Theme.accentHover : Theme.accent)
                                  : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.55)
                        border.width: 1
                        border.color: busy
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)
                                : ready ? Theme.accentHover : Theme.softBorder
                        scale: applyMouse.pressed && ready ? 0.97 : 1.0

                        Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                        Behavior on scale {
                            NumberAnimation {
                                duration: Math.max(1, Theme.animFast)
                                easing.type: Theme.easingStandard
                            }
                        }

                        Row {
                            id: applyRow
                            anchors.centerIn: parent
                            spacing: 7

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: applyBtn.busy ? "󰔟" : "󰄬"
                                color: applyBtn.busy
                                        ? Theme.accent
                                        : (applyBtn.ready ? Theme.textDark : Theme.textMuted)
                                font.family: Theme.fontMono
                                font.pixelSize: 14

                                RotationAnimator on rotation {
                                    from: 0
                                    to: 360
                                    duration: 900
                                    loops: Animation.Infinite
                                    running: applyBtn.busy
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: applyBtn.busy
                                      ? I18n.t("wallpaperpicker.applying")
                                      : I18n.t("settings.colorpickerpopup.apply")
                                color: applyBtn.busy
                                        ? Theme.accent
                                        : (applyBtn.ready ? Theme.textDark : Theme.textMuted)
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: true
                            }
                        }

                        MouseArea {
                            id: applyMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: applyBtn.ready
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: picker.applySelected()
                        }
                    }
                }

                // ---------- APPLY STATUS (лише коли є повідомлення або ліміт) ----------
                Item {
                    Layout.fillWidth: true
                    readonly property string msg: picker.statusLine() !== ""
                        ? picker.statusLine()
                        : (WallpaperService.truncated ? I18n.t("wallpaperpicker.showing_first_2000_files") : "")
                    visible: msg !== ""
                    Layout.preferredHeight: visible ? 14 : 0

                    Text {
                        anchors.centerIn: parent
                        width: Math.min(panel.width * 0.85, parent.width)
                        horizontalAlignment: Text.AlignHCenter
                        text: parent.msg
                        color: picker.statusLine() !== "" ? picker.statusTone() : Theme.cfgWarning
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                        elide: Text.ElideMiddle
                        maximumLineCount: 1

                        Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
                    }
                }
            }
        }
    }
}
