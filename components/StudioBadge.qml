import QtQuick
import "."

Rectangle {
    id: badge

    property string text: ""
    property color tone: Theme.textSub

    implicitWidth: badgeText.implicitWidth + 18
    implicitHeight: 22
    radius: 11
    color: Qt.rgba(badge.tone.r, badge.tone.g, badge.tone.b, 0.09)
    border.width: 1
    border.color: Qt.rgba(badge.tone.r, badge.tone.g, badge.tone.b, 0.28)

    Text {
        id: badgeText
        anchors.centerIn: parent
        text: badge.text
        color: badge.tone
        font.family: Theme.fontMono
        font.pixelSize: 9
        font.bold: true
        font.letterSpacing: 0.4
    }
}
