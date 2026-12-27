import QtQuick
import QtQuick.Layouts
import ".."

Rectangle {
    id: root

    property string title: ""
    property string valueText: "—"
    property string subtitle: ""
    property color accent: Theme.accent
    property real fraction: -1
    property bool available: true

    implicitHeight: 102
    radius: Theme.radiusLg
    color: Theme.glassCard
    border.color: Qt.rgba(Theme.border.r, Theme.border.g, Theme.border.b, 0.25)
    border.width: 1

    // Деликатный верхний блик для ощущения объёма
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: root.radius
        anchors.rightMargin: root.radius
        height: 1
        color: Qt.rgba(1, 1, 1, Theme.isLightTheme ? 0.35 : 0.07)
    }

    // Мягкий акцентный индикатор слева
    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: 6
        anchors.top: parent.top
        anchors.topMargin: 14
        width: 3
        height: 20
        radius: 2
        color: root.accent
        opacity: root.available ? 0.9 : 0.3
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 18
        anchors.rightMargin: 14
        anchors.topMargin: 10
        anchors.bottomMargin: 12
        spacing: 2

        Text {
            Layout.fillWidth: true
            text: root.title
            color: Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }

        Text {
            Layout.fillWidth: true
            text: root.valueText
            color: root.available ? Theme.text : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 22
            font.weight: Font.Bold
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        Text {
            Layout.fillWidth: true
            text: root.subtitle
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
            elide: Text.ElideRight
            maximumLineCount: 1
            visible: text.length > 0
        }

        Item { Layout.fillHeight: true }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 5
            radius: 3
            color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
            visible: root.fraction >= 0

            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, root.fraction))
                height: parent.height
                radius: parent.radius
                color: root.accent
                visible: root.fraction >= 0
                Behavior on width { NumberAnimation { duration: Theme.animNormal; easing.type: Theme.easingStandard } }
            }
        }
    }
}
