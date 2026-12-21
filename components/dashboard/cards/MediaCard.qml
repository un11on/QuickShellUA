import QtQuick 2.15
import QtQuick.Layouts 1.15
import Quickshell.Services.Mpris
import "../.."

Item {
    id: root

    property string sizeKey: "normal"

    readonly property var player: MediaService.player
    readonly property bool hasPlayer: player !== null && player !== undefined
    readonly property bool playing: hasPlayer
        && (player.isPlaying === true || player.playbackState === MprisPlaybackState.Playing)
    readonly property bool compact: sizeKey === "compact"
    readonly property string trackTitle: hasPlayer && String(player.trackTitle || "").trim().length > 0
        ? String(player.trackTitle).trim() : I18n.t("dashboard.media_unknown_title")
    readonly property string trackArtist: {
        if (!hasPlayer) return I18n.t("dashboard.media_unknown_artist")
        var artist = String(player.trackArtist || "").trim()
        if (artist.length === 0) artist = String(player.trackAlbumArtist || "").trim()
        return artist.length > 0 ? artist : I18n.t("dashboard.media_unknown_artist")
    }
    readonly property string artUrl: hasPlayer && player.trackArtUrl ? String(player.trackArtUrl) : ""
    readonly property real trackPosition: hasPlayer && player.positionSupported ? Number(player.position) || 0 : 0
    readonly property real trackLength: hasPlayer && player.lengthSupported ? Number(player.length) || 0 : 0
    readonly property real progress: trackLength > 0 ? Math.max(0, Math.min(1, trackPosition / trackLength)) : 0
    readonly property bool canPrevious: hasPlayer && player.canGoPrevious === true
    readonly property bool canNext: hasPlayer && player.canGoNext === true
    readonly property bool canPlayPause: hasPlayer
        && (player.canTogglePlaying === true || player.canPlay === true || player.canPause === true)
    readonly property real artSize: compact ? 42 : Math.max(52, Math.min(100, root.height, root.width * 0.28))

    function timeText(seconds) {
        var s = Math.max(0, Math.floor(Number(seconds) || 0))
        var m = Math.floor(s / 60)
        var r = s % 60
        return m + ":" + (r < 10 ? "0" : "") + r
    }

    Timer {
        interval: 500
        repeat: true
        running: root.hasPlayer && root.playing && root.visible
        onTriggered: if (root.player) root.player.positionChanged()
    }

    component ControlButton: Rectangle {
        id: btn
        property string glyph: ""
        property bool usable: true
        property bool accent: false
        signal clicked()

        implicitWidth: 28
        implicitHeight: 28
        radius: width / 2
        opacity: btn.usable ? 1 : 0.35
        color: btn.accent
            ? (btnMa.containsMouse && btn.usable ? Theme.accentHover : Theme.accent)
            : (btnMa.containsMouse && btn.usable ? Theme.glassCardHover : Theme.bgSurface)
        border.width: 1
        border.color: btn.accent ? Theme.accentHover : Theme.glassBorder

        Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard } }

        Text {
            anchors.centerIn: parent
            text: btn.glyph
            color: btn.accent ? Theme.textDark : Theme.text
            font.family: Theme.fontMono
            font.pixelSize: 14
        }

        MouseArea {
            id: btnMa
            anchors.fill: parent
            enabled: btn.usable
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.clicked()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        visible: !root.hasPlayer
        spacing: 6

        Item { Layout.fillHeight: true }

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: "󰎆"
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: 30
        }
        Text {
            Layout.alignment: Qt.AlignHCenter
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: I18n.t("dashboard.media_no_player")
            color: Theme.textSub
            font.family: Theme.fontUi
            font.pixelSize: 12
        }

        Item { Layout.fillHeight: true }
    }

    RowLayout {
        anchors.fill: parent
        visible: root.hasPlayer
        spacing: 12

        Rectangle {
            Layout.preferredWidth: root.artSize
            Layout.preferredHeight: root.artSize
            Layout.alignment: Qt.AlignVCenter
            radius: Theme.radiusMd
            color: Theme.bgSurface
            clip: true

            Image {
                id: artImage
                anchors.fill: parent
                visible: root.artUrl !== "" && status === Image.Ready
                source: root.artUrl
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: true
            }

            Text {
                anchors.centerIn: parent
                visible: root.artUrl === "" || artImage.status !== Image.Ready
                text: "󰎆"
                color: Theme.accentSecondary
                font.family: Theme.fontMono
                font.pixelSize: root.compact ? 22 : 34
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: root.compact ? 4 : 6

            Text {
                Layout.fillWidth: true
                text: root.trackTitle
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: root.compact ? 13 : 15
                font.bold: true
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Text {
                Layout.fillWidth: true
                text: root.trackArtist
                color: Theme.textSub
                font.family: Theme.fontUi
                font.pixelSize: root.compact ? 11 : 12
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Item { Layout.fillHeight: true; visible: root.compact }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 5
                    radius: 2.5
                    color: Theme.bgSurface

                    Rectangle {
                        width: root.progress * parent.width
                        height: parent.height
                        radius: parent.radius
                        color: Theme.accent
                        Behavior on width {
                            NumberAnimation { duration: Theme.animFast; easing.type: Theme.easingStandard }
                        }
                    }
                }

                Text {
                    visible: !root.compact
                    text: root.timeText(root.trackPosition) + " / " + root.timeText(root.trackLength)
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 9
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                Item { Layout.fillWidth: true }

                ControlButton {
                    glyph: "󰒮"
                    usable: root.canPrevious
                    onClicked: MediaService.previous()
                }

                ControlButton {
                    glyph: root.playing ? "󰏤" : "󰐊"
                    usable: root.canPlayPause
                    accent: true
                    onClicked: MediaService.togglePlayback()
                }

                ControlButton {
                    glyph: "󰒭"
                    usable: root.canNext
                    onClicked: MediaService.next()
                }

                Item { Layout.fillWidth: true }
            }
        }
    }
}
