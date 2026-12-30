import QtQuick
import QtQuick.Layouts
import Quickshell
import ".."

// ============================================================================
// ScratchpadPopup — випадаюче меню модуля «Кишеня» (Scratchpad).
// Завантажується ліниво у TopBar і знищується через 280 мс після закриття.
// Чесна непрозорість (alpha = 1.0 при 1.00), Sentence case, 1px роздільники,
// жодних фонових таймерів чи анімацій у закритому стані.
// ============================================================================
PopupWindow {
    id: pop

    implicitWidth: DisplayScaleService.clampPopupWidth(screen, 320)
    implicitHeight: DisplayScaleService.clampPopupHeight(screen, Math.min(520, contentCol.implicitHeight + 28))

    visible: false
    grabFocus: !Config.screenshotMode
    color: "transparent"

    readonly property color solidBg: Qt.rgba(
        Theme.cfgBg.r,
        Theme.cfgBg.g,
        Theme.cfgBg.b,
        Config.themeOpacity >= 0.999 ? 1.0 : Math.max(0.86, Config.themeOpacity)
    )

    readonly property var slotsModel: Config.scratchpadSlots || []
    readonly property var stashedModel: ScratchpadService.stashedClients || []

    onVisibleChanged: {
        if (visible) {
            ScratchpadService.refreshNow()
        }
    }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: Theme.radiusLg
        color: pop.solidBg
        border.width: 1
        border.color: Theme.softBorder
        clip: true

        opacity: pop.visible ? 1 : 0
        scale: pop.visible ? 1 : 0.97
        transformOrigin: PanelController.barEdge === "bottom" ? Item.Bottom
            : (PanelController.barEdge === "left" ? Item.Left
                : (PanelController.barEdge === "right" ? Item.Right : Item.Top))
        transform: Translate {
            x: pop.visible ? 0 : (PanelController.popupDirection === "right" ? -10 : (PanelController.popupDirection === "left" ? 10 : 0))
            y: pop.visible ? 0 : (PanelController.popupDirection === "down" ? -10 : (PanelController.popupDirection === "up" ? 10 : 0))
            Behavior on x { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
            Behavior on y { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
        }
        Behavior on opacity { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
        Behavior on scale { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }

        ColumnLayout {
            id: contentCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 10

            // ---- Шапка: Кишеня + кнопка «+ Сховати вікно» ----
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: I18n.t("scratchpad.title")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                    Layout.fillWidth: true
                }

                Rectangle {
                    Layout.preferredHeight: 26
                    Layout.preferredWidth: stashRow.implicitWidth + 14
                    radius: 8
                    color: stashMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05)
                    border.width: 1
                    border.color: stashMa.containsMouse ? Theme.accent : Theme.softBorder

                    Row {
                        id: stashRow
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+"
                            color: stashMa.containsMouse ? Theme.accent : Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            font.bold: true
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.t("scratchpad.stash_active")
                            color: stashMa.containsMouse ? Theme.accent : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: stashMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ScratchpadService.stashActiveWindow()
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.softBorder
                opacity: 0.7
            }

            // ---- Блок 1: Швидкі слоти ----
            Text {
                text: I18n.t("scratchpad.quick_slots")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.Medium
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                Repeater {
                    model: pop.slotsModel

                    delegate: Rectangle {
                        id: slotRow
                        required property var modelData
                        required property int index

                        readonly property string slotId: String(modelData.id || "")
                        readonly property bool isOpen: ScratchpadService.revision >= 0 && ScratchpadService.isSlotOpen(slotId)
                        readonly property bool isRunning: ScratchpadService.revision >= 0 && ScratchpadService.isSlotRunning(slotId)

                        visible: modelData.enabled !== false
                        Layout.fillWidth: true
                        Layout.preferredHeight: visible ? 38 : 0
                        radius: 8
                        color: isOpen
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                            : (slotRowMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.055)
                                : "transparent")

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 10

                            Text {
                                text: String(slotRow.modelData.icon || "󰏤")
                                color: slotRow.isOpen
                                    ? Theme.accent
                                    : (slotRow.isRunning ? Theme.text : Theme.textSub)
                                font.family: Theme.fontMono
                                font.pixelSize: 15
                                Layout.preferredWidth: 20
                                horizontalAlignment: Text.AlignHCenter
                            }

                            Text {
                                Layout.fillWidth: true
                                text: String(slotRow.modelData.label || slotRow.slotId)
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: slotRow.isOpen ? Font.DemiBold : Font.Normal
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                visible: slotRow.isRunning || slotRow.isOpen
                                width: 6
                                height: 6
                                radius: 3
                                color: slotRow.isOpen ? Theme.accent : Theme.accentGreen
                            }

                            Text {
                                text: slotRow.isOpen
                                    ? I18n.t("scratchpad.status_open")
                                    : (slotRow.isRunning ? I18n.t("scratchpad.status_running") : "")
                                color: slotRow.isOpen ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                            }
                        }

                        Rectangle {
                            visible: slotRow.index < pop.slotsModel.length - 1
                            anchors.left: parent.left
                            anchors.leftMargin: 36
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.softBorder
                            opacity: 0.45
                        }

                        MouseArea {
                            id: slotRowMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ScratchpadService.toggleSlot(slotRow.modelData)
                                pop.visible = false
                            }
                        }
                    }
                }
            }

            // ---- Блок 2: Сховані вікна (special:stash та інші special:*) ----
            Rectangle {
                visible: pop.stashedModel.length > 0
                Layout.fillWidth: true
                height: 1
                color: Theme.softBorder
                opacity: 0.7
            }

            RowLayout {
                visible: pop.stashedModel.length > 0
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: I18n.t("scratchpad.stashed_windows")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    Layout.fillWidth: true
                }

                Text {
                    text: String(pop.stashedModel.length)
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                }
            }

            ColumnLayout {
                visible: pop.stashedModel.length > 0
                Layout.fillWidth: true
                spacing: 0

                Repeater {
                    model: pop.stashedModel

                    delegate: Rectangle {
                        id: winRow
                        required property var modelData
                        required property int index

                        readonly property bool isOpen: ScratchpadService.activeSpecial === String(modelData.specialName || "")

                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        radius: 8
                        color: isOpen
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                            : (winRowMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.055)
                                : "transparent")

                        MouseArea {
                            id: winRowMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ScratchpadService.toggleSpecial(winRow.modelData.specialName)
                                pop.visible = false
                            }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 6
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: String(winRow.modelData.title || winRow.modelData.className || "Window")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: winRow.isOpen ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (winRow.modelData.className ? (winRow.modelData.className + " · ") : "")
                                        + "special:" + String(winRow.modelData.specialName || "stash")
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }

                            // Повернути на поточний робочий стіл
                            Rectangle {
                                Layout.preferredWidth: 26
                                Layout.preferredHeight: 26
                                radius: 6
                                color: restoreMa.containsMouse
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                    : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰁝"
                                    color: restoreMa.containsMouse ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: restoreMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        mouse.accepted = true
                                        ScratchpadService.unstashWindow(winRow.modelData.address)
                                        pop.visible = false
                                    }
                                }
                            }

                            // Закрити вікно
                            Rectangle {
                                Layout.preferredWidth: 26
                                Layout.preferredHeight: 26
                                radius: 6
                                color: closeMa.containsMouse
                                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.18)
                                    : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅖"
                                    color: closeMa.containsMouse ? Theme.accentRed : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: closeMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        mouse.accepted = true
                                        ScratchpadService.closeWindow(winRow.modelData.address)
                                    }
                                }
                            }
                        }

                        Rectangle {
                            visible: winRow.index < pop.stashedModel.length - 1
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.softBorder
                            opacity: 0.45
                        }
                    }
                }
            }

            // М'яка підказка, якщо бінарник слота не знайдено
            Text {
                visible: ScratchpadService.lastNotice !== ""
                Layout.fillWidth: true
                text: ScratchpadService.lastNotice
                color: Theme.accentYellow
                font.family: Theme.fontUi
                font.pixelSize: 11
                wrapMode: Text.WordWrap
            }
        }
    }
}
