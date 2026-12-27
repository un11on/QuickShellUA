import QtQuick
import QtQuick.Layouts
import "../../.."
import "../.."

// Style 4 — Classic Scroll: багато рядків одночасно, поточна стрічка по
// центру, ручна прокрутка та автоматичне повернення до поточної стрічки.
Item {
    id: root
    property var host: null
    anchors.fill: parent
    clip: true

    readonly property real pad: Math.max(12, Math.min(22, Math.min(width, height) * 0.065))
    readonly property int lineFont: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 1.0))
    readonly property real rowMinHeight: Math.max(22, viewport.height / Math.max(1, root.host ? root.host.visibleLines : 5) * 0.72)

    property bool manualHold: false
    property bool programmatic: false
    property real _lastContentY: 0

    Rectangle {
        anchors.fill: parent
        radius: root.host ? root.host.radiusPx : 18
        color: root.host
               ? root.host.withAlpha(Theme.cfgSurface,
                                     Math.min(1, root.host.bgOpacity * Theme.glassOpacity))
               : "transparent"
        border.width: root.host && root.host.bgOpacity > 0.01 ? 1 : 0
        border.color: Theme.softBorder
        clip: true
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.pad
        spacing: 7

        // --- Заголовок ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: root.host !== null
                     && (root.host.showTitle || (root.host.showArtist && root.host.artist.length > 0))

            Rectangle {
                visible: root.host !== null && root.host.showCover && root.host.hasCover
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                Layout.alignment: Qt.AlignVCenter
                radius: 7
                color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.85) : Theme.cfgSurface
                clip: true
                Image {
                    anchors.fill: parent
                    source: root.host ? root.host.artUrl : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 96
                    sourceSize.height: 96
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: root.host ? root.host.animDuration(220) : 0 } }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    Layout.fillWidth: true
                    visible: root.host !== null && root.host.showTitle
                    text: root.host ? root.host.title : ""
                    color: root.host ? root.host.textColor : Theme.text
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.pixelSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.82))
                    font.weight: Font.DemiBold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                }
                Text {
                    Layout.fillWidth: true
                    visible: root.host !== null && root.host.showArtist && root.host.artist.length > 0
                    text: root.host ? root.host.artist : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.55) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.66))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                }
            }
        }

        // --- Вікно прокрутки ---
        Item {
            id: viewport
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            Flickable {
                id: flick
                anchors.fill: parent
                visible: root.host !== null && root.host.phase === "ready" && root.host.useSynced
                contentWidth: width
                contentHeight: linesColumn.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick
                interactive: contentHeight > height

                onDraggingChanged: {
                    if (dragging) {
                        scrollAnim.stop()
                        root.markManual()
                    }
                }
                onFlickingChanged: {
                    if (flicking) {
                        scrollAnim.stop()
                        root.markManual()
                    }
                }
                onMovementStarted: {
                    scrollAnim.stop()
                    root.markManual()
                }
                onContentYChanged: {
                    if (!root.programmatic && !scrollAnim.running && !dragging && !flicking
                            && Math.abs(contentY - root._lastContentY) > 0.5) {
                        root.markManual()
                    }
                    root._lastContentY = contentY
                }

                Column {
                    id: linesColumn
                    width: flick.width
                    topPadding: Math.max(0, flick.height * 0.34)
                    bottomPadding: Math.max(0, flick.height * 0.34)

                    Repeater {
                        id: linesRepeater
                        model: root.host ? root.host.lines : []

                        delegate: Item {
                            id: row
                            required property int index
                            required property var modelData
                            width: linesColumn.width
                            height: Math.max(root.rowMinHeight,
                                             lineText.implicitHeight + Math.max(6, Math.round(root.lineFont * 0.32)))

                            readonly property bool isCurrent: root.host !== null
                                && root.host.activeIndex === index
                            readonly property bool isPast: root.host !== null
                                && root.host.activeIndex > index
                            readonly property string lineContent: modelData && modelData.text !== undefined
                                ? String(modelData.text) : ""

                            Rectangle {
                                visible: row.isCurrent && root.host !== null && root.host.bgOpacity > 0.01
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                height: Math.min(parent.height - 2, lineText.implicitHeight + 10)
                                radius: Math.min(10, height / 3)
                                color: root.host ? root.host.withAlpha(root.host.activeColor, 0.09) : "transparent"
                                border.color: root.host ? root.host.withAlpha(root.host.activeColor, 0.16) : "transparent"
                                border.width: 1
                                Behavior on opacity { NumberAnimation { duration: root.host ? root.host.animDuration(220) : 0 } }
                            }

                            Text {
                                id: lineText
                                width: parent.width - 12
                                x: 6
                                anchors.verticalCenter: parent.verticalCenter
                                text: row.lineContent
                                wrapMode: Text.WordWrap
                                horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                                font.family: root.host ? root.host.fontFamily : Theme.fontUi
                                font.pixelSize: root.lineFont
                                font.weight: row.isCurrent ? Font.DemiBold : Font.Normal
                                color: row.isCurrent
                                       ? (root.host ? root.host.activeColor : Theme.accent)
                                       : (row.isPast
                                          ? (root.host ? root.host.withAlpha(root.host.textColor, 0.34) : Theme.textMuted)
                                          : (root.host ? root.host.withAlpha(root.host.textColor, 0.62) : Theme.textSub))
                                opacity: row.isCurrent ? 1 : 0.92
                                textFormat: Text.PlainText

                                Behavior on color { ColorAnimation { duration: root.host ? root.host.animDuration(220) : 0 } }
                            }
                        }
                    }
                }
            }

            // М'які градієнти зверху/знизу для класичного ефекту прокрутки.
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: Math.min(30, parent.height * 0.2)
                visible: flick.visible
                color: "transparent"
                gradient: Gradient {
                    GradientStop { position: 0.0; color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.55) : Theme.cfgSurface }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.min(30, parent.height * 0.2)
                visible: flick.visible
                color: "transparent"
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 1.0; color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.55) : Theme.cfgSurface }
                }
            }

            // --- Звичайний текст ---
            PlainLyricsScroll {
                anchors.fill: parent
                visible: root.host !== null && root.host.phase === "ready" && !root.host.useSynced
                host: root.host
                fontPixelSize: root.lineFont
                textColor: root.host ? root.host.textColor : Theme.text
                lineHeight: 1.42
            }

            // --- Стани ---
            StatusView {
                anchors.fill: parent
                visible: root.host !== null && root.host.phase !== "ready"
                host: root.host
                iconSize: 28
                titleSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.82))
                hintSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.64))
            }
        }
    }

    NumberAnimation {
        id: scrollAnim
        target: flick
        property: "contentY"
        duration: 360
        easing.type: Easing.OutCubic
        onRunningChanged: {
            if (!running && root.programmatic)
                root.programmatic = false
        }
    }

    Timer {
        id: resumeTimer
        interval: 3500
        repeat: false
        onTriggered: {
            root.manualHold = false
            if (root.host && root.host.useSynced && root.host.autoScroll)
                root.scrollToActive(true)
        }
    }

    function markManual() {
        if (!root.host || !root.host.useSynced)
            return
        root.manualHold = true
        resumeTimer.restart()
    }

    function scrollToActive(animated) {
        if (!root.host || !root.host.useSynced)
            return
        var idx = root.host.activeIndex
        if (idx < 0 || idx >= linesRepeater.count)
            return
        var item = linesRepeater.itemAt(idx)
        if (!item)
            return
        var maxY = Math.max(0, flick.contentHeight - flick.height)
        if (maxY <= 0) {
            flick.contentY = 0
            return
        }
        var target = item.y + item.height / 2 - flick.height / 2
        target = Math.max(0, Math.min(maxY, target))
        if (animated && root.host.animationsEnabled && root.host.animDuration(360) > 0) {
            scrollAnim.stop()
            root.programmatic = true
            scrollAnim.duration = root.host.animDuration(360)
            scrollAnim.to = target
            scrollAnim.restart()
        } else {
            scrollAnim.stop()
            root.programmatic = true
            flick.contentY = target
            root._lastContentY = target
            root.programmatic = false
        }
    }

    Connections {
        target: root.host
        ignoreUnknownSignals: true
        function onActiveIndexChanged() {
            if (root.host && root.host.autoScroll && !root.manualHold && root.host.useSynced)
                root.scrollToActive(true)
        }
        function onLinesChanged() {
            scrollAnim.stop()
            resumeTimer.stop()
            root.manualHold = false
            Qt.callLater(function() { root.scrollToActive(false) })
        }
        function onTrackKeyChanged() {
            scrollAnim.stop()
            resumeTimer.stop()
            root.manualHold = false
            root.programmatic = true
            flick.contentY = 0
            root._lastContentY = 0
            root.programmatic = false
            Qt.callLater(function() { root.scrollToActive(false) })
        }
        function onAutoScrollChanged() {
            if (root.host && root.host.autoScroll && root.host.useSynced && !root.manualHold)
                root.scrollToActive(true)
        }
        function onHeightChanged() {
            Qt.callLater(function() {
                if (root.host && root.host.useSynced && root.host.autoScroll && !root.manualHold)
                    root.scrollToActive(false)
            })
        }
    }

    Component.onCompleted: Qt.callLater(function() { root.scrollToActive(false) })
}
