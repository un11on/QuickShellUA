import QtQuick
import QtQuick.Controls
import ".."

Slider {
    id: ctrl

    implicitHeight: 24

    background: Rectangle {
        x: ctrl.leftPadding
        y: ctrl.topPadding + ctrl.availableHeight / 2 - height / 2
        width: ctrl.availableWidth
        height: 6
        radius: 3
        color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.12)

        Rectangle {
            width: ctrl.visualPosition * parent.width
            height: parent.height
            radius: 3
            color: Theme.accent
        }
    }

    handle: Rectangle {
        x: ctrl.leftPadding + ctrl.visualPosition * (ctrl.availableWidth - width)
        y: ctrl.topPadding + ctrl.availableHeight / 2 - height / 2
        implicitWidth: 16
        implicitHeight: 16
        radius: 8
        color: ctrl.pressed ? Theme.accentHover : Theme.text
        border.color: Theme.accent
        border.width: 2

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
    }
}
