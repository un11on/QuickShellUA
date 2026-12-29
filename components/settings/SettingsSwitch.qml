import QtQuick
import ".."

// ============================================================================
// SettingsSwitch — компактний спокійний перемикач 36x20 без візуального крику.
// ============================================================================
Rectangle {
    id: sw

    property bool checked: false
    property bool switchEnabled: true
    signal toggled(bool nextValue)

    readonly property int animMs: Theme.animEnabled ? 140 : 0

    implicitWidth: 36
    implicitHeight: 20
    width: 36
    height: 20
    radius: 10
    opacity: sw.switchEnabled ? 1.0 : 0.45

    color: sw.checked
        ? (swMa.containsMouse ? Theme.accentHover : Theme.accent)
        : (swMa.containsMouse
            ? Qt.rgba(Theme.bgSurfaceHover.r, Theme.bgSurfaceHover.g, Theme.bgSurfaceHover.b, 0.92)
            : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.92))
    border.width: 1
    border.color: sw.checked ? Theme.accent : Theme.softBorder

    Behavior on color { ColorAnimation { duration: sw.animMs } }
    Behavior on border.color { ColorAnimation { duration: sw.animMs } }

    Rectangle {
        x: sw.checked ? parent.width - width - 3 : 3
        anchors.verticalCenter: parent.verticalCenter
        width: 14
        height: 14
        radius: 7
        color: sw.checked ? Theme.contrastText(Theme.accent) : Theme.textSub
        Behavior on x { NumberAnimation { duration: sw.animMs; easing.type: Easing.OutCubic } }
    }

    MouseArea {
        id: swMa
        anchors.fill: parent
        enabled: sw.switchEnabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: sw.toggled(!sw.checked)
    }
}
