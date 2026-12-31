import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.UPower
import ".."

// ============================================================================
// BarCapsule — автономна Smart Capsule / Dynamic Island для панелі.
//
// Бюджет продуктивності:
//   • 0.0% idle GPU1: жодних repeat-таймерів, ShaderEffect чи layer.enabled.
//   • Час у спокої — Quickshell SystemClock (Minute precision).
//   • Міні-обкладинка: asynchronous: true, cache: true, sourceSize: 36×36.
// ============================================================================
Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property bool isHorizontal: !root.isVertical
    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)
    readonly property int vWidth: Math.min(Math.max(32, root.h), root.vMaxW)

    readonly property var primary: LiveActivityService.primaryItem
    readonly property bool hasActivity: primary !== null && primary !== undefined
    readonly property int totalCount: LiveActivityService.activeCount

    // True fullscreen check (mode 2 / 3 only; NEVER hides over maximized mode 1 windows like OpenCode)
    readonly property bool isFullscreen: CompositorService.active
        ? CompositorService.trueFullscreen
        : EffectGovernor.fullscreenActive
    readonly property bool animAllowed: Theme.animEnabled && !root.isFullscreen && !EffectGovernor.paused
    readonly property bool hiddenByFullscreen: Config.capsuleHideInFullscreen && root.isFullscreen
    readonly property bool hiddenByAutoHide: !root.hasActivity && Config.capsuleIdleMode === "autoHide"
    // Independent of Item.visible so BarZone can collapse/restore the Island without deadlock
    readonly property bool moduleHidden: root.hiddenByFullscreen || root.hiddenByAutoHide
    readonly property bool shouldShow: !root.moduleHidden

    // Media state
    readonly property bool hasMedia: MediaService.hasPlayer && MediaService.player
        && String(MediaService.player.trackTitle || "").trim() !== ""
    readonly property string mediaTitle: hasMedia ? String(MediaService.player.trackTitle || "").trim() : ""
    readonly property bool showingMediaIdle: !root.hasActivity && root.hasMedia
        && (Config.capsuleIdleMode === "clockMedia" || Config.capsuleIdleMode === "media")
    readonly property string mediaArtUrl: showingMediaIdle ? String(MediaService.resolvedArtUrl || "") : ""

    // Weather (reads existing cached data without triggering fetches)
    readonly property bool hasWeather: Config.capsuleShowWeather && WeatherForecastService.current !== null
    readonly property string weatherText: {
        if (!hasWeather) return ""
        var t = Math.round(Number(WeatherForecastService.current.temp || 0))
        return t + WeatherForecastService.unitSymbol
    }

    // Active workspace ID (event-driven from CompositorService)
    readonly property string activeWsLabel: {
        if (!Config.capsuleShowWorkspace || !CompositorService.activeWorkspace) return ""
        var ws = CompositorService.activeWorkspace
        return ws.id !== undefined ? String(ws.id) : String(ws.name || "")
    }

    // Conditional status micro-indicators (event-driven, zero polling)
    readonly property bool showDndDot: NotificationService.dnd === true
    readonly property bool showMuteDot: AudioService.sinkMuted === true
    readonly property bool showUnreadDot: !showDndDot && NotificationService.unreadCount > 0

    readonly property var _upDev: UPower.displayDevice
    readonly property bool _hasBatt: !!(_upDev && _upDev.ready && _upDev.isLaptopBattery)
    readonly property int _battPct: {
        if (!_hasBatt || !_upDev) return 100
        var p = Number(_upDev.percentage || 0)
        if (!isFinite(p) || p < 0) return 100
        return Math.max(0, Math.min(100, Math.round(p <= 1.0 ? p * 100 : p)))
    }
    readonly property bool _battCharging: _hasBatt && _upDev
        && (_upDev.state === UPowerDeviceState.Charging || _upDev.state === UPowerDeviceState.FullyCharged)
    readonly property bool showLowBattery: _hasBatt && !_battCharging && _battPct <= 20

    readonly property color accentTint: {
        if (!primary) return Theme.accent
        if (primary.failed) return Theme.cfgError
        if (primary.finished) return Theme.cfgSuccess
        if (primary.tint && primary.tint !== "") return Qt.color(primary.tint)
        return Theme.accent
    }

    readonly property real progressFrac: {
        if (!primary) return -1
        var p = Number(primary.progress)
        return (!isNaN(p) && p >= 0) ? Math.max(0, Math.min(1, p)) : -1
    }

    // Minute-precision clock (wakes ONCE per minute, ONLY when showing time in idle)
    SystemClock {
        id: minuteClock
        precision: SystemClock.Minutes
        enabled: root.shouldShow && !root.hasActivity && (
            Config.capsuleIdleMode === "clockMedia"
            || Config.capsuleIdleMode === "clock"
            || (Config.capsuleIdleMode === "media" && !root.hasMedia)
        )
    }

    readonly property string idleTimeText: minuteClock.date
        ? Qt.formatDateTime(minuteClock.date, "hh:mm")
        : Qt.formatDateTime(new Date(), "hh:mm")

    visible: !root.moduleHidden
    implicitHeight: root.shouldShow ? (root.isHorizontal ? root.h : Math.max(root.vWidth, verticalCol.implicitHeight + 10)) : 0
    implicitWidth: root.shouldShow
        ? (root.isHorizontal ? Math.max(48, Math.min(root.modSize === "compact" ? 230 : 340, pillRow.implicitWidth + 20)) : root.vWidth)
        : 0

    readonly property string verticalTooltipText: {
        if (root.hasActivity) {
            var t = String(root.primary.title || "")
            var d = String(root.primary.detail || "")
            return d !== "" ? (t + " · " + d) : t
        }
        if (root.hasMedia)
            return root.idleTimeText + " · " + root.mediaTitle
        if (root.hasWeather)
            return root.idleTimeText + " · " + root.weatherText
        return root.idleTimeText
    }

    Behavior on implicitWidth {
        enabled: root.animAllowed && root.shouldShow
        NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
    }

    // One-shot hover timers (only run briefly on pointer enter/leave)
    Timer {
        id: hoverOpenTimer
        interval: 200
        repeat: false
        onTriggered: {
            if (root.barWindow && Config.capsuleExpandTrigger === "hover" && !root.barWindow.capsuleOpen)
                root.barWindow.openPopup("capsule")
        }
    }

    Timer {
        id: hoverCloseTimer
        interval: 260
        repeat: false
        onTriggered: {
            if (!root.barWindow || Config.capsuleExpandTrigger !== "hover")
                return
            var pop = root.barWindow.capsuleMenu
            if (pop && pop.hovered)
                return
            if (!capsuleMa.containsMouse && root.barWindow.capsuleOpen)
                root.barWindow.capsuleOpen = false
        }
    }

    Rectangle {
        id: capsulePill
        anchors.fill: parent
        radius: root.isHorizontal ? height / 2 : Theme.radiusMd
        clip: true
        color: {
            if (root.hasActivity)
                return Qt.rgba(root.accentTint.r, root.accentTint.g, root.accentTint.b, capsuleMa.containsMouse ? 0.22 : 0.14)
            return capsuleMa.containsMouse
                ? Theme.glassBgHover
                : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.35)
        }
        border.width: 1
        border.color: root.hasActivity
            ? Qt.rgba(root.accentTint.r, root.accentTint.g, root.accentTint.b, 0.55)
            : (capsuleMa.containsMouse ? Theme.glassBorderHover : Theme.softBorder)

        Behavior on color {
            enabled: root.animAllowed
            ColorAnimation { duration: Theme.animFast }
        }
        Behavior on border.color {
            enabled: root.animAllowed
            ColorAnimation { duration: Theme.animFast }
        }

        // ---------------- HORIZONTAL CONTENT ----------------
        RowLayout {
            id: pillRow
            visible: root.isHorizontal
            anchors.centerIn: parent
            spacing: 6

            // Optional workspace micro-badge
            Rectangle {
                visible: root.activeWsLabel !== "" && !root.hasActivity
                implicitHeight: 16
                implicitWidth: Math.max(16, wsTxt.implicitWidth + 8)
                radius: 8
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                border.width: 1
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.38)
                Layout.alignment: Qt.AlignVCenter

                Text {
                    id: wsTxt
                    anchors.centerIn: parent
                    text: root.activeWsLabel
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                }
            }

            // 18x18 rounded mini cover art (when media is active in idle)
            Rectangle {
                visible: root.showingMediaIdle && root.mediaArtUrl !== ""
                width: 18; height: 18; radius: 5
                color: Theme.bgSurface
                clip: true
                Layout.alignment: Qt.AlignVCenter

                Image {
                    anchors.fill: parent
                    source: root.mediaArtUrl
                    sourceSize: Qt.size(36, 36)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }
            }

            // Leading icon / activity glyph (hidden when mini cover art is shown)
            Text {
                visible: !(root.showingMediaIdle && root.mediaArtUrl !== "")
                text: {
                    if (root.hasActivity) return root.primary.glyph || "󰐌"
                    if (root.showingMediaIdle) return "󰎆"
                    return "󰥔"
                }
                color: root.hasActivity ? root.accentTint : (capsuleMa.containsMouse ? Theme.accent : Theme.text)
                font.family: Theme.fontMono
                font.pixelSize: Math.max(12, Math.round(root.h * 0.50))
                Layout.alignment: Qt.AlignVCenter
            }

            // Primary title / idle clock or media (with clean clock fallback when media idle has no player)
            Text {
                text: {
                    if (root.hasActivity) return root.primary.title || ""
                    if (Config.capsuleIdleMode === "media")
                        return root.hasMedia ? root.mediaTitle : root.idleTimeText
                    if (Config.capsuleIdleMode === "clockMedia" && root.hasMedia)
                        return root.idleTimeText + " · " + root.mediaTitle
                    return root.idleTimeText
                }
                color: Theme.text
                font.family: root.hasActivity ? Theme.fontUi : Theme.fontMono
                font.pixelSize: root.modSize === "compact" ? 11 : 12
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                Layout.maximumWidth: root.modSize === "compact" ? 130 : 180
                Layout.alignment: Qt.AlignVCenter
            }

            // Optional detail (activity detail OR mini weather in idle)
            Text {
                visible: {
                    if (root.modSize === "compact") return false
                    if (root.hasActivity) return String(root.primary.detail || "") !== ""
                    return !root.showingMediaIdle && root.hasWeather
                }
                text: root.hasActivity ? String(root.primary.detail || "") : root.weatherText
                color: Theme.textSub
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
                elide: Text.ElideRight
                Layout.maximumWidth: 85
                Layout.alignment: Qt.AlignVCenter
            }

            // Conditional micro-indicators (ONLY shown when active)
            Text {
                visible: root.showDndDot
                text: "󰂛"
                color: Theme.cfgWarning
                font.family: Theme.fontMono
                font.pixelSize: 11
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                visible: root.showMuteDot
                text: "󰝟"
                color: Theme.cfgError
                font.family: Theme.fontMono
                font.pixelSize: 11
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                visible: root.showLowBattery
                text: "󰂃" + root._battPct + "%"
                color: Theme.cfgError
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.bold: true
                Layout.alignment: Qt.AlignVCenter
            }

            Rectangle {
                visible: root.showUnreadDot
                width: 6; height: 6; radius: 3
                color: Theme.accent
                Layout.alignment: Qt.AlignVCenter
            }

            // Counter badge (+N) when multiple live activities exist
            Rectangle {
                visible: root.totalCount > 1
                implicitHeight: 16
                implicitWidth: countTxt.implicitWidth + 10
                radius: 8
                color: root.accentTint
                Layout.alignment: Qt.AlignVCenter

                Text {
                    id: countTxt
                    anchors.centerIn: parent
                    text: "+" + (root.totalCount - 1)
                    color: Theme.contrastText(root.accentTint)
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                }
            }
        }

        // ---------------- VERTICAL CONTENT (Left / Right bar) ----------------
        ColumnLayout {
            id: verticalCol
            visible: !root.isHorizontal
            anchors.centerIn: parent
            spacing: 2

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: root.hasActivity ? (root.primary.glyph || "󰐌") : (root.hasMedia ? "󰎆" : "󰥔")
                color: root.hasActivity ? root.accentTint : Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 13
            }

            Text {
                visible: root.totalCount > 0 || root.activeWsLabel !== ""
                Layout.alignment: Qt.AlignHCenter
                text: root.totalCount > 0 ? String(root.totalCount) : root.activeWsLabel
                color: root.hasActivity ? root.accentTint : Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 9
                font.bold: true
            }

            Rectangle {
                visible: root.showDndDot || root.showMuteDot || root.showUnreadDot || root.showLowBattery
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 5
                Layout.preferredHeight: 5
                radius: 2.5
                color: (root.showMuteDot || root.showLowBattery)
                    ? Theme.cfgError
                    : (root.showDndDot ? Theme.cfgWarning : Theme.accent)
            }
        }

        ToolTip.visible: root.isVertical && capsuleMa.containsMouse && !(root.barWindow && root.barWindow.capsuleOpen)
        ToolTip.delay: 400
        ToolTip.text: root.verticalTooltipText

        // Slim bottom progress bar (no infinite animation; updates only on progress change)
        Rectangle {
            visible: root.hasActivity && !root.primary.finished
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            height: 2
            radius: 1
            color: root.accentTint
            width: root.progressFrac >= 0
                ? Math.max(4, parent.width * root.progressFrac)
                : Math.round(parent.width * 0.34)
            opacity: root.progressFrac >= 0 ? 0.95 : 0.65

            Behavior on width {
                enabled: root.animAllowed && root.progressFrac >= 0
                NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
            }
        }

        MouseArea {
            id: capsuleMa
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
                hoverOpenTimer.stop()
                hoverCloseTimer.stop()
                if (mouse.button === Qt.MiddleButton) {
                    if (MediaService.hasPlayer && MediaService.player)
                        MediaService.player.togglePlaying()
                    return
                }
                if (mouse.button === Qt.RightButton) {
                    if (root.barWindow)
                        root.barWindow.openPopup("dashboard")
                    return
                }
                if (root.barWindow)
                    root.barWindow.togglePopup("capsule")
            }
            onWheel: function(wheel) {
                var dy = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.angleDelta.x
                if (dy === 0) return
                AudioService.adjustOutputVolume(dy > 0 ? 0.05 : -0.05)
                wheel.accepted = true
            }
            onEntered: {
                hoverCloseTimer.stop()
                if (Config.capsuleExpandTrigger === "hover" && !root.isFullscreen)
                    hoverOpenTimer.restart()
            }
            onExited: {
                hoverOpenTimer.stop()
                if (Config.capsuleExpandTrigger === "hover" && root.barWindow && root.barWindow.capsuleOpen)
                    hoverCloseTimer.restart()
            }
        }
    }

    onBarWindowChanged: {
        if (barWindow) barWindow.capsuleAnchorItem = capsulePill
    }
    Component.onCompleted: {
        if (barWindow) barWindow.capsuleAnchorItem = capsulePill
    }
    Component.onDestruction: {
        hoverOpenTimer.stop()
        hoverCloseTimer.stop()
        if (barWindow && barWindow.capsuleAnchorItem === capsulePill)
            barWindow.capsuleAnchorItem = null
    }
}
