import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import Quickshell.Services.Notifications
import "."
// Компактне меню, що випадає з-під годинника: плитки (Wi-Fi/Bluetooth/Мікрофон/Не турбувати),
// Гучність/Яскравість, Сповіщення. Прив'язка до кнопки годинника (anchor.item у TopBar) —
// коректне позиціонування на будь-якому моніторі та масштабі, Waybar не перекривається.
// Медіа/погода/календар/моніторинг тимчасово прибрані — версія в archive/dashboard-widgets/.

PopupWindow {
    id: root

    signal openControlCenter()
    signal openWifiRequested()
    signal openBluetoothRequested()
    signal openAudioRequested(string tab)
    signal openNotificationHistoryRequested()

    // --- Компактне вікно: ширина й висота обмежені вільною областю екрана ---
    implicitWidth: DisplayScaleService.clampPopupWidth(screen, 472)
    implicitHeight: DisplayScaleService.clampPopupHeight(
        screen,
        contentCol.implicitHeight + contentCol.anchors.topMargin + contentCol.anchors.bottomMargin
    )

    grabFocus: !Config.screenshotMode
    color: "transparent"

    // ---------- Відкриття/закриття: пряме керування видимістю ----------
    // Стара (стабільна) механіка: visible керується імперативно, похідних станів
    // немає. Wayland може закрити grab-попап зовні (popup_done) — QuickShell
    // синхронізує visible, тож наступний клік завжди бачить актуальний стан.
    // Анімація — лише поява, всередині вмісту вікна; закриття — миттєве
    // (Qt.Popup не тримається відкритим заради анімації).
    visible: false

    // Поки панель відкривається, декоративні ефекти призупинені: анімація
    // позиції/масштабу не конкурує з перемальовуванням частинок і рамки.
    property bool panelAnimating: false

    function openPanel() {
        if (root.visible)
            return
        // Кожне нове відкриття панелі — з головної сторінки
        root.currentPage = "home"
        panelAnimating = true
        // Початковий зсув залежить від напрямку відкриття popup
        // (top → вниз, bottom → вгору, left → вправо, right → вліво).
        // Анімація довчить зсув до 0; неактивна ось залишається на 0.
        var dir = PanelController.popupDirection
        if (dir === "down") { panelTranslate.y = -root.implicitHeight; panelTranslate.x = 0 }
        else if (dir === "up") { panelTranslate.y = root.implicitHeight; panelTranslate.x = 0 }
        else if (dir === "right") { panelTranslate.x = -root.implicitWidth; panelTranslate.y = 0 }
        else { panelTranslate.x = root.implicitWidth; panelTranslate.y = 0 }
        // Миттєвий старт з-під бару, далі анімація появи всередині вікна
        panel.opacity = 0.35
        panel.scale = 0.97
        root.visible = true
        openAnim.restart()
    }

    function closePanel() {
        openAnim.stop()
        panelAnimating = false
        root.visible = false
        panelTranslate.y = -9999
        panelTranslate.x = 0
        panel.opacity = 0
        panel.scale = 0.97
    }

    // Поява: виїжджає у бік popupDirection + легкі opacity/scale.
    // Запускається з openPanel() після показу вікна; жодних станів не змінює.
    ParallelAnimation {
        id: openAnim
        NumberAnimation {
            target: panelTranslate; property: "y"
            to: 0
            duration: Theme.animNormal; easing.type: Theme.easingStandard
        }
        NumberAnimation {
            target: panelTranslate; property: "x"
            to: 0
            duration: Theme.animNormal; easing.type: Theme.easingStandard
        }
        NumberAnimation {
            target: panel; property: "opacity"
            to: 1
            duration: Theme.animNormal; easing.type: Theme.easingStandard
        }
        NumberAnimation {
            target: panel; property: "scale"
            to: 1
            duration: Theme.animNormal; easing.type: Theme.easingSpring; easing.overshoot: 1.05
        }
        onFinished: root.panelAnimating = false
    }

    // ---------- Композиція ----------
    readonly property int gap: 8

    // ---------- Сторінки ----------
    // "home" | "calendar" | "monitor" | "power"
    property string currentPage: "home"
    // Фіксована висота контенту: вікно не змінює розмір при перемиканні вкладок
    readonly property int pageHeight: 264

    Shortcut {
        sequence: "Escape"
        enabled: root.visible
        onActivated: root.closePanel()
    }

    // ---------- Звук (AudioService) ----------
    readonly property var sink: AudioService.sink
    readonly property var source: AudioService.source
    readonly property real vol: AudioService.sinkVolume
    readonly property bool sinkMuted: AudioService.sinkMuted
    readonly property bool micMuted: AudioService.sourceMuted

    // ---------- Яскравість (BrightnessService + DDC/CI) ----------
    readonly property string briDev: BrightnessService.device
    readonly property bool briAvailable: BrightnessService.available || CtrlService.hasBacklight || CtrlService.externalDisplays.length > 0
    readonly property real briVal: BrightnessService.value
    readonly property real briMax: BrightnessService.maxValue
    readonly property real briPending: BrightnessService.pending
    property bool briExpanded: false

    function applyBrightness() { BrightnessService.applyBrightness() }
    function refreshBrightness() { BrightnessService.refresh() }
    function setBrightnessPercent(percent) { return BrightnessService.setBrightnessPercent(percent) }
    function adjustBrightness(delta) { return BrightnessService.adjustBrightness(delta) }

    function openPowerPanel() {
        if (!root.visible) root.openPanel()
        root.currentPage = "power"
    }

    Timer {
        interval: 4000
        running: root.visible && root.briAvailable
        repeat: true
        onTriggered: BrightnessService.refresh()
    }

    // ---------- Wi-Fi (WifiService) ----------
    readonly property bool wifiOn: WifiService.wifiOn
    readonly property string wifiSsid: WifiService.connectedSsid
    function toggleWifi() { WifiService.toggleWifi() }

    onVisibleChanged: {
        if (visible) {
            WifiService.refreshSummary()
            BrightnessService.refresh()
        }
    }

    // ---------- Не турбувати (DND) ----------
    // Стан зберігається в settings.json (Config.Notifications.dnd).
    // Увімкнено: спливаючі тости приховані, сповіщення приймаються
    // й накопичуються в історії. Вимкнено: тости знову показуються.
    property bool dnd: Config.notificationsDnd

    function toggleDnd() {
        Config.setProp("Notifications.dnd", !root.dnd)
    }

    // ---------- Сповіщення ----------
    // NotificationServer, історія та DND живуть у NotificationService і не
    // залежать від того, чи створено це вікно.
    readonly property var notifModel: NotificationService.notifModel
    readonly property var notifTimes: NotificationService.notifTimes
    readonly property int notifRevision: NotificationService.notifRevision
    readonly property int unreadCount: NotificationService.unreadCount

    function notifTimeText(id) { return NotificationService.notifTimeText(id) }
    function notificationTimestamp(id) { return NotificationService.notificationTimestamp(id) }
    function findNotificationById(id) { return NotificationService.findNotificationById(id) }
    function dismissNotificationById(id) { return NotificationService.dismissNotificationById(id) }
    function invokeNotificationAction(id, identifier) { return NotificationService.invokeNotificationAction(id, identifier) }
    function clearNotifications() { NotificationService.clearNotifications() }

    // ================= ІНТЕРФЕЙС =================
    Rectangle {
        id: panel
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg ? "transparent" : Theme.glassPopupSolid
        border.color: Theme.glassBorder
        border.width: 1

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.glassPopupSolid
            radius: Theme.radiusXl
            clip: true
        }

        ThemeEffectOverlay {
            anchors.fill: parent
            anchors.margins: 1
            z: 0
            radius: Math.max(0, Theme.radiusXl - 1)
            maxParticles: 20
            showAurora: true
            showWinterBaubles: true
            showFestiveDecor: true
            baublesPlacement: "right"
            baublesRightInset: 48
            visible: root.visible
            suspended: root.panelAnimating
        }

        // Блокуємо клік всередині панелі
        MouseArea { anchors.fill: parent; onClicked: {} }

        // Стан панелі керує openAnim (поява); стартові значення ставить openPanel().
        // y — статичне значення (не биндинг!): биндинг повертав панель за бар
        // при переоцінці — саме це давало «відкривається через раз».
        opacity: 0
        scale: 0.97
        // Масштаб розгортається від сторони, якою панель прилягає до бару
        transformOrigin: PanelController.barEdge === "bottom" ? Item.Bottom
            : (PanelController.barEdge === "left" ? Item.Left
                : (PanelController.barEdge === "right" ? Item.Right : Item.Top))
        transform: Translate {
            id: panelTranslate
            // Статичне значення (НЕ биндинг): реальний старт ставляє openPanel().
            // Биндинг на y конфліктував з анімаціями — панель «тікала» за бар.
            y: -9999
        }


        ColumnLayout {
            id: contentCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.bottomMargin: 12
            anchors.topMargin: Theme.winterGarlandActive ? 24 : 12
            spacing: root.gap

            // ---------- Шапка: заголовок + закриття ----------
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: I18n.t("dashboardmenu.control_center")
                    color: Theme.textSub
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    Layout.fillWidth: true
                }

                Rectangle {
                    width: 24
                    height: 24
                    radius: 12
                    color: closeMa.containsMouse ? Qt.rgba(0.95, 0.55, 0.66, 0.2) : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeMa.containsMouse ? Theme.accentRed : Theme.textMuted
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.closePanel()
                    }
                }
            }

            // ---------- Сторінки ----------
            // StackLayout тримає всі сторінки створеними (без перестворення при
            // перемиканні) і показує рівно одну — накладання неможливе.
            StackLayout {
                id: pageStack
                Layout.fillWidth: true
                Layout.preferredHeight: root.pageHeight
                clip: true
                currentIndex: root.currentPage === "home" ? 0
                            : (root.currentPage === "calendar" ? 1
                            : (root.currentPage === "monitor" ? 2
                            : (root.currentPage === "tools" ? 3 : 4)))

                transform: Translate { id: pageShift; y: 0 }

                onCurrentIndexChanged: switchAnim.restart()

                ColumnLayout {
                    id: homePage
                    spacing: root.gap

                    // ---------- Плитки 2×2 ----------
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: root.gap
                        rowSpacing: root.gap

                        QuickTile {
                            icon: "󰖩"
                            title: "Wi-Fi"
                            subtitle: root.wifiOn
                                ? (root.wifiSsid.length > 0
                                    ? I18n.t("dashboardmenu.wifi_enabled_value", { ssid: root.wifiSsid })
                                    : I18n.t("dashboardmenu.enabled"))
                                : I18n.t("dashboardmenu.disabled")
                            active: root.wifiOn
                            onClicked: root.toggleWifi()
                            onRightClicked: root.openWifiRequested()
                        }
                        QuickTile {
                            icon: "󰂯"
                            title: "Bluetooth"
                            subtitle: {
                                if (CtrlService.active) {
                                    if (!CtrlService.btHasAdapter)
                                        return I18n.t("audiocontrolpopup.unavailable")
                                    if (!CtrlService.btEnabled)
                                        return I18n.t("dashboardmenu.disabled")
                                    var devs = CtrlService.btDevices || []
                                    for (var i = 0; i < devs.length; ++i) {
                                        if (devs[i] && devs[i].connected) {
                                            var label = String(devs[i].name || devs[i].alias || "Bluetooth")
                                            if (devs[i].batteryAvailable && devs[i].batteryPercent !== undefined && devs[i].batteryPercent !== null)
                                                return label + " · " + Math.round(Number(devs[i].batteryPercent)) + "%"
                                            return label
                                        }
                                    }
                                    return I18n.t("dashboardmenu.enabled")
                                }
                                return !Bluetooth.defaultAdapter ? I18n.t("audiocontrolpopup.unavailable")
                                    : (Bluetooth.defaultAdapter.enabled ? I18n.t("dashboardmenu.enabled") : I18n.t("dashboardmenu.disabled"))
                            }
                            active: CtrlService.active
                                ? (CtrlService.btHasAdapter && CtrlService.btEnabled)
                                : !!(Bluetooth.defaultAdapter && Bluetooth.defaultAdapter.enabled)
                            onClicked: {
                                if (CtrlService.active) {
                                    if (CtrlService.btHasAdapter)
                                        CtrlService.btToggle(!CtrlService.btEnabled)
                                } else if (Bluetooth.defaultAdapter) {
                                    Bluetooth.defaultAdapter.enabled = !Bluetooth.defaultAdapter.enabled
                                }
                            }
                            onRightClicked: root.openBluetoothRequested()
                        }
                        QuickTile {
                            icon: root.micMuted ? "󰍭" : "󰍬"
                            title: I18n.t("dashboardmenu.microphone")
                            subtitle: root.micMuted ? I18n.t("dashboardmenu.disabled") : I18n.t("audiocontrolpopup.active")
                            active: !root.micMuted
                            onClicked: AudioService.toggleMute(root.source)
                            onRightClicked: root.openAudioRequested("input")
                        }
                        // DND — справжній перемикач режиму «Не турбувати» (ПКМ → Історія сповіщень)
                        QuickTile {
                            icon: root.dnd ? "󰂛" : "󰂚"
                            title: I18n.t("dashboardmenu.do_not_disturb")
                            subtitle: root.dnd ? I18n.t("dashboardmenu.enabled_toasts_hidden") : I18n.t("dashboardmenu.disabled")
                            active: root.dnd
                            onClicked: root.toggleDnd()
                            onRightClicked: root.openNotificationHistoryRequested()
                        }
                    }

                    // ---------- Гучність + Яскравість ----------
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: root.gap

                        // Гучність: Pipewire; ЛКМ по іконці — mute, ПКМ по картці/іконці — меню «Звук» (Вивід)
                        Card {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: 74
                            radius: Theme.radiusLg
                            clip: true

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.RightButton
                                onClicked: root.openAudioRequested("output")
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    spacing: 8

                                    Rectangle {
                                        implicitWidth: 30
                                        implicitHeight: 30
                                        radius: 10

                                        color: root.sinkMuted
                                            ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.14 * Theme.glassOpacity)
                                            : Theme.bgSurface
                                        border.color: root.sinkMuted ? Theme.glassBorderFocus : Theme.glassBorder
                                        border.width: 1
                                        scale: volIconMa.pressed ? 0.9 : 1.0

                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
                                        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: root.sinkMuted ? "󰖁" : (root.vol > 0.5 ? "󰕾" : (root.vol > 0 ? "󰖀" : "󰕿"))
                                            color: root.sinkMuted ? Theme.accentRed : Theme.accent
                                            font.family: Theme.fontMono
                                            font.pixelSize: 14

                                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                        }

                                        MouseArea {
                                            id: volIconMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: function(mouse) {
                                                if (mouse.button === Qt.RightButton) {
                                                    root.openAudioRequested("output")
                                                } else {
                                                    AudioService.toggleMute(root.sink)
                                                }
                                            }
                                        }
                                    }

                                    Text {
                                        text: I18n.t("audiocontrolpopup.volume")
                                        color: Theme.textSub
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 10
                                        font.bold: true
                                        Layout.minimumWidth: 0
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        text: Math.round(root.vol * 100) + "%"
                                        color: root.sinkMuted ? Theme.textMuted : Theme.text
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                        font.bold: true
                                        horizontalAlignment: Text.AlignRight
                                        Layout.preferredWidth: 48
                                        Layout.minimumWidth: 48
                                        Layout.maximumWidth: 48

                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                    }
                                }

                                MiniSlider {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    external: root.vol
                                    hold: true
                                    fill: Theme.accent
                                    trackDim: root.sinkMuted

                                    onMoved: AudioService.setVolume(root.sink, value)
                                }
                            }
                        }

                        // Яскравість: sysfs eDP-панель + зовнішні монітори DDC/CI
                        Card {
                            visible: root.briAvailable
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: root.briExpanded && CtrlService.externalDisplays.length > 0
                                ? (74 + 26 * (1 + CtrlService.externalDisplays.length))
                                : 74
                            radius: Theme.radiusLg
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    spacing: 6

                                    Rectangle {
                                        implicitWidth: 30
                                        implicitHeight: 30
                                        radius: 10

                                        color: root.briAvailable ? Theme.bgSurface
                                            : Qt.rgba(Theme.textMuted.r, Theme.textMuted.g, Theme.textMuted.b, 0.10)
                                        border.color: root.briAvailable ? Theme.glassBorder : Theme.glassBorderHover
                                        border.width: 1

                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰖙"
                                            color: root.briAvailable ? Theme.accent : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 14

                                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                        }
                                    }

                                    Text {
                                        text: I18n.t("dashboardmenu.brightness")
                                        color: Theme.textSub
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 10
                                        font.bold: true
                                        Layout.minimumWidth: 0
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                    }

                                    // Кнопка-стрілка для індивідуальних повзунків (>1 дисплея)
                                    Rectangle {
                                        visible: CtrlService.externalDisplays.length > 0
                                        implicitWidth: 20
                                        implicitHeight: 20
                                        radius: 6
                                        color: briExpMa.containsMouse ? Theme.glassBgHover : "transparent"
                                        border.width: root.briExpanded ? 1 : 0
                                        border.color: Theme.accent

                                        Text {
                                            anchors.centerIn: parent
                                            text: root.briExpanded ? "󰅀" : "󰅂"
                                            color: root.briExpanded ? Theme.accent : Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 11
                                        }

                                        MouseArea {
                                            id: briExpMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.briExpanded = !root.briExpanded
                                        }
                                    }

                                    Text {
                                        text: root.briAvailable ? Math.round((root.briPending >= 0 ? root.briPending : root.briVal) * 100) + "%" : "N/A"
                                        color: root.briAvailable ? Theme.text : Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                        font.bold: true
                                        horizontalAlignment: Text.AlignRight
                                        Layout.preferredWidth: 42
                                        Layout.minimumWidth: 42
                                        Layout.maximumWidth: 42

                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                    }
                                }

                                MiniSlider {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    external: root.briVal
                                    hold: root.briPending < 0
                                    fill: Theme.accent
                                    trackDim: !root.briAvailable

                                    onMoved: {
                                        BrightnessService.setPending(value)
                                    }
                                }

                                // Індивідуальні повзунки для кожного монітора (eDP + зовнішні DDC/CI)
                                ColumnLayout {
                                    visible: root.briExpanded && CtrlService.externalDisplays.length > 0
                                    Layout.fillWidth: true
                                    Layout.topMargin: 2
                                    spacing: 4

                                    RowLayout {
                                        visible: BrightnessService.available
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Text {
                                            text: "eDP"
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: 9
                                            Layout.preferredWidth: 42
                                            elide: Text.ElideRight
                                        }
                                        MiniSlider {
                                            Layout.fillWidth: true
                                            external: root.briVal
                                            hold: true
                                            fill: Theme.accent
                                            onMoved: BrightnessService.setInternalPercent(Math.round(value * 100))
                                        }
                                    }

                                    Repeater {
                                        model: CtrlService.externalDisplays
                                        delegate: RowLayout {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                text: String(modelData.connector || modelData.name || ("i2c-" + modelData.bus))
                                                color: Theme.textMuted
                                                font.family: Theme.fontMono
                                                font.pixelSize: 9
                                                Layout.preferredWidth: 42
                                                elide: Text.ElideRight
                                            }
                                            MiniSlider {
                                                Layout.fillWidth: true
                                                external: Number(modelData.percent || 50) / 100.0
                                                hold: true
                                                fill: Theme.accent
                                                onMoved: BrightnessService.setExternalPercent(modelData.bus, Math.round(value * 100))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Кнопка відкриття налаштувань (Control Center)
                    SettingsBtn {
                        Layout.fillWidth: true
                        onClicked: {
                            // Close the popup first to release its Wayland grab,
                            // then emit synchronously while this Dashboard instance
                            // is still alive (destroy() is deferred by 280 ms).
                            root.closePanel()
                            root.openControlCenter()
                        }
                    }
                }

                CalendarPage {
                    id: calendarPage
                    active: root.currentPage === "calendar"
                }

                MonitorPage {
                    id: monitorPage
                    active: root.visible && root.currentPage === "monitor"
                    onOpenSystemMonitorRequested: {
                        root.closePanel()
                        SurfaceRouter.open("controlCenter", "monitoring")
                    }
                }

                ToolsTab {
                    id: toolsPage
                    active: root.visible && root.currentPage === "tools"
                    onRequestClosePanel: root.closePanel()
                }

                PowerPanel {
                    id: powerPage
                    active: root.visible && root.currentPage === "power"
                }
            }

            // ---------- Нижня навігація (рівні 5 колонок, суворо вписані пілюлі) ----------
            Rectangle {
                id: navBar
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                radius: 14
                color: Theme.glassCard
                border.color: Theme.softBorder
                border.width: 1
                clip: true

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 4
                    spacing: 4

                    Repeater {
                        model: [
                            { key: "home",     icon: "󰋜", label: I18n.t("dashboardmenu.home") },
                            { key: "calendar", icon: "󰃭", label: I18n.t("dashboardmenu.calendar") },
                            { key: "monitor",  icon: "󰐰", label: I18n.t("dashboardmenu.monitoring") },
                            { key: "tools",    icon: "󰖔", label: I18n.t("dashboardmenu.tools") },
                            { key: "power",    icon: "󰐥", label: I18n.t("dashboardmenu.power") }
                        ]

                        delegate: Rectangle {
                            id: navBtn
                            required property var modelData

                            readonly property bool current: root.currentPage === navBtn.modelData.key

                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.minimumWidth: 0
                            Layout.fillHeight: true
                            radius: 10
                            color: navBtn.current
                                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                                : (navMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                            border.color: navBtn.current ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.5) : "transparent"
                            border.width: 1

                            Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 3
                                anchors.rightMargin: 3
                                anchors.topMargin: 3
                                anchors.bottomMargin: 3
                                spacing: 1

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: navBtn.modelData.icon
                                    color: navBtn.current ? Theme.accent : Theme.textSub
                                    font.family: Theme.fontMono
                                    font.pixelSize: 14

                                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: navBtn.modelData.label
                                    color: navBtn.current ? Theme.text : Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 9
                                    font.weight: Theme.fontWeightMedium
                                    elide: Text.ElideRight

                                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                }
                            }

                            MouseArea {
                                id: navMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.currentPage = navBtn.modelData.key
                            }
                        }
                    }
                }
            }

            // Плавна поява нової сторінки: StackLayout уже показав рівно одну,
            // тому це лише легкий fade + зсув (без накладання сторінок).
            ParallelAnimation {
                id: switchAnim
                NumberAnimation {
                    target: pageStack
                    property: "opacity"
                    from: 0.55
                    to: 1
                    duration: Theme.animFast
                    easing.type: Theme.easingStandard
                }
                NumberAnimation {
                    target: pageShift
                    property: "y"
                    from: 4
                    to: 0
                    duration: Theme.animFast
                    easing.type: Theme.easingStandard
                }
            }

        }
    }

    // ================= ЛОКАЛЬНІ КОМПОНЕНТИ =================

    // Плитка швидкого налаштування: іконка в контейнері + два рівні тексту.
    // Ввімк/вимк стан однозначно розрізняється: акцентний тінт + акцентна рамка і іконка.
    component QuickTile: Rectangle {
        id: tile

        property string icon
        property string title
        property string subtitle
        property bool active: false

        signal clicked()
        signal rightClicked()

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: 58
        radius: Theme.radiusLg

        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf ? "transparent" : (tile.active ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15 * Theme.glassOpacity)
             : (tileMa.containsMouse ? Theme.glassCardHover : Theme.glassCard))
        border.color: tile.active ? Theme.glassBorderFocus
             : (tileMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder)
        border.width: 1
        scale: tileMa.pressed ? 0.97 : 1.0

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
            intensity: Theme.cfgGradientIntensity
            target: "surf"
            solidColor: tile.active ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.15 * Theme.glassOpacity)
                 : (tileMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
            radius: Theme.radiusLg
            clip: true
        }

        Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring; easing.overshoot: 1.15 } }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            Rectangle {
                implicitWidth: 34
                implicitHeight: 34
                radius: 12

                color: tile.active ? Theme.accent : Theme.bgSurface
                border.color: tile.active ? Theme.accentHover : Theme.glassBorder
                border.width: 1

                Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                Text {
                    anchors.centerIn: parent
                    text: tile.icon
                    color: tile.active ? Theme.textDark : (tileMa.containsMouse ? Theme.text : Theme.textSub)
                    font.family: Theme.fontMono
                    font.pixelSize: 16

                    Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 2

                Text {
                    text: tile.title
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    font.bold: true
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Text {
                    text: tile.subtitle
                    color: tile.active ? Theme.accent : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    font.bold: tile.active
                    elide: Text.ElideRight
                    Layout.fillWidth: true

                    Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
                }
            }
        }

        MouseArea {
            id: tileMa
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton)
                    tile.rightClicked()
                else
                    tile.clicked()
            }
        }
    }

    // Кнопка відкриття налаштувань: органічно продовжує стилістику плиток
    component SettingsBtn: Rectangle {
        id: sb

        signal clicked()
        signal rightClicked()

        implicitHeight: 44
        radius: Theme.radiusLg

        color: Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf ? "transparent" : (sbMa.containsMouse ? Theme.glassCardHover : Theme.glassCard)
        border.color: sbMa.containsMouse ? Theme.glassBorderHover : Theme.glassBorder
        border.width: 1
        scale: sbMa.pressed ? 0.97 : 1.0

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplySurf
            intensity: Theme.cfgGradientIntensity
            target: "surf"
            solidColor: sbMa.containsMouse ? Theme.glassCardHover : Theme.glassCard
            radius: Theme.radiusLg
            clip: true
        }

        Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring; easing.overshoot: 1.15 } }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            Layout.alignment: Qt.AlignVCenter
            spacing: 10

            Rectangle {
                implicitWidth: 30
                implicitHeight: 30
                radius: 15
                Layout.fillWidth: false

                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18 * Theme.glassOpacity)
                border.color: Theme.glassBorderFocus
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "󰒓"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                }
            }

            Text {
                text: I18n.t("dashboardmenu.settings")
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 12
                font.bold: true
                Layout.fillWidth: true
                elide: Text.ElideRight
            }

            Text {
                text: "›"
                color: sbMa.containsMouse ? Theme.accent : Theme.textMuted
                font.pixelSize: 14
                font.bold: true

                Behavior on color { ColorAnimation { duration: Theme.animFast } }
            }
        }

        MouseArea {
            id: sbMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: sb.clicked()
        }
    }

    // Слайдер у стилі Dashboard: тонка доріжка + бігунок, що росте при наведенні.
    // Спільний для гучності та яскравості.
    component MiniSlider: Slider {
        id: ms

        // Зовнішнє значення: автооновлення поки користувач не тягне бігунок
        property real external: 0
        property bool hold: true    // false — не оновлювати (триває відправка/перечит)
        property color fill: Theme.accent
        property bool trackDim: false

        from: 0.0
        to: 1.0
        topPadding: 6
        bottomPadding: 6

        Binding on value {
            value: ms.external
            when: !ms.pressed && ms.hold
        }

        background: Rectangle {
            x: ms.leftPadding
            y: ms.topPadding + ms.availableHeight / 2 - height / 2
            width: ms.availableWidth
            height: 8
            radius: 4
            color: Theme.bgSurface
            border.color: Theme.glassBorder
            border.width: 1

            Rectangle {
                width: Math.min(parent.width, ms.visualPosition * parent.width)
                height: parent.height
                radius: 5
                color: ms.trackDim ? Theme.textMuted : ms.fill

                Behavior on color { ColorAnimation { duration: Theme.animFast } }
            }
        }

        handle: Rectangle {
            x: ms.leftPadding + ms.visualPosition * (ms.availableWidth - width)
            y: ms.topPadding + ms.availableHeight / 2 - height / 2
            implicitWidth: ms.pressed || ms.hovered ? 18 : 14
            implicitHeight: ms.pressed || ms.hovered ? 18 : 14
            radius: height / 2
            color: ms.pressed ? Theme.accentHover : Theme.text
            border.color: ms.trackDim ? Theme.textMuted : ms.fill
            border.width: 2

            Behavior on color { ColorAnimation { duration: Theme.animFast } }
            Behavior on implicitWidth { NumberAnimation { duration: Theme.animFast } }
            Behavior on implicitHeight { NumberAnimation { duration: Theme.animFast } }
        }
    }
}
