import QtQuick 2.15
import QtQuick.Layouts 1.15
import "../.."
import "../../widgets"

Item {
    id: root

    property string sizeKey: "normal"

    readonly property bool compact: sizeKey === "compact"
    readonly property string connectionType: NetworkService.connectionType || "disconnected"
    readonly property bool connected: connectionType !== "disconnected"
    readonly property string interfaceName: NetworkService.activeInterface || ""
    readonly property string ssid: WifiService.connectedSsid || ""
    readonly property string primaryTitle: {
        if (!connected) return I18n.t("dashboard.network_disconnected")
        if (connectionType === "wifi" && ssid.length > 0) return ssid
        if (interfaceName.length > 0) return interfaceName
        return I18n.t("dashboard.network_no_interface")
    }
    readonly property string secondaryTitle: {
        if (connectionType === "wifi") return I18n.t("dashboard.network_wifi")
        if (connectionType === "ethernet") return I18n.t("dashboard.network_ethernet")
        if (connectionType === "vpn") return "VPN"
        if (connectionType === "other") return interfaceName
        return interfaceName
    }

    function connectionIcon() {
        if (connectionType === "wifi") return "󰤨"
        if (connectionType === "ethernet") return "󰈀"
        if (connectionType === "vpn") return "󰦝"
        return "󰤭"
    }

    Component.onCompleted: NetworkService.acquire()
    Component.onDestruction: NetworkService.release()

    ColumnLayout {
        anchors.fill: parent
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                radius: 9
                color: Qt.rgba(Theme.accentSapphire.r, Theme.accentSapphire.g, Theme.accentSapphire.b, 0.12)

                Text {
                    anchors.centerIn: parent
                    text: root.connectionIcon()
                    color: root.connected ? Theme.accentSapphire : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 16
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                Text {
                    Layout.fillWidth: true
                    text: root.primaryTitle
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                    font.bold: true
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
                Text {
                    Layout.fillWidth: true
                    text: root.secondaryTitle
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            Rectangle {
                visible: NetworkService.vpnActive && root.connectionType !== "vpn"
                implicitWidth: vpnText.implicitWidth + 12
                implicitHeight: 18
                radius: 9
                color: Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.14)

                Text {
                    id: vpnText
                    anchors.centerIn: parent
                    text: "VPN"
                    color: Theme.accentGreen
                    font.family: Theme.fontMono
                    font.pixelSize: 8
                    font.bold: true
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    text: "↓ " + I18n.t("dashboard.network_download")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
                Text {
                    text: NetworkService.formatSpeed(NetworkService.downloadSpeed)
                    color: Theme.accentGreen
                    font.family: Theme.fontMono
                    font.pixelSize: root.compact ? 11 : 12
                    font.bold: true
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    text: "↑ " + I18n.t("dashboard.network_upload")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
                Text {
                    text: NetworkService.formatSpeed(NetworkService.uploadSpeed)
                    color: Theme.accentPeach
                    font.family: Theme.fontMono
                    font.pixelSize: root.compact ? 11 : 12
                    font.bold: true
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }
        }

        Item { Layout.fillHeight: true }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.glassBorder
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Text {
                text: I18n.t("dashboard.network_ip")
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
            }
            Text {
                Layout.fillWidth: true
                text: NetworkService.ipAddress || "—"
                color: Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 10
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideMiddle
            }
        }
    }
}
