import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."

Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property string modDisplay: config && config.display ? config.display : "both"

    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)
    readonly property bool minuteOnly: root.isVertical || root.modSize === "compact"

    property string hhText: "00"
    property string mmText: "00"
    property string ddText: "01"
    property string fullDateText: ""

    function updateClock() {
        var d = new Date()
        hhText = Qt.formatDateTime(d, "hh")
        mmText = Qt.formatDateTime(d, "mm")
        ddText = Qt.formatDateTime(d, "dd")
        fullDateText = Qt.formatDateTime(d, "hh:mm  ·  ddd, d MMM")
        if (root.modSize === "compact")
            clockText.text = Qt.formatDateTime(d, "hh:mm")
        else
            clockText.text = Qt.formatDateTime(d, "hh:mm:ss  |  ddd, d MMM")
        clockTimer.interval = root.minuteOnly
            ? Math.max(1000, (60 - d.getSeconds()) * 1000 + 150)
            : 1000
    }

    onIsVerticalChanged: updateClock()
    onModSizeChanged: updateClock()

    implicitHeight: root.isVertical ? (root.modSize === "compact" ? 36 : 48) : h
    implicitWidth: clockButton.implicitWidth

    Timer {
        id: clockTimer
        // Compact and vertical modes update once per minute aligned to :00;
        // horizontal normal/expanded keep seconds. Pauses in fullscreen.
        interval: root.minuteOnly ? 60000 : 1000
        running: root.visible && !EffectGovernor.fullscreenActive
        repeat: true
        triggeredOnStart: true
        onTriggered: root.updateClock()
    }

    Button {
        id: clockButton
        anchors.fill: parent
        implicitHeight: root.implicitHeight
        implicitWidth: root.isVertical
            ? Math.min(38, root.vMaxW)
            : (clockContentRow.implicitWidth + (Config.panelIslandPadH * 2))

        scale: clockButton.pressed ? 0.94 : (clockButton.hovered ? 1.04 : 1.0)
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animUseSpring ? Theme.animNormal : Theme.animFast
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                easing.overshoot: Theme.easingOvershoot
            }
        }

        background: Rectangle {
            color: root.isVertical && clockButton.hovered ? Theme.glassBgHover : "transparent"
            border.color: root.isVertical && clockButton.hovered ? Theme.glassBorderHover : "transparent"
            border.width: root.isVertical ? 1 : 0
            radius: root.isVertical ? Theme.radiusSm : (height / 2)
            Behavior on color { ColorAnimation { duration: Theme.animFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
        }

        contentItem: Item {
            implicitWidth: root.isVertical ? clockVerticalCol.implicitWidth : clockContentRow.implicitWidth
            implicitHeight: root.isVertical ? clockVerticalCol.implicitHeight : clockContentRow.implicitHeight

            RowLayout {
                id: clockContentRow
                visible: !root.isVertical
                anchors.centerIn: parent
                spacing: 6

                Text {
                    visible: root.modDisplay !== "text"
                    text: "󰥔"
                    color: clockButton.hovered ? Theme.accent : WallpaperPaletteService.barTextColor
                    font.family: Theme.fontMono
                    font.pixelSize: Math.max(12, Math.round(root.h * 0.52))
                    Layout.alignment: Qt.AlignVCenter
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                Text {
                    id: clockText
                    visible: root.modDisplay !== "icon"
                    color: clockButton.hovered ? Theme.accent : WallpaperPaletteService.barTextColor
                    font.family: Theme.fontMono
                    font.pixelSize: root.modSize === "compact" ? 11 : 13
                    font.bold: true
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    Layout.alignment: Qt.AlignVCenter

                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }
            }

            // Compact stacked 2-line clock (+ tiny day) for vertical left/right bar
            ColumnLayout {
                id: clockVerticalCol
                visible: root.isVertical
                anchors.centerIn: parent
                spacing: 0

                Text {
                    text: root.hhText
                    color: clockButton.hovered ? Theme.accent : WallpaperPaletteService.barTextColor
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                    font.bold: true
                    lineHeight: 0.92
                    horizontalAlignment: Text.AlignHCenter
                    Layout.alignment: Qt.AlignHCenter
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                Text {
                    text: root.mmText
                    color: clockButton.hovered ? Theme.accent : WallpaperPaletteService.barSubTextColor
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    font.bold: true
                    lineHeight: 0.92
                    horizontalAlignment: Text.AlignHCenter
                    Layout.alignment: Qt.AlignHCenter
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                Text {
                    visible: root.modSize !== "compact"
                    text: root.ddText
                    color: WallpaperPaletteService.barMutedTextColor
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    font.bold: true
                    horizontalAlignment: Text.AlignHCenter
                    Layout.alignment: Qt.AlignHCenter
                }
            }
        }

        ToolTip.visible: root.isVertical && clockButton.hovered
        ToolTip.delay: 400
        ToolTip.text: root.fullDateText

        onClicked: {
            if (barWindow)
                barWindow.togglePopup("dashboard")
        }
    }

    onBarWindowChanged: {
        if (barWindow)
            barWindow.clockAnchorItem = clockButton
    }

    Component.onCompleted: {
        if (barWindow)
            barWindow.clockAnchorItem = clockButton
    }
}
