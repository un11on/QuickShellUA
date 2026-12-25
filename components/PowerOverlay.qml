import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import "."

// ============================================================================
// Minimalist Power Overlay (Super + Esc / `qs ipc call power toggle`).
// Compact centered PanelWindow (no fullscreen scrim/blur), lazy-loaded by
// shell.qml so it consumes 0 CPU and 0 RAM when closed.
// ============================================================================
PanelWindow {
    id: root

    property bool shown: false
    property bool closing: false
    readonly property bool opened: shown && !closing
    readonly property int openCloseDur: Math.max(1, Theme.animDurFor("window", 180))

    property int selectedIndex: 0
    property string uptimeText: ""

    // Countdown state (5 seconds for destructive/power actions; Lock is instant)
    property int pendingIndex: -1
    property int countdownMs: 0
    readonly property int countdownTotalMs: 5000
    readonly property bool countingDown: pendingIndex >= 0
    readonly property int countdownSeconds: Math.max(1, Math.ceil(countdownMs / 1000))

    readonly property var actions: [
        {
            key: "lock",
            icon: "󰌾",
            label: I18n.t("poweroverlay.lock"),
            danger: false,
            instant: true,
            cmd: ["sh", "-c", "command -v hyprlock >/dev/null 2>&1 && exec hyprlock || exec loginctl lock-session"]
        },
        {
            key: "suspend",
            icon: "󰤄",
            label: I18n.t("poweroverlay.suspend"),
            danger: false,
            instant: false,
            powerAction: "suspend"
        },
        {
            key: "reboot",
            icon: "󰜉",
            label: I18n.t("poweroverlay.reboot"),
            danger: false,
            instant: false,
            powerAction: "reboot"
        },
        {
            key: "shutdown",
            icon: "󰐥",
            label: I18n.t("poweroverlay.shutdown"),
            danger: true,
            instant: false,
            powerAction: "poweroff"
        },
        {
            key: "logout",
            icon: "󰍃",
            label: I18n.t("poweroverlay.logout"),
            danger: false,
            instant: false,
            hyprExit: true
        }
    ]

    // ================= WINDOW =================
    visible: root.shown
    color: "transparent"

    screen: PanelController.panelScreen
        ? PanelController.panelScreen
        : (Quickshell.screens.find(s => s.name === (Hyprland.focusedMonitor
            ? Hyprland.focusedMonitor.name : ""))
           || Quickshell.screens[0])

    implicitWidth: 620
    implicitHeight: contentCol.implicitHeight + 36

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-power"
    WlrLayershell.keyboardFocus: root.shown
        ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    HyprlandFocusGrab {
        id: focusGrab
        windows: [root]
        active: root.shown && !root.closing && !Config.screenshotMode
        onCleared: {
            if (root.shown && !root.closing && !Config.screenshotMode)
                root.close()
        }
    }

    // ================= LIFECYCLE =================
    function open() {
        if (root.shown && !root.closing)
            return
        closeTimer.stop()
        root.cancelCountdown()
        root.selectedIndex = 0
        root.closing = false
        root.shown = true
        uptimeFile.reload()
        Qt.callLater(function() {
            if (root.shown && !root.closing)
                keyScope.forceActiveFocus()
        })
        focusTimer.restart()
    }

    function close() {
        if (!root.shown || root.closing)
            return
        root.cancelCountdown()
        root.closing = true
        closeTimer.restart()
    }

    function toggle() {
        if (root.shown && !root.closing)
            root.close()
        else
            root.open()
    }

    function triggerAction(idx) {
        if (idx < 0 || idx >= root.actions.length)
            return
        root.selectedIndex = idx
        var act = root.actions[idx]
        if (act.instant) {
            root.executeAction(idx)
            return
        }
        root.pendingIndex = idx
        root.countdownMs = root.countdownTotalMs
        countdownTimer.restart()
    }

    function cancelCountdown() {
        countdownTimer.stop()
        root.pendingIndex = -1
        root.countdownMs = 0
    }

    function executeAction(idx) {
        if (idx < 0 || idx >= root.actions.length)
            return
        var act = root.actions[idx]
        root.cancelCountdown()
        root.close()
        if (act.key === "lock") {
            LockService.lockDeferred()
            return
        }
        if (act.powerAction) {
            CtrlService.systemPower(act.powerAction)
            return
        }
        if (act.hyprExit) {
            HyprService.dispatch("exit", "")
            return
        }
        if (act.cmd && !actionProc.running) {
            actionProc.command = act.cmd
            actionProc.running = true
        }
    }

    function formatUptime(raw) {
        var secs = Math.floor(Number(String(raw || "").trim().split(/\s+/)[0]))
        if (!isFinite(secs) || secs < 0)
            return ""
        var days = Math.floor(secs / 86400)
        var hours = Math.floor((secs % 86400) / 3600)
        var mins = Math.floor((secs % 3600) / 60)
        var parts = []
        if (days > 0)
            parts.push(days + I18n.t("poweroverlay.unit_d"))
        if (hours > 0 || days > 0)
            parts.push(hours + I18n.t("poweroverlay.unit_h"))
        parts.push(mins + I18n.t("poweroverlay.unit_m"))
        return parts.join(" ")
    }

    // ================= RESOURCES =================
    FileView {
        id: uptimeFile
        path: "/proc/uptime"
        printErrors: false
        onLoaded: root.uptimeText = root.formatUptime(text())
    }

    Process {
        id: actionProc
    }

    Timer {
        id: closeTimer
        interval: root.openCloseDur
        repeat: false
        onTriggered: {
            root.closing = false
            root.shown = false
        }
    }

    Timer {
        id: focusTimer
        interval: 60
        repeat: false
        onTriggered: {
            if (root.shown && !root.closing)
                keyScope.forceActiveFocus()
        }
    }

    Timer {
        id: countdownTimer
        interval: 50
        repeat: true
        onTriggered: {
            if (!root.countingDown) {
                stop()
                return
            }
            root.countdownMs = Math.max(0, root.countdownMs - interval)
            if (root.countdownMs <= 0) {
                stop()
                root.executeAction(root.pendingIndex)
            }
        }
    }

    // ================= UI =================
    FocusScope {
        id: keyScope
        anchors.fill: parent
        focus: root.shown

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                if (root.countingDown)
                    root.cancelCountdown()
                else
                    root.close()
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                if (root.countingDown)
                    root.executeAction(root.pendingIndex)
                else
                    root.triggerAction(root.selectedIndex)
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_Left || event.key === Qt.Key_Backtab) {
                if (root.countingDown)
                    root.cancelCountdown()
                root.selectedIndex = (root.selectedIndex - 1 + root.actions.length) % root.actions.length
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab) {
                if (root.countingDown)
                    root.cancelCountdown()
                root.selectedIndex = (root.selectedIndex + 1) % root.actions.length
                event.accepted = true
                return
            }
            if (event.key >= Qt.Key_1 && event.key <= Qt.Key_5) {
                root.triggerAction(event.key - Qt.Key_1)
                event.accepted = true
                return
            }
        }

        Rectangle {
            id: card
            anchors.fill: parent
            radius: Theme.radiusXl
            color: Theme.glassPopupSolid
            border.color: Theme.glassBorder
            border.width: 1
            clip: true

            opacity: root.opened ? 1 : 0
            scale: root.opened ? 1 : 0.95

            Behavior on opacity {
                NumberAnimation { duration: root.openCloseDur; easing.type: Theme.easingStandard }
            }
            Behavior on scale {
                NumberAnimation { duration: root.openCloseDur; easing.type: Theme.easingStandard }
            }

            ThemeEffectOverlay {
                radius: card.radius
                showParticles: false
                allowPulse: false
                showWinterCap: false
                showBorder: false
                visible: root.shown
            }

            // Subtle top highlight
            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: card.radius
                anchors.rightMargin: card.radius
                height: 1
                color: Theme.topHighlight
            }

            ColumnLayout {
                id: contentCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 18
                spacing: 14

                // ---------- HEADER ----------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        Layout.preferredWidth: 30
                        Layout.preferredHeight: 30
                        radius: 9
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                        border.width: 1
                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.38)

                        Text {
                            anchors.centerIn: parent
                            text: "󰐥"
                            color: Theme.accent
                            font.family: Theme.fontMono
                            font.pixelSize: 15
                        }
                    }

                    Text {
                        text: I18n.t("poweroverlay.title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 15
                        font.bold: true
                    }

                    Rectangle {
                        visible: root.uptimeText !== ""
                        Layout.preferredHeight: 22
                        Layout.preferredWidth: uptimeLabel.implicitWidth + 16
                        radius: 11
                        color: Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.45)
                        border.width: 1
                        border.color: Theme.softBorder

                        Text {
                            id: uptimeLabel
                            anchors.centerIn: parent
                            text: I18n.t("poweroverlay.uptime_value", { value: root.uptimeText })
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: closeMa.containsMouse
                            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.2)
                            : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: closeMa.containsMouse ? Theme.accentRed : Theme.textMuted
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.close()
                        }
                    }
                }

                // ---------- 5 ACTION CARDS ----------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Repeater {
                        model: root.actions

                        delegate: Rectangle {
                            id: actionCard
                            required property var modelData
                            required property int index

                            readonly property bool selected: root.selectedIndex === index
                            readonly property bool pending: root.pendingIndex === index
                            readonly property color accentTone: modelData.danger ? Theme.accentRed : Theme.accent

                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: 106
                            radius: Theme.radiusLg
                            color: (selected || pending)
                                ? Qt.rgba(accentTone.r, accentTone.g, accentTone.b, pending ? 0.20 : 0.14)
                                : (cardMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
                            border.width: (selected || pending) ? 2 : 1
                            border.color: (selected || pending)
                                ? accentTone
                                : (cardMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder)
                            scale: cardMa.pressed ? 0.96 : 1.0

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                            // Subtle shortcut badge (1–5)
                            Text {
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: 7
                                anchors.rightMargin: 9
                                text: String(actionCard.index + 1)
                                color: actionCard.selected ? actionCard.accentTone : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 9
                                opacity: actionCard.selected ? 0.95 : 0.55
                            }

                            ColumnLayout {
                                anchors.centerIn: parent
                                width: parent.width - 12
                                spacing: 8

                                Rectangle {
                                    Layout.alignment: Qt.AlignHCenter
                                    implicitWidth: 42
                                    implicitHeight: 42
                                    radius: 14
                                    color: (actionCard.selected || actionCard.pending)
                                        ? actionCard.accentTone
                                        : Theme.bgSurface
                                    border.width: 1
                                    border.color: (actionCard.selected || actionCard.pending)
                                        ? actionCard.accentTone
                                        : Theme.glassBorder

                                    Behavior on color { ColorAnimation { duration: Theme.animFast } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: actionCard.modelData.icon
                                        color: (actionCard.selected || actionCard.pending)
                                            ? Theme.textDark
                                            : (cardMa.containsMouse ? actionCard.accentTone : Theme.textSub)
                                        font.family: Theme.fontMono
                                        font.pixelSize: 20
                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: actionCard.modelData.label
                                    color: actionCard.selected ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.weight: actionCard.selected ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: cardMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: {
                                    if (!root.countingDown)
                                        root.selectedIndex = actionCard.index
                                }
                                onClicked: root.triggerAction(actionCard.index)
                            }
                        }
                    }
                }

                // ---------- COUNTDOWN BANNER (5s confirmation) ----------
                Rectangle {
                    id: countdownBanner
                    visible: root.countingDown
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? countdownCol.implicitHeight + 18 : 0
                    radius: Theme.radiusMd
                    readonly property color tone: (root.pendingIndex >= 0 && root.actions[root.pendingIndex].danger)
                        ? Theme.accentRed : Theme.accent
                    color: Qt.rgba(tone.r, tone.g, tone.b, 0.11)
                    border.width: 1
                    border.color: Qt.rgba(tone.r, tone.g, tone.b, 0.42)

                    ColumnLayout {
                        id: countdownCol
                        anchors.fill: parent
                        anchors.margins: 9
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            Text {
                                Layout.fillWidth: true
                                text: root.pendingIndex >= 0
                                    ? I18n.t("poweroverlay.countdown_message", {
                                        action: root.actions[root.pendingIndex].label,
                                        seconds: root.countdownSeconds
                                    })
                                    : ""
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                Layout.preferredHeight: 26
                                Layout.preferredWidth: nowLabel.implicitWidth + 20
                                radius: 8
                                color: nowMa.containsMouse
                                    ? countdownBanner.tone
                                    : Qt.rgba(countdownBanner.tone.r, countdownBanner.tone.g, countdownBanner.tone.b, 0.85)

                                Text {
                                    id: nowLabel
                                    anchors.centerIn: parent
                                    text: I18n.t("poweroverlay.execute_now")
                                    color: Theme.textDark
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                MouseArea {
                                    id: nowMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.executeAction(root.pendingIndex)
                                }
                            }

                            Rectangle {
                                Layout.preferredHeight: 26
                                Layout.preferredWidth: cancelLabel.implicitWidth + 20
                                radius: 8
                                color: cancelMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
                                border.width: 1
                                border.color: Theme.glassBorder

                                Text {
                                    id: cancelLabel
                                    anchors.centerIn: parent
                                    text: I18n.t("poweroverlay.cancel")
                                    color: Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: cancelMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.cancelCountdown()
                                }
                            }
                        }

                        // Progress bar
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 3
                            radius: 1.5
                            color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.14)
                            clip: true

                            Rectangle {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                width: parent.width * Math.max(0, Math.min(1, root.countdownMs / root.countdownTotalMs))
                                radius: 1.5
                                color: countdownBanner.tone
                            }
                        }
                    }
                }

                // ---------- FOOTER HINTS ----------
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: root.countingDown
                        ? I18n.t("poweroverlay.hints_countdown")
                        : I18n.t("poweroverlay.hints")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    opacity: 0.8
                }
            }
        }
    }
}
