import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import ".."
import "../WifiQrUtil.js" as WifiQrUtil

// QrTab — compact QR generator tab for SidePanel.
// Sources: clipboard, plain text, or current Wi-Fi (SSID + PSK via nmcli).
// The Wi-Fi password is never shown in plain text here; the field stays blank
// in Wi-Fi mode and the QR card renders black-on-white for reliable scanning.
Item {
    id: tab

    property string activeMode: "qr" // "qr" | "codec" | "gen" | "regex" | "net"
    property string qrText: ""
    property bool wifiMode: false
    property string wifiSsid: ""
    property string statusKey: ""
    property bool _syncingField: false
    property bool _hasWifiPayload: false
    property string wifiPayload: ""

    readonly property string statusMessage: {
        if (tab.statusKey.length > 0)
            return I18n.t(tab.statusKey, { ssid: tab.wifiSsid })
        if (tab.wifiMode && tab.wifiSsid.length > 0)
            return I18n.t("sidepanel.qr.wifi_loaded", { ssid: tab.wifiSsid })
        return ""
    }

    Component.onDestruction: wifiFetcher.reset()

    WifiQrFetcher {
        id: wifiFetcher
        onFinished: {
            if (wifiFetcher.errorKey.length > 0) {
                tab.statusKey = wifiFetcher.errorKey
                return
            }
            var connected = String(WifiService.connectedSsid || "")
            var ssid = connected.length > 0 ? connected : wifiFetcher.ssid
            if (ssid.length > 0) {
                tab.wifiSsid = ssid
                tab.wifiPayload = WifiQrUtil.buildWifiPayload(
                    ssid, wifiFetcher.password, wifiFetcher.openNetwork)
                tab.qrText = tab.wifiPayload
                tab.wifiMode = true
                tab.statusKey = ""
                tab._syncingField = true
                inputField.text = ""
                tab._syncingField = false
            } else {
                tab.statusKey = "wifi_qr.err_no_wifi"
            }
            wifiFetcher.reset()
        }
    }

    component SourceBtn: Rectangle {
        id: sb
        property string label: ""
        property string icon: ""
        property bool active: false
        signal clicked()

        Layout.fillWidth: true
        implicitHeight: 30
        radius: Theme.radiusRound
        color: sb.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
            : (sbMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
        border.color: sb.active ? Theme.accent : Theme.softBorder
        border.width: 1

        RowLayout {
            anchors.centerIn: parent
            spacing: 4
            Text {
                text: sb.icon
                color: sb.active ? Theme.accent : Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 12
            }
            Text {
                text: sb.label
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 10
                font.bold: sb.active
                elide: Text.ElideRight
            }
        }

        MouseArea {
            id: sbMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: sb.clicked()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Compact segmented mode bar: QR + offline Dev/Sec Toolbox
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            radius: Theme.radiusSm
            color: Theme.glassCard
            border.width: Theme.hairline
            border.color: Theme.softBorder

            RowLayout {
                anchors.fill: parent
                anchors.margins: 2
                spacing: 2

                Repeater {
                    model: [
                        { id: "qr",    label: "QR" },
                        { id: "codec", label: I18n.t("devtools.tab_codec") },
                        { id: "gen",   label: I18n.t("devtools.tab_gen") },
                        { id: "regex", label: "Regex·Diff" },
                        { id: "net",   label: "chmod·IP" }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool selected: tab.activeMode === modelData.id
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 6
                        color: selected
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : (mMa.containsMouse ? Theme.glassCardHover : "transparent")
                        border.width: selected ? Theme.hairline : 0
                        border.color: Theme.accent

                        Text {
                            anchors.centerIn: parent
                            width: parent.width - 4
                            text: modelData.label
                            color: selected ? Theme.accent : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 9
                            font.weight: selected ? Font.DemiBold : Font.Medium
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: mMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: tab.activeMode = modelData.id
                        }
                    }
                }
            }
        }

        // ---- Existing QR Generator (untouched behavior) ----
        ColumnLayout {
            visible: tab.activeMode === "qr"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 5

            SourceBtn {
                id: clipBtn
                icon: "󰅌"
                label: I18n.t("sidepanel.qr.from_clipboard")
                onClicked: {
                    var clip = String(Quickshell.clipboardText || "")
                    if (clip.length === 0) {
                        tab.statusKey = "sidepanel.qr.clipboard_empty"
                        return
                    }
                    tab.statusKey = ""
                    tab.wifiMode = false
                    tab.wifiSsid = ""
                    inputField.text = clip
                    inputField.forceActiveFocus()
                    inputField.selectAll()
                }
            }

            SourceBtn {
                id: textBtn
                icon: "󰈙"
                label: I18n.t("sidepanel.qr.text")
                active: !tab.wifiMode && inputField.activeFocus
                onClicked: {
                    tab.statusKey = ""
                    inputField.forceActiveFocus()
                }
            }

            SourceBtn {
                id: wifiBtn
                icon: "󰖩"
                label: I18n.t("sidepanel.qr.current_wifi")
                active: tab.wifiMode
                onClicked: {
                    tab.statusKey = "sidepanel.qr.wifi_loading"
                    wifiFetcher.fetch()
                }
            }
        }

        TextField {
            id: inputField
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            leftPadding: 10
            rightPadding: 10
            color: Theme.text
            placeholderTextColor: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 11
            selectByMouse: true
            clip: true
            placeholderText: tab.wifiMode && tab.wifiSsid.length > 0
                ? I18n.t("sidepanel.qr.wifi_placeholder", { ssid: tab.wifiSsid })
                : I18n.t("sidepanel.qr.placeholder")
            background: Rectangle {
                radius: Theme.radiusSm
                color: Theme.glassCard
                border.color: inputField.activeFocus ? Theme.accent : Theme.softBorder
                border.width: 1
            }
            onTextChanged: {
                if (tab._syncingField)
                    return
                tab.wifiMode = false
                tab.statusKey = ""
                tab.qrText = text
            }
        }

        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: tab.statusMessage
            color: tab.statusKey.length > 0 && tab.statusKey.indexOf(".err_") >= 0
                ? Theme.accentRed : Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 10
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 2
            implicitWidth: 238
            implicitHeight: 238
            radius: 14
            color: "#ffffff"
            border.color: Theme.softBorder
            border.width: 1

            QrCodeView {
                anchors.fill: parent
                anchors.margins: 8
                text: tab.qrText
                foregroundColor: "#000000"
                backgroundColor: "#ffffff"
                moduleRadius: 0.16
                quietZone: 3
                errorCorrection: 1
                visible: tab.qrText.length > 0
            }

            Text {
                anchors.centerIn: parent
                width: parent.width - 36
                visible: tab.qrText.length === 0
                text: I18n.t("sidepanel.qr.empty")
                color: "#4a4a4a"
                font.family: Theme.fontUi
                font.pixelSize: 11
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
            }
        }

        Item { Layout.fillHeight: true }
        }

        // ---- Offline Dev/Sec Toolbox (loaded lazily only when selected) ----
        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            active: tab.activeMode !== "qr"
            visible: active
            source: Qt.resolvedUrl("DevToolbox.qml")
            onLoaded: {
                if (item)
                    item.mode = Qt.binding(function() { return tab.activeMode })
            }
        }
    }
}
