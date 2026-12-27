import QtQuick
import QtQuick.Layouts
import "../../.."
import "../.."

// Style 2 — Karaoke: активна стрічка підсвічується, виконані рядки
// відрізняються від майбутніх. Якщо джерело дає по-словесні теги <mm:ss.xx>,
// виділяються слова; для звичайних построчних міток — лише рядок (без
// імітації по-словесної синхронізації).
Item {
    id: root
    property var host: null
    anchors.fill: parent
    clip: true

    readonly property real pad: Math.max(12, Math.min(22, Math.min(width, height) * 0.06))
    readonly property real halfPad: Math.max(0, carousel.height / 2
        - Math.max(22, (root.host ? root.host.baseFontSize : 16) * 1.35))
    readonly property int lineFont: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 1.1))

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

        // М'який акцентний градієнт знизу — відмінність композиції Karaoke.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: parent.height * 0.48
            visible: root.host !== null && root.host.bgOpacity > 0.01
            color: "transparent"
            gradient: Gradient {
                GradientStop { position: 0.0; color: root.host ? root.host.withAlpha(root.host.activeColor, 0.0) : "transparent" }
                GradientStop { position: 1.0; color: root.host ? root.host.withAlpha(root.host.activeColor, 0.16) : "transparent" }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.pad
        spacing: 8

        // --- Заголовок ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: root.host !== null
                     && (root.host.showTitle || (root.host.showArtist && root.host.artist.length > 0))

            Rectangle {
                visible: root.host !== null && root.host.showCover && root.host.hasCover
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                Layout.alignment: Qt.AlignVCenter
                radius: 9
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
                    Behavior on opacity { NumberAnimation { duration: root.host ? root.host.animDuration(200) : 0 } }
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
                    font.pixelSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.84))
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
                    font.pixelSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.68))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                }
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: karaokeLabel.implicitWidth + 16
                implicitHeight: 22
                radius: 11
                color: root.host ? root.host.withAlpha(root.host.activeColor, 0.14) : Theme.glassCard
                border.color: root.host ? root.host.withAlpha(root.host.activeColor, 0.32) : Theme.softBorder
                border.width: 1
                Text {
                    id: karaokeLabel
                    anchors.centerIn: parent
                    text: I18n.t("widgets.widgets.lyrics.karaoke_style.karaoke")
                    color: root.host ? root.host.activeColor : Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 8
                    font.bold: true
                    font.letterSpacing: 1.2
                }
            }
        }

        // --- Синхронізована караоке-стрічка ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase === "ready" && root.host.useSynced

            Flickable {
                id: carousel
                anchors.fill: parent
                contentWidth: width
                contentHeight: linesColumn.height
                clip: true
                interactive: false
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: linesColumn
                    width: carousel.width
                    spacing: Math.max(8, Math.round((root.host ? root.host.baseFontSize : 16) * 0.55))

                    Item { width: 1; height: root.halfPad }

                    Repeater {
                        id: lineRepeater
                        model: root.host ? root.host.lines : []

                        delegate: Item {
                            id: row
                            required property int index
                            required property var modelData
                            width: linesColumn.width
                            height: lineText.implicitHeight + Math.max(6, Math.round(root.lineFont * 0.3))

                            readonly property bool isCurrent: root.host !== null
                                && root.host.activeIndex === index
                            readonly property bool isPast: root.host !== null
                                && root.host.activeIndex > index
                            readonly property string plainText: modelData && modelData.text !== undefined
                                ? String(modelData.text) : ""
                            readonly property var words: modelData && modelData.words ? modelData.words : null
                            readonly property bool hasWords: isCurrent && words !== null && words.length > 0

                            Text {
                                id: lineText
                                width: parent.width
                                anchors.verticalCenter: parent.verticalCenter
                                text: row.hasWords
                                      ? root.buildRich(row.words, root.host ? root.host.activeWordIndex : -1)
                                      : row.plainText
                                textFormat: row.hasWords ? Text.RichText : Text.PlainText
                                wrapMode: Text.WordWrap
                                horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                                font.family: root.host ? root.host.fontFamily : Theme.fontUi
                                font.pixelSize: root.lineFont
                                font.weight: row.isCurrent ? Font.DemiBold : Font.Normal
                                color: row.isCurrent
                                       ? (root.host ? root.host.activeColor : Theme.accent)
                                       : (row.isPast
                                          ? (root.host ? root.host.withAlpha(root.host.activeColor, 0.48) : Theme.textMuted)
                                          : (root.host ? root.host.withAlpha(root.host.textColor, 0.42) : Theme.textMuted))
                                opacity: row.isCurrent ? 1 : (row.isPast ? 0.92 : 0.8)

                                Behavior on color { ColorAnimation { duration: root.host ? root.host.animDuration(220) : 0 } }
                                Behavior on opacity { NumberAnimation { duration: root.host ? root.host.animDuration(220) : 0 } }
                            }
                        }
                    }

                    Item { width: 1; height: root.halfPad }
                }
            }

            NumberAnimation {
                id: carouselAnim
                target: carousel
                property: "contentY"
                duration: 380
                easing.type: Easing.OutCubic
            }

            Connections {
                target: root.host
                ignoreUnknownSignals: true
                function onActiveIndexChanged() { root.centerActive(true) }
                function onLinesChanged() { Qt.callLater(function() { root.centerActive(false) }) }
                function onHeightChanged() { Qt.callLater(function() { root.centerActive(false) }) }
            }

            Component.onCompleted: Qt.callLater(function() { root.centerActive(false) })
        }

        // --- Звичайний текст ---
        PlainLyricsScroll {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase === "ready" && !root.host.useSynced
            host: root.host
            fontPixelSize: root.lineFont
            textColor: root.host ? root.host.textColor : Theme.text
            lineHeight: 1.38
        }

        // --- Стани ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase !== "ready"

            StatusView {
                anchors.fill: parent
                host: root.host
                iconSize: 28
                titleSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.82))
                hintSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.64))
            }
        }
    }

    function centerActive(animated) {
        if (!root.host || !root.host.useSynced)
            return
        var idx = root.host.activeIndex
        if (idx < 0 || idx >= lineRepeater.count)
            return
        var item = lineRepeater.itemAt(idx)
        if (!item)
            return
        var maxY = Math.max(0, carousel.contentHeight - carousel.height)
        if (maxY <= 0) {
            carousel.contentY = 0
            return
        }
        var target = item.y + item.height / 2 - carousel.height / 2
        target = Math.max(0, Math.min(maxY, target))
        if (animated && root.host.animationsEnabled) {
            carouselAnim.stop()
            carouselAnim.duration = root.host.animDuration(380)
            carouselAnim.to = target
            carouselAnim.restart()
        } else {
            carouselAnim.stop()
            carousel.contentY = target
        }
    }

    function buildRich(words, activeWord) {
        var base = root.host ? root.host.activeColor : Theme.accent
        var future = root.host ? root.host.withAlpha(root.host.textColor, 0.42) : Theme.textMuted
        var out = ""
        for (var i = 0; i < words.length; ++i) {
            var w = words[i]
            var chunk = root.escapeHtml(String(w.text || ""))
            if (i <= activeWord) {
                var weight = i === activeWord ? "700" : "600"
                out += "<span style=\"color:" + root.host.colorCss(base)
                        + "; font-weight:" + weight + ";\">" + chunk + "</span>"
            } else {
                out += "<span style=\"color:" + root.host.colorCss(future) + ";\">" + chunk + "</span>"
            }
        }
        return out
    }

    function escapeHtml(s) {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    }
}
