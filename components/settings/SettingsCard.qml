import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsCard — контейнер однієї глибини (Libadwaita-стиль).
// Заголовок групи: 13px SemiBold над карткою (bottomMargin: 8).
// Зовнішній контейнер: radius 12, 1px softBorder, без вкладених рамок.
// У режимі listMode: true всередині розміщуються SettingsRow з 1px делителями.
// ============================================================================
ColumnLayout {
    id: cardWrap

    property string title: ""
    property string hint: ""
    property bool listMode: false
    property int cardPadding: listMode ? 0 : Theme.spaceLg
    property int contentSpacing: listMode ? 0 : Theme.spaceMd
    default property alias content: bodyCol.data

    Layout.fillWidth: true
    spacing: Theme.spaceSm

    RowLayout {
        visible: cardWrap.title.length > 0 || cardWrap.hint.length > 0
        Layout.fillWidth: true
        Layout.leftMargin: 2
        Layout.rightMargin: 2
        spacing: Theme.spaceSm

        Text {
            visible: cardWrap.title.length > 0
            text: cardWrap.title
            color: Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }

        Item { Layout.fillWidth: true }

        Text {
            visible: cardWrap.hint.length > 0
            text: cardWrap.hint
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 11
            elide: Text.ElideRight
        }
    }

    Rectangle {
        id: cardBox
        Layout.fillWidth: true
        implicitHeight: bodyCol.implicitHeight + cardWrap.cardPadding * 2
        Layout.preferredHeight: implicitHeight
        radius: Theme.radiusMd
        color: Theme.glassCard
        border.width: 1
        border.color: Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.85)
        clip: true

        ColumnLayout {
            id: bodyCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: cardWrap.cardPadding
            spacing: cardWrap.contentSpacing
        }
    }
}
