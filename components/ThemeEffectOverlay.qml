import QtQuick 2.15
import "."

Item {
    id: root

    // Controls
    property int radius: Theme.radiusXl
    property bool showParticles: true
    property bool showGlow: true
    property bool showBorder: true
    property int maxParticles: 25
    // Pause decorative repaints while a window/panel transition is running.
    property bool suspended: false

    anchors.fill: parent
    clip: true

    readonly property bool isEffectActive: Theme.effectsEnabled && !root.suspended
                                           && root.visible && root.width > 0 && root.height > 0

    // ================= 1. AMBIENT GLOW =================
    Item {
        id: ambientLayer
        anchors.fill: parent
        visible: root.showGlow && Theme.effectsEnabled && Theme.effectAmbientOpacity > 0.01
        opacity: Theme.effectAmbientOpacity

        Behavior on opacity {
            NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
        }

        // Top-right corner ambient soft glow
        Rectangle {
            width: Math.min(parent.width * 0.7, 300)
            height: Math.min(parent.height * 0.7, 300)
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: -height * 0.35
            anchors.rightMargin: -width * 0.35
            radius: width / 2
            color: "transparent"

            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Theme.effectAmbientColor
                opacity: 0.35
            }
        }

        // Bottom-left subtle counter-glow
        Rectangle {
            width: Math.min(parent.width * 0.5, 200)
            height: Math.min(parent.height * 0.5, 200)
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.bottomMargin: -height * 0.3
            anchors.leftMargin: -width * 0.3
            radius: width / 2
            color: "transparent"

            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Theme.cfgSecondaryAccent
                opacity: 0.25
            }
        }
    }

    // ================= 2. THEMATIC PARTICLES & STARFIELD =================
    Canvas {
        id: particleCanvas
        anchors.fill: parent
        visible: root.showParticles && Theme.effectParticlesEnabled
        renderTarget: Canvas.Image
        renderStrategy: Canvas.Threaded

        property var particles: []
        property int activeCount: Math.min(root.maxParticles, Theme.effectActiveParticleCount)
        property real phase: 0.0

        function resetParticle(p, fullReset) {
            p.x = Math.random() * (particleCanvas.width || 400)
            p.y = fullReset ? (Math.random() * (particleCanvas.height || 400)) : (Theme.effectGravity < 0 ? (particleCanvas.height + 10) : -10)
            var spd = Theme.effectParticleSpeed * (0.6 + Math.random() * 0.8)
            p.vx = (Math.random() - 0.5) * 0.5 + Theme.effectWind * spd
            p.vy = (Theme.effectGravity * 1.5 + (Math.random() - 0.5) * 0.4) * spd
            if (Math.abs(p.vy) < 0.2) p.vy = (Theme.effectGravity >= 0 ? 0.3 : -0.3) * spd
            p.size = (2.5 + Math.random() * 4.5) * (Theme.effectsPerformanceMode ? 0.8 : 1.0)
            p.angle = Math.random() * Math.PI * 2
            p.va = (Math.random() - 0.5) * 0.05 * spd
            p.alpha = 0.2 + Math.random() * 0.7
            p.baseAlpha = p.alpha
            p.pulseSpeed = 0.02 + Math.random() * 0.04
            p.pulse = Math.random() * Math.PI * 2
            var colors = Theme.effectParticleColors
            p.color = colors.length > 0 ? colors[Math.floor(Math.random() * colors.length)] : "#ffffff"
        }

        function initParticles() {
            var arr = []
            for (var i = 0; i < 45; i++) {
                var p = {}
                resetParticle(p, true)
                arr.push(p)
            }
            particles = arr
        }

        onWidthChanged: if (width > 0 && particles.length === 0) initParticles()
        onHeightChanged: if (height > 0 && particles.length === 0) initParticles()

        Connections {
            target: Theme
            function onActiveEffectChanged() {
                particleCanvas.initParticles()
                particleCanvas.requestPaint()
            }
        }

        Timer {
            id: animTimer
            interval: Theme.effectsPerformanceMode ? 50 : 33 // 20-30 FPS, low load mode
            repeat: true
            running: root.isEffectActive && root.showParticles && Theme.effectParticlesEnabled
            onTriggered: {
                if (!particleCanvas.visible || particleCanvas.width <= 0) return
                particleCanvas.phase += 0.03
                var count = particleCanvas.activeCount
                var w = particleCanvas.width
                var h = particleCanvas.height
                var pList = particleCanvas.particles
                if (!pList || pList.length === 0) {
                    particleCanvas.initParticles()
                    return
                }

                for (var i = 0; i < count; i++) {
                    var p = pList[i]
                    p.x += p.vx
                    p.y += p.vy
                    p.angle += p.va
                    p.pulse += p.pulseSpeed
                    p.alpha = Math.max(0.1, Math.min(1.0, p.baseAlpha + Math.sin(p.pulse) * 0.25))

                    // Wrap / recycle out-of-bounds particles
                    if (p.x < -20) p.x = w + 10
                    else if (p.x > w + 20) p.x = -10

                    if (Theme.effectGravity >= 0) {
                        if (p.y > h + 15) particleCanvas.resetParticle(p, false)
                    } else {
                        if (p.y < -15) particleCanvas.resetParticle(p, false)
                    }
                }
                particleCanvas.requestPaint()
            }
        }

        onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            if (!root.isEffectActive) return

            var count = activeCount
            var pList = particles
            if (!pList || pList.length === 0) return
            var pType = Theme.effectParticleType

            for (var i = 0; i < count; i++) {
                var p = pList[i]
                ctx.save()
                ctx.globalAlpha = p.alpha * Theme.effectsIntensity
                ctx.fillStyle = p.color
                ctx.strokeStyle = p.color

                ctx.translate(p.x, p.y)
                ctx.rotate(p.angle)

                if (pType === "leaf") {
                    // Autumn leaf shape
                    ctx.beginPath()
                    ctx.moveTo(0, -p.size * 1.4)
                    ctx.bezierCurveTo(p.size * 0.9, -p.size * 0.6, p.size * 0.9, p.size * 0.8, 0, p.size * 1.4)
                    ctx.bezierCurveTo(-p.size * 0.9, p.size * 0.8, -p.size * 0.9, -p.size * 0.6, 0, -p.size * 1.4)
                    ctx.fill()
                } else if (pType === "petal") {
                    // Spring flower petal shape
                    ctx.beginPath()
                    ctx.moveTo(0, -p.size)
                    ctx.quadraticCurveTo(p.size * 0.8, -p.size * 0.5, p.size * 0.5, p.size * 0.8)
                    ctx.quadraticCurveTo(0, p.size * 1.2, -p.size * 0.5, p.size * 0.8)
                    ctx.quadraticCurveTo(-p.size * 0.8, -p.size * 0.5, 0, -p.size)
                    ctx.fill()
                } else if (pType === "snowflake") {
                    // Winter snowflake crystal
                    var s = p.size * 0.7
                    ctx.lineWidth = 1.2
                    ctx.beginPath()
                    for (var k = 0; k < 3; k++) {
                        ctx.moveTo(-s, 0)
                        ctx.lineTo(s, 0)
                        ctx.rotate(Math.PI / 3)
                    }
                    ctx.stroke()
                } else if (pType === "star") {
                    // Space twinkling 4-point star
                    var rad = p.size * (0.8 + Math.sin(p.pulse) * 0.3)
                    ctx.beginPath()
                    ctx.moveTo(0, -rad * 1.5)
                    ctx.lineTo(rad * 0.3, -rad * 0.3)
                    ctx.lineTo(rad * 1.5, 0)
                    ctx.lineTo(rad * 0.3, rad * 0.3)
                    ctx.lineTo(0, rad * 1.5)
                    ctx.lineTo(-rad * 0.3, rad * 0.3)
                    ctx.lineTo(-rad * 1.5, 0)
                    ctx.lineTo(-rad * 0.3, -rad * 0.3)
                    ctx.closePath()
                    ctx.fill()
                } else if (pType === "glare") {
                    // Summer sun glare / water reflection cross
                    var gl = p.size * 1.2
                    ctx.lineWidth = 1.0
                    ctx.beginPath()
                    ctx.moveTo(-gl, 0)
                    ctx.lineTo(gl, 0)
                    ctx.moveTo(0, -gl)
                    ctx.lineTo(0, gl)
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.arc(0, 0, p.size * 0.4, 0, Math.PI * 2)
                    ctx.fill()
                } else {
                    // Round cosmic dust / sunbeam / pollen / plasma spark
                    ctx.beginPath()
                    ctx.arc(0, 0, p.size * 0.6, 0, Math.PI * 2)
                    ctx.fill()
                }

                ctx.restore()
            }
        }
    }

    // ================= 3. BORDER EFFECTS (NEON / ANIMATED / ICY / WARM / GRADIENT) =================
    Rectangle {
        id: borderEffectLayer
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        visible: root.showBorder && Theme.effectsEnabled
        border.width: Theme.effectBorderStyle === "neon" ? 2 : 1
        border.color: Theme.effectBorderColor

        opacity: {
            if (!Theme.effectsEnabled) return 0
            var base = Theme.effectBorderStyle === "neon" ? 0.85 : 0.6
            return base * Theme.effectsIntensity
        }

        // Pulse animation for animated, warm, neon borders
        SequentialAnimation on opacity {
            running: root.isEffectActive && Theme.effectBorderPulse
            loops: Animation.Infinite
            NumberAnimation {
                to: Math.min(1.0, (Theme.effectBorderStyle === "neon" ? 0.95 : 0.8) * Theme.effectsIntensity)
                duration: Math.max(300, Math.round(1400 / Theme.effectBorderSpeed))
                easing.type: Easing.InOutSine
            }
            NumberAnimation {
                to: Math.max(0.2, (Theme.effectBorderStyle === "neon" ? 0.5 : 0.3) * Theme.effectsIntensity)
                duration: Math.max(300, Math.round(1400 / Theme.effectBorderSpeed))
                easing.type: Easing.InOutSine
            }
        }

        Behavior on border.color {
            ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
        }
    }
}
