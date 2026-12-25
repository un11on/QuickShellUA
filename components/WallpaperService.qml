pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "."

QtObject {
    id: root

    // ================= PUBLIC SIGNALS =================
    signal openPickerRequested()
    signal scanFinished()
    signal applyFinished(bool success)

    // ================= BACKEND / COLLECTION =================
    property bool initialized: false
    property bool backendReady: false
    property string backendErrorKey: ""
    property var backendErrorParams: ({})
    readonly property string backendError: backendErrorKey === ""
        ? "" : I18n.t(backendErrorKey, backendErrorParams)

    property bool avifChecked: false
    property bool supportsAvif: false

    property string folder: Config.wallpaperFolder
    property string resolvedFolder: ""
    property string scannedSource: ""
    property var images: []
    property int totalCount: 0
    property bool truncated: false
    property bool loading: false
    property bool hasScanned: false
    // Локалізовані повідомлення зберігаються як ключі + параметри, а
    // відображувані рядки обчислюються реактивно через I18n.t().
    property string errorKey: ""
    property var errorParams: ({})
    // Для порожньої папки / невибраної папки error лишається інформативним
    // повідомленням, але UI показує його як попередження, а не як збій.
    property bool errorIsWarning: false
    readonly property string error: errorKey === "" ? "" : I18n.t(errorKey, errorParams)

    function _setError(key, params, warning) {
        root.errorKey = String(key || "")
        root.errorParams = params && typeof params === "object" ? params : ({})
        root.errorIsWarning = warning === true
    }

    function clearError() {
        root._setError("", ({}), false)
    }

    property var activePaths: ({})
    property var monitorPaths: Config.wallpaperMonitorPaths
    property string currentPath: Config.wallpaperCurrentPath
    property int wallpaperRevision: 0
    // Останній переглянутий у Studio файл (лише runtime, не зберігається в
    // settings.json). Дозволяє відновити позицію каруселі після закриття.
    property string lastPreviewPath: ""
    property string currentMonitorName: ""
    property int monitorRevision: 0

    // Повертає актуальний шлях шпалер для конкретного монітора (або глобальний).
    function wallpaperForScreen(screenName) {
        var name = String(screenName || "")
        if (name !== "" && root.monitorPaths && root.monitorPaths[name])
            return String(root.monitorPaths[name])
        return String(root.currentPath || "")
    }

    // ================= APPLY STATE =================
    property bool applying: false
    property string applyStatusKey: ""
    property var applyStatusParams: ({})
    property string applyErrorKey: ""
    property var applyErrorParams: ({})
    readonly property string applyStatus: applyStatusKey === ""
        ? "" : I18n.t(applyStatusKey, applyStatusParams)
    readonly property string applyError: applyErrorKey === ""
        ? "" : I18n.t(applyErrorKey, applyErrorParams)
    property bool lastApplyOk: false

    function _setApplyStatus(key, params) {
        root.applyStatusKey = String(key || "")
        root.applyStatusParams = params && typeof params === "object" ? params : ({})
    }

    function clearApplyMessages() {
        root._setApplyStatus("", ({}))
        root.applyErrorKey = ""
        root.applyErrorParams = ({})
    }
    property var pendingApply: null
    property int verifyAttempts: 0
    property int restoreAttempts: 0
    property int restorePolls: 0
    property bool restorePending: false
    property int applyGeneration: 0

    readonly property string cacheFolder: Quickshell.cacheDir + "/wallpaper-studio"

    // ================= MONITORS =================
    // monitorRevision змушує перерахувати список після зміни екранів.
    readonly property var monitorNames: {
        root.monitorRevision
        var out = []
        var screens = Quickshell.screens
        for (var i = 0; i < screens.length; ++i) {
            if (screens[i] && screens[i].name)
                out.push(screens[i].name)
        }
        return out
    }

    property bool _settingFolder: false

    property Connections screenConnections: Connections {
        target: Quickshell
        function onScreensChanged() {
            root.monitorRevision++
            root.refreshCurrent()
        }
    }

    property Connections configConnections: Connections {
        target: Config
        function onWallpaperFolderChanged() {
            if (root._settingFolder)
                return
            var expanded = root.expandPath(Config.wallpaperFolder)
            if (expanded === "")
                return
            if (root.hasScanned && root.scannedSource === expanded)
                return
            // Налаштування могли завантажитися вже після першого scan()
            // (FileView асинхронний) або папку змінили ззовні.
            if (root.initialized || root.hasScanned)
                root.scan()
        }
        function onWallpaperCurrentPathChanged() {
            // Якщо settings.json довантажився після старту shell — даємо
            // restore ще один шанс застосувати збережені обої.
            if (root.initialized && !root.applying && !root.lastApplyOk
                    && Config.wallpaperCurrentPath !== "")
                restoreTimer.restart()
        }
    }

    function allMonitors() {
        var out = []
        var seen = {}
        var primary = root.monitorNames
        for (var i = 0; i < primary.length; ++i) {
            if (!seen[primary[i]]) {
                seen[primary[i]] = true
                out.push(primary[i])
            }
        }
        if (out.length > 0)
            return out
        // Якщо Quickshell ще не отримав екранів — беремо те, що знає hyprpaper.
        var keys = Object.keys(root.activePaths || {})
        for (var j = 0; j < keys.length; ++j) {
            if (!seen[keys[j]]) {
                seen[keys[j]] = true
                out.push(keys[j])
            }
        }
        return out
    }

    function monitorOptions() {
        var out = [I18n.t("wallpaperservice.all_monitors")]
        var names = root.allMonitors()
        for (var i = 0; i < names.length; ++i)
            out.push(names[i])
        return out
    }

    function monitorIndex(value) {
        if (!value || value === "All")
            return 0
        var names = root.allMonitors()
        var idx = names.indexOf(value)
        return idx >= 0 ? idx + 1 : 0
    }

    function monitorValueAt(index) {
        if (index <= 0)
            return "All"
        var names = root.allMonitors()
        return names[index - 1] || "All"
    }

    function targetMonitors(monitor) {
        if (!monitor || monitor === "All")
            return root.allMonitors()
        return [monitor]
    }

    function setMonitor(name) {
        Config.setProp("Wallpaper.monitor", name || "All")
    }

    function setFillMode(mode) {
        var m = String(mode || "fill").toLowerCase()
        if (["fill", "fit", "stretch", "center"].indexOf(m) < 0)
            m = "fill"
        Config.setProp("Wallpaper.fillMode", m)
    }

    // ================= PATH HELPERS =================
    // Єдина нормалізація: чистий абсолютний файловий шлях без file://,
    // URL-екранування і зайвих слешів.
    function normalizePath(p) {
        var s = String(p || "").trim()
        if (s === "")
            return ""
        while (s.indexOf("file://") === 0)
            s = root.urlToPath(s)
        var home = String(Quickshell.env("HOME") || "")
        if (s === "~")
            s = home
        else if (s.indexOf("~/") === 0)
            s = home + s.substring(1)
        else if (s.charAt(0) !== "/")
            s = home + "/" + s
        // Collapse duplicate slashes & strip trailing slash (except root "/")
        s = s.replace(/\/{2,}/g, "/")
        while (s.length > 1 && s.charAt(s.length - 1) === "/")
            s = s.substring(0, s.length - 1)
        return s
    }

    function expandPath(p) {
        return root.normalizePath(p)
    }

    function urlToPath(u) {
        var s = String(u || "")
        if (s.indexOf("file://localhost/") === 0)
            s = s.substring(16)
        else if (s.indexOf("file://") === 0)
            s = s.substring(7)
        try {
            s = decodeURIComponent(s)
        } catch (e) {
            // залишаємо як є, якщо трапився невалідний %-escape
        }
        return s
    }

    function baseName(p) {
        var s = root.normalizePath(p)
        var idx = s.lastIndexOf("/")
        return idx >= 0 ? s.substring(idx + 1) : s
    }

    // Безпечне перетворення у file:// URL з коректним екрануванням кирилиці,
    // пробілів, #, %, ? (ніколи не робить подвійне file:// або %25).
    function toImageUrl(p) {
        var s = root.normalizePath(p)
        if (s === "")
            return ""
        var parts = s.split("/")
        for (var i = 0; i < parts.length; ++i)
            parts[i] = encodeURIComponent(parts[i])
        var encoded = parts.join("/")
        return encoded.charAt(0) === "/" ? "file://" + encoded
                                              : "file:///" + encoded
    }

    function fileUrl(p) {
        return root.toImageUrl(p)
    }

    function dialogStartFolder() {
        var home = String(Quickshell.env("HOME") || "/")
        if (root.resolvedFolder !== "")
            return root.resolvedFolder
        var candidate = root.expandPath(Config.wallpaperFolder)
        if (candidate !== "" && root.errorKey === "")
            return candidate
        return home
    }

    function dialogFolderUrl() {
        return root.fileUrl(root.dialogStartFolder())
    }

    function isCurrent(p) {
        var a = root.normalizePath(p)
        var b = root.normalizePath(root.currentPath)
        return a !== "" && a === b
    }

    function isCurrentWallpaper(p) {
        return root.isCurrent(p)
    }

    function _stopLegacyWallpaperDaemons() {
        if (!Config.nativeWallpaperEnabled)
            return
        // If hyprpaper is still running on WlrLayer.Background (e.g. via waypaper --restore),
        // it sits above quickshell-wallpaper and hides native transitions.
        Quickshell.execDetached(["pkill", "-x", "hyprpaper"])
    }

    function reportLayerReady(screenName, path) {
        if (!Config.nativeWallpaperEnabled)
            return
        var np = root.normalizePath(path)
        if (np !== "" && np === root.normalizePath(root.currentPath)) {
            root.lastApplyOk = true
            root.applyErrorKey = ""
            root.applyErrorParams = ({})
        }
    }

    function reportLayerError(screenName, path) {
        if (!Config.nativeWallpaperEnabled)
            return
        var np = root.normalizePath(path)
        if (np !== "" && np === root.normalizePath(root.currentPath)) {
            root.lastApplyOk = false
            root.applyErrorKey = "settings.wallpaperpage.the_file_is_not_available"
            root.applyErrorParams = ({})
        }
    }

    function _isCachePath(p) {
        return String(p || "").indexOf(root.cacheFolder + "/") === 0
    }

    function _centerCachePath(monitor) {
        return root.cacheFolder + "/center-" + monitor + ".jpg"
    }

    function _stretchCachePath(monitor) {
        return root.cacheFolder + "/stretch-" + monitor + ".jpg"
    }

    function _monitorShowsSaved(monitor, saved) {
        var actual = String((root.activePaths || {})[monitor] || "")
        if (actual === "")
            return false
        if (actual === saved)
            return true
        if (Config.wallpaperFillMode === "center"
                && actual === root._centerCachePath(monitor))
            return true
        if (Config.wallpaperFillMode === "stretch"
                && actual === root._stretchCachePath(monitor))
            return true
        return false
    }

    function _savedIsActive() {
        var saved = Config.wallpaperCurrentPath
        if (!saved)
            return true
        var mons = root.targetMonitors(Config.wallpaperCurrentMonitor || "All")
        if (mons.length === 0)
            return false
        for (var i = 0; i < mons.length; ++i) {
            if (!root._monitorShowsSaved(mons[i], saved))
                return false
        }
        return true
    }

    // ================= INIT / RESTORE =================
    function initialize() {
        if (root.initialized)
            return
        root.initialized = true
        root.restoreAttempts = 0
        root.restorePolls = 0
        root._stopLegacyWallpaperDaemons()
        root._detectAvif()
        root.refreshCurrent()
        restoreTimer.restart()
        startupOpenTimer.restart()
    }

    function _detectAvif() {
        if (root.avifChecked || avifProc.running)
            return
        avifProc.running = true
    }

    function requestOpenPicker() {
        root.openPickerRequested()
    }

    // ================= FOLDER SCAN =================
    function setFolder(path) {
        var raw = String(path || "")
        if (raw.indexOf("file://") === 0)
            raw = root.urlToPath(raw)
        var p = root.expandPath(raw)
        while (p.length > 1 && p.charAt(p.length - 1) === "/")
            p = p.substring(0, p.length - 1)
        if (p === "") {
            root._setError("wallpaperservice.no_folder_selected", ({}), true)
            return
        }
        root._settingFolder = true
        Config.setProp("Wallpaper.folder", p)
        Config.save()
        root._settingFolder = false
        root.images = []
        root.totalCount = 0
        root.truncated = false
        root.hasScanned = false
        root.scannedSource = ""
        root.clearError()
        root.scan()
    }

    function ensureScanned() {
        if (root.loading)
            return
        var src = root.expandPath(root.folder)
        if (root.hasScanned && root.scannedSource === src)
            return
        root.scan()
    }

    function refresh() {
        root.scan()
    }

    function scan() {
        root.scanGeneration++
        var gen = root.scanGeneration
        root.clearError()
        root.loading = true
        root.truncated = false
        root.resolvedFolder = ""
        scanTimeout.restart()

        var raw = root.expandPath(root.folder)
        root.scannedSource = raw
        if (raw === "") {
            root._finishScanError(gen, "wallpaperpicker.no_wallpaper_folder_selected",
                                  ({}), true)
            return
        }

        if (checkProc.running)
            checkProc.running = false
        checkProc.generation = gen
        checkProc.command = ["sh", "-c",
            "[ -e \"$1\" ] || exit 1; [ -d \"$1\" ] || exit 2; " +
            "[ -r \"$1\" ] || exit 3; [ -x \"$1\" ] || exit 4; " +
            "p=$(readlink -f -- \"$1\" 2>/dev/null) || exit 1; " +
            "[ -r \"$p\" ] || exit 3; [ -x \"$p\" ] || exit 4; printf '%s' \"$p\"",
            "sh", raw]
        checkProc.running = true
    }

    readonly property string wallCtlPath: Quickshell.shellDir + "/bin/qsua"

    function _startFind(gen, canonicalFolder) {
        var exts = ["png", "jpg", "jpeg", "webp", "bmp"]
        if (root.supportsAvif)
            exts.push("avif")

        var patterns = []
        for (var i = 0; i < exts.length; ++i)
            patterns.push("-iname '*." + exts[i] + "'")

        // Пріоритет: нативний Rust-движок bin/wall-ctl (паралельне читання
        // заголовків + кешовані мініатюри у ~/.cache/quickshell-wallpapers/).
        // Якщо бінарник відсутній — акуратний fallback на find + magick.
        var filter = "-maxdepth 1 -type f -readable -size +0c \\( "
                + patterns.join(" -o ") + " \\)"
        var script = "wallctl=\"$1\"; dir=\"$2\"; " +
            "if [ -x \"$wallctl\" ]; then " +
                "exec \"$wallctl\" wall scan \"$dir\" --thumb-width 560; " +
            "fi; " +
            "if command -v magick >/dev/null 2>&1; then " +
                "find \"$dir\" " + filter + " -print0 " +
                "| xargs -0 -r -n 1 magick identify -ping -quiet -format '%w|%h|%m|%B|%i\\n' 2>/dev/null " +
                "| head -n 2000; " +
            "else " +
                "find \"$dir\" " + filter + " -print " +
                "| head -n 2000; " +
            "fi"

        if (scanProc.running)
            scanProc.running = false
        scanProc.generation = gen
        scanProc.folder = canonicalFolder
        scanProc.command = ["sh", "-c", script, "sh", root.wallCtlPath, canonicalFolder]
        scanProc.running = true
    }

    function _finishScanError(gen, key, params, warning) {
        if (gen !== root.scanGeneration)
            return
        scanTimeout.stop()
        root.loading = false
        root.hasScanned = false
        root.images = []
        root.totalCount = 0
        root.resolvedFolder = ""
        root._setError(key, params, warning === true)
        root.scanFinished()
    }

    function _finishScan(gen, canonicalFolder, output, stderrText, exitCode) {
        if (gen !== root.scanGeneration)
            return
        scanTimeout.stop()

        var rawText = String(output || "").trim()
        var result = []
        var seen = ({})

        if (rawText.length > 0 && rawText.charAt(0) === "[") {
            try {
                var parsed = JSON.parse(rawText)
                if (Array.isArray(parsed)) {
                    for (var j = 0; j < parsed.length; ++j) {
                        var item = parsed[j]
                        if (!item || !item.path || seen[item.path])
                            continue
                        seen[item.path] = true
                        result.push({
                            path: String(item.path),
                            thumb: item.thumb ? String(item.thumb) : "",
                            name: item.name ? String(item.name) : root.baseName(item.path),
                            width: Number(item.width) || 0,
                            height: Number(item.height) || 0,
                            format: item.format ? String(item.format) : "",
                            sizeBytes: Number(item.sizeBytes) || 0
                        })
                    }
                }
            } catch (e) {
                console.warn("WallpaperService: failed to parse wall-ctl JSON:", e)
            }
        } else {
            var lines = String(output || "").split("\n")
            for (var i = 0; i < lines.length; ++i) {
                var line = lines[i]
                if (line.length > 0 && line.charAt(line.length - 1) === "\r")
                    line = line.substring(0, line.length - 1)
                if (line === "")
                    continue

                var imgPath = line
                var imgWidth = 0
                var imgHeight = 0
                var imgFormat = ""
                var imgSize = 0
                var meta = line.match(/^(\d+)\|(\d+)\|([^|]+)\|(\d+)\|(.+)$/)
                if (meta) {
                    imgWidth = parseInt(meta[1], 10) || 0
                    imgHeight = parseInt(meta[2], 10) || 0
                    imgFormat = String(meta[3] || "")
                    imgSize = parseInt(meta[4], 10) || 0
                    imgPath = meta[5]
                }
                if (imgPath === "" || seen[imgPath])
                    continue
                seen[imgPath] = true
                result.push({
                    path: imgPath,
                    thumb: "",
                    name: root.baseName(imgPath),
                    width: imgWidth,
                    height: imgHeight,
                    format: imgFormat,
                    sizeBytes: imgSize
                })
            }
        }

        result.sort(function(a, b) {
            var an = String(a.name).toLowerCase()
            var bn = String(b.name).toLowerCase()
            if (an < bn) return -1
            if (an > bn) return 1
            return 0
        })

        root.images = result
        root.totalCount = result.length
        root.truncated = result.length >= 2000
        root.resolvedFolder = canonicalFolder
        root.loading = false
        root.hasScanned = true

        if (exitCode !== 0) {
            root.hasScanned = false
            root._setError("wallpaperservice.could_not_read_folder_detail",
                           { detail: String(stderrText || "").trim() }, false)
        } else if (result.length === 0) {
            var formats = "png, jpg, jpeg, webp, bmp"
                    + (root.supportsAvif ? ", avif" : "")
            root._setError("wallpaperservice.no_images_found",
                           { formats: formats }, true)
        } else {
            root.clearError()
        }
        root.scanFinished()
    }

    property int scanGeneration: 0

    property Timer scanTimeout: Timer {
        interval: 30000
        repeat: false
        onTriggered: {
            if (!root.loading)
                return
            root.loading = false
            root.hasScanned = false
            root.images = []
            root.totalCount = 0
            root._setError("wallpaperservice.folder_scan_timed_out", ({}), false)
            if (checkProc.running)
                checkProc.running = false
            if (scanProc.running)
                scanProc.running = false
            root.scanFinished()
        }
    }

    property Process avifProc: Process {
        command: ["sh", "-c",
            "p=$(qmake6 -query QT_INSTALL_PLUGINS 2>/dev/null); " +
            "[ -n \"$p\" ] || p=$(qtpaths6 --query QT_INSTALL_PLUGINS 2>/dev/null); " +
            "[ -n \"$p\" ] || exit 1; ls \"$p\"/imageformats/*avif* >/dev/null 2>&1"]
        onExited: function(code, status) {
            root.avifChecked = true
            root.supportsAvif = (code === 0)
        }
    }

    property Process checkProc: Process {
        property int generation: -1
        stdout: StdioCollector { id: checkOut; waitForEnd: true }
        stderr: StdioCollector { id: checkErr; waitForEnd: true }
        onExited: function(code, status) {
            if (checkProc.generation !== root.scanGeneration || !root.loading)
                return
            if (code !== 0) {
                var key = "wallpaperservice.folder_unavailable"
                if (code === 1) key = "wallpaperservice.folder_does_not_exist"
                else if (code === 2) key = "wallpaperservice.path_is_not_a_folder"
                else if (code === 3 || code === 4)
                    key = "wallpaperservice.no_permission_to_read_folder"
                root._finishScanError(root.scanGeneration, key, ({}), false)
                return
            }
            var canonical = String(checkOut.text || "").trim()
            if (canonical === "") {
                root._finishScanError(root.scanGeneration,
                    "wallpaperservice.could_not_resolve_folder_path", ({}), false)
                return
            }
            root.resolvedFolder = canonical
            root._startFind(root.scanGeneration, canonical)
        }
    }

    property Process scanProc: Process {
        property int generation: -1
        property string folder: ""
        stdout: StdioCollector { id: scanOut; waitForEnd: true }
        stderr: StdioCollector { id: scanErr; waitForEnd: true }
        onExited: function(code, status) {
            if (scanProc.generation !== root.scanGeneration || !root.loading)
                return
            root._finishScan(scanProc.generation, scanProc.folder,
                             scanOut.text, scanErr.text, code)
        }
    }

    // ================= CURRENT WALLPAPER =================
    function refreshCurrent() {
        if (Config.nativeWallpaperEnabled) {
            root.backendReady = true
            root.backendErrorKey = ""
            root.backendErrorParams = ({})
            var map = {}
            var mons = root.monitorNames
            for (var i = 0; i < mons.length; ++i) {
                var p = root.wallpaperForScreen(mons[i])
                if (p !== "")
                    map[mons[i]] = p
            }
            root.activePaths = map
            return
        }
        if (!currentProc.running)
            currentProc.running = true
    }

    function _ingestActive(text) {
        var map = root._parseActiveMap(text)
        root.activePaths = map

        var focused = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
        var candidate = map[focused] || ""
        if (!candidate) {
            var keys = Object.keys(map)
            if (keys.length > 0)
                candidate = map[keys[0]]
        }

        if (candidate !== "") {
            root.currentMonitorName = focused && map[focused] ? focused : ""
            if (root._isCachePath(candidate) && Config.wallpaperCurrentPath !== "")
                root.currentPath = Config.wallpaperCurrentPath
            else
                root.currentPath = candidate
        }
    }

    property Process currentProc: Process {
        command: ["hyprctl", "hyprpaper", "listactive"]
        stdout: StdioCollector { id: currentOut; waitForEnd: true }
        stderr: StdioCollector { id: currentErr; waitForEnd: true }
        onExited: function(code, status) {
            if (code !== 0) {
                root.backendReady = false
                root.backendErrorKey = "wallpaperservice.hyprpaper_unavailable_detail"
                root.backendErrorParams = {
                    detail: String(currentErr.text || "").trim()
                }
                return
            }
            root.backendReady = true
            root.backendErrorKey = ""
            root.backendErrorParams = ({})
            root._ingestActive(currentOut.text)
        }
    }

    // ================= APPLY =================
    function _abortApply() {
        root.applyGeneration++
        applyTimeout.stop()
        verifyDelay.stop()
        if (applyProc.running)
            applyProc.running = false
        if (verifyProc.running)
            verifyProc.running = false
        if (monitorsProc.running)
            monitorsProc.running = false
        root.applying = false
        root.pendingApply = null
    }

    function applyWallpaper(path, monitor, mode, silent) {
        // Нове застосування скасовує попереднє незавершене, щоб останній
        // вибір користувача завжди перемагав.
        if (root.applying)
            root._abortApply()
        if (silent !== true)
            root.restorePending = false

        var raw = String(path || "")
        if (raw.indexOf("file://") === 0)
            raw = root.urlToPath(raw)
        var p = root.expandPath(raw)
        if (p === "") {
            root._failApply("wallpaperservice.no_image_selected", ({}), true)
            return
        }
        if (p.indexOf(",") >= 0) {
            root._failApply("wallpaperservice.path_contains_comma", ({}), true)
            return
        }
        // Reset manual seed when switching to a different wallpaper so it auto-picks its best accent
        if (silent !== true && p !== root.currentPath && Config.wallpaperSeedColor !== "") {
            Config.setProp("Wallpaper.seedColor", "")
        }

        var mons = root.targetMonitors(monitor)
        if (mons.length === 0) {
            root._failApply("wallpaperservice.no_monitors_available", ({}), true)
            return
        }

        var modeKey = String(mode || "fill").toLowerCase()
        if (["fill", "fit", "stretch", "center"].indexOf(modeKey) < 0)
            modeKey = "fill"

        // Native QuickShell wallpaper layer: instant reactive update without spawning hyprpaper
        if (Config.nativeWallpaperEnabled) {
            root._stopLegacyWallpaperDaemons()
            var monTarget = String(monitor || "All")
            var nextMap = {}
            if (monTarget !== "All") {
                var prev = root.monitorPaths || ({})
                var prevKeys = Object.keys(prev)
                for (var k = 0; k < prevKeys.length; ++k)
                    nextMap[prevKeys[k]] = prev[prevKeys[k]]
                nextMap[monTarget] = p
            }
            root.monitorPaths = nextMap
            root.currentPath = p
            root.lastPreviewPath = p
            root.currentMonitorName = monTarget === "All" ? "" : monTarget
            root.wallpaperRevision++
            root.applying = false
            root.lastApplyOk = true
            root.applyErrorKey = ""
            root.applyErrorParams = ({})
            root.backendReady = true
            root.backendErrorKey = ""
            root.backendErrorParams = ({})
            if (silent === true) {
                root._setApplyStatus("")
            } else if (monTarget === "All") {
                root._setApplyStatus("wallpaperservice.wallpaper_applied_to_all_monitors")
            } else {
                root._setApplyStatus("wallpaperservice.wallpaper_applied_to_monitor",
                                     { monitor: monTarget })
            }
            Config.setProp("Wallpaper.monitorPaths", nextMap)
            Config.setProp("Wallpaper.currentPath", p)
            Config.setProp("Wallpaper.currentMonitor", monTarget)
            Config.setProp("Wallpaper.fillMode", modeKey)
            Config.save()
            root.refreshCurrent()
            if ((Config.wallpaperAutoColors || Config.systemThemeSync) && p)
                root.applyColorsFromWallpaper(p, "", false)
            root.applyFinished(true)
            return
        }

        root.applyGeneration++
        var gen = root.applyGeneration
        root.applying = true
        root.applyErrorKey = ""
        root.applyErrorParams = ({})
        root._setApplyStatus("wallpaperservice.applying")
        root.lastApplyOk = false
        root.verifyAttempts = 0
        applyTimeout.restart()
        root.pendingApply = {
            generation: gen,
            path: p,
            monitor: String(monitor || "All"),
            mode: modeKey,
            monitors: mons,
            sizes: ({}),
            expected: ({}),
            silent: silent === true,
            missingFile: false
        }

        if (modeKey === "center" || modeKey === "stretch") {
            root._setApplyStatus(modeKey === "center"
                    ? "wallpaperservice.preparing_centered_image"
                    : "wallpaperservice.preparing_stretched_image")
            root._fetchMonitorSizes()
            return
        }

        var fit = modeKey === "fit" ? "contain" : "cover"
        var specs = []
        var expected = {}
        for (var i = 0; i < mons.length; ++i) {
            specs.push(mons[i] + "," + p + "," + fit)
            expected[mons[i]] = p
        }
        root.pendingApply.expected = expected
        root._runApplyProcess(root._normalApplyCommand(p, specs), gen)
    }

    function _normalApplyCommand(src, specs) {
        var pending = root.pendingApply
        var monArg = pending ? pending.monitor : "All"
        var modeArg = pending ? pending.mode : "fill"
        var script = "wallctl=\"$1\"; src=\"$2\"; mon=\"$3\"; mode=\"$4\"; cache=\"$5\"; shift 5; " +
            "if [ -x \"$wallctl\" ]; then " +
                "exec \"$wallctl\" wall apply --path \"$src\" --monitor \"$mon\" --mode \"$mode\" --cache-dir \"$cache\"; " +
            "fi; " +
            "if [ ! -f \"$src\" ] || [ ! -r \"$src\" ]; then exit 44; fi; " +
            "for spec in \"$@\"; do hyprctl hyprpaper wallpaper \"$spec\" || exit $?; done"
        var cmd = ["sh", "-c", script, "sh", root.wallCtlPath, src, monArg, modeArg, root.cacheFolder]
        for (var i = 0; i < specs.length; ++i)
            cmd.push(specs[i])
        return cmd
    }

    function _fetchMonitorSizes() {
        if (monitorsProc.running)
            monitorsProc.running = false
        monitorsProc.generation = root.applyGeneration
        monitorsProc.running = true
    }

    function _startCenterApply() {
        var pending = root.pendingApply
        if (!pending || pending.generation !== root.applyGeneration) {
            root._failApply("wallpaperservice.internal_error_no_data_to_apply")
            return
        }

        var outdir = root.cacheFolder
        var specs = []
        var expected = {}
        for (var i = 0; i < pending.monitors.length; ++i) {
            var mon = pending.monitors[i]
            var size = pending.sizes[mon]
            if (!size || !size.width || !size.height) {
                root._failApply("wallpaperservice.missing_monitor_size", { monitor: mon })
                return
            }
            specs.push(mon + "|" + size.width + "x" + size.height)
            expected[mon] = pending.mode === "stretch"
                    ? root._stretchCachePath(mon)
                    : root._centerCachePath(mon)
        }
        pending.expected = expected

        var script = "wallctl=\"$1\"; src=\"$2\"; outdir=\"$3\"; mode=\"$4\"; monarg=\"$5\"; shift 5; " +
            "if [ -x \"$wallctl\" ]; then " +
                "exec \"$wallctl\" wall apply --path \"$src\" --monitor \"$monarg\" --mode \"$mode\" --cache-dir \"$outdir\"; " +
            "fi; " +
            "if [ ! -f \"$src\" ] || [ ! -r \"$src\" ]; then exit 44; fi; " +
            "if ! command -v magick >/dev/null 2>&1; then exit 45; fi; " +
            "mkdir -p \"$outdir\" || exit 1; " +
            "for spec in \"$@\"; do " +
            "mon=\"${spec%%|*}\"; size=\"${spec##*|}\"; " +
            "if [ \"$mode\" = \"stretch\" ]; then " +
            "out=\"$outdir/stretch-${mon}.jpg\"; " +
            "magick \"$src\" -background \"#000000\" -alpha remove -alpha off -resize \"${size}!\" \"$out\" || exit $?; " +
            "else out=\"$outdir/center-${mon}.jpg\"; " +
            "magick \"$src\" -background \"#000000\" -alpha remove -alpha off -gravity center -extent \"$size\" \"$out\" || exit $?; fi; " +
            "hyprctl hyprpaper wallpaper \"${mon},${out},cover\" || exit $?; " +
            "done"

        var cmd = ["sh", "-c", script, "sh", root.wallCtlPath, pending.path, outdir, pending.mode, pending.monitor]
        for (var j = 0; j < specs.length; ++j)
            cmd.push(specs[j])

        root._setApplyStatus(pending.mode === "stretch"
                ? "wallpaperservice.applying_stretched_image"
                : "wallpaperservice.applying_centered_image")
        root._runApplyProcess(cmd, pending.generation)
    }

    function _runApplyProcess(cmd, gen) {
        if (applyProc.running)
            applyProc.running = false
        applyProc.generation = gen === undefined ? root.applyGeneration : gen
        applyProc.command = cmd
        applyProc.running = true
    }

    function _commitApply() {
        var pending = root.pendingApply
        if (!pending)
            return
        applyTimeout.stop()
        verifyDelay.stop()
        root.applying = false
        root.lastApplyOk = true
        root.currentPath = pending.path
        root.lastPreviewPath = pending.path
        root.currentMonitorName = pending.monitor === "All" ? "" : pending.monitor
        if ((Config.wallpaperAutoColors || Config.systemThemeSync) && pending.path)
            root.applyColorsFromWallpaper(pending.path, "", false)
        if (pending.silent) {
            root._setApplyStatus("")
        } else if (pending.monitor === "All") {
            root._setApplyStatus("wallpaperservice.wallpaper_applied_to_all_monitors")
        } else {
            root._setApplyStatus("wallpaperservice.wallpaper_applied_to_monitor",
                                 { monitor: pending.monitor })
        }
        root.applyErrorKey = ""
        root.applyErrorParams = ({})
        root.backendReady = true
        root.backendErrorKey = ""
        root.backendErrorParams = ({})
        root.pendingApply = null
        root.restorePending = false
        root.restoreAttempts = 0
        root.restorePolls = 0
        Config.setProp("Wallpaper.currentPath", pending.path)
        Config.setProp("Wallpaper.currentMonitor", pending.monitor)
        Config.setProp("Wallpaper.fillMode", pending.mode)
        Config.save()
        root.refreshCurrent()
        root.applyFinished(true)
    }

    function _failApply(key, params, noRetry) {
        var pending = root.pendingApply
        root.applyGeneration++
        applyTimeout.stop()
        verifyDelay.stop()
        root.applying = false
        root.pendingApply = null
        if (applyProc.running)
            applyProc.running = false
        if (verifyProc.running)
            verifyProc.running = false
        if (monitorsProc.running)
            monitorsProc.running = false
        root.lastApplyOk = false
        root._setApplyStatus("")
        root.applyErrorKey = String(key || "wallpaperservice.could_not_apply_wallpaper")
        root.applyErrorParams = params && typeof params === "object" ? params : ({})
        root.applyFinished(false)

        var canRetry = root.restorePending && noRetry !== true
                && !(pending && pending.missingFile)
                && root.restoreAttempts < 3
        root.restorePending = false
        if (canRetry)
            restoreRetryTimer.restart()
    }

    function _parseActiveMap(text) {
        var map = {}
        var lines = String(text || "").split("\n")
        for (var i = 0; i < lines.length; ++i) {
            var line = lines[i]
            if (line.length > 0 && line.charAt(line.length - 1) === "\r")
                line = line.substring(0, line.length - 1)
            if (line === "")
                continue
            var idx = line.indexOf(": ")
            if (idx < 0)
                continue
            var mon = line.substring(0, idx).trim()
            var path = line.substring(idx + 2)
            if (mon !== "" && path !== "")
                map[mon] = path
        }
        return map
    }

    property Process applyProc: Process {
        property int generation: -1
        stdout: StdioCollector { id: applyOut; waitForEnd: true }
        stderr: StdioCollector { id: applyErr; waitForEnd: true }
        onExited: function(code, status) {
            if (!root.applying || applyProc.generation !== root.applyGeneration)
                return
            if (code !== 0) {
                var detail = String(applyErr.text || "").trim()
                if (detail === "")
                    detail = String(applyOut.text || "").trim()
                if (code === 44) {
                    if (root.pendingApply)
                        root.pendingApply.missingFile = true
                    root._failApply("wallpaperservice.wallpaper_file_not_found_or_unavailable",
                                    ({}), true)
                } else if (code === 45) {
                    root._failApply("wallpaperservice.imagemagick_magick_unavailable",
                                    ({}), true)
                } else if (detail === "") {
                    root._failApply("wallpaperservice.hyprpaper_unknown_error")
                } else {
                    root._failApply("wallpaperservice.hyprpaper_error", { detail: detail })
                }
                return
            }
            root._setApplyStatus("wallpaperservice.verifying_result")
            root.verifyAttempts = 0
            verifyDelay.restart()
        }
    }

    property Process verifyProc: Process {
        property int generation: -1
        command: ["hyprctl", "hyprpaper", "listactive"]
        stdout: StdioCollector { id: verifyOut; waitForEnd: true }
        stderr: StdioCollector { id: verifyErr; waitForEnd: true }
        onExited: function(code, status) {
            if (!root.applying || !root.pendingApply
                    || verifyProc.generation !== root.applyGeneration)
                return
            if (code !== 0) {
                root._failApply("wallpaperservice.could_not_verify_hyprpaper_state")
                return
            }

            var actual = root._parseActiveMap(verifyOut.text)
            var expected = root.pendingApply.expected || {}
            var missing = []
            var keys = Object.keys(expected)
            for (var i = 0; i < keys.length; ++i) {
                var mon = keys[i]
                if (actual[mon] !== expected[mon])
                    missing.push(mon)
            }

            if (missing.length > 0) {
                if (root.verifyAttempts < 4) {
                    root.verifyAttempts++
                    verifyDelay.restart()
                    return
                }
                root._failApply("wallpaperservice.hyprpaper_did_not_confirm",
                                { monitors: missing.join(", ") })
                return
            }
            root._commitApply()
        }
    }

    property Process monitorsProc: Process {
        property int generation: -1
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector { id: monitorsOut; waitForEnd: true }
        stderr: StdioCollector { id: monitorsErr; waitForEnd: true }
        onExited: function(code, status) {
            if (!root.applying || !root.pendingApply
                    || monitorsProc.generation !== root.applyGeneration
                    || (root.pendingApply.mode !== "center"
                        && root.pendingApply.mode !== "stretch"))
                return
            if (code !== 0) {
                root._failApply("wallpaperservice.could_not_get_monitor_sizes")
                return
            }
            try {
                var arr = JSON.parse(String(monitorsOut.text || "[]"))
                var sizes = {}
                for (var i = 0; i < arr.length; ++i) {
                    var m = arr[i]
                    if (!m || !m.name)
                        continue
                    sizes[m.name] = {
                        width: Number(m.width) || 0,
                        height: Number(m.height) || 0
                    }
                }
                root.pendingApply.sizes = sizes
            } catch (e) {
                root._failApply("wallpaperservice.could_not_parse_monitor_sizes")
                return
            }
            root._startCenterApply()
        }
    }

    // ================= TIMERS =================
    property Timer restoreTimer: Timer {
        interval: 1600
        repeat: false
        onTriggered: root._tryRestore()
    }

    property Timer restoreRetryTimer: Timer {
        interval: 1200
        repeat: false
        onTriggered: root._tryRestore()
    }

    property Timer startupOpenTimer: Timer {
        interval: 1400
        repeat: false
        onTriggered: {
            if (Config.wallpaperOpenOnStartup)
                root.openPickerRequested()
        }
    }

    property Timer applyTimeout: Timer {
        interval: 30000
        repeat: false
        onTriggered: {
            if (root.applying)
                root._failApply("wallpaperservice.apply_timeout_expired")
        }
    }

    property Timer verifyDelay: Timer {
        interval: 200
        repeat: false
        onTriggered: {
            if (!root.applying || !root.pendingApply)
                return
            if (root.verifyProc.running)
                root.verifyProc.running = false
            root.verifyProc.generation = root.applyGeneration
            root.verifyProc.running = true
        }
    }

    function _tryRestore() {
        if (Config.nativeWallpaperEnabled) {
            root.backendReady = true
            root.restorePending = false
            return
        }
        if (!Config.wallpaperRestoreOnStartup)
            return
        var saved = Config.wallpaperCurrentPath
        if (!saved)
            return

        if (root.applying)
            return

        if (!root.backendReady) {
            // hyprpaper міг стартувати пізніше за Quickshell — повторюємо
            // перевірку, а не просто чекаємо назавжди false.
            root.refreshCurrent()
            if (root.restorePolls < 10) {
                root.restorePolls++
                restoreTimer.restart()
            }
            return
        }
        root.restorePolls = 0

        // Перевіряємо всі цільові монітори, а не лише сфокусований:
        // інакше відновлення пропускається, якщо збігається один екран.
        if (root._savedIsActive()) {
            root.restoreAttempts = 0
            root.restorePending = false
            return
        }

        if (root.restoreAttempts >= 3) {
            root.restorePending = false
            return
        }

        root.restoreAttempts++
        root.restorePending = true
        root.applyWallpaper(saved,
                            Config.wallpaperCurrentMonitor || "All",
                            Config.wallpaperFillMode || "fill",
                            true)
    }

    property bool pickingFolder: false
    property bool folderPickerMissing: false
    property bool extractingPalette: false
    property var extractedCandidates: []
    property string extractedSecondary: ""
    property string extractedTertiary: ""
    property string extractedSurfaceElevated: ""
    property string extractedOnAccent: ""
    property string extractedBorder: ""
    property string extractedDominantBg: ""
    property string extractedScheme: "fidelity"
    property bool _pendingPaletteRun: false
    property string _pendingPalettePath: ""
    property string _pendingPaletteMode: ""
    property bool _pendingPaletteApplyToShell: false
    property bool _paletteApplyToShell: true

    function reapplyPalette() {
        var target = String(root.currentPath || Config.wallpaperCurrentPath || "")
        if (target === "")
            return
        root.applyColorsFromWallpaper(target, "", true)
    }

    function applyColorsFromWallpaper(path, mode, applyToShell) {
        var raw = String(path || root.currentPath || "")
        if (raw.indexOf("file://") === 0)
            raw = root.urlToPath(raw)
        var p = root.expandPath(raw)
        if (p === "")
            return
        var wantShell = (applyToShell === undefined) ? true : (applyToShell === true || Config.wallpaperAutoColors)

        if (paletteProc.running) {
            root._pendingPaletteRun = true
            root._pendingPalettePath = p
            root._pendingPaletteMode = String(mode || "")
            root._pendingPaletteApplyToShell = root._pendingPaletteApplyToShell || wantShell
            return
        }

        var m = (mode === "light" || mode === "dark")
            ? mode
            : (Theme.isLightTheme ? "light" : "dark")
        var scheme = String(Config.wallpaperPaletteScheme || "fidelity")
        var tint = String(Number(Config.wallpaperSurfaceTint).toFixed(2))
        var vib = String(Number(Config.wallpaperPaletteVibrancy).toFixed(2))
        var seed = String(Config.wallpaperSeedColor || "").trim()

        root._paletteApplyToShell = wantShell
        root.extractingPalette = true

        var cmd = [
            root.wallCtlPath, "wall", "palette", p,
            "--mode", m,
            "--scheme", scheme,
            "--surface-tint", tint,
            "--vibrancy", vib
        ]
        if (seed !== "") {
            cmd.push("--seed")
            cmd.push(seed)
        }
        if (Config.systemThemeSync) {
            cmd.push("--sync-system")
            var tlist = root._activeTargetsCsv()
            if (tlist !== "") {
                cmd.push("--sync-targets")
                cmd.push(tlist)
            }
        }

        paletteProc.command = cmd
        paletteProc.running = true
    }

    // ================= SYSTEM THEME TEMPLATER (qsua theme) =================
    property bool syncingSystemTheme: false
    property string systemThemeStatusText: ""
    property var systemThemeStatusMap: ({})

    function _activeTargetsCsv() {
        var arr = Config.systemThemeTargets
        if (!Array.isArray(arr) || arr.length === 0)
            return ""
        var out = []
        for (var i = 0; i < arr.length; ++i) {
            var s = String(arr[i] || "").trim()
            if (s !== "")
                out.push(s)
        }
        return out.join(",")
    }

    function isSystemTargetEnabled(id) {
        var arr = Config.systemThemeTargets
        if (!Array.isArray(arr))
            return false
        return arr.indexOf(String(id)) >= 0
    }

    function toggleSystemTarget(id) {
        var key = String(id || "")
        if (key === "")
            return
        var arr = Array.isArray(Config.systemThemeTargets) ? Config.systemThemeTargets.slice() : []
        var idx = arr.indexOf(key)
        if (idx >= 0)
            arr.splice(idx, 1)
        else
            arr.push(key)
        Config.setProp("Wallpaper.systemThemeTargets", arr)
        Config.save()
    }

    function refreshSystemThemeStatus() {
        if (themeStatusProc.running)
            return
        themeStatusProc.command = [root.wallCtlPath, "theme", "status"]
        themeStatusProc.running = true
    }

    function applySystemThemeNow() {
        if (themeApplyProc.running)
            return
        var csv = root._activeTargetsCsv()
        var curWall = root.normalizePath(root.currentPath || Config.wallpaperCurrentPath)
        root.syncingSystemTheme = true
        root.systemThemeStatusText = ""
        if (curWall !== "") {
            var m = Theme.isLightTheme ? "light" : "dark"
            var cmd = [
                root.wallCtlPath, "wall", "palette", curWall,
                "--mode", m,
                "--scheme", String(Config.wallpaperPaletteScheme || "fidelity"),
                "--surface-tint", String(Number(Config.wallpaperSurfaceTint).toFixed(2)),
                "--vibrancy", String(Number(Config.wallpaperPaletteVibrancy).toFixed(2)),
                "--sync-system"
            ]
            var seed = String(Config.wallpaperSeedColor || "").trim()
            if (seed !== "") {
                cmd.push("--seed")
                cmd.push(seed)
            }
            if (csv !== "") {
                cmd.push("--sync-targets")
                cmd.push(csv)
            }
            themeApplyProc.command = cmd
            themeApplyProc.running = true
            return
        }
        var fallbackCmd = [root.wallCtlPath, "theme", "apply"]
        if (csv !== "") {
            fallbackCmd.push("--targets")
            fallbackCmd.push(csv)
        }
        themeApplyProc.command = fallbackCmd
        themeApplyProc.running = true
    }

    function resetSystemTheme() {
        if (themeResetProc.running)
            return
        root.syncingSystemTheme = true
        root.systemThemeStatusText = ""
        themeResetProc.command = [root.wallCtlPath, "theme", "reset"]
        themeResetProc.running = true
    }

    property Process themeStatusProc: Process {
        id: themeStatusProc
        stdout: StdioCollector { id: themeStatusOut; waitForEnd: true }
        onExited: function(code, status) {
            if (code !== 0)
                return
            try {
                var parsed = JSON.parse(String(themeStatusOut.text || "").trim())
                if (parsed && parsed.targets && typeof parsed.targets === "object")
                    root.systemThemeStatusMap = parsed.targets
            } catch (e) {}
        }
    }

    function _formatSyncedTargets(list) {
        if (!Array.isArray(list) || list.length === 0)
            return ""
        var parts = []
        for (var i = 0; i < list.length; ++i) {
            var id = String(list[i])
            if (id === "hyprland") parts.push("Hyprland ✓")
            else if (id === "terminal") parts.push(I18n.t("settings.wallpaperpage.sys_target_terminal") + " ✓")
            else if (id === "gtk") parts.push("GTK ✓ (" + I18n.t("settings.wallpaperpage.sys_theme_reopen_hint") + ")")
            else if (id === "qt") parts.push("Qt ✓")
            else if (id === "editor") parts.push(I18n.t("settings.wallpaperpage.sys_target_editor") + " ✓")
            else if (id === "custom") parts.push("Custom ✓")
        }
        return parts.join(" · ")
    }

    property Process themeApplyProc: Process {
        id: themeApplyProc
        stdout: StdioCollector { id: themeApplyOut; waitForEnd: true }
        onExited: function(code, status) {
            root.syncingSystemTheme = false
            if (code !== 0) {
                root.systemThemeStatusText = I18n.t("settings.wallpaperpage.sys_theme_apply_failed")
                return
            }
            try {
                var rep = JSON.parse(String(themeApplyOut.text || "").trim())
                var list = (rep && Array.isArray(rep.applied))
                    ? rep.applied
                    : (rep && Array.isArray(rep.syncedTargets) ? rep.syncedTargets : [])
                var summary = root._formatSyncedTargets(list)
                root.systemThemeStatusText = summary !== ""
                    ? summary
                    : I18n.t("settings.wallpaperpage.sys_theme_applied", { count: 0 })
            } catch (e) {
                root.systemThemeStatusText = I18n.t("settings.wallpaperpage.sys_theme_applied", { count: 0 })
            }
            root.refreshSystemThemeStatus()
        }
    }

    property Process themeResetProc: Process {
        id: themeResetProc
        stdout: StdioCollector { id: themeResetOut; waitForEnd: true }
        onExited: function(code, status) {
            root.syncingSystemTheme = false
            root.systemThemeStatusText = (code === 0)
                ? I18n.t("settings.wallpaperpage.sys_theme_reset_done")
                : I18n.t("settings.wallpaperpage.sys_theme_apply_failed")
            root.refreshSystemThemeStatus()
        }
    }

    property Process paletteProc: Process {
        id: paletteProc
        stdout: StdioCollector {
            id: paletteOut
            waitForEnd: true
        }
        onExited: function(code, status) {
            root.extractingPalette = false
            var requeue = root._pendingPaletteRun
            var nextPath = root._pendingPalettePath
            var nextMode = root._pendingPaletteMode
            var nextShell = root._pendingPaletteApplyToShell
            root._pendingPaletteRun = false
            root._pendingPalettePath = ""
            root._pendingPaletteMode = ""
            root._pendingPaletteApplyToShell = false

            if (code === 127) {
                console.warn("WallpaperService: qsua wall palette unavailable")
            } else if (code !== 0) {
                console.warn("WallpaperService: qsua wall palette exited with code", code)
            } else {
                try {
                    var pal = JSON.parse(String(paletteOut.text || "").trim())
                    if (pal && pal.ok) {
                        if (Array.isArray(pal.candidates))
                            root.extractedCandidates = pal.candidates
                        root.extractedSecondary = String(pal.secondary || pal.secondaryAccent || "")
                        root.extractedTertiary = String(pal.tertiary || "")
                        root.extractedSurfaceElevated = String(pal.surfaceElevated || "")
                        root.extractedOnAccent = String(pal.onAccent || "")
                        root.extractedBorder = String(pal.border || "")
                        root.extractedDominantBg = String(pal.dominantBg || "")
                        root.extractedScheme = String(pal.scheme || Config.wallpaperPaletteScheme || "fidelity")

                        if (root._paletteApplyToShell) {
                            Config.setProp("Theme.background", String(pal.background))
                            Config.setProp("Theme.surface", String(pal.surface))
                            Config.setProp("Theme.accent", String(pal.accent))
                            Config.setProp("Theme.secondaryAccent", String(pal.secondaryAccent || pal.secondary))
                            Config.setProp("Theme.text", String(pal.text))
                            Config.setProp("Theme.secondaryText", String(pal.secondaryText))
                            Config.setProp("Theme.border", String(pal.border))
                            Config.setProp("Theme.success", String(pal.success))
                            Config.setProp("Theme.warning", String(pal.warning))
                            Config.setProp("Theme.error", String(pal.error))
                            Config.setProp("Theme.activeTheme", "")
                            Config.save()
                        }
                        if (Array.isArray(pal.syncedTargets) && pal.syncedTargets.length > 0)
                            root.systemThemeStatusText = root._formatSyncedTargets(pal.syncedTargets)
                    }
                } catch (e) {
                    console.warn("WallpaperService: palette JSON parse error", e)
                }
            }
            if (requeue)
                root.applyColorsFromWallpaper(nextPath || root.currentPath, nextMode, nextShell)
        }
    }

    function pickFolder() {
        if (folderPickerProc.running)
            return
        root.folderPickerMissing = false
        var startDir = root.expandPath(root.folder)
        if (startDir === "")
            startDir = Quickshell.env("HOME") || "/"
        var title = I18n.t("settings.wallpaperpage.choose_a_wallpaper_folder")
        folderPickerProc.command = [
            "sh", "-c",
            "start=\"${1:-$HOME}\"; [ -d \"$start\" ] || start=\"$HOME\"; " +
            "title=\"${2:-Choose wallpaper folder}\"; " +
            "if command -v zenity >/dev/null 2>&1; then " +
            "  exec zenity --file-selection --directory --title=\"$title\" --filename=\"${start%/}/\" 2>/dev/null; " +
            "elif command -v kdialog >/dev/null 2>&1; then " +
            "  exec kdialog --getexistingdirectory \"$start\" --title \"$title\" 2>/dev/null; " +
            "elif command -v yad >/dev/null 2>&1; then " +
            "  exec yad --file --directory --title=\"$title\" --filename=\"${start%/}/\" 2>/dev/null; " +
            "else exit 127; fi",
            "sh", startDir, title
        ]
        root.pickingFolder = true
        folderPickerProc.running = true
    }

    property Process folderPickerProc: Process {
        id: folderPickerProc
        stdout: StdioCollector {
            id: folderPickerOut
            waitForEnd: true
        }
        onExited: function(code, status) {
            root.pickingFolder = false
            if (code === 127) {
                root.folderPickerMissing = true
                return
            }
            if (code !== 0)
                return
            var chosen = String(folderPickerOut.text || "").trim()
            if (chosen.length > 0)
                root.setFolder(chosen)
        }
    }

    // ================= ONLINE OFFICIAL PACK =================
    readonly property string onlineRepo: "un11on/QuickShellUA-wallpapers"
    readonly property string onlineBranch: "main"
    readonly property string onlineRawBase: "https://raw.githubusercontent.com/un11on/QuickShellUA-wallpapers/main/"
    readonly property string onlineManifestUrl: onlineRawBase + "manifest.json"
    readonly property string onlineTarballUrl: "https://github.com/un11on/QuickShellUA-wallpapers/archive/refs/heads/main.tar.gz"

    property bool onlineLoaded: false
    property bool onlineLoading: false
    property string onlineError: ""
    property var onlineItems: []
    property int onlineCount: 0
    property real onlineTotalSizeBytes: 0
    property string downloadingId: ""
    property bool downloadingPack: false
    property string packStatusText: ""
    property int localIndexRev: 0

    readonly property var _localNameMap: {
        root.localIndexRev
        var m = {}
        var list = root.images || []
        for (var i = 0; i < list.length; ++i) {
            var p = String(list[i].path || "")
            if (p !== "")
                m[root.baseName(p)] = p
        }
        return m
    }

    function onlineThumbUrl(item) {
        if (!item || !item.thumb)
            return ""
        return root.onlineRawBase + String(item.thumb)
    }

    function onlineFileUrl(item) {
        if (!item || !item.file)
            return ""
        return root.onlineRawBase + String(item.file)
    }

    function isOnlineItemDownloaded(item) {
        if (!item || !item.file)
            return false
        var bn = root.baseName(String(item.file))
        return !!root._localNameMap[bn]
    }

    function _resolveDownloadDir() {
        var dir = root.expandPath(Config.wallpaperFolder)
        if (dir === "") {
            var home = String(Quickshell.env("HOME") || "")
            dir = home + "/Pictures/Wallpapers"
        }
        return dir
    }

    function _ensureConfiguredFolder(dir) {
        if (String(Config.wallpaperFolder || "").trim() === "") {
            root._settingFolder = true
            Config.setProp("Wallpaper.folder", dir)
            Config.save()
            root._settingFolder = false
        }
    }

    function ensureOnlineCatalog() {
        if (root.onlineLoaded || root.onlineLoading)
            return
        root.refreshOnlineCatalog()
    }

    function refreshOnlineCatalog() {
        if (onlineManifestProc.running)
            return
        root.onlineLoading = true
        root.onlineError = ""
        onlineManifestProc.command = [
            "curl", "-fsSL", "--connect-timeout", "10", "--max-time", "25",
            root.onlineManifestUrl
        ]
        onlineManifestProc.running = true
    }

    property Process onlineManifestProc: Process {
        id: onlineManifestProc
        stdout: StdioCollector {
            id: onlineManifestOut
            waitForEnd: true
        }
        onExited: function(code, status) {
            root.onlineLoading = false
            if (code !== 0) {
                root.onlineError = I18n.t("settings.wallpaperpage.online_load_failed")
                return
            }
            try {
                var parsed = JSON.parse(String(onlineManifestOut.text || "").trim())
                var arr = parsed && Array.isArray(parsed.wallpapers) ? parsed.wallpapers : []
                root.onlineItems = arr
                root.onlineCount = arr.length
                var total = Number(parsed && parsed.totalSizeBytes) || 0
                if (total <= 0) {
                    for (var i = 0; i < arr.length; ++i)
                        total += Number(arr[i].sizeBytes) || 0
                }
                root.onlineTotalSizeBytes = total
                root.onlineLoaded = true
                root.onlineError = ""
            } catch (e) {
                root.onlineError = I18n.t("settings.wallpaperpage.online_load_failed")
            }
        }
    }

    function downloadAndApply(item) {
        if (!item || !item.file)
            return
        var bn = root.baseName(String(item.file))
        var existing = root._localNameMap[bn]
        if (existing) {
            root.applyWallpaper(existing, Config.wallpaperMonitor, Config.wallpaperFillMode)
            return
        }
        if (onlineSingleProc.running)
            return
        var dir = root._resolveDownloadDir()
        var dest = dir + "/" + bn
        var url = root.onlineFileUrl(item)
        root.downloadingId = String(item.id || bn)
        root.onlineError = ""
        onlineSingleProc.targetDir = dir
        onlineSingleProc.targetPath = dest
        onlineSingleProc.command = [
            "sh", "-c",
            "mkdir -p -- \"$1\" && curl -fsSL --connect-timeout 15 --max-time 120 -o \"$2.tmp\" \"$3\" && mv -f -- \"$2.tmp\" \"$2\"",
            "sh", dir, dest, url
        ]
        onlineSingleProc.running = true
    }

    property Process onlineSingleProc: Process {
        id: onlineSingleProc
        property string targetDir: ""
        property string targetPath: ""
        onExited: function(code, status) {
            var dir = onlineSingleProc.targetDir
            var dest = onlineSingleProc.targetPath
            root.downloadingId = ""
            if (code !== 0) {
                root.onlineError = I18n.t("settings.wallpaperpage.online_download_failed")
                return
            }
            root._ensureConfiguredFolder(dir)
            root.applyWallpaper(dest, Config.wallpaperMonitor, Config.wallpaperFillMode)
            root.scan()
            root.localIndexRev++
        }
    }

    function downloadPack() {
        if (onlinePackProc.running)
            return
        var dir = root._resolveDownloadDir()
        root.downloadingPack = true
        root.onlineError = ""
        root.packStatusText = I18n.t("settings.wallpaperpage.online_pack_downloading")
        onlinePackProc.targetDir = dir
        onlinePackProc.command = [
            "sh", "-c",
            "mkdir -p -- \"$1\" && curl -fsSL --connect-timeout 15 \"$2\" | tar -xzf - --strip-components=2 -C \"$1\" --wildcards '*/wallpapers/*'",
            "sh", dir, root.onlineTarballUrl
        ]
        onlinePackProc.running = true
    }

    function cancelPackDownload() {
        if (onlinePackProc.running) {
            onlinePackProc.running = false
            root.downloadingPack = false
            root.packStatusText = ""
        }
    }

    property Process onlinePackProc: Process {
        id: onlinePackProc
        property string targetDir: ""
        onExited: function(code, status) {
            var wasRunning = root.downloadingPack
            var dir = onlinePackProc.targetDir
            root.downloadingPack = false
            if (!wasRunning)
                return
            if (code !== 0) {
                root.packStatusText = ""
                root.onlineError = I18n.t("settings.wallpaperpage.online_download_failed")
                return
            }
            root._ensureConfiguredFolder(dir)
            root.packStatusText = I18n.t("settings.wallpaperpage.online_pack_done")
            root._applyFirstAfterPack = (String(Config.wallpaperCurrentPath || "").trim() === "")
            root.scan()
            root.localIndexRev++
        }
    }

    property bool _applyFirstAfterPack: false
    property Connections _packScanConn: Connections {
        target: root
        function onScanFinished() {
            root.localIndexRev++
            if (root._applyFirstAfterPack) {
                root._applyFirstAfterPack = false
                if (root.images && root.images.length > 0 && root.images[0].path) {
                    root.applyWallpaper(root.images[0].path,
                                        Config.wallpaperMonitor,
                                        Config.wallpaperFillMode)
                }
            }
        }
    }

    Component.onCompleted: {
        // Lazy: initialize() викликається з shell.qml, щоб не сканувати
        // колекцію під час старту без потреби.
        root._detectAvif()
    }
}
