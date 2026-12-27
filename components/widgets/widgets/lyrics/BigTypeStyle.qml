import QtQuick
import QtQuick.Layouts
import "../../.."
import "../.."

// Style 6 — Big Type: велика типографіка з поточним рядком у центрі,
// приглушеними сусідніми рядками та компактним підписом треку знизу.
Item {
    id: root
    property var host: null
    anchors.fill: parent
    clip: true

    readonly property real pad: Math.max(14, Math.min(24, Math.min(width, height) * 0.075))
    readonly property bool ready: root.host !== null && root.host.phase === "ready"
    readonly property real bigSize: {
        if (!root.host)
            return 26
        var byBase = root.host.baseFontSize * 2.3
        var byWidth = Math.max(1, root.width) * 0.15
        var byHeight = Math.max(1, root.height) * 0.32
        return Math.max(18, Math.min(84, byBase, byWidth, byHeight))
    }
    readonly property real plainSize: {
        if (!root.host)
            return 16
        return Math.max(13, Math.min(44, root.host.baseFontSize * 1.32))
    }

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

        // Акцентна лінія ліворуч — графічна відмінність Big Type.
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.margins: Math.max(10, Math.round(root.pad * 0.75))
            width: 3
            radius: 1.5
            visible: root.host !== null && root.host.bgOpacity > 0.01
            color: root.host ? root.host.withAlpha(root.host.activeColor, 0.55) : Theme.accent
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.pad
        anchors.leftMargin: root.pad + Math.max(8, Math.round(root.pad * 0.5))
        spacing: 8

        // --- Основний текст ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.max(4, Math.round(root.bigSize * 0.14))
                visible: root.ready && root.host.useSynced

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.prevLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.34) : Theme.textMuted
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 0.88))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }

                CrossfadeText {
                    Layout.fillWidth: true
                    text: root.host ? root.host.currentLineText : ""
                    color: root.host ? root.host.activeColor : Theme.accent
                    fontFamily: root.host ? root.host.fontFamily : Theme.fontUi
                    pixelSize: Math.max(18, Math.round(root.bigSize))
                    fontWeight: Font.Bold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                    lineHeight: 1.06
                    duration: root.host ? root.host.animDuration(340) : 0
                    animateChanges: root.host ? root.host.animationsEnabled : false
                }

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.nextLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.55) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 1.0))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }
            }

            PlainLyricsScroll {
                anchors.fill: parent
                visible: root.ready && !root.host.useSynced
                host: root.host
                fontPixelSize: root.plainSize
                textColor: root.host ? root.host.textColor : Theme.text
                lineHeight: 1.42
            }

            StatusView {
                anchors.fill: parent
                visible: root.host !== null && !root.ready
                host: root.host
                iconSize: 30
                titleSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.82))
                hintSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.64))
            }
        }

        // --- Компактний підпис треку знизу ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: root.host !== null
                     && (root.host.showTitle || (root.host.showArtist && root.host.artist.length > 0))

            Rectangle {
                visible: root.host !== null && root.host.showCover && root.host.hasCover
                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                Layout.alignment: Qt.AlignVCenter
                radius: 6
                color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.85) : Theme.cfgSurface
                clip: true

                Image {
                    anchors.fill: parent
                    source: root.host ? root.host.artUrl : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 64
                    sourceSize.height: 64
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: root.host ? root.host.animDuration(200) : 0 } }
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.host !== null && root.host.showTitle && root.host.title.length > 0
                text: root.host ? root.host.title : ""
                color: root.host ? root.host.textColor : Theme.text
                font.family: root.host ? root.host.fontFamily : Theme.fontUi
                font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 0.72))
                font.weight: Font.DemiBold
                horizontalAlignment: root.host ? root.host.textAlign : Text.AlignLeft
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
            }

            Text {
                Layout.preferredWidth: Math.min(implicitWidth, 160)
                visible: root.host !== null && root.host.showArtist && root.host.artist.length > 0
                text: root.host ? root.host.artist : ""
                color: root.host ? root.host.withAlpha(root.host.textColor, 0.55) : Theme.textSub
                font.family: root.host ? root.host.fontFamily : Theme.fontUi
                font.weight: Theme.fontWeightRegular
                font.pixelSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.64))
                horizontalAlignment: root.host ? root.host.textAlign : Text.AlignRight
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
            }
        }
    }
}
