.pragma library
.import "../translations/I18nCore.js" as I18nCore

function _error(key, params) {
    return {
        ok: false,
        error: I18nCore.t(key, params || ({})),
        errorKey: key || "",
        errorParams: params || ({})
    }
}

// ============================================================================
// KeyboardLayoutLogic — чисті хелпери для KeyboardLayout / KeyboardPage.
//
// Немає QML-об'єктів, процесів чи звернень до системи: лише парсинг
// системного списку XKB, валідація розкладок, розбір комбінацій клавіш,
// перевірка конфліктів із біндами Hyprland та форматування підписів.
// ============================================================================

var MAX_LAYOUTS = 4

var POPULAR_CODES = ["us", "ua", "ru", "gb", "de", "fr", "pl", "es"]

var POPULAR_META = {
    us: { name: "English (US)",                labelKey: "keyboard.keyboardlayoutlogic.english_us" },
    ua: { name: "Ukrainian",                   labelKey: "keyboard.keyboardlayoutlogic.ukrainian" },
    ru: { name: "Russian",                     labelKey: "keyboard.keyboardlayoutlogic.russian" },
    gb: { name: "English (UK)",                labelKey: "keyboard.keyboardlayoutlogic.english_uk" },
    de: { name: "German",                      labelKey: "keyboard.keyboardlayoutlogic.german" },
    fr: { name: "French",                      labelKey: "keyboard.keyboardlayoutlogic.french" },
    pl: { name: "Polish",                      labelKey: "keyboard.keyboardlayoutlogic.polish" },
    es: { name: "Spanish",                     labelKey: "keyboard.keyboardlayoutlogic.spanish" }
}

var DISPLAY_CODES = {
    us: "EN",
    gb: "GB",
    ua: "UA",
    ru: "RU",
    de: "DE",
    fr: "FR",
    pl: "PL",
    es: "ES"
}

// Порядок модифікаторів у канонічному записі комбінації.
var MOD_ORDER = ["SUPER", "CTRL", "ALT", "SHIFT"]

var MOD_LABELS = {
    SUPER: "Super",
    CTRL: "Ctrl",
    ALT: "Alt",
    SHIFT: "Shift"
}

// Маска модифікаторів Hyprland (гілка v0.57.x).
var MOD_MASKS = {
    SHIFT: 1,
    CTRL: 4,
    ALT: 8,
    SUPER: 64
}

var PRESETS = [
    {
        key: "alt_shift",
        label: "Alt + Shift",
        combo: "ALT + SHIFT",
        descriptionKey: "keyboard.keyboardlayoutlogic.classic_two_modifier_switching",
        xkbOption: "grp:alt_shift_toggle"
    },
    {
        key: "super_space",
        label: "Super + Space",
        combo: "SUPER + SPACE",
        descriptionKey: "keyboard.keyboardlayoutlogic.like_macos_and_most_wayland_shells",
        xkbOption: "grp:win_space_toggle"
    },
    {
        key: "ctrl_shift",
        label: "Ctrl + Shift",
        combo: "CTRL + SHIFT",
        descriptionKey: "keyboard.keyboardlayoutlogic.switch_with_left_ctrl_shift",
        xkbOption: "grp:ctrl_shift_toggle"
    },
    {
        key: "caps_lock",
        label: "Caps Lock",
        combo: "CAPS_LOCK",
        descriptionKey: "keyboard.keyboardlayoutlogic.caps_lock_switches_language_instead_of_case",
        xkbOption: "grp:caps_toggle"
    }
]

// Комбінації, які XKB уміє обробляти самостійно (без бінда Hyprland).
var COMBO_XKB_OPTIONS = {
    "ALT + SHIFT":     "grp:alt_shift_toggle",
    "SUPER + SPACE":   "grp:win_space_toggle",
    "CTRL + SHIFT":    "grp:ctrl_shift_toggle",
    "CAPS_LOCK":       "grp:caps_toggle",
    "ALT + SPACE":     "grp:alt_space_toggle",
    "CTRL + SPACE":    "grp:ctrl_space_toggle",
    "SHIFT + CAPS_LOCK": "grp:shift_caps_toggle",
    "ALT + CAPS_LOCK": "grp:alt_caps_toggle"
}

var KEY_ALIASES = {
    SPACEBAR: "SPACE",
    ENTER: "RETURN",
    ESC: "ESCAPE",
    CAPSLOCK: "CAPS_LOCK",
    PAGEUP: "PAGE_UP",
    PAGEDOWN: "PAGE_DOWN",
    BACK_SPACE: "BACKSPACE",
    DEL: "DELETE",
    INS: "INSERT",
    ARROWUP: "UP",
    ARROWDOWN: "DOWN",
    ARROWLEFT: "LEFT",
    ARROWRIGHT: "RIGHT"
}

var KEY_LABELS = {
    SPACE: "Space",
    TAB: "Tab",
    RETURN: "Enter",
    ESCAPE: "Esc",
    BACKSPACE: "Backspace",
    DELETE: "Delete",
    INSERT: "Insert",
    HOME: "Home",
    END: "End",
    PAGE_UP: "Page Up",
    PAGE_DOWN: "Page Down",
    LEFT: "←",
    RIGHT: "→",
    UP: "↑",
    DOWN: "↓",
    CAPS_LOCK: "Caps Lock",
    PRINT: "Print Screen",
    PAUSE: "Pause",
    MENU: "Menu"
}

var SPECIAL_KEYS = [
    "SPACE", "TAB", "RETURN", "ESCAPE", "BACKSPACE", "DELETE", "INSERT",
    "HOME", "END", "PAGE_UP", "PAGE_DOWN", "LEFT", "RIGHT", "UP", "DOWN",
    "CAPS_LOCK", "PRINT", "PAUSE", "MENU"
]

function displayCode(code) {
    var c = String(code === undefined || code === null ? "" : code).toLowerCase()
    if (DISPLAY_CODES[c] !== undefined)
        return DISPLAY_CODES[c]
    if (c.length === 0)
        return "--"
    return c.substring(0, 3).toUpperCase()
}

function normalizeLayoutCode(code) {
    var c = String(code === undefined || code === null ? "" : code).trim().toLowerCase()
    if (!/^[a-z0-9_+-]{1,20}$/.test(c))
        return ""
    return c
}

function popularEntry(code) {
    var meta = POPULAR_META[code]
    if (!meta)
        return null
    return {
        code: code,
        name: meta.name,
        label: I18nCore.t(meta.labelKey),
        display: displayCode(code),
        popular: true
    }
}

function presetDescription(preset) {
    if (!preset || !preset.descriptionKey)
        return ""
    return I18nCore.t(preset.descriptionKey)
}

function fallbackCatalog() {
    var out = []
    for (var i = 0; i < POPULAR_CODES.length; ++i) {
        var e = popularEntry(POPULAR_CODES[i])
        if (e)
            out.push(e)
    }
    return out
}

// Парсер /usr/share/X11/xkb/rules/evdev.lst (секція "! layout").
function parseEvdevLayouts(raw) {
    var lines = String(raw === undefined || raw === null ? "" : raw).split("\n")
    var inLayout = false
    var seen = ({})
    var out = []
    for (var i = 0; i < lines.length; ++i) {
        var trimmed = lines[i].trim()
        if (trimmed.indexOf("!") === 0) {
            if (trimmed.indexOf("! layout") === 0) {
                inLayout = true
                continue
            }
            if (inLayout)
                break
            continue
        }
        if (!inLayout || trimmed.length === 0)
            continue
        var m = /^([a-z0-9_+-]+)\s+(.+)$/.exec(trimmed)
        if (!m)
            continue
        var code = m[1].toLowerCase()
        if (seen[code])
            continue
        seen[code] = true
        out.push({ code: code, name: m[2].trim() })
    }
    return out
}

function buildCatalog(parsedList) {
    var systemMap = ({})
    var source = Array.isArray(parsedList) ? parsedList : []
    for (var i = 0; i < source.length; ++i) {
        var item = source[i]
        if (!item)
            continue
        var code = normalizeLayoutCode(item.code)
        if (code === "" || systemMap[code] !== undefined)
            continue
        systemMap[code] = String(item.name || code)
    }

    var result = []
    var added = ({})

    // Популярні — першими, у фіксованому порядку, з українськими підписами.
    for (var p = 0; p < POPULAR_CODES.length; ++p) {
        var pc = POPULAR_CODES[p]
        var pop = popularEntry(pc)
        if (pop) {
            result.push(pop)
            added[pc] = true
        }
    }

    // Решта системних XKB-розкладок — за алфавітом.
    var extra = []
    for (var code2 in systemMap) {
        if (!Object.prototype.hasOwnProperty.call(systemMap, code2))
            continue
        if (added[code2])
            continue
        var name = systemMap[code2]
        extra.push({
            code: code2,
            name: name,
            label: name,
            display: displayCode(code2),
            popular: false
        })
    }
    extra.sort(function(a, b) {
        return String(a.label).localeCompare(String(b.label))
    })
    for (var e = 0; e < extra.length; ++e)
        result.push(extra[e])

    return result
}

function buildMap(catalog) {
    var map = ({})
    var list = Array.isArray(catalog) ? catalog : []
    for (var i = 0; i < list.length; ++i) {
        if (list[i] && list[i].code)
            map[list[i].code] = list[i]
    }
    return map
}

function layoutInfo(catalogMap, code) {
    var c = normalizeLayoutCode(code)
    if (c !== "" && catalogMap && catalogMap[c])
        return catalogMap[c]
    var pop = popularEntry(c)
    if (pop)
        return pop
    return {
        code: c,
        name: c.toUpperCase(),
        label: c.toUpperCase(),
        display: displayCode(c),
        popular: false
    }
}

function isKnownLayout(code, catalogMap) {
    var c = normalizeLayoutCode(code)
    if (c === "")
        return false
    if (catalogMap && catalogMap[c])
        return true
    return POPULAR_META[c] !== undefined
}

function validateLayouts(codes, catalogMap) {
    if (!Array.isArray(codes)) {
        var e0 = _error("keyboard.keyboardlayoutlogic.layout_list_is_empty")
        e0.layouts = []
        return e0
    }
    if (codes.length === 0) {
        var e1 = _error("keyboard.keyboardlayoutlogic.at_least_one_layout_must_be_enabled")
        e1.layouts = []
        return e1
    }
    if (codes.length > MAX_LAYOUTS) {
        var e2 = _error("keyboard.keyboardlayoutlogic.too_many_layouts", { max: MAX_LAYOUTS })
        e2.layouts = []
        return e2
    }

    var out = []
    var seen = ({})
    for (var i = 0; i < codes.length; ++i) {
        var c = normalizeLayoutCode(codes[i])
        if (c === "") {
            var e3 = _error("keyboard.keyboardlayoutlogic.invalid_layout_code_value", { code: String(codes[i]) })
            e3.layouts = []
            return e3
        }
        if (seen[c]) {
            var e4 = _error("keyboard.keyboardlayoutlogic.duplicate_layout", { code: c.toUpperCase() })
            e4.layouts = []
            return e4
        }
        if (!isKnownLayout(c, catalogMap)) {
            var e5 = _error("keyboard.keyboardlayoutlogic.unknown_layout", { code: c })
            e5.layouts = []
            return e5
        }
        seen[c] = true
        out.push(c)
    }
    return { ok: true, layouts: out, error: "", errorKey: "", errorParams: ({}) }
}

function filterCatalog(catalog, selectedCodes, query) {
    var list = Array.isArray(catalog) ? catalog : []
    var selected = Array.isArray(selectedCodes) ? selectedCodes : []
    var q = String(query === undefined || query === null ? "" : query).trim().toLowerCase()
    var tokens = q.length > 0 ? q.split(/\s+/) : []
    var out = []
    for (var i = 0; i < list.length; ++i) {
        var item = list[i]
        if (!item || selected.indexOf(item.code) >= 0)
            continue
        var hay = (String(item.code) + " " + String(item.name) + " "
            + String(item.label) + " " + String(item.display)).toLowerCase()
        var ok = true
        for (var t = 0; t < tokens.length; ++t) {
            if (hay.indexOf(tokens[t]) < 0) {
                ok = false
                break
            }
        }
        if (ok)
            out.push(item)
    }
    return out
}

function normalizeKeyName(raw) {
    var k = String(raw === undefined || raw === null ? "" : raw).trim().toUpperCase()
    k = k.replace(/_/g, "_")
    if (KEY_ALIASES[k] !== undefined)
        k = KEY_ALIASES[k]
    if (/^[A-Z0-9]$/.test(k))
        return k
    if (/^F([1-9]|1[0-2])$/.test(k))
        return k
    if (SPECIAL_KEYS.indexOf(k) >= 0)
        return k
    return ""
}

function keyDisplayName(key) {
    if (KEY_LABELS[key] !== undefined)
        return KEY_LABELS[key]
    return String(key || "")
}

function normalizeModifier(raw) {
    var m = String(raw === undefined || raw === null ? "" : raw).trim().toUpperCase()
    if (m === "WIN" || m === "META" || m === "SUPER" || m === "MOD4")
        return "SUPER"
    if (m === "CTRL" || m === "CONTROL" || m === "STRG")
        return "CTRL"
    if (m === "ALT" || m === "OPTION")
        return "ALT"
    if (m === "SHIFT")
        return "SHIFT"
    return ""
}

function normalizeKeyCompare(raw) {
    return String(raw === undefined || raw === null ? "" : raw)
        .trim().toUpperCase().replace(/[_\-\s]/g, "")
}

function parseCombo(raw) {
    var s = String(raw === undefined || raw === null ? "" : raw).trim()
    if (s === "") {
        var pe0 = _error("keyboard.keyboardlayoutlogic.shortcut_is_not_set")
        pe0.canonical = ""
        pe0.display = ""
        return pe0
    }
    var tokens = s.split(/\s*\+\s*/)
    if (tokens.length === 0) {
        var pe1 = _error("keyboard.keyboardlayoutlogic.empty_shortcut")
        pe1.canonical = ""
        pe1.display = ""
        return pe1
    }

    var keyRaw = tokens[tokens.length - 1]
    var key = normalizeKeyName(keyRaw)
    if (key === "") {
        var pe2 = _error("keyboard.keyboardlayoutlogic.unsupported_key", { key: keyRaw })
        pe2.canonical = ""
        pe2.display = ""
        return pe2
    }

    var mods = []
    for (var i = 0; i < tokens.length - 1; ++i) {
        var mod = normalizeModifier(tokens[i])
        if (mod === "") {
            var pe3 = _error("keyboard.keyboardlayoutlogic.unknown_modifier_value", { modifier: tokens[i] })
            pe3.canonical = ""
            pe3.display = ""
            return pe3
        }
        if (mods.indexOf(mod) < 0)
            mods.push(mod)
    }
    // Канонічний порядок модифікаторів.
    var ordered = []
    for (var o = 0; o < MOD_ORDER.length; ++o) {
        if (mods.indexOf(MOD_ORDER[o]) >= 0)
            ordered.push(MOD_ORDER[o])
    }
    var canonicalParts = ordered.slice()
    canonicalParts.push(key)
    var canonical = canonicalParts.join(" + ")

    var displayParts = []
    for (var d = 0; d < ordered.length; ++d)
        displayParts.push(MOD_LABELS[ordered[d]] || ordered[d])
    displayParts.push(keyDisplayName(key))
    var display = displayParts.join(" + ")

    var modmask = 0
    for (var m = 0; m < ordered.length; ++m)
        modmask += (MOD_MASKS[ordered[m]] || 0)

    return {
        ok: true,
        error: "",
        errorKey: "",
        errorParams: ({}),
        mods: ordered,
        key: key,
        canonical: canonical,
        display: display,
        modmask: modmask,
        conflict: { modmask: modmask, key: key }
    }
}

function comboFromParts(mods, keyName) {
    var parts = []
    var list = Array.isArray(mods) ? mods : []
    for (var i = 0; i < list.length; ++i)
        parts.push(String(list[i]))
    parts.push(String(keyName || ""))
    return parseCombo(parts.join(" + "))
}

function presetFor(key) {
    for (var i = 0; i < PRESETS.length; ++i) {
        if (PRESETS[i].key === key)
            return PRESETS[i]
    }
    return null
}

// Повертає уніфікований опис гарячої клавіші:
// { ok, mode, display, canonical, xkbOption, bindCombo, method, conflict, customShortcut }
function resolveHotkey(hotkey, customShortcut) {
    var mode = String(hotkey === undefined || hotkey === null ? "alt_shift" : hotkey)
    var preset = presetFor(mode)
    if (preset) {
        var cp = parseCombo(preset.combo)
        return {
            ok: true,
            error: "",
            mode: preset.key,
            display: preset.label,
            description: presetDescription(preset),
            canonical: preset.combo,
            xkbOption: preset.xkbOption,
            bindCombo: "",
            method: "xkb",
            conflict: cp.ok ? cp.conflict : null,
            customShortcut: ""
        }
    }
    if (mode !== "custom") {
        var re0 = _error("keyboard.keyboardlayoutlogic.unknown_hotkey_option")
        re0.method = ""
        return re0
    }

    var parsed = parseCombo(customShortcut)
    if (!parsed.ok) {
        var re1 = _error(parsed.errorKey || "keyboard.keyboardlayoutlogic.shortcut_is_not_set",
                         parsed.errorParams || ({}))
        re1.error = parsed.error
        re1.method = ""
        return re1
    }

    var hasModifier = parsed.mods.length > 0
    var isCapsOnly = parsed.key === "CAPS_LOCK" && parsed.mods.length === 0
    if (!hasModifier && !isCapsOnly) {
        var re2 = _error("keyboard.keyboardlayoutlogic.a_custom_shortcut_requires_a_modifier_ctrl_a")
        re2.method = ""
        return re2
    }

    var xkb = COMBO_XKB_OPTIONS[parsed.canonical]
    if (xkb !== undefined) {
        return {
            ok: true,
            error: "",
            errorKey: "",
            errorParams: ({}),
            mode: "custom",
            display: parsed.display,
            description: I18nCore.t("keyboard.keyboardlayoutlogic.xkb_switching"),
            canonical: parsed.canonical,
            xkbOption: xkb,
            bindCombo: "",
            method: "xkb",
            conflict: parsed.conflict,
            customShortcut: parsed.canonical
        }
    }

    // Довільна комбінація — безпечний динамічний бінд Hyprland із перевіркою конфліктів.
    return {
        ok: true,
        error: "",
        errorKey: "",
        errorParams: ({}),
        mode: "custom",
        display: parsed.display,
        description: I18nCore.t("keyboard.keyboardlayoutlogic.custom_hyprland_bind_quickshellua"),
        canonical: parsed.canonical,
        xkbOption: "",
        bindCombo: parsed.canonical,
        method: "hyprland",
        conflict: parsed.conflict,
        customShortcut: parsed.canonical
    }
}

function findBindConflict(resolved, binds, managedDesc) {
    if (!resolved || !resolved.ok || !resolved.conflict)
        return null
    var wantKey = normalizeKeyCompare(resolved.conflict.key)
    var wantMask = Number(resolved.conflict.modmask) || 0
    var list = Array.isArray(binds) ? binds : []
    for (var i = 0; i < list.length; ++i) {
        var b = list[i]
        if (!b)
            continue
        var desc = String(b.description || "")
        if (managedDesc && desc === managedDesc)
            continue
        var bk = String(b.key || "")
        if (bk.indexOf("mouse:") === 0)
            continue
        if (normalizeKeyCompare(bk) !== wantKey)
            continue
        if ((Number(b.modmask) || 0) !== wantMask)
            continue
        return {
            key: bk,
            modmask: Number(b.modmask) || 0,
            dispatcher: String(b.dispatcher || ""),
            arg: String(b.arg || ""),
            description: desc
        }
    }
    return null
}

function hasManagedBind(combo, binds, managedDesc) {
    var parsed = parseCombo(combo)
    if (!parsed.ok)
        return false
    var wantKey = normalizeKeyCompare(parsed.key)
    var wantMask = Number(parsed.modmask) || 0
    var list = Array.isArray(binds) ? binds : []
    for (var i = 0; i < list.length; ++i) {
        var b = list[i]
        if (!b)
            continue
        if (String(b.description || "") !== managedDesc)
            continue
        var bk = String(b.key || "")
        if (bk.indexOf("mouse:") === 0)
            continue
        if (normalizeKeyCompare(bk) !== wantKey)
            continue
        if ((Number(b.modmask) || 0) !== wantMask)
            continue
        return true
    }
    return false
}

function conflictLabel(conflict) {
    if (!conflict)
        return ""
    var parts = []
    var mask = Number(conflict.modmask) || 0
    if (mask & 64) parts.push("Super")
    if (mask & 4) parts.push("Ctrl")
    if (mask & 8) parts.push("Alt")
    if (mask & 1) parts.push("Shift")
    parts.push(keyDisplayName(normalizeKeyName(conflict.key) || String(conflict.key).toUpperCase()))
    return parts.join(" + ")
}
