import QtQuick
import "."

// ============================================================================
// WinterBackdropEffect — стримана зимова атмосфера для шпалер (WallpaperLayer)
// та екрана блокування (LockScreen). НІКОЛИ не малюється поверх вікон програм.
//
// Склад (усе без кліпарту / сніговиків / бурульок):
//   1. «Зимовий настрій» (winterMood): статична атмосферна вуаль по краях
//      (0% CPU, 0 таймерів; 3 палітри: Арктична ніч / Морозний світанок / Затишний вечір).
//   2. «Снігопад на фоні» + «Морозне боке та іскри» (snowfall + winterBokeh):
//      єдиний нативний C++ QSG-шар `QsuaFast.FastParticles` (1 draw call,
//      3-шаровий сніг + розфокусоване боке + діамантова пил у верхній частині).
//   3. «Північне сяйво» (LockScreen): м'яка невагома полярна хвиля у верхній частині.
//   4. «Гірлянда» (LockScreen): тонка мінімалістична нитка з мікро-LED (3–4 px).
// ============================================================================
Item {
    id: root

    property bool active: false
    property bool showTopGarland: false
    property bool allowAurora: true
    property bool allowBokeh: true
    property bool allowMood: true
    property bool allowStars: false

    anchors.fill: parent
    visible: root.active
    enabled: false
    clip: true

    readonly property bool showSnow: Theme.winterSnowfallActive
    readonly property bool showBokeh: root.allowBokeh && Theme.winterBokehActive
    readonly property bool showMood: root.allowMood && Theme.winterMoodActive
    readonly property bool isAurora: root.allowAurora && Theme.winterAuroraActive
    readonly property bool isStarry: root.allowStars && Theme.winterStarryActive
    readonly property bool isLight: Theme.isLightTheme
    readonly property real intensityScale: Theme.winterIntensityScale

    property Item _fastParticles: null
    readonly property bool usingFastParticles: _fastParticles !== null
    readonly property string particleMode: Config.winterAtmosphereParticleMode
    readonly property bool fastLayerActive: root.active && (root.showSnow || root.showBokeh)

    // Помірна щільність 3-шарового снігу без «білого шуму»
    readonly property int fastParticleCount: {
        if (!root.showSnow)
            return 0
        var base = Math.round(76 * Theme.winterSnowDensity)
        if (root.particleMode === "rain")
            base = Math.round(base * 1.1)
        else if (root.particleMode === "fireflies")
            base = Math.round(base * 0.50)
        else if (root.particleMode === "sakura")
            base = Math.round(base * 0.60)
        var scaled = Math.round(base * Math.max(0.45, Math.min(1.25, Config.winterAtmosphereSnowDensity)))
        return EffectGovernor.lowPower ? Math.min(scaled, 48) : Math.max(18, Math.min(125, scaled))
    }

    readonly property color fastPrimaryColor: {
        if (root.particleMode === "rain")
            return root.isLight ? Qt.color("#3b82f6") : Qt.color("#a8d4ff")
        if (root.particleMode === "sakura")
            return Qt.color("#ffb7c5")
        if (root.particleMode === "fireflies")
            return Qt.color("#ffe885")
        return root.isLight ? Qt.color("#5a96c8") : Qt.color("#eef7ff")
    }

    readonly property color fastSecondaryColor: {
        if (root.particleMode === "rain")
            return root.isLight ? Qt.color("#60a5fa") : Qt.color("#7bb8f5")
        if (root.particleMode === "sakura")
            return Qt.color("#ffdbe4")
        if (root.particleMode === "fireflies")
            return Qt.color("#80ffb4")
        return root.isLight ? Qt.color("#8cc0ea") : Qt.color("#bddcff")
    }

    readonly property color bokehPrimaryColor: {
        var preset = Theme.winterMoodPreset
        if (root.showMood && preset === "cozy_evening")
            return root.isLight ? Qt.color("#d9984a") : Qt.color("#f5c78a")
        if (root.showMood && preset === "frost_dawn")
            return root.isLight ? Qt.color("#5aa9e6") : Qt.color("#bae6fd")
        return root.isLight ? Qt.color("#6098d2") : Qt.color("#cbe5ff")
    }

    readonly property color bokehSecondaryColor: {
        var preset = Theme.winterMoodPreset
        if (root.showMood && preset === "cozy_evening")
            return root.isLight ? Qt.color("#c07d42") : Qt.color("#e4a56b")
        if (root.showMood && preset === "frost_dawn")
            return root.isLight ? Qt.color("#7c8ae6") : Qt.color("#a5b4fc")
        return root.isLight ? Qt.color("#7a9fd4") : Qt.color("#93c5fd")
    }

    // 3 палітри «Зимовий настрій» (статичні градієнти, 0% CPU)
    readonly property color moodTopColor: {
        var p = Theme.winterMoodPreset
        if (p === "cozy_evening") return root.isLight ? Qt.color("#b46928") : Qt.color("#d98a36")
        if (p === "frost_dawn")   return root.isLight ? Qt.color("#2a82b8") : Qt.color("#38bdf8")
        return root.isLight ? Qt.color("#284b86") : Qt.color("#2b56a8")
    }

    readonly property color moodEdgeColor: {
        var p = Theme.winterMoodPreset
        if (p === "cozy_evening") return root.isLight ? Qt.color("#8f4a24") : Qt.color("#9a4b1e")
        if (p === "frost_dawn")   return root.isLight ? Qt.color("#4c56b8") : Qt.color("#6366f1")
        return root.isLight ? Qt.color("#1e3666") : Qt.color("#172d5e")
    }

    readonly property real moodAlpha: {
        var base = root.isLight ? 0.08 : 0.13
        return Math.max(0.03, Math.min(0.20, base * root.intensityScale))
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

    // ================= 1. «ЗИМОВИЙ НАСТРІЙ» (СТАТИЧНА ВУАЛЬ ПО КРАЯХ, 0% CPU) =================
    Item {
        id: moodLayer
        anchors.fill: parent
        visible: root.active && root.showMood
        z: 0

        // М'яке верхнє атмосферне світіння
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: Math.round(parent.height * 0.42)
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(root.moodTopColor.r, root.moodTopColor.g, root.moodTopColor.b, root.moodAlpha) }
                GradientStop { position: 0.55; color: Qt.rgba(root.moodTopColor.r, root.moodTopColor.g, root.moodTopColor.b, root.moodAlpha * 0.28) }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        // Делікатне нижнє затемнення/відтінок по краю
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.round(parent.height * 0.36)
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.52; color: Qt.rgba(root.moodEdgeColor.r, root.moodEdgeColor.g, root.moodEdgeColor.b, root.moodAlpha * 0.32) }
                GradientStop { position: 1.0; color: Qt.rgba(root.moodEdgeColor.r, root.moodEdgeColor.g, root.moodEdgeColor.b, root.moodAlpha * 0.92) }
            }
        }

        // Легкі бічні віньєтки для глибини сцени
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Math.round(parent.width * 0.22)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(root.moodEdgeColor.r, root.moodEdgeColor.g, root.moodEdgeColor.b, root.moodAlpha * 0.58) }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Math.round(parent.width * 0.22)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: Qt.rgba(root.moodEdgeColor.r, root.moodEdgeColor.g, root.moodEdgeColor.b, root.moodAlpha * 0.58) }
            }
        }
    }

    // ================= 2A. NATIVE C++ FASTPARTICLES (3-ШАРОВИЙ СНІГ + БОКЕ ТА ІСКРИ, 1 DRAW CALL) =================
    Item {
        id: fastParticlesHost
        anchors.fill: parent
        visible: root.usingFastParticles && root.fastLayerActive
        z: 1
    }

    Binding { target: root._fastParticles; property: "mode"; value: root.particleMode; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "particlesEnabled"; value: root.showSnow; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "count"; value: root.fastParticleCount; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "speed"; value: Math.max(0.3, Theme.winterSnowSpeed); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "wind"; value: root.particleMode === "rain" ? 0.42 : (root.particleMode === "sakura" ? 0.30 : 0.18); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "turbulence"; value: root.particleMode === "rain" ? 0.1 : 0.38; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "color"; value: root.fastPrimaryColor; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "secondaryColor"; value: root.fastSecondaryColor; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "bokehEnabled"; value: root.showBokeh; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "bokehIntensity"; value: Math.max(0.25, Math.min(1.25, root.intensityScale)); when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "bokehColor"; value: root.bokehPrimaryColor; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "bokehSecondaryColor"; value: root.bokehSecondaryColor; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "running"; value: root.fastLayerActive; when: root.usingFastParticles }
    Binding { target: root._fastParticles; property: "paused"; value: !root.fastLayerActive || EffectGovernor.paused || !Theme.animEnabled; when: root.usingFastParticles }
    // Плавний сніг на 24 FPS (18 у lowPower), а режим «лише боке» — на 15 FPS
    Binding {
        target: root._fastParticles
        property: "targetFps"
        value: !root.showSnow ? 15 : (EffectGovernor.lowPower ? 18 : 24)
        when: root.usingFastParticles
    }

    // Статичний легкий fallback для «Морозне боке», якщо QsuaFast недоступний
    Item {
        anchors.fill: parent
        visible: !root.usingFastParticles && root.active && root.showBokeh
        z: 1

        Repeater {
            model: [
                { fx: 0.14, fy: 0.18, r: 72, a: 0.07 },
                { fx: 0.34, fy: 0.12, r: 54, a: 0.06 },
                { fx: 0.62, fy: 0.16, r: 84, a: 0.065 },
                { fx: 0.84, fy: 0.22, r: 66, a: 0.075 },
                { fx: 0.22, fy: 0.42, r: 48, a: 0.05 },
                { fx: 0.78, fy: 0.46, r: 58, a: 0.055 }
            ]
            delegate: Rectangle {
                required property var modelData
                x: parent.width * modelData.fx - modelData.r
                y: parent.height * modelData.fy - modelData.r
                width: modelData.r * 2
                height: modelData.r * 2
                radius: modelData.r
                color: Qt.rgba(root.bokehPrimaryColor.r, root.bokehPrimaryColor.g, root.bokehPrimaryColor.b,
                               Math.min(0.12, modelData.a * root.intensityScale))
            }
        }
    }

    // ================= 2B. М'ЯКЕ ПІВНІЧНЕ СЯЙВО (ТА FALLBACK GLSL-СНІГ) =================
    ShaderEffect {
        id: snowShader
        anchors.fill: parent
        z: 2
        visible: root.needsShader && status !== ShaderEffect.Error
        fragmentShader: EffectGovernor.shaderUrl

        property vector2d uSize: Qt.vector2d(Math.max(1, width), Math.max(1, height))
        property real uTime: EffectGovernor.time
        // Пом'якшена інтенсивність, щоб полярна хвиля виглядала невагомо і без кислотності
        property real uIntensity: Math.max(0.32, Math.min(0.82, 0.56 * root.intensityScale))
        property real uParticleType: (!root.usingFastParticles && root.showSnow) ? 1.0 : ((root.isStarry && !root.isLight) ? 2.0 : 0.0)
        property real uDensity: {
            if (!(!root.usingFastParticles && root.showSnow) && !(root.isStarry && !root.isLight)) return 0.0
            var baseD = 0.28 + Theme.winterSnowDensity * 0.24
            return EffectGovernor.lowPower ? Math.min(baseD, 0.30) : Math.min(0.54, baseD)
        }
        property real uSpeed: 0.85 * Math.max(0.3, Theme.winterSnowSpeed)
        property real uGravity: root.showSnow ? 0.82 : 0.0
        property real uWind: root.showSnow ? 0.18 : 0.0
        property real uAurora: (root.isAurora && !root.isLight) ? 1.0 : 0.0
        property real uGlint: 0.0
        property real uAmbient: 0.0
        property real uRadius: 0.0
        property color uColor1: root.isAurora ? Qt.color("#62ccb8") : (root.isLight ? Qt.color("#5a96c8") : Qt.color("#eef7ff"))
        property color uColor2: root.isAurora ? Qt.color("#7cb4ec") : Theme.cfgSecondaryAccent
        property color uColor3: root.isAurora ? Qt.color("#9d8ee0") : Theme.cfgAccent
    }

    // ================= 3. МІНІМАЛІСТИЧНА МІКРО-LED ГІРЛЯНДА (LOCKSCREEN ONLY) =================
    Loader {
        id: topGarlandLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 36
        z: 3
        active: root.active && root.showTopGarland
        sourceComponent: Component {
            Canvas {
                id: lockGarlandCanvas
                anchors.fill: parent
                visible: root.active && root.showTopGarland
                renderTarget: Canvas.Image
                property int _tickMod: 0

                Connections {
                    target: EffectGovernor
                    enabled: root.needsClock && root.showTopGarland
                    function onTimeChanged() {
                        // Плавна перемальовка ~12–15 FPS достатня для м'якого дихання мікро-LED
                        lockGarlandCanvas._tickMod = (lockGarlandCanvas._tickMod + 1) % 2
                        if (lockGarlandCanvas._tickMod === 0 && lockGarlandCanvas.visible && lockGarlandCanvas.width > 60)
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

                    var t = EffectGovernor.time * Math.max(0.35, Theme.winterSnowSpeed)
                    var scale = Math.max(0.30, Math.min(1.15, root.intensityScale))
                    var bulbCount = Math.max(12, Math.min(22, Math.round(width / 100)))
                    var segW = width / bulbCount

                    // Тонка мінімалістична нитка
                    ctx.save()
                    ctx.globalAlpha = 0.52
                    ctx.strokeStyle = Theme.garlandWireStroke()
                    ctx.lineWidth = 0.9
                    ctx.beginPath()
                    ctx.moveTo(0, 4)
                    for (var gi = 0; gi < bulbCount; ++gi) {
                        var gx0 = gi * segW
                        var gx1 = (gi + 1) * segW
                        ctx.quadraticCurveTo((gx0 + gx1) * 0.5, 17, gx1, 4)
                    }
                    ctx.stroke()
                    ctx.restore()

                    var bulbs = Theme.garlandPaletteRgb()
                    for (var bi = 0; bi < bulbCount; ++bi) {
                        var bx = (bi + 0.5) * segW
                        var by = 11.5
                        var col = bulbs[bi % bulbs.length]
                        var pulse = 0.68 + 0.32 * Math.sin(t * 0.95 + bi * 1.05)

                        // М'який радіальний ореол боке
                        var glowR = (9.5 + pulse * 4.5) * (0.78 + scale * 0.24)
                        var glowA = Math.min(0.42, 0.34 * pulse * scale)
                        var bg = ctx.createRadialGradient(bx, by, 0.6, bx, by, glowR)
                        bg.addColorStop(0.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + glowA.toFixed(3) + ")")
                        bg.addColorStop(0.45, "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + (glowA * 0.32).toFixed(3) + ")")
                        bg.addColorStop(1.0, "rgba(" + col[0] + "," + col[1] + "," + col[2] + ",0)")
                        ctx.fillStyle = bg
                        ctx.beginPath(); ctx.arc(bx, by, glowR, 0, Math.PI * 2); ctx.fill()

                        // Акуратна мікро-LED точка (діаметр ~3.4 px)
                        var dotA = Math.min(0.92, (0.68 + 0.24 * pulse) * Math.min(1.08, scale + 0.15))
                        ctx.fillStyle = "rgba(" + col[0] + "," + col[1] + "," + col[2] + "," + dotA.toFixed(3) + ")"
                        ctx.beginPath(); ctx.arc(bx, by, 1.7, 0, Math.PI * 2); ctx.fill()

                        ctx.fillStyle = "rgba(255, 255, 255, " + (0.48 + 0.24 * pulse).toFixed(3) + ")"
                        ctx.beginPath(); ctx.arc(bx, by, 0.7, 0, Math.PI * 2); ctx.fill()
                    }
                }
            }
        }
    }
}
