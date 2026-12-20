import QtQuick
import "."

// Тонкий скраббер колекції для Wallpaper Studio.
// Клік або перетягування ручки миттєво переміщує карусель у вибрану позицію;
// під час перетягування показує бульбашку з цільовим індексом.
Item {
    id: rail

    property int count: 0
    property int currentIndex: 0
    property color accentColor
    property color accentSecondary
    property color trackColor
    property color textColor
    property color bubbleColor
    property color borderColor
    property string fontFamily: ""

    signal scrubbed(int targetIndex)

    readonly property bool active: enabled && count > 1
    readonly property real trackInset: 12
    readonly property real trackX: trackInset
    readonly property real trackWidth: Math.max(1, width - trackInset * 2)
    readonly property real railY: height - 7
    readonly property real currentRatio: active && count > 1
            ? Math.max(0, Math.min(1, currentIndex / (count - 1)))
            : 0

    property bool dragging: false
    property bool hovered: false
    property int dragIndex: 0
    property int hoverIndex: 0

    readonly property real shownRatio: dragging && count > 1
            ? Math.max(0, Math.min(1, dragIndex / (count - 1)))
            : currentRatio
    readonly property real knobX: trackX + shownRatio * trackWidth
    readonly property int bubbleIndex: dragging
            ? dragIndex
            : (hovered && active ? hoverIndex : currentIndex)

    function indexAt(x) {
        if (count <= 1)
            return 0
        var r = Math.max(0, Math.min(1, (x - trackX) / trackWidth))
        return Math.round(r * (count - 1))
    }

    Rectangle {
        x: rail.trackX
        y: rail.railY - 2
        width: rail.trackWidth
        height: 4
        radius: 2
        color: rail.trackColor
    }

    Rectangle {
        x: rail.trackX
        y: rail.railY - 2
        width: Math.max(0, rail.knobX - rail.trackX)
        height: 4
        radius: 2
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: rail.accentSecondary }
            GradientStop { position: 1.0; color: rail.accentColor }
        }
    }

    // Ледь помітні мітки чвертей — допомагають орієнтуватися у великій колекції.
    Repeater {
        model: 3
        Rectangle {
            x: rail.trackX + rail.trackWidth * ((index + 1) / 4) - 1
            y: rail.railY - 1
            width: 2
            height: 2
            radius: 1
            color: rail.trackColor
            opacity: 0.9
        }
    }

    Item {
        id: knob
        width: 22
        height: 22
        x: Math.max(rail.trackX - 11,
                    Math.min(rail.trackX + rail.trackWidth - 11, rail.knobX - 11))
        y: rail.railY - 11

        Rectangle {
            anchors.centerIn: parent
            width: 20
            height: 20
            radius: 10
            color: rail.accentColor
            opacity: rail.dragging ? 0.30 : (rail.hovered && rail.active ? 0.22 : 0.14)
            scale: rail.dragging ? 1.25 : (rail.hovered && rail.active ? 1.1 : 1.0)

            Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
            Behavior on scale {
                NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 9
            height: 9
            radius: 5
            color: rail.accentColor
            border.width: 1.5
            border.color: rail.textColor
            opacity: rail.active ? 1 : 0.4
        }
    }

    Rectangle {
        visible: opacity > 0.01
        opacity: rail.hovered || rail.dragging ? 1 : 0

        width: bubbleText.implicitWidth + 18
        height: 22
        radius: 11
        color: rail.bubbleColor
        border.width: 1
        border.color: rail.borderColor
        x: Math.max(rail.trackX,
                    Math.min(rail.trackX + rail.trackWidth - width, rail.knobX - width / 2))
        y: 0

        Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

        Text {
            id: bubbleText
            anchors.centerIn: parent
            text: (rail.bubbleIndex + 1) + " / " + rail.count
            color: rail.textColor
            font.family: rail.fontFamily
            font.pixelSize: 9
            font.bold: true
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: rail.active
        acceptedButtons: Qt.LeftButton
        cursorShape: rail.active ? Qt.PointingHandCursor : Qt.ArrowCursor
        preventStealing: true

        onEntered: {
            rail.hovered = true
            // Сигнал entered() не передає подію; позицію оновить onPositionChanged.
            rail.hoverIndex = Math.max(0, Math.min(rail.count - 1, rail.currentIndex))
        }
        onExited: {
            if (!rail.dragging)
                rail.hovered = false
        }
        onPressed: function(mouse) {
            rail.dragging = true
            rail.dragIndex = rail.indexAt(mouse.x)
            rail.hoverIndex = rail.dragIndex
        }
        onPositionChanged: function(mouse) {
            rail.hovered = true
            rail.hoverIndex = rail.indexAt(mouse.x)
            if (rail.dragging && pressed)
                rail.dragIndex = rail.indexAt(mouse.x)
        }
        onReleased: function(mouse) {
            if (!rail.dragging)
                return
            rail.dragIndex = rail.indexAt(mouse.x)
            rail.dragging = false
            rail.scrubbed(rail.dragIndex)
        }
        onCanceled: rail.dragging = false
    }
}
