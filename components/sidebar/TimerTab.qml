import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

// ============================================================================
// TimerTab — вкладка «Таймер і секундомір» у бічній панелі.
//
// Усі обчислення йдуть через синглтон TimerService (Date.now(), 0% idle CPU).
// Усі кольори, поверхні, рамки та шрифти — суворо з активної теми Theme.*.
// ============================================================================
Item {
    id: tab

    Component.onCompleted: TimerService.tabVisible = tab.visible
    onVisibleChanged: TimerService.tabVisible = tab.visible
    Component.onDestruction: TimerService.tabVisible = false

    component ActionBtn: Rectangle {
        id: ab
        property string icon: ""
        property string label: ""
        property bool primary: false
        property bool active: false
        property bool enabledBtn: true
        property color tint: Theme.accent
        signal clicked()

        implicitHeight: 36
        implicitWidth: abRow.implicitWidth + 22
        radius: 18
        opacity: ab.enabledBtn ? 1.0 : 0.45
        color: ab.primary
            ? (abMa.containsMouse && ab.enabledBtn ? Theme.accentHover : ab.tint)
            : (ab.active
                ? Qt.rgba(ab.tint.r, ab.tint.g, ab.tint.b, 0.22)
                : (abMa.containsMouse && ab.enabledBtn ? Theme.glassCardHover : Theme.glassCard))
        border.color: ab.primary || ab.active ? ab.tint : Theme.softBorder
        border.width: 1

        Row {
            id: abRow
            anchors.centerIn: parent
            spacing: 6
            Text {
                visible: ab.icon !== ""
                text: ab.icon
                color: ab.primary ? Theme.textDark : (ab.active ? ab.tint : Theme.text)
                font.family: Theme.fontMono
                font.pixelSize: 14
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                visible: ab.label !== ""
                text: ab.label
                color: ab.primary ? Theme.textDark : Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 12
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        MouseArea {
            id: abMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: ab.enabledBtn
            cursorShape: ab.enabledBtn ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: ab.clicked()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 10

        // ---------------------------------------------------------------- Sub-tab Switcher (Timer | Stopwatch)
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 36
            radius: 18
            color: Theme.glassCard
            border.color: Theme.softBorder
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.margins: 3
                spacing: 4

                Repeater {
                    model: [
                        { id: "timer",     icon: "󰔛", label: I18n.t("sidepanel.timer.subtab_timer") },
                        { id: "stopwatch", icon: "󱎫", label: I18n.t("sidepanel.timer.subtab_stopwatch") }
                    ]
                    delegate: Rectangle {
                        id: stBtn
                        required property var modelData
                        readonly property bool sel: TimerService.subTab === modelData.id
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 15
                        color: sel
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            : (stMa.containsMouse ? Theme.glassCardHover : "transparent")
                        border.color: sel ? Theme.accent : "transparent"
                        border.width: 1

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                text: stBtn.modelData.icon
                                color: stBtn.sel ? Theme.accent : Theme.textSub
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                            }
                            Text {
                                text: stBtn.modelData.label
                                color: stBtn.sel ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.bold: stBtn.sel
                            }
                        }

                        MouseArea {
                            id: stMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: TimerService.subTab = stBtn.modelData.id
                        }
                    }
                }
            }
        }

        // ================================================================
        // 1. COUNTDOWN TIMER VIEW
        // ================================================================
        Flickable {
            id: timerFlick
            visible: TimerService.subTab === "timer"
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: timerCol.implicitHeight + 12
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

            ColumnLayout {
                id: timerCol
                width: timerFlick.width
                spacing: 14

                // Circular Progress Ring
                Item {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: 220
                    Layout.preferredHeight: 220

                    Canvas {
                        id: ringCanvas
                        anchors.fill: parent

                        readonly property real prog: TimerService.timerProgress
                        readonly property color acc: TimerService.alarmRinging ? Theme.accentRed : Theme.accent
                        readonly property color track: Theme.softBorder

                        onProgChanged: requestPaint()
                        onAccChanged: requestPaint()
                        onTrackChanged: requestPaint()

                        onPaint: {
                            var ctx = getContext("2d")
                            ctx.reset()
                            var cx = width * 0.5
                            var cy = height * 0.5
                            var r = Math.min(cx, cy) - 12
                            var startAngle = -Math.PI * 0.5

                            // Background track
                            ctx.beginPath()
                            ctx.arc(cx, cy, r, 0, Math.PI * 2)
                            ctx.lineWidth = 10
                            ctx.strokeStyle = track
                            ctx.stroke()

                            // Active progress arc
                            if (prog > 0.001 || TimerService.alarmRinging) {
                                var sweep = TimerService.alarmRinging ? (Math.PI * 2) : (Math.PI * 2 * prog)
                                ctx.beginPath()
                                ctx.arc(cx, cy, r, startAngle, startAngle + sweep)
                                ctx.lineWidth = 10
                                ctx.lineCap = "round"
                                ctx.strokeStyle = acc
                                ctx.stroke()
                            }
                        }

                        SequentialAnimation on scale {
                            running: TimerService.alarmRinging
                            loops: Animation.Infinite
                            NumberAnimation { to: 1.05; duration: 360; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.0;  duration: 360; easing.type: Easing.InOutSine }
                        }
                    }

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: TimerService.formatHMS(TimerService.timerRemainingMs, true)
                            color: TimerService.alarmRinging ? Theme.accentRed : Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 32
                            font.bold: true
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            visible: TimerService.timerLabel.trim() !== "" || TimerService.alarmRinging
                            text: TimerService.alarmRinging
                                ? I18n.t("sidepanel.timer.notif_body")
                                : TimerService.timerLabel.trim()
                            color: TimerService.alarmRinging ? Theme.accentRed : Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            Layout.maximumWidth: 160
                        }
                    }
                }

                // Controls: Start/Pause, +1 min, Reset, Sound toggle
                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 8

                    ActionBtn {
                        primary: true
                        icon: TimerService.timerRunning ? "󰏤" : "󰐊"
                        label: TimerService.timerRunning
                            ? I18n.t("sidepanel.timer.pause")
                            : I18n.t("sidepanel.timer.start")
                        onClicked: TimerService.startPauseTimer()
                    }

                    ActionBtn {
                        label: I18n.t("sidepanel.timer.plus_1m")
                        onClicked: TimerService.addOneMinute()
                    }

                    ActionBtn {
                        icon: "󰑓"
                        label: I18n.t("sidepanel.timer.reset")
                        onClicked: TimerService.resetTimer()
                    }

                    ActionBtn {
                        icon: TimerService.soundEnabled ? "󰕾" : "󰖁"
                        active: TimerService.soundEnabled
                        onClicked: TimerService.soundEnabled = !TimerService.soundEnabled
                    }
                }

                // Quick Presets Card
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: presetCol.implicitHeight + 22
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: Theme.softBorder
                    border.width: 1

                    ColumnLayout {
                        id: presetCol
                        x: 12; y: 11
                        width: parent.width - 24
                        spacing: 8

                        Text {
                            text: I18n.t("sidepanel.timer.presets_title")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.bold: true
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: [
                                    { sec: 60,   label: I18n.t("sidepanel.timer.min_value", { count: 1 }) },
                                    { sec: 300,  label: I18n.t("sidepanel.timer.min_value", { count: 5 }) },
                                    { sec: 600,  label: I18n.t("sidepanel.timer.min_value", { count: 10 }) },
                                    { sec: 900,  label: I18n.t("sidepanel.timer.min_value", { count: 15 }) },
                                    { sec: 1500, label: I18n.t("sidepanel.timer.pomodoro_25") },
                                    { sec: 2700, label: I18n.t("sidepanel.timer.min_value", { count: 45 }) }
                                ]
                                delegate: Rectangle {
                                    id: pp
                                    required property var modelData
                                    readonly property bool sel: !TimerService.timerRunning && TimerService.timerTotalMs === modelData.sec * 1000
                                    height: 28
                                    width: ppTxt.implicitWidth + 18
                                    radius: 14
                                    color: sel
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                        : (ppMa.containsMouse ? Theme.glassCardHover : Theme.glassPopup)
                                    border.color: sel ? Theme.accent : Theme.softBorder
                                    border.width: 1

                                    Text {
                                        id: ppTxt
                                        anchors.centerIn: parent
                                        text: pp.modelData.label
                                        color: pp.sel ? Theme.text : Theme.textSub
                                        font.family: Theme.fontUi
                                        font.pixelSize: 11
                                        font.bold: pp.sel
                                    }

                                    MouseArea {
                                        id: ppMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: TimerService.setTimerPreset(pp.modelData.sec)
                                    }
                                }
                            }
                        }
                    }
                }

                // Custom Duration (H : M : S) & Optional Label Card
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: customCol.implicitHeight + 22
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: Theme.softBorder
                    border.width: 1

                    ColumnLayout {
                        id: customCol
                        x: 12; y: 11
                        width: parent.width - 24
                        spacing: 8

                        Text {
                            text: I18n.t("sidepanel.timer.custom_title")
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.bold: true
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: [
                                    { id: "h", unit: I18n.t("sidepanel.timer.unit_h"), def: "0" },
                                    { id: "m", unit: I18n.t("sidepanel.timer.unit_m"), def: "5" },
                                    { id: "s", unit: I18n.t("sidepanel.timer.unit_s"), def: "0" }
                                ]
                                delegate: Rectangle {
                                    id: numBox
                                    required property var modelData
                                    required property int index
                                    Layout.fillWidth: true
                                    height: 32
                                    radius: Theme.radiusSm
                                    color: Theme.glassPopup
                                    border.color: numIn.activeFocus ? Theme.borderFocus : Theme.softBorder
                                    border.width: 1

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 4

                                        TextInput {
                                            id: numIn
                                            objectName: "hms_" + numBox.index
                                            Layout.fillWidth: true
                                            text: numBox.modelData.def
                                            color: Theme.text
                                            selectionColor: Theme.accent
                                            selectedTextColor: Theme.textDark
                                            font.family: Theme.fontMono
                                            font.pixelSize: 12
                                            validator: IntValidator { bottom: 0; top: 99 }
                                            horizontalAlignment: TextInput.AlignHCenter
                                            onAccepted: applyCustomBtn.clicked()
                                        }
                                        Text {
                                            text: numBox.modelData.unit
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.weight: Theme.fontWeightRegular
                                            font.pixelSize: 10
                                        }
                                    }

                                    Component.onCompleted: {
                                        if (index === 0) tab._hInput = numIn
                                        else if (index === 1) tab._mInput = numIn
                                        else tab._sInput = numIn
                                    }
                                }
                            }

                            ActionBtn {
                                id: applyCustomBtn
                                icon: "󰄬"
                                implicitHeight: 32
                                onClicked: {
                                    var h = tab._hInput ? parseInt(tab._hInput.text || "0", 10) : 0
                                    var m = tab._mInput ? parseInt(tab._mInput.text || "0", 10) : 0
                                    var s = tab._sInput ? parseInt(tab._sInput.text || "0", 10) : 0
                                    TimerService.setTimerHMS(h, m, s)
                                }
                            }
                        }

                        // Optional Timer Name
                        Rectangle {
                            Layout.fillWidth: true
                            height: 32
                            radius: Theme.radiusSm
                            color: Theme.glassPopup
                            border.color: lblInput.activeFocus ? Theme.borderFocus : Theme.softBorder
                            border.width: 1

                            TextInput {
                                id: lblInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                text: TimerService.timerLabel
                                color: Theme.text
                                selectionColor: Theme.accent
                                selectedTextColor: Theme.textDark
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                clip: true
                                onTextEdited: TimerService.timerLabel = text
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                visible: lblInput.text.length === 0 && !lblInput.activeFocus
                                text: I18n.t("sidepanel.timer.label_placeholder")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 12
                            }
                        }
                    }
                }
            }
        }

        // ================================================================
        // 2. STOPWATCH VIEW
        // ================================================================
        ColumnLayout {
            visible: TimerService.subTab === "stopwatch"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 14

            // Big Monospace Tabular Display (MM:SS.cc)
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 118
                radius: Theme.radiusLg
                color: Theme.glassCard
                border.color: TimerService.stopwatchRunning ? Theme.glassBorderFocus : Theme.softBorder
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: TimerService.formatStopwatch(TimerService.stopwatchElapsedMs)
                    color: Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 42
                    font.bold: true
                }
            }

            // Stopwatch Buttons: Start/Pause, Lap, Reset
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 8

                ActionBtn {
                    primary: true
                    icon: TimerService.stopwatchRunning ? "󰏤" : "󰐊"
                    label: TimerService.stopwatchRunning
                        ? I18n.t("sidepanel.timer.pause")
                        : I18n.t("sidepanel.timer.start")
                    onClicked: TimerService.startPauseStopwatch()
                }

                ActionBtn {
                    icon: "󰈻"
                    label: I18n.t("sidepanel.timer.lap")
                    enabledBtn: TimerService.stopwatchRunning || TimerService.stopwatchElapsedMs > 0
                    onClicked: TimerService.recordLap()
                }

                ActionBtn {
                    icon: "󰑓"
                    label: I18n.t("sidepanel.timer.reset")
                    enabledBtn: TimerService.stopwatchElapsedMs > 0 || TimerService.laps.length > 0
                    onClicked: TimerService.resetStopwatch()
                }
            }

            // Laps List Card
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1
                clip: true

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    RowLayout {
                        visible: TimerService.laps.length > 0
                        Layout.fillWidth: true
                        Text { Layout.preferredWidth: 58; text: I18n.t("sidepanel.timer.col_lap"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 10; font.bold: true }
                        Text { Layout.fillWidth: true; text: I18n.t("sidepanel.timer.col_split"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 10; font.bold: true }
                        Text { text: I18n.t("sidepanel.timer.col_total"); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: 10; font.bold: true }
                    }

                    ListView {
                        id: lapList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 4
                        model: TimerService.laps
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }

                        delegate: Rectangle {
                            id: lrow
                            required property var modelData
                            readonly property bool fastest: modelData.num === TimerService.fastestLapNum
                            readonly property bool slowest: modelData.num === TimerService.slowestLapNum
                            width: lapList.width
                            height: 30
                            radius: Theme.radiusSm
                            color: fastest
                                ? Qt.rgba(Theme.accentGreen.r, Theme.accentGreen.g, Theme.accentGreen.b, 0.14)
                                : (slowest
                                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.14)
                                    : Theme.glassPopup)
                            border.color: fastest ? Theme.accentGreen : (slowest ? Theme.accentRed : "transparent")
                            border.width: 1

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 6

                                Text {
                                    Layout.preferredWidth: 54
                                    text: "#" + lrow.modelData.num + (lrow.fastest ? " ↑" : (lrow.slowest ? " ↓" : ""))
                                    color: lrow.fastest ? Theme.accentGreen : (lrow.slowest ? Theme.accentRed : Theme.textSub)
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.bold: lrow.fastest || lrow.slowest
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: TimerService.formatStopwatch(lrow.modelData.lapMs)
                                    color: lrow.fastest ? Theme.accentGreen : (lrow.slowest ? Theme.accentRed : Theme.text)
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                    font.bold: true
                                }
                                Text {
                                    text: TimerService.formatStopwatch(lrow.modelData.totalMs)
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                }
                            }
                        }
                    }

                    Text {
                        visible: TimerService.laps.length === 0
                        Layout.alignment: Qt.AlignCenter
                        Layout.fillHeight: true
                        verticalAlignment: Text.AlignVCenter
                        text: I18n.t("sidepanel.timer.no_laps")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 12
                    }
                }
            }
        }
    }

    property var _hInput: null
    property var _mInput: null
    property var _sInput: null
}
