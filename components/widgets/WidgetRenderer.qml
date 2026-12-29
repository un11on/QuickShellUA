import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."
import "."

PanelWindow {
    id: root

    required property var targetScreen
    readonly property string screenKey: WidgetManager.screenKeyForScreen(targetScreen)
    readonly property bool editMode: WidgetManager.editScreenKey === screenKey
    readonly property var screenRecords: {
        WidgetManager.revision
        var result = []
        var model = WidgetManager.instanceModel
        for (var i = 0; i < model.count; ++i) {
            var record = model.get(i)
            if (record.screenKey === root.screenKey && record.instanceEnabled && !record.unknownWidget) {
                result.push({
                    instanceId: record.instanceId,
                    widgetId: record.widgetId,
                    posX: record.posX,
                    posY: record.posY,
                    widgetWidth: record.widgetWidth,
                    widgetHeight: record.widgetHeight,
                    instanceEnabled: record.instanceEnabled,
                    zOrder: record.zOrder,
                    instanceSettings: record.instanceSettings
                })
            }
        }
        result.sort(function(a, b) { return a.zOrder - b.zOrder })
        return result
    }

    screen: targetScreen
    visible: targetScreen !== null && !SafeModeService.safeMode
    color: Qt.rgba(0, 0, 0, 0)
    surfaceFormat.opaque: false
    exclusionMode: ExclusionMode.Ignore

    anchors { top: true; bottom: true; left: true; right: true }

    WlrLayershell.layer: root.editMode ? WlrLayer.Overlay : WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    WlrLayershell.namespace: "quickshell-widgets-" + (targetScreen ? targetScreen.name : "unknown")

    mask: root.editMode ? editRegion : widgetRegions

    Region { id: editRegion; item: root.contentItem }
    Region { id: widgetRegions }

    // Rebuild the entire input mask from the delegates that currently exist.
    // The previous implementation only appended regions, so a removed widget
    // could leave an invisible click-blocking region behind.
    function rebuildWidgetRegions() {
        var list = widgetRegions.regions
        // Mutating through the same list callbacks that the original
        // push-based code used avoids relying on runtime list assignment.
        while (list.length > 0)
            list.pop()
        for (var i = 0; i < frameRepeater.count; ++i) {
            var item = frameRepeater.itemAt(i)
            if (!item || !item.visible)
                continue
            if (item.width <= 0 || item.height <= 0)
                continue
            if (!item.inputRegion)
                continue
            list.push(item.inputRegion)
        }
        // Exact set is registered now; force one mask recomputation.
        widgetRegions.changed()
    }

    function scheduleRegionRebuild() {
        // Coalesce add/remove/model bursts into a single rebuild after the
        // current model update has finished.
        Qt.callLater(root.rebuildWidgetRegions)
    }

    // Single-shot fallback: a removed delegate may be destroyed one frame
    // later. Rebuilding again then forces a mask update even if the removed
    // Region was dropped without emitting changed().
    Timer {
        id: removalFallback
        interval: 16
        repeat: false
        onTriggered: root.rebuildWidgetRegions()
    }

    Timer {
        id: geometryTimer
        interval: 250
        repeat: false
        onTriggered: WidgetManager.clampScreen(root.targetScreen)
    }

    onWidthChanged: geometryTimer.restart()
    onHeightChanged: geometryTimer.restart()

    // Leaving edit mode re-activates widgetRegions; make sure it reflects the
    // delegates that exist after the edit session.
    onEditModeChanged: root.scheduleRegionRebuild()

    WidgetEditor {
        anchors.fill: parent
        z: -1
        targetScreen: root.targetScreen
        active: root.editMode
    }

    Repeater {
        id: frameRepeater
        model: root.screenRecords

        onModelChanged: root.scheduleRegionRebuild()
        onCountChanged: root.scheduleRegionRebuild()

        onItemAdded: function(index, item) {
            root.scheduleRegionRebuild()
        }

        onItemRemoved: function(index, item) {
            root.scheduleRegionRebuild()
            removalFallback.restart()
        }

        delegate: WidgetInstance {
            required property var modelData
            instanceId: modelData.instanceId
            widgetId: modelData.widgetId
            posX: modelData.posX
            posY: modelData.posY
            widgetWidth: modelData.widgetWidth
            widgetHeight: modelData.widgetHeight
            instanceEnabled: modelData.instanceEnabled
            zOrder: modelData.zOrder
            instanceSettings: modelData.instanceSettings
            editMode: root.editMode
        }
    }
}
