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
    Layout.minimumHeight: tr.subtitle.length > 0 ? 48 : 38
    spacing: 10
    opacity: tr.rowEnabled ? 1.0 : 0.45

    Text {
        visible: tr.icon.length > 0
        Layout.preferredWidth: 18
        text: tr.icon
        color: tr.checked ? Theme.accent : Theme.textMuted
        font.family: Theme.fontMono
        font.pixelSize: 14
        horizontalAlignment: Text.AlignHCenter
        Layout.alignment: Qt.AlignVCenter
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        spacing: 2

        Text {
            Layout.fillWidth: true
            text: tr.title
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Theme.fontWeightMedium
            elide: Text.ElideRight
        }

        Text {
            visible: tr.subtitle.length > 0
            Layout.fillWidth: true
            text: tr.subtitle
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
            wrapMode: Text.WordWrap
        }
    }

    SettingsSwitch {
        Layout.alignment: Qt.AlignVCenter
        checked: tr.checked
        switchEnabled: tr.rowEnabled
        onToggled: function(v) { tr.toggled(v) }
    }
}
