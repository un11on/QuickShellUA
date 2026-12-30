import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."
import "../keyboard"

// ============================================================================
// BarKeyboardLayout — LEGO-модуль панелі з поточною розкладкою клавіатури.
//
// Єдине джерело стану — KeyboardLayout (той самий сервіс, що й у налаштуваннях):
// активний код оновлюється з подій Hyprland, без окремого опитування.
// Клік по індикатору перемикає розкладку на наступну (як і власний бінд).
// ============================================================================
Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property string modDisplay: config && config.display ? config.display : "both"
    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)

    readonly property bool indicatorEnabled: Config.keyboardIndicatorEnabled !== false
    readonly property string layoutCode: KeyboardLayout.activeDisplay
    readonly property int layoutCount: KeyboardLayout.activeLayouts
        ? KeyboardLayout.activeLayouts.length : 1
    readonly property bool canSwitch: layoutCount > 1

    visible: indicatorEnabled
    implicitHeight: indicatorEnabled ? (root.isVertical ? Math.min(26, root.h) : h) : 0
    implicitWidth: indicatorEnabled ? chip.implicitWidth : 0

    Rectangle {
        id: chip
        anchors.fill: parent
        radius: height / 2
        clip: true

        color: ma.containsMouse && root.canSwitch
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            : Theme.glassCard
        border.width: 1
        border.color: ma.containsMouse && root.canSwitch
            ? Theme.glassBorderFocus
            : Theme.glassBorder

        scale: ma.pressed ? 0.94 : (ma.containsMouse && root.canSwitch ? 1.05 : 1.0)

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animFast
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                easing.overshoot: Theme.easingOvershoot
            }
        }

        implicitWidth: root.isVertical
            ? Math.min(34, root.vMaxW)
            : (contentRow.implicitWidth + padH * 2)
        implicitHeight: root.isVertical ? Math.min(26, root.h) : root.h

        readonly property int padH: root.modSize === "compact" ? 7 : 9
        readonly property int iconSize: Math.max(11, Math.round(root.h * 0.48))
        readonly property int codeSize: root.isVertical ? 10
            : (root.modSize === "compact" ? 10
                : (root.modSize === "expanded" ? 13 : 11))

        RowLayout {
            id: contentRow
            anchors.centerIn: parent
            spacing: 4

            Text {
                visible: !root.isVertical && root.modDisplay !== "text"
                text: "󰌌"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: chip.iconSize
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                text: root.layoutCode
                color: WallpaperPaletteService.barTextColor
                font.family: Theme.fontMono
                font.pixelSize: chip.codeSize
                font.bold: true
                Layout.alignment: Qt.AlignVCenter
            }
        }

        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: root.canSwitch ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
                if (root.canSwitch)
                    KeyboardLayout.nextLayout()
            }
        }

        ToolTip.visible: root.isVertical && ma.containsMouse
        ToolTip.delay: 400
        ToolTip.text: "󰌌 " + root.layoutCode
    }
}
