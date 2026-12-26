pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// CursorManager — UI-facing coordinator for the Cursor settings page.
// Cursor discovery, Xcursor/Hyprcursor preview extraction, safe archive
// installation, collection downloads and Hyprland socket apply are handled
// natively by `bin/qsua cursor`. No cursor daemon is created.
QtObject {
    id: root

    readonly property string helperBin: Quickshell.shellDir + "/bin/qsua"
    readonly property var sizes: [24, 32, 40, 48, 64]

    readonly property var collection: [
        { key: "bibata-modern-classic", name: "Bibata Modern Classic", installedNames: ["Bibata-Modern-Classic"] },
        { key: "bibata-modern-ice", name: "Bibata Modern Ice", installedNames: ["Bibata-Modern-Ice"] },
        { key: "bibata-original-classic", name: "Bibata Original Classic", installedNames: ["Bibata-Original-Classic"] },
        { key: "breeze", name: "Breeze", installedNames: ["breeze_cursors", "Breeze", "Breeze Dark"] },
        { key: "breeze-snow", name: "Breeze Snow", installedNames: ["Breeze_Snow", "Breeze Snow", "breeze-snow-cursor"] },
        { key: "adwaita", name: "Adwaita", installedNames: ["Adwaita"] },
        { key: "capitaine-cursors", name: "Capitaine Cursors", installedNames: ["capitaine-cursors", "Capitaine Cursors"] },
        { key: "nordzy", name: "Nordzy", installedNames: ["Nordzy-cursors", "Nordzy"] },
        { key: "vimix-cursors", name: "Vimix Cursors", installedNames: ["Vimix-cursors", "Vimix Cursors"] },
        { key: "dracula-cursors", name: "Dracula Cursors", installedNames: ["Dracula-cursors"] }
    ]

    // ---------- Scan state ----------
    property var themes: []
    property bool scanning: false
    property bool _scanQueued: false
    property string scanError: ""

    // ---------- Apply state ----------
    property bool applying: false
    property string applyStatus: ""
    property string applyError: ""
    property string applyWarning: ""

    // ---------- Local install state ----------
    property bool installing: false
    property string installStatus: ""
    property string installError: ""

    // ---------- Native chooser state ----------
    property bool picking: false
    property string pickError: ""
    signal pathPicked(string path)

    // ---------- Collection download state ----------
    property bool downloading: false
    property real downloadProgress: 0
    property string downloadSummary: ""
    property string downloadError: ""
    property var collectionStates: ({})

    // Internal guards.
    property bool _suppressReapply: false
    property bool _reapplyQueued: false
    property bool _reapplyRunning: false
    property int _reapplyAttempts: 0
    property Timer _reapplyRetryTimer: Timer {
        interval: 1200
        repeat: false
        onTriggered: root._reapplySaved()
    }

    // ---------- Helpers ----------
    function normalizeSize(size) {
        var n = Number(size)
        return root.sizes.indexOf(n) >= 0 ? n : -1
    }

    function themeById(themeId) {
        var list = root.themes
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].id === themeId)
                return list[i]
        }
        return null
    }

    function displayName(themeId) {
        var theme = root.themeById(themeId)
        return theme ? String(theme.name || theme.id) : String(themeId || "")
    }

    readonly property string defaultThemeId: {
        var list = root.themes
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && (String(list[i].id).toLowerCase() === "adwaita"
                    || String(list[i].name).toLowerCase() === "adwaita"))
                return list[i].id
        }
        return "default"
    }

    function isCollectionInstalled(item) {
        if (!item)
            return false
        var names = item.installedNames || []
        var list = root.themes
        for (var i = 0; i < list.length; ++i) {
            var theme = list[i]
            if (!theme) continue
            for (var n = 0; n < names.length; ++n) {
                var wanted = String(names[n] || "").toLowerCase()
                if (wanted !== "" && (String(theme.id).toLowerCase() === wanted
                        || String(theme.name).toLowerCase() === wanted))
                    return true
            }
        }
        return false
    }

    readonly property int collectionMissingCount: {
        var count = 0
        var items = root.collection
        for (var i = 0; i < items.length; ++i) {
            if (!root.isCollectionInstalled(items[i]))
                count++
        }
        return count
    }

    function collectionStateFor(key) {
        var states = root.collectionStates
        return states && states[key] ? states[key] : null
    }

    // ---------- Scan ----------
    function scan() {
        if (root.scanning) {
            root._scanQueued = true
            return
        }
        root.scanning = true
        root.scanError = ""
        scanProc.running = false
        scanProc.running = true
    }

    property Process scanProc: Process {
        id: scanProc
        command: [root.helperBin, "cursor", "scan"]
        stdout: StdioCollector { id: scanOut; waitForEnd: true }
        stderr: StdioCollector { id: scanErr; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            root.scanning = false
            var data = null
            try {
                data = JSON.parse(String(scanOut.text || ""))
            } catch (e) {
                data = null
            }
            if (exitCode === 0 && data && data.ok) {
                root.themes = Array.isArray(data.themes) ? data.themes : []
                root.scanError = ""
            } else {
                if (data && Array.isArray(data.themes) && data.themes.length > 0)
                    root.themes = data.themes
                root.scanError = (data && data.error) || String(scanErr.text || "").trim()
                        || I18n.t("cursor.scan_failed")
            }
            if (root._scanQueued) {
                root._scanQueued = false
                Qt.callLater(function() { root.scan() })
            }
        }
    }

    // ---------- Apply ----------
    function applyTheme(themeId, size) {
        if (root.applying || root.downloading || root.installing)
            return false
        var id = String(themeId === undefined || themeId === null ? "" : themeId).trim()
        var normalizedSize = root.normalizeSize(size)
        root.applyStatus = ""
        root.applyWarning = ""
        if (id === "") {
            root.applyError = I18n.t("cursor.choose_theme")
            return false
        }
        if (normalizedSize < 0) {
            root.applyError = I18n.t("cursor.invalid_size")
            return false
        }
        root.applyError = ""
        root._reapplyRetryTimer.stop()
        root._reapplyAttempts = 0
        root.applying = true
        root._reapplyRunning = false
        applyProc.theme = id
        applyProc.sizeValue = normalizedSize
        applyProc.persist = true
        applyProc.silent = false
        applyProc.command = [root.helperBin, "cursor", "apply", id, String(normalizedSize)]
        applyProc.running = false
        applyProc.running = true
        return true
    }

    function resetToDefault() {
        return root.applyTheme(root.defaultThemeId, 24)
    }

    // Re-apply the persisted selection after QuickShell/Hyprland restarts.
    function _reapplySaved() {
        if (root._suppressReapply)
            return
        var theme = String(Config.cursorTheme || "").trim()
        if (theme === "")
            return
        if (root.applying || root._reapplyRunning) {
            root._reapplyQueued = true
            return
        }
        var size = root.normalizeSize(Config.cursorSize)
        if (size < 0)
            size = 24
        root._reapplyRunning = true
        root.applying = true
        applyProc.theme = theme
        applyProc.sizeValue = size
        applyProc.persist = false
        applyProc.silent = true
        applyProc.command = [root.helperBin, "cursor", "apply", theme, String(size)]
        applyProc.running = false
        applyProc.running = true
    }

    property Process applyProc: Process {
        id: applyProc
        property string theme: ""
        property int sizeValue: 24
        property bool persist: false
        property bool silent: false
        stdout: StdioCollector { id: applyOut; waitForEnd: true }
        stderr: StdioCollector { id: applyErr; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            var wasSilent = applyProc.silent
            var persist = applyProc.persist
            var theme = applyProc.theme
            var size = applyProc.sizeValue
            var data = null
            try {
                data = JSON.parse(String(applyOut.text || ""))
            } catch (e) {
                data = null
            }
            root.applying = false
            var ok = exitCode === 0 && data && data.ok === true
            if (ok) {
                var warnings = Array.isArray(data.warnings) ? data.warnings.join(" · ") : ""
                if (persist) {
                    root._suppressReapply = true
                    Config.setCursorSettings(theme, size)
                    Qt.callLater(function() { root._suppressReapply = false })
                }
                if (!wasSilent) {
                    root.applyError = ""
                    root.applyStatus = I18n.t("cursor.applied_message", {
                        theme: root.displayName(theme),
                        size: size
                    })
                    root.applyWarning = warnings
                }
            } else {
                var message = (data && data.error) || String(applyErr.text || "").trim()
                        || I18n.t("cursor.apply_failed")
                if (!wasSilent) {
                    root.applyStatus = ""
                    root.applyWarning = ""
                    root.applyError = message
                }
            }
            if (wasSilent) {
                root._reapplyRunning = false
                if (ok) {
                    root._reapplyAttempts = 0
                } else if (root._reapplyAttempts < 3) {
                    // Hyprland may still be starting up during session login.
                    root._reapplyAttempts += 1
                    root._reapplyRetryTimer.restart()
                } else {
                    root._reapplyAttempts = 0
                    root.applyStatus = ""
                    root.applyWarning = ""
                    root.applyError = message
                }
            }
            if (root._reapplyQueued) {
                root._reapplyQueued = false
                Qt.callLater(function() { root._reapplySaved() })
            }
        }
    }

    // ---------- Local install ----------
    function installLocal(path) {
        if (root.installing || root.applying || root.downloading)
            return false
        var value = String(path === undefined || path === null ? "" : path).trim()
        root.installStatus = ""
        if (value === "") {
            root.installError = I18n.t("cursor.install_path_required")
            return false
        }
        root.installError = ""
        root.installing = true
        root.installStatus = I18n.t("cursor.installing")
        installProc.command = [root.helperBin, "cursor", "install", value]
        installProc.running = false
        installProc.running = true
        return true
    }

    property Process installProc: Process {
        id: installProc
        stdout: StdioCollector { id: installOut; waitForEnd: true }
        stderr: StdioCollector { id: installErr; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            root.installing = false
            var data = null
            try {
                data = JSON.parse(String(installOut.text || ""))
            } catch (e) {
                data = null
            }
            if (exitCode === 0 && data && data.ok) {
                var item = (Array.isArray(data.installed) && data.installed.length > 0) ? data.installed[0] : null
                var name = item ? String(item.name || item.id) : ""
                root.installError = ""
                root.installStatus = I18n.t("cursor.install_success", { name: name })
                root.scan()
            } else {
                root.installStatus = ""
                root.installError = (data && data.error) || String(installErr.text || "").trim()
                        || I18n.t("cursor.install_failed")
            }
        }
    }

    // ---------- Native file/folder chooser ----------
    function choosePath(kind) {
        if (root.picking || root.installing || root.downloading)
            return
        root.pickError = ""
        root.picking = true
        pickProc.command = [root.helperBin, "cursor", "pick", kind === "folder" ? "folder" : "archive"]
        pickProc.running = false
        pickProc.running = true
    }

    property Process pickProc: Process {
        id: pickProc
        stdout: StdioCollector { id: pickOut; waitForEnd: true }
        stderr: StdioCollector { id: pickErr; waitForEnd: true }
        onExited: function(exitCode, exitStatus) {
            root.picking = false
            var data = null
            try {
                data = JSON.parse(String(pickOut.text || ""))
            } catch (e) {
                data = null
            }
            if (exitCode === 0 && data && data.ok && data.path) {
                root.pickError = ""
                root.pathPicked(String(data.path))
            } else if (data && data.error) {
                root.pickError = String(data.error)
            } else if (!data || !data.cancelled) {
                root.pickError = String(pickErr.text || "").trim() || I18n.t("cursor.pick_failed")
            }
        }
    }

    // ---------- Collection download ----------
    function _setCollectionState(key, state) {
        var next = {}
        var old = root.collectionStates || ({})
        for (var k in old)
            next[k] = old[k]
        next[key] = state
        root.collectionStates = next
    }

    function downloadCollection() {
        if (root.downloading || root.applying || root.installing)
            return false
        root.downloading = true
        root.downloadProgress = 0
        root.downloadSummary = ""
        root.downloadError = ""
        var initial = {}
        for (var i = 0; i < root.collection.length; ++i)
            initial[root.collection[i].key] = { status: "pending", progress: 0, message: "" }
        root.collectionStates = initial
        if (Config.capsuleSourceDownloads) {
            LiveActivityService.start({
                id: "cursor-pack",
                title: I18n.t("liveactivity.cursor_download"),
                detail: "",
                progress: 0,
                glyph: "󰇀",
                source: "downloads"
            })
        }
        downloadProc.running = false
        downloadProc.running = true
        return true
    }

    function _onDownloadLine(line) {
        var text = String(line || "").trim()
        if (text === "")
            return
        var event = null
        try {
            event = JSON.parse(text)
        } catch (e) {
            return
        }
        if (!event || typeof event !== "object")
            return
        if (event.event === "theme") {
            var key = String(event.key || "")
            if (key === "")
                return
            root._setCollectionState(key, {
                status: String(event.status || ""),
                progress: Math.max(0, Math.min(1, Number(event.progress) || 0)),
                message: String(event.message || "")
            })
            if (event.overall !== undefined)
                root.downloadProgress = Math.max(0, Math.min(1, Number(event.overall) || 0))
            if (Config.capsuleSourceDownloads) {
                LiveActivityService.update("cursor-pack", {
                    progress: root.downloadProgress,
                    detail: key
                })
            }
        } else if (event.event === "done") {
            root.downloadProgress = 1
            root.downloadSummary = I18n.t("cursor.download_summary", {
                done: Number(event.done) || 0,
                skipped: Number(event.skipped) || 0,
                failed: Number(event.failed) || 0
            })
        }
    }

    property Process downloadProc: Process {
        id: downloadProc
        property bool sawDone: false
        command: [root.helperBin, "cursor", "download-collection"]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: function(line) {
                if (String(line).indexOf('"event": "done"') >= 0
                        || String(line).indexOf('"event":"done"') >= 0)
                    downloadProc.sawDone = true
                root._onDownloadLine(line)
            }
        }
        stderr: StdioCollector { id: downloadErr; waitForEnd: true }
        onStarted: downloadProc.sawDone = false
        onExited: function(exitCode, exitStatus) {
            root.downloading = false
            var failed = (exitCode !== 0 && !downloadProc.sawDone)
            if (failed)
                root.downloadError = String(downloadErr.text || "").trim() || I18n.t("cursor.download_failed")
            LiveActivityService.finish("cursor-pack", {
                failed: failed,
                detail: failed ? root.downloadError : (root.downloadSummary || I18n.t("liveactivity.done"))
            })
            root.scan()
        }
    }

    // ---------- Config re-apply hook ----------
    property Connections configConnections: Connections {
        target: Config
        function onCursorThemeChanged() {
            if (!root._suppressReapply && String(Config.cursorTheme || "") !== "")
                Qt.callLater(function() { root._reapplySaved() })
        }
    }

    Component.onCompleted: {
        root.scan()
        if (String(Config.cursorTheme || "") !== "")
            Qt.callLater(function() { root._reapplySaved() })
    }
}
