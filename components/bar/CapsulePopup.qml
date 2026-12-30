import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.UPower
import ".."

// ============================================================================
// CapsulePopup — компактний автономний Dynamic Island / міні-хаб.
// Завантажується ліниво у TopBar і повністю вивантажується через 280 мс після
// закриття (0.0% idle GPU1).
// ============================================================================
PopupWindow {
    id: pop

    signal openDashboardRequested()
    signal openControlCenterRequested()
    signal openPowerRequested()

    property bool hovered: hoverHandler.hovered

    implicitWidth: DisplayScaleService.clampPopupWidth(screen, 376)
    implicitHeight: DisplayScaleService.clampPopupHeight(
        screen,
        Math.min(580, mainCol.implicitHeight + (Theme.winterGarlandActive ? 40 : 28))
    )

    visible: false
    grabFocus: !Config.screenshotMode
    color: "transparent"

    readonly property bool hasFinished: {
        var list = LiveActivityService.items || []
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].finished) return true
        }
        return false
    }

    readonly property bool hasMedia: MediaService.hasPlayer && MediaService.player !== null
    readonly property bool mediaPlaying: hasMedia && MediaService.player && MediaService.player.isPlaying === true

    // Battery (event-driven UPower, hidden on desktops)
    readonly property var _upDev: UPower.displayDevice
    readonly property bool hasBattery: !!(_upDev && _upDev.ready && _upDev.isLaptopBattery)
    readonly property int batteryPct: {
        if (!hasBattery || !_upDev) return 0
        var p = Number(_upDev.percentage || 0)
        if (!isFinite(p) || p < 0) return 0
        return Math.max(0, Math.min(100, Math.round(p <= 1.0 ? p * 100 : p)))
    }
    readonly property bool batteryCharging: hasBattery && _upDev
        && (_upDev.state === UPowerDeviceState.Charging || _upDev.state === UPowerDeviceState.FullyCharged)

    // Localized compact date (evaluated on open, zero timer)
    readonly property string dateText: {
        var _vis = pop.visible
        var loc = Config.interfaceLanguage === "uk" ? Qt.locale("uk_UA") : Qt.locale("en_US")
        return new Date().toLocaleDateString(loc, "ddd, d MMM")
    }

    // Cached weather (never triggers network fetches)
    readonly property bool hasWeather: Config.capsuleShowWeather && WeatherForecastService.current !== null
    readonly property string weatherText: {
        if (!hasWeather) return ""
        return Math.round(Number(WeatherForecastService.current.temp || 0)) + WeatherForecastService.unitSymbol
    }

    // Media progress (ONLY ticks while popup is open AND media is playing with known length)
    property real _mediaFrac: 0.0
    function _syncMediaFrac() {
        var p = MediaService.player
        if (!p || !p.length || p.length <= 0) {
            pop._mediaFrac = 0.0
            return
        }
        pop._mediaFrac = Math.max(0.0, Math.min(1.0, Number(p.position || 0) / Number(p.length)))
    }
    onVisibleChanged: if (visible) _syncMediaFrac()

    Timer {
        id: mediaPosTimer
        interval: 1000
        repeat: true
        running: pop.visible && pop.mediaPlaying && MediaService.player && Number(MediaService.player.length || 0) > 0
        onTriggered: pop._syncMediaFrac()
    }

    Timer {
        id: hoverLeaveCloseTimer
        interval: 260
        repeat: false
        onTriggered: {
            if (Config.capsuleExpandTrigger === "hover" && !pop.hovered)
                pop.visible = false
        }
    }

    Rectangle {
        id: cardBg
        anchors.fill: parent
        radius: Theme.radiusLg
        color: Theme.glassPopupSolid
        border.width: 1
        border.color: Theme.glassBorderFocus
        clip: true
        focus: pop.visible

        opacity: pop.visible ? 1 : 0
        scale: pop.visible ? 1 : 0.97
        transformOrigin: PanelController.barEdge === "bottom" ? Item.Bottom
            : (PanelController.barEdge === "left" ? Item.Left
                : (PanelController.barEdge === "right" ? Item.Right : Item.Top))
        transform: Translate {
            x: pop.visible ? 0 : (PanelController.popupDirection === "right" ? -10 : (PanelController.popupDirection === "left" ? 10 : 0))
            y: pop.visible ? 0 : (PanelController.popupDirection === "down" ? -10 : (PanelController.popupDirection === "up" ? 10 : 0))
            Behavior on x { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
            Behavior on y { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
        }
        Behavior on opacity { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
        Behavior on scale { enabled: Theme.animEnabled; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }

        Keys.onEscapePressed: pop.visible = false

        HoverHandler {
            id: hoverHandler
            onHoveredChanged: {
                if (hovered) hoverLeaveCloseTimer.stop()
                else if (Config.capsuleExpandTrigger === "hover" && pop.visible)
                    hoverLeaveCloseTimer.restart()
            }
        }

        // Theme / Winter Atmosphere decorative overlay (pauses when hidden;
        // snowmen disabled inside compact CapsulePopup so footer Power button stays clear)
        ThemeEffectOverlay {
            radius: cardBg.radius
            showParticles: false
            showBorder: false
            showSnowmen: false
            suspended: !pop.visible
        }

        ColumnLayout {
            id: mainCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            anchors.bottomMargin: 14
            anchors.topMargin: Theme.winterGarlandActive ? 26 : 14
            spacing: 10

            // ---------------- 1. COMPACT HUB HEADER ----------------
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: pop.dateText
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }

                Rectangle {
                    visible: pop.hasWeather
                    implicitHeight: 20
                    implicitWidth: wRow.implicitWidth + 12
                    radius: 10
                    color: Theme.bgSurface
                    border.width: 1
                    border.color: Theme.softBorder

                    RowLayout {
                        id: wRow
                        anchors.centerIn: parent
                        spacing: 4
                        Text { text: "󰖐"; color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 11 }
                        Text { text: pop.weatherText; color: Theme.textSub; font.family: Theme.fontMono; font.pixelSize: 10; font.bold: true }
                    }
                }

                Rectangle {
                    visible: LiveActivityService.activeCount > 0
                    implicitHeight: 18
                    implicitWidth: badgeCnt.implicitWidth + 12
                    radius: 9
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                    border.width: 1
                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.40)

                    Text {
                        id: badgeCnt
                        anchors.centerIn: parent
                        text: String(LiveActivityService.activeCount)
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        font.bold: true
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    visible: pop.hasFinished
                    implicitHeight: 22
                    implicitWidth: clearTxt.implicitWidth + 14
                    radius: 11
                    color: clearMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                    border.width: 1
                    border.color: Theme.softBorder

                    Text {
                        id: clearTxt
                        anchors.centerIn: parent
                        text: I18n.t("capsulepopup.clear")
                        color: Theme.textSub
                        font.family: Theme.fontUi
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: clearMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: LiveActivityService.clearFinished()
                    }
                }

                Rectangle {
                    width: 24; height: 24; radius: 12
                    color: closeMa.containsMouse ? Theme.glassBgHover : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeMa.containsMouse ? Theme.text : Theme.textSub
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pop.visible = false
                    }
                }
            }

            // ---------------- 2. LIVE ACTIVITIES (STRICTLY CONDITIONAL) ----------------
            ColumnLayout {
                visible: LiveActivityService.activeCount > 0
                Layout.fillWidth: true
                spacing: 8

                Repeater {
                    model: LiveActivityService.items || []

                    delegate: Rectangle {
                        id: actCard
                        required property var modelData
                        readonly property color itemTint: {
                            if (modelData.failed) return Theme.cfgError
                            if (modelData.finished) return Theme.cfgSuccess
                            if (modelData.tint && modelData.tint !== "") return Qt.color(modelData.tint)
                            return Theme.accent
                        }
                        readonly property real prog: Number(modelData.progress)

                        Layout.fillWidth: true
                        implicitHeight: actCol.implicitHeight + 18
                        radius: Theme.radiusMd
                        color: Theme.glassCard
                        border.width: 1
                        border.color: Qt.rgba(itemTint.r, itemTint.g, itemTint.b, 0.35)

                        ColumnLayout {
                            id: actCol
                            anchors.fill: parent
                            anchors.margins: 9
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    width: 28; height: 28; radius: 8
                                    color: Qt.rgba(actCard.itemTint.r, actCard.itemTint.g, actCard.itemTint.b, 0.16)
                                    Text {
                                        anchors.centerIn: parent
                                        text: actCard.modelData.glyph || "󰐌"
                                        color: actCard.itemTint
                                        font.family: Theme.fontMono
                                        font.pixelSize: 13
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        Layout.fillWidth: true
                                        text: actCard.modelData.title || ""
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        visible: String(actCard.modelData.detail || "") !== ""
                                        Layout.fillWidth: true
                                        text: String(actCard.modelData.detail || "")
                                        color: Theme.textSub
                                        font.family: Theme.fontUi
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 10
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    visible: !actCard.modelData.finished && actCard.prog >= 0
                                    text: Math.round(actCard.prog * 100) + "%"
                                    color: actCard.itemTint
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                }

                                Rectangle {
                                    width: 20; height: 20; radius: 10
                                    color: dismissMa.containsMouse ? Theme.glassBgHover : "transparent"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "✕"
                                        color: Theme.textMuted
                                        font.pixelSize: 9
                                    }
                                    MouseArea {
                                        id: dismissMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: LiveActivityService.dismiss(actCard.modelData.id)
                                    }
                                }
                            }

                            Rectangle {
                                visible: !actCard.modelData.finished
                                Layout.fillWidth: true
                                height: 4
                                radius: 2
                                color: Theme.bgSurface
                                clip: true

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    radius: 2
                                    color: actCard.itemTint
                                    width: actCard.prog >= 0
                                        ? Math.max(4, parent.width * Math.max(0, Math.min(1, actCard.prog)))
                                        : Math.round(parent.width * 0.35)
                                    opacity: actCard.prog >= 0 ? 1.0 : 0.72
                                }
                            }

                            RowLayout {
                                visible: actCard.modelData.actions && actCard.modelData.actions.length > 0
                                Layout.fillWidth: true
                                spacing: 6

                                Repeater {
                                    model: actCard.modelData.actions || []
                                    delegate: Rectangle {
                                        id: actBtn
                                        required property var modelData
                                        implicitHeight: 22
                                        implicitWidth: actBtnRow.implicitWidth + 14
                                        radius: 6
                                        color: actBtnMa.containsMouse ? Theme.accent : Theme.bgSurface
                                        border.width: 1
                                        border.color: actBtnMa.containsMouse ? Theme.accent : Theme.softBorder

                                        RowLayout {
                                            id: actBtnRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Text {
                                                visible: String(actBtn.modelData.icon || "") !== ""
                                                text: String(actBtn.modelData.icon || "")
                                                color: actBtnMa.containsMouse ? Theme.contrastText(Theme.accent) : Theme.text
                                                font.family: Theme.fontMono
                                                font.pixelSize: 10
                                            }
                                            Text {
                                                visible: String(actBtn.modelData.label || "") !== ""
                                                text: String(actBtn.modelData.label || "")
                                                color: actBtnMa.containsMouse ? Theme.contrastText(Theme.accent) : Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                            }
                                        }

                                        MouseArea {
                                            id: actBtnMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: LiveActivityService.invokeAction(actCard.modelData.id, actBtn.modelData.id)
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }
                        }
                    }
                }
            }

            // ---------------- 3. QUICK CONTROLS STRIP ----------------
            Rectangle {
                visible: Config.capsuleShowQuickControls
                Layout.fillWidth: true
                implicitHeight: qcCol.implicitHeight + 18
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: qcCol
                    anchors.fill: parent
                    anchors.margins: 9
                    spacing: 8

                    // 4 quick toggle chips
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        // Wi-Fi chip
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 32
                            radius: Theme.radiusSm
                            color: WifiService.wifiOn
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : Theme.bgSurface
                            border.width: 1
                            border.color: WifiService.wifiOn ? Theme.accent : Theme.softBorder

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    text: WifiService.wifiOn ? "󰤨" : "󰤭"
                                    color: WifiService.wifiOn ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }
                                Text {
                                    text: WifiService.connected ? WifiService.connectedSsid : "Wi-Fi"
                                    color: WifiService.wifiOn ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 56
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: WifiService.toggleWifi()
                            }
                        }

                        // Bluetooth chip
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 32
                            radius: Theme.radiusSm
                            color: CtrlService.btEnabled
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                : Theme.bgSurface
                            border.width: 1
                            border.color: CtrlService.btEnabled ? Theme.accent : Theme.softBorder

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    text: CtrlService.btEnabled ? "󰂯" : "󰂲"
                                    color: CtrlService.btEnabled ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }
                                Text {
                                    text: "BT"
                                    color: CtrlService.btEnabled ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: CtrlService.btToggle(!CtrlService.btEnabled)
                            }
                        }

                        // DND + unread chip
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 32
                            radius: Theme.radiusSm
                            color: NotificationService.dnd
                                ? Qt.rgba(Theme.cfgWarning.r, Theme.cfgWarning.g, Theme.cfgWarning.b, 0.18)
                                : Theme.bgSurface
                            border.width: 1
                            border.color: NotificationService.dnd ? Theme.cfgWarning : Theme.softBorder

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    text: NotificationService.dnd ? "󰂛" : "󰂚"
                                    color: NotificationService.dnd ? Theme.cfgWarning : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }
                                Text {
                                    text: NotificationService.unreadCount > 0
                                        ? ("DND · " + NotificationService.unreadCount)
                                        : "DND"
                                    color: NotificationService.dnd ? Theme.text : Theme.textSub
                                    font.family: Theme.fontUi
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.setProp("Notifications.dnd", !NotificationService.dnd)
                            }
                        }

                        // Battery chip (only on laptops)
                        Rectangle {
                            visible: pop.hasBattery
                            Layout.fillWidth: true
                            implicitHeight: 32
                            radius: Theme.radiusSm
                            color: Theme.bgSurface
                            border.width: 1
                            border.color: (!pop.batteryCharging && pop.batteryPct <= 20) ? Theme.cfgError : Theme.softBorder

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    text: pop.batteryCharging ? "󰂄" : (pop.batteryPct <= 20 ? "󰂃" : "󰁹")
                                    color: pop.batteryCharging ? Theme.cfgSuccess : (pop.batteryPct <= 20 ? Theme.cfgError : Theme.accent)
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }
                                Text {
                                    text: pop.batteryPct + "%"
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }
                        }
                    }

                    // Compact volume slider row
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            width: 26; height: 26; radius: 8
                            color: muteMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                            Text {
                                anchors.centerIn: parent
                                text: AudioService.sinkMuted ? "󰝟" : "󰕾"
                                color: AudioService.sinkMuted ? Theme.cfgError : Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                            }
                            MouseArea {
                                id: muteMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: AudioService.toggleMute(AudioService.sink)
                            }
                        }

                        Slider {
                            id: volSlider
                            Layout.fillWidth: true
                            from: 0.0
                            to: 1.0
                            stepSize: 0.02
                            value: Math.max(0.0, Math.min(1.0, Number(AudioService.sinkVolume || 0)))
                            onMoved: AudioService.setVolume(AudioService.sink, value)
                        }

                        Text {
                            text: Math.round(Number(AudioService.sinkVolume || 0) * 100) + "%"
                            color: Theme.textSub
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            font.bold: true
                            Layout.preferredWidth: 32
                            horizontalAlignment: Text.AlignRight
                        }
                    }
                }
            }

            // ---------------- 4. 1-CLICK TIMER PRESETS (COLLAPSES WHEN RUNNING) ----------------
            Rectangle {
                visible: Config.capsuleSourceTimers && !TimerService.timerRunning && !TimerService.stopwatchRunning
                Layout.fillWidth: true
                implicitHeight: timerRow.implicitHeight + 14
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                RowLayout {
                    id: timerRow
                    anchors.fill: parent
                    anchors.margins: 7
                    spacing: 6

                    Text {
                        text: "󰔛"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 14
                        Layout.leftMargin: 3
                    }

                    Repeater {
                        model: [
                            { sec: 300,  label: "5m" },
                            { sec: 900,  label: "15m" },
                            { sec: 1500, label: "25m" }
                        ]
                        delegate: Rectangle {
                            id: tPreset
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 26
                            radius: Theme.radiusSm
                            color: tMa.containsMouse
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                                : Theme.bgSurface
                            border.width: 1
                            border.color: tMa.containsMouse ? Theme.accent : Theme.softBorder

                            Text {
                                anchors.centerIn: parent
                                text: tPreset.modelData.label
                                color: tMa.containsMouse ? Theme.accent : Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.bold: true
                            }
                            MouseArea {
                                id: tMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    TimerService.setTimerPreset(tPreset.modelData.sec)
                                    TimerService.startPauseTimer()
                                }
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: 34
                        implicitHeight: 26
                        radius: Theme.radiusSm
                        color: swMa.containsMouse
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                            : Theme.bgSurface
                        border.width: 1
                        border.color: swMa.containsMouse ? Theme.accent : Theme.softBorder

                        Text {
                            anchors.centerIn: parent
                            text: "󱎫"
                            color: swMa.containsMouse ? Theme.accent : Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                        }
                        MouseArea {
                            id: swMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: TimerService.startPauseStopwatch()
                        }
                    }
                }
            }

            // ---------------- 5. COMPACT MEDIA CARD ----------------
            Rectangle {
                visible: pop.hasMedia
                Layout.fillWidth: true
                implicitHeight: mediaCol.implicitHeight + 16
                radius: Theme.radiusMd
                color: Theme.glassCard
                border.width: 1
                border.color: Theme.softBorder

                ColumnLayout {
                    id: mediaCol
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 7

                    // MPRIS Cross-Player Switcher у шапці медіа-картки (тільки якщо >1 плеєра)
                    RowLayout {
                        visible: MediaService.players.length > 1
                        Layout.fillWidth: true
                        spacing: 4

                        Text {
                            Layout.fillWidth: true
                            text: MediaService.player ? String(MediaService.player.identity || "") : ""
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: 9
                            elide: Text.ElideRight
                        }

                        Repeater {
                            model: MediaService.players
                            delegate: Rectangle {
                                id: capSw
                                required property var modelData
                                readonly property bool selected: MediaService.activePlayerId === modelData.id
                                implicitWidth: 20
                                implicitHeight: 20
                                radius: 5
                                color: selected
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                    : (capSwMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface)
                                border.width: 1
                                border.color: selected ? Theme.accent : Theme.softBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: capSw.modelData.icon
                                    color: capSw.selected ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }

                                Rectangle {
                                    visible: capSw.modelData.isPlaying
                                    width: 4; height: 4; radius: 2
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 2
                                    color: Theme.accentGreen
                                }

                                MouseArea {
                                    id: capSwMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: MediaService.selectPlayer(capSw.modelData.id)
                                }

                                ToolTip.visible: capSwMa.containsMouse
                                ToolTip.delay: 350
                                ToolTip.text: capSw.modelData.title
                                    ? (capSw.modelData.identity + " · " + capSw.modelData.title)
                                    : capSw.modelData.identity
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            width: 44; height: 44; radius: 8
                            color: Theme.bgSurface
                            clip: true

                            Image {
                                anchors.fill: parent
                                source: MediaService.resolvedArtUrl || ""
                                sourceSize: Qt.size(96, 96)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: false
                                visible: status === Image.Ready
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: !MediaService.resolvedArtUrl
                                text: "󰎆"
                                color: Theme.accent
                                font.family: Theme.fontMono
                                font.pixelSize: 17
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: MediaService.player ? String(MediaService.player.trackTitle || "") : ""
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: MediaService.player ? String(MediaService.player.trackArtist || "") : ""
                                color: Theme.textSub
                                font.family: Theme.fontUi
                                font.weight: Theme.fontWeightRegular
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            spacing: 4

                            Repeater {
                                model: [
                                    { icon: "󰒮", act: "prev" },
                                    { icon: pop.mediaPlaying ? "󰏤" : "󰐊", act: "toggle" },
                                    { icon: "󰒭", act: "next" }
                                ]
                                delegate: Rectangle {
                                    id: mBtn
                                    required property var modelData
                                    width: 26; height: 26; radius: 13
                                    color: mBtnMa.containsMouse
                                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                        : Theme.bgSurface

                                    Text {
                                        anchors.centerIn: parent
                                        text: mBtn.modelData.icon
                                        color: mBtnMa.containsMouse ? Theme.accent : Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                    }
                                    MouseArea {
                                        id: mBtnMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            var p = MediaService.player
                                            if (!p) return
                                            if (mBtn.modelData.act === "prev") p.previous()
                                            else if (mBtn.modelData.act === "toggle") p.togglePlaying()
                                            else if (mBtn.modelData.act === "next") p.next()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Thin media position progress bar (shown when player exposes length)
                    Rectangle {
                        visible: MediaService.player && Number(MediaService.player.length || 0) > 0
                        Layout.fillWidth: true
                        height: 3
                        radius: 1.5
                        color: Theme.bgSurface
                        clip: true

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            radius: 1.5
                            color: Theme.accent
                            width: Math.max(2, parent.width * pop._mediaFrac)
                        }
                    }
                }
            }

            // ---------------- 6. COMPACT FOOTER (DASHBOARD / SETTINGS / POWER) ----------------
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: Theme.radiusSm
                    color: dashMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                    border.width: 1
                    border.color: Theme.softBorder

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 5
                        Text { text: "󰕮"; color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 12 }
                        Text { text: I18n.t("capsulepopup.open_dashboard"); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: 10; font.weight: Font.DemiBold }
                    }
                    MouseArea {
                        id: dashMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            pop.visible = false
                            pop.openDashboardRequested()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: Theme.radiusSm
                    color: ccMa.containsMouse ? Theme.glassBgHover : Theme.bgSurface
                    border.width: 1
                    border.color: Theme.softBorder

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 5
                        Text { text: "󰒓"; color: Theme.accent; font.family: Theme.fontMono; font.pixelSize: 12 }
                        Text { text: I18n.t("capsulepopup.open_settings"); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: 10; font.weight: Font.DemiBold }
                    }
                    MouseArea {
                        id: ccMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            pop.visible = false
                            pop.openControlCenterRequested()
                        }
                    }
                }

                Rectangle {
                    implicitWidth: pwrRow.implicitWidth + 18
                    implicitHeight: 30
                    radius: Theme.radiusSm
                    color: pwrMa.containsMouse
                        ? Qt.rgba(Theme.cfgError.r, Theme.cfgError.g, Theme.cfgError.b, 0.22)
                        : Theme.bgSurface
                    border.width: 1
                    border.color: pwrMa.containsMouse ? Theme.cfgError : Theme.softBorder

                    RowLayout {
                        id: pwrRow
                        anchors.centerIn: parent
                        spacing: 4
                        Text { text: "󰐥"; color: Theme.cfgError; font.family: Theme.fontMono; font.pixelSize: 12 }
                        Text { text: I18n.t("capsulepopup.open_power"); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: 10; font.weight: Font.DemiBold }
                    }
                    MouseArea {
                        id: pwrMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            pop.visible = false
                            pop.openPowerRequested()
                        }
                    }
                }
            }
        }
    }
}
