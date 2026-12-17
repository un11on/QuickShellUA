import QtQuick 2.15
import Quickshell.Bluetooth
import ".."

// Кнопка Bluetooth на TopBar. Стан береться напряму з BlueZ через
// Quickshell.Bluetooth, тому іконка, назва підключеного пристрою й індикатор
// оновлюються реактивно, без окремих таймерів.
Item {
    id: root

    property var config: ({})
    property var barWindow: null

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property string modDisplay: config && config.display ? config.display : "icon"

    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property var menu: barWindow && barWindow.bluetoothMenu ? barWindow.bluetoothMenu : null

    property var adapter: Bluetooth.defaultAdapter
    readonly property bool hasAdapter: adapter !== null
    readonly property bool isBtOn: adapter ? adapter.enabled : false
    readonly property bool popupOpen: menu ? menu.visible : false

    readonly property var primaryConnected: {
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

    readonly property string connectedName: {
        if (!primaryConnected)
            return ""
        var name = String(primaryConnected.name || primaryConnected.deviceName || "").trim()
        if (name.length > 0)
            return name
        var addr = String(primaryConnected.address || "")
        return addr.length >= 5 ? "BT " + addr.slice(-5) : "Bluetooth"
    }

    readonly property string barIcon: root.isBtOn ? "󰂯" : "󰂲"

    readonly property string label: {
        if (root.hasConnected)
            return root.connectedName
        if (!root.hasAdapter)
            return "No BT"
        return root.isBtOn ? "BT" : "BT Off"
    }

    implicitHeight: h
    implicitWidth: chip.implicitWidth

    SolarBarButton {
        id: chip
        anchors.fill: parent

        barHeight: root.h
        icon: root.barIcon
        label: root.label
        showIcon: root.modDisplay !== "text"
        showLabel: root.modDisplay !== "icon"
        active: root.popupOpen
        connected: root.hasConnected
        enabledState: root.isBtOn

        onActivated: {
            if (!root.barWindow)
                return
            if (root.barWindow.toggleBluetoothMenu)
                root.barWindow.toggleBluetoothMenu()
            else if (root.barWindow.bluetoothMenu) {
                if (root.barWindow.wifiMenu)
                    root.barWindow.wifiMenu.visible = false
                root.barWindow.bluetoothMenu.visible =
                    !root.barWindow.bluetoothMenu.visible
            }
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
