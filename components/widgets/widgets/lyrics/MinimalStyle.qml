import QtQuick
import QtQuick.Layouts
import "../../.."
import "../.."

// Style 1 — Minimal: назва, виконавець, поточна стрічка та сусідні рядки.
Item {
    id: root
    property var host: null
    anchors.fill: parent

    readonly property real pad: Math.max(14, Math.min(24, Math.min(width, height) * 0.075))

    Rectangle {
        anchors.fill: parent
        radius: root.host ? root.host.radiusPx : 16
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
        spacing: Math.max(6, Math.round(root.host ? root.host.baseFontSize * 0.35 : 6))

        // --- Заголовок треку ---
        RowLayout {
            Layout.fillWidth: true
            spacing: 9
            visible: root.host !== null
                     && (root.host.showTitle || (root.host.showArtist && root.host.artist.length > 0))

            Rectangle {
                visible: root.host !== null && root.host.showCover && root.host.hasCover
                Layout.preferredWidth: root.host ? Math.max(22, Math.round(root.host.baseFontSize * 1.45)) : 26
                Layout.preferredHeight: Layout.preferredWidth
                Layout.alignment: Qt.AlignVCenter
                radius: Math.min(8, width / 3)
                color: root.host ? root.host.withAlpha(Theme.cfgSurface, 0.8) : Theme.cfgSurface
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
                    font.pixelSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.86))
                    font.weight: Font.DemiBold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }

                Text {
                    Layout.fillWidth: true
                    visible: root.host !== null && root.host.showArtist && root.host.artist.length > 0
                    text: root.host ? root.host.artist : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.55) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.72))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }
            }
        }

        // --- Синхронізований текст: попередній / поточний / наступний ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase === "ready" && root.host.useSynced

            ColumnLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.max(4, Math.round((root.host ? root.host.baseFontSize : 16) * 0.36))

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.prevLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.34) : Theme.textMuted
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.8))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }

                CrossfadeText {
                    Layout.fillWidth: true
                    text: root.host ? root.host.currentLineText : ""
                    color: root.host ? root.host.activeColor : Theme.accent
                    fontFamily: root.host ? root.host.fontFamily : Theme.fontUi
                    pixelSize: Math.max(12, Math.round((root.host ? root.host.baseFontSize : 16) * 1.14))
                    fontWeight: Font.DemiBold
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    lineHeight: 1.18
                    duration: root.host ? root.host.animDuration(260) : 0
                    animateChanges: root.host ? root.host.animationsEnabled : false
                }

                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: root.host ? root.host.nextLineText : ""
                    color: root.host ? root.host.withAlpha(root.host.textColor, 0.52) : Theme.textSub
                    font.family: root.host ? root.host.fontFamily : Theme.fontUi
                    font.weight: Theme.fontWeightRegular
                    font.pixelSize: Math.max(10, Math.round((root.host ? root.host.baseFontSize : 16) * 0.9))
                    horizontalAlignment: root.host ? root.host.textAlign : Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }
            }
        }

        // --- Звичайний режим (без часових міток) ---
        PlainLyricsScroll {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase === "ready" && !root.host.useSynced
            host: root.host
            fontPixelSize: Math.max(10, root.host ? root.host.baseFontSize : 16)
            textColor: root.host ? root.host.textColor : Theme.text
            lineHeight: 1.38
        }

        // --- Стани очікування / завантаження / помилки ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.host !== null && root.host.phase !== "ready"

            StatusView {
                anchors.fill: parent
                host: root.host
                iconSize: Math.max(20, Math.min(32, Math.round((root.host ? root.host.baseFontSize : 16) * 1.6)))
                titleSize: Math.max(11, Math.round((root.host ? root.host.baseFontSize : 16) * 0.82))
                hintSize: Math.max(9, Math.round((root.host ? root.host.baseFontSize : 16) * 0.66))
            }
        }
    }
}
