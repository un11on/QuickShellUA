//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import "./components"
import "./components/widgets"
import "./components/clipboard"
import "./components/keyboard"
import "./components/osd"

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
        var focused = Hyprland.focusedMonitor
        return focused ? root.screenByName(focused.name) : null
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
                loaded: ccLoader.item !== null,
                active: ccLoader.active,
                wantOpen: controlCenter._wantOpen,
                pendingOpen: root.ccPendingOpen,
                page: controlCenter.currentPage
            })
        }

        function vizState(): string {
            return JSON.stringify(MediaAudioService.vizState())
        }

        function daemonStatus(): string {
            DaemonService.requestStatus()
            return JSON.stringify(DaemonService.statusSnapshot())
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
            var barBw = topBar._backingWindow
            return JSON.stringify({
                position: PanelController.panelPosition,
                screen: scr ? { name: scr.name, x: scr.x, y: scr.y,
                                w: scr.width, h: scr.height } : null,
                bar: { visible: topBar.visible,
                       x: barBw ? barBw.x : -1, y: barBw ? barBw.y : -1,
                       w: topBar.width, h: topBar.height },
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
    }

    // Спільний відкладений GC після deferred-знищення вивантажених PanelWindow.
    Timer {
        id: lazyGcTimer
        interval: 600
        repeat: false
        onTriggered: gc()
    }

    // Висувна бічна панель (Intelligence + Погода + Нотатки + Таймер) — ліниве завантаження + вивантаження
    Loader {
        id: sidePanelLoader
        active: false
        onLoaded: {
            sidePanel._apply()
        }
        onStatusChanged: {
            if (status === Loader.Null) {
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
    }
    Connections {
        target: sidePanelLoader.item
        function onShownChanged() { sidePanel._sync() }
        function onClosingChanged() { sidePanel._sync() }
    }
    Timer {
        id: sidePanelUnloadTimer
        interval: 280
        repeat: false
        onTriggered: {
            if (!sidePanel._wantOpen && (!sidePanelLoader.item || (!sidePanelLoader.item.shown && !sidePanelLoader.item.closing))) {
                sidePanelLoader.active = false
                sidePanelLoader.setSource("")
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
    }
    QtObject {
        id: sidePanel
        property bool _wantOpen: false
        property string _pendingTab: ""
        readonly property bool opened: sidePanelLoader.item ? sidePanelLoader.item.opened : false
        readonly property bool loaded: sidePanelLoader.status === Loader.Ready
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
                sidePanelUnloadTimer.restart()
            }
        }
        function open(tab) {
            sidePanelUnloadTimer.stop()
            _pendingTab = (tab !== undefined && tab !== null) ? String(tab) : ""
            _wantOpen = true
            if (sidePanelLoader.item) {
                _apply()
            } else {
                sidePanelLoader.setSource("components/SidePanel.qml")
                sidePanelLoader.active = true
            }
        }
        function close() {
            _wantOpen = false
            if (sidePanelLoader.item)
                sidePanelLoader.item.close()
            sidePanelUnloadTimer.restart()
        }
        function toggle() {
            if (opened || _wantOpen) close()
            else open("")
        }
    }
    IpcHandler {
        target: "sidebar"
        function toggle(): void { sidePanel.toggle() }
        function open(tab: string): void { sidePanel.open(tab) }
        function close(): void { sidePanel.close() }
        function status(): string {
            return JSON.stringify({
                loaded: sidePanel.loaded,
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

    // Control Center — вікно налаштувань (ліниве завантаження + вивантаження)
    property bool ccPendingOpen: false
    property string ccPendingPage: ""

    // Єдина надійна точка відкриття: строго open (ніколи не toggle).
    function openControlCenter(tabOrPage) {
        ccUnloadTimer.stop()
        ccGcTimer.stop()
        var page = (tabOrPage === undefined || tabOrPage === null) ? "" : String(tabOrPage)
        ccPendingOpen = true
        if (page !== "") {
            ccPendingPage = page
            controlCenter.currentPage = page
        }
        if (ccLoader.item) {
            if (ccPendingPage !== "" && ccLoader.item.currentPage !== ccPendingPage)
                ccLoader.item.currentPage = ccPendingPage
            controlCenter._wantOpen = true
            ccPendingOpen = false
            ccPendingPage = ""
            ccLoader.item.open()
        } else {
            ccLoader.setSource("components/ControlCenter.qml")
            ccLoader.active = true
        }
    }

    // Єдина точка закриття: закриває вікно й запускає 280 мс таймер вивантаження.
    function closeControlCenter() {
        ccPendingOpen = false
        ccPendingPage = ""
        controlCenter._wantOpen = false
        if (ccLoader.item)
            ccLoader.item.close()
        ccUnloadTimer.restart()
    }

    function toggleControlCenter() {
        if (controlCenter.visible || controlCenter._wantOpen || ccPendingOpen)
            closeControlCenter()
        else
            openControlCenter()
    }

    Loader {
        id: ccLoader
        active: false
        onLoaded: {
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
        onStatusChanged: {
            if (status === Loader.Null) {
                Qt.callLater(gc)
                ccGcTimer.restart()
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
    Timer {
        id: ccUnloadTimer
        interval: 280
        repeat: false
        onTriggered: {
            if (!root.ccPendingOpen && !controlCenter._wantOpen
                    && (!ccLoader.item || !ccLoader.item.visible)) {
                if (ccLoader.item && typeof ccLoader.item.unloadPage === "function")
                    ccLoader.item.unloadPage()
                ccLoader.active = false
                ccLoader.setSource("")
                Qt.callLater(gc)
                ccGcTimer.restart()
            }
        }
    }
    Timer {
        id: ccGcTimer
        interval: 600
        repeat: false
        onTriggered: {
            if (!ccLoader.active && !ccLoader.item)
                gc()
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
                ccUnloadTimer.stop()
            } else {
                // Будь-який спосіб закриття (×, Esc, клік поза вікном, IPC)
                // синхронізує зовнішній флаг і запускає вивантаження.
                _wantOpen = false
                root.ccPendingOpen = false
                ccUnloadTimer.restart()
            }
        }
        function open(page) { root.openControlCenter(page) }
        function close() { root.closeControlCenter() }
        function toggle() { root.toggleControlCenter() }
    }

    // ============================================================
    // Ленивые окна: WallpaperPicker (Wallpaper Studio), WorkspaceOverview, CommandPalette
    // ============================================================
    Loader {
        id: wallpaperPickerLoader
        active: false
        onLoaded: {
            wallpaperPicker._apply()
        }
        onStatusChanged: {
            if (status === Loader.Null) {
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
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
            // Закриття зсередини самої студії (Escape, хрестик, вибір фону)
            // теж скидає _wantOpen, щоб Loader вивантажив вікно й звільнив
            // ресурси (декодовані зображення, модель каруселі).
            if (!wallpaperPickerLoader.item.shown && !wallpaperPickerLoader.item.closing) {
                _wantOpen = false
                unloadTimer.restart()
            }
        }
        function open() {
            unloadTimer.stop()
            _wantOpen = true
            if (wallpaperPickerLoader.item) {
                _apply()
            } else {
                wallpaperPickerLoader.setSource("components/WallpaperPicker.qml")
                wallpaperPickerLoader.active = true
            }
        }
        function close() {
            _wantOpen = false
            if (wallpaperPickerLoader.item) wallpaperPickerLoader.item.close()
            unloadTimer.restart()
        }
        function toggle() {
            if (shown && !closing) close(); else open()
        }
        property Timer unloadTimer: Timer {
            interval: 280
            repeat: false
            onTriggered: {
                if (!wallpaperPicker._wantOpen && (!wallpaperPickerLoader.item
                        || (!wallpaperPickerLoader.item.shown && !wallpaperPickerLoader.item.closing))) {
                    wallpaperPickerLoader.active = false
                    wallpaperPickerLoader.setSource("")
                    Qt.callLater(gc)
                    lazyGcTimer.restart()
                }
            }
        }
    }
    Connections {
        target: WallpaperService
        function onOpenPickerRequested() { wallpaperPicker.open() }
    }

    Loader {
        id: workspaceOverviewLoader
        active: false
        onLoaded: {
            workspaceOverview._apply()
        }
        onStatusChanged: {
            if (status === Loader.Null) {
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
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
                unloadTimer.restart()
            }
        }
        function open() {
            unloadTimer.stop()
            _wantOpen = true
            if (workspaceOverviewLoader.item) {
                _apply()
            } else {
                workspaceOverviewLoader.setSource("components/WorkspaceOverview.qml")
                workspaceOverviewLoader.active = true
            }
        }
        function close() {
            _wantOpen = false
            if (workspaceOverviewLoader.item) workspaceOverviewLoader.item.close()
            unloadTimer.restart()
        }
        function toggle() {
            if (shown && !closing) close(); else open()
        }
        property Timer unloadTimer: Timer {
            interval: 250
            repeat: false
            onTriggered: {
                if (!workspaceOverview._wantOpen && (!workspaceOverviewLoader.item
                        || (!workspaceOverviewLoader.item.shown && !workspaceOverviewLoader.item.closing))) {
                    workspaceOverviewLoader.active = false
                    workspaceOverviewLoader.setSource("")
                    Qt.callLater(gc)
                    lazyGcTimer.restart()
                }
            }
        }
    }

    Loader {
        id: commandPaletteLoader
        active: false
        onLoaded: {
            item.topBar = topBar
            item.controlCenter = controlCenter
            item.wallpaperPicker = wallpaperPicker
            item.workspaceOverview = workspaceOverview
            item.sidePanel = sidePanel
            commandPalette._apply()
        }
        onStatusChanged: {
            if (status === Loader.Null) {
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
    }
    Connections {
        target: commandPaletteLoader.item
        function onShownChanged() { commandPalette._sync() }
        function onClosingChanged() { commandPalette._sync() }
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
                unloadTimer.restart()
            }
        }
        function open() {
            unloadTimer.stop()
            _wantOpen = true
            if (commandPaletteLoader.item) {
                _apply()
            } else {
                commandPaletteLoader.setSource("components/palette/CommandPalette.qml")
                commandPaletteLoader.active = true
            }
        }
        function close() {
            _wantOpen = false
            if (commandPaletteLoader.item) commandPaletteLoader.item.close()
            unloadTimer.restart()
        }
        function toggle() {
            if (shown && !closing) close(); else open()
        }
        property Timer unloadTimer: Timer {
            interval: 260
            repeat: false
            onTriggered: {
                if (!commandPalette._wantOpen && (!commandPaletteLoader.item
                        || (!commandPaletteLoader.item.shown && !commandPaletteLoader.item.closing
                            && !commandPaletteLoader.item._pending))) {
                    commandPaletteLoader.active = false
                    commandPaletteLoader.setSource("")
                    Qt.callLater(gc)
                    lazyGcTimer.restart()
                }
            }
        }
    }

    // Power Overlay (Super + Esc): ленивый Loader, 0 CPU / 0 RAM в закрытом состоянии.
    Loader {
        id: powerOverlayLoader
        active: false
        onLoaded: {
            powerOverlay._apply()
        }
        onStatusChanged: {
            if (status === Loader.Null) {
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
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
                unloadTimer.restart()
            }
        }
        function open() {
            unloadTimer.stop()
            _wantOpen = true
            if (powerOverlayLoader.item) {
                _apply()
            } else {
                powerOverlayLoader.setSource("components/PowerOverlay.qml")
                powerOverlayLoader.active = true
            }
        }
        function close() {
            _wantOpen = false
            if (powerOverlayLoader.item) powerOverlayLoader.item.close()
            unloadTimer.restart()
        }
        function toggle() {
            if (shown && !closing) close(); else open()
        }
        property Timer unloadTimer: Timer {
            interval: 240
            repeat: false
            onTriggered: {
                if (!powerOverlay._wantOpen && (!powerOverlayLoader.item
                        || (!powerOverlayLoader.item.shown && !powerOverlayLoader.item.closing))) {
                    powerOverlayLoader.active = false
                    powerOverlayLoader.setSource("")
                    Qt.callLater(gc)
                    lazyGcTimer.restart()
                }
            }
        }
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
    // Ліниве завантаження + повне вивантаження UI після закриття (+ gc()).
    readonly property bool _unifiedDaemonBoot: DaemonService.running
    readonly property bool _clipDaemonBoot: ClipboardService.ready
    Loader {
        id: clipboardLoader
        active: false
        onLoaded: {
            item.topBar = topBar
            item.palette = commandPalette
            clipboardManager._apply()
        }
        onStatusChanged: {
            if (status === Loader.Null) {
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
    }
    Connections {
        target: clipboardLoader.item
        function onShownChanged() { clipboardManager._sync() }
        function onClosingChanged() { clipboardManager._sync() }
    }
    Timer {
        id: clipboardUnloadTimer
        interval: 280
        repeat: false
        onTriggered: {
            if (!clipboardManager._wantOpen && (!clipboardLoader.item || (!clipboardLoader.item.shown && !clipboardLoader.item.closing))) {
                clipboardLoader.active = false
                clipboardLoader.setSource("")
                Qt.callLater(gc)
                lazyGcTimer.restart()
            }
        }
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
                clipboardUnloadTimer.restart()
            }
        }
        function open() {
            clipboardUnloadTimer.stop()
            _wantOpen = true
            if (clipboardLoader.item) {
                _apply()
            } else {
                clipboardLoader.setSource("components/clipboard/ClipboardManager.qml")
                clipboardLoader.active = true
            }
        }
        function close() {
            _wantOpen = false
            if (clipboardLoader.item)
                clipboardLoader.item.close()
            clipboardUnloadTimer.restart()
        }
        function toggle() {
            if (shown || _wantOpen) close()
            else open()
        }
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

    // Нативний фоновий шар шпалер QuickShellUA (WlrLayer.Background + GPU-переходи)
    WallpaperLayer {
        id: wallpaperLayer
    }

    // Нативний екран блокування QuickShellUA (WlSessionLock + IdleMonitor)
    LockScreen {
        id: lockScreen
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
