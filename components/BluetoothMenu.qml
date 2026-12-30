import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import "."

// Bluetooth Solar System.
//
// Концепція збережена: ПК у центрі, пристрої — планети на орбітах навколо
// нього. Кольори, карточки, рамки й анімації повністю похідні від Theme /
// Config, тому вікно автоматично слідує за вибраною темою оформлення.
PopupWindow {
    id: root

    implicitWidth: DisplayScaleService.clampPopupWidth(screen, Theme.solarWindowWidth)
    implicitHeight: DisplayScaleService.clampPopupHeight(screen, Theme.solarWindowHeight)

    visible: false
    grabFocus: !Config.screenshotMode
    color: "transparent"

    // ---------- Bluetooth state (native Quickshell.Bluetooth) ----------
    readonly property bool useCtrl: false
    property var adapter: Bluetooth.defaultAdapter
    property bool isBtOn: useCtrl ? CtrlService.btEnabled : (adapter !== null && adapter.enabled)
    property bool isDiscovering: useCtrl ? CtrlService.btDiscovering : (adapter !== null && adapter.discovering)
    property bool isDiscoverable: useCtrl ? CtrlService.btDiscoverable : (adapter !== null && adapter.discoverable)
    property bool isAdapterBlocked: useCtrl
        ? CtrlService.btBlocked
        : (adapter !== null && adapter.state === BluetoothAdapterState.Blocked)

    readonly property bool hasAdapter: useCtrl ? CtrlService.btHasAdapter : (adapter !== null)

    // ---------- View state ----------
    property string viewMode: "orbit" // "orbit" | "list"
    property string selectedAddress: ""
    // Semantic error state; errorText is derived so it follows live language changes.
    property string errorKey: ""
    property var errorParams: ({})
    property string errorRaw: ""
    readonly property string errorText: root.errorKey.length > 0
        ? I18n.t(root.errorKey, root.errorParams)
        : root.errorRaw

    // ---------- Operation state (one transaction at a time) ----------
    property string operationAddress: ""
    property string operationKind: "" // "pair" | "connect" | "disconnect"
    property bool operationSawProgress: false

    readonly property var selectedDevice: root.deviceByAddress(root.selectedAddress)
    readonly property var operationDevice: root.deviceByAddress(root.operationAddress)
    readonly property bool hasSelection: root.selectedAddress.length > 0
    readonly property bool selectedAvailable: root.selectedDevice !== null

    // ---------- Data ----------
    // Список стабільний під час зміни connected: модель не перебудовується,
    // тому планети не стрибають і не зникають після підключення.
    readonly property var deviceList: root.buildDeviceList()
    readonly property var connectedDevices: root.deviceList.filter(function(d) { return d.connected })
    readonly property var availableDevices: root.deviceList.filter(function(d) { return !d.connected })
    readonly property var orbitDevices: root.deviceList.slice(0, Theme.solarMaxOrbitItems)
    readonly property int connectedCount: root.connectedDevices.length
    readonly property int orbitCount: root.orbitDevices.length
    readonly property int ringCount: Theme.solarRingCount(root.orbitCount)
    readonly property var primaryConnected: root.connectedDevices.length > 0
        ? root.connectedDevices[0] : null

    readonly property string hintText: {
        if (root.errorText.length > 0)
            return root.errorText
        if (!root.hasAdapter)
            return I18n.t("bluetoothmenu.no_bluetooth_adapter_found")
        if (root.isAdapterBlocked)
            return I18n.t("bluetoothmenu.bluetooth_blocked_rfkill")
        if (!root.isBtOn)
            return I18n.t("bluetoothmenu.bluetooth_is_off")
        if (root.connectedCount > 0 && !root.isDiscovering)
            return I18n.plural("bluetoothmenu.status_connected_count",
                               root.connectedCount)
        if (root.deviceList.length === 0)
            return root.isDiscovering ? I18n.t("bluetoothmenu.searching_for_new_devices") : I18n.t("bluetoothmenu.no_networks_found_enable_scanning")
        if (root.deviceList.length > Theme.solarMaxOrbitItems)
            return I18n.t("bluetoothmenu.showing_limited", {
                shown: Theme.solarMaxOrbitItems, total: root.deviceList.length
            })
        if (root.isDiscovering)
            return I18n.t("bluetoothmenu.searching_for_new_devices")
        return I18n.t("bluetoothmenu.click_on_the_planet_to_control")
    }

    readonly property int popupAnim: Theme.animDurFor("popup", Theme.animNormal)

    // =========================================================================
    // Helpers
    // =========================================================================
    function clearError() {
        root.errorKey = ""
        root.errorParams = ({})
        root.errorRaw = ""
    }

    function setError(key, params) {
        root.errorKey = String(key || "")
        root.errorParams = params || ({})
        root.errorRaw = ""
    }

    function deviceAddress(dev) {
        if (!dev)
            return ""
        return String(dev.address || dev.mac || dev.dbusPath || dev.path || "")
    }

    function deviceName(dev) {
        if (!dev)
            return ""
        var name = String(dev.name || dev.alias || dev.deviceName || "").trim()
        if (name.length > 0)
            return name
        var addr = root.deviceAddress(dev)
        if (addr.length >= 5)
            return I18n.t("bluetoothmenu.device_fallback", { suffix: addr.slice(-5) })
        return I18n.t("bluetoothmenu.bluetooth_device")
    }

    function deviceByAddress(address) {
        if (!address)
            return null
        var list = root.deviceList
        for (var i = 0; i < list.length; ++i) {
            if (root.deviceAddress(list[i]) === address)
                return list[i]
        }
        return null
    }

    function buildDeviceList() {
        var source = root.useCtrl
            ? (CtrlService.btDevices || [])
            : ((root.adapter && root.adapter.devices && root.adapter.devices.values)
                ? root.adapter.devices.values : [])
        var seen = {}
        var out = []
        for (var i = 0; i < source.length; ++i) {
            var dev = source[i]
            if (!dev)
                continue
            var addr = root.deviceAddress(dev)
            var name = String(dev.name || dev.alias || dev.deviceName || "").trim()
            if (addr.length === 0 && name.length === 0)
                continue
            var key = addr.length > 0 ? addr : name
            if (seen[key])
                continue
            seen[key] = true
            out.push(dev)
        }
        out.sort(function(a, b) {
            return root.deviceName(a).toLowerCase().localeCompare(root.deviceName(b).toLowerCase())
        })
        return out
    }

    function getDeviceIcon(dev) {
        var name = String(dev && dev.name ? dev.name : "").toLowerCase()
        var icon = String(dev && dev.icon ? dev.icon : "").toLowerCase()

        if (name.includes("airpod") || name.includes("bud") || name.includes("head")
                || name.includes("freebuds") || name.includes("live")
                || icon.includes("headset") || icon.includes("audio-headset"))
            return "󰋋"
        if (name.includes("key") || icon.includes("keyboard") || icon.includes("input-keyboard"))
            return "󰌒"
        if (name.includes("mouse") || name.includes("superlight")
                || icon.includes("mouse") || icon.includes("input-mouse"))
            return "󰍽"
        if (name.includes("xbox") || name.includes("dual") || name.includes("controller")
                || name.includes("gamepad") || icon.includes("gamepad"))
            return "󰊴"
        if (name.includes("charge") || name.includes("speaker") || name.includes("jbl")
                || icon.includes("speaker") || icon.includes("audio-card"))
            return "󰓆"
        if (icon.includes("phone") || name.includes("iphone")
                || name.includes("pixel") || name.includes("samsung"))
            return "󰄜"
        return "󰂯"
    }

    function getDeviceCategory(dev) {
        var name = String(dev && dev.name ? dev.name : "").toLowerCase()
        var icon = String(dev && dev.icon ? dev.icon : "").toLowerCase()

        if (name.includes("airpod") || name.includes("bud") || name.includes("head")
                || name.includes("freebuds") || name.includes("live") || name.includes("charge")
                || name.includes("speaker") || name.includes("jbl")
                || icon.includes("audio") || icon.includes("headset"))
            return I18n.t("audiocontrolpopup.audio")
        if (name.includes("key") || icon.includes("keyboard"))
            return I18n.t("bluetoothmenu.keyboard")
        if (name.includes("mouse") || name.includes("superlight") || icon.includes("mouse"))
            return I18n.t("bluetoothmenu.mouse")
        if (name.includes("xbox") || name.includes("dual") || name.includes("controller")
                || name.includes("gamepad"))
            return I18n.t("bluetoothmenu.gamepad")
        if (icon.includes("phone"))
            return I18n.t("bluetoothmenu.phone")
        return I18n.t("bluetoothmenu.device_2")
    }

    function isDeviceConnecting(dev) {
        return dev !== null && dev.state === BluetoothDeviceState.Connecting
    }

    function isDeviceDisconnecting(dev) {
        return dev !== null && dev.state === BluetoothDeviceState.Disconnecting
    }

    function isDeviceBusy(dev) {
        return dev !== null
            && root.operationAddress === root.deviceAddress(dev)
            && root.operationKind.length > 0
    }

    function deviceStatus(dev) {
        if (!dev)
            return I18n.t("audiocontrolpopup.device_unavailable")
        if (root.isDeviceBusy(dev)) {
            if (root.operationKind === "pair")
                return I18n.t("bluetoothmenu.pairing")
            if (root.operationKind === "disconnect")
                return I18n.t("bluetoothmenu.disconnecting")
            return I18n.t("bluetoothmenu.connecting")
        }
        if (dev.pairing)
            return I18n.t("bluetoothmenu.pairing")
        if (dev.connected)
            return I18n.t("bluetoothmenu.connected")
        if (root.isDeviceConnecting(dev))
            return I18n.t("bluetoothmenu.connecting")
        if (root.isDeviceDisconnecting(dev))
            return I18n.t("bluetoothmenu.disconnecting")
        if (dev.paired || dev.bonded)
            return I18n.t("bluetoothmenu.saved_available")
        return I18n.t("audiocontrolpopup.available")
    }

    function deviceBatteryPercent(dev) {
        // Touch CtrlService.btDevices so bindings re-evaluate when UPower/Battery1 updates arrive
        var _track = CtrlService.btDevices
        return CtrlService.btBatteryPercentFor(dev)
    }

    function batteryGlyph(pct) {
        if (pct <= 15) return "󰁺"
        if (pct <= 35) return "󰁼"
        if (pct <= 60) return "󰁾"
        if (pct <= 85) return "󰂀"
        return "󰁹"
    }

    function deviceSubtitle(dev) {
        if (!dev)
            return ""
        var text = root.deviceStatus(dev)
        var cat = root.getDeviceCategory(dev)
        if (cat.length > 0)
            text += " · " + cat
        var pct = root.deviceBatteryPercent(dev)
        if (pct >= 0)
            text += " · " + root.batteryGlyph(pct) + " " + pct + "%"
        return text
    }

    // =========================================================================
    // Operations
    // =========================================================================
    function beginOperation(dev, kind) {
        if (!dev)
            return false
        var addr = root.deviceAddress(dev)
        if (addr.length === 0) {
            root.setError("bluetoothmenu.the_device_does_not_have_a_bluetooth_address")
            return false
        }
        if (root.operationKind.length > 0) {
            if (root.operationAddress !== addr)
                root.setError("bluetoothmenu.wait_for_the_current_operation_to_complete")
            return false
        }
        root.operationAddress = addr
        root.operationKind = kind
        root.operationSawProgress = false
        root.clearError()
        operationTimer.restart()
        return true
    }

    function finishOperation() {
        operationTimer.stop()
        pairConfirmTimer.stop()
        root.operationSawProgress = false
        root.operationKind = ""
        root.operationAddress = ""
    }

    function failOperation(key, params) {
        root.setError(key, params)
        root.finishOperation()
    }

    function connectDevice(dev) {
        if (!dev || dev.connected)
            return
        if (!root.isBtOn) {
            root.setError("bluetoothmenu.first_turn_on_bluetooth")
            return
        }
        if (dev.blocked) {
            root.setError("bluetoothmenu.the_device_is_locked_in_the_system")
            return
        }

        var needsPair = !dev.paired && !dev.bonded
        if (!root.beginOperation(dev, needsPair ? "pair" : "connect"))
            return

        if (root.useCtrl) {
            var addr = root.deviceAddress(dev)
            var devLabel = root.deviceName(dev)
            if (needsPair) {
                CtrlService.btPair(addr, function(ok, err) {
                    if (root.operationAddress !== addr)
                        return
                    if (!ok) {
                        root.failOperation("bluetoothmenu.could_not_pair_device", { device: devLabel })
                        return
                    }
                    root.operationKind = "connect"
                    operationTimer.restart()
                    CtrlService.btConnect(addr, function(ok2, err2) {
                        if (root.operationAddress !== addr)
                            return
                        if (ok2)
                            root.finishOperation()
                        else
                            root.failOperation("bluetoothmenu.could_not_connect_to_device", { device: devLabel })
                    })
                })
            } else {
                CtrlService.btConnect(addr, function(ok, err) {
                    if (root.operationAddress !== addr)
                        return
                    if (ok)
                        root.finishOperation()
                    else
                        root.failOperation("bluetoothmenu.could_not_connect_to_device", { device: devLabel })
                })
            }
            return
        }

        root.operationSawProgress = root.isDeviceConnecting(dev)

        try {
            if (needsPair) {
                // Quickshell Bluetooth: Pair() і Connect() — окремі операції.
                // Після успішного парування Connect викликається в onPairingChanged.
                if (!dev.pairing)
                    dev.pair()
            } else if (!root.isDeviceConnecting(dev)) {
                dev.connect()
            }
        } catch (e) {
            root.failOperation("bluetoothmenu.bluetooth_error_detail", { error: String(e) })
        }
    }

    function disconnectDevice(dev) {
        if (!dev || !dev.connected)
            return
        if (!root.beginOperation(dev, "disconnect"))
            return
        if (root.useCtrl) {
            var addr = root.deviceAddress(dev)
            var devLabel = root.deviceName(dev)
            CtrlService.btDisconnect(addr, function(ok, err) {
                if (root.operationAddress !== addr)
                    return
                if (ok)
                    root.finishOperation()
                else
                    root.failOperation("bluetoothmenu.could_not_disconnect_device", { device: devLabel })
            })
            return
        }
        root.operationSawProgress = root.isDeviceDisconnecting(dev)
        try {
            if (!root.isDeviceDisconnecting(dev))
                dev.disconnect()
        } catch (e) {
            root.failOperation("bluetoothmenu.bluetooth_error_detail", { error: String(e) })
        }
    }

    function removeDevice(dev) {
        if (!dev)
            return
        var addr = root.deviceAddress(dev)
        if (root.useCtrl) {
            CtrlService.btRemove(addr, function(ok, err) {
                if (!ok && err && err.length > 0) {
                    root.errorKey = ""
                    root.errorRaw = err
                } else if (root.selectedAddress === addr) {
                    root.selectedAddress = ""
                }
            })
            return
        }
        try {
            if (typeof dev.forget === "function")
                dev.forget()
        } catch (e) {
            root.setError("bluetoothmenu.bluetooth_error_detail", { error: String(e) })
        }
    }

    function handlePairingFinished() {
        var dev = root.operationDevice
        if (root.operationKind !== "pair" || !dev || dev.pairing)
            return
        if (dev.paired || dev.bonded) {
            root.startConnectAfterPair(dev)
            return
        }
        // BlueZ інколи оновлює Paired уже після того, як Pairing стало false.
        // Даємо коротку паузу й перевіряємо ще раз, перш ніж вважати невдачею.
        if (!pairConfirmTimer.running)
            pairConfirmTimer.restart()
    }

    function startConnectAfterPair(dev) {
        if (!dev || root.operationKind !== "pair")
            return
        pairConfirmTimer.stop()
        root.operationKind = "connect"
        root.operationSawProgress = false
        operationTimer.restart()
        if (dev.connected) {
            root.finishOperation()
            return
        }
        try {
            if (!root.isDeviceConnecting(dev))
                dev.connect()
        } catch (e) {
            root.failOperation("bluetoothmenu.connection_error_detail", { error: String(e) })
        }
    }

    function handleOperationState() {
        var dev = root.operationDevice
        if (!dev || root.operationKind.length === 0)
            return

        if (root.isDeviceConnecting(dev) || root.isDeviceDisconnecting(dev))
            root.operationSawProgress = true

        if (root.operationKind === "connect") {
            if (dev.connected) {
                root.finishOperation()
                return
            }
            if (root.operationSawProgress && !root.isDeviceConnecting(dev) && !dev.pairing)
                root.failOperation("bluetoothmenu.could_not_connect_to_device", {
                    device: root.deviceName(dev)
                })
        } else if (root.operationKind === "disconnect") {
            if (!dev.connected) {
                root.finishOperation()
                return
            }
            if (root.operationSawProgress && !root.isDeviceDisconnecting(dev))
                root.failOperation("bluetoothmenu.could_not_disconnect_device", {
                    device: root.deviceName(dev)
                })
        } else if (root.operationKind === "pair") {
            if (!dev.pairing)
                root.handlePairingFinished()
        }
    }

    function toggleAdapter() {
        root.setAdapter(!root.isBtOn)
    }

    // Публічний setter для Command Palette. Повторює ту саму перевірку
    // rfkill-блокування, що й toggleAdapter, і не створює другий контролер.
    function setAdapter(enabled) {
        if (!root.hasAdapter)
            return
        if (enabled && !root.isBtOn && root.isAdapterBlocked) {
            root.setError("bluetoothmenu.bluetooth_is_locked_rfkill_unlock_the_adapte")
            return
        }
        root.clearError()
        if (root.useCtrl) {
            CtrlService.btToggle(enabled === true, function(ok, err) {
                if (!ok && err && err.length > 0) {
                    root.errorKey = ""
                    root.errorRaw = err
                }
            })
            return
        }
        if (root.adapter)
            root.adapter.enabled = enabled === true
    }

    function toggleScan() {
        if (!root.hasAdapter || !root.isBtOn)
            return
        root.clearError()
        if (root.useCtrl) {
            CtrlService.btScan(!root.isDiscovering, function(ok, err) {
                if (!ok && err && err.length > 0) {
                    root.errorKey = ""
                    root.errorRaw = err
                }
            })
            return
        }
        if (root.adapter)
            root.adapter.discovering = !root.adapter.discovering
    }

    function selectDevice(dev) {
        var addr = root.deviceAddress(dev)
        if (addr.length === 0)
            return
        root.clearError()
        root.selectedAddress = addr
    }

    // =========================================================================
    // Reactive operation tracking
    // =========================================================================
    Connections {
        target: root.useCtrl ? null : root.operationDevice
        ignoreUnknownSignals: true

        function onPairingChanged() { root.handlePairingFinished() }
        function onConnectedChanged() { root.handleOperationState() }
        function onStateChanged() { root.handleOperationState() }
    }

    Timer {
        id: pairConfirmTimer
        interval: 700
        repeat: false
        onTriggered: {
            if (root.operationKind !== "pair")
                return
            var dev = root.operationDevice
            if (!dev) {
                root.failOperation("bluetoothmenu.the_device_disappeared_during_pairing")
                return
            }
            if (dev.paired || dev.bonded) {
                root.startConnectAfterPair(dev)
                return
            }
            root.failOperation("bluetoothmenu.could_not_pair_device", {
                device: root.deviceName(dev)
            })
        }
    }

    Timer {
        id: operationTimer
        interval: 15000
        repeat: false
        onTriggered: {
            var dev = root.operationDevice
            if (root.operationKind.length === 0)
                return
            if (root.operationKind === "connect" && dev && dev.connected) {
                root.finishOperation()
                return
            }
            if (root.operationKind === "disconnect" && (!dev || !dev.connected)) {
                root.finishOperation()
                return
            }
            if (root.operationKind === "pair" && dev && !dev.pairing) {
                root.handlePairingFinished()
                return
            }
            var name = dev ? root.deviceName(dev) : I18n.t("bluetoothmenu.device_3")
            root.failOperation("bluetoothmenu.could_not_complete_operation_device", {
                device: name
            })
        }
    }

    Timer {
        id: scanTimer
        interval: 30000
        repeat: false
        running: root.visible && root.isDiscovering
        onTriggered: {
            if (root.useCtrl)
                CtrlService.btScan(false)
            else if (root.adapter)
                root.adapter.discovering = false
        }
    }

    // Орбітальний час у градусах. Один FrameAnimation на все вікно тримає
    // спільний кут для всіх планет: планети на різних радіусах не можуть
    // зіткнутися, а кут не скидається при оновленні списку пристроїв.
    //
    // Важливо: у делегатах НЕМАЄ Behavior on x/y. Саме вони «заморожували»
    // планети — кожен кадр перезапускав 600-мс інтерполяцію до цілі, яка
    // зсувалася на частки пікселя, тож позиція фактично не змінювалася.
    property real orbitAngle: 0
    readonly property real orbitDegreesPerSecond: 5.0   // повний оберт за 72 с

    FrameAnimation {
        running: root.visible && root.viewMode === "orbit" && Theme.animEnabled
        onTriggered: root.orbitAngle =
            (root.orbitAngle + frameTime * root.orbitDegreesPerSecond) % 360
    }

    // Коли анімації вимкнено, планети стоять на канонічних позиціях слотів,
    // а не в довільній точці орбіти.
    Connections {
        target: Theme
        function onAnimEnabledChanged() {
            if (!Theme.animEnabled)
                root.orbitAngle = 0
        }
    }

    // =========================================================================
    // Window lifecycle
    // =========================================================================
    onVisibleChanged: {
        if (root.visible) {
            root.clearError()
            return
        }
        if (root.isDiscovering) {
            if (root.useCtrl)
                CtrlService.btScan(false)
            else if (root.adapter)
                root.adapter.discovering = false
        }
        root.selectedAddress = ""
        root.clearError()
        // Закриття вікна не скасовує вже запущене підключення BlueZ,
        // але перестає тримати його в UI-стані.
        operationTimer.stop()
        pairConfirmTimer.stop()
        root.operationKind = ""
        root.operationAddress = ""
        root.operationSawProgress = false
    }

    onIsBtOnChanged: {
        if (!root.isBtOn) {
            if (root.isDiscovering) {
                if (root.useCtrl)
                    CtrlService.btScan(false)
                else if (root.adapter)
                    root.adapter.discovering = false
            }
            root.selectedAddress = ""
            root.clearError()
            operationTimer.stop()
            pairConfirmTimer.stop()
            root.operationKind = ""
            root.operationAddress = ""
            root.operationSawProgress = false
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.visible
        onActivated: root.visible = false
    }

    // =========================================================================
    // UI
    // =========================================================================
    Rectangle {
        id: mainContainer
        anchors.fill: parent
        radius: Theme.radiusXl
        color: Theme.solarBg
        border.color: Theme.solarBorder
        border.width: 1
        clip: true

        opacity: root.visible ? 1 : 0
        scale: root.visible ? 1 : 0.96
        transformOrigin: PanelController.barEdge === "bottom" ? Item.Bottom
            : (PanelController.barEdge === "left" ? Item.Left
                : (PanelController.barEdge === "right" ? Item.Right : Item.Top))
        transform: Translate {
            x: root.visible ? 0 : (PanelController.popupDirection === "right" ? -10 : (PanelController.popupDirection === "left" ? 10 : 0))
            y: root.visible ? 0 : (PanelController.popupDirection === "down" ? -10 : (PanelController.popupDirection === "up" ? 10 : 0))
            Behavior on x {
                NumberAnimation { duration: root.popupAnim; easing.type: Theme.easingStandard }
            }
            Behavior on y {
                NumberAnimation { duration: root.popupAnim; easing.type: Theme.easingStandard }
            }
        }

        Behavior on opacity { NumberAnimation { duration: root.popupAnim; easing.type: Theme.easingStandard } }
        Behavior on scale {
            NumberAnimation {
                duration: root.popupAnim
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
            }
        }

        GradientBg {
            anchors.fill: parent
            enabled: Theme.cfgGradientEnabled && Theme.cfgGradientApplyBg
            intensity: Theme.cfgGradientIntensity
            target: "bg"
            solidColor: Theme.solarBg
            radius: Theme.radiusXl
        }

        SolarBackdrop {
            anchors.fill: parent
            animate: root.visible && Theme.animEnabled
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            // ================= Header =================
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "󰂯"
                    color: root.isBtOn ? Theme.accent : Theme.solarTextMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 17
                    verticalAlignment: Text.AlignVCenter
                }

                Text {
                    text: I18n.t("bluetoothmenu.title")
                    color: Theme.solarText
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                    font.bold: true
                    elide: Text.ElideRight
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: 136
                    implicitHeight: 28
                    radius: 14
                    color: Theme.solarSurface
                    border.color: Theme.solarBorder
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        spacing: 0

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: root.viewMode === "orbit" ? Theme.accent : "transparent"
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                anchors.centerIn: parent
                                text: I18n.t("bluetoothmenu.orbits")
                                color: root.viewMode === "orbit"
                                    ? Theme.contrastText(Theme.accent) : Theme.solarTextSub
                                font.bold: true
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.clearError()
                                    root.viewMode = "orbit"
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            color: root.viewMode === "list" ? Theme.accent : "transparent"
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                anchors.centerIn: parent
                                text: I18n.t("bluetoothmenu.list")
                                color: root.viewMode === "list"
                                    ? Theme.contrastText(Theme.accent) : Theme.solarTextSub
                                font.bold: true
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.clearError()
                                    root.viewMode = "list"
                                }
                            }
                        }
                    }
                }

                SolarSwitch {
                    checked: root.isBtOn
                    interactive: root.hasAdapter && root.operationKind.length === 0
                    onToggled: root.toggleAdapter()
                }

                Rectangle {
                    implicitWidth: 28
                    implicitHeight: 28
                    radius: 14
                    color: closeMa.containsMouse ? Theme.glassCardHover : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeMa.containsMouse ? Theme.accentRed : Theme.solarTextMuted
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.visible = false
                    }
                }
            }

            // ================= Orbit view =================
            Item {
                id: orbitViewport
                visible: root.viewMode === "orbit"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Repeater {
                    model: root.ringCount

                    delegate: Rectangle {
                        anchors.centerIn: parent
                        width: Theme.solarRingRadii[index] * 2
                        height: width
                        radius: width / 2
                        color: "transparent"
                        border.width: 1
                        border.color: (index === 0 && root.connectedCount > 0)
                            ? Theme.solarOrbitRingHi : Theme.solarOrbitRing
                        visible: root.isBtOn && root.orbitCount > 0
                    }
                }

                // Центральний ПК завжди лишається ядром системи.
                Item {
                    id: homePlanet
                    anchors.centerIn: parent
                    width: Theme.solarCoreSize
                    height: Theme.solarCoreSize
                    visible: root.isBtOn

                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width + 38
                        height: width
                        radius: width / 2
                        color: root.connectedCount > 0 ? Theme.solarGlowOn : Theme.solarGlow

                        SequentialAnimation on scale {
                            running: root.visible && root.isBtOn && Theme.animEnabled
                            loops: Animation.Infinite
                            NumberAnimation { to: 1.12; duration: 2200; easing.type: Easing.InOutQuad }
                            NumberAnimation { to: 1.0; duration: 2200; easing.type: Easing.InOutQuad }
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        border.width: 2
                        border.color: root.connectedCount > 0
                            ? Theme.solarConnected : Theme.solarBorderHi
                        scale: homeMa.pressed ? 0.96 : (homeMa.containsMouse ? 1.04 : 1.0)

                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Theme.cfgAccent }
                            GradientStop { position: 1.0; color: Theme.cfgSecondaryAccent }
                        }

                        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 0

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: "󰣇"
                                color: Theme.contrastText(Theme.cfgAccent)
                                font.family: Theme.fontMono
                                font.pixelSize: 26
                            }
                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: I18n.t("bluetoothmenu.pc")
                                color: Theme.contrastText(Theme.cfgAccent)
                                font.bold: true
                                font.pixelSize: 10
                                font.family: Theme.fontMono
                            }
                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: root.connectedCount > 0
                                    ? root.connectedCount + " " + I18n.t("bluetoothmenu.online") : I18n.t("bluetoothmenu.standby")
                                color: root.connectedCount > 0
                                    ? Theme.solarConnected : Theme.contrastText(Theme.cfgAccent)
                                font.bold: true
                                font.family: Theme.fontFamily
                                font.pixelSize: 8
                                font.letterSpacing: 0.5
                            }
                        }

                        MouseArea {
                            id: homeMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.primaryConnected)
                                    root.selectDevice(root.primaryConnected)
                            }
                        }
                    }
                }

                Repeater {
                    id: orbitRepeater
                    model: root.isBtOn ? root.orbitDevices : []

                    delegate: Item {
                        id: satellite
                        required property var modelData
                        required property int index

                        readonly property string address: root.deviceAddress(modelData)
                        readonly property bool isSelected: root.selectedAddress === address
                        readonly property bool isConnected: modelData.connected
                        readonly property bool isBusy: root.isDeviceBusy(modelData)
                        readonly property var ring: Theme.solarRingInfo(index, root.orbitCount)
                        readonly property color planetColor: Theme.solarPlanetColor(index, isConnected)
                        readonly property real driftSign: (ring.ring % 2 === 0) ? 1 : -1
                        readonly property real angleRad: (-Math.PI / 2)
                            + (ring.slot / Math.max(1, ring.total)) * Math.PI * 2
                            + driftSign * root.orbitAngle * Math.PI / 180

                        width: Theme.solarPlanetSize
                        height: Theme.solarPlanetSize
                        x: orbitViewport.width / 2 + Math.cos(angleRad) * ring.radius - width / 2
                        y: orbitViewport.height / 2 + Math.sin(angleRad) * ring.radius - height / 2

                        Rectangle {
                            anchors.centerIn: parent
                            width: parent.width + 14
                            height: width
                            radius: width / 2
                            visible: satellite.isConnected || satellite.isSelected
                            color: satellite.isConnected ? Theme.solarGlowOn : Theme.solarGlow
                        }

                        Rectangle {
                            id: satSphere
                            anchors.centerIn: parent
                            width: Theme.solarPlanetSize
                            height: Theme.solarPlanetSize
                            radius: width / 2
                            border.width: (satellite.isSelected || satellite.isConnected) ? 2 : 1
                            border.color: satellite.isSelected
                                ? Theme.solarText
                                : (satMa.containsMouse ? Theme.solarBorderHi
                                : (satellite.isConnected ? Theme.solarConnected : Theme.solarBorder))

                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop {
                                    position: 0.0
                                    color: Qt.lighter(satellite.planetColor, 1.12)
                                }
                                GradientStop {
                                    position: 1.0
                                    color: Theme.mixColor(satellite.planetColor, Theme.cfgBg, 0.35)
                                }
                            }

                            scale: satMa.pressed ? 0.90
                                : (satMa.containsMouse ? 1.12 : (satellite.isSelected ? 1.06 : 1.0))
                            Behavior on scale {
                                NumberAnimation {
                                    duration: Theme.animFast
                                    easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: root.getDeviceIcon(satellite.modelData)
                                color: Theme.contrastText(satellite.planetColor)
                                font.family: Theme.fontMono
                                font.pixelSize: 18
                            }

                            Rectangle {
                                visible: satellite.isConnected
                                width: 9
                                height: 9
                                radius: 4.5
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: 1
                                anchors.rightMargin: 1
                                color: Theme.solarConnected
                                border.color: Theme.solarBg
                                border.width: 1
                            }

                            Text {
                                visible: satellite.isBusy
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.bottom
                                anchors.topMargin: -2
                                text: "󰑐"
                                color: Theme.solarWarning
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                RotationAnimation on rotation {
                                    running: satellite.isBusy && Theme.animEnabled
                                    from: 0
                                    to: 360
                                    duration: 900
                                    loops: Animation.Infinite
                                }
                            }

                            MouseArea {
                                id: satMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectDevice(satellite.modelData)
                            }
                        }

                        Rectangle {
                            anchors.top: satSphere.bottom
                            anchors.topMargin: 3
                            anchors.horizontalCenter: parent.horizontalCenter
                            implicitWidth: Math.min(
                                satellite.ring.ring === 0 ? 78
                                    : (satellite.ring.ring === 1 ? 68 : 60),
                                badgeText.implicitWidth + 12)
                            implicitHeight: 17
                            radius: 8
                            color: satellite.isSelected ? Theme.solarSurfaceHi : Theme.solarSurface
                            border.width: 1
                            border.color: satellite.isSelected
                                ? Theme.solarBorderFocus
                                : (satellite.isConnected ? Theme.solarConnected : Theme.solarBorder)
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }

                            Text {
                                id: badgeText
                                anchors.centerIn: parent
                                width: parent.width - 8
                                text: root.deviceName(satellite.modelData)
                                color: satellite.isSelected || satellite.isConnected
                                    ? Theme.solarText : Theme.solarTextSub
                                font.family: Theme.fontFamily
                                font.pixelSize: 9
                                font.bold: true
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignHCenter
                            }
                        }
                    }
                }

                // Порожній стан / вимкнений адаптер.
                ColumnLayout {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: (root.isBtOn && root.orbitDevices.length === 0) ? 82 : 0
                    width: Math.min(parent.width - 48, 320)
                    spacing: 6
                    visible: !root.isBtOn || root.orbitDevices.length === 0

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.hasAdapter ? "󰂯" : "󰂲"
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 30
                    }
                    Text {
                        Layout.fillWidth: true
                        text: !root.hasAdapter
                            ? I18n.t("bluetoothmenu.no_bluetooth_adapter_found")
                            : (root.isAdapterBlocked
                                ? I18n.t("bluetoothmenu.bluetooth_blocked_rfkill")
                                : (!root.isBtOn ? I18n.t("bluetoothmenu.bluetooth_is_off") : I18n.t("bluetoothmenu.no_planets_found")))
                        color: Theme.solarTextSub
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: root.isBtOn && root.orbitDevices.length === 0
                        text: I18n.t("bluetoothmenu.enable_scanning_at_the_bottom_of_the_window")
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        horizontalAlignment: Text.AlignHCenter
                    }
                }
            }

            // ================= List view =================
            ScrollView {
                id: listScroll
                visible: root.viewMode === "list" && root.isBtOn
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true

                Column {
                    width: listScroll.availableWidth
                    spacing: 10

                    Text {
                        text: I18n.plural("bluetoothmenu.connected_devices_count",
                                          root.connectedCount)
                        color: Theme.solarText
                        font.bold: true
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                    }

                    Text {
                        visible: root.connectedDevices.length === 0
                        text: I18n.t("bluetoothmenu.there_are_no_connected_devices")
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }

                    Rectangle {
                        visible: root.connectedDevices.length > 0
                        width: parent.width
                        radius: Theme.radiusMd
                        color: Theme.solarSurface
                        border.color: Theme.solarBorder
                        border.width: 1
                        implicitHeight: connectedCol.implicitHeight + 8

                        Column {
                            id: connectedCol
                            width: parent.width
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: root.connectedDevices

                                delegate: Item {
                                    id: connectedRow
                                    required property var modelData
                                    width: connectedCol.width
                                    height: 54

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        radius: Theme.radiusSm
                                        color: rowMa.containsMouse ? Theme.glassCardHover : "transparent"
                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 9
                                        spacing: 9
                                        z: 1

                                        Rectangle {
                                            implicitWidth: 34
                                            implicitHeight: 34
                                            radius: 17
                                            color: Theme.solarGlowOn
                                            border.color: Theme.solarConnected
                                            border.width: 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.getDeviceIcon(connectedRow.modelData)
                                                color: Theme.solarConnected
                                                font.family: Theme.fontMono
                                                font.pixelSize: 16
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                Layout.fillWidth: true
                                                text: root.deviceName(connectedRow.modelData)
                                                color: Theme.solarText
                                                font.bold: true
                                                font.family: Theme.fontFamily
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: root.deviceSubtitle(connectedRow.modelData)
                                                color: Theme.solarTextMuted
                                                font.family: Theme.fontFamily
                                                font.weight: Theme.fontWeightRegular
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Rectangle {
                                            property int batPct: root.deviceBatteryPercent(connectedRow.modelData)
                                            readonly property bool lowBat: batPct >= 0 && batPct <= 15
                                            visible: batPct >= 0
                                            implicitWidth: batBadgeRow.implicitWidth + 12
                                            implicitHeight: 24
                                            radius: Theme.radiusSm
                                            color: lowBat
                                                ? Qt.rgba(Theme.solarError.r, Theme.solarError.g, Theme.solarError.b, 0.18)
                                                : Theme.glassCard
                                            border.width: 1
                                            border.color: lowBat ? Theme.solarError : Theme.softBorder

                                            RowLayout {
                                                id: batBadgeRow
                                                anchors.centerIn: parent
                                                spacing: 4
                                                Text {
                                                    text: root.batteryGlyph(parent.parent.batPct)
                                                    color: parent.parent.lowBat ? Theme.solarError : Theme.solarConnected
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 11
                                                }
                                                Text {
                                                    text: parent.parent.batPct + "%"
                                                    color: parent.parent.lowBat ? Theme.solarError : Theme.solarText
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: 10
                                                    font.bold: true
                                                }
                                            }
                                        }

                                        Rectangle {
                                            implicitWidth: 98
                                            implicitHeight: 30
                                            radius: Theme.radiusSm
                                            color: disconnectMa.containsMouse
                                                ? Qt.rgba(Theme.solarError.r, Theme.solarError.g,
                                                          Theme.solarError.b, 0.28)
                                                : Qt.rgba(Theme.solarError.r, Theme.solarError.g,
                                                          Theme.solarError.b, 0.14)
                                            border.color: Theme.solarError
                                            border.width: 1
                                            opacity: root.operationKind.length > 0 ? 0.55 : 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.isDeviceBusy(connectedRow.modelData)
                                                    ? I18n.t("bluetoothmenu.disconnecting") : I18n.t("bluetoothmenu.disconnect")
                                                color: Theme.solarError
                                                font.bold: true
                                                font.family: Theme.fontFamily
                                                font.pixelSize: 10
                                            }
                                            MouseArea {
                                                id: disconnectMa
                                                anchors.fill: parent
                                                enabled: root.operationKind.length === 0
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.disconnectDevice(connectedRow.modelData)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: rowMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectDevice(connectedRow.modelData)
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        text: I18n.plural("bluetoothmenu.available_devices_count",
                                          root.availableDevices.length)
                        color: Theme.solarText
                        font.bold: true
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        topPadding: 2
                    }

                    Text {
                        visible: root.availableDevices.length === 0
                        text: root.isDiscovering
                            ? I18n.t("bluetoothmenu.scanning") : I18n.t("bluetoothmenu.no_devices_available")
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }

                    Rectangle {
                        visible: root.availableDevices.length > 0
                        width: parent.width
                        radius: Theme.radiusMd
                        color: Theme.solarSurface
                        border.color: Theme.solarBorder
                        border.width: 1
                        implicitHeight: availableCol.implicitHeight + 8

                        Column {
                            id: availableCol
                            width: parent.width
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: root.availableDevices

                                delegate: Item {
                                    id: availableRow
                                    required property var modelData
                                    width: availableCol.width
                                    height: 54

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        radius: Theme.radiusSm
                                        color: availMa.containsMouse ? Theme.glassCardHover : "transparent"
                                        Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 9
                                        spacing: 9
                                        z: 1

                                        Rectangle {
                                            implicitWidth: 34
                                            implicitHeight: 34
                                            radius: 17
                                            color: Theme.solarGlow
                                            border.color: Theme.solarBorderHi
                                            border.width: 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.getDeviceIcon(availableRow.modelData)
                                                color: Theme.solarText
                                                font.family: Theme.fontMono
                                                font.pixelSize: 16
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                Layout.fillWidth: true
                                                text: root.deviceName(availableRow.modelData)
                                                color: Theme.solarText
                                                font.bold: true
                                                font.family: Theme.fontFamily
                                                font.pixelSize: 12
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: root.deviceSubtitle(availableRow.modelData)
                                                color: Theme.solarTextMuted
                                                font.family: Theme.fontFamily
                                                font.weight: Theme.fontWeightRegular
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                        }

                                        Rectangle {
                                            implicitWidth: 98
                                            implicitHeight: 30
                                            radius: Theme.radiusSm
                                            color: Qt.rgba(Theme.accent.r, Theme.accent.g,
                                                           Theme.accent.b,
                                                           connectMa.containsMouse ? 0.32 : 0.18)
                                            border.color: Theme.accent
                                            border.width: 1
                                            opacity: root.operationKind.length > 0 ? 0.55 : 1

                                            Text {
                                                anchors.centerIn: parent
                                                text: root.isDeviceBusy(availableRow.modelData)
                                                    ? (root.operationKind === "pair"
                                                        ? I18n.t("bluetoothmenu.pairing") : I18n.t("bluetoothmenu.connecting"))
                                                    : I18n.t("bluetoothmenu.connect")
                                                color: Theme.solarText
                                                font.bold: true
                                                font.family: Theme.fontFamily
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                            MouseArea {
                                                id: connectMa
                                                anchors.fill: parent
                                                enabled: root.operationKind.length === 0
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.connectDevice(availableRow.modelData)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: availMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectDevice(availableRow.modelData)
                                    }
                                }
                            }
                        }
                    }

                    Item { width: 1; height: 4 }
                }
            }

            // Список при вимкненому Bluetooth / без адаптера.
            Item {
                visible: root.viewMode === "list" && !root.isBtOn
                Layout.fillWidth: true
                Layout.fillHeight: true

                ColumnLayout {
                    anchors.centerIn: parent
                    width: Math.min(parent.width - 48, 320)
                    spacing: 6

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.hasAdapter ? "󰂯" : "󰂲"
                        color: Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 30
                    }
                    Text {
                        Layout.fillWidth: true
                        text: !root.hasAdapter
                            ? I18n.t("bluetoothmenu.no_bluetooth_adapter_found")
                            : (root.isAdapterBlocked
                                ? I18n.t("bluetoothmenu.bluetooth_blocked_rfkill")
                                : I18n.t("bluetoothmenu.bluetooth_is_off"))
                        color: Theme.solarTextSub
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // ================= Bottom dock =================
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 64
                radius: Theme.radiusLg
                color: Theme.solarSurface
                border.color: root.hasSelection ? Theme.solarBorderFocus : Theme.solarBorder
                border.width: 1

                Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                // Selected device card
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 10
                    visible: root.hasSelection

                    Rectangle {
                        implicitWidth: 38
                        implicitHeight: 38
                        radius: 19
                        color: root.selectedAvailable
                            ? (root.selectedDevice && root.selectedDevice.connected
                                ? Theme.solarGlowOn : Theme.solarGlow)
                            : Theme.solarSurfaceHi
                        border.color: root.selectedAvailable
                            ? (root.selectedDevice && root.selectedDevice.connected
                                ? Theme.solarConnected : Theme.solarBorderHi)
                            : Theme.solarBorder
                        border.width: 1

                        Text {
                            anchors.centerIn: parent
                            text: root.selectedDevice ? root.getDeviceIcon(root.selectedDevice) : "󰂯"
                            color: root.selectedAvailable ? Theme.solarText : Theme.solarTextMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 18
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            text: root.selectedDevice
                                ? root.deviceName(root.selectedDevice) : I18n.t("audiocontrolpopup.device_unavailable")
                            color: root.selectedAvailable ? Theme.solarText : Theme.solarTextMuted
                            font.bold: true
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.errorText.length > 0
                                ? root.errorText
                                : (root.selectedAvailable
                                    ? root.deviceSubtitle(root.selectedDevice)
                                    : I18n.t("bluetoothmenu.the_device_may_have_disappeared_or_bluetooth"))
                            color: root.errorText.length > 0
                                ? Theme.solarError
                                : (root.selectedAvailable && root.selectedDevice
                                    && root.selectedDevice.connected
                                    ? Theme.solarConnected : Theme.solarTextMuted)
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        property int batPct: root.selectedAvailable && root.selectedDevice && root.selectedDevice.connected
                            ? root.deviceBatteryPercent(root.selectedDevice) : -1
                        readonly property bool lowBat: batPct >= 0 && batPct <= 15
                        visible: batPct >= 0
                        implicitWidth: selBatRow.implicitWidth + 12
                        implicitHeight: 26
                        radius: Theme.radiusSm
                        color: lowBat
                            ? Qt.rgba(Theme.solarError.r, Theme.solarError.g, Theme.solarError.b, 0.18)
                            : Theme.glassCard
                        border.width: 1
                        border.color: lowBat ? Theme.solarError : Theme.softBorder

                        RowLayout {
                            id: selBatRow
                            anchors.centerIn: parent
                            spacing: 4
                            Text {
                                text: root.batteryGlyph(parent.parent.batPct)
                                color: parent.parent.lowBat ? Theme.solarError : Theme.solarConnected
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }
                            Text {
                                text: parent.parent.batPct + "%"
                                color: parent.parent.lowBat ? Theme.solarError : Theme.solarText
                                font.family: Theme.fontMono
                                font.pixelSize: 10
                                font.bold: true
                            }
                        }
                    }

                    Rectangle {
                        visible: root.selectedAvailable
                        implicitWidth: root.selectedDevice && root.selectedDevice.connected ? 108 : 100
                        implicitHeight: 34
                        radius: Theme.radiusSm
                        opacity: (root.operationKind.length > 0 || !root.isBtOn) ? 0.55 : 1
                        color: root.selectedDevice && root.selectedDevice.connected
                            ? Qt.rgba(Theme.solarError.r, Theme.solarError.g,
                                      Theme.solarError.b,
                                      actionMa.containsMouse ? 0.30 : 0.16)
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                      actionMa.containsMouse ? 0.34 : 0.20)
                        border.color: root.selectedDevice && root.selectedDevice.connected
                            ? Theme.solarError : Theme.accent
                        border.width: 1

                        Text {
                            anchors.centerIn: parent
                            text: root.isDeviceBusy(root.selectedDevice)
                                ? (root.operationKind === "pair"
                                    ? I18n.t("bluetoothmenu.pairing")
                                    : (root.selectedDevice && root.selectedDevice.connected
                                        ? I18n.t("bluetoothmenu.disconnecting") : I18n.t("bluetoothmenu.connecting")))
                                : (root.selectedDevice && root.selectedDevice.connected
                                    ? I18n.t("bluetoothmenu.disconnect") : I18n.t("bluetoothmenu.connect"))
                            color: root.selectedDevice && root.selectedDevice.connected
                                ? Theme.solarError : Theme.solarText
                            font.bold: true
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                        }
                        MouseArea {
                            id: actionMa
                            anchors.fill: parent
                            enabled: root.operationKind.length === 0 && root.isBtOn
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.selectedDevice && root.selectedDevice.connected)
                                    root.disconnectDevice(root.selectedDevice)
                                else
                                    root.connectDevice(root.selectedDevice)
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: 14
                        color: dockCloseMa.containsMouse ? Theme.glassCardHover : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: Theme.solarTextMuted
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: dockCloseMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectedAddress = ""
                        }
                    }
                }

                // Scan dock
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 10
                    visible: !root.hasSelection

                    Rectangle {
                        implicitWidth: 148
                        implicitHeight: 36
                        radius: Theme.radiusSm
                        enabled: root.isBtOn
                        opacity: root.isBtOn ? 1 : 0.5
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                       scanMa.containsMouse && root.isBtOn ? 0.34 : 0.16)
                        border.color: root.isDiscovering ? Theme.accent : Theme.solarBorderHi
                        border.width: 1

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                text: "󰑐"
                                color: root.isDiscovering ? Theme.accent : Theme.solarTextSub
                                font.family: Theme.fontMono
                                font.pixelSize: 14
                                RotationAnimation on rotation {
                                    running: root.isDiscovering && Theme.animEnabled
                                    from: 0
                                    to: 360
                                    duration: 900
                                    loops: Animation.Infinite
                                }
                            }
                            Text {
                                text: root.isDiscovering ? I18n.t("bluetoothmenu.scanning") : I18n.t("bluetoothmenu.scan")
                                color: Theme.solarText
                                font.bold: true
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: scanMa
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: root.isBtOn
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleScan()
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.hintText
                        color: root.errorText.length > 0 ? Theme.solarError : Theme.solarTextMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        wrapMode: Text.WordWrap
                    }

                    RowLayout {
                        spacing: 6
                        Text {
                            text: I18n.t("bluetoothmenu.detection")
                            color: Theme.solarTextMuted
                            font.family: Theme.fontFamily
                            font.weight: Theme.fontWeightRegular
                            font.pixelSize: 10
                        }
                        SolarSwitch {
                            checked: root.isDiscoverable
                            interactive: root.isBtOn
                            onToggled: {
                                if (root.adapter && root.isBtOn)
                                    root.adapter.discoverable = !root.adapter.discoverable
                            }
                        }
                    }
                }
            }
        }
    }
}
