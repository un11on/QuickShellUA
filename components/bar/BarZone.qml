import QtQuick 2.15
import QtQuick.Layouts 1.15
import ".."

Item {
    id: root

    property string zoneName: "left"
    property var modules: []
    property var barWindow: null
    property bool isVertical: barWindow ? barWindow.isVertical : PanelController.isVertical

    readonly property int barThickness: barWindow ? barWindow.barThickness : PanelController.verticalBarThickness
    readonly property int maxModuleWidth: Math.max(28, barThickness - 8)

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
    readonly property bool hasVisibleContent: hasActive
        && zoneLoader.item !== null
        && zoneLoader.item.hasVisibleContent === true
    visible: hasVisibleContent

    implicitWidth: hasVisibleContent ? island.implicitWidth : 0
    implicitHeight: hasVisibleContent ? island.implicitHeight : 0

    function componentForModule(id) {
        if (id === "workspaces")     return compWorkspaces
        if (id === "activewindow")   return compActiveWindow
        if (id === "clock")          return compClock
        if (id === "wifi")           return compWifi
        if (id === "bluetooth")      return compBluetooth
        if (id === "volume")         return compVolume
        if (id === "notifications")  return compNotifications
        if (id === "tray")           return compTray
        if (id === "ai")             return compAi
        if (id === "mediaplayer")    return compMediaPlayer
        if (id === "keyboardlayout") return compKeyboardLayout
        if (id === "capsule")        return compCapsule
        if (id === "visualizer")     return compVisualizer
        if (id === "scratchpad")     return compScratchpad
        if (id === "vpn")            return compVpn
        return null
    }

    Island {
        id: island
        anchors.fill: parent
        direction: root.isVertical ? "column" : "row"
        zoneName: root.zoneName
        visible: root.hasVisibleContent
        contentItem: zoneLoader.item

        implicitWidth: root.hasVisibleContent
            ? (root.isVertical
                ? root.barThickness
                : ((zoneLoader.item ? zoneLoader.item.implicitWidth : 0) + Config.panelIslandPadH * 2))
            : 0
        implicitHeight: root.hasVisibleContent
            ? (root.isVertical
                ? ((zoneLoader.item ? zoneLoader.item.implicitHeight : 0) + 12)
                : (island.flat ? Math.max(20, Config.panelHeight - 6) : Config.panelHeight))
            : 0

        // Separate RowLayout / ColumnLayout containers avoid Qt6 GridLayout
        // stale implicitWidth caching when toggling horizontal <-> vertical.
        Loader {
            id: zoneLoader
            anchors.centerIn: parent
            sourceComponent: root.isVertical ? verticalZoneComp : horizontalZoneComp
        }
    }

    Component {
        id: horizontalZoneComp

        RowLayout {
            id: hRow
            spacing: Config.panelIslandSpacing

            readonly property bool hasVisibleContent: {
                if (!root.hasActive) return false
                var n = hRepeater.count
                if (n === 0) return false
                for (var i = 0; i < n; ++i) {
                    var ldr = hRepeater.itemAt(i)
                    if (ldr && ldr.isModuleVisible) return true
                }
                return false
            }

            Repeater {
                id: hRepeater
                model: root.activeModules

                delegate: SafeModuleHost {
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

                    sourceComponent: root.componentForModule(modelData.id)

                    property var modConfig: modelData
                    property var modBarWindow: root.barWindow

                    onLoaded: function(loadedItem) {
                        if (loadedItem) {
                            loadedItem.config = modConfig
                            loadedItem.barWindow = modBarWindow
                            if (loadedItem.hasOwnProperty("isVertical"))
                                loadedItem.isVertical = false
                        }
                    }
                }
            }
        }
    }

    Component {
        id: verticalZoneComp

        ColumnLayout {
            id: vCol
            spacing: Math.max(4, Math.min(6, Config.panelIslandSpacing))

            readonly property bool hasVisibleContent: {
                if (!root.hasActive) return false
                var n = vRepeater.count
                if (n === 0) return false
                for (var i = 0; i < n; ++i) {
                    var ldr = vRepeater.itemAt(i)
                    if (ldr && ldr.isModuleVisible) return true
                }
                return false
            }

            Repeater {
                id: vRepeater
                model: root.activeModules

                delegate: SafeModuleHost {
                    required property var modelData
                    required property int index

                    moduleId: String(modelData.id || "")
                    moduleKind: "bar"
                    compact: true

                    readonly property bool isModuleVisible: !isDisabled && (hasError || !(item && item.moduleHidden === true))

                    Layout.alignment: Qt.AlignHCenter
                    visible: isModuleVisible
                    Layout.preferredWidth: isModuleVisible ? Math.min(root.maxModuleWidth, implicitWidth) : 0
                    Layout.preferredHeight: isModuleVisible ? implicitHeight : 0
                    Layout.maximumWidth: root.maxModuleWidth

                    sourceComponent: root.componentForModule(modelData.id)

                    property var modConfig: modelData
                    property var modBarWindow: root.barWindow

                    onLoaded: function(loadedItem) {
                        if (loadedItem) {
                            loadedItem.config = modConfig
                            loadedItem.barWindow = modBarWindow
                            if (loadedItem.hasOwnProperty("isVertical"))
                                loadedItem.isVertical = true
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
