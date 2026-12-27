import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Polkit
import "."

// ============================================================================
// PolkitPrompt — нативний системний Polkit-агент QuickShellUA (Quickshell 0.3.2).
// Реєструється один раз у shell.qml; перехоплює pkexec-запити (пакети, система)
// без саморобного sudo-пароля.
// ============================================================================
Scope {
    id: polkitRoot

    readonly property bool isRegistered: agent.isRegistered
    readonly property bool isActive: agent.isActive
    readonly property var currentFlow: agent.flow

    PolkitAgent {
        id: agent
        onAuthenticationRequestStarted: {
            pwField.text = ""
            Qt.callLater(function() { pwField.forceActiveFocus() })
        }
    }

    PanelWindow {
        id: authWin
        visible: agent.isActive && agent.flow !== null
        color: "transparent"
        screen: PanelController.panelScreen
            ? PanelController.panelScreen
            : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

        anchors {
            top: true
            left: true
            right: true
            bottom: true
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-polkit"
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: authWin.visible
            ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.48)

            MouseArea {
                anchors.fill: parent
                onClicked: {
                    if (agent.flow)
                        agent.flow.cancelAuthenticationRequest()
                }
            }
        }

        Rectangle {
            id: card
            anchors.centerIn: parent
            width: Math.min(440, parent.width - 48)
            implicitHeight: col.implicitHeight + 40
            radius: 18
            color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.96)
            border.width: 1
            border.color: Theme.glassBorder

            MouseArea { anchors.fill: parent }

            ColumnLayout {
                id: col
                anchors.fill: parent
                anchors.margins: 20
                spacing: 14

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    Rectangle {
                        width: 36; height: 36; radius: 10
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                        border.width: 1
                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.4)
                        Text {
                            anchors.centerIn: parent
                            text: "󰌾"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 16
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            text: I18n.t("polkit.title")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }
                        Text {
                            Layout.fillWidth: true
                            text: agent.flow && agent.flow.message ? String(agent.flow.message) : I18n.t("polkit.default_message")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                Text {
                    visible: agent.flow && String(agent.flow.supplementaryMessage || "").length > 0
                    Layout.fillWidth: true
                    text: agent.flow ? String(agent.flow.supplementaryMessage || "") : ""
                    color: (agent.flow && agent.flow.supplementaryIsError) ? Theme.accentRed : Theme.textSub
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 38
                    radius: 10
                    color: Qt.rgba(Theme.glassPopupSolid.r, Theme.glassPopupSolid.g, Theme.glassPopupSolid.b, 0.72)
                    border.width: 1
                    border.color: pwField.activeFocus ? Theme.accent : Theme.softBorder

                    TextInput {
                        id: pwField
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        echoMode: (agent.flow && agent.flow.responseVisible) ? TextInput.Normal : TextInput.Password
                        enabled: !!(agent.flow && agent.flow.isResponseRequired)
                        onAccepted: {
                            if (agent.flow && agent.flow.isResponseRequired) {
                                agent.flow.submit(pwField.text)
                                pwField.text = ""
                            }
                        }
                        Keys.onEscapePressed: {
                            if (agent.flow)
                                agent.flow.cancelAuthenticationRequest()
                        }
                    }

                    Text {
                        visible: pwField.text.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        text: (agent.flow && agent.flow.inputPrompt)
                            ? String(agent.flow.inputPrompt)
                            : I18n.t("polkit.password_placeholder")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 12
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Item { Layout.fillWidth: true }

                    Rectangle {
                        height: 34; width: cancelLbl.implicitWidth + 24; radius: 10
                        color: cancelMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.1) : "transparent"
                        border.width: 1; border.color: Theme.softBorder
                        Text {
                            id: cancelLbl
                            anchors.centerIn: parent
                            text: I18n.t("polkit.cancel")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: cancelMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (agent.flow)
                                    agent.flow.cancelAuthenticationRequest()
                            }
                        }
                    }

                    Rectangle {
                        height: 34; width: okLbl.implicitWidth + 28; radius: 10
                        color: okMa.containsMouse ? Theme.accentHover : Theme.accent
                        Text {
                            id: okLbl
                            anchors.centerIn: parent
                            text: I18n.t("polkit.authenticate")
                            color: Theme.textDark
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: okMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (agent.flow && agent.flow.isResponseRequired) {
                                    agent.flow.submit(pwField.text)
                                    pwField.text = ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
