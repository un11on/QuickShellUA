import QtQuick 2.15
import QtQuick.Controls 2.15
import Quickshell.Bluetooth
import ".."

// Кнопка Bluetooth на TopBar. Стан береться напряму з BlueZ через
// Quickshell.Bluetooth, тому іконка, назва підключеного пристрою й індикатор
// оновлюються реактивно, без окремих таймерів.
Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property string modDisplay: config && config.display ? config.display : "icon"

    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)
    readonly property int btnH: root.isVertical ? Math.min(root.h, root.vMaxW) : root.h
    readonly property bool useCtrl: CtrlService.active
    property var adapter: Bluetooth.defaultAdapter
    readonly property bool hasAdapter: useCtrl ? CtrlService.btHasAdapter : (adapter !== null)
    readonly property bool isBtOn: useCtrl ? CtrlService.btEnabled : (adapter ? adapter.enabled : false)
    readonly property bool popupOpen: barWindow ? barWindow.activePopup === "bluetooth" : false

    readonly property var primaryConnected: {
        if (useCtrl) {
            var list = CtrlService.btDevices || []
            for (var j = 0; j < list.length; ++j) {
                if (list[j] && list[j].connected)
                    return list[j]
            }
            return null
        }
        if (!adapter || !adapter.devices || !adapter.devices.values)
            return null
        var values = adapter.devices.values
        for (var i = 0; i < values.length; ++i) {
            if (values[i] && values[i].connected)
                return values[i]
        }
        return null
    }

    readonly property bool hasConnected: primaryConnected !== null

    readonly property int connectedBattery: {
        var _track = CtrlService.btDevices
        return primaryConnected ? CtrlService.btBatteryPercentFor(primaryConnected) : -1
    }

    readonly property string connectedName: {
        if (!primaryConnected)
            return ""
        var name = String(primaryConnected.name || primaryConnected.alias || primaryConnected.deviceName || "").trim()
        var base = name.length > 0
            ? name
            : (String(primaryConnected.address || primaryConnected.mac || "").length >= 5
                ? "BT " + String(primaryConnected.address || primaryConnected.mac).slice(-5)
                : "Bluetooth")
        if (root.connectedBattery >= 0)
            return base + " " + root.connectedBattery + "%"
        return base
    }

    readonly property string tooltipText: {
        if (!root.hasAdapter)
            return I18n.t("bar.barbluetooth.no_bt")
        if (!root.isBtOn)
            return I18n.t("bar.barbluetooth.bt_off")
        if (root.hasConnected)
            return root.connectedBattery >= 0
                ? (String(primaryConnected.name || primaryConnected.alias || "Bluetooth").trim() + " · " + root.connectedBattery + "%")
                : root.connectedName
        return "Bluetooth"
    }

    readonly property string barIcon: root.isBtOn ? "󰂯" : "󰂲"

    readonly property string label: {
        if (root.hasConnected)
            return root.connectedName
        if (!root.hasAdapter)
            return I18n.t("bar.barbluetooth.no_bt")
        return root.isBtOn ? "BT" : I18n.t("bar.barbluetooth.bt_off")
    }

    implicitHeight: root.btnH
    implicitWidth: chip.implicitWidth

    SolarBarButton {
        id: chip
        anchors.fill: parent

        barHeight: root.btnH
        icon: root.barIcon
        label: root.label
        showIcon: root.isVertical || root.modDisplay !== "text"
        showLabel: !root.isVertical && root.modDisplay !== "icon"
        active: root.popupOpen
        connected: root.hasConnected
        enabledState: root.isBtOn

        onActivated: {
            if (!root.barWindow)
                return
            if (root.barWindow.toggleBluetoothMenu)
                root.barWindow.toggleBluetoothMenu()
        }

        ToolTip.visible: btHover.hovered && !root.popupOpen
        ToolTip.delay: 450
        ToolTip.text: root.tooltipText

        HoverHandler {
            id: btHover
        }
    }

    onBarWindowChanged: {
        if (barWindow)
            barWindow.btAnchorItem = root
    }

    Component.onCompleted: {
        if (barWindow)
            barWindow.btAnchorItem = root
    }
}
