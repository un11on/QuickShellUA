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
    readonly property bool popupOpen: barWindow ? barWindow.activePopup === "wifi" : false
    readonly property bool wifiOn: WifiService.wifiOn
    readonly property bool hasAdapter: WifiService.hasAdapter
    readonly property bool isConnected: WifiService.connected
    readonly property bool radioReady: root.wifiOn && root.hasAdapter
    readonly property string barIcon: {
        if (!root.wifiOn || !root.hasAdapter)
            return "󰤮"
        if (root.isConnected)
            return WifiService.connectedSignal >= 75 ? "󰤨" :
                   (WifiService.connectedSignal >= 50 ? "󰤥" :
                   (WifiService.connectedSignal >= 25 ? "󰤢" : "󰤟"))
        return "󰖩"
    }

    readonly property string label: {
        if (root.isConnected) {
            var ssid = WifiService.connectedSsid
            return ssid.length > 0 ? ssid : "Wi-Fi"
        }
        if (!root.hasAdapter)
            return I18n.t("bar.barwifi.no_wi_fi")
        return root.wifiOn ? "Wi-Fi" : I18n.t("bar.barwifi.offline")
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
