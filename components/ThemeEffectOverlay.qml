import QtQuick
import "."

// ============================================================================
// ThemeEffectOverlay — GPU-прискорений шар візуальних ефектів тем.
//
// • Усі процедурні ефекти (частинки, сніг, зорі, північне сяйво, амбієнтне
//   світіння, скляний блік) рендеряться за один прохід у єдиному GLSL-шейдері
//   (`shaders/theme_effects.frag.qsb`) на GPU.
// • Частота оновлення обмежена 30 FPS (20 FPS у power-saver) через єдиний
//   спільний таймер `EffectGovernor` з автопаузою при скрытті вікна або
//   повноекранному режимі Hyprland.
// • Статичний зимовий декор (іній, снігова шапка) кешується в текстурі GPU
//   (`layer.enabled: true`) і не перемальовується щокадру.
// ============================================================================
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

    readonly property bool hasParticles: root.showParticles && Theme.effectParticlesEnabled && root.maxParticles > 0
    readonly property bool hasAurora: root.isWinter && root.showAurora && !Theme.isLightTheme
    readonly property bool hasGlint: root.isWinter && root.showGlassSheen && root.allowPulse && !EffectGovernor.lowPower
    readonly property bool hasAmbient: root.showGlow && Theme.effectsEnabled && Theme.effectAmbientOpacity > 0.01
    readonly property bool hasBorderPulse: root.showBorder && Theme.effectsEnabled && root.allowPulse && Theme.effectBorderPulse

    readonly property bool shaderVisible: root.isEffectActive
        && (root.hasParticles || root.hasAurora || root.hasGlint || root.hasAmbient)

    // Register with EffectGovernor ONLY while this overlay actually needs frames.
    readonly property bool needsClock: root.isEffectActive && Theme.animEnabled
        && (root.hasParticles || root.hasAurora || root.hasGlint || root.hasBorderPulse)
    property bool _clockAcquired: false

    onNeedsClockChanged: {
        if (needsClock && !_clockAcquired) {
            _clockAcquired = true
            EffectGovernor.acquire()
        } else if (!needsClock && _clockAcquired) {
            _clockAcquired = false
            EffectGovernor.release()
        }
    }

    Component.onCompleted: {
        if (needsClock && !_clockAcquired) {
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

    function _particleTypeCode() {
        if (!root.hasParticles)
            return 0.0
        var t = String(Theme.effectParticleType || "")
        if (t === "snowflake") return 1.0
        if (t === "star") return 2.0
        if (t === "leaf" || t === "petal") return 3.0
        if (t === "raindrop") return 4.0
        if (t === "firefly") return 5.0
        if (t === "mist") return 6.0
        return 7.0
    }

    function _primaryParticleColor() {
        var colors = Theme.effectParticleColors
        if (colors && colors.length > 0)
            return colors[0]
        return Theme.effectGlowColor
    }

    // ================= 1. UNIFIED GPU SHADER (PARTICLES + AURORA + AMBIENT + GLINT) =================
    ShaderEffect {
        id: effectShader
        anchors.fill: parent
        visible: root.shaderVisible && status !== ShaderEffect.Error
        fragmentShader: EffectGovernor.shaderUrl

        property vector2d uSize: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real uTime: EffectGovernor.time
        property real uIntensity: Theme.effectsIntensity
        property real uParticleType: root._particleTypeCode()
        property real uDensity: root.hasParticles
            ? Math.min(0.65, Math.max(0.08, Math.min(root.maxParticles, Theme.effectActiveParticleCount) / 48.0))
            : 0.0
        property real uSpeed: Theme.effectParticleSpeed
        property real uGravity: Theme.effectGravity
        property real uWind: Theme.effectWind
        property real uAurora: root.hasAurora ? 1.0 : 0.0
        property real uGlint: root.hasGlint ? 1.0 : 0.0
        property real uAmbient: root.hasAmbient ? Theme.effectAmbientOpacity : 0.0
        property color uColor1: root._primaryParticleColor()
        property color uColor2: Theme.cfgSecondaryAccent
        property color uColor3: root.hasAurora ? Theme.cfgAccent : Theme.effectAmbientColor
    }

    // Lightweight static fallback if QSB shader ever fails to load
    Item {
        id: shaderFallback
        anchors.fill: parent
        visible: root.hasAmbient && effectShader.status === ShaderEffect.Error
        opacity: Theme.effectAmbientOpacity
        layer.enabled: visible

        Rectangle {
            width: Math.min(parent.width * 0.65, 280)
            height: width
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: -height * 0.35
            anchors.rightMargin: -width * 0.35
            radius: width / 2
            color: Theme.effectAmbientColor
            opacity: 0.32
        }
    }

    // ================= 2. WINTER CORNER FROST CRYSTALS (STATIC, GPU-CACHED) =================
    Loader {
        id: frostLoader
        anchors.fill: parent
        active: root.isWinter && root.showWinterFrost
        sourceComponent: Component {
        Canvas {
            id: frostCanvas
            anchors.fill: parent
            visible: root.isWinter && root.showWinterFrost
            renderTarget: Canvas.Image
            layer.enabled: visible
            layer.smooth: true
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

        // ================= 3. WINTER TOP SNOW CAP & ICICLES (STATIC, GPU-CACHED) =================
        }
    }

    Loader {
        id: snowCapLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.min(28, Math.max(18, root.height * 0.28))
        active: root.isWinter && root.showWinterCap
        sourceComponent: Component {
        Canvas {
            id: snowCapCanvas
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: Math.min(28, Math.max(18, root.height * 0.28))
            visible: root.isWinter && root.showWinterCap
            renderTarget: Canvas.Image
            layer.enabled: visible
            layer.smooth: true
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
        }
    }

    // ================= 4. STATIC ICY TOP EDGE HIGHLIGHT =================
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: root.radius * 0.4
        anchors.rightMargin: root.radius * 0.4
        height: 1
        visible: root.isWinter && root.showGlassSheen
        color: Theme.isLightTheme
            ? Qt.rgba(0.32, 0.62, 0.86, 0.42 * Theme.effectsIntensity)
            : Qt.rgba(0.78, 0.94, 1.0, 0.36 * Theme.effectsIntensity)
    }

    // ================= 5. BORDER EFFECTS (SYNCED TO 30 FPS GOVERNOR, ZERO 240Hz ANIMATIONS) =================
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
            var isNeon = Theme.effectBorderStyle === "neon"
            if (root.hasBorderPulse && root.isEffectActive && Theme.animEnabled) {
                var hi = Math.min(1.0, (isNeon ? 0.95 : 0.8) * Theme.effectsIntensity)
                var lo = Math.max(0.2, (isNeon ? 0.5 : 0.3) * Theme.effectsIntensity)
                var wave = 0.5 + 0.5 * Math.sin(EffectGovernor.time * Math.max(0.8, Theme.effectBorderSpeed * 2.2))
                return lo + (hi - lo) * wave
            }
            var base = isNeon ? 0.85 : 0.6
            return base * Theme.effectsIntensity
        }

        Behavior on border.color {
            ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
        }
    }
}
