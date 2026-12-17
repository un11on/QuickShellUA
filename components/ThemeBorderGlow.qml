import QtQuick 2.15
import "."

Item {
    id: root

    property int radius: Theme.radiusMd
    property bool active: false
    property bool hovered: false
    property bool isButton: false
    property color glowColor: Theme.effectGlowColor
    property color borderColor: Theme.effectBorderColor

    anchors.fill: parent
    z: 1

    readonly property bool shouldGlow: Theme.effectsEnabled && (root.active || root.hovered)

    // Outer subtle ambient glow when hovered/active
    Rectangle {
        id: glowAura
        anchors.fill: parent
        anchors.margins: -1
        radius: root.radius + 1
        color: "transparent"
        border.color: root.glowColor
        border.width: Theme.effectBorderStyle === "neon" ? 2 : 1
        opacity: {
            if (!Theme.effectsEnabled) return 0.0
            if (root.active) return Math.min(1.0, 0.75 * Theme.effectsIntensity)
            if (root.hovered) return Math.min(0.9, 0.55 * Theme.effectsIntensity)
            return 0.0
        }

        Behavior on opacity {
            NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
        }
        Behavior on border.color {
            ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
        }
    }

    // Corner / edge highlight shine
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.color: Theme.effectBorderColor
        border.width: 1
        opacity: {
            if (!Theme.effectsEnabled) return 0.0
            if (root.active) return 0.5 * Theme.effectsIntensity
            if (root.hovered) return 0.35 * Theme.effectsIntensity
            // Idle state: subtle accent edge for neon and icy styles
            if (Theme.effectBorderStyle === "neon" || Theme.effectBorderStyle === "icy")
                return 0.2 * Theme.effectsIntensity
            return 0.0
        }

        Behavior on opacity {
            NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
        }
    }
}
