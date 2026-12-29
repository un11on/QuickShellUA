import QtQuick
import "."

// ============================================================================
// WinterBackdropEffect — однопроходний GLSL-снігопад + опціональна аврора
// (ShaderEffect без 16 MiB CPU Canvas backing store!) + затишна сцена
// сніговиків/ялинок та верхня гірлянда для LockScreen.
//
// Бюджет пам'яті та GPU:
//   • На робочому столі (WallpaperLayer): allowAurora=false, allowSnowmen=false,
//     allowStars=false, showTopGarland=false → рендериться ТІЛЬКИ чистий
//     однопроходний GLSL-снігопад без жодного Canvas-буфера.
//   • Повна пауза при fullscreen, переходах шпалер або EffectGovernor.paused.
// ============================================================================
Item {
    id: root

    property bool active: false
    property bool showTopGarland: false
    property bool allowAurora: true
    property bool allowSnowmen: true
    property bool allowStars: true
    anchors.fill: parent
    visible: root.active
    enabled: false
    clip: true

    readonly property bool showSnow: Theme.winterSnowfallActive
    readonly property bool isAurora: root.allowAurora && Theme.winterAuroraActive
    readonly property bool isStarry: root.allowStars && Theme.winterStarryActive
    readonly property bool showSnowmen: root.allowSnowmen && Theme.winterSnowmenActive
    readonly property bool isLight: Theme.isLightTheme

    property Item _fastParticles: null
    readonly property bool usingFastParticles: _fastParticles !== null
    readonly property string particleMode: Config.winterAtmosphereParticleMode

    readonly property int fastParticleCount: {
        var lvl = Config.winterAtmosphereIntensity
        var base = lvl === "gentle" ? 75 : (lvl === "max" ? 200 : 125)
        if (root.particleMode === "rain")
            base = Math.round(base * 1.15)
        else if (root.particleMode === "fireflies")
            base = Math.round(base * 0.55)
        else if (root.particleMode === "sakura")
            base = Math.round(base * 0.65)
        var scaled = Math.round(base * Math.max(0.35, Math.min(1.5, Config.winterAtmosphereSnowDensity)))
        return EffectGovernor.lowPower ? Math.min(scaled, 65) : Math.max(20, Math.min(260, scaled))
    }

    readonly property color fastPrimaryColor: {
        if (root.particleMode === "rain")
            return root.isLight ? Qt.color("#3b82f6") : Qt.color("#a8d4ff")
        if (root.particleMode === "sakura")
            return Qt.color("#ffb7c5")
        if (root.particleMode === "fireflies")
            return Qt.color("#ffe885")
        return root.isLight ? Qt.color("#4c8ec4") : Qt.color("#eef7ff")
    }

    readonly property color fastSecondaryColor: {
        if (root.particleMode === "rain")
            return root.isLight ? Qt.color("#60a5fa") : Qt.color("#7bb8f5")
        if (root.particleMode === "sakura")
            return Qt.color("#ffdbe4")
        if (root.particleMode === "fireflies")
            return Qt.color("#80ffb4")
        return root.isLight ? Qt.color("#8cc0ea") : Qt.color("#b4d8ff")
    }

    function _tryLoadFastParticles() {
        if (root._fastParticles !== null)
            return
        try {
            var obj = Qt.createQmlObject(
                'import QtQuick\nimport QsuaFast 1.0\nFastParticles { anchors.fill: parent }',
                fastParticlesHost,
                "FastParticlesDynamic"
            )
            if (obj)
                root._fastParticles = obj
        } catch (e) {
            root._fastParticles = null
        }
    }

    readonly property bool needsShader: root.active && ((!root.usingFastParticles && root.showSnow)
        || (root.isAurora && !root.isLight) || (root.isStarry && !root.isLight))
    readonly property bool needsClock: root.active && root.visible && root.width > 0 && root.height > 0
        && Theme.animEnabled && !EffectGovernor.paused && (root.needsShader || root.showTopGarland)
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

    function _garlandBulbs() {
        return Theme.garlandPaletteRgb()
    }

    // ================= 1A. NATIVE C++ FASTPARTICLES (1 DRAW CALL, 0% IDLE) =================
    Item {
        id: fastParticlesHost
        anchors.fill: parent
        visible: root.usingFastParticles && root.active && root.showSnow
        z: 1
    }

    Binding { target: root._fastParticles; property: "mode"; value: root.particleMode; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "count"; value: root.fastParticleCount; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "speed"; value: Math.max(0.3, Theme.winterSnowSpeed); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "wind"; value: root.particleMode === "rain" ? 0.45 : (root.particleMode === "sakura" ? 0.35 : 0.22); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "turbulence"; value: root.particleMode === "rain" ? 0.1 : 0.45; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "color"; value: root.fastPrimaryColor; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "secondaryColor"; value: root.fastSecondaryColor; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "running"; value: root.active && root.showSnow; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "paused"; value: !root.active || EffectGovernor.paused || !Theme.animEnabled; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "targetFps"; value: EffectGovernor.lowPower ? 30 : 60; when: root.usingFastParticles }

    // ================= 1B. FALLBACK GLSL SNOWFALL / AURORA (WHEN QSUAFAST UNAVAILABLE OR AURORA) =================
    ShaderEffect {
        id: snowShader
        anchors.fill: parent
        visible: root.needsShader && status !== ShaderEffect.Error
        fragmentShader: EffectGovernor.shaderUrl

        property vector2d uSize: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real uTime: EffectGovernor.time
        property real uIntensity: Math.max(0.65, Math.min(1.65, Theme.winterIntensityScale))
        property real uParticleType: (!root.usingFastParticles && root.showSnow) ? 1.0 : ((root.isStarry && !root.isLight) ? 2.0 : 0.0)
        property real uDensity: {
            if (!(!root.usingFastParticles && root.showSnow) && !(root.isStarry && !root.isLight)) return 0.0
            var lvl = Config.winterAtmosphereIntensity
            var baseD = lvl === "gentle" ? 0.36 : (lvl === "max" ? 0.65 : 0.52)
            return EffectGovernor.lowPower ? Math.min(baseD, 0.36) : baseD
        }
        property real uSpeed: 0.95 * Math.max(0.3, Theme.winterSnowSpeed)
        property real uGravity: root.showSnow ? 0.88 : 0.0
        property real uWind: root.showSnow ? 0.25 : 0.0
        property real uAurora: (root.isAurora && !root.isLight) ? 1.0 : 0.0
        property real uGlint: 0.0
        property real uAmbient: 0.0
        property real uRadius: 0.0
        property color uColor1: root.isLight ? Qt.color("#4c8ec4") : Qt.color("#eef7ff")
        property color uColor2: Theme.cfgSecondaryAccent
        property color uColor3: Theme.cfgAccent
    }

    // ================= 2. COZY SNOWMEN & DECORATED PINES (LOCKSCREEN ONLY, NO DOUBLE FBO) =================
    Loader {
        id: snowmenLoader
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: Math.min(560, Math.max(340, root.width * 0.34))
        height: Math.min(240, Math.max(160, root.height * 0.25))
        active: root.active && root.showSnowmen
        sourceComponent: Component {
            Canvas {
                id: snowmenCanvas
                anchors.fill: parent
                visible: root.active && root.showSnowmen
                renderTarget: Canvas.Image
                opacity: root.isLight ? 0.90 : 0.96

                onVisibleChanged: if (visible) requestPaint()
                onWidthChanged: if (visible) requestPaint()
                onHeightChanged: if (visible) requestPaint()

                Connections {
                    target: Theme
                    function onAccentChanged() { if (snowmenCanvas.visible) snowmenCanvas.requestPaint() }
                    function onIsLightThemeChanged() { if (snowmenCanvas.visible) snowmenCanvas.requestPaint() }
                    function onWinterGarlandPaletteChanged() { if (snowmenCanvas.visible) snowmenCanvas.requestPaint() }
                }

                function _drawPine(ctx, cx, baseY, h, w, light, decorated) {
                    ctx.fillStyle = light ? "rgba(32, 86, 68, 0.85)" : "rgba(18, 66, 54, 0.94)"
                    for (var tier = 0; tier < 3; ++tier) {
                        var ty = baseY - h * (0.22 + tier * 0.27)
                        var th = h * 0.46
                        var tw = w * (1.0 - tier * 0.22)
                        ctx.beginPath()
                        ctx.moveTo(cx, ty - th)
                        ctx.lineTo(cx + tw * 0.5, ty)
                        ctx.lineTo(cx - tw * 0.5, ty)
                        ctx.closePath()
                        ctx.fill()

                        ctx.fillStyle = light ? "rgba(255, 255, 255, 0.88)" : "rgba(232, 246, 255, 0.62)"
                        ctx.beginPath()
                        ctx.moveTo(cx, ty - th)
                        ctx.lineTo(cx + tw * 0.24, ty - th * 0.52)
                        ctx.lineTo(cx, ty - th * 0.64)
                        ctx.lineTo(cx - tw * 0.24, ty - th * 0.52)
                        ctx.closePath()
                        ctx.fill()
                        ctx.fillStyle = light ? "rgba(32, 86, 68, 0.85)" : "rgba(18, 66, 54, 0.94)"
                    }
                    if (decorated) {
                        var cols = ["#FFD166", "#FF4D6D", "#56CCF2", "#2EE59D", "#FFF3C4"]
                        var pts = [[-0.18, 0.34], [0.16, 0.40], [-0.12, 0.58], [0.14, 0.66], [0.0, 0.78]]
                        for (var i = 0; i < pts.length; ++i) {
                            ctx.fillStyle = cols[i % cols.length]
                            ctx.beginPath(); ctx.arc(cx + pts[i][0] * w, baseY - pts[i][1] * h, 3.0, 0, Math.PI * 2); ctx.fill()
                        }
                        var topY = baseY - h * 1.04
                        var sg = ctx.createRadialGradient(cx, topY, 1, cx, topY, 11)
                        sg.addColorStop(0.0, "rgba(255, 220, 110, 0.95)")
                        sg.addColorStop(0.5, "rgba(255, 209, 102, 0.38)")
                        sg.addColorStop(1.0, "rgba(255, 209, 102, 0)")
                        ctx.fillStyle = sg
                        ctx.beginPath(); ctx.arc(cx, topY, 11, 0, Math.PI * 2); ctx.fill()
                        ctx.fillStyle = "#FFD166"
                        ctx.beginPath(); ctx.arc(cx, topY, 4.0, 0, Math.PI * 2); ctx.fill()
                    }
                }

                function _drawSnowman(ctx, cx, baseY, scale, scarfColor, hasTopHat) {
                    var r1 = 22 * scale, r2 = 15.5 * scale, r3 = 11 * scale
                    var y1 = baseY - r1 * 0.72
                    var y2 = y1 - r1 * 0.82 - r2 * 0.62
                    var y3 = y2 - r2 * 0.82 - r3 * 0.68

                    ctx.fillStyle = "rgba(8, 16, 28, 0.26)"
                    ctx.beginPath(); ctx.ellipse(cx, baseY + 1, r1 * 1.08, r1 * 0.26, 0, 0, Math.PI * 2); ctx.fill()

                    ctx.strokeStyle = "rgba(92, 68, 52, 0.85)"
                    ctx.lineWidth = Math.max(1.2, 1.8 * scale)
                    ctx.lineCap = "round"
                    ctx.beginPath()
                    ctx.moveTo(cx - r2 * 0.82, y2 - r2 * 0.1); ctx.lineTo(cx - r2 * 1.75, y2 - r2 * 0.55)
                    ctx.moveTo(cx + r2 * 0.82, y2 - r2 * 0.1); ctx.lineTo(cx + r2 * 1.75, y2 - r2 * 0.45)
                    ctx.stroke()

                    var balls = [[cx, y1, r1], [cx, y2, r2], [cx, y3, r3]]
                    for (var b = 0; b < balls.length; ++b) {
                        var bx = balls[b][0], by = balls[b][1], br = balls[b][2]
                        var g = ctx.createRadialGradient(bx - br * 0.28, by - br * 0.28, br * 0.1, bx, by, br)
                        g.addColorStop(0.0, "rgba(255, 255, 255, 0.96)")
                        g.addColorStop(0.72, "rgba(222, 238, 252, 0.92)")
                        g.addColorStop(1.0, "rgba(176, 206, 234, 0.88)")
                        ctx.fillStyle = g
                        ctx.beginPath(); ctx.arc(bx, by, br, 0, Math.PI * 2); ctx.fill()
                    }

                    ctx.fillStyle = "rgba(30, 38, 54, 0.88)"
                    for (var k = -1; k <= 1; ++k) {
                        ctx.beginPath(); ctx.arc(cx, y2 + k * (4.4 * scale), 1.6 * scale, 0, Math.PI * 2); ctx.fill()
                    }

                    ctx.fillStyle = scarfColor
                    ctx.beginPath(); ctx.roundedRect(cx - r3 * 0.95, y3 + r3 * 0.62, r3 * 1.9, 4.4 * scale, 2.2 * scale); ctx.fill()
                    ctx.beginPath()
                    ctx.moveTo(cx + r3 * 0.32, y3 + r3 * 0.88); ctx.lineTo(cx + r3 * 0.86, y3 + r3 * 0.88)
                    ctx.lineTo(cx + r3 * 1.05, y2 + r2 * 0.38); ctx.lineTo(cx + r3 * 0.45, y2 + r2 * 0.46)
                    ctx.closePath(); ctx.fill()

                    ctx.fillStyle = "rgba(24, 30, 44, 0.92)"
                    ctx.beginPath()
                    ctx.arc(cx - 3.6 * scale, y3 - 1.8 * scale, 1.45 * scale, 0, Math.PI * 2)
                    ctx.arc(cx + 3.6 * scale, y3 - 1.8 * scale, 1.45 * scale, 0, Math.PI * 2)
                    ctx.fill()

                    ctx.fillStyle = "rgba(244, 134, 58, 0.96)"
                    ctx.beginPath()
                    ctx.moveTo(cx, y3 - 0.2 * scale); ctx.lineTo(cx + 8.5 * scale, y3 + 1.6 * scale); ctx.lineTo(cx, y3 + 2.4 * scale)
                    ctx.closePath(); ctx.fill()

                    if (hasTopHat) {
                        ctx.fillStyle = "rgba(28, 34, 48, 0.94)"
                        ctx.beginPath(); ctx.roundedRect(cx - r3 * 1.15, y3 - r3 * 0.96, r3 * 2.3, 3.2 * scale, 1.5 * scale); ctx.fill()
                        ctx.beginPath(); ctx.roundedRect(cx - r3 * 0.72, y3 - r3 * 2.05, r3 * 1.44, r3 * 1.15, 2.0 * scale); ctx.fill()
                        ctx.fillStyle = scarfColor
                        ctx.fillRect(cx - r3 * 0.72, y3 - r3 * 1.18, r3 * 1.44, 2.4 * scale)
                    } else {
                        ctx.fillStyle = scarfColor
                        ctx.beginPath(); ctx.arc(cx, y3 - r3 * 0.52, r3 * 0.88, Math.PI, 0); ctx.closePath(); ctx.fill()
                        ctx.fillStyle = "rgba(255, 255, 255, 0.95)"
                        ctx.beginPath(); ctx.arc(cx, y3 - r3 * 1.44, 2.8 * scale, 0, Math.PI * 2); ctx.fill()
                    }
                }

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    if (!visible || width < 140 || height < 80) return

                    var light = root.isLight
                    var scarf = Theme.winterGarlandPalette === "classic"
                        ? "rgba(220, 74, 86, 0.94)"
                        : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.94).toString()
                    var scarf2 = Qt.rgba(Theme.cfgSecondaryAccent.r, Theme.cfgSecondaryAccent.g, Theme.cfgSecondaryAccent.b, 0.92).toString()

                    _drawPine(ctx, width - 64,  height - 20, 128, 64, light, true)
                    _drawPine(ctx, width - 246, height - 18, 102, 50, light, true)
                    _drawPine(ctx, width - 302, height - 12, 72,  36, light, false)

                    var driftGrad = ctx.createLinearGradient(0, height - 56, 0, height)
                    if (light) {
                        driftGrad.addColorStop(0.0, "rgba(242, 250, 255, 0.90)")
                        driftGrad.addColorStop(1.0, "rgba(205, 228, 248, 0.96)")
                    } else {
                        driftGrad.addColorStop(0.0, "rgba(232, 245, 255, 0.68)")
                        driftGrad.addColorStop(1.0, "rgba(182, 214, 244, 0.82)")
                    }
                    ctx.fillStyle = driftGrad
                    ctx.beginPath()
                    ctx.moveTo(width * 0.05, height)
                    ctx.quadraticCurveTo(width * 0.40, height - 56, width * 0.72, height - 40)
                    ctx.quadraticCurveTo(width * 0.88, height - 32, width, height - 44)
                    ctx.lineTo(width, height)
                    ctx.closePath(); ctx.fill()

                    _drawSnowman(ctx, width - 138, height - 24, 1.32, scarf, true)
                    _drawSnowman(ctx, width - 196, height - 20, 0.90, scarf2, false)
                }
            }
        }
    }

    // ================= 3. SLIM TOP GARLAND STRIP (LOCKSCREEN ONLY, ~0.4 MiB) =================
    Loader {
        id: topGarlandLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 44
        active: root.active && root.showTopGarland
        sourceComponent: Component {
            Canvas {
                id: lockGarlandCanvas
                anchors.fill: parent
                visible: root.active && root.showTopGarland
                renderTarget: Canvas.Image

                Connections {
                    target: EffectGovernor
                    enabled: root.needsClock && root.showTopGarland
                    function onTimeChanged() {
                        if (lockGarlandCanvas.visible && lockGarlandCanvas.width > 60)
                            lockGarlandCanvas.requestPaint()
                    }
                }

                Connections {
                    target: Theme
                    function onWinterGarlandPaletteChanged() { if (lockGarlandCanvas.visible) lockGarlandCanvas.requestPaint() }
                    function onWinterIntensityScaleChanged() { if (lockGarlandCanvas.visible) lockGarlandCanvas.requestPaint() }
                    function onAccentChanged() { if (lockGarlandCanvas.visible) lockGarlandCanvas.requestPaint() }
                    function onAccentSecondaryChanged() { if (lockGarlandCanvas.visible) lockGarlandCanvas.requestPaint() }
                    function onIsLightThemeChanged() { if (lockGarlandCanvas.visible) lockGarlandCanvas.requestPaint() }
                }

                onWidthChanged: if (visible) requestPaint()
                onVisibleChanged: if (visible) requestPaint()
                Component.onCompleted: if (visible) requestPaint()

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    if (!visible || width < 60) return

                    var t = EffectGovernor.time * Math.max(0.4, Theme.winterSnowSpeed)
                    var scale = Theme.winterIntensityScale
                    var bulbCount = Math.max(10, Math.min(18, Math.round(width / 115)))
                    var segW = width / bulbCount
                    ctx.strokeStyle = Theme.garlandWireStroke()
                    ctx.lineWidth = 1.6
                    ctx.beginPath()
                    ctx.moveTo(0, 6)
                    for (var gi = 0; gi < bulbCount; ++gi) {
                        var gx0 = gi * segW
                        var gx1 = (gi + 1) * segW
                        ctx.quadraticCurveTo((gx0 + gx1) * 0.5, 24, gx1, 6)
                    }
                    ctx.stroke()

                    var bulbs = root._garlandBulbs()
                    for (var bi = 0; bi < bulbCount; ++bi) {
                        var bx = (bi + 0.5) * segW
                        var by = 16
                        var col = bulbs[bi % bulbs.length]
                        var pulse = 0.62 + 0.38 * Math.sin(t * 1.25 + bi * 0.9)
                        var glowR = (14 + pulse * 10) * Math.min(1.25, 0.8 + scale * 0.25)
                        var bg = ctx.createRadialGradient(bx, by, 1, bx, by, glowR)
                        bg.addColorStop(0.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + Math.min(1.0, 0.72 * pulse * scale).toFixed(3) + ")")
                        bg.addColorStop(0.5, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + Math.min(1.0, 0.24 * pulse * scale).toFixed(3) + ")")
                        bg.addColorStop(1.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + ",0)")
                        ctx.fillStyle = bg
                        ctx.beginPath(); ctx.arc(bx, by, glowR, 0, Math.PI * 2); ctx.fill()

                        ctx.fillStyle = "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + (0.86 + 0.14 * pulse).toFixed(3) + ")"
                        ctx.beginPath(); ctx.arc(bx, by, 3.6, 0, Math.PI * 2); ctx.fill()
                    }
                }
            }
        }
    }
}
