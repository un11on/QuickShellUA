import QtQuick
import QtQuick.Controls
import "."

Rectangle {
    id: ibtn

    property string glyph: ""
    property string tip: ""
    property bool danger: false
    signal clicked()

    implicitWidth: 36
    implicitHeight: 36
    radius: 12
    color: ibMa.containsMouse
            ? (ibtn.danger
               ? Qt.rgba(Theme.cfgError.r, Theme.cfgError.g, Theme.cfgError.b, 0.16)
               : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12))
            : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.45)
    border.width: 1
    border.color: ibMa.containsMouse
            ? (ibtn.danger
               ? Qt.rgba(Theme.cfgError.r, Theme.cfgError.g, Theme.cfgError.b, 0.55)
               : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45))
            : Theme.softBorder
    opacity: ibtn.enabled ? 1 : 0.35

    Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
    Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }

    Text {
        anchors.centerIn: parent
        text: ibtn.glyph
        color: ibMa.containsMouse
                ? (ibtn.danger ? Theme.cfgError : Theme.accent)
                : Theme.textSub
        font.family: Theme.fontMono
        font.pixelSize: 15
    }

    MouseArea {
        id: ibMa
        anchors.fill: parent
        hoverEnabled: true
        enabled: ibtn.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: ibtn.clicked()
    }

    ToolTip.visible: ibMa.containsMouse && ibtn.tip !== ""
    ToolTip.delay: 500
    ToolTip.text: ibtn.tip
}
