.pragma library

// ============================================================================
// SettingsSearch.js — швидкий двомовний (UK + EN) fuzzy-пошук по всіх
// налаштуваннях ControlCenter QuickShellUA.
//
// Працює як чиста JS-бібліотека (.pragma library): 0 витрат при простої,
// миттєвий пошук навіть коли ControlCenter вивантажений з пам'яті.
// ============================================================================

var PAGE_META = {
    monitoring:    { en: "System",        uk: "Система",      icon: "󰐰" },
    appearance:    { en: "Appearance",    uk: "Вигляд",       icon: "󰏘" },
    panel:         { en: "Panel",         uk: "Панель",       icon: "󰠳" },
    dock:          { en: "Dock",          uk: "Док",          icon: "󰘔" },
    media:         { en: "Media Player",  uk: "Медіаплеєр",   icon: "󰎆" },
    notifications: { en: "Notifications", uk: "Сповіщення",   icon: "󰂚" },
    keyboard:      { en: "Keyboard",      uk: "Клавіатура",   icon: "󰌌" },
    monitors:      { en: "Displays",      uk: "Дисплеї",      icon: "󰍹" },
    cursor:        { en: "Cursor",        uk: "Курсор",       icon: "󰍽" },
    wallpaper:     { en: "Wallpapers",    uk: "Шпалери",      icon: "󰸉" },
    widgets:       { en: "Widgets",       uk: "Віджети",      icon: "󰘦" },
    animations:    { en: "Animations",    uk: "Анімації",     icon: "󰑮" },
    language:      { en: "Language",      uk: "Мова",         icon: "󰗊" },
    about:         { en: "About",         uk: "Про оболонку", icon: "󰋗" }
};

var SETTINGS_CATALOG = [
    // ================= SYSTEM / MONITORING =================
    {
        id: "monitoring.overview",
        pageId: "monitoring",
        subTab: "overview",
        titleEn: "System Overview",
        titleUk: "Огляд системи",
        sectionEn: "System · Overview",
        sectionUk: "Система · Огляд",
        icon: "󰐰",
        keywords: ["system", "monitor", "stats", "overview", "telemetry", "cpu", "ram", "система", "моніторинг", "огляд", "статистика"]
    },
    {
        id: "monitoring.cpu",
        pageId: "monitoring",
        subTab: "cpu",
        titleEn: "CPU Cores, Frequency & Governor",
        titleUk: "Процесор, ядра та частоти",
        sectionEn: "System · Processor",
        sectionUk: "Система · Процесор",
        icon: "󰻠",
        keywords: ["cpu", "processor", "cores", "frequency", "temperature", "governor", "boost", "процесор", "ядра", "частота", "температура"]
    },
    {
        id: "monitoring.gpu",
        pageId: "monitoring",
        subTab: "gpu",
        titleEn: "GPU & VRAM Monitoring",
        titleUk: "Відеокарта та VRAM",
        sectionEn: "System · Graphics",
        sectionUk: "Система · Графіка",
        icon: "󰢮",
        keywords: ["gpu", "vram", "nvidia", "intel", "amd", "graphics", "video", "відеокарта", "графіка"]
    },
    {
        id: "monitoring.storage",
        pageId: "monitoring",
        subTab: "storage",
        titleEn: "Disks & Storage Drives",
        titleUk: "Диски та накопичувачі",
        sectionEn: "System · Storage",
        sectionUk: "Система · Накопичувачі",
        icon: "󰋊",
        keywords: ["disk", "storage", "ssd", "nvme", "hdd", "space", "mount", "диск", "диски", "накопичувач", "пам'ять"]
    },
    {
        id: "monitoring.network",
        pageId: "monitoring",
        subTab: "network",
        titleEn: "Network Traffic & Interfaces",
        titleUk: "Мережевий трафік та інтерфейси",
        sectionEn: "System · Network",
        sectionUk: "Система · Мережа",
        icon: "󰛳",
        keywords: ["network", "ip", "wifi", "ethernet", "traffic", "bandwidth", "interfaces", "мережа", "трафік", "інтерфейс", "айпі"]
    },
    {
        id: "monitoring.processes",
        pageId: "monitoring",
        subTab: "processes",
        titleEn: "Running Processes & Memory",
        titleUk: "Активні процеси та RAM",
        sectionEn: "System · Processes",
        sectionUk: "Система · Процеси",
        icon: "󰒋",
        keywords: ["processes", "tasks", "ram", "memory", "pid", "kill", "htop", "процеси", "оперативна", "пам'ять"]
    },
    {
        id: "monitoring.packages",
        pageId: "monitoring",
        subTab: "packages",
        titleEn: "System Packages & Updates (pacman / AUR)",
        titleUk: "Пакети системи та оновлення (pacman / AUR)",
        sectionEn: "System · Packages",
        sectionUk: "Система · Пакети",
        icon: "󰏖",
        keywords: ["packages", "pacman", "aur", "yay", "paru", "updates", "пакети", "оновлення пакетів"]
    },
    {
        id: "monitoring.battery",
        pageId: "monitoring",
        subTab: "battery",
        titleEn: "Battery Health, Power & Charging",
        titleUk: "Батарея, заряд і споживання енергії",
        sectionEn: "System · Battery",
        sectionUk: "Система · Батарея",
        icon: "󰁹",
        keywords: ["battery", "power", "charge", "watt", "energy", "laptop", "батарея", "заряд", "енергія", "акумулятор"]
    },

    // ================= APPEARANCE =================
    {
        id: "appearance.presets",
        pageId: "appearance",
        subTab: "",
        titleEn: "Theme Presets",
        titleUk: "Готові теми оформлення",
        sectionEn: "Appearance · Themes",
        sectionUk: "Вигляд · Теми",
        icon: "󰏘",
        keywords: ["theme", "preset", "dark", "light", "catppuccin", "tokyo", "nord", "cyberpunk", "тема", "пресет", "стиль", "оформлення"]
    },
    {
        id: "appearance.colors",
        pageId: "appearance",
        subTab: "",
        titleEn: "Color Studio & Accent",
        titleUk: "Студія кольорів і акцент",
        sectionEn: "Appearance · Color Studio",
        sectionUk: "Вигляд · Студія кольорів",
        icon: "󰌁",
        keywords: ["color", "accent", "palette", "background", "surface", "text", "колір", "кольори", "акцент", "палітра", "фон"]
    },
    {
        id: "appearance.opacity",
        pageId: "appearance",
        subTab: "",
        titleEn: "Surface Opacity & Transparency",
        titleUk: "Прозорість поверхонь і скла",
        sectionEn: "Appearance · Color Studio",
        sectionUk: "Вигляд · Студія кольорів",
        icon: "󰂵",
        keywords: ["opacity", "transparency", "alpha", "glass", "translucent", "прозорість", "прозорий", "скло", "альфа"]
    },
    {
        id: "appearance.gradient",
        pageId: "appearance",
        subTab: "",
        titleEn: "Gradient Studio",
        titleUk: "Студія градієнтів",
        sectionEn: "Appearance · Gradient Studio",
        sectionUk: "Вигляд · Градієнти",
        icon: "󰚰",
        keywords: ["gradient", "colors", "angle", "blend", "градієнт", "перелив", "фон"]
    },
    {
        id: "appearance.effects",
        pageId: "appearance",
        subTab: "effects",
        titleEn: "Visual effects & shaders",
        titleUk: "Візуальні ефекти та шейдери",
        sectionEn: "Appearance · Effects",
        sectionUk: "Вигляд · Ефекти",
        icon: "󰉦",
        keywords: ["effects", "particles", "stars", "sakura", "rain", "glow", "shader", "ефекти", "частинки", "зірки", "сакура", "дощ"]
    },
    {
        id: "appearance.winter",
        pageId: "appearance",
        subTab: "winter",
        titleEn: "Winter atmosphere & festive decor (snow, frost glass, baubles, snowman)",
        titleUk: "Зимова атмосфера та святковий декор (сніг, морозне скло, кульки, сніговик)",
        sectionEn: "Appearance · Winter",
        sectionUk: "Вигляд · Зима",
        icon: "󰜗",
        keywords: ["winter", "snow", "snowfall", "frost", "frost glass", "bokeh", "sparkles", "aurora", "garland", "micro led", "mood", "arctic night", "frost dawn", "cozy evening", "festive decor", "baubles", "ornaments", "snowman", "gifts", "candy cane", "bar decor", "panel decor", "pine branch", "snowflakes", "зима", "сніг", "снігопад", "морозне скло", "боке", "іскри", "північне сяйво", "аврора", "гірлянда", "зимовий настрій", "арктична ніч", "морозний світанок", "затишний вечір", "святковий декор", "ялинкові кульки", "кульки", "сніговик", "подарунки", "льодяники", "декор на панелі", "хвойні гілочки", "сніжинки"]
    },
    {
        id: "appearance.borders",
        pageId: "appearance",
        subTab: "",
        titleEn: "Corner Radius & Borders",
        titleUk: "Скруглення кутів і рамки",
        sectionEn: "Appearance · Geometry",
        sectionUk: "Вигляд · Геометрія",
        icon: "󰘖",
        keywords: ["radius", "corners", "round", "rounded", "border", "outline", "скруглення", "кути", "рамка", "обводка"]
    },
    {
        id: "appearance.fonts",
        pageId: "appearance",
        subTab: "",
        titleEn: "Fonts & Typography",
        titleUk: "Шрифти та типографіка",
        sectionEn: "Appearance · Typography",
        sectionUk: "Вигляд · Шрифти",
        icon: "󰛖",
        keywords: ["font", "fonts", "typography", "monospace", "ui font", "size", "шрифт", "шрифти", "текст", "розмір"]
    },
    {
        id: "appearance.reset",
        pageId: "appearance",
        subTab: "",
        titleEn: "Reset Appearance to Default",
        titleUk: "Скинути оформлення за замовчуванням",
        sectionEn: "Appearance · Actions",
        sectionUk: "Вигляд · Дії",
        icon: "󰜉",
        keywords: ["reset", "default", "restore", "appearance", "скинути", "відновити", "дефолт"]
    },
    {
        id: "appearance.wallpaper_palette",
        pageId: "appearance",
        subTab: "colors",
        titleEn: "Wallpaper Palette Generator (qsua · Kitty · GTK)",
        titleUk: "Палітра з шпалер (qsua · Kitty · GTK)",
        sectionEn: "Appearance · Colors",
        sectionUk: "Вигляд · Кольори",
        icon: "󰏘",
        keywords: ["palette", "wallpaper", "harmony", "calm", "vibrant", "monochrome", "contrast", "kitty", "gtk", "qsua", "colors", "палітра", "шпалери", "гармонія", "спокійна", "яскрава", "монохром", "контраст", "кольори"]
    },

    // ================= PANEL / TOPBAR =================
    {
        id: "panel.style",
        pageId: "panel",
        subTab: "",
        titleEn: "Panel Bar Style (Islands / Solid)",
        titleUk: "Стиль панелі (Острівці / Суцільна)",
        sectionEn: "Panel · Bar Style",
        sectionUk: "Панель · Стиль панелі",
        icon: "󰠳",
        keywords: ["bar", "panel", "style", "islands", "solid", "floating", "dock", "панель", "стиль", "острівці", "суцільна", "топбар", "topbar"]
    },
    {
        id: "panel.auto_contrast",
        pageId: "panel",
        subTab: "",
        titleEn: "Auto-Contrast for Panel & Dock",
        titleUk: "Авто-контраст панелі та дока",
        sectionEn: "Panel · Layout & Style",
        sectionUk: "Панель · Макет і вигляд",
        icon: "󰆗",
        keywords: ["auto contrast", "contrast", "luma", "luminance", "transparent", "opacity", "bar", "dock", "readable", "автоконтраст", "авто-контраст", "контраст", "яскравість", "прозорість", "панель", "док"]
    },
    {
        id: "panel.density",
        pageId: "panel",
        subTab: "",
        titleEn: "Panel Density & Compact Mode",
        titleUk: "Щільність та компактність панелі",
        sectionEn: "Panel · Density",
        sectionUk: "Панель · Щільність",
        icon: "󰘕",
        keywords: ["density", "compact", "comfortable", "spacious", "size", "щільність", "компактний", "розмір"]
    },
    {
        id: "panel.workspaces",
        pageId: "panel",
        subTab: "",
        titleEn: "Workspace Indicator Style",
        titleUk: "Стиль індикатора робочих столів",
        sectionEn: "Panel · Workspaces",
        sectionUk: "Панель · Робочі столи",
        icon: "󰕮",
        keywords: ["workspaces", "indicator", "dots", "numbers", "pills", "icons", "робочі столи", "воркспейси", "індикатор"]
    },
    {
        id: "panel.workspace_profiles",
        pageId: "profiles",
        subTab: "",
        titleEn: "Workspace Profiles",
        titleUk: "Профілі робочих столів",
        sectionEn: "Panel & Workspace · Profiles",
        sectionUk: "Панель і простір · Профілі",
        icon: "󰀻",
        keywords: ["profiles", "workspace", "code", "stream", "chill", "профілі", "столи", "код", "стрім", "відпочинок"]
    },
    {
        id: "panel.geometry",
        pageId: "panel",
        subTab: "",
        titleEn: "Panel Position, Height & Margins",
        titleUk: "Позиція, висота та відступи панелі",
        sectionEn: "Panel · Geometry",
        sectionUk: "Панель · Геометрія",
        icon: "󰆞",
        keywords: ["position", "top", "bottom", "left", "right", "height", "margin", "gap", "padding", "позиція", "висота", "відступ", "розташування"]
    },
    {
        id: "panel.constructor",
        pageId: "panel",
        subTab: "",
        titleEn: "Panel Constructor & LEGO Modules",
        titleUk: "Конструктор панелі та модулі",
        sectionEn: "Panel · Modules",
        sectionUk: "Панель · Модулі",
        icon: "󰕰",
        keywords: ["constructor", "modules", "lego", "layout", "clock", "tray", "battery", "wifi", "bluetooth", "конструктор", "модулі", "віджети панелі", "розкладка панелі"]
    },
    {
        id: "panel.extra",
        pageId: "panel",
        subTab: "",
        titleEn: "Additional Panel Settings & Opacity",
        titleUk: "Додаткові параметри та прозорість панелі",
        sectionEn: "Panel · Additional",
        sectionUk: "Панель · Додатково",
        icon: "󰒓",
        keywords: ["panel", "opacity", "border", "shadow", "clock", "seconds", "date", "додаткові", "годинник", "секунди", "прозорість панелі"]
    },
    {
        id: "panel.clock",
        pageId: "panel",
        subTab: "",
        titleEn: "Clock Format, Seconds & Date on TopBar",
        titleUk: "Формат годинника, секунди та дата на панелі",
        sectionEn: "Panel · Clock",
        sectionUk: "Панель · Годинник",
        icon: "󰥔",
        keywords: ["clock", "time", "date", "24h", "12h", "seconds", "calendar", "годинник", "час", "дата", "календар"]
    },

    // ================= DOCK =================
    {
        id: "dock.general",
        pageId: "dock",
        subTab: "",
        titleEn: "Bottom dock, auto-hide and smart dodge",
        titleUk: "Нижній док, автоприховування та розумний режим",
        sectionEn: "Dock · General",
        sectionUk: "Док · Основне",
        icon: "󰘔",
        keywords: ["dock", "appdock", "autohide", "dodge", "always", "monitor", "bottom", "taskbar", "док", "нижній док", "автоприховування", "розумне", "монітор"]
    },
    {
        id: "dock.appearance",
        pageId: "dock",
        subTab: "",
        titleEn: "Dock style, icon size and hover magnification",
        titleUk: "Стиль доку, розмір іконок та збільшення при наведенні",
        sectionEn: "Dock · Appearance",
        sectionUk: "Док · Вигляд і геометрія",
        icon: "󰍉",
        keywords: ["dock", "floating", "attached", "icon size", "margin", "magnification", "zoom", "hover", "плаваючий", "біля краю", "розмір іконок", "відступ", "збільшення"]
    },
    {
        id: "dock.elements",
        pageId: "dock",
        subTab: "",
        titleEn: "Running apps, window indicators and launcher button",
        titleUk: "Відкриті програми, індикатори вікон і кнопка лаунчера",
        sectionEn: "Dock · Elements",
        sectionUk: "Док · Елементи",
        icon: "󰀻",
        keywords: ["dock", "running", "indicators", "launcher", "apps", "dots", "відкриті програми", "індикатори", "кнопка запуску", "лаунчер"]
    },
    {
        id: "dock.pinned",
        pageId: "dock",
        subTab: "",
        titleEn: "Pinned dock applications",
        titleUk: "Закріплені програми на доці",
        sectionEn: "Dock · Pinned apps",
        sectionUk: "Док · Закріплені програми",
        icon: "󰐃",
        keywords: ["dock", "pinned", "pin", "apps", "reorder", "add app", "закріплені", "закріпити", "програми", "додати програму"]
    },

    // ================= MEDIA PLAYER =================
    {
        id: "media.topbar",
        pageId: "media",
        subTab: "",
        titleEn: "TopBar Media Player Module",
        titleUk: "Медіаплеєр на верхній панелі",
        sectionEn: "Panel & Workspace · Media Player",
        sectionUk: "Панель і простір · Медіаплеєр",
        icon: "󰎆",
        keywords: ["media", "player", "music", "spotify", "mpris", "topbar", "cover", "album", "медіа", "плеєр", "музика", "обкладинка"]
    },
    {
        id: "media.lyrics",
        pageId: "media",
        subTab: "",
        titleEn: "Synchronized Lyrics & Karaoke",
        titleUk: "Синхронізовані тексти пісень і караоке",
        sectionEn: "Panel & Workspace · Media Player",
        sectionUk: "Панель і простір · Медіаплеєр",
        icon: "󰲹",
        keywords: ["lyrics", "karaoke", "lrc", "lrclib", "subtitles", "text", "song", "текст пісні", "субтитри", "караоке", "лірика"]
    },
    {
        id: "media.lyrics_style",
        pageId: "media",
        subTab: "",
        titleEn: "Lyrics Style Presets & Colors",
        titleUk: "Стилі, кольори та вирівнювання тексту пісні",
        sectionEn: "Panel & Workspace · Media Player",
        sectionUk: "Панель і простір · Медіаплеєр",
        icon: "󰏘",
        keywords: ["lyrics", "preset", "color", "alignment", "active line", "font", "стиль тексту", "колір рядка", "вирівнювання"]
    },
    {
        id: "media.visualizer",
        pageId: "media",
        subTab: "",
        titleEn: "Audio Spectrum Visualizer (GPU)",
        titleUk: "Аудіо-візуалізатор спектру (GPU)",
        sectionEn: "Panel & Workspace · Media Player",
        sectionUk: "Панель і простір · Медіаплеєр",
        icon: "󰺢",
        keywords: ["visualizer", "spectrum", "fft", "wave", "cava", "bars", "audio", "pipewire", "візуалізатор", "спектр", "хвиля", "еквалайзер"]
    },
    {
        id: "media.behavior",
        pageId: "media",
        subTab: "",
        titleEn: "Media Player Behavior & Reset",
        titleUk: "Поведінка медіаплеєра та скидання",
        sectionEn: "Panel & Workspace · Media Player",
        sectionUk: "Панель і простір · Медіаплеєр",
        icon: "󰐊",
        keywords: ["behavior", "click", "scroll", "volume", "reset", "поведінка", "клік", "скидання"]
    },

    // ================= NOTIFICATIONS =================
    {
        id: "notifications.preview",
        pageId: "notifications",
        subTab: "",
        titleEn: "Notification Live Preview & DND",
        titleUk: "Попередній перегляд сповіщень і DND",
        sectionEn: "Notifications · Preview",
        sectionUk: "Сповіщення · Перегляд",
        icon: "󰂚",
        keywords: ["notifications", "toast", "popup", "preview", "test", "dnd", "do not disturb", "сповіщення", "повідомлення", "не турбувати", "перегляд"]
    },
    {
        id: "notifications.style",
        pageId: "notifications",
        subTab: "",
        titleEn: "Notification Card Style",
        titleUk: "Стиль карток сповіщень",
        sectionEn: "Notifications · Style",
        sectionUk: "Сповіщення · Стиль",
        icon: "󰏘",
        keywords: ["notification", "style", "card", "theme", "glass", "minimal", "compact", "стиль сповіщень", "картка"]
    },
    {
        id: "notifications.position",
        pageId: "notifications",
        subTab: "",
        titleEn: "Notification Screen Position",
        titleUk: "Позиція сповіщень на екрані",
        sectionEn: "Notifications · Position",
        sectionUk: "Сповіщення · Позиція",
        icon: "󰆞",
        keywords: ["position", "corner", "top right", "top left", "bottom", "toast", "позиція", "кут", "розташування сповіщень"]
    },
    {
        id: "notifications.size",
        pageId: "notifications",
        subTab: "",
        titleEn: "Notification Size, Timeout & Limits",
        titleUk: "Розмір, тривалість та ліміт сповіщень",
        sectionEn: "Notifications · Size & Behavior",
        sectionUk: "Сповіщення · Розмір і час",
        icon: "󰘖",
        keywords: ["size", "width", "timeout", "duration", "expire", "max", "розмір", "ширина", "таймаут", "тривалість"]
    },
    {
        id: "notifications.osd",
        pageId: "notifications",
        subTab: "",
        titleEn: "OSD Overlay Position & Duration",
        titleUk: "Позиція та тривалість OSD-індикаторів",
        sectionEn: "Notifications · OSD",
        sectionUk: "Сповіщення · OSD",
        icon: "󰕾",
        keywords: ["osd", "volume", "brightness", "capslock", "numlock", "overlay", "duration", "гучність", "яскравість", "індикатор"]
    },
    {
        id: "notifications.dnd",
        pageId: "notifications",
        subTab: "",
        titleEn: "Do Not Disturb & History",
        titleUk: "Режим «Не турбувати» та історія",
        sectionEn: "Notifications · DND",
        sectionUk: "Сповіщення · Не турбувати",
        icon: "󰂛",
        keywords: ["dnd", "silent", "mute", "do not disturb", "history", "не турбувати", "тихий режим", "історія"]
    },

    // ================= KEYBOARD =================
    {
        id: "keyboard.current",
        pageId: "keyboard",
        subTab: "",
        titleEn: "Current Keyboard Layout",
        titleUk: "Поточна розкладка клавіатури",
        sectionEn: "Keyboard · Active Layout",
        sectionUk: "Клавіатура · Поточна розкладка",
        icon: "󰌌",
        keywords: ["keyboard", "layout", "xkb", "current", "active", "language", "клавіатура", "розкладка", "мова вводу"]
    },
    {
        id: "keyboard.layouts",
        pageId: "keyboard",
        subTab: "",
        titleEn: "Keyboard Layouts & Languages",
        titleUk: "Список розкладок і мов вводу",
        sectionEn: "Keyboard · Layouts",
        sectionUk: "Клавіатура · Розкладки",
        icon: "󰌌",
        keywords: ["layouts", "add", "ukrainian", "english", "polish", "german", "xkb", "order", "primary", "розкладки", "додати мову", "українська", "англійська"]
    },
    {
        id: "keyboard.hotkey",
        pageId: "keyboard",
        subTab: "",
        titleEn: "Layout Switching Hotkey",
        titleUk: "Гаряча клавіша перемикання розкладки",
        sectionEn: "Keyboard · Hotkey",
        sectionUk: "Клавіатура · Комбінація",
        icon: "󰌓",
        keywords: ["hotkey", "shortcut", "switch", "alt shift", "ctrl shift", "caps lock", "super space", "перемикання", "комбінація", "гаряча клавіша"]
    },
    {
        id: "keyboard.indicator",
        pageId: "keyboard",
        subTab: "",
        titleEn: "Keyboard Indicator & Per-Window Layout",
        titleUk: "Індикатор розкладки на панелі",
        sectionEn: "Keyboard · Panel Indicator",
        sectionUk: "Клавіатура · Індикатор",
        icon: "󰗊",
        keywords: ["indicator", "flag", "code", "topbar", "per window", "індикатор", "прапор", "панель"]
    },

    // ================= DISPLAYS & LOCK SCREEN =================
    {
        id: "monitors.displays",
        pageId: "monitors",
        subTab: "",
        titleEn: "Displays, Resolution, Refresh Rate & Scale",
        titleUk: "Дисплеї, роздільна здатність, герцовка і масштаб",
        sectionEn: "Displays · Monitors",
        sectionUk: "Дисплеї · Монітори",
        icon: "󰍹",
        keywords: ["monitor", "display", "screen", "resolution", "hz", "refresh", "scale", "dpi", "arrange", "монітор", "дисплей", "екран", "роздільна", "масштаб", "герцовка"]
    },
    {
        id: "monitors.multimonitor",
        pageId: "monitors",
        subTab: "",
        titleEn: "Multi-Monitor Mode & Primary Display",
        titleUk: "Режим декількох моніторів і основний дисплей",
        sectionEn: "Displays · Multi-Monitor",
        sectionUk: "Дисплеї · Кілька моніторів",
        icon: "󰍺",
        keywords: ["multi", "multiple", "primary", "main", "topbar screen", "основний монітор", "кілька моніторів", "головний дисплей"]
    },
    {
        id: "monitors.lockscreen",
        pageId: "monitors",
        subTab: "",
        titleEn: "Built-in Lock Screen (WlSessionLock)",
        titleUk: "Вбудований екран блокування",
        sectionEn: "Displays · Lock Screen",
        sectionUk: "Дисплеї · Екран блокування",
        icon: "󰌾",
        keywords: ["lock", "lockscreen", "password", "pam", "hyprlock", "security", "блокування", "екран блокування", "пароль", "заблокувати"]
    },
    {
        id: "monitors.lock_timeout",
        pageId: "monitors",
        subTab: "",
        titleEn: "Auto-Lock Idle Timeout & Suspend Lock",
        titleUk: "Автоблокування при простої та сні",
        sectionEn: "Displays · Lock Screen",
        sectionUk: "Дисплеї · Екран блокування",
        icon: "󰔛",
        keywords: ["timeout", "idle", "auto lock", "suspend", "sleep", "inhibit", "fullscreen", "таймер", "простій", "автоблокування", "сон"]
    },
    {
        id: "monitors.lock_suspend",
        pageId: "monitors",
        subTab: "",
        titleEn: "Lock on Suspend & Inhibit in Fullscreen",
        titleUk: "Блокування при сні та у повноекранному режимі",
        sectionEn: "Displays · Lock Screen",
        sectionUk: "Дисплеї · Екран блокування",
        icon: "󰤄",
        keywords: ["suspend", "sleep", "lid", "fullscreen", "inhibit", "game", "video", "сон", "повноекранний", "блокувати"]
    },

    // ================= CURSOR =================
    {
        id: "cursor.themes",
        pageId: "cursor",
        subTab: "",
        titleEn: "Cursor Theme Selection",
        titleUk: "Вибір теми курсора",
        sectionEn: "Cursor · Themes",
        sectionUk: "Курсор · Теми",
        icon: "󰍽",
        keywords: ["cursor", "pointer", "mouse", "theme", "bibata", "breeze", "xcursor", "hyprcursor", "курсор", "миша", "тема курсора"]
    },
    {
        id: "cursor.size",
        pageId: "cursor",
        subTab: "",
        titleEn: "Cursor Pointer Size (px)",
        titleUk: "Розмір курсора (px)",
        sectionEn: "Cursor · Size",
        sectionUk: "Курсор · Розмір",
        icon: "󰘖",
        keywords: ["cursor", "size", "px", "scale", "24", "32", "розмір курсора", "масштаб курсора"]
    },
    {
        id: "cursor.install",
        pageId: "cursor",
        subTab: "",
        titleEn: "Install Cursor Themes",
        titleUk: "Встановлення тем курсора",
        sectionEn: "Cursor · Install",
        sectionUk: "Курсор · Встановлення",
        icon: "󰇚",
        keywords: ["cursor", "install", "download", "archive", "tar", "встановити курсор", "завантажити"]
    },

    // ================= WALLPAPERS =================
    {
        id: "wallpaper.collection",
        pageId: "wallpaper",
        subTab: "",
        titleEn: "Wallpaper Collection & Folder",
        titleUk: "Колекція та папка шпалер",
        sectionEn: "Wallpapers · Collection",
        sectionUk: "Шпалери · Колекція",
        icon: "󰸉",
        keywords: ["wallpaper", "wallpapers", "background", "folder", "image", "picker", "studio", "шпалери", "обої", "фон", "папка", "картинки"]
    },
    {
        id: "wallpaper.colors",
        pageId: "wallpaper",
        subTab: "",
        titleEn: "Dynamic Colors from Wallpaper (OKLCH)",
        titleUk: "Автоматичні кольори зі шпалер (OKLCH)",
        sectionEn: "Wallpapers · Dynamic Palette",
        sectionUk: "Шпалери · Динамічна палітра",
        icon: "󰏘",
        keywords: ["wallpaper", "colors", "palette", "matugen", "oklch", "auto", "scheme", "vibrant", "accent", "кольори зі шпалер", "палітра", "динамічні кольори", "схема"]
    },
    {
        id: "wallpaper.scheme",
        pageId: "wallpaper",
        subTab: "",
        titleEn: "Palette Scheme Style & Accent Sliders",
        titleUk: "Стиль схеми палітри та повзунки акценту",
        sectionEn: "Wallpapers · Palette Tuning",
        sectionUk: "Шпалери · Налаштування палітри",
        icon: "󰌁",
        keywords: ["scheme", "accurate", "vibrant", "muted", "contrast", "mono", "saturation", "brightness", "точний", "яскравий", "спокійний", "контрастний", "моно", "насиченість"]
    },
    {
        id: "wallpaper.picker",
        pageId: "wallpaper",
        subTab: "",
        titleEn: "Wallpaper Studio Picker (Super + A)",
        titleUk: "Студія вибору шпалер (Super + A)",
        sectionEn: "Wallpapers · Picker",
        sectionUk: "Шпалери · Вибір",
        icon: "󰋩",
        keywords: ["picker", "studio", "carousel", "preview", "super a", "пікер", "студія", "карусель"]
    },
    {
        id: "wallpaper.sync",
        pageId: "wallpaper",
        subTab: "",
        titleEn: "System Theme Sync (Hyprland, GTK, Qt, Terminal)",
        titleUk: "Синхронізація теми системи (Hyprland, GTK, Qt, Термінал)",
        sectionEn: "Wallpapers · System Sync",
        sectionUk: "Шпалери · Синхронізація системи",
        icon: "󰑓",
        keywords: ["sync", "system", "gtk", "qt", "kitty", "terminal", "hyprland", "borders", "matugen", "синхронізація", "термінал", "рамки", "системні кольори"]
    },
    {
        id: "wallpaper.gallery",
        pageId: "wallpaper",
        subTab: "",
        titleEn: "Online Wallpaper Gallery & Official Pack",
        titleUk: "Онлайн-галерея та офіційний пак шпалер",
        sectionEn: "Wallpapers · Gallery",
        sectionUk: "Шпалери · Галерея",
        icon: "󰇚",
        keywords: ["gallery", "online", "pack", "download", "github", "official", "галерея", "онлайн", "пак шпалер", "скачати", "завантажити"]
    },
    {
        id: "wallpaper.transition",
        pageId: "wallpaper",
        subTab: "",
        titleEn: "Wallpaper Fill Mode & GPU Transition",
        titleUk: "Режим заповнення та GPU-перехід шпалер",
        sectionEn: "Wallpapers · Transition",
        sectionUk: "Шпалери · Перехід",
        icon: "󰑮",
        keywords: ["fill", "fit", "center", "tile", "transition", "fade", "wipe", "circle", "shader", "заповнення", "перехід", "анімація шпалер"]
    },

    // ================= WIDGETS =================
    {
        id: "widgets.desktop_icons",
        pageId: "widgets",
        subTab: "",
        titleEn: "Desktop Icons & Context Menu",
        titleUk: "Іконки робочого столу та меню ПКМ",
        sectionEn: "Widgets · Desktop",
        sectionUk: "Віджети · Робочий стіл",
        icon: "󰍹",
        keywords: ["desktop", "icons", "files", "folders", "trash", "grid", "sort", "thumbnails", "hidden", "context menu", "іконки", "робочий стіл", "стільниця", "файли", "папки", "кошик", "сітка", "сортування", "мініатюри"]
    },
    {
        id: "widgets.catalog",
        pageId: "widgets",
        subTab: "",
        titleEn: "Desktop Widgets Catalog",
        titleUk: "Каталог віджетів робочого столу",
        sectionEn: "Widgets · Catalog",
        sectionUk: "Віджети · Каталог",
        icon: "󰘦",
        keywords: ["widgets", "desktop", "catalog", "add", "clock", "weather", "lyrics", "notes", "віджети", "робочий стіл", "каталог", "додати віджет"]
    },
    {
        id: "widgets.instances",
        pageId: "widgets",
        subTab: "",
        titleEn: "My Active Widgets & Edit Mode",
        titleUk: "Мої віджети та режим редагування",
        sectionEn: "Widgets · Active",
        sectionUk: "Віджети · Активні",
        icon: "󰏫",
        keywords: ["my widgets", "edit", "move", "position", "configure", "remove", "мої віджети", "редагувати", "перемістити"]
    },

    // ================= ANIMATIONS =================
    {
        id: "animations.general",
        pageId: "animations",
        subTab: "",
        titleEn: "Enable Animations & Global Speed",
        titleUk: "Увімкнення анімацій та загальна швидкість",
        sectionEn: "Animations · General",
        sectionUk: "Анімації · Загальні",
        icon: "󰑮",
        keywords: ["animations", "speed", "duration", "fast", "slow", "disable", "reduce motion", "анімації", "швидкість", "плавність", "вимкнути анімації"]
    },
    {
        id: "animations.curve",
        pageId: "animations",
        subTab: "",
        titleEn: "Animation Curve (Standard / Spring)",
        titleUk: "Тип поведінки анімацій (Стандарт / Пружина)",
        sectionEn: "Animations · Curve",
        sectionUk: "Анімації · Поведінка",
        icon: "󰕠",
        keywords: ["spring", "standard", "easing", "bounce", "overshoot", "curve", "пружина", "стандарт", "крива"]
    },
    {
        id: "animations.categories",
        pageId: "animations",
        subTab: "",
        titleEn: "Per-Category Animation Timings",
        titleUk: "Швидкість анімацій за категоріями",
        sectionEn: "Animations · Categories",
        sectionUk: "Анімації · Категорії",
        icon: "󰔛",
        keywords: ["category", "popup", "window", "hover", "osd", "timing", "категорії", "вікна", "попапи"]
    },

    // ================= LANGUAGE & FONTS =================
    {
        id: "language.interface",
        pageId: "language",
        subTab: "",
        titleEn: "Interface Language (Ukrainian / English)",
        titleUk: "Мова інтерфейсу (Українська / English)",
        sectionEn: "Language & Fonts · Interface",
        sectionUk: "Мова і шрифти · Інтерфейс",
        icon: "󰗊",
        keywords: ["language", "locale", "ukrainian", "english", "translation", "i18n", "мова", "українська", "англійська", "переклад"]
    },
    {
        id: "language.fonts",
        pageId: "language",
        subTab: "",
        titleEn: "Interface Fonts & Weight Presets",
        titleUk: "Шрифти інтерфейсу та пресети жирності",
        sectionEn: "Language & Fonts · Typography",
        sectionUk: "Мова і шрифти · Типографіка",
        icon: "󰛖",
        keywords: ["font", "fonts", "typography", "bold", "weight", "preset", "custom font", "шрифт", "шрифти", "жирний", "щільний", "типографіка"]
    },

    // ================= ABOUT =================
    {
        id: "about.updates",
        pageId: "about",
        subTab: "",
        titleEn: "Version & Check for Updates",
        titleUk: "Версія та перевірка оновлень",
        sectionEn: "About · Updates",
        sectionUk: "Про оболонку · Оновлення",
        icon: "󰚰",
        keywords: ["version", "update", "updates", "release", "github", "changelog", "версія", "оновлення", "реліз"]
    },
    {
        id: "about.screenshot_mode",
        pageId: "about",
        subTab: "",
        titleEn: "Screenshot Mode (Keep Popups Open)",
        titleUk: "Режим скріншотів (не закривати вікна)",
        sectionEn: "About · Tools",
        sectionUk: "Про оболонку · Інструменти",
        icon: "󰄀",
        keywords: ["screenshot", "capture", "keep open", "demo", "showcase", "скріншот", "знімок", "режим скріншотів"]
    },
    {
        id: "about.screen_record",
        pageId: "about",
        subTab: "",
        titleEn: "Screen Recording (Folder, FPS, Audio, Backend)",
        titleUk: "Запис екрана (папка, FPS, звук, бекенд)",
        sectionEn: "About · Tools",
        sectionUk: "Про оболонку · Інструменти",
        icon: "󰑋",
        keywords: ["screen record", "recording", "video", "mp4", "wf-recorder", "gpu-screen-recorder", "fps", "audio", "mic", "folder", "save dir", "keystrokes", "запис екрана", "запис відео", "відео", "папка збереження", "звук", "мікрофон", "рекордер"]
    },
    {
        id: "about.keybinds",
        pageId: "about",
        subTab: "",
        titleEn: "Keyboard Shortcuts & Keybinds",
        titleUk: "Гарячі клавіші оболонки",
        sectionEn: "About · Keybinds",
        sectionUk: "Про оболонку · Гарячі клавіші",
        icon: "󰌌",
        keywords: ["keybinds", "shortcuts", "hotkeys", "super", "binds", "hyprland", "гарячі клавіші", "бінди", "шорткати", "комбінації"]
    }
];

function normalize(str) {
    if (str === undefined || str === null)
        return "";
    return String(str)
        .toLowerCase()
        .replace(/ё/g, "е")
        .replace(/['’`ʼ"]/g, "")
        .replace(/[·•\/\\|,;:()\[\]{}\-_+=]+/g, " ")
        .replace(/\s+/g, " ")
        .trim();
}

// Оптимальна відстань Дамерау-Левенштейна (OSA) з раннім відсіканням по maxDist
function damerauLevenshtein(a, b, maxDist) {
    var la = a.length;
    var lb = b.length;
    if (Math.abs(la - lb) > maxDist)
        return maxDist + 1;
    if (la === 0) return lb;
    if (lb === 0) return la;

    var prev2 = new Array(lb + 1);
    var prev1 = new Array(lb + 1);
    var curr = new Array(lb + 1);

    for (var j = 0; j <= lb; ++j)
        prev1[j] = j;

    for (var i = 1; i <= la; ++i) {
        curr[0] = i;
        var rowMin = i;
        var ca = a.charCodeAt(i - 1);
        for (var k = 1; k <= lb; ++k) {
            var cb = b.charCodeAt(k - 1);
            var cost = (ca === cb) ? 0 : 1;
            var del = prev1[k] + 1;
            var ins = curr[k - 1] + 1;
            var sub = prev1[k - 1] + cost;
            var best = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
            if (i > 1 && k > 1 && ca === b.charCodeAt(k - 2) && a.charCodeAt(i - 2) === cb) {
                var trans = prev2[k - 2] + 1;
                if (trans < best)
                    best = trans;
            }
            curr[k] = best;
            if (best < rowMin)
                rowMin = best;
        }
        if (rowMin > maxDist)
            return maxDist + 1;
        var tmp = prev2;
        prev2 = prev1;
        prev1 = curr;
        curr = tmp;
    }
    return prev1[lb];
}

function isSubsequence(needle, haystack) {
    var ni = 0;
    var nl = needle.length;
    var hl = haystack.length;
    if (nl === 0 || nl > hl)
        return false;
    for (var hi = 0; hi < hl && ni < nl; ++hi) {
        if (haystack.charCodeAt(hi) === needle.charCodeAt(ni))
            ni++;
    }
    return ni === nl;
}

function scoreTokenAgainstWord(token, word) {
    if (!token || !word)
        return 0;
    if (word === token)
        return 135;
    if (word.indexOf(token) === 0)
        return 115;
    var idx = word.indexOf(token);
    if (idx > 0)
        return 82 - Math.min(18, idx);

    var tLen = token.length;
    var wLen = word.length;
    if (tLen >= 3 && wLen >= 3) {
        var maxD = tLen >= 6 ? 2 : 1;
        // Повне порівняння слів
        var dFull = damerauLevenshtein(token, word, maxD);
        if (dFull <= maxD)
            return dFull === 1 ? 76 : 54;

        // Префіксне порівняння (ловить "прозоріст" -> "прозорість", "wallpapr" -> "wallpapers")
        if (wLen > tLen) {
            var prefLen = Math.min(wLen, tLen + 1);
            var dPref = damerauLevenshtein(token, word.substring(0, prefLen), maxD);
            if (dPref <= maxD)
                return dPref === 0 ? 110 : (dPref === 1 ? 74 : 50);
            var dSame = damerauLevenshtein(token, word.substring(0, tLen), maxD);
            if (dSame <= maxD)
                return dSame === 0 ? 112 : (dSame === 1 ? 72 : 48);
        }
    }

    if (tLen >= 3 && isSubsequence(token, word))
        return 40;
    return 0;
}

// Попередньо нормалізований індекс каталогу (будується 1 раз за сесію)
var _indexed = null;

function _ensureIndex() {
    if (_indexed !== null)
        return _indexed;
    var out = [];
    for (var i = 0; i < SETTINGS_CATALOG.length; ++i) {
        var entry = SETTINGS_CATALOG[i];
        var tEn = normalize(entry.titleEn);
        var tUk = normalize(entry.titleUk);
        var sEn = normalize(entry.sectionEn);
        var sUk = normalize(entry.sectionUk);
        var titleWords = (tEn + " " + tUk).split(" ").filter(function(w) { return w.length > 0; });
        var metaWords = (sEn + " " + sUk + " " + normalize(entry.pageId)).split(" ").filter(function(w) { return w.length > 0; });
        var kwWords = [];
        var kws = entry.keywords || [];
        for (var k = 0; k < kws.length; ++k) {
            var parts = normalize(kws[k]).split(" ");
            for (var p = 0; p < parts.length; ++p) {
                if (parts[p].length > 0)
                    kwWords.push(parts[p]);
            }
        }
        out.push({
            entry: entry,
            tEn: tEn,
            tUk: tUk,
            fullText: tEn + " " + tUk + " " + sEn + " " + sUk,
            titleWords: titleWords,
            metaWords: metaWords,
            kwWords: kwWords
        });
    }
    _indexed = out;
    return out;
}

function escapeHtml(text) {
    return String(text || "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;");
}

function highlightTitle(rawTitle, tokens, accentHex) {
    var title = String(rawTitle || "");
    if (!tokens || tokens.length === 0 || title === "")
        return escapeHtml(title);

    var lower = title.toLowerCase();
    var marks = new Array(title.length);
    for (var i = 0; i < title.length; ++i)
        marks[i] = false;

    for (var t = 0; t < tokens.length; ++t) {
        var tok = tokens[t];
        if (!tok || tok.length === 0)
            continue;
        var pos = lower.indexOf(tok);
        if (pos !== -1) {
            for (var p = pos; p < pos + tok.length && p < title.length; ++p)
                marks[p] = true;
        }
    }

    var colorAttr = accentHex ? (' style="color:' + accentHex + ';"') : "";
    var out = "";
    var inMark = false;
    for (var c = 0; c < title.length; ++c) {
        if (marks[c] && !inMark) {
            out += "<b" + colorAttr + ">";
            inMark = true;
        } else if (!marks[c] && inMark) {
            out += "</b>";
            inMark = false;
        }
        out += escapeHtml(title.charAt(c));
    }
    if (inMark)
        out += "</b>";
    return out;
}

function searchSettings(query, lang, limit, accentHex) {
    var normQuery = normalize(query);
    if (normQuery === "")
        return [];

    var isUk = String(lang || "uk").toLowerCase().indexOf("en") !== 0;
    var maxItems = (limit !== undefined && limit > 0) ? limit : 20;
    var tokens = normQuery.split(" ").filter(function(w) { return w.length > 0; });
    if (tokens.length === 0)
        return [];

    var idx = _ensureIndex();
    var results = [];

    for (var i = 0; i < idx.length; ++i) {
        var item = idx[i];
        var total = 0;
        var matchedTokens = 0;
        var titleHits = 0;

        // Бонус за точне входження всієї фрази
        if (item.tUk.indexOf(normQuery) !== -1 || item.tEn.indexOf(normQuery) !== -1) {
            total += 45;
        } else if (item.fullText.indexOf(normQuery) !== -1) {
            total += 20;
        }

        for (var t = 0; t < tokens.length; ++t) {
            var tok = tokens[t];
            var bestTitle = 0;
            for (var tw = 0; tw < item.titleWords.length; ++tw) {
                var scT = scoreTokenAgainstWord(tok, item.titleWords[tw]);
                if (scT > bestTitle)
                    bestTitle = scT;
            }

            var bestKw = 0;
            for (var kw = 0; kw < item.kwWords.length; ++kw) {
                var scK = scoreTokenAgainstWord(tok, item.kwWords[kw]);
                if (scK > bestKw)
                    bestKw = scK;
            }

            var bestMeta = 0;
            for (var mw = 0; mw < item.metaWords.length; ++mw) {
                var scM = scoreTokenAgainstWord(tok, item.metaWords[mw]);
                if (scM > bestMeta)
                    bestMeta = scM;
            }

            // Пріоритет: заголовок > ключові слова > секція/вкладка
            var weightedTitle = bestTitle > 0 ? bestTitle + 28 : 0;
            var weightedKw = bestKw > 0 ? bestKw + 6 : 0;
            var weightedMeta = bestMeta > 0 ? Math.round(bestMeta * 0.85) : 0;
            var best = Math.max(weightedTitle, Math.max(weightedKw, weightedMeta));

            if (best > 0) {
                matchedTokens++;
                total += best;
                if (bestTitle >= 60)
                    titleHits++;
            }
        }

        // Усі токени запиту мають збігтися (якщо більше 1 слова — мінімум 100% для 2 слів, або ≥66% для 3+)
        var minRequired = tokens.length <= 2 ? tokens.length : Math.ceil(tokens.length * 0.67);
        if (matchedTokens < minRequired)
            continue;

        if (titleHits === tokens.length)
            total += 24;

        var e = item.entry;
        var pm = PAGE_META[e.pageId] || { en: e.pageId, uk: e.pageId, icon: e.icon };
        var title = isUk ? e.titleUk : e.titleEn;
        var section = isUk ? e.sectionUk : e.sectionEn;
        var pageLabel = isUk ? pm.uk : pm.en;

        results.push({
            id: e.id,
            pageId: e.pageId,
            subTab: e.subTab || "",
            title: title,
            titleEn: e.titleEn,
            titleUk: e.titleUk,
            highlightedTitle: highlightTitle(title, tokens, accentHex),
            section: section,
            pageLabel: pageLabel,
            icon: e.icon || pm.icon || "󰒓",
            score: total
        });
    }

    results.sort(function(a, b) {
        if (b.score !== a.score)
            return b.score - a.score;
        return String(a.title).localeCompare(String(b.title));
    });

    if (results.length > maxItems)
        results.length = maxItems;
    return results;
}

function catalogCount() {
    return SETTINGS_CATALOG.length;
}
