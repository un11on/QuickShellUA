import QtQuick
import "."

// Спільний перемикач для орбітальних вікон Bluetooth/Wi-Fi.
// Кольори повністю похідні від Theme, а тривалість — від Config.Animations.
Item {
    id: root

    property bool checked: false
    property bool interactive: true
    signal toggled()

    implicitWidth: 44
    implicitHeight: 24
    opacity: interactive ? 1.0 : 0.55

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: root.checked ? Theme.accent : Theme.mixBgSurfMid
        border.color: root.checked ? Theme.accent : Theme.glassBorder
        border.width: 1

        ThemeBorderGlow {
            radius: parent.radius
            active: root.checked
            hovered: switchMa.containsMouse
        }

        Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

        Rectangle {
            width: 18
            height: 18
            radius: 9
            y: 3
            x: root.checked ? parent.width - width - 3 : 3
            color: Theme.contrastText(root.checked ? Theme.accent : Theme.mixBgSurfMid)

            Behavior on x {
                NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
            }
            Behavior on color { ColorAnimation { duration: Theme.animFast } }
        }
    }

    MouseArea {
        id: switchMa
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.interactive
        cursorShape: root.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.toggled()
    }
}
