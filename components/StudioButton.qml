import QtQuick
import "."

Rectangle {
    id: sbtn

    property string label: ""
    property string glyph: ""
    property bool primary: false
    signal clicked()

    implicitWidth: sbtnRow.implicitWidth + 32
    implicitHeight: 38
    radius: 12
    color: sbtn.primary
            ? (sbtnMa.containsMouse ? Theme.accentHover : Theme.accent)
            : (sbtnMa.containsMouse
               ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
               : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.5))
    border.width: 1
    border.color: sbtn.primary
            ? Theme.accentHover
            : (sbtnMa.containsMouse
               ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)
               : Theme.softBorder)
    opacity: sbtn.enabled ? 1 : 0.4

    Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
    Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }

    Row {
        id: sbtnRow
        anchors.centerIn: parent
        spacing: 8

        Text {
            visible: sbtn.glyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: sbtn.glyph
            color: sbtn.primary ? Theme.textDark : Theme.accent
            font.family: Theme.fontMono
            font.pixelSize: 13
        }
        Text {
            visible: sbtn.label !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: sbtn.label
            color: sbtn.primary ? Theme.textDark : Theme.text
            font.family: Theme.fontMono
            font.pixelSize: 10
            font.bold: sbtn.primary
        }
    }

    MouseArea {
        id: sbtnMa
        anchors.fill: parent
        hoverEnabled: true
        enabled: sbtn.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: sbtn.clicked()
    }
}
