import QtQuick
import QtQuick.Controls
import Quickshell
import "."
import ".."

Item {
    id: root

    required property string instanceId
    required property string widgetId
    required property real posX
    required property real posY
    required property real widgetWidth
    required property real widgetHeight
    required property bool instanceEnabled
    required property int zOrder
    required property var instanceSettings

    property bool editMode: false
    property bool moving: false
    property bool resizing: false
    property real displayX: posX
    property real displayY: posY
    property real displayWidth: widgetWidth
    property real displayHeight: widgetHeight
    property real moveOriginX: 0
    property real moveOriginY: 0
    property real resizeOriginWidth: 0
    property real resizeOriginHeight: 0
    readonly property var definition: WidgetRegistry.get(widgetId)
    readonly property bool selected: WidgetManager.selectedInstanceId === instanceId
    readonly property alias inputRegion: inputRegion
    readonly property bool frameless: definition !== null && definition !== undefined
                                      && definition.frameless === true
    readonly property bool transparentBg: !!(root.instanceSettings && root.instanceSettings.transparent === true)
    // Frameless та прозорі віджети не малюють зовнішню рамку поза режимом редагування;
    // у режимі редагування повертаємо межі та ручки, щоб віджет не губився.
    readonly property bool frameHidden: (root.frameless || root.transparentBg) && !root.editMode

    // Subtle secondary parallax (~0.25x of wallpaper parallax, zero timers)
    readonly property bool _parallaxOn: !root.editMode && !root.moving
        && !!(Config.settings && Config.settings.Wallpaper && Config.settings.Wallpaper.parallax !== false)
    readonly property real _parallaxStrength: Number((Config.settings && Config.settings.Wallpaper && Config.settings.Wallpaper.parallaxStrength !== undefined) ? Config.settings.Wallpaper.parallaxStrength : 1.0)
    readonly property real _parallaxTarget: {
        if (!_parallaxOn) return 0
        var ws = Math.max(1, Number((CompositorService.activeWorkspace && CompositorService.activeWorkspace.id !== undefined) ? CompositorService.activeWorkspace.id : (CompositorService.activeWorkspace || 1)))
        var norm = Math.max(-1.0, Math.min(1.0, (((ws - 1) % 7) - 3) / 3.0))
        return Math.round(-norm * 10.0 * Math.max(0.0, Math.min(1.5, _parallaxStrength)))
    }
    property real _parallaxOffset: _parallaxTarget
    Behavior on _parallaxOffset {
        NumberAnimation { duration: 450; easing.type: Easing.OutCubic }
    }

    x: displayX + _parallaxOffset
    y: displayY
    width: displayWidth
    height: displayHeight
    z: zOrder
    visible: instanceEnabled

    onPosXChanged: if (!moving) displayX = posX
    onPosYChanged: if (!moving) displayY = posY
    onWidgetWidthChanged: if (!resizing) displayWidth = widgetWidth
    onWidgetHeightChanged: if (!resizing) displayHeight = widgetHeight

    Region {
        id: inputRegion
        item: root
        radius: root.frameHidden ? 0 : Theme.radiusLg
    }

    Rectangle {
        anchors.fill: parent
        radius: root.frameHidden ? 0 : Theme.radiusLg
        color: root.frameHidden
               ? "transparent"
               : (root.instanceSettings && root.instanceSettings.transparent
                  ? "transparent" : Theme.glassPopupSolid)
        border.color: root.frameHidden
                ? "transparent"
                : (root.editMode
                   ? (root.selected ? Theme.accent : Theme.glassBorderHover)
                   : Theme.glassBorder)
        border.width: root.frameHidden ? 0 : (root.editMode ? (root.selected ? 3 : 2) : 1)
        clip: true

        SafeModuleHost {
            id: widgetLoader
            anchors.fill: parent
            contentMargins: root.editMode ? 24 : 0
            moduleId: root.widgetId
            moduleKind: "widget"
            compact: false
            source: root.definition ? root.definition.component : ""
        }

        Binding {
            target: widgetLoader.item
            property: "instanceId"
            value: root.instanceId
            when: widgetLoader.item !== null
        }

        Binding {
            target: widgetLoader.item
            property: "settings"
            value: root.instanceSettings
            when: widgetLoader.item !== null
        }

        Binding {
            target: widgetLoader.item
            property: "previewMode"
            value: false
            when: widgetLoader.item !== null
        }

        Connections {
            target: widgetLoader.item
            ignoreUnknownSignals: true
            function onSettingChanged(key, value) {
                WidgetManager.updateSetting(root.instanceId, key, value)
            }
        }

        Rectangle {
            visible: root.editMode
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 24
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: root.definition ? root.definition.name : root.widgetId
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 10
                font.bold: true
            }

            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.rightMargin: 4
                width: 18
                height: 18
                radius: 9
                color: removeMouse.containsMouse ? Theme.accentRed : "transparent"
                Text { anchors.centerIn: parent; text: "×"; color: Theme.text; font.pixelSize: 12 }
                MouseArea {
                    id: removeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: WidgetManager.removeWidget(root.instanceId)
                }
            }
        }
    }

    TapHandler {
        enabled: root.editMode
        acceptedButtons: Qt.LeftButton
        onTapped: WidgetManager.selectedInstanceId = root.instanceId
    }

    DragHandler {
        id: moveHandler
        enabled: root.editMode && !resizeHandler.active
        target: null
        cursorShape: Qt.SizeAllCursor
        onActiveChanged: {
            root.moving = active
            if (active) {
                WidgetManager.selectedInstanceId = root.instanceId
                root.moveOriginX = root.displayX
                root.moveOriginY = root.displayY
            } else {
                WidgetManager.setGeometry(root.instanceId,
                                          root.displayX, root.displayY,
                                          root.displayWidth, root.displayHeight, true)
            }
        }
        onTranslationChanged: {
            if (active) {
                root.displayX = Math.max(0, root.moveOriginX + activeTranslation.x)
                root.displayY = Math.max(0, root.moveOriginY + activeTranslation.y)
            }
        }
    }

    Rectangle {
        visible: root.editMode && root.selected
        z: 100
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: -7
        anchors.bottomMargin: -7
        width: 18
        height: 18
        radius: 5
        color: Theme.accent
        border.color: Theme.text
        border.width: 1

        DragHandler {
            id: resizeHandler
            target: null
            cursorShape: Qt.SizeFDiagCursor
            onActiveChanged: {
                root.resizing = active
                if (active) {
                    WidgetManager.selectedInstanceId = root.instanceId
                    root.resizeOriginWidth = root.displayWidth
                    root.resizeOriginHeight = root.displayHeight
                } else {
                    WidgetManager.setGeometry(root.instanceId,
                                              root.displayX, root.displayY,
                                              root.displayWidth, root.displayHeight, true)
                }
            }
            onTranslationChanged: {
                if (active && root.definition) {
                    root.displayWidth = Math.max(root.definition.minWidth,
                                                 root.resizeOriginWidth + activeTranslation.x)
                    root.displayHeight = Math.max(root.definition.minHeight,
                                                  root.resizeOriginHeight + activeTranslation.y)
                }
            }
        }
    }
}
