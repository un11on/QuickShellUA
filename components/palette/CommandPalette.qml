import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import ".."
import "."
import "../widgets"
import "PaletteData.js" as PaletteData
import "../settings/SettingsSearch.js" as SettingsSearch

// ============================================================================
// QuickShellUA Command Palette.
//
// One PanelWindow for the whole session. It owns only UI state, search and
// dispatch; every system function is delegated to its existing owner:
//   - Wi-Fi / Bluetooth / Audio -> TopBar popups and their public methods
//   - DND                      -> Config.setProp("Notifications.dnd", ...)
//   - Settings pages           -> ControlCenter.currentPage + open()
//   - Windows / workspaces     -> Hyprland models + existing dispatch pattern
//   - Widgets                  -> WidgetManager / WidgetRegistry / WidgetStorage
//   - Power                    -> DashboardMenu.openPowerPanel() (confirmation
//                                 stays inside the existing PowerPanel)
//   - Brightness               -> DashboardMenu facade over its existing logic
//
// No shell is spawned, no user text is concatenated into a command line and
// no second service/controller is created here.
// ============================================================================
ShellOverlayWindow {
    id: paletteRoot

    overlayOpen: paletteRoot.shown && !paletteRoot.closing
    exclusiveFocus: true
    passThroughInput: paletteRoot.dragActive
    focusTarget: searchField
    onRequestClose: paletteRoot.handleEscape()

    // Wayland Drag-and-Drop & right-click quick-add state for desktop shortcuts
    property bool dragActive: false
    property var appCtxItem: null
    property real appCtxX: 0
    property real appCtxY: 0

    function addAppToDesktop(item) {
        paletteRoot.appCtxItem = null
        if (!item) return
        var ref = String(item.desktopPath || item.desktopId || "").trim()
        if (ref.length === 0) return
        DesktopIconsService.addAppShortcut(ref, -1, -1, function(res) {
            if (res && res.ok)
                paletteRoot.showStatus("desktopIcons.shortcutAdded", false)
            else
                paletteRoot.showStatus("desktopIcons.err_operation", true)
        })
    }

    function openAppContextMenu(item, mouse, srcItem) {
        if (!item || item.category !== "apps") return
        var pt = srcItem.mapToItem(paletteRoot.contentItem, mouse.x, mouse.y)
        paletteRoot.appCtxX = pt.x
        paletteRoot.appCtxY = pt.y
        paletteRoot.appCtxItem = item
    }

    function beginAppDrag(item) {
        if (!item || item.category !== "apps") return
        paletteRoot.appCtxItem = null
        var dp = String(item.desktopPath || "").trim()
        var ref = dp.length > 0 ? dp : String(item.desktopId || "").trim()
        if (ref.length === 0) return

        var mime = { "application/x-qsua-app": ref }
        if (dp.length > 0)
            mime["text/uri-list"] = "file://" + encodeURI(dp) + "\r\n"

        appDragCarrier.Drag.mimeData = mime
        appDragCarrier.Drag.imageSource = String(item.iconSource || "")
        paletteRoot.dragActive = true
        appDragCarrier.Drag.startDrag(Qt.CopyAction)
    }

    // Host references are wired by shell.qml. They are deliberately plain
    // object references so the palette never creates duplicate components.
    property var topBar: null
    property var controlCenter: null
    property var wallpaperPicker: null
    property var workspaceOverview: null
    property var sidePanel: null

    // ---------------- Public state ----------------
    property bool shown: false
    property bool closing: false
    property bool helpVisible: false
    property var targetScreen: null
    property string query: ""
    property string activeCategory: "all"
    property var rows: []
    property int selectedRow: -1
    property string statusKey: ""
    property var statusParams: ({})
    property string statusRaw: ""
    readonly property string statusMessage: paletteRoot.statusKey.length > 0
        ? I18n.t(paletteRoot.statusKey, paletteRoot.statusParams)
        : paletteRoot.statusRaw
    property bool statusIsError: false
    property var confirmItem: null

    // ---------------- Internal state ----------------
    property var _pending: null
    property var _apps: []
    property var _appMap: ({})
    property bool _appsReady: false
    property bool _appsLoading: false
    property string _appsSignature: ""
    readonly property string searchCtlPath: Paths.qsuaBin
    property var _actionsList: []
    property var _actionMap: ({})
    property var _settingsList: []
    property var _settingsMap: ({})
    property var _windows: []
    property var _workspaces: []
    property var _instances: []
    property int _smartReqId: 0
    property int _smartInFlightId: 0
    property var _smartInstant: null
    property var _smartItems: []
    property string _smartMode: ""
    property int _fileReqId: 0
    property var _fileItems: []
    property bool _userMovedSelection: false
    // On-demand power prefixes: proc/kill, ssh, docker, svc (120ms debounce, 0% idle)
    readonly property string powerScriptPath: Quickshell.shellDir + "/scripts/palette_power.py"
    property int _powerReqId: 0
    property var _powerItems: []
    property string _powerError: ""
    property bool _powerLoading: false

    readonly property string powerKind: {
        var ql = query.toLowerCase()
        if (ql.indexOf("proc ") === 0 || ql.indexOf("kill ") === 0) return "proc"
        if (ql.indexOf("ssh ") === 0) return "ssh"
        if (ql.indexOf("docker ") === 0) return "docker"
        if (ql.indexOf("svc ") === 0) return "svc"
        return ""
    }
    readonly property bool powerMode: powerKind !== ""
    readonly property string powerArg: {
        if (!powerMode) return ""
        var sp = query.indexOf(" ")
        return sp >= 0 ? query.slice(sp + 1).trim() : ""
    }

    readonly property bool commandMode: query.length > 0 && query.charAt(0) === ">"
    readonly property bool symbolMode: query.length > 0 && (query.charAt(0) === ":" || query.toLowerCase() === "nf" || query.toLowerCase().indexOf("nf ") === 0)
    readonly property bool calcMode: query.length > 0 && query.charAt(0) === "="
    readonly property bool fileMode: !powerMode && query.length > 0 && (query.charAt(0) === "/" || query.toLowerCase().indexOf("f ") === 0)
    readonly property string fileQuery: fileMode ? (query.charAt(0) === "/" ? query.slice(1).trim() : query.slice(2).trim()) : ""
    readonly property bool hasConfirm: confirmItem !== null
    readonly property int closeDuration: Math.max(90, Theme.animDurFor("popup", 150))

    // Compact, content-driven geometry. The card never stretches to the whole
    // screen: it grows with the result count and stops at cardMaxHeight.
    readonly property int cardMaxHeight: Math.min(460, Math.max(300, paletteRoot.height - 140))
    readonly property int cardMinHeight: 228
    readonly property int listMaxHeight: Math.max(96, paletteRoot.cardMaxHeight - 170)
    readonly property int listMinHeight: 84
    readonly property int rowItemHeight: 50

    // Sum of the fixed row heights, used to size the list to its content
    // instead of stretching it to the whole card.
    readonly property int rowsHeight: {
        var total = 0
        for (var i = 0; i < rows.length; ++i) {
            var kind = rows[i].kind
            total += kind === "header" ? 24
                : (kind === "hint" ? 70 : (kind === "help" ? 32 : paletteRoot.rowItemHeight))
            if (i > 0)
                total += 1
        }
        return total
    }

    // Incremented only when the user switches category, so the list can fade
    // once per category change instead of animating on every keystroke.
    property int categoryTick: 0

    readonly property string activeLabel: {
        var _lang = I18n.language
        for (var i = 0; i < PaletteData.CATEGORIES.length; ++i) {
            if (PaletteData.CATEGORIES[i].key === activeCategory)
                return PaletteData.CATEGORIES[i].label
        }
        return I18n.t("clipboard.clipboardmanager.all")
    }

    readonly property string footerHint: {
        if (helpVisible)
            return I18n.t("palette.commandpalette.esc_return_to_search")
        if (powerMode) {
            if (powerKind === "proc") return I18n.t("palette.commandpalette.power_proc_footer")
            if (powerKind === "ssh") return I18n.t("palette.commandpalette.power_ssh_footer")
            if (powerKind === "docker") return I18n.t("palette.commandpalette.power_docker_footer")
            return I18n.t("palette.commandpalette.power_svc_footer")
        }
        if (commandMode)
            return I18n.t("palette.commandpalette.enter_execute_selection_esc_close")
        if (hasConfirm)
            return I18n.t("clipboard.clipboardmanager.enter_confirm_esc_cancel")
        return I18n.t("palette.commandpalette.selection_enter_action_tab_categories_comman")
            + " · proc / kill · ssh · docker · svc"
    }

    // ---------------- Window ----------------
    visible: paletteRoot.shown || paletteRoot.closing
    color: "transparent"
    screen: paletteRoot.targetScreen

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    WlrLayershell.namespace: "quickshell-palette"
    WlrLayershell.exclusiveZone: 0

    PaletteStore {
        id: store
    }

    // ========================================================================
    // Open / close
    // ========================================================================
    function focusedScreen() {
        var monitor = Hyprland.focusedMonitor
        if (monitor) {
            var screens = Quickshell.screens
            for (var i = 0; i < screens.length; ++i) {
                if (screens[i] && screens[i].name === monitor.name)
                    return screens[i]
            }
        }
        if (PanelController.panelScreen)
            return PanelController.panelScreen
        return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
    }

    function open() {
        if (paletteRoot.shown)
            return
        closeTimer.stop()
        pendingActionTimer.stop()
        snapTimer.stop()
        paletteRoot._pending = null
        paletteRoot.closing = false
        paletteRoot.confirmItem = null
        paletteRoot.helpVisible = false
        paletteRoot.clearStatus()
        paletteRoot.activeCategory = "all"
        paletteRoot.query = ""
        paletteRoot._smartReqId++
        paletteRoot._smartInstant = null
        paletteRoot._smartItems = []
        paletteRoot._smartMode = ""
        paletteRoot._userMovedSelection = false
        smartQueryTimer.stop()
        paletteRoot.selectedRow = -1
        paletteRoot.rows = []
        if (searchField)
            searchField.text = ""
        paletteRoot.targetScreen = paletteRoot.focusedScreen()
        if (paletteRoot.topBar && typeof paletteRoot.topBar.closeAllPopups === "function")
            paletteRoot.topBar.closeAllPopups()
        // One-shot discovery for the existing brightness slider. The palette
        // does not own brightness state; it only asks DashboardMenu to read it.
        BrightnessService.refresh()
        paletteRoot.shown = true
        if (paletteRoot._apps.length === 0) {
            paletteRoot.rows = [{
                kind: "hint",
                id: "hint:loading",
                title: I18n.t("palette.commandpalette.indexing_applications"),
                subtitle: I18n.t("palette.commandpalette.preparing_the_list_of_installed_applications")
            }]
        }
        Qt.callLater(function() {
            paletteRoot.ensureApps(true)
            paletteRoot.refreshSnapshots()
            paletteRoot.rebuild(false)
            if (searchField) {
                searchField.forceActiveFocus()
                searchField.cursorPosition = searchField.text.length
            }
        })
        snapTimer.restart()
    }

    function beginClose() {
        if (!paletteRoot.shown && !paletteRoot.closing)
            return
        paletteRoot.confirmItem = null
        paletteRoot.helpVisible = false
        paletteRoot.shown = false
        paletteRoot.closing = true
        closeTimer.restart()
    }

    function dismissOverlay() {
        paletteRoot._pending = null
        paletteRoot.beginClose()
    }

    function close() {
        paletteRoot.dismissOverlay()
    }

    function toggle() {
        if (paletteRoot.shown)
            paletteRoot.dismissOverlay()
        else
            paletteRoot.open()
    }

    function _closeThen(action) {
        paletteRoot._pending = action
        paletteRoot.shown = false
        paletteRoot.closing = true
        closeTimer.restart()
    }

    Timer {
        id: closeTimer
        interval: paletteRoot.closeDuration + 40
        repeat: false
        onTriggered: {
            // Hide the surface first; the queued action runs only after the
            // compositor has actually released the layer keyboard grab.
            paletteRoot.closing = false
            if (paletteRoot._pending)
                pendingActionTimer.restart()
        }
    }

    Timer {
        id: pendingActionTimer
        interval: 70
        repeat: false
        onTriggered: {
            // A quick reopen must cancel the old action.
            if (paletteRoot.shown || paletteRoot.closing)
                return
            var action = paletteRoot._pending
            paletteRoot._pending = null
            if (action) {
                try {
                    action()
                } catch (error) {
                    console.warn("Palette: action failed:", String(error))
                }
            }
        }
    }

    Timer {
        id: snapTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!paletteRoot.shown)
                return
            paletteRoot.refreshSnapshots()
            paletteRoot.rebuild(true)
        }
    }

    Timer {
        id: statusTimer
        interval: 2400
        repeat: false
        onTriggered: paletteRoot.clearStatus()
    }

    Timer {
        id: appsWatchTimer
        interval: 2000
        repeat: true
        running: paletteRoot.shown
        onTriggered: {
            if (!paletteRoot.shown)
                return
            // The helper returns a cheap cached result unless a desktop file,
            // locale or desktop-environment setting changed.
            paletteRoot.ensureApps(true)
        }
    }

    Timer {
        id: smartQueryTimer
        interval: 45
        repeat: false
        onTriggered: paletteRoot.runSmartQuery()
    }

    Timer {
        id: fileQueryTimer
        interval: 160
        repeat: false
        onTriggered: paletteRoot.runFileQuery()
    }

    Timer {
        id: powerQueryTimer
        interval: 120
        repeat: false
        onTriggered: paletteRoot.runPowerQuery()
    }

    Process {
        id: powerProc
        property string _outBuf: ""
        property int _reqId: 0
        stdout: SplitParser {
            onRead: function(line) {
                if (line && line.trim() !== "")
                    powerProc._outBuf += line.trim()
            }
        }
        onExited: function() {
            paletteRoot._powerLoading = false
            if (powerProc._reqId !== paletteRoot._powerReqId) {
                powerProc._outBuf = ""
                return
            }
            var raw = powerProc._outBuf
            powerProc._outBuf = ""
            if (!raw) {
                paletteRoot._powerItems = []
                paletteRoot._powerError = "empty"
                paletteRoot.rebuild(false)
                return
            }
            try {
                var parsed = JSON.parse(raw)
                if (parsed && parsed.ok) {
                    paletteRoot._powerItems = Array.isArray(parsed.items) ? parsed.items : []
                    paletteRoot._powerError = parsed.notice ? String(parsed.notice) : ""
                } else {
                    paletteRoot._powerItems = []
                    paletteRoot._powerError = parsed && parsed.error ? String(parsed.error) : "error"
                }
            } catch (e) {
                paletteRoot._powerItems = []
                paletteRoot._powerError = "parse_error"
            }
            paletteRoot.rebuild(false)
        }
    }

    Process {
        id: powerActionProc
        property string _outBuf: ""
        property string _actionLabel: ""
        stdout: SplitParser {
            onRead: function(line) {
                if (line && line.trim() !== "")
                    powerActionProc._outBuf = line.trim()
            }
        }
        onExited: function() {
            var raw = powerActionProc._outBuf
            var lbl = powerActionProc._actionLabel
            powerActionProc._outBuf = ""
            powerActionProc._actionLabel = ""
            var ok = false
            var err = ""
            try {
                var obj = JSON.parse(raw)
                ok = obj && obj.ok === true
                err = obj && obj.error ? String(obj.error) : ""
            } catch (e) {}
            if (ok) {
                paletteRoot.statusRaw = lbl
                paletteRoot.statusKey = ""
                paletteRoot.statusIsError = false
                if (paletteRoot.powerMode)
                    paletteRoot.runPowerQuery()
            } else {
                paletteRoot.statusRaw = err || "Action failed"
                paletteRoot.statusKey = ""
                paletteRoot.statusIsError = true
            }
        }
    }

    function _launchInTerminal(shellCmd) {
        var cmd = "for t in \"${TERMINAL:-}\" kitty foot alacritty wezterm ghostty konsole xterm; do " +
            "if [ -n \"$t\" ] && command -v \"$t\" >/dev/null 2>&1; then " +
            "case \"$t\" in " +
            "  kitty|alacritty|foot|konsole) exec \"$t\" -e sh -c \"$1\" ;; " +
            "  wezterm) exec wezterm start -- sh -c \"$1\" ;; " +
            "  *) exec \"$t\" -e sh -c \"$1\" ;; " +
            "esac; fi; done"
        Quickshell.execDetached(["sh", "-c", cmd, "--", shellCmd])
    }

    function runPowerQuery() {
        if (!paletteRoot.powerMode) {
            paletteRoot._powerItems = []
            paletteRoot._powerError = ""
            paletteRoot._powerLoading = false
            return
        }
        if (powerProc.running)
            powerProc.running = false
        paletteRoot._powerReqId++
        powerProc._reqId = paletteRoot._powerReqId
        powerProc._outBuf = ""
        paletteRoot._powerLoading = true
        paletteRoot._powerError = ""
        powerProc.command = ["python3", paletteRoot.powerScriptPath, paletteRoot.powerKind, paletteRoot.powerArg]
        powerProc.running = true
    }

    function scheduleSmartQuery() {
        paletteRoot._smartReqId++
        paletteRoot._userMovedSelection = false
        var q = paletteRoot.query.trim()
        if (paletteRoot.powerMode) {
            smartQueryTimer.stop()
            fileQueryTimer.stop()
            paletteRoot._smartInstant = null
            paletteRoot._smartItems = []
            paletteRoot._smartMode = ""
            paletteRoot._fileItems = []
            powerQueryTimer.restart()
            return
        }
        powerQueryTimer.stop()
        paletteRoot._powerItems = []
        paletteRoot._powerError = ""
        paletteRoot._powerLoading = false
        if (paletteRoot.fileMode) {
            smartQueryTimer.stop()
            paletteRoot._smartInstant = null
            paletteRoot._smartItems = []
            paletteRoot._smartMode = ""
            paletteRoot._fileReqId++
            if (paletteRoot.fileQuery.length < 2) {
                fileQueryTimer.stop()
                paletteRoot._fileItems = []
            } else {
                fileQueryTimer.restart()
            }
            return
        }
        fileQueryTimer.stop()
        paletteRoot._fileItems = []
        if (q.length === 0 || paletteRoot.commandMode || paletteRoot.helpVisible) {
            smartQueryTimer.stop()
            paletteRoot._smartInstant = null
            paletteRoot._smartItems = []
            paletteRoot._smartMode = ""
            return
        }
        // Instant evaluation for `=` prefix; 45ms debounce for general typing
        if (q.charAt(0) === "=") {
            smartQueryTimer.stop()
            paletteRoot.runSmartQuery()
        } else {
            smartQueryTimer.restart()
        }
    }

    function runFileQuery() {
        var fq = paletteRoot.fileQuery
        if (!paletteRoot.fileMode || fq.length < 2) {
            paletteRoot._fileItems = []
            return
        }
        var reqId = paletteRoot._fileReqId
        DaemonService.request("search", "files", {
            query: fq,
            limit: 25,
            maxCandidates: 500,
            budgetMs: 1200
        }, function(ok, data) {
            if (reqId !== paletteRoot._fileReqId || !paletteRoot.shown || paletteRoot.closing || !ok || !data)
                return
            paletteRoot._fileItems = Array.isArray(data.items) ? data.items : []
            paletteRoot.rebuild(false)
        }, 2500)
    }

    function runSmartQuery() {
        var q = paletteRoot.query.trim()
        if (q.length === 0 || paletteRoot.commandMode || paletteRoot.helpVisible)
            return
        var reqId = paletteRoot._smartReqId
        paletteRoot._smartInFlightId = reqId
        DaemonService.request("search", "query", { query: q, limit: 24 }, function(ok, data) {
            if (reqId !== paletteRoot._smartReqId || !paletteRoot.shown || paletteRoot.closing || !ok || !data)
                return
            paletteRoot._smartMode = String(data.mode || "")
            paletteRoot._smartInstant = data.instant || null
            paletteRoot._smartItems = Array.isArray(data.items) ? data.items : []
            paletteRoot.rebuild(false)
        }, 4000)
    }

    function copyInstantAnswer() {
        if (!paletteRoot._smartInstant)
            return
        var val = String(paletteRoot._smartInstant.copyValue || paletteRoot._smartInstant.title || "")
        if (val.length === 0)
            return
        ClipboardService.setText(val)
        paletteRoot.showStatus("palette.commandpalette.copied_value", { value: val }, false)
        paletteRoot.dismissOverlay()
    }

    // ========================================================================
    // Helpers
    // ========================================================================
    function joinList(value) {
        if (value === undefined || value === null)
            return ""
        if (typeof value === "string")
            return value
        var out = []
        for (var i = 0; i < value.length; ++i)
            out.push(String(value[i]))
        return out.join(" ")
    }

    function clearStatus() {
        paletteRoot.statusKey = ""
        paletteRoot.statusParams = ({})
        paletteRoot.statusRaw = ""
        paletteRoot.statusIsError = false
    }

    // showStatus(key, params, isError). The two-argument form
    // showStatus(key, isError) is also supported.
    function showStatus(key, params, isError) {
        if (typeof params === "boolean") {
            isError = params
            params = ({})
        }
        paletteRoot.statusKey = String(key || "")
        paletteRoot.statusParams = (params && typeof params === "object") ? params : ({})
        paletteRoot.statusRaw = ""
        paletteRoot.statusIsError = isError === true
        statusTimer.restart()
    }

    function _normAddress(address) {
        var value = String(address || "")
        if (value === "")
            return ""
        return value.indexOf("0x") === 0 ? value : ("0x" + value)
    }

    function workspaceKey(workspace) {
        if (!workspace)
            return "unknown"
        var raw = (workspace.id !== undefined && workspace.id !== null)
            ? workspace.id : NaN
        var numeric = Number(raw)
        if (!isNaN(numeric) && numeric >= 0)
            return String(numeric)
        var name = String(workspace.name !== undefined ? workspace.name : "")
        if (name !== "")
            return name
        var address = String(workspace.address !== undefined ? workspace.address : "")
        return address !== "" ? address : "unknown"
    }

    function workspaceMeta(workspace) {
        var ipc = (workspace && workspace.lastIpcObject) ? workspace.lastIpcObject : ({})
        var rawName = String(workspace && workspace.name !== undefined
            ? workspace.name
            : (ipc.name !== undefined ? ipc.name : ""))
        var type = String(ipc.type !== undefined ? ipc.type : "")
        var ipcId = Number(ipc.id)
        var numericId = (!isNaN(ipcId) && ipcId > 0) ? ipcId : -1
        var special = type === "special"
            || rawName === "special"
            || rawName.indexOf("special:") === 0
        var display = rawName
        if (special && display.indexOf("special:") === 0)
            display = display.substring(8)
        if (display === "" && numericId > 0)
            display = String(numericId)
        return {
            id: numericId,
            name: display,
            rawName: rawName,
            special: special,
            address: String(workspace && workspace.address !== undefined
                ? workspace.address : (ipc.address !== undefined ? ipc.address : ""))
        }
    }

    // ========================================================================
    // Static item catalogs
    // ========================================================================
    function makeActionItem(action) {
        return {
            kind: "item",
            category: "actions",
            id: "action:" + action.key,
            title: action.title,
            subtitle: action.subtitle,
            glyph: action.icon,
            iconSource: "",
            hay: PaletteData.fold(action.title + " " + action.subtitle + " "
                + action.keywords + " " + action.key),
            foldTitle: PaletteData.fold(action.title),
            handler: action.handler,
            payload: null,
            favoriteId: "action:" + action.key,
            recordable: true,
            danger: false
        }
    }

    function makeSettingItem(page) {
        return {
            kind: "item",
            category: "settings",
            id: "settings:" + page.page,
            title: page.title,
            subtitle: page.subtitle,
            glyph: page.icon,
            iconSource: "",
            hay: PaletteData.fold(page.title + " " + page.subtitle + " "
                + page.keywords + " " + page.page),
            foldTitle: PaletteData.fold(page.title),
            handler: "openSettingsPage",
            payload: page.page,
            favoriteId: "settings:" + page.page,
            recordable: true,
            danger: false
        }
    }

    function buildStaticMaps() {
        var actions = []
        var actionMap = ({})
        for (var i = 0; i < PaletteData.ACTIONS.length; ++i) {
            var action = PaletteData.ACTIONS[i]
            // Availability of storage-dependent actions is checked at dispatch
            // time, not at startup: WidgetStorage may finish loading later.
            var actionItem = paletteRoot.makeActionItem(action)
            actions.push(actionItem)
            actionMap[actionItem.id] = actionItem
        }
        paletteRoot._actionsList = actions
        paletteRoot._actionMap = actionMap

        var settings = []
        var settingsMap = ({})
        for (var j = 0; j < PaletteData.SETTINGS_PAGES.length; ++j) {
            var settingItem = paletteRoot.makeSettingItem(PaletteData.SETTINGS_PAGES[j])
            settings.push(settingItem)
            settingsMap[settingItem.id] = settingItem
        }
        paletteRoot._settingsList = settings
        paletteRoot._settingsMap = settingsMap
    }

    function makeWidgetAddItem(definition) {
        var description = String(definition.description || "")
        return {
            kind: "item",
            category: "widgets",
            id: "widget-add:" + definition.id,
            title: I18n.t("palette.commandpalette.add_widget_value", {
                name: String(definition.name || definition.id)
            }),
            subtitle: description !== "" ? description : String(definition.category || I18n.t("palette.commandpalette.widget")),
            glyph: String(definition.icon || "󰕮"),
            iconSource: "",
            hay: PaletteData.fold(I18n.t("palette.commandpalette.add_add_add_widget")
                + String(definition.name || "") + " " + description + " "
                + String(definition.category || "") + " " + String(definition.id || "")),
            foldTitle: PaletteData.fold(String(definition.name || definition.id)),
            handler: "addWidget",
            payload: String(definition.id || ""),
            favoriteId: "widget-add:" + definition.id,
            recordable: true,
            danger: false
        }
    }

    function widgetAddItems() {
        var out = []
        if (!WidgetStorage.writable)
            return out
        for (var i = 0; i < WidgetRegistry.definitions.length; ++i)
            out.push(paletteRoot.makeWidgetAddItem(WidgetRegistry.definitions[i]))
        return out
    }

    function widgetInstanceItems() {
        var out = []
        if (!WidgetStorage.writable)
            return out
        for (var i = 0; i < paletteRoot._instances.length; ++i) {
            var instance = paletteRoot._instances[i]
            out.push({
                kind: "item",
                category: "widgets",
                id: "widget-toggle:" + instance.instanceId,
                title: instance.enabled
                    ? I18n.t("palette.commandpalette.disable_widget_value", { name: instance.name })
                    : I18n.t("palette.commandpalette.enable_widget_value", { name: instance.name }),
                subtitle: instance.screen !== ""
                    ? I18n.t("palette.commandpalette.screen_state_subtitle", {
                        screen: instance.screen,
                        state: instance.enabled
                            ? I18n.t("palette.commandpalette.enabled")
                            : I18n.t("palette.commandpalette.disabled")
                    })
                    : (instance.enabled ? I18n.t("dashboardmenu.enabled") : I18n.t("dashboardmenu.disabled")),
                glyph: instance.enabled ? "󰐲" : "󰐳",
                iconSource: "",
                hay: PaletteData.fold(I18n.t("palette.commandpalette.widget_widget")
                    + instance.name + " " + instance.screen + " "
                    + (instance.enabled ? I18n.t("palette.commandpalette.on_off") : I18n.t("palette.commandpalette.off_enable"))),
                foldTitle: PaletteData.fold(instance.name),
                handler: "toggleWidget",
                payload: instance.instanceId,
                instanceId: instance.instanceId,
                enabledNow: instance.enabled,
                favoriteId: "",
                recordable: false,
                danger: false
            })
            out.push({
                kind: "item",
                category: "widgets",
                id: "widget-remove:" + instance.instanceId,
                title: I18n.t("palette.commandpalette.remove_widget_value", { name: instance.name }),
                subtitle: I18n.t("palette.commandpalette.confirmation_required_screen", {
                    screen: instance.screen !== ""
                        ? instance.screen
                        : I18n.t("palette.commandpalette.current_screen")
                }),
                glyph: "󰩹",
                iconSource: "",
                hay: PaletteData.fold(I18n.t("palette.commandpalette.widget_remove_remove_delete")
                    + instance.name + " " + instance.screen),
                foldTitle: PaletteData.fold(instance.name),
                handler: "removeWidget",
                payload: instance.instanceId,
                instanceId: instance.instanceId,
                favoriteId: "",
                recordable: false,
                danger: true
            })
        }
        return out
    }

    // ========================================================================
    // Application index (native Rust `qsua search apps`)
    // ========================================================================
    function requestAppsScan() {
        if (paletteRoot._appsLoading)
            return
        paletteRoot._appsLoading = true
        DaemonService.request("search", "apps", {}, function(ok, resp, err) {
            paletteRoot._appsLoading = false
            if (!ok || !resp) {
                console.warn("Palette: application scan failed:", err)
                return
            }
            var data = resp.data !== undefined ? resp.data : resp
            if (typeof data === "string") {
                try { data = JSON.parse(data) } catch (e) { return }
            }
            if (data) {
                paletteRoot.applyAppsScan(data)
            }
        }, 8000)
    }

    function ensureApps(force) {
        if (paletteRoot._appsLoading)
            return
        if (paletteRoot._appsReady && force !== true)
            return
        paletteRoot.requestAppsScan()
    }

    function makeAppItem(entry) {
        if (!entry)
            return null
        var id = String(entry.id || "")
        if (id === "")
            return null
        var title = String(entry.name || id)
        var nameDefault = String(entry.nameDefault || "")
        var generic = String(entry.genericName || "")
        var genericDefault = String(entry.genericNameDefault || "")
        var comment = String(entry.comment || "")
        var keywords = paletteRoot.joinList(entry.keywords)
        var categories = paletteRoot.joinList(entry.categories)
        var categoryWords = PaletteData.searchWords(categories)
        var categoryAliases = PaletteData.categoryAliases(entry.categories)
        var exec = String(entry.exec || "")
        var execName = String(entry.execName || "")
        var aliases = PaletteData.appAliases(id, title + " " + nameDefault)
        var subtitle = generic !== ""
            ? generic
            : (comment !== "" ? comment : categories)
        var icon = String(entry.icon || "")

        return {
            kind: "item",
            category: "apps",
            id: "app:" + id,
            desktopId: id,
            desktopPath: String(entry.desktopPath || ""),
            title: title,
            subtitle: subtitle,
            glyph: "󰀻",
            iconSource: icon !== "" ? Quickshell.iconPath(icon, true) : "",
            hay: PaletteData.fold(title + " " + nameDefault + " " + generic + " "
                + genericDefault + " " + comment + " " + keywords + " "
                + categories + " " + categoryWords + " " + categoryAliases + " "
                + aliases + " " + id + " " + exec + " " + execName),
            foldTitle: PaletteData.fold(title),
            handler: "launchApp",
            payload: id,
            favoriteId: "app:" + id,
            frecency: Number(entry.frecency || 0),
            recordable: true,
            danger: false
        }
    }

    function applyAppsScan(payload) {
        if (!payload || !Array.isArray(payload.apps))
            return false
        var signature = String(payload.signature || "")
        if (paletteRoot._appsReady && signature !== ""
                && signature === paletteRoot._appsSignature)
            return false

        var out = []
        var map = ({})
        var seen = ({})
        for (var i = 0; i < payload.apps.length; ++i) {
            var entry = payload.apps[i]
            if (!entry)
                continue
            var id = String(entry.id || "")
            if (id === "" || seen[id] === true)
                continue
            var item = paletteRoot.makeAppItem(entry)
            if (!item)
                continue
            seen[id] = true
            out.push(item)
            map[id] = item
        }
        out.sort(function(a, b) {
            var fa = Number(a.frecency || 0)
            var fb = Number(b.frecency || 0)
            if (fb !== fa)
                return fb - fa
            return String(a.title).localeCompare(String(b.title))
        })

        paletteRoot._apps = out
        paletteRoot._appMap = map
        paletteRoot._appsReady = true
        paletteRoot._appsSignature = signature
        if (paletteRoot.shown)
            paletteRoot.rebuild(true)
        return true
    }

    function onAppsScanFinished(exitCode) {
        paletteRoot._appsLoading = false
        if (exitCode !== 0) {
            console.warn("Palette: application scan failed:",
                String(appsScanErr.text || "").trim())
            return
        }
        var raw = String(appsScanOut.text || "").trim()
        if (raw === "") {
            console.warn("Palette: application scan returned no data")
            return
        }
        try {
            paletteRoot.applyAppsScan(JSON.parse(raw))
        } catch (error) {
            console.warn("Palette: cannot parse application scan:", String(error))
        }
    }

    // ========================================================================
    // Hyprland + widget snapshots (refreshed on open, never per keystroke)
    // ========================================================================
    function buildWindowItems() {
        var out = []
        var values = Hyprland.toplevels ? Hyprland.toplevels.values : []
        var seen = ({})
        for (var i = 0; i < values.length; ++i) {
            var toplevel = values[i]
            if (!toplevel)
                continue
            var address = paletteRoot._normAddress(toplevel.address)
            if (address === "" || seen[address] === true)
                continue
            seen[address] = true

            var ipc = toplevel.lastIpcObject || ({})
            var title = String(toplevel.title || "")
            var klass = String(ipc.class || "")
            var appId = toplevel.wayland ? String(toplevel.wayland.appId || "") : ""
            var app = klass !== "" ? klass : appId
            if (title === "" && app === "")
                continue

            var workspace = toplevel.workspace
                ? paletteRoot.workspaceKey(toplevel.workspace) : ""
            var monitor = toplevel.monitor ? String(toplevel.monitor.name || "") : ""
            var subtitle = []
            if (app !== "" && app !== title)
                subtitle.push(app)
            if (workspace !== "")
                subtitle.push(I18n.t("palette.commandpalette.workspace_value", {
                    workspace: workspace
                }))
            if (monitor !== "")
                subtitle.push(monitor)

            var display = title !== "" ? title : app
            var windowIcon = app !== ""
                ? Quickshell.iconPath(app.toLowerCase(), true) : ""
            out.push({
                kind: "item",
                category: "windows",
                id: "window:" + address,
                payload: address,
                title: display,
                subtitle: subtitle.join(" · "),
                hint: workspace !== "" ? workspace : "",
                glyph: "󰖯",
                iconSource: windowIcon,
                hay: PaletteData.fold(title + " " + klass + " " + appId + " "
                    + workspace + " " + monitor),
                foldTitle: PaletteData.fold(display),
                handler: "focusWindow",
                favoriteId: "",
                // Window addresses only live for one session; keeping them in
                // history would leave permanently unresolvable entries.
                recordable: false,
                danger: false
            })
        }
        out.sort(function(a, b) {
            return String(a.title).localeCompare(String(b.title))
        })
        return out
    }

    function buildWorkspaceItems() {
        var out = []
        var values = Hyprland.workspaces ? Hyprland.workspaces.values : []
        for (var i = 0; i < values.length; ++i) {
            var workspace = values[i]
            if (!workspace)
                continue
            var meta = paletteRoot.workspaceMeta(workspace)
            if (meta.name === "")
                continue
            var key = paletteRoot.workspaceKey(workspace)
            var subtitle = meta.special ? I18n.t("palette.commandpalette.special_workspace") : I18n.t("palette.commandpalette.workspace_2")
            var monitor = workspace.monitor
                ? String(workspace.monitor.name || "") : ""
            if (monitor !== "")
                subtitle += " · " + monitor
            if (workspace.focused === true)
                subtitle += I18n.t("palette.commandpalette.active")

            out.push({
                kind: "item",
                category: "workspaces",
                id: "workspace:" + key,
                payload: key,
                title: meta.special ? I18n.t("palette.commandpalette.special_prefix", { name: meta.name }) : meta.name,
                subtitle: subtitle,
                hint: meta.special ? "special" : (workspace.focused === true ? "active" : ""),
                glyph: meta.special ? "󰈉" : "󰍹",
                iconSource: "",
                hay: PaletteData.fold(meta.name + " " + meta.rawName + " " + key + " "
                    + subtitle + " " + monitor + I18n.t("palette.commandpalette.workspace_desk")),
                foldTitle: PaletteData.fold(meta.name),
                handler: "activateWorkspace",
                favoriteId: "",
                recordable: true,
                danger: false
            })
        }
        out.sort(function(a, b) {
            var an = Number(a.payload)
            var bn = Number(b.payload)
            if (!isNaN(an) && !isNaN(bn))
                return an - bn
            return String(a.payload).localeCompare(String(b.payload))
        })
        return out
    }

    function buildInstances() {
        var out = []
        if (!WidgetManager.loaded)
            return out
        var model = WidgetManager.instanceModel
        for (var i = 0; i < model.count; ++i) {
            var record = model.get(i)
            if (!record)
                continue
            var definition = WidgetRegistry.get(String(record.widgetId || ""))
            if (!definition)
                continue
            out.push({
                instanceId: String(record.instanceId || ""),
                widgetId: String(record.widgetId || ""),
                name: String(definition.name || record.widgetId || I18n.t("palette.commandpalette.widget")),
                enabled: record.instanceEnabled === true,
                screen: String(record.screenName || "")
            })
        }
        return out
    }

    function refreshSnapshots() {
        if (typeof Hyprland.refreshToplevels === "function")
            Hyprland.refreshToplevels()
        if (typeof Hyprland.refreshWorkspaces === "function")
            Hyprland.refreshWorkspaces()
        paletteRoot._windows = paletteRoot.buildWindowItems()
        paletteRoot._workspaces = paletteRoot.buildWorkspaceItems()
        paletteRoot._instances = paletteRoot.buildInstances()
    }

    // ========================================================================
    // Result assembly
    // ========================================================================
    function sourceItems(category) {
        if (category === "apps")
            return paletteRoot._apps
        if (category === "actions")
            return paletteRoot._actionsList
        if (category === "settings")
            return paletteRoot._settingsList
        if (category === "windows")
            return paletteRoot._windows
        if (category === "workspaces")
            return paletteRoot._workspaces
        if (category === "widgets") {
            var widgets = paletteRoot.widgetAddItems()
            var instances = paletteRoot.widgetInstanceItems()
            for (var i = 0; i < instances.length; ++i)
                widgets.push(instances[i])
            return widgets
        }
        return []
    }

    function categoryLabel(key) {
        for (var i = 0; i < PaletteData.CATEGORIES.length; ++i) {
            if (PaletteData.CATEGORIES[i].key === key)
                return PaletteData.CATEGORIES[i].label
        }
        return key
    }

    function findItem(id) {
        if (!id)
            return null
        if (id.indexOf("app:") === 0) {
            var appKey = id.substring(4)
            if (paletteRoot._appMap[appKey])
                return paletteRoot._appMap[appKey]
            if (appKey.length > 8 && appKey.slice(-8) === ".desktop") {
                var stripped = appKey.slice(0, -8)
                if (paletteRoot._appMap[stripped])
                    return paletteRoot._appMap[stripped]
            }
            return null
        }
        if (id.indexOf("action:") === 0)
            return paletteRoot._actionMap[id] || null
        if (id.indexOf("settings:") === 0)
            return paletteRoot._settingsMap[id] || null
        if (id.indexOf("widget-add:") === 0) {
            if (!WidgetStorage.writable)
                return null
            var definition = WidgetRegistry.get(id.substring("widget-add:".length))
            return definition ? paletteRoot.makeWidgetAddItem(definition) : null
        }
        if (id.indexOf("window:") === 0) {
            for (var i = 0; i < paletteRoot._windows.length; ++i) {
                if (paletteRoot._windows[i].id === id)
                    return paletteRoot._windows[i]
            }
            return null
        }
        if (id.indexOf("workspace:") === 0) {
            for (var j = 0; j < paletteRoot._workspaces.length; ++j) {
                if (paletteRoot._workspaces[j].id === id)
                    return paletteRoot._workspaces[j]
            }
            return null
        }
        return null
    }

    function resolveMany(ids, limit, used) {
        var out = []
        for (var i = 0; i < ids.length && out.length < limit; ++i) {
            var item = paletteRoot.findItem(ids[i])
            if (!item || used[item.id] === true)
                continue
            used[item.id] = true
            out.push(item)
        }
        return out
    }

    function hintRow(id, title, subtitle, glyph) {
        return {
            kind: "hint",
            id: id,
            title: title,
            subtitle: subtitle,
            glyph: glyph || "󰍉"
        }
    }

    function headerRow(title, count) {
        return { kind: "header", id: "header:" + title, title: title, count: count }
    }

    function idleRows() {
        if (activeCategory === "apps") {
            return [paletteRoot.hintRow("hint:apps",
                I18n.t("palette.commandpalette.start_typing_an_application_name"),
                I18n.t("palette.commandpalette.search_by_name_description_keywords_categori"),
                "󰀻")]
        }

        if (activeCategory === "widgets" && !WidgetStorage.writable) {
            return [paletteRoot.hintRow("hint:widgets-readonly",
                I18n.t("palette.commandpalette.widget_storage_unavailable"),
                I18n.t("palette.commandpalette.widgetstorage_cannot_modify_widgets_json_vie"),
                "󰩹")]
        }

        if (activeCategory !== "all") {
            var items = paletteRoot.sourceItems(activeCategory).slice()
            items.sort(function(a, b) {
                return String(a.title).localeCompare(String(b.title))
            })
            if (items.length === 0) {
                var title = I18n.t("palette.commandpalette.no_items")
                var subtitle = I18n.t("palette.commandpalette.nothing_in_this_category_yet")
                if (activeCategory === "windows") {
                    title = I18n.t("palette.commandpalette.no_open_windows")
                    subtitle = I18n.t("palette.commandpalette.hyprland_returned_no_windows")
                } else if (activeCategory === "workspaces") {
                    title = I18n.t("workspaceoverview.no_workspaces")
                    subtitle = I18n.t("palette.commandpalette.hyprland_returned_no_workspaces")
                }
                return [paletteRoot.hintRow("hint:empty-" + activeCategory, title, subtitle)]
            }
            return items.slice(0, 120)
        }

        var rows = []
        var used = ({})

        var favorites = paletteRoot.resolveMany(store.favorites, 12, used)
        if (favorites.length > 0) {
            rows.push(paletteRoot.headerRow(I18n.t("palette.commandpalette.favorites"), favorites.length))
            for (var i = 0; i < favorites.length; ++i)
                rows.push(favorites[i])
        }

        var recent = paletteRoot.resolveMany(store.history, 10, used)
        if (recent.length > 0) {
            rows.push(paletteRoot.headerRow(I18n.t("palette.commandpalette.recent"), recent.length))
            for (var j = 0; j < recent.length; ++j)
                rows.push(recent[j])
        }

        var quick = paletteRoot.resolveMany(PaletteData.QUICK_IDS, 20, used)
        if (quick.length > 0) {
            rows.push(paletteRoot.headerRow(I18n.t("palette.commandpalette.quick_actions"), quick.length))
            for (var k = 0; k < quick.length; ++k)
                rows.push(quick[k])
        }

        if (rows.length === 0) {
            return [paletteRoot.hintRow("hint:start",
                I18n.t("palette.commandpalette.start_typing_a_query"),
                I18n.t("palette.commandpalette.applications_shell_actions_settings_windows"),
                "󰍉")]
        }
        return rows
    }

    function searchRows() {
        var rows = []

        // Power prefixes mode: proc/kill, ssh, docker, svc
        if (paletteRoot.powerMode) {
            var pk = paletteRoot.powerKind
            var pTitle = pk === "proc" ? I18n.t("palette.commandpalette.power_proc_title")
                : (pk === "ssh" ? "SSH"
                : (pk === "docker" ? "Docker" : I18n.t("palette.commandpalette.power_svc_title")))

            if (paletteRoot._powerLoading && paletteRoot._powerItems.length === 0) {
                return [paletteRoot.hintRow("hint:power-load", pTitle, I18n.t("palette.commandpalette.power_loading"), "󰑐")]
            }
            if (paletteRoot._powerError !== "" && paletteRoot._powerItems.length === 0) {
                var errDesc = paletteRoot._powerError === "no_ssh_config"
                    ? I18n.t("palette.commandpalette.power_ssh_empty")
                    : (paletteRoot._powerError === "docker_not_installed"
                        ? I18n.t("palette.commandpalette.power_docker_missing")
                        : paletteRoot._powerError)
                return [paletteRoot.hintRow("hint:power-err", pTitle, errDesc, "󰀦")]
            }
            if (paletteRoot._powerItems.length === 0) {
                return [paletteRoot.hintRow("hint:power-empty", pTitle, I18n.t("wallpaperpicker.nothing_found"), "󰍉")]
            }

            rows.push(paletteRoot.headerRow(pTitle, paletteRoot._powerItems.length))
            for (var pi = 0; pi < paletteRoot._powerItems.length; ++pi) {
                var pItem = paletteRoot._powerItems[pi]
                if (!pItem) continue
                if (pk === "proc") {
                    var portStr = (Array.isArray(pItem.ports) && pItem.ports.length > 0)
                        ? ("  :" + pItem.ports.join(" :"))
                        : ""
                    rows.push({
                        kind: "item",
                        category: "power",
                        id: "proc:" + pItem.pid,
                        title: String(pItem.name) + " (PID " + pItem.pid + ")" + portStr,
                        subtitle: Number(pItem.rssMiB || 0).toFixed(1) + " MiB · " + String(pItem.cmd || ""),
                        glyph: "󰒋",
                        iconSource: "",
                        hint: "SIGTERM / Shift:KILL",
                        handler: "powerProcKill",
                        payload: { pid: Number(pItem.pid), name: String(pItem.name || "") },
                        favoriteId: "",
                        recordable: false,
                        danger: false
                    })
                } else if (pk === "ssh") {
                    var userPart = pItem.user ? (String(pItem.user) + "@") : ""
                    var portPart = pItem.port ? (":" + String(pItem.port)) : ""
                    rows.push({
                        kind: "item",
                        category: "power",
                        id: "ssh:" + pItem.host,
                        title: String(pItem.host),
                        subtitle: userPart + String(pItem.hostName || pItem.host) + portPart,
                        glyph: "󰣀",
                        iconSource: "",
                        hint: "ssh",
                        handler: "powerSshConnect",
                        payload: { host: String(pItem.host) },
                        favoriteId: "",
                        recordable: false,
                        danger: false
                    })
                } else if (pk === "docker") {
                    var isUp = pItem.running === true
                    rows.push({
                        kind: "item",
                        category: "power",
                        id: "docker:" + pItem.id,
                        title: String(pItem.name) + "  ·  " + String(pItem.state || ""),
                        subtitle: String(pItem.image || "") + (pItem.status ? (" · " + pItem.status) : ""),
                        glyph: isUp ? "󰡨" : "󰏤",
                        iconSource: "",
                        hint: isUp ? "Stop / Shift:Logs" : "Start / Shift:Logs",
                        handler: "powerDockerToggle",
                        payload: { id: String(pItem.id), name: String(pItem.name), running: isUp },
                        favoriteId: "",
                        recordable: false,
                        danger: false
                    })
                } else if (pk === "svc") {
                    var sUp = pItem.running === true
                    rows.push({
                        kind: "item",
                        category: "power",
                        id: "svc:" + pItem.unit,
                        title: String(pItem.unit) + "  ·  " + String(pItem.active || "") + "/" + String(pItem.sub || ""),
                        subtitle: String(pItem.description || ""),
                        glyph: sUp ? "󰒓" : "󰏤",
                        iconSource: "",
                        hint: "Restart / Shift:Logs",
                        handler: "powerSvcRestart",
                        payload: { unit: String(pItem.unit), running: sUp },
                        favoriteId: "",
                        recordable: false,
                        danger: false
                    })
                }
            }
            return rows
        }

        // Symbol / Emoji / Nerd Fonts picker mode (`:...` or `nf ...`)
        if (paletteRoot.symbolMode) {
            var syms = paletteRoot._smartItems || []
            if (syms.length > 0) {
                rows.push(paletteRoot.headerRow(I18n.t("palette.commandpalette.symbols_section"), syms.length))
                for (var si = 0; si < syms.length; ++si) {
                    var s = syms[si]
                    rows.push({
                        kind: "item",
                        category: "symbols",
                        id: String(s.id || ("sym:" + si)),
                        title: String(s.title || ""),
                        subtitle: String(s.subtitle || ""),
                        glyph: String(s.icon || "✨"),
                        iconSource: "",
                        hint: I18n.t("palette.commandpalette.enter_copy_short"),
                        handler: "copyValue",
                        copyValue: String(s.copyValue || ""),
                        payload: String(s.copyValue || ""),
                        favoriteId: "",
                        recordable: false,
                        danger: false
                    })
                }
                return rows
            }
            return [paletteRoot.hintRow("hint:no-symbols",
                I18n.t("wallpaperpicker.nothing_found"),
                I18n.t("palette.commandpalette.symbol_hint"),
                "✨")]
        }

        // Native Markdown notes full-text search matches (shown in "all" category)
        if (activeCategory === "all" && Array.isArray(paletteRoot._smartItems) && paletteRoot._smartItems.length > 0) {
            var noteRows = []
            for (var ni = 0; ni < paletteRoot._smartItems.length; ++ni) {
                var n = paletteRoot._smartItems[ni]
                if (!n || n.kind !== "note")
                    continue
                noteRows.push({
                    kind: "item",
                    category: "notes",
                    id: "note:" + String(n.id || ni),
                    title: String(n.title || ""),
                    subtitle: String(n.subtitle || ""),
                    glyph: String(n.icon || "󰈙"),
                    iconSource: "",
                    hint: I18n.t("sidepanel.tabs.notes"),
                    handler: "openNote",
                    payload: String(n.id || ""),
                    copyValue: String(n.copyValue || ""),
                    favoriteId: "",
                    recordable: false,
                    danger: false
                })
            }
            if (noteRows.length > 0) {
                rows.push(paletteRoot.headerRow(I18n.t("sidepanel.tabs.notes"), noteRows.length))
                for (var nj = 0; nj < noteRows.length; ++nj)
                    rows.push(noteRows[nj])
            }
        }

        if (paletteRoot.fileMode) {
            if (paletteRoot.fileQuery.length < 2) {
                return [paletteRoot.hintRow("hint:files-short",
                    I18n.t("palette.commandpalette.files_hint_title"),
                    I18n.t("palette.commandpalette.files_hint_desc"))]
            }
            if (paletteRoot._fileItems.length === 0) {
                return [paletteRoot.hintRow("hint:files-empty",
                    I18n.t("palette.commandpalette.files_no_matches"),
                    paletteRoot.fileQuery)]
            }
            var frows = [paletteRoot.headerRow(I18n.t("palette.commandpalette.files_header"), paletteRoot._fileItems.length)]
            for (var fi = 0; fi < paletteRoot._fileItems.length; ++fi) {
                var f = paletteRoot._fileItems[fi]
                if (!f) continue
                frows.push({
                    kind: "item",
                    category: "files",
                    id: "file:" + f.path,
                    title: String(f.name || f.path),
                    subtitle: String(f.dir || ""),
                    glyph: f.isDir ? "󰉋" : "󰈔",
                    iconSource: "",
                    hint: f.ext ? String(f.ext).toUpperCase() : (f.isDir ? "DIR" : "FILE"),
                    handler: "openFile",
                    payload: String(f.path || ""),
                    favoriteId: "",
                    recordable: false,
                    danger: false
                })
            }
            return frows
        }

        var categories = activeCategory === "all"
            ? ["apps", "actions", "settings", "windows", "workspaces", "widgets"]
            : [activeCategory]
        var caps = {
            apps: activeCategory === "all" ? 17 : 120,
            actions: activeCategory === "all" ? 10 : 80,
            settings: activeCategory === "all" ? 8 : 40,
            windows: activeCategory === "all" ? 10 : 80,
            workspaces: activeCategory === "all" ? 10 : 60,
            widgets: activeCategory === "all" ? 12 : 80
        }

        for (var c = 0; c < categories.length; ++c) {
            var category = categories[c]
            var source = paletteRoot.sourceItems(category)
            var matches = []
            for (var i = 0; i < source.length; ++i) {
                var score = PaletteData.scoreItem(source[i], paletteRoot.query)
                if (score > 0) {
                    if (category === "apps" && Number(source[i].frecency || 0) > 0)
                        score += Math.min(250, Math.round(Number(source[i].frecency) * 18))
                    source[i]._score = score
                    matches.push(source[i])
                }
            }
            if (category === "settings" && paletteRoot.query.trim().length > 0) {
                var deepLimit = activeCategory === "settings" ? 40 : 6
                var deepMinScore = activeCategory === "settings" ? 45 : 75
                var deepHits = SettingsSearch.searchSettings(paletteRoot.query, I18n.language, deepLimit, "")
                for (var dh = 0; dh < deepHits.length; ++dh) {
                    var hit = deepHits[dh]
                    if (!hit || hit.score < deepMinScore)
                        continue
                    matches.push({
                        kind: "item",
                        category: "settings",
                        id: "setting:" + hit.id,
                        title: hit.title,
                        subtitle: hit.section,
                        glyph: hit.icon || "󰒓",
                        iconSource: "",
                        hint: hit.pageLabel || "",
                        handler: "openSettingDeep",
                        payload: {
                            pageId: hit.pageId,
                            settingId: hit.id,
                            subTab: hit.subTab || ""
                        },
                        favoriteId: "",
                        recordable: false,
                        danger: false,
                        _score: hit.score * 4
                    })
                }
            }
            if (matches.length === 0)
                continue
            matches.sort(function(a, b) {
                if (b._score !== a._score)
                    return b._score - a._score
                return String(a.title).localeCompare(String(b.title))
            })
            var limit = caps[category] || 20
            if (activeCategory === "all")
                rows.push(paletteRoot.headerRow(paletteRoot.categoryLabel(category), matches.length))
            for (var m = 0; m < matches.length && m < limit; ++m)
                rows.push(matches[m])
        }

        if (rows.length === 0) {
            if (paletteRoot._smartInstant !== null)
                return []
            var q = paletteRoot.query.trim()
            return [paletteRoot.hintRow("hint:no-results",
                I18n.t("wallpaperpicker.nothing_found"),
                q !== ""
                    ? I18n.t("palette.commandpalette.no_results_for_query", { query: q })
                    : I18n.t("palette.commandpalette.try_a_different_query"),
                "󰍉")]
        }
        return rows
    }

    function helpRows() {
        var rows = [paletteRoot.headerRow(I18n.t("palette.commandpalette.keyboard_shortcuts"), PaletteData.SHORTCUTS.length)]
        for (var i = 0; i < PaletteData.SHORTCUTS.length; ++i) {
            var shortcut = PaletteData.SHORTCUTS[i]
            rows.push({
                kind: "help",
                id: "help:" + shortcut.keys,
                keys: shortcut.keys,
                title: shortcut.desc
            })
        }
        rows.push(paletteRoot.hintRow("hint:help-close",
            I18n.t("palette.commandpalette.esc_return_to_search"),
            I18n.t("palette.commandpalette.palette_stays_open_press_esc_again_to_close"),
            "󰌌"))
        return rows
    }

    function commandRows() {
        var raw = paletteRoot.query.substring(1)
        var parsed = PaletteData.parseCommand(paletteRoot.query)
        var suggestions = PaletteData.commandSuggestions(raw)
        var rows = []

        if (raw.trim() !== "") {
            if (parsed.ok) {
                rows.push({
                    kind: "item",
                    id: "cmd:execute",
                    title: I18n.t("palette.commandpalette.run_value", {
                        command: raw.trim()
                    }),
                    subtitle: I18n.t("palette.commandpalette.enter_run_command"),
                    glyph: "󰘳",
                    iconSource: "",
                    hay: "",
                    foldTitle: "",
                    handler: "executeParsed",
                    payload: paletteRoot.query,
                    favoriteId: "",
                    recordable: false,
                    danger: false
                })
            } else if (parsed.errorKey && parsed.errorKey.length > 0) {
                rows.push(paletteRoot.hintRow("hint:cmd-error",
                    I18n.t(parsed.errorKey, parsed.errorParams),
                    I18n.t("palette.commandpalette.keep_typing_or_choose_a_suggestion_below"), "󰅚"))
            }
        }

        rows.push(paletteRoot.headerRow(I18n.t("palette.commandpalette.commands"), suggestions.length))
        for (var i = 0; i < suggestions.length; ++i) {
            var suggestion = suggestions[i]
            rows.push({
                kind: "item",
                id: "cmdsuggest:" + suggestion.usage,
                title: suggestion.usage,
                subtitle: suggestion.desc,
                glyph: "󰆍",
                iconSource: "",
                hay: PaletteData.fold(suggestion.usage + " " + suggestion.desc),
                foldTitle: PaletteData.fold(suggestion.usage),
                handler: suggestion.complete ? "executeParsed" : "insertCommand",
                payload: suggestion.complete
                    ? "> " + String(suggestion.usage).replace(/^>\s*/, "")
                    : suggestion.fill,
                favoriteId: "",
                recordable: false,
                danger: false
            })
        }

        if (rows.length === 0) {
            return [paletteRoot.hintRow("hint:cmd",
                I18n.t("palette.commandpalette.command_mode"),
                I18n.t("palette.commandpalette.type_and_a_command_name_for_example_wifi_on"),
                "󰆍")]
        }
        return rows
    }

    function rebuild(keepSelection) {
        var previousId = (keepSelection && paletteRoot.selectedItem())
            ? paletteRoot.selectedItem().id : ""

        var nextRows
        if (paletteRoot.helpVisible)
            nextRows = paletteRoot.helpRows()
        else if (paletteRoot.commandMode)
            nextRows = paletteRoot.commandRows()
        else if (paletteRoot.query.trim() === "")
            nextRows = paletteRoot.idleRows()
        else
            nextRows = paletteRoot.searchRows()

        paletteRoot.rows = nextRows

        var index = -1
        if (previousId !== "") {
            for (var i = 0; i < nextRows.length; ++i) {
                if (nextRows[i].id === previousId && nextRows[i].kind === "item") {
                    index = i
                    break
                }
            }
        }
        if (index < 0)
            index = paletteRoot.firstSelectable()
        paletteRoot.selectedRow = index
        Qt.callLater(paletteRoot.ensureVisible)
    }

    function firstSelectable() {
        for (var i = 0; i < paletteRoot.rows.length; ++i) {
            if (paletteRoot.rows[i].kind === "item")
                return i
        }
        return -1
    }

    function selectedItem() {
        if (paletteRoot.selectedRow < 0 || paletteRoot.selectedRow >= paletteRoot.rows.length)
            return null
        var item = paletteRoot.rows[paletteRoot.selectedRow]
        return item && item.kind === "item" ? item : null
    }

    function moveSelection(delta) {
        paletteRoot._userMovedSelection = true
        // Build the list of selectable (item) row indices so that PageUp and
        // PageDown can jump by several entries while skipping headers/hints.
        var selectable = []
        for (var i = 0; i < paletteRoot.rows.length; ++i) {
            if (paletteRoot.rows[i].kind === "item")
                selectable.push(i)
        }
        if (selectable.length === 0)
            return

        var position = selectable.indexOf(paletteRoot.selectedRow)
        if (position < 0)
            position = delta > 0 ? -1 : selectable.length
        var target = Math.max(0, Math.min(selectable.length - 1,
            position + delta))
        paletteRoot.selectedRow = selectable[target]
        paletteRoot.ensureVisible()
    }

    function selectEdge(last) {
        if (last) {
            for (var i = paletteRoot.rows.length - 1; i >= 0; --i) {
                if (paletteRoot.rows[i].kind === "item") {
                    paletteRoot.selectedRow = i
                    paletteRoot.ensureVisible()
                    return
                }
            }
        } else {
            var first = paletteRoot.firstSelectable()
            if (first >= 0) {
                paletteRoot.selectedRow = first
                paletteRoot.ensureVisible()
            }
        }
    }

    function ensureVisible() {
        if (!resultList || paletteRoot.selectedRow < 0)
            return
        resultList.positionViewAtIndex(paletteRoot.selectedRow, ListView.Contain)
    }

    function selectCategory(key) {
        if (paletteRoot.commandMode) {
            paletteRoot.query = ""
            if (searchField)
                searchField.text = ""
        }
        paletteRoot.helpVisible = false
        paletteRoot.activeCategory = key
        paletteRoot.categoryTick++
        paletteRoot.rebuild(false)
    }

    function cycleCategory(delta) {
        if (paletteRoot.commandMode)
            return
        var index = 0
        for (var i = 0; i < PaletteData.CATEGORIES.length; ++i) {
            if (PaletteData.CATEGORIES[i].key === paletteRoot.activeCategory)
                index = i
        }
        var count = PaletteData.CATEGORIES.length
        index = ((index + delta) % count + count) % count
        paletteRoot.activeCategory = PaletteData.CATEGORIES[index].key
        paletteRoot.helpVisible = false
        paletteRoot.categoryTick++
        paletteRoot.rebuild(false)
    }

    function activateIndex(index) {
        if (index < 0 || index >= paletteRoot.rows.length)
            return
        var item = paletteRoot.rows[index]
        if (!item || item.kind !== "item")
            return
        if (item.danger === true) {
            paletteRoot.confirmItem = item
            return
        }
        paletteRoot.runItem(item)
    }

    function handleEnter() {
        if (paletteRoot.hasConfirm) {
            paletteRoot.confirmDanger()
            return
        }
        if (paletteRoot.helpVisible)
            return
        if (paletteRoot.commandMode) {
            var parsed = PaletteData.parseCommand(paletteRoot.query)
            if (parsed.ok) {
                paletteRoot.executeParsed(parsed)
                return
            }
            var current = paletteRoot.selectedItem()
            if (current && current.handler === "insertCommand")
                paletteRoot.runItem(current)
            else if (parsed.errorKey && parsed.errorKey.length > 0)
                paletteRoot.showStatus(parsed.errorKey, parsed.errorParams, true)
            else
                paletteRoot.showStatus("palette.commandpalette.incomplete_command", true)
            return
        }
        if (paletteRoot._smartInstant !== null && !paletteRoot._userMovedSelection) {
            paletteRoot.copyInstantAnswer()
            return
        }
        var item = paletteRoot.selectedItem()
        if (item)
            paletteRoot.activateIndex(paletteRoot.selectedRow)
    }

    function handleEscape() {
        if (paletteRoot.hasConfirm) {
            paletteRoot.confirmItem = null
            return
        }
        if (paletteRoot.helpVisible) {
            paletteRoot.helpVisible = false
            paletteRoot.rebuild(false)
            return
        }
        paletteRoot.dismissOverlay()
    }

    function toggleFavorite() {
        var item = paletteRoot.selectedItem()
        if (!item || !item.favoriteId) {
            paletteRoot.showStatus("palette.commandpalette.this_item_cannot_be_added_to_favorites", false)
            return
        }
        var added = store.toggleFavorite(item.favoriteId)
        paletteRoot.showStatus(added ? "palette.commandpalette.added_to_favorites" : "palette.commandpalette.removed_from_favorites", false)
        if (paletteRoot.query.trim() === "" && paletteRoot.activeCategory === "all")
            paletteRoot.rebuild(true)
    }

    function confirmDanger() {
        var item = paletteRoot.confirmItem
        paletteRoot.confirmItem = null
        if (!item)
            return
        paletteRoot.perform(item)
    }

    // ========================================================================
    // Safe executor
    // ========================================================================
    function runItem(item) {
        if (!item)
            return

        if (item.handler === "powerProcKill") {
            var pd = item.payload || ({})
            var sig = (paletteRoot._lastShiftEnter === true) ? "9" : "15"
            paletteRoot._lastShiftEnter = false
            powerActionProc._outBuf = ""
            powerActionProc._actionLabel = (sig === "9" ? "SIGKILL " : "SIGTERM ") + pd.name + " (" + pd.pid + ")"
            powerActionProc.command = ["python3", paletteRoot.powerScriptPath, "kill", String(pd.pid), sig]
            powerActionProc.running = true
            return
        }

        if (item.handler === "powerDockerToggle") {
            var dk = item.payload || ({})
            if (paletteRoot._lastShiftEnter === true) {
                paletteRoot._lastShiftEnter = false
                paletteRoot._closeThen(function() {
                    paletteRoot._launchInTerminal("docker logs -f --tail 100 " + dk.id)
                })
                return
            }
            var dCmd = dk.running ? "stop" : "start"
            Quickshell.execDetached(["docker", dCmd, String(dk.id)])
            paletteRoot.statusRaw = "docker " + dCmd + " " + dk.name
            paletteRoot.statusKey = ""
            paletteRoot.statusIsError = false
            powerQueryTimer.restart()
            return
        }

        if (item.handler === "powerSvcRestart") {
            var sv = item.payload || ({})
            if (paletteRoot._lastShiftEnter === true) {
                paletteRoot._lastShiftEnter = false
                paletteRoot._closeThen(function() {
                    paletteRoot._launchInTerminal("journalctl --user -u " + sv.unit + " -f -n 80")
                })
                return
            }
            Quickshell.execDetached(["systemctl", "--user", "restart", String(sv.unit)])
            paletteRoot.statusRaw = "restarted " + sv.unit
            paletteRoot.statusKey = ""
            paletteRoot.statusIsError = false
            powerQueryTimer.restart()
            return
        }

        if (item.handler === "insertCommand") {
            if (searchField) {
                searchField.text = String(item.payload || "")
                searchField.cursorPosition = searchField.text.length
                searchField.forceActiveFocus()
            }
            return
        }

        if (item.handler === "executeParsed") {
            paletteRoot.executeParsed(PaletteData.parseCommand(String(item.payload || "")))
            return
        }

        if (item.handler === "toggleWidget") {
            if (!WidgetStorage.writable) {
                paletteRoot.showStatus("palette.commandpalette.widgets_json_storage_unavailable", true)
                return
            }
            WidgetManager.setEnabled(item.instanceId, !item.enabledNow)
            paletteRoot.showStatus("palette.commandpalette.widget_state_changed")
            paletteRoot._instances = paletteRoot.buildInstances()
            paletteRoot.rebuild(true)
            return
        }

        if (item.handler === "removeWidget") {
            paletteRoot.confirmItem = item
            return
        }

        if (item.handler === "addWidget") {
            paletteRoot.addWidgetNow(String(item.payload || ""))
            return
        }

        if (item.handler === "launchApp") {
            var appId = String(item.payload || "")
            if (!appId || !paletteRoot._appMap[appId]) {
                paletteRoot.showStatus("palette.commandpalette.application_is_no_longer_available", true)
                return
            }
        }

        if (item.handler === "focusWindow") {
            var address = paletteRoot._normAddress(String(item.payload || ""))
            if (address === "") {
                paletteRoot.showStatus("palette.commandpalette.window_already_closed", true)
                return
            }
        }

        if (item.handler === "activateWorkspace") {
            if (!paletteRoot.findWorkspaceByKey(String(item.payload || ""))) {
                paletteRoot.showStatus("palette.commandpalette.workspace_not_found", true)
                return
            }
        }

        if (item.handler === "brightnessUp" || item.handler === "brightnessDown"
                || item.handler === "brightnessSet") {
            if (!BrightnessService.available) {
                paletteRoot.showStatus("palette.commandpalette.brightness_is_unavailable_on_this_display", true)
                return
            }
        }

        if (item.handler === "widgetEdit" && !WidgetStorage.writable) {
            paletteRoot.showStatus("palette.commandpalette.widgets_json_storage_unavailable", true)
            return
        }

        if (item.recordable !== false)
            store.record(item.id)

        paletteRoot._closeThen(function() {
            paletteRoot.perform(item)
        })
    }

    function executeParsed(parsed) {
        if (!parsed || !parsed.ok) {
            if (parsed && parsed.errorKey && parsed.errorKey.length > 0)
                paletteRoot.showStatus(parsed.errorKey, parsed.errorParams, true)
            else
                paletteRoot.showStatus("palette.commandpalette.incomplete_command", true)
            return
        }

        var item = {
            handler: parsed.action,
            payload: parsed.page || parsed.key || parsed.type || "",
            value: parsed.value,
            recordable: false
        }

        if (parsed.action === "activateWorkspace") {
            if (!paletteRoot.findWorkspaceByKey(String(parsed.key || ""))) {
                paletteRoot.showStatus("palette.commandpalette.workspace_not_found_value", {
                    workspace: parsed.key
                }, true)
                return
            }
        }

        if (parsed.action === "addWidget") {
            paletteRoot.addWidgetNow(String(parsed.type || ""))
            return
        }

        if (parsed.action === "brightnessUp" || parsed.action === "brightnessDown"
                || parsed.action === "brightnessSet") {
            if (!BrightnessService.available) {
                paletteRoot.showStatus("palette.commandpalette.brightness_is_unavailable_on_this_display", true)
                return
            }
        }

        paletteRoot._closeThen(function() {
            paletteRoot.perform(item)
        })
    }

    function launchApp(appId) {
        var id = String(appId || "").trim()
        if (id === "")
            return false
        // Launch completely detached with QuickShell-only env vars scrubbed;
        // surface any non-zero launch error via notify-send so failures never vanish silently.
        Quickshell.execDetached([
            "env",
            "-u", "__EGL_VENDOR_LIBRARY_FILENAMES",
            "-u", "MALLOC_ARENA_MAX",
            "-u", "MALLOC_TRIM_THRESHOLD_",
            paletteRoot.searchCtlPath, "search", "launch", id
        ])
        var existing = paletteRoot._appMap ? paletteRoot._appMap[id] : null
        if (existing) {
            existing.frecency = Number(existing.frecency || 0) + 1.0
            var list = paletteRoot._apps ? paletteRoot._apps.slice() : []
            list.sort(function(a, b) {
                var fa = Number(a.frecency || 0)
                var fb = Number(b.frecency || 0)
                if (fb !== fa)
                    return fb - fa
                return String(a.title).localeCompare(String(b.title))
            })
            paletteRoot._apps = list
        }
        return true
    }

    function perform(item) {
        if (!item)
            return
        var handler = String(item.handler || "")

        if (handler === "copyValue") {
            var val = String(item.copyValue || item.payload || "")
            if (val.length > 0)
                ClipboardService.setText(val)
        } else if (handler === "openFile") {
            var fp = String(item.payload || "")
            if (fp.length > 0)
                DaemonService.request("search", "open", { path: fp })
        } else if (handler === "revealFile") {
            var rp = String(item.payload || "")
            if (rp.length > 0)
                DaemonService.request("search", "reveal", { path: rp })
        } else if (handler === "openNote") {
            var noteId = String(item.payload || "")
            if (noteId.length > 0)
                NotesService.selectNote(noteId)
            if (paletteRoot.sidePanel && typeof paletteRoot.sidePanel.open === "function")
                paletteRoot.sidePanel.open("notes")
        } else if (handler === "powerSshConnect") {
            var sh = item.payload || ({})
            var host = String(sh.host || "").trim()
            if (host !== "")
                paletteRoot._launchInTerminal("ssh " + host + "; exec ${SHELL:-sh}")
        } else if (handler === "launchApp") {
            paletteRoot.launchApp(String(item.payload || ""))
        } else if (handler === "openControlCenter") {
            if (paletteRoot.controlCenter) paletteRoot.controlCenter.open()
        } else if (handler === "openSettingsPage") {
            SurfaceRouter.open("controlCenter", String(item.payload || "monitors"))
        } else if (handler === "openSettingDeep") {
            var p = item.payload || ({})
            SurfaceRouter.openSetting(
                String(p.pageId || "monitors"),
                String(p.settingId || ""),
                String(p.subTab || ""))
        } else if (handler === "openWorkspaceOverview") {
            if (paletteRoot.workspaceOverview) paletteRoot.workspaceOverview.open()
        } else if (handler === "openWallpaper") {
            if (paletteRoot.wallpaperPicker) paletteRoot.wallpaperPicker.open()
        } else if (handler === "shotRegion") {
            SurfaceRouter.open("shot", "region")
        } else if (handler === "shotPicker") {
            SurfaceRouter.open("shot", "picker")
        } else if (handler === "shotQr") {
            SurfaceRouter.open("shot", "qr")
        } else if (handler === "wifiMenu") {
            if (paletteRoot.topBar) paletteRoot.topBar.openPopup("wifi")
        } else if (handler === "wifiOn" || handler === "wifiOff") {
            WifiService.setWifi(handler === "wifiOn")
        } else if (handler === "btMenu") {
            if (paletteRoot.topBar) paletteRoot.topBar.openPopup("bluetooth")
        } else if (handler === "btOn" || handler === "btOff") {
            if (paletteRoot.topBar)
                paletteRoot.topBar.setBluetoothEnabled(handler === "btOn")
        } else if (handler === "audioMenu") {
            if (paletteRoot.topBar) paletteRoot.topBar.openPopup("audio")
        } else if (handler === "audioOut" || handler === "audioIn") {
            AudioService.lastTab = handler === "audioOut" ? "output" : "input"
            if (paletteRoot.topBar) paletteRoot.topBar.openPopup("audio")
        } else if (handler === "muteOutput" || handler === "unmuteOutput") {
            AudioService.setOutputMuted(handler === "muteOutput")
        } else if (handler === "muteInput" || handler === "unmuteInput") {
            AudioService.setInputMuted(handler === "muteInput")
        } else if (handler === "dndOn") {
            Config.setProp("Notifications.dnd", true)
        } else if (handler === "dndOff") {
            Config.setProp("Notifications.dnd", false)
        } else if (handler === "dndToggle") {
            Config.setProp("Notifications.dnd", !Config.notificationsDnd)
        } else if (handler === "notifications") {
            if (paletteRoot.topBar) paletteRoot.topBar.openPopup("notifications")
        } else if (handler === "mediaPanel") {
            if (paletteRoot.topBar) paletteRoot.topBar.openPopup("media")
        } else if (handler === "powerPanel") {
            if (paletteRoot.topBar) paletteRoot.topBar.openPowerPanel()
        } else if (handler === "lockScreen") {
            LockService.lockDeferred()
        } else if (handler === "brightnessUp" || handler === "brightnessDown") {
            BrightnessService.adjustBrightness(handler === "brightnessUp" ? 0.1 : -0.1)
        } else if (handler === "brightnessSet") {
            BrightnessService.setBrightnessPercent(Number(item.value))
        } else if (handler === "widgetManager") {
            if (paletteRoot.controlCenter) {
                paletteRoot.controlCenter.currentPage = "widgets"
                paletteRoot.controlCenter.open()
            }
        } else if (handler === "widgetEdit") {
            if (WidgetStorage.writable)
                WidgetManager.beginEdit(paletteRoot.targetScreen)
        } else if (handler === "animationsToggle") {
            Config.toggleAnimations()
        } else if (handler === "focusWindow") {
            paletteRoot.focusWindow(String(item.payload || ""))
        } else if (handler === "activateWorkspace") {
            paletteRoot.activateWorkspaceKey(String(item.payload || ""))
        } else if (handler === "addWidget") {
            paletteRoot.addWidgetNow(String(item.payload || ""))
        } else if (handler === "toggleWidget") {
            if (WidgetStorage.writable)
                WidgetManager.setEnabled(item.instanceId, !item.enabledNow)
        } else if (handler === "removeWidget") {
            if (WidgetStorage.writable)
                WidgetManager.removeWidget(item.instanceId)
            paletteRoot._instances = paletteRoot.buildInstances()
            paletteRoot.rebuild(true)
            paletteRoot.showStatus("palette.commandpalette.widget_removed")
        }
    }

    function findWorkspaceByKey(key) {
        var values = Hyprland.workspaces ? Hyprland.workspaces.values : []
        for (var i = 0; i < values.length; ++i) {
            var workspace = values[i]
            if (!workspace)
                continue
            var meta = paletteRoot.workspaceMeta(workspace)
            if (paletteRoot.workspaceKey(workspace) === key
                    || String(workspace.name || "") === key
                    || meta.name === key)
                return workspace
        }
        return null
    }

    function focusWindow(address) {
        var value = paletteRoot._normAddress(address)
        if (value === "")
            return
        if (Hyprland.usingLua)
            Hyprland.dispatch("hl.dsp.focus({window = hl.get_window(\"address:" + value + "\")})")
        else
            Hyprland.dispatch("focuswindow address:" + value)
    }

    function activateWorkspaceKey(key) {
        var workspace = paletteRoot.findWorkspaceByKey(key)
        if (!workspace)
            return
        if (typeof workspace.activate === "function")
            workspace.activate()
        else
            Hyprland.dispatch("workspace " + String(workspace.name || key))
    }

    function addWidgetNow(typeId) {
        var definition = WidgetRegistry.get(String(typeId || ""))
        if (!definition) {
            paletteRoot.showStatus("palette.commandpalette.unknown_widget_type_value", {
                type: typeId
            }, true)
            return
        }
        if (!WidgetStorage.writable) {
            paletteRoot.showStatus("palette.commandpalette.widgets_json_storage_unavailable", true)
            return
        }
        var screen = paletteRoot.targetScreen
        if (!screen && Quickshell.screens.length > 0)
            screen = Quickshell.screens[0]
        if (!screen) {
            paletteRoot.showStatus("palette.commandpalette.no_screen_available", true)
            return
        }
        WidgetManager.addWidget(String(definition.id), screen)
        paletteRoot._instances = paletteRoot.buildInstances()
        paletteRoot.showStatus("palette.commandpalette.widget_added_value", {
            name: String(definition.name || definition.id)
        })
        paletteRoot.rebuild(true)
    }

    // ========================================================================
    // Keyboard
    // ========================================================================
    property bool _lastShiftEnter: false

    function onSearchKey(event) {
        if (event.key === Qt.Key_Escape) {
            paletteRoot.handleEscape()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            paletteRoot._lastShiftEnter = !!(event.modifiers & Qt.ShiftModifier)
            paletteRoot.handleEnter()
            paletteRoot._lastShiftEnter = false
            event.accepted = true
            return
        }
        if ((event.modifiers & Qt.AltModifier) && event.key === Qt.Key_R && paletteRoot.powerMode) {
            var sel = paletteRoot.selectedItem()
            if (sel && sel.handler === "powerProcKill" && sel.payload) {
                powerActionProc._outBuf = ""
                powerActionProc._actionLabel = "renice +10 PID " + sel.payload.pid
                powerActionProc.command = ["python3", paletteRoot.powerScriptPath, "renice", String(sel.payload.pid)]
                powerActionProc.running = true
                event.accepted = true
                return
            }
            if (sel && sel.handler === "powerDockerToggle" && sel.payload) {
                Quickshell.execDetached(["docker", "restart", String(sel.payload.id)])
                paletteRoot.statusRaw = "docker restart " + sel.payload.name
                paletteRoot.statusKey = ""
                paletteRoot.statusIsError = false
                powerQueryTimer.restart()
                event.accepted = true
                return
            }
            if (sel && sel.handler === "powerSvcRestart" && sel.payload) {
                var act = sel.payload.running ? "stop" : "start"
                Quickshell.execDetached(["systemctl", "--user", act, String(sel.payload.unit)])
                paletteRoot.statusRaw = act + " " + sel.payload.unit
                paletteRoot.statusKey = ""
                paletteRoot.statusIsError = false
                powerQueryTimer.restart()
                event.accepted = true
                return
            }
        }
        if (event.key === Qt.Key_Up) {
            paletteRoot.moveSelection(-1)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Down) {
            paletteRoot.moveSelection(1)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_PageUp) {
            paletteRoot.moveSelection(-8)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_PageDown) {
            paletteRoot.moveSelection(8)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Home) {
            paletteRoot.selectEdge(false)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_End) {
            paletteRoot.selectEdge(true)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Tab) {
            paletteRoot.cycleCategory(event.modifiers & Qt.ShiftModifier ? -1 : 1)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Backtab) {
            paletteRoot.cycleCategory(-1)
            event.accepted = true
            return
        }
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_D) {
            paletteRoot.toggleFavorite()
            event.accepted = true
            return
        }
        if (event.text === "?" && searchField.text === "" && !paletteRoot.helpVisible) {
            paletteRoot.helpVisible = true
            paletteRoot.rebuild(false)
            event.accepted = true
        }
    }

    // ========================================================================
    // UI
    // ========================================================================
    Rectangle {
        anchors.fill: parent
        // Strictly transparent outside the card (alpha = 0.0) so Hyprland's
        // `blur = true, ignore_alpha = 0.1` blurs ONLY the card and keeps the
        // desktop behind it 100% sharp with zero fullscreen haze.
        color: "transparent"
        opacity: paletteRoot.shown ? 1 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.animEnabled ? paletteRoot.closeDuration : 0
                easing.type: Theme.easingStandard
            }
        }
        MouseArea {
            anchors.fill: parent
            onClicked: if (!Config.screenshotMode) paletteRoot.dismissOverlay()
        }
    }

    Rectangle {
        id: card
        width: Math.min(700, Math.max(520, parent.width - 96))
        height: Math.min(paletteRoot.cardMaxHeight,
            Math.max(paletteRoot.cardMinHeight, content.implicitHeight + 28))
        anchors.centerIn: parent
        radius: Theme.radiusXl
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.glassBorder
        clip: true
        opacity: paletteRoot.shown ? (paletteRoot.dragActive ? 0.12 : 1) : 0
        scale: paletteRoot.shown ? 1 : 0.96
        z: 5

        // Small lift on open/close. Animating a transform keeps the layout
        // stable and is cheaper than animating anchors.
        property real revealShift: paletteRoot.shown ? 0 : 14
        transform: Translate { y: card.revealShift }

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.animEnabled ? paletteRoot.closeDuration : 0
                easing.type: Theme.easingStandard
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animEnabled ? paletteRoot.closeDuration + 60 : 0
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                easing.overshoot: Theme.easingOvershoot
            }
        }
        Behavior on revealShift {
            NumberAnimation {
                duration: Theme.animEnabled ? paletteRoot.closeDuration + 60 : 0
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                easing.overshoot: Theme.easingOvershoot
            }
        }
        Behavior on height {
            NumberAnimation {
                duration: Theme.animFast
                easing.type: Theme.easingStandard
            }
        }

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.glassPopupSolid
            radius: card.radius
            border.width: 0
        }

        // Ambient glow only; no particles and no second border layer.
        ThemeEffectOverlay {
            radius: card.radius
            showParticles: false
            showBorder: false
            showGlow: true
            suspended: !paletteRoot.shown
        }

        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        ColumnLayout {
            id: content
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 14
            spacing: 10
            height: implicitHeight

            // ---------------- Search field ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: (paletteRoot.commandMode || searchField.activeFocus)
                    ? Theme.glassBorderFocus
                    : "transparent"

                Behavior on border.color {
                    ColorAnimation { duration: Theme.animFast }
                }

                Text {
                    id: searchIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: paletteRoot.commandMode ? "󰆍" : (paletteRoot.helpVisible ? "󰌌" : "󰍉")
                    color: paletteRoot.commandMode ? Theme.accent : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 16
                }

                Text {
                    id: placeholderText
                    anchors.left: searchIcon.right
                    anchors.leftMargin: 10
                    anchors.right: modeChip.left
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    visible: searchField.text.length === 0
                    text: paletteRoot.commandMode
                        ? I18n.t("palette.commandpalette.enter_a_command_after")
                        : (paletteRoot.helpVisible
                            ? I18n.t("palette.commandpalette.help_press_esc_to_go_back")
                            : I18n.t("palette.commandpalette.search_applications_actions_settings"))
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 15
                    elide: Text.ElideRight
                }

                TextInput {
                    id: searchField
                    anchors.left: searchIcon.right
                    anchors.leftMargin: 10
                    anchors.right: modeChip.left
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    height: parent.height
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    selectionColor: Theme.accent
                    selectedTextColor: Theme.textDark
                    font.family: Theme.fontFamily
                    font.pixelSize: 15
                    clip: true
                    selectByMouse: true
                    activeFocusOnTab: false
                    readOnly: paletteRoot.hasConfirm

                    onTextChanged: {
                        if (paletteRoot.query !== searchField.text) {
                            paletteRoot.query = searchField.text
                            if (paletteRoot.helpVisible && searchField.text !== "")
                                paletteRoot.helpVisible = false
                            paletteRoot.scheduleSmartQuery()
                            paletteRoot.rebuild(false)
                        }
                    }

                    Keys.onPressed: function(event) {
                        paletteRoot.onSearchKey(event)
                    }
                }

                Rectangle {
                    id: modeChip
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    visible: paletteRoot.powerMode || paletteRoot.commandMode || paletteRoot.helpVisible || paletteRoot.symbolMode || paletteRoot.calcMode
                    width: modeLabel.implicitWidth + 14
                    height: 20
                    radius: 10
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)

                    Text {
                        id: modeLabel
                        anchors.centerIn: parent
                        text: paletteRoot.powerMode ? paletteRoot.powerKind.toUpperCase()
                            : (paletteRoot.commandMode ? "CMD"
                            : (paletteRoot.helpVisible ? "?"
                            : (paletteRoot.symbolMode ? "SYM" : "CALC")))
                        color: Theme.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        font.bold: true
                        font.letterSpacing: 1
                    }
                }
            }

            // ---------------- Category chips ----------------
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                spacing: 4
                opacity: paletteRoot.commandMode ? 0.4 : 1

                Behavior on opacity {
                    NumberAnimation { duration: Theme.animFast }
                }

                Repeater {
                    model: {
                        var _lang = I18n.language
                        return PaletteData.CATEGORIES
                    }

                    Rectangle {
                        required property var modelData
                        readonly property bool active: paletteRoot.activeCategory === modelData.key
                                               && !paletteRoot.commandMode
                        implicitWidth: tabText.implicitWidth + 22
                        Layout.preferredWidth: implicitWidth
                        Layout.preferredHeight: 28
                        radius: Theme.radiusRound
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                      0.15 * Math.max(0.6, Theme.glassOpacity))
                            : (tabMouse.containsMouse ? Theme.glassCardHover : "transparent")

                        Behavior on color {
                            ColorAnimation { duration: Theme.animFast }
                        }

                        Text {
                            id: tabText
                            anchors.centerIn: parent
                            text: modelData.short
                            color: active ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.bold: active

                            Behavior on color {
                                ColorAnimation { duration: Theme.animFast }
                            }
                        }

                        MouseArea {
                            id: tabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: paletteRoot.selectCategory(modelData.key)
                        }
                    }
                }

                Item { Layout.fillWidth: true }
            }

            // ---------------- Instant Answer Banner (Calculator / Converter) ----------------
            Rectangle {
                id: instantBanner
                visible: paletteRoot._smartInstant !== null && !paletteRoot.helpVisible && !paletteRoot.commandMode
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? 64 : 0
                radius: Theme.radiusMd
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                               instantMouse.containsMouse ? 0.19 : 0.13)
                border.width: 1
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.38)

                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                MouseArea {
                    id: instantMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: paletteRoot.copyInstantAnswer()
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 12

                    Rectangle {
                        Layout.preferredWidth: 38
                        Layout.preferredHeight: 38
                        radius: Theme.radiusSm + 2
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                        Text {
                            anchors.centerIn: parent
                            text: paletteRoot._smartInstant ? String(paletteRoot._smartInstant.icon || "󰇀") : "󰇀"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 19
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Text {
                            Layout.fillWidth: true
                            text: paletteRoot._smartInstant ? String(paletteRoot._smartInstant.subtitle || "") : ""
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: paletteRoot._smartInstant ? String(paletteRoot._smartInstant.title || "") : ""
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 20
                            font.bold: true
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        implicitWidth: copyHintLbl.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                        Text {
                            id: copyHintLbl
                            anchors.centerIn: parent
                            text: I18n.t("palette.commandpalette.enter_copy_instant")
                            color: Theme.accent
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                            font.bold: true
                        }
                    }
                }
            }

            // ---------------- Results (single delegate for every category) ----------------
            ListView {
                id: resultList
                visible: paletteRoot.rows.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? Math.min(paletteRoot.listMaxHeight,
                    Math.max(paletteRoot.listMinHeight, paletteRoot.rowsHeight)) : 0
                clip: true
                model: paletteRoot.rows
                spacing: 1
                boundsBehavior: Flickable.StopAtBounds
                highlightFollowsCurrentItem: false

                // One short fade per category change. Deliberately not tied to
                // keystrokes: typing must never restart a list animation.
                Connections {
                    target: paletteRoot
                    function onCategoryTickChanged() {
                        if (Theme.animEnabled)
                            listFade.restart()
                    }
                }

                SequentialAnimation {
                    id: listFade
                    NumberAnimation {
                        target: resultList
                        property: "opacity"
                        from: 0.45
                        to: 1
                        duration: Math.max(90, Theme.animFast)
                        easing.type: Theme.easingStandard
                    }
                }

                ScrollBar.vertical: ScrollBar {
                    id: listScroll
                    policy: ScrollBar.AsNeeded
                    width: 5
                    contentItem: Rectangle {
                        implicitWidth: 4
                        radius: 2
                        color: Theme.glassBorderHover
                        opacity: listScroll.pressed ? 1 : 0.65
                    }
                }

                delegate: Item {
                    id: row

                    required property var modelData
                    required property int index

                    readonly property bool isHeader: modelData && modelData.kind === "header"
                    readonly property bool isHint: modelData && modelData.kind === "hint"
                    readonly property bool isHelp: modelData && modelData.kind === "help"
                    readonly property bool isItem: modelData && modelData.kind === "item"
                    readonly property bool selected: isItem && paletteRoot.selectedRow === index
                    readonly property bool favorited: isItem && modelData.favoriteId
                        && store.isFavorite(modelData.favoriteId)

                    width: resultList.width
                    height: isHeader ? 24 : (isHint ? 70
                        : (isHelp ? 32 : paletteRoot.rowItemHeight))

                    // Header
                    Item {
                        visible: row.isHeader
                        anchors.fill: parent

                        Text {
                            id: headerText
                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.isHeader ? String(row.modelData.title).toUpperCase() : ""
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                            font.bold: true
                            font.letterSpacing: 1.1
                        }

                        Text {
                            anchors.left: headerText.right
                            anchors.leftMargin: 7
                            anchors.verticalCenter: parent.verticalCenter
                            visible: row.isHeader && row.modelData.count !== undefined
                            text: row.isHeader ? String(row.modelData.count) : ""
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 9
                        }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.glassBorder
                            opacity: 0.22
                        }
                    }

                    // Empty / hint state
                    Item {
                        visible: row.isHint
                        anchors.fill: parent

                        Column {
                            anchors.centerIn: parent
                            width: parent.width - 48
                            spacing: 6

                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: row.isHint ? String(row.modelData.title || "") : ""
                                color: Theme.textSub
                                font.family: Theme.fontFamily
                                font.pixelSize: 13
                                font.bold: true
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: row.isHint ? String(row.modelData.subtitle || "") : ""
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    // Help / shortcut row
                    Item {
                        visible: row.isHelp
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8

                        Text {
                            id: helpKeys
                            width: 124
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.isHelp ? String(row.modelData.keys || "") : ""
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 9
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        Text {
                            anchors.left: helpKeys.right
                            anchors.leftMargin: 10
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.isHelp ? String(row.modelData.title || "") : ""
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    // Result row
                    Rectangle {
                        id: rowBackground
                        visible: row.isItem
                        readonly property bool isAppItem: row.isItem && row.modelData.category === "apps" && String(row.modelData.desktopId || "") !== ""
                        anchors.fill: parent
                        radius: Theme.radiusSm
                        color: row.selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                      0.11 * Math.max(0.6, Theme.glassOpacity))
                            : (rowMouse.containsMouse ? Theme.glassCardHover : "transparent")

                        Behavior on color {
                            ColorAnimation { duration: Theme.animFast }
                        }
                    }

                    // Thin accent marker instead of a full outline.
                    Rectangle {
                        width: 2
                        height: 18
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 1
                        color: Theme.accent
                        opacity: row.isItem && row.selected ? 1 : 0

                        Behavior on opacity {
                            NumberAnimation { duration: Theme.animFast }
                        }
                    }

                    Rectangle {
                        id: iconTile
                        visible: row.isItem
                        width: 32
                        height: 32
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 9
                        color: row.selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                      0.16 * Math.max(0.6, Theme.glassOpacity))
                            : Theme.glassCard
                        scale: row.selected ? 1.04 : 1

                        Behavior on color {
                            ColorAnimation { duration: Theme.animFast }
                        }
                        Behavior on scale {
                            NumberAnimation {
                                duration: Theme.animFast
                                easing.type: Theme.easingStandard
                            }
                        }

                        Image {
                            anchors.fill: parent
                            anchors.margins: 6
                            source: row.isItem ? String(row.modelData.iconSource || "") : ""
                            visible: source !== ""
                            fillMode: Image.PreserveAspectFit
                            sourceSize.width: 20
                            sourceSize.height: 20
                            asynchronous: true
                            cache: true
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: row.isItem && String(row.modelData.iconSource || "") === ""
                            text: row.isItem ? String(row.modelData.glyph || "󰀻") : ""
                            color: row.selected ? Theme.accent : Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 16

                            Behavior on color {
                                ColorAnimation { duration: Theme.animFast }
                            }
                        }
                    }

                    Item {
                        id: meta
                        visible: row.isItem
                        anchors.right: parent.right
                        anchors.rightMargin: row.isItem && String(row.modelData.favoriteId || "") !== ""
                            ? (rowBackground.isAppItem ? 58 : 32) : 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: metaRow.implicitWidth
                        height: 20

                        Row {
                            id: metaRow
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 7

                            Text {
                                visible: row.isItem && row.modelData.danger === true
                                text: "!"
                                color: Theme.accentRed
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                font.bold: true
                            }

                            Rectangle {
                                visible: row.isItem && String(row.modelData.hint || "") !== ""
                                width: hintText.implicitWidth + 10
                                height: 16
                                radius: 8
                                color: Qt.rgba(Theme.textMuted.r, Theme.textMuted.g, Theme.textMuted.b, 0.10)

                                Text {
                                    id: hintText
                                    anchors.centerIn: parent
                                    text: row.isItem ? String(row.modelData.hint || "") : ""
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 8
                                    font.bold: true
                                }
                            }
                        }
                    }

                    Column {
                        visible: row.isItem
                        anchors.left: iconTile.right
                        anchors.leftMargin: 10
                        anchors.right: meta.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            width: parent.width
                            text: row.isItem ? String(row.modelData.title || "") : ""
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 13
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: row.isItem ? String(row.modelData.subtitle || "") : ""
                            visible: text !== ""
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: row.isItem
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: row.isItem ? Qt.PointingHandCursor : Qt.ArrowCursor

                        property real pressX: 0
                        property real pressY: 0
                        property bool startedDrag: false

                        onEntered: {
                            if (row.isItem)
                                paletteRoot.selectedRow = row.index
                        }
                        onPressed: function(mouse) {
                            paletteRoot.appCtxItem = null
                            startedDrag = false
                            if (!row.isItem) return
                            paletteRoot.selectedRow = row.index
                            if (mouse.button === Qt.RightButton && rowBackground.isAppItem) {
                                paletteRoot.openAppContextMenu(row.modelData, mouse, row)
                                return
                            }
                            pressX = mouse.x
                            pressY = mouse.y
                        }
                        onPositionChanged: function(mouse) {
                            if (!rowBackground.isAppItem || startedDrag || !(mouse.buttons & Qt.LeftButton))
                                return
                            var dx = mouse.x - pressX
                            var dy = mouse.y - pressY
                            if (dx * dx + dy * dy >= 64) {
                                startedDrag = true
                                paletteRoot.beginAppDrag(row.modelData)
                            }
                        }
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.LeftButton && !startedDrag && row.isItem)
                                paletteRoot.activateIndex(row.index)
                        }
                    }

                    // Compact quick-add button ("Add to desktop") on hovered/selected app rows
                    Item {
                        id: addDeskBtn
                        visible: rowBackground.isAppItem && (row.selected || rowMouse.containsMouse || addDeskMouse.containsMouse)
                        width: 22
                        height: 22
                        anchors.right: favButton.left
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter

                        Text {
                            anchors.centerIn: parent
                            text: "󰍹"
                            color: addDeskMouse.containsMouse ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        }

                        ToolTip.visible: addDeskMouse.containsMouse
                        ToolTip.delay: 400
                        ToolTip.text: I18n.t("palette.addToDesktop")

                        MouseArea {
                            id: addDeskMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: paletteRoot.addAppToDesktop(row.modelData)
                        }
                    }

                    // Favorite toggle button. Declared after the row MouseArea
                    // so it sits on top and receives its own clicks; the state
                    // star itself updates through the PaletteStore binding.
                    Item {
                        id: favButton
                        visible: row.isItem && String(row.modelData.favoriteId || "") !== ""
                        width: 22
                        height: 22
                        anchors.right: parent.right
                        anchors.rightMargin: 7
                        anchors.verticalCenter: parent.verticalCenter

                        Text {
                            anchors.centerIn: parent
                            text: row.favorited ? "󰓎" : "󰓏"
                            color: row.favorited
                                ? Theme.accent
                                : (favMouse.containsMouse ? Theme.textSub : Theme.textMuted)
                            font.family: Theme.fontMono
                            font.pixelSize: 14

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        }

                        MouseArea {
                            id: favMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!row.isItem || !row.modelData.favoriteId)
                                    return
                                var added = store.toggleFavorite(row.modelData.favoriteId)
                                paletteRoot.showStatus(added
                                    ? "palette.commandpalette.added_to_favorites"
                                    : "palette.commandpalette.removed_from_favorites", false)
                                // The idle "all" view starts with a Favorites
                                // section, so refresh it when it is on screen.
                                if (paletteRoot.query.trim() === ""
                                        && paletteRoot.activeCategory === "all")
                                    paletteRoot.rebuild(true)
                            }
                        }
                    }
                }
            }

            // ---------------- Footer ----------------
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 30

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: Theme.glassBorder
                    opacity: 0.22
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.topMargin: 1
                    anchors.leftMargin: 2
                    anchors.rightMargin: 2
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: paletteRoot.statusMessage !== ""
                            ? paletteRoot.statusMessage
                            : (!store.available
                                ? I18n.t("palette.commandpalette.palette_json_is_unavailable_history_and_favo")
                                : paletteRoot.footerHint)
                        color: (paletteRoot.statusIsError || !store.available)
                            ? Theme.accentRed
                            : (paletteRoot.statusMessage !== "" ? Theme.accent : Theme.textMuted)
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }

                    Text {
                        text: paletteRoot.hasConfirm
                            ? ""
                            : (paletteRoot.activeCategory === "all" && paletteRoot.query === ""
                                ? "SUPER + D" : paletteRoot.activeLabel)
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: 8
                        font.bold: true
                        font.letterSpacing: 0.8
                    }
                }
            }
        }

        // ---------------- Confirmation overlay ----------------
        Rectangle {
            id: confirmOverlay
            anchors.fill: parent
            z: 40
            visible: paletteRoot.hasConfirm
            color: Qt.rgba(0, 0, 0, Theme.isLightTheme ? 0.22 : 0.38)

            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            Rectangle {
                width: Math.min(440, parent.width - 48)
                height: confirmColumn.implicitHeight + 30
                anchors.centerIn: parent
                radius: Theme.radiusLg
                color: Theme.glassPopupSolid
                border.width: 1
                border.color: Theme.glassBorder

                ColumnLayout {
                    id: confirmColumn
                    anchors.fill: parent
                    anchors.margins: 15
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: paletteRoot.confirmItem ? String(paletteRoot.confirmItem.title || I18n.t("palette.commandpalette.confirm_action")) : ""
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 14
                        font.bold: true
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        Layout.fillWidth: true
                        text: paletteRoot.confirmItem
                            ? String(paletteRoot.confirmItem.subtitle || I18n.t("palette.commandpalette.this_action_cannot_be_undone"))
                            : ""
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: cancelText.implicitWidth + 24
                            implicitHeight: 30
                            radius: Theme.radiusSm
                            color: cancelMouse.containsMouse ? Theme.glassCardHover : Theme.glassCard
                            border.width: 1
                            border.color: Theme.glassBorder

                            Text {
                                id: cancelText
                                anchors.centerIn: parent
                                text: I18n.t("wifimenu.cancel")
                                color: Theme.textSub
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                            }

                            MouseArea {
                                id: cancelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: paletteRoot.confirmItem = null
                            }
                        }

                        Rectangle {
                            implicitWidth: confirmText.implicitWidth + 24
                            implicitHeight: 30
                            radius: Theme.radiusSm
                            color: confirmMouse.containsMouse
                                ? Theme.accentHover : Theme.accent

                            Text {
                                id: confirmText
                                anchors.centerIn: parent
                                text: I18n.t("palette.commandpalette.confirm")
                                color: Theme.textDark
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.bold: true
                            }

                            MouseArea {
                                id: confirmMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: paletteRoot.confirmDanger()
                            }
                        }
                    }
                }
            }
        }
    }

    // Dedicated non-recycled Wayland Drag.Automatic carrier (keeps QDrag alive
    // while CommandPalette fades to 12% opacity and passes pointer input through).
    Item {
        id: appDragCarrier
        visible: false
        Drag.dragType: Drag.Automatic
        Drag.supportedActions: Qt.CopyAction
        Drag.proposedAction: Qt.CopyAction
        Drag.imageSourceSize: Qt.size(44, 44)
        Drag.onDragFinished: function(dropAction) {
            paletteRoot.dragActive = false
            if (dropAction !== Qt.IgnoreAction)
                paletteRoot.close()
        }
    }

    // Right-click context menu on app rows ("Add to desktop")
    Item {
        visible: paletteRoot.appCtxItem !== null
        anchors.fill: parent
        z: 40

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPressed: paletteRoot.appCtxItem = null
        }

        Rectangle {
            width: Math.max(210, appCtxRow.implicitWidth + 28)
            height: 38
            x: Math.max(10, Math.min(paletteRoot.width - width - 10, paletteRoot.appCtxX))
            y: Math.max(10, Math.min(paletteRoot.height - height - 10, paletteRoot.appCtxY))
            radius: Theme.radiusSm
            color: Theme.glassPopupSolid
            border.width: Theme.hairline
            border.color: Theme.glassBorder

            Rectangle {
                anchors.fill: parent
                anchors.margins: 4
                radius: 6
                color: appCtxMa.containsMouse ? Theme.glassCardHover : "transparent"

                RowLayout {
                    id: appCtxRow
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    Text {
                        text: "󰍹"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                    }
                    Text {
                        text: I18n.t("palette.addToDesktop")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.weight: Theme.fontWeightMedium
                    }
                }

                MouseArea {
                    id: appCtxMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: paletteRoot.addAppToDesktop(paletteRoot.appCtxItem)
                }
            }
        }
    }

    Connections {
        target: I18n
        function onLanguageChanged() {
            PaletteData.refreshTranslations()
            paletteRoot.buildStaticMaps()
            if (paletteRoot.shown)
                paletteRoot.rebuild(true)
        }
    }

    Component.onCompleted: {
        paletteRoot.buildStaticMaps()
    }
}
