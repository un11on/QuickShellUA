import QtQuick
import QtQuick.Layouts
import ".."

// Компактна кнопка панелі в стилі Solar System.
//
// Це не окрема палітра: поверхня, рамки, підсвітка й анімації беруться з
// Theme/Config. Кнопка зберігає розмір і поведінку інших модулів TopBar,
// але додає спільні для Wi-Fi/Bluetooth стани:
//   • active    — відкрито відповідне popup-вікно (акцентна рамка + ореол);
//   • connected — є активне з'єднання (зелений тон + крапка-планета);
//   • enabledState — радіо/адаптер увімкнено (інакше іконка приглушена).
Item {
    id: root

    property int barHeight: 28
    property string icon: ""
    property string label: ""

    property bool showIcon: true
    property bool showLabel: false

    property bool active: false
    property bool connected: false
    property bool enabledState: true

    signal activated()

    readonly property int h: Math.max(20, barHeight)
    readonly property int labelMaxWidth: 132

    readonly property color tone: {
        if (!root.enabledState)
            return Theme.solarTextMuted
        if (root.connected)
            return Theme.solarConnected
        if (root.active)
            return Theme.accent
        return Theme.solarTextSub
    }

    implicitHeight: h
    implicitWidth: showLabel ? (contentRow.implicitWidth + 18) : h

    Behavior on implicitWidth {
        NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
    }

    // Ореол активного popup: м'яка акцентна підсвітка навколо pill-кнопки.
    Rectangle {
        anchors.fill: card
        anchors.margins: -2
        radius: width / 2
        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.08)
        border.width: 1
        border.color: Theme.solarBorderFocus
        opacity: root.active ? 1 : 0
        scale: root.active ? 1.0 : 0.92

        Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animFast
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
            }
        }
    }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: height / 2
        clip: true

        color: root.active
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
            : (root.connected
                ? Theme.solarGlowOn
                : (ma.containsMouse ? Theme.glassBgHover : "transparent"))

        border.width: 1
        border.color: root.active
            ? Theme.solarBorderFocus
            : (root.connected
                ? Qt.rgba(Theme.solarConnected.r, Theme.solarConnected.g,
                          Theme.solarConnected.b, 0.55)
                : (ma.containsMouse ? Theme.solarBorderHi : "transparent"))

        scale: ma.pressed ? 0.92 : (ma.containsMouse ? 1.06 : 1.0)

        Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.animFast
                easing.type: Theme.animUseSpring ? Theme.easingSpring : Theme.easingStandard
            }
        }

        RowLayout {
            id: contentRow
            anchors.centerIn: parent
            spacing: 5

            Text {
                visible: root.showIcon
                text: root.icon
                color: root.tone
                font.family: Theme.fontMono
                font.pixelSize: Math.max(12, Math.round(root.h * 0.53))
                Layout.alignment: Qt.AlignVCenter
                Behavior on color { ColorAnimation { duration: Theme.animFast } }
            }

            Text {
                visible: root.showLabel
                text: root.label
                color: root.active ? Theme.solarText
                    : (root.connected ? Theme.solarConnected : Theme.solarTextSub)
                font.family: Theme.fontMono
                font.pixelSize: 11
                font.bold: true
                elide: Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: Math.min(implicitWidth, root.labelMaxWidth)
                Behavior on color { ColorAnimation { duration: Theme.animFast } }
            }
        }
    }

    // Крапка-планета: зелена — є з'єднання, порожня бурштинова — радіо
    // увімкнено, але з'єднання немає. При вимкненому адаптері не показується.
    Rectangle {
        visible: root.enabledState
        width: 6
        height: 6
        radius: 3
        anchors.top: card.top
        anchors.right: card.right
        anchors.topMargin: 2
        anchors.rightMargin: 3

        color: root.connected ? Theme.solarConnected : "transparent"
        border.width: 1
        border.color: root.connected ? Theme.solarBg : Theme.solarWarning
        opacity: root.connected ? 1 : 0.9

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
    }

    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }
}
