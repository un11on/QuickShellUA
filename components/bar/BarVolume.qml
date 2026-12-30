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
    readonly property string modDisplay: config && config.display ? config.display : "icon"

    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)
    readonly property int btnH: root.isVertical ? Math.min(root.h, root.vMaxW) : root.h
    readonly property bool iconOnly: root.isVertical || modDisplay === "icon"
    readonly property real vol: barWindow ? barWindow.vol : 0.0
    readonly property bool muted: barWindow ? barWindow.muted : false
    readonly property bool popupOpen: barWindow ? barWindow.activePopup === "audio" : false

    readonly property string volIcon: muted ? "󰖁"
        : (vol > 0.5 ? "󰕾"
        : (vol > 0 ? "󰖀" : "󰕿"))

    implicitHeight: root.btnH
    implicitWidth: root.iconOnly ? root.btnH : (volRow.implicitWidth + 14)

    Rectangle {
        id: volBtnCard
        anchors.fill: parent
        radius: height / 2
        color: (volMa.containsMouse || root.popupOpen) ? Theme.glassBgHover : "transparent"
        border.color: (volMa.containsMouse || root.popupOpen)
            ? Theme.glassBorderHover : "transparent"
        border.width: 1
        clip: true

        scale: volMa.pressed ? 0.90 : (volMa.containsMouse ? 1.06 : 1.0)
        Behavior on scale {
            NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring; easing.overshoot: 1.1 }
        }
        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        RowLayout {
            id: volRow
            anchors.centerIn: parent
            spacing: 5

            Text {
                visible: root.isVertical || root.modDisplay !== "text"
                text: root.volIcon
                color: root.muted ? Theme.accentRed : Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: Math.max(12, Math.round(root.btnH * 0.53))
                Layout.alignment: Qt.AlignVCenter
                Behavior on color { ColorAnimation { duration: Theme.animFast } }
            }

            Text {
                visible: !root.iconOnly
                text: root.muted ? I18n.t("audiocontrolpopup.muted") : (Math.round(root.vol * 100) + "%")
                color: root.muted ? Theme.accentRed : WallpaperPaletteService.barTextColor
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.bold: true
                Layout.alignment: Qt.AlignVCenter
            }
        }

        MouseArea {
            id: volMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton

            onClicked: function(mouse) {
                if (mouse.button === Qt.MiddleButton) {
                    AudioService.toggleMute(AudioService.sink)
                    return
                }
                if (barWindow && barWindow.toggleAudioMenu)
                    barWindow.toggleAudioMenu()
            }

            onWheel: function(wheel) {
                AudioService.adjustOutputVolume(wheel.angleDelta.y > 0 ? 0.05 : -0.05)
            }
        }

        ToolTip.visible: volMa.containsMouse && !root.popupOpen
        ToolTip.delay: 450
        ToolTip.text: root.muted ? I18n.t("audiocontrolpopup.muted") : (Math.round(root.vol * 100) + "%")
    }

    onBarWindowChanged: {
        if (barWindow)
            barWindow.soundAnchorItem = root
    }

    Component.onCompleted: {
        if (barWindow)
            barWindow.soundAnchorItem = root
    }
}
