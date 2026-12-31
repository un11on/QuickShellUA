import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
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
    readonly property bool iconOnly: root.isVertical || modDisplay === "icon"
    readonly property int unread: NotificationService.unreadCount
    readonly property bool hasUnread: unread > 0
    readonly property bool sharingActive: CompositorService.hasCapability("screencastEvent")
        && !Config.videoShowcaseMode
        && !!(CompositorService.sharing && CompositorService.sharing.active)

    property int _prevUnread: 0
    onUnreadChanged: {
        if (unread > _prevUnread && Theme.animEnabled) {
            pulseAnim.restart()
        }
        _prevUnread = unread
    }

    implicitHeight: root.btnH
    implicitWidth: root.iconOnly ? root.btnH : (notifRow.implicitWidth + 14)

    Rectangle {
        id: bellBtn
        anchors.fill: parent
        radius: height / 2
        clip: true

        color: root.hasUnread
            ? Qt.rgba(Theme.accentTeal.r, Theme.accentTeal.g, Theme.accentTeal.b, 0.16)
            : (bellMa.containsMouse ? Theme.glassBgHover : "transparent")
        border.color: root.hasUnread
            ? Qt.rgba(Theme.accentTeal.r, Theme.accentTeal.g, Theme.accentTeal.b, 0.55)
            : (bellMa.containsMouse ? Theme.glassBorderHover : "transparent")
        border.width: 1

        scale: bellMa.pressed ? 0.90 : (bellMa.containsMouse ? 1.06 : 1.0)
        Behavior on scale {
            NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingSpring; easing.overshoot: 1.1 }
        }
        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

        // Compact crimson dot when screen sharing/recording is active (Privacy Auto-DND)
        Rectangle {
            visible: root.sharingActive
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 2
            anchors.rightMargin: 2
            width: 7
            height: 7
            radius: 3.5
            color: Theme.accentRed
            border.width: 1
            border.color: Theme.bgBase
            z: 5
        }

        // Brief 3-pulse ring on new notification, then rests statically (no idle 60 FPS loop)
        Rectangle {
            id: pulseRing
            visible: root.hasUnread
            anchors.fill: parent
            radius: width / 2
            color: "transparent"
            border.color: Theme.accentTeal
            border.width: 2
            opacity: 0.35

            SequentialAnimation on opacity {
                id: pulseAnim
                running: false
                loops: 3
                NumberAnimation { to: 0.12; duration: 750; easing.type: Easing.InOutSine }
                NumberAnimation { to: 0.60; duration: 750; easing.type: Easing.InOutSine }
                onFinished: pulseRing.opacity = 0.35
            }
        }

        RowLayout {
            id: notifRow
            anchors.centerIn: parent
            spacing: 5

            Item {
                visible: root.isVertical || root.modDisplay !== "text"
                width: Math.max(12, Math.round(root.btnH * 0.53))
                height: width
                Layout.alignment: Qt.AlignVCenter

                Text {
                    anchors.centerIn: parent
                    text: "󰂚"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: parent.width
                    Behavior on color { ColorAnimation { duration: Theme.animFast } }
                }

                // Unread badge for icon-only mode
                Rectangle {
                    visible: root.hasUnread && root.iconOnly
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: -2
                    anchors.rightMargin: -2
                    implicitWidth: Math.max(12, unreadBadgeText.implicitWidth + 4)
                    implicitHeight: 12
                    radius: 6
                    color: Theme.accent
                    border.color: Theme.bgCrust
                    border.width: 1

                    Text {
                        id: unreadBadgeText
                        anchors.centerIn: parent
                        text: root.unread > 9 ? "9+" : String(root.unread)
                        color: Theme.textDark
                        font.family: Theme.fontMono
                        font.pixelSize: 8
                        font.bold: true
                    }
                }
            }

            Text {
                visible: !root.iconOnly
                text: root.hasUnread ? I18n.plural("bar.barnotifications.new", root.unread) : "0"
                color: root.hasUnread ? Theme.accent : WallpaperPaletteService.barMutedTextColor
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.bold: true
                Layout.alignment: Qt.AlignVCenter
            }
        }

        MouseArea {
            id: bellMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (barWindow)
                    barWindow.togglePopup("notifications")
            }
        }

        ToolTip.visible: root.isVertical && bellMa.containsMouse && root.hasUnread
        ToolTip.delay: 450
        ToolTip.text: I18n.plural("bar.barnotifications.new", root.unread)
    }

    onBarWindowChanged: {
        if (barWindow)
            barWindow.notifAnchorItem = bellBtn
    }

    Component.onCompleted: {
        if (barWindow)
            barWindow.notifAnchorItem = bellBtn
    }
}
