import QtQuick
import QtQuick.Controls
import "."

// Компактний слайдер у стилі Dashboard: тонка доріжка, бігунок росте
// при наведенні. Використовується для гучності виводу, входу та потоків.
Slider {
    id: ms

    property real external: 0
    property bool hold: true
    property color fill: Theme.accent
    property bool trackDim: false

    from: 0.0
    to: 1.5
    stepSize: 0.01
    topPadding: 7
    bottomPadding: 7

    Binding on value {
        value: ms.external
        when: !ms.pressed && ms.hold
    }

    background: Rectangle {
        x: ms.leftPadding
        y: ms.topPadding + ms.availableHeight / 2 - height / 2
        width: ms.availableWidth
        height: 6
        radius: 3
        color: Theme.bgSurface
        border.color: Theme.glassBorder
        border.width: 1

        Rectangle {
            width: Math.max(0, Math.min(parent.width, ms.visualPosition * parent.width))
            height: parent.height
            radius: 3
            color: ms.trackDim ? Theme.textMuted : ms.fill
            Behavior on color { ColorAnimation { duration: Theme.animFast } }
        }
    }

    handle: Rectangle {
        x: ms.leftPadding + ms.visualPosition * (ms.availableWidth - width)
        y: ms.topPadding + ms.availableHeight / 2 - height / 2
        implicitWidth: ms.pressed || ms.hovered ? 16 : 12
        implicitHeight: ms.pressed || ms.hovered ? 16 : 12
        radius: height / 2
        color: ms.pressed ? Theme.accentHover : Theme.text
        border.color: ms.trackDim ? Theme.textMuted : ms.fill
        border.width: 2

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on implicitWidth { NumberAnimation { duration: Theme.animFast } }
        Behavior on implicitHeight { NumberAnimation { duration: Theme.animFast } }
    }
}
