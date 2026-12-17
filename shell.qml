//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import "./components"
import "./components/widgets"
import "./components/clipboard"

ShellRoot {
    id: root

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

    // Глобальне состояние видимості ІІ-панелі
    property bool aiSidebarVisible: false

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

    // Desktop Widget Engine. It creates no fullscreen surfaces until at least
    // one enabled widget exists on a live screen or edit mode is requested.
    WidgetEngine {
        id: widgetEngine
        onOpenSettingsRequested: {
            controlCenter.currentPage = "widgets"
            controlCenter.open()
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
            var wins = topBar.popupWindows
            for (var k in wins) {
                if (k !== name && wins[k].visible) {
                    if (k === "dashboard" || k === "media")
                        wins[k].closePanel()
                    else
                        wins[k].visible = false
                }
            }
            var w = wins[name]
            if (!w)
                return
            w.grabFocus = false
            if (name === "dashboard" || name === "media")
                w.openPanel()
            else
                w.visible = true
        }

        function close(name: string) {
            var w = topBar.popupWindows[name]
            if (!w)
                return
            if (name === "dashboard" || name === "media")
                w.closePanel()
            else
                w.visible = false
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
                popupVisible: popup.visible,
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
                popup: {
                    w: popup.implicitWidth,
                    h: popup.implicitHeight,
                    rectX: popup.anchor.rect.x,
                    rectY: popup.anchor.rect.y
                },
                screen: scr ? { x: scr.x, y: scr.y, w: scr.width, h: scr.height } : null
            })
        }

        function state(): string {
            var popups = {}
            var wins = topBar.popupWindows
            for (var key in wins) {
                var w = wins[key]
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
        aiActive: aiSidebarVisible
        // Відкриття — миттєве; закриття — плавне (AiSidebar вміє анімувати свій виїзд)
    onToggleAiRequested: {
        if (aiSidebar.visible)
            aiSidebar.closeWithAnimation()
        else
            aiSidebarVisible = true
    }
        onOpenControlCenterRequested: controlCenter.toggle()
    }

    // Бокова панель ІІ-агента
    AiSidebar {
        id: aiSidebar
        visible: aiSidebarVisible
        onCloseRequested: aiSidebarVisible = false
    }

    // Control Center — вікно налаштувань
    ControlCenter {
        id: controlCenter
    }

    // Wallpaper Picker — окреме вікно (Super + A → IPC wallpaper toggle)
    WallpaperPicker {
        id: wallpaperPicker
        onSettingsRequested: {
            controlCenter.currentPage = "wallpaper"
            controlCenter.open()
        }
    }

    // Workspace Overview — полноэкранный обзор рабочих столов (Super + Tab).
    WorkspaceOverview {
        id: workspaceOverview
    }

    // Command Palette — единое окно поиска (Super + Space).
    // Все системні дії делегуються наявним власникам стану; палітра не має
    // власних контролерів Wi-Fi/Bluetooth/PipeWire/DND/живлення.
    CommandPalette {
        id: commandPalette
        topBar: topBar
        controlCenter: controlCenter
        wallpaperPicker: wallpaperPicker
        workspaceOverview: workspaceOverview
    }

    // Clipboard Manager — історія буфера обміну на базі cliphist (Super + C).
    // Окремий компонент components/clipboard/ClipboardManager.qml; не створює
    // власного сховища й не запускає додаткових wl-paste слухачів.
    ClipboardManager {
        id: clipboardManager
        topBar: topBar
        palette: commandPalette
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
}
