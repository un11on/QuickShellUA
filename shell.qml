//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import "./components"
import "./components/widgets"
import "./components/clipboard"
import "./components/keyboard"
import "./components/osd"
import "./components/settings/ThemePresets.js" as ThemePresets

ShellRoot {
    id: root

    // Мова інтерфейсу: єдине джерело істини — settings.json (Config).
    // Зміна в LanguagePage оновлює Config, а Binding миттєво перемикає I18n
    // без перезапуску оболонки.
    Binding {
        target: I18n
        property: "language"
        value: Config.interfaceLanguage
    }

    // Єдиний host-screen для shell. Довготривало зберігається лише ім'я:
    // ShellScreen після відключення стає dangling і не оживає при reconnect.
    readonly property int hostFailoverGraceMs: 250
    property string hostScreenName: ""
    readonly property var hostScreen: root.screenByName(root.hostScreenName)
    property bool hostTransitioning: true
    property bool hostGraceExpired: false
    property int hostTransitionGeneration: 0

    // Основний монітор із settings.json (лише для режиму декількох моніторів).
    // Порожній рядок = режим вимкнено або монітор ще не обрано: поведінка
    // залишається такою самою, як із одним дисплеєм.
    property string configuredPrimaryName: Config.monitorsMultiMonitorMode
        ? String(Config.monitorsPrimary || "") : ""

    onConfiguredPrimaryNameChanged: Qt.callLater(root.reconcileScreens)

    function screenByName(name) {
        if (!name)
            return null

        var screens = Quickshell.screens
        for (var i = 0; i < screens.length; ++i) {
            var candidate = screens[i]
            if (candidate && candidate.name === name)
                return candidate
        }
        return null
    }

    function focusedAvailableScreen() {
        var name = CompositorService.focusedMonitorName
        return name !== "" ? root.screenByName(name) : null
    }

    function geometricFallbackScreen() {
        var screens = Quickshell.screens
        var best = null

        for (var i = 0; i < screens.length; ++i) {
            var candidate = screens[i]
            if (!candidate)
                continue
            if (!best
                    || candidate.x < best.x
                    || (candidate.x === best.x && candidate.y < best.y)
                    || (candidate.x === best.x && candidate.y === best.y
                        && candidate.name < best.name)) {
                best = candidate
            }
        }
        return best
    }

    function fallbackScreen() {
        return root.focusedAvailableScreen() || root.geometricFallbackScreen()
    }

    function scheduleHostReady(expectedName) {
        hostFailoverTimer.stop()
        root.hostGraceExpired = false
        root.hostTransitioning = true
        root.hostTransitionGeneration++
        Qt.callLater(root.finishHostTransition,
                     root.hostTransitionGeneration,
                     expectedName)
    }

    function assignHostScreen(screen) {
        if (!screen)
            return

        // Той самий connector уже host: не перезапускаємо transition, щоб
        // TopBar не ховався/показувався на кожному reconcile.
        if (root.hostScreenName === screen.name) {
            if (root.hostTransitioning)
                root.scheduleHostReady(screen.name)
            else {
                hostFailoverTimer.stop()
                root.hostGraceExpired = false
            }
            return
        }

        root.hostScreenName = screen.name
        root.scheduleHostReady(root.hostScreenName)
    }

    function finishHostTransition(generation, expectedName) {
        if (generation !== root.hostTransitionGeneration
                || expectedName !== root.hostScreenName)
            return

        if (!root.screenByName(expectedName)) {
            root.startHostGrace()
            return
        }

        root.hostGraceExpired = false
        root.hostTransitioning = false
    }

    function startHostGrace() {
        if (!root.hostScreenName) {
            root.hostTransitioning = true
            return
        }

        root.hostTransitioning = true
        root.hostGraceExpired = false
        root.hostTransitionGeneration++
        hostFailoverTimer.generation = root.hostTransitionGeneration
        hostFailoverTimer.missingName = root.hostScreenName
        hostFailoverTimer.restart()
    }

    function completeHostGrace(generation, missingName) {
        if (generation !== root.hostTransitionGeneration
                || missingName !== root.hostScreenName)
            return

        // Той самий connector повернувся до завершення grace period:
        // використовуємо новий живий ShellScreen і скасовуємо failover.
        if (root.screenByName(missingName)) {
            root.scheduleHostReady(missingName)
            return
        }

        root.hostGraceExpired = true
        var fallback = root.fallbackScreen()
        if (fallback)
            root.assignHostScreen(fallback)
    }

    function reconcileScreens() {
        // --- Режим декількох моніторів: TopBar лише на основному екрані ---
        if (root.configuredPrimaryName !== "") {
            var primary = root.screenByName(root.configuredPrimaryName)

            // Збережений основний підключений — він і є host. Ця ж гілка
            // повертає TopBar на нього після reconnect.
            if (primary) {
                root.assignHostScreen(primary)
                return
            }

            // Основний відключений: поточний живий host стає тимчасовим
            // fallback'ом і лишається ним до повернення збереженого монітора.
            var currentFallback = root.screenByName(root.hostScreenName)
            if (currentFallback) {
                if (root.hostTransitioning)
                    root.scheduleHostReady(root.hostScreenName)
                else {
                    hostFailoverTimer.stop()
                    root.hostGraceExpired = false
                }
                return
            }

            // Fallback ще не обрано — беремо будь-який доступний екран.
            var temporary = root.fallbackScreen()
            if (temporary)
                root.assignHostScreen(temporary)
            else
                root.hostTransitioning = true
            return
        }

        // --- Звичайна поведінка (один монітор / режим вимкнено) ---
        var current = root.screenByName(root.hostScreenName)

        if (current) {
            if (root.hostTransitioning)
                root.scheduleHostReady(root.hostScreenName)
            else {
                hostFailoverTimer.stop()
                root.hostGraceExpired = false
            }
            return
        }

        // Перший вибір після запуску або запуск без жодного екрана.
        if (!root.hostScreenName) {
            var initial = root.fallbackScreen()
            if (initial)
                root.assignHostScreen(initial)
            else
                root.hostTransitioning = true
            return
        }

        if (hostFailoverTimer.running)
            return

        // Grace уже минув без екранів. Перший доступний fallback вибираємо
        // відразу; якщо повернувся старий host, гілка current вище відновить його.
        if (root.hostGraceExpired) {
            var fallback = root.fallbackScreen()
            if (fallback)
                root.assignHostScreen(fallback)
            return
        }

        root.startHostGrace()
    }

    Timer {
        id: hostFailoverTimer
        interval: root.hostFailoverGraceMs
        repeat: false
        property int generation: -1
        property string missingName: ""
        onTriggered: root.completeHostGrace(generation, missingName)
    }

    Connections {
        target: Quickshell
        function onScreensChanged() {
            root.reconcileScreens()
        }
    }

    Component.onCompleted: {
        Qt.callLater(root.reconcileScreens)
        WallpaperService.initialize()
        root.registerSurfaces()
    }

    function registerSurfaces() {
        SurfaceRouter.register({
            id: "controlCenter",
            aliases: ["cc", "settings", "controlcenter"],
            exclusiveGroup: "modal",
            open: function(params) {
                var page = ""
                if (typeof params === "string") {
                    page = params
                } else if (params && typeof params === "object") {
                    if (params.page !== undefined) page = String(params.page || "")
                    if (params.settingId !== undefined && String(params.settingId) !== "") {
                        SurfaceRouter.pendingSettingId = String(params.settingId)
                        SurfaceRouter.pendingSubTab = String(params.subTab || "")
                    }
                }
                root._openControlCenterDirect(page)
            },
            close: function() { root._closeControlCenterDirect() },
            isOpen: function() { return controlCenter.visible || controlCenter._wantOpen || root.ccPendingOpen },
            forceUnload: function() { ccLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: ccLoader.loaded,
                    keepAlive: ccLoader.keepAlive,
                    warmCached: ccLoader.warmCached,
                    page: controlCenter.currentPage
                }
            }
        })

        SurfaceRouter.register({
            id: "sidePanel",
            aliases: ["sidebar", "ai", "weather", "notes", "timer"],
            exclusiveGroup: "modal",
            open: function(params) {
                var tab = (typeof params === "string") ? params
                    : (params && params.tab ? String(params.tab) : "")
                sidePanel._openDirect(tab)
            },
            close: function() { sidePanel._closeDirect() },
            isOpen: function() { return sidePanel.opened || sidePanel._wantOpen },
            forceUnload: function() { sidePanelLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: sidePanelLoader.loaded,
                    keepAlive: sidePanelLoader.keepAlive,
                    warmCached: sidePanelLoader.warmCached,
                    activeTab: sidePanelLoader.item ? sidePanelLoader.item.activeTab : ""
                }
            }
        })

        SurfaceRouter.register({
            id: "wallpaperPicker",
            aliases: ["wallpaper", "wallpapers", "picker"],
            exclusiveGroup: "modal",
            open: function() { wallpaperPicker._openDirect() },
            close: function() { wallpaperPicker._closeDirect() },
            isOpen: function() { return (wallpaperPicker.shown && !wallpaperPicker.closing) || wallpaperPicker._wantOpen },
            forceUnload: function() { wallpaperPickerLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: wallpaperPickerLoader.loaded,
                    keepAlive: wallpaperPickerLoader.keepAlive,
                    warmCached: wallpaperPickerLoader.warmCached
                }
            }
        })

        SurfaceRouter.register({
            id: "workspaceOverview",
            aliases: ["overview", "workspaces-overview"],
            exclusiveGroup: "modal",
            open: function() { workspaceOverview._openDirect() },
            close: function() { workspaceOverview._closeDirect() },
            isOpen: function() { return (workspaceOverview.shown && !workspaceOverview.closing) || workspaceOverview._wantOpen },
            forceUnload: function() { workspaceOverviewLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: workspaceOverviewLoader.loaded,
                    keepAlive: workspaceOverviewLoader.keepAlive,
                    warmCached: workspaceOverviewLoader.warmCached
                }
            }
        })

        SurfaceRouter.register({
            id: "commandPalette",
            aliases: ["palette", "launcher"],
            exclusiveGroup: "modal",
            open: function() { commandPalette._openDirect() },
            close: function() { commandPalette._closeDirect() },
            isOpen: function() { return (commandPalette.shown && !commandPalette.closing) || commandPalette._wantOpen },
            forceUnload: function() { commandPaletteLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: commandPaletteLoader.loaded,
                    keepAlive: commandPaletteLoader.keepAlive,
                    warmCached: commandPaletteLoader.warmCached
                }
            }
        })

        SurfaceRouter.register({
            id: "powerOverlay",
            aliases: ["power"],
            exclusiveGroup: "modal",
            open: function() { powerOverlay._openDirect() },
            close: function() { powerOverlay._closeDirect() },
            isOpen: function() { return (powerOverlay.shown && !powerOverlay.closing) || powerOverlay._wantOpen },
            forceUnload: function() { powerOverlayLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: powerOverlayLoader.loaded,
                    keepAlive: powerOverlayLoader.keepAlive,
                    warmCached: powerOverlayLoader.warmCached
                }
            }
        })

        SurfaceRouter.register({
            id: "clipboard",
            aliases: ["clipboardmanager", "clip"],
            exclusiveGroup: "modal",
            open: function() { clipboardManager._openDirect() },
            close: function() { clipboardManager._closeDirect() },
            isOpen: function() { return (clipboardManager.shown && !clipboardManager.closing) || clipboardManager._wantOpen },
            forceUnload: function() { clipboardLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: clipboardLoader.loaded,
                    keepAlive: clipboardLoader.keepAlive,
                    warmCached: clipboardLoader.warmCached
                }
            }
        })

        SurfaceRouter.register({
            id: "pieMenu",
            aliases: ["pie", "radial"],
            exclusiveGroup: "modal",
            open: function(params) { pieMenu._openDirect(params === "hold" || params === true) },
            close: function() { pieMenu._closeDirect() },
            isOpen: function() { return (pieMenu.shown && !pieMenu.closing) || pieMenu._wantOpen },
            forceUnload: function() { pieMenuLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: pieMenuLoader.loaded,
                    keepAlive: pieMenuLoader.keepAlive,
                    warmCached: pieMenuLoader.warmCached
                }
            }
        })

        SurfaceRouter.register({
            id: "hotkeyCheatsheet",
            aliases: ["cheatsheet", "keybinds", "hotkeys"],
            exclusiveGroup: "modal",
            open: function() { hotkeyCheatsheet._openDirect() },
            close: function() { hotkeyCheatsheet._closeDirect() },
            isOpen: function() { return (hotkeyCheatsheet.shown && !hotkeyCheatsheet.closing) || hotkeyCheatsheet._wantOpen },
            forceUnload: function() { cheatsheetLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: cheatsheetLoader.loaded,
                    keepAlive: cheatsheetLoader.keepAlive,
                    warmCached: cheatsheetLoader.warmCached
                }
            }
        })

        SurfaceRouter.register({
            id: "shot",
            aliases: ["screenshot", "picker", "qr"],
            exclusiveGroup: "modal",
            open: function(params) {
                var m = (typeof params === "string" && params.length > 0) ? params : "region"
                shotStudio._openDirect(m)
            },
            close: function() { shotStudio._closeDirect() },
            isOpen: function() { return shotStudio.shown || shotStudio._wantOpen },
            forceUnload: function() { shotLoader.forceUnloadNow() },
            status: function() {
                return {
                    loaded: shotLoader.loaded,
                    keepAlive: shotLoader.keepAlive,
                    warmCached: shotLoader.warmCached,
                    mode: shotStudio._pendingMode
                }
            }
        })
    }

    // Background notification server must exist even without any window open.
    property var _notificationServiceBootstrap: NotificationService
    property var _audioServiceBootstrap: AudioService
    property var _mediaServiceBootstrap: MediaService
    property var _cursorManagerBootstrap: CursorManager
    property var _osdServiceBootstrap: OsdService

    OsdPopup {
        id: osdPopup
    }

    // Interactive Desktop Icons Layer (WlrLayer.Bottom, strictly below WidgetEngine;
    // unloads completely via IdleLazyLoader when disabled -> 0 RAM / 0 inotify fds).
    IdleLazyLoader {
        id: desktopIconsLoader
        sourceUrl: "components/DesktopIconsLayer.qml"
        wanted: Config.desktopIconsEnabled && !SafeModeService.safeMode
        unloadDelay: 300
    }

    Connections {
        target: desktopIconsLoader.item
        function onOpenWallpaperPickerRequested() { SurfaceRouter.open("wallpaper") }
        function onOpenSettingsRequested() { root.openControlCenter("widgets") }
    }

    // Desktop Widget Engine. It creates no fullscreen surfaces until at least
    // one enabled widget exists on a live screen or edit mode is requested.
    WidgetEngine {
        id: widgetEngine
        onOpenSettingsRequested: {
            root.openControlCenter("widgets")
        }
    }

    // Публічний IPC для гарячих клавіш Quickshell.
    // Super + Z у hyprland.lua викликає `quickshell ipc call dashboard toggle`.
    // toggle() використовує той самий TopBar.togglePopup, що й клік по годиннику:
    // відкриває DashboardMenu.openPanel(), а при visible === true — closePanel().
    // Нові екземпляри вікна не створюються.
    IpcHandler {
        target: "dashboard"

        function open(): string {
            if (topBar.activePopup !== "dashboard")
                topBar.togglePopup("dashboard")
            return topBar.activePopup
        }

        function toggle(): string {
            topBar.togglePopup("dashboard")
            return topBar.activePopup
        }

        function close(): string {
            if (topBar.activePopup === "dashboard")
                topBar.togglePopup("dashboard")
            return topBar.activePopup
        }
    }

    // ВРЕМЕННЫЙ диагностический хук (удалю после фикса):
    // quickshell ipc call diag toggle dashboard|notifications|media
    // quickshell ipc call diag show|hide dashboard|history|media|wifi|bluetooth
    // quickshell ipc call diag position top|bottom|left|right
    // quickshell ipc call diag state
    // quickshell ipc call diag tray
    IpcHandler {
        target: "diag"
        function tray(): string {
            var items = []
            var values = SystemTray.items.values
            for (var i = 0; i < values.length; i++) {
                var it = values[i]
                items.push({
                    id: it.id, title: it.title, icon: it.icon,
                    status: String(it.status), category: String(it.category)
                })
            }
            return JSON.stringify({
                modelCount: SystemTray.items.values.length,
                repeaterCount: topBar.trayCapsule.itemCount,
                hasItems: topBar.trayCapsule.hasItems,
                capsuleWidth: topBar.trayCapsule.width,
                items: items
            })
        }

        function toggle(name: string) {
            if (name === "dashboard" || name === "notifications" || name === "media")
                topBar.togglePopup(name)
        }

        // Тест: показать popup без grab-фокуса (grab-попап нельзя открыть без
        // ввода на баре; геометрия позиционера при этом идентична).
        function popup(name: string) {
            var key = name === "history" ? "notifications" : name
            topBar._testNoGrab = true
            if (topBar.openPopup) topBar.openPopup(key)
            topBar._testNoGrab = false
        }

        function close(name: string) {
            var key = name === "history" ? "notifications" : name
            if (topBar.activePopup === key)
                topBar.closeAllPopups()
        }

        // Тест: переключить положение панели (top|bottom|left|right).
        function position(name: string) {
            if (name === "top" || name === "bottom" || name === "left" || name === "right")
                Config.setProp("Panel.position", name)
            return Config.panelPosition
        }

        // Діагностика завантаження сторінки налаштувань (без створення вікна):
        // quickshell ipc call diag page
        function page(): string {
            var url = Quickshell.shellDir + "/components/settings/MediaPlayerPage.qml"
            var c = Qt.createComponent(url)
            var out = {
                url: url,
                status: c.status === Component.Ready ? "ready"
                    : (c.status === Component.Loading ? "loading" : "error"),
                error: c.status === Component.Ready ? "" : String(c.errorString())
            }
            if (typeof c.destroy === "function")
                c.destroy()
            return JSON.stringify(out)
        }

        // Діагностика LEGO-модуля медіаплеєра: чи створений він розкладкою,
        // який MPRIS-плеєр опубліковано в TopBar і які дії доступні.
        function media(): string {
            var p = topBar.mediaPlayer
            var layout = Config.panelLayout || ({})
            var zones = ["left", "center", "right", "disabled"]
            var moduleZone = ""
            for (var z = 0; z < zones.length; z++) {
                var list = layout[zones[z]] || []
                for (var i = 0; i < list.length; i++) {
                    if (list[i] && list[i].id === "mediaplayer")
                        moduleZone = zones[z]
                }
            }
            var anchor = topBar.mediaAnchorItem
            var pos = anchor ? PanelController.itemWindowPos(anchor) : ({ x: 0, y: 0 })
            var scr = topBar.targetScreen
            var popup = topBar.mediaPanel
            return JSON.stringify({
                layoutZone: moduleZone,
                modulePresent: anchor !== null,
                popupVisible: popup ? popup.visible : false,
                hasPlayer: p !== null && p !== undefined,
                title: p ? String(p.trackTitle || "") : "",
                artist: p ? String(p.trackArtist || "") : "",
                art: p ? String(p.trackArtUrl || "") : "",
                playing: p ? !!p.isPlaying : false,
                canPrevious: p ? !!p.canGoPrevious : false,
                canPlayPause: p ? !!(p.canPlay || p.canPause || p.canTogglePlaying) : false,
                canNext: p ? !!p.canGoNext : false,
                mediaType: topBar.mediaType,
                panelLinked: PanelController.mediaPanel !== null,
                anchor: {
                    x: topBar.panelWindowPos.x + pos.x,
                    y: topBar.panelWindowPos.y + pos.y,
                    w: anchor ? anchor.width : 0,
                    h: anchor ? anchor.height : 0
                },
                popup: popup ? {
                    w: popup.implicitWidth,
                    h: popup.implicitHeight,
                    rectX: popup.anchor.rect.x,
                    rectY: popup.anchor.rect.y
                } : null,
                screen: scr ? { x: scr.x, y: scr.y, w: scr.width, h: scr.height } : null
            })
        }

        function cc(action: string, page: string): string {
            if (action === "open") root.openControlCenter(page && page.length > 0 ? page : undefined)
            else if (action === "close") root.closeControlCenter()
            else root.toggleControlCenter()
            return JSON.stringify({ visible: controlCenter.visible, page: controlCenter.currentPage })
        }

        // Тест точного шляху кнопки «Налаштування» з DashboardMenu:
        // closePanel() + emit openControlCenter (як SettingsBtn.onClicked).
        function dashboardSettings(): string {
            if (!topBar.systemMenu) return "no-dashboard"
            topBar.systemMenu.closePanel()
            topBar.systemMenu.openControlCenter()
            return JSON.stringify({ visible: controlCenter.visible, page: controlCenter.currentPage, active: topBar.activePopup })
        }

        // Имитация закрытия изнутри окна (Esc / × / клик вне окна).
        function ccDirectClose(): string {
            if (ccLoader.item) ccLoader.item.close()
            return JSON.stringify({ visible: controlCenter.visible, wantOpen: controlCenter._wantOpen })
        }

        function ccStatus(): string {
            return JSON.stringify({
                visible: controlCenter.visible,
                loaded: ccLoader.loaded,
                active: ccLoader.active,
                keepAlive: ccLoader.keepAlive,
                warmCached: ccLoader.warmCached,
                wantOpen: controlCenter._wantOpen,
                pendingOpen: root.ccPendingOpen,
                page: controlCenter.currentPage,
                pendingSettingId: SurfaceRouter.pendingSettingId
            })
        }

        function surfaces(): string {
            return JSON.stringify(SurfaceRouter.snapshot())
        }

        function forceUnload(name: string): string {
            var list = SurfaceRouter.forceUnload(name)
            return JSON.stringify({ unloaded: list, snapshot: SurfaceRouter.snapshot() })
        }

        function openSetting(page: string, settingId: string): string {
            SurfaceRouter.openSetting(page, settingId, "")
            return JSON.stringify({
                visible: controlCenter.visible,
                page: controlCenter.currentPage,
                pendingSettingId: SurfaceRouter.pendingSettingId
            })
        }

        function openSubTab(page: string, subTab: string): string {
            SurfaceRouter.openSetting(page, "", subTab)
            return JSON.stringify({
                visible: controlCenter.visible,
                page: controlCenter.currentPage,
                pendingSubTab: SurfaceRouter.pendingSubTab
            })
        }

        function ccNav(): string {
            if (!ccLoader.item || typeof ccLoader.item.navState !== "function")
                return JSON.stringify({ loaded: false })
            return JSON.stringify(ccLoader.item.navState())
        }

        function vizState(): string {
            return JSON.stringify(MediaAudioService.vizState())
        }

        function daemonStatus(): string {
            DaemonService.requestStatus()
            var snap = DaemonService.statusSnapshot()
            snap.polkitRegistered = polkitPrompt.isRegistered
            snap.sharing = CompositorService.sharing
            return JSON.stringify(snap)
        }

        function notif(): string {
            var n = 0
            for (var k in NotificationService.notifTimes) n++
            return JSON.stringify({
                count: NotificationService.notifModel.values.length,
                unread: NotificationService.unreadCount,
                timestamps: n,
                dnd: NotificationService.dnd,
                revision: NotificationService.notifRevision
            })
        }

        function state(): string {
            var popups = {}
            var wins = topBar.popupWindows
            for (var key in wins) {
                var w = wins[key]
                if (!w) continue
                var bw = w._backingWindow
                popups[key] = {
                    visible: w.visible,
                    w: w.width, h: w.height,
                    iw: w.implicitWidth, ih: w.implicitHeight,
                    x: bw ? bw.x : -1, y: bw ? bw.y : -1,
                    ax: w.anchor.rect.x, ay: w.anchor.rect.y,
                    edges: w.anchor.edges, gravity: w.anchor.gravity
                }
            }
            var scr = PanelController.panelScreen
            var barBwProp = "_backingWindow"
            var barBw = topBar ? topBar[barBwProp] : null
            return JSON.stringify({
                position: PanelController.panelPosition,
                screen: scr ? { name: scr.name, x: scr.x, y: scr.y,
                                w: scr.width, h: scr.height } : null,
                bar: { visible: topBar.visible,
                       x: barBw ? barBw.x : -1, y: barBw ? barBw.y : -1,
                       w: topBar.width, h: topBar.height },
                zones: topBar.zoneMetrics ? topBar.zoneMetrics() : null,
                hypr: { configMode: CompositorService.configMode, version: CompositorService.hyprVersion },
                active: topBar.activePopup,
                popups: popups
            })
        }
    }

    // Верхня панель
    TopBar {
        id: topBar
        targetScreen: root.hostScreen
        targetScreenName: root.hostScreenName
        screenReady: !root.hostTransitioning && root.hostScreen !== null
        aiActive: sidePanel.opened
        onToggleAiRequested: sidePanel.toggle()
        onOpenSidebarTabRequested: function(tab) { sidePanel.open(tab) }
        onOpenControlCenterRequested: root.openControlCenter()
        onOpenPowerOverlayRequested: powerOverlay.open()
    }

    Connections {
        target: AiService
        function onOpenSidebarRequested() { sidePanel.open("intelligence") }
    }

    // Висувна бічна панель (Intelligence + Погода + Нотатки + Таймер) — двофазний IdleLazyLoader (40 с теплий кеш)
    IdleLazyLoader {
        id: sidePanelLoader
        sourceUrl: "components/SidePanel.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.shown && !it.closing && !it.capturing }
        onItemLoaded: sidePanel._apply()
    }
    Connections {
        target: sidePanelLoader.item
        function onShownChanged() { sidePanel._sync() }
        function onClosingChanged() { sidePanel._sync() }
    }
    QtObject {
        id: sidePanel
        property bool _wantOpen: false
        property string _pendingTab: ""
        readonly property bool opened: sidePanelLoader.item ? sidePanelLoader.item.opened : false
        readonly property bool loaded: sidePanelLoader.loaded
        function _apply() {
            if (!sidePanelLoader.item) return
            if (_wantOpen) {
                var tab = _pendingTab
                _pendingTab = ""
                sidePanelLoader.item.open(tab)
            } else {
                sidePanelLoader.item.close()
            }
        }
        function _sync() {
            if (!sidePanelLoader.item) return
            if (!sidePanelLoader.item.shown && !sidePanelLoader.item.closing) {
                _wantOpen = false
                sidePanelLoader.wanted = false
                SurfaceRouter.notifyClosed("sidePanel")
            }
        }
        function _openDirect(tab) {
            if (topBar && typeof topBar.closeAllPopups === "function")
                topBar.closeAllPopups()
            _pendingTab = (tab !== undefined && tab !== null) ? String(tab) : ""
            _wantOpen = true
            sidePanelLoader.wanted = true
            if (sidePanelLoader.item)
                _apply()
        }
        function _closeDirect() {
            _wantOpen = false
            sidePanelLoader.wanted = false
            if (sidePanelLoader.item)
                sidePanelLoader.item.close()
        }
        function open(tab) { SurfaceRouter.open("sidePanel", tab) }
        function close() { SurfaceRouter.close("sidePanel") }
        function toggle() { SurfaceRouter.toggle("sidePanel", "") }
    }
    IpcHandler {
        target: "sidebar"
        function toggle(): void { sidePanel.toggle() }
        function open(tab: string): void { sidePanel.open(tab) }
        function close(): void { sidePanel.close() }
        function status(): string {
            return JSON.stringify({
                loaded: sidePanel.loaded,
                keepAlive: sidePanelLoader.keepAlive,
                loaderStatus: sidePanelLoader.status,
                opened: sidePanel.opened,
                activeTab: sidePanelLoader.item ? sidePanelLoader.item.activeTab : ""
            })
        }
    }

    // Спливаючі тости сповіщень (реєструється в NotificationService.registerToastHost)
    NotificationPopup {
        id: notificationPopup
    }

    // Control Center — вікно налаштувань (двофазний IdleLazyLoader, 40 с теплий кеш)
    property bool ccPendingOpen: false
    property string ccPendingPage: ""

    function _openControlCenterDirect(tabOrPage) {
        if (topBar && typeof topBar.closeAllPopups === "function")
            topBar.closeAllPopups()
        var page = (tabOrPage === undefined || tabOrPage === null) ? "" : String(tabOrPage)
        ccPendingOpen = true
        if (page !== "") {
            ccPendingPage = page
            controlCenter.currentPage = page
        }
        controlCenter._wantOpen = true
        ccLoader.wanted = true
        if (ccLoader.item) {
            if (ccPendingPage !== "" && ccLoader.item.currentPage !== ccPendingPage)
                ccLoader.item.currentPage = ccPendingPage
            ccPendingOpen = false
            ccPendingPage = ""
            ccLoader.item.open()
        }
    }

    function _closeControlCenterDirect() {
        ccPendingOpen = false
        ccPendingPage = ""
        controlCenter._wantOpen = false
        ccLoader.wanted = false
        if (ccLoader.item)
            ccLoader.item.close()
    }

    // Єдина надійна точка відкриття: строго open через SurfaceRouter (ніколи не toggle).
    function openControlCenter(tabOrPage) {
        SurfaceRouter.open("controlCenter", tabOrPage)
    }

    // Єдина точка закриття через SurfaceRouter.
    function closeControlCenter() {
        SurfaceRouter.close("controlCenter")
    }

    function toggleControlCenter() {
        SurfaceRouter.toggle("controlCenter")
    }

    IdleLazyLoader {
        id: ccLoader
        sourceUrl: "components/ControlCenter.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.visible }
        beforeUnload: function(it) {
            if (it && typeof it.unloadPage === "function")
                it.unloadPage()
        }
        onItemLoaded: function(item) {
            if (controlCenter.currentPage !== "" && item.currentPage !== controlCenter.currentPage)
                item.currentPage = controlCenter.currentPage
            if (root.ccPendingOpen) {
                if (root.ccPendingPage !== "" && item.currentPage !== root.ccPendingPage)
                    item.currentPage = root.ccPendingPage
                root.ccPendingOpen = false
                root.ccPendingPage = ""
                controlCenter._wantOpen = true
                item.open()
            } else if (controlCenter._wantOpen) {
                item.open()
            } else {
                item.close()
            }
        }
    }
    Connections {
        target: ccLoader.item
        function onVisibleChanged() {
            controlCenter._sync()
        }
        function onCurrentPageChanged() {
            if (ccLoader.item)
                controlCenter.currentPage = ccLoader.item.currentPage
        }
    }
    QtObject {
        id: controlCenter
        property bool _wantOpen: false
        property string currentPage: "monitors"
        readonly property bool visible: ccLoader.item ? ccLoader.item.visible : false
        onCurrentPageChanged: {
            if (ccLoader.item && ccLoader.item.currentPage !== currentPage)
                ccLoader.item.currentPage = currentPage
        }
        function _sync() {
            if (!ccLoader.item) return
            if (ccLoader.item.visible) {
                _wantOpen = true
                root.ccPendingOpen = false
                root.ccPendingPage = ""
                ccLoader.wanted = true
            } else {
                _wantOpen = false
                root.ccPendingOpen = false
                ccLoader.wanted = false
                SurfaceRouter.notifyClosed("controlCenter")
            }
        }
        function open(page) { root.openControlCenter(page) }
        function close() { root.closeControlCenter() }
        function toggle() { root.toggleControlCenter() }
    }

    // ============================================================
    // Ленивые окна: WallpaperPicker (Wallpaper Studio), WorkspaceOverview, CommandPalette
    // ============================================================
    IdleLazyLoader {
        id: wallpaperPickerLoader
        sourceUrl: "components/WallpaperPicker.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.shown && !it.closing && !it.capturing }
        onItemLoaded: wallpaperPicker._apply()
    }
    Connections {
        target: wallpaperPickerLoader.item
        function onSettingsRequested() { root.openControlCenter("wallpaper") }
        function onShownChanged() { wallpaperPicker._sync() }
        function onClosingChanged() { wallpaperPicker._sync() }
    }
    QtObject {
        id: wallpaperPicker
        property bool _wantOpen: false
        readonly property bool shown: wallpaperPickerLoader.item ? wallpaperPickerLoader.item.shown : false
        readonly property bool closing: wallpaperPickerLoader.item ? wallpaperPickerLoader.item.closing : false
        function _apply() {
            if (!wallpaperPickerLoader.item) return
            if (_wantOpen) wallpaperPickerLoader.item.open()
            else wallpaperPickerLoader.item.close()
        }
        function _sync() {
            if (!wallpaperPickerLoader.item) return
            if (!wallpaperPickerLoader.item.shown && !wallpaperPickerLoader.item.closing) {
                _wantOpen = false
                wallpaperPickerLoader.wanted = false
                SurfaceRouter.notifyClosed("wallpaperPicker")
            }
        }
        function _openDirect() {
            if (topBar && typeof topBar.closeAllPopups === "function")
                topBar.closeAllPopups()
            _wantOpen = true
            wallpaperPickerLoader.wanted = true
            if (wallpaperPickerLoader.item)
                _apply()
        }
        function _closeDirect() {
            _wantOpen = false
            wallpaperPickerLoader.wanted = false
            if (wallpaperPickerLoader.item) wallpaperPickerLoader.item.close()
        }
        function open() { SurfaceRouter.open("wallpaperPicker") }
        function close() { SurfaceRouter.close("wallpaperPicker") }
        function toggle() { SurfaceRouter.toggle("wallpaperPicker") }
    }
    Connections {
        target: WallpaperService
        function onOpenPickerRequested() { wallpaperPicker.open() }
    }

    IdleLazyLoader {
        id: workspaceOverviewLoader
        sourceUrl: "components/WorkspaceOverview.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.shown && !it.closing && !it.capturing }
        onItemLoaded: workspaceOverview._apply()
    }
    Connections {
        target: workspaceOverviewLoader.item
        function onShownChanged() { workspaceOverview._sync() }
        function onClosingChanged() { workspaceOverview._sync() }
    }
    QtObject {
        id: workspaceOverview
        property bool _wantOpen: false
        readonly property bool shown: workspaceOverviewLoader.item ? workspaceOverviewLoader.item.shown : false
        readonly property bool visible: workspaceOverviewLoader.item ? workspaceOverviewLoader.item.visible : false
        readonly property bool closing: workspaceOverviewLoader.item ? workspaceOverviewLoader.item.closing : false
        function _apply() {
            if (!workspaceOverviewLoader.item) return
            if (_wantOpen) workspaceOverviewLoader.item.open()
            else workspaceOverviewLoader.item.close()
        }
        function _sync() {
            if (!workspaceOverviewLoader.item) return
            if (!workspaceOverviewLoader.item.shown && !workspaceOverviewLoader.item.closing) {
                _wantOpen = false
                workspaceOverviewLoader.wanted = false
                SurfaceRouter.notifyClosed("workspaceOverview")
            }
        }
        function _openDirect() {
            if (topBar && typeof topBar.closeAllPopups === "function")
                topBar.closeAllPopups()
            _wantOpen = true
            workspaceOverviewLoader.wanted = true
            if (workspaceOverviewLoader.item)
                _apply()
        }
        function _closeDirect() {
            _wantOpen = false
            workspaceOverviewLoader.wanted = false
            if (workspaceOverviewLoader.item) workspaceOverviewLoader.item.close()
        }
        function open() { SurfaceRouter.open("workspaceOverview") }
        function close() { SurfaceRouter.close("workspaceOverview") }
        function toggle() { SurfaceRouter.toggle("workspaceOverview") }
    }

    IdleLazyLoader {
        id: commandPaletteLoader
        sourceUrl: "components/palette/CommandPalette.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.shown && !it.closing && !it._pending }
        onItemLoaded: function(item) {
            item.topBar = topBar
            item.controlCenter = controlCenter
            item.wallpaperPicker = wallpaperPicker
            item.workspaceOverview = workspaceOverview
            item.sidePanel = sidePanel
            commandPalette._apply()
        }
    }
    Connections {
        target: commandPaletteLoader.item
        function onShownChanged() { commandPalette._sync() }
        function onClosingChanged() { commandPalette._sync() }
        function on_PendingChanged() { commandPalette._sync() }
    }
    QtObject {
        id: commandPalette
        property bool _wantOpen: false
        readonly property bool shown: commandPaletteLoader.item ? commandPaletteLoader.item.shown : false
        readonly property bool closing: commandPaletteLoader.item ? commandPaletteLoader.item.closing : false
        function _apply() {
            if (!commandPaletteLoader.item) return
            if (_wantOpen) commandPaletteLoader.item.open()
            else commandPaletteLoader.item.close()
        }
        function _sync() {
            if (!commandPaletteLoader.item) return
            if (!commandPaletteLoader.item.shown && !commandPaletteLoader.item.closing
                    && !commandPaletteLoader.item._pending) {
                _wantOpen = false
                commandPaletteLoader.wanted = false
                SurfaceRouter.notifyClosed("commandPalette")
            }
        }
        function _openDirect() {
            if (topBar && typeof topBar.closeAllPopups === "function")
                topBar.closeAllPopups()
            _wantOpen = true
            commandPaletteLoader.wanted = true
            if (commandPaletteLoader.item)
                _apply()
        }
        function _closeDirect() {
            _wantOpen = false
            commandPaletteLoader.wanted = false
            if (commandPaletteLoader.item) commandPaletteLoader.item.close()
        }
        function open() { SurfaceRouter.open("commandPalette") }
        function close() { SurfaceRouter.close("commandPalette") }
        function toggle() { SurfaceRouter.toggle("commandPalette") }
    }

    // Power Overlay (Super + Esc): двофазний IdleLazyLoader (40 с теплий кеш).
    IdleLazyLoader {
        id: powerOverlayLoader
        sourceUrl: "components/PowerOverlay.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.shown && !it.closing && !it.capturing }
        onItemLoaded: powerOverlay._apply()
    }
    Connections {
        target: powerOverlayLoader.item
        function onShownChanged() { powerOverlay._sync() }
        function onClosingChanged() { powerOverlay._sync() }
    }
    QtObject {
        id: powerOverlay
        property bool _wantOpen: false
        readonly property bool shown: powerOverlayLoader.item ? powerOverlayLoader.item.shown : false
        readonly property bool closing: powerOverlayLoader.item ? powerOverlayLoader.item.closing : false
        function _apply() {
            if (!powerOverlayLoader.item) return
            if (_wantOpen) powerOverlayLoader.item.open()
            else powerOverlayLoader.item.close()
        }
        function _sync() {
            if (!powerOverlayLoader.item) return
            if (!powerOverlayLoader.item.shown && !powerOverlayLoader.item.closing) {
                _wantOpen = false
                powerOverlayLoader.wanted = false
                SurfaceRouter.notifyClosed("powerOverlay")
            }
        }
        function _openDirect() {
            if (topBar && typeof topBar.closeAllPopups === "function")
                topBar.closeAllPopups()
            _wantOpen = true
            powerOverlayLoader.wanted = true
            if (powerOverlayLoader.item)
                _apply()
        }
        function _closeDirect() {
            _wantOpen = false
            powerOverlayLoader.wanted = false
            if (powerOverlayLoader.item) powerOverlayLoader.item.close()
        }
        function open() { SurfaceRouter.open("powerOverlay") }
        function close() { SurfaceRouter.close("powerOverlay") }
        function toggle() { SurfaceRouter.toggle("powerOverlay") }
    }

    // IPC для Power Overlay: qs ipc call power toggle|open|close
    IpcHandler {
        target: "power"

        function open(): string {
            powerOverlay.open()
            return powerOverlay.shown ? "open" : "closed"
        }

        function toggle(): string {
            powerOverlay.toggle()
            return powerOverlay.shown ? "open" : "closed"
        }

        function close(): string {
            powerOverlay.close()
            return "closed"
        }
    }

    // Wallpaper IPC stays in root so commands work even when the picker is unloaded.
    // Wallpaper Studio використовує той самий контракт: toggle/open/close/refresh/apply/state.
    IpcHandler {
        target: "wallpaper"
        function toggle(): void { wallpaperPicker.toggle() }
        function open(): void { wallpaperPicker.open() }
        function close(): void { wallpaperPicker.close() }
        function refresh(): string { WallpaperService.refresh(); return "started" }
        function setFolder(path: string): string { WallpaperService.setFolder(path); return "started" }
        function apply(path: string, monitor: string, mode: string): string {
            WallpaperService.applyWallpaper(path, monitor, mode, false); return "started"
        }
        function settings(): void { root.openControlCenter("wallpaper") }
        function layerState(): string { return JSON.stringify(wallpaperLayer.diagState()) }
        function state(): string {
            return JSON.stringify({
                shown: wallpaperPicker.shown,
                closing: wallpaperPicker.closing,
                folder: WallpaperService.folder,
                resolvedFolder: WallpaperService.resolvedFolder,
                total: WallpaperService.totalCount,
                filtered: wallpaperPickerLoader.item ? wallpaperPickerLoader.item.filtered.length : 0,
                current: WallpaperService.currentPath,
                preview: WallpaperService.lastPreviewPath,
                selected: wallpaperPickerLoader.item ? wallpaperPickerLoader.item.selectedPath : "",
                index: wallpaperPickerLoader.item ? wallpaperPickerLoader.item.selectedIndex : -1,
                monitor: Config.wallpaperMonitor,
                mode: Config.wallpaperFillMode,
                loading: WallpaperService.loading,
                error: WallpaperService.error,
                errorIsWarning: WallpaperService.errorIsWarning,
                backendReady: WallpaperService.backendReady,
                backendError: WallpaperService.backendError,
                applying: WallpaperService.applying,
                applyStatus: WallpaperService.applyStatus,
                applyError: WallpaperService.applyError
            })
        }
    }

    // Clipboard Manager — історія буфера обміну на базі нативного qsua clip (Super + C).
    // Двофазний IdleLazyLoader (40 с теплий кеш + повне вивантаження й gc()).
    readonly property bool _unifiedDaemonBoot: DaemonService.running
    property bool _hyprAnimSyncedOnce: false
    Connections {
        target: DaemonService
        function onReadyChanged() {
            if (DaemonService.ready && !root._hyprAnimSyncedOnce) {
                root._hyprAnimSyncedOnce = true
                Config.scheduleHyprlandAnimationSync()
            }
        }
    }
    readonly property bool _clipDaemonBoot: ClipboardService.ready
    IdleLazyLoader {
        id: clipboardLoader
        sourceUrl: "components/clipboard/ClipboardManager.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.shown && !it.closing && !it.capturing }
        onItemLoaded: function(item) {
            item.topBar = topBar
            item.palette = commandPalette
            clipboardManager._apply()
        }
    }
    Connections {
        target: clipboardLoader.item
        function onShownChanged() { clipboardManager._sync() }
        function onClosingChanged() { clipboardManager._sync() }
    }
    QtObject {
        id: clipboardManager
        property bool _wantOpen: false
        readonly property bool shown: clipboardLoader.item ? clipboardLoader.item.shown : false
        readonly property bool closing: clipboardLoader.item ? clipboardLoader.item.closing : false
        function _apply() {
            if (!clipboardLoader.item) return
            if (_wantOpen) clipboardLoader.item.open()
            else clipboardLoader.item.close()
        }
        function _sync() {
            if (!clipboardLoader.item) return
            if (!clipboardLoader.item.shown && !clipboardLoader.item.closing) {
                _wantOpen = false
                clipboardLoader.wanted = false
                SurfaceRouter.notifyClosed("clipboard")
            }
        }
        function _openDirect() {
            if (topBar && typeof topBar.closeAllPopups === "function")
                topBar.closeAllPopups()
            _wantOpen = true
            clipboardLoader.wanted = true
            if (clipboardLoader.item)
                _apply()
        }
        function _closeDirect() {
            _wantOpen = false
            clipboardLoader.wanted = false
            if (clipboardLoader.item)
                clipboardLoader.item.close()
        }
        function open() { SurfaceRouter.open("clipboard") }
        function close() { SurfaceRouter.close("clipboard") }
        function toggle() { SurfaceRouter.toggle("clipboard") }
    }

    // IPC для Clipboard Manager: quickshell ipc call clipboard toggle|open|close
    IpcHandler {
        target: "clipboard"

        function open(): string {
            clipboardManager.open()
            return clipboardManager.shown ? "open" : "closed"
        }

        function toggle(): string {
            clipboardManager.toggle()
            return clipboardManager.shown ? "open" : "closed"
        }

        function close(): string {
            clipboardManager.close()
            return "closed"
        }
    }

    // IPC для Command Palette: quickshell ipc call palette toggle|open|close
    // Навмисно лише три методи — жодного run/exec із довільним текстом.
    IpcHandler {
        target: "palette"

        function open(): string {
            commandPalette.open()
            return commandPalette.shown ? "open" : "closed"
        }

        function toggle(): string {
            commandPalette.toggle()
            return commandPalette.shown ? "open" : "closed"
        }

        function close(): string {
            commandPalette.close()
            return "closed"
        }
    }

    // IPC для Workspace Overview: quickshell ipc call workspaceoverview toggle|open|close
    IpcHandler {
        target: "workspaceoverview"

        function open(): string {
            workspaceOverview.open()
            return "open"
        }

        function toggle(): string {
            workspaceOverview.toggle()
            return workspaceOverview.visible ? "open" : "closed"
        }

        function close(): string {
            workspaceOverview.close()
            return "closed"
        }
    }

    // Единственный владелец IPC target "workspaces" (C-06).
    // Компонент Workspaces пересоздаётся Loader'ом в BarZone, поэтому
    // per-instance IpcHandler дублировался при старте/перестройке панели.
    // Живой экземпляр публикует TopBar.workspacesModule (BarWorkspaces.qml);
    // пока панель пересоздаётся, команды безопасно возвращают "unavailable".
    // Super + X в hyprland.lua: quickshell ipc call workspaces toggleIcons.
    IpcHandler {
        target: "workspaces"

        function toggleIcons(): string {
            var w = topBar.workspacesModule
            if (!w)
                return "unavailable"
            w.iconsVisible = !w.iconsVisible
            console.log("Workspaces: app icons ->", w.iconsVisible ? "visible" : "hidden")
            return w.iconsVisible ? "visible" : "hidden"
        }

        // Проверка состояния: quickshell ipc call workspaces getIconsVisible
        function getIconsVisible(): string {
            var w = topBar.workspacesModule
            if (!w)
                return "unavailable"
            return w.iconsVisible ? "visible" : "hidden"
        }
    }

    // Animations IPC: quickshell ipc call animations <toggle|preset>
    IpcHandler {
        target: "animations"

        function toggle(): string {
            var enabled = Config.toggleAnimations()
            return JSON.stringify({ ok: true, enabled: enabled, preset: Config.animationsPreset })
        }

        function preset(name: string): string {
            var ok = Config.applyAnimationPreset(name)
            return JSON.stringify({ ok: ok, enabled: Config.animationsEnabled, preset: Config.animationsPreset })
        }

        function status(): string {
            return JSON.stringify({
                enabled: Config.animationsEnabled,
                preset: Config.animationsPreset,
                syncHyprland: Config.animationsSyncHyprland,
                duration: Config.animationsDuration
            })
        }
    }

    // Smart Capsule / Live Activities IPC: quickshell ipc call activity <method> ...
    IpcHandler {
        target: "activity"

        function start(jsonStr: string): string {
            try {
                var payload = JSON.parse(String(jsonStr || "{}"))
                if (!payload || typeof payload !== "object" || Array.isArray(payload))
                    return JSON.stringify({ ok: false, error: "invalid_payload" })
                var entry = LiveActivityService.start(payload)
                if (!entry)
                    return JSON.stringify({ ok: false, error: "start_failed" })
                return JSON.stringify({ ok: true, id: entry.id, count: LiveActivityService.activeCount })
            } catch (e) {
                return JSON.stringify({ ok: false, error: "invalid_json" })
            }
        }

        function update(id: string, jsonStr: string): string {
            try {
                var patch = JSON.parse(String(jsonStr || "{}"))
                if (!patch || typeof patch !== "object" || Array.isArray(patch))
                    return JSON.stringify({ ok: false, error: "invalid_payload" })
                var entry = LiveActivityService.update(String(id || ""), patch)
                if (!entry)
                    return JSON.stringify({ ok: false, error: "not_found" })
                return JSON.stringify({ ok: true, id: entry.id, progress: entry.progress })
            } catch (e) {
                return JSON.stringify({ ok: false, error: "invalid_json" })
            }
        }

        function finish(id: string, jsonStr: string): string {
            try {
                var opts = (jsonStr && String(jsonStr).trim() !== "")
                    ? JSON.parse(String(jsonStr))
                    : ({})
                if (!opts || typeof opts !== "object" || Array.isArray(opts))
                    opts = ({})
                var entry = LiveActivityService.finish(String(id || ""), opts)
                if (!entry)
                    return JSON.stringify({ ok: false, error: "not_found" })
                return JSON.stringify({ ok: true, id: entry.id, failed: entry.failed })
            } catch (e) {
                return JSON.stringify({ ok: false, error: "invalid_json" })
            }
        }

        function dismiss(id: string): string {
            var ok = LiveActivityService.dismiss(String(id || ""))
            return JSON.stringify({ ok: ok, count: LiveActivityService.activeCount })
        }

        function clear(): string {
            var cleared = LiveActivityService.clearFinished()
            return JSON.stringify({ ok: true, cleared: cleared, count: LiveActivityService.activeCount })
        }

        function list(): string {
            return JSON.stringify({
                ok: true,
                count: LiveActivityService.activeCount,
                items: LiveActivityService.snapshot()
            })
        }
    }

    // Нативний фоновий шар шпалер QuickShellUA (WlrLayer.Background + GPU-переходи)
    WallpaperLayer {
        id: wallpaperLayer
    }

    // Нативний екран блокування QuickShellUA (WlSessionLock + IdleMonitor)
    LockScreen {
        id: lockScreen
    }

    // Студія скріншотів, піпетки, QR та пінів (qsua shot) — IdleLazyLoader (12 с)
    ShotPinOverlay {
        id: shotPinOverlay
        suspended: shotStudio.shown
        onToastRequested: function(icon, title, subtitle) {
            shotToast.showMessage(icon, title, subtitle)
        }
        onShotSaved: function(info) {
            shotToast.showShot(info)
        }
    }
    ShotToast {
        id: shotToast
        onPinRequested: function(imagePath, lw, lh) {
            shotPinOverlay.addPin(imagePath, lw, lh, -1, -1)
        }
    }
    IdleLazyLoader {
        id: shotLoader
        sourceUrl: "components/shot/ShotOverlay.qml"
        unloadDelay: 1500
        isItemIdle: function(it) { return !it.shown && !it.closing && !it.capturing }
        onItemLoaded: shotStudio._apply()
    }
    Connections {
        target: shotLoader.item
        function onShownChanged() { shotStudio._sync() }
        function onExported(info) {
            if (info && info.action === "pin" && info.pinPath) {
                shotPinOverlay.addPin(info.pinPath, info.logicalW, info.logicalH, info.selX, info.selY)
            }
            shotToast.showShot(info)
        }
        function onColorPicked(hex, formatted) {
            shotToast.showColor(hex, formatted)
        }
        function onQrCopied(payload) {
            shotToast.showMessage("󰐲", I18n.t("shot.qr_copied"), payload)
        }
        function onOcrResult(info) {
            shotToast.showOcr(info)
        }
        function onRulerCopied(formatted, detail) {
            shotToast.showMessage("󰑭", formatted, detail)
        }
    }
    Timer {
        id: shotDelayTimer
        interval: 95
        repeat: false
        onTriggered: shotStudio._launchNow()
    }
    QtObject {
        id: shotStudio
        property bool _wantOpen: false
        property string _pendingMode: "region"
        readonly property bool shown: shotLoader.item ? shotLoader.item.shown : false

        function _apply() {
            if (!shotLoader.item) return
            if (_wantOpen) shotLoader.item.open(_pendingMode)
            else shotLoader.item.close()
        }
        function _sync() {
            if (!shotLoader.item) return
            if (!shotLoader.item.shown && !shotLoader.item.closing && !shotLoader.item.capturing) {
                _wantOpen = false
                shotLoader.wanted = false
                SurfaceRouter.notifyClosed("shot")
            }
        }
        function _launchNow() {
            if (!_wantOpen) return
            shotLoader.wanted = true
            if (shotLoader.item)
                _apply()
        }
        function _openDirect(mode) {
            shotDelayTimer.stop()
            _pendingMode = (mode && String(mode).length > 0) ? String(mode) : "region"
            var preserve = !!Config.screenshotMode
            if (preserve) {
                _wantOpen = true
                _launchNow()
                return
            }
            var hadPopup = topBar && topBar.activePopup !== "none"
            if (topBar && typeof topBar.closeAllPopups === "function")
                topBar.closeAllPopups()
            _wantOpen = true
            if (hadPopup)
                shotDelayTimer.restart()
            else
                _launchNow()
        }
        function _closeDirect() {
            shotDelayTimer.stop()
            _wantOpen = false
            shotLoader.wanted = false
            if (shotLoader.item)
                shotLoader.item.close()
        }
        function open(mode) {
            var targetMode = (mode && String(mode).length > 0) ? String(mode) : "region"
            if (Config.screenshotMode) {
                SurfaceRouter.open("shot", targetMode, { preserveOverlays: true })
                return
            }
            var hadSurface = (SurfaceRouter.activeSurface !== "" && SurfaceRouter.activeSurface !== "shot")
                || (topBar && topBar.activePopup !== "none")
            if (hadSurface) {
                SurfaceRouter.closeAll("shot")
                if (topBar && typeof topBar.closeAllPopups === "function")
                    topBar.closeAllPopups()
                _pendingMode = targetMode
                _wantOpen = true
                SurfaceRouter.activeSurface = "shot"
                shotDelayTimer.restart()
            } else {
                SurfaceRouter.open("shot", targetMode)
            }
        }
        function close() { SurfaceRouter.close("shot") }
        function toggle() {
            if (shown || _wantOpen) close()
            else open("region")
        }
    }

    // IPC для студії скріншотів: quickshell ipc call shot open|toggle|close|clearPins
    IpcHandler {
        target: "shot"

        function open(mode: string): string {
            shotStudio.open(mode && mode.length > 0 ? mode : "region")
            return "opening"
        }

        function toggle(): string {
            shotStudio.toggle()
            return shotStudio._wantOpen ? "opening" : "closed"
        }

        function close(): string {
            shotStudio.close()
            return "closed"
        }

        function clearPins(): string {
            shotPinOverlay.clearPins()
            return "cleared"
        }
    }

    // Нативний системний Polkit-агент (Quickshell.Services.Polkit) — реєструється один раз
    PolkitPrompt {
        id: polkitPrompt
    }

    // Нативний BlueZ Pairing Agent (org.bluez.Agent1 у ctrl-d)
    BluetoothPairDialog {
        id: btPairDialog
    }

    // MRU-трекер активних вікон для Alt+Tab Switcher (0% CPU у простої)
    property var _mruWindows: []
    Connections {
        target: CompositorService
        function onActiveWindowUpdated() {
            var aw = CompositorService.activeWindow
            var addr = (aw && aw.address) ? String(aw.address) : ""
            if (addr === "" && CompositorService.activeToplevelObj && CompositorService.activeToplevelObj.address)
                addr = String(CompositorService.activeToplevelObj.address)
            if (addr === "") return
            var next = [addr]
            for (var i = 0; i < root._mruWindows.length && next.length < 32; ++i) {
                if (root._mruWindows[i] !== addr)
                    next.push(root._mruWindows[i])
            }
            root._mruWindows = next
        }
    }

    // Лінивий Alt+Tab Live Window Switcher (вивантажується з RAM після закриття)
    IdleLazyLoader {
        id: switcherLoader
        sourceUrl: "components/SwitcherWindow.qml"
        wanted: switcherController.wanted
        unloadDelay: 1500
    }

    QtObject {
        id: switcherController
        property bool wanted: false
        property string _pendingOp: ""
        function _dispatch(op) {
            if (switcherLoader.item) {
                if (op === "next") {
                    wanted = true
                    switcherLoader.item.stepNext(root._mruWindows)
                } else if (op === "prev") {
                    wanted = true
                    switcherLoader.item.stepPrev(root._mruWindows)
                } else if (op === "commit") {
                    switcherLoader.item.commit()
                } else if (op === "cancel") {
                    switcherLoader.item.cancel()
                }
            } else if (op === "next" || op === "prev") {
                _pendingOp = op
                wanted = true
            }
        }
    }

    Connections {
        target: switcherLoader
        function onLoadedChanged() {
            if (switcherLoader.loaded && switcherLoader.item && switcherController._pendingOp !== "") {
                var op = switcherController._pendingOp
                switcherController._pendingOp = ""
                switcherController._dispatch(op)
            }
        }
    }

    Connections {
        target: switcherLoader.item
        ignoreUnknownSignals: true
        function onSwitcherClosed() {
            switcherController.wanted = false
        }
    }

    IpcHandler {
        target: "switcher"
        function next(): string { switcherController._dispatch("next"); return "ok" }
        function prev(): string { switcherController._dispatch("prev"); return "ok" }
        function commit(): string { switcherController._dispatch("commit"); return "ok" }
        function cancel(): string { switcherController._dispatch("cancel"); return "ok" }
    }

    CompositorShortcuts {
        appid: "quickshell"
        name: "switcher-next"
        description: "Window Switcher: Next (MRU)"
        onPressed: switcherController._dispatch("next")
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "switcher-prev"
        description: "Window Switcher: Previous (MRU)"
        onPressed: switcherController._dispatch("prev")
    }

    // Нативні GlobalShortcut (Hyprland 0.57.2+ `hl.dsp.global("quickshell:<name>")`)
    // Працюють без спавну `quickshell ipc call` / `wpctl` / `brightnessctl` на кожне натискання!
    CompositorShortcuts {
        appid: "quickshell"
        name: "volume-up"
        description: "Increase output volume"
        onPressed: {
            AudioService.adjustOutputVolume(0.05)
            OsdService.showVolume()
        }
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "volume-down"
        description: "Decrease output volume"
        onPressed: {
            AudioService.adjustOutputVolume(-0.05)
            OsdService.showVolume()
        }
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "volume-mute"
        description: "Toggle output mute"
        onPressed: {
            AudioService.toggleMute(AudioService.sink)
            OsdService.showVolume()
        }
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "mic-mute"
        description: "Toggle microphone mute"
        onPressed: {
            AudioService.toggleMute(AudioService.source)
            OsdService.showMic()
        }
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "brightness-up"
        description: "Increase display brightness"
        onPressed: {
            BrightnessService.adjustBrightness(0.05)
            OsdService.showBrightness()
        }
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "brightness-down"
        description: "Decrease display brightness"
        onPressed: {
            BrightnessService.adjustBrightness(-0.05)
            OsdService.showBrightness()
        }
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "palette-toggle"
        description: "Toggle Command Palette"
        onPressed: commandPalette.toggle()
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "dashboard-toggle"
        description: "Toggle Control Center Dashboard"
        onPressed: topBar.togglePopup("dashboard")
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "shot-region"
        description: "Shot Studio: Region"
        onPressed: shotStudio.open("region")
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "shot-screen"
        description: "Shot Studio: Screen"
        onPressed: shotStudio.open("screen")
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "shot-picker"
        description: "Shot Studio: Color Picker"
        onPressed: shotStudio.open("picker")
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "shot-qr"
        description: "Shot Studio: QR Scanner"
        onPressed: shotStudio.open("qr")
    }
    CompositorShortcuts {
        appid: "quickshell"
        name: "wallpaper-picker"
        description: "Toggle Wallpaper Picker"
        onPressed: wallpaperPicker.toggle()
    }

    // =========================================================================
    // First-Run Onboarding (IdleLazyLoader: 0 RAM / 0% CPU when settings.json exists)
    // =========================================================================
    IdleLazyLoader {
        id: onboardingLoader
        sourceUrl: "components/FirstRunOnboarding.qml"
        wanted: onboardingManager._wantOpen
        unloadDelay: 800
        isItemIdle: function(item) { return !item.shown && !item.closing }
        onItemLoaded: function(loadedItem) {
            onboardingManager._apply()
        }
    }
    Connections {
        target: onboardingLoader.item
        function onShownChanged() { onboardingManager._sync() }
    }
    QtObject {
        id: onboardingManager
        property bool _wantOpen: Config.isFirstRun
        readonly property bool shown: onboardingLoader.item ? onboardingLoader.item.shown : false
        readonly property bool loaded: onboardingLoader.loaded

        function _apply() {
            if (!onboardingLoader.item) return
            if (_wantOpen) onboardingLoader.item.open()
            else onboardingLoader.item.close()
        }
        function _sync() {
            if (!onboardingLoader.item) return
            if (!onboardingLoader.item.shown) {
                _wantOpen = false
            }
        }
        function open() {
            _wantOpen = true
            if (onboardingLoader.item)
                _apply()
        }
        function close() {
            _wantOpen = false
            if (onboardingLoader.item)
                onboardingLoader.item.close()
        }
    }
    Connections {
        target: Config
        function onIsFirstRunChanged() {
            if (Config.isFirstRun)
                onboardingManager.open()
        }
    }

    // =========================================================================
    // Keystroke Visualizer (IdleLazyLoader: 0 RAM / 0 evdev fds when disabled)
    // =========================================================================
    readonly property bool keystrokeShouldRun: Config.keystrokeEnabled
        || (Config.keystrokeAutoOnRecord && CompositorService.sharing && CompositorService.sharing.active === true)
        || (Config.screenRecordShowKeystrokes && ScreenRecordService.recording)

    IdleLazyLoader {
        id: keystrokeLoader
        sourceUrl: "components/KeystrokeOverlay.qml"
        wanted: root.keystrokeShouldRun
        unloadDelay: 400
        onItemLoaded: function(loadedItem) {
            loadedItem.activeStream = Qt.binding(function() { return root.keystrokeShouldRun })
            loadedItem.privacyBlocked = Qt.binding(function() {
                return (polkitPrompt && polkitPrompt.isActive === true) || LockService.locked
            })
        }
    }

    IpcHandler {
        target: "keystroke"

        function toggle(): string {
            var next = !Config.keystrokeEnabled
            Config.setProp("Keystroke.enabled", next)
            return JSON.stringify({ ok: true, enabled: next, loaded: keystrokeLoader.loaded })
        }

        function on(): string {
            Config.setProp("Keystroke.enabled", true)
            return JSON.stringify({ ok: true, enabled: true, loaded: keystrokeLoader.loaded })
        }

        function off(): string {
            Config.setProp("Keystroke.enabled", false)
            return JSON.stringify({ ok: true, enabled: false, loaded: keystrokeLoader.loaded })
        }

        function status(): string {
            return JSON.stringify({
                enabled: Config.keystrokeEnabled,
                shortcutsOnly: Config.keystrokeShortcutsOnly,
                autoOnRecord: Config.keystrokeAutoOnRecord,
                active: root.keystrokeShouldRun,
                loaded: keystrokeLoader.loaded
            })
        }
    }

    // =========================================================================
    // Native Bottom AppDock (IdleLazyLoader: 0 RAM / 0 CPU when disabled)
    // =========================================================================
    readonly property bool dockShouldLoad: Config.dockEnabled
        && !SafeModeService.safeMode
        && !SafeModeService.isModuleDisabled("dock")

    IdleLazyLoader {
        id: dockLoader
        sourceUrl: "components/AppDock.qml"
        wanted: root.dockShouldLoad
        unloadDelay: 150
        onStatusChanged: {
            if (status === Loader.Error) {
                SafeModeService.reportFailure("dock", "components/AppDock.qml", "Loader.Error", "dock")
            } else if (status === Loader.Ready) {
                SafeModeService.clearFailure("dock")
            }
        }
    }

    IpcHandler {
        target: "dock"

        function toggle(): string {
            if (!Config.dockEnabled || !dockLoader.item) {
                return JSON.stringify({
                    ok: false,
                    enabled: Config.dockEnabled,
                    loaded: dockLoader.loaded
                })
            }
            const revealed = dockLoader.item.toggle()
            return JSON.stringify({
                ok: true,
                enabled: Config.dockEnabled,
                loaded: dockLoader.loaded,
                visible: revealed
            })
        }

        function show(): string {
            if (!Config.dockEnabled || !dockLoader.item) {
                return JSON.stringify({
                    ok: false,
                    enabled: Config.dockEnabled,
                    loaded: dockLoader.loaded
                })
            }
            dockLoader.item.show()
            return JSON.stringify({
                ok: true,
                enabled: Config.dockEnabled,
                loaded: dockLoader.loaded,
                visible: true
            })
        }

        function hide(): string {
            if (!Config.dockEnabled || !dockLoader.item) {
                return JSON.stringify({
                    ok: false,
                    enabled: Config.dockEnabled,
                    loaded: dockLoader.loaded
                })
            }
            dockLoader.item.hide()
            return JSON.stringify({
                ok: true,
                enabled: Config.dockEnabled,
                loaded: dockLoader.loaded,
                visible: false
            })
        }

        function setEnabled(enabled: bool): string {
            const next = enabled === true
            Config.setProp("Dock.enabled", next)
            return JSON.stringify({
                ok: true,
                enabled: next,
                loaded: dockLoader.loaded
            })
        }

        function setMode(mode: string): string {
            const m = String(mode || "").trim()
            if (m !== "autohide" && m !== "dodge" && m !== "always") {
                return JSON.stringify({ ok: false, error: "invalid mode" })
            }
            Config.setProp("Dock.visibilityMode", m)
            return JSON.stringify({
                ok: true,
                visibilityMode: Config.dockVisibilityMode,
                shouldDodge: DockService.shouldDodge
            })
        }

        function status(): string {
            const it = dockLoader.item
            const revealed = it ? it.anyRevealed : false
            const shouldDodge = it ? it.anyShouldDodge : DockService.shouldDodge
            return JSON.stringify({
                ok: true,
                enabled: Config.dockEnabled,
                safeMode: SafeModeService.safeMode,
                loaded: dockLoader.loaded,
                visible: revealed,
                revealed: revealed,
                visibilityMode: Config.dockVisibilityMode,
                monitorMode: Config.dockMonitorMode,
                style: Config.dockStyle,
                shouldDodge: shouldDodge,
                activeWsClients: DockService.activeWsClients,
                itemCount: DockService.items.length,
                pinnedCount: DockService.pinnedItems.length,
                runningCount: DockService.runningOnlyItems.length,
                openWindows: DockService.totalWindowCount,
                screens: it ? it.activeScreenNames : []
            })
        }
    }

    // =========================================================================
    // FastMagnifier (IdleLazyLoader: 0 RAM when zoom HUD hidden & loupe closed)
    // =========================================================================
    IdleLazyLoader {
        id: magnifierLoader
        sourceUrl: "components/FastMagnifierOverlay.qml"
        wanted: MagnifierService.overlayNeeded
        unloadDelay: 500
    }

    IpcHandler {
        target: "magnifier"

        function zoomIn(): string {
            var z = MagnifierService.zoomIn()
            return JSON.stringify({ ok: true, zoom: z })
        }

        function zoomOut(): string {
            var z = MagnifierService.zoomOut()
            return JSON.stringify({ ok: true, zoom: z })
        }

        function reset(): string {
            var z = MagnifierService.reset()
            return JSON.stringify({ ok: true, zoom: z })
        }

        function toggleLoupe(): string {
            var open = MagnifierService.toggleLoupe()
            return JSON.stringify({ ok: true, loupeOpen: open })
        }

        function status(): string {
            return JSON.stringify({
                zoom: MagnifierService.zoomFactor,
                loupeOpen: MagnifierService.loupeOpen,
                hudVisible: MagnifierService.hudVisible,
                loaded: magnifierLoader.loaded,
                imageReady: MagnifierService.loupeImageReady,
                imageW: MagnifierService.loupeImageW,
                imageH: MagnifierService.loupeImageH,
                monitor: MagnifierService.loupeMonitor
            })
        }
    }

    // IPC для Audio DSP (MicMeter, EQ, Denoise, VoiceCheck)
    IpcHandler {
        target: "audio"

        function micMeter(action: string): string {
            var a = String(action || "stop").trim().toLowerCase()
            if (a === "start")
                MediaAudioService.startMicMeter()
            else
                MediaAudioService.stopMicMeter()
            return JSON.stringify({ ok: true, active: MediaAudioService.micMeterActive })
        }

        function eq(preset: string): string {
            var p = String(preset || "flat").trim().toLowerCase()
            Config.setProp("Audio.eqPreset", p)
            MediaAudioService.setEqPreset(p)
            return JSON.stringify({ ok: true, preset: p })
        }

        function denoise(enabled: string): string {
            var on = String(enabled || "").toLowerCase() === "true" || enabled === "1" || enabled === "on"
            Config.setProp("Audio.micDenoise", on)
            MediaAudioService.setDenoise(on)
            return JSON.stringify({ ok: true, enabled: on })
        }

        function status(): string {
            return JSON.stringify({
                eqPreset: MediaAudioService.eqPreset,
                eqTargetSink: MediaAudioService.eqTargetSink,
                denoiseEnabled: MediaAudioService.denoiseEnabled,
                denoiseBackend: MediaAudioService.denoiseBackend,
                micMeterActive: MediaAudioService.micMeterActive,
                micPeak: MediaAudioService.micPeak,
                voiceCheckState: MediaAudioService.voiceCheckState
            })
        }
    }

    // IPC для Eco Mode та зовнішніх моніторів DDC/CI
    property var _ecoModeBootstrap: EcoModeService

    IpcHandler {
        target: "eco"

        function toggle(): string {
            var active = EcoModeService.toggle()
            return JSON.stringify({ ok: true, ecoActive: active, powerProfile: CtrlService.powerProfile })
        }

        function on(): string {
            EcoModeService.activate(false)
            return JSON.stringify({ ok: true, ecoActive: EcoModeService.ecoActive, powerProfile: CtrlService.powerProfile })
        }

        function off(): string {
            EcoModeService.deactivate(true)
            return JSON.stringify({ ok: true, ecoActive: EcoModeService.ecoActive, powerProfile: CtrlService.powerProfile })
        }

        function status(): string {
            return JSON.stringify({
                ecoActive: EcoModeService.ecoActive,
                activatedByAuto: EcoModeService.activatedByAuto,
                autoEnabled: Config.powerEcoAutoEnabled,
                threshold: Config.powerEcoThreshold,
                onBattery: EcoModeService.onBattery,
                batteryPercent: EcoModeService.batteryPercent,
                powerProfile: CtrlService.powerProfile,
                effectsPaused: EffectGovernor.paused
            })
        }
    }

    IpcHandler {
        target: "ddc"

        function status(): string {
            return JSON.stringify({
                status: CtrlService.ddcStatus,
                permissionHint: CtrlService.ddcPermissionHint,
                displays: CtrlService.externalDisplays
            })
        }

        function refresh(): string {
            CtrlService.refreshDdc()
            return JSON.stringify({ ok: true })
        }
    }

    // IPC для VPN та Safe Mode (+ лінивий банер «Безпечний режим» при 3 крашах за 30с)
    property var _vpnBootstrap: VpnService
    property var _safeModeBootstrap: SafeModeService
    property string _safeTestSource: ""

    Loader {
        id: safeModeBannerLoader
        active: SafeModeService.safeMode
        sourceComponent: PanelWindow {
            screen: PanelController.panelScreen ? PanelController.panelScreen : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
            anchors { top: true }
            margins.top: Config.panelHeight + 12
            implicitWidth: bannerRow.implicitWidth + 24
            implicitHeight: 36
            color: "transparent"
            exclusiveZone: 0
            exclusionMode: ExclusionMode.Ignore
            aboveWindows: true

            Rectangle {
                anchors.fill: parent
                radius: 10
                color: Theme.glassPopupSolid
                border.width: 1
                border.color: Theme.accentYellow

                Row {
                    id: bannerRow
                    anchors.centerIn: parent
                    spacing: 10

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰀪  " + I18n.t("safemode.banner_title")
                        color: Theme.accentYellow
                        font.family: Theme.fontUi
                        font.pixelSize: 11
                        font.bold: true
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: exitSafeTxt.implicitWidth + 14
                        height: 24
                        radius: 6
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                        border.width: 1
                        border.color: Theme.accent
                        Text {
                            id: exitSafeTxt
                            anchors.centerIn: parent
                            text: I18n.t("safemode.exit_button")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 10
                            font.bold: true
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: SafeModeService.exitSafeMode()
                        }
                    }
                }
            }
        }
    }

    // Діагностичний хост SafeModuleHost (активний ЛИШЕ під час ручного IPC тесту `safemode testFault`)
    SafeModuleHost {
        id: safeFaultProbe
        visible: false
        active: root._safeTestSource !== ""
        moduleId: "test-broken-widget"
        moduleKind: "widget"
        source: root._safeTestSource
    }

    IpcHandler {
        target: "vpn"

        function status(): string {
            return JSON.stringify({
                anyActive: VpnService.anyActive,
                activeLabel: VpnService.activeLabel,
                profiles: VpnService.profiles,
                tailscaleAvailable: VpnService.tailscaleAvailable,
                tailscaleConnected: VpnService.tailscaleConnected,
                tailscaleIp: VpnService.tailscaleIp
            })
        }

        function refresh(): string {
            VpnService.refresh(true)
            return JSON.stringify({ ok: true })
        }
    }

    IpcHandler {
        target: "safemode"

        function status(): string {
            return JSON.stringify({
                safeMode: SafeModeService.safeMode,
                recentStarts: SafeModeService.recentStarts,
                failureCount: SafeModeService.failureCount,
                failures: SafeModeService.failures
            })
        }

        function enter(): string {
            SafeModeService.enterSafeMode()
            return JSON.stringify({ ok: true, safeMode: SafeModeService.safeMode })
        }

        function exit(): string {
            SafeModeService.exitSafeMode()
            return JSON.stringify({ ok: true, safeMode: SafeModeService.safeMode })
        }

        function testFault(path: string): string {
            var p = String(path || "").trim()
            root._safeTestSource = p
            if (p === "")
                SafeModeService.clearFailure("test-broken-widget")
            return JSON.stringify({ ok: true, source: p, hasError: safeFaultProbe.hasError })
        }
    }

    // IPC для керування темами з CLI (`qsua theme list|current|set <name>`) — без вмикання блюру!
    IpcHandler {
        target: "theme"

        function _allPresets() {
            var out = []
            var groups = [
                { list: ThemePresets.normalPresets || [], kind: "normal" },
                { list: ThemePresets.gradientPresets || [], kind: "gradient" },
                { list: ThemePresets.thematicPresets || [], kind: "thematic" }
            ]
            for (var g = 0; g < groups.length; ++g) {
                var arr = groups[g].list
                for (var i = 0; i < arr.length; ++i) {
                    if (arr[i] && arr[i].name)
                        out.push({ preset: arr[i], kind: groups[g].kind })
                }
            }
            var custom = Config.themeCustomThemes || ({})
            var cnames = Object.keys(custom)
            for (var c = 0; c < cnames.length; ++c) {
                var n = cnames[c]
                var t = custom[n] || ({})
                out.push({
                    kind: "custom",
                    preset: {
                        name: n,
                        bg: t.background || "#11111b",
                        surf: t.surface || "#313244",
                        acc: t.accent || "#89b4fa",
                        acc2: t.secondaryAccent || "#cba6f7",
                        text: t.text || "#cdd6f4",
                        textSub: t.secondaryText || "#a6adc8",
                        border: t.border || "#45475a",
                        success: t.success || "#a6e3a1",
                        warning: t.warning || "#f9e2af",
                        error: t.error || "#f38ba8",
                        gradEnabled: t.gradientEnabled === true,
                        gradC1: t.gradientColor1 || "#11111b",
                        gradC2: t.gradientColor2 || "#1e1e2e",
                        gradC3: t.gradientColor3 || "",
                        gradDirection: String(t.gradientDirection || "horizontal"),
                        gradIntensity: Number(t.gradientIntensity !== undefined ? t.gradientIntensity : 0.72),
                        gradSurface: t.gradientApplySurf === true
                    }
                })
            }
            return out
        }

        function _currentThemeName() {
            if (Config.themeActiveTheme && Config.themeActiveTheme.length > 0)
                return String(Config.themeActiveTheme)
            return "Custom"
        }

        function current(): string {
            return JSON.stringify({
                ok: true,
                name: _currentThemeName(),
                accent: Config.themeAccent,
                background: Config.themeBackground,
                gradientEnabled: Config.themeGradientEnabled,
                blur: Config.panelBlur
            })
        }

        function list(): string {
            var all = _allPresets()
            var names = []
            for (var i = 0; i < all.length; ++i)
                names.push({ name: all[i].preset.name, kind: all[i].kind, category: all[i].preset.category || "" })
            return JSON.stringify({ ok: true, current: _currentThemeName(), count: names.length, themes: names })
        }

        function set(name: string): string {
            var q = String(name || "").trim()
            if (!q)
                return JSON.stringify({ ok: false, error: "empty theme name" })
            var ql = q.toLowerCase()
            var all = _allPresets()
            var hit = null
            for (var i = 0; i < all.length; ++i) {
                if (String(all[i].preset.name || "").toLowerCase() === ql) {
                    hit = all[i].preset
                    break
                }
            }
            if (!hit)
                return JSON.stringify({ ok: false, error: "theme not found: " + q })

            Config.setProp("Theme.activeTheme", hit.name)
            if (hit.bg)      Config.setProp("Theme.background", hit.bg)
            if (hit.surf)    Config.setProp("Theme.surface", hit.surf)
            if (hit.acc)     Config.setProp("Theme.accent", hit.acc)
            if (hit.acc2)    Config.setProp("Theme.secondaryAccent", hit.acc2)
            if (hit.text)    Config.setProp("Theme.text", hit.text)
            if (hit.textSub) Config.setProp("Theme.secondaryText", hit.textSub)
            if (hit.border)  Config.setProp("Theme.border", hit.border)
            if (hit.success) Config.setProp("Theme.success", hit.success)
            if (hit.warning) Config.setProp("Theme.warning", hit.warning)
            if (hit.error)   Config.setProp("Theme.error", hit.error)
            Config.setProp("Theme.gradientEnabled", hit.gradEnabled === true)
            if (hit.gradEnabled === true) {
                if (hit.gradC1) Config.setProp("Theme.gradientColor1", hit.gradC1)
                if (hit.gradC2) Config.setProp("Theme.gradientColor2", hit.gradC2)
                if (hit.gradC3 !== undefined) Config.setProp("Theme.gradientColor3", hit.gradC3)
                if (hit.gradDirection) Config.setProp("Theme.gradientDirection", String(hit.gradDirection))
                else if (hit.gradDir) Config.setProp("Theme.gradientDirection", String(hit.gradDir))
                if (hit.gradIntensity !== undefined) Config.setProp("Theme.gradientIntensity", Number(hit.gradIntensity))
                if (hit.gradSurface !== undefined) Config.setProp("Theme.gradientApplySurf", hit.gradSurface === true)
            }
            // Never enable blur when switching themes
            Config.setProp("Panel.blur", false)
            return JSON.stringify({ ok: true, name: hit.name, blur: false })
        }
    }

    IpcHandler {
        target: "notify"

        function send(title: string, body: string, urgency: string, icon: string): string {
            var t = String(title || "QuickShellUA")
            var b = String(body || "")
            var u = String(urgency || "normal").toLowerCase()
            if (u !== "low" && u !== "normal" && u !== "critical") u = "normal"
            var ic = String(icon || "dialog-information")
            Quickshell.execDetached(["notify-send", "-a", "QuickShellUA", "-u", u, "-i", ic, t, b])
            return JSON.stringify({ ok: true, title: t, urgency: u })
        }
    }

    IpcHandler {
        target: "config"

        function reload(): string {
            if (Config.cfgFile)
                Config.cfgFile.reload()
            return JSON.stringify({ ok: true })
        }
    }

    // Монітор системних оновлень (Smart Capsule + Тихе вікно), DisplayScaleService та WallpaperPaletteService
    property var _updateMonitorBootstrap: UpdateMonitorService
    property var _displayScaleBootstrap: DisplayScaleService
    property var _wallpaperPaletteBootstrap: WallpaperPaletteService

    IpcHandler {
        target: "desktopicons"

        function status(): string {
            var st = DesktopIconsService.statusSnapshot()
            st.loaded = desktopIconsLoader.loaded
            return JSON.stringify(st)
        }

        function refresh(): string {
            DesktopIconsService.refreshList()
            return JSON.stringify({ ok: true, count: DesktopIconsService.rawItems.length })
        }

        function toggle(): string {
            var next = !Config.desktopIconsEnabled
            Config.setProp("DesktopIcons.enabled", next)
            return JSON.stringify({ ok: true, enabled: next, loaded: desktopIconsLoader.loaded })
        }

        function setEnabled(on: string): string {
            var v = String(on || "").toLowerCase() === "true" || on === "1" || on === "on"
            Config.setProp("DesktopIcons.enabled", v)
            return JSON.stringify({ ok: true, enabled: v, loaded: desktopIconsLoader.loaded })
        }

        function addShortcut(appRef: string): string {
            var ok = DesktopIconsService.addAppShortcut(String(appRef || ""), -1, -1, null)
            return JSON.stringify({ ok: ok, busy: DesktopIconsService.busy })
        }

        function moveIntoFolder(namesCsv: string, targetFolder: string, mode: string): string {
            var names = String(namesCsv || "").split(",").map(function(s) { return s.trim() }).filter(function(s) { return s.length > 0 })
            var ok = DesktopIconsService.moveIntoFolder(names, String(targetFolder || ""), String(mode || "move"), null)
            return JSON.stringify({ ok: ok, busy: DesktopIconsService.busy, count: names.length })
        }
    }

    IpcHandler {
        target: "wallpalette"

        function status(): string {
            return JSON.stringify(WallpaperPaletteService.statusSnapshot())
        }

        function preview(): string {
            var started = WallpaperPaletteService.extractAndPreview("", true)
            return JSON.stringify({ ok: started, extracting: WallpaperPaletteService.extracting })
        }

        function apply(harmony: string): string {
            var ok = WallpaperPaletteService.applyHarmony(String(harmony || Config.paletteHarmony), "")
            return JSON.stringify({ ok: ok, harmony: Config.paletteHarmony })
        }

        function refreshLuma(): string {
            var ok = WallpaperPaletteService.refreshLuma("", true)
            return JSON.stringify({ ok: ok, lumaReady: WallpaperPaletteService.lumaReady })
        }
    }

    Loader {
        id: updatesPopupLoader
        active: UpdateMonitorService.popupOpen
        source: "components/UpdatesPopup.qml"
    }

    IpcHandler {
        target: "updates"

        function status(): string {
            return JSON.stringify({
                enabled: Config.updatesEnabled,
                intervalHours: Config.updatesIntervalHours,
                quietWindowEnabled: Config.updatesQuietWindowEnabled,
                quietBlocked: UpdateMonitorService.quietWindowBlocked,
                pendingShow: UpdateMonitorService.pendingShow,
                checking: UpdateMonitorService.checking,
                count: UpdateMonitorService.count,
                popupOpen: UpdateMonitorService.popupOpen
            })
        }

        function check(): string {
            var started = UpdateMonitorService.checkNow()
            return JSON.stringify({ ok: true, started: started })
        }

        function simulate(countStr: string): string {
            var n = Math.max(0, Math.min(20, parseInt(String(countStr || "3"), 10) || 0))
            var pkgs = []
            for (var i = 1; i <= n; ++i)
                pkgs.push({ name: "pkg-demo-" + i, oldVer: "1.0." + i, newVer: "1.1." + i })
            var res = UpdateMonitorService.simulate(pkgs)
            return JSON.stringify({ ok: true, count: res.count, quietBlocked: res.quietBlocked, pendingShow: res.pendingShow })
        }

        function dismiss(): string {
            UpdateMonitorService.dismissUpdates()
            return JSON.stringify({ ok: true, count: UpdateMonitorService.count })
        }
    }

    IpcHandler {
        target: "displayscale"

        function status(): string {
            return JSON.stringify({
                autoAdaptDpi: Config.displayAutoAdaptDpi,
                active: DisplayScaleService.diagnosticsFor(DisplayScaleService.activeScreen),
                screens: DisplayScaleService.diagnosticsAll()
            })
        }
    }

    // IPC для Scratchpad Dock: quickshell ipc call scratchpad <toggle|stash|popup|status>
    IpcHandler {
        target: "scratchpad"

        function toggle(slot: string): string {
            var s = String(slot || "").trim()
            if (!s) return JSON.stringify({ ok: false, error: "missing slot" })
            var ok = ScratchpadService.toggleSlot(s)
            return JSON.stringify({ ok: ok, slot: s, activeSpecial: ScratchpadService.activeSpecial })
        }

        function stash(): string {
            var ok = ScratchpadService.stashActiveWindow()
            return JSON.stringify({ ok: ok, totalWindows: ScratchpadService.totalWindowCount })
        }

        function popup(): string {
            topBar.togglePopup("scratchpad")
            return JSON.stringify({ ok: true, open: topBar.scratchpadOpen })
        }

        function status(): string {
            return JSON.stringify({
                activeSpecial: ScratchpadService.activeSpecial,
                totalWindows: ScratchpadService.totalWindowCount,
                stashedCount: ScratchpadService.stashedClients.length
            })
        }
    }

    // IPC для First-Run Onboarding: quickshell ipc call onboarding <open|close|status>
    IpcHandler {
        target: "onboarding"

        function open(): string {
            onboardingManager.open()
            return JSON.stringify({
                ok: true,
                wanted: onboardingManager._wantOpen,
                loaded: onboardingManager.loaded,
                shown: onboardingManager.shown
            })
        }

        function close(): string {
            onboardingManager.close()
            return JSON.stringify({
                ok: true,
                wanted: onboardingManager._wantOpen,
                loaded: onboardingManager.loaded,
                shown: onboardingManager.shown
            })
        }

        function status(): string {
            return JSON.stringify({
                wanted: onboardingManager._wantOpen,
                loaded: onboardingManager.loaded,
                shown: onboardingManager.shown,
                isFirstRun: Config.isFirstRun,
                onboardingCompleted: Config.onboardingCompleted
            })
        }
    }

    // =========================================================================
    // Screen Recorder IPC + Toast feedback (backed by ScreenRecordService)
    // =========================================================================
    Connections {
        target: ScreenRecordService
        function onRecordingFailed(message) {
            shotToast.showMessage("󰅙", I18n.t("screenRecord.err_title"), message)
        }
    }

    IpcHandler {
        target: "record"

        function start(): string {
            ScreenRecordService.start()
            return JSON.stringify({ ok: true, busy: ScreenRecordService.busy, recording: ScreenRecordService.recording })
        }

        function stop(): string {
            ScreenRecordService.stop()
            return JSON.stringify({ ok: true, busy: ScreenRecordService.busy, recording: ScreenRecordService.recording })
        }

        function toggle(): string {
            ScreenRecordService.toggle()
            return JSON.stringify({ ok: true, busy: ScreenRecordService.busy, recording: ScreenRecordService.recording })
        }

        function detect(): string {
            ScreenRecordService.detect()
            return JSON.stringify({
                ok: true,
                detected: ScreenRecordService.detected,
                hasGsr: ScreenRecordService.hasGsr,
                hasWf: ScreenRecordService.hasWf,
                hasSlurp: ScreenRecordService.hasSlurp,
                autoBackend: ScreenRecordService.autoBackend,
                defaultDir: ScreenRecordService.defaultDir
            })
        }

        function status(): string {
            return JSON.stringify({
                ok: true,
                recording: ScreenRecordService.recording,
                busy: ScreenRecordService.busy,
                elapsedSec: ScreenRecordService.elapsedSec,
                file: ScreenRecordService.currentFile,
                dir: ScreenRecordService.currentDir,
                sizeBytes: ScreenRecordService.lastSizeBytes,
                backend: ScreenRecordService.backend,
                lastError: ScreenRecordService.lastError,
                saveDir: ScreenRecordService.effectiveSaveDir,
                fps: Config.screenRecordFps,
                recordAudio: Config.screenRecordAudio,
                recordMic: Config.screenRecordMic,
                captureMode: Config.screenRecordCaptureMode
            })
        }
    }

    // =========================================================================
    // RadialPieMenu (IdleLazyLoader: loaded=false & 0% CPU when closed)
    // =========================================================================
    IdleLazyLoader {
        id: pieMenuLoader
        sourceUrl: "components/RadialPieMenu.qml"
        unloadDelay: 250
        isItemIdle: function(it) { return !it.shown && !it.closing }
        onItemLoaded: pieMenu._apply()
    }

    Binding {
        target: pieMenuLoader.item
        property: "recordingActive"
        value: ScreenRecordService.recording
        when: pieMenuLoader.item !== null
    }

    Connections {
        target: pieMenuLoader.item
        function onShownChanged() { pieMenu._sync() }
        function onClosingChanged() { pieMenu._sync() }
        function onActionSelected(item) { pieMenu._execute(item) }
    }

    QtObject {
        id: pieMenu
        property bool _wantOpen: false
        property bool _pendingHold: false
        readonly property bool shown: pieMenuLoader.item ? pieMenuLoader.item.shown : false
        readonly property bool closing: pieMenuLoader.item ? pieMenuLoader.item.closing : false

        function _apply() {
            if (!pieMenuLoader.item) return
            pieMenuLoader.item.recordingActive = ScreenRecordService.recording
            if (_wantOpen) pieMenuLoader.item.open(_pendingHold)
            else pieMenuLoader.item.close()
        }

        function _sync() {
            if (!pieMenuLoader.item) return
            if (!pieMenuLoader.item.shown && !pieMenuLoader.item.closing) {
                _wantOpen = false
                pieMenuLoader.wanted = false
                SurfaceRouter.notifyClosed("pieMenu")
            }
        }

        function _openDirect(asHold) {
            if (!Config.pieMenuEnabled) return
            _wantOpen = true
            _pendingHold = (asHold === true)
            pieMenuLoader.wanted = true
            if (pieMenuLoader.item) _apply()
        }

        function _closeDirect() {
            _wantOpen = false
            if (pieMenuLoader.item) pieMenuLoader.item.close()
            else pieMenuLoader.wanted = false
        }

        function _execute(item) {
            if (!item) return
            var act = String(item.action || item.id || "").trim()
            if (act === "launcher") {
                Qt.callLater(function() { SurfaceRouter.open("commandPalette") })
            } else if (act === "record") {
                ScreenRecordService.toggle()
            } else if (act === "screenshot") {
                Qt.callLater(function() { shotStudio.open("region") })
            } else if (act === "clipboard") {
                Qt.callLater(function() { SurfaceRouter.open("clipboard") })
            } else if (act === "cheatsheet") {
                Qt.callLater(function() { SurfaceRouter.open("hotkeyCheatsheet") })
            } else if (act === "dashboard") {
                Qt.callLater(function() { SurfaceRouter.open("dashboard") })
            } else if (act === "wallpaper") {
                Qt.callLater(function() { SurfaceRouter.open("wallpaper") })
            } else if (act === "sidebar") {
                Qt.callLater(function() { SurfaceRouter.open("sidebar") })
            } else if (act === "power") {
                Qt.callLater(function() { SurfaceRouter.open("powerOverlay") })
            } else if (act === "lock") {
                LockService.lock()
            } else if (act.indexOf("exec:") === 0) {
                var cmd = act.slice(5).trim()
                if (cmd.length > 0)
                    CompositorService.exec(cmd)
            }
        }
    }

    IpcHandler {
        target: "pie"

        function open(mode: string): string {
            if (!Config.pieMenuEnabled)
                return JSON.stringify({ ok: false, error: "disabled" })
            var asHold = String(mode || "").trim().toLowerCase() === "hold"
            SurfaceRouter.open("pieMenu", asHold)
            return JSON.stringify({
                ok: true,
                open: true,
                loaded: pieMenuLoader.loaded,
                sectorCount: Array.isArray(Config.pieMenuActions) ? Config.pieMenuActions.length : 0
            })
        }

        function close(): string {
            SurfaceRouter.close("pieMenu")
            return JSON.stringify({ ok: true, open: false, loaded: pieMenuLoader.loaded })
        }

        function release(): string {
            if (pieMenuLoader.item && pieMenuLoader.item.shown && !pieMenuLoader.item.closing)
                pieMenuLoader.item.commitOrClose()
            else
                SurfaceRouter.close("pieMenu")
            return JSON.stringify({ ok: true, loaded: pieMenuLoader.loaded })
        }

        function toggle(): string {
            if (!Config.pieMenuEnabled)
                return JSON.stringify({ ok: false, error: "disabled" })
            if ((pieMenu.shown && !pieMenu.closing) || pieMenu._wantOpen) {
                SurfaceRouter.close("pieMenu")
                return JSON.stringify({
                    ok: true,
                    open: false,
                    loaded: pieMenuLoader.loaded,
                    sectorCount: Array.isArray(Config.pieMenuActions) ? Config.pieMenuActions.length : 0
                })
            }
            SurfaceRouter.open("pieMenu", false)
            return JSON.stringify({
                ok: true,
                open: true,
                loaded: pieMenuLoader.loaded,
                sectorCount: Array.isArray(Config.pieMenuActions) ? Config.pieMenuActions.length : 0
            })
        }

        function status(): string {
            var it = pieMenuLoader.item
            return JSON.stringify({
                ok: true,
                enabled: Config.pieMenuEnabled,
                open: (pieMenu.shown && !pieMenu.closing) || pieMenu._wantOpen,
                loaded: pieMenuLoader.loaded,
                sectorCount: it ? it.sectorCount : (Array.isArray(Config.pieMenuActions) ? Config.pieMenuActions.length : 0),
                hoveredIndex: it ? it.hoveredIndex : -1,
                recording: ScreenRecordService.recording,
                recordingElapsedSec: ScreenRecordService.elapsedSec
            })
        }
    }

    CompositorShortcuts {
        appid: "quickshell"
        name: "pie-toggle"
        description: "Toggle Radial Pie Menu"
        onPressed: {
            if (!Config.pieMenuEnabled) return
            if ((pieMenu.shown && !pieMenu.closing) || pieMenu._wantOpen) {
                SurfaceRouter.close("pieMenu")
            } else {
                SurfaceRouter.open("pieMenu", Config.pieMenuTriggerOnRelease)
            }
        }
        onReleased: {
            if (Config.pieMenuTriggerOnRelease && pieMenuLoader.item && pieMenuLoader.item.shown && !pieMenuLoader.item.closing && pieMenuLoader.item.hoveredItem)
                pieMenuLoader.item.commitOrClose()
        }
    }

    // =========================================================================
    // HotkeyCheatsheet (Super+F1; IdleLazyLoader: loaded=false when closed)
    // =========================================================================
    IdleLazyLoader {
        id: cheatsheetLoader
        sourceUrl: "components/HotkeyCheatsheet.qml"
        unloadDelay: 300
        isItemIdle: function(it) { return !it.shown && !it.closing }
        onItemLoaded: hotkeyCheatsheet._apply()
    }

    Connections {
        target: cheatsheetLoader.item
        function onShownChanged() { hotkeyCheatsheet._sync() }
        function onClosingChanged() { hotkeyCheatsheet._sync() }
    }

    QtObject {
        id: hotkeyCheatsheet
        property bool _wantOpen: false
        readonly property bool shown: cheatsheetLoader.item ? cheatsheetLoader.item.shown : false
        readonly property bool closing: cheatsheetLoader.item ? cheatsheetLoader.item.closing : false

        function _apply() {
            if (!cheatsheetLoader.item) return
            if (_wantOpen) cheatsheetLoader.item.open()
            else cheatsheetLoader.item.close()
        }

        function _sync() {
            if (!cheatsheetLoader.item) return
            if (!cheatsheetLoader.item.shown && !cheatsheetLoader.item.closing) {
                _wantOpen = false
                cheatsheetLoader.wanted = false
                SurfaceRouter.notifyClosed("hotkeyCheatsheet")
            }
        }

        function _openDirect() {
            _wantOpen = true
            cheatsheetLoader.wanted = true
            if (cheatsheetLoader.item) _apply()
        }

        function _closeDirect() {
            _wantOpen = false
            if (cheatsheetLoader.item) cheatsheetLoader.item.close()
            else cheatsheetLoader.wanted = false
        }
    }

    IpcHandler {
        target: "cheatsheet"

        function open(): string {
            SurfaceRouter.open("hotkeyCheatsheet")
            return JSON.stringify({ ok: true, open: true, loaded: cheatsheetLoader.loaded })
        }

        function close(): string {
            SurfaceRouter.close("hotkeyCheatsheet")
            return JSON.stringify({ ok: true, open: false, loaded: cheatsheetLoader.loaded })
        }

        function toggle(): string {
            if ((hotkeyCheatsheet.shown && !hotkeyCheatsheet.closing) || hotkeyCheatsheet._wantOpen) {
                SurfaceRouter.close("hotkeyCheatsheet")
                return JSON.stringify({ ok: true, open: false, loaded: cheatsheetLoader.loaded })
            }
            SurfaceRouter.open("hotkeyCheatsheet")
            return JSON.stringify({ ok: true, open: true, loaded: cheatsheetLoader.loaded })
        }

        function status(): string {
            var it = cheatsheetLoader.item
            return JSON.stringify({
                ok: true,
                open: (hotkeyCheatsheet.shown && !hotkeyCheatsheet.closing) || hotkeyCheatsheet._wantOpen,
                loaded: cheatsheetLoader.loaded,
                loading: it ? it.loading : false,
                totalBinds: it ? it.totalBinds : 0,
                visibleCount: it ? it.visibleCount : 0,
                configMode: it ? it.configMode : "",
                configFile: it ? it.configFile : ""
            })
        }
    }

    CompositorShortcuts {
        appid: "quickshell"
        name: "cheatsheet-toggle"
        description: "Toggle Hotkey Cheatsheet"
        onPressed: {
            if ((hotkeyCheatsheet.shown && !hotkeyCheatsheet.closing) || hotkeyCheatsheet._wantOpen)
                SurfaceRouter.close("hotkeyCheatsheet")
            else
                SurfaceRouter.open("hotkeyCheatsheet")
        }
    }

    // IPC для нативного OSD: quickshell ipc call osd <method>
    IpcHandler {
        target: "osd"

        function showVolume(): string { return OsdService.showVolume() }
        function showMic(): string { return OsdService.showMic() }
        function showBrightness(): string { return OsdService.showBrightness() }
        function showCapsLock(): string { return OsdService.showCapsLock() }
        function showNumLock(): string { return OsdService.showNumLock() }
        function showPowerProfile(): string { return OsdService.showPowerProfile() }
        function test(): string { return OsdService.test() }
        function hide(): void { OsdService.hide() }
    }
}
