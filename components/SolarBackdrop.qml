import QtQuick
import "."

// Декоративний фон орбітальних вікон: зорі + туманність.
// Кольори беруться з Theme, рух — лише коли Theme.animEnabled.
Item {
    id: root

    property bool animate: false

    Repeater {
        model: [
            { nx: 0.09, ny: 0.16, s: 2.0, dur: 2400 },
            { nx: 0.22, ny: 0.31, s: 1.5, dur: 3100 },
            { nx: 0.84, ny: 0.21, s: 2.0, dur: 2800 },
            { nx: 0.91, ny: 0.62, s: 2.5, dur: 2100 },
            { nx: 0.15, ny: 0.74, s: 1.5, dur: 3500 },
            { nx: 0.72, ny: 0.83, s: 2.0, dur: 2600 },
            { nx: 0.48, ny: 0.10, s: 1.5, dur: 3300 },
            { nx: 0.63, ny: 0.45, s: 1.5, dur: 2900 }
        ]

        delegate: Rectangle {
            x: modelData.nx * root.width
            y: modelData.ny * root.height
            width: modelData.s
            height: modelData.s
            radius: modelData.s / 2
            color: Theme.solarStar
            opacity: 0.55

            SequentialAnimation on opacity {
                running: root.animate
                loops: Animation.Infinite
                NumberAnimation { to: 0.15; duration: modelData.dur; easing.type: Easing.InOutQuad }
                NumberAnimation { to: 0.75; duration: modelData.dur; easing.type: Easing.InOutQuad }
            }
        }
    }

    Rectangle {
        width: Math.min(root.width * 0.62, 300)
        height: width
        radius: width / 2
        anchors.centerIn: parent
        color: Theme.solarNebula
    }

    Rectangle {
        width: Math.min(root.width * 0.38, 190)
        height: width
        radius: width / 2
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: -root.height * 0.08
        color: Theme.solarNebula2
    }

    ThemeEffectOverlay {
        radius: Theme.radiusXl
        maxParticles: 15
        showBorder: false
        visible: root.visible
    }
}
