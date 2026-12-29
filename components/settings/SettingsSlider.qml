import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsSlider — спокійний компактний слайдер: трек 172px (4px), бігунок 12px,
// значення справа у моноширинному шрифті фіксованою шириною 72px без обрізки.
// ============================================================================
RowLayout {
    id: sl

    property real from: 0
    property real to: 100
    property real value: 0
    property real stepSize: 0
    property string valueText: ""
    property int trackWidth: 172
    property int valueWidth: 72
    property bool sliderEnabled: true

    signal moved(real nextValue)

    implicitWidth: sl.trackWidth + (sl.valueText.length > 0 ? (sl.valueWidth + spacing) : 0)
    implicitHeight: 24
    spacing: Theme.spaceSm
    opacity: sl.sliderEnabled ? 1.0 : 0.45

    onValueChanged: {
        if (!ctrl.pressed && ctrl.value !== sl.value)
            ctrl.value = sl.value
    }

    Slider {
        id: ctrl
        Layout.preferredWidth: sl.trackWidth
        Layout.maximumWidth: 200
        Layout.preferredHeight: 22
        enabled: sl.sliderEnabled
        from: sl.from
        to: sl.to
        stepSize: sl.stepSize
        value: sl.value
        onMoved: sl.moved(ctrl.value)

        background: Rectangle {
            x: ctrl.leftPadding
            y: ctrl.topPadding + ctrl.availableHeight / 2 - height / 2
            width: ctrl.availableWidth
            height: 4
            radius: 2
            color: Theme.bgSurface

            Rectangle {
                width: ctrl.visualPosition * parent.width
                height: parent.height
                radius: 2
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.85)
            }
        }

        handle: Rectangle {
            x: ctrl.leftPadding + ctrl.visualPosition * (ctrl.availableWidth - width)
            y: ctrl.topPadding + ctrl.availableHeight / 2 - height / 2
            implicitWidth: 12
            implicitHeight: 12
            radius: 6
            color: ctrl.pressed ? Theme.accentHover : Theme.text
            border.color: Theme.accent
            border.width: 1.5
        }
    }

    Text {
        visible: sl.valueText.length > 0
        Layout.preferredWidth: sl.valueWidth
        Layout.alignment: Qt.AlignVCenter
        horizontalAlignment: Text.AlignRight
        text: sl.valueText
        color: Theme.textSub
        font.family: Theme.fontMono
        font.pixelSize: 11
        elide: Text.ElideRight
    }
}
