import QtQuick 2.15
import QtQuick.Controls 2.15
import ".."

// Кнопка Wi-Fi на TopBar. Візуально продовжує Solar System, але лишається
// компактним модулем панелі: та сама висота, радіус і поведінка hover.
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

    readonly property string tooltipText: root.isConnected
        ? (root.label + " · " + WifiService.connectedSignal + "%")
        : root.label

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
        connected: root.isConnected
        enabledState: root.radioReady

        onActivated: {
            if (!root.barWindow)
                return
            if (root.barWindow.toggleWifiMenu)
                root.barWindow.toggleWifiMenu()
        }

        ToolTip.visible: wifiHover.hovered && !root.popupOpen
        ToolTip.delay: 450
        ToolTip.text: root.tooltipText

        HoverHandler { id: wifiHover }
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
