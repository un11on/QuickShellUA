import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsRow — канонічний рядок налаштувань (48px однорядковий, 60px із описом).
// Внутрішній padding: 12px 16px, опис 11px приглушеним тоном, 1px hairline
// розділювач знизу з leftMargin: 16. Hover — легкий зсув фону без стрибків.
// ============================================================================
Rectangle {
    id: rowRoot

    property string title: ""
    property string subtitle: ""
    property bool showDivider: false
    property bool interactive: false
    property bool rowEnabled: true
    default property alias control: controlSlot.data

    signal clicked()

    readonly property int animMs: Theme.animEnabled ? 140 : 0
    readonly property int baseMinHeight: rowRoot.subtitle.length > 0 ? 60 : 48

    Layout.fillWidth: true
    implicitHeight: Math.max(baseMinHeight, innerRow.implicitHeight + 24)
    Layout.preferredHeight: implicitHeight
    color: (rowRoot.interactive && rowMa.containsMouse && rowRoot.rowEnabled)
        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.045)
        : "transparent"
    opacity: rowRoot.rowEnabled ? 1.0 : 0.45

    Behavior on color { ColorAnimation { duration: rowRoot.animMs } }

    MouseArea {
        id: rowMa
        anchors.fill: parent
        enabled: rowRoot.interactive && rowRoot.rowEnabled
        hoverEnabled: rowRoot.interactive
        cursorShape: rowRoot.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: rowRoot.clicked()
    }

    RowLayout {
        id: innerRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Theme.spaceLg
        anchors.rightMargin: Theme.spaceLg
        spacing: Theme.spaceMd

        ColumnLayout {
            visible: rowRoot.title.length > 0 || rowRoot.subtitle.length > 0
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 2

            Text {
                visible: rowRoot.title.length > 0
                Layout.fillWidth: true
                text: rowRoot.title
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: 13
                font.weight: Theme.fontWeightMedium
                renderType: Theme.textRenderType
                elide: Text.ElideRight
            }

            Text {
                visible: rowRoot.subtitle.length > 0
                Layout.fillWidth: true
                text: rowRoot.subtitle
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: 11
                renderType: Theme.textRenderType
                wrapMode: Text.WordWrap
            }
        }

        RowLayout {
            id: controlSlot
            Layout.alignment: Qt.AlignVCenter
            spacing: Theme.spaceSm
        }
    }

    Rectangle {
        visible: rowRoot.showDivider
        anchors.left: parent.left
        anchors.leftMargin: Theme.spaceLg
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: Theme.hairline
        color: Theme.softBorder
        opacity: 0.7
    }
}
