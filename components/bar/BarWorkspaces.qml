import QtQuick 2.15
import QtQuick.Layouts 1.15
import ".."

Item {
    id: root

    property var config: ({})
    property var barWindow: null
    property bool isVertical: PanelController.isVertical

    readonly property string modSize: config && config.size ? config.size : "normal"
    readonly property string modDisplay: config && config.display ? config.display : "both"
    readonly property int maxW: barWindow ? barWindow.maxModuleWidth : Math.max(28, PanelController.verticalBarThickness - 8)

    implicitWidth: root.isVertical
        ? Math.min(root.maxW, wsItem.implicitWidth)
        : (wsItem.implicitWidth * (modSize === "compact" ? 0.88 : 1.0))
    implicitHeight: root.isVertical
        ? wsItem.implicitHeight
        : (wsItem.implicitHeight * (modSize === "compact" ? 0.88 : 1.0))

    Workspaces {
        id: wsItem
        anchors.centerIn: parent
        isVertical: root.isVertical
        maxSlotWidth: root.maxW
        scale: root.isVertical ? 1.0 : (root.modSize === "compact" ? 0.88 : (root.modSize === "expanded" ? 1.05 : 1.0))
        iconsVisible: root.modDisplay !== "text"
        transformOrigin: Item.Center
    }

    // C-06: публикуем живой экземпляр Workspaces для единственного
    // IPC-обработчика в shell.qml. Регистрация IpcHandler здесь не нужна —
    // Loader пересоздаёт этот компонент, и handler дублировался бы.
    onBarWindowChanged: {
        if (barWindow)
            barWindow.workspacesModule = wsItem
    }

    Component.onDestruction: {
        if (barWindow && barWindow.workspacesModule === wsItem)
            barWindow.workspacesModule = null
    }
}
