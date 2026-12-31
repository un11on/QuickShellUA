import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// ScratchpadModule — LEGO-модуль «Кишеня» (Scratchpad) для TopBar.
// Працює у горизонтальній і вертикальній панелі, у стилях «Острівці» й «Суцільна».
//   • Режим «icons»: ряд/стовпець іконок увімкнених слотів + кнопка меню ▾
//   • Режим «compact»: компактна пілюля з іконкою кишені й лічильником вікон
// 0.0% idle CPU/GPU (жодних таймерів чи шейдерів).
// ============================================================================
Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property bool isHorizontal: !root.isVertical
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)
    readonly property int btnSize: {
        var base = barWindow ? barWindow.btnSize : Math.max(24, Config.panelHeight - 8)
        return root.isVertical ? Math.min(base, root.vMaxW) : base
    }
    readonly property string styleMode: Config.scratchpadStyle
    readonly property bool showEmpty: Config.scratchpadShowEmptySlots
    readonly property bool popupOpen: barWindow ? barWindow.scratchpadOpen === true : false

    // Залежить від ScratchpadService.revision для реактивного перерахунку станів слотів
    readonly property var visibleSlots: {
        var _rev = ScratchpadService.revision
        var all = Config.scratchpadSlots || []
        var out = []
        for (var i = 0; i < all.length; ++i) {
            var s = all[i]
            if (!s || s.enabled === false) continue
            if (!root.showEmpty && !ScratchpadService.isSlotRunning(s.id) && !ScratchpadService.isSlotOpen(s.id))
                continue
            out.push(s)
        }
        return out
    }

    readonly property int totalCount: ScratchpadService.totalWindowCount
    readonly property int stashedCount: (ScratchpadService.stashedClients || []).length
    readonly property bool anySpecialOpen: ScratchpadService.activeSpecial !== ""

    visible: CompositorService.hasCapability("specialWorkspaces")
    implicitWidth: visible
        ? (root.styleMode === "compact" ? compactPill.implicitWidth : iconsContainer.implicitWidth)
        : 0
    implicitHeight: visible
        ? (root.styleMode === "compact" ? compactPill.implicitHeight : iconsContainer.implicitHeight)
        : 0

    Component.onCompleted: {
        if (barWindow) barWindow.scratchpadAnchorItem = root
    }
    onBarWindowChanged: {
        if (barWindow) barWindow.scratchpadAnchorItem = root
    }
    Component.onDestruction: {
        if (barWindow && barWindow.scratchpadAnchorItem === root)
            barWindow.scratchpadAnchorItem = null
    }

    // ==================== РЕЖИМ 1: ІКОНКИ (INLINE) ====================
    GridLayout {
        id: iconsContainer
        visible: root.styleMode !== "compact"
        anchors.centerIn: parent
        columns: root.isHorizontal ? 999 : 1
        columnSpacing: 2
        rowSpacing: 2

        Repeater {
            model: root.visibleSlots

            delegate: Rectangle {
                id: slotBtn
                required property var modelData
                readonly property string slotId: String(modelData.id || "")
                readonly property bool isOpen: ScratchpadService.revision >= 0 && ScratchpadService.isSlotOpen(slotId)
                readonly property bool isRunning: ScratchpadService.revision >= 0 && ScratchpadService.isSlotRunning(slotId)

                Layout.preferredWidth: root.btnSize
                Layout.preferredHeight: root.btnSize
                radius: Theme.radiusSm
                color: isOpen
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                    : (slotMa.containsMouse
                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.09)
                        : "transparent")
                border.width: isOpen ? 1 : 0
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)

                Behavior on color {
                    enabled: Theme.animEnabled
                    ColorAnimation { duration: Theme.animFast }
                }

                Text {
                    anchors.centerIn: parent
                    text: String(slotBtn.modelData.icon || "󰏤")
                    color: slotBtn.isOpen
                        ? Theme.accent
                        : (slotBtn.isRunning ? Theme.text : Theme.textSub)
                    font.family: Theme.fontMono
                    font.pixelSize: Math.max(12, Math.round(root.btnSize * 0.5))
                    opacity: slotBtn.isOpen || slotBtn.isRunning ? 1.0 : 0.72
                }

                // Тиха акцентна точка 4px для запущеного/схованого слота
                Rectangle {
                    visible: slotBtn.isRunning && !slotBtn.isOpen
                    width: 4
                    height: 4
                    radius: 2
                    color: Theme.accent
                    anchors.horizontalCenter: root.isHorizontal ? parent.horizontalCenter : undefined
                    anchors.bottom: root.isHorizontal ? parent.bottom : undefined
                    anchors.bottomMargin: root.isHorizontal ? 2 : 0
                    anchors.verticalCenter: !root.isHorizontal ? parent.verticalCenter : undefined
                    anchors.right: !root.isHorizontal ? parent.right : undefined
                    anchors.rightMargin: !root.isHorizontal ? 2 : 0
                }

                MouseArea {
                    id: slotMa
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: function(mouse) {
                        if (mouse.button === Qt.RightButton) {
                            if (root.barWindow && typeof root.barWindow.togglePopup === "function")
                                root.barWindow.togglePopup("scratchpad")
                            return
                        }
                        ScratchpadService.toggleSlot(slotBtn.modelData)
                    }
                }
            }
        }

        // Маленька кнопка ▾ / + для відкриття ScratchpadPopup (+ лічильник схованих вікон)
        Rectangle {
            id: menuBtn
            Layout.preferredWidth: root.isHorizontal
                ? (root.stashedCount > 0 ? Math.max(root.btnSize, menuBtnRow.implicitWidth + 10) : Math.max(20, root.btnSize - 4))
                : root.btnSize
            Layout.preferredHeight: root.btnSize
            radius: Theme.radiusSm
            color: root.popupOpen
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                : (menuMa.containsMouse
                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.09)
                    : "transparent")

            Behavior on color {
                enabled: Theme.animEnabled
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: menuBtnRow
                anchors.centerIn: parent
                spacing: 3

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.visibleSlots.length === 0 ? "󰀻" : (root.popupOpen ? "▴" : "▾")
                    color: root.popupOpen ? Theme.accent : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: root.visibleSlots.length === 0 ? Math.max(12, Math.round(root.btnSize * 0.5)) : 11
                }

                Text {
                    visible: root.stashedCount > 0 && root.isHorizontal
                    anchors.verticalCenter: parent.verticalCenter
                    text: String(root.stashedCount)
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    font.bold: true
                }
            }

            MouseArea {
                id: menuMa
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: function(mouse) {
                    if (mouse.button === Qt.MiddleButton) {
                        ScratchpadService.stashActiveWindow()
                        return
                    }
                    if (root.barWindow && typeof root.barWindow.togglePopup === "function")
                        root.barWindow.togglePopup("scratchpad")
                }
            }
        }
    }

    // ==================== РЕЖИМ 2: КОМПАКТНИЙ (PILL) ====================
    Rectangle {
        id: compactPill
        visible: root.styleMode === "compact"
        anchors.centerIn: parent
        implicitWidth: root.isHorizontal
            ? Math.max(root.btnSize, compactFlow.implicitWidth + 14)
            : root.btnSize
        implicitHeight: root.isHorizontal
            ? root.btnSize
            : Math.max(root.btnSize, compactFlow.implicitHeight + 10)
        radius: Theme.radiusSm
        color: (root.popupOpen || root.anySpecialOpen)
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            : (compactMa.containsMouse
                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.09)
                : "transparent")
        border.width: root.anySpecialOpen ? 1 : 0
        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.42)

        Behavior on color {
            enabled: Theme.animEnabled
            ColorAnimation { duration: Theme.animFast }
        }

        GridLayout {
            id: compactFlow
            anchors.centerIn: parent
            columns: root.isHorizontal ? 2 : 1
            columnSpacing: 5
            rowSpacing: 2

            Text {
                Layout.alignment: Qt.AlignCenter
                text: "󰀻"
                color: (root.popupOpen || root.anySpecialOpen) ? Theme.accent : Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Math.max(12, Math.round(root.btnSize * 0.5))
            }

            Text {
                visible: root.totalCount > 0
                Layout.alignment: Qt.AlignCenter
                text: String(root.totalCount)
                color: (root.popupOpen || root.anySpecialOpen) ? Theme.accent : Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }
        }

        MouseArea {
            id: compactMa
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
                if (mouse.button === Qt.MiddleButton || mouse.button === Qt.RightButton) {
                    ScratchpadService.stashActiveWindow()
                    return
                }
                if (root.barWindow && typeof root.barWindow.togglePopup === "function")
                    root.barWindow.togglePopup("scratchpad")
            }
        }
    }
}
