pragma Singleton
import QtQuick
import "."
import "./ThemeEffectsData.js" as ThemeEffectsData

QtObject {
    id: root

    // ================= FALLBACK: DESERT GOLD =================
    // Базові дефолтні кольори Obriy (Desert Gold) — використовуються,
    // коли Config ще не дав коректного значення (порожній/невалідний hex).
    readonly property color _mochaBg:          "#171108"
    readonly property color _mochaMantle:      "#1f170c"
    readonly property color _mochaBase:        "#261c0f"
    readonly property color _mochaSurface:     "#302414"
    readonly property color _mochaSurfaceHover:"#453620"
    readonly property color _mochaSurfaceActive:"#5b4b31"
    readonly property color _mochaAccent:      "#d6aa5c"
    readonly property color _mochaAccentHover: "#e4be78"

    // ================= ВАЛІДАЦІЯ / ХЕЛПЕРИ =================
    function _safeColor(str, fallback) {
        var s = String(str || "")
        if (/^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$/.test(s))
            return s
        return fallback
    }

    function _mix(c1, c2, t) {
        // явная конвертация: строковые литералы не автовыражаются в color внутри JS
        var a = Qt.color(c1)
        var b = Qt.color(c2)
        return Qt.rgba(a.r + (b.r - a.r) * t,
                       a.g + (b.g - a.g) * t,
                       a.b + (b.b - a.b) * t, 1)
    }

    // ================= ДИНАМІЧНІ КОЛЬОРИ З CONFIG =================
    // Theme ← Config (односторонній зв'язок, без циклів: Config не знає про Theme)
    readonly property color cfgBg:      _safeColor(Config.themeBackground, root._mochaBg)
    readonly property color cfgSurface: _safeColor(Config.themeSurface,  root._mochaSurface)
    readonly property color cfgAccent:  _safeColor(Config.themeAccent,   root._mochaAccent)

    // === РОЗШИРЕНА ПАЛІТРА (редагована в налаштуваннях) ===
    readonly property color cfgSecondaryAccent: _safeColor(Config.themeSecondaryAccent, "#9fbd73")
    readonly property color cfgText:            _safeColor(Config.themeText,            "#f5eedf")
    readonly property color cfgTextSub:         _safeColor(Config.themeSecondaryText,   "#b7aa91")
    readonly property color cfgBorder:          _safeColor(Config.themeBorder,          "#5b4b31")
    readonly property color cfgSuccess:         _safeColor(Config.themeSuccess,         "#73cf8d")
    readonly property color cfgWarning:         _safeColor(Config.themeWarning,         "#ffc857")
    readonly property color cfgError:           _safeColor(Config.themeError,           "#f3808e")

    // === GRADIENT STUDIO (Theme Studio 2.0) ===
    // Напрямок завжди горизонтальний (ліворуч направо).
    readonly property bool  cfgGradientEnabled: Config.themeGradientEnabled === true
    readonly property color cfgGradientColor1: _safeColor(Config.themeGradientColor1, root._mochaBg)
    readonly property color cfgGradientColor2: _safeColor(Config.themeGradientColor2, root._mochaSurface)
    readonly property color cfgGradientColor3: _safeColor(Config.themeGradientColor3, "")
    readonly property real  cfgGradientIntensity: {
        var v = Number(Config.themeGradientIntensity)
        return (!isNaN(v) && v >= 0 && v <= 2) ? v : 1.0
    }
    readonly property bool  cfgGradientApplyBg: Config.themeGradientApplyBg === true
    readonly property bool  cfgGradientApplySurf: Config.themeGradientApplySurf === true
    readonly property int cfgGradientDirection: {
        var v = String(Config.themeGradientDirection || "horizontal").toLowerCase()
        return v === "vertical" ? Gradient.Vertical : Gradient.Horizontal
    }

    // Збірка gradient stops (уplier intensity до колірів)
    // intensity: 0 = оригінальні кольори, 1 = оригінальні кольори,
    // проміжні значення — легке підсвітлення/затемнення без перебілу в білого
    function _gradIntensify(c, t) {
        var cc = Qt.color(c)
        var factor = 1.0 + (t - 1.0) * 0.2
        return Qt.rgba(
            Math.min(1, Math.max(0, cc.r * factor)),
            Math.min(1, Math.max(0, cc.g * factor)),
            Math.min(1, Math.max(0, cc.b * factor)), 1
        )
    }

    // QGradient конфігурація для компонентів (Theme Studio 2.0)
    // Повертає об'єкт конфігурації, який компоненти можуть використати
    // для створення Rectangle.gradient або fallback-коліру.
    readonly property variant gradient: {
        if (!cfgGradientEnabled) {
            return { enabled: false, color: cfgBg }
        }
        var c1 = _gradIntensify(cfgGradientColor1, cfgGradientIntensity)
        var c2 = _gradIntensify(cfgGradientColor2, cfgGradientIntensity)
        var stops = [
            { position: 0.0, color: c1 },
            { position: 1.0, color: c2 }
        ]
        if (cfgGradientColor3 && cfgGradientColor3 !== "") {
            var c3 = _gradIntensify(cfgGradientColor3, cfgGradientIntensity)
            stops.push({ position: 0.5, color: c3 })
        }
        return {
            enabled: true,
            orientation: cfgGradientDirection,
            stops: stops
        }
    }

    // Похідні кольори для компонентів без gradient-підтримки (solid fallback)
    readonly property color gradBgSolid: cfgGradientEnabled ? _mix(cfgGradientColor1, cfgGradientColor2, 0.5) : cfgBg
    readonly property color gradSurfSolid: cfgGradientEnabled ? _mix(cfgGradientColor1, cfgGradientColor2, 0.6) : cfgSurface

    // Множник прозорості скла (Config.Theme.opacity, захищений від NaN/виходу за межі)
    readonly property real glassOpacity: {
        var v = Number(Config.themeOpacity)
        return (!isNaN(v) && v > 0 && v <= 1) ? v : 1
    }

    // === Проміжні результуючі (перераховуються один раз при зміні кольорів) ===
    readonly property color mixBgSurfLight:  _mix(cfgBg, cfgSurface, 0.42)   // ≈ скло (базове)
    readonly property color mixBgSurfFull:   _mix(cfgBg, cfgSurface, 0.9)    // ≈ скло при hover
    readonly property color mixBgSurfDark:   _mix(cfgBg, cfgSurface, 0.19)   // ≈ скло popup
    readonly property color mixBgSurfMid:    _mix(cfgBg, cfgSurface, 0.35)   // ≈ скло суцільне
    readonly property color surfaceLiftS:    _mix(cfgSurface, "#ffffff", 0.07)
    readonly property color surfaceLiftM:    _mix(cfgSurface, "#ffffff", 0.075)
    readonly property color surfaceLiftL:    _mix(cfgSurface, "#ffffff", 0.15)

    // === BACKGROUNDS ===
    readonly property color bgCrust:  cfgBg
    readonly property color bgMantle: _mix(cfgBg, cfgSurface, 0.2)
    readonly property color bgBase:   _mix(cfgBg, cfgSurface, 0.41)
    readonly property color bgSurface:       cfgSurface
    readonly property color bgSurfaceHover:  _mix(cfgSurface, "#ffffff", 0.09)
    readonly property color bgSurfaceActive: _mix(cfgSurface, "#ffffff", 0.2)

    // === FROSTED GLASS & ACRYLIC (Alpha для Hyprland blur) ===
    // При glassOpacity === 1.00 основні поверхні строго непрозорі (alpha = 1.0),
    // при значеннях < 1.00 прозорість плавно масштабується за повзунком.
    readonly property color glassBg:        Qt.rgba(mixBgSurfLight.r, mixBgSurfLight.g, mixBgSurfLight.b, glassOpacity >= 0.995 ? 1.0 : Math.min(1, glassOpacity))
    readonly property color glassBgHover:   Qt.rgba(mixBgSurfFull.r, mixBgSurfFull.g, mixBgSurfFull.b, 0.82 * glassOpacity)
    readonly property color glassBgActive:  Qt.rgba(surfaceLiftS.r, surfaceLiftS.g, surfaceLiftS.b, 0.90 * glassOpacity)

    readonly property color glassPopup:      Qt.rgba(mixBgSurfDark.r, mixBgSurfDark.g, mixBgSurfDark.b, glassOpacity >= 0.995 ? 1.0 : Math.min(1, Math.pow(glassOpacity, 1.35)))
    readonly property color glassPopupSolid: Qt.rgba(mixBgSurfMid.r, mixBgSurfMid.g, mixBgSurfMid.b, glassOpacity >= 0.995 ? 1.0 : Math.min(1, glassOpacity))
    readonly property color glassSidebar:    Qt.rgba(bgMantle.r, bgMantle.g, bgMantle.b, glassOpacity >= 0.995 ? 1.0 : Math.min(1, glassOpacity))

    readonly property color glassCard:       Qt.rgba(cfgSurface.r, cfgSurface.g, cfgSurface.b, 0.60 * glassOpacity)
    readonly property color glassCardHover:  Qt.rgba(surfaceLiftM.r, surfaceLiftM.g, surfaceLiftM.b, 0.75 * glassOpacity)
    readonly property color glassCardActive: Qt.rgba(surfaceLiftL.r, surfaceLiftL.g, surfaceLiftL.b, 0.85 * glassOpacity)

    // === BORDERS & GLOWS ===
    readonly property color border:       cfgBorder
    readonly property color borderHover:  _mix(cfgBorder, "#ffffff", 0.18)
    readonly property color borderFocus:  cfgAccent

    readonly property color glassBorder:       Qt.rgba(cfgBorder.r, cfgBorder.g, cfgBorder.b, 0.55)
    readonly property color glassBorderHover:  Qt.rgba(cfgBorder.r, cfgBorder.g, cfgBorder.b, 0.95)
    readonly property color glassBorderFocus:  Qt.rgba(cfgAccent.r, cfgAccent.g, cfgAccent.b, 0.50)
    readonly property color softBorder:        Qt.rgba(cfgBorder.r, cfgBorder.g, cfgBorder.b, 0.25)
    readonly property color topHighlight:      Qt.rgba(1, 1, 1, isLightTheme ? 0.35 : 0.07)

    // === ACCENTS ===
    // accent, accentHover і рамки фокусу прив'язані до обраного акценту.
    // Семантичні success/warning/error тепер теж редаговані в палітрі.
    readonly property color accent:           cfgAccent
    readonly property color accentHover:      _mix(cfgAccent, "#ffffff", 0.35)
    readonly property color accentSecondary: cfgSecondaryAccent
    readonly property color accentPink: "#f5c2e7"      // Pink
    readonly property color accentRed: cfgError        // Error
    readonly property color accentPeach: "#fab387"     // Peach
    readonly property color accentYellow: cfgWarning   // Warning
    readonly property color accentGreen: cfgSuccess    // Success
    readonly property color accentTeal: "#94e2d5"      // Teal
    readonly property color accentSapphire: "#74c7ec"  // Sapphire

    // === TYPOGRAPHY ===
    // Адаптивные цвета текста: для светлых тем — тёмный текст, для тёмных — светлый.
    // Определение светлой/тёмной темы по относительной luminance фона (sRGB).
    readonly property real bgLuminance: {
        var c = Qt.color(cfgBg)
        return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
    }
    readonly property bool isLightTheme: bgLuminance > 0.5

    // Контрастный текст на цветном фоне (WCAG relative luminance: #11111b или #ffffff)
    function _relLum(color) {
        var c = Qt.color(color)
        function ch(v) { return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
    }

    function _contrastText(color) {
        var lum = _relLum(color)
        var cDark = (lum + 0.05) / 0.057
        var cLight = 1.05 / (lum + 0.05)
        return cDark >= cLight ? "#11111b" : "#ffffff"
    }

    readonly property color text: cfgText
    readonly property color textDark: _contrastText(cfgAccent)
    readonly property color textSub: cfgTextSub
    readonly property color textMuted: _mix(cfgTextSub, cfgBg, isLightTheme ? 0.10 : 0.16)

    readonly property string fontMono: "JetBrainsMono Nerd Font"
    readonly property string iconFont: fontMono

    // Resolve first installed family from candidates without persisting Qt.fontFamilies() in memory
    function resolveFontFamily(candidates, fallback) {
        var list = Qt.fontFamilies()
        if (list && list.length > 0) {
            var set = ({})
            for (var i = 0; i < list.length; ++i)
                set[String(list[i])] = true
            for (var j = 0; j < candidates.length; ++j) {
                var c = String(candidates[j] || "").trim()
                if (c.length > 0 && set[c])
                    return c
            }
        }
        return fallback || "Open Sans"
    }

    readonly property var fontPresetSpecs: ({
        "clean": {
            candidates: ["Open Sans", "Noto Sans", "Adwaita Sans", "DejaVu Sans"],
            fallback: "Open Sans",
            weightReg: Font.Normal, weightMed: Font.Medium, weightBold: Font.Bold,
            boldBadge: false
        },
        "bold_ui": {
            candidates: ["Adwaita Sans", "Open Sans SemiBold", "Noto Sans", "DejaVu Sans"],
            fallback: "Adwaita Sans",
            weightReg: Font.DemiBold, weightMed: Font.Bold, weightBold: Font.ExtraBold,
            boldBadge: true
        },
        "serif_bold": {
            candidates: ["Noto Serif", "DejaVu Serif", "Liberation Serif", "Georgia"],
            fallback: "Noto Serif",
            weightReg: Font.DemiBold, weightMed: Font.Bold, weightBold: Font.ExtraBold,
            boldBadge: true
        },
        "expressive": {
            candidates: ["FantasqueSansM Nerd Font Propo", "FantasqueSansM Nerd Font", "DejaVu Sans Condensed", "Cantarell"],
            fallback: "FantasqueSansM Nerd Font Propo",
            weightReg: Font.Normal, weightMed: Font.Medium, weightBold: Font.Bold,
            boldBadge: false
        },
        "mono": {
            candidates: ["JetBrainsMono Nerd Font", "JetBrains Mono", "Adwaita Mono", "DejaVu Sans Mono"],
            fallback: "JetBrainsMono Nerd Font",
            weightReg: Font.Normal, weightMed: Font.Medium, weightBold: Font.Bold,
            boldBadge: false
        },
        "mono_bold": {
            candidates: ["JetBrainsMono Nerd Font", "JetBrains Mono", "Hack", "Adwaita Mono", "DejaVu Sans Mono"],
            fallback: "JetBrainsMono Nerd Font",
            weightReg: Font.DemiBold, weightMed: Font.Bold, weightBold: Font.ExtraBold,
            boldBadge: true
        },
        "serif_clean": {
            candidates: ["Liberation Serif", "DejaVu Serif", "Georgia", "Noto Serif"],
            fallback: "Liberation Serif",
            weightReg: Font.Normal, weightMed: Font.Medium, weightBold: Font.Bold,
            boldBadge: false
        },
        "condensed": {
            candidates: ["DejaVu Sans Condensed", "Open Sans Condensed", "Nimbus Sans Narrow", "DejaVu Sans"],
            fallback: "DejaVu Sans Condensed",
            weightReg: Font.Normal, weightMed: Font.Medium, weightBold: Font.Bold,
            boldBadge: false
        },
        "soft_ui": {
            candidates: ["Cantarell", "Ubuntu", "Noto Sans", "DejaVu Sans"],
            fallback: "Cantarell",
            weightReg: Font.Normal, weightMed: Font.Medium, weightBold: Font.Bold,
            boldBadge: false
        },
        "expressive_bold": {
            candidates: ["FantasqueSansM Nerd Font Propo", "FantasqueSansM Nerd Font", "DejaVu Sans", "Cantarell"],
            fallback: "FantasqueSansM Nerd Font Propo",
            weightReg: Font.Bold, weightMed: Font.Bold, weightBold: Font.ExtraBold,
            boldBadge: true
        }
    })

    function presetResolvedFamily(presetId) {
        var spec = fontPresetSpecs[String(presetId || "clean")] || fontPresetSpecs["clean"]
        return resolveFontFamily(spec.candidates, spec.fallback)
    }

    readonly property var _activeFontSpec: fontPresetSpecs[Config.typographyFontPreset] || fontPresetSpecs["clean"]
    readonly property string fontUi: presetResolvedFamily(Config.typographyFontPreset)
    readonly property string fontFamily: fontUi

    readonly property int fontWeightRegular: _activeFontSpec.weightReg
    readonly property int fontWeightMedium: _activeFontSpec.weightMed
    readonly property int fontWeightBold: _activeFontSpec.weightBold

    // === SPACING (4px / 8px scale) ===
    readonly property int spaceXs: 4
    readonly property int spaceSm: 8
    readonly property int spaceMd: 12
    readonly property int spaceLg: 16
    readonly property int spaceXl: 24

    // === DPI & RENDERING TOKENS (DisplayScaleService) ===
    readonly property int textRenderType: DisplayScaleService.activeTextRenderType
    readonly property real hairline: DisplayScaleService.activeHairline
    readonly property real uiScale: DisplayScaleService.activeUiScale

    // === RADII ===
    readonly property int radiusSm: Math.round(8 * DisplayScaleService.activeRadiusScale)
    readonly property int radiusMd: Math.round(12 * DisplayScaleService.activeRadiusScale)
    readonly property int radiusLg: Math.round(16 * DisplayScaleService.activeRadiusScale)
    readonly property int radiusXl: Math.round(20 * DisplayScaleService.activeRadiusScale)
    readonly property int radiusRound: 9999

    // ================= АНІМАЦІЇ (Config.Animations.*) =================
    // duration = базовий "fast"; normal/slow масштабуються відносно нього,
    // тож значення за замовчуванням (140/240/350) зберігаються 1:1.
    readonly property bool animEnabled: Config.animationsEnabled === true

    function _animDur(raw) {
        var v = Math.round(Number(raw))
        return (!isNaN(v) && v > 0) ? Math.min(v, 3000) : 140
    }

    // C-01 другий рівень захисту: множники анімацій з Config клампимо
    // у робочий діапазон; NaN/некоректні значення → базовий 1.0, щоб
    // жоден старий/руками змінений файл не давав десятисекундних анімацій.
    function _animClamp(v, lo, hi) {
        var n = Number(v)
        if (isNaN(n)) return 1.0
        return Math.min(hi, Math.max(lo, n))
    }

    readonly property real _durScale: _animDur(Config.animationsDuration) / 140

    // Базові тривалості (0 коли анімації вимкнені)
    readonly property int animFast:   animEnabled ? _animDur(Config.animationsDuration) : 0
    readonly property int animNormal: animEnabled ? Math.round(240 * _durScale) : 0
    readonly property int animSlow:   animEnabled ? Math.round(350 * _durScale) : 0

    // Множники тривалості за категоріями (1.0 = базова)
    readonly property real animWindowMult:   _animClamp(Config.animationsWindow, 0.25, 2.0)
    readonly property real animPopupMult:    _animClamp(Config.animationsPopup, 0.25, 2.0)
    readonly property real animElementMult:  _animClamp(Config.animationsElement, 0.25, 2.0)
    readonly property real animTabMult:      _animClamp(Config.animationsTab, 0.25, 2.0)
    readonly property real animHoverMult:    _animClamp(Config.animationsHover, 0.25, 2.0)
    readonly property real animPanelMult:    _animClamp(Config.animationsPanel, 0.25, 2.0)

    // Тривалість за категорією (базова × множник)
    function animDurFor(category, baseMs) {
        if (!animEnabled) return 0
        var mult = 1.0
        switch (category) {
            case "window":   mult = animWindowMult; break
            case "popup":    mult = animPopupMult; break
            case "element":  mult = animElementMult; break
            case "tab":      mult = animTabMult; break
            case "hover":    mult = animHoverMult; break
            case "panel":    mult = animPanelMult; break
            default:         mult = 1.0; break
        }
        return Math.round(baseMs * mult)
    }

    // Spring-mode: якщо увімкнено — компоненти мають використати SpringAnimation
    // замість NumberAnimation/ColorAnimation з easing.
    readonly property bool animUseSpring: Config.animationsSpringEnabled === true
    readonly property int  animSpringStiffness: Config.animationsSpringStiffness
    readonly property int  animSpringDamping: Config.animationsSpringDamping

    // Еasing-параметри (беремо з Config, з дефолтами для зворотної сумісності)
    readonly property int easingStandard: Config.animationsEnabled === true ? Easing.OutCubic : Easing.Linear
    readonly property int easingSpring: Easing.OutBack
    readonly property real easingOvershoot: _animClamp(Config.animationsOvershoot, 0.25, 2.0)

    // ================= SOLAR SYSTEM (Bluetooth + Wi-Fi) =================
    // Спільна палітра та геометрія двох орбітальних вікон. Це НЕ окрема тема:
    // усі кольори є похідними від Config/Theme, тому зміна пресета, акценту,
    // прозорості чи градієнта автоматично перефарбовує обидва вікна.
    readonly property color solarBg:            glassPopupSolid
    readonly property color solarNebula:        Qt.rgba(cfgAccent.r, cfgAccent.g, cfgAccent.b, 0.10)
    readonly property color solarNebula2:       Qt.rgba(cfgSecondaryAccent.r, cfgSecondaryAccent.g, cfgSecondaryAccent.b, 0.07)
    readonly property color solarOrbitRing:     Qt.rgba(cfgBorder.r, cfgBorder.g, cfgBorder.b, 0.32)
    readonly property color solarOrbitRingHi:   Qt.rgba(cfgAccent.r, cfgAccent.g, cfgAccent.b, 0.22)
    readonly property color solarStar:          Qt.rgba(cfgText.r, cfgText.g, cfgText.b, 0.65)
    readonly property color solarGlow:          Qt.rgba(cfgAccent.r, cfgAccent.g, cfgAccent.b, 0.16)
    readonly property color solarGlowOn:        Qt.rgba(cfgSuccess.r, cfgSuccess.g, cfgSuccess.b, 0.18)
    readonly property color solarSurface:       glassCard
    readonly property color solarSurfaceHi:     glassCardActive
    readonly property color solarBorder:        glassBorder
    readonly property color solarBorderHi:      glassBorderHover
    readonly property color solarBorderFocus:   glassBorderFocus
    readonly property color solarText:          cfgText
    readonly property color solarTextSub:       cfgTextSub
    readonly property color solarTextMuted:     textMuted
    readonly property color solarConnected:     cfgSuccess
    readonly property color solarWarning:       cfgWarning
    readonly property color solarError:         cfgError

    // Геометрія: компактна, але з запасом під підписи та 3 орбіти.
    readonly property int solarWindowWidth:  520
    readonly property int solarWindowHeight: 552
    readonly property int solarCoreSize:     88
    readonly property int solarPlanetSize:   44
    readonly property int solarMaxOrbitItems: 30
    readonly property var solarRingCaps:  [7, 11, 15]
    readonly property var solarRingRadii: [92, 128, 158]

    // Публічні хелпери, щоб вікна не дублювали власні "космічні" кольори.
    function mixColor(c1, c2, t) {
        return _mix(c1, c2, t)
    }

    function contrastText(color) {
        return _contrastText(color)
    }

    function solarPlanetColor(index, connected) {
        if (connected)
            return cfgSuccess
        return (index % 2 === 0) ? cfgAccent : cfgSecondaryAccent
    }

    function solarSignalColor(signal) {
        var s = Number(signal)
        if (isNaN(s))
            s = 0
        if (s >= 70)
            return cfgAccent
        if (s >= 40)
            return cfgSecondaryAccent
        return cfgWarning
    }

    function _solarRingCounts(count) {
        var caps = solarRingCaps
        var total = Math.max(0, Math.min(Math.round(Number(count) || 0), solarMaxOrbitItems))
        var rings = total <= caps[0] ? 1 : (total <= caps[0] + caps[1] ? 2 : 3)
        var counts = []
        var i

        for (i = 0; i < rings; ++i)
            counts.push(Math.floor(total / rings))

        var rest = total
        for (i = 0; i < rings; ++i)
            rest -= counts[i]
        for (i = 0; i < rest; ++i)
            counts[i % rings] += 1

        // Вирівнюємо переповнення внутрішніх кілець у зовнішні.
        for (var r = 0; r < rings; ++r) {
            while (counts[r] > caps[r]) {
                counts[r] -= 1
                var target = -1
                var bestFree = 0
                for (var k = 0; k < rings; ++k) {
                    if (k === r)
                        continue
                    var free = caps[k] - counts[k]
                    if (free > bestFree) {
                        bestFree = free
                        target = k
                    }
                }
                if (target < 0)
                    break
                counts[target] += 1
            }
        }
        return counts
    }

    function solarRingCount(count) {
        return _solarRingCounts(count).length
    }

    function solarRingInfo(index, count) {
        var counts = _solarRingCounts(count)
        var offset = 0
        for (var r = 0; r < counts.length; ++r) {
            if (index < offset + counts[r]) {
                return {
                    ring: r,
                    slot: index - offset,
                    total: counts[r],
                    radius: solarRingRadii[r]
                }
            }
            offset += counts[r]
        }
        return { ring: 0, slot: 0, total: Math.max(1, count), radius: solarRingRadii[0] }
    }

    // Сумісність зі старими зверненнями: тепер вони теж похідні від теми.
    readonly property color btBg:        solarBg
    readonly property color btNebula:    solarNebula
    readonly property color btOrbitRing: solarOrbitRing
    readonly property color btTextMuted: solarTextMuted
    readonly property color btTextLight: solarText
    readonly property color btPurple:    cfgSecondaryAccent
    readonly property color btPurpleDark: cfgAccent
    readonly property color btCyan:      cfgAccent
    readonly property color btGreen:     cfgSuccess
    readonly property color btPink:      cfgSecondaryAccent
    readonly property color btBlue1:     cfgAccent
    readonly property color btTeal:      cfgAccent
    readonly property color btRed:       cfgError
    readonly property color btSurface:   solarSurface
    readonly property color btBorder:    solarBorder

    // ================= WALLPAPER STUDIO (ICE-CYBER) =================
    // Окрема фіксована палітра для вікна Wallpaper Picker: не залежить від
    // користувацької теми, щоб зберегти темний ice-cyber вигляд.
    readonly property color wpBg:            "#050a12"
    readonly property color wpBgDeep:        "#03060c"
    readonly property color wpPanel:         Qt.rgba(0.035, 0.060, 0.100, 0.975)
    readonly property color wpSurface:       Qt.rgba(0.060, 0.110, 0.170, 0.92)
    readonly property color wpSurfaceHover:  Qt.rgba(0.100, 0.180, 0.260, 0.95)
    readonly property color wpSurfaceActive: Qt.rgba(0.130, 0.240, 0.340, 0.98)
    readonly property color wpBorder:        Qt.rgba(0.45, 0.85, 1.00, 0.16)
    readonly property color wpBorderHover:   Qt.rgba(0.55, 0.90, 1.00, 0.38)
    readonly property color wpBorderFocus:   Qt.rgba(0.55, 0.92, 1.00, 0.85)
    readonly property color wpIce:           "#8be9ff"
    readonly property color wpIceBright:     "#d6f7ff"
    readonly property color wpIceDim:        "#3aa8c9"
    readonly property color wpText:          "#e8f8ff"
    readonly property color wpTextSub:       "#93b8cc"
    readonly property color wpTextMuted:     "#5d7d90"
    readonly property color wpError:         "#ff6b8a"
    readonly property color wpSuccess:       "#5ef2c0"
    readonly property color wpWarning:       "#ffd166"
    readonly property color wpGlow:          Qt.rgba(0.35, 0.85, 1.00, 0.35)
    readonly property color wpGridLine:      Qt.rgba(0.45, 0.85, 1.00, 0.05)

    // ================= THEME EFFECTS SYSTEM =================
    readonly property bool effectsEnabled: Config.themeEffectsEnabled === true
    readonly property bool effectsAutoMode: Config.themeEffectsAutoMode === true
    readonly property real effectsIntensity: {
        var v = Number(Config.themeEffectsIntensity)
        return (!isNaN(v) && v >= 0.1 && v <= 2.0) ? v : 1.0
    }
    readonly property real effectsSpeed: {
        var v = Number(Config.themeEffectsSpeed)
        return (!isNaN(v) && v >= 0.2 && v <= 2.5) ? v : 1.0
    }
    readonly property int effectsParticleCount: {
        var v = Math.round(Number(Config.themeEffectsParticleCount))
        return (!isNaN(v) && v >= 0 && v <= 60) ? v : 20
    }
    readonly property bool effectsPerformanceMode: Config.themeEffectsPerformanceMode === true

    // Active theme name (from Config or auto-detected by palette)
    readonly property string activeThemeName: {
        if (Config.themeActiveTheme && Config.themeActiveTheme !== "")
            return Config.themeActiveTheme
        var detected = ThemeEffectsData.findMatchingThemeName(cfgBg, cfgSurface, cfgAccent)
        return detected && detected !== "" ? detected : "Default"
    }

    // Active effect profile resolved from ThemeEffectsData
    readonly property var activeEffect: {
        return ThemeEffectsData.resolveEffect(activeThemeName, {
            bg: cfgBg,
            surf: cfgSurface,
            acc: cfgAccent,
            acc2: cfgSecondaryAccent,
            border: cfgBorder,
            gradEnabled: cfgGradientEnabled,
            gradC1: cfgGradientColor1,
            gradC2: cfgGradientColor2,
            isLight: isLightTheme
        })
    }

    // Convenience properties for fast visual binding in UI components
    readonly property string effectCategory: activeEffect.category || "classic_dark"
    readonly property string winterVariant: activeEffect.winterVariant || (effectCategory === "winter" ? (isLightTheme ? "light_crystal" : "crystal") : "")
    readonly property bool   isWinterTheme: effectCategory === "winter"
    readonly property bool   isNonWinterSeasonalTheme: effectCategory === "autumn" || effectCategory === "spring" || effectCategory === "summer"

    // Independent Winter Atmosphere (works over ANY Standard/Gradient/Custom/Wallpaper theme)
    readonly property bool   winterAtmosphereEnabled: Config.winterAtmosphereEnabled === true
    readonly property bool   winterFromTheme: !winterAtmosphereEnabled && effectsEnabled && isWinterTheme
    readonly property bool   winterActive: winterAtmosphereEnabled || (effectsEnabled && isWinterTheme)
    readonly property string winterEffectivePreset: {
        if (winterAtmosphereEnabled)
            return Config.winterAtmospherePreset
        if (winterVariant === "garland") return "festive"
        if (winterVariant === "aurora") return "aurora"
        if (winterVariant === "starry") return "polar"
        return "frost"
    }
    readonly property real   winterIntensityScale: {
        // Плавний множник (0.30..1.20) зі слайдера «Насиченість» (0.20..1.00)
        var s = Config.winterAtmosphereIntensityScale
        return 0.18 + Math.max(0.20, Math.min(1.0, s)) * 1.02
    }
    readonly property bool   winterSnowfallActive: winterActive && (winterAtmosphereEnabled ? Config.winterAtmosphereSnowfall : true)
    readonly property real   winterSnowDensity: {
        var s = Config.winterAtmosphereIntensityScale
        return 0.35 + Math.max(0.20, Math.min(1.0, s)) * 0.75
    }
    readonly property real   winterSnowSpeed: {
        var s = Config.winterAtmosphereIntensityScale
        return 0.75 + Math.max(0.20, Math.min(1.0, s)) * 0.35
    }
    readonly property bool   winterGarlandActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereGarland
        : (winterVariant === "garland" || Config.themeWinterGarland))
    readonly property string winterGarlandPalette: Config.winterAtmosphereGarlandPalette

    function _rgbTriplet(c) {
        var cc = Qt.color(c)
        return [
            Math.max(0, Math.min(255, Math.round(cc.r * 255))),
            Math.max(0, Math.min(255, Math.round(cc.g * 255))),
            Math.max(0, Math.min(255, Math.round(cc.b * 255)))
        ]
    }

    // Єдина палітра гірлянди для TopBar, вікон/попапів і LockScreen:
    //   "theme"   — строго з живих токенів Theme (accent, accentHover, accentSecondary, змішані відтінки)
    //   "icy"     — крижана біло-блакитна гама
    //   "classic" — класична святкова (золото, рубін, смарагд, блакить, теплий білий)
    function garlandPaletteRgb() {
        var pal = String(root.winterGarlandPalette || "classic").toLowerCase()
        if (pal === "theme") {
            var c1 = root.accent
            var c2 = root.accentSecondary
            var c3 = root._mix(root.accent, root.accentSecondary, 0.50)
            var c4 = root.accentHover
            var c5 = root._mix(root.accentSecondary, root.text, 0.42)
            return [
                root._rgbTriplet(c1),
                root._rgbTriplet(c4),
                root._rgbTriplet(c2),
                root._rgbTriplet(c3),
                root._rgbTriplet(c5)
            ]
        }
        if (pal === "icy") {
            return [
                [230, 248, 255],
                [86,  204, 242],
                [186, 230, 253],
                [147, 197, 253],
                [245, 251, 255]
            ]
        }
        return [
            [255, 209, 102], // warm gold #FFD166
            [255, 77,  109], // festive ruby #FF4D6D
            [46,  229, 157], // bright emerald #2EE59D
            [86,  204, 242], // ice blue #56CCF2
            [255, 243, 196]  // warm white #FFF3C4
        ]
    }

    function garlandWireStroke() {
        var pal = String(root.winterGarlandPalette || "classic").toLowerCase()
        if (pal === "theme") {
            var w = root.isLightTheme ? root._mix(root.border, root.accent, 0.35) : root._mix(root.accent, root.text, 0.35)
            var rgb = root._rgbTriplet(w)
            return "rgba(" + rgb[0] + "," + rgb[1] + "," + rgb[2] + "," + (root.isLightTheme ? "0.68" : "0.46") + ")"
        }
        if (pal === "icy") {
            return root.isLightTheme ? "rgba(62, 118, 168, 0.68)" : "rgba(175, 224, 255, 0.48)"
        }
        return root.isLightTheme ? "rgba(38, 62, 52, 0.78)" : "rgba(180, 215, 200, 0.45)"
    }
    // Єдина палітра святкового декору (кульки, банти, шарф, льодяники),
    // синхронізована з вибором «Колір гірлянди» (classic / theme / icy).
    function festiveDecorPalette() {
        var pal = String(root.winterGarlandPalette || "classic").toLowerCase()
        if (pal === "theme") {
            var a1 = root._rgbTriplet(root.accent)
            var a2 = root._rgbTriplet(root.accentSecondary)
            var a3 = root._rgbTriplet(root._mix(root.accent, root.text, 0.42))
            var rib = root._rgbTriplet(root._mix(root.text, "#ffffff", 0.35))
            return {
                baubles: [a1, a3, a2],
                cap: [215, 224, 236],
                scarf: a1,
                gift1Box: a1,
                gift1Ribbon: rib,
                gift2Box: a2,
                gift2Ribbon: a3,
                candyStripe: a1
            }
        }
        if (pal === "icy") {
            return {
                baubles: [
                    [110, 198, 245], // icy sky blue
                    [206, 222, 238], // frosted silver
                    [78,  144, 218]  // crystal sapphire
                ],
                cap: [224, 236, 248],
                scarf: [92, 178, 232],
                gift1Box: [74, 134, 198],
                gift1Ribbon: [228, 244, 255],
                gift2Box: [174, 206, 232],
                gift2Ribbon: [68, 132, 198],
                candyStripe: [92, 180, 235]
            }
        }
        return {
            baubles: [
                [202, 58,  74],  // deep festive crimson
                [218, 168, 78],  // brushed warm gold
                [48,  128, 98]   // deep pine emerald
            ],
            cap: [224, 192, 124],
            scarf: [198, 56, 72],
            gift1Box: [44, 118, 90],
            gift1Ribbon: [228, 184, 96],
            gift2Box: [188, 54, 70],
            gift2Ribbon: [242, 220, 172],
            candyStripe: [208, 58, 74]
        }
    }

    readonly property bool   winterFrostGlassActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereFrostGlass
        : (winterVariant === "crystal" || winterVariant === "light_crystal" || winterVariant === "garland"))
    readonly property bool   winterBokehActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereWinterBokeh
        : (winterVariant === "starry" || winterVariant === "crystal" || winterVariant === "aurora"))
    readonly property bool   winterAuroraActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereAurora
        : (winterVariant === "aurora"))
    readonly property bool   winterMoodActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereWinterMood
        : true)
    readonly property string winterMoodPreset: Config.winterAtmosphereWinterMoodPreset
    readonly property bool   winterBaublesActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereWinterBaubles
        : (winterVariant === "garland"))
    readonly property bool   winterFestiveDecorActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereWinterFestiveDecor
        : (winterVariant === "garland"))
    readonly property bool   winterBarDecorActive: winterActive && (winterAtmosphereEnabled
        ? Config.winterAtmosphereWinterBarDecor
        : (winterVariant === "garland" || winterVariant === "crystal" || winterVariant === "light_crystal"))
    readonly property bool   winterStarryActive: winterActive && (winterEffectivePreset === "polar" || winterVariant === "starry")
    readonly property bool   winterWallpaperActive: winterActive && (winterSnowfallActive || winterBokehActive || winterMoodActive)
    readonly property bool   winterAnyFeatureActive: winterActive && (winterSnowfallActive
        || winterFrostGlassActive || winterBokehActive || winterAuroraActive
        || winterGarlandActive || winterMoodActive || winterBaublesActive
        || winterFestiveDecorActive || winterBarDecorActive)
    readonly property bool   desktopSnowfallActive: winterWallpaperActive
    readonly property string effectTitle: activeEffect.title || I18n.t("theme.default_effect_title")

    // Display-only theme name; activeThemeName stays an internal lookup key.
    readonly property string activeThemeDisplayName: activeThemeName === "Default"
        ? I18n.t("theme.default_theme_name")
        : activeThemeName
    readonly property string effectGlowType: activeEffect.glowType || "soft"
    readonly property color  effectGlowColor: Qt.color(activeEffect.glowColor || cfgAccent)
    readonly property real   effectGlowIntensity: (activeEffect.glowIntensity !== undefined ? activeEffect.glowIntensity : 0.6) * effectsIntensity
    readonly property int    effectGlowRadius: activeEffect.glowRadius || 20

    readonly property string effectBorderStyle: activeEffect.borderStyle || "soft"
    readonly property color  effectBorderColor: Qt.color(activeEffect.borderColor || cfgAccent)
    readonly property bool   effectBorderPulse: activeEffect.borderPulse === true
    readonly property real   effectBorderSpeed: (activeEffect.borderSpeed || 1.0) * effectsSpeed

    readonly property color  effectAmbientColor: Qt.color(activeEffect.ambientGlowColor || cfgAccent)
    readonly property real   effectAmbientOpacity: (activeEffect.ambientGlowOpacity !== undefined ? activeEffect.ambientGlowOpacity : 0.12) * effectsIntensity

    readonly property string effectParticleType: activeEffect.particleType || "cosmic_dust"
    readonly property int    effectActiveParticleCount: {
        if (!effectsEnabled) return 0
        var baseCount = activeEffect.particleCount !== undefined ? activeEffect.particleCount : 18
        var scaled = Math.round(baseCount * (effectsParticleCount / 20.0))
        if (effectsPerformanceMode)
            return Math.min(8, Math.max(3, Math.round(scaled * 0.4)))
        return Math.max(0, Math.min(scaled, 45))
    }
    readonly property real   effectParticleSpeed: (activeEffect.particleSpeed || 1.0) * effectsSpeed
    readonly property var    effectParticleColors: activeEffect.particleColors || [cfgAccent, cfgSecondaryAccent]
    readonly property real   effectWind: activeEffect.wind !== undefined ? activeEffect.wind : 0.0
    readonly property real   effectGravity: activeEffect.gravity !== undefined ? activeEffect.gravity : 0.0
    readonly property bool   effectShimmer: activeEffect.shimmer === true
    readonly property bool   effectParticlesEnabled: effectsEnabled && effectActiveParticleCount > 0
}
