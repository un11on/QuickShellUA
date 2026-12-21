import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import "."
import "./system"
import "./dashboard/DashboardLayout.js" as DashboardLayout

// ============================================================================
// Main Dashboard — separate information surface with its own card system.
// It is independent from ControlCenter and from the DashboardMenu popup.
// Open/close: IPC "dashboardpanel" (Hyprland Ctrl+Shift+D) or the header button.
// ============================================================================
PanelWindow {
    id: dashboardRoot

    signal openSettingsRequested()

    property var controlCenterRef: null

    // Shared horizontal/vertical build helpers.
    readonly property int gridGap: 10
    readonly property real rowHeight: 70

    // Window / session state.
    property bool shown: false
    property bool closing: false
    property bool keyboardActive: false

    // Builder state.
    property bool editMode: false
    property bool libraryOpen: false
    property string dragId: ""
    property string dragTargetId: ""
    property bool dragAfter: false

    // ---------- Public API ----------
    function open() {
        if (dashboardRoot.shown || !Config.dashboardEnabled)
            return
        closeTimer.stop()
        if (dashboardRoot.controlCenterRef && dashboardRoot.controlCenterRef.visible)
            dashboardRoot.controlCenterRef.close()
        var scr = dashboardRoot._pickScreen()
        if (!scr)
            return
        dashboardRoot.screen = scr
        dashboardRoot.setEditMode(false)
        dashboardRoot.libraryOpen = false
        dashboardRoot._resetDrag()
        dashboardRoot.shown = true
        dashboardRoot.closing = false
        dashboardRoot.keyboardActive = true
        dashboardRoot.syncConsumers()
        Qt.callLater(function() {
            if (dashboardRoot.shown && dashboardRoot.keyboardActive)
                keyCatcher.forceActiveFocus()
        })
    }

    function close() {
        if (!dashboardRoot.shown)
            return
        dashboardRoot.setEditMode(false)
        dashboardRoot.libraryOpen = false
        dashboardRoot._resetDrag()
        dashboardRoot.closing = true
        dashboardRoot.shown = false
        dashboardRoot.keyboardActive = false
        closeTimer.restart()
    }

    function toggle() {
        if (dashboardRoot.shown && !dashboardRoot.closing)
            dashboardRoot.close()
        else if (!dashboardRoot.shown && !dashboardRoot.closing)
            dashboardRoot.open()
    }

    function handleEscape() {
        if (dashboardRoot.editMode) {
            if (dashboardRoot.libraryOpen) {
                dashboardRoot.libraryOpen = false
            } else {
                dashboardRoot.setEditMode(false)
            }
            return
        }
        dashboardRoot.close()
    }

    function setEditMode(on) {
        var next = on === true
        if (dashboardRoot.editMode === next)
            return
        dashboardRoot.editMode = next
        dashboardRoot._resetDrag()
        if (!next)
            dashboardRoot.libraryOpen = false
    }

    function toggleEditMode() {
        dashboardRoot.setEditMode(!dashboardRoot.editMode)
    }

    function openSettings() {
        dashboardRoot.close()
        dashboardRoot.openSettingsRequested()
    }

    // ---------- Screen selection / multi-monitor ----------
    function _pickScreen() {
        var screens = Quickshell.screens
        var focusedName = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name || "") : ""
        if (focusedName !== "") {
            for (var i = 0; i < screens.length; ++i) {
                if (screens[i] && screens[i].name === focusedName)
                    return screens[i]
            }
        }
        if (PanelController.panelScreen)
            return PanelController.panelScreen
        return screens.length > 0 ? screens[0] : null
    }

    function _screenStillAvailable() {
        if (!dashboardRoot.screen)
            return false
        var screens = Quickshell.screens
        for (var i = 0; i < screens.length; ++i) {
            if (screens[i] && screens[i].name === dashboardRoot.screen.name)
                return true
        }
        return false
    }

    function _onScreensChanged() {
        if (!dashboardRoot.visible || dashboardRoot._screenStillAvailable())
            return
        if (dashboardRoot.shown) {
            dashboardRoot.close()
        } else {
            closeTimer.stop()
            dashboardRoot.shown = false
            dashboardRoot.closing = false
            dashboardRoot.keyboardActive = false
            dashboardRoot.syncConsumers()
        }
    }

    function syncConsumers() {
        var active = dashboardRoot.shown || dashboardRoot.closing
        SystemMonitor.setConsumer("main-dashboard", active)
        if (active)
            SystemMonitor.refreshNow()
    }

    property Timer closeTimer: Timer {
        interval: Math.max(40, Theme.animNormal + 40)
        repeat: false
        onTriggered: {
            dashboardRoot.closing = false
            dashboardRoot.keyboardActive = false
            dashboardRoot.syncConsumers()
        }
    }

    Connections {
        target: Quickshell
        function onScreensChanged() { dashboardRoot._onScreensChanged() }
    }

    Connections {
        target: Config
        function onDashboardEnabledChanged() {
            if (!Config.dashboardEnabled && dashboardRoot.shown)
                dashboardRoot.close()
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: dashboardRoot.visible
        onActivated: dashboardRoot.handleEscape()
    }

    Component.onDestruction: SystemMonitor.setConsumer("main-dashboard", false)

    // ---------- Layout model ----------
    readonly property var layoutItems: Config.dashboardItems
    readonly property var visibleItems: {
        var src = dashboardRoot.layoutItems
        var out = []
        for (var i = 0; i < src.length; ++i) {
            if (src[i] && src[i].enabled)
                out.push(src[i])
        }
        return out
    }
    property real gridWidth: 0
    readonly property int gridColumns: DashboardLayout.columnsForWidth(dashboardRoot.gridWidth)
    readonly property var packed: {
        var cols = dashboardRoot.gridColumns
        var items = dashboardRoot.visibleItems
        return DashboardLayout.pack(items, cols)
    }
    readonly property real colWidth: Math.max(0, (dashboardRoot.gridWidth - dashboardRoot.gridGap * (dashboardRoot.gridColumns - 1)) / Math.max(1, dashboardRoot.gridColumns))
    readonly property real colStride: dashboardRoot.colWidth + dashboardRoot.gridGap
    readonly property real rowStride: dashboardRoot.rowHeight + dashboardRoot.gridGap
    readonly property real gridContentHeight: dashboardRoot.packed.rowCount > 0
        ? dashboardRoot.packed.rowCount * dashboardRoot.rowHeight + (dashboardRoot.packed.rowCount - 1) * dashboardRoot.gridGap : 0
    readonly property bool contentActive: dashboardRoot.shown || dashboardRoot.closing

    // ---------- Builder / layout mutations ----------
    function cardState(cardId) {
        var items = Config.dashboardItems
        for (var i = 0; i < items.length; ++i) {
            if (items[i] && items[i].id === cardId)
                return items[i].enabled ? "active" : "hidden"
        }
        return "absent"
    }

    function sizeShortLabel(size) {
        return I18n.t(DashboardLayout.sizeShortLabelKey(size))
    }

    function toneColor(tone) {
        if (tone === "secondary") return Theme.accentSecondary
        if (tone === "sapphire") return Theme.accentSapphire
        if (tone === "green") return Theme.accentGreen
        if (tone === "yellow") return Theme.accentYellow
        if (tone === "peach") return Theme.accentPeach
        if (tone === "teal") return Theme.accentTeal
        if (tone === "pink") return Theme.accentPink
        return Theme.accent
    }

    function cycleCardSize(cardId, currentSize) {
        Config.setDashboardItemSize(cardId, DashboardLayout.nextSize(currentSize))
    }

    function hideCard(cardId) {
        dashboardRoot._resetDrag()
        Config.setDashboardItemEnabled(cardId, false)
    }

    function removeCard(cardId) {
        dashboardRoot._resetDrag()
        Config.removeDashboardItem(cardId)
    }

    function addCard(cardId) {
        Config.addDashboardItem(cardId)
    }

    function resetLayout() {
        dashboardRoot._resetDrag()
        dashboardRoot.libraryOpen = false
        Config.resetDashboardLayout()
    }

    function _resetDrag() {
        dashboardRoot.dragId = ""
        dashboardRoot.dragTargetId = ""
        dashboardRoot.dragAfter = false
    }

    function beginDrag(cardId) {
        if (!dashboardRoot.editMode)
            return
        dashboardRoot.libraryOpen = false
        dashboardRoot.dragId = cardId
        dashboardRoot.dragTargetId = ""
        dashboardRoot.dragAfter = false
    }

    function _targetForPoint(px, py) {
        var items = dashboardRoot.visibleItems
        var packed = dashboardRoot.packed
        var bestId = ""
        var bestDist = 1e18
        var bestAfter = false

        for (var i = 0; i < items.length; ++i) {
            var item = items[i]
            if (!item || item.id === dashboardRoot.dragId)
                continue
            var p = packed.positions[item.id]
            if (!p)
                continue
            var x = p.col * dashboardRoot.colStride
            var y = p.row * dashboardRoot.rowStride
            var w = p.cols * dashboardRoot.colWidth + (p.cols - 1) * dashboardRoot.gridGap
            var h = p.rows * dashboardRoot.rowHeight + (p.rows - 1) * dashboardRoot.gridGap
            var cx = x + w / 2
            var cy = y + h / 2
            var after = (py > cy) || (Math.abs(py - cy) <= Math.min(56, h * 0.35) && px > cx)
            var dx = px < x ? x - px : (px > x + w ? px - (x + w) : 0)
            var dy = py < y ? y - py : (py > y + h ? py - (y + h) : 0)
            var dist = dx * dx + dy * dy
            if (dist === 0) {
                bestId = item.id
                bestAfter = after
                bestDist = -1
                break
            }
            if (bestDist >= 0 && dist < bestDist) {
                bestDist = dist
                bestId = item.id
                bestAfter = after
            }
        }
        return { id: bestId, after: bestAfter }
    }

    function updateDrag(px, py) {
        if (!dashboardRoot.dragId)
            return
        var target = dashboardRoot._targetForPoint(px, py)
        dashboardRoot.dragTargetId = target.id
        dashboardRoot.dragAfter = target.after
    }

    function finishDrag() {
        if (!dashboardRoot.dragId)
            return
        var movedId = dashboardRoot.dragId
        var targetId = dashboardRoot.dragTargetId
        var after = dashboardRoot.dragAfter
        dashboardRoot._resetDrag()
        if (!targetId || targetId === movedId)
            return
        var next = DashboardLayout.moveItem(dashboardRoot.layoutItems, movedId, targetId, after)
        Config.setDashboardLayout(next)
    }

    function cancelDrag() {
        dashboardRoot._resetDrag()
    }

    // ---------- Window ----------
    visible: dashboardRoot.shown || dashboardRoot.closing
    screen: null
    color: "transparent"
    surfaceFormat.opaque: false

    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qsua-dashboard"
    WlrLayershell.keyboardFocus: dashboardRoot.keyboardActive ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.exclusiveZone: 0

    // ---------- Inline UI primitives ----------
    component CardToolButton: Rectangle {
        id: toolBtn
        property string glyph: ""
        property bool danger: false
        property bool active: false
        property real buttonWidth: 24
        signal clicked()

        Layout.preferredWidth: toolBtn.buttonWidth
        Layout.preferredHeight: 24
        radius: 8
        color: toolBtn.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
            : toolMa.containsMouse
              ? (toolBtn.danger
                 ? Qt.rgba(Theme.cfgError.r, Theme.cfgError.g, Theme.cfgError.b, 0.16)
                 : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14))
              : Theme.bgSurface
        border.width: 1
        border.color: toolBtn.active
            ? Theme.glassBorderFocus
            : toolMa.containsMouse
              ? (toolBtn.danger ? Theme.cfgError : Theme.glassBorderHover)
              : Theme.glassBorder

        Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

        Text {
            anchors.centerIn: parent
            text: toolBtn.glyph
            color: toolBtn.danger && toolMa.containsMouse
                ? Theme.accentRed
                : (toolBtn.active ? Theme.accent : Theme.textSub)
            font.family: Theme.fontMono
            font.pixelSize: toolBtn.buttonWidth > 30 ? 8 : 12
            font.bold: true
            elide: Text.ElideRight
            width: Math.min(implicitWidth, toolBtn.width - 6)
            horizontalAlignment: Text.AlignHCenter
        }

        MouseArea {
            id: toolMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: toolBtn.clicked()
        }
    }

    component MiniButton: Rectangle {
        id: mini
        property string text: ""
        property bool primary: false
        property bool danger: false
        signal clicked()

        implicitWidth: miniText.implicitWidth + 20
        implicitHeight: 26
        radius: 8
        color: mini.primary
            ? (miniMa.containsMouse ? Theme.accentHover : Theme.accent)
            : miniMa.containsMouse
              ? (mini.danger ? Qt.rgba(Theme.cfgError.r, Theme.cfgError.g, Theme.cfgError.b, 0.16) : Theme.glassCardHover)
              : Theme.bgSurface
        border.width: 1
        border.color: mini.primary ? Theme.accentHover
            : miniMa.containsMouse ? (mini.danger ? Theme.cfgError : Theme.glassBorderHover) : Theme.glassBorder

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        Text {
            id: miniText
            anchors.centerIn: parent
            text: mini.text
            color: mini.primary ? Theme.textDark : (mini.danger ? Theme.accentRed : Theme.text)
            font.family: Theme.fontMono
            font.pixelSize: 9
            font.bold: true
        }

        MouseArea {
            id: miniMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: mini.clicked()
        }
    }

    // Fullscreen backdrop: click outside closes Dashboard or exits builder.
    Rectangle {
        anchors.fill: parent
        color: "#58000000"
        opacity: dashboardRoot.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
    }

    MouseArea {
        anchors.fill: parent
        enabled: dashboardRoot.shown
        onClicked: {
            if (dashboardRoot.editMode)
                dashboardRoot.setEditMode(false)
            else
                dashboardRoot.close()
        }
    }

    Item {
        id: keyCatcher
        anchors.fill: parent
        focus: dashboardRoot.keyboardActive
        z: -1
    }

    // ---------- Dashboard panel ----------
    Rectangle {
        id: panel
        anchors.centerIn: parent
        width: Math.max(280, Math.min(1380, parent.width - 72))
        height: Math.max(240, Math.min(900, parent.height - 64))
        radius: Theme.radiusXl
        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg ? "transparent" : Theme.glassPopupSolid
        border.color: Theme.glassBorder
        border.width: 1
        clip: true

        opacity: dashboardRoot.shown ? 1 : 0
        scale: dashboardRoot.shown ? 1 : 0.96
        transformOrigin: Item.Center

        Behavior on opacity {
            NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animUseSpring ? Theme.animNormal : Theme.animFast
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
            radius: panel.radius
            clip: true
        }

        ThemeEffectOverlay {
            radius: panel.radius
            maxParticles: 18
            visible: dashboardRoot.shown
            suspended: !dashboardRoot.shown || dashboardRoot.editMode || dashboardRoot.libraryOpen
        }

        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12

            // ===== Header =====
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 42
                    Layout.preferredHeight: 42
                    radius: 14
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                    border.color: Theme.glassBorderFocus
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        text: "󰕮"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 22
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        Layout.fillWidth: true
                        text: I18n.t("dashboard.title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 21
                        font.bold: true
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        text: dashboardRoot.editMode ? I18n.t("dashboard.builder_hint") : I18n.t("dashboard.subtitle")
                        color: dashboardRoot.editMode ? Theme.accent : Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }

                StudioButton {
                    visible: !dashboardRoot.editMode
                    label: I18n.t("dashboard.edit")
                    glyph: ""
                    onClicked: {
                        dashboardRoot.setEditMode(true)
                        dashboardRoot.libraryOpen = true
                    }
                }

                StudioButton {
                    visible: dashboardRoot.editMode
                    label: I18n.t("dashboard.cards_button")
                    glyph: "+"
                    primary: dashboardRoot.libraryOpen
                    onClicked: dashboardRoot.libraryOpen = !dashboardRoot.libraryOpen
                }

                StudioButton {
                    visible: dashboardRoot.editMode
                    label: I18n.t("dashboard.reset_layout")
                    glyph: "↻"
                    onClicked: dashboardRoot.resetLayout()
                }

                StudioButton {
                    visible: dashboardRoot.editMode
                    label: I18n.t("dashboard.done")
                    glyph: "✓"
                    primary: true
                    onClicked: dashboardRoot.setEditMode(false)
                }

                StudioButton {
                    visible: !dashboardRoot.editMode
                    label: I18n.t("dashboard.settings")
                    glyph: "󰒓"
                    onClicked: dashboardRoot.openSettings()
                }

                IconBtn {
                    implicitWidth: 34
                    implicitHeight: 34
                    icon: "✕"
                    iconSize: 14
                    iconColor: Theme.textSub
                    onClicked: dashboardRoot.close()
                }
            }

            // ===== Body: grid / empty state / library drawer =====
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Flickable {
                    id: gridFlick
                    anchors.fill: parent
                    clip: true
                    contentWidth: width
                    contentHeight: Math.max(height, dashboardRoot.gridContentHeight)
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: dashboardRoot.dragId === ""

                    onWidthChanged: dashboardRoot.gridWidth = width
                    Component.onCompleted: dashboardRoot.gridWidth = width

                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle {
                            implicitWidth: 4
                            radius: 2
                            color: Theme.textMuted
                            opacity: 0.4
                        }
                    }

                    Item {
                        id: gridContent
                        width: gridFlick.width
                        height: Math.max(gridFlick.height, dashboardRoot.gridContentHeight)

                        Repeater {
                            model: dashboardRoot.visibleItems

                            delegate: Item {
                                id: cardSlot

                                required property var modelData
                                required property int index

                                readonly property string cardId: modelData.id
                                readonly property string cardSize: modelData.size
                                readonly property var def: DashboardRegistry.get(cardId)
                                readonly property var placement: dashboardRoot.packed.positions[cardId] || null
                                readonly property bool isDragged: dashboardRoot.dragId === cardId
                                readonly property bool isDropTarget: dashboardRoot.editMode
                                    && dashboardRoot.dragId !== ""
                                    && dashboardRoot.dragTargetId === cardId
                                    && dashboardRoot.dragId !== cardId
                                readonly property color tone: dashboardRoot.toneColor(def ? def.tone : "accent")

                                x: placement ? placement.col * dashboardRoot.colStride : 0
                                y: placement ? placement.row * dashboardRoot.rowStride : 0
                                width: placement
                                    ? placement.cols * dashboardRoot.colWidth + (placement.cols - 1) * dashboardRoot.gridGap
                                    : 0
                                height: placement
                                    ? placement.rows * dashboardRoot.rowHeight + (placement.rows - 1) * dashboardRoot.gridGap
                                    : 0
                                z: isDragged ? 20 : (isDropTarget ? 10 : 1)
                                opacity: isDragged ? 0.38 : 1
                                scale: isDragged ? 0.985 : (isDropTarget ? 1.008 : 1)
                                visible: placement !== null

                                Behavior on x {
                                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                                }
                                Behavior on y {
                                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                                }
                                Behavior on width {
                                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                                }
                                Behavior on height {
                                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                                }
                                Behavior on opacity {
                                    NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
                                }

                                HoverHandler {
                                    id: cardHover
                                    enabled: !dashboardRoot.editMode
                                }

                                Rectangle {
                                    id: cardBg
                                    anchors.fill: parent
                                    radius: Theme.radiusLg
                                    color: cardHover.hovered ? Theme.glassCardHover : Theme.glassCard
                                    border.width: cardSlot.isDropTarget ? 2 : 1
                                    border.color: cardSlot.isDropTarget
                                        ? Theme.accent
                                        : (dashboardRoot.editMode
                                           ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42)
                                           : (cardHover.hovered ? Theme.glassBorderHover : Theme.softBorder))

                                    Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                                    Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: parent.radius
                                        anchors.rightMargin: parent.radius
                                        height: 1
                                        color: Theme.topHighlight
                                    }
                                }

                                Item {
                                    id: headerArea
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.topMargin: 13
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    height: 26

                                    // Normal (non-builder) header
                                    RowLayout {
                                        anchors.fill: parent
                                        visible: !dashboardRoot.editMode
                                        spacing: 8

                                        Rectangle {
                                            Layout.preferredWidth: 24
                                            Layout.preferredHeight: 24
                                            radius: 8
                                            color: Qt.rgba(cardSlot.tone.r, cardSlot.tone.g, cardSlot.tone.b, 0.14)

                                            Text {
                                                anchors.centerIn: parent
                                                text: cardSlot.def ? cardSlot.def.icon : "󰕮"
                                                color: cardSlot.tone
                                                font.family: Theme.fontMono
                                                font.pixelSize: 14
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: cardSlot.def ? cardSlot.def.name : cardSlot.cardId
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 13
                                            font.bold: true
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }
                                    }

                                    // Builder header
                                    RowLayout {
                                        anchors.fill: parent
                                        visible: dashboardRoot.editMode
                                        spacing: 6

                                        Rectangle {
                                            id: dragHandle
                                            Layout.preferredWidth: 26
                                            Layout.preferredHeight: 26
                                            radius: 8
                                            color: dragHandleMa.containsMouse || cardSlot.isDragged
                                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                                : Theme.bgSurface
                                            border.color: Theme.glassBorder
                                            border.width: 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: "≡"
                                                color: dragHandleMa.containsMouse || cardSlot.isDragged ? Theme.accent : Theme.textSub
                                                font.family: Theme.fontMono
                                                font.pixelSize: 16
                                                font.bold: true
                                            }

                                            MouseArea {
                                                id: dragHandleMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.SizeAllCursor
                                                preventStealing: true
                                                onPressed: function(mouse) {
                                                    dashboardRoot.beginDrag(cardSlot.cardId)
                                                }
                                                onPositionChanged: function(mouse) {
                                                    if (dashboardRoot.dragId !== cardSlot.cardId)
                                                        return
                                                    var point = dragHandleMa.mapToItem(gridContent, mouse.x, mouse.y)
                                                    dashboardRoot.updateDrag(point.x, point.y)
                                                }
                                                onReleased: dashboardRoot.finishDrag()
                                                onCanceled: dashboardRoot.cancelDrag()
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: cardSlot.def ? cardSlot.def.name : cardSlot.cardId
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: 12
                                            font.bold: true
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }

                                        CardToolButton {
                                            glyph: dashboardRoot.sizeShortLabel(cardSlot.cardSize)
                                            buttonWidth: 44
                                            onClicked: dashboardRoot.cycleCardSize(cardSlot.cardId, cardSlot.cardSize)
                                        }

                                        CardToolButton {
                                            glyph: "󰈉"
                                            onClicked: dashboardRoot.hideCard(cardSlot.cardId)
                                        }

                                        CardToolButton {
                                            glyph: "✕"
                                            danger: true
                                            onClicked: dashboardRoot.removeCard(cardSlot.cardId)
                                        }
                                    }
                                }

                                Item {
                                    id: cardBodyArea
                                    anchors.top: headerArea.bottom
                                    anchors.topMargin: 8
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    anchors.bottomMargin: 14

                                    Loader {
                                        id: cardLoader
                                        anchors.fill: parent
                                        active: dashboardRoot.contentActive
                                        source: cardSlot.def ? cardSlot.def.component : ""
                                        onLoaded: {
                                            if (item) {
                                                item.sizeKey = Qt.binding(function() {
                                                    return cardSlot.cardSize
                                                })
                                            }
                                        }
                                    }

                                    // Builder shield: blocks card controls while editing.
                                    MouseArea {
                                        anchors.fill: parent
                                        visible: dashboardRoot.editMode
                                        enabled: dashboardRoot.editMode
                                        acceptedButtons: Qt.AllButtons
                                        onWheel: function(wheel) { wheel.accepted = false }
                                    }
                                }

                                // Drop indicator line for reordering.
                                Rectangle {
                                    visible: cardSlot.isDropTarget
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 3
                                    radius: 1.5
                                    color: Theme.accent
                                    y: dashboardRoot.dragAfter ? cardSlot.height - 1 : -2
                                    z: 30
                                }
                            }
                        }
                    }
                }

                // Empty state
                ColumnLayout {
                    anchors.centerIn: parent
                    width: Math.min(420, parent.width - 48)
                    spacing: 12
                    visible: dashboardRoot.visibleItems.length === 0

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "󰕮"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 48
                    }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: I18n.t("dashboard.empty_title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 18
                        font.bold: true
                    }
                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: I18n.t("dashboard.empty_text")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    }
                    StudioButton {
                        Layout.alignment: Qt.AlignHCenter
                        label: I18n.t("dashboard.cards_button")
                        glyph: "+"
                        primary: true
                        onClicked: {
                            dashboardRoot.setEditMode(true)
                            dashboardRoot.libraryOpen = true
                        }
                    }
                }

                // Card library drawer (builder only)
                Rectangle {
                    id: libraryDrawer
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    width: Math.min(parent.width - 8, Math.min(370, Math.max(280, parent.width * 0.44)))
                    visible: dashboardRoot.editMode && dashboardRoot.libraryOpen
                    radius: Theme.radiusLg
                    color: Theme.mixColor(Theme.cfgBg, Theme.cfgSurface, 0.42)
                    border.color: Theme.glassBorderHover
                    border.width: 1
                    z: 100

                    Rectangle {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: parent.radius
                        anchors.rightMargin: parent.radius
                        height: 1
                        color: Theme.topHighlight
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("dashboard.library_title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 15
                                font.bold: true
                            }
                            CardToolButton {
                                glyph: "✕"
                                onClicked: dashboardRoot.libraryOpen = false
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("dashboard.library_hint")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }

                        Flickable {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            contentWidth: width
                            contentHeight: libraryColumn.implicitHeight
                            boundsBehavior: Flickable.StopAtBounds

                            ScrollBar.vertical: ScrollBar {
                                policy: ScrollBar.AsNeeded
                                contentItem: Rectangle {
                                    implicitWidth: 4
                                    radius: 2
                                    color: Theme.textMuted
                                    opacity: 0.4
                                }
                            }

                            ColumnLayout {
                                id: libraryColumn
                                width: parent.width
                                spacing: 8

                                Repeater {
                                    model: DashboardRegistry.definitions

                                    delegate: Rectangle {
                                        id: libraryRow
                                        required property var modelData
                                        readonly property string cardState: dashboardRoot.cardState(modelData.id)
                                        readonly property color rowTone: dashboardRoot.toneColor(modelData.tone)

                                        Layout.fillWidth: true
                                        implicitHeight: rowLayout.implicitHeight + 18
                                        radius: Theme.radiusMd
                                        color: Theme.glassCard
                                        border.color: Theme.softBorder
                                        border.width: 1

                                        RowLayout {
                                            id: rowLayout
                                            anchors.fill: parent
                                            anchors.margins: 9
                                            spacing: 8

                                            Rectangle {
                                                Layout.preferredWidth: 28
                                                Layout.preferredHeight: 28
                                                Layout.alignment: Qt.AlignTop
                                                radius: 9
                                                color: Qt.rgba(libraryRow.rowTone.r, libraryRow.rowTone.g, libraryRow.rowTone.b, 0.14)

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: libraryRow.modelData.icon
                                                    color: libraryRow.rowTone
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 15
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 2

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: libraryRow.modelData.name
                                                    color: Theme.text
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: 12
                                                    font.bold: true
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: libraryRow.modelData.description
                                                    color: Theme.textSub
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: 9
                                                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                                    maximumLineCount: 2
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    text: libraryRow.cardState === "active"
                                                        ? I18n.t("dashboard.state_active")
                                                        : (libraryRow.cardState === "hidden"
                                                           ? I18n.t("dashboard.state_hidden")
                                                           : I18n.t("dashboard.state_absent"))
                                                    color: libraryRow.cardState === "active"
                                                        ? Theme.accentGreen
                                                        : (libraryRow.cardState === "hidden" ? Theme.accentYellow : Theme.textMuted)
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 8
                                                    font.bold: true
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.alignment: Qt.AlignTop
                                                spacing: 4

                                                MiniButton {
                                                    visible: libraryRow.cardState === "absent"
                                                    text: I18n.t("dashboard.add")
                                                    primary: true
                                                    onClicked: dashboardRoot.addCard(libraryRow.modelData.id)
                                                }
                                                MiniButton {
                                                    visible: libraryRow.cardState === "hidden"
                                                    text: I18n.t("dashboard.show")
                                                    primary: true
                                                    onClicked: Config.setDashboardItemEnabled(libraryRow.modelData.id, true)
                                                }
                                                MiniButton {
                                                    visible: libraryRow.cardState === "active"
                                                    text: I18n.t("dashboard.hide")
                                                    onClicked: dashboardRoot.hideCard(libraryRow.modelData.id)
                                                }
                                                MiniButton {
                                                    visible: libraryRow.cardState === "hidden"
                                                    text: I18n.t("dashboard.remove")
                                                    danger: true
                                                    onClicked: dashboardRoot.removeCard(libraryRow.modelData.id)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
