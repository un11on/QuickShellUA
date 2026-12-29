import QtQuick
import "."

// ============================================================================
// GradientBg — спокійний статичний градієнт для основної площини вікна (0% idle).
// Кореневий Rectangle (color: transparent, border.width: 0) зберігає сумісність
// із компонентами, які задають radius / border.width: 0, без подвійної рамки
// й без овердро при enabled=false. Сувора непрозорість (alpha = 1.0) при 1.00.
// ============================================================================
Rectangle {
    id: root
    clip: true
    color: "transparent"
    border.width: 0
    border.color: "transparent"

    property bool enabled: false
    property real intensity: 1.0
    property string target: "bg"
    property color solidColor: Theme.glassCard

    readonly property bool hasColor3: String(Config.themeGradientColor3 || "").trim() !== ""
    readonly property real gradAlpha: Theme.glassOpacity >= 0.995 ? 1.0 : Math.min(1.0, Theme.glassOpacity)
    readonly property int gradOrientation: String(Config.themeGradientDirection || "horizontal") === "vertical"
        ? Gradient.Vertical : Gradient.Horizontal

    function _withAlpha(col) {
        var c = Qt.color(col)
        return Qt.rgba(c.r, c.g, c.b, root.gradAlpha)
    }

    readonly property color rawC1: Theme._gradIntensify(Theme.cfgGradientColor1, root.intensity)
    readonly property color rawC2: Theme._gradIntensify(Theme.cfgGradientColor2, root.intensity)
    readonly property color rawMid: root.hasColor3
        ? Theme._gradIntensify(Theme.cfgGradientColor3, root.intensity)
        : Theme._mix(rawC1, rawC2, 0.5)

    readonly property color stop0: _withAlpha(rawC1)
    readonly property color stopMid: _withAlpha(rawMid)
    readonly property color stop1: _withAlpha(rawC2)

    Rectangle {
        visible: root.enabled
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, root.radius - 1)
        gradient: Gradient {
            orientation: root.gradOrientation
            GradientStop { position: 0.0; color: root.stop0 }
            GradientStop { position: 0.5; color: root.stopMid }
            GradientStop { position: 1.0; color: root.stop1 }
        }
    }
}
