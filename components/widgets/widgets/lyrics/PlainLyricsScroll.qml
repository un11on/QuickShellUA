import QtQuick
import "../../.."

// Звичайний (несинхронізований) текст: повний текст із ручною прокруткою,
// опційною автоматичною прокруткою за прогресом треку та поверненням до
// автоматичного режиму після ручного прокручування.
Item {
    id: root

    property var host: null
    property real fontPixelSize: 16
    property color textColor: host ? host.textColor : Theme.text
    property real lineHeight: 1.4

    property bool manualHold: false
    property bool programmatic: false
    property real _lastContentY: 0

    readonly property bool autoScrollEnabled: host ? host.autoScroll : true
    readonly property bool canAutoScroll: root.autoScrollEnabled && root.host !== null
        && root.host.playing && root.host.trackLength > 0
        && root.host.phase === "ready" && root.host.lineCount > 0
    readonly property alias flick: flick

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: Math.max(height, lyricText.implicitHeight)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height

        onDraggingChanged: {
            if (dragging) {
                root.manualHold = true
                resumeTimer.restart()
            }
        }
        onFlickingChanged: {
            if (flicking) {
                root.manualHold = true
                resumeTimer.restart()
            }
        }
        onContentYChanged: {
            if (!root.programmatic && !autoAnim.running
                    && !dragging && !flicking
                    && Math.abs(contentY - root._lastContentY) > 0.5) {
                root.manualHold = true
                resumeTimer.restart()
            }
            root._lastContentY = contentY
        }

        Text {
            id: lyricText
            width: flick.width
            y: Math.max(0, (flick.height - implicitHeight) / 2)
            text: root.host ? root.host.plainText : ""
            color: root.textColor
            font.family: root.host ? root.host.fontFamily : Theme.fontUi
            font.weight: Theme.fontWeightRegular
            font.pixelSize: Math.max(8, Math.round(root.fontPixelSize))
            lineHeight: root.lineHeight
            wrapMode: Text.WordWrap
            horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
            textFormat: Text.PlainText
        }
    }

    Timer {
        id: autoTick
        interval: 500
        repeat: true
        running: root.canAutoScroll && !root.manualHold
        onTriggered: root.tick()
    }

    Timer {
        id: resumeTimer
        interval: 3500
        repeat: false
        onTriggered: {
            root.manualHold = false
            root.tick()
        }
    }

    NumberAnimation {
        id: autoAnim
        target: flick
        property: "contentY"
        duration: 450
        easing.type: Easing.OutCubic
        onRunningChanged: {
            if (!running && root.programmatic)
                root.programmatic = false
        }
    }

    function tick() {
        if (!root.host || !root.autoScrollEnabled || root.manualHold)
            return
        if (!root.host.playing || root.host.trackLength <= 0)
            return
        var maxY = Math.max(0, flick.contentHeight - flick.height)
        if (maxY <= 0)
            return
        var target = maxY * Math.max(0, Math.min(1, root.host.trackProgress))
        if (Math.abs(flick.contentY - target) < 0.5)
            return
        autoAnim.stop()
        var dur = root.host.animDuration(450)
        if (dur <= 0) {
            root.programmatic = true
            flick.contentY = target
            root._lastContentY = target
            root.programmatic = false
            return
        }
        autoAnim.duration = dur
        autoAnim.to = target
        root.programmatic = true
        autoAnim.restart()
    }

    Connections {
        target: root.host
        ignoreUnknownSignals: true
        function onTrackKeyChanged() {
            autoAnim.stop()
            resumeTimer.stop()
            root.programmatic = true
            flick.contentY = 0
            root._lastContentY = 0
            root.programmatic = false
            root.manualHold = false
        }
    }

    Component.onCompleted: root._lastContentY = flick.contentY
}
