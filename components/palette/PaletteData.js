.pragma library
.import "../translations/I18nCore.js" as I18nCore

// ============================================================================
// Command Palette data + pure helpers.
//
// This file contains no QML objects and no system access. It only describes
// the safe action catalog, the settings routes and the search/command parsing
// rules. Every action is executed by CommandPalette.qml through an existing
// owner (TopBar, ControlCenter, WifiMenu, BluetoothMenu, AudioControlPopup,
// DashboardMenu, WallpaperPicker, WorkspaceOverview, WidgetManager).
// ============================================================================

var CATEGORIES = []
function _resetCategories() {
CATEGORIES = [
    { key: "all",       label: I18nCore.t("clipboard.clipboardmanager.all"),          short: I18nCore.t("clipboard.clipboardmanager.all") },
    { key: "apps",      label: I18nCore.t("palette.palettedata.applications"),   short: I18nCore.t("palette.palettedata.applications_short") },
    { key: "actions",   label: I18nCore.t("notificationhistory.actions"),          short: I18nCore.t("notificationhistory.actions") },
    { key: "settings",  label: I18nCore.t("dashboardmenu.settings"), short: I18nCore.t("palette.palettedata.settings") },
    { key: "windows",   label: I18nCore.t("palette.palettedata.windows"),        short: I18nCore.t("palette.palettedata.windows") },
    { key: "workspaces", label: I18nCore.t("palette.palettedata.workspaces"),       short: I18nCore.t("palette.palettedata.workspaces") },
    { key: "widgets",   label: I18nCore.t("settingssidebar.widgets"),      short: I18nCore.t("settingssidebar.widgets") }
]
}

var SETTINGS_PAGES = []
function _resetSettingsPages() {
SETTINGS_PAGES = [
    { page: "monitoring", title: I18nCore.t("dashboardmenu.monitoring"),      subtitle: I18nCore.t("palette.palettedata.cpu_ram_gpu_processes_disks_and_network"), icon: "󰐰", keywords: "monitoring моніторинг система system monitor cpu ram gpu процеси диски мережа температура" },
    { page: "appearance", title: I18nCore.t("palette.palettedata.appearance_theme"),   subtitle: I18nCore.t("palette.palettedata.colors_gradients_and_effects"),            icon: "󰸌", keywords: "appearance theme тема вигляд кольори colors" },
    { page: "panel",      title: I18nCore.t("settingssidebar.panel"),          subtitle: I18nCore.t("palette.palettedata.layout_position_and_auto_hide"), icon: "󰍜", keywords: "panel панель бар bar layout" },
    { page: "keyboard",   title: I18nCore.t("palette.palettedata.keyboard_layouts"), subtitle: I18nCore.t("palette.palettedata.languages_switching_and_indicator"),   icon: "󰌌", keywords: "keyboard keyboard layout клавіатура розкладка мова мови перемикання" },
    { page: "media",      title: I18nCore.t("settingssidebar.media_player"),      subtitle: I18nCore.t("palette.palettedata.lyrics_and_player_behavior"),        icon: "󰎆", keywords: "media медіа музика music lyrics" },
    { page: "monitors",   title: I18nCore.t("palette.palettedata.monitors"),        subtitle: I18nCore.t("palette.palettedata.displays_and_multi_monitor_mode"),        icon: "󰍹", keywords: "monitors монітори дисплеї displays screens" },
    { page: "wallpaper",  title: I18nCore.t("palette.palettedata.wallpapers"),            subtitle: I18nCore.t("palette.palettedata.folder_scaling_mode_and_restoration"),   icon: "󰸉", keywords: "wallpaper обої шпалери фон background" },
    { page: "widgets",    title: I18nCore.t("settingssidebar.widgets"),         subtitle: I18nCore.t("palette.palettedata.desktop_widgets_management"),      icon: "󰕮", keywords: "widgets віджети віджет desktop widgets" },
    { page: "animations", title: I18nCore.t("settingssidebar.animations"),        subtitle: I18nCore.t("palette.palettedata.duration_springs_and_multipliers"),         icon: "󰔚", keywords: "animations анімації motion" },
    { page: "language",   title: I18nCore.t("common.language"),                subtitle: I18nCore.t("palette.palettedata.interface_language"),                 icon: "󰗊", keywords: "language мова english українська interface інтерфейс localization locale" }
]
}

// A whitelisted action catalog. `handler` is resolved in CommandPalette.qml;
// no user text ever becomes a shell command line.
var ACTIONS = []
function _resetActions() {
ACTIONS = [
    { key: "controlcenter", title: I18nCore.t("palette.palettedata.open_control_center"), subtitle: I18nCore.t("palette.palettedata.quickshellua_settings_center"), icon: "󰒓", keywords: "control center controlcenter налаштування настройки settings", handler: "openControlCenter" },
    { key: "overview", title: I18nCore.t("palette.palettedata.workspace_overview"), subtitle: I18nCore.t("palette.palettedata.all_workspaces_and_windows_on_one_screen"), icon: "󰧨", keywords: "overview workspace overview огляд столи вікна", handler: "openWorkspaceOverview" },
    { key: "wallpaper", title: I18nCore.t("palette.palettedata.open_wallpaper_picker"), subtitle: I18nCore.t("palette.palettedata.wallpaper_picker"), icon: "󰸉", keywords: "wallpaper обої шпалери фон picker", handler: "openWallpaper" },
    { key: "shot.region", title: I18nCore.t("shot.palette_screenshot"), subtitle: I18nCore.t("shot.palette_screenshot_desc"), icon: "󰄀", keywords: "screenshot shot скріншот знімок екрана capture region", handler: "shotRegion" },
    { key: "shot.picker", title: I18nCore.t("shot.palette_picker"), subtitle: I18nCore.t("shot.palette_picker_desc"), icon: "󰈊", keywords: "color picker піпетка колір hex oklch rgb eyedropper", handler: "shotPicker" },
    { key: "shot.qr",     title: I18nCore.t("shot.palette_qr"), subtitle: I18nCore.t("shot.palette_qr_desc"), icon: "󰐲", keywords: "qr code scanner сканер qr-код barcode", handler: "shotQr" },

    { key: "wifi.menu", title: I18nCore.t("palette.palettedata.open_wi_fi_menu"), subtitle: I18nCore.t("palette.palettedata.networks_scanning_and_connection"), icon: "󰖩", keywords: "wifi wi-fi вайфай вай-фай мережа network wireless", handler: "wifiMenu" },
    { key: "wifi.on",   title: I18nCore.t("palette.palettedata.turn_wi_fi_on"), subtitle: I18nCore.t("palette.palettedata.wi_fi_radio"), icon: "󰖩", keywords: "wifi on увімкнути включити вайфай", handler: "wifiOn" },
    { key: "wifi.off",  title: I18nCore.t("palette.palettedata.turn_wi_fi_off"), subtitle: I18nCore.t("palette.palettedata.wi_fi_radio"), icon: "󰖪", keywords: "wifi off вимкнути відключити вайфай", handler: "wifiOff" },

    { key: "bt.menu", title: I18nCore.t("palette.palettedata.open_bluetooth_menu"), subtitle: I18nCore.t("palette.palettedata.devices_pairing_and_scanning"), icon: "󰂯", keywords: "bluetooth bt блютуз блютус пристрої", handler: "btMenu" },
    { key: "bt.on",   title: I18nCore.t("palette.palettedata.turn_bluetooth_on"), subtitle: I18nCore.t("palette.palettedata.bluetooth_adapter"), icon: "󰂯", keywords: "bluetooth on увімкнути включити блютуз", handler: "btOn" },
    { key: "bt.off",  title: I18nCore.t("palette.palettedata.turn_bluetooth_off"), subtitle: I18nCore.t("palette.palettedata.bluetooth_adapter"), icon: "󰂲", keywords: "bluetooth off вимкнути відключити блютуз", handler: "btOff" },

    { key: "audio.menu", title: I18nCore.t("palette.palettedata.open_sound_controls"), subtitle: I18nCore.t("palette.palettedata.output_and_input_devices_and_streams"), icon: "󰕾", keywords: "audio sound звук аудіо гучність volume", handler: "audioMenu" },
    { key: "audio.out",  title: I18nCore.t("palette.palettedata.audio_output"), subtitle: I18nCore.t("palette.palettedata.output_devices_and_volume"), icon: "󰓃", keywords: "audio output вихід динаміки speakers", handler: "audioOut" },
    { key: "audio.in",   title: I18nCore.t("palette.palettedata.audio_input"), subtitle: I18nCore.t("palette.palettedata.microphones_and_input_level"), icon: "󰍬", keywords: "audio input вхід мікрофон microphone", handler: "audioIn" },

    { key: "volume.mute",   title: I18nCore.t("palette.palettedata.mute_output"), subtitle: I18nCore.t("palette.palettedata.main_output"), icon: "󰖁", keywords: "volume mute вимкнути звук без звуку", handler: "muteOutput" },
    { key: "volume.unmute", title: I18nCore.t("palette.palettedata.unmute_output"), subtitle: I18nCore.t("palette.palettedata.main_output"), icon: "󰕾", keywords: "volume unmute увімкнути звук", handler: "unmuteOutput" },
    { key: "mic.mute",      title: I18nCore.t("palette.palettedata.mute_microphone"), subtitle: I18nCore.t("palette.palettedata.main_input"), icon: "󰍭", keywords: "mic mute мікрофон вимкнути", handler: "muteInput" },
    { key: "mic.unmute",    title: I18nCore.t("palette.palettedata.unmute_microphone"), subtitle: I18nCore.t("palette.palettedata.main_input"), icon: "󰍬", keywords: "mic unmute мікрофон увімкнути", handler: "unmuteInput" },

    { key: "dnd.on",     title: I18nCore.t("palette.palettedata.enable_do_not_disturb"), subtitle: I18nCore.t("palette.palettedata.hide_popup_notifications"), icon: "󰂛", keywords: "dnd не турбувати сповіщення notifications mute", handler: "dndOn" },
    { key: "dnd.off",    title: I18nCore.t("palette.palettedata.disable_do_not_disturb"), subtitle: I18nCore.t("palette.palettedata.show_notifications_again"), icon: "󰂚", keywords: "dnd не турбувати сповіщення notifications", handler: "dndOff" },
    { key: "dnd.toggle", title: I18nCore.t("palette.palettedata.toggle_do_not_disturb"), subtitle: I18nCore.t("palette.palettedata.dnd_mode"), icon: "󰂛", keywords: "dnd toggle не турбувати сповіщення", handler: "dndToggle" },

    { key: "notifications", title: I18nCore.t("notificationhistory.notification_history"), subtitle: I18nCore.t("palette.palettedata.recent_messages"), icon: "󰂚", keywords: "notifications сповіщення історія history", handler: "notifications" },
    { key: "media", title: I18nCore.t("settingssidebar.media_player"), subtitle: I18nCore.t("palette.palettedata.current_mpris_player"), icon: "󰎆", keywords: "media медіа музика music player", handler: "mediaPanel" },

    { key: "power", title: I18nCore.t("palette.palettedata.power"), subtitle: I18nCore.t("palette.palettedata.sleep_restart_and_shutdown_with_confirmation"), icon: "󰐥", keywords: "power живлення питание вимкнення перезапуск сон sleep reboot shutdown", handler: "powerPanel" },
    { key: "lock",  title: I18nCore.t("poweroverlay.lock"), subtitle: I18nCore.t("settings.monitorspage.lock_screen_title"), icon: "󰌾", keywords: "lock заблокувати блокування экран блокировки screen", handler: "lockScreen" },
    { key: "brightness.up",   title: I18nCore.t("palette.palettedata.brightness_brighter"), subtitle: I18nCore.t("palette.palettedata.built_in_display_10"), icon: "󰃟", keywords: "brightness яскравість яркость світло light", handler: "brightnessUp" },
    { key: "brightness.down", title: I18nCore.t("palette.palettedata.brightness_darker"), subtitle: I18nCore.t("palette.palettedata.built_in_display_10_2"), icon: "󰃞", keywords: "brightness яскравість яркость темно dim", handler: "brightnessDown" },

    { key: "widgets.manager", title: I18nCore.t("palette.palettedata.manage_widgets"), subtitle: I18nCore.t("palette.palettedata.widgets_page_in_control_center"), icon: "󰕮", keywords: "widgets віджети віджет manager керування", handler: "widgetManager" },
    { key: "widgets.edit", title: I18nCore.t("palette.palettedata.edit_widgets_on_screen"), subtitle: I18nCore.t("palette.palettedata.move_and_configure_on_the_current_monitor"), icon: "󰑕", keywords: "widgets edit редагувати віджети переміщення", handler: "widgetEdit" },
    { key: "animations.toggle", title: I18nCore.t("settings.animationspage.palette_toggle"), subtitle: I18nCore.t("settings.animationspage.palette_toggle_desc"), icon: "󰚀", keywords: "animations toggle disable enable анімації вимкнути увімкнути hyprland", handler: "animationsToggle" }
]
}

// Items shown on an empty query, in this order.
var QUICK_IDS = [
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
    "terminal": "термінал терминал terminal консоль",
    "btop": "системний монітор процеси ресурси system monitor",
    "helix": "хелікс редактор тексту text editor",
    "nvim": "neovim неовім редактор тексту text editor",
    "unsloth": "unsloth studio штучний інтелект llm",
    "scrcpy": "андроїд телефон android phone"
}

// Common freedesktop categories mapped to Ukrainian search terms in addition
// to the raw English category names (which are already searchable).
var CATEGORY_ALIASES = {
    "AudioVideo": "аудіо відео мультимедіа media",
    "Audio": "аудіо звук",
    "Video": "відео",
    "Player": "плеєр програвач",
    "Recorder": "запис",
    "Graphics": "графіка",
    "ImageViewer": "переглядач зображень фото",
    "ImageEditor": "редактор зображень фото",
    "Office": "офіс документи",
    "WordProcessor": "текстовий процесор документ",
    "Spreadsheet": "таблиці",
    "Presentation": "презентації",
    "Network": "мережа інтернет",
    "WebBrowser": "браузер веб",
    "Email": "пошта email",
    "InstantMessaging": "месенджер чат",
    "Chat": "чат месенджер",
    "Game": "ігри гра game",
    "Education": "освіта навчання",
    "Science": "наука",
    "Development": "розробка програмування код",
    "IDE": "середовище розробки",
    "TextEditor": "редактор тексту",
    "Utility": "утиліти інструменти",
    "System": "система",
    "Settings": "налаштування",
    "FileManager": "файловий менеджер файли",
    "TerminalEmulator": "термінал",
    "Compression": "архіви",
    "Archiving": "архіви",
    "Maps": "карти",
    "Geography": "географія",
    "Photography": "фотографія",
    "Emulator": "емулятор",
    "Virtualization": "віртуалізація",
    "Security": "безпека"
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

// Splits identifiers/categories/executable names into searchable words:
// "WebBrowser" -> "web browser", "zen-bin" -> "zen bin".
function searchWords(value) {
    var text = String(value === undefined || value === null ? "" : value)
    text = text.replace(/([a-z0-9])([A-Z])/g, "$1 $2")
    text = text.replace(/[._/-]+/g, " ")
    return fold(text)
}

function categoryAliases(value) {
    var list = Array.isArray(value)
        ? value : String(value || "").split(/[\s,;]+/)
    var out = []
    var seen = ({})
    for (var i = 0; i < list.length; ++i) {
        var key = String(list[i] || "").trim()
        if (key === "" || seen[key] === true)
            continue
        seen[key] = true
        if (CATEGORY_ALIASES[key] !== undefined)
            out.push(CATEGORY_ALIASES[key])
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
        { usage: "> cc [page]", desc: I18nCore.t("palette.palettedata.control_center_page_optional"), fill: "> cc ", complete: false, match: "cc control center налаштування настройки settings" },
        { usage: "> overview", desc: I18nCore.t("palette.palettedata.workspace_overview"), fill: "> overview", complete: true, match: "overview огляд столи workspace" },
        { usage: "> wifi on|off|menu", desc: I18nCore.t("palette.palettedata.wi_fi_controls"), fill: "> wifi ", complete: false, match: "wifi вайфай мережа wireless" },
        { usage: "> bt on|off|menu", desc: I18nCore.t("palette.palettedata.bluetooth_controls"), fill: "> bt ", complete: false, match: "bt bluetooth блютуз" },
        { usage: "> audio [out|in]", desc: I18nCore.t("palette.palettedata.open_sound_controls"), fill: "> audio ", complete: false, match: "audio звук аудіо sound гучність" },
        { usage: "> dnd on|off|toggle", desc: I18nCore.t("palette.palettedata.do_not_disturb_mode"), fill: "> dnd ", complete: false, match: "dnd не турбувати сповіщення notifications" },
        { usage: "> volume mute|unmute", desc: I18nCore.t("palette.palettedata.main_output_sound"), fill: "> volume ", complete: false, match: "volume звук mute гучність" },
        { usage: "> mic mute|unmute", desc: I18nCore.t("dashboardmenu.microphone"), fill: "> mic ", complete: false, match: "mic мікрофон microphone" },
        { usage: "> wallpaper", desc: I18nCore.t("palette.palettedata.wallpaper_picker"), fill: "> wallpaper", complete: true, match: "wallpaper обої шпалери фон" },
        { usage: "> settings <page>", desc: I18nCore.t("palette.palettedata.control_center_page"), fill: "> settings ", complete: false, match: "settings налаштування настройки" },
        { usage: "> workspace <key>", desc: I18nCore.t("palette.palettedata.switch_to_workspace"), fill: "> workspace ", complete: false, match: "workspace стіл робочий простір" },
        { usage: "> widget add <type>", desc: I18nCore.t("palette.palettedata.add_widget_to_current_screen"), fill: "> widget add ", complete: false, match: "widget віджет додати add" },
        { usage: "> widget manager", desc: I18nCore.t("palette.palettedata.widget_management_page"), fill: "> widget manager", complete: true, match: "widget віджет manager керування" },
        { usage: "> power", desc: I18nCore.t("palette.palettedata.power_menu_with_confirmation"), fill: "> power", complete: true, match: "power живлення питание" },
        { usage: "> brightness 0-100|up|down", desc: I18nCore.t("palette.palettedata.built_in_display_brightness"), fill: "> brightness ", complete: false, match: "brightness яскравість яркость" }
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
        return { ok: false, empty: true, errorKey: "", errorParams: ({}) }
    var parts = raw.split(/\s+/)
    var name = parts[0].toLowerCase()
    var args = parts.slice(1)
    var error = ""

    function fail(messageKey, messageParams) {
        return { ok: false, errorKey: String(messageKey || ""),
                 errorParams: messageParams || ({}) }
    }

    if (name === "cc" || name === "settings" || name === "controlcenter") {
        if (args.length > 1)
            return fail("palette.palettedata.too_many_arguments_format_cc_page")
        var page = args.length > 0 ? args[0].toLowerCase() : ""
        if (page !== "" && !pageExists(page))
            return fail("palette.palettedata.unknown_page_value", { value: page })
        return { ok: true, action: page === "" ? "openControlCenter" : "openSettingsPage", page: page }
    }

    if (name === "overview") {
        if (args.length > 0)
            return fail("palette.palettedata.command_takes_no_arguments")
        return { ok: true, action: "openWorkspaceOverview" }
    }

    if (name === "wallpaper") {
        if (args.length > 0)
            return fail("palette.palettedata.command_takes_no_arguments")
        return { ok: true, action: "openWallpaper" }
    }

    if (name === "power") {
        if (args.length > 0)
            return fail("palette.palettedata.command_takes_no_arguments")
        return { ok: true, action: "powerPanel" }
    }

    if (name === "wifi") {
        if (args.length !== 1)
            return fail("palette.palettedata.format_wifi_on_off_menu")
        if (args[0] === "on") return { ok: true, action: "wifiOn" }
        if (args[0] === "off") return { ok: true, action: "wifiOff" }
        if (args[0] === "menu") return { ok: true, action: "wifiMenu" }
        return fail("palette.palettedata.unknown_wi_fi_action_value", { value: args[0] })
    }

    if (name === "bt" || name === "bluetooth") {
        if (args.length !== 1)
            return fail("palette.palettedata.format_bt_on_off_menu")
        if (args[0] === "on") return { ok: true, action: "btOn" }
        if (args[0] === "off") return { ok: true, action: "btOff" }
        if (args[0] === "menu") return { ok: true, action: "btMenu" }
        return fail("palette.palettedata.unknown_bluetooth_action_value", { value: args[0] })
    }

    if (name === "audio") {
        if (args.length > 1)
            return fail("palette.palettedata.format_audio_out_in")
        if (args.length === 0) return { ok: true, action: "audioMenu" }
        if (args[0] === "out") return { ok: true, action: "audioOut" }
        if (args[0] === "in") return { ok: true, action: "audioIn" }
        return fail("palette.palettedata.unknown_audio_channel_value", { value: args[0] })
    }

    if (name === "dnd") {
        if (args.length !== 1)
            return fail("palette.palettedata.format_dnd_on_off_toggle")
        if (args[0] === "on") return { ok: true, action: "dndOn" }
        if (args[0] === "off") return { ok: true, action: "dndOff" }
        if (args[0] === "toggle") return { ok: true, action: "dndToggle" }
        return fail("palette.palettedata.unknown_dnd_action_value", { value: args[0] })
    }

    if (name === "volume") {
        if (args.length !== 1)
            return fail("palette.palettedata.format_volume_mute_unmute")
        if (args[0] === "mute") return { ok: true, action: "muteOutput" }
        if (args[0] === "unmute") return { ok: true, action: "unmuteOutput" }
        return fail("palette.palettedata.unknown_audio_action_value", { value: args[0] })
    }

    if (name === "mic") {
        if (args.length !== 1)
            return fail("palette.palettedata.format_mic_mute_unmute")
        if (args[0] === "mute") return { ok: true, action: "muteInput" }
        if (args[0] === "unmute") return { ok: true, action: "unmuteInput" }
        return fail("palette.palettedata.unknown_microphone_action_value", { value: args[0] })
    }

    if (name === "workspace") {
        if (args.length !== 1)
            return fail("palette.palettedata.format_workspace_key")
        if (args[0].length > 128)
            return fail("palette.palettedata.workspace_key_is_too_long")
        return { ok: true, action: "activateWorkspace", key: args[0] }
    }

    if (name === "widget") {
        if (args.length === 1 && args[0] === "manager")
            return { ok: true, action: "widgetManager" }
        if (args.length === 2 && args[0] === "add")
            return { ok: true, action: "addWidget", type: args[1] }
        return fail("palette.palettedata.format_widget_add_type_widget_manager")
    }

    if (name === "brightness") {
        if (args.length !== 1)
            return fail("palette.palettedata.format_brightness_0_100_up_down")
        if (args[0] === "up") return { ok: true, action: "brightnessUp" }
        if (args[0] === "down") return { ok: true, action: "brightnessDown" }
        var value = Number(args[0])
        if (isNaN(value) || value < 0 || value > 100)
            return fail("palette.palettedata.brightness_must_be_0_100_up_or_down")
        return { ok: true, action: "brightnessSet", value: Math.round(value) }
    }

    return fail("palette.palettedata.unknown_command_value", { value: name })
}

var SHORTCUTS = []
function _resetShortcuts() {
SHORTCUTS = [
    { keys: "↑ / ↓", desc: I18nCore.t("palette.palettedata.navigate_results") },
    { keys: "Enter", desc: I18nCore.t("palette.palettedata.run_selected_action") },
    { keys: "Esc", desc: I18nCore.t("palette.palettedata.close_palette_or_cancel_confirmation") },
    { keys: "Tab / Shift+Tab", desc: I18nCore.t("palette.palettedata.next_previous_category") },
    { keys: "PageUp / PageDown", desc: I18nCore.t("palette.palettedata.jump_8_items") },
    { keys: ">", desc: I18nCore.t("palette.palettedata.command_mode_at_the_start_of_an_empty_query") },
    { keys: "= / 2+2", desc: I18nCore.t("palette.palettedata.shortcut_calc") },
    { keys: "to / in", desc: I18nCore.t("palette.palettedata.shortcut_convert") },
    { keys: ": / nf", desc: I18nCore.t("palette.palettedata.shortcut_symbols") },
    { keys: "?", desc: I18nCore.t("palette.palettedata.this_help") },
    { keys: "Ctrl+D", desc: I18nCore.t("palette.palettedata.add_or_remove_from_favorites") },
    { keys: "SUPER + D", desc: I18nCore.t("palette.palettedata.open_or_close_palette") }
]
}

function refreshTranslations() {
    _resetCategories()
    _resetSettingsPages()
    _resetActions()
    _resetShortcuts()
}

refreshTranslations()
