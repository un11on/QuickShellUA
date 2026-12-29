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
    property bool showSnowmen: true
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

    readonly property bool isEffectActive: (Theme.effectsEnabled || Theme.winterAtmosphereEnabled) && !root.suspended
                                           && root.visible && root.width > 0 && root.height > 0
    readonly property bool isWinter: Theme.winterActive
    readonly property string winterVariant: {
        if (Theme.winterAtmosphereEnabled) {
            var p = Theme.winterEffectivePreset
            if (p === "festive") return "garland"
            if (p === "aurora") return "aurora"
            if (p === "polar") return "starry"
            return Theme.isLightTheme ? "light_crystal" : "crystal"
        }
        return Theme.winterVariant
    }
    readonly property bool showFestiveGarland: root.isEffectActive && Theme.winterGarlandActive
    readonly property bool showAuroraCurtain: root.isEffectActive && Theme.winterAuroraActive && !Theme.isLightTheme
    readonly property bool showCrystalCap: root.isEffectActive && Theme.winterFrostCapsActive
                                           && (root.showWinterCap || root.height >= 90)
    readonly property bool showMiniSnowman: root.isEffectActive && Theme.winterSnowmenActive
                                            && root.showSnowmen && root.allowPulse && root.height >= 380 && root.width >= 380
    readonly property bool animateGarland: root.showFestiveGarland && (root.allowPulse || Theme.winterAtmosphereEnabled)

    readonly property bool hasParticles: root.showParticles && root.maxParticles > 0
        && (Theme.winterSnowfallActive || Theme.effectParticlesEnabled)
    readonly property bool hasAurora: root.isWinter && root.showAurora && !Theme.isLightTheme
    readonly property bool hasGlint: root.isWinter && root.showGlassSheen && root.allowPulse && !EffectGovernor.lowPower
    readonly property bool hasAmbient: root.showGlow && Theme.effectsEnabled && Theme.effectAmbientOpacity > 0.01
    readonly property bool hasBorderPulse: root.showBorder && Theme.effectsEnabled && root.allowPulse && Theme.effectBorderPulse

    property Item _fastParticles: null
    readonly property bool usingFastParticles: _fastParticles !== null
    readonly property string _fastMode: {
        if (Theme.winterSnowfallActive)
            return Config.winterAtmosphereParticleMode
        var t = String(Theme.effectParticleType || "")
        if (t === "raindrop") return "rain"
        if (t === "leaf" || t === "petal") return "sakura"
        if (t === "firefly") return "fireflies"
        if (t === "snowflake") return "snow"
        return ""
    }
    readonly property bool fastParticlesActive: root.isEffectActive && root.hasParticles
        && root.usingFastParticles && root._fastMode !== ""

    readonly property bool shaderVisible: root.isEffectActive
        && ((root.hasParticles && !root.fastParticlesActive) || root.hasAurora || root.hasGlint || root.hasAmbient)

    // Register with EffectGovernor ONLY while this overlay actually needs shader/garland clock frames.
    readonly property bool needsClock: root.isEffectActive && Theme.animEnabled
        && ((root.hasParticles && !root.fastParticlesActive) || root.hasAurora || root.hasGlint || root.hasBorderPulse
            || root.animateGarland || (root.allowPulse && root.showAuroraCurtain))
    property bool _clockAcquired: false

    function _tryLoadFastParticles() {
        if (root._fastParticles !== null)
            return
        try {
            var obj = Qt.createQmlObject(
                'import QtQuick\nimport QsuaFast 1.0\nFastParticles { anchors.fill: parent }',
                fastOverlayHost,
                "FastOverlayParticlesDynamic"
            )
            if (obj)
                root._fastParticles = obj
        } catch (e) {
            root._fastParticles = null
        }
    }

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
        _tryLoadFastParticles()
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
        if (root._fastParticles !== null) {
            root._fastParticles.destroy()
            root._fastParticles = null
        }
    }

    function _clipRoundedRect(ctx, w, h, r, topOnly) {
        var rad = Math.max(0, Math.min(r, w * 0.5, topOnly ? h : h * 0.5))
        if (rad < 0.5)
            return
        ctx.beginPath()
        ctx.moveTo(rad, 0)
        ctx.lineTo(w - rad, 0)
        ctx.arcTo(w, 0, w, rad, rad)
        if (topOnly) {
            ctx.lineTo(w, h)
            ctx.lineTo(0, h)
        } else {
            ctx.lineTo(w, h - rad)
            ctx.arcTo(w, h, w - rad, h, rad)
            ctx.lineTo(rad, h)
            ctx.arcTo(0, h, 0, h - rad, rad)
        }
        ctx.lineTo(0, rad)
        ctx.arcTo(0, 0, rad, 0, rad)
        ctx.closePath()
        ctx.clip()
    }

    function _particleTypeCode() {
        if (!root.hasParticles)
            return 0.0
        if (Theme.winterSnowfallActive)
            return 1.0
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
        if (Theme.winterSnowfallActive)
            return Theme.isLightTheme ? Qt.color("#4c8ec4") : Qt.color("#eef7ff")
        var colors = Theme.effectParticleColors
        if (colors && colors.length > 0)
            return colors[0]
        return Theme.effectGlowColor
    }

    // ================= 1A. NATIVE C++ FASTPARTICLES FOR WINDOW OVERLAYS =================
    Item {
        id: fastOverlayHost
        anchors.fill: parent
        visible: root.fastParticlesActive
    }

    Binding { target: root._fastParticles; property: "mode"; value: root._fastMode !== "" ? root._fastMode : "snow"; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "count"; value: Math.max(10, Math.min(root.maxParticles, EffectGovernor.lowPower ? 16 : 36)); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "speed"; value: Theme.winterSnowfallActive ? (0.85 * Theme.winterSnowSpeed) : Theme.effectParticleSpeed; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "wind"; value: Theme.effectWind; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "color"; value: root._primaryParticleColor(); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "secondaryColor"; value: Theme.cfgSecondaryAccent; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "running"; value: root.fastParticlesActive; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "paused"; value: !root.fastParticlesActive || EffectGovernor.paused || !Theme.animEnabled; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "targetFps"; value: EffectGovernor.lowPower ? 30 : 60; when: root.usingFastParticles }

    // ================= 1B. UNIFIED GPU SHADER (AURORA + AMBIENT + GLINT + FALLBACK PARTICLES) =================
    ShaderEffect {
        id: effectShader
        anchors.fill: parent
        visible: root.shaderVisible && status !== ShaderEffect.Error
        fragmentShader: EffectGovernor.shaderUrl

        property vector2d uSize: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real uTime: EffectGovernor.time
        property real uIntensity: Theme.winterSnowfallActive
            ? Math.max(Theme.effectsIntensity, Theme.winterIntensityScale)
            : Theme.effectsIntensity
        property real uParticleType: root.fastParticlesActive ? 0.0 : root._particleTypeCode()
        property real uDensity: {
            if (!root.hasParticles) return 0.0
            if (Theme.winterSnowfallActive) {
                var baseD = Config.winterAtmosphereIntensity === "gentle" ? 0.34
                          : (Config.winterAtmosphereIntensity === "max" ? 0.65 : 0.48)
                return EffectGovernor.lowPower ? Math.min(baseD, 0.36) : baseD
            }
            return Math.min(0.65, Math.max(0.08, Math.min(root.maxParticles, Theme.effectActiveParticleCount) / 48.0))
        }
        property real uSpeed: Theme.winterSnowfallActive
            ? (0.95 * Theme.winterSnowSpeed)
            : Theme.effectParticleSpeed
        property real uGravity: Theme.winterSnowfallActive ? 0.85 : Theme.effectGravity
        property real uWind: Theme.effectWind
        property real uAurora: root.hasAurora ? 1.0 : 0.0
        property real uGlint: root.hasGlint ? 1.0 : 0.0
        property real uAmbient: root.hasAmbient ? Theme.effectAmbientOpacity : 0.0
        property real uRadius: root.radius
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

    // ================= 2. WINTER CORNER CRYSTALS / STARS / PINE ACCENTS (STATIC, GPU-CACHED) =================
    Loader {
        id: frostLoader
        anchors.fill: parent
        active: root.isEffectActive && Theme.winterFrostCapsActive && root.showWinterFrost
        sourceComponent: Component {
        Canvas {
            id: frostCanvas
            anchors.fill: parent
            visible: root.isEffectActive && Theme.winterFrostCapsActive && root.showWinterFrost
            renderTarget: Canvas.Image
            opacity: Math.min(1.0, 0.90 * Theme.effectsIntensity)

            onVisibleChanged: if (visible) requestPaint()
            onWidthChanged: if (visible) requestPaint()
            onHeightChanged: if (visible) requestPaint()

            Connections {
                target: Theme
                function onIsLightThemeChanged() { if (frostCanvas.visible) frostCanvas.requestPaint() }
                function onActiveEffectChanged() { if (frostCanvas.visible) frostCanvas.requestPaint() }
                function onWinterVariantChanged() { if (frostCanvas.visible) frostCanvas.requestPaint() }
            }

            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                if (!visible || width < 48 || height < 44) return

                ctx.save()
                root._clipRoundedRect(ctx, width, height, root.radius, false)
                var isLight = Theme.isLightTheme
                var variant = Theme.winterVariant

                function drawHexSnowflake(cx, cy, r, col, lw) {
                    ctx.save()
                    ctx.translate(cx, cy)
                    ctx.strokeStyle = col
                    ctx.lineWidth = lw
                    ctx.lineCap = "round"
                    for (var i = 0; i < 6; ++i) {
                        var a = i * Math.PI / 3
                        var ex = Math.cos(a) * r
                        var ey = Math.sin(a) * r
                        ctx.beginPath()
                        ctx.moveTo(0, 0)
                        ctx.lineTo(ex, ey)
                        ctx.stroke()
                        // Crisp crystalline chevrons at 55% and 80%
                        for (var k = 0; k < 2; ++k) {
                            var frac = k === 0 ? 0.52 : 0.78
                            var bLen = r * (k === 0 ? 0.34 : 0.20)
                            var mx = Math.cos(a) * r * frac
                            var my = Math.sin(a) * r * frac
                            ctx.beginPath()
                            ctx.moveTo(mx, my)
                            ctx.lineTo(mx + Math.cos(a + 0.65) * bLen, my + Math.sin(a + 0.65) * bLen)
                            ctx.moveTo(mx, my)
                            ctx.lineTo(mx + Math.cos(a - 0.65) * bLen, my + Math.sin(a - 0.65) * bLen)
                            ctx.stroke()
                        }
                    }
                    ctx.restore()
                }

                function drawFourPointStar(cx, cy, r, col) {
                    ctx.fillStyle = col
                    ctx.beginPath()
                    ctx.moveTo(cx, cy - r)
                    ctx.lineTo(cx + r * 0.24, cy - r * 0.24)
                    ctx.lineTo(cx + r, cy)
                    ctx.lineTo(cx + r * 0.24, cy + r * 0.24)
                    ctx.lineTo(cx, cy + r)
                    ctx.lineTo(cx - r * 0.24, cy + r * 0.24)
                    ctx.lineTo(cx - r, cy)
                    ctx.lineTo(cx - r * 0.24, cy - r * 0.24)
                    ctx.closePath()
                    ctx.fill()
                }

                if (variant === "starry") {
                    // Polar Night: soft lunar top rim halo + crisp gold & silver 4-point star sparkles
                    var lun = ctx.createLinearGradient(0, 0, width, 0)
                    lun.addColorStop(0, "rgba(184, 220, 255, 0.04)")
                    lun.addColorStop(0.5, "rgba(255, 217, 138, 0.22)")
                    lun.addColorStop(1, "rgba(184, 220, 255, 0.04)")
                    ctx.fillStyle = lun
                    ctx.fillRect(Math.min(root.radius, 14), 1, Math.max(0, width - Math.min(root.radius, 14) * 2), 2)

                    drawFourPointStar(18, 16, 6.5, "rgba(255, 217, 138, 0.55)")
                    drawFourPointStar(34, 11, 3.5, "rgba(184, 220, 255, 0.45)")
                    drawFourPointStar(width - 18, 16, 6.5, "rgba(184, 220, 255, 0.55)")
                    drawFourPointStar(width - 34, 11, 3.5, "rgba(255, 217, 138, 0.45)")
                } else if (variant === "garland") {
                    // Winter Pine: subtle golden-emerald corner sparkles (garland is drawn in garlandLoader)
                    drawFourPointStar(16, height - 16, 5.0, "rgba(242, 201, 125, 0.42)")
                    drawFourPointStar(width - 16, height - 16, 5.0, "rgba(95, 214, 168, 0.40)")
                } else if (variant === "aurora") {
                    // Northern Lights: polar star glints near corners (aurora ribbon in auroraCurtainLoader)
                    drawFourPointStar(18, 15, 5.5, "rgba(78, 242, 196, 0.55)")
                    drawFourPointStar(width - 18, 15, 5.5, "rgba(167, 139, 250, 0.55)")
                } else {
                    // Arctic Frost & Light Winter: crisp geometric hexagonal ice crystals (NO blurry cobwebs!)
                    var mainCol = isLight ? "rgba(24, 98, 156, 0.32)" : "rgba(205, 240, 255, 0.42)"
                    var subCol = isLight ? "rgba(42, 124, 176, 0.22)" : "rgba(125, 211, 252, 0.28)"
                    var rBig = Math.min(18, Math.max(10, Math.min(width, height) * 0.14))
                    var rSm = rBig * 0.55
                    drawHexSnowflake(18, 18, rBig, mainCol, 1.15)
                    drawHexSnowflake(38, 12, rSm, subCol, 0.9)
                    drawHexSnowflake(width - 18, 18, rBig, mainCol, 1.15)
                    drawHexSnowflake(width - 38, 12, rSm, subCol, 0.9)
                    if (height >= 140) {
                        drawHexSnowflake(16, height - 16, rSm, subCol, 0.95)
                        drawHexSnowflake(width - 16, height - 16, rSm, subCol, 0.95)
                    }
                }
                ctx.restore()
            }
        }
        }
    }

    // ================= 3. FESTIVE WARM GARLAND (WINTER PINE / OPTIONAL ALL WINTER) =================
    HoverHandler {
        id: garlandHover
        enabled: root.showFestiveGarland
    }

    Loader {
        id: garlandLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: root.height < 64 ? Math.min(30, root.height) : 40
        active: root.showFestiveGarland
        sourceComponent: Component {
        Canvas {
            id: garlandCanvas
            anchors.fill: parent
            visible: root.showFestiveGarland
            renderTarget: Canvas.Image
            opacity: Math.min(1.0, 0.96 * Theme.winterIntensityScale)

            Connections {
                target: EffectGovernor
                enabled: root.animateGarland && root.needsClock
                function onTimeChanged() {
                    if (garlandCanvas.visible && garlandCanvas.width > 40)
                        garlandCanvas.requestPaint()
                }
            }

            Connections {
                target: Theme
                function onWinterGarlandPaletteChanged() { if (garlandCanvas.visible) garlandCanvas.requestPaint() }
                function onWinterIntensityScaleChanged() { if (garlandCanvas.visible) garlandCanvas.requestPaint() }
                function onAccentChanged() { if (garlandCanvas.visible) garlandCanvas.requestPaint() }
                function onAccentSecondaryChanged() { if (garlandCanvas.visible) garlandCanvas.requestPaint() }
                function onIsLightThemeChanged() { if (garlandCanvas.visible) garlandCanvas.requestPaint() }
            }

            onWidthChanged: if (visible) requestPaint()
            onVisibleChanged: if (visible) requestPaint()
            Component.onCompleted: if (visible) requestPaint()

            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                if (!visible || width < 60) return

                ctx.save()
                root._clipRoundedRect(ctx, width, height, root.radius, height < root.height - 1)
                var t = EffectGovernor.time * Math.max(0.45, Theme.effectsSpeed)
                var scale = Theme.winterIntensityScale
                var compact = root.height < 64
                var pad = compact ? 14 : Math.min(Math.max(root.radius * 0.75, 14), 24)
                var span = Math.max(20, width - pad * 2)
                var count = compact
                    ? Math.max(16, Math.min(26, Math.round(span / 82)))
                    : Math.max(8, Math.min(14, Math.round(span / 52)))
                var topY = compact ? 1.5 : 2.5
                var sag = compact ? 7.5 : 9.5

                // Delicately dimmed inside windows/popups so header text always stays crisp
                ctx.globalAlpha = compact ? 1.0 : (Theme.isLightTheme ? 0.44 : 0.54)

                // Wire styled to match current garland palette
                ctx.strokeStyle = Theme.garlandWireStroke()
                ctx.lineWidth = compact ? 1.3 : 1.6
                ctx.beginPath()
                ctx.moveTo(pad, topY)
                for (var i = 0; i < count; ++i) {
                    var x0 = pad + (i / count) * span
                    var x1 = pad + ((i + 1) / count) * span
                    ctx.quadraticCurveTo((x0 + x1) * 0.5, topY + sag, x1, topY)
                }
                ctx.stroke()

                var bulbs = Theme.garlandPaletteRgb()
                var hoverX = garlandHover.hovered ? garlandHover.point.position.x : -9999
                var hoverY = garlandHover.hovered ? garlandHover.point.position.y : -9999

                for (var b = 0; b < count; ++b) {
                    var bx = pad + ((b + 0.5) / count) * span
                    var by = topY + sag * 0.62
                    var col = bulbs[b % bulbs.length]

                    var pulse = 0.65 + 0.35 * Math.sin(t * 1.45 + b * 0.95)
                    var dist = Math.hypot(bx - hoverX, by - hoverY)
                    var boost = (hoverY >= 0 && hoverY < 80 && dist < 120)
                        ? Math.pow(1.0 - dist / 120.0, 2) * 0.75
                        : 0.0
                    var glowAlpha = Math.min(1.0, (0.72 * pulse + boost) * Math.min(1.15, scale))
                    var glowR = ((compact ? 12.5 : 11.5) + pulse * (compact ? 4.0 : 3.5) + boost * 6.0) * Math.min(1.15, 0.8 + scale * 0.2)

                    // Vivid colored glow halo
                    var grad = ctx.createRadialGradient(bx, by + 2.5, 0.8, bx, by + 2.5, glowR)
                    grad.addColorStop(0.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + glowAlpha.toFixed(3) + ")")
                    grad.addColorStop(0.42, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + (glowAlpha * 0.42).toFixed(3) + ")")
                    grad.addColorStop(1.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + ",0)")
                    ctx.fillStyle = grad
                    ctx.beginPath()
                    ctx.arc(bx, by + 2.5, glowR, 0, Math.PI * 2)
                    ctx.fill()

                    // Bulb socket cap
                    ctx.fillStyle = "rgba(32, 46, 38, 0.92)"
                    ctx.fillRect(bx - 1.6, by - 2.2, 3.2, 2.4)

                    // Droplet bulb body
                    var br = compact ? 3.5 : 4.2
                    ctx.fillStyle = "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + Math.min(1.0, 0.88 + 0.12 * pulse).toFixed(3) + ")"
                    ctx.beginPath()
                    ctx.ellipse(bx, by + 2.6, br * 0.78, br, 0, 0, Math.PI * 2)
                    ctx.fill()

                    // Bright white hot filament core
                    ctx.fillStyle = "rgba(255, 255, 255, " + (0.65 + 0.30 * pulse).toFixed(3) + ")"
                    ctx.beginPath()
                    ctx.arc(bx - 0.6, by + 1.8, br * 0.32, 0, Math.PI * 2)
                    ctx.fill()
                }
                ctx.restore()
            }
        }
        }
    }

    // ================= 4. NORTHERN LIGHTS AURORA RIBBON =================
    Loader {
        id: auroraCurtainLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: root.height < 64 ? root.height : Math.min(92, Math.max(48, root.height * 0.28))
        active: root.showAuroraCurtain
        sourceComponent: Component {
        Canvas {
            id: auroraCanvas
            anchors.fill: parent
            visible: root.showAuroraCurtain
            renderTarget: Canvas.Image
            opacity: root.height < 64
                ? Math.min(1.0, 0.85 * Theme.winterIntensityScale)
                : Math.min(0.50, 0.45 * Theme.winterIntensityScale)

            Connections {
                target: EffectGovernor
                enabled: root.allowPulse && root.needsClock && root.showAuroraCurtain
                function onTimeChanged() {
                    if (auroraCanvas.visible && auroraCanvas.width > 40)
                        auroraCanvas.requestPaint()
                }
            }

            onWidthChanged: if (visible) requestPaint()
            onVisibleChanged: if (visible) requestPaint()
            Component.onCompleted: if (visible) requestPaint()

            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                if (!visible || width < 40) return

                ctx.save()
                root._clipRoundedRect(ctx, width, height, root.radius, height < root.height - 1)
                var t = EffectGovernor.time * Math.max(0.4, Theme.effectsSpeed)
                var bands = [
                    { r: 58,  g: 245, b: 196, a: 0.38, spd: 0.55, freq: 0.011 },
                    { r: 86,  g: 204, b: 255, a: 0.30, spd: -0.40, freq: 0.015 },
                    { r: 175, g: 135, b: 255, a: 0.26, spd: 0.32, freq: 0.008 }
                ]
                for (var bi = 0; bi < bands.length; ++bi) {
                    var bd = bands[bi]
                    var g = ctx.createLinearGradient(0, 0, 0, height)
                    g.addColorStop(0.0, "rgba(" + bd.r + "," + bd.g + "," + bd.b + "," + bd.a.toFixed(3) + ")")
                    g.addColorStop(0.65, "rgba(" + bd.r + "," + bd.g + "," + bd.b + "," + (bd.a * 0.28).toFixed(3) + ")")
                    g.addColorStop(1.0, "rgba(" + bd.r + "," + bd.g + "," + bd.b + ",0)")
                    ctx.fillStyle = g
                    ctx.beginPath()
                    ctx.moveTo(0, 0)
                    var step = Math.max(18, width / 20)
                    for (var x = 0; x <= width + step; x += step) {
                        var hFrac = 0.58 + 0.34 * Math.sin(x * bd.freq + t * bd.spd + bi * 2.1)
                        ctx.lineTo(x, height * hFrac)
                    }
                    ctx.lineTo(width, 0)
                    ctx.closePath()
                    ctx.fill()
                }
                ctx.restore()
            }
        }
        }
    }

    // ================= 4B. COZY CORNER SNOWMAN & MINI CHRISTMAS TREE (CLIPPED TO CORNER RADIUS) =================
    Loader {
        id: miniSnowmanLoader
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: 140
        height: 76
        active: root.showMiniSnowman
        sourceComponent: Component {
            Canvas {
                id: miniSnowCanvas
                anchors.fill: parent
                visible: root.showMiniSnowman
                renderTarget: Canvas.Image
                opacity: Theme.isLightTheme ? 0.26 : 0.34

                onVisibleChanged: if (visible) requestPaint()
                Component.onCompleted: if (visible) requestPaint()

                Connections {
                    target: Theme
                    function onAccentChanged() { if (miniSnowCanvas.visible) miniSnowCanvas.requestPaint() }
                    function onIsLightThemeChanged() { if (miniSnowCanvas.visible) miniSnowCanvas.requestPaint() }
                }

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    if (!visible) return

                    // Strict rounded clip matching parent bottom-right corner radius
                    ctx.save()
                    var rad = Math.max(0, Math.min(root.radius, width * 0.5, height * 0.5))
                    if (rad > 0.5) {
                        ctx.beginPath()
                        ctx.moveTo(0, 0)
                        ctx.lineTo(width, 0)
                        ctx.lineTo(width, height - rad)
                        ctx.arcTo(width, height, width - rad, height, rad)
                        ctx.lineTo(0, height)
                        ctx.closePath()
                        ctx.clip()
                    }

                    ctx.scale(0.84, 0.84)
                    var sw = width / 0.84
                    var sh = height / 0.84

                    var scarf = Theme.winterGarlandPalette === "classic"
                        ? "rgba(235, 68, 86, 0.96)"
                        : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.96).toString()

                    // Decorated mini Christmas tree beside snowman
                    var tx = sw - 82
                    var ty = sh - 10
                    ctx.fillStyle = "rgba(22, 82, 62, 0.90)"
                    for (var tr = 0; tr < 3; ++tr) {
                        var yBot = ty - tr * 13
                        var tw = 34 - tr * 7
                        var th = 22
                        ctx.beginPath()
                        ctx.moveTo(tx, yBot - th)
                        ctx.lineTo(tx + tw * 0.5, yBot)
                        ctx.lineTo(tx - tw * 0.5, yBot)
                        ctx.closePath()
                        ctx.fill()
                    }
                    var baubles = [[tx - 6, ty - 8, "#FF4D6D"], [tx + 6, ty - 14, "#FFD166"], [tx - 3, ty - 24, "#56CCF2"], [tx + 4, ty - 31, "#2EE59D"]]
                    for (var bi = 0; bi < baubles.length; ++bi) {
                        ctx.fillStyle = baubles[bi][2]
                        ctx.beginPath(); ctx.arc(baubles[bi][0], baubles[bi][1], 2.1, 0, Math.PI * 2); ctx.fill()
                    }
                    ctx.fillStyle = "#FFD166"
                    ctx.beginPath(); ctx.arc(tx, ty - 49, 3.2, 0, Math.PI * 2); ctx.fill()

                    // Soft snowdrift strictly clipped by corner radius
                    var dg = ctx.createLinearGradient(0, sh - 24, 0, sh)
                    dg.addColorStop(0.0, Theme.isLightTheme ? "rgba(215, 236, 255, 0.85)" : "rgba(235, 246, 255, 0.62)")
                    dg.addColorStop(1.0, Theme.isLightTheme ? "rgba(182, 214, 242, 0.95)" : "rgba(195, 224, 248, 0.78)")
                    ctx.fillStyle = dg
                    ctx.beginPath()
                    ctx.moveTo(6, sh)
                    ctx.quadraticCurveTo(sw * 0.52, sh - 26, sw, sh - 16)
                    ctx.lineTo(sw, sh)
                    ctx.closePath()
                    ctx.fill()

                    // Cozy snowman
                    var cx = sw - 34
                    var by = sh - 8
                    var balls = [[cx, by - 12, 13], [cx, by - 29, 9.5], [cx, by - 42, 6.8]]
                    for (var i = 0; i < balls.length; ++i) {
                        var g = ctx.createRadialGradient(balls[i][0] - 2.5, balls[i][1] - 2.5, 1, balls[i][0], balls[i][1], balls[i][2])
                        g.addColorStop(0, "rgba(255, 255, 255, 0.98)")
                        g.addColorStop(1, "rgba(190, 218, 242, 0.94)")
                        ctx.fillStyle = g
                        ctx.beginPath(); ctx.arc(balls[i][0], balls[i][1], balls[i][2], 0, Math.PI * 2); ctx.fill()
                    }
                    ctx.fillStyle = scarf
                    ctx.fillRect(cx - 6.8, by - 37.5, 13.6, 3.2)
                    ctx.fillRect(cx + 2.5, by - 35.5, 3.4, 9.0)
                    ctx.fillStyle = "rgba(24, 30, 44, 0.95)"
                    ctx.beginPath(); ctx.arc(cx - 2.3, by - 43.2, 1.1, 0, Math.PI * 2); ctx.fill()
                    ctx.beginPath(); ctx.arc(cx + 2.3, by - 43.2, 1.1, 0, Math.PI * 2); ctx.fill()
                    ctx.beginPath(); ctx.arc(cx, by - 31.5, 1.2, 0, Math.PI * 2); ctx.fill()
                    ctx.beginPath(); ctx.arc(cx, by - 26.5, 1.2, 0, Math.PI * 2); ctx.fill()
                    ctx.fillStyle = "#FF8C32"
                    ctx.beginPath()
                    ctx.moveTo(cx, by - 42.0); ctx.lineTo(cx + 6.2, by - 40.8); ctx.lineTo(cx, by - 40.0)
                    ctx.closePath(); ctx.fill()
                    ctx.fillStyle = scarf
                    ctx.beginPath(); ctx.arc(cx, by - 45.2, 6.2, Math.PI, 0); ctx.closePath(); ctx.fill()
                    ctx.fillStyle = "#FFFFFF"
                    ctx.beginPath(); ctx.arc(cx, by - 51.8, 2.2, 0, Math.PI * 2); ctx.fill()
                    ctx.restore()
                }
            }
        }
    }

    // ================= 5. CRISP SNOW CAP & ICICLES (INSET INSIDE RADIUS) =================
    Loader {
        id: snowCapLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.min(34, Math.max(20, root.height * 0.25))
        active: root.showCrystalCap
        sourceComponent: Component {
        Canvas {
            id: snowCapCanvas
            anchors.fill: parent
            visible: root.showCrystalCap
            renderTarget: Canvas.Image
            opacity: Math.min(1.0, 0.95 * Theme.winterIntensityScale)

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

                ctx.save()
                root._clipRoundedRect(ctx, width, height, root.radius, height < root.height - 1)
                var isLight = Theme.isLightTheme
                var compact = root.height < 90
                var capH = compact ? 5.5 : 7.5
                var pad = Math.min(Math.max(root.radius * 0.70, 10), 18)

                var icicleStep = compact ? 36 : 42
                for (var ix = pad + 18; ix < width - pad - 18; ix += icicleStep) {
                    var seed = Math.abs(Math.sin(ix * 0.13))
                    var iLen = (compact ? 6 : 9) + seed * (compact ? 6 : 12)
                    var iW = 2.2 + seed * 2.0
                    var grad = ctx.createLinearGradient(ix, capH, ix, capH + iLen)
                    if (isLight) {
                        grad.addColorStop(0, "rgba(95, 168, 222, 0.72)")
                        grad.addColorStop(1, "rgba(130, 195, 240, 0.14)")
                    } else {
                        grad.addColorStop(0, "rgba(232, 248, 255, 0.85)")
                        grad.addColorStop(0.55, "rgba(148, 222, 255, 0.55)")
                        grad.addColorStop(1, "rgba(125, 211, 252, 0.08)")
                    }
                    ctx.fillStyle = grad
                    ctx.beginPath()
                    ctx.moveTo(ix - iW, capH - 0.5)
                    ctx.lineTo(ix + iW, capH - 0.5)
                    ctx.lineTo(ix, capH + iLen)
                    ctx.closePath()
                    ctx.fill()
                }

                ctx.beginPath()
                ctx.moveTo(pad, 0.5)
                ctx.lineTo(width - pad, 0.5)
                var waveCount = Math.max(4, Math.round((width - pad * 2) / 52))
                var segW = (width - pad * 2) / waveCount
                ctx.lineTo(width - pad, capH * 0.78)
                for (var w = waveCount - 1; w >= 0; w--) {
                    var x1 = pad + (w + 0.5) * segW
                    var x0 = pad + w * segW
                    var dip = capH * (0.85 + 0.34 * ((w % 2 === 0) ? 1 : 0.45))
                    ctx.quadraticCurveTo(x1, dip, x0, capH * 0.72)
                }
                ctx.closePath()

                var snowGrad = ctx.createLinearGradient(0, 0.5, 0, capH + 3)
                snowGrad.addColorStop(0, "rgba(255, 255, 255, 0.94)")
                snowGrad.addColorStop(1, isLight ? "rgba(205, 232, 255, 0.72)" : "rgba(186, 228, 255, 0.48)")
                ctx.fillStyle = snowGrad
                ctx.fill()
                ctx.restore()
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
