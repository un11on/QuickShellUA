import QtQuick
import QtQuick.Layouts
import ".."

// ============================================================================
// SettingsSegmentedRow — єдиний рядок із сегментним перемикачем справа.
// ============================================================================
RowLayout {
    id: segRow

    property string title: ""
    property string subtitle: ""
    property var options: [] // [{ key, label, icon }]
    property string currentValue: ""

    signal selected(string key)

    readonly property int animMs: Theme.animEnabled ? 140 : 0

    Layout.fillWidth: true
    spacing: 12

    ColumnLayout {
        Layout.fillWidth: true
        spacing: 1

        Text {
            Layout.fillWidth: true
            text: segRow.title
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: 12
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        Text {
            visible: segRow.subtitle.length > 0
            Layout.fillWidth: true
            text: segRow.subtitle
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: 10
            elide: Text.ElideRight
        }
    }

    Rectangle {
        Layout.alignment: Qt.AlignVCenter
        height: 30
        width: pillRow.implicitWidth + 6
        radius: Theme.radiusSm
        color: Qt.rgba(Theme.bgSurface.r, Theme.bgSurface.g, Theme.bgSurface.b, 0.58)
        border.width: 1
        border.color: Theme.softBorder

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 2

            Repeater {
                model: segRow.options

                delegate: Rectangle {
                    id: optBtn
                    required property var modelData
                    readonly property bool active: segRow.currentValue === String(modelData.key)

                    height: 24
                    width: optInner.implicitWidth + 14
                    radius: 5
                    color: active
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20)
                        : (optMa.containsMouse ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")
                    border.width: active ? 1 : 0
                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55)

                    Behavior on color { ColorAnimation { duration: segRow.animMs } }

                    Row {
                        id: optInner
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            visible: optBtn.modelData.icon !== undefined && String(optBtn.modelData.icon).length > 0
                            text: optBtn.modelData.icon ? String(optBtn.modelData.icon) : ""
                            color: optBtn.active ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 12
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Text {
                            text: String(optBtn.modelData.label || optBtn.modelData.key)
                            color: optBtn.active ? Theme.text : Theme.textSub
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: optBtn.active ? Font.DemiBold : Font.Normal
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    MouseArea {
                        id: optMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: segRow.selected(String(optBtn.modelData.key))
                    }
                }
            }
        }
    }
}
