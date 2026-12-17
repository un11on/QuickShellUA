import QtQuick 2.15
import ".."

// Кнопка Wi-Fi на TopBar. Візуально продовжує Solar System, але лишається
// компактним модулем панелі: та сама висота, радіус і поведінка hover.
Item {
    id: root

    property var config: ({})
    property var barWindow: null

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property string modDisplay: config && config.display ? config.display : "icon"

    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property var menu: barWindow && barWindow.wifiMenu ? barWindow.wifiMenu : null

    readonly property bool popupOpen: menu ? menu.visible : false
    readonly property bool wifiOn: menu ? menu.wifiOn : false
    readonly property bool hasAdapter: menu ? menu.hasAdapter : false
    readonly property bool isConnected: menu ? menu.connected : false
    readonly property bool radioReady: root.wifiOn && root.hasAdapter
    readonly property string barIcon: menu ? menu.barIcon : "󰤮"

    readonly property string label: {
        if (root.isConnected) {
            var ssid = menu ? menu.connectedSsid : ""
            return ssid.length > 0 ? ssid : "Wi-Fi"
        }
        if (!root.hasAdapter)
            return "No Wi-Fi"
        return root.wifiOn ? "Wi-Fi" : "Offline"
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
        connected: root.isConnected
        enabledState: root.radioReady

        onActivated: {
            if (!root.barWindow)
                return
            if (root.barWindow.toggleWifiMenu)
                root.barWindow.toggleWifiMenu()
            else if (root.barWindow.wifiMenu) {
                if (root.barWindow.bluetoothMenu)
                    root.barWindow.bluetoothMenu.visible = false
                root.barWindow.wifiMenu.visible = !root.barWindow.wifiMenu.visible
            }
        }
    }

    onBarWindowChanged: {
        if (barWindow)
            barWindow.wifiAnchorItem = root
    }

    Component.onCompleted: {
        if (barWindow)
            barWindow.wifiAnchorItem = root
    }
}
