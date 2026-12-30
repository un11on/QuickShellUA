import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import ".."
import "."  // явный импорт: ColorPickerPopup из qmldir текущего каталога
import "ThemePresets.js" as ThemePresets

Item {
    id: appearanceRoot

    function _updateGradientTargets() {
        // Background і Surface — незалежні перемикачі, не блокують один одного
    }

    // Кольори для live-preview градієнта: валідація + інтенсивність як у Theme
    function _previewGradColor(hex) {
        var s = String(hex || "")
        if (!/^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$/.test(s))
            s = "#11111b"
        var c = Qt.color(s)
        var factor = 1.0 + (Config.themeGradientIntensity - 1.0) * 0.2
        return Qt.rgba(
            Math.min(1, Math.max(0, c.r * factor)),
            Math.min(1, Math.max(0, c.g * factor)),
            Math.min(1, Math.max(0, c.b * factor)), 1
        )
    }

    // --- Кастомні теми: збереження / застосування / видалення ---
    // Валідація hex: зіпсоване значення (не-колір) ніколи не потрапляє
    // ні в збережену тему, ні назад у Config — інакше Theme._safeColor
    // підставляє темний fallback і фон стає «чорним».
    function _safeHex(value, fallback) {
        var s = String(value === undefined || value === null ? "" : value)
        if (/^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$/.test(s))
            return s
        return fallback
    }

    function _safeNum(value, fallback, min, max) {
        var v = Number(value)
        return (!isNaN(v) && v >= min && v <= max) ? v : fallback
    }

    function _saveCustomThemeNamed(rawName) {
        var name = String(rawName || "").trim()
        if (!name || name.length === 0) return false
        if (Config.themeCustomThemes[name]) {
            console.warn("Custom theme already exists: " + name)
            return false
        }
        var updated = JSON.parse(JSON.stringify(Config.themeCustomThemes))
        updated[name] = {
            background: _safeHex(Config.themeBackground, "#11111b"),
            surface: _safeHex(Config.themeSurface, "#313244"),
            accent: _safeHex(Config.themeAccent, "#89b4fa"),
            secondaryAccent: _safeHex(Config.themeSecondaryAccent, "#cba6f7"),
            text: _safeHex(Config.themeText, "#cdd6f4"),
            secondaryText: _safeHex(Config.themeSecondaryText, "#a6adc8"),
            border: _safeHex(Config.themeBorder, "#45475a"),
            success: _safeHex(Config.themeSuccess, "#a6e3a1"),
            warning: _safeHex(Config.themeWarning, "#f9e2af"),
            error: _safeHex(Config.themeError, "#f38ba8"),
            opacity: _safeNum(Config.themeOpacity, 0.8, 0.1, 1.0),
            gradientEnabled: Config.themeGradientEnabled === true,
            gradientColor1: _safeHex(Config.themeGradientColor1, "#11111b"),
            gradientColor2: _safeHex(Config.themeGradientColor2, "#313244"),
            gradientColor3: _safeHex(Config.themeGradientColor3, ""),
            gradientDirection: String(Config.themeGradientDirection || "horizontal"),
            gradientIntensity: _safeNum(Config.themeGradientIntensity, 1.0, 0.0, 2.0),
            gradientApplyBg: Config.themeGradientApplyBg === true,
            gradientApplySurf: Config.themeGradientApplySurf === true
        }
        Config.setProp("Theme.customThemes", updated)
        return true
    }

    function _saveCustomTheme(rawName) {
        return _saveCustomThemeNamed(rawName)
    }

    // Дублювання: копія палітри під новою назвою "N (copy)"
    function _duplicateCustomTheme(name) {
        var base = String(name || "").trim()
        if (!base || !Config.themeCustomThemes[base]) return
        var copy = base + " (copy)"
        var n = 2
        while (Config.themeCustomThemes[copy]) {
            copy = base + " (copy " + n + ")"
            ++n
        }
        var updated = JSON.parse(JSON.stringify(Config.themeCustomThemes))
        updated[copy] = JSON.parse(JSON.stringify(Config.themeCustomThemes[base]))
        Config.setProp("Theme.customThemes", updated)
    }

    function _themeIsLight(bg) {
        var s = String(bg || "")
        if (!/^#[0-9A-Fa-f]{6}$/.test(s)) return false
        var r = parseInt(s.substr(1, 2), 16) / 255
        var g = parseInt(s.substr(3, 2), 16) / 255
        var b = parseInt(s.substr(5, 2), 16) / 255
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.5
    }

    function _applyCustomTheme(name) {
        var t = Config.themeCustomThemes[name]
        if (!t) return
        // Усе пропускаємо через валідацію: пошкоджені/відсутні значення
        // замінюються коректними дефолтами, а не чорним fallback кольором.
        var bg = _safeHex(t.background, "#11111b")
        var light = _themeIsLight(bg)
        Config.setProp("Theme.background", bg)
        Config.setProp("Theme.surface", _safeHex(t.surface, "#313244"))
        Config.setProp("Theme.accent", _safeHex(t.accent, "#89b4fa"))
        Config.setProp("Theme.activeTheme", name)
        // Старі кастомні теми не мають нових ключів — підбираємо текст/рамку
        // під світлий або темний фон, щоб зберегти читабельність.
        Config.setProp("Theme.secondaryAccent", _safeHex(t.secondaryAccent, "#cba6f7"))
        Config.setProp("Theme.text", _safeHex(t.text, light ? "#1e1e2e" : "#cdd6f4"))
        Config.setProp("Theme.secondaryText", _safeHex(t.secondaryText, light ? "#5c5f77" : "#a6adc8"))
        Config.setProp("Theme.border", _safeHex(t.border, light ? "#ccd0da" : "#45475a"))
        Config.setProp("Theme.success", _safeHex(t.success, "#a6e3a1"))
        Config.setProp("Theme.warning", _safeHex(t.warning, "#f9e2af"))
        Config.setProp("Theme.error", _safeHex(t.error, "#f38ba8"))
        // Прозорість (Theme.opacity) та blur користувача не перезаписуємо при виборі теми
        Config.setProp("Theme.gradientEnabled", t.gradientEnabled === true)
        Config.setProp("Theme.gradientColor1", _safeHex(t.gradientColor1, "#11111b"))
        Config.setProp("Theme.gradientColor2", _safeHex(t.gradientColor2, "#313244"))
        Config.setProp("Theme.gradientColor3", _safeHex(t.gradientColor3, ""))
        Config.setProp("Theme.gradientDirection", String(t.gradientDirection || "horizontal"))
        Config.setProp("Theme.gradientIntensity", _safeNum(t.gradientIntensity, 1.0, 0.0, 2.0))
        Config.setProp("Theme.gradientApplyBg", t.gradientApplyBg === true)
        Config.setProp("Theme.gradientApplySurf", t.gradientApplySurf === true)
    }

    function _deleteCustomTheme(name) {
        var updated = JSON.parse(JSON.stringify(Config.themeCustomThemes))
        delete updated[name]
        Config.setProp("Theme.customThemes", updated)
    }

    // Єдина точка застосування пресета: картки галереї не дублюють логіку.
    function _presetColor(value, fallback) {
        return (value !== undefined && value !== null && value !== "") ? value : fallback
    }

    function _isThematicPreset(p) {
        if (!p) return false
        var list = appearanceRoot.thematicPresetModel || []
        for (var i = 0; i < list.length; ++i) {
            if (list[i] === p || (list[i] && list[i].name === p.name))
                return true
        }
        return false
    }

    function _applyPreset(p) {
        if (!p) return
        Config.setProp("Theme.background", p.bg)
        Config.setProp("Theme.surface", p.surf)
        Config.setProp("Theme.accent", p.acc)
        Config.setProp("Theme.secondaryAccent", _presetColor(p.acc2, "#cba6f7"))
        Config.setProp("Theme.text", _presetColor(p.text, "#cdd6f4"))
        Config.setProp("Theme.secondaryText", _presetColor(p.textSub, "#a6adc8"))
        Config.setProp("Theme.border", _presetColor(p.border, "#45475a"))
        Config.setProp("Theme.success", _presetColor(p.success, "#a6e3a1"))
        Config.setProp("Theme.warning", _presetColor(p.warning, "#f9e2af"))
        Config.setProp("Theme.error", _presetColor(p.error, "#f38ba8"))
        // Не перезаписуємо Theme.opacity та blur користувача — тема змінює лише палітру й градієнт
        Config.setProp("Theme.gradientEnabled", p.gradEnabled === true)
        Config.setProp("Theme.activeTheme", p.name)
        // Для тематичних тем автоматично вмикаємо візуальні ефекти та синхронізуємо
        // зимову атмосферу (зимові теми підлаштовують пресет; осінь/весна/літо
        // автоматично поступаються місцем власним сезонним ефектам).
        if (appearanceRoot._isThematicPreset(p)) {
            Config.setProp("Theme.effectsEnabled", true)
            if (p.section === "Зима") {
                var wName = String(p.name || "")
                if (wName === "Winter Pine")
                    Config.applyWinterPreset("festive", false)
                else if (wName === "Northern Lights")
                    Config.applyWinterPreset("aurora", false)
                else if (wName === "Polar Night")
                    Config.applyWinterPreset("polar", false)
                else
                    Config.applyWinterPreset("frost", false)
            } else {
                Config.setProp("winterAtmosphere.enabled", false)
            }
        }
        // Кольори градієнта змінюємо лише для пресетів із градієнтом, щоб
        // ручні налаштування Gradient Studio не затиралися при перемиканні.
        if (p.gradEnabled === true) {
            Config.setProp("Theme.gradientColor1", _safeHex(p.gradC1, p.bg || "#11111b"))
            Config.setProp("Theme.gradientColor2", _safeHex(p.gradC2, p.surf || "#313244"))
            Config.setProp("Theme.gradientColor3", p.gradC3 ? _safeHex(p.gradC3, "") : "")
            Config.setProp("Theme.gradientIntensity", _safeNum(p.gradInt, 1.0, 0.0, 2.0))
            Config.setProp("Theme.gradientDirection", p.gradDir || "horizontal")
            Config.setProp("Theme.gradientApplyBg", p.gradApplyBg !== false)
            Config.setProp("Theme.gradientApplySurf", p.gradApplySurf === true)
        }
    }

    // Фільтри бібліотеки: тип ("all" | "normal" | "gradient" | "thematic" | "custom"),
    // тон ("all" | "dark" | "light") та пошук за назвою
    readonly property int _presetMinWidth: 160
    property string presetType: "all"
    property string presetTone: "all"
    property string presetSearch: ""
    property string presetCategory: "All"
    property bool saveInlineOpen: false

    // Внутрішні id категорій із ThemePresets.js лишаються незмінними;
    // локалізація виконується лише для відображення.
    readonly property var _categoryMeta: ({
        "Літо":   { mark: "☀", key: "settings.appearancepage.summer" },
        "Осінь":  { mark: "❧", key: "settings.appearancepage.autumn" },
        "Весна":  { mark: "✿", key: "settings.appearancepage.spring" },
        "Зима":   { mark: "❄", key: "settings.appearancepage.winter" },
        "Космос": { mark: "✦", key: "settings.appearancepage.space" }
    })

    function categoryLabel(category) {
        if (category === "All")
            return presetType === "gradient"
                ? I18n.t("settings.appearancepage.all_styles")
                : I18n.t("settings.appearancepage.all_themes")
        var meta = appearanceRoot._categoryMeta[category]
        if (!meta)
            return String(category || "")
        return meta.mark + "  " + I18n.t(meta.key)
    }

    function categoryMark(category) {
        var meta = appearanceRoot._categoryMeta[category]
        return meta ? meta.mark : ""
    }

    // --- Модель пресетів (базові + новими темами, включаючи світлі та тємні) ---
    property var existingPresetModel: [
        // ================= ДІМНІ ТЕМИ (класичні) =================
        { name: "Mocha",           bg: "#11111b", surf: "#313244", acc: "#89b4fa",  acc2: "#b4befe",  text: "#cdd6f4", textSub: "#a6adc8", border: "#45475a", success: "#a6e3a1", warning: "#f9e2af", error: "#f38ba8", op: 0.80, gradEnabled: false },
        { name: "Macchiato",       bg: "#1e2030", surf: "#363a4f", acc: "#8aadf4",  acc2: "#b4befe",  text: "#cdd6f4", textSub: "#a6adc8", border: "#45475a", success: "#a6e3a1", warning: "#f9e2af", error: "#f38ba8", op: 0.75, gradEnabled: false },
        { name: "Frappe",          bg: "#232634", surf: "#414559", acc: "#8caaee",  acc2: "#b4befe",  text: "#cdd6f4", textSub: "#a6adc8", border: "#45475a", success: "#a6e3a1", warning: "#f9e2af", error: "#f38ba8", op: 0.78, gradEnabled: false },
        { name: "Nord",            bg: "#2e3440", surf: "#3b4252", acc: "#88c0d0",  acc2: "#8fbcbb",  text: "#eceff4", textSub: "#d8dee9", border: "#4c566a", success: "#8fbcbb", warning: "#ebcb8b", error: "#bf616a", op: 0.82, gradEnabled: false },
        { name: "Dracula",         bg: "#282a36", surf: "#44475a", acc: "#bd93f9",  acc2: "#ff79c6",  text: "#f8f8f2", textSub: "#6272a4", border: "#6272a4", success: "#50fa7b", warning: "#f1fa8c", error: "#ff5555", op: 0.84, gradEnabled: false },
        { name: "Tokyo Night",     bg: "#1a1b26", surf: "#24283b", acc: "#7aa2f7",  acc2: "#bb9af7",  text: "#c0caf5", textSub: "#a9b1d6", border: "#414868", success: "#1abc9c", warning: "#e0af68", error: "#f7768e", op: 0.80, gradEnabled: false },
        { name: "Gruvbox Dark",    bg: "#282828", surf: "#3c3836", acc: "#fabd2f",  acc2: "#fe8019",  text: "#ebdbb2", textSub: "#d5c4a1", border: "#3c3836", success: "#b8bb26", warning: "#d8a657", error: "#fb4934", op: 0.85, gradEnabled: false },
        { name: "Rosé Pine",       bg: "#191724", surf: "#26233a", acc: "#ebbcba",  acc2: "#c4a7e7",  text: "#e0def4", textSub: "#908caa", border: "#2a2734", success: "#9ccfd8", warning: "#e69875", error: "#c4746e", op: 0.80, gradEnabled: false },
        { name: "Everforest",      bg: "#272e33", surf: "#3a454a", acc: "#a7c080",  acc2: "#d3c1a3",  text: "#d3c6aa", textSub: "#8da187", border: "#3a454a", success: "#a7c080", warning: "#e69875", error: "#e67e80", op: 0.82, gradEnabled: false },
        { name: "Solarized Dark",  bg: "#002b36", surf: "#073642", acc: "#268bd2",  acc2: "#2aa198",  text: "#839496", textSub: "#657b83", border: "#073642", success: "#859900", warning: "#b58900", error: "#dc322f", op: 0.85, gradEnabled: false },
        { name: "Kanagawa",        bg: "#1f1f28", surf: "#2a2a37", acc: "#7aa89f",  acc2: "#98bb6c",  text: "#dcd7ba", textSub: "#727169", border: "#2a2a37", success: "#76946a", warning: "#c0931c", error: "#c84053", op: 0.83, gradEnabled: false },
        { name: "Material Ocean",  bg: "#0f111a", surf: "#1c1f2b", acc: "#82aaff",  acc2: "#89ddff",  text: "#c0caf5", textSub: "#a9b1d6", border: "#3b4261", success: "#22d3ee", warning: "#fbbf24", error: "#f87171", op: 0.82, gradEnabled: false },
        { name: "Synthwave", bg: "#16101c", surf: "#352439", acc: "#eb84c5", acc2: "#d488e7", text: "#efebf0", textSub: "#bfb0c2", border: "#533a57", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#17101e", gradC2: "#33192f", gradC3: "#251528", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "AMOLED",          bg: "#000000", surf: "#16181d", acc: "#03dac6",  acc2: "#3700b3",  text: "#cfcfcf", textSub: "#8e8e93", border: "#333333", success: "#03dac6", warning: "#ffd700", error: "#ff0000", op: 1.0, gradEnabled: false },
        { name: "Cyberpunk Neon", bg: "#0d0d17", surf: "#222634", acc: "#65deec", acc2: "#ea86cf", text: "#ebecf0", textSub: "#b0b5c2", border: "#373f53", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#0e0e19", gradC2: "#17242e", gradC3: "#121724", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Deep Ocean", bg: "#0c1218", surf: "#1f2f36", acc: "#68cbe8", acc2: "#80e5e2", text: "#eaeef0", textSub: "#aebdc4", border: "#344b56", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#0c131b", gradC2: "#152d31", gradC3: "#101f26", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Midnight Purple", bg: "#120c19", surf: "#2f2136", acc: "#bb84eb", acc2: "#d79be9", text: "#eeeaf0", textSub: "#bcafc3", border: "#4b3755", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#130d1b", gradC2: "#2d172f", gradC3: "#1f1225", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Amber Terminal", bg: "#17130c", surf: "#342b21", acc: "#ebc05c", acc2: "#e7ac6a", text: "#f0edea", textSub: "#c2b9b0", border: "#524536", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#19150c", gradC2: "#2c2017", gradC3: "#231b12", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },

        // ================= СВІТЛІ ТЕМИ (Light) =================
        { name: "Catppuccin Latte", bg: "#eff1f5", surf: "#ccd0da", acc: "#1e66f5", acc2: "#8839ef", text: "#4c4f69", textSub: "#6c6f85", border: "#bcc0cc", success: "#40a02b", warning: "#df8e1d", error: "#d20f39", op: 0.80, gradEnabled: false },
        { name: "Solarized Light",  bg: "#fdf6e3", surf: "#eee8d5", acc: "#268bd2", acc2: "#6c71c4", text: "#073642", textSub: "#586e75", border: "#d5cdb6", success: "#859900", warning: "#b58900", error: "#dc322f", op: 0.80, gradEnabled: false },
        { name: "One Light",        bg: "#fafafa", surf: "#f0f0f0", acc: "#4078f2", acc2: "#a626a4", text: "#383a42", textSub: "#696c77", border: "#d0d0d0", success: "#50a14f", warning: "#c18401", error: "#e45649", op: 0.80, gradEnabled: false },
        { name: "Rosé Pine Dawn",   bg: "#faf4ed", surf: "#fffaf3", acc: "#b4637a", acc2: "#ea9d34", text: "#575279", textSub: "#9893a5", border: "#f2e9de", success: "#286983", warning: "#ea9d34", error: "#b4637a", op: 0.80, gradEnabled: false },
        { name: "Gruvbox Light",    bg: "#fbf1c7", surf: "#ebdbb2", acc: "#076678", acc2: "#8f3f71", text: "#3c3836", textSub: "#7c6f64", border: "#d5c4a1", success: "#427b58", warning: "#b57614", error: "#9d0006", op: 0.82, gradEnabled: false },
        { name: "Nord Light",       bg: "#eceff4", surf: "#e5e9f0", acc: "#5e81ac", acc2: "#81a1c1", text: "#2e3440", textSub: "#4c566a", border: "#d8dee9", success: "#8fbcbb", warning: "#ebcb8b", error: "#bf616a", op: 0.80, gradEnabled: false },
        { name: "Everforest Light", bg: "#e8ead6", surf: "#d9dec4", acc: "#427b58", acc2: "#7c6f64", text: "#3c3836", textSub: "#7c6f64", border: "#c3c5aa", success: "#427b58", warning: "#d3a95f", error: "#e67e80", op: 0.82, gradEnabled: false },
        { name: "Tokyo Night Day",  bg: "#e1e2e7", surf: "#d5d6db", acc: "#2e7de9", acc2: "#9570e0", text: "#1e3a8a", textSub: "#787c99", border: "#c4c8da", success: "#449dab", warning: "#b47217", error: "#c64343", op: 0.80, gradEnabled: false },
        { name: "Ayu Light",        bg: "#f4f4f4", surf: "#f3f3f3", acc: "#55b4d4", acc2: "#f2ae49", text: "#5c6773", textSub: "#8a9199", border: "#d0d0d0", success: "#95c561", warning: "#f2ae49", error: "#ff3333", op: 0.80, gradEnabled: false },
        { name: "GitHub Light",     bg: "#ffffff", surf: "#f6f8fa", acc: "#0969da", acc2: "#8250df", text: "#1f2328", textSub: "#656d76", border: "#d0d7de", success: "#1a7f37", warning: "#9a6700", error: "#cf222e", op: 0.85, gradEnabled: false },
        { name: "Kanagawa Lotus",   bg: "#fefaf4", surf: "#f2ecbc", acc: "#c24f1a", acc2: "#6c6d7c", text: "#545464", textSub: "#727169", border: "#dcd7ba", success: "#6a9589", warning: "#c0931c", error: "#c84053", op: 0.82, gradEnabled: false },
        { name: "Mint Cream",       bg: "#f0fff0", surf: "#e6ffe6", acc: "#059669", acc2: "#34d399", text: "#064e3b", textSub: "#115e59", border: "#bbf7d0", success: "#059669", warning: "#d97706", error: "#dc2626", op: 0.85, gradEnabled: false },
        { name: "Peach Puff",       bg: "#fff7ed", surf: "#fed7aa", acc: "#c2410c", acc2: "#fb923c", text: "#7c2d12", textSub: "#9a3412", border: "#fddebe", success: "#15803d", warning: "#c2410c", error: "#b91c1c", op: 0.85, gradEnabled: false },

        // ================= ТІМНІ ТЕМИ (Dark, розширені) =================
        { name: "One Dark",         bg: "#282c34", surf: "#3e4451", acc: "#61afef",  acc2: "#c678dd",  text: "#abb2bf", textSub: "#5c6370", border: "#3e4451", success: "#98c379", warning: "#d19a66", error: "#e06c75", op: 0.82, gradEnabled: false },
        { name: "Oxocarbon",        bg: "#161616", surf: "#262626", acc: "#78a9ff",  acc2: "#00d9ff",  text: "#d9d9d9", textSub: "#8a8a8a", border: "#333333", success: "#00e676", warning: "#ffee58", error: "#ff1744", op: 0.90, gradEnabled: false },
        { name: "Decayce",          bg: "#0d0f18", surf: "#1c1e27", acc: "#86aaec",  acc2: "#82b1ff",  text: "#e0e0e0", textSub: "#a6adc8", border: "#2a2e44", success: "#69f0ae", warning: "#fce566", error: "#ff5f56", op: 0.85, gradEnabled: false },
        { name: "Horizon Dark",     bg: "#1c1e26", surf: "#232530", acc: "#f09383",  acc2: "#ff9e64",  text: "#d0d0d0", textSub: "#8a8a8a", border: "#3a3e4a", success: "#69f0ae", warning: "#ffe066", error: "#ff5f56", op: 0.85, gradEnabled: false },
        { name: "GitHub Dark Dimmed", bg: "#22272e", surf: "#2d333b", acc: "#539bf5", acc2: "#58a6ff", text: "#c9d1d9", textSub: "#8b949e", border: "#30363d", success: "#3fb950", warning: "#d29922", error: "#f85149", op: 0.85, gradEnabled: false },
        { name: "Obsidian",         bg: "#0b0b10", surf: "#191922", acc: "#8b7cf6",  acc2: "#c4b5fd",  text: "#e0e0e0", textSub: "#a6adc8", border: "#2a2a44", success: "#4ade80", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Graphite",         bg: "#101215", surf: "#1e2228", acc: "#d0d6e0",  acc2: "#6f7b8a",  text: "#d0d6e0", textSub: "#6f7b8a", border: "#2a2e38", success: "#69f0ae", warning: "#ffe066", error: "#ff5f56", op: 0.88, gradEnabled: false },
        { name: "Crimson",          bg: "#12060b", surf: "#240a13", acc: "#e6294f",  acc2: "#ff8fa3",  text: "#ffe4e8", textSub: "#cc99a3", border: "#4a1a22", success: "#4ade80", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Emerald",          bg: "#05130f", surf: "#0d2620", acc: "#2fe0a0",  acc2: "#7cf5cb",  text: "#d4ffe6", textSub: "#8acc99", border: "#1a4d22", success: "#2fe0a0", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Sapphire",         bg: "#050b1a", surf: "#0e1a33", acc: "#3b82f6",  acc2: "#93c5fd",  text: "#dbeafe", textSub: "#7dd3fc", border: "#1e3a8a", success: "#4ade80", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Solarized Night",  bg: "#001f27", surf: "#00313c", acc: "#c9a227",  acc2: "#2aa198",  text: "#839496", textSub: "#657b83", border: "#073642", success: "#859900", warning: "#b58900", error: "#dc322f", op: 0.88, gradEnabled: false },
        { name: "Tokyo Neon", bg: "#0e0d16", surf: "#292134", acc: "#eb7aab", acc2: "#6ddbe3", text: "#edebf0", textSub: "#b8b0c2", border: "#433752", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#0f0d19", gradC2: "#28172e", gradC3: "#1a1223", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Ghost in the Shell", bg: "#081014", surf: "#102026", acc: "#22d3ee", acc2: "#a78bfa", text: "#d9f5fb", textSub: "#8fb8c4", border: "#1e3a44", success: "#4ade80", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Carbon",           bg: "#0d0d0d", surf: "#1c1c1c", acc: "#e6e6e6",  acc2: "#8a8a8a",  text: "#e6e6e6", textSub: "#8a8a8a", border: "#333333", success: "#00e676", warning: "#ffee58", error: "#ff1744", op: 0.90, gradEnabled: false },
        { name: "Retro Terminal",   bg: "#050805", surf: "#0d160d", acc: "#3dff6e",  acc2: "#1f9e44",  text: "#d4ffe6", textSub: "#8acc99", border: "#1a4d22", success: "#3dff6e", warning: "#fde047", error: "#fca5a5", op: 0.90, gradEnabled: false },
        { name: "Arctic Blue",      bg: "#0a1620", surf: "#14293a", acc: "#8fe3ff",  acc2: "#4aa8d8",  text: "#e0f7ff", textSub: "#a6adc8", border: "#2c5282", success: "#4ade80", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Blood Moon",       bg: "#160709", surf: "#2b0e12", acc: "#ff7a45",  acc2: "#ff3d68",  text: "#ffe4e8", textSub: "#cc99a3", border: "#4a1a22", success: "#4ade80", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Rust",             bg: "#1a0f0a", surf: "#2d1a12", acc: "#e05d2d",  acc2: "#f0a868",  text: "#f2e3d5", textSub: "#bfa08a", border: "#4a2f24", success: "#8fbf6a", warning: "#f2c14e", error: "#e5484d", op: 0.88, gradEnabled: false },
        { name: "Lime Circuit",     bg: "#0a1005", surf: "#14210c", acc: "#a3e635",  acc2: "#4ade80",  text: "#e8f5d8", textSub: "#a9bf8a", border: "#2c3d1e", success: "#a3e635", warning: "#facc15", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Magenta Flux",     bg: "#120614", surf: "#241030", acc: "#ff3d9a",  acc2: "#8b5cf6",  text: "#f6e6f6", textSub: "#c4a3c9", border: "#43234f", success: "#34d399", warning: "#fbbf24", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Copper",           bg: "#140d09", surf: "#251812", acc: "#d97746",  acc2: "#5eead4",  text: "#f0dfd3", textSub: "#b99a86", border: "#473126", success: "#5eead4", warning: "#fbbf24", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Tidepool",         bg: "#061418", surf: "#0d2730", acc: "#22d3ee",  acc2: "#7dd3fc",  text: "#d9f5fb", textSub: "#8fb8c4", border: "#1e4450", success: "#4ade80", warning: "#fde68a", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Indigo Ink",       bg: "#0b0b1f", surf: "#171735", acc: "#818cf8",  acc2: "#a78bfa",  text: "#e0e2ff", textSub: "#9fa4c8", border: "#2c2d55", success: "#6ee7b7", warning: "#fcd34d", error: "#f87171", op: 0.88, gradEnabled: false },
        { name: "Rosewood",         bg: "#1a0e12", surf: "#2d1920", acc: "#e07a8b",  acc2: "#f4b8c4",  text: "#f5e0e4", textSub: "#c4a0a8", border: "#4a2a34", success: "#86c9a0", warning: "#e8c07d", error: "#e05263", op: 0.88, gradEnabled: false },
        { name: "Olive Grove",      bg: "#11130b", surf: "#20241a", acc: "#b5c95a",  acc2: "#d9e08c",  text: "#eef0db", textSub: "#b3b892", border: "#3a4029", success: "#a3c76a", warning: "#e3c766", error: "#d97a6c", op: 0.88, gradEnabled: false },
        { name: "Glacier",          bg: "#0b1420", surf: "#182636", acc: "#7dd3fc",  acc2: "#bae6fd",  text: "#eaf6ff", textSub: "#a6c3d8", border: "#2c4357", success: "#86efac", warning: "#fde68a", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Amethyst",         bg: "#120a1a", surf: "#241533", acc: "#b388ff",  acc2: "#e0aaff",  text: "#f1e6ff", textSub: "#bfa8d8", border: "#432c5a", success: "#86e0b0", warning: "#fcd97a", error: "#ef7a8a", op: 0.88, gradEnabled: false },
        { name: "Sakura Dusk",      bg: "#1b0f16", surf: "#2e1824", acc: "#ff8fab",  acc2: "#ffc2d1",  text: "#fbe6ec", textSub: "#cfa8b5", border: "#4d2a39", success: "#7fd1a8", warning: "#f4c97a", error: "#ff6b81", op: 0.88, gradEnabled: false },
        { name: "Forest Ember",     bg: "#0d140d", surf: "#1a2618", acc: "#f0a35e",  acc2: "#9ccf6b",  text: "#e6f0dc", textSub: "#a9b89a", border: "#33452c", success: "#9ccf6b", warning: "#f0c05e", error: "#e06c75", op: 0.88, gradEnabled: false },
        { name: "Cobalt Current",   bg: "#070d18", surf: "#101c2e", acc: "#4da3ff",  acc2: "#7ee0ff",  text: "#dceaff", textSub: "#8fa9c7", border: "#24374f", success: "#4fd1a1", warning: "#f5c76a", error: "#ff6b7a", op: 0.88, gradEnabled: false },
        { name: "Cyber Red",        bg: "#18080a", surf: "#2d1016", acc: "#ff3355",  acc2: "#ff6b8a",  text: "#ffe4e8", textSub: "#cc99a3", border: "#4a1a22", success: "#4ade80", warning: "#fbbf24", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Toxic Green", bg: "#0c150e", surf: "#203228", acc: "#60dc79", acc2: "#74dcaf", text: "#ebf0ed", textSub: "#b0c2b8", border: "#365042", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#0c180f", gradC2: "#162a24", gradC3: "#112118", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Deep Space",       bg: "#020408", surf: "#0a121c", acc: "#4a9eff",  acc2: "#8bb8ff",  text: "#e0eaff", textSub: "#8a9cc7", border: "#1a2a4a", success: "#4fd1a1", warning: "#f5c76a", error: "#ff6b7a", op: 0.90, gradEnabled: false },
        { name: "Holographic", bg: "#0e1018", surf: "#272335", acc: "#73d8e8", acc2: "#e391e8", text: "#ecebf0", textSub: "#b4b0c1", border: "#3f3953", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#0f101a", gradC2: "#25182f", gradC3: "#171424", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Neon Violet", bg: "#120c17", surf: "#262034", acc: "#ca8cee", acc2: "#e19be9", text: "#eceaf0", textSub: "#b5afc3", border: "#3f3653", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#130c1a", gradC2: "#18172e", gradC3: "#171124", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Burnt Orange",     bg: "#180c04", surf: "#2b1608", acc: "#e86c00",  acc2: "#ffa540",  text: "#ffe8d6", textSub: "#ccae88", border: "#553311", success: "#86efac", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Midnight Ember",   bg: "#100604", surf: "#220e0a", acc: "#ff6b2e",  acc2: "#ffaa66",  text: "#ffeedd", textSub: "#ccbbaa", border: "#4a2818", success: "#86efac", warning: "#fde047", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Venom", bg: "#0f0d16", surf: "#212333", acc: "#b08dec", acc2: "#6dd4e3", text: "#ebebf0", textSub: "#b0b2c2", border: "#373952", success: "#7dd8ae", warning: "#eccb7e", error: "#ea7b8a", op: 1.0, gradEnabled: true, gradC1: "#100d19", gradC2: "#16212d", gradC3: "#121423", gradInt: 1.0, gradDir: "horizontal", gradApplyBg: true, gradApplySurf: false },
        { name: "Golden Hour",      bg: "#181004", surf: "#2b1e0a", acc: "#fbbf24",  acc2: "#fde68a",  text: "#fff8e7", textSub: "#d4c4a0", border: "#5a4a1a", success: "#86efac", warning: "#fde047", error: "#fca5a5", op: 0.88, gradEnabled: false },

        // ================= НОВІ ТЕМАТИЧНІ ПРЕСЕТИ (30) =================
        // Космос
        { name: "Galaxy",           bg: "#0a0a1a", surf: "#1a1a2e", acc: "#7b2cbf",  acc2: "#c084fc",  text: "#e0e7ff", textSub: "#a5b4fc", border: "#2e2a47", success: "#4ade80", warning: "#fde047", error: "#f87171", op: 0.88, gradEnabled: false },
        { name: "Nebula",           bg: "#0f0c29", surf: "#1e1a4a", acc: "#bc13fe",  acc2: "#f59e0b",  text: "#f3e8ff", textSub: "#d8b4fe", border: "#4c1d95", success: "#86efac", warning: "#fde047", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Saturn Rings",     bg: "#1a1a24", surf: "#2d2d44", acc: "#fbbf24",  acc2: "#fde68a",  text: "#fef3c7", textSub: "#d97706", border: "#4d4032", success: "#86efac", warning: "#fbbf24", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Mars",             bg: "#2d1b14", surf: "#4a2a1e", acc: "#ef4444",  acc2: "#f87171",  text: "#fecaca", textSub: "#fca5a5", border: "#7f1d1d", success: "#4ade80", warning: "#fbbf24", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Lunar Eclipse",    bg: "#0a0a0a", surf: "#1a1a1a", acc: "#6366f1",  acc2: "#a855f7",  text: "#e5e7eb", textSub: "#9ca3af", border: "#374151", success: "#22c55e", warning: "#eab308", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Aurora Borealis",  bg: "#061414", surf: "#0d2a2a", acc: "#10b981",  acc2: "#34d399",  text: "#d1fae5", textSub: "#6ee7b7", border: "#115e59", success: "#10b981", warning: "#fde047", error: "#f87171", op: 0.88, gradEnabled: false },
        { name: "Stellar Night",    bg: "#020617", surf: "#030712", acc: "#38bdf8",  acc2: "#7dd3fc",  text: "#f0f9ff", textSub: "#bae6fd", border: "#0c4a6e", success: "#22d3ee", warning: "#facc15", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Black Hole",       bg: "#000000", surf: "#0d0d0d", acc: "#ffffff",  acc2: "#e5e7eb",  text: "#ffffff", textSub: "#9ca3af", border: "#333333", success: "#22c55e", warning: "#eab308", error: "#ef4444", op: 1.0, gradEnabled: false },
        // Природа
        { name: "Sakura Garden",    bg: "#1a0b1e", surf: "#2e1a38", acc: "#ec4899",  acc2: "#f472b6",  text: "#fce7f3", textSub: "#f0abfc", border: "#7e22ce", success: "#34d399", warning: "#fde047", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Enchanted Forest", bg: "#061710", surf: "#14210c", acc: "#22c55e",  acc2: "#4ade80",  text: "#dcfce7", textSub: "#86efac", border: "#14532d", success: "#16a34a", warning: "#ca8a04", error: "#dc2626", op: 0.88, gradEnabled: false },
        { name: "Tropical Jungle",  bg: "#0a0f0a", surf: "#151d15", acc: "#15803d",  acc2: "#22c55e",  text: "#dcfce7", textSub: "#86efac", border: "#14532d", success: "#15803d", warning: "#d97706", error: "#b91c1c", op: 0.88, gradEnabled: false },
        { name: "Ocean Depths",     bg: "#030712", surf: "#07111e", acc: "#0891b2",  acc2: "#06b6d4",  text: "#cffafe", textSub: "#67e8f9", border: "#0f766e", success: "#14b8a6", warning: "#eab308", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Mountain Mist",    bg: "#0b1120", surf: "#172234", acc: "#0284c7",  acc2: "#38bdf8",  text: "#bfdbfe", textSub: "#7dd3fc", border: "#0c4a6e", success: "#22d3ee", warning: "#facc15", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Autumn Forest",    bg: "#1c0a02", surf: "#2d1b0a", acc: "#d97706",  acc2: "#f59e0b",  text: "#fef3c7", textSub: "#d97706", border: "#78350f", success: "#15803d", warning: "#d97706", error: "#b91c1c", op: 0.88, gradEnabled: false },
        { name: "Wildflower Meadow",bg: "#0a0f0a", surf: "#162113", acc: "#4ade80",  acc2: "#a3e635",  text: "#dcfce7", textSub: "#86efac", border: "#14532d", success: "#22c55e", warning: "#eab308", error: "#dc2626", op: 0.88, gradEnabled: false },
        // Животні
        { name: "Midnight Cat",     bg: "#0f0f0f", surf: "#1f1f1f", acc: "#fbbf24",  acc2: "#fde68a",  text: "#f3f4f6", textSub: "#d1d5db", border: "#4b5563", success: "#4ade80", warning: "#fbbf24", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Black Panther",    bg: "#000000", surf: "#0a0a0a", acc: "#facc15",  acc2: "#fde047",  text: "#f3f4f6", textSub: "#d1d5db", border: "#333333", success: "#4ade80", warning: "#facc15", error: "#fca5a5", op: 0.88, gradEnabled: false },
        { name: "Snow Leopard",     bg: "#f8fafc", surf: "#f1f5f9", acc: "#0f172a",  acc2: "#334155",  text: "#0f172a", textSub: "#475569", border: "#cbd5e1", success: "#059669", warning: "#d97706", error: "#dc2626", op: 0.85, gradEnabled: false },
        { name: "Arctic Fox",       bg: "#eff6ff", surf: "#dbeafe", acc: "#0ea5e9",  acc2: "#38bdf8",  text: "#0c4a6e", textSub: "#0369a1", border: "#bae6fd", success: "#059669", warning: "#d97706", error: "#dc2626", op: 0.85, gradEnabled: false },
        // Фантастика та образи
        { name: "Dragon Scale",     bg: "#1c0b08", surf: "#2d1a12", acc: "#b91c1c",  acc2: "#ef4444",  text: "#fecaca", textSub: "#fca5a5", border: "#7f1d1d", success: "#15803d", warning: "#d97706", error: "#b91c1c", op: 0.88, gradEnabled: false },
        { name: "Phoenix Fire",     bg: "#180c02", surf: "#2d1b0a", acc: "#f59e0b",  acc2: "#fbbf24",  text: "#fef3c7", textSub: "#d97706", border: "#78350f", success: "#15803d", warning: "#f59e0b", error: "#b91c1c", op: 0.88, gradEnabled: false },
        { name: "Butterfly Wings",  bg: "#0a0a1a", surf: "#1a1a2e", acc: "#8b5cf6",  acc2: "#a78bfa",  text: "#f3e8ff", textSub: "#d8b4fe", border: "#4c1d95", success: "#34d399", warning: "#fde047", error: "#fb7185", op: 0.88, gradEnabled: false },
        { name: "Coral Reef",       bg: "#0b0b0b", surf: "#1a1a1a", acc: "#f472b6",  acc2: "#fb7185",  text: "#fce7f3", textSub: "#f0abfc", border: "#9d174d", success: "#10b981", warning: "#fde047", error: "#f87171", op: 0.88, gradEnabled: false },
        // Авторські концепції
        { name: "Venetian Sunset",  bg: "#1a0b0a", surf: "#2d1814", acc: "#e11d48",  acc2: "#f43f5e",  text: "#fee2e2", textSub: "#fca5a5", border: "#7f1d1d", success: "#15803d", warning: "#d97706", error: "#e11d48", op: 0.88, gradEnabled: false },
        { name: "Frozen Lake",      bg: "#0a0f1a", surf: "#172032", acc: "#22d3ee",  acc2: "#7dd3fc",  text: "#e0f2fe", textSub: "#bae6fd", border: "#0369a1", success: "#06b6d4", warning: "#eab308", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Volcanic Ash",     bg: "#171717", surf: "#262626", acc: "#f97316",  acc2: "#fb923c",  text: "#f3f4f6", textSub: "#d1d5db", border: "#404040", success: "#22c55e", warning: "#f59e0b", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Desert Mirage",    bg: "#1e1408", surf: "#2e2016", acc: "#b45309",  acc2: "#d97706",  text: "#fef3c7", textSub: "#d97706", border: "#78350f", success: "#166534", warning: "#d97706", error: "#b45309", op: 0.88, gradEnabled: false },
        { name: "Deep Cave",        bg: "#050507", surf: "#0f0f12", acc: "#6366f1",  acc2: "#818cf8",  text: "#e5e7eb", textSub: "#9ca3af", border: "#27272a", success: "#22c55e", warning: "#eab308", error: "#ef4444", op: 0.88, gradEnabled: false },
        { name: "Bamboo Forest",    bg: "#0b0f0b", surf: "#141d14", acc: "#22c55e",  acc2: "#4ade80",  text: "#dcfce7", textSub: "#86efac", border: "#14532d", success: "#15803d", warning: "#d97706", error: "#dc2626", op: 0.88, gradEnabled: false },
        { name: "Stained Glass",    bg: "#0a0a0a", surf: "#171717", acc: "#ef4444",  acc2: "#f87171",  text: "#fca5a5", textSub: "#fecaca", border: "#3f3f46", success: "#22c55e", warning: "#f59e0b", error: "#ef4444", op: 0.88, gradEnabled: false }
    ]

    readonly property var normalPresetModel: existingPresetModel.concat(ThemePresets.normalPresets)
    readonly property var gradientPresetModel: ThemePresets.gradientPresets
    readonly property var thematicPresetModel: ThemePresets.thematicPresets
    readonly property var tabPresetModel: presetType === "thematic" ? thematicPresetModel
                                        : presetType === "gradient" ? gradientPresetModel : normalPresetModel
    readonly property var presetModel: normalPresetModel.concat(gradientPresetModel, thematicPresetModel)

    // Розширюваний список секцій для вкладки «Тематичні» (легко додати Космос, Кіберпанк тощо)
    readonly property var thematicSections: [
        { id: "Осінь", icon: "🍂", labelKey: "settings.appearancepage.autumn" },
        { id: "Зима",  icon: "❄️", labelKey: "settings.appearancepage.winter" },
        { id: "Весна", icon: "🌸", labelKey: "settings.appearancepage.spring" },
        { id: "Літо",  icon: "☀️", labelKey: "settings.appearancepage.summer" }
    ]

    function thematicPresetsForSection(sectionId) {
        var source = appearanceRoot.thematicPresetModel
        var out = []
        for (var i = 0; i < source.length; ++i) {
            if (appearanceRoot._presetCategory(source[i]) === sectionId)
                out.push(source[i])
        }
        return out
    }

    function _presetCategory(p) {
        return p && p.category ? p.category : "Classic"
    }

    function presetCategories() {
        var source = appearanceRoot.tabPresetModel
        var result = ["All"]
        var seen = ({})
        for (var i = 0; i < source.length; ++i) {
            var category = appearanceRoot._presetCategory(source[i])
            if (!seen[category]) {
                seen[category] = true
                result.push(category)
            }
        }
        return result
    }

    function customPresetEntries() {
        var map = Config.themeCustomThemes || ({})
        var names = Object.keys(map)
        var out = []
        for (var i = 0; i < names.length; ++i) {
            var name = names[i]
            var t = map[name] || ({})
            out.push({
                name: name,
                bg: _safeHex(t.background, "#11111b"),
                surf: _safeHex(t.surface, "#313244"),
                acc: _safeHex(t.accent, "#89b4fa"),
                acc2: _safeHex(t.secondaryAccent, "#cba6f7"),
                text: _safeHex(t.text, "#cdd6f4"),
                textSub: _safeHex(t.secondaryText, "#a6adc8"),
                border: _safeHex(t.border, "#45475a"),
                success: _safeHex(t.success, "#a6e3a1"),
                warning: _safeHex(t.warning, "#f9e2af"),
                error: _safeHex(t.error, "#f38ba8"),
                op: _safeNum(t.opacity, 0.8, 0.1, 1.0),
                gradEnabled: t.gradientEnabled === true,
                gradC1: _safeHex(t.gradientColor1, "#11111b"),
                gradC2: _safeHex(t.gradientColor2, "#313244"),
                gradC3: _safeHex(t.gradientColor3, ""),
                gradInt: _safeNum(t.gradientIntensity, 1.0, 0.0, 2.0),
                presetType: "custom",
                isCustom: true
            })
        }
        return out
    }

    function filteredPresetModel() {
        var source
        if (appearanceRoot.presetType === "custom")
            source = appearanceRoot.customPresetEntries()
        else if (appearanceRoot.presetType === "normal")
            source = appearanceRoot.normalPresetModel
        else if (appearanceRoot.presetType === "gradient")
            source = appearanceRoot.gradientPresetModel
        else if (appearanceRoot.presetType === "thematic")
            source = appearanceRoot.thematicPresetModel
        else
            source = appearanceRoot.customPresetEntries().concat(appearanceRoot.presetModel)

        var needle = appearanceRoot.presetSearch.trim().toLowerCase()
        var tone = appearanceRoot.presetTone
        var result = []
        for (var i = 0; i < source.length; ++i) {
            var preset = source[i]
            if (!preset) continue
            if (tone === "light" && !appearanceRoot._themeIsLight(preset.bg))
                continue
            if (tone === "dark" && appearanceRoot._themeIsLight(preset.bg))
                continue
            if (needle && String(preset.name).toLowerCase().indexOf(needle) < 0)
                continue
            result.push(preset)
        }
        return result
    }

    function _presetActive(p) {
        if (!p)
            return false
        if (p.isCustom === true) {
            return Config.themeBackground === p.bg
                && Config.themeSurface === p.surf
                && Config.themeAccent === p.acc
                && Config.themeSecondaryAccent === p.acc2
                && Config.themeGradientEnabled === (p.gradEnabled === true)
        }
        var paletteMatches = Config.themeBackground === p.bg
                && Config.themeSurface === p.surf
                && Config.themeAccent === p.acc
                && Config.themeSecondaryAccent === _presetColor(p.acc2, "#cba6f7")
                && Config.themeText === _presetColor(p.text, "#cdd6f4")
                && Config.themeSecondaryText === _presetColor(p.textSub, "#a6adc8")
                && Config.themeBorder === _presetColor(p.border, "#45475a")
                && Config.themeSuccess === _presetColor(p.success, "#a6e3a1")
                && Config.themeWarning === _presetColor(p.warning, "#f9e2af")
                && Config.themeError === _presetColor(p.error, "#f38ba8")
                && Config.themeGradientEnabled === p.gradEnabled
        if (!paletteMatches)
            return false
        if (p.presetType !== "gradient")
            return true
        return Config.themeGradientColor1 === String(p.gradC1 || "#11111b")
                && Config.themeGradientColor2 === String(p.gradC2 || "#313244")
                && Config.themeGradientColor3 === String(p.gradC3 || "")
                && Math.abs(Config.themeGradientIntensity - (p.gradInt || 1.0)) < 0.001
                && Config.themeGradientDirection === (p.gradDir || "horizontal")
                && Config.themeGradientApplyBg === (p.gradApplyBg !== false)
                && Config.themeGradientApplySurf === (p.gradApplySurf === true)
    }

    // Активний пресет визначається порівнянням усіх кольорів палітри з Config.
    function currentPresetName() {
        var customs = appearanceRoot.customPresetEntries()
        for (var c = 0; c < customs.length; ++c) {
            if (appearanceRoot._presetActive(customs[c]))
                return customs[c].name
        }
        for (var i = 0; i < presetModel.length; ++i) {
            var p = presetModel[i]
            if (appearanceRoot._presetActive(p))
                return p.name
        }
        return "Custom"
    }

    function currentPresetTypeLabel() {
        var customs = appearanceRoot.customPresetEntries()
        for (var c = 0; c < customs.length; ++c) {
            if (appearanceRoot._presetActive(customs[c]))
                return I18n.t("settings.appearancepage.tab_custom")
        }
        for (var i = 0; i < thematicPresetModel.length; ++i) {
            if (appearanceRoot._presetActive(thematicPresetModel[i]))
                return I18n.t("settings.appearancepage.thematic")
        }
        for (var j = 0; j < gradientPresetModel.length; ++j) {
            if (appearanceRoot._presetActive(gradientPresetModel[j]))
                return I18n.t("settings.appearancepage.gradient")
        }
        for (var k = 0; k < normalPresetModel.length; ++k) {
            if (appearanceRoot._presetActive(normalPresetModel[k]))
                return I18n.t("settings.appearancepage.standard")
        }
        return I18n.t("settings.appearancepage.custom_theme_name")
    }

    // --- Вкладки «Студії оформлення» (0: Бібліотека, 1: Кольори, 2: Градієнти, 3: Ефекти, 4: Зима) ---
    property int activeTab: 0

    function _syncSidebarSubItem() {
        SurfaceRouter.activeSubItem = (appearanceRoot.activeTab === 3 || appearanceRoot.activeTab === 4)
            ? "appearance.effects" : "appearance.themes"
    }

    function _applyPendingTab() {
        var sub = String(SurfaceRouter.pendingSubTab || "").trim().toLowerCase()
        var sid = String(SurfaceRouter.pendingSettingId || "")
        if (sub === "themes")
            appearanceRoot.activeTab = 0
        else if (sub === "colors")
            appearanceRoot.activeTab = 1
        else if (sub === "gradient")
            appearanceRoot.activeTab = 2
        else if (sub === "effects")
            appearanceRoot.activeTab = 3
        else if (sub === "winter")
            appearanceRoot.activeTab = 4
        else if (sid === "appearance.presets")
            appearanceRoot.activeTab = 0
        else if (sid === "appearance.colors" || sid === "appearance.opacity"
                 || sid === "appearance.borders" || sid === "appearance.fonts"
                 || sid === "appearance.reset" || sid === "appearance.wallpaper_palette")
            appearanceRoot.activeTab = 1
        else if (sid === "appearance.gradient")
            appearanceRoot.activeTab = 2
        else if (sid === "appearance.effects")
            appearanceRoot.activeTab = 3
        else if (sid === "appearance.winter")
            appearanceRoot.activeTab = 4
        appearanceRoot._syncSidebarSubItem()
    }

    Component.onCompleted: appearanceRoot._applyPendingTab()
    Connections {
        target: SurfaceRouter
        function onPendingSettingIdChanged() { appearanceRoot._applyPendingTab() }
        function onPendingSubTabChanged() { appearanceRoot._applyPendingTab() }
        function onSettingJumpRequested(settingId, subTab, seq) { appearanceRoot._applyPendingTab() }
    }
    readonly property var studioTabs: [
        { label: I18n.t("settings.appearancepage.tab_library") },
        { label: I18n.t("settings.appearancepage.tab_colors") },
        { label: I18n.t("settings.appearancepage.tab_gradients") },
        { label: I18n.t("settings.appearancepage.tab_effects") },
        { label: I18n.t("settings.appearancepage.tab_winter") }
    ]
    onActiveTabChanged: {
        pageScroll.contentY = 0
        appearanceRoot._syncSidebarSubItem()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.spaceXl
        anchors.rightMargin: Theme.spaceXl
        anchors.topMargin: Theme.spaceSm
        anchors.bottomMargin: Theme.spaceLg
        spacing: Theme.spaceMd

        // --- Спокійна системна шапка без довгого підзаголовка ---
        SettingsPageHeader {
            id: studioHeader
            title: I18n.t("settings.appearancepage.appearance_studio")
            actionText: appearanceRoot.activeTab !== 0 ? I18n.t("settings.appearancepage.reset") : ""
            actionIcon: "󰜺"
            actionDanger: false
            onActionClicked: Config.reset()
        }

        // --- Тихий underline-таббар (height 32, текст 12px, 2px акцентна лінія знизу, без пілюль та іконок) ---
        Item {
            id: tabBarContainer
            Layout.fillWidth: true
            Layout.preferredHeight: 32

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: Theme.softBorder
                opacity: 0.75
            }

            Row {
                id: studioTabRow
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                spacing: Theme.spaceLg

                Repeater {
                    id: studioTabRepeater
                    model: appearanceRoot.studioTabs
                    delegate: Item {
                        id: studioTabBtn
                        required property var modelData
                        required property int index
                        readonly property bool selected: appearanceRoot.activeTab === index

                        width: studioTabLbl.implicitWidth + 4
                        height: 32

                        Text {
                            id: studioTabLbl
                            anchors.centerIn: parent
                            text: studioTabBtn.modelData.label
                            color: studioTabBtn.selected
                                ? Theme.text
                                : (studioTabMa.containsMouse ? Theme.text : Theme.textSub)
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Theme.fontWeightMedium
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                        }

                        MouseArea {
                            id: studioTabMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: appearanceRoot.activeTab = studioTabBtn.index
                        }
                    }
                }
            }

            Rectangle {
                id: tabUnderline
                readonly property Item activeItem: studioTabRepeater.count > appearanceRoot.activeTab
                    ? studioTabRepeater.itemAt(appearanceRoot.activeTab) : null
                x: activeItem ? activeItem.x : 0
                width: activeItem ? activeItem.width : 0
                anchors.bottom: parent.bottom
                height: 2
                radius: 1
                color: Theme.accent

                Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
            }
        }

        // --- Вкладка 0: Бібліотека (100% ширини для сітки прев'ю тем) ---
        Loader {
            id: libraryTabLoader
            active: appearanceRoot.activeTab === 0
            visible: active
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: libraryTabComp
        }

        // --- Прокрутка вмісту вкладок 1..4 (центрована колонка maxWidth: 680) ---
        Flickable {
            id: pageScroll
            visible: appearanceRoot.activeTab !== 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: contentCol.implicitHeight + Theme.spaceLg
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
                contentItem: Rectangle {
                    implicitWidth: 4
                    radius: 2
                    color: Theme.textMuted
                    opacity: 0.4
                }
            }

            ColumnLayout {
                id: contentCol
                width: Math.min(pageScroll.width, 680)
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.spaceLg

                Loader {
                    active: appearanceRoot.activeTab === 1
                    visible: active
                    Layout.fillWidth: true
                    Layout.preferredHeight: item ? item.implicitHeight : 0
                    sourceComponent: colorsTabComp
                }

                Loader {
                    active: appearanceRoot.activeTab === 2
                    visible: active
                    Layout.fillWidth: true
                    Layout.preferredHeight: item ? item.implicitHeight : 0
                    sourceComponent: gradientTabComp
                }

                Loader {
                    active: appearanceRoot.activeTab === 3
                    visible: active
                    Layout.fillWidth: true
                    Layout.preferredHeight: item ? item.implicitHeight : 0
                    sourceComponent: effectsTabComp
                }

                Loader {
                    active: appearanceRoot.activeTab === 4
                    visible: active
                    Layout.fillWidth: true
                    Layout.preferredHeight: item ? item.implicitHeight : 0
                    sourceComponent: Component {
                        WinterAtmosphereTab {}
                    }
                }

                Item { Layout.fillHeight: true }
            }
        }
    }

    // --- Кольори (вкладка 1) ---
    Component {
        id: colorsTabComp
        ColumnLayout {
            spacing: Theme.spaceLg

            SettingsSearchAnchor { settingId: "appearance.colors,appearance.opacity,appearance.borders,appearance.fonts,appearance.reset" }

            WallpaperPaletteCard {
                Layout.fillWidth: true
            }

            // Групи кольорів (заголовок 13px SemiBold над кожною групою, без декоративних точок і капслока)
            Repeater {
                model: [
                    { group: I18n.t("settings.appearancepage.base_palette"), cols: 2, items: [
                        { label: I18n.t("settings.appearancepage.color_background"),       prop: "background",      fallback: "#11111b" },
                        { label: I18n.t("settings.appearancepage.color_surface"),          prop: "surface",         fallback: "#313244" },
                        { label: I18n.t("settings.appearancepage.color_accent"),           prop: "accent",          fallback: "#89b4fa" },
                        { label: I18n.t("settings.appearancepage.color_secondary_accent"), prop: "secondaryAccent", fallback: "#cba6f7" }
                    ]},
                    { group: I18n.t("settings.appearancepage.text_and_lines"), cols: 3, items: [
                        { label: I18n.t("settings.appearancepage.color_text"),             prop: "text",            fallback: "#cdd6f4" },
                        { label: I18n.t("settings.appearancepage.color_secondary_text"),   prop: "secondaryText",   fallback: "#a6adc8" },
                        { label: I18n.t("settings.appearancepage.color_border"),           prop: "border",          fallback: "#45475a" }
                    ]},
                    { group: I18n.t("settings.appearancepage.status_colors"), cols: 3, items: [
                        { label: I18n.t("settings.appearancepage.color_success"),          prop: "success",         fallback: "#a6e3a1" },
                        { label: I18n.t("settings.appearancepage.color_warning"),          prop: "warning",         fallback: "#f9e2af" },
                        { label: I18n.t("settings.appearancepage.color_error"),            prop: "error",           fallback: "#f38ba8" }
                    ]}
                ]

                delegate: SettingsCard {
                    id: colorGroup
                    required property var modelData
                    title: modelData.group
                    cardPadding: Theme.spaceMd
                    contentSpacing: 0

                    GridLayout {
                        Layout.fillWidth: true
                        columns: width >= 500 ? colorGroup.modelData.cols : (width >= 320 ? 2 : 1)
                        columnSpacing: Theme.spaceSm
                        rowSpacing: Theme.spaceSm

                        Repeater {
                            model: colorGroup.modelData.items

                            delegate: Rectangle {
                                id: colorCell
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.preferredWidth: 0
                                Layout.minimumWidth: 0
                                Layout.preferredHeight: 40
                                radius: Theme.radiusSm
                                color: colorSwatchMa.containsMouse
                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06)
                                    : "transparent"

                                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                                readonly property string value: {
                                    var v = Config["theme" + modelData.prop.charAt(0).toUpperCase() + modelData.prop.slice(1)]
                                    return (v !== undefined && v !== null && v !== "") ? v : modelData.fallback
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spaceSm
                                    anchors.rightMargin: Theme.spaceSm
                                    spacing: Theme.spaceSm

                                    Rectangle {
                                        Layout.preferredWidth: 22
                                        Layout.preferredHeight: 22
                                        radius: 6
                                        color: colorCell.value
                                        border.color: Theme.softBorder
                                        border.width: 1
                                    }

                                    Text {
                                        font.family: Theme.fontUi
                                        text: colorCell.modelData.label
                                        color: Theme.text
                                        font.weight: Theme.fontWeightRegular
                                        font.pixelSize: 12
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        text: colorCell.value.toUpperCase()
                                        color: Theme.textMuted
                                        font.pixelSize: 11
                                        font.family: Theme.fontMono
                                    }
                                }

                                MouseArea {
                                    id: colorSwatchMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: colorPicker.openFor("Theme." + modelData.prop, colorCell.modelData.label, colorCell.value)
                                }
                            }
                        }
                    }
                }
            }

            // Прозорість — канонічний рядок SettingsRow + SettingsSlider
            SettingsCard {
                title: I18n.t("settings.appearancepage.opacity")
                listMode: true

                SettingsRow {
                    title: I18n.t("settings.appearancepage.opacity")

                    SettingsSlider {
                        Layout.preferredWidth: 260
                        from: 0.1
                        to: 1.0
                        value: Config.themeOpacity
                        valueText: Config.themeOpacity.toFixed(2)
                        onMoved: function(v) { Config.setProp("Theme.opacity", v) }
                    }
                }
            }
        }
    }

    // --- Gradient Studio (Theme Studio 2.0, вкладка 2) ---
    Component {
        id: gradientTabComp
                Rectangle {
                    implicitHeight: gradCol.implicitHeight + 28
                    radius: Theme.radiusMd
                    color: Theme.glassCard
                    border.color: Theme.softBorder
                    border.width: 1

                    ColumnLayout {
                        id: gradCol
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 12

                        SettingsSearchAnchor { settingId: "appearance.gradient" }

                        Text {
                            text: I18n.t("settings.appearancepage.gradient_studio")
                            color: Theme.textSub
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            font.family: Theme.fontUi
                        }

                        // Горизонтальний preview градієнта (live, з урахуванням інтенсивності)
                        Rectangle {
                            visible: Config.themeGradientEnabled
                            Layout.fillWidth: true
                            Layout.preferredHeight: 36
                            radius: Theme.radiusSm
                            border.color: Theme.softBorder
                            border.width: 1
                            clip: true

                            // Два стопи
                            Rectangle {
                                anchors.fill: parent
                                visible: Config.themeGradientColor3 === ""
                                         || Config.themeGradientColor3 === undefined
                                         || Config.themeGradientColor3 === null
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0.0; color: appearanceRoot._previewGradColor(Config.themeGradientColor1) }
                                    GradientStop { position: 1.0; color: appearanceRoot._previewGradColor(Config.themeGradientColor2) }
                                }
                            }

                            // Три стопи
                            Rectangle {
                                anchors.fill: parent
                                visible: !(Config.themeGradientColor3 === ""
                                           || Config.themeGradientColor3 === undefined
                                           || Config.themeGradientColor3 === null)
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0.0; color: appearanceRoot._previewGradColor(Config.themeGradientColor1) }
                                    GradientStop { position: 0.5; color: appearanceRoot._previewGradColor(Config.themeGradientColor3) }
                                    GradientStop { position: 1.0; color: appearanceRoot._previewGradColor(Config.themeGradientColor2) }
                                }
                            }

                            // Підпис цілей застосування поверх preview
                            Text {
                                anchors.centerIn: parent
                                text: (Config.themeGradientApplyBg ? I18n.t("settings.appearancepage.target_bg") : "—") + "  ·  " + (Config.themeGradientApplySurf ? I18n.t("settings.appearancepage.target_surf") : "—")
                                      + "  ·  ×" + Config.themeGradientIntensity.toFixed(2)
                                color: Theme.textDark
                                font.pixelSize: 10
                                font.bold: true
                                font.family: Theme.fontMono
                            }
                        }

                        // Enable toggle (єдиний SettingsSwitch 38x22)
                        RowLayout {
                            spacing: Theme.spaceMd
                            Layout.fillWidth: true

                            Text {
                                text: I18n.t("settings.appearancepage.enable_gradient")
                                color: Theme.text
                                font.pixelSize: 13
                                font.weight: Theme.fontWeightMedium
                                font.family: Theme.fontUi
                                Layout.fillWidth: true
                            }

                            SettingsSwitch {
                                checked: Config.themeGradientEnabled
                                onToggled: function(v) { Config.setProp("Theme.gradientEnabled", v) }
                            }
                        }

                        RowLayout {
                            visible: Config.themeGradientEnabled
                            spacing: 10
                            Layout.fillWidth: true

                            // Color 1
                            ColumnLayout {
                                spacing: 6
                                Text { text: I18n.t("settings.appearancepage.color_1"); color: Theme.textSub; font.pixelSize: 11 ; font.family: Theme.fontUi }
                                RowLayout {
                                    spacing: 8
                                     Rectangle {
                                         width: 24; height: 24; radius: 6
                                         color: Config.themeGradientColor1
                                         border.color: Theme.softBorder; border.width: 1
                                         MouseArea {
                                             anchors.fill: parent
                                             onClicked: colorPicker.openFor("Theme.gradientColor1", I18n.t("settings.appearancepage.gradient_color_1"), Config.themeGradientColor1)
                                         }
                                    }
                                    TextField {
                                        Layout.fillWidth: true
                                        text: Config.themeGradientColor1
                                        font.pixelSize: 11
                                        font.family: Theme.fontMono
                                        onAccepted: Config.setProp("Theme.gradientColor1", text)
                                        background: Rectangle {
                                            radius: 6
                                            color: Theme.bgSurface
                                            border.color: Theme.softBorder
                                            border.width: 1
                                        }
                                    }
                                 }
                            }

                            // Color 2
                            ColumnLayout {
                                spacing: 6
                                Text { text: I18n.t("settings.appearancepage.color_2"); color: Theme.textSub; font.pixelSize: 11 ; font.family: Theme.fontUi }
                                RowLayout {
                                    spacing: 8
                                     Rectangle {
                                         width: 24; height: 24; radius: 6
                                         color: Config.themeGradientColor2
                                         border.color: Theme.softBorder; border.width: 1
                                         MouseArea {
                                             anchors.fill: parent
                                             onClicked: colorPicker.openFor("Theme.gradientColor2", I18n.t("settings.appearancepage.gradient_color_2"), Config.themeGradientColor2)
                                         }
                                    }
                                    TextField {
                                        Layout.fillWidth: true
                                        text: Config.themeGradientColor2
                                        font.pixelSize: 11
                                        font.family: Theme.fontMono
                                        onAccepted: Config.setProp("Theme.gradientColor2", text)
                                        background: Rectangle {
                                            radius: 6
                                            color: Theme.bgSurface
                                            border.color: Theme.softBorder
                                            border.width: 1
                                        }
                                    }
                                 }
                            }

                            // Color 3 (optional)
                            ColumnLayout {
                                spacing: 6
                                Text { text: I18n.t("settings.appearancepage.color_3_optional"); color: Theme.textSub; font.pixelSize: 11 ; font.family: Theme.fontUi }
                                RowLayout {
                                    spacing: 8
                                     Rectangle {
                                         width: 24; height: 24; radius: 6
                                         color: Config.themeGradientColor3 !== "" ? Config.themeGradientColor3 : "transparent"
                                         border.color: Config.themeGradientColor3 !== "" ? Theme.softBorder : Theme.textMuted
                                         border.width: 1
                                         MouseArea {
                                             anchors.fill: parent
                                             onClicked: colorPicker.openFor("Theme.gradientColor3", I18n.t("settings.appearancepage.gradient_color_3"), Config.themeGradientColor3)
                                         }
                                    }
                                    TextField {
                                        Layout.fillWidth: true
                                        text: Config.themeGradientColor3
                                        font.pixelSize: 11
                                        font.family: Theme.fontMono
                                        placeholderText: I18n.t("settings.appearancepage.color_placeholder")
                                        onAccepted: Config.setProp("Theme.gradientColor3", text)
                                        background: Rectangle {
                                            radius: 6
                                            color: Theme.bgSurface
                                            border.color: Theme.softBorder
                                            border.width: 1
                                        }
                                    }
                                 }
                            }
                        }

                        // Intensity
                        RowLayout {
                            visible: Config.themeGradientEnabled
                            spacing: 10
                            Layout.fillWidth: true

                            Text { text: I18n.t("settings.appearancepage.intensity"); color: Theme.textSub; font.pixelSize: 12; Layout.preferredWidth: 100 ; font.family: Theme.fontUi }
                            Slider {
                                id: slider
                                Layout.fillWidth: true
                                from: 0.0; to: 2.0; stepSize: 0.05
                                value: Config.themeGradientIntensity
                                onMoved: Config.setProp("Theme.gradientIntensity", value)
                                background: Rectangle {
                                    x: slider.leftPadding
                                    y: slider.topPadding + slider.availableHeight / 2 - height / 2
                                    width: slider.availableWidth; height: 6; radius: 3
                                    color: Theme.bgSurface
                                    Rectangle {
                                        width: slider.visualPosition * parent.width
                                        height: parent.height; radius: 3
                                        color: Theme.accent
                                    }
                                }
                                handle: Rectangle {
                                    x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
                                    y: slider.topPadding + slider.availableHeight / 2 - height / 2
                                    implicitWidth: 14; implicitHeight: 14; radius: 7
                                    color: slider.pressed ? Theme.accentHover : Theme.text
                                    border.color: Theme.accent; border.width: 2
                                }
                            }
                            Text {
                                font.weight: Theme.fontWeightRegular
                                font.family: Theme.fontUi
                                text: Config.themeGradientIntensity.toFixed(2)
                                color: Theme.textSub; font.pixelSize: 11
                                Layout.preferredWidth: 34
                            }
                        }

                        // Apply to targets
                        RowLayout {
                            visible: Config.themeGradientEnabled
                            spacing: 10
                            Layout.fillWidth: true

                            Text { text: I18n.t("settings.appearancepage.apply_to"); color: Theme.textSub; font.pixelSize: 12; Layout.preferredWidth: 100 ; font.family: Theme.fontUi }

                            Rectangle {
                                width: 32; height: 32; radius: 8
                                color: Config.themeGradientEnabled ? (Config.themeGradientApplyBg ? Theme.accent : Theme.glassCard) : Theme.glassCard
                                border.color: Theme.softBorder; border.width: 1
                                Text {
                                    font.family: Theme.fontUi
                                    anchors.centerIn: parent
                                    text: "B"
                                    color: Config.themeGradientApplyBg ? Theme.textDark : Theme.textSub
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: { Config.setProp("Theme.gradientApplyBg", !Config.themeGradientApplyBg) }
                                }
                            }
                            Text { text: I18n.t("settings.appearancepage.color_background"); color: Theme.textSub; font.pixelSize: 11 ; font.family: Theme.fontUi }

                            Rectangle {
                                width: 32; height: 32; radius: 8
                                color: Config.themeGradientEnabled ? (Config.themeGradientApplySurf ? Theme.accent : Theme.glassCard) : Theme.glassCard
                                border.color: Theme.softBorder; border.width: 1
                                Text {
                                    font.family: Theme.fontUi
                                    anchors.centerIn: parent
                                    text: "S"
                                    color: Config.themeGradientApplySurf ? Theme.textDark : Theme.textSub
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: { Config.setProp("Theme.gradientApplySurf", !Config.themeGradientApplySurf) }
                                }
                            }
                            Text { text: I18n.t("settings.appearancepage.color_surface"); color: Theme.textSub; font.pixelSize: 11 ; font.family: Theme.fontUi }

                            Item { Layout.fillWidth: true }
                        }
                    }
                }
    }

    // --- Візуальні ефекти тем (вкладка 3) ---
    Component {
        id: effectsTabComp
        ColumnLayout {
            spacing: Theme.spaceLg

            SettingsSearchAnchor { settingId: "appearance.effects" }

            SettingsCard {
                title: I18n.t("settings.appearancepage.theme_visual_effects")
                listMode: true

                SettingsRow {
                    title: I18n.t("settings.appearancepage.theme_visual_effects")
                    subtitle: Theme.effectsEnabled
                        ? I18n.t("settings.appearancepage.active_profile_value", {
                            effect: Theme.effectTitle,
                            theme: Theme.activeThemeDisplayName
                        })
                        : I18n.t("settings.appearancepage.effects_disabled")
                    showDivider: Config.themeEffectsEnabled

                    SettingsSwitch {
                        checked: Config.themeEffectsEnabled
                        onToggled: function(v) { Config.setProp("Theme.effectsEnabled", v) }
                    }
                }

                SettingsRow {
                    visible: Config.themeEffectsEnabled
                    title: I18n.t("settings.appearancepage.auto_mode_bound_to_theme")
                    showDivider: true

                    SettingsSwitch {
                        checked: Config.themeEffectsAutoMode
                        onToggled: function(v) { Config.setProp("Theme.effectsAutoMode", v) }
                    }
                }

                SettingsRow {
                    visible: Config.themeEffectsEnabled
                    title: I18n.t("settings.appearancepage.low_performance_mode")
                    showDivider: true

                    SettingsSwitch {
                        checked: Config.themeEffectsPerformanceMode
                        onToggled: function(v) { Config.setProp("Theme.effectsPerformanceMode", v) }
                    }
                }

                SettingsRow {
                    visible: Config.themeEffectsEnabled
                    title: I18n.t("settings.appearancepage.intensity")
                    showDivider: true

                    SettingsSlider {
                        Layout.preferredWidth: 240
                        from: 0.2
                        to: 2.0
                        stepSize: 0.05
                        value: Config.themeEffectsIntensity
                        valueText: Math.round(Config.themeEffectsIntensity * 100) + "%"
                        onMoved: function(v) { Config.setProp("Theme.effectsIntensity", Number(v.toFixed(2))) }
                    }
                }

                SettingsRow {
                    visible: Config.themeEffectsEnabled
                    title: I18n.t("settings.appearancepage.speed")
                    showDivider: true

                    SettingsSlider {
                        Layout.preferredWidth: 240
                        from: 0.2
                        to: 2.5
                        stepSize: 0.1
                        value: Config.themeEffectsSpeed
                        valueText: Config.themeEffectsSpeed.toFixed(1) + "x"
                        onMoved: function(v) { Config.setProp("Theme.effectsSpeed", Number(v.toFixed(1))) }
                    }
                }

                SettingsRow {
                    visible: Config.themeEffectsEnabled
                    title: I18n.t("settings.appearancepage.particle_count")
                    showDivider: false

                    SettingsSlider {
                        Layout.preferredWidth: 240
                        from: 0
                        to: 50
                        stepSize: 1
                        value: Config.themeEffectsParticleCount
                        valueText: String(Theme.effectActiveParticleCount)
                        onMoved: function(v) { Config.setProp("Theme.effectsParticleCount", Math.round(v)) }
                    }
                }
            }

            SettingsCard {
                visible: Config.themeEffectsEnabled
                title: I18n.t("settings.appearancepage.intensity_preset")
                cardPadding: Theme.spaceMd
                contentSpacing: Theme.spaceSm

                // Intensity presets (Gentle / Festive / Maximum)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spaceSm

                    Text {
                        font.family: Theme.fontUi
                        text: I18n.t("settings.appearancepage.intensity_preset")
                        color: Theme.textSub
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 12
                    }

                    Repeater {
                        model: [
                            { key: "settings.appearancepage.intensity_gentle", val: 0.55 },
                            { key: "settings.appearancepage.intensity_festive", val: 1.0 },
                            { key: "settings.appearancepage.intensity_max", val: 1.55 }
                        ]
                        delegate: Rectangle {
                            id: effectPresetChip
                            required property var modelData
                            readonly property bool active: Math.abs(Config.themeEffectsIntensity - modelData.val) < 0.08
                            implicitHeight: 28
                            implicitWidth: presetLabel.implicitWidth + 18
                            radius: Theme.radiusSm
                            color: active
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                : (presetChipMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                            border.width: 1
                            border.color: active ? Theme.accent : Theme.softBorder

                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                id: presetLabel
                                anchors.centerIn: parent
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Theme.fontWeightMedium
                                color: effectPresetChip.active ? Theme.text : Theme.textSub
                                text: I18n.t(effectPresetChip.modelData.key)
                            }

                            MouseArea {
                                id: presetChipMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.setProp("Theme.effectsIntensity", effectPresetChip.modelData.val)
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }
            }
        }
    }

    // --- Вкладка 0: Бібліотека (Активна тема + плаский тулбар + редакційна сітка карток) ---
    Component {
        id: libraryTabComp
        ColumnLayout {
            id: libRoot
            spacing: 12

            readonly property var customThemesList: appearanceRoot.customPresetEntries()
            readonly property int customCount: customThemesList.length
            readonly property var filteredList: appearanceRoot.filteredPresetModel()
            readonly property string activeThemeLabel: {
                var name = appearanceRoot.currentPresetName()
                return name === "Custom" ? I18n.t("settings.appearancepage.custom_theme_name") : name
            }

            function _openInlineSave() {
                appearanceRoot.saveInlineOpen = true
                Qt.callLater(function() {
                    if (inlineThemeNameField) {
                        inlineThemeNameField.forceActiveFocus()
                        inlineThemeNameField.selectAll()
                    }
                })
            }

            function _commitInlineSave() {
                if (appearanceRoot._saveCustomThemeNamed(inlineThemeNameField.text)) {
                    inlineThemeNameField.text = ""
                    appearanceRoot.saveInlineOpen = false
                }
            }

            function _cancelInlineSave() {
                inlineThemeNameField.text = ""
                appearanceRoot.saveInlineOpen = false
            }

            // Якір для навігації з глобального пошуку налаштувань
            SettingsSearchAnchor { settingId: "appearance.presets" }

            // --- 1. Компактна смуга «Активна тема» ---
            Rectangle {
                id: activeThemeBar
                Layout.fillWidth: true
                Layout.preferredHeight: 68
                radius: 12
                color: Theme.glassCard
                border.width: 1
                border.color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.55)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 14

                    // Міні-свотч активної теми (56x38)
                    Rectangle {
                        id: activeSwatch
                        Layout.preferredWidth: 56
                        Layout.preferredHeight: 38
                        Layout.alignment: Qt.AlignVCenter
                        radius: 8
                        clip: true
                        color: Config.themeGradientEnabled ? "transparent" : Config.themeBackground
                        border.width: 1
                        border.color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.14)

                        // Живий градієнт, якщо градієнт увімкнено
                        Rectangle {
                            anchors.fill: parent
                            visible: Config.themeGradientEnabled === true
                            gradient: Gradient {
                                orientation: String(Config.themeGradientDirection || "horizontal") === "vertical" ? Gradient.Vertical : Gradient.Horizontal
                                GradientStop { position: 0.0; color: appearanceRoot._safeHex(Config.themeGradientColor1, "#11111b") }
                                GradientStop {
                                    position: 0.5
                                    color: Config.themeGradientColor3 && String(Config.themeGradientColor3).length > 0
                                        ? appearanceRoot._safeHex(Config.themeGradientColor3, "#313244")
                                        : Theme._mix(
                                            appearanceRoot._safeHex(Config.themeGradientColor1, "#11111b"),
                                            appearanceRoot._safeHex(Config.themeGradientColor2, "#313244"),
                                            0.5
                                        )
                                }
                                GradientStop { position: 1.0; color: appearanceRoot._safeHex(Config.themeGradientColor2, "#313244") }
                            }
                        }

                        // Тонка верхня капсула міні-бара
                        Rectangle {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.topMargin: 5
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            height: 5
                            radius: 2.5
                            color: Qt.rgba(
                                Qt.color(Config.themeSurface).r,
                                Qt.color(Config.themeSurface).g,
                                Qt.color(Config.themeSurface).b,
                                0.78
                            )
                        }

                        // Нижня поверхнева міні-картка з акцентною смужкою
                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            anchors.bottomMargin: 6
                            height: 16
                            radius: 4
                            color: Qt.rgba(
                                Qt.color(Config.themeSurface).r,
                                Qt.color(Config.themeSurface).g,
                                Qt.color(Config.themeSurface).b,
                                0.92
                            )

                            Rectangle {
                                anchors.left: parent.left
                                anchors.leftMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                width: 18
                                height: 5
                                radius: 2.5
                                color: Config.themeAccent
                            }

                            Rectangle {
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                width: 7
                                height: 7
                                radius: 3.5
                                color: Config.themeSecondaryAccent
                            }
                        }
                    }

                    // Назва активної теми + тип + 4 точки палітри
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 4

                        Text {
                            Layout.fillWidth: true
                            text: libRoot.activeThemeLabel
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Row {
                            spacing: 8

                            Text {
                                text: appearanceRoot.currentPresetTypeLabel()
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Theme.fontWeightRegular
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                                text: "·"
                                color: Theme.textMuted
                                opacity: 0.45
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Row {
                                spacing: 5
                                anchors.verticalCenter: parent.verticalCenter

                                Repeater {
                                    model: [
                                        Config.themeBackground,
                                        Config.themeSurface,
                                        Config.themeAccent,
                                        Config.themeSecondaryAccent
                                    ]
                                    delegate: Rectangle {
                                        width: 10
                                        height: 10
                                        radius: 5
                                        color: modelData
                                        border.width: 1
                                        border.color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.18)
                                    }
                                }
                            }
                        }
                    }

                    // Правий блок дій: звичайний стан (+ Зберегти / Скинути)
                    Row {
                        visible: !appearanceRoot.saveInlineOpen
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 8

                        Rectangle {
                            height: 30
                            width: saveBtnRow.implicitWidth + 20
                            radius: 8
                            color: saveOpenMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                                : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.03)
                            border.width: 1
                            border.color: saveOpenMa.containsMouse
                                ? Theme.glassBorderHover
                                : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.65)

                            Row {
                                id: saveBtnRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: "+"
                                    color: Theme.accent
                                    font.family: Theme.fontUi
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    text: I18n.t("settings.appearancepage.save_theme")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: saveOpenMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: libRoot._openInlineSave()
                            }
                        }

                        Rectangle {
                            height: 30
                            width: resetBtnText.implicitWidth + 20
                            radius: 8
                            color: resetLibMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.07)
                                : "transparent"
                            border.width: 1
                            border.color: resetLibMa.containsMouse
                                ? Theme.glassBorderHover
                                : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.55)

                            Text {
                                id: resetBtnText
                                anchors.centerIn: parent
                                text: I18n.t("settings.appearancepage.reset")
                                color: resetLibMa.containsMouse ? Theme.text : Theme.textSub
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Theme.fontWeightRegular
                            }

                            MouseArea {
                                id: resetLibMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.reset()
                            }
                        }
                    }

                    // Правий блок дій: інлайн-збереження власної теми
                    Row {
                        visible: appearanceRoot.saveInlineOpen
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 6

                        Rectangle {
                            width: 168
                            height: 30
                            radius: 8
                            color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05)
                            border.width: 1
                            border.color: inlineThemeNameField.activeFocus
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.7)
                                : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.65)

                            TextInput {
                                id: inlineThemeNameField
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.text
                                selectionColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                                selectedTextColor: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                clip: true
                                onAccepted: libRoot._commitInlineSave()
                                Keys.onEscapePressed: libRoot._cancelInlineSave()

                                Text {
                                    anchors.fill: parent
                                    verticalAlignment: Text.AlignVCenter
                                    text: I18n.t("settings.appearancepage.theme_name")
                                    color: Theme.textMuted
                                    font: inlineThemeNameField.font
                                    visible: !inlineThemeNameField.text && !inlineThemeNameField.activeFocus
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        Rectangle {
                            height: 30
                            width: saveConfirmLabel.implicitWidth + 18
                            radius: 8
                            readonly property bool canSave: inlineThemeNameField.text.trim().length > 0
                            opacity: canSave ? 1.0 : 0.45
                            color: saveConfirmMa.containsMouse && canSave
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                                : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                            border.width: 1
                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)

                            Text {
                                id: saveConfirmLabel
                                anchors.centerIn: parent
                                text: I18n.t("settings.appearancepage.save_theme")
                                color: Theme.accent
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: saveConfirmMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: parent.canSave ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    if (parent.canSave)
                                        libRoot._commitInlineSave()
                                }
                            }
                        }

                        Rectangle {
                            height: 30
                            width: cancelSaveLabel.implicitWidth + 16
                            radius: 8
                            color: cancelSaveMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.07)
                                : "transparent"

                            Text {
                                id: cancelSaveLabel
                                anchors.centerIn: parent
                                text: I18n.t("settings.appearancepage.cancel")
                                color: cancelSaveMa.containsMouse ? Theme.text : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: cancelSaveMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: libRoot._cancelInlineSave()
                            }
                        }
                    }
                }
            }

            // --- 2. Єдиний плаский тулбар (без зовнішньої рамки і дубля заголовка) ---
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                // Ліворуч: компактні фільтр-чіпи
                Row {
                    spacing: 4
                    Layout.alignment: Qt.AlignVCenter

                    Repeater {
                        model: [
                            { key: "all",      label: I18n.t("settings.appearancepage.tab_all"),    count: 0 },
                            { key: "normal",   label: I18n.t("settings.appearancepage.standard"),   count: 0 },
                            { key: "gradient", label: I18n.t("settings.appearancepage.gradient"),   count: 0 },
                            { key: "thematic", label: I18n.t("settings.appearancepage.thematic"),   count: 0 },
                            { key: "custom",   label: I18n.t("settings.appearancepage.tab_custom"), count: libRoot.customCount }
                        ]
                        delegate: Rectangle {
                            readonly property bool active: appearanceRoot.presetType === modelData.key
                            readonly property bool showCount: modelData.key === "custom" && modelData.count > 0
                            height: 30
                            width: chipRow.implicitWidth + 18
                            radius: 8
                            color: active
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15)
                                : (chipMa.containsMouse
                                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06)
                                    : "transparent")
                            border.width: 1
                            border.color: active
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                                : "transparent"

                            Row {
                                id: chipRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: modelData.label
                                    color: active ? Theme.accent : (chipMa.containsMouse ? Theme.text : Theme.textSub)
                                    font.family: Theme.fontUi
                                    font.pixelSize: 12
                                    font.weight: active ? Font.Medium : Theme.fontWeightRegular
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Text {
                                    visible: showCount
                                    text: String(modelData.count)
                                    color: active ? Theme.accent : Theme.textMuted
                                    opacity: active ? 0.85 : 0.75
                                    font.family: Theme.fontUi
                                    font.pixelSize: 11
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: chipMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    appearanceRoot.presetType = modelData.key
                                    if (presetGrid)
                                        presetGrid.contentY = 0
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                // Праворуч: іконковий перемикач відтінку (усі / темні / світлі)
                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    height: 32
                    width: toneRow.implicitWidth + 6
                    radius: 8
                    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.04)
                    border.width: 1
                    border.color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.45)

                    Row {
                        id: toneRow
                        anchors.centerIn: parent
                        spacing: 2

                        Repeater {
                            model: [
                                { key: "all",   icon: "󰔎", tip: I18n.t("settings.appearancepage.tone_all") },
                                { key: "dark",  icon: "󰖔", tip: I18n.t("settings.appearancepage.tone_dark") },
                                { key: "light", icon: "󰖙", tip: I18n.t("settings.appearancepage.tone_light") }
                            ]
                            delegate: Rectangle {
                                readonly property bool active: appearanceRoot.presetTone === modelData.key
                                width: 26
                                height: 24
                                radius: 6
                                color: active
                                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                    : (toneMa.containsMouse
                                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06)
                                        : "transparent")

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.icon
                                    color: active ? Theme.accent : (toneMa.containsMouse ? Theme.text : Theme.textMuted)
                                    font.family: Theme.fontMono
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: toneMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        appearanceRoot.presetTone = modelData.key
                                        if (presetGrid)
                                            presetGrid.contentY = 0
                                    }
                                }

                                ToolTip.visible: toneMa.containsMouse
                                ToolTip.delay: 450
                                ToolTip.text: modelData.tip
                            }
                        }
                    }
                }

                // Праворуч: тихе компактне поле пошуку (196x32)
                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 196
                    Layout.preferredHeight: 32
                    radius: 8
                    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05)
                    border.width: 1
                    border.color: libSearchInput.activeFocus
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.65)
                        : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 8
                        spacing: 6

                        Text {
                            text: "󰍉"
                            color: libSearchInput.activeFocus ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                            Layout.alignment: Qt.AlignVCenter
                        }

                        TextInput {
                            id: libSearchInput
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            verticalAlignment: TextInput.AlignVCenter
                            text: appearanceRoot.presetSearch
                            onTextEdited: {
                                appearanceRoot.presetSearch = text
                                if (presetGrid)
                                    presetGrid.contentY = 0
                            }
                            color: Theme.text
                            selectionColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                            selectedTextColor: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            clip: true

                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                text: I18n.t("studiosearchfield.search_by_name")
                                color: Theme.textMuted
                                font: libSearchInput.font
                                visible: !libSearchInput.text
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            visible: appearanceRoot.presetSearch.length > 0
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignVCenter
                            radius: 9
                            color: clearSearchMa.containsMouse
                                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.12)
                                : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "✕"
                                color: clearSearchMa.containsMouse ? Theme.text : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: 10
                            }

                            MouseArea {
                                id: clearSearchMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    appearanceRoot.presetSearch = ""
                                    libSearchInput.text = ""
                                    if (presetGrid)
                                        presetGrid.contentY = 0
                                }
                            }
                        }
                    }
                }
            }

            // --- 3. Сітка прев'ю-карток (3 колонки, рівно від краю до краю) ---
            Item {
                id: gridHost
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                readonly property int gridGap: 12
                readonly property int colCount: width >= 520 ? 3 : 2

                GridView {
                    id: presetGrid
                    visible: libRoot.filteredList.length > 0
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    width: parent.width + gridHost.gridGap
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    bottomMargin: 18
                    cacheBuffer: 420

                    cellWidth: Math.floor((gridHost.width + gridHost.gridGap) / gridHost.colCount)
                    cellHeight: 136

                    model: libRoot.filteredList
                    delegate: presetCardDelegate

                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        rightPadding: gridHost.gridGap + 2
                        contentItem: Rectangle {
                            implicitWidth: 4
                            radius: 2
                            color: Theme.textMuted
                            opacity: 0.35
                        }
                    }
                }

                // Спокійний порожній стан для «Мої»
                Row {
                    visible: libRoot.filteredList.length === 0
                        && appearanceRoot.presetType === "custom"
                        && appearanceRoot.presetSearch.trim() === ""
                        && appearanceRoot.presetTone === "all"
                    anchors.centerIn: parent
                    spacing: 12

                    Text {
                        text: I18n.t("settings.appearancepage.no_custom_themes")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Rectangle {
                        height: 30
                        width: emptySaveLbl.implicitWidth + 20
                        radius: 8
                        anchors.verticalCenter: parent.verticalCenter
                        color: emptySaveMa.containsMouse
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.2)
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                        border.width: 1
                        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.38)

                        Text {
                            id: emptySaveLbl
                            anchors.centerIn: parent
                            text: I18n.t("settings.appearancepage.save_current_theme")
                            color: Theme.accent
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: emptySaveMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: libRoot._openInlineSave()
                        }
                    }
                }

                // Порожній стан пошуку / фільтра
                Text {
                    visible: libRoot.filteredList.length === 0
                        && !(appearanceRoot.presetType === "custom"
                             && appearanceRoot.presetSearch.trim() === ""
                             && appearanceRoot.presetTone === "all")
                    anchors.centerIn: parent
                    text: I18n.t("wallpaperpicker.nothing_found")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                }
            }
        }
    }

    // --- Редакційна міні-картка теми (без «світлофорів» та смуг коду, 0 таймерів) ---
    Component {
        id: presetCardDelegate
        Item {
            id: presetCell
            required property var modelData
            width: GridView.view ? GridView.view.cellWidth : 210
            height: GridView.view ? GridView.view.cellHeight : 136

            readonly property bool isActive: appearanceRoot._presetActive(modelData)
            readonly property bool isCustom: modelData && modelData.isCustom === true
            readonly property bool hovered: presetMa.containsMouse || (isCustom && delMa.containsMouse)

            readonly property color bgCol: appearanceRoot._safeHex(modelData.bg, "#11111b")
            readonly property color surfCol: appearanceRoot._safeHex(modelData.surf, "#313244")
            readonly property color accCol: appearanceRoot._safeHex(modelData.acc, "#89b4fa")
            readonly property color acc2Col: appearanceRoot._presetColor(modelData.acc2, "#cba6f7")
            readonly property color textCol: appearanceRoot._presetColor(modelData.text, "#cdd6f4")
            readonly property color borderCol: appearanceRoot._presetColor(modelData.border, "#45475a")

            Rectangle {
                id: presetCard
                anchors.top: parent.top
                anchors.left: parent.left
                width: parent.width - 12
                height: parent.height - 12
                radius: 12
                color: presetCell.hovered
                    ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05)
                    : Theme.glassCard
                border.width: presetCell.isActive ? 2 : 1
                border.color: presetCell.isActive
                    ? Theme.accent
                    : (presetCell.hovered
                        ? Theme.glassBorderHover
                        : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.52))

                MouseArea {
                    id: presetMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (presetCell.isCustom)
                            appearanceRoot._applyCustomTheme(modelData.name)
                        else
                            appearanceRoot._applyPreset(modelData)
                    }
                }

                // Прев'ю-полотно міні-оболонки (~84px)
                Rectangle {
                    id: previewBox
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.topMargin: 4
                    anchors.leftMargin: 4
                    anchors.rightMargin: 4
                    height: 84
                    radius: 8
                    clip: true
                    color: modelData.gradEnabled === true ? "transparent" : presetCell.bgCol

                    // Живий градієнт для градієнтних та кастомних тем із градієнтом
                    Rectangle {
                        anchors.fill: parent
                        visible: modelData.gradEnabled === true
                        gradient: Gradient {
                            orientation: (modelData.gradDir === "vertical") ? Gradient.Vertical : Gradient.Horizontal
                            GradientStop { position: 0.0; color: appearanceRoot._safeHex(modelData.gradC1, presetCell.bgCol) }
                            GradientStop {
                                position: 0.5
                                color: modelData.gradC3 && String(modelData.gradC3).length > 0
                                    ? appearanceRoot._safeHex(modelData.gradC3, presetCell.surfCol)
                                    : Theme._mix(
                                        appearanceRoot._safeHex(modelData.gradC1, presetCell.bgCol),
                                        appearanceRoot._safeHex(modelData.gradC2, presetCell.surfCol),
                                        0.5
                                    )
                            }
                            GradientStop { position: 1.0; color: appearanceRoot._safeHex(modelData.gradC2, presetCell.surfCol) }
                        }
                    }

                    // Тонка напівпрозора верхня капсула бара (8px)
                    Rectangle {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.topMargin: 7
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        height: 8
                        radius: 4
                        color: Qt.rgba(presetCell.surfCol.r, presetCell.surfCol.g, presetCell.surfCol.b, 0.72)

                        Rectangle {
                            anchors.left: parent.left
                            anchors.leftMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 4
                            height: 4
                            radius: 2
                            color: presetCell.accCol
                        }

                        Rectangle {
                            anchors.right: parent.right
                            anchors.rightMargin: 5
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 3
                            radius: 1.5
                            color: Qt.rgba(presetCell.textCol.r, presetCell.textCol.g, presetCell.textCol.b, 0.35)
                        }
                    }

                    // Центральна міні-картка поверхні: типографіка Aa + акцентна пілюля
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        y: 21
                        height: 38
                        radius: 6
                        color: Qt.rgba(presetCell.surfCol.r, presetCell.surfCol.g, presetCell.surfCol.b, 0.90)
                        border.width: 1
                        border.color: Qt.rgba(presetCell.borderCol.r, presetCell.borderCol.g, presetCell.borderCol.b, 0.65)

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Aa"
                            color: presetCell.textCol
                            font.family: Theme.fontUi
                            font.pixelSize: 16
                            font.weight: Font.DemiBold
                        }

                        Rectangle {
                            anchors.right: parent.right
                            anchors.rightMargin: 9
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            height: 10
                            radius: 5
                            color: presetCell.accCol
                        }
                    }

                    // 4 круглі 10px точки палітри в правому нижньому куті
                    Row {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.rightMargin: 8
                        anchors.bottomMargin: 6
                        spacing: 4

                        Repeater {
                            model: [
                                presetCell.bgCol,
                                presetCell.surfCol,
                                presetCell.accCol,
                                presetCell.acc2Col
                            ]
                            delegate: Rectangle {
                                width: 10
                                height: 10
                                radius: 5
                                color: modelData
                                border.width: 1
                                border.color: Qt.rgba(presetCell.textCol.r, presetCell.textCol.g, presetCell.textCol.b, 0.24)
                            }
                        }
                    }

                    // Внутрішній контур прев'ю (для чіткої межі на дуже світлих/темних темах)
                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(presetCell.textCol.r, presetCell.textCol.g, presetCell.textCol.b, 0.09)
                    }

                    // Маленька кругла галочка активної теми у правому верхньому куті
                    Rectangle {
                        visible: presetCell.isActive
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 6
                        anchors.rightMargin: 6
                        width: 18
                        height: 18
                        radius: 9
                        color: Theme.accent

                        Text {
                            anchors.centerIn: parent
                            text: "󰄬"
                            color: Theme._contrastText(Theme.accent)
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }
                    }
                }

                // Футер картки (~32px): назва теми + тихе видалення на hover для «Мої»
                RowLayout {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 10
                    anchors.rightMargin: 8
                    height: 32
                    spacing: 6

                    Text {
                        Layout.fillWidth: true
                        text: modelData.name
                        color: presetCell.isActive ? Theme.accent : Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                        Layout.alignment: Qt.AlignVCenter
                    }

                    Rectangle {
                        visible: presetCell.isCustom
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        Layout.alignment: Qt.AlignVCenter
                        radius: 6
                        z: 2
                        opacity: presetCell.hovered ? 1.0 : 0.0
                        color: delMa.containsMouse
                            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                            : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "󰆴"
                            color: delMa.containsMouse ? Theme.accentRed : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                        }

                        MouseArea {
                            id: delMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (presetCell.isCustom)
                                    appearanceRoot._deleteCustomTheme(modelData.name)
                            }
                        }
                    }
                }
            }
        }
    }

    // --- Вбудований color picker (без сторонніх залежностей) ---
    ColorPickerPopup {
        id: colorPicker
    }
}
