import QtQuick
import QtQuick.Controls
import ".."

// Спокійний компактний слайдер (трек 4px, бігунок 12px без тяжкого ореолу)
Slider {
    id: ctrl

    implicitHeight: 22

    background: Rectangle {
        x: ctrl.leftPadding
        y: ctrl.topPadding + ctrl.availableHeight / 2 - height / 2
        width: ctrl.availableWidth
        height: 4
        radius: 2
        color: Theme.bgSurface

        Rectangle {
            width: ctrl.visualPosition * parent.width
            height: parent.height
            radius: 2
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.85)
        }
    }

    handle: Rectangle {
        x: ctrl.leftPadding + ctrl.visualPosition * (ctrl.availableWidth - width)
        y: ctrl.topPadding + ctrl.availableHeight / 2 - height / 2
        implicitWidth: 12
        implicitHeight: 12
        radius: 6
        color: ctrl.pressed ? Theme.accentHover : Theme.text
        border.color: Theme.accent
        border.width: 1.5

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
    }
}
