import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsPageHeader — єдина легка шапка сторінок налаштувань QuickShellUA.
// Великий заголовок, 1-рядковий приглушений підзаголовок і опційна тиха
// ghost-кнопка дії справа (наприклад, «Скинути»).
// ============================================================================
RowLayout {
    id: hdr

    property string title: ""
    property string subtitle: ""
    property string actionText: ""
    property string actionIcon: ""
    property bool actionDanger: false
    property bool actionEnabled: true

    signal actionClicked()

    readonly property int animMs: Theme.animEnabled ? 140 : 0

    Layout.fillWidth: true
    spacing: 12

    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 2

        Text {
            Layout.fillWidth: true
            text: hdr.title
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 20
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }

        Text {
            visible: hdr.subtitle.length > 0
            Layout.fillWidth: true
            text: hdr.subtitle
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
            elide: Text.ElideRight
        }
    }

    Rectangle {
        visible: hdr.actionText.length > 0
        Layout.alignment: Qt.AlignVCenter
        Layout.preferredHeight: 30
        Layout.preferredWidth: Math.ceil(actRow.implicitWidth) + 20
        Layout.minimumWidth: Math.ceil(actRow.implicitWidth) + 20
        implicitHeight: 30
        implicitWidth: Math.ceil(actRow.implicitWidth) + 20
        radius: Theme.radiusSm
        opacity: hdr.actionEnabled ? 1.0 : 0.45
        color: actMa.containsMouse && hdr.actionEnabled
            ? (hdr.actionDanger
                ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.14)
                : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08))
            : "transparent"
        border.width: 1
        border.color: actMa.containsMouse && hdr.actionEnabled
            ? (hdr.actionDanger ? Theme.accentRed : Theme.glassBorderHover)
            : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.75)

        Behavior on color { ColorAnimation { duration: hdr.animMs } }
        Behavior on border.color { ColorAnimation { duration: hdr.animMs } }

        Row {
            id: actRow
            anchors.centerIn: parent
            spacing: 6

            Text {
                visible: hdr.actionIcon.length > 0
                text: hdr.actionIcon
                color: actMa.containsMouse && hdr.actionDanger ? Theme.accentRed : Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: 14
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: hdr.actionText
                color: actMa.containsMouse && hdr.actionDanger ? Theme.accentRed : Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: 11
                font.weight: Font.Medium
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        MouseArea {
            id: actMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: hdr.actionEnabled
            cursorShape: Qt.PointingHandCursor
            onClicked: hdr.actionClicked()
        }
    }
}
