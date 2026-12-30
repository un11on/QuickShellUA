import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import "."

// ============================================================================
// UpdatesPopup — компактний список системних оновлень (відкривається кліком
// «Переглянути» із Smart Capsule). Ліниво завантажується лише коли відкритий.
// ============================================================================
ShellOverlayWindow {
    id: root

    overlayOpen: UpdateMonitorService.popupOpen
    visible: UpdateMonitorService.popupOpen
    exclusiveFocus: true
    onRequestClose: UpdateMonitorService.closePopup()

    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    anchors { top: true; bottom: true; left: true; right: true }

    property bool copied: false
    Timer {
        id: copyTimer
        interval: 1500
        repeat: false
        onTriggered: root.copied = false
    }

    MouseArea {
        anchors.fill: parent
        onClicked: UpdateMonitorService.closePopup()
    }

    Rectangle {
        id: card
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.horizontalCenterOffset: Math.round((PanelController.barClearanceLeft - PanelController.barClearanceRight) / 2)
        anchors.verticalCenterOffset: Math.round((PanelController.barClearanceTop - PanelController.barClearanceBottom) / 2)
        width: DisplayScaleService.clampPopupWidth(root.screen, 440)
        height: DisplayScaleService.clampPopupHeight(root.screen, Math.min(480, 146 + UpdateMonitorService.count * 30))
        radius: Theme.radiusLg
        color: Theme.glassPopupSolid
        border.width: Theme.hairline
        border.color: Theme.softBorder
        clip: true

        MouseArea { anchors.fill: parent }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "󰚰"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 16
                    renderType: Theme.textRenderType
                }

                Text {
                    Layout.fillWidth: true
                    text: I18n.t("updates.popup_title", { count: UpdateMonitorService.count })
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: DisplayScaleService.fontSize(13, root.screen)
                    font.bold: true
                    renderType: Theme.textRenderType
                    elide: Text.ElideRight
                }

                Rectangle {
                    implicitWidth: 26; implicitHeight: 26; radius: 8
                    color: closeMa.containsMouse ? Theme.glassBgHover : "transparent"
                    Text { anchors.centerIn: parent; text: "✕"; color: Theme.textMuted; font.pixelSize: 12 }
                    MouseArea {
                        id: closeMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: UpdateMonitorService.closePopup()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: Theme.hairline
                color: Theme.softBorder
            }

            // Package list
            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 2
                model: UpdateMonitorService.packages

                delegate: Rectangle {
                    id: pkgRow
                    required property var modelData
                    width: ListView.view.width
                    height: 28
                    radius: 6
                    color: index % 2 === 0 ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.025) : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: String(pkgRow.modelData.name || "")
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: DisplayScaleService.fontSize(11, root.screen)
                            renderType: Theme.textRenderType
                            elide: Text.ElideRight
                        }

                        Text {
                            text: (pkgRow.modelData.oldVer ? (pkgRow.modelData.oldVer + " → ") : "") + String(pkgRow.modelData.newVer || "")
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: DisplayScaleService.fontSize(10, root.screen)
                            renderType: Theme.textRenderType
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: Theme.hairline
                color: Theme.softBorder
            }

            // Action bar
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    visible: Paths.immutable
                    Layout.fillWidth: true
                    text: I18n.t("updates.immutable_hint")
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    renderType: Theme.textRenderType
                }

                Rectangle {
                    visible: !Paths.immutable
                    implicitWidth: upgTxt.implicitWidth + 20
                    height: 30
                    radius: Theme.radiusSm
                    color: upgMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                        : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                    border.width: Theme.hairline
                    border.color: Theme.accent
                    Text {
                        id: upgTxt
                        anchors.centerIn: parent
                        text: I18n.t("updates.run_terminal")
                        color: Theme.accent
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.bold: true
                        renderType: Theme.textRenderType
                    }
                    MouseArea {
                        id: upgMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: UpdateMonitorService.runUpgradeInTerminal()
                    }
                }

                Rectangle {
                    visible: !Paths.immutable
                    implicitWidth: cpTxt.implicitWidth + 16
                    height: 30
                    radius: Theme.radiusSm
                    color: cpMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                    border.width: Theme.hairline
                    border.color: Theme.softBorder
                    Text {
                        id: cpTxt
                        anchors.centerIn: parent
                        text: root.copied ? I18n.t("sidepanel.notes.copied") : I18n.t("updates.copy_cmd")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        renderType: Theme.textRenderType
                    }
                    MouseArea {
                        id: cpMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            UpdateMonitorService.copyUpgradeCommand()
                            root.copied = true
                            copyTimer.restart()
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: disTxt.implicitWidth + 16
                    height: 30
                    radius: Theme.radiusSm
                    color: disMa.containsMouse ? Theme.glassBgHover : "transparent"
                    border.width: Theme.hairline
                    border.color: Theme.softBorder
                    Text {
                        id: disTxt
                        anchors.centerIn: parent
                        text: I18n.t("updates.dismiss_action")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        renderType: Theme.textRenderType
                    }
                    MouseArea {
                        id: disMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: UpdateMonitorService.dismissUpdates()
                    }
                }
            }
        }
    }
}
