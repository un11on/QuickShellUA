import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "."

// ============================================================================
// DesktopIconsLayer — interactive desktop folder view on WlrLayer.Bottom
// (below WidgetRenderer and above WallpaperLayer), with Overlay context menus
// and compact Rename / Create / Properties / Permanent-Delete dialogs.
//
// Zero idle overhead:
//   • Loaded strictly via IdleLazyLoader (`loaded: false` when disabled).
//   • Event-driven `inotify` watcher starts on mount and stops on unload.
//   • WlrKeyboardFocus.None by default; switches to OnDemand only when items
//     are selected so open apps never lose keyboard focus.
// ============================================================================
Scope {
    id: deskScope

    signal openWallpaperPickerRequested()
    signal openSettingsRequested()

    property var selectedNames: []
    property string primarySelected: ""
    property bool menuOpen: false
    property string menuKind: "desktop" // "desktop" | "item" | "drop"
    property real menuX: 120
    property real menuY: 120
    property bool createSubOpen: false
    property bool sortSubOpen: false

    // Pending external file-manager drop state (for KDE-style Copy/Move/Link menu)
    property var pendingDropUris: []
    property int pendingDropCol: -1
    property int pendingDropRow: -1
    property string pendingDropSubdir: ""

    // Dialogs: "" | "create-folder" | "create-file" | "rename" | "confirm-delete" | "properties"
    property string dialogMode: ""
    property string dialogTemplate: "txt"
    property string dialogTargetName: ""
    property string dialogError: ""
    property var dialogDeleteNames: []
    property var propData: null

    readonly property bool overlayActive: deskScope.menuOpen || deskScope.dialogMode !== ""
    readonly property bool needsKeyboardFocus: deskScope.selectedNames.length > 0 || deskScope.overlayActive

    readonly property var targetScreen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    // Grid cell sizing by Config.desktopIconsSize
    readonly property int iconPx: Config.desktopIconsSize === "compact" ? 36
        : (Config.desktopIconsSize === "large" ? 58 : 46)
    readonly property int cellW: Config.desktopIconsSize === "compact" ? 84
        : (Config.desktopIconsSize === "large" ? 112 : 96)
    readonly property int cellH: Config.desktopIconsSize === "compact" ? 90
        : (Config.desktopIconsSize === "large" ? 120 : 104)

    Component.onCompleted: {
        DesktopIconsService.startWatching()
    }
    Component.onDestruction: {
        DesktopIconsService.stopWatching()
    }

    function isSelected(name) {
        return deskScope.selectedNames.indexOf(name) >= 0
    }

    function isCut(name) {
        return DesktopIconsService.clipboardIsCut && DesktopIconsService.cutNames.indexOf(name) >= 0
    }

    function clearSelection() {
        if (deskScope.selectedNames.length > 0)
            deskScope.selectedNames = []
        deskScope.primarySelected = ""
    }

    function selectSingle(name) {
        deskScope.selectedNames = [name]
        deskScope.primarySelected = name
    }

    function toggleSelect(name) {
        var cur = deskScope.selectedNames.slice()
        var idx = cur.indexOf(name)
        if (idx >= 0) cur.splice(idx, 1)
        else cur.push(name)
        deskScope.selectedNames = cur
        deskScope.primarySelected = cur.length > 0 ? cur[cur.length - 1] : ""
    }

    function selectAll() {
        var list = DesktopIconsService.sortedItems || []
        var names = []
        for (var i = 0; i < list.length; ++i)
            names.push(list[i].name)
        deskScope.selectedNames = names
        deskScope.primarySelected = names.length > 0 ? names[0] : ""
    }

    function findItemByName(name) {
        var list = DesktopIconsService.rawItems || []
        for (var i = 0; i < list.length; ++i) {
            if (list[i].name === name)
                return list[i]
        }
        return null
    }

    function closeMenusAndDialogs() {
        deskScope.menuOpen = false
        deskScope.createSubOpen = false
        deskScope.sortSubOpen = false
        deskScope.dialogMode = ""
        deskScope.dialogError = ""
    }

    function openContextMenu(kind, gx, gy) {
        deskScope.dialogMode = ""
        deskScope.dialogError = ""
        deskScope.createSubOpen = false
        deskScope.sortSubOpen = false
        deskScope.menuKind = kind
        deskScope.menuX = gx
        deskScope.menuY = gy
        if (kind === "desktop")
            DesktopIconsService.checkClipboardHasFiles()
        deskScope.menuOpen = true
    }

    function openDropActionMenu(uris, col, row, subdir, gx, gy) {
        deskScope.pendingDropUris = uris.slice()
        deskScope.pendingDropCol = col
        deskScope.pendingDropRow = row
        deskScope.pendingDropSubdir = String(subdir || "")
        deskScope.openContextMenu("drop", gx, gy)
    }

    function executePendingDrop(mode) {
        var uris = deskScope.pendingDropUris.slice()
        var col = deskScope.pendingDropCol
        var row = deskScope.pendingDropRow
        var sub = deskScope.pendingDropSubdir
        deskScope.pendingDropUris = []
        deskScope.pendingDropSubdir = ""
        deskScope.closeMenusAndDialogs()
        if (uris.length > 0)
            DesktopIconsService.importUris(uris, mode, sub, col, row, null)
    }

    function openCreateDialog(isFolder, template) {
        deskScope.menuOpen = false
        deskScope.dialogError = ""
        deskScope.dialogTemplate = String(template || "txt")
        deskScope.dialogTargetName = ""
        deskScope.dialogMode = isFolder ? "create-folder" : "create-file"
        var initial = isFolder
            ? I18n.t("desktopIcons.default_folder_name")
            : (deskScope.dialogTemplate === "sh"
                ? I18n.t("desktopIcons.default_script_name")
                : (deskScope.dialogTemplate === "desktop"
                    ? I18n.t("desktopIcons.default_desktop_name")
                    : I18n.t("desktopIcons.default_file_name")))
        inputField.text = initial
        Qt.callLater(function() {
            inputField.forceActiveFocus()
            var dot = initial.lastIndexOf(".")
            if (!isFolder && dot > 0) inputField.select(0, dot)
            else inputField.selectAll()
        })
    }

    function openRenameDialog(name) {
        if (!name) return
        deskScope.menuOpen = false
        deskScope.dialogError = ""
        deskScope.dialogTargetName = name
        deskScope.dialogMode = "rename"
        inputField.text = name
        Qt.callLater(function() {
            inputField.forceActiveFocus()
            var item = deskScope.findItemByName(name)
            var dot = name.lastIndexOf(".")
            if (item && !item.isDir && dot > 0) inputField.select(0, dot)
            else inputField.selectAll()
        })
    }

    function openConfirmDeleteDialog(names) {
        if (!Array.isArray(names) || names.length === 0) return
        deskScope.menuOpen = false
        deskScope.dialogError = ""
        deskScope.dialogDeleteNames = names.slice()
        deskScope.dialogMode = "confirm-delete"
    }

    function openPropertiesDialog(name) {
        if (!name) return
        deskScope.menuOpen = false
        deskScope.dialogError = ""
        deskScope.propData = null
        deskScope.dialogTargetName = name
        deskScope.dialogMode = "properties"
        DesktopIconsService.statEntry(name, function(res) {
            if (res && res.ok)
                deskScope.propData = res
            else
                deskScope.dialogError = (res && res.error) ? String(res.error) : I18n.t("desktopIcons.err_operation")
        })
    }

    function submitInputDialog() {
        var val = String(inputField.text || "").trim()
        if (val.length === 0) {
            deskScope.dialogError = I18n.t("desktopIcons.err_empty_name")
            return
        }
        if (deskScope.dialogMode === "create-folder") {
            DesktopIconsService.createFolder(val, function(res) {
                if (res && res.ok) {
                    deskScope.dialogMode = ""
                    if (res.name) deskScope.selectSingle(String(res.name))
                } else {
                    deskScope.dialogError = (res && res.error) ? String(res.error) : I18n.t("desktopIcons.err_operation")
                }
            })
        } else if (deskScope.dialogMode === "create-file") {
            DesktopIconsService.createFile(val, deskScope.dialogTemplate, function(res) {
                if (res && res.ok) {
                    deskScope.dialogMode = ""
                    if (res.name) deskScope.selectSingle(String(res.name))
                } else {
                    deskScope.dialogError = (res && res.error) ? String(res.error) : I18n.t("desktopIcons.err_operation")
                }
            })
        } else if (deskScope.dialogMode === "rename") {
            var oldN = deskScope.dialogTargetName
            if (val === oldN) {
                deskScope.dialogMode = ""
                return
            }
            DesktopIconsService.renameEntry(oldN, val, function(res) {
                if (res && res.ok) {
                    deskScope.dialogMode = ""
                    if (res.name) deskScope.selectSingle(String(res.name))
                } else {
                    deskScope.dialogError = (res && res.error) ? String(res.error) : I18n.t("desktopIcons.err_operation")
                }
            })
        }
    }

    function resolveIconSource(item) {
        if (!item) return ""
        if (Config.desktopIconsShowThumbnails && item.thumbPath && String(item.thumbPath).length > 0)
            return "file://" + String(item.thumbPath)
        var ic = String(item.iconName || "").trim()
        if (ic.length === 0) return ""
        if (ic.indexOf("/") === 0) return "file://" + ic
        var p = Quickshell.iconPath(ic, true)
        return p ? String(p) : ""
    }

    function formatBytes(bytes) {
        var b = Number(bytes || 0)
        if (b < 1024) return b + " B"
        if (b < 1048576) return (b / 1024).toFixed(1) + " KiB"
        if (b < 1073741824) return (b / 1048576).toFixed(1) + " MiB"
        return (b / 1073741824).toFixed(2) + " GiB"
    }

    function formatTimestamp(sec) {
        var s = Number(sec || 0)
        if (s <= 0) return "—"
        return Qt.formatDateTime(new Date(s * 1000), "yyyy-MM-dd HH:mm")
    }

    // =========================================================================
    // 1. Desktop Icon Grid Surface (WlrLayer.Bottom, strictly below widgets)
    // =========================================================================
    PanelWindow {
        id: deskWin

        screen: deskScope.targetScreen
        visible: deskScope.targetScreen !== null && Config.desktopIconsEnabled && !SafeModeService.safeMode
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }

        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "qsua-desktop-icons"
        WlrLayershell.keyboardFocus: deskScope.needsKeyboardFocus ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        readonly property int dockBottomReserve: (Config.dockEnabled && Config.dockVisibilityMode === "always")
            ? (Config.dockIconSize + Config.dockBottomMargin + 28)
            : 12

        readonly property int safeTop: Math.max(12, PanelController.barClearanceTop + 4)
        readonly property int safeBottom: Math.max(dockBottomReserve, PanelController.barClearanceBottom + 4)
        readonly property int safeLeft: Math.max(12, PanelController.barClearanceLeft + 4)
        readonly property int safeRight: Math.max(12, PanelController.barClearanceRight + 4)

        // Safe work area avoiding TopBar (all 4 edges) and bottom AppDock
        Item {
            id: workArea
            anchors.fill: parent
            anchors.topMargin: deskWin.safeTop
            anchors.bottomMargin: deskWin.safeBottom
            anchors.leftMargin: deskWin.safeLeft
            anchors.rightMargin: deskWin.safeRight

            readonly property int cols: Math.max(1, Math.floor(width / deskScope.cellW))
            readonly property int rows: Math.max(1, Math.floor(height / deskScope.cellH))

            // Drag preview state (internal icon reposition & folder drop)
            property bool draggingIcon: false
            property string draggedName: ""
            property var draggedNames: []
            property int dropCol: -1
            property int dropRow: -1
            property string hoveredDropFolderName: ""
            property string hoveredDropFolderDisplay: ""
            property bool dragCopyMode: false
            property real dragPointerX: 0
            property real dragPointerY: 0

            // External Drag-and-Drop hover state (from CommandPalette or file managers)
            property bool extDropActive: false
            property int extDropCol: -1
            property int extDropRow: -1
            property string extDropFolderName: ""
            property string extDropFolderDisplay: ""
            property bool extDropIsApp: false

            // Marquee rubber-band selection state
            property bool marqueeActive: false
            property real marqueeStartX: 0
            property real marqueeStartY: 0
            property real marqueeCurX: 0
            property real marqueeCurY: 0

            // Compute grid cell (col, row) for every desktop item
            readonly property var layoutList: {
                var _rev = DesktopIconsService.revision
                var items = DesktopIconsService.sortedItems || []
                var manual = Config.desktopIconsSortBy === "manual"
                var saved = DesktopIconsService.gridPositions || ({})
                var maxC = workArea.cols
                var maxR = workArea.rows
                var occupied = ({})
                var assigned = new Array(items.length)

                function cellKey(c, r) { return c + "," + r }

                // Pass 1: honor saved manual grid positions
                if (manual) {
                    for (var i = 0; i < items.length; ++i) {
                        var pos = saved[items[i].name]
                        if (pos && pos.col !== undefined && pos.row !== undefined) {
                            var c = Math.max(0, Math.min(maxC - 1, Math.round(Number(pos.col))))
                            var r = Math.max(0, Math.min(maxR - 1, Math.round(Number(pos.row))))
                            var k = cellKey(c, r)
                            if (!occupied[k]) {
                                occupied[k] = true
                                assigned[i] = { item: items[i], col: c, row: r }
                            }
                        }
                    }
                }

                // Pass 2: column-major top-to-bottom fill for remaining items
                var fc = 0
                var fr = 0
                for (var j = 0; j < items.length; ++j) {
                    if (assigned[j]) continue
                    while (occupied[cellKey(fc, fr)] && fc < maxC * 2) {
                        fr++
                        if (fr >= maxR) {
                            fr = 0
                            fc++
                        }
                    }
                    var useC = Math.min(maxC - 1, fc)
                    var useR = Math.min(maxR - 1, fr)
                    occupied[cellKey(useC, useR)] = true
                    assigned[j] = { item: items[j], col: useC, row: useR }
                    fr++
                    if (fr >= maxR) {
                        fr = 0
                        fc++
                    }
                }
                return assigned
            }

            function findNearestFreeCell(prefCol, prefRow, ignoreName) {
                var c0 = Math.max(0, Math.min(workArea.cols - 1, prefCol))
                var r0 = Math.max(0, Math.min(workArea.rows - 1, prefRow))
                var occ = ({})
                var list = workArea.layoutList || []
                for (var i = 0; i < list.length; ++i) {
                    if (list[i] && list[i].item.name !== ignoreName)
                        occ[list[i].col + "," + list[i].row] = true
                }
                if (!occ[c0 + "," + r0])
                    return { col: c0, row: r0 }
                var bestC = c0
                var bestR = r0
                var bestDist = 1e9
                for (var c = 0; c < workArea.cols; ++c) {
                    for (var r = 0; r < workArea.rows; ++r) {
                        if (occ[c + "," + r]) continue
                        var d = (c - c0) * (c - c0) + (r - r0) * (r - r0)
                        if (d < bestDist) {
                            bestDist = d
                            bestC = c
                            bestR = r
                        }
                    }
                }
                return { col: bestC, row: bestR }
            }

            function folderAtCell(col, row) {
                var list = workArea.layoutList || []
                for (var i = 0; i < list.length; ++i) {
                    var rec = list[i]
                    if (rec && rec.col === col && rec.row === row && rec.item && rec.item.isDir === true)
                        return rec.item
                }
                return null
            }

            // Inner ~75% drop zone of a folder cell so edge drops still snap cleanly to adjacent grid cells
            function folderInInnerHitZone(px, py, excludeNames) {
                if (px < 0 || py < 0 || px >= workArea.width || py >= workArea.height)
                    return null
                var c = Math.floor(px / deskScope.cellW)
                var r = Math.floor(py / deskScope.cellH)
                if (c < 0 || c >= workArea.cols || r < 0 || r >= workArea.rows)
                    return null
                var lx = px - c * deskScope.cellW
                var ly = py - r * deskScope.cellH
                var mx = deskScope.cellW * 0.125
                var my = deskScope.cellH * 0.125
                if (lx < mx || lx > deskScope.cellW - mx || ly < my || ly > deskScope.cellH - my)
                    return null
                var folder = workArea.folderAtCell(c, r)
                if (!folder)
                    return null
                if (Array.isArray(excludeNames) && excludeNames.indexOf(folder.name) >= 0)
                    return null
                return folder
            }

            function isAppDesktopUrl(urlStr) {
                var s = String(urlStr || "").toLowerCase()
                return s.indexOf(".desktop") === (s.length - 8) && s.indexOf("/applications/") >= 0
            }

            // External Wayland DropArea (accepts CommandPalette apps & file manager URIs)
            DropArea {
                id: externalDropArea
                anchors.fill: parent
                z: 25

                function _clearExtDrop() {
                    workArea.extDropActive = false
                    workArea.extDropCol = -1
                    workArea.extDropRow = -1
                    workArea.extDropFolderName = ""
                    workArea.extDropFolderDisplay = ""
                    workArea.extDropIsApp = false
                }

                function _updateExtTarget(drag) {
                    var fmts = drag.formats || []
                    var hasAppMime = fmts.indexOf("application/x-qsua-app") >= 0
                    var hasUrls = drag.hasUrls === true
                    if (!hasAppMime && !hasUrls) {
                        drag.accepted = false
                        _clearExtDrop()
                        return false
                    }
                    var isApp = hasAppMime
                    if (!isApp && hasUrls && drag.urls && drag.urls.length === 1) {
                        if (workArea.isAppDesktopUrl(String(drag.urls[0])))
                            isApp = true
                    }
                    var c = Math.max(0, Math.min(workArea.cols - 1, Math.floor(drag.x / deskScope.cellW)))
                    var r = Math.max(0, Math.min(workArea.rows - 1, Math.floor(drag.y / deskScope.cellH)))
                    var hitDir = isApp ? null : workArea.folderAtCell(c, r)

                    workArea.extDropActive = true
                    workArea.extDropIsApp = isApp
                    if (hitDir) {
                        workArea.extDropCol = c
                        workArea.extDropRow = r
                        workArea.extDropFolderName = String(hitDir.name)
                        workArea.extDropFolderDisplay = String(hitDir.displayName || hitDir.name)
                    } else {
                        var free = workArea.findNearestFreeCell(c, r, "")
                        workArea.extDropCol = free.col
                        workArea.extDropRow = free.row
                        workArea.extDropFolderName = ""
                        workArea.extDropFolderDisplay = ""
                    }
                    if (isApp)
                        drag.accept(Qt.CopyAction)
                    else
                        drag.acceptProposedAction()
                    return true
                }

                onEntered: function(drag) { _updateExtTarget(drag) }
                onPositionChanged: function(drag) { _updateExtTarget(drag) }
                onExited: _clearExtDrop()

                onDropped: function(drop) {
                    var fmts = drop.formats || []
                    var hasAppMime = fmts.indexOf("application/x-qsua-app") >= 0
                    var col = workArea.extDropCol >= 0
                        ? workArea.extDropCol
                        : Math.max(0, Math.min(workArea.cols - 1, Math.floor(drop.x / deskScope.cellW)))
                    var row = workArea.extDropRow >= 0
                        ? workArea.extDropRow
                        : Math.max(0, Math.min(workArea.rows - 1, Math.floor(drop.y / deskScope.cellH)))
                    var subDir = workArea.extDropFolderName
                    var pt = workArea.mapToItem(deskWin.contentItem, drop.x, drop.y)
                    _clearExtDrop()

                    // 1. App shortcut from CommandPalette or system /applications/*.desktop
                    var appRef = hasAppMime ? String(drop.getDataAsString("application/x-qsua-app") || "").trim() : ""
                    if (appRef.length === 0 && drop.hasUrls && drop.urls && drop.urls.length === 1
                            && workArea.isAppDesktopUrl(String(drop.urls[0]))) {
                        appRef = String(drop.urls[0])
                    }
                    if (appRef.length > 0) {
                        var cell = workArea.findNearestFreeCell(col, row, "")
                        drop.accept(Qt.CopyAction)
                        DesktopIconsService.addAppShortcut(appRef, cell.col, cell.row, null)
                        return
                    }

                    // 2. External file/folder URIs from Dolphin / Thunar / Nautilus
                    if (!drop.hasUrls || !drop.urls || drop.urls.length === 0)
                        return
                    var uris = []
                    for (var i = 0; i < drop.urls.length; ++i) {
                        var u = String(drop.urls[i] || "").trim()
                        if (u.length > 0)
                            uris.push(u)
                    }
                    if (uris.length === 0)
                        return

                    drop.acceptProposedAction()
                    var sup = drop.supportedActions
                    var prop = drop.proposedAction
                    // Direct action when compositor/sender constrains to a single modifier action
                    if (sup === Qt.CopyAction) {
                        DesktopIconsService.importUris(uris, "copy", subDir, col, row, null)
                    } else if (sup === Qt.MoveAction) {
                        DesktopIconsService.importUris(uris, "move", subDir, col, row, null)
                    } else if (sup === Qt.LinkAction || prop === Qt.LinkAction) {
                        DesktopIconsService.importUris(uris, "link", subDir, col, row, null)
                    } else {
                        // Standard unmodified drop -> KDE-style Copy / Move / Link menu at drop point
                        deskScope.openDropActionMenu(uris, col, row, subDir, pt.x, pt.y)
                    }
                }
            }

            // Keyboard handler (only active when desktop has focus)
            Item {
                id: keyScope
                anchors.fill: parent
                focus: deskScope.needsKeyboardFocus && !deskScope.overlayActive

                Keys.onPressed: function(ev) {
                    if (deskScope.overlayActive)
                        return
                    var ctrl = (ev.modifiers & Qt.ControlModifier) !== 0
                    var shift = (ev.modifiers & Qt.ShiftModifier) !== 0
                    if (ev.key === Qt.Key_Escape) {
                        deskScope.clearSelection()
                        ev.accepted = true
                    } else if (ev.key === Qt.Key_F2 && deskScope.selectedNames.length === 1) {
                        deskScope.openRenameDialog(deskScope.selectedNames[0])
                        ev.accepted = true
                    } else if ((ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) && deskScope.selectedNames.length > 0) {
                        for (var i = 0; i < deskScope.selectedNames.length; ++i)
                            DesktopIconsService.openEntry(deskScope.selectedNames[i])
                        ev.accepted = true
                    } else if (ev.key === Qt.Key_Delete && deskScope.selectedNames.length > 0) {
                        if (shift)
                            deskScope.openConfirmDeleteDialog(deskScope.selectedNames)
                        else
                            DesktopIconsService.trashEntries(deskScope.selectedNames, function() { deskScope.clearSelection() })
                        ev.accepted = true
                    } else if (ctrl && ev.key === Qt.Key_C && deskScope.selectedNames.length > 0) {
                        DesktopIconsService.copyEntries(deskScope.selectedNames, null)
                        ev.accepted = true
                    } else if (ctrl && ev.key === Qt.Key_X && deskScope.selectedNames.length > 0) {
                        DesktopIconsService.cutEntries(deskScope.selectedNames, null)
                        ev.accepted = true
                    } else if (ctrl && ev.key === Qt.Key_V) {
                        DesktopIconsService.pasteEntries(null)
                        ev.accepted = true
                    } else if (ctrl && ev.key === Qt.Key_A) {
                        deskScope.selectAll()
                        ev.accepted = true
                    }
                }
            }

            // Empty desktop click, rubber-band selection & right-click menu
            MouseArea {
                id: bgMouse
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onPressed: function(mouse) {
                    deskScope.closeMenusAndDialogs()
                    if (mouse.button === Qt.RightButton) {
                        deskScope.clearSelection()
                        var pt = workArea.mapToItem(deskWin.contentItem, mouse.x, mouse.y)
                        deskScope.openContextMenu("desktop", pt.x, pt.y)
                        return
                    }
                    if (!(mouse.modifiers & Qt.ControlModifier))
                        deskScope.clearSelection()
                    workArea.marqueeStartX = mouse.x
                    workArea.marqueeStartY = mouse.y
                    workArea.marqueeCurX = mouse.x
                    workArea.marqueeCurY = mouse.y
                    workArea.marqueeActive = true
                }
                onPositionChanged: function(mouse) {
                    if (!workArea.marqueeActive)
                        return
                    workArea.marqueeCurX = mouse.x
                    workArea.marqueeCurY = mouse.y
                    var rx1 = Math.min(workArea.marqueeStartX, workArea.marqueeCurX)
                    var ry1 = Math.min(workArea.marqueeStartY, workArea.marqueeCurY)
                    var rx2 = Math.max(workArea.marqueeStartX, workArea.marqueeCurX)
                    var ry2 = Math.max(workArea.marqueeStartY, workArea.marqueeCurY)
                    if (rx2 - rx1 < 6 && ry2 - ry1 < 6)
                        return
                    var hit = []
                    var list = workArea.layoutList || []
                    for (var i = 0; i < list.length; ++i) {
                        var ix1 = list[i].col * deskScope.cellW + 4
                        var iy1 = list[i].row * deskScope.cellH + 4
                        var ix2 = ix1 + deskScope.cellW - 8
                        var iy2 = iy1 + deskScope.cellH - 8
                        if (ix1 < rx2 && ix2 > rx1 && iy1 < ry2 && iy2 > ry1)
                            hit.push(list[i].item.name)
                    }
                    deskScope.selectedNames = hit
                    deskScope.primarySelected = hit.length > 0 ? hit[0] : ""
                }
                onReleased: {
                    workArea.marqueeActive = false
                    if (deskScope.selectedNames.length > 0)
                        keyScope.forceActiveFocus()
                }
            }

            // Target cell highlight while dragging an internal icon (empty cell only) or external DnD payload
            Rectangle {
                visible: (workArea.draggingIcon && workArea.hoveredDropFolderName.length === 0 && workArea.dropCol >= 0 && workArea.dropRow >= 0)
                    || (workArea.extDropActive && workArea.extDropCol >= 0 && workArea.extDropRow >= 0)
                x: (workArea.extDropActive ? workArea.extDropCol : workArea.dropCol) * deskScope.cellW + 4
                y: (workArea.extDropActive ? workArea.extDropRow : workArea.dropRow) * deskScope.cellH + 4
                width: deskScope.cellW - 8
                height: deskScope.cellH - 8
                radius: Theme.radiusSm
                color: workArea.extDropFolderName.length > 0
                    ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.22)
                    : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                border.width: 1.5
                border.color: workArea.extDropFolderName.length > 0 ? Theme.accentGreen : Theme.accent
                z: 18
            }

            // Floating folder-drop hint pill (internal icon drag OR external files over a desktop folder)
            Rectangle {
                id: folderDropPill
                readonly property bool isInternal: workArea.draggingIcon && workArea.hoveredDropFolderName.length > 0
                readonly property bool isExternal: workArea.extDropActive && workArea.extDropFolderName.length > 0
                visible: isInternal || isExternal
                x: isInternal
                    ? Math.max(8, Math.min(workArea.width - width - 8, workArea.dragPointerX + 14))
                    : Math.max(8, Math.min(workArea.width - width - 8, workArea.extDropCol * deskScope.cellW))
                y: isInternal
                    ? Math.max(4, Math.min(workArea.height - height - 4, workArea.dragPointerY - height - 10))
                    : Math.max(4, workArea.extDropRow * deskScope.cellH - height - 6)
                width: folderDropHintRow.implicitWidth + 18
                height: 26
                radius: 7
                color: Theme.glassPopupSolid
                border.width: Theme.hairline
                border.color: isInternal ? (workArea.dragCopyMode ? Theme.accentGreen : Theme.accent) : Theme.accentGreen
                z: 28

                Row {
                    id: folderDropHintRow
                    anchors.centerIn: parent
                    spacing: 6

                    Text {
                        text: folderDropPill.isInternal
                            ? (workArea.dragCopyMode ? "󰆏" : "󰉋")
                            : "󰉋"
                        color: folderDropPill.border.color
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                        text: {
                            if (folderDropPill.isInternal) {
                                var base = workArea.dragCopyMode
                                    ? I18n.t("desktopIcons.copyInto", { folder: workArea.hoveredDropFolderDisplay })
                                    : I18n.t("desktopIcons.moveInto", { folder: workArea.hoveredDropFolderDisplay })
                                return workArea.draggedNames.length > 1
                                    ? (base + " (" + workArea.draggedNames.length + ")")
                                    : base
                            }
                            return I18n.t("desktopIcons.dropIntoFolder", { folder: workArea.extDropFolderDisplay })
                        }
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }

            // Desktop icon delegates
            Repeater {
                model: workArea.layoutList

                delegate: Item {
                    id: tile
                    required property var modelData
                    readonly property var entry: modelData.item
                    readonly property bool selected: deskScope.isSelected(entry.name)
                    readonly property bool cutDimmed: deskScope.isCut(entry.name)
                    readonly property string resolvedImg: deskScope.resolveIconSource(entry)
                    readonly property bool isThumb: Config.desktopIconsShowThumbnails && entry.thumbPath && entry.thumbPath.length > 0
                    readonly property bool isInternalDropTarget: workArea.draggingIcon && entry.isDir === true && workArea.hoveredDropFolderName === entry.name
                    readonly property bool isPartOfDragGroup: workArea.draggingIcon && workArea.draggedNames.indexOf(entry.name) >= 0

                    property bool isDragging: false
                    property real dragOffX: 0
                    property real dragOffY: 0

                    x: modelData.col * deskScope.cellW + dragOffX
                    y: modelData.row * deskScope.cellH + dragOffY
                    width: deskScope.cellW
                    height: deskScope.cellH
                    z: isDragging ? 20 : (isInternalDropTarget ? 10 : (selected ? 2 : 1))
                    scale: isInternalDropTarget ? 1.05 : 1.0
                    opacity: cutDimmed ? 0.46 : (isDragging ? 0.85 : (isPartOfDragGroup ? 0.55 : 1.0))

                    Behavior on scale {
                        NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
                    }

                    // Selection / hover / folder-drop highlight pill
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 3
                        radius: Theme.radiusSm
                        color: tile.isInternalDropTarget
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.30)
                            : (tile.selected
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                                : (tileMa.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : "transparent"))
                        border.width: tile.isInternalDropTarget ? 1.5 : (tile.selected ? 1 : (tileMa.containsMouse ? Theme.hairline : 0))
                        border.color: tile.isInternalDropTarget
                            ? (workArea.dragCopyMode ? Theme.accentGreen : Theme.accent)
                            : (tile.selected ? Theme.accent : Qt.rgba(1, 1, 1, 0.22))
                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    }

                    // Multi-item count badge while dragging a group of icons
                    Rectangle {
                        visible: tile.isDragging && workArea.draggedNames.length > 1
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 4
                        width: Math.max(20, dragCntTxt.implicitWidth + 10)
                        height: 20
                        radius: 10
                        color: workArea.dragCopyMode ? Theme.accentGreen : Theme.accent
                        z: 25

                        Text {
                            id: dragCntTxt
                            anchors.centerIn: parent
                            text: String(workArea.draggedNames.length)
                            color: Theme.bgBase
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.bold: true
                        }
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 5

                        // Icon or image thumbnail
                        Item {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: deskScope.iconPx
                            Layout.preferredHeight: deskScope.iconPx

                            Rectangle {
                                visible: tile.isThumb && iconImg.status === Image.Ready
                                anchors.fill: parent
                                radius: 6
                                color: Qt.rgba(0, 0, 0, 0.25)
                                border.width: Theme.hairline
                                border.color: Qt.rgba(1, 1, 1, 0.25)
                                clip: true
                            }

                            Image {
                                id: iconImg
                                anchors.fill: parent
                                anchors.margins: tile.isThumb ? 1 : 0
                                source: tile.resolvedImg
                                fillMode: tile.isThumb ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                                asynchronous: true
                                smooth: true
                                mipmap: true
                                sourceSize.width: deskScope.iconPx * 2
                                sourceSize.height: deskScope.iconPx * 2
                                visible: status === Image.Ready
                            }

                            // Clean fallback glyph badge when theme icon is unavailable
                            Rectangle {
                                visible: iconImg.status !== Image.Ready
                                anchors.fill: parent
                                radius: 10
                                color: tile.entry.isDir
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                    : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.82)
                                border.width: Theme.hairline
                                border.color: tile.entry.isDir ? Theme.accent : Theme.softBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: tile.entry.iconGlyph || "󰈔"
                                    color: tile.entry.isDir ? Theme.accent : Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: Math.round(deskScope.iconPx * 0.54)
                                }
                            }

                            // Symlink indicator badge
                            Rectangle {
                                visible: tile.entry.isSymlink === true
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                width: 15
                                height: 15
                                radius: 4
                                color: Theme.bgBase
                                border.width: Theme.hairline
                                border.color: Theme.softBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: "↗"
                                    color: Theme.accent
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }
                        }

                        // Contrast-safe 2-line label (readable on both light and dark wallpapers)
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                width: Math.min(parent.width, lblText.implicitWidth + 10)
                                height: Math.min(parent.height, lblText.implicitHeight + 4)
                                radius: 5
                                color: tile.selected
                                    ? Qt.rgba(Theme.bgBase.r, Theme.bgBase.g, Theme.bgBase.b, 0.72)
                                    : Qt.rgba(0.05, 0.06, 0.09, 0.52)
                            }

                            Text {
                                id: lblText
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.topMargin: 2
                                anchors.leftMargin: 3
                                anchors.rightMargin: 3
                                text: tile.entry.displayName || tile.entry.name
                                color: "#f5f7fc"
                                font.family: Theme.fontUi
                                font.pixelSize: Config.desktopIconsSize === "compact" ? 10 : 11
                                font.weight: tile.selected ? Font.DemiBold : Font.Medium
                                horizontalAlignment: Text.AlignHCenter
                                maximumLineCount: 2
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                elide: Text.ElideRight
                                style: Text.Raised
                                styleColor: Qt.rgba(0, 0, 0, 0.75)
                            }
                        }
                    }

                    MouseArea {
                        id: tileMa
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton

                        property real pressSceneX: 0
                        property real pressSceneY: 0
                        property bool movedBeyondThreshold: false
                        property bool deferredSingleSelect: false

                        onPressed: function(mouse) {
                            deskScope.closeMenusAndDialogs()
                            if (mouse.button === Qt.RightButton) {
                                if (!tile.selected)
                                    deskScope.selectSingle(tile.entry.name)
                                var pt = tile.mapToItem(deskWin.contentItem, mouse.x, mouse.y)
                                deskScope.openContextMenu("item", pt.x, pt.y)
                                return
                            }
                            deferredSingleSelect = false
                            if (mouse.modifiers & Qt.ControlModifier) {
                                deskScope.toggleSelect(tile.entry.name)
                            } else if (tile.selected && deskScope.selectedNames.length > 1) {
                                // Keep multi-selection intact in case the user is starting a group drag
                                deferredSingleSelect = true
                            } else {
                                deskScope.selectSingle(tile.entry.name)
                            }

                            var sp = tile.mapToItem(workArea, mouse.x, mouse.y)
                            pressSceneX = sp.x
                            pressSceneY = sp.y
                            movedBeyondThreshold = false
                            keyScope.forceActiveFocus()
                        }

                        onPositionChanged: function(mouse) {
                            if (!(mouse.buttons & Qt.LeftButton))
                                return
                            var sp = tile.mapToItem(workArea, mouse.x, mouse.y)
                            var dx = sp.x - pressSceneX
                            var dy = sp.y - pressSceneY
                            if (!movedBeyondThreshold && (dx * dx + dy * dy) >= 36) {
                                movedBeyondThreshold = true
                                deferredSingleSelect = false
                                tile.isDragging = true
                                workArea.draggingIcon = true
                                workArea.draggedName = tile.entry.name
                                workArea.draggedNames = (tile.selected && deskScope.selectedNames.length > 1)
                                    ? deskScope.selectedNames.slice()
                                    : [tile.entry.name]
                            }
                            if (tile.isDragging) {
                                tile.dragOffX = dx
                                tile.dragOffY = dy
                                workArea.dragPointerX = sp.x
                                workArea.dragPointerY = sp.y
                                workArea.dragCopyMode = (mouse.modifiers & Qt.ControlModifier) !== 0

                                var hitFolder = workArea.folderInInnerHitZone(sp.x, sp.y, workArea.draggedNames)
                                if (hitFolder) {
                                    workArea.hoveredDropFolderName = String(hitFolder.name)
                                    workArea.hoveredDropFolderDisplay = String(hitFolder.displayName || hitFolder.name)
                                    workArea.dropCol = -1
                                    workArea.dropRow = -1
                                } else {
                                    workArea.hoveredDropFolderName = ""
                                    workArea.hoveredDropFolderDisplay = ""
                                    var cx = (tile.modelData.col * deskScope.cellW + dx) + deskScope.cellW / 2
                                    var cy = (tile.modelData.row * deskScope.cellH + dy) + deskScope.cellH / 2
                                    var target = workArea.findNearestFreeCell(
                                        Math.floor(cx / deskScope.cellW),
                                        Math.floor(cy / deskScope.cellH),
                                        tile.entry.name
                                    )
                                    workArea.dropCol = target.col
                                    workArea.dropRow = target.row
                                }
                            }
                        }

                        onReleased: function(mouse) {
                            if (tile.isDragging) {
                                var tc = workArea.dropCol
                                var tr = workArea.dropRow
                                var dropFolder = workArea.hoveredDropFolderName
                                var group = workArea.draggedNames.slice()
                                var copyMode = ((mouse.modifiers & Qt.ControlModifier) !== 0) || workArea.dragCopyMode

                                tile.isDragging = false
                                tile.dragOffX = 0
                                tile.dragOffY = 0
                                workArea.draggingIcon = false
                                workArea.draggedName = ""
                                workArea.draggedNames = []
                                workArea.dropCol = -1
                                workArea.dropRow = -1
                                workArea.hoveredDropFolderName = ""
                                workArea.hoveredDropFolderDisplay = ""
                                workArea.dragCopyMode = false

                                if (dropFolder.length > 0 && group.length > 0) {
                                    DesktopIconsService.moveIntoFolder(group, dropFolder, copyMode ? "copy" : "move", function(res) {
                                        if (res && res.ok && !copyMode)
                                            deskScope.clearSelection()
                                    })
                                } else if (tc >= 0 && tr >= 0 && (tc !== tile.modelData.col || tr !== tile.modelData.row)) {
                                    DesktopIconsService.setIconPosition(tile.entry.name, tc, tr)
                                }
                            } else if (deferredSingleSelect && mouse.button === Qt.LeftButton) {
                                deferredSingleSelect = false
                                deskScope.selectSingle(tile.entry.name)
                            }
                        }

                        onDoubleClicked: function(mouse) {
                            if (mouse.button === Qt.LeftButton)
                                DesktopIconsService.openEntry(tile.entry.name)
                        }
                    }
                }
            }

            // Semi-transparent marquee selection rectangle
            Rectangle {
                visible: workArea.marqueeActive
                    && (Math.abs(workArea.marqueeCurX - workArea.marqueeStartX) > 4
                        || Math.abs(workArea.marqueeCurY - workArea.marqueeStartY) > 4)
                x: Math.min(workArea.marqueeStartX, workArea.marqueeCurX)
                y: Math.min(workArea.marqueeStartY, workArea.marqueeCurY)
                width: Math.abs(workArea.marqueeCurX - workArea.marqueeStartX)
                height: Math.abs(workArea.marqueeCurY - workArea.marqueeStartY)
                radius: 4
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                border.width: Theme.hairline
                border.color: Theme.accent
                z: 30
            }
        }
    }

    // =========================================================================
    // 2. Context Menu & Modal Dialog Surface (WlrLayer.Overlay, only when open)
    // =========================================================================
    PanelWindow {
        id: overlayWin

        screen: deskScope.targetScreen
        visible: deskScope.targetScreen !== null && deskScope.overlayActive
        color: deskScope.dialogMode !== "" ? Qt.rgba(0, 0, 0, 0.35) : "transparent"
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "qsua-desktop-menu"
        WlrLayershell.keyboardFocus: deskScope.overlayActive ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        // Click outside dismisses menu or dialog
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPressed: deskScope.closeMenusAndDialogs()
        }

        // Reusable menu row component
        component MenuRow: Rectangle {
            id: mr
            property string icon: ""
            property string label: ""
            property string trail: ""
            property bool danger: false
            property bool itemEnabled: true
            property bool checked: false
            signal triggered()

            Layout.fillWidth: true
            implicitHeight: 30
            radius: 6
            opacity: mr.itemEnabled ? 1.0 : 0.42
            color: (mrMa.containsMouse && mr.itemEnabled)
                ? (mr.danger
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                    : Theme.glassCardHover)
                : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 9
                spacing: 8

                Text {
                    Layout.preferredWidth: 16
                    text: mr.checked ? "󰄬" : mr.icon
                    color: mr.danger ? Theme.accentRed : (mr.checked ? Theme.accent : Theme.textSub)
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                    horizontalAlignment: Text.AlignHCenter
                }

                Text {
                    Layout.fillWidth: true
                    text: mr.label
                    color: mr.danger ? Theme.accentRed : Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.weight: Theme.fontWeightMedium
                    elide: Text.ElideRight
                }

                Text {
                    visible: mr.trail.length > 0
                    text: mr.trail
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }

            MouseArea {
                id: mrMa
                anchors.fill: parent
                enabled: mr.itemEnabled
                hoverEnabled: true
                cursorShape: mr.itemEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: mr.triggered()
            }
        }

        component MenuSep: Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 6
            Layout.rightMargin: 6
            Layout.topMargin: 3
            Layout.bottomMargin: 3
            implicitHeight: Theme.hairline
            color: Theme.softBorder
            opacity: 0.75
        }

        // ---- Context menu card (clamped cleanly within screen bounds) ----
        Rectangle {
            id: menuCard
            visible: deskScope.menuOpen
            width: 236
            height: menuCol.implicitHeight + 12
            x: Math.max(10, Math.min(overlayWin.width - width - 10, deskScope.menuX))
            y: Math.max(10, Math.min(overlayWin.height - height - 10, deskScope.menuY))
            radius: Theme.radiusMd
            color: Theme.glassPopupSolid
            border.width: Theme.hairline
            border.color: Theme.glassBorder

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: menuCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 2

                // ===== EMPTY DESKTOP CONTEXT MENU =====
                ColumnLayout {
                    visible: deskScope.menuKind === "desktop"
                    Layout.fillWidth: true
                    spacing: 2

                    MenuRow {
                        icon: "󰐕"
                        label: I18n.t("desktopIcons.menu_create")
                        trail: deskScope.createSubOpen ? "▾" : "▸"
                        onTriggered: {
                            deskScope.createSubOpen = !deskScope.createSubOpen
                            if (deskScope.createSubOpen) deskScope.sortSubOpen = false
                        }
                    }

                    // Inline Create submenu (zero overlapping sub-windows)
                    ColumnLayout {
                        visible: deskScope.createSubOpen
                        Layout.fillWidth: true
                        Layout.leftMargin: 12
                        spacing: 1

                        MenuRow {
                            icon: "󰉋"
                            label: I18n.t("desktopIcons.create_folder")
                            onTriggered: deskScope.openCreateDialog(true, "")
                        }
                        MenuRow {
                            icon: "󰈙"
                            label: I18n.t("desktopIcons.create_txt")
                            onTriggered: deskScope.openCreateDialog(false, "txt")
                        }
                        MenuRow {
                            icon: "󰆍"
                            label: I18n.t("desktopIcons.create_sh")
                            onTriggered: deskScope.openCreateDialog(false, "sh")
                        }
                        MenuRow {
                            icon: "󰀻"
                            label: I18n.t("desktopIcons.create_desktop")
                            onTriggered: deskScope.openCreateDialog(false, "desktop")
                        }
                    }

                    MenuRow {
                        icon: "󰆒"
                        label: I18n.t("desktopIcons.menu_paste")
                        trail: "Ctrl+V"
                        itemEnabled: DesktopIconsService.hasClipboardFiles
                        onTriggered: {
                            deskScope.closeMenusAndDialogs()
                            DesktopIconsService.pasteEntries(null)
                        }
                    }

                    MenuRow {
                        icon: "󰒺"
                        label: I18n.t("desktopIcons.menu_sort")
                        trail: deskScope.sortSubOpen ? "▾" : "▸"
                        onTriggered: {
                            deskScope.sortSubOpen = !deskScope.sortSubOpen
                            if (deskScope.sortSubOpen) deskScope.createSubOpen = false
                        }
                    }

                    ColumnLayout {
                        visible: deskScope.sortSubOpen
                        Layout.fillWidth: true
                        Layout.leftMargin: 12
                        spacing: 1

                        Repeater {
                            model: [
                                { id: "manual", key: "desktopIcons.sort_manual" },
                                { id: "name",   key: "desktopIcons.sort_name" },
                                { id: "date",   key: "desktopIcons.sort_date" },
                                { id: "type",   key: "desktopIcons.sort_type" },
                                { id: "size",   key: "desktopIcons.sort_size" }
                            ]
                            delegate: MenuRow {
                                required property var modelData
                                label: I18n.t(modelData.key)
                                checked: Config.desktopIconsSortBy === modelData.id
                                onTriggered: {
                                    Config.setProp("DesktopIcons.sortBy", modelData.id)
                                    deskScope.closeMenusAndDialogs()
                                }
                            }
                        }
                    }

                    MenuSep {}

                    MenuRow {
                        icon: "󰆍"
                        label: I18n.t("desktopIcons.menu_open_terminal")
                        onTriggered: {
                            deskScope.closeMenusAndDialogs()
                            DesktopIconsService.openTerminal("")
                        }
                    }

                    MenuRow {
                        icon: "󰉋"
                        label: I18n.t("desktopIcons.menu_open_fm")
                        onTriggered: {
                            deskScope.closeMenusAndDialogs()
                            DesktopIconsService.openFileManager()
                        }
                    }

                    MenuSep {}

                    MenuRow {
                        icon: "󰸉"
                        label: I18n.t("desktopIcons.menu_change_wallpaper")
                        onTriggered: {
                            deskScope.closeMenusAndDialogs()
                            deskScope.openWallpaperPickerRequested()
                        }
                    }

                    MenuRow {
                        icon: "󰒓"
                        label: I18n.t("desktopIcons.menu_settings")
                        onTriggered: {
                            deskScope.closeMenusAndDialogs()
                            deskScope.openSettingsRequested()
                        }
                    }
                }

                // ===== ITEM(S) CONTEXT MENU =====
                ColumnLayout {
                    id: itemMenuCol
                    visible: deskScope.menuKind === "item"
                    Layout.fillWidth: true
                    spacing: 2

                    readonly property int selCount: deskScope.selectedNames.length
                    readonly property var singleItem: selCount === 1 ? deskScope.findItemByName(deskScope.selectedNames[0]) : null

                    MenuRow {
                        icon: "󰏌"
                        label: I18n.t("desktopIcons.menu_open")
                        trail: "Enter"
                        onTriggered: {
                            var names = deskScope.selectedNames.slice()
                            deskScope.closeMenusAndDialogs()
                            for (var i = 0; i < names.length; ++i)
                                DesktopIconsService.openEntry(names[i])
                        }
                    }

                    MenuRow {
                        visible: itemMenuCol.singleItem !== null && itemMenuCol.singleItem.isDir === true
                        icon: "󰆍"
                        label: I18n.t("desktopIcons.menu_open_terminal")
                        onTriggered: {
                            var n = itemMenuCol.singleItem ? itemMenuCol.singleItem.name : ""
                            deskScope.closeMenusAndDialogs()
                            DesktopIconsService.openTerminal(n)
                        }
                    }

                    MenuRow {
                        visible: itemMenuCol.selCount === 1
                        icon: "󰑕"
                        label: I18n.t("desktopIcons.menu_rename")
                        trail: "F2"
                        onTriggered: deskScope.openRenameDialog(deskScope.selectedNames[0])
                    }

                    MenuRow {
                        icon: "󰆏"
                        label: I18n.t("desktopIcons.menu_copy")
                        trail: "Ctrl+C"
                        onTriggered: {
                            var names = deskScope.selectedNames.slice()
                            deskScope.closeMenusAndDialogs()
                            DesktopIconsService.copyEntries(names, null)
                        }
                    }

                    MenuRow {
                        icon: "󰆐"
                        label: I18n.t("desktopIcons.menu_cut")
                        trail: "Ctrl+X"
                        onTriggered: {
                            var names = deskScope.selectedNames.slice()
                            deskScope.closeMenusAndDialogs()
                            DesktopIconsService.cutEntries(names, null)
                        }
                    }

                    MenuRow {
                        visible: itemMenuCol.selCount === 1 && itemMenuCol.singleItem !== null
                        icon: "󰌷"
                        label: I18n.t("desktopIcons.menu_copy_path")
                        onTriggered: {
                            if (itemMenuCol.singleItem && itemMenuCol.singleItem.path)
                                Quickshell.clipboardText = String(itemMenuCol.singleItem.path)
                            deskScope.closeMenusAndDialogs()
                        }
                    }

                    MenuSep {}

                    MenuRow {
                        icon: "󰩹"
                        label: I18n.t("desktopIcons.menu_trash")
                        trail: "Del"
                        onTriggered: {
                            var names = deskScope.selectedNames.slice()
                            deskScope.closeMenusAndDialogs()
                            DesktopIconsService.trashEntries(names, function() { deskScope.clearSelection() })
                        }
                    }

                    MenuRow {
                        icon: "󰆴"
                        label: I18n.t("desktopIcons.menu_delete_permanent")
                        trail: "Shift+Del"
                        danger: true
                        onTriggered: deskScope.openConfirmDeleteDialog(deskScope.selectedNames)
                    }

                    MenuSep { visible: itemMenuCol.selCount === 1 }

                    MenuRow {
                        visible: itemMenuCol.selCount === 1
                        icon: "󰋽"
                        label: I18n.t("desktopIcons.menu_properties")
                        onTriggered: deskScope.openPropertiesDialog(deskScope.selectedNames[0])
                    }
                }

                // ===== EXTERNAL FILE DROP MENU (KDE-style Copy / Move / Link) =====
                ColumnLayout {
                    visible: deskScope.menuKind === "drop"
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        visible: deskScope.pendingDropSubdir.length > 0
                        Layout.fillWidth: true
                        Layout.leftMargin: 9
                        Layout.rightMargin: 9
                        Layout.topMargin: 2
                        Layout.bottomMargin: 2
                        text: "󰉋  " + deskScope.pendingDropSubdir
                        color: Theme.accent
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        elide: Text.ElideMiddle
                    }

                    MenuSep { visible: deskScope.pendingDropSubdir.length > 0 }

                    MenuRow {
                        icon: "󰆏"
                        label: I18n.t("desktopIcons.dropCopy")
                        onTriggered: deskScope.executePendingDrop("copy")
                    }

                    MenuRow {
                        icon: "󰆐"
                        label: I18n.t("desktopIcons.dropMove")
                        onTriggered: deskScope.executePendingDrop("move")
                    }

                    MenuRow {
                        icon: "󰌷"
                        label: I18n.t("desktopIcons.dropLink")
                        onTriggered: deskScope.executePendingDrop("link")
                    }

                    MenuSep {}

                    MenuRow {
                        icon: "󰅖"
                        label: I18n.t("desktopIcons.dropCancel")
                        onTriggered: {
                            deskScope.pendingDropUris = []
                            deskScope.closeMenusAndDialogs()
                        }
                    }
                }
            }
        }

        // ---- Modal Dialog 1: Create / Rename ----
        Rectangle {
            visible: deskScope.dialogMode === "create-folder"
                || deskScope.dialogMode === "create-file"
                || deskScope.dialogMode === "rename"
            anchors.centerIn: parent
            width: 380
            height: inputCol.implicitHeight + 32
            radius: Theme.radiusLg
            color: Theme.glassPopupSolid
            border.width: Theme.hairline
            border.color: Theme.glassBorder

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: inputCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 12

                Text {
                    Layout.fillWidth: true
                    text: deskScope.dialogMode === "create-folder"
                        ? I18n.t("desktopIcons.dialog_create_folder")
                        : (deskScope.dialogMode === "create-file"
                            ? I18n.t("desktopIcons.dialog_create_file")
                            : I18n.t("desktopIcons.dialog_rename"))
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    radius: Theme.radiusSm
                    color: Theme.bgSurface
                    border.width: Theme.hairline
                    border.color: inputField.activeFocus ? Theme.accent : Theme.softBorder

                    TextField {
                        id: inputField
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        selectByMouse: true
                        verticalAlignment: TextInput.AlignVCenter
                        background: null
                        onAccepted: deskScope.submitInputDialog()
                        Keys.onEscapePressed: deskScope.closeMenusAndDialogs()
                    }
                }

                Text {
                    visible: deskScope.dialogError.length > 0
                    Layout.fillWidth: true
                    text: deskScope.dialogError
                    color: Theme.accentRed
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }

                    StudioButton {
                        label: I18n.t("desktopIcons.btn_cancel")
                        primary: false
                        onClicked: deskScope.closeMenusAndDialogs()
                    }

                    StudioButton {
                        label: deskScope.dialogMode === "rename"
                            ? I18n.t("desktopIcons.btn_rename")
                            : I18n.t("desktopIcons.btn_create")
                        primary: true
                        onClicked: deskScope.submitInputDialog()
                    }
                }
            }
        }

        // ---- Modal Dialog 2: Confirm Permanent Delete ----
        Rectangle {
            visible: deskScope.dialogMode === "confirm-delete"
            anchors.centerIn: parent
            width: 400
            height: delCol.implicitHeight + 32
            radius: Theme.radiusLg
            color: Theme.glassPopupSolid
            border.width: Theme.hairline
            border.color: Theme.accentRed

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: delCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "󰀪"
                        color: Theme.accentRed
                        font.family: Theme.fontMono
                        font.pixelSize: 18
                    }

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("desktopIcons.confirm_del_title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: deskScope.dialogDeleteNames.length === 1
                        ? I18n.t("desktopIcons.confirm_del_single", { name: deskScope.dialogDeleteNames[0] })
                        : I18n.t("desktopIcons.confirm_del_multi", { count: deskScope.dialogDeleteNames.length })
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }

                    StudioButton {
                        label: I18n.t("desktopIcons.btn_cancel")
                        primary: false
                        onClicked: deskScope.closeMenusAndDialogs()
                    }

                    Rectangle {
                        Layout.preferredHeight: 32
                        Layout.preferredWidth: Math.max(110, delBtnLbl.implicitWidth + 24)
                        radius: Theme.radiusSm
                        color: delBtnMa.containsMouse ? Qt.darker(Theme.accentRed, 1.1) : Theme.accentRed

                        Text {
                            id: delBtnLbl
                            anchors.centerIn: parent
                            text: I18n.t("desktopIcons.btn_delete_forever")
                            color: Theme.bgBase
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: delBtnMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                var list = deskScope.dialogDeleteNames.slice()
                                deskScope.closeMenusAndDialogs()
                                DesktopIconsService.deletePermanentEntries(list, function() { deskScope.clearSelection() })
                            }
                        }
                    }
                }
            }
        }

        // ---- Modal Dialog 3: Properties ----
        Rectangle {
            visible: deskScope.dialogMode === "properties"
            anchors.centerIn: parent
            width: 400
            height: propCol.implicitHeight + 32
            radius: Theme.radiusLg
            color: Theme.glassPopupSolid
            border.width: Theme.hairline
            border.color: Theme.glassBorder

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: propCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: deskScope.propData ? String(deskScope.propData.iconGlyph || "󰈔") : "󰋽"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 22
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            text: deskScope.propData
                                ? String(deskScope.propData.displayName || deskScope.propData.name)
                                : deskScope.dialogTargetName
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            elide: Text.ElideMiddle
                        }

                        Text {
                            Layout.fillWidth: true
                            text: deskScope.propData ? String(deskScope.propData.mimeType || "") : "…"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: Theme.hairline
                    color: Theme.softBorder
                    opacity: 0.75
                }

                GridLayout {
                    visible: deskScope.propData !== null
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 12
                    rowSpacing: 6

                    Text { text: I18n.t("desktopIcons.prop_size"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 11 }
                    Text {
                        Layout.fillWidth: true
                        text: deskScope.propData
                            ? (deskScope.propData.isDir
                                ? I18n.t("desktopIcons.prop_items_count", { count: Number(deskScope.propData.itemCount || 0) })
                                : deskScope.formatBytes(deskScope.propData.size))
                            : "—"
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }

                    Text { text: I18n.t("desktopIcons.prop_permissions"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 11 }
                    Text {
                        Layout.fillWidth: true
                        text: deskScope.propData
                            ? (String(deskScope.propData.modeSymbolic || "") + " (" + String(deskScope.propData.modeOctal || "") + ")")
                            : "—"
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }

                    Text { text: I18n.t("desktopIcons.prop_modified"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 11 }
                    Text {
                        Layout.fillWidth: true
                        text: deskScope.propData ? deskScope.formatTimestamp(deskScope.propData.mtime) : "—"
                        color: Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }

                    Text { text: I18n.t("desktopIcons.prop_path"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 11 }
                    Text {
                        Layout.fillWidth: true
                        text: deskScope.propData ? String(deskScope.propData.path || "") : "—"
                        color: Theme.textSub
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        elide: Text.ElideMiddle
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    StudioButton {
                        label: I18n.t("desktopIcons.btn_close")
                        primary: true
                        onClicked: deskScope.closeMenusAndDialogs()
                    }
                }
            }
        }

        // Global Esc handler for dialogs/menus
        Shortcut {
            sequence: "Escape"
            enabled: deskScope.overlayActive
            onActivated: deskScope.closeMenusAndDialogs()
        }
    }
}
