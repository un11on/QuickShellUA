import QtQuick
import QtQuick.Layouts
import ".."

Item {
    id: page
    anchors.fill: parent

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(460, Math.max(280, page.width - 64))
        height: Math.min(300, Math.max(220, page.height - 80))
        radius: Theme.radiusLg
        color: Theme.glassCard
        border.color: Theme.glassBorder
        border.width: 1

        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width - 56
            spacing: 14

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: 68
                implicitHeight: 68
                radius: width / 2
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "󰸉"
                    color: Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 30
                }
            }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "Шпалери"
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.bold: true
            }

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: badge.implicitWidth + 22
                implicitHeight: 28
                radius: height / 2
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.28)
                border.width: 1

                RowLayout {
                    id: badge
                    anchors.centerIn: parent
                    spacing: 6

                    Text {
                        text: "󰒭"
                        color: Theme.accent
                        font.family: Theme.fontMono
                        font.pixelSize: 13
                    }

                    Text {
                        text: "У розробці"
                        color: Theme.accent
                        font.pixelSize: 12
                        font.bold: true
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: "Розділ «Шпалери» тимчасово недоступний. Функціональність з’явиться у наступних оновленнях."
                color: Theme.textSub
                font.pixelSize: 12
                lineHeight: 1.15
                wrapMode: Text.WordWrap
            }
        }
    }
}
