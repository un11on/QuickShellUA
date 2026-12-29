import QtQuick
import "."

// Декоративний фон орбітальних вікон: зорі + туманність.
// Рендериться за один прохід на GPU через `theme_effects.frag.qsb` (30 FPS,
// замість 8 окремих 240Hz SequentialAnimation), з автоматичним fallback.
Item {
    id: root

    property bool animate: false
    readonly property bool _needsClock: root.visible && root.animate && Theme.animEnabled
    property bool _clockAcquired: false

    on_NeedsClockChanged: {
        if (_needsClock && !_clockAcquired) {
            _clockAcquired = true
            EffectGovernor.acquire()
        } else if (!_needsClock && _clockAcquired) {
            _clockAcquired = false
            EffectGovernor.release()
        }
    }

    Component.onCompleted: {
        if (_needsClock && !_clockAcquired) {
            _clockAcquired = true
            EffectGovernor.acquire()
        }
    }

    Component.onDestruction: {
        if (_clockAcquired) {
            _clockAcquired = false
            EffectGovernor.release()
        }
    }

    ShaderEffect {
        id: solarShader
        anchors.fill: parent
        visible: root.visible && status !== ShaderEffect.Error
        fragmentShader: EffectGovernor.shaderUrl

        property vector2d uSize: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real uTime: root.animate ? EffectGovernor.time : 0.0
        property real uIntensity: 0.9
        property real uParticleType: 8.0
        property real uDensity: 0.28
        property real uSpeed: 0.4
        property real uGravity: 0.0
        property real uWind: 0.0
        property real uAurora: 0.0
        property real uGlint: 0.0
        property real uAmbient: 0.0
        property real uRadius: Theme.radiusXl
        property color uColor1: Theme.solarStar
        property color uColor2: Theme.solarNebula
        property color uColor3: Theme.solarNebula2
    }

    // Static fallback if shader fails to load
    Item {
        anchors.fill: parent
        visible: root.visible && solarShader.status === ShaderEffect.Error
        layer.enabled: visible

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
    }

    ThemeEffectOverlay {
        anchors.fill: parent
        anchors.margins: 1
        radius: Math.max(0, root.radius - 1)
        maxParticles: 15
        showBorder: false
        showSnowmen: false
        visible: root.visible
        suspended: !root.visible
    }
}
