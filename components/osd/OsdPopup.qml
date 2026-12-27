import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "."
import ".."

// ============================================================================
// OsdPopup — компактна click-through плашка OSD на активному моніторі Hyprland.
//
// Працює в єдиному слоті (без стосу вікон), не перехоплює фокус клавіатури
// та кліки миші (mask: Region {}), підтримує 4 позиції (bottom/top/left/right)
// із урахуванням відступів панелі та два режими: progress bar і status badge.
// ============================================================================
PanelWindow {
    id: osdWindow

    readonly property string pos: Config.osdPosition
    readonly property string panelPos: PanelController.panelPosition
    readonly property int panelInsetTop: panelPos === "top"
        ? (PanelController.panelThickness + Config.panelMarginTop) : 0
    readonly property int panelInsetBottom: panelPos === "bottom"
        ? (PanelController.panelThickness + Config.panelMarginTop) : 0
    readonly property int panelInsetLeft: panelPos === "left"
        ? (PanelController.panelWindowWidth + Config.panelMarginLeft) : 0
    readonly property int panelInsetRight: panelPos === "right"
        ? (PanelController.panelWindowWidth + Config.panelMarginRight) : 0

    readonly property var focusedScreen: {
        var focused = Hyprland.focusedMonitor
        if (focused && focused.name) {
            var screens = Quickshell.screens
            for (var i = 0; i < screens.length; ++i) {
                var cand = screens[i]
                if (cand && cand.name === focused.name)
                    return cand
            }
        }
        return PanelController.panelScreen
            ? PanelController.panelScreen
            : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
    }

    screen: focusedScreen

    property bool _closing: false
    readonly property bool _wantVisible: OsdService.visible

    on_WantVisibleChanged: {
        if (_wantVisible) {
            _closeTimer.stop()
            _closing = false
        } else if (Theme.animEnabled) {
            _closing = true
            _closeTimer.restart()
        } else {
            _closing = false
        }
    }

    Timer {
        id: _closeTimer
        interval: Math.max(20, Theme.animDurFor("popup", 160))
        repeat: false
        onTriggered: osdWindow._closing = false
    }

    visible: osdWindow._wantVisible || osdWindow._closing
    color: "transparent"

    anchors {
        top: osdWindow.pos === "top"
        bottom: osdWindow.pos === "bottom"
        left: osdWindow.pos === "left"
        right: osdWindow.pos === "right"
    }

    margins {
        top: osdWindow.pos === "top" ? (36 + osdWindow.panelInsetTop) : 0
        bottom: osdWindow.pos === "bottom" ? (44 + osdWindow.panelInsetBottom) : 0
        left: osdWindow.pos === "left" ? (32 + osdWindow.panelInsetLeft) : 0
        right: osdWindow.pos === "right" ? (32 + osdWindow.panelInsetRight) : 0
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-osd"
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Повний click-through: жодних перехоплень кліків у іграх та вікнах.
    mask: Region {}

    // Фіксовані габарити вікна з невеликим запасом під анімацію scale/slide.
    implicitWidth: 296
    implicitHeight: 74

    readonly property color stateAccent: {
        switch (OsdService.accentState) {
            case "muted":       return Theme.textMuted
            case "on":          return Theme.accentGreen
            case "off":         return Theme.textMuted
            case "overdrive":   return Theme.accentYellow
            case "saver":       return Theme.accentTeal
            case "performance": return Theme.accentPeach
            default:            return Theme.accent
        }
    }

    readonly property real slideOffsetX: {
        if (osdWindow._wantVisible) return 0
        if (osdWindow.pos === "left") return -14
        if (osdWindow.pos === "right") return 14
        return 0
    }
    readonly property real slideOffsetY: {
        if (osdWindow._wantVisible) return 0
        if (osdWindow.pos === "top") return -14
        if (osdWindow.pos === "bottom") return 14
        return 0
    }

    Item {
        id: stage
        anchors.fill: parent

        Rectangle {
            id: card
            anchors.centerIn: parent
            width: 276
            height: 56
            radius: Theme.radiusXl
            color: Theme.glassPopupSolid
            border.color: Theme.glassBorder
            border.width: 1

            opacity: osdWindow._wantVisible ? 1.0 : 0.0
            scale: osdWindow._wantVisible ? 1.0 : 0.93

            transform: Translate {
                x: osdWindow.slideOffsetX
                y: osdWindow.slideOffsetY
                Behavior on x {
                    NumberAnimation {
                        duration: Theme.animEnabled ? Theme.animDurFor("popup", 180) : 0
                        easing.type: Theme.easingStandard
                    }
                }
                Behavior on y {
                    NumberAnimation {
                        duration: Theme.animEnabled ? Theme.animDurFor("popup", 180) : 0
                        easing.type: Theme.easingStandard
                    }
                }
            }

            Behavior on opacity {
                NumberAnimation {
                    duration: Theme.animEnabled ? Theme.animDurFor("popup", 160) : 0
                    easing.type: Theme.easingStandard
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: Theme.animEnabled ? Theme.animDurFor("popup", 180) : 0
                    easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                    easing.overshoot: Theme.easingOvershoot
                }
            }

            ThemeEffectOverlay {
                radius: card.radius
                maxParticles: 10
                showWinterCap: true
                showBorder: false
                visible: osdWindow._wantVisible
            }

            ThemeBorderGlow {
                radius: card.radius
                active: osdWindow._wantVisible
                glowColor: osdWindow.stateAccent
            }

            // Тонкий верхній блік скла
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: card.radius * 0.5
                anchors.rightMargin: card.radius * 0.5
                height: 1
                color: Theme.topHighlight
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 12

                // Іконка в компактній капсулі
                Rectangle {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34
                    Layout.alignment: Qt.AlignVCenter
                    radius: Theme.radiusMd
                    color: Qt.rgba(osdWindow.stateAccent.r, osdWindow.stateAccent.g, osdWindow.stateAccent.b, 0.14)
                    border.color: Qt.rgba(osdWindow.stateAccent.r, osdWindow.stateAccent.g, osdWindow.stateAccent.b, 0.32)
                    border.width: 1

                    Behavior on color {
                        ColorAnimation { duration: Theme.animEnabled ? Theme.animFast : 0 }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: OsdService.icon
                        color: osdWindow.stateAccent
                        font.family: Theme.fontMono
                        font.pixelSize: 18

                        Behavior on color {
                            ColorAnimation { duration: Theme.animEnabled ? Theme.animFast : 0 }
                        }
                    }
                }

                // Режим 1: Прогрес-бар (Volume / Brightness / Mic)
                ColumnLayout {
                    visible: OsdService.mode === "progress"
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 5

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            Layout.fillWidth: true
                            text: OsdService.title
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            text: OsdService.percent + "%"
                            color: OsdService.muted
                                ? Theme.textMuted
                                : (OsdService.overdrive ? Theme.accentYellow : Theme.text)
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 6

                        property real baseRatio: Math.max(0, Math.min(1, OsdService.value))
                        property real overdriveRatio: OsdService.overdrive
                            ? Math.max(0, Math.min(1, (OsdService.value - 1.0) / 0.5))
                            : 0

                        Behavior on baseRatio {
                            NumberAnimation {
                                duration: Theme.animEnabled ? Theme.animDurFor("element", 120) : 0
                                easing.type: Theme.easingStandard
                            }
                        }
                        Behavior on overdriveRatio {
                            NumberAnimation {
                                duration: Theme.animEnabled ? Theme.animDurFor("element", 120) : 0
                                easing.type: Theme.easingStandard
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: 3
                            color: Theme.bgSurface
                        }

                        Rectangle {
                            width: parent.width * parent.baseRatio
                            height: parent.height
                            radius: 3
                            color: OsdService.muted ? Theme.textMuted : Theme.accent

                            Behavior on color {
                                ColorAnimation { duration: Theme.animEnabled ? Theme.animFast : 0 }
                            }
                        }

                        Rectangle {
                            visible: parent.overdriveRatio > 0.005 && !OsdService.muted
                            width: parent.width * parent.overdriveRatio
                            height: parent.height
                            radius: 3
                            color: Theme.accentYellow
                        }
                    }
                }

                // Режим 2: Статус-бейдж (Mic Mute / CapsLock / NumLock / Layout / Power Profile)
                RowLayout {
                    visible: OsdService.mode === "badge"
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 8

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            text: OsdService.title
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: OsdService.badgeSubtext.length > 0
                            Layout.fillWidth: true
                            text: OsdService.badgeSubtext
                            color: Theme.textSub
                            font.family: Theme.fontUi
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: Math.max(42, badgeLbl.implicitWidth + 16)
                        implicitHeight: 24
                        radius: Theme.radiusSm
                        color: Qt.rgba(osdWindow.stateAccent.r, osdWindow.stateAccent.g, osdWindow.stateAccent.b, 0.16)
                        border.color: Qt.rgba(osdWindow.stateAccent.r, osdWindow.stateAccent.g, osdWindow.stateAccent.b, 0.42)
                        border.width: 1

                        Text {
                            id: badgeLbl
                            anchors.centerIn: parent
                            text: OsdService.badgeText
                            color: osdWindow.stateAccent
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.bold: true
                        }
                    }
                }
            }
        }
    }
}
