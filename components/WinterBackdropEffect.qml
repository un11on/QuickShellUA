import QtQuick
import "."

// ============================================================================
// WinterBackdropEffect — 3-layer atmospheric snowfall + Northern Lights aurora
// + Polar Night stars + cozy vector snowmen & pines + optional LockScreen garland.
//
// Strictly governed by `EffectGovernor` (20–30 FPS) and ONLY runs when
// `active === true` (pauses at 0.0% GPU whenever desktop is occluded or fullscreen).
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

    readonly property bool needsClock: root.active && root.visible && root.width > 0 && root.height > 0
        && Theme.animEnabled && (root.showSnow || root.isAurora || root.isStarry || root.showTopGarland)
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

    function _garlandBulbs() {
        var pal = Theme.winterGarlandPalette
        if (pal === "theme") {
            var a = Theme.accent
            var s = Theme.cfgSecondaryAccent
            var ok = Theme.success
            var w = Theme.warning
            return [
                [Math.round(a.r * 255),  Math.round(a.g * 255),  Math.round(a.b * 255)],
                [Math.round(s.r * 255),  Math.round(s.g * 255),  Math.round(s.b * 255)],
                [Math.round(ok.r * 255), Math.round(ok.g * 255), Math.round(ok.b * 255)],
                [Math.round(w.r * 255),  Math.round(w.g * 255),  Math.round(w.b * 255)],
                [245, 248, 255]
            ]
        }
        if (pal === "icy") {
            return [
                [224, 246, 255],
                [125, 211, 252],
                [186, 230, 253],
                [165, 180, 252],
                [240, 249, 255]
            ]
        }
        return [
            [242, 201, 125], // champagne gold
            [255, 245, 218], // warm white
            [229, 107, 118], // festive ruby
            [95,  214, 168], // pine emerald
            [156, 224, 255]  // glacial sparkle
        ]
    }

    // Pre-seeded deterministic particle table (zero allocations per frame)
    property var _flakes: {
        var arr = []
        var total = 64
        for (var i = 0; i < total; ++i) {
            var layer = i < 28 ? 0 : (i < 52 ? 1 : 2)
            var s1 = Math.sin(i * 12.9898 + 1.23) * 43758.5453
            var r1 = s1 - Math.floor(s1)
            var s2 = Math.sin(i * 78.233 + 4.56) * 24634.6345
            var r2 = s2 - Math.floor(s2)
            var s3 = Math.sin(i * 39.425 + 7.89) * 19384.1234
            var r3 = s3 - Math.floor(s3)
            arr.push({
                layer: layer,
                x0: r1,
                y0: r2,
                phase: r3 * Math.PI * 2,
                speed: layer === 0 ? (0.022 + r3 * 0.014) : (layer === 1 ? (0.036 + r3 * 0.020) : (0.050 + r3 * 0.022)),
                radius: layer === 0 ? (2.2 + r2 * 1.2) : (layer === 1 ? (5.2 + r2 * 3.0) : (4.4 + r2 * 2.8)),
                alpha: layer === 0 ? (0.55 + r1 * 0.22) : (layer === 1 ? (0.68 + r1 * 0.22) : (0.60 + r1 * 0.25)),
                drift: layer === 0 ? 14 : (layer === 1 ? 24 : 34),
                spin: (r1 > 0.5 ? 1 : -1) * (0.45 + r3 * 0.85)
            })
        }
        return arr
    }

    // ================= 1. COZY SNOWMEN, DECORATED PINES & SNOWDRIFT (GPU-CACHED STATIC) =================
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
                layer.enabled: visible
                layer.smooth: true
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

                        // Crisp snow cap on pine tier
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
                            var bx = cx + pts[i][0] * w
                            var by = baseY - pts[i][1] * h
                            ctx.fillStyle = cols[i % cols.length]
                            ctx.beginPath(); ctx.arc(bx, by, 3.0, 0, Math.PI * 2); ctx.fill()
                        }
                        // Warm golden star on top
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
                    var r1 = 22 * scale
                    var r2 = 15.5 * scale
                    var r3 = 11 * scale
                    var y1 = baseY - r1 * 0.72
                    var y2 = y1 - r1 * 0.82 - r2 * 0.62
                    var y3 = y2 - r2 * 0.82 - r3 * 0.68

                    // Soft ground shadow
                    ctx.fillStyle = "rgba(8, 16, 28, 0.26)"
                    ctx.beginPath()
                    ctx.ellipse(cx, baseY + 1, r1 * 1.08, r1 * 0.26, 0, 0, Math.PI * 2)
                    ctx.fill()

                    // Twig arms
                    ctx.strokeStyle = "rgba(92, 68, 52, 0.85)"
                    ctx.lineWidth = Math.max(1.2, 1.8 * scale)
                    ctx.lineCap = "round"
                    ctx.beginPath()
                    ctx.moveTo(cx - r2 * 0.82, y2 - r2 * 0.1)
                    ctx.lineTo(cx - r2 * 1.75, y2 - r2 * 0.55)
                    ctx.moveTo(cx + r2 * 0.82, y2 - r2 * 0.1)
                    ctx.lineTo(cx + r2 * 1.75, y2 - r2 * 0.45)
                    ctx.stroke()

                    // 3 soft shaded snowballs
                    var balls = [[cx, y1, r1], [cx, y2, r2], [cx, y3, r3]]
                    for (var b = 0; b < balls.length; ++b) {
                        var bx = balls[b][0], by = balls[b][1], br = balls[b][2]
                        var g = ctx.createRadialGradient(bx - br * 0.28, by - br * 0.28, br * 0.1, bx, by, br)
                        g.addColorStop(0.0, "rgba(255, 255, 255, 0.96)")
                        g.addColorStop(0.72, "rgba(222, 238, 252, 0.92)")
                        g.addColorStop(1.0, "rgba(176, 206, 234, 0.88)")
                        ctx.fillStyle = g
                        ctx.beginPath()
                        ctx.arc(bx, by, br, 0, Math.PI * 2)
                        ctx.fill()
                    }

                    // Coal buttons
                    ctx.fillStyle = "rgba(30, 38, 54, 0.88)"
                    for (var k = -1; k <= 1; ++k) {
                        ctx.beginPath()
                        ctx.arc(cx, y2 + k * (4.4 * scale), 1.6 * scale, 0, Math.PI * 2)
                        ctx.fill()
                    }

                    // Cozy scarf
                    ctx.fillStyle = scarfColor
                    ctx.beginPath()
                    ctx.roundedRect(cx - r3 * 0.95, y3 + r3 * 0.62, r3 * 1.9, 4.4 * scale, 2.2 * scale)
                    ctx.fill()
                    ctx.beginPath()
                    ctx.moveTo(cx + r3 * 0.32, y3 + r3 * 0.88)
                    ctx.lineTo(cx + r3 * 0.86, y3 + r3 * 0.88)
                    ctx.lineTo(cx + r3 * 1.05, y2 + r2 * 0.38)
                    ctx.lineTo(cx + r3 * 0.45, y2 + r2 * 0.46)
                    ctx.closePath()
                    ctx.fill()

                    // Eyes & carrot nose
                    ctx.fillStyle = "rgba(24, 30, 44, 0.92)"
                    ctx.beginPath()
                    ctx.arc(cx - 3.6 * scale, y3 - 1.8 * scale, 1.45 * scale, 0, Math.PI * 2)
                    ctx.arc(cx + 3.6 * scale, y3 - 1.8 * scale, 1.45 * scale, 0, Math.PI * 2)
                    ctx.fill()

                    ctx.fillStyle = "rgba(244, 134, 58, 0.96)"
                    ctx.beginPath()
                    ctx.moveTo(cx, y3 - 0.2 * scale)
                    ctx.lineTo(cx + 8.5 * scale, y3 + 1.6 * scale)
                    ctx.lineTo(cx, y3 + 2.4 * scale)
                    ctx.closePath()
                    ctx.fill()

                    // Hat (classic top-hat or cozy beanie)
                    if (hasTopHat) {
                        ctx.fillStyle = "rgba(28, 34, 48, 0.94)"
                        ctx.beginPath()
                        ctx.roundedRect(cx - r3 * 1.15, y3 - r3 * 0.96, r3 * 2.3, 3.2 * scale, 1.5 * scale)
                        ctx.fill()
                        ctx.beginPath()
                        ctx.roundedRect(cx - r3 * 0.72, y3 - r3 * 2.05, r3 * 1.44, r3 * 1.15, 2.0 * scale)
                        ctx.fill()
                        ctx.fillStyle = scarfColor
                        ctx.fillRect(cx - r3 * 0.72, y3 - r3 * 1.18, r3 * 1.44, 2.4 * scale)
                    } else {
                        ctx.fillStyle = scarfColor
                        ctx.beginPath()
                        ctx.arc(cx, y3 - r3 * 0.52, r3 * 0.88, Math.PI, 0)
                        ctx.closePath()
                        ctx.fill()
                        ctx.fillStyle = "rgba(255, 255, 255, 0.95)"
                        ctx.beginPath()
                        ctx.arc(cx, y3 - r3 * 1.44, 2.8 * scale, 0, Math.PI * 2)
                        ctx.fill()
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

                    // Decorated snowy pine trees
                    _drawPine(ctx, width - 64,  height - 20, 128, 64, light, true)
                    _drawPine(ctx, width - 246, height - 18, 102, 50, light, true)
                    _drawPine(ctx, width - 302, height - 12, 72,  36, light, false)

                    // Rich layered snowdrifts along bottom-right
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
                    ctx.closePath()
                    ctx.fill()

                    // Cozy snowman duo (tall ~135px & companion ~95px)
                    _drawSnowman(ctx, width - 138, height - 24, 1.32, scarf, true)
                    _drawSnowman(ctx, width - 196, height - 20, 0.90, scarf2, false)
                }
            }
        }
    }

    // ================= 2. DYNAMIC SNOWFALL + AURORA + STARS + LOCKSCREEN GARLAND =================
    Canvas {
        id: snowCanvas
        anchors.fill: parent
        visible: root.active
        renderTarget: Canvas.Image

        Connections {
            target: EffectGovernor
            enabled: root.needsClock
            function onTimeChanged() {
                if (snowCanvas.visible && snowCanvas.width > 0 && snowCanvas.height > 0)
                    snowCanvas.requestPaint()
            }
        }

        function _drawStarFlake(ctx, x, y, r, angle, rgb, alpha) {
            ctx.save()
            ctx.translate(x, y)
            ctx.rotate(angle)
            ctx.strokeStyle = "rgba(" + rgb + "," + alpha.toFixed(3) + ")"
            ctx.lineWidth = Math.max(1.1, r * 0.17)
            ctx.lineCap = "round"
            for (var a = 0; a < 6; ++a) {
                var rad = a * Math.PI / 3
                ctx.beginPath()
                ctx.moveTo(0, 0)
                ctx.lineTo(Math.cos(rad) * r, Math.sin(rad) * r)
                ctx.stroke()

                var bx = Math.cos(rad) * r * 0.58
                var by = Math.sin(rad) * r * 0.58
                var bl = r * 0.32
                ctx.beginPath()
                ctx.moveTo(bx, by)
                ctx.lineTo(bx + Math.cos(rad + 0.55) * bl, by + Math.sin(rad + 0.55) * bl)
                ctx.moveTo(bx, by)
                ctx.lineTo(bx + Math.cos(rad - 0.55) * bl, by + Math.sin(rad - 0.55) * bl)
                ctx.stroke()
            }
            ctx.restore()
        }

        onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            if (!visible || width < 60 || height < 60) return

            var t = EffectGovernor.time * Math.max(0.3, Theme.winterSnowSpeed)
            var inten = Math.max(0.5, Math.min(1.8, Theme.winterIntensityScale))

            // 1. Aurora Borealis curtains in upper third
            if (root.isAurora && !root.isLight) {
                var bandH = Math.min(height * 0.46, 460)
                var ribbons = [
                    { c1: "rgba(58, 245, 196, " + (0.34 * inten).toFixed(3) + ")", c2: "rgba(58, 245, 196, 0)", freq: 0.0022, spd: 0.35, amp: 32, yBase: bandH * 0.22 },
                    { c1: "rgba(86, 204, 255, " + (0.28 * inten).toFixed(3) + ")", c2: "rgba(86, 204, 255, 0)", freq: 0.0031, spd: -0.26, amp: 38, yBase: bandH * 0.34 },
                    { c1: "rgba(175, 135, 255, " + (0.24 * inten).toFixed(3) + ")", c2: "rgba(175, 135, 255, 0)", freq: 0.0018, spd: 0.20, amp: 26, yBase: bandH * 0.44 }
                ]
                for (var r = 0; r < ribbons.length; ++r) {
                    var rb = ribbons[r]
                    var grad = ctx.createLinearGradient(0, 0, 0, bandH)
                    grad.addColorStop(0.0, "rgba(0,0,0,0)")
                    grad.addColorStop(0.38, rb.c1)
                    grad.addColorStop(1.0, rb.c2)
                    ctx.fillStyle = grad
                    ctx.beginPath()
                    ctx.moveTo(0, 0)
                    var step = Math.max(40, width / 24)
                    for (var x = 0; x <= width + step; x += step) {
                        var wave = Math.sin(x * rb.freq + t * rb.spd + r * 1.7) * rb.amp
                                 + Math.cos(x * rb.freq * 1.7 - t * rb.spd * 0.7) * (rb.amp * 0.5)
                        ctx.lineTo(x, rb.yBase + wave + bandH * 0.45)
                    }
                    ctx.lineTo(width, 0)
                    ctx.closePath()
                    ctx.fill()
                }
            }

            // 2. Polar Night / Aurora: subtle twinkling 4-point star sparkles
            if ((root.isStarry || root.isAurora) && !root.isLight) {
                var starCount = root.isStarry ? 26 : 14
                for (var si = 0; si < starCount; ++si) {
                    var sx = (((Math.sin(si * 91.7) * 43758.5453) % 1 + 1) % 1) * width
                    var sy = (((Math.sin(si * 47.3) * 29183.1234) % 1 + 1) % 1) * (height * 0.65)
                    var tw = 0.25 + 0.75 * Math.pow(0.5 + 0.5 * Math.sin(t * (1.2 + (si % 5) * 0.35) + si * 2.1), 2)
                    var sr = (2.2 + (si % 3) * 1.4) * Math.min(1.3, inten)
                    var gold = (root.isStarry && (si % 3 === 0))
                    ctx.fillStyle = gold
                        ? ("rgba(255, 217, 138, " + (0.65 * tw * Math.min(1.2, inten)).toFixed(3) + ")")
                        : ("rgba(220, 240, 255, " + (0.58 * tw * Math.min(1.2, inten)).toFixed(3) + ")")
                    ctx.beginPath()
                    ctx.moveTo(sx, sy - sr)
                    ctx.lineTo(sx + sr * 0.24, sy - sr * 0.24)
                    ctx.lineTo(sx + sr, sy)
                    ctx.lineTo(sx + sr * 0.24, sy + sr * 0.24)
                    ctx.lineTo(sx, sy + sr)
                    ctx.lineTo(sx - sr * 0.24, sy + sr * 0.24)
                    ctx.lineTo(sx - sr, sy)
                    ctx.lineTo(sx - sr * 0.24, sy - sr * 0.24)
                    ctx.closePath()
                    ctx.fill()
                }
            }

            // 3. 3-Layer Depth Snowfall (dust + rotating 6-point carved snowflakes + soft bokeh)
            if (root.showSnow) {
                var flakes = root._flakes
                var lvl = Config.winterAtmosphereIntensity
                var target = (lvl === "gentle") ? 30 : ((lvl === "max") ? 64 : 48)
                if (EffectGovernor.lowPower)
                    target = Math.min(target, 24)
                var maxFlakes = Math.min(flakes.length, target)
                var baseRgb = root.isLight ? "75, 130, 185" : (Theme.winterEffectivePreset === "festive" ? "255, 250, 238" : "238, 247, 255")

                for (var fi = 0; fi < maxFlakes; ++fi) {
                    var f = flakes[fi]
                    var fy = ((f.y0 + t * f.speed) % 1.08) * height - 14
                    var fx = f.x0 * width + Math.sin(t * 0.85 + f.phase) * f.drift
                    if (fx < -16) fx += width + 32
                    if (fx > width + 16) fx -= width + 32

                    var fa = Math.min(0.92, f.alpha * Math.min(1.25, 0.72 + inten * 0.30))
                    if (f.layer === 1) {
                        _drawStarFlake(ctx, fx, fy, f.radius, t * f.spin + f.phase, baseRgb, fa)
                    } else if (f.layer === 2) {
                        var sg = ctx.createRadialGradient(fx, fy, 0.3, fx, fy, f.radius * 1.9)
                        sg.addColorStop(0.0, "rgba(" + baseRgb + "," + fa.toFixed(3) + ")")
                        sg.addColorStop(0.55, "rgba(" + baseRgb + "," + (fa * 0.42).toFixed(3) + ")")
                        sg.addColorStop(1.0, "rgba(" + baseRgb + ",0)")
                        ctx.fillStyle = sg
                        ctx.beginPath()
                        ctx.arc(fx, fy, f.radius * 1.9, 0, Math.PI * 2)
                        ctx.fill()
                    } else {
                        ctx.fillStyle = "rgba(" + baseRgb + "," + fa.toFixed(3) + ")"
                        ctx.beginPath()
                        ctx.arc(fx, fy, f.radius, 0, Math.PI * 2)
                        ctx.fill()
                    }
                }
            }

            // 4. Optional top festive garland (LockScreen)
            if (root.showTopGarland) {
                var bulbCount = Math.max(10, Math.min(18, Math.round(width / 115)))
                var segW = width / bulbCount
                ctx.strokeStyle = "rgba(28, 42, 36, 0.65)"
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
                    var pulse = 0.58 + 0.42 * Math.sin(t * 1.15 + bi * 0.9)
                    var glowR = 14 + pulse * 10
                    var bg = ctx.createRadialGradient(bx, by, 1, bx, by, glowR)
                    bg.addColorStop(0.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + (0.65 * pulse).toFixed(3) + ")")
                    bg.addColorStop(0.5, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + (0.20 * pulse).toFixed(3) + ")")
                    bg.addColorStop(1.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + ",0)")
                    ctx.fillStyle = bg
                    ctx.beginPath()
                    ctx.arc(bx, by, glowR, 0, Math.PI * 2)
                    ctx.fill()

                    ctx.fillStyle = "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + (0.82 + 0.18 * pulse).toFixed(3) + ")"
                    ctx.beginPath()
                    ctx.arc(bx, by, 3.2, 0, Math.PI * 2)
                    ctx.fill()
                }
            }
        }
    }
}
