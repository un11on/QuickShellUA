import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell.Io
import "."

// ============================================================================
// PowerPanel — вкладка «Живлення / Power» у DashboardMenu (Control Center).
//
// Верхній блок: миттєві дії (Сон, Вимкнення, Перезапуск) із підтвердженням
// для критичних дій.
// Нижній блок: таймер відкладеної дії через systemd-run --user із вибором
// годин/хвилин, дії, запуском/скасуванням і зворотним відліком.
// ============================================================================
Item {
    id: root
    required property bool active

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
        { cmd: "suspend",  label: I18n.t("powerpanel.sleep"),     icon: "󰤄" },
        { cmd: "poweroff", label: I18n.t("powerpanel.shut_down"), icon: "󰐥" },
        { cmd: "reboot",   label: I18n.t("powerpanel.restart"),   icon: "󰜉" }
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

    onActiveChanged: {
        confirmation = ""
        if (active) {
            statusKnown = false
            refresh()
        }
    }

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
        interval: 1000
        repeat: true
        running: root.active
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
        implicitHeight: 30
        Layout.fillWidth: true
        hoverEnabled: true
        opacity: enabled ? 1 : 0.45
        scale: down ? 0.96 : 1
        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        background: Rectangle {
            radius: Theme.radiusSm
            color: key.down || key.hovered || key.marked
                ? Qt.alpha(key.tint, (key.down ? 0.24 : 0.14) * Theme.glassOpacity)
                : Theme.glassPopup
            border.color: key.visualFocus || key.hovered || key.marked
                ? Qt.alpha(key.tint, 0.65)
                : Theme.glassBorder
            border.width: 1
            Behavior on color { ColorAnimation { duration: Theme.animFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
        }
        contentItem: Text {
            text: key.text
            color: key.marked || key.hovered ? key.tint : Theme.textSub
            font.pixelSize: 12
            font.family: Theme.fontUi
            font.bold: key.marked
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
    }

    component Digits: Text {
        id: digits
        font.family: Theme.fontMono
        font.pixelSize: 18
        font.bold: true
        color: Theme.text
        onTextChanged: pulse.restart()
        NumberAnimation { id: pulse; target: digits; property: "opacity"; from: 0.68; to: 1; duration: Theme.animFast }
    }

    component TimeField: Rectangle {
        id: field
        required property int maximum
        required property string suffix
        property int value: 0
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: 34
        radius: Theme.radiusSm
        color: Theme.glassPopup
        border.color: Theme.glassBorder
        border.width: 1

        RowLayout {
            anchors.fill: parent
            anchors.margins: 2
            spacing: 4

            Key {
                Layout.fillWidth: false
                implicitWidth: 30
                implicitHeight: 28
                text: "−"
                Accessible.name: I18n.t("powerpanel.decrease_value", { name: field.suffix })
                enabled: field.value > 0
                onClicked: field.value--
            }

            Row {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignCenter
                spacing: 4

                Digits {
                    text: String(field.value).padStart(2, "0")
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: field.suffix
                    color: Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 11
                }
            }

            Key {
                Layout.fillWidth: false
                implicitWidth: 30
                implicitHeight: 28
                text: "+"
                Accessible.name: I18n.t("powerpanel.increase_value", { name: field.suffix })
                enabled: field.value < field.maximum
                onClicked: field.value++
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8
        enabled: !operation.running

        // ---------- Верхній блок: миттєві дії ----------
        Card {
            Layout.fillWidth: true
            implicitHeight: instantCol.implicitHeight + 18
            radius: Theme.radiusLg

            ColumnLayout {
                id: instantCol
                anchors.fill: parent
                anchors.margins: 9
                spacing: 7

                Text {
                    text: I18n.t("powerpanel.instant_actions")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    font.bold: true
                    font.letterSpacing: 0.6
                    Layout.fillWidth: true
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    visible: !root.confirmation

                    Repeater {
                        model: root.actions
                        delegate: Key {
                            id: tile
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            implicitHeight: 54
                            Accessible.name: modelData.label
                            tint: modelData.cmd === "suspend"
                                ? Theme.accentSecondary
                                : (modelData.cmd === "poweroff" ? Theme.accentRed : Theme.accent)

                            contentItem: ColumnLayout {
                                spacing: 2
                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: tile.modelData.icon
                                    color: tile.tint
                                    font.family: Theme.fontMono
                                    font.pixelSize: 20
                                }
                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: tile.modelData.label
                                    color: tile.hovered ? tile.tint : Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                            }

                            onClicked: {
                                if (modelData.cmd === "suspend")
                                    root.run(["systemctl", "suspend"])
                                else
                                    root.confirmation = modelData.cmd
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 54
                    spacing: 8
                    visible: !!root.confirmation

                    Text {
                        Layout.fillWidth: true
                        text: root.confirmation === "reboot"
                            ? I18n.t("powerpanel.restart_now")
                            : I18n.t("powerpanel.shut_down_now")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 12
                        font.bold: true
                        elide: Text.ElideRight
                    }

                    Key {
                        Layout.fillWidth: false
                        implicitWidth: 74
                        implicitHeight: 34
                        text: I18n.t("powerpanel.no")
                        onClicked: root.confirmation = ""
                    }

                    Key {
                        Layout.fillWidth: false
                        implicitWidth: 74
                        implicitHeight: 34
                        tint: root.confirmation === "poweroff" ? Theme.accentRed : Theme.accent
                        marked: true
                        text: I18n.t("powerpanel.yes")
                        onClicked: root.run(["systemctl", root.confirmation])
                    }
                }
            }
        }

        // ---------- Нижній блок: таймер відкладеної дії ----------
        Card {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusLg

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 9
                spacing: 7

                Text {
                    text: I18n.t("powerpanel.power_timer")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    font.bold: true
                    font.letterSpacing: 0.6
                    Layout.fillWidth: true
                }

                // Налаштування таймера (коли не активний)
                ColumnLayout {
                    visible: !root.scheduled
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 7

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        TimeField { id: hours; maximum: 23; suffix: I18n.t("powerpanel.hours") }
                        TimeField { id: minutes; maximum: 59; value: 15; suffix: I18n.t("monitorpage.min") }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: root.actions
                            delegate: Key {
                                id: actBtn
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                implicitHeight: 30
                                marked: root.selected === modelData.cmd
                                tint: modelData.cmd === "suspend"
                                    ? Theme.accentSecondary
                                    : (modelData.cmd === "poweroff" ? Theme.accentRed : Theme.accent)
                                Accessible.name: I18n.t("powerpanel.timer_value", { action: modelData.label })
                                Accessible.checkable: true
                                Accessible.checked: marked

                                contentItem: RowLayout {
                                    spacing: 5
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        text: actBtn.modelData.icon
                                        color: actBtn.marked || actBtn.hovered ? actBtn.tint : Theme.textSub
                                        font.family: Theme.fontMono
                                        font.pixelSize: 13
                                    }
                                    Text {
                                        text: actBtn.modelData.label
                                        color: actBtn.marked || actBtn.hovered ? actBtn.tint : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.bold: actBtn.marked
                                        elide: Text.ElideRight
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                onClicked: root.selected = modelData.cmd
                            }
                        }
                    }

                    Key {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        marked: true
                        text: I18n.t("powerpanel.start_the_timer")
                        enabled: root.statusKnown && root.delayMinutes > 0
                        onClicked: root.run([
                            "systemd-run", "--user", "--collect", "--unit=" + root.unit,
                            "--on-active=" + root.delayMinutes + "min",
                            "--timer-property=AccuracySec=1s",
                            "--timer-property=RemainAfterElapse=no",
                            "systemctl", "--no-ask-password", root.selected
                        ])
                    }
                }

                // Активний зворотний відлік
                RowLayout {
                    visible: root.scheduled
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 3

                        Text {
                            text: root.scheduledLabel || I18n.t("powerpanel.power_timer")
                            color: Theme.accent
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.bold: true
                        }
                        Digits {
                            font.pixelSize: 24
                            text: [
                                Math.floor(root.secondsLeft / 3600),
                                Math.floor(root.secondsLeft / 60) % 60,
                                root.secondsLeft % 60
                            ].map(n => String(n).padStart(2, "0")).join(":")
                        }
                    }

                    Key {
                        Layout.fillWidth: false
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 138
                        implicitHeight: 36
                        tint: Theme.accentRed
                        marked: true
                        text: I18n.t("powerpanel.cancel_timer")
                        onClicked: root.run(["systemctl", "--user", "stop", root.unit + ".timer"])
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: !!text
                    text: root.errorText || root.statusError
                    color: Theme.accentRed
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    wrapMode: Text.WrapAnywhere
                }
            }
        }
    }
}
