import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// ============================================================================
// BluetoothPairDialog — Native BlueZ Agent1 pairing confirmation / PIN / passkey UI.
// ============================================================================
PanelWindow {
    id: root

    property var activeRequest: null
    property int remainingSec: 45

    readonly property bool isOpen: activeRequest !== null
    readonly property string kind: activeRequest ? String(activeRequest.kind || "confirm") : ""
    readonly property bool needsInput: kind === "pin" || kind === "passkey"
    readonly property bool isDisplayOnly: kind === "displayPin" || kind === "displayPasskey"

    visible: isOpen
    color: "transparent"
    exclusiveZone: 0
    WlrLayershell.namespace: "qsua-bt-pair"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: isOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    implicitWidth: 390
    implicitHeight: card.implicitHeight + 24

    function openRequest(req) {
        if (!req || typeof req !== "object")
            return
        activeRequest = req
        remainingSec = 45
        codeInput.text = ""
        countdownTimer.restart()
        if (needsInput)
            codeInput.forceActiveFocus()
        else
            keySink.forceActiveFocus()
    }

    function cancelRequest(reqId) {
        if (!activeRequest)
            return
        if (!reqId || String(activeRequest.requestId || "") === String(reqId)) {
            countdownTimer.stop()
            activeRequest = null
        }
    }

    function submit(accept) {
        if (!activeRequest)
            return
        var req = activeRequest
        countdownTimer.stop()
        activeRequest = null
        if (isDisplayOnly)
            return
        var pinVal = kind === "pin" ? codeInput.text.trim() : null
        var pkVal = kind === "passkey" ? parseInt(codeInput.text.trim(), 10) : null
        CtrlService.btPairReply(req.requestId, accept, pinVal, isNaN(pkVal) ? null : pkVal)
    }

    Connections {
        target: CtrlService
        function onBtPairRequest(req) { root.openRequest(req) }
        function onBtPairCancel(reqId) { root.cancelRequest(reqId) }
    }

    Timer {
        id: countdownTimer
        interval: 1000
        repeat: true
        onTriggered: {
            if (root.remainingSec > 1) {
                root.remainingSec -= 1
            } else {
                root.submit(false)
            }
        }
    }

    Item {
        id: keySink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.submit(false)
        Keys.onReturnPressed: root.submit(true)
        Keys.onEnterPressed: root.submit(true)
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: parent.width - 16
        implicitHeight: contentCol.implicitHeight + 36
        radius: Theme.radiusLg
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.glassBorder

        ColumnLayout {
            id: contentCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 18
            }
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    width: 34
                    height: 34
                    radius: Theme.radiusMd
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                    border.width: 1
                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)

                    Text {
                        anchors.centerIn: parent
                        text: "󰂯"
                        font.family: Theme.fontMono
                        font.pixelSize: 17
                        color: Theme.accent
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        text: I18n.t("btpair.title")
                        font.family: Theme.fontUi
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        color: Theme.text
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }

                    Text {
                        text: root.activeRequest
                            ? (String(root.activeRequest.name || root.activeRequest.address || "") +
                               (root.activeRequest.address && root.activeRequest.name !== root.activeRequest.address
                                   ? " · " + root.activeRequest.address : ""))
                            : ""
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 11
                        color: Theme.textMuted
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }

                Text {
                    text: root.remainingSec + "s"
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    color: Theme.textMuted
                }
            }

            Text {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 12
                color: Theme.textSub
                text: {
                    if (root.kind === "confirm") return I18n.t("btpair.confirm_desc")
                    if (root.kind === "pin") return I18n.t("btpair.enter_pin")
                    if (root.kind === "passkey") return I18n.t("btpair.enter_passkey")
                    if (root.isDisplayOnly) return I18n.t("btpair.display_desc")
                    return I18n.t("btpair.authorize_desc")
                }
            }

            // 6-digit passkey / PIN display box
            Rectangle {
                visible: root.activeRequest !== null && (root.activeRequest.passkey || root.activeRequest.pin) && !root.needsInput
                Layout.fillWidth: true
                implicitHeight: 54
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                Text {
                    anchors.centerIn: parent
                    text: root.activeRequest ? String(root.activeRequest.passkey || root.activeRequest.pin || "") : ""
                    font.family: Theme.fontMono
                    font.pixelSize: 26
                    font.weight: Font.Bold
                    font.letterSpacing: 6
                    color: Theme.accent
                }
            }

            // Input box for RequestPinCode / RequestPasskey
            Rectangle {
                visible: root.needsInput
                Layout.fillWidth: true
                implicitHeight: 40
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: codeInput.activeFocus ? Theme.accent : Theme.softBorder

                TextInput {
                    id: codeInput
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: Theme.fontMono
                    font.pixelSize: 16
                    color: Theme.text
                    selectionColor: Theme.accent
                    Keys.onReturnPressed: root.submit(true)
                    Keys.onEnterPressed: root.submit(true)
                    Keys.onEscapePressed: root.submit(false)
                }
            }

            // Timeout progress bar
            Rectangle {
                Layout.fillWidth: true
                height: 3
                radius: 2
                color: Theme.softBorder

                Rectangle {
                    height: parent.height
                    radius: 2
                    width: parent.width * Math.max(0, Math.min(1, root.remainingSec / 45.0))
                    color: Theme.accent
                    Behavior on width { NumberAnimation { duration: 950 } }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                StudioButton {
                    visible: !root.isDisplayOnly
                    label: I18n.t("btpair.reject")
                    onClicked: root.submit(false)
                }

                StudioButton {
                    label: root.isDisplayOnly ? I18n.t("btpair.close") : I18n.t("btpair.accept")
                    primary: true
                    onClicked: root.submit(true)
                }
            }
        }
    }
}
