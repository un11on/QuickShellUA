import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsSliderRow — спокійний горизонтальний рядок (44-48px) із компактним
// треком справа (172px, висота 4px, бігунок 12px) та моноширинним значенням (72px).
// ============================================================================
RowLayout {
    id: sr

    property string title: ""
    property string subtitle: ""
    property real from: 0
    property real to: 100
    property real value: 0
    property real step: 1
    property string unit: ""
    property var format: null
    property int trackWidth: 172

    signal moved(real nextValue)

    Layout.fillWidth: true
    Layout.minimumHeight: sr.subtitle.length > 0 ? 48 : 40
    spacing: Theme.spaceMd

    ColumnLayout {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        spacing: 2

        Text {
            Layout.fillWidth: true
            text: sr.title
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Theme.fontWeightMedium
            elide: Text.ElideRight
        }

        Text {
            visible: sr.subtitle.length > 0
            Layout.fillWidth: true
            text: sr.subtitle
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
            elide: Text.ElideRight
        }
    }

    SettingsSlider {
        Layout.alignment: Qt.AlignVCenter
        trackWidth: sr.trackWidth
        valueWidth: 72
        from: sr.from
        to: sr.to
        stepSize: sr.step
        value: sr.value
        valueText: sr.format
            ? String(sr.format(sr.value))
            : (String(Math.round(sr.value)) + (sr.unit ? (" " + sr.unit) : ""))
        onMoved: function(v) { sr.moved(v) }
    }
}
