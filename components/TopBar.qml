import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import "."
import "./bar"

PanelWindow {
    id: barWindow

    signal toggleAiRequested()
    signal openSidebarTabRequested(string tab)
    signal openControlCenterRequested()
    signal openPowerOverlayRequested()

    // Активний стан AI-панелі (керується з shell.qml).
    property bool aiActive: false

    // Динамічні якоря модулів
    property var clockAnchorItem: null
    property var capsuleAnchorItem: null
    property var scratchpadAnchorItem: null
    property var notifAnchorItem: null
    property var wifiAnchorItem: null
    property var btAnchorItem: null
    property var soundAnchorItem: null
    property var activeTray: null

    // C-06: живой экземпляр Workspaces для единственного IPC-обработчика
    // target "workspaces" в shell.qml. BarWorkspaces публикует его при
    // загрузке и очищает при уничтожении.
    property var workspacesModule: null

    // Дані активного MPRIS-плеєра публікує єдиний LEGO-модуль BarMediaPlayer.
    // Якщо модуль відсутній у розкладці — ці поля лишаються порожніми,
    // і MediaPlayerPanel не може відкритися з неіснуючого модуля.
    property var mediaAnchorItem: null
    property var mediaPlayer: MediaService.player
    property string mediaType: MediaService.mediaType

    // Тимчасовий доступ для діагностики (diag tray/state у shell.qml).
    property alias trayCapsule: trayDiagnosticProxy
    QtObject {
        id: trayDiagnosticProxy
        readonly property int itemCount: barWindow.activeTray ? barWindow.activeTray.itemCount : 0
        readonly property bool hasItems: barWindow.activeTray ? barWindow.activeTray.hasItems : false
        readonly property real width: barWindow.activeTray ? barWindow.activeTray.width : 0
    }

    // Діагностика геометрії popup-вікон та зон панелі
    readonly property var popupWindows: ({
        dashboard: systemMenu,
        history: notificationHistory,
        media: mediaPanel,
        wifi: wifiMenu,
        bluetooth: bluetoothMenu,
        audio: audioMenu,
        capsule: capsuleMenu,
        scratchpad: scratchpadMenu
    })
    function zoneMetrics() {
        return {
            start:  { w: Math.round(leftZone.width),   h: Math.round(leftZone.height),   visible: leftZone.visible },
            center: { w: Math.round(centerZone.width), h: Math.round(centerZone.height), visible: centerZone.visible },
            end:    { w: Math.round(rightZone.width),  h: Math.round(rightZone.height),  visible: rightZone.visible }
        }
    }

    // Перемикання положення панелі (top ↔ bottom): відкриті popup закриваються.
    // Позиціонер popup перераховується коректно лише на нове відкриття — якщо
    // вікно лишається відкритим під час переїзду бару, воно опиняється в
    // транзитній геометрії (поза екраном або поверх панелі).
    // Для вертикальних положень (left/right) поведінку не змінюємо.
    Connections {
        target: PanelController
        function onPanelPositionChanged() {
            barWindow.closeAllPopups()
        }
    }

    // Authoritative screen приходить з єдиного router у shell.qml. Логіка
    // компонента не зберігає ShellScreen після відключення монітора.
    property var targetScreen: null
    property string targetScreenName: ""
    property bool screenReady: false

    screen: targetScreen
    visible: screenReady

    // ---------------------------------------------------------------
    // Положение панели (единый источник: PanelController ↔ Config.Panel)
    // ---------------------------------------------------------------
    readonly property bool isVertical: Config.panelPosition === "left" || Config.panelPosition === "right"
    readonly property int barThickness: PanelController.verticalBarThickness
    readonly property int maxModuleWidth: Math.max(28, barThickness - 8)

    anchors.top:    PanelController.panelPosition === "top" || barWindow.isVertical
    anchors.bottom: PanelController.panelPosition === "bottom" || barWindow.isVertical
    anchors.left:   PanelController.panelPosition === "left"
    anchors.right:  PanelController.panelPosition === "right"

    readonly property bool isSolidBar: Config.panelBarStyle === "solid"
    readonly property bool isFlushSolidBar: isSolidBar
        && Config.panelMarginTop === 0
        && Config.panelMarginLeft === 0
        && Config.panelMarginRight === 0

    margins {
        top: Config.panelMarginTop
        bottom: Config.panelMarginTop
        left: Config.panelMarginLeft
        right: Config.panelMarginRight
    }

    implicitWidth: barWindow.isVertical
        ? barWindow.barThickness
        : (barWindow.targetScreen && barWindow.targetScreen.width > 0 ? barWindow.targetScreen.width : Config.panelHeight * 40)
    implicitHeight: barWindow.isVertical
        ? (barWindow.targetScreen && barWindow.targetScreen.height > 0 ? barWindow.targetScreen.height : Config.panelHeight * 40)
        : Config.panelHeight
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-bar"
    WlrLayershell.exclusionMode: PanelController.autoHideEnabled ? ExclusionMode.Ignore : ExclusionMode.Auto

    Binding {
        target: PanelController
        property: "panelScreen"
        value: barWindow.screenReady ? barWindow.targetScreen : null
    }
    // Живі розміри окна панелі — єдине джерело для товщини панелі та попапів.
    Binding {
        target: PanelController
        property: "panelWindowWidth"
        value: barWindow.isVertical ? barWindow.barThickness : Math.max(Config.panelHeight, barWindow.width)
    }
    Binding {
        target: PanelController
        property: "panelWindowHeight"
        value: Math.max(Config.panelHeight, barWindow.height)
    }
    // Єдиний екземпляр MediaPlayerPanel публікується для сторінки налаштувань:
    // кнопка повторного пошуку текстів звертається до живого popup, не
    // створюючи другий екземпляр і не дублюючи MPRIS.
    Binding {
        target: PanelController
        property: "mediaPanel"
        value: mediaPanel
    }

    // --- Геометрія елементів ---
    readonly property int btnSize: Math.max(20, Math.min(32, Config.panelHeight - 8))
    readonly property int aiSize: Math.min(40, Config.panelHeight)

    // Позиція вікна панелі на екрані (для clamp попапів до меж монітора).
    readonly property var panelWindowPos: {
        var scr = barWindow.targetScreen
        if (!scr)
            return { x: 0, y: 0 }
        var x = scr.x
        var y = scr.y
        if (PanelController.panelPosition === "left")
            x = scr.x + Config.panelMarginLeft
        else if (PanelController.panelPosition === "right")
            x = scr.x + scr.width - barWindow.width - Config.panelMarginRight
        if (PanelController.panelPosition === "top")
            y = scr.y + Config.panelMarginTop
        else if (PanelController.panelPosition === "bottom")
            y = scr.y + scr.height - barWindow.height - Config.panelMarginTop
        return { x: x, y: y }
    }

    // popupOffset + утримання вікна в межах екрана. anchor.rect задається
    // відносно anchor.item, тому після clamp переводимо координати назад.
    // Все попапы панели используют эту функцию — она учитывает реальные
    // размеры окна панели (а не только высоту кнопки) и origin монитора.
    function popupAnchor(item, popupW, popupH, gap) {
        var off = PanelController.popupOffset(item, popupW, popupH, gap,
                                              barWindow.width, barWindow.height)
        var scr = barWindow.targetScreen
        if (!scr || !item)
            return off
        var p = PanelController.itemWindowPos(item)
        var baseX = barWindow.panelWindowPos.x + p.x
        var baseY = barWindow.panelWindowPos.y + p.y
        var minX = scr.x
        var maxX = Math.max(minX, scr.x + scr.width - popupW)
        var minY = scr.y
        var maxY = Math.max(minY, scr.y + scr.height - popupH)
        var cx = Math.max(minX, Math.min(maxX, baseX + off.x))
        var cy = Math.max(minY, Math.min(maxY, baseY + off.y))
        return { x: cx - baseX, y: cy - baseY }
    }

    // Horizontal placement depends only on the popup width. Keep it in a
    // separate binding so a popup that grows vertically (e.g. Power Panel)
    // does not rewrite its anchor rect — and therefore its surface position —
    // on every height change.
    function popupAnchorX(item, popupW, gap) {
        var off = PanelController.popupOffset(item, popupW, 0, gap,
                                              barWindow.width, barWindow.height)
        var scr = barWindow.targetScreen
        if (!scr || !item)
            return off.x
        var p = PanelController.itemWindowPos(item)
        var baseX = barWindow.panelWindowPos.x + p.x
        var maxX = Math.max(scr.x, scr.x + scr.width - popupW)
        var cx = Math.max(scr.x, Math.min(maxX, baseX + off.x))
        return cx - baseX
    }

    // --- Звук (AudioService) ---
    readonly property var sink: AudioService.sink
    readonly property real vol: AudioService.sinkVolume
    readonly property bool muted: AudioService.sinkMuted

    // ============================================================
    // ЛЕНИВЫЕ POPUP-ОКНА
    // ============================================================
    property bool dashboardOpen: false
    property bool notificationHistoryOpen: false
    property bool mediaOpen: false
    property bool wifiOpen: false
    property bool bluetoothOpen: false
    property bool audioOpen: false
    property bool capsuleOpen: false
    property bool scratchpadOpen: false
    property bool _mediaLoadedOnce: false
    property bool _testNoGrab: false

    property var systemMenu: null
    property var notificationHistory: null
    property var mediaPanel: null
    property var wifiMenu: null
    property var bluetoothMenu: null
    property var audioMenu: null
    property var capsuleMenu: null
    property var scratchpadMenu: null

    onDashboardOpenChanged: dashboardOpen ? _createDashboard() : _destroyPopup(systemMenu, "dashboard")
    onNotificationHistoryOpenChanged: notificationHistoryOpen ? _createHistory() : _destroyPopup(notificationHistory, "notifications")
    onMediaOpenChanged: mediaOpen ? _createMedia() : _destroyMedia()
    onWifiOpenChanged: wifiOpen ? _createWifi() : _destroyPopup(wifiMenu, "wifi")
    onBluetoothOpenChanged: bluetoothOpen ? _createBluetooth() : _destroyPopup(bluetoothMenu, "bluetooth")
    onAudioOpenChanged: audioOpen ? _createAudio() : _destroyPopup(audioMenu, "audio")
    onCapsuleOpenChanged: capsuleOpen ? _createCapsule() : _destroyPopup(capsuleMenu, "capsule")
    onScratchpadOpenChanged: scratchpadOpen ? _createScratchpad() : _destroyPopup(scratchpadMenu, "scratchpad")

    // Delayed popup disposal: keep the instance alive ~280 ms so a quick reopen
    // reuses it (no flicker), then destroy it and run gc() to release textures.
    Timer {
        id: dashboardUnloadTimer
        interval: 280
        repeat: false
        onTriggered: barWindow._unloadPopup("dashboard")
    }
    Timer {
        id: notificationsUnloadTimer
        interval: 280
        repeat: false
        onTriggered: barWindow._unloadPopup("notifications")
    }
    Timer {
        id: wifiUnloadTimer
        interval: 280
        repeat: false
        onTriggered: barWindow._unloadPopup("wifi")
    }
    Timer {
        id: bluetoothUnloadTimer
        interval: 280
        repeat: false
        onTriggered: barWindow._unloadPopup("bluetooth")
    }
    Timer {
        id: audioUnloadTimer
        interval: 280
        repeat: false
        onTriggered: barWindow._unloadPopup("audio")
    }
    Timer {
        id: capsuleUnloadTimer
        interval: 280
        repeat: false
        onTriggered: barWindow._unloadPopup("capsule")
    }
    Timer {
        id: scratchpadUnloadTimer
        interval: 280
        repeat: false
        onTriggered: barWindow._unloadPopup("scratchpad")
    }

    function _popupByName(name) {
        if (name === "dashboard") return systemMenu
        if (name === "notifications") return notificationHistory
        if (name === "wifi") return wifiMenu
        if (name === "bluetooth") return bluetoothMenu
        if (name === "audio") return audioMenu
        if (name === "capsule") return capsuleMenu
        if (name === "scratchpad") return scratchpadMenu
        return null
    }
    function _popupUnloadTimer(name) {
        if (name === "dashboard") return dashboardUnloadTimer
        if (name === "notifications") return notificationsUnloadTimer
        if (name === "wifi") return wifiUnloadTimer
        if (name === "bluetooth") return bluetoothUnloadTimer
        if (name === "audio") return audioUnloadTimer
        if (name === "capsule") return capsuleUnloadTimer
        if (name === "scratchpad") return scratchpadUnloadTimer
        return null
    }
    function _popupOpenFlag(name) {
        if (name === "dashboard") return dashboardOpen
        if (name === "notifications") return notificationHistoryOpen
        if (name === "wifi") return wifiOpen
        if (name === "bluetooth") return bluetoothOpen
        if (name === "audio") return audioOpen
        if (name === "capsule") return capsuleOpen
        if (name === "scratchpad") return scratchpadOpen
        return false
    }
    function _stopPopupUnload(name) {
        var t = _popupUnloadTimer(name)
        if (t) t.stop()
    }
    function _destroyPopup(obj, name) {
        if (!obj) return
        // Release the Wayland popup grab immediately; QML destroy() is deferred.
        try { obj.grabFocus = false; obj.visible = false } catch (e) {}
        var t = _popupUnloadTimer(name)
        if (t) t.restart()
    }
    function _unloadPopup(name) {
        if (_popupOpenFlag(name)) return
        var obj = _popupByName(name)
        if (!obj) return
        if (name === "dashboard" && systemMenu === obj) systemMenu = null
        if (name === "notifications" && notificationHistory === obj) notificationHistory = null
        if (name === "wifi" && wifiMenu === obj) wifiMenu = null
        if (name === "bluetooth" && bluetoothMenu === obj) bluetoothMenu = null
        if (name === "audio" && audioMenu === obj) audioMenu = null
        if (name === "capsule" && capsuleMenu === obj) capsuleMenu = null
        if (name === "scratchpad" && scratchpadMenu === obj) scratchpadMenu = null
        try { obj.grabFocus = false; obj.visible = false } catch (e) {}
        obj.destroy()
        Qt.callLater(gc)
    }

    function _configurePopup(obj, anchorItem, xOnly) {
        if (!obj || !anchorItem) return
        void xOnly
        obj.anchor.item = null
        obj.anchor.window = barWindow
        obj.anchor.edges = Qt.binding(function() { return PanelController.popupEdges })
        obj.anchor.gravity = Qt.binding(function() { return PanelController.popupGravity })
        obj.anchor.adjustment = Qt.binding(function() { return PanelController.popupAdjustment })
        obj.anchor.rect.x = Qt.binding(function() {
            return PanelController.popupWindowAnchorRect(anchorItem, barWindow.width, barWindow.height, PanelController.popupGap).x
        })
        obj.anchor.rect.y = Qt.binding(function() {
            return PanelController.popupWindowAnchorRect(anchorItem, barWindow.width, barWindow.height, PanelController.popupGap).y
        })
        obj.anchor.rect.width = Qt.binding(function() {
            return PanelController.popupWindowAnchorRect(anchorItem, barWindow.width, barWindow.height, PanelController.popupGap).width
        })
        obj.anchor.rect.height = Qt.binding(function() {
            return PanelController.popupWindowAnchorRect(anchorItem, barWindow.width, barWindow.height, PanelController.popupGap).height
        })
        obj.grabFocus = !barWindow._testNoGrab && !Config.screenshotMode
    }

    function _createDashboard() {
        dashboardUnloadTimer.stop()
        if (systemMenu) {
            _configurePopup(systemMenu, anchorForModule("clock"), true)
            // Do not pre-set visible: openPanel() returns early when already visible.
            systemMenu.openPanel()
            return
        }
        var obj = dashboardComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        systemMenu = obj
        _configurePopup(obj, anchorForModule("clock"), true)
        // openControlCenter is already wired declaratively in dashboardComponent;
        // do not connect it a second time here (double toggle would cancel itself).
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.dashboardOpen) barWindow.dashboardOpen = false
        })
        obj.openPanel()
    }
    function _createHistory() {
        notificationsUnloadTimer.stop()
        if (notificationHistory) {
            _configurePopup(notificationHistory, anchorForModule("notifications"), false)
            notificationHistory.openHistory()
            return
        }
        var obj = notificationHistoryComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        notificationHistory = obj
        _configurePopup(obj, anchorForModule("notifications"), false)
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.notificationHistoryOpen) barWindow.notificationHistoryOpen = false
        })
        obj.openHistory()
    }
    Timer {
        id: mediaUnloadTimer
        interval: 280
        repeat: false
        onTriggered: {
            if (!barWindow.mediaOpen && barWindow.mediaPanel) {
                var obj = barWindow.mediaPanel
                barWindow.mediaPanel = null
                if (PanelController.mediaPanel === obj)
                    PanelController.mediaPanel = null
                try { obj.grabFocus = false; obj.visible = false } catch (e) {}
                obj.destroy()
                Qt.callLater(gc)
            }
        }
    }

    function _createMedia() {
        mediaUnloadTimer.stop()
        if (mediaPanel) {
            _configurePopup(mediaPanel, anchorForModule("media"), false)
            mediaPanel.openPanel()
            return
        }
        var obj = mediaComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        mediaPanel = obj
        _configurePopup(obj, anchorForModule("media"), false)
        _mediaLoadedOnce = true
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.mediaOpen) barWindow.mediaOpen = false
        })
        obj.openPanel()
    }
    function _destroyMedia() {
        if (mediaPanel) {
            mediaPanel.closePanel()
            mediaUnloadTimer.restart()
        }
    }
    // Єдиний резолвер якоря для попапів панелі:
    // 1) кнопка самого модуля, якщо він увімкнений і видимий на TopBar;
    // 2) інакше — модуль годинника (clock), тобто рівно позиція CONTROL CENTER;
    // 3) якщо навіть годинника немає — центр самого TopBar (barContent).
    function hasModuleAnchor(moduleId) {
        var item = null
        if (moduleId === "notifications") item = barWindow.notifAnchorItem
        else if (moduleId === "wifi") item = barWindow.wifiAnchorItem
        else if (moduleId === "bluetooth") item = barWindow.btAnchorItem
        else if (moduleId === "audio") item = barWindow.soundAnchorItem
        else if (moduleId === "clock") item = barWindow.clockAnchorItem
        else if (moduleId === "capsule") item = barWindow.capsuleAnchorItem
        else if (moduleId === "scratchpad") item = barWindow.scratchpadAnchorItem
        else if (moduleId === "media") item = barWindow.mediaAnchorItem
        return (item && item.visible && item.width > 0 && item.height > 0) ? item : null
    }

    function anchorForModule(moduleId) {
        var direct = barWindow.hasModuleAnchor(moduleId)
        if (direct)
            return direct
        var clock = barWindow.hasModuleAnchor("clock")
        if (clock)
            return clock
        return barContent
    }

    function _createWifi() {
        wifiUnloadTimer.stop()
        if (wifiMenu) {
            _configurePopup(wifiMenu, anchorForModule("wifi"), false)
            wifiMenu.visible = true
            return
        }
        var obj = wifiComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        wifiMenu = obj
        _configurePopup(obj, anchorForModule("wifi"), false)
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.wifiOpen) barWindow.wifiOpen = false
        })
        obj.visible = true
    }
    function _createBluetooth() {
        bluetoothUnloadTimer.stop()
        if (bluetoothMenu) {
            _configurePopup(bluetoothMenu, anchorForModule("bluetooth"), false)
            bluetoothMenu.visible = true
            return
        }
        var obj = bluetoothComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        bluetoothMenu = obj
        _configurePopup(obj, anchorForModule("bluetooth"), false)
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.bluetoothOpen) barWindow.bluetoothOpen = false
        })
        obj.visible = true
    }
    function _createAudio() {
        audioUnloadTimer.stop()
        if (audioMenu) {
            _configurePopup(audioMenu, anchorForModule("audio"), true)
            audioMenu.visible = true
            return
        }
        var obj = audioComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        audioMenu = obj
        _configurePopup(obj, anchorForModule("audio"), true)
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.audioOpen) barWindow.audioOpen = false
        })
        obj.visible = true
    }
    function _createCapsule() {
        capsuleUnloadTimer.stop()
        if (capsuleMenu) {
            _configurePopup(capsuleMenu, anchorForModule("capsule"), false)
            capsuleMenu.visible = true
            return
        }
        var obj = capsuleComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        capsuleMenu = obj
        _configurePopup(obj, anchorForModule("capsule"), false)
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.capsuleOpen) barWindow.capsuleOpen = false
        })
        obj.visible = true
    }
    function _createScratchpad() {
        scratchpadUnloadTimer.stop()
        if (scratchpadMenu) {
            _configurePopup(scratchpadMenu, anchorForModule("scratchpad"), false)
            scratchpadMenu.visible = true
            return
        }
        var obj = scratchpadComponent.createObject(barWindow, { "grabFocus": !barWindow._testNoGrab && !Config.screenshotMode })
        if (!obj) return
        scratchpadMenu = obj
        _configurePopup(obj, anchorForModule("scratchpad"), false)
        obj.visibleChanged.connect(function() {
            if (!obj.visible && barWindow.scratchpadOpen) barWindow.scratchpadOpen = false
        })
        obj.visible = true
    }

    readonly property string activePopup:
        dashboardOpen ? "dashboard"
        : (notificationHistoryOpen ? "notifications"
        : (mediaOpen ? "media"
        : (wifiOpen ? "wifi"
        : (bluetoothOpen ? "bluetooth"
        : (audioOpen ? "audio"
        : (capsuleOpen ? "capsule"
        : (scratchpadOpen ? "scratchpad" : "none")))))))

    function closeAllPopups() {
        if (dashboardOpen) dashboardOpen = false
        if (notificationHistoryOpen) notificationHistoryOpen = false
        if (mediaOpen) mediaOpen = false
        if (wifiOpen) wifiOpen = false
        if (bluetoothOpen) bluetoothOpen = false
        if (audioOpen) audioOpen = false
        if (capsuleOpen) capsuleOpen = false
        if (scratchpadOpen) scratchpadOpen = false
    }

    function _openPopupFlag(name) {
        if (name === "dashboard") dashboardOpen = true
        else if (name === "notifications") notificationHistoryOpen = true
        else if (name === "media") mediaOpen = true
        else if (name === "wifi") wifiOpen = true
        else if (name === "bluetooth") bluetoothOpen = true
        else if (name === "audio") audioOpen = true
        else if (name === "capsule") capsuleOpen = true
        else if (name === "scratchpad") scratchpadOpen = true
    }

    function openPopup(name) {
        if (name === "none") { closeAllPopups(); return }
        closeAllPopups()
        _openPopupFlag(name)
    }

    function togglePopup(name) {
        if (name === "dashboard") {
            if (dashboardOpen) closeAllPopups(); else openPopup("dashboard")
        } else if (name === "notifications") {
            if (notificationHistoryOpen) closeAllPopups(); else openPopup("notifications")
        } else if (name === "media") {
            if (mediaOpen) closeAllPopups(); else openPopup("media")
        } else if (name === "capsule") {
            if (capsuleOpen) closeAllPopups(); else openPopup("capsule")
        } else if (name === "scratchpad") {
            if (scratchpadOpen) closeAllPopups(); else openPopup("scratchpad")
        }
    }

    function toggleWifiMenu() {
        if (wifiOpen) closeAllPopups(); else openPopup("wifi")
    }
    function toggleBluetoothMenu() {
        if (bluetoothOpen) closeAllPopups(); else openPopup("bluetooth")
    }
    function toggleAudioMenu() {
        if (audioOpen) closeAllPopups(); else openPopup("audio")
    }

    function openWifiMenu() {
        openPopup("wifi")
    }

    function openBluetoothMenu() {
        openPopup("bluetooth")
    }

    function openAudioMenu(tab) {
        if (tab === "output" || tab === "input" || tab === "streams")
            AudioService.lastTab = tab
        openPopup("audio")
        if (audioMenu && (tab === "output" || tab === "input" || tab === "streams"))
            audioMenu.currentTab = tab
    }

    function openNotificationHistory() {
        openPopup("notifications")
    }

    function openPowerPanel() {
        if (!dashboardOpen) openPopup("dashboard")
        Qt.callLater(function() {
            if (barWindow.dashboardOpen && barWindow.systemMenu)
                barWindow.systemMenu.openPowerPanel()
        })
    }

    function setBluetoothEnabled(enabled) {
        if (CtrlService.active) {
            CtrlService.btToggle(enabled === true)
            return
        }
        var adapter = Bluetooth.defaultAdapter
        if (adapter) adapter.enabled = enabled === true
    }

    // ============================================================
    // АВТОСКРЫТИЕ ПАНЕЛИ
    // ============================================================
    property bool _autoHideShow: false
    readonly property bool autoHideVisible:
        !PanelController.autoHideEnabled
        || barWindow.activePopup !== "none"
        || barWindow._autoHideShow

    Timer {
        id: hideTimer
        interval: PanelController.autoHideDelay
        repeat: false
        onTriggered: if (barWindow.activePopup === "none") barWindow._autoHideShow = false
    }
    Timer {
        id: showTimer
        interval: PanelController.autoHideShowDelay
        repeat: false
        onTriggered: barWindow._autoHideShow = true
    }

    MouseArea {
        id: hoverMa
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        onEntered: {
            if (!PanelController.autoHideEnabled || barWindow.activePopup !== "none")
                return
            hideTimer.stop()
            if (barWindow.autoHideVisible) {
                barWindow._autoHideShow = true
                showTimer.stop()
            } else {
                showTimer.start()
            }
        }
        onExited: {
            if (!PanelController.autoHideEnabled || barWindow.activePopup !== "none")
                return
            showTimer.stop()
            if (barWindow.autoHideVisible)
                hideTimer.start()
        }
    }

    // --- Сама панель (фон) ---
    Rectangle {
        visible: Config.panelBackground || barWindow.isSolidBar
        opacity: barContent.opacity
        anchors.fill: parent
        radius: barWindow.isFlushSolidBar ? 0 : Math.min(Config.panelRadius, Math.min(barWindow.width, barWindow.height) / 2)
        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg ? "transparent" : WallpaperPaletteService.barSurfaceColor
        border.color: WallpaperPaletteService.barBorderColor
        border.width: barWindow.isFlushSolidBar ? 0 : 1

        Behavior on color { ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
        Behavior on border.color { ColorAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }

        GradientBg {
            anchors.fill: parent
            visible: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: WallpaperPaletteService.barSurfaceColor
            radius: parent.radius
            clip: true
        }

        ThemeEffectOverlay {
            radius: parent.radius
            maxParticles: 12
            showParticles: false
            showGarland: false
            allowPulse: false
            showBorder: !barWindow.isFlushSolidBar
        }

        // Статичний (0.0% idle CPU) зимовий декор і гірлянда для суцільної панелі (solid)
        WinterBarDecor {
            radius: parent.radius
            isIsland: false
            panelPosition: PanelController.panelPosition
            leftClearance: leftZone.visible ? leftZone.x : (centerZone.visible ? centerZone.x : barWindow.width * 0.5)
            rightClearance: rightZone.visible
                ? Math.max(0, barWindow.width - rightZone.x - rightZone.width)
                : (centerZone.visible ? Math.max(0, barWindow.width - centerZone.x - centerZone.width) : barWindow.width * 0.5)
        }

        // Тонка межа на внутрішньому краї суцільної панелі, коли відступи = 0
        Rectangle {
            visible: barWindow.isFlushSolidBar
            color: WallpaperPaletteService.barBorderColor
            anchors.left: PanelController.isHorizontal ? parent.left
                        : (PanelController.panelPosition === "right" ? parent.left : undefined)
            anchors.right: PanelController.isHorizontal ? parent.right
                         : (PanelController.panelPosition === "left" ? parent.right : undefined)
            anchors.top: PanelController.isVertical ? parent.top
                       : (PanelController.panelPosition === "bottom" ? parent.top : undefined)
            anchors.bottom: PanelController.isVertical ? parent.bottom
                          : (PanelController.panelPosition === "top" ? parent.bottom : undefined)
            height: PanelController.isHorizontal ? 1 : undefined
            width: PanelController.isVertical ? 1 : undefined
        }

        Behavior on radius {
            NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
        }
    }

    // Root content container
    Item {
        id: barContent
        anchors.fill: parent

        // Fallback-якорь у правого верхнего края панели (если правая зона/модуль пусты)
        Item {
            id: topRightFallbackAnchor
            anchors.right: parent.right
            anchors.top: parent.top
            width: 1
            height: parent.height
        }
        opacity: barWindow.autoHideVisible ? 1 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: PanelController.autoHideEnabled ? Theme.animNormal : 0
                easing.type: Theme.easingStandard
            }
        }

        // ============================================================
        // LOGICAL ZONES (LEGO Конструктор)
        // ============================================================

        readonly property int solidEdgePad: (barWindow.isSolidBar && !barWindow.isFlushSolidBar)
            ? Math.max(4, Math.round(Math.min(Config.panelRadius, Math.min(barWindow.width, barWindow.height) / 2) * 0.35))
            : 0

        // --- LeftZone (start: left horizontally, top vertically) ---
        // Explicit width/height + x/y avoids Qt6 QQuickAnchors baking transient
        // left+horizontalCenter / top+verticalCenter dimensions on orientation flip.
        BarZone {
            id: leftZone
            zoneName: "left"
            modules: Config.panelLayout.left
            barWindow: barWindow
            isVertical: barWindow.isVertical
            width: implicitWidth
            height: implicitHeight
            x: barWindow.isVertical
                ? Math.round((parent.width - width) / 2)
                : barContent.solidEdgePad
            y: barWindow.isVertical
                ? barContent.solidEdgePad
                : Math.round((parent.height - height) / 2)
        }

        // --- CenterZone (centered along bar axis in both orientations) ---
        BarZone {
            id: centerZone
            zoneName: "center"
            modules: Config.panelLayout.center
            barWindow: barWindow
            isVertical: barWindow.isVertical
            width: implicitWidth
            height: implicitHeight
            x: Math.round((parent.width - width) / 2)
            y: Math.round((parent.height - height) / 2)
        }

        // --- Active Timer / Stopwatch Pill (when SidePanel is closed) ---
        Rectangle {
            id: barTimerBadge
            visible: TimerService.hasActiveClock && !barWindow.aiActive
            height: barWindow.isVertical ? Math.min(barWindow.maxModuleWidth, 34) : barWindow.btnSize
            width: visible
                ? (barWindow.isVertical ? Math.min(barWindow.maxModuleWidth, 34) : (timerBadgeRow.implicitWidth + 18))
                : 0
            radius: barWindow.isVertical ? 10 : height / 2
            x: barWindow.isVertical
                ? Math.round((parent.width - width) / 2)
                : (rightZone.x - width - 8)
            y: barWindow.isVertical
                ? (rightZone.y - height - 6)
                : Math.round((parent.height - height) / 2)

            color: TimerService.alarmRinging
                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.25)
                : (timerBadgeMa.containsMouse ? Theme.glassBgHover : (barWindow.isSolidBar ? "transparent" : Theme.glassBg))
            border.color: TimerService.alarmRinging
                ? Theme.accentRed
                : (timerBadgeMa.containsMouse ? Theme.glassBorderFocus : (barWindow.isSolidBar ? "transparent" : Theme.glassBorderFocus))
            border.width: 1

            Row {
                id: timerBadgeRow
                anchors.centerIn: parent
                spacing: barWindow.isVertical ? 0 : 5

                Text {
                    text: TimerService.barBadgeIcon
                    color: TimerService.alarmRinging ? Theme.accentRed : Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 13
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    visible: !barWindow.isVertical
                    text: TimerService.barBadgeText
                    color: TimerService.alarmRinging ? Theme.accentRed : Theme.text
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            ToolTip.visible: barWindow.isVertical && timerBadgeMa.containsMouse
            ToolTip.text: TimerService.barBadgeText
            ToolTip.delay: 300

            MouseArea {
                id: timerBadgeMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: barWindow.openSidebarTabRequested("timer")
            }
        }

        // --- RightZone (end: right horizontally, bottom vertically) ---
        BarZone {
            id: rightZone
            zoneName: "right"
            modules: Config.panelLayout.right
            barWindow: barWindow
            isVertical: barWindow.isVertical
            width: implicitWidth
            height: implicitHeight
            x: barWindow.isVertical
                ? Math.round((parent.width - width) / 2)
                : (parent.width - width - barContent.solidEdgePad)
            y: barWindow.isVertical
                ? (parent.height - height - barContent.solidEdgePad)
                : Math.round((parent.height - height) / 2)
        }

        // --- Ленивые всплывающие окна ---
        Component {
            id: dashboardComponent
            DashboardMenu {
                onOpenControlCenter: barWindow.openControlCenterRequested()
                onOpenWifiRequested: barWindow.openWifiMenu()
                onOpenBluetoothRequested: barWindow.openBluetoothMenu()
                onOpenAudioRequested: function(tab) { barWindow.openAudioMenu(tab) }
                onOpenNotificationHistoryRequested: barWindow.openNotificationHistory()
            }
        }


        Component {
            id: notificationHistoryComponent
            NotificationHistory {
            }
        }


        Component {
            id: mediaComponent
            MediaPlayerPanel {
                player: barWindow.mediaPlayer
                mediaType: barWindow.mediaType
            }
        }


        Component {
            id: wifiComponent
            WifiMenu {
            }
        }


        Component {
            id: bluetoothComponent
            BluetoothMenu {
            }
        }


        Component {
            id: audioComponent
            AudioControlPopup {
            }
        }

        Component {
            id: capsuleComponent
            CapsulePopup {
                onOpenDashboardRequested: barWindow.openPopup("dashboard")
                onOpenControlCenterRequested: barWindow.openControlCenterRequested()
                onOpenPowerRequested: barWindow.openPowerOverlayRequested()
            }
        }

        Component {
            id: scratchpadComponent
            ScratchpadPopup {
            }
        }

    }
}
