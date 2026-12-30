pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// ============================================================================
// DesktopIconsService — event-driven interactive desktop controller backed by
// native Rust `qsua desktop` (Linux inotify watcher + Freedesktop Trash +
// Wayland `text/uri-list` clipboard).
//
// Zero idle overhead:
//   • `inotify` watcher runs ONLY while `Config.desktopIconsEnabled === true`
//     and blocks inside kernel `poll(..., -1)` (0.00% CPU).
//   • Icon grid positions live strictly in gitignored `desktop-icons.json`.
// ============================================================================
QtObject {
    id: root

    property string desktopDir: ""
    property var rawItems: []
    property var gridPositions: ({}) // filename -> { col: int, row: int }
    property bool loadedPositions: false
    property bool hasClipboardFiles: false
    property bool clipboardIsCut: false
    property var cutNames: []
    property string lastError: ""
    property bool busy: false
    property int revision: 0

    readonly property string qsuaBin: Paths.qsuaBin
    readonly property string positionsPath: Paths.stateDir + "/desktop-icons.json"

    readonly property var sortedItems: {
        var list = (root.rawItems || []).slice()
        var mode = Config.desktopIconsSortBy
        if (mode === "name" || mode === "manual") {
            list.sort(function(a, b) {
                if (a.isDir !== b.isDir) return a.isDir ? -1 : 1
                return String(a.displayName || a.name).toLowerCase().localeCompare(
                    String(b.displayName || b.name).toLowerCase()
                )
            })
        } else if (mode === "date") {
            list.sort(function(a, b) {
                if (a.isDir !== b.isDir) return a.isDir ? -1 : 1
                return Number(b.mtime || 0) - Number(a.mtime || 0)
            })
        } else if (mode === "type") {
            list.sort(function(a, b) {
                if (a.isDir !== b.isDir) return a.isDir ? -1 : 1
                var cmp = String(a.mimeType || "").localeCompare(String(b.mimeType || ""))
                if (cmp !== 0) return cmp
                return String(a.displayName || a.name).toLowerCase().localeCompare(
                    String(b.displayName || b.name).toLowerCase()
                )
            })
        } else if (mode === "size") {
            list.sort(function(a, b) {
                if (a.isDir !== b.isDir) return a.isDir ? -1 : 1
                return Number(b.size || 0) - Number(a.size || 0)
            })
        }
        return list
    }

    signal operationCompleted(string op, var result)

    property string _listBuf: ""
    property string _opBuf: ""
    property string _opKind: ""
    property var _opCallback: null
    property string _clipBuf: ""
    property bool _listPending: false

    function startWatching() {
        if (!Config.desktopIconsEnabled)
            return
        if (!watchProc.running) {
            watchProc.command = [root.qsuaBin, "desktop", "watch"]
            watchProc.running = true
        }
        root.refreshList()
    }

    function stopWatching() {
        if (watchProc.running)
            watchProc.running = false
    }

    function refreshList() {
        if (!Config.desktopIconsEnabled)
            return
        if (listProc.running) {
            root._listPending = true
            return
        }
        root._listBuf = ""
        var cmd = [root.qsuaBin, "desktop", "list"]
        if (Config.desktopIconsShowHidden)
            cmd.push("--show-hidden")
        listProc.command = cmd
        listProc.running = true
    }

    function _runOp(kind, args, cb) {
        if (opProc.running)
            return false
        root.busy = true
        root.lastError = ""
        root._opBuf = ""
        root._opKind = kind
        root._opCallback = (typeof cb === "function") ? cb : null
        opProc.command = [root.qsuaBin, "desktop"].concat(args)
        opProc.running = true
        return true
    }

    function createFolder(name, cb) {
        return _runOp("create-folder", ["create-folder", String(name || I18n.t("desktopIcons.default_folder_name"))], cb)
    }

    function createFile(name, template, cb) {
        var tpl = String(template || "txt")
        var defName = tpl === "sh"
            ? I18n.t("desktopIcons.default_script_name")
            : (tpl === "desktop" ? I18n.t("desktopIcons.default_desktop_name") : I18n.t("desktopIcons.default_file_name"))
        return _runOp("create-file", ["create-file", String(name || defName), "--template", tpl], cb)
    }

    function renameEntry(oldName, newName, cb) {
        var from = String(oldName || "").trim()
        var to = String(newName || "").trim()
        if (!from || !to)
            return false
        return _runOp("rename", ["rename", from, to], function(res) {
            if (res && res.ok && res.name) {
                // Preserve grid cell coordinates across rename
                var map = Object.assign({}, root.gridPositions)
                if (map[from]) {
                    map[String(res.name)] = map[from]
                    delete map[from]
                    root.gridPositions = map
                    root._scheduleSavePositions()
                }
            }
            if (typeof cb === "function")
                cb(res)
        })
    }

    function copyEntries(names, cb) {
        if (!Array.isArray(names) || names.length === 0)
            return false
        return _runOp("copy", ["copy"].concat(names), function(res) {
            if (res && res.ok) {
                root.hasClipboardFiles = true
                root.clipboardIsCut = false
                root.cutNames = []
            }
            if (typeof cb === "function")
                cb(res)
        })
    }

    function cutEntries(names, cb) {
        if (!Array.isArray(names) || names.length === 0)
            return false
        var snapshot = names.slice()
        return _runOp("cut", ["cut"].concat(snapshot), function(res) {
            if (res && res.ok) {
                root.hasClipboardFiles = true
                root.clipboardIsCut = true
                root.cutNames = snapshot
            }
            if (typeof cb === "function")
                cb(res)
        })
    }

    function pasteEntries(cb) {
        return _runOp("paste", ["paste"], function(res) {
            if (res && res.ok && root.clipboardIsCut) {
                root.clipboardIsCut = false
                root.cutNames = []
            }
            if (typeof cb === "function")
                cb(res)
        })
    }

    function trashEntries(names, cb) {
        if (!Array.isArray(names) || names.length === 0)
            return false
        return _runOp("trash", ["trash"].concat(names), cb)
    }

    function deletePermanentEntries(names, cb) {
        if (!Array.isArray(names) || names.length === 0)
            return false
        return _runOp("delete-permanent", ["delete-permanent", "--confirm"].concat(names), cb)
    }

    function openEntry(name) {
        if (!name) return false
        return _runOp("open", ["open", String(name)], null)
    }

    function openTerminal(subDirName) {
        var args = ["open-terminal"]
        if (subDirName && String(subDirName).length > 0)
            args.push(String(subDirName))
        return _runOp("open-terminal", args, null)
    }

    function openFileManager() {
        return _runOp("open-fm", ["open-fm"], null)
    }

    function statEntry(name, cb) {
        if (!name) return false
        return _runOp("stat", ["stat", String(name)], cb)
    }

    function addAppShortcut(desktopPathOrId, targetCol, targetRow, cb) {
        var ref = String(desktopPathOrId || "").trim()
        if (!ref) return false
        var col = (targetCol !== undefined && targetCol !== null) ? Number(targetCol) : -1
        var row = (targetRow !== undefined && targetRow !== null) ? Number(targetRow) : -1
        return _runOp("add-app-shortcut", ["add-app-shortcut", ref], function(res) {
            if (res && res.ok && res.name) {
                if (col >= 0 && row >= 0)
                    root.setIconPosition(String(res.name), col, row)
                LiveActivityService.start({
                    id: "desktop-shortcut",
                    title: I18n.t("desktopIcons.shortcutAdded"),
                    detail: String(res.displayName || res.name),
                    glyph: "󰀻",
                    tint: String(Theme.accentGreen),
                    persistent: false,
                    ttlMs: 3200,
                    source: "desktop",
                    actions: []
                })
            }
            if (typeof cb === "function")
                cb(res)
        })
    }

    function importUris(uris, mode, targetSubdir, targetCol, targetRow, cb) {
        if (!Array.isArray(uris) || uris.length === 0)
            return false
        var m = String(mode || "copy").trim().toLowerCase()
        if (m !== "copy" && m !== "move" && m !== "link")
            m = "copy"
        var sub = String(targetSubdir || "").trim()
        var col = (targetCol !== undefined && targetCol !== null) ? Number(targetCol) : -1
        var row = (targetRow !== undefined && targetRow !== null) ? Number(targetRow) : -1

        var args = ["import-uris", "--mode", m]
        if (sub.length > 0)
            args.push("--subdir", sub)
        for (var i = 0; i < uris.length; ++i) {
            var u = String(uris[i] || "").trim()
            if (u.length > 0)
                args.push(u)
        }
        if (args.length <= (sub.length > 0 ? 5 : 3))
            return false

        return _runOp("import-uris", args, function(res) {
            if (res && res.ok && sub.length === 0 && col >= 0 && row >= 0 && Array.isArray(res.created)) {
                for (var k = 0; k < res.created.length; ++k)
                    root.setIconPosition(String(res.created[k]), col, row + k)
            }
            if (typeof cb === "function")
                cb(res)
        })
    }

    function moveIntoFolder(names, targetFolder, mode, cb) {
        if (!Array.isArray(names) || names.length === 0)
            return false
        var tf = String(targetFolder || "").trim()
        if (!tf)
            return false
        var m = String(mode || "move").trim().toLowerCase() === "copy" ? "copy" : "move"

        var args = ["move-into-folder", "--target", tf, "--mode", m]
        for (var i = 0; i < names.length; ++i) {
            var n = String(names[i] || "").trim()
            if (n.length > 0 && n !== tf)
                args.push(n)
        }
        if (args.length <= 5)
            return false

        return _runOp("move-into-folder", args, function(res) {
            if (res && res.ok && Number(res.movedCount || 0) > 0) {
                var moved = Array.isArray(res.movedNames) ? res.movedNames : []
                if (m === "move" && moved.length > 0) {
                    var map = Object.assign({}, root.gridPositions)
                    var removedAny = false
                    for (var j = 0; j < moved.length; ++j) {
                        if (map[moved[j]]) {
                            delete map[moved[j]]
                            removedAny = true
                        }
                    }
                    if (removedAny) {
                        root.gridPositions = map
                        root.revision++
                        root._scheduleSavePositions()
                    }
                }
                var cnt = Number(res.movedCount || moved.length)
                var titleText = m === "copy"
                    ? (cnt === 1
                        ? I18n.t("desktopIcons.copiedOne", { folder: tf })
                        : I18n.t("desktopIcons.copiedMany", { count: cnt, folder: tf }))
                    : (cnt === 1
                        ? I18n.t("desktopIcons.movedOne", { folder: tf })
                        : I18n.t("desktopIcons.movedMany", { count: cnt, folder: tf }))
                LiveActivityService.start({
                    id: "desktop-folder-move",
                    title: titleText,
                    detail: moved.slice(0, 3).join(", "),
                    glyph: m === "copy" ? "󰆏" : "󰉋",
                    tint: String(Theme.accentGreen),
                    persistent: false,
                    ttlMs: 3200,
                    source: "desktop",
                    actions: []
                })
            }
            if (typeof cb === "function")
                cb(res)
        })
    }

    function checkClipboardHasFiles() {
        if (clipProbeProc.running)
            return
        root._clipBuf = ""
        clipProbeProc.command = [
            "sh", "-c",
            "if wl-paste --list-types 2>/dev/null | grep -qE '^(text/uri-list|x-special/gnome-copied-files)$'; then echo 1; elif [ -s \"${XDG_RUNTIME_DIR:-/tmp}/qsua-desktop-clip.json\" ]; then echo 1; else echo 0; fi"
        ]
        clipProbeProc.running = true
    }

    // ---- Grid positions persistence (`desktop-icons.json`, strictly gitignored) ----
    function setIconPosition(name, col, row) {
        var key = String(name || "")
        if (!key) return
        var map = Object.assign({}, root.gridPositions)
        map[key] = { col: Math.max(0, Math.round(col)), row: Math.max(0, Math.round(row)) }
        root.gridPositions = map
        root.revision++
        if (Config.desktopIconsSortBy !== "manual")
            Config.setProp("DesktopIcons.sortBy", "manual")
        root._scheduleSavePositions()
    }

    function clearManualPositions() {
        root.gridPositions = ({})
        root.revision++
        root._scheduleSavePositions()
    }

    function _pruneMissingPositions(items) {
        if (!root.loadedPositions)
            return
        var alive = ({})
        for (var i = 0; i < items.length; ++i)
            alive[items[i].name] = true
        var cur = root.gridPositions || ({})
        var keys = Object.keys(cur)
        var changed = false
        var next = ({})
        for (var j = 0; j < keys.length; ++j) {
            if (alive[keys[j]]) next[keys[j]] = cur[keys[j]]
            else changed = true
        }
        if (changed) {
            root.gridPositions = next
            root._scheduleSavePositions()
        }
    }

    function _scheduleSavePositions() {
        if (!root.loadedPositions)
            return
        savePosTimer.restart()
    }

    function _flushSavePositions() {
        if (!root.loadedPositions || savePosProc.running)
            return
        var payload = JSON.stringify({ version: 1, positions: root.gridPositions || ({}) }, null, 2) + "\n"
        savePosProc.command = [
            "python3", "-c",
            "import os, sys; p = sys.argv[1]; os.makedirs(os.path.dirname(p) or '.', exist_ok=True); tmp = p + '.tmp'; data = sys.argv[2]; open(tmp, 'w', encoding='utf-8').write(data); os.replace(tmp, p)",
            root.positionsPath,
            payload
        ]
        savePosProc.running = true
    }

    function statusSnapshot() {
        return {
            ok: true,
            enabled: Config.desktopIconsEnabled,
            watching: watchProc.running,
            desktopDir: root.desktopDir,
            count: root.rawItems ? root.rawItems.length : 0,
            iconSize: Config.desktopIconsSize,
            sortBy: Config.desktopIconsSortBy,
            showHidden: Config.desktopIconsShowHidden,
            showThumbnails: Config.desktopIconsShowThumbnails,
            hasClipboardFiles: root.hasClipboardFiles,
            lastError: root.lastError
        }
    }

    property FileView _posFile: FileView {
        path: root.positionsPath
        watchChanges: false
        onLoaded: {
            try {
                var raw = String(text() || "").trim()
                if (raw.length > 0) {
                    var parsed = JSON.parse(raw)
                    if (parsed && parsed.positions && typeof parsed.positions === "object")
                        root.gridPositions = parsed.positions
                }
            } catch (e) {
                console.warn("DesktopIconsService: desktop-icons.json parse error:", e)
            }
            root.loadedPositions = true
            root.revision++
        }
        onLoadFailed: {
            root.loadedPositions = true
        }
    }

    property Timer _savePosTimer: Timer {
        id: savePosTimer
        interval: 250
        repeat: false
        onTriggered: root._flushSavePositions()
    }

    property Process _savePosProc: Process {
        id: savePosProc
    }

    property Connections _cfgWatch: Connections {
        target: Config
        function onDesktopIconsShowHiddenChanged() {
            if (Config.desktopIconsEnabled)
                root.refreshList()
        }
        function onDesktopIconsSortByChanged() {
            root.revision++
        }
    }

    property Process _watchProc: Process {
        id: watchProc
        stdout: SplitParser {
            onRead: function(line) {
                var s = String(line || "").trim()
                if (!s) return
                try {
                    var ev = JSON.parse(s)
                    if (ev && ev.dir)
                        root.desktopDir = String(ev.dir)
                    if (ev && ev.event === "changed")
                        root.refreshList()
                } catch (e) {}
            }
        }
    }

    property Process _listProc: Process {
        id: listProc
        stdout: SplitParser {
            onRead: function(line) { root._listBuf += line + "\n" }
        }
        onExited: function(code) {
            var raw = root._listBuf.trim()
            root._listBuf = ""
            if (code === 0 && raw.length > 0) {
                try {
                    var parsed = JSON.parse(raw)
                    if (parsed && parsed.ok) {
                        if (parsed.dir)
                            root.desktopDir = String(parsed.dir)
                        var items = Array.isArray(parsed.items) ? parsed.items : []
                        root.rawItems = items
                        root._pruneMissingPositions(items)
                        root.revision++
                    }
                } catch (e) {
                    console.warn("DesktopIconsService: list JSON error:", e)
                }
            }
            if (root._listPending) {
                root._listPending = false
                root.refreshList()
            }
        }
    }

    property Process _opProc: Process {
        id: opProc
        stdout: SplitParser {
            onRead: function(line) { root._opBuf += line + "\n" }
        }
        onExited: function(code) {
            root.busy = false
            var raw = root._opBuf.trim()
            var kind = root._opKind
            var cb = root._opCallback
            root._opBuf = ""
            root._opKind = ""
            root._opCallback = null

            var res = { ok: code === 0 }
            if (raw.length > 0) {
                try {
                    res = JSON.parse(raw)
                } catch (e) {}
            }
            if (!res.ok)
                root.lastError = String(res.error || I18n.t("desktopIcons.err_operation"))
            else
                root.lastError = ""

            if (kind === "create-folder" || kind === "create-file" || kind === "rename"
                    || kind === "paste" || kind === "trash" || kind === "delete-permanent"
                    || kind === "add-app-shortcut" || kind === "import-uris"
                    || kind === "move-into-folder") {
                root.refreshList()
            }
            root.operationCompleted(kind, res)
            if (typeof cb === "function")
                cb(res)
        }
    }

    property Process _clipProbeProc: Process {
        id: clipProbeProc
        stdout: SplitParser {
            onRead: function(line) { root._clipBuf += line }
        }
        onExited: function() {
            root.hasClipboardFiles = root._clipBuf.trim() === "1"
            root._clipBuf = ""
        }
    }
}
