import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsCard — плоска легка секція налаштувань (без «картки в картці»).
// Опційний спокійний eyebrow-заголовок зверху та єдина тонка 1px рамка.
// ============================================================================
ColumnLayout {
    id: cardWrap

    property string title: ""
    property string hint: ""
    property int cardPadding: 12
    property int contentSpacing: 10
    default property alias content: bodyCol.data

    Layout.fillWidth: true
    spacing: 6

    RowLayout {
        visible: cardWrap.title.length > 0 || cardWrap.hint.length > 0
        Layout.fillWidth: true
        Layout.leftMargin: 2
        Layout.rightMargin: 2
        spacing: 8

        Text {
            visible: cardWrap.title.length > 0
            text: cardWrap.title
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: 11
            font.weight: Font.Medium
        }

        Item { Layout.fillWidth: true }

        Text {
            visible: cardWrap.hint.length > 0
            text: cardWrap.hint
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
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
