import QtQuick
import QtQuick.Layouts
import "."

// Рядок пристрою виводу/вводу. Компонент не знає про PipeWire: усі дані
// передаються з AudioControlPopup, тому його можна використовувати повторно.
Item {
    id: root

    property string title: ""
    property string subtitle: ""
    property string icon: "󰕾"
    property bool active: false
    property bool muted: false
    property real volume: 0
    property bool showVolume: true

    signal activated()

    implicitHeight: 50
    height: implicitHeight

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusMd
        color: root.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                      0.14 * Theme.glassOpacity)
            : (rowHover.hovered ? Theme.glassCardHover : Theme.glassCard)
        border.color: root.active
            ? Theme.glassBorderFocus
            : (rowHover.hovered ? Theme.glassBorderHover : Theme.glassBorder)
        border.width: 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        spacing: 8

        Rectangle {
            implicitWidth: 30
            implicitHeight: 30
            radius: 9
            color: root.active
                ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                          0.18 * Theme.glassOpacity)
                : Theme.glassPopup
            border.color: root.active ? Theme.glassBorderFocus : Theme.glassBorder
            border.width: 1

            Text {
                anchors.centerIn: parent
                text: root.icon
                color: root.muted ? Theme.accentRed
                    : (root.active ? Theme.accent : Theme.textSub)
                font.family: Theme.fontMono
                font.pixelSize: 14
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 1

            Text {
                Layout.fillWidth: true
                text: root.title
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 11
                font.bold: true
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                text: root.subtitle
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 9
                elide: Text.ElideRight
            }
        }

        Text {
            visible: root.showVolume
            text: root.muted ? I18n.t("audiocontrolpopup.muted") : Math.round(root.volume * 100) + "%"
            color: root.muted ? Theme.accentRed : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 10
            font.bold: true
        }

        Rectangle {
            visible: root.active
            implicitWidth: 6
            implicitHeight: 6
            radius: 3
            color: Theme.accent
        }
    }

    HoverHandler {
        id: rowHover
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }
}
