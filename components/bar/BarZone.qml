import QtQuick 2.15
import QtQuick.Layouts 1.15
import ".."

Item {
    id: root

    property string zoneName: "left"
    property var modules: []
    property var barWindow: null

    readonly property var activeModules: {
        var list = []
        var safeOnly = SafeModeService.safeMode
        var safeAllowed = { workspaces: true, clock: true, wifi: true, volume: true, notifications: true }
        if (modules && Array.isArray(modules)) {
            for (var i = 0; i < modules.length; i++) {
                var m = modules[i]
                if (m && m.enabled !== false && m.id) {
                    if (m.id === "keyboardlayout" && Config.keyboardIndicatorEnabled === false)
                        continue
                    if (safeOnly && !safeAllowed[m.id])
                        continue
                    if (SafeModeService.isModuleDisabled(m.id))
                        continue
                    list.push(m)
                }
            }
        }
        return list
    }

    readonly property bool hasActive: activeModules.length > 0
    // Strictly independent of Island.visible / Item.visible to avoid Qt Quick visibility deadlocks:
    // checks each loaded module's declarative `moduleHidden` flag instead of effective `item.visible`.
    readonly property bool hasVisibleContent: {
        if (!hasActive)
            return false
        var n = zoneRepeater.count
        if (n === 0)
            return false
        for (var i = 0; i < n; ++i) {
            var ldr = zoneRepeater.itemAt(i)
            if (ldr && ldr.isModuleVisible)
                return true
        }
        return false
    }
    visible: hasVisibleContent

    implicitWidth: hasVisibleContent ? island.implicitWidth : 0
    implicitHeight: hasVisibleContent ? island.implicitHeight : 0

    Island {
        id: island
        anchors.fill: parent
        direction: PanelController.isHorizontal ? "row" : "column"
        visible: root.hasVisibleContent

        implicitWidth: root.hasVisibleContent
            ? (zoneGrid.implicitWidth + Config.panelIslandPadH * 2)
            : 0
        implicitHeight: root.hasVisibleContent
            ? (PanelController.isVertical
                ? (zoneGrid.implicitHeight + Config.panelIslandPadH * 2)
                : (island.flat ? Math.max(20, Config.panelHeight - 6) : Config.panelHeight))
            : 0

        GridLayout {
            id: zoneGrid
            anchors.centerIn: parent
            columns: island.direction === "row" ? 999 : 1
            columnSpacing: Config.panelIslandSpacing
            rowSpacing: Config.panelIslandSpacing

            Component.onCompleted: island.contentItem = zoneGrid

            Repeater {
                id: zoneRepeater
                model: root.activeModules

                delegate: SafeModuleHost {
                    id: modLoader
                    required property var modelData
                    required property int index

                    moduleId: String(modelData.id || "")
                    moduleKind: "bar"
                    compact: true

                    readonly property bool isModuleVisible: !isDisabled && (hasError || !(item && item.moduleHidden === true))

                    Layout.alignment: Qt.AlignVCenter
                    visible: isModuleVisible
                    Layout.preferredWidth: isModuleVisible ? implicitWidth : 0
                    Layout.preferredHeight: isModuleVisible ? implicitHeight : 0

                    sourceComponent: {
                        var id = modelData.id
                        if (id === "workspaces")    return compWorkspaces
                        if (id === "activewindow")  return compActiveWindow
                        if (id === "clock")         return compClock
                        if (id === "wifi")          return compWifi
                        if (id === "bluetooth")     return compBluetooth
                        if (id === "volume")        return compVolume
                        if (id === "notifications") return compNotifications
                        if (id === "tray")          return compTray
                        if (id === "ai")            return compAi
                        if (id === "mediaplayer")   return compMediaPlayer
                        if (id === "keyboardlayout") return compKeyboardLayout
                        if (id === "capsule")       return compCapsule
                        if (id === "visualizer")    return compVisualizer
                        if (id === "scratchpad")    return compScratchpad
                        if (id === "vpn")           return compVpn
                        return null
                    }

                    property var modConfig: modelData
                    property var modBarWindow: root.barWindow

                    onLoaded: function(loadedItem) {
                        if (loadedItem) {
                            loadedItem.config = modConfig
                            loadedItem.barWindow = modBarWindow
                        }
                    }
                }
            }
        }
    }

    Component { id: compWorkspaces; BarWorkspaces {} }
    Component { id: compActiveWindow; BarActiveWindow {} }
    Component { id: compClock; BarClock {} }
    Component { id: compWifi; BarWifi {} }
    Component { id: compBluetooth; BarBluetooth {} }
    Component { id: compVolume; BarVolume {} }
    Component { id: compNotifications; BarNotifications {} }
    Component { id: compTray; BarTray {} }
    Component { id: compAi; BarAi {} }
    Component { id: compMediaPlayer; BarMediaPlayer {} }
    Component { id: compKeyboardLayout; BarKeyboardLayout {} }
    Component { id: compCapsule; BarCapsule {} }
    Component { id: compVisualizer; BarVisualizer {} }
    Component { id: compScratchpad; ScratchpadModule {} }
    Component { id: compVpn; BarVpn {} }
}
