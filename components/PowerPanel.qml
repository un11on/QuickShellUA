import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell.Io
import "."

Item {
    id: root
    required property bool popupVisible
    required property bool upwards
    property bool expanded: false
    property string confirmation: ""
    property string errorKey: ""
    property var errorParams: ({})
    property string errorRaw: ""
    readonly property string errorText: root.errorKey !== ""
        ? I18n.t(root.errorKey, root.errorParams) : root.errorRaw
    property string statusError: ""
    property bool statusKnown: false
    property bool scheduled: false
    property double deadline: 0
    property double now: Date.now()
    readonly property var actions: [
        { cmd: "suspend", label: I18n.t("powerpanel.sleep"), icon: "󰤄" },
        { cmd: "poweroff", label: I18n.t("powerpanel.shut_down"), icon: "󰐥" },
        { cmd: "reboot", label: I18n.t("powerpanel.restart"), icon: "󰜉" }
    ]
    property string selected: "poweroff"
    property string scheduledAction: ""
    readonly property string scheduledLabel: {
        if (root.scheduledAction === "")
            return ""
        for (var i = 0; i < root.actions.length; ++i) {
            if (root.actions[i].cmd === root.scheduledAction)
                return String(root.actions[i].label || "")
        }
        return ""
    }
    readonly property string unit: "quickshell-power-panel"
    readonly property int secondsLeft: Math.max(0, Math.ceil((deadline - now) / 1000))
    readonly property int delayMinutes: hours.value * 60 + minutes.value

    // The popup window must not be resized on every animation frame: Wayland
    // repositions an xdg_popup whenever its implicit size changes. Reserve the
    // final height once, animate only decorative properties inside it, and
    // release the space after the close animation has finished.
    property real reveal: 0
    property bool reserving: false
    property bool animating: false
    implicitHeight: trigger.height + (reserving ? card.height + 4 : 0)
    clip: true

    NumberAnimation {
        id: revealAnim
        target: root
        property: "reveal"
        duration: Theme.animNormal
        easing.type: Theme.easingStandard
        onStarted: root.animating = true
        onFinished: {
            root.animating = false
            if (!root.expanded)
                root.reserving = false
        }
    }

    onPopupVisibleChanged: if (!popupVisible) {
        openDelay.stop()
        closeDelay.stop()
        revealAnim.stop()
        animating = false
        reserving = false
        reveal = 0
        expanded = false
    }
    onExpandedChanged: {
        confirmation = ""
        if (!popupVisible) {
            revealAnim.stop()
            animating = false
            reserving = false
            reveal = 0
            return
        }
        if (expanded) {
            reserving = true
            revealAnim.to = 1
            revealAnim.restart()
            statusKnown = false
            refresh()
        } else {
            revealAnim.to = 0
            revealAnim.restart()
        }
    }
    HoverHandler {
        id: hover
        onHoveredChanged: {
            if (hovered) {
                closeDelay.stop()
                if (!root.expanded && root.popupVisible) openDelay.restart()
            } else {
                openDelay.stop()
                if (root.expanded) closeDelay.restart()
            }
        }
    }
    Timer { id: openDelay; interval: 180; onTriggered: root.expanded = root.popupVisible && hover.hovered }
    Timer { id: closeDelay; interval: 350; onTriggered: if (!hover.hovered) root.expanded = false }

    function refresh() {
        now = Date.now()
        if (!query.running && !operation.running) query.running = true
    }
    function clearError() {
        root.errorKey = ""
        root.errorParams = ({})
        root.errorRaw = ""
    }
    function setErrorKey(key, params) {
        root.errorKey = String(key || "")
        root.errorParams = params && typeof params === "object" ? params : ({})
        root.errorRaw = ""
    }
    function setErrorRaw(text) {
        root.errorKey = ""
        root.errorParams = ({})
        root.errorRaw = String(text || "")
    }
    function run(args) {
        if (operation.running) return
        confirmation = ""
        root.clearError()
        operation.exec(args)
    }
    Timer {
        interval: 1000; repeat: true; running: root.popupVisible && root.expanded
        onTriggered: {
            root.now = Date.now()
            if (++ticks >= 5 || (root.scheduled && root.secondsLeft === 0)) {
                ticks = 0
                root.refresh()
            }
        }
        property int ticks: 0
    }
    Process {
        id: query
        command: ["systemctl", "--user", "list-timers", "--all", "--output=json", root.unit + ".timer"]
        stdout: StdioCollector { id: result }
        stderr: StdioCollector { id: queryError }
        onExited: (code) => {
            try {
                if (code !== 0) throw Error(queryError.text.trim() || "systemctl: " + code)
                const timers = JSON.parse(result.text)
                root.scheduled = timers.some(t => t.unit === root.unit + ".timer")
                if (root.scheduled && !root.scheduledLabel && !details.running) details.running = true
                if (!root.scheduled) root.scheduledAction = ""
                root.deadline = root.scheduled ? Number(timers[0].next) / 1000 : 0
                root.statusKnown = true
                root.statusError = ""
            } catch (e) {
                root.statusKnown = false
                root.statusError = String(e)
            }
        }
    }
    Process {
        id: details
        command: ["systemctl", "--user", "show", "--property=ExecStart", "--value", root.unit + ".service"]
        stdout: StdioCollector { id: serviceInfo }
        onExited: (code) => {
            if (code !== 0 || !root.scheduled) return
            const match = /argv\[\]=[^;]*\s(suspend|poweroff|reboot)\s*;/.exec(serviceInfo.text)
            if (match) root.scheduledAction = match[1]
        }
    }
    Process {
        id: operation
        stderr: StdioCollector { id: opError }
        onExited: (code) => {
            if (code !== 0) {
                var errText = opError.text.trim()
                if (errText.length > 0)
                    root.setErrorRaw(errText)
                else
                    root.setErrorKey("powerpanel.command_error_value", { code: code })
            }
            root.statusKnown = false
            Qt.callLater(root.refresh)
        }
    }

    component Key: Button {
        id: key
        property color tint: Theme.accent
        property bool marked: false
        implicitHeight: 28
        Layout.fillWidth: true
        hoverEnabled: true
        opacity: enabled ? 1 : 0.45
        scale: down ? 0.96 : 1
        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        background: Rectangle {
            radius: Theme.radiusSm
            color: key.down || key.hovered || key.marked ? Qt.alpha(key.tint, (key.down ? 0.22 : 0.12) * Theme.glassOpacity) : Theme.glassPopup
            border.color: key.visualFocus || key.hovered || key.marked ? Qt.alpha(key.tint, 0.65) : Theme.glassBorder
            Behavior on color { ColorAnimation { duration: Theme.animFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
        }
        contentItem: Text {
            text: key.text; color: key.marked || key.hovered ? key.tint : Theme.textSub; font.pixelSize: 12
            font.family: Theme.fontMono
            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
        }
    }
    component Digits: Text {
        id: digits
        font.family: Theme.fontMono; font.pixelSize: 19; font.bold: true
        color: Theme.text
        onTextChanged: pulse.restart()
        NumberAnimation { id: pulse; target: digits; property: "opacity"; from: 0.68; to: 1; duration: Theme.animFast }
    }
    component TimeField: Rectangle {
        id: field
        required property int maximum
        required property string suffix
        property int value: 0
        Layout.fillWidth: true; Layout.preferredWidth: 1
        implicitHeight: 32; radius: Theme.radiusSm
        color: Theme.glassPopup; border.color: Theme.glassBorder
        RowLayout {
            anchors.fill: parent; anchors.margins: 2; spacing: 2
            Key { Layout.fillWidth: false; implicitWidth: 30; text: "−"; Accessible.name: I18n.t("powerpanel.decrease_value", { name: field.suffix }); enabled: field.value > 0; onClicked: field.value-- }
            Row {
                Layout.alignment: Qt.AlignCenter; spacing: 4
                Digits { text: String(field.value).padStart(2, "0") }
                Text { anchors.verticalCenter: parent.verticalCenter; text: field.suffix; color: Theme.textSub; font.pixelSize: 10 }
            }
            Key { Layout.fillWidth: false; implicitWidth: 30; text: "+"; Accessible.name: I18n.t("powerpanel.increase_value", { name: field.suffix }); enabled: field.value < field.maximum; onClicked: field.value++ }
        }
    }
    Key {
        id: trigger
        width: parent.width; height: 24
        y: root.upwards ? parent.height - height : 0
        text: I18n.t("powerpanel.power_value", {
            arrow: root.expanded !== root.upwards ? "▴" : "▾"
        })
        onClicked: {
            openDelay.stop(); closeDelay.stop()
            root.expanded = !root.expanded
        }
    }
    Rectangle {
        id: card
        radius: Theme.radiusMd; border.color: Theme.glassBorder
        gradient: Gradient {
            GradientStop { position: 0; color: Theme.glassBg }
            GradientStop { position: 1; color: Theme.glassPopupSolid }
        }
        width: parent.width; height: controls.implicitHeight + 16
        y: (root.upwards ? trigger.y - height - 4 : trigger.height + 4)
           + (root.upwards ? 1 : -1) * 4 * (1 - root.reveal)
        visible: root.reveal > 0.001 || root.expanded
        enabled: root.expanded && !operation.running
        opacity: root.reveal
        scale: 0.985 + 0.015 * root.reveal
        transformOrigin: root.upwards ? Item.Bottom : Item.Top

        // Decorative effects live in their own clipped layer: the aura may
        // never extend the card or change the panel geometry.
        Item {
            anchors.fill: parent
            clip: true
            z: 1
            ThemeBorderGlow {
                radius: Theme.radiusMd
                active: root.expanded
            }
        }
        ColumnLayout {
            id: controls
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.margins: 8; spacing: 5
            RowLayout {
                Layout.fillWidth: true; visible: !root.confirmation
                Repeater {
                    model: root.actions
                    delegate: Key {
                        id: tile
                        required property var modelData
                        Layout.preferredWidth: 1; implicitHeight: 36
                        Accessible.name: modelData.label
                        tint: modelData.cmd === "suspend" ? Theme.accentSecondary : (modelData.cmd === "poweroff" ? Theme.accentRed : Theme.accent)
                        contentItem: Text {
                            text: tile.modelData.icon; color: tile.tint; font.family: Theme.fontMono; font.pixelSize: 21
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                        }
                        onClicked: {
                            if (modelData.cmd === "suspend") root.run(["systemctl", "suspend"])
                            else root.confirmation = modelData.cmd
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true; Layout.preferredHeight: 36; visible: !!root.confirmation
                Text { text: root.confirmation === "reboot" ? I18n.t("powerpanel.restart_now") : I18n.t("powerpanel.shut_down_now"); color: Theme.text }
                Key { text: I18n.t("powerpanel.no"); onClicked: root.confirmation = "" }
                Key { text: I18n.t("powerpanel.yes"); onClicked: root.run(["systemctl", root.confirmation]) }
            }
            RowLayout {
                visible: !root.scheduled; Layout.fillWidth: true
                TimeField { id: hours; maximum: 23; suffix: I18n.t("powerpanel.hours") }
                TimeField { id: minutes; maximum: 59; value: 15; suffix: I18n.t("monitorpage.min") }
            }
            RowLayout {
                visible: !root.scheduled; Layout.fillWidth: true
                spacing: 3
                Repeater {
                    model: root.actions
                    delegate: Key {
                        required property var modelData
                        Layout.preferredWidth: 1
                        text: modelData.icon; marked: root.selected === modelData.cmd
                        Accessible.name: I18n.t("powerpanel.timer_value", { action: modelData.label })
                        Accessible.checkable: true; Accessible.checked: marked
                        onClicked: root.selected = modelData.cmd
                    }
                }
            }
                Key {
                    visible: !root.scheduled; marked: true
                    text: I18n.t("powerpanel.start_the_timer"); enabled: root.statusKnown && root.delayMinutes > 0
                    onClicked: root.run(["systemd-run", "--user", "--collect", "--unit=" + root.unit,
                        "--on-active=" + root.delayMinutes + "min", "--timer-property=AccuracySec=1s",
                        "--timer-property=RemainAfterElapse=no",
                        "systemctl", "--no-ask-password", root.selected])
                }
            RowLayout {
                visible: root.scheduled; Layout.fillWidth: true
                Column {
                    Text { text: root.scheduledLabel || I18n.t("powerpanel.power_timer"); color: Theme.accent; font.pixelSize: 11 }
                    Digits { text: [Math.floor(root.secondsLeft / 3600), Math.floor(root.secondsLeft / 60) % 60,
                        root.secondsLeft % 60].map(n => String(n).padStart(2, "0")).join(":")
                    }
                }
                Key { text: I18n.t("powerpanel.cancel_timer"); onClicked: root.run(["systemctl", "--user", "stop", root.unit + ".timer"]) }
            }
            Text {
                Layout.fillWidth: true; visible: !!text; text: root.errorText || root.statusError
                color: Theme.accentRed; font.pixelSize: 11; wrapMode: Text.WrapAnywhere
            }
        }
    }
}
