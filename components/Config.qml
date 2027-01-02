pragma Singleton
import QtQuick 2.15
import Quickshell
import Quickshell.Io

QtObject {
    id: root
    // Absolute path to the JSON config file (legacy shellDir or XDG configDir)
    property string configPath: Paths.configDir + "/settings.json"

    // ----- Default configuration structure -----
    property var defaults: ({
        "Interface": {
            // Мова інтерфейсу QuickShellUA ("uk" | "en").
            // Не впливає на розкладки клавіатури (секція Keyboard).
            "language": "uk",
            // Режим скріншотів: не закривати вікна та popup-меню при втраті фокусу.
            "screenshotMode": false,
            // Режим показу на відео (OBS): вимикає no_screen_share, авто-DND та автоблюр.
            "videoShowcaseMode": false,
            // Майстер першого запуску вимкнено: оболонка стартує одразу на готовий робочий стіл.
            "onboardingCompleted": true
        },
        "Typography": {
            // clean | bold_ui | serif_bold | expressive | mono | mono_bold | serif_clean | condensed | soft_ui | expressive_bold
            "fontPreset": "clean"
        },
        "Panel": {
            "height": 40,
            "margin": 6,
            "marginTop": 6,
            "marginLeft": 10,
            "marginRight": 10,
            "radius": 20,
            "islandRadius": 20,
            "background": false,
            // Стиль панелі: "islands" (окремі острівці-капсули) | "solid" (суцільна смуга)
            "barStyle": "islands",
            "blockSpacing": 8,
            "islandPadH": 10,
            "islandSpacing": 6,
            "maxWidth": 0,
            "density": "normal",
            // Положение панели: top | bottom | left | right
            "position": "top",
            // Автоскрытие панели
            "autoHide": false,
            "autoHideDelay": 300,
            "autoHideShowDelay": 150,
            "autoHideEdgeZone": 10,
            // Активный пресет оформления панели ("Default" … "Custom" = ручные настройки)
            "preset": "Default",
            // Стиль індикатора робочих столів:
            // smart | dots | segments | blocks | bars
            "workspaceStyle": "smart",
            // Визуальные дополнения пресетов
            "shadow": true,
            "blur": false,
            "autoContrast": true,
            // Раскладка конструктора панели: левая, центральная, правая зоны и отключённые
            "layout": {
                "left": [
                    { "id": "workspaces", "size": "normal", "display": "both" }
                ],
                "center": [
                    { "id": "clock", "size": "normal", "display": "both" }
                ],
                "right": [
                    { "id": "wifi", "size": "normal", "display": "icon" },
                    { "id": "bluetooth", "size": "normal", "display": "icon" },
                    { "id": "volume", "size": "normal", "display": "icon" },
                    { "id": "keyboardlayout", "size": "normal", "display": "both" },
                    { "id": "notifications", "size": "normal", "display": "icon" },
                    { "id": "tray", "size": "normal", "display": "icon" },
                    { "id": "ai", "size": "normal", "display": "icon" }
                ],
                "disabled": [
                    { "id": "activewindow", "size": "normal", "display": "both" },
                    { "id": "scratchpad", "size": "normal", "display": "icon" },
                    { "id": "mediaplayer", "size": "normal", "display": "both",
                      "showArt": true, "showArtist": true, "showTitle": true,
                      "showControls": true, "maxTitleLength": 28,
                      "titleWidth": 0, "coverSize": 0 }
                ]
            }
        },
        "Theme": {
            "background": "#171108",
            "surface": "#302414",
            "accent": "#d6aa5c",
            "secondaryAccent": "#9fbd73",
            "text": "#f5eedf",
            "secondaryText": "#b7aa91",
            "border": "#5b4b31",
            "success": "#73cf8d",
            "warning": "#ffc857",
            "error": "#f3808e",
            "opacity": 0.88,
            "gradientEnabled": false,
            "gradientColor1": "#171108",
            "gradientColor2": "#302414",
            "gradientColor3": "",
            "gradientDirection": "horizontal",
            "gradientIntensity": 1.0,
            "gradientApplyBg": false,
            "gradientApplySurf": false,
            "customThemes": {},
            "activeTheme": "Desert Gold",
            "effectsEnabled": true,
            "effectsAutoMode": true,
            "effectsIntensity": 1.0,
            "effectsSpeed": 1.0,
            "effectsParticleCount": 20,
            "effectsPerformanceMode": false,
            "desktopSnowfall": true,
            "winterGarland": false
        },
        "winterAtmosphere": {
            "enabled": false,
            "preset": "festive",
            "intensity": "festive",
            "intensityScale": 0.70,
            "particleMode": "snow",
            "snowfall": true,
            "snowDensity": 0.75,
            "snowSpeed": 1.0,
            "frostGlass": true,
            "winterBokeh": true,
            "garland": true,
            "garlandPalette": "classic",
            "aurora": true,
            "winterMood": true,
            "winterMoodPreset": "arctic_night",
            "winterBaubles": true,
            "winterFestiveDecor": true,
            "winterBarDecor": true
        },
        "Capsule": {
            "idleMode": "clockMedia",
            "expandTrigger": "click",
            "showWeather": true,
            "showWorkspace": true,
            "showQuickControls": true,
            "hideInFullscreen": true,
            "sources": {
                "notifications": true,
                "packages": true,
                "downloads": true,
                "timers": true,
                "ai": true
            }
        },
        "BarVisualizer": {
            "style": "wave",
            "width": 110,
            "hideWhenIdle": true,
            "hideInFullscreen": true
        },
        "Scratchpad": {
            "style": "icons",
            "showEmptySlots": true,
            "slots": [
                { "id": "term",     "label": "Термінал",    "icon": "󰆍", "command": "", "enabled": true },
                { "id": "telegram", "label": "Telegram",    "icon": "󰍡", "command": "", "enabled": true },
                { "id": "notes",    "label": "Нотатки",     "icon": "󰠮", "command": "", "enabled": true },
                { "id": "calc",     "label": "Калькулятор", "icon": "󰃬", "command": "", "enabled": true }
            ]
        },
        "workspaceProfiles": [
            { "id": "code",   "name": "Код",        "icon": "󰨞", "apps": [] },
            { "id": "stream", "name": "Стрім",      "icon": "󰑋", "apps": [] },
            { "id": "chill",  "name": "Відпочинок", "icon": "󰊗", "apps": [] }
        ],
        "Diagnostics": {
            "memoryPressureMonitor": false,
            "memoryPressureThresholdMiB": 420
        },
        "Shot": {
            "enableRedactTool": true,
            "redactBlockSize": 14
        },
        "Keystroke": {
            "enabled": false,
            "shortcutsOnly": true,
            "autoOnRecord": false
        },
        "Animations": {
            "enabled": true,
            "preset": "snappy",
            "syncHyprland": true,
            "duration": 125,
            "springEnabled": false,
            "springStiffness": 150,
            "springDamping": 18,
            "overshoot": 1.05,
            "window": 1.0,
            "popup": 1.0,
            "element": 1.0,
            "tab": 1.0,
            "hover": 1.0,
            "panel": 1.0
        },
        "Notifications": {
            "dnd": false,
            "privacyAutoDnd": true,
            // Notification Center 2.0: візуальний пресет тостів
            // (colorif | glass | minimal | solid)
            "style": "colorif",
            // Кут появи тостів (top-left | top-right | bottom-left | bottom-right)
            "position": "top-right",
            // Розмір карток/шрифтів/відступів (compact | normal | large)
            "size": "normal",
            // Тривалість показу тоста, мс (1с..30с; застосунок може задати коротший)
            "duration": 5000,
            // Проміжок між тостами, px
            "gap": 8,
            // Максимум одночасних тостів (з урахуванням висоти екрана)
            "maxVisible": 3,
            // Відступ тостів від країв екрана (з урахуванням геометрії панелі), px
            "margin": 12
        },
        "Osd": {
            "enabled": true,
            "position": "bottom",
            "timeout": 1800,
            "showVolume": true,
            "showMic": true,
            "showBrightness": true,
            "showKeyboardLayout": true,
            "showLockKeys": true,
            "showPowerProfile": true
        },
        "Updates": {
            // Останній стан перевірки оновлень QuickShellUA (метадані)
            // та налаштування UpdateMonitorService.
            "lastCheck": 0,
            "latestVersion": "",
            "releaseUrl": "",
            "lastStatus": "",
            "enabled": true,
            "intervalHours": 72,
            "quietWindowEnabled": true
        },
        "Cursor": {
            // Остання застосована тема/розмір. Порожній theme = ще не застосовували.
            "theme": "",
            "size": 24
        },
        "Keyboard": {
            // Активні XKB-розкладки в порядку перемикання; перша — основна.
            "layouts": ["us", "ua"],
            // Пресет: alt_shift | super_space | ctrl_shift | caps_lock | custom
            "hotkey": "alt_shift",
            // Канонічна комбінація для hotkey === "custom" (напр. "SUPER + ALT + K")
            "customShortcut": "",
            // Глобальний перемикач індикатора мови на панелі
            "indicatorEnabled": true
        },
        "Widgets": {
            "workspaces": true,
            "clock": true,
            "volume": true,
            "bluetooth": true,
            "ai": true
        },
        "Monitors": {
            // Режим декількох моніторів: TopBar закріплюється за основним.
            "multiMonitorMode": false,
            // Ім'я connector'а (реальний ідентифікатор, наприклад "HDMI-A-1").
            // Порожній рядок = основний ще не обрано.
            "primary": ""
        },
        // Налаштування медіаплеєра (вкладка «Медіаплеєр»).
        // TopBar-блок (розмір, обкладинка, назва, кнопки) живе у Panel.layout
        // як звичайний LEGO-модуль; тут — лише Lyrics і поведінка.
        // Геометрія popup фіксована в MediaPlayerPanel і не дублюється тут.
        "MediaPlayer": {
            // ---- Lyrics ----
            "lyricsEnabled": true,
            "lyricsAutoFetch": true,
            "lyricsHeight": 112,
            // ---- Lyrics Presets: оформлення тексту ----
            // Активний пресет (classic | karaoke | minimal | glass) та його
            // параметри: користувач може відійти від пресета — тоді значення
            // відрізняються від дефолтів пресета (стан «custom»).
            "lyricsPreset": "classic",
            "lyricsFontSize": 11,
            "lyricsTextColor": "",
            "lyricsActiveColor": "",
            "lyricsBgOpacity": 0.6,
            "lyricsAlign": "center",
            "lyricsLineSpacing": 1.25,
            // ---- Поведінка ----
            "openOnClick": true,
            "closeOnEscape": true,
            // ---- GPU Аудіо-візуалізатор (bars | mirror | wave) ----
            "visualizerEnabled": true,
            "visualizerStyle": "bars"
        },
        "Wallpaper": {
            // Папка колекції (лише вона сканується, maxdepth 1).
            // Порожнє значення = папку обирає користувач через системний діалог.
            "folder": "",
            // "All" або ім'я конкретного виходу Hyprland
            "monitor": "All",
            // fill | fit | stretch | center
            "fillMode": "fill",
            // Останні успішно застосовані обої (для відновлення після запуску)
            "currentPath": "",
            "currentMonitor": "All",
            "restoreOnStartup": true,
            "openOnStartup": false,
            "autoColors": false,
            "systemThemeSync": false,
            "systemThemeTargets": ["hyprland", "gtk", "qt", "terminal", "editor"],
            "paletteScheme": "fidelity",
            "surfaceTint": 0.35,
            "paletteVibrancy": 1.0,
            "seedColor": "",
            "nativeEnabled": true,
            "transitionStyle": "circle",
            "transitionDuration": 650,
            "parallax": true,
            "parallaxStrength": 1.0,
            "monitorPaths": ({})
        },
        "NightLight": {
            "enabled": false,
            "temperature": 4500,
            "gamma": 1.0,
            "scheduleEnabled": false,
            "startHour": 21,
            "startMinute": 0,
            "endHour": 7,
            "endMinute": 0,
            "pauseOnFullscreen": true
        },
        "LockScreen": {
            "enabled": true,
            "timeoutSec": 300,
            "dpmsTimeoutSec": 0,
            "lockOnSuspend": true,
            "inhibitFullscreen": true
        },
        // Мультипровайдерний ІІ (Intelligence). API-ключі тут НЕ зберігаються —
        // вони лежать в окремому ai_secrets.json (chmod 600).
        "Ai": {
            "provider": "openrouter",
            "temperature": 0.5,
            "systemPrompt": "",
            "localBaseUrl": "http://127.0.0.1:1234/v1",
            "customProviders": [],
            "customActive": "",
            "favorites": [],
            "models": ({})
        },
        "SidePanel": {
            "lastTab": "intelligence",
            "weatherCity": "Kyiv",
            "weatherResolvedCity": "",
            "weatherLabel": "",
            "weatherLat": 0.0,
            "weatherLon": 0.0,
            "weatherUnit": "celsius"
        },
        "Audio": {
            "autoPauseOnHeadphoneDisconnect": true,
            "autoPauseOnLock": true,
            "eqPreset": "flat",
            "micDenoise": false
        },
        "Power": {
            "ecoAutoEnabled": true,
            "ecoThreshold": 20
        },
        "Voice": {
            "whisperBin": "",
            "modelPath": "",
            "language": "auto"
        },
        "Display": {
            "autoAdaptDpi": true
        },
        "Dock": {
            "enabled": true,
            "visibilityMode": "autohide",
            "monitorMode": "active",
            "style": "floating",
            "iconSize": 42,
            "bottomMargin": 8,
            "magnificationEnabled": true,
            "magnificationScale": 1.3,
            "showRunningApps": true,
            "showLauncherButton": true,
            "showIndicators": true,
            "pinnedApps": [],
            "pinnedInitialized": false
        },
        "PieMenu": {
            "enabled": true,
            "radius": 104,
            "deadZone": 26,
            "triggerOnRelease": true,
            "actions": [
                { "id": "launcher",   "icon": "󰀻", "labelKey": "piemenu.launcher",   "action": "launcher" },
                { "id": "record",     "icon": "󰑋", "labelKey": "piemenu.record",     "action": "record" },
                { "id": "screenshot", "icon": "󰄀", "labelKey": "piemenu.screenshot", "action": "screenshot" }
            ]
        },
        "ScreenRecord": {
            "saveDir": "",
            "fps": 60,
            "recordAudio": true,
            "recordMic": false,
            "captureMode": "screen",
            "backend": "auto",
            "showKeystrokes": false
        },
        "Palette": {
            "autoExtract": false,
            "harmony": "calm",
            "syncKitty": false,
            "syncGtk": false
        },
        "DesktopIcons": {
            "enabled": true,
            "iconSize": "normal",
            "sortBy": "manual",
            "showHidden": false,
            "showThumbnails": true
        }
    })

    function _deepClone(value) {
        if (value === null || value === undefined || typeof value !== "object")
            return value
        return JSON.parse(JSON.stringify(value))
    }

    // Live configuration (starts with deep clone of defaults, will be merged with saved values)
    property var settings: JSON.parse(JSON.stringify(defaults))

    // Внутренняя защита: true, если UI уже менял настройки раньше,
    // чем асинхронная подгрузка файла завершилась (не даём load-моменту
    // Strict cold-start guard: NO disk writes are allowed until settings.json
    // (or its .last-good.bak fallback) has finished loading from disk.
    property bool _initialLoadComplete: false
    property bool _dirty: false
    property bool _lastGoodBackupTried: false
    property bool _legacyMigrationTried: false
    property string _legacyMigrateBuf: ""
    property var _pendingSetProps: []
    signal initialLoadCompleted()
    // First-run onboarding modal is disabled; Obriy starts directly into Desert Gold desktop.
    property bool isFirstRun: false
    readonly property string lastGoodBackupPath: root.configPath + ".last-good.bak"

    function _replayPendingProps() {
        var queue = root._pendingSetProps || []
        root._pendingSetProps = []
        for (var i = 0; i < queue.length; ++i) {
            var item = queue[i]
            if (item && typeof item.path === "string")
                root.setProp(item.path, item.value)
        }
    }

    function _completeInitialLoad(parsed, fromBackup, rawValidText) {
        if (parsed && typeof parsed === "object") {
            root.settings = root.mergeDefaults(root._migrateLegacy(parsed), root.defaults)
            root.isFirstRun = false
            if (!fromBackup && rawValidText && rawValidText.trim() !== "") {
                lastGoodFile.setText(rawValidText)
            }
        } else {
            root.isFirstRun = false
            root.settings = root._deepClone(root.defaults)
        }
        root._lastGoodBackupTried = false
        root._initialLoadComplete = true
        root._replayPendingProps()
        if (fromBackup || !parsed) {
            root.save()
        }
        root.initialLoadCompleted()
    }

    function _tryRecoverLastGood(reason) {
        if (!root._lastGoodBackupTried) {
            console.warn("Config: " + reason + " – attempting recovery from settings.json.last-good.bak")
            root._lastGoodBackupTried = true
            lastGoodFile.reload()
            return
        }
        // One-time safe migration into XDG dirs when switching to immutable/declarative layout:
        // copies (never moves!) settings.json, palette.json, and widgets.json from ~/.config/quickshell
        // if configDir/settings.json and configDir/.migrated-from-legacy do not exist yet.
        if (!Paths.legacyLayout && !root._legacyMigrationTried) {
            root._legacyMigrationTried = true
            root._legacyMigrateBuf = ""
            _legacyMigrateProc.command = [
                "sh", "-c",
                "CFG_DIR=\"$1\"; STATE_DIR=\"$2\"; LEGACY_DIR=\"$3\"; "
                + "mkdir -p \"$CFG_DIR\" \"$STATE_DIR\" || exit 1; "
                + "if [ ! -f \"$CFG_DIR/settings.json\" ] && [ ! -f \"$CFG_DIR/.migrated-from-legacy\" ] "
                + "   && [ \"$CFG_DIR\" != \"$LEGACY_DIR\" ] && [ -f \"$LEGACY_DIR/settings.json\" ]; then "
                + "  cp -f -- \"$LEGACY_DIR/settings.json\" \"$CFG_DIR/settings.json\"; "
                + "  [ -f \"$LEGACY_DIR/palette.json\" ] && [ ! -f \"$CFG_DIR/palette.json\" ] "
                + "    && cp -f -- \"$LEGACY_DIR/palette.json\" \"$CFG_DIR/palette.json\"; "
                + "  [ -f \"$LEGACY_DIR/widgets.json\" ] && [ ! -f \"$STATE_DIR/widgets.json\" ] "
                + "    && cp -f -- \"$LEGACY_DIR/widgets.json\" \"$STATE_DIR/widgets.json\"; "
                + "  printf 'migrated_from=%s\\n' \"$LEGACY_DIR\" > \"$CFG_DIR/.migrated-from-legacy\"; "
                + "  echo MIGRATED; "
                + "else "
                + "  echo FRESH; "
                + "fi",
                "_",
                Paths.configDir,
                Paths.stateDir,
                Paths.legacyShellConfigDir
            ]
            _legacyMigrateProc.running = true
            return
        }
        console.warn("Config: " + reason + " and no valid last-good backup – initializing defaults")
        root._completeInitialLoad(null, false, "")
    }

    property Process _legacyMigrateProc: Process {
        stdout: SplitParser {
            onRead: function(line) { root._legacyMigrateBuf += line + "\n" }
        }
        onExited: function(code) {
            var res = root._legacyMigrateBuf.trim()
            root._legacyMigrateBuf = ""
            if (code === 0 && res === "MIGRATED") {
                console.info("Config: migrated legacy settings from " + Paths.legacyShellConfigDir + " to " + Paths.configDir)
                cfgFile.reload()
                return
            }
            console.warn("Config: no legacy settings to migrate – initializing defaults")
            root._completeInitialLoad(null, false, "")
        }
    }

    // ----- Safety backup FileView (settings.json.last-good.bak) -----
    property FileView lastGoodFile: FileView {
        path: root.lastGoodBackupPath
        blockLoading: true
        atomicWrites: true
        printErrors: false

        onLoaded: {
            if (!root._lastGoodBackupTried)
                return
            var raw = text()
            if (!raw || raw.trim() === "") {
                root._tryRecoverLastGood("last-good backup is empty")
                return
            }
            try {
                var parsed = JSON.parse(raw)
                if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
                    throw new Error("root is not an object")
                console.warn("Config: recovered settings from settings.json.last-good.bak")
                root._completeInitialLoad(parsed, true, "")
            } catch (e) {
                root._tryRecoverLastGood("last-good backup malformed (" + e + ")")
            }
        }
        onLoadFailed: {
            if (!root._lastGoodBackupTried)
                return
            root._tryRecoverLastGood("last-good backup unavailable")
        }
        onSaveFailed: {
            console.warn("Config: unable to update settings.json.last-good.bak")
        }
    }

    // ----- FileView for atomic read/write (tmp -> rename via QSaveFile) -----
    property FileView cfgFile: FileView {
        path: root.configPath
        blockLoading: true
        atomicWrites: true
        onLoaded: {
            var raw = text()
            if (!raw || raw.trim() === "") {
                root._tryRecoverLastGood("settings.json is empty")
                return
            }
            try {
                var parsed = JSON.parse(raw)
                if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
                    throw new Error("root is not an object")
                root._completeInitialLoad(parsed, false, raw)
            } catch (e) {
                root._tryRecoverLastGood("settings.json malformed (" + e + ")")
            }
        }
        onLoadFailed: {
            root._tryRecoverLastGood("settings.json loadFailed")
        }
        onSaveFailed: {
            console.error("Config: saveFailed")
        }
    }

    // ----- Auto-save debounce timer -----
    property Timer saveTimer: Timer {
        interval: 500
        repeat: false
        onTriggered: root.save()
    }

    // ----- One-time migration of old semantics -----
    // islandRadius: 0 раньше означало "як Panel.radius"; после разделения радиусов
    // 0 = квадратные углы. Пользовательское 0 пришло из дефолта прошлой версии,
    // поэтому поднимаем его до дефолтного радиуса, НО только для файлов старого
    // поколения (без ключа background): как только любые изменения сохранят файл
    // (в нём появится background), повторная миграция не сработает и
    // осознанное значение 0 сохранится.
    function _migrateLegacy(parsed) {
        // First-run onboarding modal is disabled across all installs/upgrades.
        // If an unfinished v3.0.0 first-run settings.json left the untouched legacy blue Mocha
        // default behind (onboardingCompleted === false, activeTheme === "", exact Mocha hexes),
        // seamlessly upgrade it to Obriy's default Desert Gold palette without touching user themes.
        if (parsed && typeof parsed === "object") {
            var hadUnfinishedOnboarding = (parsed.Interface && parsed.Interface.onboardingCompleted === false)
            if (!parsed.Interface || typeof parsed.Interface !== "object")
                parsed.Interface = {}
            parsed.Interface.onboardingCompleted = true

            if (hadUnfinishedOnboarding && parsed.Theme && typeof parsed.Theme === "object") {
                var actTheme = String(parsed.Theme.activeTheme || "").trim()
                var bgLow = String(parsed.Theme.background || "").toLowerCase()
                var surfLow = String(parsed.Theme.surface || "").toLowerCase()
                var accLow = String(parsed.Theme.accent || "").toLowerCase()
                if (actTheme === "" && bgLow === "#11111b" && surfLow === "#313244" && accLow === "#89b4fa") {
                    parsed.Theme.background = defaults.Theme.background
                    parsed.Theme.surface = defaults.Theme.surface
                    parsed.Theme.accent = defaults.Theme.accent
                    parsed.Theme.secondaryAccent = defaults.Theme.secondaryAccent
                    parsed.Theme.text = defaults.Theme.text
                    parsed.Theme.secondaryText = defaults.Theme.secondaryText
                    parsed.Theme.border = defaults.Theme.border
                    parsed.Theme.success = defaults.Theme.success
                    parsed.Theme.warning = defaults.Theme.warning
                    parsed.Theme.error = defaults.Theme.error
                    parsed.Theme.opacity = defaults.Theme.opacity
                    parsed.Theme.gradientColor1 = defaults.Theme.gradientColor1
                    parsed.Theme.gradientColor2 = defaults.Theme.gradientColor2
                    parsed.Theme.activeTheme = defaults.Theme.activeTheme
                }
            }
        }
        // Main Dashboard видалено: прибираємо застарілі секції зі старих конфігів.
        if (parsed) {
            if (parsed.Dashboard !== undefined)
                delete parsed.Dashboard
            if (parsed.Widgets && parsed.Widgets.dashboard !== undefined)
                delete parsed.Widgets.dashboard
            // Застарілий зимовий кліпарт (сніговики, бурульки, снігові шапки) видалено:
            // тихо ігноруємо й очищуємо старі ключі без помилок і попереджень.
            if (parsed.winterAtmosphere && typeof parsed.winterAtmosphere === "object") {
                if ("snowmen" in parsed.winterAtmosphere)
                    delete parsed.winterAtmosphere.snowmen
                if ("frostCaps" in parsed.winterAtmosphere)
                    delete parsed.winterAtmosphere.frostCaps
                if ("icicles" in parsed.winterAtmosphere)
                    delete parsed.winterAtmosphere.icicles
                if (parsed.winterAtmosphere.intensityScale === undefined && parsed.winterAtmosphere.intensity !== undefined) {
                    var oldInt = String(parsed.winterAtmosphere.intensity)
                    parsed.winterAtmosphere.intensityScale = oldInt === "gentle" ? 0.45 : (oldInt === "max" ? 1.0 : 0.70)
                }
            }
        }
        if (parsed && parsed.Panel
                && !("background" in parsed.Panel)
                && "islandRadius" in parsed.Panel
                && parsed.Panel.islandRadius === 0) {
            parsed.Panel.islandRadius = defaults.Panel.islandRadius
        }
        // Нові кольори палітри: для старих файлів без них підбираємо
        // контрастні text/border для світлого фону, не ламаючи старі теми.
        if (parsed && parsed.Theme) {
            var bg = String(parsed.Theme.background || "")
            if (!("text" in parsed.Theme) || !("secondaryText" in parsed.Theme)
                    || !("border" in parsed.Theme)) {
                var light = false
                if (/^#[0-9A-Fa-f]{6}$/.test(bg)) {
                    var r = parseInt(bg.substr(1, 2), 16) / 255
                    var g = parseInt(bg.substr(3, 2), 16) / 255
                    var b = parseInt(bg.substr(5, 2), 16) / 255
                    light = (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.5
                }
                if (!("text" in parsed.Theme))
                    parsed.Theme.text = light ? "#1e1e2e" : defaults.Theme.text
                if (!("secondaryText" in parsed.Theme))
                    parsed.Theme.secondaryText = light ? "#5c5f77" : defaults.Theme.secondaryText
                if (!("border" in parsed.Theme))
                    parsed.Theme.border = light ? "#ccd0da" : defaults.Theme.border
            }
        }
        // Раскладка конструктора панели: если в старом файле нет layout
        if (parsed && parsed.Panel && !parsed.Panel.layout) {
            var defLayout = root.getPresetLayout("Classic")
            if (parsed.Widgets) {
                var znList = ["left", "center", "right"]
                var widMap = {
                    "workspaces": parsed.Widgets.workspaces,
                    "clock": parsed.Widgets.clock,
                    "volume": parsed.Widgets.volume,
                    "bluetooth": parsed.Widgets.bluetooth,
                    "ai": parsed.Widgets.ai
                }
                for (var z = 0; z < znList.length; z++) {
                    var zn = znList[z]
                    var kept = []
                    for (var m = 0; m < defLayout[zn].length; m++) {
                        var it = defLayout[zn][m]
                        if (widMap[it.id] === false) {
                            it.enabled = false
                            defLayout.disabled.push(it)
                        } else {
                            kept.push(it)
                        }
                    }
                    defLayout[zn] = kept
                }
            }
            parsed.Panel.layout = defLayout
        }
        // C-01: старі файли зберігали множники анімацій у масштабі слайдера
        // (×100: значення 25…200 замість 0.25…2.0), бо UI показував
        // Config.X * 100, а onMoved писав сиру позицію слайдера.
        // Ділимо явно позагрозованим значенням (> 5) на 100 і клампимо;
        // після поділу результат завжди ≤ 2.0 < 5, тож повторна міграція
        // не змінює файл (idempotent). Ключі ms/стiffness/damping не торкаємо.
        var animKeys = ["overshoot", "window", "popup", "element", "tab", "hover", "panel"]
        if (parsed && parsed.Animations) {
            for (var ak = 0; ak < animKeys.length; ++ak) {
                var av = Number(parsed.Animations[animKeys[ak]])
                if (!isNaN(av) && av > 5) {
                    parsed.Animations[animKeys[ak]] = Math.min(2.0, Math.max(0.25, av / 100))
                }
            }
        }
        // Індикатор мови: для старих файлів без модуля keyboardlayout додаємо
        // його в активну зону (поруч із годинником), не чіпаючи інші модулі.
        // Якщо модуль уже є (навіть у disabled) — користувацький вибір зберігається.
        if (parsed && parsed.Panel && parsed.Panel.layout) {
            var kbLayout = parsed.Panel.layout
            var kbZones = ["left", "center", "right", "disabled"]
            var hasKbModule = false
            for (var kbz = 0; kbz < kbZones.length; ++kbz) {
                var kbList = kbLayout[kbZones[kbz]]
                if (Array.isArray(kbList)) {
                    for (var kbi = 0; kbi < kbList.length; ++kbi) {
                        if (kbList[kbi] && kbList[kbi].id === "keyboardlayout")
                            hasKbModule = true
                    }
                }
            }
            if (!hasKbModule) {
                var kbMod = { "id": "keyboardlayout", "size": "normal", "display": "both", "enabled": true }
                var kbTargetZone = "right"
                var kbInsertIdx = Array.isArray(kbLayout.right) ? kbLayout.right.length : 0
                if (Array.isArray(kbLayout.center)) {
                    for (var kbc = 0; kbc < kbLayout.center.length; ++kbc) {
                        if (kbLayout.center[kbc] && kbLayout.center[kbc].id === "clock") {
                            kbTargetZone = "center"
                            kbInsertIdx = kbc + 1
                            break
                        }
                    }
                }
                if (!Array.isArray(kbLayout[kbTargetZone]))
                    kbLayout[kbTargetZone] = []
                kbLayout[kbTargetZone].splice(kbInsertIdx, 0, kbMod)
            }
        }
        return parsed
    }

    // ----- Пресеты конструктора панели -----
    function getPresetLayout(name) {
        if (name === "Minimal") {
            return {
                "left": [
                    { "id": "workspaces", "size": "compact", "display": "icon", "enabled": true }
                ],
                "center": [
                    { "id": "clock", "size": "compact", "display": "text", "enabled": true }
                ],
                "right": [
                    { "id": "keyboardlayout", "size": "compact", "display": "text", "enabled": true },
                    { "id": "volume", "size": "compact", "display": "icon", "enabled": true },
                    { "id": "notifications", "size": "compact", "display": "icon", "enabled": true },
                    { "id": "tray", "size": "compact", "display": "icon", "enabled": true }
                ],
                "disabled": [
                    { "id": "activewindow", "size": "compact", "display": "both", "enabled": false },
                    { "id": "wifi", "size": "compact", "display": "icon", "enabled": false },
                    { "id": "bluetooth", "size": "compact", "display": "icon", "enabled": false },
                    { "id": "ai", "size": "compact", "display": "icon", "enabled": false }
                ]
            }
        } else if (name === "Cyber") {
            return {
                "left": [
                    { "id": "workspaces", "size": "expanded", "display": "both", "enabled": true },
                    { "id": "activewindow", "size": "normal", "display": "both", "enabled": true }
                ],
                "center": [
                    { "id": "clock", "size": "expanded", "display": "both", "enabled": true }
                ],
                "right": [
                    { "id": "wifi", "size": "normal", "display": "both", "enabled": true },
                    { "id": "keyboardlayout", "size": "normal", "display": "both", "enabled": true },
                    { "id": "volume", "size": "normal", "display": "both", "enabled": true },
                    { "id": "bluetooth", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "notifications", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "tray", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "ai", "size": "expanded", "display": "both", "enabled": true }
                ],
                "disabled": []
            }
        } else if (name === "Full Control") {
            return {
                "left": [
                    { "id": "workspaces", "size": "normal", "display": "both", "enabled": true },
                    { "id": "activewindow", "size": "expanded", "display": "both", "enabled": true }
                ],
                "center": [
                    { "id": "clock", "size": "normal", "display": "both", "enabled": true },
                    { "id": "notifications", "size": "normal", "display": "both", "enabled": true }
                ],
                "right": [
                    { "id": "wifi", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "bluetooth", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "volume", "size": "normal", "display": "both", "enabled": true },
                    { "id": "keyboardlayout", "size": "normal", "display": "both", "enabled": true },
                    { "id": "tray", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "ai", "size": "normal", "display": "icon", "enabled": true }
                ],
                "disabled": []
            }
        } else { // "Classic" or default
            return {
                "left": [
                    { "id": "workspaces", "size": "normal", "display": "both", "enabled": true }
                ],
                "center": [
                    { "id": "clock", "size": "normal", "display": "both", "enabled": true }
                ],
                "right": [
                    { "id": "wifi", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "bluetooth", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "volume", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "keyboardlayout", "size": "normal", "display": "both", "enabled": true },
                    { "id": "notifications", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "tray", "size": "normal", "display": "icon", "enabled": true },
                    { "id": "ai", "size": "normal", "display": "icon", "enabled": true }
                ],
                "disabled": [
                    { "id": "activewindow", "size": "normal", "display": "both", "enabled": false }
                ]
            }
        }
    }

    function normalizeLayout(layout) {
        var allIds = ["workspaces", "activewindow", "clock", "capsule", "visualizer", "scratchpad", "vpn", "wifi", "bluetooth", "volume", "notifications", "tray", "ai", "mediaplayer", "keyboardlayout"]
        var res = {
            left: (layout && Array.isArray(layout.left)) ? JSON.parse(JSON.stringify(layout.left)) : [],
            center: (layout && Array.isArray(layout.center)) ? JSON.parse(JSON.stringify(layout.center)) : [],
            right: (layout && Array.isArray(layout.right)) ? JSON.parse(JSON.stringify(layout.right)) : [],
            disabled: (layout && Array.isArray(layout.disabled)) ? JSON.parse(JSON.stringify(layout.disabled)) : []
        }
        var found = {}
        var zones = ["left", "center", "right", "disabled"]
        for (var z = 0; z < zones.length; z++) {
            var zone = zones[z]
            var filtered = []
            for (var i = 0; i < res[zone].length; i++) {
                var mod = res[zone][i]
                if (mod && mod.id && allIds.indexOf(mod.id) >= 0 && !found[mod.id]) {
                    found[mod.id] = true
                    if (!mod.size) mod.size = "normal"
                    if (!mod.display) mod.display = (mod.id === "wifi" || mod.id === "bluetooth" || mod.id === "volume" || mod.id === "tray" || mod.id === "notifications" || mod.id === "ai") ? "icon" : "both"
                    if (mod.id === "mediaplayer") {
                        if (mod.showArt === undefined) mod.showArt = true
                        if (mod.showArtist === undefined) mod.showArtist = true
                        if (mod.showTitle === undefined) mod.showTitle = true
                        if (mod.showControls === undefined) mod.showControls = true
                        if (mod.maxTitleLength === undefined) mod.maxTitleLength = 28
                        // 0 = автоматично за режимом compact/normal/expanded.
                        if (mod.titleWidth === undefined) mod.titleWidth = 0
                        if (mod.coverSize === undefined) mod.coverSize = 0
                    }
                    mod.enabled = (zone !== "disabled")
                    filtered.push(mod)
                }
            }
            res[zone] = filtered
        }
        for (var k = 0; k < allIds.length; k++) {
            var mid = allIds[k]
            if (!found[mid]) {
                var disabledMod = {
                    id: mid,
                    size: "normal",
                    display: (mid === "wifi" || mid === "bluetooth" || mid === "volume" || mid === "tray" || mid === "notifications" || mid === "ai") ? "icon" : "both",
                    enabled: false
                }
                if (mid === "mediaplayer") {
                    disabledMod.showArt = true
                    disabledMod.showArtist = true
                    disabledMod.showTitle = true
                    disabledMod.showControls = true
                    disabledMod.maxTitleLength = 28
                    disabledMod.titleWidth = 0
                    disabledMod.coverSize = 0
                }
                res.disabled.push(disabledMod)
            }
        }
        return res
    }

    function setPanelLayout(layout) {
        var updated = JSON.parse(JSON.stringify(settings))
        if (!updated.Panel) updated.Panel = {}
        var norm = normalizeLayout(layout)
        updated.Panel.layout = norm
        _syncWidgetsFromLayout(norm, updated)
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    // Зміна властивості конкретного LEGO-модуля (наприклад mediaplayer).
    // Використовується і конструктором панелі, і вкладкою «Медіаплеєр»,
    // щоб не дублювати логіку пошуку модуля по зонах.
    function setLayoutModuleProp(id, prop, value) {
        var cur = normalizeLayout(panelLayout)
        var zones = ["left", "center", "right", "disabled"]
        for (var z = 0; z < zones.length; z++) {
            var list = cur[zones[z]]
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].id === id) {
                    list[i][prop] = value
                    setPanelLayout(cur)
                    return true
                }
            }
        }
        return false
    }

    function applyPanelPreset(name) {
        var preset = getPresetLayout(name)
        if (preset) {
            var updated = JSON.parse(JSON.stringify(settings))
            if (!updated.Panel) updated.Panel = {}
            var norm = normalizeLayout(preset)
            updated.Panel.layout = norm
            updated.Panel.preset = name
            _syncWidgetsFromLayout(norm, updated)
            _dirty = true
            settings = updated
            saveTimer.restart()
        }
    }

    function _syncWidgetsFromLayout(layout, updated) {
        if (!updated.Widgets) updated.Widgets = {}
        var activeIds = {}
        var activeZones = ["left", "center", "right"]
        for (var z = 0; z < activeZones.length; z++) {
            var list = layout[activeZones[z]] || []
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].enabled !== false)
                    activeIds[list[i].id] = true
            }
        }
        updated.Widgets.workspaces = !!activeIds["workspaces"]
        updated.Widgets.clock = !!activeIds["clock"]
        updated.Widgets.volume = !!activeIds["volume"]
        updated.Widgets.bluetooth = !!activeIds["bluetooth"]
        updated.Widgets.ai = !!activeIds["ai"]
    }

    // ----- Helper: deep merge (never aliases defaults branches) -----
    function mergeDefaults(source, def) {
        var result = {}
        // 1. Сохраняем все существующие ключи из source (пользовательские данные не теряются)
        if (source && typeof source === "object") {
            for (var key in source) {
                if (!source.hasOwnProperty(key)) continue
                result[key] = root._deepClone(source[key])
            }
        }
        // 2. Дополняем отсутствующие ключи из defaults (deep clone); рекурсивно объединяем вложенные объекты
        if (def && typeof def === "object") {
            for (var dKey in def) {
                if (!def.hasOwnProperty(dKey)) continue
                if (!(dKey in result) || result[dKey] === undefined) {
                    result[dKey] = root._deepClone(def[dKey])
                } else if (typeof def[dKey] === "object" && def[dKey] !== null && !Array.isArray(def[dKey])
                           && typeof result[dKey] === "object" && result[dKey] !== null && !Array.isArray(result[dKey])) {
                    result[dKey] = mergeDefaults(result[dKey], def[dKey])
                }
            }
        }
        return result
    }

    // ----- Save configuration atomically using FileView (QSaveFile tmp -> rename) -----
    function save() {
        if (!root._initialLoadComplete) {
            console.warn("Config: save() blocked before initial load completed")
            return
        }
        var serialized = ""
        try {
            serialized = JSON.stringify(settings, null, 4)
            if (!serialized || serialized.trim().length < 2)
                throw new Error("empty payload")
            JSON.parse(serialized)
        } catch (e) {
            console.error("Config: refusing to save invalid settings JSON:", e)
            return
        }
        cfgFile.setText(serialized)
    }

    function flushSave() {
        if (!root._initialLoadComplete)
            return
        if (saveTimer.running) {
            saveTimer.stop()
            save()
        }
    }

    function reloadFromDisk() {
        saveTimer.stop()
        _dirty = false
        _lastGoodBackupTried = false
        _initialLoadComplete = false
        cfgFile.reload()
        scheduleHyprlandAnimationSync()
    }

    function completeOnboarding() {
        root.isFirstRun = false
        setProp("Interface.onboardingCompleted", true)
        saveTimer.stop()
        save()
    }

    // ----- Reset to defaults (deep clone) -----
    function reset() {
        settings = JSON.parse(JSON.stringify(defaults))
        save()
    }

    // ----- Helper to retrieve default value for a path -----
    function _defaultForPath(path) {
        var parts = path.split(".")
        var node = defaults
        for (var i = 0; i < parts.length; ++i) {
            if (node && node.hasOwnProperty(parts[i])) {
                node = node[parts[i]]
            } else {
                return undefined
            }
        }
        return node
    }

    // ----- Safe generic setter -----
    // Мова інтерфейсу зберігається окремо від налаштувань клавіатури.
    property string interfaceLanguage: (settings && settings.Interface
            && String(settings.Interface.language || "").toLowerCase() === "en")
        ? "en" : "uk"

    function setInterfaceLanguage(lang) {
        var normalized = String(lang === undefined || lang === null ? "" : lang)
            .trim().toLowerCase()
        if (normalized !== "en")
            normalized = "uk"
        setProp("Interface.language", normalized)
    }

    function setProp(path, value) {
        if (typeof path !== "string" || path.length === 0) {
            console.warn("Config: setProp called with empty path")
            return
        }
        var parts = path.split(".")
        var defVal = _defaultForPath(path)
        if (defVal === undefined) {
            console.warn("Config: setProp unknown path '" + path + "', ignoring")
            return
        }
        if (typeof defVal !== typeof value) {
            if (typeof defVal === "number" && typeof value === "string") {
                var num = Number(value)
                if (!isNaN(num)) value = num
                else {
                    console.warn("Config: setProp cannot convert '" + value + "' to number")
                    return
                }
            } else {
                console.warn("Config: setProp type mismatch for '" + path + "', expected " + typeof defVal)
                return
            }
        }
        // Cold-start race guard: queue mutations until settings.json finishes loading
        // so early callers never overwrite user settings with defaults.
        if (!root._initialLoadComplete) {
            root._pendingSetProps.push({ path: path, value: value })
            return
        }
        // Клонируем ДО мутации (чтобы чистые defaults не загрязнялись и reset работал корректно),
        // но присваиваем ПОСЛЕ мутации — тогда сигнал смены settings сообщит binding'ам уже новые значения
        var updated = JSON.parse(JSON.stringify(settings))
        var obj = updated
        for (var i = 0; i < parts.length - 1; ++i) {
            if (!obj.hasOwnProperty(parts[i])) {
                console.warn("Config: setProp missing intermediate object for '" + path + "'")
                return
            }
            obj = obj[parts[i]]
        }
        obj[parts[parts.length - 1]] = value
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    // ----- Keyboard layout settings -----
    // Атомарне оновлення секції Keyboard (одне присвоєння settings + один saveTimer).
    function setKeyboardSettings(layouts, hotkey, customShortcut, indicatorEnabled) {
        var updated = JSON.parse(JSON.stringify(settings))
        if (!updated.Keyboard || typeof updated.Keyboard !== "object")
            updated.Keyboard = JSON.parse(JSON.stringify(defaults.Keyboard))
        updated.Keyboard.layouts = Array.isArray(layouts)
            ? layouts.slice() : defaults.Keyboard.layouts.slice()
        updated.Keyboard.hotkey = String(hotkey || defaults.Keyboard.hotkey)
        updated.Keyboard.customShortcut = String(customShortcut || "")
        updated.Keyboard.indicatorEnabled = indicatorEnabled !== false
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    // ----- Cursor theme / size (applied via CursorManager) -----
    function setCursorSettings(theme, size) {
        var updated = JSON.parse(JSON.stringify(settings))
        if (!updated.Cursor || typeof updated.Cursor !== "object")
            updated.Cursor = JSON.parse(JSON.stringify(defaults.Cursor))
        updated.Cursor.theme = String(theme === undefined || theme === null ? "" : theme).trim().slice(0, 120)
        var n = Number(size)
        updated.Cursor.size = ([24, 32, 40, 48, 64].indexOf(n) >= 0) ? n : 24
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    // ----- Expose leaf properties for direct binding -----
    // Interface
    property bool screenshotMode: (settings && settings.Interface && settings.Interface.screenshotMode === true) ? true : false
    property bool videoShowcaseMode: (settings && settings.Interface && settings.Interface.videoShowcaseMode === true) ? true : false
    property bool onboardingCompleted: (settings && settings.Interface && settings.Interface.onboardingCompleted === true) ? true : false

    // Typography (10 curated presets; safe migration from legacy values)
    readonly property var validFontPresets: [
        "clean", "bold_ui", "serif_bold", "expressive", "mono",
        "mono_bold", "serif_clean", "condensed", "soft_ui", "expressive_bold"
    ]

    property string typographyFontPreset: {
        var raw = (settings && settings.Typography && settings.Typography.fontPreset)
            ? String(settings.Typography.fontPreset) : defaults.Typography.fontPreset
        if (validFontPresets.indexOf(raw) !== -1)
            return raw
        if (raw === "geo_bold") return "bold_ui"
        if (raw === "soft") return "soft_ui"
        return "clean"
    }

    function applyFontPreset(presetId) {
        var key = String(presetId || "clean")
        if (validFontPresets.indexOf(key) === -1)
            key = "clean"
        setProp("Typography.fontPreset", key)
    }
    // Panel
    property int panelHeight: settings.Panel.height
    property int panelMargin: settings.Panel.margin
    property int panelRadius: settings.Panel.radius
    property int panelMarginTop: settings.Panel.marginTop
    property int panelMarginLeft: settings.Panel.marginLeft
    property int panelMarginRight: settings.Panel.marginRight
    property int panelIslandRadius: settings.Panel.islandRadius
    property bool panelBackground: settings.Panel.background
    property string panelBarStyle: (settings && settings.Panel && settings.Panel.barStyle === "solid") ? "solid" : "islands"
    property int panelBlockSpacing: settings.Panel.blockSpacing
    property int panelIslandPadH: settings.Panel.islandPadH
    property int panelIslandSpacing: settings.Panel.islandSpacing
    property int panelMaxWidth: settings.Panel.maxWidth
    property string panelDensity: settings.Panel.density
    // Положение панели и автоскрытие
    property string panelPosition: settings.Panel.position
    property bool panelAutoHide: settings.Panel.autoHide
    property int panelAutoHideDelay: settings.Panel.autoHideDelay
    property int panelAutoHideShowDelay: settings.Panel.autoHideShowDelay
    property int panelAutoHideEdgeZone: settings.Panel.autoHideEdgeZone
    // Активный пресет оформления панели
    property string panelPreset: settings.Panel.preset
    // Стиль індикатора робочих столів у TopBar
    property string panelWorkspaceStyle: settings.Panel.workspaceStyle
    // Визуальные дополнения пресета
    property bool panelShadow: settings.Panel.shadow
    property bool panelBlur: settings.Panel.blur
    property bool panelAutoContrast: (settings && settings.Panel && settings.Panel.autoContrast !== undefined)
        ? settings.Panel.autoContrast === true : defaults.Panel.autoContrast
    // Конструктор панели (раскладка зон и модулей) — изолированное свойство,
    // чтобы изменение других настроек (слайдеры, цвета, эффекты) не перестраивало TopBar/BarZone.
    property var panelLayout: defaults.Panel.layout
    property string _panelLayoutSig: JSON.stringify(defaults.Panel.layout)

    function _syncPanelLayout() {
        var next = (settings && settings.Panel && settings.Panel.layout)
            ? settings.Panel.layout : defaults.Panel.layout
        var sig = JSON.stringify(next)
        if (sig !== _panelLayoutSig) {
            _panelLayoutSig = sig
            panelLayout = next
        }
    }

    onSettingsChanged: _syncPanelLayout()
    // Theme
    property string themeBackground: settings.Theme.background
    property string themeSurface: settings.Theme.surface
    property string themeAccent: settings.Theme.accent
    property string themeSecondaryAccent: settings.Theme.secondaryAccent
    property string themeText: settings.Theme.text
    property string themeSecondaryText: settings.Theme.secondaryText
    property string themeBorder: settings.Theme.border
    property string themeSuccess: settings.Theme.success
    property string themeWarning: settings.Theme.warning
    property string themeError: settings.Theme.error
    property real   themeOpacity: settings.Theme.opacity
    // Gradient Studio
    property bool   themeGradientEnabled: settings.Theme.gradientEnabled
    property string themeGradientColor1: settings.Theme.gradientColor1
    property string themeGradientColor2: settings.Theme.gradientColor2
    property string themeGradientColor3: settings.Theme.gradientColor3
    property string themeGradientDirection: settings.Theme.gradientDirection
    property real   themeGradientIntensity: settings.Theme.gradientIntensity
    property bool   themeGradientApplyBg: settings.Theme.gradientApplyBg
    property bool   themeGradientApplySurf: settings.Theme.gradientApplySurf
    property var    themeCustomThemes: settings.Theme.customThemes
    // Theme Effects System
    property string themeActiveTheme: (settings && settings.Theme && settings.Theme.activeTheme) ? settings.Theme.activeTheme : ""
    property bool   themeEffectsEnabled: (settings && settings.Theme && settings.Theme.effectsEnabled !== undefined) ? settings.Theme.effectsEnabled : true
    property bool   themeEffectsAutoMode: (settings && settings.Theme && settings.Theme.effectsAutoMode !== undefined) ? settings.Theme.effectsAutoMode : true
    property real   themeEffectsIntensity: (settings && settings.Theme && settings.Theme.effectsIntensity !== undefined) ? Number(settings.Theme.effectsIntensity) : 1.0
    property real   themeEffectsSpeed: (settings && settings.Theme && settings.Theme.effectsSpeed !== undefined) ? Number(settings.Theme.effectsSpeed) : 1.0
    property int    themeEffectsParticleCount: (settings && settings.Theme && settings.Theme.effectsParticleCount !== undefined) ? Math.round(Number(settings.Theme.effectsParticleCount)) : 20
    property bool   themeEffectsPerformanceMode: (settings && settings.Theme && settings.Theme.effectsPerformanceMode !== undefined) ? settings.Theme.effectsPerformanceMode : false
    property bool   themeDesktopSnowfall: (settings && settings.Theme && settings.Theme.desktopSnowfall !== undefined) ? settings.Theme.desktopSnowfall : true
    property bool   themeWinterGarland: (settings && settings.Theme && settings.Theme.winterGarland !== undefined) ? settings.Theme.winterGarland : false
    // Winter Atmosphere (independent seasonal overlay over any theme)
    property bool   winterAtmosphereEnabled: (settings && settings.winterAtmosphere && settings.winterAtmosphere.enabled !== undefined)
        ? settings.winterAtmosphere.enabled === true : defaults.winterAtmosphere.enabled
    property string winterAtmospherePreset: (settings && settings.winterAtmosphere && settings.winterAtmosphere.preset !== undefined)
        ? String(settings.winterAtmosphere.preset) : defaults.winterAtmosphere.preset
    property string winterAtmosphereIntensity: {
        var v = (settings && settings.winterAtmosphere && settings.winterAtmosphere.intensity !== undefined)
            ? String(settings.winterAtmosphere.intensity) : defaults.winterAtmosphere.intensity
        return (v === "gentle" || v === "festive" || v === "max") ? v : "festive"
    }
    property real   winterAtmosphereIntensityScale: {
        if (settings && settings.winterAtmosphere && settings.winterAtmosphere.intensityScale !== undefined) {
            var s = Number(settings.winterAtmosphere.intensityScale)
            if (!isNaN(s))
                return Math.max(0.20, Math.min(1.0, s))
        }
        var oldLvl = winterAtmosphereIntensity
        if (oldLvl === "gentle") return 0.45
        if (oldLvl === "max") return 1.0
        return defaults.winterAtmosphere.intensityScale
    }
    property string winterAtmosphereParticleMode: {
        var m = (settings && settings.winterAtmosphere && settings.winterAtmosphere.particleMode !== undefined)
            ? String(settings.winterAtmosphere.particleMode).toLowerCase() : defaults.winterAtmosphere.particleMode
        return (m === "snow" || m === "rain" || m === "sakura" || m === "fireflies") ? m : "snow"
    }
    property bool   winterAtmosphereSnowfall: (settings && settings.winterAtmosphere && settings.winterAtmosphere.snowfall !== undefined)
        ? settings.winterAtmosphere.snowfall !== false : defaults.winterAtmosphere.snowfall
    property real   winterAtmosphereSnowDensity: {
        var v = Number(settings && settings.winterAtmosphere && settings.winterAtmosphere.snowDensity !== undefined
            ? settings.winterAtmosphere.snowDensity : defaults.winterAtmosphere.snowDensity)
        return (!isNaN(v) && v >= 0.1 && v <= 1.5) ? v : defaults.winterAtmosphere.snowDensity
    }
    property real   winterAtmosphereSnowSpeed: {
        var v = Number(settings && settings.winterAtmosphere && settings.winterAtmosphere.snowSpeed !== undefined
            ? settings.winterAtmosphere.snowSpeed : defaults.winterAtmosphere.snowSpeed)
        return (!isNaN(v) && v >= 0.25 && v <= 2.2) ? v : defaults.winterAtmosphere.snowSpeed
    }
    property bool   winterAtmosphereFrostGlass: (settings && settings.winterAtmosphere && settings.winterAtmosphere.frostGlass !== undefined)
        ? settings.winterAtmosphere.frostGlass !== false : defaults.winterAtmosphere.frostGlass
    property bool   winterAtmosphereWinterBokeh: (settings && settings.winterAtmosphere && settings.winterAtmosphere.winterBokeh !== undefined)
        ? settings.winterAtmosphere.winterBokeh !== false : defaults.winterAtmosphere.winterBokeh
    property bool   winterAtmosphereGarland: (settings && settings.winterAtmosphere && settings.winterAtmosphere.garland !== undefined)
        ? settings.winterAtmosphere.garland !== false : defaults.winterAtmosphere.garland
    property string winterAtmosphereGarlandPalette: {
        var p = (settings && settings.winterAtmosphere && settings.winterAtmosphere.garlandPalette !== undefined)
            ? String(settings.winterAtmosphere.garlandPalette) : defaults.winterAtmosphere.garlandPalette
        return (p === "classic" || p === "theme" || p === "icy") ? p : "classic"
    }
    property bool   winterAtmosphereAurora: (settings && settings.winterAtmosphere && settings.winterAtmosphere.aurora !== undefined)
        ? settings.winterAtmosphere.aurora === true : defaults.winterAtmosphere.aurora
    property bool   winterAtmosphereWinterMood: (settings && settings.winterAtmosphere && settings.winterAtmosphere.winterMood !== undefined)
        ? settings.winterAtmosphere.winterMood !== false : defaults.winterAtmosphere.winterMood
    property string winterAtmosphereWinterMoodPreset: {
        var p = (settings && settings.winterAtmosphere && settings.winterAtmosphere.winterMoodPreset !== undefined)
            ? String(settings.winterAtmosphere.winterMoodPreset) : defaults.winterAtmosphere.winterMoodPreset
        return (p === "arctic_night" || p === "frost_dawn" || p === "cozy_evening") ? p : "arctic_night"
    }
    property bool   winterAtmosphereWinterBaubles: (settings && settings.winterAtmosphere && settings.winterAtmosphere.winterBaubles !== undefined)
        ? settings.winterAtmosphere.winterBaubles !== false : defaults.winterAtmosphere.winterBaubles
    property bool   winterAtmosphereWinterFestiveDecor: (settings && settings.winterAtmosphere && settings.winterAtmosphere.winterFestiveDecor !== undefined)
        ? settings.winterAtmosphere.winterFestiveDecor !== false : defaults.winterAtmosphere.winterFestiveDecor
    property bool   winterAtmosphereWinterBarDecor: (settings && settings.winterAtmosphere && settings.winterAtmosphere.winterBarDecor !== undefined)
        ? settings.winterAtmosphere.winterBarDecor !== false : defaults.winterAtmosphere.winterBarDecor
    // Smart Capsule & Live Activities
    property string capsuleIdleMode: {
        var m = (settings && settings.Capsule && settings.Capsule.idleMode !== undefined)
            ? String(settings.Capsule.idleMode) : defaults.Capsule.idleMode
        return (m === "clockMedia" || m === "clock" || m === "media" || m === "autoHide") ? m : "clockMedia"
    }
    property string capsuleExpandTrigger: {
        var t = (settings && settings.Capsule && settings.Capsule.expandTrigger !== undefined)
            ? String(settings.Capsule.expandTrigger) : defaults.Capsule.expandTrigger
        return (t === "hover" || t === "click") ? t : "click"
    }
    property bool   capsuleShowWeather: (settings && settings.Capsule && settings.Capsule.showWeather !== undefined)
        ? settings.Capsule.showWeather !== false : defaults.Capsule.showWeather
    property bool   capsuleShowWorkspace: (settings && settings.Capsule && settings.Capsule.showWorkspace !== undefined)
        ? settings.Capsule.showWorkspace !== false : defaults.Capsule.showWorkspace
    property bool   capsuleShowQuickControls: (settings && settings.Capsule && settings.Capsule.showQuickControls !== undefined)
        ? settings.Capsule.showQuickControls !== false : defaults.Capsule.showQuickControls
    property bool   capsuleHideInFullscreen: (settings && settings.Capsule && settings.Capsule.hideInFullscreen !== undefined)
        ? settings.Capsule.hideInFullscreen !== false : defaults.Capsule.hideInFullscreen
    // BarVisualizer (TopBar LEGO module)
    property string barVisualizerStyle: (settings && settings.BarVisualizer && settings.BarVisualizer.style)
        ? String(settings.BarVisualizer.style) : defaults.BarVisualizer.style
    property int    barVisualizerWidth: (settings && settings.BarVisualizer && settings.BarVisualizer.width !== undefined)
        ? Math.max(60, Math.min(220, Number(settings.BarVisualizer.width))) : defaults.BarVisualizer.width
    property bool   barVisualizerHideWhenIdle: (settings && settings.BarVisualizer && settings.BarVisualizer.hideWhenIdle !== undefined)
        ? settings.BarVisualizer.hideWhenIdle !== false : defaults.BarVisualizer.hideWhenIdle
    property bool   barVisualizerHideInFullscreen: (settings && settings.BarVisualizer && settings.BarVisualizer.hideInFullscreen !== undefined)
        ? settings.BarVisualizer.hideInFullscreen !== false : defaults.BarVisualizer.hideInFullscreen
    // Scratchpad Dock (TopBar LEGO module)
    property string scratchpadStyle: (settings && settings.Scratchpad && settings.Scratchpad.style === "compact")
        ? "compact" : "icons"
    property bool   scratchpadShowEmptySlots: (settings && settings.Scratchpad && settings.Scratchpad.showEmptySlots !== undefined)
        ? settings.Scratchpad.showEmptySlots !== false : defaults.Scratchpad.showEmptySlots
    property var    scratchpadSlots: {
        var raw = (settings && settings.Scratchpad && Array.isArray(settings.Scratchpad.slots))
            ? settings.Scratchpad.slots : defaults.Scratchpad.slots
        var out = []
        for (var i = 0; i < raw.length; ++i) {
            var s = raw[i]
            if (!s || !s.id) continue
            out.push({
                id: String(s.id),
                label: String(s.label || s.id),
                icon: String(s.icon || "󰏤"),
                command: String(s.command || ""),
                enabled: s.enabled !== false
            })
        }
        return out.length > 0 ? out : defaults.Scratchpad.slots
    }

    function setScratchpadSlotProp(slotId, prop, value) {
        var sid = String(slotId || "").trim()
        if (!sid) return
        var updated = JSON.parse(JSON.stringify(settings))
        if (!updated.Scratchpad || typeof updated.Scratchpad !== "object")
            updated.Scratchpad = JSON.parse(JSON.stringify(defaults.Scratchpad))
        if (!Array.isArray(updated.Scratchpad.slots) || updated.Scratchpad.slots.length === 0)
            updated.Scratchpad.slots = JSON.parse(JSON.stringify(defaults.Scratchpad.slots))
        for (var i = 0; i < updated.Scratchpad.slots.length; ++i) {
            if (updated.Scratchpad.slots[i] && String(updated.Scratchpad.slots[i].id) === sid) {
                if (prop === "enabled")
                    updated.Scratchpad.slots[i].enabled = value === true
                else if (prop === "command")
                    updated.Scratchpad.slots[i].command = String(value || "").trim().slice(0, 160)
                else if (prop === "label")
                    updated.Scratchpad.slots[i].label = String(value || sid).trim().slice(0, 40)
                break
            }
        }
        _dirty = true
        settings = updated
        saveTimer.restart()
    }
    property bool   capsuleSourceNotifications: (settings && settings.Capsule && settings.Capsule.sources && settings.Capsule.sources.notifications !== undefined)
        ? settings.Capsule.sources.notifications !== false : defaults.Capsule.sources.notifications
    property bool   capsuleSourcePackages: (settings && settings.Capsule && settings.Capsule.sources && settings.Capsule.sources.packages !== undefined)
        ? settings.Capsule.sources.packages !== false : defaults.Capsule.sources.packages
    property bool   capsuleSourceDownloads: (settings && settings.Capsule && settings.Capsule.sources && settings.Capsule.sources.downloads !== undefined)
        ? settings.Capsule.sources.downloads !== false : defaults.Capsule.sources.downloads
    property bool   capsuleSourceTimers: (settings && settings.Capsule && settings.Capsule.sources && settings.Capsule.sources.timers !== undefined)
        ? settings.Capsule.sources.timers !== false : defaults.Capsule.sources.timers
    property bool   capsuleSourceAi: (settings && settings.Capsule && settings.Capsule.sources && settings.Capsule.sources.ai !== undefined)
        ? settings.Capsule.sources.ai !== false : defaults.Capsule.sources.ai
    // Workspace Profiles (3 editable profiles for Super+Tab / WorkspaceOverview)
    property var workspaceProfiles: {
        var raw = (settings && Array.isArray(settings.workspaceProfiles))
            ? settings.workspaceProfiles : defaults.workspaceProfiles
        var out = []
        for (var i = 0; i < raw.length && i < 3; ++i) {
            var p = raw[i]
            if (!p || typeof p !== "object") continue
            var apps = []
            if (Array.isArray(p.apps)) {
                for (var j = 0; j < p.apps.length && j < 12; ++j) {
                    var a = p.apps[j]
                    if (!a || typeof a !== "object") continue
                    var ws = Math.max(1, Math.min(10, Math.round(Number(a.workspace) || 1)))
                    apps.push({
                        workspace: ws,
                        cmd: String(a.cmd || "").trim().slice(0, 200),
                        silent: a.silent !== false
                    })
                }
            }
            out.push({
                id: String(p.id || ("profile-" + (i + 1))),
                name: String(p.name || ("Profile " + (i + 1))).slice(0, 32),
                icon: String(p.icon || "󰍹").slice(0, 12),
                apps: apps
            })
        }
        return out.length > 0 ? out : defaults.workspaceProfiles
    }

    function _ensureWorkspaceProfiles(updated) {
        if (!Array.isArray(updated.workspaceProfiles) || updated.workspaceProfiles.length === 0)
            updated.workspaceProfiles = JSON.parse(JSON.stringify(defaults.workspaceProfiles))
        return updated.workspaceProfiles
    }

    function setWorkspaceProfileProp(profileId, prop, value) {
        var pid = String(profileId || "")
        var updated = JSON.parse(JSON.stringify(settings))
        var list = _ensureWorkspaceProfiles(updated)
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === pid) {
                if (prop === "name")
                    list[i].name = String(value || "").trim().slice(0, 32)
                else if (prop === "icon")
                    list[i].icon = String(value || "󰍹").trim().slice(0, 12)
                break
            }
        }
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    function addWorkspaceProfileApp(profileId, workspace, cmd, silent) {
        var pid = String(profileId || "")
        var updated = JSON.parse(JSON.stringify(settings))
        var list = _ensureWorkspaceProfiles(updated)
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === pid) {
                if (!Array.isArray(list[i].apps))
                    list[i].apps = []
                if (list[i].apps.length < 12) {
                    list[i].apps.push({
                        workspace: Math.max(1, Math.min(10, Math.round(Number(workspace) || 1))),
                        cmd: String(cmd || "").trim().slice(0, 200),
                        silent: silent !== false
                    })
                }
                break
            }
        }
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    function removeWorkspaceProfileApp(profileId, appIndex) {
        var pid = String(profileId || "")
        var idx = Number(appIndex)
        var updated = JSON.parse(JSON.stringify(settings))
        var list = _ensureWorkspaceProfiles(updated)
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === pid && Array.isArray(list[i].apps)) {
                if (idx >= 0 && idx < list[i].apps.length)
                    list[i].apps.splice(idx, 1)
                break
            }
        }
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    function setWorkspaceProfileAppProp(profileId, appIndex, prop, value) {
        var pid = String(profileId || "")
        var idx = Number(appIndex)
        var updated = JSON.parse(JSON.stringify(settings))
        var list = _ensureWorkspaceProfiles(updated)
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === pid && Array.isArray(list[i].apps) && list[i].apps[idx]) {
                if (prop === "workspace")
                    list[i].apps[idx].workspace = Math.max(1, Math.min(10, Math.round(Number(value) || 1)))
                else if (prop === "cmd")
                    list[i].apps[idx].cmd = String(value || "").trim().slice(0, 200)
                else if (prop === "silent")
                    list[i].apps[idx].silent = value === true
                break
            }
        }
        _dirty = true
        settings = updated
        saveTimer.restart()
    }
    // Diagnostics / Memory Pressure (disabled by default -> 0 idle timers)
    property bool   diagnosticsMemoryPressureMonitor: (settings && settings.Diagnostics && settings.Diagnostics.memoryPressureMonitor !== undefined)
        ? settings.Diagnostics.memoryPressureMonitor === true : defaults.Diagnostics.memoryPressureMonitor
    property int    diagnosticsMemoryPressureThresholdMiB: {
        var v = Number(settings && settings.Diagnostics && settings.Diagnostics.memoryPressureThresholdMiB !== undefined
            ? settings.Diagnostics.memoryPressureThresholdMiB : defaults.Diagnostics.memoryPressureThresholdMiB)
        return (!isNaN(v) && v >= 200 && v <= 2048) ? Math.round(v) : defaults.Diagnostics.memoryPressureThresholdMiB
    }
    // Shot Studio (qsua shot)
    property bool   shotEnableRedactTool: (settings && settings.Shot && settings.Shot.enableRedactTool !== undefined)
        ? settings.Shot.enableRedactTool !== false : defaults.Shot.enableRedactTool
    property int    shotRedactBlockSize: {
        var bs = Number(settings && settings.Shot && settings.Shot.redactBlockSize !== undefined
            ? settings.Shot.redactBlockSize : defaults.Shot.redactBlockSize)
        return (bs === 24) ? 24 : 14
    }
    // Keystroke Visualizer (Screenkey; 0% idle & 0 evdev fds when disabled)
    property bool   keystrokeEnabled: (settings && settings.Keystroke && settings.Keystroke.enabled === true)
    property bool   keystrokeShortcutsOnly: (settings && settings.Keystroke && settings.Keystroke.shortcutsOnly !== undefined)
        ? settings.Keystroke.shortcutsOnly !== false : defaults.Keystroke.shortcutsOnly
    property bool   keystrokeAutoOnRecord: (settings && settings.Keystroke && settings.Keystroke.autoOnRecord === true)

    function enableAllWinterAtmosphere() {
        setProp("winterAtmosphere.enabled", true)
        setProp("winterAtmosphere.preset", "festive")
        setProp("winterAtmosphere.snowfall", true)
        setProp("winterAtmosphere.frostGlass", true)
        setProp("winterAtmosphere.winterBokeh", true)
        setProp("winterAtmosphere.aurora", true)
        setProp("winterAtmosphere.garland", true)
        setProp("winterAtmosphere.winterMood", true)
        setProp("winterAtmosphere.winterBaubles", true)
        setProp("winterAtmosphere.winterFestiveDecor", true)
        setProp("winterAtmosphere.winterBarDecor", true)
    }

    function disableAllWinterAtmosphere() {
        setProp("winterAtmosphere.enabled", false)
        setProp("winterAtmosphere.snowfall", false)
        setProp("winterAtmosphere.frostGlass", false)
        setProp("winterAtmosphere.winterBokeh", false)
        setProp("winterAtmosphere.aurora", false)
        setProp("winterAtmosphere.garland", false)
        setProp("winterAtmosphere.winterMood", false)
        setProp("winterAtmosphere.winterBaubles", false)
        setProp("winterAtmosphere.winterFestiveDecor", false)
        setProp("winterAtmosphere.winterBarDecor", false)
    }

    function setWinterIntensityScale(scaleVal) {
        var v = Math.max(0.20, Math.min(1.0, Number(scaleVal)))
        if (isNaN(v)) v = 0.70
        setProp("winterAtmosphere.intensityScale", Math.round(v * 100) / 100)
        var bucket = v <= 0.45 ? "gentle" : (v >= 0.85 ? "max" : "festive")
        setProp("winterAtmosphere.intensity", bucket)
    }

    function applyWinterPreset(presetId, enableAtmosphere) {
        var p = String(presetId || "festive")
        if (enableAtmosphere === true)
            setProp("winterAtmosphere.enabled", true)
        setProp("winterAtmosphere.preset", p)
        if (p === "festive") {
            setWinterIntensityScale(0.75)
            setProp("winterAtmosphere.snowfall", true)
            setProp("winterAtmosphere.snowDensity", 0.75)
            setProp("winterAtmosphere.snowSpeed", 0.95)
            setProp("winterAtmosphere.frostGlass", true)
            setProp("winterAtmosphere.winterBokeh", true)
            setProp("winterAtmosphere.garland", true)
            setProp("winterAtmosphere.garlandPalette", "classic")
            setProp("winterAtmosphere.aurora", true)
            setProp("winterAtmosphere.winterMood", true)
            setProp("winterAtmosphere.winterMoodPreset", "cozy_evening")
        } else if (p === "polar") {
            setWinterIntensityScale(0.70)
            setProp("winterAtmosphere.snowfall", true)
            setProp("winterAtmosphere.snowDensity", 0.80)
            setProp("winterAtmosphere.snowSpeed", 0.85)
            setProp("winterAtmosphere.frostGlass", true)
            setProp("winterAtmosphere.winterBokeh", true)
            setProp("winterAtmosphere.garland", false)
            setProp("winterAtmosphere.garlandPalette", "icy")
            setProp("winterAtmosphere.aurora", false)
            setProp("winterAtmosphere.winterMood", true)
            setProp("winterAtmosphere.winterMoodPreset", "arctic_night")
        } else if (p === "aurora") {
            setWinterIntensityScale(0.72)
            setProp("winterAtmosphere.snowfall", true)
            setProp("winterAtmosphere.snowDensity", 0.60)
            setProp("winterAtmosphere.snowSpeed", 0.90)
            setProp("winterAtmosphere.frostGlass", true)
            setProp("winterAtmosphere.winterBokeh", true)
            setProp("winterAtmosphere.garland", false)
            setProp("winterAtmosphere.garlandPalette", "theme")
            setProp("winterAtmosphere.aurora", true)
            setProp("winterAtmosphere.winterMood", true)
            setProp("winterAtmosphere.winterMoodPreset", "arctic_night")
        } else if (p === "frost") {
            setWinterIntensityScale(0.60)
            setProp("winterAtmosphere.snowfall", true)
            setProp("winterAtmosphere.snowDensity", 0.45)
            setProp("winterAtmosphere.snowSpeed", 0.80)
            setProp("winterAtmosphere.frostGlass", true)
            setProp("winterAtmosphere.winterBokeh", true)
            setProp("winterAtmosphere.garland", false)
            setProp("winterAtmosphere.garlandPalette", "icy")
            setProp("winterAtmosphere.aurora", false)
            setProp("winterAtmosphere.winterMood", true)
            setProp("winterAtmosphere.winterMoodPreset", "frost_dawn")
        }
    }
    // Animations
    property bool   animationsEnabled: settings.Animations.enabled
    property string animationsPreset: (settings && settings.Animations && settings.Animations.preset !== undefined)
        ? String(settings.Animations.preset) : defaults.Animations.preset
    property bool   animationsSyncHyprland: (settings && settings.Animations && settings.Animations.syncHyprland !== undefined)
        ? settings.Animations.syncHyprland !== false : defaults.Animations.syncHyprland
    property int    animationsDuration: settings.Animations.duration
    property bool   animationsSpringEnabled: settings.Animations.springEnabled
    property int    animationsSpringStiffness: settings.Animations.springStiffness
    property int    animationsSpringDamping: settings.Animations.springDamping
    property real   animationsOvershoot: settings.Animations.overshoot
    property real   animationsWindow: settings.Animations.window
    property real   animationsPopup: settings.Animations.popup
    property real   animationsElement: settings.Animations.element
    property real   animationsTab: settings.Animations.tab
    property real   animationsHover: settings.Animations.hover
    property real   animationsPanel: settings.Animations.panel

    readonly property var animationPresets: ({
        "minimal": {
            duration: 75, springEnabled: false, springStiffness: 180, springDamping: 24, overshoot: 1.0,
            window: 0.85, popup: 0.85, element: 0.85, tab: 0.85, hover: 0.85, panel: 0.85
        },
        "snappy": {
            duration: 125, springEnabled: false, springStiffness: 150, springDamping: 18, overshoot: 1.05,
            window: 1.0, popup: 1.0, element: 1.0, tab: 1.0, hover: 1.0, panel: 1.0
        },
        "smooth": {
            duration: 200, springEnabled: false, springStiffness: 140, springDamping: 20, overshoot: 1.0,
            window: 1.05, popup: 1.05, element: 1.05, tab: 1.05, hover: 1.05, panel: 1.05
        },
        "bouncy": {
            duration: 185, springEnabled: true, springStiffness: 220, springDamping: 16, overshoot: 1.35,
            window: 1.1, popup: 1.1, element: 1.1, tab: 1.1, hover: 1.1, panel: 1.1
        },
        "cinematic": {
            duration: 285, springEnabled: true, springStiffness: 130, springDamping: 20, overshoot: 1.12,
            window: 1.2, popup: 1.2, element: 1.2, tab: 1.2, hover: 1.2, panel: 1.2
        }
    })

    property Timer _hyprAnimSyncTimer: Timer {
        interval: 150
        repeat: false
        onTriggered: root._pushHyprlandAnimationsNow()
    }

    function scheduleHyprlandAnimationSync() {
        if (!root.animationsSyncHyprland)
            return
        _hyprAnimSyncTimer.restart()
    }

    function _pushHyprlandAnimationsNow() {
        if (!root.animationsSyncHyprland || !CompositorService.hasCapability("animSync"))
            return
        DaemonService.request("hypr", "animations.apply", {
            enabled: root.animationsEnabled,
            preset: root.animationsPreset,
            duration: root.animationsDuration,
            behaviorType: root.animationsSpringEnabled ? "spring" : "standard",
            overshoot: root.animationsOvershoot,
            categories: {
                windows: root.animationsWindow,
                popups: root.animationsPopup,
                elements: root.animationsElement,
                tabs: root.animationsTab,
                hover: root.animationsHover,
                panels: root.animationsPanel
            }
        })
    }

    function applyAnimationPreset(name) {
        var key = String(name || "").toLowerCase()
        var p = root.animationPresets[key]
        if (!p)
            return false
        setProp("Animations.enabled", true)
        setProp("Animations.preset", key)
        setProp("Animations.duration", p.duration)
        setProp("Animations.springEnabled", p.springEnabled)
        setProp("Animations.springStiffness", p.springStiffness)
        setProp("Animations.springDamping", p.springDamping)
        setProp("Animations.overshoot", p.overshoot)
        setProp("Animations.window", p.window)
        setProp("Animations.popup", p.popup)
        setProp("Animations.element", p.element)
        setProp("Animations.tab", p.tab)
        setProp("Animations.hover", p.hover)
        setProp("Animations.panel", p.panel)
        root.scheduleHyprlandAnimationSync()
        return true
    }

    function setAnimationProp(subKey, val) {
        setProp("Animations." + subKey, val)
        if (subKey !== "enabled" && subKey !== "syncHyprland" && subKey !== "preset") {
            if (root.animationsPreset !== "custom")
                setProp("Animations.preset", "custom")
        }
        if (subKey === "syncHyprland") {
            if (val === true)
                root.scheduleHyprlandAnimationSync()
        } else {
            root.scheduleHyprlandAnimationSync()
        }
    }

    function toggleAnimations() {
        var next = !root.animationsEnabled
        setProp("Animations.enabled", next)
        root.scheduleHyprlandAnimationSync()
        return next
    }
    // Notifications
    property bool   notificationsDnd: settings.Notifications.dnd
    property bool   notificationsPrivacyAutoDnd: (settings && settings.Notifications && settings.Notifications.privacyAutoDnd !== false)
    // Notification Center 2.0 (зберігаються в settings.json через Config.setProp)
    property string notificationsStyle: settings.Notifications.style
    property string notificationsPosition: settings.Notifications.position
    property string notificationsSize: settings.Notifications.size
    property int    notificationsDuration: settings.Notifications.duration
    property int    notificationsGap: settings.Notifications.gap
    property int    notificationsMaxVisible: settings.Notifications.maxVisible
    property int    notificationsMargin: settings.Notifications.margin
    // OSD (On-Screen Display)
    property bool   osdEnabled: (settings && settings.Osd && settings.Osd.enabled !== undefined)
        ? settings.Osd.enabled !== false : defaults.Osd.enabled
    property string osdPosition: {
        var p = (settings && settings.Osd && settings.Osd.position !== undefined)
            ? String(settings.Osd.position) : defaults.Osd.position
        return (p === "top" || p === "bottom" || p === "left" || p === "right") ? p : "bottom"
    }
    property int    osdTimeout: {
        var t = Number(settings && settings.Osd && settings.Osd.timeout !== undefined
            ? settings.Osd.timeout : defaults.Osd.timeout)
        if (isNaN(t)) return defaults.Osd.timeout
        return Math.max(800, Math.min(5000, Math.round(t)))
    }
    property bool   osdShowVolume: (settings && settings.Osd && settings.Osd.showVolume !== undefined)
        ? settings.Osd.showVolume !== false : defaults.Osd.showVolume
    property bool   osdShowMic: (settings && settings.Osd && settings.Osd.showMic !== undefined)
        ? settings.Osd.showMic !== false : defaults.Osd.showMic
    property bool   osdShowBrightness: (settings && settings.Osd && settings.Osd.showBrightness !== undefined)
        ? settings.Osd.showBrightness !== false : defaults.Osd.showBrightness
    property bool   osdShowKeyboardLayout: (settings && settings.Osd && settings.Osd.showKeyboardLayout !== undefined)
        ? settings.Osd.showKeyboardLayout !== false : defaults.Osd.showKeyboardLayout
    property bool   osdShowLockKeys: (settings && settings.Osd && settings.Osd.showLockKeys !== undefined)
        ? settings.Osd.showLockKeys !== false : defaults.Osd.showLockKeys
    property bool   osdShowPowerProfile: (settings && settings.Osd && settings.Osd.showPowerProfile !== undefined)
        ? settings.Osd.showPowerProfile !== false : defaults.Osd.showPowerProfile
    // Update checker state (QuickShellUA only)
    property double updatesLastCheck: (settings && settings.Updates
            && settings.Updates.lastCheck !== undefined)
        ? Number(settings.Updates.lastCheck) : 0
    property string updatesLatestVersion: (settings && settings.Updates
            && settings.Updates.latestVersion !== undefined)
        ? String(settings.Updates.latestVersion) : ""
    property string updatesReleaseUrl: (settings && settings.Updates
            && settings.Updates.releaseUrl !== undefined)
        ? String(settings.Updates.releaseUrl) : ""
    property string updatesLastStatus: (settings && settings.Updates
            && settings.Updates.lastStatus !== undefined)
        ? String(settings.Updates.lastStatus) : ""
    // Cursor theme (applied through hyprctl / GTK settings; see CursorManager)
    property string cursorTheme: (settings && settings.Cursor
            && settings.Cursor.theme !== undefined)
        ? String(settings.Cursor.theme) : ""
    property int    cursorSize: {
        var n = Number(settings && settings.Cursor ? settings.Cursor.size : defaults.Cursor.size)
        return ([24, 32, 40, 48, 64].indexOf(n) >= 0) ? n : 24
    }
    // Keyboard
    property var    keyboardLayouts: (settings && settings.Keyboard
            && Array.isArray(settings.Keyboard.layouts))
        ? settings.Keyboard.layouts : defaults.Keyboard.layouts
    property string keyboardHotkey: (settings && settings.Keyboard && settings.Keyboard.hotkey)
        ? String(settings.Keyboard.hotkey) : defaults.Keyboard.hotkey
    property string keyboardCustomShortcut: (settings && settings.Keyboard
            && settings.Keyboard.customShortcut !== undefined)
        ? String(settings.Keyboard.customShortcut) : defaults.Keyboard.customShortcut
    property bool   keyboardIndicatorEnabled: (settings && settings.Keyboard
            && settings.Keyboard.indicatorEnabled !== undefined)
        ? settings.Keyboard.indicatorEnabled !== false : true
    // Widgets
    property bool   widgetWorkspaces: (settings && settings.Widgets && settings.Widgets.workspaces !== undefined)
        ? settings.Widgets.workspaces === true : defaults.Widgets.workspaces
    property bool   widgetClock: (settings && settings.Widgets && settings.Widgets.clock !== undefined)
        ? settings.Widgets.clock === true : defaults.Widgets.clock
    property bool   widgetVolume: (settings && settings.Widgets && settings.Widgets.volume !== undefined)
        ? settings.Widgets.volume === true : defaults.Widgets.volume
    property bool   widgetBluetooth: (settings && settings.Widgets && settings.Widgets.bluetooth !== undefined)
        ? settings.Widgets.bluetooth === true : defaults.Widgets.bluetooth
    property bool   widgetAI: (settings && settings.Widgets && settings.Widgets.ai !== undefined)
        ? settings.Widgets.ai === true : defaults.Widgets.ai
    // Monitors
    property bool   monitorsMultiMonitorMode: (settings && settings.Monitors && settings.Monitors.multiMonitorMode !== undefined)
        ? settings.Monitors.multiMonitorMode === true : defaults.Monitors.multiMonitorMode
    property string monitorsPrimary: (settings && settings.Monitors && settings.Monitors.primary !== undefined)
        ? String(settings.Monitors.primary) : defaults.Monitors.primary
    // Media Player Studio (popup geometry is fixed in MediaPlayerPanel)
    property bool   mediaPlayerLyricsEnabled: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsEnabled !== undefined)
        ? settings.MediaPlayer.lyricsEnabled === true : defaults.MediaPlayer.lyricsEnabled
    property bool   mediaPlayerLyricsAutoFetch: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsAutoFetch !== undefined)
        ? settings.MediaPlayer.lyricsAutoFetch === true : defaults.MediaPlayer.lyricsAutoFetch
    property int    mediaPlayerLyricsHeight: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsHeight !== undefined)
        ? Number(settings.MediaPlayer.lyricsHeight) : defaults.MediaPlayer.lyricsHeight
    // Lyrics Presets (оформлення тексту)
    property string mediaPlayerLyricsPreset: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsPreset !== undefined)
        ? String(settings.MediaPlayer.lyricsPreset) : defaults.MediaPlayer.lyricsPreset
    property int    mediaPlayerLyricsFontSize: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsFontSize !== undefined)
        ? Number(settings.MediaPlayer.lyricsFontSize) : defaults.MediaPlayer.lyricsFontSize
    property string mediaPlayerLyricsTextColor: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsTextColor !== undefined)
        ? String(settings.MediaPlayer.lyricsTextColor) : defaults.MediaPlayer.lyricsTextColor
    property string mediaPlayerLyricsActiveColor: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsActiveColor !== undefined)
        ? String(settings.MediaPlayer.lyricsActiveColor) : defaults.MediaPlayer.lyricsActiveColor
    property real   mediaPlayerLyricsBgOpacity: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsBgOpacity !== undefined)
        ? Number(settings.MediaPlayer.lyricsBgOpacity) : defaults.MediaPlayer.lyricsBgOpacity
    property string mediaPlayerLyricsAlign: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsAlign !== undefined)
        ? String(settings.MediaPlayer.lyricsAlign) : defaults.MediaPlayer.lyricsAlign
    property real   mediaPlayerLyricsLineSpacing: (settings && settings.MediaPlayer && settings.MediaPlayer.lyricsLineSpacing !== undefined)
        ? Number(settings.MediaPlayer.lyricsLineSpacing) : defaults.MediaPlayer.lyricsLineSpacing
    property bool   mediaPlayerOpenOnClick: (settings && settings.MediaPlayer && settings.MediaPlayer.openOnClick !== undefined)
        ? settings.MediaPlayer.openOnClick === true : defaults.MediaPlayer.openOnClick
    property bool   mediaPlayerCloseOnEscape: (settings && settings.MediaPlayer && settings.MediaPlayer.closeOnEscape !== undefined)
        ? settings.MediaPlayer.closeOnEscape === true : defaults.MediaPlayer.closeOnEscape
    property bool   mediaPlayerVisualizerEnabled: (settings && settings.MediaPlayer && settings.MediaPlayer.visualizerEnabled !== undefined)
        ? settings.MediaPlayer.visualizerEnabled !== false : true
    property string mediaPlayerVisualizerStyle: (settings && settings.MediaPlayer && settings.MediaPlayer.visualizerStyle)
        ? String(settings.MediaPlayer.visualizerStyle) : "bars"
    // Audio auto-pause
    property bool   audioAutoPauseOnHeadphoneDisconnect: (settings && settings.Audio && settings.Audio.autoPauseOnHeadphoneDisconnect !== undefined)
        ? settings.Audio.autoPauseOnHeadphoneDisconnect !== false : true
    property bool   audioAutoPauseOnLock: (settings && settings.Audio && settings.Audio.autoPauseOnLock !== undefined)
        ? settings.Audio.autoPauseOnLock !== false : true
    property string audioEqPreset: (settings && settings.Audio && settings.Audio.eqPreset)
        ? String(settings.Audio.eqPreset) : "flat"
    property bool   audioMicDenoise: (settings && settings.Audio && settings.Audio.micDenoise !== undefined)
        ? settings.Audio.micDenoise === true : false
    // Eco Mode Auto-Trigger
    property bool   powerEcoAutoEnabled: (settings && settings.Power && settings.Power.ecoAutoEnabled !== undefined)
        ? settings.Power.ecoAutoEnabled !== false : true
    property int    powerEcoThreshold: (settings && settings.Power && settings.Power.ecoThreshold !== undefined)
        ? Math.max(10, Math.min(40, Math.round(Number(settings.Power.ecoThreshold)))) : 20
    // Voice dictation (whisper.cpp)
    property string voiceWhisperBin: (settings && settings.Voice && settings.Voice.whisperBin !== undefined)
        ? String(settings.Voice.whisperBin) : ""
    property string voiceModelPath: (settings && settings.Voice && settings.Voice.modelPath !== undefined)
        ? String(settings.Voice.modelPath) : ""
    property string voiceLanguage: (settings && settings.Voice && settings.Voice.language)
        ? String(settings.Voice.language) : "auto"
    // System update monitor (Smart Capsule + Quiet Window)
    property bool   updatesEnabled: (settings && settings.Updates && settings.Updates.enabled !== undefined)
        ? settings.Updates.enabled !== false : true
    property int    updatesIntervalHours: (settings && settings.Updates && settings.Updates.intervalHours !== undefined)
        ? Math.max(1, Math.min(336, Math.round(Number(settings.Updates.intervalHours)))) : 72
    property bool   updatesQuietWindowEnabled: (settings && settings.Updates && settings.Updates.quietWindowEnabled !== undefined)
        ? settings.Updates.quietWindowEnabled !== false : true
    // Automatic DPI / font / hairline adaptation
    property bool   displayAutoAdaptDpi: (settings && settings.Display && settings.Display.autoAdaptDpi !== undefined)
        ? settings.Display.autoAdaptDpi !== false : true

    // Native bottom AppDock (Config.Dock)
    readonly property var dock: (settings && settings.Dock && typeof settings.Dock === "object")
        ? settings.Dock : defaults.Dock
    property bool   dockEnabled: (settings && settings.Dock && settings.Dock.enabled !== undefined)
        ? settings.Dock.enabled === true : defaults.Dock.enabled
    property string dockVisibilityMode: {
        let m = (settings && settings.Dock && settings.Dock.visibilityMode !== undefined)
            ? String(settings.Dock.visibilityMode) : defaults.Dock.visibilityMode
        return (m === "autohide" || m === "dodge" || m === "always") ? m : "autohide"
    }
    property string dockMonitorMode: {
        let m = (settings && settings.Dock && settings.Dock.monitorMode !== undefined)
            ? String(settings.Dock.monitorMode) : defaults.Dock.monitorMode
        return (m === "active" || m === "primary" || m === "all") ? m : "active"
    }
    property string dockStyle: {
        let s = (settings && settings.Dock && settings.Dock.style !== undefined)
            ? String(settings.Dock.style) : defaults.Dock.style
        return (s === "floating" || s === "attached") ? s : "floating"
    }
    property int    dockIconSize: {
        let n = Number(settings && settings.Dock && settings.Dock.iconSize !== undefined
            ? settings.Dock.iconSize : defaults.Dock.iconSize)
        if (isNaN(n)) return defaults.Dock.iconSize
        return Math.max(32, Math.min(56, Math.round(n)))
    }
    property int    dockBottomMargin: {
        let n = Number(settings && settings.Dock && settings.Dock.bottomMargin !== undefined
            ? settings.Dock.bottomMargin : defaults.Dock.bottomMargin)
        if (isNaN(n)) return defaults.Dock.bottomMargin
        return Math.max(0, Math.min(20, Math.round(n)))
    }
    property bool   dockMagnificationEnabled: (settings && settings.Dock && settings.Dock.magnificationEnabled !== undefined)
        ? settings.Dock.magnificationEnabled === true : defaults.Dock.magnificationEnabled
    property real   dockMagnificationScale: {
        let n = Number(settings && settings.Dock && settings.Dock.magnificationScale !== undefined
            ? settings.Dock.magnificationScale : defaults.Dock.magnificationScale)
        if (isNaN(n)) return defaults.Dock.magnificationScale
        return Math.max(1.0, Math.min(1.45, Math.round(n * 100) / 100))
    }
    property bool   dockShowRunningApps: (settings && settings.Dock && settings.Dock.showRunningApps !== undefined)
        ? settings.Dock.showRunningApps === true : defaults.Dock.showRunningApps
    property bool   dockShowLauncherButton: (settings && settings.Dock && settings.Dock.showLauncherButton !== undefined)
        ? settings.Dock.showLauncherButton === true : defaults.Dock.showLauncherButton
    property bool   dockShowIndicators: (settings && settings.Dock && settings.Dock.showIndicators !== undefined)
        ? settings.Dock.showIndicators === true : defaults.Dock.showIndicators
    property var    dockPinnedApps: (settings && settings.Dock && Array.isArray(settings.Dock.pinnedApps))
        ? settings.Dock.pinnedApps : defaults.Dock.pinnedApps
    property bool   dockPinnedInitialized: (settings && settings.Dock && settings.Dock.pinnedInitialized === true)

    function _sanitizeDockAppId(raw) {
        let s = String(raw === undefined || raw === null ? "" : raw).trim()
        if (s.length > 8 && s.slice(-8).toLowerCase() === ".desktop")
            s = s.slice(0, -8)
        if (s === "" || s.length > 128)
            return ""
        if (s.indexOf("/") !== -1 || s.indexOf("\\") !== -1 || s.indexOf("~") !== -1)
            return ""
        return s
    }

    function setDockPinnedApps(apps) {
        let clean = []
        let seen = ({})
        if (Array.isArray(apps)) {
            for (let i = 0; i < apps.length && clean.length < 32; ++i) {
                let id = root._sanitizeDockAppId(apps[i])
                if (id === "")
                    continue
                let low = id.toLowerCase()
                if (seen[low])
                    continue
                seen[low] = true
                clean.push(id)
            }
        }
        let updated = JSON.parse(JSON.stringify(settings))
        if (!updated.Dock || typeof updated.Dock !== "object")
            updated.Dock = JSON.parse(JSON.stringify(defaults.Dock))
        updated.Dock.pinnedApps = clean
        updated.Dock.pinnedInitialized = true
        _dirty = true
        settings = updated
        saveTimer.restart()
    }

    function resetDock() {
        let updated = JSON.parse(JSON.stringify(settings))
        let fresh = JSON.parse(JSON.stringify(defaults.Dock))
        updated.Dock = fresh
        _dirty = true
        settings = updated
        saveTimer.restart()
    }
    // Wallpaper Studio
    property string wallpaperFolder: (settings && settings.Wallpaper && settings.Wallpaper.folder !== undefined)
        ? String(settings.Wallpaper.folder) : defaults.Wallpaper.folder
    property string wallpaperMonitor: (settings && settings.Wallpaper && settings.Wallpaper.monitor !== undefined)
        ? String(settings.Wallpaper.monitor) : defaults.Wallpaper.monitor
    property string wallpaperFillMode: (settings && settings.Wallpaper && settings.Wallpaper.fillMode !== undefined)
        ? String(settings.Wallpaper.fillMode) : defaults.Wallpaper.fillMode
    property string wallpaperCurrentPath: (settings && settings.Wallpaper && settings.Wallpaper.currentPath !== undefined)
        ? String(settings.Wallpaper.currentPath) : defaults.Wallpaper.currentPath
    property string wallpaperCurrentMonitor: (settings && settings.Wallpaper && settings.Wallpaper.currentMonitor !== undefined)
        ? String(settings.Wallpaper.currentMonitor) : defaults.Wallpaper.currentMonitor
    property bool   wallpaperRestoreOnStartup: (settings && settings.Wallpaper && settings.Wallpaper.restoreOnStartup !== undefined)
        ? settings.Wallpaper.restoreOnStartup === true : defaults.Wallpaper.restoreOnStartup
    property bool   wallpaperOpenOnStartup: (settings && settings.Wallpaper && settings.Wallpaper.openOnStartup !== undefined)
        ? settings.Wallpaper.openOnStartup === true : defaults.Wallpaper.openOnStartup
    property bool   wallpaperAutoColors: (settings && settings.Wallpaper && settings.Wallpaper.autoColors !== undefined)
        ? settings.Wallpaper.autoColors === true : defaults.Wallpaper.autoColors
    property bool   systemThemeSync: (settings && settings.Wallpaper && settings.Wallpaper.systemThemeSync !== undefined)
        ? settings.Wallpaper.systemThemeSync === true : false
    property var    systemThemeTargets: (settings && settings.Wallpaper && Array.isArray(settings.Wallpaper.systemThemeTargets))
        ? settings.Wallpaper.systemThemeTargets : ["hyprland", "gtk", "qt", "terminal", "editor"]
    property string wallpaperPaletteScheme: (settings && settings.Wallpaper && settings.Wallpaper.paletteScheme)
        ? String(settings.Wallpaper.paletteScheme) : "fidelity"
    property real   wallpaperSurfaceTint: (settings && settings.Wallpaper && settings.Wallpaper.surfaceTint !== undefined)
        ? Math.max(0.0, Math.min(1.0, Number(settings.Wallpaper.surfaceTint))) : 0.35
    property real   wallpaperPaletteVibrancy: (settings && settings.Wallpaper && settings.Wallpaper.paletteVibrancy !== undefined)
        ? Math.max(0.5, Math.min(1.5, Number(settings.Wallpaper.paletteVibrancy))) : 1.0
    property string wallpaperSeedColor: (settings && settings.Wallpaper && settings.Wallpaper.seedColor)
        ? String(settings.Wallpaper.seedColor) : ""
    property bool   nativeWallpaperEnabled: (settings && settings.Wallpaper && settings.Wallpaper.nativeEnabled !== undefined)
        ? settings.Wallpaper.nativeEnabled === true : true
    property string wallpaperTransitionStyle: (settings && settings.Wallpaper && settings.Wallpaper.transitionStyle)
        ? String(settings.Wallpaper.transitionStyle) : "circle"
    property int    wallpaperTransitionDuration: (settings && settings.Wallpaper && settings.Wallpaper.transitionDuration !== undefined)
        ? Math.max(0, Number(settings.Wallpaper.transitionDuration)) : 650
    property var    wallpaperMonitorPaths: (settings && settings.Wallpaper && settings.Wallpaper.monitorPaths && typeof settings.Wallpaper.monitorPaths === "object")
        ? settings.Wallpaper.monitorPaths : ({})
    // Lock Screen
    property bool   lockScreenEnabled: (settings && settings.LockScreen && settings.LockScreen.enabled !== undefined)
        ? settings.LockScreen.enabled === true : true
    property int    lockScreenTimeoutSec: (settings && settings.LockScreen && settings.LockScreen.timeoutSec !== undefined)
        ? Math.max(0, Number(settings.LockScreen.timeoutSec)) : 300
    property bool   lockScreenOnSuspend: (settings && settings.LockScreen && settings.LockScreen.lockOnSuspend !== undefined)
        ? settings.LockScreen.lockOnSuspend === true : true
    property bool   lockScreenInhibitFullscreen: (settings && settings.LockScreen && settings.LockScreen.inhibitFullscreen !== undefined)
        ? settings.LockScreen.inhibitFullscreen === true : true

    // Radial Pie Menu
    property bool   pieMenuEnabled: (settings && settings.PieMenu && settings.PieMenu.enabled !== undefined)
        ? settings.PieMenu.enabled === true : defaults.PieMenu.enabled
    property int    pieMenuRadius: (settings && settings.PieMenu && settings.PieMenu.radius !== undefined)
        ? Math.max(72, Math.min(180, Math.round(Number(settings.PieMenu.radius)))) : defaults.PieMenu.radius
    property int    pieMenuDeadZone: (settings && settings.PieMenu && settings.PieMenu.deadZone !== undefined)
        ? Math.max(14, Math.min(56, Math.round(Number(settings.PieMenu.deadZone)))) : defaults.PieMenu.deadZone
    property bool   pieMenuTriggerOnRelease: (settings && settings.PieMenu && settings.PieMenu.triggerOnRelease !== undefined)
        ? settings.PieMenu.triggerOnRelease === true : defaults.PieMenu.triggerOnRelease
    property var    pieMenuActions: (settings && settings.PieMenu && Array.isArray(settings.PieMenu.actions) && settings.PieMenu.actions.length > 0)
        ? settings.PieMenu.actions : defaults.PieMenu.actions

    // Screen Recording
    property string screenRecordSaveDir: (settings && settings.ScreenRecord && settings.ScreenRecord.saveDir !== undefined)
        ? String(settings.ScreenRecord.saveDir || "") : defaults.ScreenRecord.saveDir
    property int    screenRecordFps: (settings && settings.ScreenRecord && Number(settings.ScreenRecord.fps) === 30)
        ? 30 : 60
    property bool   screenRecordAudio: (settings && settings.ScreenRecord && settings.ScreenRecord.recordAudio !== undefined)
        ? settings.ScreenRecord.recordAudio === true : defaults.ScreenRecord.recordAudio
    property bool   screenRecordMic: (settings && settings.ScreenRecord && settings.ScreenRecord.recordMic !== undefined)
        ? settings.ScreenRecord.recordMic === true : defaults.ScreenRecord.recordMic
    property string screenRecordCaptureMode: (settings && settings.ScreenRecord && String(settings.ScreenRecord.captureMode) === "region")
        ? "region" : "screen"
    property string screenRecordBackend: {
        var b = (settings && settings.ScreenRecord && settings.ScreenRecord.backend) ? String(settings.ScreenRecord.backend) : "auto"
        return (b === "gpu-screen-recorder" || b === "wf-recorder") ? b : "auto"
    }
    property bool   screenRecordShowKeystrokes: (settings && settings.ScreenRecord && settings.ScreenRecord.showKeystrokes !== undefined)
        ? settings.ScreenRecord.showKeystrokes === true : defaults.ScreenRecord.showKeystrokes

    // Native Rust Wallpaper Palette Engine (`qsua palette`)
    property bool   paletteAutoExtract: (settings && settings.Palette && settings.Palette.autoExtract !== undefined)
        ? settings.Palette.autoExtract === true : defaults.Palette.autoExtract
    property string paletteHarmony: {
        var h = (settings && settings.Palette && settings.Palette.harmony) ? String(settings.Palette.harmony).toLowerCase() : "calm"
        return (h === "vibrant" || h === "monochrome" || h === "contrast") ? h : "calm"
    }
    property bool   paletteSyncKitty: (settings && settings.Palette && settings.Palette.syncKitty !== undefined)
        ? settings.Palette.syncKitty === true : defaults.Palette.syncKitty
    property bool   paletteSyncGtk: (settings && settings.Palette && settings.Palette.syncGtk !== undefined)
        ? settings.Palette.syncGtk === true : defaults.Palette.syncGtk

    // Interactive Desktop Icons
    property bool   desktopIconsEnabled: (settings && settings.DesktopIcons && settings.DesktopIcons.enabled !== undefined)
        ? settings.DesktopIcons.enabled === true : defaults.DesktopIcons.enabled
    property string desktopIconsSize: {
        var s = (settings && settings.DesktopIcons && settings.DesktopIcons.iconSize) ? String(settings.DesktopIcons.iconSize).toLowerCase() : "normal"
        return (s === "compact" || s === "large") ? s : "normal"
    }
    property string desktopIconsSortBy: {
        var s = (settings && settings.DesktopIcons && settings.DesktopIcons.sortBy) ? String(settings.DesktopIcons.sortBy).toLowerCase() : "manual"
        return (s === "name" || s === "date" || s === "type" || s === "size") ? s : "manual"
    }
    property bool   desktopIconsShowHidden: (settings && settings.DesktopIcons && settings.DesktopIcons.showHidden !== undefined)
        ? settings.DesktopIcons.showHidden === true : defaults.DesktopIcons.showHidden
    property bool   desktopIconsShowThumbnails: (settings && settings.DesktopIcons && settings.DesktopIcons.showThumbnails !== undefined)
        ? settings.DesktopIcons.showThumbnails === true : defaults.DesktopIcons.showThumbnails

    property var _dummy: settings
}
