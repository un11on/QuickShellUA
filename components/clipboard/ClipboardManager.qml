import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import ".."
import "ClipboardFormat.js" as ClipboardFormat

// ============================================================================
// QuickShellUA Clipboard Manager (native Wayland qsua clip-d backend).
//
// Zero external processes, zero polling timers, zero temp files:
// ClipboardService runs `bin/qsua clip daemon` over Wayland data_control and
// pushes updates immediately via NDJSON. Images render directly from cached
// 320px thumbnails (thumbs/<sha256>.png) and blobs (blobs/<sha256>.bin).
// ============================================================================
ShellOverlayWindow {
    id: root

    overlayOpen: root.shown && !root.closing
    exclusiveFocus: !root.isDraggingImage
    focusTarget: searchField
    onRequestClose: {
        if (root.isDraggingImage)
            return
        if (root.previewOpen)
            root.closePreview()
        else if (root.confirmAction !== "")
            root.confirmCancel()
        else
            root.dismissOverlay()
    }

    // Active Wayland Drag-and-Drop guard (keeps LayerShell overlay alive until drop completes)
    property bool isDraggingImage: false
    property var _dragPaths: ({})

    function ensureDragPath(item) {
        if (!item || !item.isImage || !item.id)
            return
        var id = String(item.id)
        if (root._dragPaths[id])
            return
        ClipboardService.prepareDrag(id, function(ok, path) {
            if (ok && path) {
                var next = Object.assign({}, root._dragPaths)
                next[id] = path
                root._dragPaths = next
            }
        })
    }

    Item {
        id: dragProxy
        visible: false
        width: 48
        height: 48
        Drag.dragType: Drag.Automatic
        Drag.supportedActions: Qt.CopyAction
        Drag.hotSpot.x: 24
        Drag.hotSpot.y: 24
    }

    function startImageDrag(item) {
        if (!item || !item.isImage)
            return
        var id = String(item.id || "")
        var dragPath = (id && root._dragPaths[id])
            ? String(root._dragPaths[id])
            : String(item.thumbPath || item.blobPath || "")
        if (!dragPath)
            return
        var thumbSrc = item.thumbPath ? ("file://" + item.thumbPath) : ("file://" + dragPath)
        var fileUri = "file://" + dragPath
        root.isDraggingImage = true
        dragProxy.Drag.mimeData = {
            "text/uri-list": fileUri + "\r\n",
            "text/plain": fileUri
        }
        dragProxy.Drag.imageSource = thumbSrc
        try {
            dragProxy.Drag.start()
        } catch (e) {
            console.warn("ClipboardManager: Drag.start failed:", e)
        }
        root.isDraggingImage = false
    }

    // Optional host references, wired by shell.qml. Both are null-safe.
    property var topBar: null
    property var palette: null

    // ---------------- Public state ----------------
    property bool shown: false
    property bool closing: false
    property var targetScreen: null

    // ---------------- Data / UI state ----------------
    property var _items: []
    property var filtered: []
    property string query: ""
    property string typeFilter: ClipboardFormat.TYPE_ALL
    property int selectedIndex: -1
    property int totalCount: 0
    property bool _loading: false
    property bool _busy: false
    property string statusMessageKey: ""
    property var statusMessageParams: ({})
    readonly property string statusMessage: root.statusMessageKey !== ""
        ? I18n.t(root.statusMessageKey, root.statusMessageParams)
        : ""
    property bool statusIsError: false

    // ---------------- Bookkeeping ----------------
    property double _clockNow: Date.now()

    // ---------------- Confirmation dialog ----------------
    property string confirmAction: ""
    property string confirmId: ""

    // ---------------- Image preview state ----------------
    property bool previewOpen: false
    property var previewItem: null
    property string previewPath: ""
    property string previewErrorKey: ""
    property string previewErrorRaw: ""
    readonly property string previewError: root.previewErrorRaw !== ""
        ? root.previewErrorRaw
        : (root.previewErrorKey !== "" ? I18n.t(root.previewErrorKey) : "")
    property bool previewLoading: false
    property int previewFileSize: 0
    property int previewDecodedWidth: 0
    property int previewDecodedHeight: 0

    readonly property int maxItems: ClipboardFormat.MAX_ITEMS
    readonly property int closeDuration: Math.max(90, Theme.animDurFor("popup", 160))
    readonly property string previewFormatText: root.previewItem && root.previewItem.formatLabel
        ? String(root.previewItem.formatLabel) : "—"
    readonly property string previewDimsText: {
        var it = root.previewItem
        if (it && Number(it.width) > 0 && Number(it.height) > 0)
            return Number(it.width) + "×" + Number(it.height)
        if (root.previewDecodedWidth > 0 && root.previewDecodedHeight > 0)
            return root.previewDecodedWidth + "×" + root.previewDecodedHeight
        return "—"
    }
    readonly property string previewSizeText: {
        var it = root.previewItem
        if (it && it.sizeText)
            return String(it.sizeText)
        return root.formatSize(root.previewFileSize) || "—"
    }

    function formatSize(bytes) {
        var _lang = I18n.language
        return ClipboardFormat.formatBytes(bytes)
    }

    function whenText(ts) {
        var _lang = I18n.language
        return ClipboardFormat.formatWhen(ts, root._clockNow)
    }
    readonly property var typeCounts: ClipboardFormat.counts(root._items)
    readonly property var filterTabs: [
        { key: ClipboardFormat.TYPE_ALL, label: I18n.t("clipboard.clipboardmanager.all"), count: root.typeCounts.all },
        { key: ClipboardFormat.TYPE_TEXT, label: I18n.t("clipboard.clipboardmanager.text"), count: root.typeCounts.text },
        { key: ClipboardFormat.TYPE_IMAGE, label: I18n.t("clipboard.clipboardformat.image"), count: root.typeCounts.images }
    ]

    // ========================================================================
    // Window
    // ========================================================================
    visible: root.shown || root.closing
    color: "transparent"
    screen: root.targetScreen

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    // Навмисно поза префіксом "quickshell": загальне правило ^quickshell.*
    // у hyprland.lua вмикає фоновий blur. Цей namespace не збігається з ним,
    // тому робочий стіл за Clipboard Manager лишається чітким без зміни
    // глобальних налаштувань Hyprland і без впливу на інші компоненти.
    WlrLayershell.namespace: "qsua-clipboard"
    WlrLayershell.exclusiveZone: 0

    // ========================================================================
    // Open / close / lifecycle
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
        if (root.shown)
            return
        closeTimer.stop()
        statusTimer.stop()
        root.resetPreview()
        root.closing = false
        root._busy = false
        root._loading = false
        root.confirmAction = ""
        root.confirmId = ""
        root.clearStatus()
        root.query = ""
        root.typeFilter = ClipboardFormat.TYPE_ALL
        root.selectedIndex = -1
        root._items = []
        root.filtered = []
        root.totalCount = 0
        root._clockNow = Date.now()
        if (searchField) {
            searchField.text = ""
            searchField.cursorPosition = 0
        }
        if (root.topBar && typeof root.topBar.closeAllPopups === "function")
            root.topBar.closeAllPopups()
        if (root.palette && root.palette.shown && typeof root.palette.close === "function")
            root.palette.close()
        root.targetScreen = root.focusedScreen()
        root.shown = true
        root.refreshNow()
        Qt.callLater(function() {
            if (root.shown && searchField) {
                searchField.forceActiveFocus()
                searchField.cursorPosition = 0
            }
        })
    }

    function dismissOverlay() {
        if (!root.shown || root.closing)
            return
        root.resetPreview()
        root.confirmAction = ""
        root.confirmId = ""
        root.shown = false
        root.closing = true
        root.clearStatus()
        statusTimer.stop()
        closeTimer.restart()
    }

    function close() {
        root.dismissOverlay()
    }

    function toggle() {
        if (root.shown)
            root.dismissOverlay()
        else
            root.open()
    }

    // Clear preview content from QML memory when the popup is hidden.
    function clearContent() {
        root.resetPreview()
        root._items = []
        root.filtered = []
        root.totalCount = 0
        root.query = ""
        root.typeFilter = ClipboardFormat.TYPE_ALL
        root.selectedIndex = -1
        root.confirmAction = ""
        root.confirmId = ""
        root.clearStatus()
        root._loading = false
        if (searchField)
            searchField.text = ""
    }

    Connections {
        target: I18n
        function onLanguageChanged() {
            if (root.shown && !root.closing)
                root.refreshNow()
        }
    }

    Connections {
        target: ClipboardService
        function onHistoryChanged() {
            if (root.shown && !root.closing)
                root.refreshNow()
        }
    }

    Timer {
        id: closeTimer
        interval: root.closeDuration + 40
        repeat: false
        onTriggered: {
            root.closing = false
            root.clearContent()
        }
    }

    Timer {
        id: statusTimer
        interval: 2600
        repeat: false
        onTriggered: {
            root.clearStatus()
        }
    }

    // ========================================================================
    // Image preview lifecycle (direct cached blobPath — zero temp files)
    // ========================================================================
    function resetPreview() {
        root.previewPath = ""
        root.previewOpen = false
        root.previewItem = null
        root.clearPreviewError()
        root.previewLoading = false
        root.previewFileSize = 0
        root.previewDecodedWidth = 0
        root.previewDecodedHeight = 0
    }

    function openPreview(item) {
        if (!item || !item.isImage || root._busy || root.confirmAction !== "")
            return
        var path = String(item.blobPath || item.thumbPath || "")
        root.previewOpen = true
        root.previewItem = item
        root.clearPreviewError()
        root.previewFileSize = Number(item.sizeBytes || 0)
        root.previewDecodedWidth = Number(item.width || 0)
        root.previewDecodedHeight = Number(item.height || 0)
        if (path === "") {
            root.previewPath = ""
            root.previewLoading = false
            root.previewErrorKey = "clipboard.clipboardmanager.failed_to_prepare_image_for_viewing"
        } else {
            root.previewPath = path
            root.previewLoading = false
        }
        Qt.callLater(function() {
            if (root.previewOpen && previewView)
                previewView.forceActiveFocus()
        })
    }

    function closePreview() {
        if (!root.previewOpen)
            return
        root.resetPreview()
        Qt.callLater(function() {
            if (root.shown && searchField)
                searchField.forceActiveFocus()
        })
    }

    function clearPreviewError() {
        root.previewErrorKey = ""
        root.previewErrorRaw = ""
    }

    function previewFailed(key) {
        root.previewLoading = false
        root.previewErrorRaw = ""
        root.previewErrorKey = String(key || "clipboard.clipboardmanager.failed_to_open_image")
        root.previewDecodedWidth = 0
        root.previewDecodedHeight = 0
        root.previewPath = ""
    }

    function onPreviewKey(event) {
        if (event.key === Qt.Key_Escape) {
            root.closePreview()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (root.previewItem && !root._busy)
                root.copyItem(root.previewItem)
            event.accepted = true
            return
        }
    }

    Timer {
        id: clipLoadGuardTimer
        interval: 2000
        repeat: false
        property bool retried: false
        onTriggered: {
            if (!root.shown || root.closing || !root._loading)
                return
            if (!retried) {
                retried = true
                ClipboardService.refresh()
                restart()
            } else {
                retried = false
                root._loading = false
            }
        }
    }

    function refreshNow() {
        if (!root.shown || root.closing)
            return
        var src = ClipboardService.items || []
        var items = []
        var limit = Math.min(src.length, root.maxItems)
        for (var i = 0; i < limit; ++i) {
            var it = ClipboardFormat.fromNativeEntry(src[i])
            if (it)
                items.push(it)
        }
        root._clockNow = Date.now()
        root.totalCount = Math.max(ClipboardService.totalCount || 0, items.length)
        root._loading = !ClipboardService.ready && items.length === 0
        if (root._loading) {
            ClipboardService.refresh()
            if (!clipLoadGuardTimer.running) {
                clipLoadGuardTimer.retried = false
                clipLoadGuardTimer.restart()
            }
        } else {
            clipLoadGuardTimer.stop()
            clipLoadGuardTimer.retried = false
        }
        var keepId = root.currentSelectedId()
        var keepIndex = root.selectedIndex
        root._items = items
        root.applyFilter(keepId, keepIndex)
        if (root.previewItem) {
            var pid = String(root.previewItem.id || "")
            for (var j = 0; j < items.length; ++j) {
                if (items[j].id === pid) {
                    root.previewItem = items[j]
                    break
                }
            }
        }
    }

    function clearStatus() {
        root.statusMessageKey = ""
        root.statusMessageParams = ({})
        root.statusIsError = false
    }

    function showStatus(key, isError, params) {
        root.statusMessageKey = String(key || "")
        root.statusMessageParams = params && typeof params === "object" ? params : ({})
        root.statusIsError = isError === true
        statusTimer.restart()
    }

    // ========================================================================
    // Filter / selection
    // ========================================================================
    function applyFilter(preserveId, fallbackIndex) {
        var out = ClipboardFormat.filterEntries(root._items, root.query, root.typeFilter)
        root.filtered = out
        if (out.length === 0) {
            root.selectedIndex = -1
            return
        }
        var next = -1
        if (preserveId) {
            for (var i = 0; i < out.length; ++i) {
                if (out[i].id === preserveId) {
                    next = i
                    break
                }
            }
        }
        if (next < 0) {
            var fb = (typeof fallbackIndex === "number" && isFinite(fallbackIndex))
                ? fallbackIndex : 0
            next = Math.max(0, Math.min(out.length - 1, fb))
        }
        root.selectedIndex = next
        root.ensureSelectedVisible()
    }

    function updateQuery(value) {
        var v = String(value === undefined || value === null ? "" : value)
        if (root.query === v)
            return
        root.query = v
        root.applyFilter("", 0)
    }

    function setTypeFilter(key) {
        if (root.typeFilter === key)
            return
        root.typeFilter = key
        root.applyFilter("", 0)
    }

    function selectedItem() {
        if (root.selectedIndex < 0 || root.selectedIndex >= root.filtered.length)
            return null
        return root.filtered[root.selectedIndex]
    }

    function currentSelectedId() {
        var item = root.selectedItem()
        return item ? String(item.id) : ""
    }

    function moveSelection(delta) {
        if (root.filtered.length === 0)
            return
        var next = root.selectedIndex + delta
        if (next < 0)
            next = 0
        if (next >= root.filtered.length)
            next = root.filtered.length - 1
        if (next === root.selectedIndex)
            return
        root.selectedIndex = next
        root.ensureSelectedVisible()
    }

    function ensureSelectedVisible() {
        if (root.selectedIndex < 0)
            return
        Qt.callLater(function() {
            if (root.selectedIndex >= 0 && root.selectedIndex < root.filtered.length && listView)
                listView.positionViewAtIndex(root.selectedIndex, ListView.Contain)
        })
    }

    // ========================================================================
    // Copy / delete / wipe actions
    // ========================================================================
    function activateItem(item, index) {
        if (!item || root._busy || root.confirmAction !== "")
            return
        if (typeof index === "number" && index >= 0 && index < root.filtered.length)
            root.selectedIndex = index
        if (item.isImage)
            root.openPreview(item)
        else
            root.copyItem(item)
    }

    function copySelected() {
        root.copyItem(root.selectedItem())
    }

    function copyItem(item) {
        if (!item || root._busy || root.confirmAction !== "")
            return
        var id = String(item.id)
        if (!ClipboardFormat.isSafeId(id))
            return
        if (ClipboardService.copyItem(id)) {
            root.dismissOverlay()
        } else {
            root.showStatus("clipboard.clipboardmanager.failed_to_copy_entry", true)
        }
    }

    function togglePinItem(item) {
        if (!item || root._busy)
            return
        var id = String(item.id)
        if (!ClipboardFormat.isSafeId(id))
            return
        ClipboardService.togglePin(id)
    }

    function confirmDeleteSelected() {
        var item = root.selectedItem()
        if (!item || root._busy)
            return
        root.confirmAction = "delete"
        root.confirmId = String(item.id)
    }

    function requestDelete(item) {
        if (!item || root._busy)
            return
        for (var i = 0; i < root.filtered.length; ++i) {
            if (root.filtered[i].id === item.id) {
                root.selectedIndex = i
                break
            }
        }
        root.confirmAction = "delete"
        root.confirmId = String(item.id)
        if (searchField)
            searchField.forceActiveFocus()
    }

    function requestClearAll() {
        if (root._items.length === 0 || root._busy)
            return
        root.confirmAction = "wipe"
        root.confirmId = ""
        if (searchField)
            searchField.forceActiveFocus()
    }

    function confirmCancel() {
        root.confirmAction = ""
        root.confirmId = ""
        if (searchField)
            searchField.forceActiveFocus()
    }

    function confirmPending() {
        if (root.confirmAction === "" || root._busy)
            return
        var action = root.confirmAction
        var id = root.confirmId
        root.confirmAction = ""
        root.confirmId = ""
        if (action === "wipe") {
            ClipboardService.clearHistory(false)
            root.query = ""
            root.typeFilter = ClipboardFormat.TYPE_ALL
            if (searchField)
                searchField.text = ""
            root.showStatus("clipboard.clipboardmanager.history_cleared")
            return
        }
        if (action === "delete") {
            if (!ClipboardFormat.isSafeId(id))
                return
            if (ClipboardService.deleteItem(id)) {
                root.showStatus("clipboard.clipboardmanager.entry_deleted")
            } else {
                root.showStatus("clipboard.clipboardmanager.failed_to_delete_entry", true)
            }
        }
    }

    // ========================================================================
    // Keyboard
    // ========================================================================
    function onKeyPressed(event) {
        if (root.previewOpen)
            return
        if (root.confirmAction !== "") {
            if (event.key === Qt.Key_Escape) {
                root.confirmCancel()
                event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                root.confirmPending()
                event.accepted = true
            }
            return
        }

        if (event.key === Qt.Key_Escape) {
            root.dismissOverlay()
            event.accepted = true
            return
        }
        if ((event.modifiers & Qt.ControlModifier) !== 0 && event.key === Qt.Key_F) {
            if (searchField) {
                searchField.forceActiveFocus()
                searchField.selectAll()
            }
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Up) {
            root.moveSelection(-1)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Down) {
            root.moveSelection(1)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_PageUp) {
            root.moveSelection(-5)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_PageDown) {
            root.moveSelection(5)
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.copySelected()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Delete) {
            if (root.selectedItem() !== null) {
                root.confirmDeleteSelected()
                event.accepted = true
            }
            return
        }
        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            event.accepted = true
            return
        }
    }

    // ========================================================================
    // Visual layer
    // ========================================================================
    // Жодного повноекранного затемнення чи blur: робочий стіл за вікном
    // лишається чітким і не затемнюється. Прозорий MouseArea лише закриває
    // popup при кліку поза карткою.
    MouseArea {
        anchors.fill: parent
        onClicked: if (!Config.screenshotMode) root.dismissOverlay()
    }

    Rectangle {
        id: card
        objectName: "clipboardCard"
        width: Math.min(672, Math.max(320, parent.width - 88))
        height: Math.min(584, Math.max(340, parent.height - 112))
        anchors.centerIn: parent
        radius: Theme.radiusXl
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.glassBorder
        clip: true
        opacity: root.shown ? 1 : 0
        scale: root.shown ? 1 : 0.96
        z: 5

        property real revealShift: root.shown ? 0 : 14
        transform: Translate { y: card.revealShift }

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.animEnabled ? root.closeDuration : 0
                easing.type: Theme.easingStandard
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animEnabled ? root.closeDuration + 60 : 0
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                easing.overshoot: Theme.easingOvershoot
            }
        }
        Behavior on revealShift {
            NumberAnimation {
                duration: Theme.animEnabled ? root.closeDuration + 60 : 0
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                easing.overshoot: Theme.easingOvershoot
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

        ThemeEffectOverlay {
            radius: card.radius
            showParticles: false
            showBorder: false
            showGlow: true
            suspended: !root.shown
        }

        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        ColumnLayout {
            id: content
            anchors.fill: parent
            anchors.margins: 15
            spacing: 9
            visible: !root.previewOpen

            // ---------------- Header ----------------
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    radius: Theme.radiusMd
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                    border.width: 1
                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.34)

                    Text {
                        anchors.centerIn: parent
                        text: "󰅍"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 18
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("clipboard.clipboardmanager.clipboard")
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: 15
                        font.bold: true
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.totalCount > root._items.length
                            ? I18n.t("clipboard.clipboardmanager.showing_last_of_total", {
                                  shown: root._items.length,
                                  total: root.totalCount
                              })
                            : I18n.plural("clipboard.clipboardmanager.clipboard_entries",
                                          root._items.length)
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    visible: root._items.length > 0
                    implicitWidth: countLabel.implicitWidth + 14
                    implicitHeight: 20
                    radius: 10
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)

                    Text {
                        id: countLabel
                        anchors.centerIn: parent
                        text: (root.query !== "" || root.typeFilter !== ClipboardFormat.TYPE_ALL)
                            ? (root.filtered.length + " / " + root._items.length)
                            : String(root._items.length)
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                    }
                }

                Rectangle {
                    id: clearBtn
                    implicitWidth: clearRow.implicitWidth + 20
                    implicitHeight: 32
                    radius: Theme.radiusSm
                    color: clearMouse.containsMouse && root._items.length > 0
                        ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                        : Theme.glassCard
                    border.width: 1
                    border.color: root._items.length > 0
                        ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.35)
                        : Theme.glassBorder
                    opacity: root._items.length > 0 ? 1 : 0.45

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                    Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

                    Row {
                        id: clearRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰩹"
                            color: root._items.length > 0 ? Theme.accentRed : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.t("aisidebar.clear")
                            color: root._items.length > 0 ? Theme.accentRed : Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.bold: true
                        }
                    }

                    MouseArea {
                        id: clearMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: root._items.length > 0
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.requestClearAll()
                    }
                }
            }

            // ---------------- Search ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 44
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: searchField.activeFocus
                    ? Theme.glassBorderFocus
                    : Theme.glassBorder

                Behavior on border.color {
                    ColorAnimation { duration: Theme.animFast }
                }

                Text {
                    id: searchIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 13
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰍉"
                    color: searchField.activeFocus ? Theme.accent : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 16

                    Behavior on color {
                        ColorAnimation { duration: Theme.animFast }
                    }
                }

                Text {
                    anchors.left: searchIcon.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 58
                    anchors.verticalCenter: parent.verticalCenter
                    visible: searchField.text.length === 0
                    text: root.confirmAction !== ""
                        ? I18n.t("clipboard.clipboardmanager.confirm_action")
                        : I18n.t("clipboard.clipboardmanager.search_history")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 14
                    elide: Text.ElideRight
                }

                TextInput {
                    id: searchField
                    anchors.left: searchIcon.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 58
                    anchors.verticalCenter: parent.verticalCenter
                    height: parent.height
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.text
                    selectionColor: Theme.accent
                    selectedTextColor: Theme.textDark
                    font.family: Theme.fontFamily
                    font.pixelSize: 14
                    clip: true
                    selectByMouse: true
                    activeFocusOnTab: false
                    readOnly: root.confirmAction !== ""

                    onTextChanged: {
                        if (root.query !== searchField.text)
                            root.updateQuery(searchField.text)
                    }

                    Keys.onPressed: function(event) {
                        root.onKeyPressed(event)
                    }
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    visible: searchField.text.length === 0
                    implicitWidth: ctrlFLabel.implicitWidth + 12
                    implicitHeight: 20
                    radius: 6
                    color: Theme.glassCard
                    border.width: 1
                    border.color: Theme.glassBorder

                    Text {
                        id: ctrlFLabel
                        anchors.centerIn: parent
                        text: "Ctrl F"
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 9
                        font.bold: true
                    }
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: 26
                    height: 26
                    radius: 13
                    visible: searchField.text.length > 0 && root.confirmAction === ""
                    color: clearSearchMouse.containsMouse ? Theme.glassCardHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰅖"
                        color: clearSearchMouse.containsMouse ? Theme.text : Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: clearSearchMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            searchField.text = ""
                            searchField.forceActiveFocus()
                        }
                    }
                }
            }

            // ---------------- Type filter chips ----------------
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 26
                spacing: 6

                Repeater {
                    model: root.filterTabs

                    Rectangle {
                        id: chip
                        required property var modelData
                        readonly property bool active: root.typeFilter === modelData.key

                        implicitWidth: chipRow.implicitWidth + 20
                        Layout.preferredWidth: implicitWidth
                        Layout.preferredHeight: 26
                        radius: Theme.radiusRound
                        color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                            : (chipMouse.containsMouse ? Theme.glassCardHover : "transparent")
                        border.width: 1
                        border.color: active
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.36)
                            : "transparent"

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                        Row {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: chip.modelData.label
                                color: chip.active ? Theme.accent : Theme.textSub
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.bold: chip.active
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: String(chip.modelData.count)
                                color: chip.active ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }
                        }

                        MouseArea {
                            id: chipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.setTypeFilter(chip.modelData.key)
                        }
                    }
                }

                Item { Layout.fillWidth: true }
            }

            // ---------------- History list ----------------
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radiusMd
                color: Theme.isLightTheme
                    ? Qt.rgba(0, 0, 0, 0.025)
                    : Qt.rgba(0, 0, 0, 0.16)
                border.width: 1
                border.color: Qt.rgba(Theme.glassBorder.r, Theme.glassBorder.g, Theme.glassBorder.b, 0.45)
                clip: true

                ListView {
                    id: listView
                    anchors.fill: parent
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    anchors.leftMargin: 4
                    anchors.rightMargin: 10
                    clip: true
                    model: root.filtered
                    spacing: 2
                    boundsBehavior: Flickable.StopAtBounds
                    highlightFollowsCurrentItem: false
                    cacheBuffer: 180

                    ScrollBar.vertical: ScrollBar {
                        id: listScroll
                        policy: ScrollBar.AsNeeded
                        width: 6
                        contentItem: Rectangle {
                            implicitWidth: 4
                            radius: 2
                            color: Theme.glassBorderHover
                            opacity: listScroll.pressed ? 1 : 0.65
                        }
                    }

                    delegate: Rectangle {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool selected: root.selectedIndex === index
                        readonly property bool isBinary: modelData.isBinary === true
                        readonly property bool isImage: modelData.isImage === true
                        readonly property string whenText: root.whenText(modelData.time)

                        width: listView.width
                        height: 62
                        radius: Theme.radiusMd
                        color: selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                            : (rowMouse.containsMouse ? Theme.glassCardHover : "transparent")
                        border.width: 1
                        border.color: selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.40)
                            : "transparent"

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            property real _pressX: 0
                            property real _pressY: 0
                            property bool _didDrag: false

                            onPressed: function(mouse) {
                                _pressX = mouse.x
                                _pressY = mouse.y
                                _didDrag = false
                                if (row.isImage)
                                    root.ensureDragPath(row.modelData)
                            }
                            onPositionChanged: function(mouse) {
                                if (!pressed || !row.isImage || _didDrag)
                                    return
                                var dx = mouse.x - _pressX
                                var dy = mouse.y - _pressY
                                if (dx * dx + dy * dy > 64) {
                                    _didDrag = true
                                    root.startImageDrag(row.modelData)
                                }
                            }
                            onClicked: {
                                if (_didDrag) {
                                    _didDrag = false
                                    return
                                }
                                root.activateItem(row.modelData, row.index)
                            }
                            onEntered: {
                                if (root.confirmAction === "")
                                    root.selectedIndex = row.index
                                if (row.isImage)
                                    root.ensureDragPath(row.modelData)
                            }
                        }

                        Rectangle {
                            visible: row.selected
                            anchors.left: parent.left
                            anchors.leftMargin: 3
                            anchors.verticalCenter: parent.verticalCenter
                            width: 3
                            height: parent.height - 24
                            radius: 1.5
                            color: Theme.accent
                        }

                        Rectangle {
                            id: iconTile
                            anchors.left: parent.left
                            anchors.leftMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            height: 38
                            radius: Theme.radiusSm + 2
                            color: row.isImage
                                ? Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.16)
                                : (row.isBinary
                                    ? Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.16)
                                    : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.13))
                            border.width: 1
                            border.color: row.isImage
                                ? Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.35)
                                : (row.isBinary
                                    ? Qt.rgba(Theme.accentYellow.r, Theme.accentYellow.g, Theme.accentYellow.b, 0.35)
                                    : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28))

                            clip: true

                            Image {
                                anchors.fill: parent
                                visible: row.isImage && String(row.modelData.thumbPath || "").length > 0 && status === Image.Ready
                                source: (row.isImage && String(row.modelData.thumbPath || "").length > 0)
                                    ? ("file://" + row.modelData.thumbPath) : ""
                                fillMode: Image.PreserveAspectCrop
                                sourceSize: Qt.size(200, 140)
                                asynchronous: true
                                cache: false
                                smooth: true
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: !(row.isImage && String(row.modelData.thumbPath || "").length > 0)
                                text: row.isImage ? "󰋩" : (row.isBinary ? "󰋮" : "󰅌")
                                color: row.isImage
                                    ? Theme.accentSecondary
                                    : (row.isBinary ? Theme.accentYellow : Theme.accent)
                                font.family: Theme.fontMono
                                font.pixelSize: 18
                            }
                        }

                        Column {
                            anchors.left: iconTile.right
                            anchors.leftMargin: 12
                            anchors.right: rightBox.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Text {
                                width: parent.width
                                height: Math.min(implicitHeight, 32)
                                text: row.modelData.display
                                textFormat: Text.PlainText
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: 13
                                font.bold: row.selected
                                maximumLineCount: 2
                                wrapMode: Text.Wrap
                                elide: Text.ElideRight
                                lineHeight: 1.15
                                clip: true
                            }

                            Text {
                                width: parent.width
                                text: row.modelData.meta
                                textFormat: Text.PlainText
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        Item {
                            id: rightBox
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: (timeText.visible ? (timeText.implicitWidth + 10) : 0) + 60
                            height: 28

                            Text {
                                id: timeText
                                anchors.right: pinBtn.left
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                visible: row.whenText.length > 0
                                text: row.whenText.length > 0 ? ("󰥔 " + row.whenText) : ""
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                            }

                            Rectangle {
                                id: pinBtn
                                anchors.right: deleteBtn.left
                                anchors.rightMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                width: 28
                                height: 28
                                radius: 14
                                readonly property bool isPinned: row.modelData.pinned === true
                                opacity: (isPinned || row.selected || pinMouse.containsMouse) ? 1 : 0.45
                                color: isPinned
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                    : (pinMouse.containsMouse
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                                        : "transparent")

                                Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

                                Text {
                                    anchors.centerIn: parent
                                    text: pinBtn.isPinned ? "󰐃" : "󰐄"
                                    color: (pinBtn.isPinned || pinMouse.containsMouse) ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: pinMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: {
                                        if (root.confirmAction === "")
                                            root.selectedIndex = row.index
                                    }
                                    onClicked: root.togglePinItem(row.modelData)
                                }
                            }

                            Rectangle {
                                id: deleteBtn
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: 28
                                height: 28
                                radius: 14
                                opacity: (row.selected || deleteMouse.containsMouse) ? 1 : 0.5
                                color: deleteMouse.containsMouse
                                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.20)
                                    : "transparent"

                                Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰩹"
                                    color: deleteMouse.containsMouse ? Theme.accentRed : Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: deleteMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: {
                                        if (root.confirmAction === "")
                                            root.selectedIndex = row.index
                                    }
                                    onClicked: root.requestDelete(row.modelData)
                                }
                            }
                        }
                    }
                }

                // Empty / loading / error state
                Column {
                    visible: root.filtered.length === 0
                    anchors.centerIn: parent
                    width: Math.min(parent.width - 64, 360)
                    spacing: 8

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root._loading
                            ? "󰥔"
                            : ((root.query !== "" || root.typeFilter !== ClipboardFormat.TYPE_ALL)
                                ? "󰍉" : "󰅌")
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 28
                        opacity: 0.7
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: root._loading
                            ? I18n.t("clipboard.clipboardmanager.loading_history")
                            : (root.statusIsError && root.statusMessage !== ""
                                ? I18n.t("clipboard.clipboardmanager.history_unavailable")
                                : ((root.query !== "" || root.typeFilter !== ClipboardFormat.TYPE_ALL)
                                    ? I18n.t("wallpaperpicker.nothing_found")
                                    : I18n.t("clipboard.clipboardmanager.history_is_empty")))
                        color: Theme.textSub
                        font.family: Theme.fontFamily
                        font.pixelSize: 13
                        font.bold: true
                        elide: Text.ElideRight
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: root._loading
                            ? I18n.t("clipboard.clipboardmanager.reading_clipboard")
                            : (root.statusIsError && root.statusMessage !== ""
                                ? root.statusMessage
                                : ((root.query !== "" || root.typeFilter !== ClipboardFormat.TYPE_ALL)
                                    ? I18n.t("clipboard.clipboardmanager.try_changing_the_query_or_type_filter")
                                    : I18n.t("clipboard.clipboardmanager.copy_text_or_an_image_will_save_it")))
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        lineHeight: 1.25
                    }
                }
            }

            // ---------------- Footer ----------------
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 20
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    text: root.statusMessage !== ""
                        ? root.statusMessage
                        : (root.confirmAction !== ""
                            ? I18n.t("clipboard.clipboardmanager.enter_confirm_esc_cancel")
                            : (root.selectedItem() !== null && root.selectedItem().isImage
                                ? I18n.t("clipboard.clipboardmanager.select_enter_copy_click_view_del_delete_esc")
                                : I18n.t("clipboard.clipboardmanager.select_enter_copy_del_delete_esc_close")))
                    color: root.statusIsError
                        ? Theme.accentRed
                        : (root.statusMessage !== "" ? Theme.accent : Theme.textMuted)
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }

                Text {
                    text: "SUPER + C"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 8
                    font.bold: true
                    font.letterSpacing: 0.6
                }
            }
        }

        // ---------------- Image preview (in-window) ----------------
        Item {
            id: previewView
            anchors.fill: parent
            anchors.margins: 15
            visible: root.previewOpen
            focus: root.previewOpen
            z: 5

            Keys.onPressed: function(event) {
                root.onPreviewKey(event)
            }

            ColumnLayout {
                anchors.fill: parent
                spacing: 9

                // Preview header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        Layout.preferredWidth: 36
                        Layout.preferredHeight: 36
                        radius: Theme.radiusMd
                        color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.16)
                        border.width: 1
                        border.color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.34)

                        Text {
                            anchors.centerIn: parent
                            text: "󰋩"
                            color: Theme.accentSecondary
                            font.family: Theme.fontMono
                            font.pixelSize: 18
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("clipboard.clipboardmanager.image_preview")
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 14
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.previewItem
                                ? String(root.previewItem.display || "")
                                : ""
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    // Explicit copy action; opening the preview never copies.
                    Rectangle {
                        id: previewCopyBtn
                        Layout.preferredHeight: 32
                        implicitWidth: previewCopyRow.implicitWidth + 20
                        Layout.preferredWidth: implicitWidth
                        radius: Theme.radiusSm
                        color: previewCopyMouse.containsMouse && !root._busy
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.24)
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                        border.width: 1
                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42)
                        opacity: (root.previewItem !== null && !root._busy) ? 1 : 0.45

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                        Row {
                            id: previewCopyRow
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰆏"
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 12
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.t("clipboard.clipboardmanager.copy")
                                color: Theme.accent
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.bold: true
                            }
                        }

                        MouseArea {
                            id: previewCopyMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: root.previewItem !== null && !root._busy
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.copyItem(root.previewItem)
                        }
                    }

                    // Close preview (returns to the list; does not close popup)
                    Rectangle {
                        id: previewCloseBtn
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        radius: Theme.radiusSm
                        color: previewCloseMouse.containsMouse
                            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                            : Theme.glassCard
                        border.width: 1
                        border.color: previewCloseMouse.containsMouse
                            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.42)
                            : Theme.glassBorder

                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰅖"
                            color: previewCloseMouse.containsMouse ? Theme.accentRed : Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: previewCloseMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.closePreview()
                        }
                    }
                }

                // Stage with the real image (PreserveAspectFit, async decode)
                Rectangle {
                    id: previewStage
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.radiusMd
                    color: Theme.isLightTheme
                        ? Qt.rgba(0, 0, 0, 0.04)
                        : Qt.rgba(0, 0, 0, 0.28)
                    border.width: 1
                    border.color: Qt.rgba(Theme.glassBorder.r, Theme.glassBorder.g, Theme.glassBorder.b, 0.45)
                    clip: true

                    readonly property real dpr: root.targetScreen
                            && root.targetScreen.devicePixelRatio > 0
                        ? root.targetScreen.devicePixelRatio : 1
                    readonly property var fitted: {
                        if (!root.previewItem || !root.previewItem.isImage)
                            return null
                        if (width <= 0 || height <= 0)
                            return null
                        return ClipboardFormat.fitWithin(
                            root.previewItem.width,
                            root.previewItem.height,
                            Math.max(32, width - 24),
                            Math.max(32, height - 24))
                    }
                    readonly property bool imageReady: root.previewPath !== ""
                        && root.previewError === ""
                        && previewImage.status === Image.Ready

                    MouseArea {
                        anchors.fill: parent
                        onClicked: previewView.forceActiveFocus()
                    }

                    Image {
                        id: previewImage
                        objectName: "clipboardPreviewImage"
                        anchors.centerIn: parent
                        width: previewStage.fitted
                            ? previewStage.fitted.width
                            : Math.max(0, previewStage.width - 24)
                        height: previewStage.fitted
                            ? previewStage.fitted.height
                            : Math.max(0, previewStage.height - 24)
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        cache: false
                        smooth: true
                        source: root.previewPath !== ""
                            ? ("file://" + root.previewPath) : ""
                        sourceSize.width: previewStage.fitted
                            ? Math.max(1, Math.round(previewStage.fitted.width * previewStage.dpr)) : 0
                        sourceSize.height: previewStage.fitted
                            ? Math.max(1, Math.round(previewStage.fitted.height * previewStage.dpr)) : 0
                        visible: previewStage.imageReady

                        onStatusChanged: {
                            if (status === Image.Ready) {
                                root.previewDecodedWidth = Math.round(previewImage.implicitWidth)
                                root.previewDecodedHeight = Math.round(previewImage.implicitHeight)
                            } else if (status === Image.Error && root.previewOpen) {
                                root.previewFailed("clipboard.clipboardmanager.file_is_corrupted_or_the_image_format_is_not")
                            }
                        }
                    }

                    // Loading state (decode/load is async; UI stays responsive)
                    Column {
                        visible: root.previewError === "" && !previewStage.imageReady
                        anchors.centerIn: parent
                        width: Math.min(parent.width - 48, 320)
                        spacing: 8

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "󰋩"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 28
                            opacity: 0.7
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: I18n.t("clipboard.clipboardmanager.loading_image")
                            color: Theme.textSub
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            font.bold: true
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: I18n.t("clipboard.clipboardmanager.decoding_clipboard_entry")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                    }

                    // Error state
                    Column {
                        visible: root.previewError !== ""
                        anchors.centerIn: parent
                        width: Math.min(parent.width - 48, 320)
                        spacing: 8

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "󰋮"
                            color: Theme.accentRed
                            font.family: Theme.fontMono
                            font.pixelSize: 28
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: I18n.t("clipboard.clipboardmanager.failed_to_open_image_2")
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: root.previewError
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            lineHeight: 1.25
                        }
                    }
                }

                // Info + hints footer
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 22
                    spacing: 6

                    Rectangle {
                        implicitWidth: formatPill.implicitWidth + 14
                        implicitHeight: 22
                        radius: Theme.radiusRound
                        color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.14)
                        border.width: 1
                        border.color: Qt.rgba(Theme.accentSecondary.r, Theme.accentSecondary.g, Theme.accentSecondary.b, 0.30)

                        Row {
                            id: formatPill
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.t("clipboard.clipboardmanager.format")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 8
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.previewFormatText
                                color: Theme.accentSecondary
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: dimsPill.implicitWidth + 14
                        implicitHeight: 22
                        radius: Theme.radiusRound
                        color: Theme.glassCard
                        border.width: 1
                        border.color: Theme.glassBorder

                        Row {
                            id: dimsPill
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.t("clipboard.clipboardmanager.pixels")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 8
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.previewDimsText
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: sizePill.implicitWidth + 14
                        implicitHeight: 22
                        radius: Theme.radiusRound
                        color: Theme.glassCard
                        border.width: 1
                        border.color: Theme.glassBorder

                        Row {
                            id: sizePill
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.t("clipboard.clipboardmanager.size")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 8
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.previewSizeText
                                color: Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.statusMessage !== ""
                            ? root.statusMessage
                            : I18n.t("clipboard.clipboardmanager.enter_copy_esc_close")
                        color: root.statusIsError
                            ? Theme.accentRed
                            : (root.statusMessage !== "" ? Theme.accent : Theme.textMuted)
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignRight
                    }
                }
            }
        }

        // ---------------- Confirmation overlay ----------------
        Rectangle {
            id: confirmOverlay
            anchors.fill: parent
            z: 40
            visible: root.confirmAction !== ""
            color: Qt.rgba(0, 0, 0, Theme.isLightTheme ? 0.22 : 0.42)

            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            Rectangle {
                width: Math.min(420, parent.width - 48)
                height: confirmColumn.implicitHeight + 32
                anchors.centerIn: parent
                radius: Theme.radiusLg
                color: Theme.glassPopupSolid
                border.width: 1
                border.color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.45)

                ColumnLayout {
                    id: confirmColumn
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
                            radius: Theme.radiusSm
                            color: Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)

                            Text {
                                anchors.centerIn: parent
                                text: "󰩹"
                                color: Theme.accentRed
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.confirmAction === "wipe"
                                ? I18n.t("clipboard.clipboardmanager.clear_history")
                                : I18n.t("clipboard.clipboardmanager.delete_entry")
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 14
                            font.bold: true
                            elide: Text.ElideRight
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.confirmAction === "wipe"
                            ? I18n.t("clipboard.clipboardmanager.wipe_confirmation",
                                     { count: root.totalCount })
                            : I18n.t("clipboard.clipboardmanager.the_entry_will_be_deleted_from_clipboard_hist")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                        lineHeight: 1.25
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: cancelLabel.implicitWidth + 24
                            implicitHeight: 30
                            radius: Theme.radiusSm
                            color: cancelMouse.containsMouse ? Theme.glassCardHover : Theme.glassCard
                            border.width: 1
                            border.color: Theme.glassBorder

                            Text {
                                id: cancelLabel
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
                                onClicked: root.confirmCancel()
                            }
                        }

                        Rectangle {
                            implicitWidth: confirmLabel.implicitWidth + 24
                            implicitHeight: 30
                            radius: Theme.radiusSm
                            color: confirmMouse.containsMouse
                                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.9)
                                : Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.78)

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                id: confirmLabel
                                anchors.centerIn: parent
                                text: root.confirmAction === "wipe" ? I18n.t("aisidebar.clear") : I18n.t("clipboard.clipboardmanager.delete")
                                color: Theme.bgCrust
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.bold: true
                            }

                            MouseArea {
                                id: confirmMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.confirmPending()
                            }
                        }
                    }
                }
            }
        }
    }

    Component.onDestruction: root.resetPreview()
}
