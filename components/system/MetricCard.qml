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

    implicitHeight: 84
    radius: Theme.radiusMd
    color: Theme.glassCard
    border.color: Theme.glassBorder
    border.width: 1

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.topMargin: 10
        anchors.bottomMargin: 10
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                implicitWidth: 6
                implicitHeight: 6
                radius: 3
                color: root.accent
                opacity: root.available ? 1 : 0.35
            }
            Text {
                Layout.fillWidth: true
                text: root.title
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 9
                font.bold: true
                font.letterSpacing: 0.8
                elide: Text.ElideRight
            }
        }

        Text {
            Layout.fillWidth: true
            text: root.valueText
            color: root.available ? Theme.text : Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 19
            font.bold: true
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        Text {
            Layout.fillWidth: true
            text: root.subtitle
            color: Theme.textSub
            font.pixelSize: 10
            elide: Text.ElideRight
            maximumLineCount: 1
            visible: text.length > 0
        }

        Item { Layout.fillHeight: true }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 4
            radius: 2
            color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
            visible: root.fraction >= 0

            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, root.fraction))
                height: parent.height
                radius: parent.radius
                color: root.accent
                visible: root.fraction >= 0
            }
        }
    }
}
