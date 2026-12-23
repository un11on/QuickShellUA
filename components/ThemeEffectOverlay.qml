import QtQuick 2.15
import "."

Item {
    id: root

    // Controls
    property int radius: Theme.radiusXl
    property bool showParticles: true
    property bool showGlow: true
    property bool showBorder: true
    property bool showWinterCap: false
    property bool showWinterFrost: true
    property bool showAurora: false
    property bool showGlassSheen: true
    property bool allowPulse: true
    property int maxParticles: 25
    // Pause decorative repaints while a window/panel transition is running.
    property bool suspended: false

    anchors.fill: parent
    clip: true
    // Повний click-through: декоративний шар ніколи не перехоплює кліки.
    enabled: false

    readonly property bool isEffectActive: Theme.effectsEnabled && !root.suspended
                                           && root.visible && root.width > 0 && root.height > 0
    readonly property bool isWinter: Theme.effectsEnabled && Theme.effectCategory === "winter"

    // ================= 0. WINTER AURORA (DARK WINTER THEMES) =================
    Item {
        id: auroraLayer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.min(parent.height * 0.48, 220)
        visible: root.isWinter && root.showAurora && !Theme.isLightTheme
        clip: true

        property real drift: 0.0

        SequentialAnimation on drift {
            running: auroraLayer.visible && root.isEffectActive && Theme.animEnabled && !Theme.effectsPerformanceMode
            loops: Animation.Infinite
            NumberAnimation { from: -1.0; to: 1.0; duration: 6500; easing.type: Easing.InOutSine }
            NumberAnimation { from: 1.0; to: -1.0; duration: 6500; easing.type: Easing.InOutSine }
        }

        Rectangle {
            width: parent.width * 1.15
            height: parent.height * 0.9
            x: -parent.width * 0.08 + auroraLayer.drift * 22
            y: -height * 0.35
            radius: height / 2
            opacity: Math.min(0.28, 0.20 * Theme.effectsIntensity)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.28; color: Theme.effectGlowColor }
                GradientStop { position: 0.68; color: Theme.cfgSecondaryAccent }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        Rectangle {
            width: parent.width * 0.85
            height: parent.height * 0.65
            x: parent.width * 0.12 - auroraLayer.drift * 18
            y: -height * 0.42
            radius: height / 2
            opacity: Math.min(0.22, 0.15 * Theme.effectsIntensity)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.45; color: Theme.cfgAccent }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }
    }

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
        width: Math.max(1, Math.ceil(parent.width / 2))
        height: Math.max(1, Math.ceil(parent.height / 2))
        scale: 2
        transformOrigin: Item.TopLeft
        visible: root.showParticles && Theme.effectParticlesEnabled
        renderTarget: Canvas.Image
        renderStrategy: Canvas.Threaded

        property var particles: []
        property int activeCount: Math.min(root.maxParticles, Theme.effectActiveParticleCount)
        property real phase: 0.0

        function resetParticle(p, fullReset) {
            p.x = Math.random() * (root.width || 400)
            p.y = fullReset ? (Math.random() * (root.height || 400)) : (Theme.effectGravity < 0 ? (root.height + 10) : -10)
            // Двошаровий паралакс для зимових частинок (0 = дальній, 1 = ближній)
            p.depth = Math.random() < 0.55 ? 0 : 1
            var depthScale = root.isWinter ? (p.depth === 1 ? 1.15 : 0.62) : 1.0
            var spd = Theme.effectParticleSpeed * (0.6 + Math.random() * 0.8) * (root.isWinter ? (p.depth === 1 ? 1.1 : 0.58) : 1.0)
            p.vx = (Math.random() - 0.5) * 0.45 + Theme.effectWind * spd
            p.vy = (Theme.effectGravity * 1.5 + (Math.random() - 0.5) * 0.35) * spd
            if (Math.abs(p.vy) < 0.18) p.vy = (Theme.effectGravity >= 0 ? 0.25 : -0.25) * spd
            p.size = (2.4 + Math.random() * 4.2) * depthScale * (Theme.effectsPerformanceMode ? 0.8 : 1.0)
            p.angle = Math.random() * Math.PI * 2
            p.va = (Math.random() - 0.5) * 0.045 * spd
            p.swayAmp = root.isWinter ? (p.depth === 1 ? (0.35 + Math.random() * 0.45) : (0.12 + Math.random() * 0.2)) : 0
            p.swayPhase = Math.random() * Math.PI * 2
            p.swayFreq = 0.025 + Math.random() * 0.03
            p.alpha = (root.isWinter ? (p.depth === 1 ? 0.42 : 0.18) : 0.2) + Math.random() * (root.isWinter ? (p.depth === 1 ? 0.5 : 0.32) : 0.7)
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
            interval: Theme.effectsPerformanceMode ? 80 : 66 // ~12.5-15 FPS, low load mode
            repeat: true
            running: root.isEffectActive && root.showParticles && Theme.effectParticlesEnabled && Theme.animEnabled
            onTriggered: {
                if (!particleCanvas.visible || root.width <= 0) return
                particleCanvas.phase += 0.06
                var count = particleCanvas.activeCount
                var w = root.width
                var h = root.height
                var pList = particleCanvas.particles
                if (!pList || pList.length === 0) {
                    particleCanvas.initParticles()
                    return
                }

                var isSnow = Theme.effectParticleType === "snowflake"
                // Compensate for 15 FPS vs original 30 FPS step so visual speed stays the same
                var stepMult = Theme.effectsPerformanceMode ? 1.6 : 2.0
                for (var i = 0; i < count; i++) {
                    var p = pList[i]
                    p.x += p.vx * stepMult
                    if (isSnow && p.swayAmp > 0) {
                        p.swayPhase += p.swayFreq * stepMult
                        p.x += Math.sin(p.swayPhase) * p.swayAmp * stepMult
                    }
                    p.y += p.vy * stepMult
                    p.angle += p.va * stepMult
                    p.pulse += p.pulseSpeed * stepMult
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

            ctx.save()
            ctx.scale(0.5, 0.5)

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
                } else if (pType === "raindrop") {
                    // Slanted autumn/spring raindrop streak
                    ctx.lineWidth = 1.1
                    ctx.beginPath()
                    ctx.moveTo(0, -p.size * 1.8)
                    ctx.lineTo(0, p.size * 1.8)
                    ctx.stroke()
                } else if (pType === "firefly") {
                    // Glowing summer firefly / warm hearth ember
                    var fRad = p.size * (0.7 + Math.sin(p.pulse) * 0.35)
                    ctx.save()
                    ctx.globalAlpha = ctx.globalAlpha * 0.32
                    ctx.beginPath()
                    ctx.arc(0, 0, fRad * 1.8, 0, Math.PI * 2)
                    ctx.fill()
                    ctx.restore()
                    ctx.beginPath()
                    ctx.arc(0, 0, fRad * 0.55, 0, Math.PI * 2)
                    ctx.fill()
                } else if (pType === "mist") {
                    // Soft translucent drifting autumn mist wisp
                    ctx.globalAlpha = ctx.globalAlpha * 0.35
                    ctx.beginPath()
                    ctx.ellipse(0, 0, p.size * 2.6, p.size * 1.1, 0, 0, Math.PI * 2)
                    ctx.fill()
                } else {
                    // Round cosmic dust / sunbeam / pollen / plasma spark
                    ctx.beginPath()
                    ctx.arc(0, 0, p.size * 0.6, 0, Math.PI * 2)
                    ctx.fill()
                }

                ctx.restore()
            }
            ctx.restore()
        }
    }

    // ================= 2b. WINTER CORNER FROST CRYSTALS (STATIC CANVAS) =================
    Canvas {
        id: frostCanvas
        anchors.fill: parent
        visible: root.isWinter && root.showWinterFrost
        renderTarget: Canvas.Image
        opacity: Math.min(1.0, 0.85 * Theme.effectsIntensity)

        onVisibleChanged: if (visible) requestPaint()
        onWidthChanged: if (visible) requestPaint()
        onHeightChanged: if (visible) requestPaint()

        Connections {
            target: Theme
            function onIsLightThemeChanged() { if (frostCanvas.visible) frostCanvas.requestPaint() }
            function onActiveEffectChanged() { if (frostCanvas.visible) frostCanvas.requestPaint() }
        }

        onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            if (!visible || width < 40 || height < 40) return

            var isLight = Theme.isLightTheme
            var col = isLight ? "rgba(45, 108, 162, 0.24)" : "rgba(210, 240, 255, 0.28)"
            var glowCol = isLight ? "rgba(95, 160, 215, 0.14)" : "rgba(165, 225, 255, 0.14)"
            var reach = Math.min(54, Math.min(width, height) * 0.28)

            function drawBranch(x, y, ang, len, depth) {
                if (depth <= 0 || len < 4) return
                var ex = x + Math.cos(ang) * len
                var ey = y + Math.sin(ang) * len
                ctx.beginPath()
                ctx.moveTo(x, y)
                ctx.lineTo(ex, ey)
                ctx.stroke()
                if (depth > 1) {
                    var mx = x + (ex - x) * 0.55
                    var my = y + (ey - y) * 0.55
                    drawBranch(mx, my, ang + 0.52, len * 0.48, depth - 1)
                    drawBranch(mx, my, ang - 0.52, len * 0.48, depth - 1)
                }
            }

            function drawCorner(cx, cy, baseAng) {
                var grad = ctx.createRadialGradient(cx, cy, 0, cx, cy, reach)
                grad.addColorStop(0, glowCol)
                grad.addColorStop(1, "rgba(0,0,0,0)")
                ctx.fillStyle = grad
                ctx.beginPath()
                ctx.arc(cx, cy, reach, 0, Math.PI * 2)
                ctx.fill()

                ctx.strokeStyle = col
                ctx.lineWidth = 1.0
                drawBranch(cx, cy, baseAng - 0.35, reach * 0.78, 3)
                drawBranch(cx, cy, baseAng, reach * 0.92, 3)
                drawBranch(cx, cy, baseAng + 0.35, reach * 0.72, 3)
            }

            drawCorner(4, 4, Math.PI * 0.25)
            drawCorner(width - 4, 4, Math.PI * 0.75)
            if (height >= 120) {
                drawCorner(4, height - 4, -Math.PI * 0.25)
                drawCorner(width - 4, height - 4, -Math.PI * 0.75)
            }
        }
    }

    // ================= 2c. WINTER TOP SNOW CAP & ICICLES (STATIC CANVAS) =================
    Canvas {
        id: snowCapCanvas
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.min(28, Math.max(18, root.height * 0.28))
        visible: root.isWinter && root.showWinterCap
        renderTarget: Canvas.Image
        opacity: Math.min(1.0, 0.9 * Theme.effectsIntensity)

        onVisibleChanged: if (visible) requestPaint()
        onWidthChanged: if (visible) requestPaint()

        Connections {
            target: Theme
            function onIsLightThemeChanged() { if (snowCapCanvas.visible) snowCapCanvas.requestPaint() }
            function onActiveEffectChanged() { if (snowCapCanvas.visible) snowCapCanvas.requestPaint() }
        }

        onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            if (!visible || width < 60) return

            var isLight = Theme.isLightTheme
            var compact = root.height < 100
            var capH = compact ? 4.5 : 6.5
            var pad = Math.min(root.radius * 0.6, 14)

            // Делікатні напівпрозорі бурульки під сніговою шапкою
            var icicleStep = compact ? 38 : 44
            for (var ix = pad + 18; ix < width - pad - 18; ix += icicleStep) {
                var seed = Math.abs(Math.sin(ix * 0.13))
                var iLen = (compact ? 5 : 7) + seed * (compact ? 5 : 9)
                var iW = 2.0 + seed * 1.8
                var grad = ctx.createLinearGradient(ix, capH - 1, ix, capH + iLen)
                if (isLight) {
                    grad.addColorStop(0, "rgba(130, 185, 225, 0.42)")
                    grad.addColorStop(1, "rgba(130, 185, 225, 0.04)")
                } else {
                    grad.addColorStop(0, "rgba(205, 240, 255, 0.42)")
                    grad.addColorStop(1, "rgba(160, 220, 255, 0.04)")
                }
                ctx.fillStyle = grad
                ctx.beginPath()
                ctx.moveTo(ix - iW, capH - 1)
                ctx.lineTo(ix + iW, capH - 1)
                ctx.lineTo(ix, capH + iLen)
                ctx.closePath()
                ctx.fill()
            }

            // М'яка хвиляста снігова шапка вздовж верхньої кромки
            ctx.beginPath()
            ctx.moveTo(pad, 0)
            ctx.lineTo(width - pad, 0)
            var waveCount = Math.max(4, Math.round((width - pad * 2) / 56))
            var segW = (width - pad * 2) / waveCount
            ctx.lineTo(width - pad, capH * 0.7)
            for (var w = waveCount - 1; w >= 0; w--) {
                var x1 = pad + (w + 0.5) * segW
                var x0 = pad + w * segW
                var dip = capH * (0.75 + 0.35 * ((w % 2 === 0) ? 1 : 0.45))
                ctx.quadraticCurveTo(x1, dip, x0, capH * 0.65)
            }
            ctx.closePath()

            if (isLight) {
                // Легка крижана тінь, щоб сніг читався на світлих зимових темах
                ctx.strokeStyle = "rgba(55, 115, 165, 0.24)"
                ctx.lineWidth = 1.0
                ctx.stroke()
            }
            var snowGrad = ctx.createLinearGradient(0, 0, 0, capH + 2)
            snowGrad.addColorStop(0, isLight ? "rgba(255, 255, 255, 0.88)" : "rgba(235, 248, 255, 0.55)")
            snowGrad.addColorStop(1, isLight ? "rgba(225, 242, 255, 0.52)" : "rgba(190, 230, 255, 0.16)")
            ctx.fillStyle = snowGrad
            ctx.fill()
        }
    }

    // ================= 2d. ICY TOP HIGHLIGHT & RARE GLASS GLINT =================
    Item {
        id: sheenLayer
        anchors.fill: parent
        visible: root.isWinter && root.showGlassSheen
        clip: true

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: root.radius * 0.4
            anchors.rightMargin: root.radius * 0.4
            height: 1
            color: Theme.isLightTheme
                ? Qt.rgba(0.32, 0.62, 0.86, 0.42 * Theme.effectsIntensity)
                : Qt.rgba(0.78, 0.94, 1.0, 0.36 * Theme.effectsIntensity)
        }

        Rectangle {
            id: glassGlint
            width: 56
            height: parent.height * 1.6
            y: -parent.height * 0.3
            x: -width * 2
            rotation: 20
            opacity: Theme.isLightTheme ? 0.14 : 0.08
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.5; color: "#e6f7ff" }
                GradientStop { position: 1.0; color: "transparent" }
            }

            SequentialAnimation on x {
                running: sheenLayer.visible && root.isEffectActive && root.allowPulse && Theme.animEnabled && !Theme.effectsPerformanceMode
                loops: Animation.Infinite
                PauseAnimation { duration: 7500 }
                NumberAnimation {
                    from: -glassGlint.width * 2
                    to: sheenLayer.width + glassGlint.width * 2
                    duration: 1450
                    easing.type: Easing.InOutQuad
                }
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
            running: root.isEffectActive && root.allowPulse && Theme.effectBorderPulse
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
