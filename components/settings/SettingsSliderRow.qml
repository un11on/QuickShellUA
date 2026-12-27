import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsSliderRow — єдиний компактний слайдер із pill-бейджем значення.
// ============================================================================
ColumnLayout {
    id: sr

    property string title: ""
    property string subtitle: ""
    property real from: 0
    property real to: 100
    property real value: 0
    property real step: 1
    property string unit: ""
    property var format: null

    signal moved(real nextValue)

    Layout.fillWidth: true
    spacing: 5

    onValueChanged: Qt.callLater(function() { sCtrl.value = sr.value })

    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1

            Text {
                Layout.fillWidth: true
                text: sr.title
                color: Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.Medium
                elide: Text.ElideRight
            }

            Text {
                visible: sr.subtitle.length > 0
                Layout.fillWidth: true
                text: sr.subtitle
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }

        Rectangle {
            height: 20
            width: Math.max(42, valLbl.implicitWidth + 14)
            radius: 10
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)

            Text {
                id: valLbl
                anchors.centerIn: parent
                text: sr.format
                    ? String(sr.format(sr.value))
                    : (String(Math.round(sr.value)) + (sr.unit ? (" " + sr.unit) : ""))
                color: Theme.accent
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }
        }
    }

    Slider {
        id: sCtrl
        Layout.fillWidth: true
        Layout.preferredHeight: 20
        from: sr.from
        to: sr.to
        stepSize: sr.step
        value: sr.value
        onMoved: sr.moved(sCtrl.value)

        background: Rectangle {
            x: sCtrl.leftPadding
            y: sCtrl.topPadding + sCtrl.availableHeight / 2 - height / 2
            width: sCtrl.availableWidth
            height: 5
            radius: 3
            color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.9)

            Rectangle {
                width: sCtrl.visualPosition * parent.width
                height: parent.height
                radius: 3
                color: Theme.accent
            }
        }
        handle: Rectangle {
            x: sCtrl.leftPadding + sCtrl.visualPosition * (sCtrl.availableWidth - width)
            y: sCtrl.topPadding + sCtrl.availableHeight / 2 - height / 2
            implicitWidth: 14
            implicitHeight: 14
            radius: 7
            color: sCtrl.pressed ? Theme.accentHover : Theme.text
            border.color: Theme.accent
            border.width: 2
        }
    }
}
