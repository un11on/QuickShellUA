.pragma library

// ============================================================================
// Command Palette data + pure helpers.
//
// This file contains no QML objects and no system access. It only describes
// the safe action catalog, the settings routes and the search/command parsing
// rules. Every action is executed by CommandPalette.qml through an existing
// owner (TopBar, ControlCenter, WifiMenu, BluetoothMenu, AudioControlPopup,
// DashboardMenu, WallpaperPicker, WorkspaceOverview, WidgetManager).
// ============================================================================

var CATEGORIES = [
    { key: "all",       label: "Усі",          short: "Усі" },
    { key: "apps",      label: "Застосунки",   short: "Apps" },
    { key: "actions",   label: "Дії",          short: "Дії" },
    { key: "settings",  label: "Налаштування", short: "Налашт." },
    { key: "windows",   label: "Вікна",        short: "Вікна" },
    { key: "workspaces", label: "Столи",       short: "Столи" },
    { key: "widgets",   label: "Віджети",      short: "Віджети" }
]

var SETTINGS_PAGES = [
    { page: "overview",   title: "Огляд",           subtitle: "Загальний стан оболонки",                 icon: "󰕮", keywords: "overview огляд головна main" },
    { page: "monitoring", title: "Моніторинг",      subtitle: "CPU, RAM, GPU, процеси, диски та мережа", icon: "󰐰", keywords: "monitoring моніторинг система system monitor cpu ram gpu процеси диски мережа температура" },
    { page: "appearance", title: "Вигляд і тема",   subtitle: "Кольори, градієнти та ефекти",            icon: "󰸌", keywords: "appearance theme тема вигляд кольори colors" },
    { page: "panel",      title: "Панель",          subtitle: "Розкладка, положення та автоприховування", icon: "󰍜", keywords: "panel панель бар bar layout" },
    { page: "media",      title: "Медіаплеєр",      subtitle: "Тексти пісень і поведінка плеєра",        icon: "󰎆", keywords: "media медіа музика music lyrics" },
    { page: "monitors",   title: "Монітори",        subtitle: "Дисплеї та режим кількох екранів",        icon: "󰍹", keywords: "monitors монітори дисплеї displays screens" },
    { page: "wallpaper",  title: "Обої",            subtitle: "Тека, режим заповнення та відновлення",   icon: "󰸉", keywords: "wallpaper обої шпалери фон background" },
    { page: "widgets",    title: "Віджети",         subtitle: "Керування віджетами робочого столу",      icon: "󰕮", keywords: "widgets віджети віджет desktop widgets" },
    { page: "animations", title: "Анімації",        subtitle: "Тривалість, пружини та множники",         icon: "󰔚", keywords: "animations анімації motion" }
]

// A whitelisted action catalog. `handler` is resolved in CommandPalette.qml;
// no user text ever becomes a shell command line.
var ACTIONS = [
    { key: "dashboard", title: "Відкрити Dashboard", subtitle: "Сповіщення, яскравість і живлення", icon: "󰕮", keywords: "dashboard дашборд огляд панель", handler: "openDashboard" },
    { key: "controlcenter", title: "Відкрити Control Center", subtitle: "Центр налаштувань QuickShellUA", icon: "󰒓", keywords: "control center controlcenter налаштування настройки settings", handler: "openControlCenter" },
    { key: "overview", title: "Огляд робочих столів", subtitle: "Усі столи та вікна на одному екрані", icon: "󰧨", keywords: "overview workspace overview огляд столи вікна", handler: "openWorkspaceOverview" },
    { key: "wallpaper", title: "Відкрити вибір обоїв", subtitle: "Wallpaper Picker", icon: "󰸉", keywords: "wallpaper обої шпалери фон picker", handler: "openWallpaper" },

    { key: "wifi.menu", title: "Відкрити меню Wi-Fi", subtitle: "Мережі, сканування та підключення", icon: "󰖩", keywords: "wifi wi-fi вайфай вай-фай мережа network wireless", handler: "wifiMenu" },
    { key: "wifi.on",   title: "Увімкнути Wi-Fi", subtitle: "Радіомодуль Wi-Fi", icon: "󰖩", keywords: "wifi on увімкнути включити вайфай", handler: "wifiOn" },
    { key: "wifi.off",  title: "Вимкнути Wi-Fi", subtitle: "Радіомодуль Wi-Fi", icon: "󰖪", keywords: "wifi off вимкнути відключити вайфай", handler: "wifiOff" },

    { key: "bt.menu", title: "Відкрити меню Bluetooth", subtitle: "Пристрої, підключення та сканування", icon: "󰂯", keywords: "bluetooth bt блютуз блютус пристрої", handler: "btMenu" },
    { key: "bt.on",   title: "Увімкнути Bluetooth", subtitle: "Адаптер Bluetooth", icon: "󰂯", keywords: "bluetooth on увімкнути включити блютуз", handler: "btOn" },
    { key: "bt.off",  title: "Вимкнути Bluetooth", subtitle: "Адаптер Bluetooth", icon: "󰂲", keywords: "bluetooth off вимкнути відключити блютуз", handler: "btOff" },

    { key: "audio.menu", title: "Відкрити керування звуком", subtitle: "Пристрої виводу, входу та потоки", icon: "󰕾", keywords: "audio sound звук аудіо гучність volume", handler: "audioMenu" },
    { key: "audio.out",  title: "Аудіо: вихід", subtitle: "Пристрої виводу та гучність", icon: "󰓃", keywords: "audio output вихід динаміки speakers", handler: "audioOut" },
    { key: "audio.in",   title: "Аудіо: вхід", subtitle: "Мікрофони та рівень входу", icon: "󰍬", keywords: "audio input вхід мікрофон microphone", handler: "audioIn" },

    { key: "volume.mute",   title: "Вимкнути звук", subtitle: "Основний вихід", icon: "󰖁", keywords: "volume mute вимкнути звук без звуку", handler: "muteOutput" },
    { key: "volume.unmute", title: "Увімкнути звук", subtitle: "Основний вихід", icon: "󰕾", keywords: "volume unmute увімкнути звук", handler: "unmuteOutput" },
    { key: "mic.mute",      title: "Вимкнути мікрофон", subtitle: "Основний вхід", icon: "󰍭", keywords: "mic mute мікрофон вимкнути", handler: "muteInput" },
    { key: "mic.unmute",    title: "Увімкнути мікрофон", subtitle: "Основний вхід", icon: "󰍬", keywords: "mic unmute мікрофон увімкнути", handler: "unmuteInput" },

    { key: "dnd.on",     title: "Увімкнути «Не турбувати»", subtitle: "Приховати спливаючі сповіщення", icon: "󰂛", keywords: "dnd не турбувати сповіщення notifications mute", handler: "dndOn" },
    { key: "dnd.off",    title: "Вимкнути «Не турбувати»", subtitle: "Показувати сповіщення знову", icon: "󰂚", keywords: "dnd не турбувати сповіщення notifications", handler: "dndOff" },
    { key: "dnd.toggle", title: "Перемкнути «Не турбувати»", subtitle: "Режим DND", icon: "󰂛", keywords: "dnd toggle не турбувати сповіщення", handler: "dndToggle" },

    { key: "notifications", title: "Історія сповіщень", subtitle: "Останні повідомлення", icon: "󰂚", keywords: "notifications сповіщення історія history", handler: "notifications" },
    { key: "media", title: "Медіаплеєр", subtitle: "Поточний MPRIS-плеєр", icon: "󰎆", keywords: "media медіа музика music player", handler: "mediaPanel" },

    { key: "power", title: "Живлення…", subtitle: "Сон, перезапуск і вимкнення з підтвердженням", icon: "󰐥", keywords: "power живлення питание вимкнення перезапуск сон sleep reboot shutdown", handler: "powerPanel" },
    { key: "brightness.up",   title: "Яскравість: яскравіше", subtitle: "Вбудований дисплей, +10%", icon: "󰃟", keywords: "brightness яскравість яркость світло light", handler: "brightnessUp" },
    { key: "brightness.down", title: "Яскравість: темніше", subtitle: "Вбудований дисплей, −10%", icon: "󰃞", keywords: "brightness яскравість яркость темно dim", handler: "brightnessDown" },

    { key: "widgets.manager", title: "Керувати віджетами", subtitle: "Сторінка віджетів у Control Center", icon: "󰕮", keywords: "widgets віджети віджет manager керування", handler: "widgetManager" },
    { key: "widgets.edit", title: "Редагувати віджети на екрані", subtitle: "Переміщення та налаштування на поточному моніторі", icon: "󰑕", keywords: "widgets edit редагувати віджети переміщення", handler: "widgetEdit" }
]

// Items shown on an empty query, in this order.
var QUICK_IDS = [
    "action:dashboard",
    "action:controlcenter",
    "action:overview",
    "action:wifi.menu",
    "action:bt.menu",
    "action:audio.menu",
    "action:dnd.toggle",
    "action:power"
]

// Approximate transliteration so Ukrainian/Russian queries can find Latin
// application names and vice versa. Not linguistic-grade, but predictable.
var TRANSLIT = {
    "а": "a", "б": "b", "в": "v", "г": "g", "ґ": "g", "д": "d",
    "е": "e", "є": "ye", "ж": "zh", "з": "z", "и": "i", "і": "i",
    "ї": "yi", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n",
    "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
    "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh",
    "щ": "shch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu",
    "я": "ya", "ё": "e"
}

var LATIN_FOLD = {
    "à": "a", "á": "a", "â": "a", "ä": "a", "å": "a", "ã": "a", "æ": "ae",
    "ç": "c", "č": "c", "ć": "c", "è": "e", "é": "e", "ê": "e", "ë": "e",
    "ě": "e", "ę": "e", "ì": "i", "í": "i", "î": "i", "ï": "i", "ł": "l",
    "ñ": "n", "ň": "n", "ò": "o", "ó": "o", "ô": "o", "ö": "o", "õ": "o",
    "ø": "o", "œ": "oe", "ř": "r", "š": "s", "ś": "s", "ß": "ss", "ť": "t",
    "ù": "u", "ú": "u", "û": "u", "ü": "u", "ů": "u", "ý": "y", "ÿ": "y",
    "ž": "z", "ź": "z", "ż": "z"
}

// Extra aliases for common applications. Matching is substring-based against
// the desktop id and the visible name, so one entry covers variants.
var APP_ALIASES = {
    "firefox": "фаєрфокс файрфокс фаерфокс браузер browser",
    "telegram": "телеграм телеграма tg месенджер messenger",
    "chrom": "хром chromium chrome браузер browser",
    "google-chrome": "гугл хром chrome браузер browser",
    "code": "вскод vs code код редактор editor",
    "vscodium": "вскод vs code код редактор editor",
    "spotify": "спотіфай спотифай музика music",
    "discord": "діскорд дискорд месенджер messenger",
    "steam": "стім пар games ігри",
    "thunar": "файли файловий менеджер files file manager",
    "kitty": "термінал терминал terminal консоль",
    "obsidian": "обсидіан нотатки notes",
    "gimp": "гімп фотошоп графіка image editor",
    "vlc": "влс відео video плеєр player",
    "libreoffice": "офіс office документи documents",
    "calculator": "калькулятор calculator",
    "settings": "налаштування настройки settings параметри",
    "terminal": "термінал терминал terminal консоль"
}

function fold(value) {
    var s = String(value === undefined || value === null ? "" : value).toLowerCase()
    var out = ""
    for (var i = 0; i < s.length; ++i) {
        var ch = s.charAt(i)
        if (LATIN_FOLD[ch] !== undefined)
            out += LATIN_FOLD[ch]
        else if (ch === "’" || ch === "`" || ch === "'")
            out += ""
        else if (ch === "‐" || ch === "‑" || ch === "–" || ch === "—")
            out += "-"
        else
            out += ch
    }
    return out.replace(/\s+/g, " ").trim()
}

function translit(value) {
    var s = fold(value)
    var out = ""
    for (var i = 0; i < s.length; ++i) {
        var ch = s.charAt(i)
        out += (TRANSLIT[ch] !== undefined ? TRANSLIT[ch] : ch)
    }
    return out
}

function appAliases(id, name) {
    var probe = fold(String(id || "") + " " + String(name || ""))
    var out = []
    for (var key in APP_ALIASES) {
        if (probe.indexOf(key) >= 0)
            out.push(APP_ALIASES[key])
    }
    return out.join(" ")
}

// Returns 0 when there is no match. Higher is better; 1000 is an exact prefix.
function score(needle, haystack) {
    if (!needle || !haystack)
        return 0
    var idx = haystack.indexOf(needle)
    if (idx === 0)
        return 1000
    if (idx > 0) {
        var prev = haystack.charAt(idx - 1)
        var wordStart = /[\s\-_/.:()\[\]]/.test(prev)
        return (wordStart ? 820 : 620) - Math.min(120, idx)
    }
    if (needle.length < 2)
        return 0
    var i = 0
    var last = -1
    var start = -1
    var gaps = 0
    for (var j = 0; j < haystack.length && i < needle.length; ++j) {
        if (haystack.charAt(j) === needle.charAt(i)) {
            if (start < 0)
                start = j
            if (last >= 0)
                gaps += j - last - 1
            last = j
            i++
        }
    }
    if (i !== needle.length)
        return 0
    return Math.max(80, 520 - Math.min(320, gaps + start))
}

function tokens(query) {
    var folded = fold(query)
    if (folded === "")
        return []
    var parts = folded.split(" ").filter(function(p) { return p !== "" })
    var out = []
    for (var i = 0; i < parts.length; ++i) {
        var token = parts[i]
        if (token === "")
            continue
        out.push(token)
        var latin = translit(token)
        if (latin !== token && latin !== "" && out.indexOf(latin) < 0)
            out.push(latin)
    }
    return out
}

function scoreItem(item, rawQuery) {
    var query = fold(rawQuery)
    if (query === "")
        return 0
    var parts = query.split(" ").filter(function(p) { return p !== "" })
    if (parts.length === 0)
        return 0
    var total = 0
    for (var i = 0; i < parts.length; ++i) {
        var token = parts[i]
        var sTitle = score(token, item.foldTitle || "")
        var sHay = score(token, item.hay || "")
        var latin = translit(token)
        if (latin !== token)
            sHay = Math.max(sHay, score(latin, item.hay || "") * 0.92)
        var best = Math.max(sTitle * 1.45, sHay)
        if (best <= 0)
            return 0
        total += best
    }
    if ((item.foldTitle || "") === query)
        total += 1200
    else if ((item.foldTitle || "").indexOf(query) === 0)
        total += 260
    return total
}

function pageExists(page) {
    for (var i = 0; i < SETTINGS_PAGES.length; ++i) {
        if (SETTINGS_PAGES[i].page === page)
            return true
    }
    return false
}

function commandCatalog() {
    return [
        { usage: "> cc [page]", desc: "Control Center (сторінка необов'язкова)", fill: "> cc ", complete: false, match: "cc control center налаштування настройки settings" },
        { usage: "> dashboard", desc: "Відкрити Dashboard", fill: "> dashboard", complete: true, match: "dashboard дашборд огляд" },
        { usage: "> overview", desc: "Огляд робочих столів", fill: "> overview", complete: true, match: "overview огляд столи workspace" },
        { usage: "> wifi on|off|menu", desc: "Керування Wi-Fi", fill: "> wifi ", complete: false, match: "wifi вайфай мережа wireless" },
        { usage: "> bt on|off|menu", desc: "Керування Bluetooth", fill: "> bt ", complete: false, match: "bt bluetooth блютуз" },
        { usage: "> audio [out|in]", desc: "Відкрити керування звуком", fill: "> audio ", complete: false, match: "audio звук аудіо sound гучність" },
        { usage: "> dnd on|off|toggle", desc: "Режим «Не турбувати»", fill: "> dnd ", complete: false, match: "dnd не турбувати сповіщення notifications" },
        { usage: "> volume mute|unmute", desc: "Звук основного виходу", fill: "> volume ", complete: false, match: "volume звук mute гучність" },
        { usage: "> mic mute|unmute", desc: "Мікрофон", fill: "> mic ", complete: false, match: "mic мікрофон microphone" },
        { usage: "> wallpaper", desc: "Вибір обоїв", fill: "> wallpaper", complete: true, match: "wallpaper обої шпалери фон" },
        { usage: "> settings <page>", desc: "Сторінка Control Center", fill: "> settings ", complete: false, match: "settings налаштування настройки" },
        { usage: "> workspace <key>", desc: "Перейти на робочий стіл", fill: "> workspace ", complete: false, match: "workspace стіл робочий простір" },
        { usage: "> widget add <type>", desc: "Додати віджет на поточний екран", fill: "> widget add ", complete: false, match: "widget віджет додати add" },
        { usage: "> widget manager", desc: "Сторінка керування віджетами", fill: "> widget manager", complete: true, match: "widget віджет manager керування" },
        { usage: "> power", desc: "Панель живлення з підтвердженням", fill: "> power", complete: true, match: "power живлення питание" },
        { usage: "> brightness 0-100|up|down", desc: "Яскравість вбудованого дисплея", fill: "> brightness ", complete: false, match: "brightness яскравість яркость" }
    ]
}

function commandSuggestions(raw) {
    var text = fold(String(raw || "").replace(/^\s*>\s*/, ""))
    var catalog = commandCatalog()
    var out = []
    for (var i = 0; i < catalog.length; ++i) {
        var entry = catalog[i]
        var hay = fold(entry.usage + " " + entry.desc + " " + entry.match)
        var s = text === "" ? 500 : score(text, hay)
        if (s > 0) {
            entry.score = s
            out.push(entry)
        }
    }
    out.sort(function(a, b) { return b.score - a.score })
    return out
}

function parseCommand(input) {
    var raw = String(input || "").replace(/^\s*>\s*/, "").trim()
    if (raw === "")
        return { ok: false, empty: true, error: "" }
    var parts = raw.split(/\s+/)
    var name = parts[0].toLowerCase()
    var args = parts.slice(1)
    var error = ""

    function fail(message) {
        return { ok: false, error: message }
    }

    if (name === "cc" || name === "settings" || name === "controlcenter") {
        if (args.length > 1)
            return fail("Забагато аргументів. Формат: > cc [page]")
        var page = args.length > 0 ? args[0].toLowerCase() : ""
        if (page !== "" && !pageExists(page))
            return fail("Невідома сторінка: " + page)
        return { ok: true, action: page === "" ? "openControlCenter" : "openSettingsPage", page: page }
    }

    if (name === "dashboard") {
        if (args.length > 0)
            return fail("Команда не приймає аргументів")
        return { ok: true, action: "openDashboard" }
    }

    if (name === "overview") {
        if (args.length > 0)
            return fail("Команда не приймає аргументів")
        return { ok: true, action: "openWorkspaceOverview" }
    }

    if (name === "wallpaper") {
        if (args.length > 0)
            return fail("Команда не приймає аргументів")
        return { ok: true, action: "openWallpaper" }
    }

    if (name === "power") {
        if (args.length > 0)
            return fail("Команда не приймає аргументів")
        return { ok: true, action: "powerPanel" }
    }

    if (name === "wifi") {
        if (args.length !== 1)
            return fail("Формат: > wifi on|off|menu")
        if (args[0] === "on") return { ok: true, action: "wifiOn" }
        if (args[0] === "off") return { ok: true, action: "wifiOff" }
        if (args[0] === "menu") return { ok: true, action: "wifiMenu" }
        return fail("Невідома дія Wi-Fi: " + args[0])
    }

    if (name === "bt" || name === "bluetooth") {
        if (args.length !== 1)
            return fail("Формат: > bt on|off|menu")
        if (args[0] === "on") return { ok: true, action: "btOn" }
        if (args[0] === "off") return { ok: true, action: "btOff" }
        if (args[0] === "menu") return { ok: true, action: "btMenu" }
        return fail("Невідома дія Bluetooth: " + args[0])
    }

    if (name === "audio") {
        if (args.length > 1)
            return fail("Формат: > audio [out|in]")
        if (args.length === 0) return { ok: true, action: "audioMenu" }
        if (args[0] === "out") return { ok: true, action: "audioOut" }
        if (args[0] === "in") return { ok: true, action: "audioIn" }
        return fail("Невідомий аудіоканал: " + args[0])
    }

    if (name === "dnd") {
        if (args.length !== 1)
            return fail("Формат: > dnd on|off|toggle")
        if (args[0] === "on") return { ok: true, action: "dndOn" }
        if (args[0] === "off") return { ok: true, action: "dndOff" }
        if (args[0] === "toggle") return { ok: true, action: "dndToggle" }
        return fail("Невідома дія DND: " + args[0])
    }

    if (name === "volume") {
        if (args.length !== 1)
            return fail("Формат: > volume mute|unmute")
        if (args[0] === "mute") return { ok: true, action: "muteOutput" }
        if (args[0] === "unmute") return { ok: true, action: "unmuteOutput" }
        return fail("Невідома дія звуку: " + args[0])
    }

    if (name === "mic") {
        if (args.length !== 1)
            return fail("Формат: > mic mute|unmute")
        if (args[0] === "mute") return { ok: true, action: "muteInput" }
        if (args[0] === "unmute") return { ok: true, action: "unmuteInput" }
        return fail("Невідома дія мікрофона: " + args[0])
    }

    if (name === "workspace") {
        if (args.length !== 1)
            return fail("Формат: > workspace <key>")
        if (args[0].length > 128)
            return fail("Ключ робочого столу задовгий")
        return { ok: true, action: "activateWorkspace", key: args[0] }
    }

    if (name === "widget") {
        if (args.length === 1 && args[0] === "manager")
            return { ok: true, action: "widgetManager" }
        if (args.length === 2 && args[0] === "add")
            return { ok: true, action: "addWidget", type: args[1] }
        return fail("Формат: > widget add <type> | > widget manager")
    }

    if (name === "brightness") {
        if (args.length !== 1)
            return fail("Формат: > brightness 0-100|up|down")
        if (args[0] === "up") return { ok: true, action: "brightnessUp" }
        if (args[0] === "down") return { ok: true, action: "brightnessDown" }
        var value = Number(args[0])
        if (isNaN(value) || value < 0 || value > 100)
            return fail("Яскравість має бути 0-100, up або down")
        return { ok: true, action: "brightnessSet", value: Math.round(value) }
    }

    return fail("Невідома команда: " + name)
}

var SHORTCUTS = [
    { keys: "↑ / ↓", desc: "Переміщення по результатах" },
    { keys: "Enter", desc: "Виконати вибрану дію" },
    { keys: "Esc", desc: "Закрити палітру або скасувати підтвердження" },
    { keys: "Tab / Shift+Tab", desc: "Наступна / попередня категорія" },
    { keys: "PageUp / PageDown", desc: "Швидке переміщення на 8 позицій" },
    { keys: ">", desc: "Режим команд (на початку порожнього запиту)" },
    { keys: "?", desc: "Ця довідка" },
    { keys: "Ctrl+D", desc: "Додати або прибрати з обраного" },
    { keys: "SUPER + D", desc: "Відкрити або закрити палітру" }
]
