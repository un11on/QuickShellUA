import QtQuick
import QtQuick.Layouts
import "."
import "WifiQrUtil.js" as WifiQrUtil

// WifiShareCard — compact Wi-Fi QR share card with masked password.
// The password is masked unless the user explicitly taps "Show".
Rectangle {
    id: root

    property string ssid: ""
    property string password: ""
    property bool openNetwork: false
    property bool revealed: false
    property bool busy: false
    property string errorKey: ""

    signal toggleReveal()
    signal closeRequested()

    readonly property string wifiPayload: root.ssid.length > 0
        ? WifiQrUtil.buildWifiPayload(root.ssid, root.password, root.openNetwork) : ""
    readonly property string errorText: root.errorKey.length > 0 ? I18n.t(root.errorKey) : ""
    readonly property bool ready: !root.busy && root.errorKey.length === 0 && root.wifiPayload.length > 0

    width: 320
    height: cardCol.implicitHeight + 28
    radius: Theme.radiusLg
    color: Theme.glassCardActive
    border.color: Theme.solarBorderFocus
    border.width: 1

    // Swallow clicks/scrolls on the card surface so the backdrop does not close it.
    MouseArea {
        anchors.fill: parent
    }

    ColumnLayout {
        id: cardCol
        anchors.fill: parent
        anchors.margins: 14
        spacing: 9

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Text {
                text: "󰐲"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 16
            }
            Text {
                Layout.fillWidth: true
                text: I18n.t("wifi_qr.title")
                color: Theme.solarText
                font.family: Theme.fontUi
                font.pixelSize: 13
                font.bold: true
                elide: Text.ElideRight
            }
            Rectangle {
                implicitWidth: 26
                implicitHeight: 26
                radius: 13
                color: closeMa.containsMouse ? Theme.glassCardHover : "transparent"
                Text {
                    anchors.centerIn: parent
                    text: "✕"
                    color: closeMa.containsMouse ? Theme.accentRed : Theme.solarTextMuted
                    font.pixelSize: 11
                }
                MouseArea {
                    id: closeMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeRequested()
                }
            }
        }

        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 232
            implicitHeight: 232
            radius: 12
            color: "#ffffff"
            border.color: "#d8d8d8"
            border.width: 1

            QrCodeView {
                anchors.fill: parent
                anchors.margins: 6
                text: root.wifiPayload
                foregroundColor: "#000000"
                backgroundColor: "#ffffff"
                moduleRadius: 0.16
                quietZone: 3
                errorCorrection: 1
                visible: root.ready
            }

            Text {
                anchors.centerIn: parent
                width: parent.width - 28
                visible: !root.ready
                text: root.busy ? I18n.t("wifi_qr.loading")
                    : (root.errorText.length > 0 ? root.errorText
                        : I18n.t("wifi_qr.err_no_wifi"))
                color: "#3a3a3a"
                font.family: Theme.fontUi
                font.pixelSize: 11
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
            }
        }

        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignHCenter
            text: root.ssid.length > 0 ? root.ssid : I18n.t("wifi_qr.unknown_network")
            color: Theme.solarText
            font.family: Theme.fontUi
            font.pixelSize: 13
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 34
            radius: Theme.radiusSm
            color: Theme.solarSurface
            border.color: Theme.solarBorder
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 6
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    text: root.busy ? "••••••••"
                        : (root.openNetwork ? I18n.t("wifi_qr.open_network")
                            : (root.revealed ? root.password : "••••••••"))
                    color: Theme.solarText
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }

                Rectangle {
                    visible: root.ready && !root.openNetwork
                    implicitWidth: 82
                    implicitHeight: 24
                    radius: Theme.radiusSm
                    color: revealMa.containsMouse
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                        : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                    border.color: Theme.accent
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        text: root.revealed ? I18n.t("wifi_qr.hide") : I18n.t("wifi_qr.show")
                        color: Theme.solarText
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        font.bold: true
                    }
                    MouseArea {
                        id: revealMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleReveal()
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: root.errorKey.length > 0
            text: root.errorText
            color: Theme.solarError
            font.family: Theme.fontUi
            font.pixelSize: 10
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
        }
    }
}
