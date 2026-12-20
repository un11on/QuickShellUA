import QtQuick
import QtQuick.Controls
import "."

Rectangle {
    id: sf

    property alias text: sfInput.text
    readonly property bool editing: sfInput.activeFocus
    signal textEdited(string value)
    signal focusReturnRequested()
    signal closeRequested()

    function focusText(prefix) {
        if (sfInput.text !== prefix)
            sfInput.text = prefix
        sfInput.forceActiveFocus()
        sfInput.cursorPosition = sfInput.text.length
    }
    function clearText() {
        if (sfInput.text !== "")
            sfInput.text = ""
    }

    implicitWidth: 210
    implicitHeight: 36
    radius: 12
    color: sfInput.activeFocus
            ? Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.9)
            : sfInput.hovered
              ? Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.7)
              : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.45)
    border.width: sfInput.activeFocus ? 1.5 : 1
    border.color: sfInput.activeFocus ? Theme.glassBorderFocus
                : sfInput.hovered ? Theme.glassBorderHover
                : Theme.softBorder

    Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
    Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }

    TextField {
        id: sfInput
        anchors.fill: parent
        anchors.leftMargin: 13
        anchors.rightMargin: 30
        verticalAlignment: TextInput.AlignVCenter
        background: Item {}
        color: Theme.text
        placeholderTextColor: Theme.textMuted
        selectionColor: Theme.accent
        selectedTextColor: Theme.textDark
        font.family: Theme.fontMono
        font.pixelSize: 11
        selectByMouse: true
        placeholderText: I18n.t("studiosearchfield.search_by_name")

        onTextChanged: sf.textEdited(sfInput.text)
        onAccepted: sf.focusReturnRequested()
        Keys.onDownPressed: function(event) {
            sf.focusReturnRequested()
            event.accepted = true
        }
        Keys.onEscapePressed: function(event) {
            sf.closeRequested()
            event.accepted = true
        }
    }

    Text {
        visible: sfInput.text !== ""
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: "✕"
        color: clearMa.containsMouse ? Theme.accent : Theme.textMuted
        font.family: Theme.fontMono
        font.pixelSize: 10

        MouseArea {
            id: clearMa
            anchors.fill: parent
            anchors.margins: -6
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                sfInput.text = ""
                sfInput.forceActiveFocus()
            }
        }
    }
}
