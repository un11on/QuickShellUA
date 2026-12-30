import QtQuick
import QtQuick.Layouts
import "."

// ============================================================================
// AudioStreamRow — компактний рядок мікшера для окремої програми:
// іконка, назва, кнопка mute, плавний слайдер із дебаунсом та (коли > 1 виходу)
// компактний селектор аудіовиходу без «матрьошки» рамок.
// ============================================================================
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
    property bool compact: false
    property bool showDivider: true

    signal volumeMoved(real value)
    signal toggleMute()
    signal routeRequested(var sink)

    readonly property bool showRoutePicker: root.sinks && root.sinks.length > 1 && root.routingAvailable
    property real _pendingVolume: -1

    implicitHeight: mainCol.implicitHeight + (root.compact ? 14 : 18)
    height: implicitHeight

    Timer {
        id: volDebounce
        interval: 35
        repeat: false
        onTriggered: {
            if (root._pendingVolume >= 0) {
                var v = root._pendingVolume
                root._pendingVolume = -1
                root.volumeMoved(v)
            }
        }
    }

    onVisibleChanged: {
        if (!visible) {
            volDebounce.stop()
            root._pendingVolume = -1
            root.routeOpen = false
        }
    }

    Component.onDestruction: volDebounce.stop()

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
        radius: Theme.radiusSm
        color: rowHover.hovered
            ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.045)
            : "transparent"

        Behavior on color { ColorAnimation { duration: Theme.animFast } }
    }

    HoverHandler { id: rowHover }

    ColumnLayout {
        id: mainCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: root.compact ? 6 : 8
        anchors.rightMargin: root.compact ? 6 : 8
        anchors.topMargin: root.compact ? 6 : 8
        spacing: root.compact ? 4 : 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                implicitWidth: root.compact ? 24 : 28
                implicitHeight: root.compact ? 24 : 28
                radius: 7
                color: root.muted
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.14)
                    : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)

                Text {
                    anchors.centerIn: parent
                    text: root.icon
                    color: root.muted ? Theme.accentRed : Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: root.compact ? 12 : 14
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 0

                Text {
                    Layout.fillWidth: true
                    text: root.title
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: root.compact ? 11 : 12
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }

                Text {
                    visible: !root.compact && root.subtitle.length > 0 && root.subtitle !== root.title
                    Layout.fillWidth: true
                    text: root.subtitle
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }
            }

            // Компактний селектор виводу (показується тільки коли > 1 пристрою виводу)
            Rectangle {
                visible: root.showRoutePicker
                implicitWidth: Math.min(routeText.implicitWidth + 14, 132)
                implicitHeight: 22
                radius: 6
                color: root.routeOpen
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                    : (routeHover.hovered
                        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08)
                        : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.04))
                border.width: 1
                border.color: root.routeOpen
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.45)
                    : Qt.rgba(Theme.softBorder.r, Theme.softBorder.g, Theme.softBorder.b, 0.6)

                Text {
                    id: routeText
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, 118)
                    text: {
                        var current = root.labelFor(root.currentSink)
                        if (current.length === 0)
                            current = I18n.t("audiostreamrow.select_output")
                        return current + (root.routeOpen ? " ▴" : " ▾")
                    }
                    color: root.routeOpen ? Theme.accent : Theme.textSub
                    font.family: Theme.fontUi
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                HoverHandler { id: routeHover }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.routeOpen = !root.routeOpen
                }
            }

            Rectangle {
                implicitWidth: 24
                implicitHeight: 24
                radius: 6
                color: root.muted
                    ? Qt.rgba(Theme.accentRed.r, Theme.accentRed.g, Theme.accentRed.b, 0.16)
                    : (muteHover.hovered ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.08) : "transparent")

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
                Layout.preferredWidth: 34
                horizontalAlignment: Text.AlignRight
                text: root.muted ? I18n.t("audiocontrolpopup.muted") : Math.round(root.volume * 100) + "%"
                color: root.muted ? Theme.accentRed : Theme.textSub
                font.family: Theme.fontMono
                font.pixelSize: 10
                font.weight: Font.Medium
            }
        }

        AudioSlider {
            id: streamSlider
            Layout.fillWidth: true
            external: root.volume
            trackDim: root.muted
            onMoved: {
                root._pendingVolume = streamSlider.value
                volDebounce.restart()
            }
        }

        // Розкритий список виходів (тільки коли routeOpen === true і > 1 виходу)
        ColumnLayout {
            visible: root.routeOpen && root.showRoutePicker
            Layout.fillWidth: true
            Layout.topMargin: 2
            spacing: 2

            Repeater {
                model: root.sinks

                delegate: Rectangle {
                    id: sinkChoice
                    required property var modelData
                    readonly property bool selected: modelData === root.currentSink

                    Layout.fillWidth: true
                    implicitHeight: 26
                    radius: 6
                    color: selected
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                        : (choiceHover.hovered ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06) : "transparent")

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 6

                        Text {
                            text: sinkChoice.selected ? "󰄬" : "󰓃"
                            color: sinkChoice.selected ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.labelFor(sinkChoice.modelData)
                            color: sinkChoice.selected ? Theme.accent : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: 11
                            font.weight: sinkChoice.selected ? Font.Medium : Theme.fontWeightRegular
                            elide: Text.ElideRight
                        }
                    }

                    HoverHandler { id: choiceHover }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.routeOpen = false
                            if (!sinkChoice.selected)
                                root.routeRequested(sinkChoice.modelData)
                        }
                    }
                }
            }
        }
    }

    // 1px делікатний розділювач знизу
    Rectangle {
        visible: root.showDivider
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        height: 1
        color: Theme.softBorder
        opacity: 0.5
    }
}
