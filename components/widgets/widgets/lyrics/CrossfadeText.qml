import QtQuick
import "../../.."

// Плавна зміна одного рядка тексту: новий рядок проявляється поверх
// попереднього. Використовується в Minimal / Immersive / Wave / Big Type.
Item {
    id: root

    property string text: ""
    property color color: Theme.text
    property string fontFamily: Theme.fontUi
    property int pixelSize: 16
    property int fontWeight: Font.Normal
    property bool italic: false
    property int horizontalAlignment: Text.AlignHCenter
    property int wrapMode: Text.WordWrap
    property real lineHeight: 1.15
    property color outlineColor: "transparent"
    property int duration: 220
    property bool animateChanges: true

    property string _frontText: ""
    property string _backText: ""
    property bool _ready: false

    implicitWidth: Math.max(front.implicitWidth, back.implicitWidth)
    implicitHeight: front.implicitHeight

    function handleTextChange() {
        if (!root._ready)
            return
        if (root.text === root._frontText)
            return
        if (!root.animateChanges || root.duration <= 0 || root._frontText.length === 0) {
            fadeAnim.stop()
            root._frontText = root.text
            root._backText = ""
            front.opacity = 1
            back.opacity = 0
            return
        }
        root._backText = root._frontText
        root._frontText = root.text
        front.opacity = 0
        back.opacity = 1
        fadeAnim.restart()
    }

    onTextChanged: root.handleTextChange()
    Component.onCompleted: {
        root._frontText = root.text
        root._ready = true
    }

    ParallelAnimation {
        id: fadeAnim
        NumberAnimation {
            target: front
            property: "opacity"
            from: 0
            to: 1
            duration: root.duration
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: back
            property: "opacity"
            from: 1
            to: 0
            duration: root.duration
            easing.type: Easing.OutCubic
        }
    }

    Text {
        id: back
        width: root.width
        y: 0
        text: root._backText
        color: root.color
        font.family: root.fontFamily
        font.pixelSize: Math.max(1, root.pixelSize)
        font.weight: root.fontWeight
        font.italic: root.italic
        horizontalAlignment: root.horizontalAlignment
        verticalAlignment: Text.AlignVCenter
        wrapMode: root.wrapMode
        lineHeight: root.lineHeight
        textFormat: Text.PlainText
        style: root.outlineColor.a > 0 ? Text.Outline : Text.Normal
        styleColor: root.outlineColor
        opacity: 0
        visible: opacity > 0
    }

    Text {
        id: front
        width: root.width
        y: 0
        text: root._frontText
        color: root.color
        font.family: root.fontFamily
        font.pixelSize: Math.max(1, root.pixelSize)
        font.weight: root.fontWeight
        font.italic: root.italic
        horizontalAlignment: root.horizontalAlignment
        verticalAlignment: Text.AlignVCenter
        wrapMode: root.wrapMode
        lineHeight: root.lineHeight
        textFormat: Text.PlainText
        style: root.outlineColor.a > 0 ? Text.Outline : Text.Normal
        styleColor: root.outlineColor
        opacity: 1
    }
}
