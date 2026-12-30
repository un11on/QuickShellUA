import QtQuick 2.15
import QtQuick.Layouts 1.15
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import ".."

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
    readonly property int iconSize: root.isVertical
        ? Math.min(18, modSize === "compact" ? 14 : 16)
        : (modSize === "compact" ? 14 : (modSize === "expanded" ? 20 : 16))
    readonly property int iconItemSize: Math.min(iconSize + 4, root.isVertical ? root.vMaxW : 99)

    property bool pinned: false
    property bool _hovered: false
    property int _openMenus: 0
    readonly property bool trayExpanded: pinned || _hovered || _openMenus > 0

    readonly property int itemCount: trayRepeater.count
    readonly property bool hasItems: itemCount > 0

    readonly property real traySpan: itemCount > 0
        ? itemCount * iconItemSize + (itemCount - 1) * 2
        : 0
    readonly property real slotSpan: (trayExpanded && hasItems)
        ? (traySpan + 6)
        : 0

    implicitHeight: root.isVertical
        ? (hasItems ? (arrowBtn.height + slotSpan) : 0)
        : h
    implicitWidth: root.isVertical
        ? (hasItems ? root.btnH : 0)
        : (hasItems ? (arrowBtn.width + slotSpan) : 0)

    Behavior on implicitWidth {
        enabled: !root.isVertical
        NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
    }
    Behavior on implicitHeight {
        enabled: root.isVertical
        NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
    }

    function openTrayMenu(menuAnchor, anchorItem) {
        if (!menuAnchor || !root.barWindow)
            return
        var rect = PanelController.popupWindowAnchorRect(
            anchorItem, root.barWindow.width, root.barWindow.height, PanelController.popupGap)
        menuAnchor.anchor.window = root.barWindow
        menuAnchor.anchor.item = null
        menuAnchor.anchor.rect.x = rect.x
        menuAnchor.anchor.rect.y = rect.y
        menuAnchor.anchor.rect.width = rect.width
        menuAnchor.anchor.rect.height = rect.height
        menuAnchor.anchor.edges = PanelController.popupEdges
        menuAnchor.anchor.gravity = PanelController.popupGravity
        menuAnchor.anchor.adjustment = PanelController.popupAdjustment
        menuAnchor.anchor.updateAnchor()
        menuAnchor.open()
    }

    HoverHandler {
        id: hoverHandler
        onHoveredChanged: {
            if (hovered) {
                hoverCloseTimer.stop()
                // C-26: раскрытие по hover работает в обеих ориентациях.
                // Геометрию и направление панели задаёт PanelController,
                // собственного определения ориентации здесь нет.
                root._hovered = true
            } else {
                hoverCloseTimer.restart()
            }
        }
    }

    Timer {
        id: hoverCloseTimer
        interval: Math.max(60, Theme.animFast)
        repeat: false
        onTriggered: root._hovered = false
    }

    Grid {
        id: contentRow
        anchors.centerIn: parent
        columns: root.isVertical ? 1 : 2
        spacing: 2

        // Slot for tray icons
        Item {
            id: traySlot
            width: root.isVertical ? root.btnH : root.slotSpan
            height: root.isVertical ? root.slotSpan : root.h
            clip: true
            opacity: root.trayExpanded ? 1 : 0

            Behavior on width {
                enabled: !root.isVertical
                NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
            }
            Behavior on height {
                enabled: root.isVertical
                NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
            }
            Behavior on opacity {
                NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
            }

            Grid {
                id: trayRow
                anchors.centerIn: parent
                columns: root.isVertical ? 1 : Math.max(1, root.itemCount)
                spacing: 2

                Repeater {
                    id: trayRepeater
                    model: SystemTray.items

                    delegate: Item {
                        id: iconItem
                        required property SystemTrayItem modelData

                        width: root.iconItemSize
                        height: root.iconItemSize

                        Rectangle {
                            anchors.fill: parent
                            radius: height / 2
                            color: iconMouse.containsMouse ? Theme.glassBgHover : "transparent"
                            border.color: iconMouse.containsMouse ? Theme.glassBorderHover : "transparent"
                            border.width: 1
                            Behavior on color { ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
                        }

                        IconImage {
                            anchors.centerIn: parent
                            width: root.iconSize
                            height: root.iconSize
                            implicitSize: root.iconSize
                            source: iconItem.modelData.icon
                            asynchronous: true
                            mipmap: true
                        }

                        Rectangle {
                            visible: iconItem.modelData.status === Status.NeedsAttention
                            width: 6
                            height: 6
                            radius: 3
                            anchors.top: parent.top
                            anchors.right: parent.right
                            color: Theme.accentTeal
                            border.color: Theme.bgCrust
                            border.width: 1
                        }

                        QsMenuAnchor {
                            id: menuAnchor
                            menu: iconItem.modelData.menu
                            anchor.window: root.barWindow
                            anchor.item: null
                            anchor.edges: PanelController.popupEdges
                            anchor.gravity: PanelController.popupGravity
                            anchor.adjustment: PanelController.popupAdjustment

                            onOpened: root._openMenus++
                            onClosed: root._openMenus = Math.max(0, root._openMenus - 1)
                        }

                        MouseArea {
                            id: iconMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

                            onClicked: (mouse) => {
                                var item = iconItem.modelData
                                if (mouse.button === Qt.LeftButton) {
                                    if (item.onlyMenu && item.hasMenu)
                                        root.openTrayMenu(menuAnchor, iconItem)
                                    else
                                        item.activate()
                                } else if (mouse.button === Qt.RightButton) {
                                    if (item.hasMenu)
                                        root.openTrayMenu(menuAnchor, iconItem)
                                } else if (mouse.button === Qt.MiddleButton) {
                                    item.secondaryActivate()
                                }
                            }

                            onWheel: (wheel) => {
                                var horizontal = Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y)
                                var delta = horizontal ? wheel.angleDelta.x : wheel.angleDelta.y
                                iconItem.modelData.scroll(delta, horizontal)
                            }
                        }
                    }
                }
            }
        }

        // Arrow / pin button
        Rectangle {
            id: arrowBtn
            width: root.hasItems ? root.btnH : 0
            height: root.hasItems ? root.btnH : 0
            opacity: root.hasItems ? 1 : 0
            radius: height / 2
            clip: true

            Behavior on width {
                NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
            }
            Behavior on opacity {
                NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
            }

            color: arrowMa.containsMouse ? Theme.glassBgHover : "transparent"
            border.color: arrowMa.containsMouse ? Theme.glassBorderHover : "transparent"
            border.width: 1

            Behavior on color { ColorAnimation { duration: Theme.animFast } }
            Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

            Text {
                anchors.centerIn: parent
                text: "󰅂"
                color: root.pinned || arrowMa.containsMouse ? Theme.accent : WallpaperPaletteService.barSubTextColor
                font.family: Theme.fontMono
                font.pixelSize: Math.max(12, Math.round(arrowBtn.height * 0.5))
                rotation: root.isVertical
                    ? (root.trayExpanded ? 90 : -90)
                    : (root.trayExpanded ? 180 : 0)

                Behavior on rotation {
                    NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard }
                }
                Behavior on color { ColorAnimation { duration: Theme.animFast } }
            }

            MouseArea {
                id: arrowMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.pinned = !root.pinned
            }
        }
    }

    onBarWindowChanged: {
        if (barWindow)
            barWindow.activeTray = root
    }

    Component.onCompleted: {
        if (barWindow) {
            barWindow.activeTray = root
        }
    }

    // C-26: при пересоздании панели TopBar не должен хранить ссылку
    // на уничтоженный экземпляр трея (диагностический прокси читает
    // activeTray.itemCount/hasItems/width).
    Component.onDestruction: {
        if (barWindow && barWindow.activeTray === root)
            barWindow.activeTray = null
    }
}
