import QtQuick
import "."

// ============================================================================
// ThemeEffectOverlay — легкий шар візуальних ефектів для вікон/попапів оболонки,
// панелі TopBar та екрана блокування.
//
// Анти-слоп дизайн та 0% idle CPU:
//   • «Морозне скло» (frostGlass): СТРОГО статичний шар (1px холодна specular-кромка,
//     тонкий ледяний периметр і делікатна морозная віньєтка по кутах, alpha 0.04–0.12).
//     Нуль Canvas, нуль таймерів, 0.0% CPU!
//   • «Північне сяйво» (aurora): широка невагома полярна хвиля у верхній частині
//     шапок меню та екрана блокування (~12–15 FPS через спільний EffectGovernor).
//   • «Гірлянда» (garland): тонка мінімалістична нитка з мікро-LED (3–4 px) та
//     м'яким ореолом боке (без каплеподібних лампочок і патронів).
//   • Снігопад і боке НІКОЛИ не малюються поверх вікон програм — лише на шпалерах
//     та LockScreen через WinterBackdropEffect.
//   • Жодних бурульок, снігових шапок, сніговиків і ялинок.
// ============================================================================
Item {
    id: root

    // Controls
    property int radius: Theme.radiusXl
    property bool showParticles: true
    property bool showGlow: true
    property bool showBorder: true
    property bool showWinterFrost: true
    property bool showGarland: true
    property bool showWinterBaubles: false
    property bool showFestiveDecor: false
    property string baublesPlacement: "right" // "both" | "right" | "left"
    property int baublesRightInset: 54
    property int baublesLeftInset: 24
    property bool festiveHeroScale: false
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
    readonly property real winterScale: Theme.winterIntensityScale

    readonly property bool showFrostGlass: root.isEffectActive && Theme.winterFrostGlassActive && root.showWinterFrost
    readonly property bool _meetsDecorMinSize: root.width >= 360 && root.height >= 260
    readonly property bool showBaublesLayer: root.isEffectActive && root.showWinterBaubles
                                             && Theme.winterBaublesActive && root._meetsDecorMinSize
    readonly property bool showFestiveDecorLayer: root.isEffectActive && root.showFestiveDecor
                                                  && Theme.winterFestiveDecorActive && root._meetsDecorMinSize
    readonly property bool showFestiveGarland: root.isEffectActive && root.showGarland && Theme.winterGarlandActive
    readonly property bool showAuroraCurtain: root.isEffectActive && Theme.winterAuroraActive && !Theme.isLightTheme
    readonly property bool animateGarland: root.showFestiveGarland && (root.allowPulse || Theme.winterAtmosphereEnabled)

    // Зимовий сніг належить лише шпалерам і LockScreen (WinterBackdropEffect);
    // тут залишаються лише не-зимові сезонні частинки (сакура/осінь/дощ/зорі).
    readonly property bool hasParticles: root.showParticles && root.maxParticles > 0
        && Theme.effectParticlesEnabled && !Theme.isWinterTheme
    readonly property bool hasAurora: root.isWinter && root.showAurora && !Theme.isLightTheme
    readonly property bool hasAmbient: root.showGlow && Theme.effectsEnabled && Theme.effectAmbientOpacity > 0.01
    readonly property bool hasBorderPulse: root.showBorder && Theme.effectsEnabled && root.allowPulse && Theme.effectBorderPulse

    property Item _fastParticles: null
    readonly property bool usingFastParticles: _fastParticles !== null
    readonly property string _fastMode: {
        if (!root.hasParticles)
            return ""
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
        && ((root.hasParticles && !root.fastParticlesActive) || root.hasAurora || root.hasAmbient)

    // Register with EffectGovernor ONLY while this overlay actually needs animated frames.
    // Static frostGlass and static ambient glows acquire ZERO timers (0.0% CPU).
    readonly property bool needsClock: root.isEffectActive && Theme.animEnabled
        && ((root.hasParticles && !root.fastParticlesActive) || root.hasAurora || root.hasBorderPulse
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
        if (root.hasParticles)
            _tryLoadFastParticles()
        if (needsClock && !_clockAcquired) {
            _clockAcquired = true
            EffectGovernor.acquire()
        }
    }

    onHasParticlesChanged: {
        if (root.hasParticles && root._fastParticles === null)
            _tryLoadFastParticles()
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

    // ================= 1A. NATIVE C++ FASTPARTICLES (NON-WINTER SEASONAL THEMES ONLY) =================
    Item {
        id: fastOverlayHost
        anchors.fill: parent
        visible: root.fastParticlesActive
    }

    Binding { target: root._fastParticles; property: "mode"; value: root._fastMode !== "" ? root._fastMode : "snow"; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "count"; value: Math.max(10, Math.min(root.maxParticles, EffectGovernor.lowPower ? 14 : 28)); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "speed"; value: Theme.effectParticleSpeed; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "wind"; value: Theme.effectWind; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "color"; value: root._primaryParticleColor(); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "secondaryColor"; value: Theme.cfgSecondaryAccent; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "running"; value: root.fastParticlesActive; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "paused"; value: !root.fastParticlesActive || EffectGovernor.paused || !Theme.animEnabled; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "targetFps"; value: EffectGovernor.lowPower ? 20 : 30; when: root.usingFastParticles }

    // ================= 1B. UNIFIED GPU SHADER (AMBIENT / OPTIONAL AURORA / FALLBACK PARTICLES) =================
    ShaderEffect {
        id: effectShader
        anchors.fill: parent
        visible: root.shaderVisible && status !== ShaderEffect.Error
        fragmentShader: EffectGovernor.shaderUrl

        property vector2d uSize: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real uTime: EffectGovernor.time
        property real uIntensity: root.hasAurora ? Math.min(0.65, 0.45 * root.winterScale) : Theme.effectsIntensity
        property real uParticleType: root.fastParticlesActive ? 0.0 : root._particleTypeCode()
        property real uDensity: root.hasParticles
            ? Math.min(0.55, Math.max(0.08, Math.min(root.maxParticles, Theme.effectActiveParticleCount) / 48.0))
            : 0.0
        property real uSpeed: Theme.effectParticleSpeed
        property real uGravity: Theme.effectGravity
        property real uWind: Theme.effectWind
        property real uAurora: root.hasAurora ? 1.0 : 0.0
        property real uGlint: 0.0
        property real uAmbient: root.hasAmbient ? Theme.effectAmbientOpacity : 0.0
        property real uRadius: root.radius
        property color uColor1: root.hasAurora ? Qt.color("#62ccb8") : root._primaryParticleColor()
        property color uColor2: root.hasAurora ? Qt.color("#7cb4ec") : Theme.cfgSecondaryAccent
        property color uColor3: root.hasAurora ? Qt.color("#9d8ee0") : Theme.effectAmbientColor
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

    // ================= 2. «МОРОЗНЕ СКЛО» (СТАТИЧНИЙ ЕФЕКТ, 0% CPU, 0 ТАЙМЕРІВ) =================
    // Тонкий холодний 1px specular-кант зверху та по периметру + ледь помітна
    // морозная віньєтка (кристалічний градієнт alpha 0.04–0.12, масштабується «Насиченістю»).
    Item {
        id: frostGlassLayer
        anchors.fill: parent
        visible: root.showFrostGlass

        readonly property color frostTint: Theme.isLightTheme
            ? Qt.color("#4c92c8")
            : Qt.color("#cbe9ff")
        readonly property color frostRimColor: Theme.isLightTheme
            ? Qt.color("#6aaee0")
            : Qt.color("#e4f4ff")
        readonly property real vignetteAlpha: Math.max(0.035, Math.min(0.12, 0.085 * root.winterScale))
        readonly property real rimAlpha: Math.max(0.05, Math.min(0.16, 0.11 * root.winterScale))
        readonly property real topSpecularAlpha: Math.max(0.14, Math.min(0.42, 0.30 * root.winterScale))
        readonly property bool isCompactBar: root.height < 64

        // Легка верхня морозная кристалічна віньєтка
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: frostGlassLayer.isCompactBar ? parent.height : Math.min(84, Math.max(28, parent.height * 0.22))
            topLeftRadius: root.radius
            topRightRadius: root.radius
            bottomLeftRadius: frostGlassLayer.isCompactBar ? root.radius : 0
            bottomRightRadius: frostGlassLayer.isCompactBar ? root.radius : 0
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(frostGlassLayer.frostTint.r, frostGlassLayer.frostTint.g, frostGlassLayer.frostTint.b,
                                   frostGlassLayer.vignetteAlpha)
                }
                GradientStop {
                    position: 0.55
                    color: Qt.rgba(frostGlassLayer.frostTint.r, frostGlassLayer.frostTint.g, frostGlassLayer.frostTint.b,
                                   frostGlassLayer.vignetteAlpha * 0.28)
                }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        // Тонкі морозні бічні кути (лише для вікон/попапів і LockScreen, не захаращують вузьку панель)
        Rectangle {
            visible: !frostGlassLayer.isCompactBar && parent.width >= 160
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Math.min(64, parent.width * 0.14)
            topLeftRadius: root.radius
            bottomLeftRadius: root.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(frostGlassLayer.frostTint.r, frostGlassLayer.frostTint.g, frostGlassLayer.frostTint.b,
                                   frostGlassLayer.vignetteAlpha * 0.55)
                }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        Rectangle {
            visible: !frostGlassLayer.isCompactBar && parent.width >= 160
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Math.min(64, parent.width * 0.14)
            topRightRadius: root.radius
            bottomRightRadius: root.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(frostGlassLayer.frostTint.r, frostGlassLayer.frostTint.g, frostGlassLayer.frostTint.b,
                                   frostGlassLayer.vignetteAlpha * 0.55)
                }
            }
        }

        // Едва помітний холодний 1px периметр матового скла
        Rectangle {
            anchors.fill: parent
            radius: root.radius
            color: "transparent"
            border.width: DisplayScaleService.activeHairline
            border.color: Qt.rgba(frostGlassLayer.frostRimColor.r, frostGlassLayer.frostRimColor.g,
                                  frostGlassLayer.frostRimColor.b, frostGlassLayer.rimAlpha)
        }

        // Витончена 1px specular-кромка зверху (імітує заломлення світла на грані льоду)
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: Math.min(root.radius * 0.65, 16)
            anchors.rightMargin: Math.min(root.radius * 0.65, 16)
            height: DisplayScaleService.activeHairline
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop {
                    position: 0.22
                    color: Qt.rgba(frostGlassLayer.frostRimColor.r, frostGlassLayer.frostRimColor.g,
                                   frostGlassLayer.frostRimColor.b, frostGlassLayer.topSpecularAlpha * 0.65)
                }
                GradientStop {
                    position: 0.50
                    color: Qt.rgba(frostGlassLayer.frostRimColor.r, frostGlassLayer.frostRimColor.g,
                                   frostGlassLayer.frostRimColor.b, frostGlassLayer.topSpecularAlpha)
                }
                GradientStop {
                    position: 0.78
                    color: Qt.rgba(frostGlassLayer.frostRimColor.r, frostGlassLayer.frostRimColor.g,
                                   frostGlassLayer.frostRimColor.b, frostGlassLayer.topSpecularAlpha * 0.65)
                }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }
    }

    // ================= 3. МІНІМАЛІСТИЧНА МІКРО-LED ГІРЛЯНДА (3–4 px ТОЧКИ + БОКЕ) =================
    HoverHandler {
        id: garlandHover
        enabled: root.showFestiveGarland
    }

    Loader {
        id: garlandLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: root.height < 64 ? Math.min(26, root.height) : 32
        active: root.showFestiveGarland
        sourceComponent: Component {
            Canvas {
                id: garlandCanvas
                anchors.fill: parent
                visible: root.showFestiveGarland
                renderTarget: Canvas.Image
                property int _tickMod: 0

                Connections {
                    target: EffectGovernor
                    enabled: root.animateGarland && root.needsClock
                    function onTimeChanged() {
                        garlandCanvas._tickMod = (garlandCanvas._tickMod + 1) % 2
                        if (garlandCanvas._tickMod === 0 && garlandCanvas.visible && garlandCanvas.width > 40)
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
                    var t = EffectGovernor.time * Math.max(0.35, Theme.effectsSpeed)
                    var scale = Math.max(0.30, Math.min(1.15, root.winterScale))
                    var compact = root.height < 64
                    var pad = compact ? 14 : Math.min(Math.max(root.radius * 0.75, 14), 24)
                    var span = Math.max(20, width - pad * 2)
                    var count = compact
                        ? Math.max(16, Math.min(28, Math.round(span / 76)))
                        : Math.max(8, Math.min(16, Math.round(span / 48)))
                    var topY = compact ? 1.5 : 2.0
                    var sag = compact ? 5.5 : 7.0

                    // Стримана прозорість усередині вікон, щоб текст заголовків залишався чітким
                    ctx.globalAlpha = compact ? 0.92 : (Theme.isLightTheme ? 0.56 : 0.68)

                    // Тонка мінімалістична нитка
                    ctx.save()
                    ctx.globalAlpha *= 0.48
                    ctx.strokeStyle = Theme.garlandWireStroke()
                    ctx.lineWidth = compact ? 0.8 : 0.95
                    ctx.beginPath()
                    ctx.moveTo(pad, topY)
                    for (var i = 0; i < count; ++i) {
                        var x0 = pad + (i / count) * span
                        var x1 = pad + ((i + 1) / count) * span
                        ctx.quadraticCurveTo((x0 + x1) * 0.5, topY + sag, x1, topY)
                    }
                    ctx.stroke()
                    ctx.restore()

                    var bulbs = Theme.garlandPaletteRgb()
                    var hoverX = garlandHover.hovered ? garlandHover.point.position.x : -9999
                    var hoverY = garlandHover.hovered ? garlandHover.point.position.y : -9999

                    for (var b = 0; b < count; ++b) {
                        var bx = pad + ((b + 0.5) / count) * span
                        var by = topY + sag * 0.54
                        var col = bulbs[b % bulbs.length]

                        var pulse = 0.68 + 0.32 * Math.sin(t * 1.05 + b * 0.95)
                        var dist = Math.hypot(bx - hoverX, by - hoverY)
                        var boost = (hoverY >= 0 && hoverY < 64 && dist < 96)
                            ? Math.pow(1.0 - dist / 96.0, 2) * 0.35
                            : 0.0

                        // М'який радіальний ореол боке навколо мікро-LED
                        var glowA = Math.min(0.46, (0.34 * pulse + boost) * scale)
                        var glowR = ((compact ? 8.5 : 9.5) + pulse * 2.5 + boost * 4.0) * (0.80 + scale * 0.20)
                        var grad = ctx.createRadialGradient(bx, by, 0.5, bx, by, glowR)
                        grad.addColorStop(0.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + glowA.toFixed(3) + ")")
                        grad.addColorStop(0.45, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + (glowA * 0.30).toFixed(3) + ")")
                        grad.addColorStop(1.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + ",0)")
                        ctx.fillStyle = grad
                        ctx.beginPath()
                        ctx.arc(bx, by, glowR, 0, Math.PI * 2)
                        ctx.fill()

                        // Акуратна мікро-LED точка (3.0–3.6 px діаметр, без мультяшних патронів)
                        var dotR = compact ? 1.55 : 1.75
                        var dotA = Math.min(0.95, (0.72 + 0.24 * pulse + boost) * Math.min(1.1, scale + 0.12))
                        ctx.fillStyle = "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + dotA.toFixed(3) + ")"
                        ctx.beginPath()
                        ctx.arc(bx, by, dotR, 0, Math.PI * 2)
                        ctx.fill()

                        // Делікатна світла серцевина мікро-LED
                        ctx.fillStyle = "rgba(255, 255, 255, " + Math.min(0.85, 0.45 + 0.25 * pulse).toFixed(3) + ")"
                        ctx.beginPath()
                        ctx.arc(bx, by, dotR * 0.42, 0, Math.PI * 2)
                        ctx.fill()
                    }
                    ctx.restore()
                }
            }
        }
    }

    // ================= 4. ДЕЛІКАТНЕ ПІВНІЧНЕ СЯЙВО (ШИРОКА НЕВАГОМА ХВИЛЯ) =================
    Loader {
        id: auroraCurtainLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: root.height < 64 ? root.height : Math.min(104, Math.max(54, root.height * 0.26))
        active: root.showAuroraCurtain
        sourceComponent: Component {
            Canvas {
                id: auroraCanvas
                anchors.fill: parent
                visible: root.showAuroraCurtain
                renderTarget: Canvas.Image
                property int _tickMod: 0
                opacity: root.height < 64
                    ? Math.min(0.55, 0.42 * root.winterScale)
                    : Math.min(0.42, 0.34 * root.winterScale)

                Connections {
                    target: EffectGovernor
                    enabled: root.allowPulse && root.needsClock && root.showAuroraCurtain
                    function onTimeChanged() {
                        auroraCanvas._tickMod = (auroraCanvas._tickMod + 1) % 2
                        if (auroraCanvas._tickMod === 0 && auroraCanvas.visible && auroraCanvas.width > 40)
                            auroraCanvas.requestPaint()
                    }
                }

                Connections {
                    target: Theme
                    function onWinterIntensityScaleChanged() { if (auroraCanvas.visible) auroraCanvas.requestPaint() }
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
                    var t = EffectGovernor.time * Math.max(0.28, Theme.effectsSpeed * 0.72)
                    // Природні приглушені полярні відтінки без кислотності
                    var bands = [
                        { r: 88,  g: 210, b: 192, a: 0.26, spd: 0.34, freq: 0.0055, base: 0.62 },
                        { r: 108, g: 180, b: 238, a: 0.22, spd: -0.26, freq: 0.0072, base: 0.56 },
                        { r: 158, g: 142, b: 226, a: 0.18, spd: 0.22, freq: 0.0046, base: 0.48 }
                    ]
                    for (var bi = 0; bi < bands.length; ++bi) {
                        var bd = bands[bi]
                        var g = ctx.createLinearGradient(0, 0, 0, height)
                        g.addColorStop(0.0, "rgba(" + bd.r + "," + bd.g + "," + bd.b + "," + bd.a.toFixed(3) + ")")
                        g.addColorStop(0.55, "rgba(" + bd.r + "," + bd.g + "," + bd.b + "," + (bd.a * 0.34).toFixed(3) + ")")
                        g.addColorStop(1.0, "rgba(" + bd.r + "," + bd.g + "," + bd.b + ",0)")
                        ctx.fillStyle = g
                        ctx.beginPath()
                        ctx.moveTo(0, 0)
                        var step = Math.max(22, width / 18)
                        for (var x = 0; x <= width + step; x += step) {
                            var hFrac = bd.base + 0.24 * Math.sin(x * bd.freq + t * bd.spd + bi * 2.15)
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

    // ================= 4B. «ЯЛИНКОВІ КУЛЬКИ» (СТАТИЧНИЙ МІНІМАЛІЗМ, 0% CPU) =================
    // Підключається строго opt-in (1 раз на велике вікно / LockScreen, мінімум 360×260 px).
    Loader {
        id: baublesLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: root.festiveHeroScale ? 124 : 74
        active: root.showBaublesLayer
        sourceComponent: Component {
            Canvas {
                id: baublesCanvas
                anchors.fill: parent
                visible: root.showBaublesLayer
                renderTarget: Canvas.Image
                opacity: root.festiveHeroScale
                    ? Math.min(0.95, 0.80 * root.winterScale)
                    : Math.min(0.76, 0.56 * root.winterScale)

                onVisibleChanged: if (visible) requestPaint()
                onWidthChanged: if (visible) requestPaint()
                onHeightChanged: if (visible) requestPaint()
                Component.onCompleted: if (visible) requestPaint()

                Connections {
                    target: Theme
                    function onWinterGarlandPaletteChanged() { if (baublesCanvas.visible) baublesCanvas.requestPaint() }
                    function onAccentChanged() { if (baublesCanvas.visible) baublesCanvas.requestPaint() }
                    function onAccentSecondaryChanged() { if (baublesCanvas.visible) baublesCanvas.requestPaint() }
                    function onIsLightThemeChanged() { if (baublesCanvas.visible) baublesCanvas.requestPaint() }
                }

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    if (!visible || width < 360) return

                    ctx.save()
                    root._clipRoundedRect(ctx, width, height, root.radius, true)

                    var pal = Theme.festiveDecorPalette()
                    var cols = pal.baubles
                    var capCol = pal.cap
                    var hero = root.festiveHeroScale
                    var s = hero ? 1.0 : 0.72
                    var stringStroke = Theme.isLightTheme
                        ? "rgba(62, 78, 96, 0.34)"
                        : "rgba(220, 232, 246, 0.28)"

                    function drawBauble(cx, cordLen, r, rgb) {
                        var cy = cordLen + r + 2.5 * s
                        // Тонка 1px нитка від верхньої кромки
                        ctx.strokeStyle = stringStroke
                        ctx.lineWidth = 1.0
                        ctx.beginPath()
                        ctx.moveTo(cx, 0)
                        ctx.lineTo(cx, cy - r - 2.2 * s)
                        ctx.stroke()

                        // Ледь помітний ореол навколо скляної кульки
                        var halo = ctx.createRadialGradient(cx, cy, r * 0.4, cx, cy, r * 1.9)
                        halo.addColorStop(0.0, "rgba(" + rgb[0] + "," + rgb[1] + "," + rgb[2] + ",0.20)")
                        halo.addColorStop(1.0, "rgba(" + rgb[0] + "," + rgb[1] + "," + rgb[2] + ",0)")
                        ctx.fillStyle = halo
                        ctx.beginPath()
                        ctx.arc(cx, cy, r * 1.9, 0, Math.PI * 2)
                        ctx.fill()

                        // Металевий ковпачок і петелька
                        var capW = Math.max(4.0, r * 0.46)
                        var capH = Math.max(2.6, r * 0.28)
                        ctx.fillStyle = "rgba(" + capCol[0] + "," + capCol[1] + "," + capCol[2] + ",0.88)"
                        ctx.beginPath()
                        ctx.roundedRect(cx - capW * 0.5, cy - r - capH * 0.75, capW, capH, 1.2)
                        ctx.fill()

                        ctx.strokeStyle = "rgba(" + capCol[0] + "," + capCol[1] + "," + capCol[2] + ",0.78)"
                        ctx.lineWidth = 0.9
                        ctx.beginPath()
                        ctx.arc(cx, cy - r - capH * 0.95, capW * 0.24, Math.PI, 0)
                        ctx.stroke()

                        // Сферичний градієнт (мінімалістичне скло без грубої обводки)
                        var lr = Math.min(255, Math.round(rgb[0] + (255 - rgb[0]) * 0.45))
                        var lg = Math.min(255, Math.round(rgb[1] + (255 - rgb[1]) * 0.45))
                        var lb = Math.min(255, Math.round(rgb[2] + (255 - rgb[2]) * 0.45))
                        var dr = Math.round(rgb[0] * 0.56)
                        var dg = Math.round(rgb[1] * 0.56)
                        var db = Math.round(rgb[2] * 0.56)

                        var sg = ctx.createRadialGradient(cx - r * 0.32, cy - r * 0.32, r * 0.12, cx, cy, r)
                        sg.addColorStop(0.0, "rgba(" + lr + "," + lg + "," + lb + ",0.96)")
                        sg.addColorStop(0.58, "rgba(" + rgb[0] + "," + rgb[1] + "," + rgb[2] + ",0.94)")
                        sg.addColorStop(1.0, "rgba(" + dr + "," + dg + "," + db + ",0.92)")
                        ctx.fillStyle = sg
                        ctx.beginPath()
                        ctx.arc(cx, cy, r, 0, Math.PI * 2)
                        ctx.fill()

                        // Делікатний білий скляний блік
                        ctx.save()
                        ctx.translate(cx - r * 0.32, cy - r * 0.32)
                        ctx.rotate(-0.55)
                        ctx.fillStyle = "rgba(255, 255, 255, 0.52)"
                        ctx.beginPath()
                        ctx.ellipse(0, 0, r * 0.24, r * 0.12, 0, 0, Math.PI * 2)
                        ctx.fill()
                        ctx.restore()
                    }

                    var place = String(root.baublesPlacement || "right")
                    var rInset = Math.max(18, root.baublesRightInset)
                    var lInset = Math.max(18, root.baublesLeftInset)

                    if (place === "both" || place === "right") {
                        drawBauble(width - rInset - 14 * s, 26 * s, 10.5 * s, cols[0])
                        drawBauble(width - rInset - 44 * s, 44 * s, 8.5 * s,  cols[1])
                        if (hero || width >= 540)
                            drawBauble(width - rInset - 72 * s, 20 * s, 7.2 * s, cols[2])
                    }
                    if (place === "both" || place === "left") {
                        drawBauble(lInset + 18 * s, 38 * s, 10.0 * s, cols[1])
                        drawBauble(lInset + 48 * s, 22 * s, 8.0 * s,  cols[2])
                        if (hero)
                            drawBauble(lInset + 76 * s, 50 * s, 7.4 * s, cols[0])
                    }

                    ctx.restore()
                }
            }
        }
    }

    // ================= 4C. «СНІГОВИК, ПОДАРУНКИ ТА ЛЬОДЯНИКИ» (СТАТИЧНА КОМПОЗИЦІЯ, 0% CPU) =================
    // Строго 1 екземпляр на велике вікно / LockScreen (мінімум 360×260 px, opt-in).
    Loader {
        id: festiveDecorLoader
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: root.festiveHeroScale ? 256 : 194
        height: root.festiveHeroScale ? 156 : 118
        active: root.showFestiveDecorLayer
        sourceComponent: Component {
            Canvas {
                id: festiveDecorCanvas
                anchors.fill: parent
                visible: root.showFestiveDecorLayer
                renderTarget: Canvas.Image
                opacity: root.festiveHeroScale
                    ? Math.min(0.92, 0.78 * root.winterScale)
                    : Math.min(0.56, 0.42 * root.winterScale)

                onVisibleChanged: if (visible) requestPaint()
                onWidthChanged: if (visible) requestPaint()
                onHeightChanged: if (visible) requestPaint()
                Component.onCompleted: if (visible) requestPaint()

                Connections {
                    target: Theme
                    function onWinterGarlandPaletteChanged() { if (festiveDecorCanvas.visible) festiveDecorCanvas.requestPaint() }
                    function onAccentChanged() { if (festiveDecorCanvas.visible) festiveDecorCanvas.requestPaint() }
                    function onAccentSecondaryChanged() { if (festiveDecorCanvas.visible) festiveDecorCanvas.requestPaint() }
                    function onIsLightThemeChanged() { if (festiveDecorCanvas.visible) festiveDecorCanvas.requestPaint() }
                }

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    if (!visible || width < 140 || height < 90) return

                    ctx.save()
                    // Строге скруглення по нижньому правому куту вікна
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

                    var pal = Theme.festiveDecorPalette()
                    var s = root.festiveHeroScale ? 1.0 : 0.74
                    var baseY = height - 10 * s
                    var rightPad = 16 * s

                    function rgbaStr(rgb, a) {
                        return "rgba(" + rgb[0] + "," + rgb[1] + "," + rgb[2] + "," + a.toFixed(3) + ")"
                    }

                    function drawCandyCane(cx, by, caneH, tiltRad, stripeRgb) {
                        ctx.save()
                        ctx.translate(cx, by)
                        ctx.rotate(tiltRad)
                        var lw = Math.max(3.4, 5.2 * s)
                        var hookR = 6.2 * s
                        var stemH = caneH - hookR

                        // Побудова контуру тростини (J-форма)
                        ctx.lineCap = "round"
                        ctx.lineJoin = "round"

                        // Біла основа тростини
                        ctx.strokeStyle = "rgba(246, 250, 255, 0.95)"
                        ctx.lineWidth = lw
                        ctx.beginPath()
                        ctx.moveTo(0, 0)
                        ctx.lineTo(0, -stemH)
                        ctx.arc(hookR, -stemH, hookR, Math.PI, 0, false)
                        ctx.lineTo(hookR * 2, -stemH + hookR * 0.45)
                        ctx.stroke()

                        // Полоски на льодянику (пунктирний діагональний штрих поверх тієї ж дуги)
                        ctx.strokeStyle = rgbaStr(stripeRgb, 0.92)
                        ctx.lineWidth = lw * 0.78
                        ctx.setLineDash([3.6 * s, 4.2 * s])
                        ctx.beginPath()
                        ctx.moveTo(0, -2 * s)
                        ctx.lineTo(0, -stemH)
                        ctx.arc(hookR, -stemH, hookR, Math.PI, 0, false)
                        ctx.lineTo(hookR * 2, -stemH + hookR * 0.45)
                        ctx.stroke()
                        ctx.setLineDash([])

                        // Тонкий глянцевий блік
                        ctx.strokeStyle = "rgba(255, 255, 255, 0.34)"
                        ctx.lineWidth = Math.max(1.0, lw * 0.22)
                        ctx.beginPath()
                        ctx.moveTo(-lw * 0.2, -3 * s)
                        ctx.lineTo(-lw * 0.2, -stemH)
                        ctx.stroke()
                        ctx.restore()
                    }

                    function drawGiftBox(x, by, bw, bh, boxRgb, ribRgb) {
                        var y = by - bh
                        // М'яка тінь під коробкою
                        ctx.fillStyle = "rgba(6, 12, 22, 0.18)"
                        ctx.beginPath()
                        ctx.ellipse(x + bw * 0.5, by + 1.2 * s, bw * 0.54, 3.0 * s, 0, 0, Math.PI * 2)
                        ctx.fill()

                        // Основний корпус коробки з м'яким градієнтом
                        var bg = ctx.createLinearGradient(x, y, x + bw, by)
                        bg.addColorStop(0.0, rgbaStr([
                            Math.min(255, boxRgb[0] + 24),
                            Math.min(255, boxRgb[1] + 24),
                            Math.min(255, boxRgb[2] + 24)
                        ], 0.94))
                        bg.addColorStop(1.0, rgbaStr([
                            Math.round(boxRgb[0] * 0.74),
                            Math.round(boxRgb[1] * 0.74),
                            Math.round(boxRgb[2] * 0.74)
                        ], 0.94))
                        ctx.fillStyle = bg
                        ctx.beginPath()
                        ctx.roundedRect(x, y, bw, bh, 3.0 * s)
                        ctx.fill()

                        // Акуратна кришка зверху
                        var lidH = Math.max(4.5, bh * 0.24)
                        ctx.fillStyle = rgbaStr([
                            Math.min(255, boxRgb[0] + 34),
                            Math.min(255, boxRgb[1] + 34),
                            Math.min(255, boxRgb[2] + 34)
                        ], 0.96)
                        ctx.beginPath()
                        ctx.roundedRect(x - 1.4 * s, y - 0.5 * s, bw + 2.8 * s, lidH, 2.2 * s)
                        ctx.fill()

                        // Хрестоподібна стрічка
                        var ribW = Math.max(3.2, bw * 0.16)
                        ctx.fillStyle = rgbaStr(ribRgb, 0.94)
                        ctx.fillRect(x + (bw - ribW) * 0.5, y - 0.5 * s, ribW, bh + 0.5 * s)
                        ctx.fillRect(x, y + bh * 0.54 - ribW * 0.4, bw, ribW * 0.8)

                        // Мінімалістичний подвійний бант зверху
                        var bx = x + bw * 0.5
                        var byTop = y - 0.5 * s
                        var loopW = bw * 0.26
                        var loopH = Math.max(4.2, bh * 0.22)
                        ctx.strokeStyle = rgbaStr(ribRgb, 0.95)
                        ctx.lineWidth = Math.max(1.8, 2.4 * s)
                        ctx.beginPath()
                        ctx.ellipse(bx - loopW * 0.55, byTop - loopH * 0.45, loopW * 0.58, loopH * 0.48, -0.35, 0, Math.PI * 2)
                        ctx.stroke()
                        ctx.beginPath()
                        ctx.ellipse(bx + loopW * 0.55, byTop - loopH * 0.45, loopW * 0.58, loopH * 0.48, 0.35, 0, Math.PI * 2)
                        ctx.stroke()
                        ctx.fillStyle = rgbaStr(ribRgb, 0.98)
                        ctx.beginPath()
                        ctx.arc(bx, byTop - 1.2 * s, 2.1 * s, 0, Math.PI * 2)
                        ctx.fill()
                    }

                    function drawMinimalSnowman(cx, by) {
                        var r1 = 21 * s
                        var r2 = 14.5 * s
                        var r3 = 10.2 * s
                        var y1 = by - r1 * 0.86
                        var y2 = y1 - r1 * 0.78 - r2 * 0.62
                        var y3 = y2 - r2 * 0.80 - r3 * 0.68

                        // Легка контактна тінь
                        ctx.fillStyle = "rgba(6, 12, 22, 0.20)"
                        ctx.beginPath()
                        ctx.ellipse(cx, by + 1.0 * s, r1 * 1.06, 3.8 * s, 0, 0, Math.PI * 2)
                        ctx.fill()

                        // Три м'які сфери з делікатним градієнтом
                        var balls = [[cx, y1, r1], [cx, y2, r2], [cx, y3, r3]]
                        for (var b = 0; b < balls.length; ++b) {
                            var bx = balls[b][0], bcy = balls[b][1], br = balls[b][2]
                            var g = ctx.createRadialGradient(bx - br * 0.30, bcy - br * 0.30, br * 0.12, bx, bcy, br)
                            g.addColorStop(0.0, "rgba(255, 255, 255, 0.96)")
                            g.addColorStop(0.72, "rgba(226, 239, 252, 0.92)")
                            g.addColorStop(1.0, "rgba(182, 208, 234, 0.88)")
                            ctx.fillStyle = g
                            ctx.beginPath()
                            ctx.arc(bx, bcy, br, 0, Math.PI * 2)
                            ctx.fill()
                        }

                        // Маленькі вуглики-ґудзики (2 шт)
                        ctx.fillStyle = "rgba(30, 38, 52, 0.86)"
                        ctx.beginPath()
                        ctx.arc(cx, y2 - 2.6 * s, 1.5 * s, 0, Math.PI * 2)
                        ctx.arc(cx, y2 + 3.4 * s, 1.5 * s, 0, Math.PI * 2)
                        ctx.fill()

                        // Акуратний шарфик у колір палітри
                        ctx.fillStyle = rgbaStr(pal.scarf, 0.95)
                        ctx.beginPath()
                        ctx.roundedRect(cx - r3 * 0.96, y3 + r3 * 0.62, r3 * 1.92, 4.4 * s, 2.2 * s)
                        ctx.fill()
                        // Хвостик шарфа
                        ctx.beginPath()
                        ctx.moveTo(cx + r3 * 0.25, y3 + r3 * 0.92)
                        ctx.lineTo(cx + r3 * 0.78, y3 + r3 * 0.92)
                        ctx.lineTo(cx + r3 * 0.98, y2 + r2 * 0.42)
                        ctx.lineTo(cx + r3 * 0.38, y2 + r2 * 0.48)
                        ctx.closePath()
                        ctx.fill()

                        // Очі-вуглики
                        ctx.fillStyle = "rgba(26, 32, 46, 0.90)"
                        ctx.beginPath()
                        ctx.arc(cx - 3.3 * s, y3 - 1.8 * s, 1.35 * s, 0, Math.PI * 2)
                        ctx.arc(cx + 3.3 * s, y3 - 1.8 * s, 1.35 * s, 0, Math.PI * 2)
                        ctx.fill()

                        // Акуратна морквинка
                        ctx.fillStyle = "rgba(238, 134, 56, 0.95)"
                        ctx.beginPath()
                        ctx.moveTo(cx, y3 - 0.3 * s)
                        ctx.lineTo(cx + 7.4 * s, y3 + 1.4 * s)
                        ctx.lineTo(cx, y3 + 2.3 * s)
                        ctx.closePath()
                        ctx.fill()

                        // Стриманий мінімалістичний циліндр
                        ctx.fillStyle = "rgba(32, 38, 52, 0.92)"
                        ctx.beginPath()
                        ctx.roundedRect(cx - r3 * 1.12, y3 - r3 * 0.96, r3 * 2.24, 3.0 * s, 1.4 * s)
                        ctx.fill()
                        ctx.beginPath()
                        ctx.roundedRect(cx - r3 * 0.68, y3 - r3 * 1.98, r3 * 1.36, r3 * 1.08, 1.8 * s)
                        ctx.fill()
                        ctx.fillStyle = rgbaStr(pal.scarf, 0.92)
                        ctx.fillRect(cx - r3 * 0.68, y3 - r3 * 1.18, r3 * 1.36, 2.2 * s)
                    }

                    // Розташування єдиної композиції в правому нижньому куті:
                    // ліворуч — льодяники та дві подарункові коробки, праворуч — мінімалістичний сніговик
                    var snowX = width - rightPad - 30 * s
                    var gift1X = snowX - 78 * s
                    var gift2X = snowX - 48 * s

                    // Льодяники-тростини злегка нахилені біля подарунків
                    drawCandyCane(gift1X - 10 * s, baseY - 2 * s, 38 * s, -0.22, pal.candyStripe)
                    drawCandyCane(gift1X + 26 * s, baseY - 28 * s, 30 * s, 0.28, pal.candyStripe)

                    // Подарункові коробки різного розміру
                    drawGiftBox(gift1X, baseY, 34 * s, 30 * s, pal.gift1Box, pal.gift1Ribbon)
                    drawGiftBox(gift2X, baseY + 1 * s, 24 * s, 22 * s, pal.gift2Box, pal.gift2Ribbon)

                    // Сніговик
                    drawMinimalSnowman(snowX, baseY)

                    ctx.restore()
                }
            }
        }
    }

    // ================= 5. BORDER EFFECTS (SYNCED TO EFFECT GOVERNOR) =================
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
