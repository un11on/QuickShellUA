import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Quickshell
import Quickshell.Hyprland
import ".."

Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property string modDisplay: config && config.display ? config.display : "both"

    readonly property string winTitle: {
        if (Hyprland.activeToplevel && Hyprland.activeToplevel.title)
            return Hyprland.activeToplevel.title
        return ""
    }

    readonly property string winAppId: {
        if (Hyprland.activeToplevel && Hyprland.activeToplevel.appId)
            return Hyprland.activeToplevel.appId
        return ""
    }

    readonly property string displayTitle: winTitle.length > 0 ? winTitle : (winAppId.length > 0 ? winAppId : "Hyprland")

    readonly property int maxW: {
        if (modSize === "compact") return 120
        if (modSize === "expanded") return 360
        return 220
    }

    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)
    readonly property int vSize: Math.min(root.h, root.vMaxW)

    implicitHeight: root.isVertical ? root.vSize : h
    implicitWidth: root.isVertical ? root.vSize : Math.min(maxW, cardRow.implicitWidth + 16)

    Rectangle {
        id: winCard
        anchors.fill: parent
        radius: height / 2
        readonly property bool isSolidBar: Config.panelBarStyle === "solid"
        color: winMa.containsMouse ? Theme.glassBgHover : (isSolidBar ? "transparent" : Theme.glassCard)
        border.color: winMa.containsMouse ? Theme.glassBorderHover : (isSolidBar ? "transparent" : Theme.glassBorder)
        border.width: 1
        clip: true

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        RowLayout {
            id: cardRow
            anchors.centerIn: parent
            anchors.fill: parent
            anchors.leftMargin: root.isVertical ? 0 : 8
            anchors.rightMargin: root.isVertical ? 0 : 8
            spacing: 6

            Text {
                visible: root.isVertical || root.modDisplay !== "text"
                text: "󰖲"
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: Math.max(11, Math.round(root.h * 0.5))
                horizontalAlignment: Text.AlignHCenter
                Layout.fillWidth: root.isVertical
                Layout.alignment: Qt.AlignCenter
            }

            Text {
                visible: !root.isVertical && root.modDisplay !== "icon"
                text: root.displayTitle
                color: WallpaperPaletteService.barTextColor
                font.family: Theme.fontMono
                font.pixelSize: root.modSize === "compact" ? 11 : 12
                font.bold: true
                elide: Text.ElideRight
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
            }
        }

        MouseArea {
            id: winMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
        }

        ToolTip.visible: root.isVertical && winMa.containsMouse
        ToolTip.delay: 400
        ToolTip.text: root.displayTitle
    }

    Timer {
        id: refreshDebounce
        interval: 60
        repeat: false
        onTriggered: Hyprland.refreshToplevels()
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            var name = event ? event.name : ""
            if (name === "activewindow" || name === "activewindowv2" || name === "windowtitle" || name === "windowtitlev2") {
                refreshDebounce.restart()
            }
        }
    }
}
