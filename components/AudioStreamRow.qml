import QtQuick
import QtQuick.Layouts
import "."

// Картка активного аудіопотоку: гучність, mute та (за підтримки PipeWire)
// перемикання пристрою виводу. Список доступних виводів розкривається
// безпосередньо в картці, тому не потрібне вкладене popup-вікно.
Item {
    id: root

    property string title: ""
    property string subtitle: ""
    property string icon: "󰝚"
    property real volume: 0
    property bool muted: false
    property var sinks: []
    property var currentSink: null
    property var sinkTitle: null
    property bool routingAvailable: false
    property bool routeOpen: false

    signal volumeMoved(real value)
    signal toggleMute()
    signal routeRequested(var sink)

    implicitHeight: mainCol.implicitHeight + 20
    height: implicitHeight

    function labelFor(node) {
        if (root.sinkTitle)
            return root.sinkTitle(node)
        return root.nodeTitle(node)
    }

    function nodeTitle(node) {
        if (!node)
            return ""
        var nick = String(node.nickname || "").trim()
        var desc = String(node.description || "").trim()
        var name = String(node.name || "").trim()
        if (nick.length > 0)
            return nick
        if (desc.length > 0)
            return desc
        return name
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusMd
        color: rowHover.hovered ? Theme.glassCardHover : Theme.glassCard
        border.color: rowHover.hovered ? Theme.glassBorderHover : Theme.glassBorder
        border.width: 1

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
    }

    ColumnLayout {
        id: mainCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 10
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                implicitWidth: 30
                implicitHeight: 30
                radius: 9
                color: Theme.glassPopup
                border.color: root.muted ? Theme.glassBorderFocus : Theme.glassBorder
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: root.icon
                    color: root.muted ? Theme.accentRed : Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 14
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: root.title
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                    font.bold: true
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: root.subtitle
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                implicitWidth: 26
                implicitHeight: 26
                radius: 8
                color: root.muted
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b,
                              0.18 * Theme.glassOpacity)
                    : (muteHover.hovered ? Theme.glassCardHover : Theme.glassPopup)
                border.color: root.muted ? Theme.accentRed : Theme.glassBorder
                border.width: 1

                Behavior on color { ColorAnimation { duration: Theme.animFast } }

                Text {
                    anchors.centerIn: parent
                    text: root.muted ? "󰖁" : "󰕾"
                    color: root.muted ? Theme.accentRed : Theme.textSub
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                }

                HoverHandler { id: muteHover }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleMute()
                }
            }

            Text {
                text: root.muted ? I18n.t("audiocontrolpopup.muted") : Math.round(root.volume * 100) + "%"
                color: root.muted ? Theme.accentRed : Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.bold: true
            }
        }

        AudioSlider {
            Layout.fillWidth: true
            external: root.volume
            trackDim: root.muted
            onMoved: root.volumeMoved(value)
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                implicitWidth: Math.min(routeText.implicitWidth + 16, 280)
                implicitHeight: 22
                radius: 11
                color: root.routeOpen
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                              0.14 * Theme.glassOpacity)
                    : (routeHover.hovered ? Theme.glassCardHover : Theme.glassPopup)
                border.color: root.routeOpen ? Theme.glassBorderFocus : Theme.glassBorder
                border.width: 1

                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

                Text {
                    id: routeText
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, 264)
                    text: {
                        if (!root.routingAvailable)
                            return I18n.t("audiostreamrow.the_route_is_not_available")
                        var current = root.labelFor(root.currentSink)
                        if (current.length === 0)
                            current = I18n.t("audiostreamrow.select_output")
                        return "󰓃 " + current + (root.routeOpen ? " ▴" : " ▾")
                    }
                    color: root.routingAvailable ? Theme.textSub : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                    elide: Text.ElideRight
                }

                HoverHandler { id: routeHover }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: root.routingAvailable
                        ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: if (root.routingAvailable)
                        root.routeOpen = !root.routeOpen
                }
            }

            Item { Layout.fillWidth: true }
        }

        Flow {
            Layout.fillWidth: true
            Layout.preferredHeight: root.routeOpen && root.routingAvailable
                ? implicitHeight : 0
            visible: root.routeOpen && root.routingAvailable
            spacing: 4

            Repeater {
                model: root.sinks

                delegate: Rectangle {
                    required property var modelData

                    readonly property bool current: modelData === root.currentSink

                    implicitWidth: Math.min(sinkText.implicitWidth + 16, 180)
                    implicitHeight: 22
                    radius: 11
                    color: current
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                                  0.20 * Theme.glassOpacity)
                        : (sinkHover.hovered ? Theme.glassCardHover : Theme.glassPopup)
                    border.color: current ? Theme.glassBorderFocus : Theme.glassBorder
                    border.width: 1

                    Text {
                        id: sinkText
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, 164)
                        text: root.labelFor(modelData)
                        color: current ? Theme.accent : Theme.textSub
                        font.family: Theme.fontFamily
                        font.weight: Theme.fontWeightRegular
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }

                    HoverHandler { id: sinkHover }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.routeOpen = false
                            root.routeRequested(modelData)
                        }
                    }
                }
            }
        }
    }

    HoverHandler {
        id: rowHover
    }
}
