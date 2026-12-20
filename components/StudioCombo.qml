import QtQuick
import QtQuick.Controls
import "."

ComboBox {
    id: combo

    implicitHeight: 36
    leftPadding: 12
    rightPadding: 30
    hoverEnabled: true

    contentItem: Text {
        leftPadding: 0
        rightPadding: 0
        text: combo.displayText
        color: Theme.text
        font.family: Theme.fontMono
        font.pixelSize: 10
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    indicator: Text {
        x: combo.width - width - 11
        anchors.verticalCenter: parent.verticalCenter
        text: "󰅀"
        color: combo.popup.visible || combo.hovered ? Theme.accent : Theme.textMuted
        font.family: Theme.fontMono
        font.pixelSize: 12
        rotation: combo.popup.visible ? 180 : 0
        Behavior on rotation { NumberAnimation { duration: Math.max(1, Theme.animFast) } }
        Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
    }

    background: Rectangle {
        radius: 12
        color: combo.popup.visible || combo.down
                ? Theme.mixColor(Theme.cfgSurface, Theme.accent, 0.10)
                : combo.hovered
                  ? Theme.mixColor(Theme.cfgSurface, Theme.text, 0.06)
                  : Qt.rgba(Theme.cfgSurface.r, Theme.cfgSurface.g, Theme.cfgSurface.b, 0.55)
        border.width: combo.activeFocus || combo.popup.visible ? 1.5 : 1
        border.color: combo.activeFocus || combo.popup.visible ? Theme.glassBorderFocus
                    : combo.hovered ? Theme.glassBorderHover
                    : Theme.softBorder
        Behavior on color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
        Behavior on border.color { ColorAnimation { duration: Math.max(1, Theme.animFast) } }
    }

    delegate: ItemDelegate {
        id: option
        width: combo.popup.width - 8
        implicitHeight: 32
        highlighted: combo.highlightedIndex === index

        contentItem: Text {
            text: modelData
            color: option.highlighted ? Theme.accent : Theme.textSub
            font.family: Theme.fontMono
            font.pixelSize: 10
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
        background: Rectangle {
            radius: 8
            color: option.highlighted
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                    : "transparent"
        }
    }

    popup: Popup {
        y: combo.height + 6
        width: combo.width
        implicitHeight: Math.min(260, contentItem.implicitHeight + 8)
        padding: 4

        contentItem: ListView {
            clip: true
            implicitHeight: contentHeight
            model: combo.delegateModel
            currentIndex: combo.highlightedIndex
            boundsBehavior: Flickable.StopAtBounds
            ScrollIndicator.vertical: ScrollIndicator {}
        }
        background: Rectangle {
            radius: 12
            color: Theme.mixColor(Theme.cfgBg, Theme.cfgSurface, 0.55)
            border.width: 1
            border.color: Theme.glassBorderHover
        }
    }
}
