import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsToggleRow — єдиний рядок перемикача для сторінок налаштувань.
// ============================================================================
RowLayout {
    id: tr

    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property bool checked: false
    property bool rowEnabled: true

    signal toggled(bool nextValue)

    readonly property int animMs: Theme.animEnabled ? 140 : 0

    Layout.fillWidth: true
    spacing: 10
    opacity: tr.rowEnabled ? 1.0 : 0.45

    Text {
        visible: tr.icon.length > 0
        Layout.preferredWidth: 18
        text: tr.icon
        color: tr.checked ? Theme.accent : Theme.textMuted
        font.family: Theme.fontMono
        font.pixelSize: 15
        horizontalAlignment: Text.AlignHCenter
        Layout.alignment: Qt.AlignVCenter
    }

    ColumnLayout {
        Layout.fillWidth: true
        spacing: 1

        Text {
            Layout.fillWidth: true
            text: tr.title
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        Text {
            visible: tr.subtitle.length > 0
            Layout.fillWidth: true
            text: tr.subtitle
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            wrapMode: Text.WordWrap
        }
    }

    Rectangle {
        Layout.alignment: Qt.AlignVCenter
        width: 38
        height: 22
        radius: 11
        color: tr.checked
            ? Theme.accent
            : Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.9)
        border.width: 1
        border.color: tr.checked ? Theme.accent : Theme.softBorder

        Behavior on color { ColorAnimation { duration: tr.animMs } }

        Rectangle {
            x: tr.checked ? parent.width - width - 3 : 3
            anchors.verticalCenter: parent.verticalCenter
            width: 16
            height: 16
            radius: 8
            color: tr.checked ? Theme.textDark : Theme.textSub
            Behavior on x { NumberAnimation { duration: tr.animMs; easing.type: Easing.OutCubic } }
        }

        MouseArea {
            anchors.fill: parent
            enabled: tr.rowEnabled
            cursorShape: Qt.PointingHandCursor
            onClicked: tr.toggled(!tr.checked)
        }
    }
}
