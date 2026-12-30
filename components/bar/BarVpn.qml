import QtQuick 2.15
import QtQuick.Controls 2.15
import ".."

// Компактний LEGO-модуль VPN для TopBar.
// За замовчуванням ховається, коли VPN вимкнений (можна показувати завжди у режимі display !== "icon").
Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property string modDisplay: config && config.display ? config.display : "icon"
    readonly property int h: barWindow ? barWindow.btnSize : 28
    readonly property int vMaxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)
    readonly property int btnH: root.isVertical ? Math.min(root.h, root.vMaxW) : root.h
    readonly property bool vpnActive: VpnService.anyActive
    readonly property bool moduleHidden: !root.vpnActive && root.modDisplay === "icon"

    readonly property string label: root.vpnActive
        ? (VpnService.activeLabel || "VPN")
        : "VPN"

    implicitHeight: moduleHidden ? 0 : root.btnH
    implicitWidth: moduleHidden ? 0 : chip.implicitWidth

    SolarBarButton {
        id: chip
        anchors.fill: parent
        visible: !root.moduleHidden

        barHeight: root.btnH
        icon: root.vpnActive ? "󰒃" : "󰦞"
        label: root.label
        showIcon: root.isVertical || root.modDisplay !== "text"
        showLabel: !root.isVertical && root.modDisplay !== "icon"
        active: false
        connected: root.vpnActive
        enabledState: root.vpnActive || VpnService.profiles.length > 0 || VpnService.tailscaleAvailable

        onActivated: {
            VpnService.refresh(true)
            if (root.barWindow && root.barWindow.toggleDashboard)
                root.barWindow.toggleDashboard()
        }

        ToolTip.visible: vpnHover.hovered && !root.moduleHidden
        ToolTip.delay: 400
        ToolTip.text: root.vpnActive
            ? ("VPN · " + root.label)
            : I18n.t("vpn.status_off")

        HoverHandler { id: vpnHover }
    }
}
